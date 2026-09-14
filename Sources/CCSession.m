#import "CCSession.h"
#import "CCStorage.h"
#include <sys/file.h>
#include <fcntl.h>
#include <unistd.h>

static NSString *settingsPath(void){return [CCSupportPath() stringByAppendingPathComponent:@"session-settings.plist"];}
NSDictionary *CCSessionSettings(void){return [NSDictionary dictionaryWithContentsOfFile:settingsPath()]?:@{};}
BOOL CCSaveSessionSettings(NSDictionary *settings,NSError **error){
    if(!CCEnsureSupport(error))return NO;
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:settings format:NSPropertyListXMLFormat_v1_0 options:0 error:error];
    return data&&[data writeToFile:settingsPath() options:NSDataWritingAtomic error:error];
}
int CCLockGUI(void){
    if(!CCEnsureSupport(NULL))return -1;
    int fd=open([[CCSupportPath() stringByAppendingPathComponent:@"gui.lock"] fileSystemRepresentation],O_CREAT|O_RDWR|O_NOFOLLOW,0600);
    if(fd<0)return -1;
    fcntl(fd,F_SETFD,FD_CLOEXEC);
    if(flock(fd,LOCK_EX|LOCK_NB)){close(fd);return -1;}return fd;
}
static int launchctl(NSArray *arguments){
    NSTask*t=[NSTask new];t.executableURL=[NSURL fileURLWithPath:@"/bin/launchctl"];t.arguments=arguments;
    t.standardOutput=NSFileHandle.fileHandleWithNullDevice;t.standardError=NSFileHandle.fileHandleWithNullDevice;
    if(![t launchAndReturnError:NULL])return -1;[t waitUntilExit];return t.terminationStatus;
}
BOOL CCSetLoginAgent(BOOL enabled,NSError **error){
    NSString *label=@"org.local.CatCursorSafe.autostart";
    NSString *directory=[NSHomeDirectory() stringByAppendingPathComponent:@"Library/LaunchAgents"];
    NSString *path=[directory stringByAppendingPathComponent:[label stringByAppendingString:@".plist"]];
    NSString *domain=[NSString stringWithFormat:@"gui/%u",getuid()];
    NSString *service=[domain stringByAppendingFormat:@"/%@",label];
    if(!enabled){
        launchctl(@[@"bootout",service]);
        if([[NSFileManager defaultManager]fileExistsAtPath:path])return [[NSFileManager defaultManager]removeItemAtPath:path error:error];
        return YES;
    }
    NSString *app=NSBundle.mainBundle.bundlePath;
    if(![app hasPrefix:@"/Applications/"]&&![app hasPrefix:[NSHomeDirectory() stringByAppendingString:@"/Applications/"]]){
        if(error)*error=CCError(80,@"请先将猫猫指针拖入 Applications，再开启登录后自动使用。");return NO;
    }
    if(![[NSFileManager defaultManager]createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:error])return NO;
    NSDictionary *plist=@{@"Label":label,@"ProgramArguments":@[NSBundle.mainBundle.executablePath,@"--supervisor"],@"RunAtLoad":@YES,@"KeepAlive":@YES,@"ThrottleInterval":@10,@"LimitLoadToSessionType":@"Aqua",@"ProcessType":@"Background",@"AbandonProcessGroup":@YES};
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:plist format:NSPropertyListXMLFormat_v1_0 options:0 error:error];
    if(![data writeToFile:path options:NSDataWritingAtomic error:error])return NO;
    if(launchctl(@[@"print",service])==0)return YES;
    int result=launchctl(@[@"bootstrap",domain,path]);
    if(result&&error)*error=CCError(81,@"登录服务未能启动，请在系统设置的登录项中允许猫猫指针，然后重试。");return result==0;
}
int CCRunSupervisor(void){
    @autoreleasepool {
        // LaunchServices owns the UI lifetime; this agent never terminates unrelated processes.
        while(YES){@autoreleasepool {
            NSDictionary*s=CCSessionSettings();
            if([s[@"enabled"] boolValue]&&[s[@"login"] boolValue]&&CCIsConsoleSession()){
                int lock=CCLockGUI();
                if(lock>=0){close(lock);
                    NSTask*t=[NSTask new];t.executableURL=[NSURL fileURLWithPath:@"/usr/bin/open"];
                    t.arguments=@[@"-g",@"-j",@"-a",NSBundle.mainBundle.bundlePath,@"--args",@"--background"];
                    if([t launchAndReturnError:NULL])[t waitUntilExit];
                }
            }
        }[NSThread sleepForTimeInterval:5];}
    }
}
