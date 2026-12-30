#import "CCWorker.h"
#import "CCNativeEngine.h"
#import "CCRemoteActivity.h"
#import "CCSafety.h"
#import "CCSkinEngine.h"
#include <poll.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <libproc.h>
#include <unistd.h>
#include <fcntl.h>
#include <signal.h>
#include <errno.h>
#include <string.h>

static volatile sig_atomic_t stopRequested=0;
static void requestStop(int s){(void)s;stopRequested=1;}
static BOOL writeBytes(int fd,const void*data,size_t size){
    const char*p=data;while(size){ssize_t n=write(fd,p,size);if(n<0&&errno==EINTR)continue;if(n<=0)return NO;p+=n;size-=(size_t)n;}return YES;
}
static void emit(NSString *event,NSDictionary *body){
    NSMutableDictionary*d=[body mutableCopy]?:[NSMutableDictionary dictionary];d[@"event"]=event;
    NSData*b=[NSJSONSerialization dataWithJSONObject:d options:0 error:NULL];
    if(b){writeBytes(STDOUT_FILENO,b.bytes,b.length);writeBytes(STDOUT_FILENO,"\n",1);}
}
static void initializeAgent(void){[NSApplication sharedApplication];[NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];signal(SIGPIPE,SIG_IGN);}
static BOOL spawnGuardian(NSTask **taskOut,NSPipe **leaseOut){
    NSTask*task=[NSTask new];NSPipe*lease=[NSPipe pipe];NSPipe*ready=[NSPipe pipe];
    task.executableURL=NSBundle.mainBundle.executableURL;task.arguments=@[@"--guardian",[NSString stringWithFormat:@"%d",getpid()]];
    task.standardInput=lease.fileHandleForReading;task.standardOutput=ready.fileHandleForWriting;task.standardError=NSFileHandle.fileHandleWithStandardError;
    NSError*e=nil;if(![task launchAndReturnError:&e]){CCLog(e.localizedDescription);return NO;}
    [lease.fileHandleForReading closeFile];[ready.fileHandleForWriting closeFile];
    struct pollfd p={ready.fileHandleForReading.fileDescriptor,POLLIN|POLLHUP,0};
    BOOL ok=NO;if(poll(&p,1,5000)>0){char buf[16]={0};ssize_t n=read(p.fd,buf,sizeof(buf)-1);ok=n>=6&&strncmp(buf,"READY\n",6)==0;}
    [ready.fileHandleForReading closeFile];
    if(!ok){[lease.fileHandleForWriting closeFile];if(task.isRunning)[task terminate];return NO;}
    int fd=lease.fileHandleForWriting.fileDescriptor;fcntl(fd,F_SETFL,fcntl(fd,F_GETFL)|O_NONBLOCK);
    *taskOut=task;*leaseOut=lease;return YES;
}
int CCRunGuardian(pid_t parent){
    initializeAgent();
    if(parent<=1||getppid()!=parent)return 64;
    char ppath[PROC_PIDPATHINFO_MAXSIZE]={0};int n=proc_pidpath(parent,ppath,sizeof(ppath));
    NSString*parentPath=n>0?[[NSString stringWithUTF8String:ppath] stringByResolvingSymlinksInPath]:@"";
    if(![parentPath isEqualToString:[NSBundle.mainBundle.executablePath stringByResolvingSymlinksInPath]])return 64;
    writeBytes(STDOUT_FILENO,"READY\n",6);
    double last=CCNow();BOOL expired=NO,closed=NO;
    while(!expired){
        struct pollfd p={STDIN_FILENO,POLLIN|POLLHUP|POLLERR,0};int r=poll(&p,1,250);
        if(r>0){char b[128];ssize_t count=read(STDIN_FILENO,b,sizeof(b));if(count>0)last=CCNow();else if(count==0||(count<0&&errno!=EINTR))closed=YES;}
        else if(r<0&&errno!=EINTR)closed=YES;
        expired=cc_guard_expired(CCNow(),last,closed);
    }
    if(!closed&&getppid()==parent){
        CCLog(@"Guardian lease expired; stopping its own unresponsive worker before recovery.");
        kill(parent,SIGTERM);
        double deadline=CCNow()+2;
        while(getppid()==parent&&CCNow()<deadline)usleep(100000);
        if(getppid()==parent)kill(parent,SIGKILL);
    }
    int lock=-1;NSError *error=nil;double deadline=CCNow()+8;
    while(CCNow()<deadline&&(lock=CCAcquireLock(&error))<0){if(error.code!=73)break;usleep(100000);}
    if(lock<0){CCLog(@"Guardian could not acquire recovery ownership; backup kept for next launch.");return 73;}
    CCNativeEngine*engine=[CCNativeEngine new];NSDictionary*result=[engine restore];
    CCLog([@"Guardian: " stringByAppendingString:(result[@"message"]?:@"")]);
    close(lock);return [result[@"ok"] boolValue]?0:1;
}
int CCRunRecovery(BOOL waitForWorker){
    initializeAgent();NSError *error=nil;int lock=-1;double deadline=CCNow()+(waitForWorker?25:0);
    do{lock=CCAcquireLock(&error);if(lock>=0)break;if(!waitForWorker||error.code!=73)break;usleep(200000);}while(CCNow()<deadline);
    if(lock<0){emit(@"recovery",@{@"ok":@NO,@"message":error.localizedDescription?:@"无法取得恢复锁"});return 73;}
    CCNativeEngine*engine=[CCNativeEngine new];NSDictionary*result=[engine restore];emit(@"recovery",result);close(lock);
    return [result[@"ok"] boolValue]?0:1;
}
static NSDictionary *restoreBoth(CCNativeEngine *native,CCSkinEngine *skin){
    NSDictionary *sr=skin?[skin restore]:@{@"ok":@YES};
    NSDictionary *nr=[native restore];
    if(![nr[@"ok"] boolValue])return nr;
    if(![sr[@"ok"] boolValue])return sr;
    return @{@"ok":@YES,@"message":@"已恢复系统默认指针。"};
}
// A confirmed session can be active while its native slots are temporarily
// restored. Keep user pause independent from UU, and only write on transitions.
static NSDictionary *syncNative(CCNativeEngine *native,CCRemoteActivity *monitor,BOOL paused,
                                NSString *mode,NSInteger size,BOOL *yielding,BOOL refresh){
    BOOL busy=refresh?[monitor refreshAtTime:CCNow()]:[monitor activeAtTime:CCNow()];
    *yielding=busy;
    if(paused||busy)return native.running?[native restore]:nil;
    if(native.running)return nil;
    NSDictionary *result=[native applyMode:mode pointSize:size monitor:monitor];
    if([result[@"code"] isEqual:@"uu-remote"]){*yielding=YES;return nil;}
    return result;
}
static void emitDeferred(void){
    emit(@"deferred",@{@"ok":@NO,@"reason":@"uu-remote",@"message":@"正在为 UU 远程让位，未开始试用。"});
}
static void emitHandoffFailure(NSDictionary *result,CCRemoteActivity *monitor){
    [monitor invalidate];
    NSMutableDictionary *info=[result mutableCopy];
    info[@"automaticStopped"]=@YES;
    emit(@"error",info);
}
static int runWorker(BOOL nativeOnly){
    initializeAgent();signal(SIGTERM,requestStop);signal(SIGINT,requestStop);signal(SIGHUP,requestStop);
    NSError *error=nil;int lock=CCAcquireLock(&error);if(lock<0){emit(@"fatal",@{@"ok":@NO,@"message":error.localizedDescription});return 73;}
    NSTask*guardian=nil;NSPipe*lease=nil;
    if(!spawnGuardian(&guardian,&lease)){emit(@"fatal",@{@"ok":@NO,@"message":@"独立恢复进程未就绪，已拒绝启动。"});close(lock);return 1;}
    CCNativeEngine *native=[CCNativeEngine new];
    NSDictionary *initial=[native restore];
    CCRemoteActivity *monitor=[CCRemoteActivity new];
    CCSkinEngine *skin=nativeOnly?nil:[[CCSkinEngine alloc]initWithRemoteActivity:monitor];
    if(skin)[NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    [NSApp finishLaunching];
    if(![initial[@"ok"] boolValue]){emit(@"fatal",initial);close(lock);[lease.fileHandleForWriting closeFile];return 1;}
    NSDictionary *assets=CCValidateAssets();
    if(![assets[@"ok"] boolValue]){emit(@"fatal",@{@"ok":@NO,@"message":@"内置素材验证失败，未修改指针。",@"details":assets});close(lock);[lease.fileHandleForWriting closeFile];return 1;}
    CCSession state; cc_session_init(&state,CCNow());
    BOOL readyOK=nativeOnly?native.available:(native.available||skin.available);
    emit(@"ready",@{@"ok":@(readyOK),@"nativeAvailable":@(native.available),@"skinAvailable":@(skin!=nil),
                    @"message":readyOK?@"就绪":[native unavailableReason],@"assets":assets});
    NSMutableData *buffer=[NSMutableData data];
    BOOL inputClosed=NO,finish=NO,usingNative=nativeOnly,nativePaused=NO;
    BOOL nativeYielding=NO,waitingForUU=NO;
    NSString *nativeMode=nil; NSInteger nativeSize=32;
    NSString *reportedRemote=@"";
    double lastGuard=0;
    while(!finish&&!stopRequested){
        @autoreleasepool {
            double now=CCNow();
            if(now-lastGuard>=1){
                if(write(lease.fileHandleForWriting.fileDescriptor,"H",1)!=1){
                    emit(@"fatal",@{@"ok":@NO,@"message":@"恢复保护进程连接中断，正在停止并还原。"});break;
                }
                lastGuard=now;
            }
            struct pollfd p={STDIN_FILENO,POLLIN|POLLHUP|POLLERR,0};
            int polled=poll(&p,1,skin&&!usingNative?[skin pollMilliseconds]:250);
            // Native mode must drain workspace launch/quit and wake notifications too.
            if(polled>0||waitingForUU||state.phase==CC_TRIAL||state.phase==CC_ACTIVE){
                NSEvent *event; int drained=0;
                // Bound per-tick event drain so high-frequency drag storms cannot starve GUI heartbeats.
                while(drained++<32&&(event=[NSApp nextEventMatchingMask:NSEventMaskAny untilDate:NSDate.distantPast inMode:NSDefaultRunLoopMode dequeue:YES]))
                    [NSApp sendEvent:event];
            }
            if(skin&&!usingNative&&(state.phase==CC_TRIAL||state.phase==CC_ACTIVE)){
                [skin tick];
                if(!skin.running){
                    state.phase=CC_FAILED; emit(@"error",@{@"ok":@NO,@"message":@"皮肤显示中断，已尝试恢复系统指针。"});
                }
            }
            if(polled<0&&errno!=EINTR)inputClosed=YES;
            if(polled>0){
                char incoming[4096]; ssize_t length=read(STDIN_FILENO,incoming,sizeof(incoming));
                if(length>0)[buffer appendBytes:incoming length:(NSUInteger)length];
                else if(length==0||(length<0&&errno!=EINTR))inputClosed=YES;
            }
            if(buffer.length>65536){inputClosed=YES;CCLog(@"Oversized IPC message rejected.");}
            CCDecision decision=cc_session_tick(&state,CCNow(),inputClosed);
            if(decision!=CC_CONTINUE){
                nativePaused=nativeYielding=waitingForUU=NO; reportedRemote=@"";
                [monitor invalidate];
                NSDictionary *r=restoreBoth(native,skin);
                state.phase=[r[@"ok"] boolValue]?CC_IDLE:CC_FAILED;
                NSMutableDictionary *info=[r mutableCopy]; info[@"reason"]=@(decision); emit(@"restored",info);
                if(decision==CC_ROLLBACK_DISCONNECTED||decision==CC_ROLLBACK_HEARTBEAT)finish=YES;
            }
            if(inputClosed){finish=YES;continue;}
            if(waitingForUU&&![monitor activeAtTime:CCNow()]){
                waitingForUU=NO;
                [monitor invalidate];
            }
            // Cancel unseen trials. The GUI may retry already confirmed settings
            // after the signal clears, never an unconfirmed manual activation.
            if(state.phase==CC_TRIAL&&[monitor activeAtTime:CCNow()]){
                NSDictionary *r=restoreBoth(native,skin);
                nativePaused=nativeYielding=NO;
                if([r[@"ok"] boolValue]){
                    state.phase=CC_IDLE;waitingForUU=YES;reportedRemote=@"uu-remote";emitDeferred();
                }else{
                    state.phase=CC_FAILED;reportedRemote=@"";
                    emitHandoffFailure(r,monitor);
                }
            }
            while(!finish){
                const void *nl=memchr(buffer.bytes,'\n',buffer.length); if(!nl)break;
                NSUInteger count=(const char*)nl-(const char*)buffer.bytes;
                NSData *line=[buffer subdataWithRange:NSMakeRange(0,count)];
                [buffer replaceBytesInRange:NSMakeRange(0,count+1) withBytes:NULL length:0];
                id request=[NSJSONSerialization JSONObjectWithData:line options:0 error:NULL];
                if(![request isKindOfClass:NSDictionary.class]||![request[@"cmd"] isKindOfClass:NSString.class]){
                    emit(@"error",@{@"ok":@NO,@"message":@"命令格式非法。"});continue;
                }
                NSString *cmd=request[@"cmd"]; now=CCNow();
                if([cmd isEqualToString:@"ping"]){
                    state.ui_heartbeat=now;
                    NSString *remote=waitingForUU||nativeYielding?@"uu-remote":(skin.remoteReason?:@"");
                    if([request[@"reportRemote"] boolValue]&&![remote isEqual:reportedRemote]){
                        reportedRemote=remote;
                        emit(@"remote",@{@"reason":remote});
                    }
                    continue;
                }
                if([cmd isEqualToString:@"screenshot-visibility"]){
                    BOOL ok=skin&&skin.running&&!usingNative&&[request[@"showInScreenshots"] isKindOfClass:NSNumber.class];
                    if(ok)skin.showInScreenshots=[request[@"showInScreenshots"] boolValue];
                    emit(@"screenshot-visibility",@{@"ok":@(ok)});
                    continue;
                }
                if([cmd isEqualToString:@"select-role"]&&skin&&!usingNative){
                    BOOL ok=[request[@"role"] isKindOfClass:NSString.class]&&[skin selectRole:request[@"role"]];
                    emit(@"selection",@{@"ok":@(ok)});continue;
                }
                if([cmd isEqualToString:@"status"]){
                    NSMutableDictionary *st=[(usingNative?[native status]:[skin status]) mutableCopy];
                    if(usingNative)st[@"paused"]=@(nativePaused);
                    st[@"remoteReason"]=waitingForUU||nativeYielding?@"uu-remote":(skin.remoteReason?:@"");
                    emit(@"status",st);continue;
                }
                if([cmd isEqualToString:@"pause"]||[cmd isEqualToString:@"resume"]){
                    BOOL wantPause=[cmd isEqualToString:@"pause"];
                    if(state.phase!=CC_ACTIVE&&state.phase!=CC_TRIAL){emit(@"paused",@{@"ok":@YES,@"paused":@NO});continue;}
                    if(usingNative){
                        NSDictionary *r=syncNative(native,monitor,wantPause,nativeMode,nativeSize,&nativeYielding,YES);
                        BOOL ok=!r||[r[@"ok"] boolValue];
                        if(!ok&&wantPause){
                            state.phase=CC_FAILED;nativeYielding=NO;reportedRemote=@"";
                            emitHandoffFailure(r,monitor);continue;
                        }
                        if(ok)nativePaused=wantPause;
                        emit(@"paused",@{@"ok":@(ok),@"paused":@(nativePaused),@"backend":@"native",
                             @"message":ok?@"":(r[@"message"]?:@"指针切换未完成")});
                    }else if(skin){
                        NSDictionary *r=[skin applyPaused:wantPause];
                        emit(@"paused",@{@"ok":r[@"ok"],@"paused":r[@"paused"],@"backend":@"screen-skin",@"message":![r[@"ok"] boolValue]?@"指针尚未释放，正在重试":(wantPause?@"已临时暂停，恢复原指针":@"已恢复猫猫指针")});
                    }
                    continue;
                }
                if([cmd isEqualToString:@"reapply"]){
                    if(usingNative&&state.phase==CC_ACTIVE&&!nativePaused&&native.running&&![monitor refreshAtTime:now])
                        emit(@"reapplied",[native reapplyIfNeeded]);
                    else emit(@"reapplied",@{@"ok":@YES,@"reapplied":@NO});
                    continue;
                }
                if([cmd isEqualToString:@"activate"]){
                    state.phase=CC_RECOVERING; nativePaused=nativeYielding=waitingForUU=NO; reportedRemote=@"";
                    NSDictionary *r=restoreBoth(native,skin);
                    if(![r[@"ok"] boolValue]){state.phase=CC_FAILED;emit(@"error",r);continue;}
                    state.phase=CC_IDLE;
                    if(![request[@"mode"] isKindOfClass:NSString.class]||![request[@"size"] isKindOfClass:NSNumber.class]){
                        emit(@"error",@{@"ok":@NO,@"message":@"缺少有效模式与尺寸。"});continue;
                    }
                    NSString *reqBackend=[request[@"backend"] isKindOfClass:NSString.class]?request[@"backend"]:nil;
                    BOOL wantNative=nativeOnly||[reqBackend isEqual:@"native"];
                    if(!nativeOnly&&[reqBackend isEqual:@"skin"])wantNative=NO;
                    usingNative=wantNative;
                    if([monitor refreshAtTime:CCNow()]){
                        waitingForUU=YES;reportedRemote=@"uu-remote";emitDeferred();continue;
                    }
                    if(wantNative){
                        nativeMode=request[@"mode"];nativeSize=[request[@"size"] integerValue];
                        r=[native applyMode:nativeMode pointSize:nativeSize monitor:monitor];
                    }else{
                        skin.showInScreenshots=[request[@"showInScreenshots"] isKindOfClass:NSNumber.class]&&[request[@"showInScreenshots"] boolValue];
                        r=[skin applyMode:request[@"mode"] pointSize:[request[@"size"] integerValue]];
                        if([r[@"ok"] boolValue]&&request[@"role"]){
                            if(![request[@"role"] isKindOfClass:NSString.class]||![skin selectRole:request[@"role"]]){
                                [skin restore]; r=@{@"ok":@NO,@"message":@"皮肤角色非法，已恢复。"};
                            }
                        }
                    }
                    if([r[@"code"] isEqual:@"uu-remote"]||([r[@"ok"] boolValue]&&[skin.remoteReason isEqual:@"uu-remote"])){
                        NSDictionary *restored=restoreBoth(native,skin);
                        if(![restored[@"ok"] boolValue]){state.phase=CC_FAILED;emit(@"error",restored);continue;}
                        waitingForUU=YES;reportedRemote=@"uu-remote";emitDeferred();continue;
                    }
                    if([r[@"ok"] boolValue]){
                        cc_session_begin(&state,CCNow());
                        NSMutableDictionary *out=[r mutableCopy]; out[@"deadline"]=@(state.trial_deadline);
                        emit(@"trial",out);
                    }else{
                        [monitor invalidate];
                        NSError *readError=nil; NSDictionary *pending=CCReadJournal(&readError);
                        state.phase=(pending||readError)?CC_FAILED:CC_IDLE;
                        emit(@"error",r);
                    }
                }else if([cmd isEqualToString:@"confirm"]){
                    if(waitingForUU){emitDeferred();continue;}
                    if(cc_session_confirm(&state,now))
                        emit(@"active",@{@"ok":@YES,@"backend":usingNative?@"native":@"screen-skin",@"message":@"猫猫指针已启用"});
                    else emit(@"error",@{@"ok":@NO,@"message":@"试用已超时，未保留；请重新启用。"});
                }else if([cmd isEqualToString:@"restore"]||[cmd isEqualToString:@"stop"]){
                    [monitor invalidate];
                    state.phase=CC_RECOVERING; nativePaused=nativeYielding=waitingForUU=NO; reportedRemote=@"";
                    NSDictionary *r=restoreBoth(native,skin);
                    state.phase=[r[@"ok"] boolValue]?CC_IDLE:CC_FAILED;
                    if([cmd isEqualToString:@"stop"]&&[r[@"ok"] boolValue]){emit(@"stopped",r);finish=YES;}
                    else emit(@"restored",r);
                }else emit(@"error",@{@"ok":@NO,@"message":@"未知命令。"});
            }
            // Consume stop/restore, expired leases and manual pause before any
            // automatic re-registration. A failed transition is not retried in a loop.
            if(!finish&&!stopRequested&&usingNative&&state.phase==CC_ACTIVE){
                NSDictionary *r=syncNative(native,monitor,nativePaused,nativeMode,nativeSize,&nativeYielding,NO);
                if(r&&![r[@"ok"] boolValue]){
                    nativeYielding=NO;reportedRemote=@"";
                    state.phase=CC_FAILED;
                    emitHandoffFailure(r,monitor);
                }
            }
        }
    }
    [monitor invalidate];
    NSDictionary *final=restoreBoth(native,skin);
    if(![final[@"ok"] boolValue])emit(@"fatal",final);
    close(lock); [lease.fileHandleForWriting closeFile];
    return [final[@"ok"] boolValue]?0:1;
}
int CCRunWorker(void){return runWorker(NO);}
int CCRunNativeWorker(void){return runWorker(YES);}
