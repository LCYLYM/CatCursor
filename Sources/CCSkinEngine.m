// Route 2B: System-cursor-layer Full-Frame 30 fps engine with 17-role frame-0 anti-flicker base.
// Position tracking runs 100% inside WindowServer (PRI 79) with zero overlay window, zero
// CGDisplayHideCursor, zero CGSMoveWindow, and zero CGWindowList polling. Frame animation streams
// pre-registered per-connection private cursors (setGlobally=false) via CGSSetRegisteredCursor.
#import "CCSkinEngine.h"
#import "CCNativeEngine.h"
#import "CCRemoteActivity.h"
#import <Carbon/Carbon.h>
#import <ImageIO/ImageIO.h>
#include <dlfcn.h>
#include <math.h>
#include <unistd.h>

typedef int (*CCConnFn)(void);
typedef CGError (*CCSetPropFn)(int,int,CFStringRef,CFTypeRef);
typedef void (*CCDockOverrideFn)(int,bool);
typedef CGError (*CCRegCursorFn)(int,char *,bool,bool,CGSize,CGPoint,NSUInteger,CGFloat,CFArrayRef,int *);
typedef CGError (*CCSetNamedFn)(int,char *,int *);
typedef CGError (*CCRemoveCursorFn)(int,char *,bool);
typedef CGError (*CCCopyNamedFn)(int,char *,CGSize *,CGPoint *,NSUInteger *,CGFloat *,CFArrayRef *);
typedef CGError (*CCCopyCoreFn)(int,int,CFArrayRef *,CGSize *,CGPoint *,NSUInteger *,CGFloat *);
typedef CGError (*CCSetCoreFn)(int,int);
typedef int (*CCSeedFn)(void);
typedef bool (*CCVisibleFn)(void);

static void *skyHandle(void){
    static void *h; static dispatch_once_t once;
    dispatch_once(&once,^{h=dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",RTLD_LAZY|RTLD_LOCAL);});
    return h;
}
static void *hiHandle(void){
    static void *h; static dispatch_once_t once;
    dispatch_once(&once,^{h=dlopen("/System/Library/Frameworks/ApplicationServices.framework/Frameworks/HIServices.framework/HIServices",RTLD_LAZY|RTLD_LOCAL);});
    return h;
}
static int mainConnectionID(void){
    static CCConnFn fn; static dispatch_once_t once;
    dispatch_once(&once,^{fn=dlsym(skyHandle(),"CGSMainConnectionID");});
    return fn?fn():0;
}
static BOOL setBackgroundCursorOverride(BOOL enabled,CGError *outErr){
    static CCSetPropFn setProp; static CCDockOverrideFn dockOverride; static dispatch_once_t once;
    dispatch_once(&once,^{
        setProp=dlsym(skyHandle(),"CGSSetConnectionProperty");
        dockOverride=dlsym(skyHandle(),"CGSSetDockCursorOverride");
    });
    int cid=mainConnectionID();
    if(!cid||!setProp){if(outErr)*outErr=kCGErrorInvalidConnection;return NO;}
    CGError err=setProp(cid,cid,CFSTR("SetsCursorInBackground"),enabled?kCFBooleanTrue:kCFBooleanFalse);
    if(outErr)*outErr=err;
    BOOL ok=(err==kCGErrorSuccess);
    if(dockOverride&&(ok||!enabled))dockOverride(cid,enabled);
    return ok;
}
static BOOL registerPrivateFrame(NSString *name,CGSize size,CGPoint hot,CGImageRef img1x,CGImageRef img2x,CGError *outErr){
    static CCRegCursorFn fn; static dispatch_once_t once;
    dispatch_once(&once,^{fn=dlsym(skyHandle(),"CGSRegisterCursorWithImages");});
    int cid=mainConnectionID();
    if(!cid||!fn||!name.length||(!img1x&&!img2x)){if(outErr)*outErr=kCGErrorIllegalArgument;return NO;}
    NSMutableArray *imgs=[NSMutableArray arrayWithCapacity:2];
    if(img1x)[imgs addObject:(__bridge id)img1x];
    if(img2x)[imgs addObject:(__bridge id)img2x];
    int seed=0;
    CGError err=fn(cid,(char *)name.UTF8String,false,false,size,hot,1,1.0/30.0,(__bridge CFArrayRef)imgs,&seed);
    if(outErr)*outErr=err;
    return err==kCGErrorSuccess;
}
static BOOL updateGlobalSystemSlot(NSString *name,CGSize size,CGPoint hot,CGImageRef img1x,CGImageRef img2x,BOOL instantly,CGError *outErr,int *outSeed){
    static CCRegCursorFn fn; static dispatch_once_t once;
    dispatch_once(&once,^{fn=dlsym(skyHandle(),"CGSRegisterCursorWithImages");});
    int cid=mainConnectionID();
    if(!cid||!fn||!name.length||(!img1x&&!img2x)){if(outErr)*outErr=kCGErrorIllegalArgument;return NO;}
    NSMutableArray *imgs=[NSMutableArray arrayWithCapacity:2];
    if(img1x)[imgs addObject:(__bridge id)img1x];
    if(img2x)[imgs addObject:(__bridge id)img2x];
    int seed=-1;
    CGError err=fn(cid,(char *)name.UTF8String,true,(bool)instantly,size,hot,1,1.0/30.0,(__bridge CFArrayRef)imgs,&seed);
    if(outErr)*outErr=err;
    if(outSeed)*outSeed=seed;
    return err==kCGErrorSuccess;
}
static BOOL activatePrivateFrame(NSString *name,CGError *outErr,int *outSeed){
    static CCSetNamedFn fn; static dispatch_once_t once;
    dispatch_once(&once,^{fn=dlsym(skyHandle(),"CGSSetRegisteredCursor");});
    int cid=mainConnectionID();
    if(!cid||!fn||!name.length){if(outErr)*outErr=kCGErrorIllegalArgument;return NO;}
    int seed=-1;
    CGError err=fn(cid,(char *)name.UTF8String,&seed);
    if(outErr)*outErr=err;
    if(outSeed)*outSeed=seed;
    return err==kCGErrorSuccess;
}
static void removePrivateFrame(NSString *name){
    static CCRemoveCursorFn fn; static dispatch_once_t once;
    dispatch_once(&once,^{fn=dlsym(skyHandle(),"CGSRemoveRegisteredCursor");});
    int cid=mainConnectionID();
    if(cid&&fn&&name.length)fn(cid,(char *)name.UTF8String,false);
}
static void restoreArrowCursor(void){
    static CCSetCoreFn fn; static dispatch_once_t once;
    dispatch_once(&once,^{fn=dlsym(hiHandle(),"CoreCursorSet");});
    int cid=mainConnectionID();
    if(cid&&fn)fn(cid,0);
}
static int currentSeedValue(void){
    static CCSeedFn fn; static dispatch_once_t once;
    dispatch_once(&once,^{fn=dlsym(skyHandle(),"CGSCurrentCursorSeed");});
    return fn?fn():-1;
}
static BOOL cursorVisibleValue(void){
    static CCVisibleFn fn; static dispatch_once_t once;
    dispatch_once(&once,^{fn=dlsym(skyHandle(),"CGCursorIsVisible");});
    return fn?fn():YES;
}
static BOOL privateCursorAPIAvailable(void){
    void *s=skyHandle();
    return s&&dlsym(s,"CGSMainConnectionID")&&dlsym(s,"CGSSetConnectionProperty")&&
           dlsym(s,"CGSRegisterCursorWithImages")&&dlsym(s,"CGSSetRegisteredCursor")&&
           dlsym(s,"CGSRemoveRegisteredCursor")&&dlsym(s,"CGSCurrentCursorSeed");
}

// Compare only cursor artwork pixels, never screen contents or other apps.
static NSData *cursorPixels(CGImageRef image,size_t side){
    if(!image||!side||side>256)return nil;
    NSMutableData *pixels=[NSMutableData dataWithLength:side*side*4];
    CGColorSpaceRef cs=CGColorSpaceCreateDeviceRGB();
    CGContextRef c=CGBitmapContextCreate(pixels.mutableBytes,side,side,8,side*4,cs,
                                         (CGBitmapInfo)(kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big));
    CGColorSpaceRelease(cs);
    if(!c)return nil;
    CGContextSetInterpolationQuality(c,kCGInterpolationMedium);
    CGContextDrawImage(c,CGRectMake(0,0,side,side),image);
    CGContextRelease(c);
    return pixels;
}
static NSString *fingerprint(CGImageRef image){
    NSData *pixels=cursorPixels(image,32);
    return pixels?CCSHA256(pixels):nil;
}
static CGImageRef cursorImage(NSCursor *cursor){
    return [cursor.image CGImageForProposedRect:NULL context:nil hints:nil];
}
static NSCursor *systemCursor(void){
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    return NSCursor.currentSystemCursor;
#pragma clang diagnostic pop
}
static BOOL isScreenshotApp(NSRunningApplication *a){
    return [(a.bundleIdentifier?:@"") isEqual:@"com.apple.screencaptureui"];
}

enum { CCSkinWakeSubtype = 0x4343 };

@interface CCSkinEngine ()
@property(nonatomic,strong) CCRemoteActivity *remote;
@property(nonatomic,strong) CCNativeEngine *nativeBase;
@property(nonatomic,strong) id pointerMonitor;
@property(nonatomic,strong) NSDictionary<NSString *,NSDictionary *> *roles;
@property(nonatomic,strong) NSDictionary<NSString *,NSNumber *> *roleIndices;
@property(nonatomic,strong) NSMutableDictionary<NSString *,NSArray<NSString *> *> *roleFrameNames;
@property(nonatomic,strong) NSMutableDictionary<NSString *,NSArray<NSString *> *> *roleFrameHashes;
@property(nonatomic,strong) NSMutableDictionary<NSString *,NSArray<NSString *> *> *roleFrameHashes1x;
@property(nonatomic,strong) NSMutableDictionary<NSString *,NSArray *> *roleFrameImages1x;
@property(nonatomic,strong) NSMutableDictionary<NSString *,NSArray *> *roleFrameImages2x;
@property(nonatomic,strong) NSMutableDictionary<NSString *,NSArray<NSString *> *> *roleInstalledSlots;
@property(nonatomic,strong) NSMutableSet<NSString *> *installedSlotsSet;
@property(nonatomic,strong) NSMutableArray<NSString *> *pinnedHotSlots;
@property(nonatomic,strong) NSMutableDictionary<NSString *,NSMutableSet<NSString *> *> *installedSlotTemplateSlots;
@property(nonatomic,strong) NSMutableDictionary<NSString *,NSMutableSet<NSString *> *> *directSlotWrittenSlots;
@property(nonatomic,strong) NSMutableDictionary<NSString *,NSNumber *> *lastSlotFrameByRole;
@property(nonatomic,strong) NSMutableDictionary<NSString *,NSNumber *> *roleLastActiveAt;
@property(nonatomic,strong) NSMutableDictionary<NSString *,NSNumber *> *roleSavedStarted;
@property(nonatomic,strong) NSMutableDictionary<NSString *,NSString *> *ownFrameRoles;
@property(nonatomic,strong) NSMutableSet<NSString *> *ownNonZeroFrameHashes;
@property(nonatomic,strong) NSMutableArray<NSString *> *registeredPrivateNames;
@property(nonatomic,strong) NSMutableDictionary<NSString *,NSString *> *templates;
@property(nonatomic,strong) NSMutableSet<NSString *> *seenRoles;
@property(nonatomic,copy) NSArray<NSString *> *observedDirectSlots;
@property(nonatomic,copy) NSString *mode,*role,*forcedRole,*lastAppliedForcedRole,*lastFingerprint,*yieldReason,*remoteReason,*lastActivatedName,*lastStartFailStage,*directSlotFailedRole,*lastRestoreError,*lastObservedSlotName,*deferredAttemptedRole;
@property(nonatomic,strong) NSDictionary *completedDeferredSelection;
@property(nonatomic) NSInteger pointSize,frame,pinnedSlotLastFrame;
@property(nonatomic) double started,nextFrame,lastRecognition,recognitionRetryAt,postWriteVerifyAt,pushRetryAt,lastPushAt,overrideCountedPushAt,commitPushedAt;
@property(nonatomic) double yieldUntil,streamBackoffUntil,directSlotFallbackUntil,overrideBurstWindowStart,lastTick,tickGapMax,tickWorkMax;
@property(nonatomic) NSPoint lastPushMouseLocation;
@property(nonatomic) int appliedSeed,recognizedSeed,commitBaseSeed,lastSetOutSeed,lastAfterSeed;
@property(nonatomic) CGError lastBgError,lastRegisterError,lastActivateError;
@property(nonatomic) BOOL running,paused,yielding,backgroundEnabled,externalScreenshot,pointerEventSincePush,pendingCommit,directSlotActive;
@property(nonatomic) BOOL needsBackgroundRefresh,needsNativeReapply,hasAppliedFrame,recognized,wakePosted,baseRestoredDuringYield,nativeBaseNeedsRestore;
@property(nonatomic) BOOL pinnedSlotCovered,pinnedVerifyAfterNextWrite,hasIndexedAutoSlotTemplates,pendingForcedRoleSync,activationPending,deferredCommitAwaitingFirstFrame,deferredWasActivation;
@property(nonatomic) NSUInteger renderedFrames,frameSwitches,directSlotUpdates,recognitionReads,tickSamples,consecutiveStreamFailures,overrideBurstCount;
@end

@implementation CCSkinEngine {
    NSUInteger _tickGaps[128];
}
- (BOOL)available{return privateCursorAPIAvailable()&&self.nativeBase.available;}
- (BOOL)selectionQueued{return self.pendingForcedRoleSync;}
- (BOOL)activationDeferred{return self.activationPending;}
- (NSDictionary *)consumeDeferredSelectionResult{
    NSDictionary *res=self.completedDeferredSelection;
    self.completedDeferredSelection=nil;
    return res;
}
- (void)armPostWriteVerifyAt:(double)deadline{
    if(deadline>0&&(!self.postWriteVerifyAt||deadline<self.postWriteVerifyAt))self.postWriteVerifyAt=deadline;
}
- (NSString *)unavailableReason{
    if(!self.nativeBase.available)return self.nativeBase.unavailableReason?:@"当前系统不支持系统光标层接口。";
    return privateCursorAPIAvailable()?@"":@"当前系统未提供私有系统光标流接口。";
}
- (instancetype)init{return [self initWithRemoteActivity:[CCRemoteActivity new]];}
- (instancetype)initWithRemoteActivity:(CCRemoteActivity *)remote{
    return [self initWithRemoteActivity:remote nativeEngine:[CCNativeEngine new]];
}
- (instancetype)initWithRemoteActivity:(CCRemoteActivity *)remote nativeEngine:(CCNativeEngine *)native{
    self=[super init];
    if(self){
        self.remote=remote;
        self.nativeBase=native?:[CCNativeEngine new];
        self.templates=[NSMutableDictionary dictionary];
        self.roleFrameNames=[NSMutableDictionary dictionary];
        self.roleFrameHashes=[NSMutableDictionary dictionary];
        self.roleFrameHashes1x=[NSMutableDictionary dictionary];
        self.roleFrameImages1x=[NSMutableDictionary dictionary];
        self.roleFrameImages2x=[NSMutableDictionary dictionary];
        self.roleInstalledSlots=[NSMutableDictionary dictionary];
        self.installedSlotsSet=[NSMutableSet set];
        self.pinnedHotSlots=[NSMutableArray array];
        self.installedSlotTemplateSlots=[NSMutableDictionary dictionary];
        self.directSlotWrittenSlots=[NSMutableDictionary dictionary];
        self.lastSlotFrameByRole=[NSMutableDictionary dictionary];
        self.roleLastActiveAt=[NSMutableDictionary dictionary];
        self.roleSavedStarted=[NSMutableDictionary dictionary];
        self.ownFrameRoles=[NSMutableDictionary dictionary];
        self.ownNonZeroFrameHashes=[NSMutableSet set];
        self.registeredPrivateNames=[NSMutableArray array];
        self.seenRoles=[NSMutableSet set];
        self.frame=-1;
        self.pinnedSlotLastFrame=-1;
        self.pinnedSlotCovered=YES;
        self.appliedSeed=-1;
        self.recognizedSeed=-1;
        self.commitBaseSeed=-1;
        self.lastSetOutSeed=-1;
        self.lastAfterSeed=-1;
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(screenChanged:) name:NSApplicationDidChangeScreenParametersNotification object:nil];
        NSNotificationCenter *wc=NSWorkspace.sharedWorkspace.notificationCenter;
        [wc addObserver:self selector:@selector(workspaceAppLaunched:) name:NSWorkspaceDidLaunchApplicationNotification object:nil];
        [wc addObserver:self selector:@selector(workspaceAppTerminated:) name:NSWorkspaceDidTerminateApplicationNotification object:nil];
        [wc addObserver:self selector:@selector(workspaceContextChanged:) name:NSWorkspaceDidActivateApplicationNotification object:nil];
        [wc addObserver:self selector:@selector(workspaceContextChanged:) name:NSWorkspaceDidUnhideApplicationNotification object:nil];
        [wc addObserver:self selector:@selector(workspaceContextChanged:) name:NSWorkspaceActiveSpaceDidChangeNotification object:nil];
        [wc addObserver:self selector:@selector(workspaceContextChanged:) name:NSWorkspaceDidWakeNotification object:nil];
    }
    return self;
}

// Clean single-line OS-boundary hooks (overridable in offline regression tests, zero test code in release).
- (BOOL)applyBackgroundCursor:(BOOL)enabled{
    CGError err=kCGErrorSuccess;
    BOOL ok=setBackgroundCursorOverride(enabled,&err);
    self.lastBgError=err;
    return ok;
}
- (BOOL)isSystemCursorVisible{return cursorVisibleValue();}
- (BOOL)isSecureInputEnabled{return IsSecureEventInputEnabled();}
- (BOOL)isConsoleSession{return CCIsConsoleSession();}
- (NSDictionary *)loadManifest:(NSError **)error{return CCLoadManifest(error);}
- (int)currentCursorSeed{return currentSeedValue();}
- (NSCursor *)currentSystemCursorObject{return systemCursor();}
- (BOOL)registerPrivateCursorNamed:(NSString *)name size:(CGSize)size hotSpot:(CGPoint)hot image1x:(CGImageRef)img1x image2x:(CGImageRef)img2x{
    CGError err=kCGErrorSuccess;
    BOOL ok=registerPrivateFrame(name,size,hot,img1x,img2x,&err);
    self.lastRegisterError=err;
    return ok;
}
- (BOOL)updateSystemSlotNamed:(NSString *)name size:(CGSize)size hotSpot:(CGPoint)hot image1x:(CGImageRef)img1x image2x:(CGImageRef)img2x instantly:(BOOL)instantly{
    CGError err=kCGErrorSuccess; int outSeed=-1;
    BOOL ok=updateGlobalSystemSlot(name,size,hot,img1x,img2x,instantly,&err,&outSeed);
    self.lastActivateError=err;
    if(instantly)self.lastSetOutSeed=outSeed;
    return ok;
}
- (BOOL)activateRegisteredCursorNamed:(NSString *)name{
    CGError err=kCGErrorSuccess; int outSeed=-1;
    BOOL ok=activatePrivateFrame(name,&err,&outSeed);
    self.lastActivateError=err;
    self.lastSetOutSeed=outSeed;
    return ok;
}
- (void)removePrivateCursorNamed:(NSString *)name{removePrivateFrame(name);}
- (void)restoreSystemArrowCursor{restoreArrowCursor();}
- (NSPoint)currentMouseLocation{return NSEvent.mouseLocation;}
- (BOOL)waitForPendingCommitUpToMs:(int)maxMs{
    if(!self.pendingCommit)return YES;
    int cur=[self currentCursorSeed];
    for(int i=0;i<maxMs&&cur==self.commitBaseSeed;i++){
        usleep(1000);
        cur=[self currentCursorSeed];
    }
    self.lastAfterSeed=cur;
    if(cur!=self.commitBaseSeed&&cur!=-1){
        self.pendingCommit=NO;
        self.consecutiveStreamFailures=0;
        self.appliedSeed=cur;
        self.recognizedSeed=cur;
        if(self.deferredCommitAwaitingFirstFrame)[self completeDeferredCommitSuccess];
        return YES;
    }
    return NO;
}

- (void)postWakeEventIfNeeded{
    if(self.wakePosted)return;
    self.wakePosted=YES;
    NSEvent *wake=[NSEvent otherEventWithType:NSEventTypeApplicationDefined
                                     location:NSZeroPoint modifierFlags:0 timestamp:0
                                 windowNumber:0 context:nil subtype:CCSkinWakeSubtype data1:0 data2:0];
    if(wake)[NSApp postEvent:wake atStart:YES];
}
- (void)installPointerMonitor{
    if(self.pointerMonitor)return;
    // Read-only seed change wakeup only (allows 1-frame static roles to wake in <1ms on role transition
    // while keeping idle wakeup rate at <=4/s with zero window ops or IPC during steady motion).
    NSEventMask mask=NSEventMaskMouseMoved|NSEventMaskLeftMouseDown|NSEventMaskLeftMouseUp|
        NSEventMaskRightMouseDown|NSEventMaskRightMouseUp|NSEventMaskOtherMouseDown|
        NSEventMaskOtherMouseUp|NSEventMaskLeftMouseDragged|NSEventMaskRightMouseDragged|
        NSEventMaskOtherMouseDragged|NSEventMaskScrollWheel;
    __weak CCSkinEngine *weakSelf=self;
    self.pointerMonitor=[NSEvent addGlobalMonitorForEventsMatchingMask:mask handler:^(NSEvent *event){
        (void)event;
        [weakSelf handlePointerEvent];
    }];
}
- (void)removePointerMonitor{
    if(self.pointerMonitor)[NSEvent removeMonitor:self.pointerMonitor];
    self.pointerMonitor=nil;
}
- (void)handlePointerEvent{
    if(!self.running||self.paused||self.remoteReason||self.yielding||[self isSecureInputEnabled])return;
    self.pointerEventSincePush=YES;
    double now=CCNow();
    if(self.streamBackoffUntil>now)return;
    if(self.recognitionRetryAt>now||self.pushRetryAt>now)return;
    int seed=[self currentCursorSeed];
    if(self.pendingCommit&&seed==self.commitBaseSeed&&(now-self.commitPushedAt<0.015))return;
    if(seed!=-1&&(!self.hasAppliedFrame||seed!=self.appliedSeed))[self postWakeEventIfNeeded];
}
- (void)workspaceAppLaunched:(NSNotification *)n{
    NSRunningApplication *app=n.userInfo[NSWorkspaceApplicationKey];
    if(isScreenshotApp(app)){
        self.externalScreenshot=YES;
        if(self.running&&!self.showInScreenshots)[self postWakeEventIfNeeded];
    }
}
- (void)workspaceAppTerminated:(NSNotification *)n{
    NSRunningApplication *app=n.userInfo[NSWorkspaceApplicationKey];
    if(isScreenshotApp(app)){
        BOOL stillRunning=NO;
        for(NSRunningApplication *a in NSWorkspace.sharedWorkspace.runningApplications)
            if(isScreenshotApp(a)&&!a.isTerminated){stillRunning=YES;break;}
        if(!stillRunning){
            self.externalScreenshot=NO;
            self.yieldUntil=0;
            self.needsBackgroundRefresh=YES;
            if(self.running)[self postWakeEventIfNeeded];
        }
    }
}
- (void)workspaceContextChanged:(NSNotification *)n{
    if(!self.running)return;
    self.needsBackgroundRefresh=YES;
    if([n.name isEqual:NSWorkspaceDidWakeNotification]){
        self.needsNativeReapply=YES;
        [self unregisterAllPrivateFrames];
        self.lastFingerprint=nil;
        self.recognizedSeed=-1;
        self.recognitionRetryAt=0;
        self.pushRetryAt=0;
    }
    if(self.streamBackoffUntil>0){
        self.streamBackoffUntil=0;
        self.consecutiveStreamFailures=0;
        self.overrideBurstCount=0;
        self.overrideBurstWindowStart=0;
        self.pointerEventSincePush=NO;
        self.lastFingerprint=nil;
        self.recognizedSeed=-1;
        self.recognitionRetryAt=0;
        self.pushRetryAt=0;
    }
    [self postWakeEventIfNeeded];
}
- (void)screenChanged:(NSNotification *)n{
    self.needsNativeReapply=YES;
    [self workspaceContextChanged:n];
}
- (void)addCursor:(NSCursor *)cursor role:(NSString *)role{
    NSString *key=fingerprint(cursorImage(cursor));
    if(key)self.templates[key]=role;
}
- (void)indexSlotTemplates:(NSArray *)roles onlySlots:(NSSet<NSString *> *)onlySlots recordInstalled:(BOOL)recordInstalled{
    int cid=mainConnectionID();
    CCCopyCoreFn copyCore=dlsym(hiHandle(),"CoreCursorCopyImages");
    CCCopyNamedFn copyNamed=dlsym(skyHandle(),"CGSCopyRegisteredCursorImages");
    if(!cid)return;
    NSUInteger recorded=0;
    for(NSDictionary *role in roles){
        NSString *rid=role[@"id"];
        for(NSString *name in role[@"macIdentifiers"]){
            if(onlySlots&&![onlySlots containsObject:name])continue;
            if([name hasSuffix:@"XOR"]||[name hasSuffix:@"Ctx"])continue;
            CFArrayRef raw=NULL; CGSize size={0}; CGPoint hot={0}; NSUInteger frames=0; CGFloat duration=0; CGError e=kCGErrorFailure;
            if(recordInstalled){
                if(copyNamed)e=copyNamed(cid,(char *)name.UTF8String,&size,&hot,&frames,&duration,&raw);
                if((e!=0||!raw)&&[name hasPrefix:@"com.apple.cursor."]&&copyCore){
                    if(raw){CFRelease(raw);raw=NULL;}
                    e=copyCore(cid,name.pathExtension.intValue,&raw,&size,&hot,&frames,&duration);
                }
            }else if([name hasPrefix:@"com.apple.cursor."]&&copyCore){
                e=copyCore(cid,name.pathExtension.intValue,&raw,&size,&hot,&frames,&duration);
            }else if([name hasPrefix:@"com.apple.coregraphics."]&&copyNamed){
                e=copyNamed(cid,(char *)name.UTF8String,&size,&hot,&frames,&duration,&raw);
            }
            if(e==0&&raw){
                for(id obj in (__bridge NSArray *)raw){
                    if(CFGetTypeID((__bridge CFTypeRef)obj)!=CGImageGetTypeID()||!frames)continue;
                    CGImageRef sheet=(__bridge CGImageRef)obj;
                    size_t height=CGImageGetHeight(sheet)/frames;
                    if(!height)continue;
                    for(NSUInteger i=0;i<frames&&i<24;i++){
                        CGImageRef im=CGImageCreateWithImageInRect(sheet,CGRectMake(0,(CGFloat)(i*height),(CGFloat)CGImageGetWidth(sheet),(CGFloat)height));
                        NSString *key=fingerprint(im);
                        BOOL polluted=recordInstalled&&([self.ownNonZeroFrameHashes containsObject:key]||(self.ownFrameRoles[key]&&![self.ownFrameRoles[key] isEqual:rid]));
                        if(key&&!polluted){
                            self.templates[key]=rid;
                            if(recordInstalled){
                                NSMutableSet<NSString *> *set=self.installedSlotTemplateSlots[key]?:[NSMutableSet set];
                                [set addObject:name];
                                self.installedSlotTemplateSlots[key]=set;
                                recorded++;
                            }
                        }
                        if(im)CGImageRelease(im);
                    }
                }
            }
            if(raw)CFRelease(raw);
        }
    }
    if(recordInstalled&&recorded>0)self.hasIndexedAutoSlotTemplates=YES;
}
- (void)indexInstalledSlotTemplates:(NSArray *)roles{
    if(!self.installedSlotsSet.count)return;
    [self indexSlotTemplates:roles onlySlots:self.installedSlotsSet recordInstalled:YES];
}
- (void)indexSlotTemplates:(NSArray *)roles{
    [self indexSlotTemplates:roles onlySlots:nil recordInstalled:NO];
}
- (void)loadTemplates:(NSArray *)roles{
    [self.templates removeAllObjects];
    [self.installedSlotTemplateSlots removeAllObjects];
    self.hasIndexedAutoSlotTemplates=NO;
    [self indexSlotTemplates:roles onlySlots:nil recordInstalled:NO];
    [self addCursor:NSCursor.arrowCursor role:@"normal"];
    [self addCursor:NSCursor.contextualMenuCursor role:@"normal"];
    [self addCursor:NSCursor.IBeamCursor role:@"text"];
    [self addCursor:NSCursor.IBeamCursorForVerticalLayout role:@"text"];
    [self addCursor:NSCursor.pointingHandCursor role:@"link"];
    [self addCursor:NSCursor.crosshairCursor role:@"precision"];
    [self addCursor:NSCursor.operationNotAllowedCursor role:@"unavailable"];
    [self addCursor:NSCursor.resizeLeftRightCursor role:@"horizontal"];
    [self addCursor:NSCursor.resizeLeftCursor role:@"horizontal"];
    [self addCursor:NSCursor.resizeRightCursor role:@"horizontal"];
    [self addCursor:NSCursor.resizeUpDownCursor role:@"vertical"];
    [self addCursor:NSCursor.resizeUpCursor role:@"vertical"];
    [self addCursor:NSCursor.resizeDownCursor role:@"vertical"];
    [self addCursor:NSCursor.openHandCursor role:@"move"];
    [self addCursor:NSCursor.closedHandCursor role:@"move"];
    [self addCursor:NSCursor.dragCopyCursor role:@"alternate"];
    [self addCursor:NSCursor.dragLinkCursor role:@"alternate"];
    if(@available(macOS 15.0, *)){
        [self addCursor:NSCursor.columnResizeCursor role:@"horizontal"];
        [self addCursor:NSCursor.rowResizeCursor role:@"vertical"];
        NSCursorFrameResizeDirections dirs[3]={NSCursorFrameResizeDirectionsAll,NSCursorFrameResizeDirectionsInward,NSCursorFrameResizeDirectionsOutward};
        for(int i=0;i<3;i++){
            [self addCursor:[NSCursor frameResizeCursorFromPosition:NSCursorFrameResizePositionTop inDirections:dirs[i]] role:@"vertical"];
            [self addCursor:[NSCursor frameResizeCursorFromPosition:NSCursorFrameResizePositionBottom inDirections:dirs[i]] role:@"vertical"];
            [self addCursor:[NSCursor frameResizeCursorFromPosition:NSCursorFrameResizePositionLeft inDirections:dirs[i]] role:@"horizontal"];
            [self addCursor:[NSCursor frameResizeCursorFromPosition:NSCursorFrameResizePositionRight inDirections:dirs[i]] role:@"horizontal"];
            [self addCursor:[NSCursor frameResizeCursorFromPosition:NSCursorFrameResizePositionTopLeft inDirections:dirs[i]] role:@"diagonal1"];
            [self addCursor:[NSCursor frameResizeCursorFromPosition:NSCursorFrameResizePositionBottomRight inDirections:dirs[i]] role:@"diagonal1"];
            [self addCursor:[NSCursor frameResizeCursorFromPosition:NSCursorFrameResizePositionTopRight inDirections:dirs[i]] role:@"diagonal2"];
            [self addCursor:[NSCursor frameResizeCursorFromPosition:NSCursorFrameResizePositionBottomLeft inDirections:dirs[i]] role:@"diagonal2"];
        }
    }
}
- (void)rebuildInstalledSlotMap{
    [self.roleInstalledSlots removeAllObjects];
    [self.installedSlotsSet removeAllObjects];
    [self.pinnedHotSlots removeAllObjects];
    for(NSString *name in ([self.nativeBase installedSlotNames]?:@[])){
        if([name hasSuffix:@"XOR"]||[name hasSuffix:@"Ctx"])continue;
        [self.installedSlotsSet addObject:name];
    }
    if(!self.installedSlotsSet.count)return;
    for(NSString *rid in self.roles){
        NSDictionary *role=self.roles[rid];
        NSMutableArray<NSString *> *slots=[NSMutableArray array];
        for(NSString *name in role[@"macIdentifiers"]){
            if([self.installedSlotsSet containsObject:name])[slots addObject:name];
        }
        if(slots.count)self.roleInstalledSlots[rid]=[slots copy];
    }
    NSArray<NSString *> *hotOrder=@[
        @"com.apple.coregraphics.ArrowS",@"com.apple.coregraphics.Arrow",@"com.apple.cursor.0",
        @"com.apple.coregraphics.IBeamS",@"com.apple.coregraphics.IBeam",@"com.apple.cursor.1",
        @"com.apple.coregraphics.PointingHand",@"com.apple.cursor.13",@"com.apple.cursor.2"
    ];
    for(NSString *name in hotOrder)if([self.installedSlotsSet containsObject:name])[self.pinnedHotSlots addObject:name];
}
- (BOOL)hash:(NSString *)key matchesRole:(NSString *)rid frame:(NSInteger)frameIdx{
    if(!key.length||!rid.length||frameIdx<0)return NO;
    NSArray<NSString *> *h2=self.roleFrameHashes[rid];
    if((NSUInteger)frameIdx<h2.count&&[h2[(NSUInteger)frameIdx] isEqual:key])return YES;
    NSArray<NSString *> *h1=self.roleFrameHashes1x[rid];
    if((NSUInteger)frameIdx<h1.count&&[h1[(NSUInteger)frameIdx] isEqual:key])return YES;
    return NO;
}
- (NSArray<NSString *> *)directSlotsForObservedHash:(NSString *)key role:(NSString *)rid{
    if(!key.length||!rid.length)return nil;
    NSArray<NSString *> *roleSlots=self.roleInstalledSlots[rid];
    if(!roleSlots.count)return nil;
    NSSet<NSString *> *instSlots=self.installedSlotTemplateSlots[key];
    NSSet<NSString *> *writtenSlots=self.directSlotWrittenSlots[key];
    if(!instSlots.count&&!writtenSlots.count)return nil;
    NSMutableArray<NSString *> *matched=[NSMutableArray arrayWithCapacity:roleSlots.count];
    for(NSString *slot in roleSlots){
        if([instSlots containsObject:slot]||[writtenSlots containsObject:slot])[matched addObject:slot];
    }
    return matched.count?[matched copy]:nil;
}
- (NSArray<NSString *> *)targetDirectSlotsForCurrentState{
    if(self.directSlotFailedRole&&[self.directSlotFailedRole isEqual:self.role]&&CCNow()<self.directSlotFallbackUntil)return nil;
    if(self.forcedRole)return (self.pinnedSlotCovered&&self.pinnedHotSlots.count)?[self.pinnedHotSlots copy]:nil;
    if(!self.recognized)return nil;
    return self.observedDirectSlots.count?self.observedDirectSlots:nil;
}
- (void)switchToRole:(NSString *)targetRole atTime:(double)now resumeFromSlot:(BOOL)resumeFromSlot{
    if(!targetRole.length||[targetRole isEqual:self.role])return;
    if(self.role.length&&self.started>0){
        self.roleLastActiveAt[self.role]=@(now);
        self.roleSavedStarted[self.role]=@(self.started);
    }
    self.directSlotFailedRole=nil;
    self.directSlotFallbackUntil=0;
    self.role=targetRole;
    NSNumber *prevAt=self.roleLastActiveAt[targetRole];
    NSNumber *savedStart=self.roleSavedStarted[targetRole];
    NSNumber *lastSlotFrame=self.lastSlotFrameByRole[targetRole];
    NSDictionary *variant=self.roles[targetRole][@"variants"][self.mode];
    NSInteger count=[variant[@"frames"] integerValue];
    double duration=[variant[@"secondsPerFrame"] doubleValue];
    if(prevAt&&savedStart&&(now-prevAt.doubleValue<0.5)){
        self.started=savedStart.doubleValue;
    }else if(resumeFromSlot&&lastSlotFrame&&count>1&&duration>0){
        NSInteger nextIdx=(lastSlotFrame.integerValue+1)%count;
        self.started=now-((double)nextIdx+0.01)*duration;
    }else{
        self.started=now;
    }
    self.frame=-1;
}
- (void)clearFrameImageCache{
    [self.roleFrameImages1x removeAllObjects];
    [self.roleFrameImages2x removeAllObjects];
    [self.roleFrameHashes removeAllObjects];
    [self.roleFrameHashes1x removeAllObjects];
    [self.ownFrameRoles removeAllObjects];
    [self.ownNonZeroFrameHashes removeAllObjects];
}
- (void)unregisterAllPrivateFrames{
    for(NSString *name in self.registeredPrivateNames)[self removePrivateCursorNamed:name];
    [self.registeredPrivateNames removeAllObjects];
    [self.roleFrameNames removeAllObjects];
    self.hasAppliedFrame=NO;
    self.appliedSeed=-1;
    self.pendingCommit=NO;
    self.commitBaseSeed=-1;
    self.commitPushedAt=0;
    self.lastActivatedName=nil;
}
- (BOOL)ensureFrameImagesForRole:(NSString *)rid{
    if(!rid.length)return NO;
    if(self.roleFrameImages2x[rid])return YES;
    NSDictionary *role=self.roles[rid];
    if(!role)return NO;
    NSUInteger count=[role[@"variants"][self.mode][@"frames"] unsignedIntegerValue];
    if(count<1)count=1;
    size_t px1=(size_t)self.pointSize,px2=(size_t)(self.pointSize*2);
    CGImageRef strip1x=CCLoadVariantStrip(role,self.mode,px1,NULL);
    CGImageRef strip2x=CCLoadVariantStrip(role,self.mode,px2,NULL);
    if(!strip2x){if(strip1x)CGImageRelease(strip1x);return NO;}

    CGColorSpaceRef cs=CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx1=strip1x?CGBitmapContextCreate(NULL,px1,px1,8,px1*4,cs,(CGBitmapInfo)(kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big)):NULL;
    CGContextRef ctx2=CGBitmapContextCreate(NULL,px2,px2,8,px2*4,cs,(CGBitmapInfo)(kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big));
    CGColorSpaceRelease(cs);
    if(!ctx2){
        if(ctx1)CGContextRelease(ctx1);
        if(strip1x)CGImageRelease(strip1x);
        CGImageRelease(strip2x);
        return NO;
    }
    if(ctx1)CGContextSetInterpolationQuality(ctx1,kCGInterpolationNone);
    CGContextSetInterpolationQuality(ctx2,kCGInterpolationNone);

    NSMutableArray *imgs1=[NSMutableArray arrayWithCapacity:count];
    NSMutableArray *imgs2=[NSMutableArray arrayWithCapacity:count];
    NSMutableArray<NSString *> *hashes=[NSMutableArray arrayWithCapacity:count];
    NSMutableArray<NSString *> *hashes1=[NSMutableArray arrayWithCapacity:count];
    NSMutableArray<NSString *> *addedOwnHashes=[NSMutableArray arrayWithCapacity:count*2];
    NSMutableArray<NSString *> *addedNonZeroHashes=[NSMutableArray arrayWithCapacity:count*2];
    BOOL ok=YES;

    for(NSUInteger i=0;i<count;i++){
        CGImageRef sub2=CGImageCreateWithImageInRect(strip2x,CGRectMake(0,(CGFloat)(i*px2),(CGFloat)px2,(CGFloat)px2));
        if(!sub2){ok=NO;break;}
        CGContextClearRect(ctx2,CGRectMake(0,0,(CGFloat)px2,(CGFloat)px2));
        CGContextDrawImage(ctx2,CGRectMake(0,0,(CGFloat)px2,(CGFloat)px2),sub2);
        CGImageRef iso2=CGBitmapContextCreateImage(ctx2);
        CGImageRelease(sub2);
        if(!iso2){ok=NO;break;}

        CGImageRef iso1=NULL;
        if(ctx1&&strip1x){
            CGImageRef sub1=CGImageCreateWithImageInRect(strip1x,CGRectMake(0,(CGFloat)(i*px1),(CGFloat)px1,(CGFloat)px1));
            if(sub1){
                CGContextClearRect(ctx1,CGRectMake(0,0,(CGFloat)px1,(CGFloat)px1));
                CGContextDrawImage(ctx1,CGRectMake(0,0,(CGFloat)px1,(CGFloat)px1),sub1);
                iso1=CGBitmapContextCreateImage(ctx1);
                CGImageRelease(sub1);
            }
        }
        NSString *hash2=fingerprint(iso2)?:@"";
        NSString *hash1=iso1?(fingerprint(iso1)?:@""):@"";
        [imgs2 addObject:CFBridgingRelease(iso2)];
        [imgs1 addObject:iso1?CFBridgingRelease(iso1):NSNull.null];
        [hashes addObject:hash2];
        [hashes1 addObject:hash1];
        if(hash2.length){
            self.ownFrameRoles[hash2]=rid;
            [addedOwnHashes addObject:hash2];
            if(i>0){[self.ownNonZeroFrameHashes addObject:hash2];[addedNonZeroHashes addObject:hash2];}
        }
        if(hash1.length){
            self.ownFrameRoles[hash1]=rid;
            [addedOwnHashes addObject:hash1];
            if(i>0){[self.ownNonZeroFrameHashes addObject:hash1];[addedNonZeroHashes addObject:hash1];}
        }
    }
    if(ctx1)CGContextRelease(ctx1);
    CGContextRelease(ctx2);
    if(strip1x)CGImageRelease(strip1x);
    CGImageRelease(strip2x);
    if(!ok||imgs2.count!=count){
        for(NSString *h in addedOwnHashes)[self.ownFrameRoles removeObjectForKey:h];
        for(NSString *h in addedNonZeroHashes)[self.ownNonZeroFrameHashes removeObject:h];
        return NO;
    }
    self.roleFrameImages1x[rid]=imgs1;
    self.roleFrameImages2x[rid]=imgs2;
    self.roleFrameHashes[rid]=hashes;
    self.roleFrameHashes1x[rid]=hashes1;
    return YES;
}
- (NSArray<NSString *> *)ensureFramesRegisteredForRole:(NSString *)rid{
    if(!rid.length)return nil;
    NSArray<NSString *> *cached=self.roleFrameNames[rid];
    if(cached)return cached;
    if(![self ensureFrameImagesForRole:rid])return nil;
    NSDictionary *role=self.roles[rid];
    NSArray *imgs1=self.roleFrameImages1x[rid],*imgs2=self.roleFrameImages2x[rid];
    NSUInteger count=imgs2.count;
    NSUInteger roleIdx=[self.roleIndices[rid] unsignedIntegerValue];
    CGSize ptSize=CGSizeMake((CGFloat)self.pointSize,(CGFloat)self.pointSize);
    CGPoint hot=CGPointMake([role[@"hotspotX"] doubleValue]*self.pointSize,[role[@"hotspotY"] doubleValue]*self.pointSize);
    NSMutableArray<NSString *> *names=[NSMutableArray arrayWithCapacity:count];
    BOOL ok=YES;
    for(NSUInteger i=0;i<count;i++){
        NSString *name=[NSString stringWithFormat:@"org.local.CatCursorSafe.f.%lu.%lu",(unsigned long)roleIdx,(unsigned long)i];
        id obj1=(i<imgs1.count)?imgs1[i]:NSNull.null;
        CGImageRef iso1=(obj1!=NSNull.null)?(__bridge CGImageRef)obj1:NULL;
        CGImageRef iso2=(__bridge CGImageRef)imgs2[i];
        if(![self registerPrivateCursorNamed:name size:ptSize hotSpot:hot image1x:iso1 image2x:iso2]){ok=NO;break;}
        [names addObject:name];
        [self.registeredPrivateNames addObject:name];
    }
    if(!ok||names.count!=count){
        for(NSString *n in names){[self removePrivateCursorNamed:n];[self.registeredPrivateNames removeObject:n];}
        return nil;
    }
    self.roleFrameNames[rid]=names;
    return names;
}
- (BOOL)releaseBackgroundOverride{
    BOOL released=YES;
    if(self.backgroundEnabled){
        if([self applyBackgroundCursor:NO]){
            self.backgroundEnabled=NO;
        }else{
            released=NO;
        }
    }
    self.hasAppliedFrame=NO;
    self.appliedSeed=-1;
    self.pendingCommit=NO;
    self.commitBaseSeed=-1;
    self.commitPushedAt=0;
    self.lastActivatedName=nil;
    return released;
}
- (BOOL)enterYield:(NSString *)reason restoreBase:(BOOL)restoreBase until:(double)until{
    self.yielding=YES;
    self.yieldReason=reason;
    self.yieldUntil=MAX(self.yieldUntil,until);
    self.streamBackoffUntil=0;
    self.directSlotFallbackUntil=0;
    self.directSlotFailedRole=nil;
    self.consecutiveStreamFailures=0;
    self.overrideBurstCount=0;
    self.overrideBurstWindowStart=0;
    self.pointerEventSincePush=NO;
    self.lastPushMouseLocation=NSZeroPoint;
    self.recognitionRetryAt=0;
    self.postWriteVerifyAt=0;
    self.pushRetryAt=0;
    self.pinnedVerifyAfterNextWrite=NO;
    self.recognizedSeed=-1;
    self.lastPushAt=0;
    self.overrideCountedPushAt=0;
    self.directSlotActive=NO;
    self.observedDirectSlots=nil;
    self.deferredCommitAwaitingFirstFrame=NO;
    [self.roleLastActiveAt removeAllObjects];
    [self.roleSavedStarted removeAllObjects];
    BOOL bgReleased=[self releaseBackgroundOverride];
    BOOL baseOK=YES;
    if(restoreBase){
        [self unregisterAllPrivateFrames];
        [self clearFrameImageCache];
        [self.roleInstalledSlots removeAllObjects];
        [self.installedSlotsSet removeAllObjects];
        [self.pinnedHotSlots removeAllObjects];
        [self.installedSlotTemplateSlots removeAllObjects];
        [self.directSlotWrittenSlots removeAllObjects];
        [self.lastSlotFrameByRole removeAllObjects];
        self.hasIndexedAutoSlotTemplates=NO;
        self.pinnedSlotLastFrame=-1;
        self.pinnedSlotCovered=YES;
        if(self.nativeBase.running||self.nativeBaseNeedsRestore){
            NSDictionary *r=[self.nativeBase restore];
            if(![r[@"ok"] boolValue]){
                self.lastRestoreError=r[@"message"]?:@"系统指针恢复未通过，备份已保留。";
                CCLog([NSString stringWithFormat:@"skin base restore failed during %@: %@",reason,self.lastRestoreError]);
                baseOK=NO;
            }else{
                self.nativeBaseNeedsRestore=NO;
                self.baseRestoredDuringYield=YES;
            }
        }else{
            self.baseRestoredDuringYield=YES;
        }
    }
    if(!bgReleased){
        if(baseOK){
            self.lastRestoreError=[NSString stringWithFormat:@"后台光标权限释放失败（%d），已停止推帧。",(int)self.lastBgError];
            CCLog([NSString stringWithFormat:@"skin background release failed during %@: err=%d",reason,(int)self.lastBgError]);
        }
        self.running=NO;
        return NO;
    }
    if(!baseOK){
        self.running=NO;
        return NO;
    }
    return YES;
}
- (void)completeDeferredCommitSuccess{
    if(!self.deferredCommitAwaitingFirstFrame)return;
    NSString *attempted=self.deferredAttemptedRole?:(self.forcedRole?:@"auto");
    BOOL wasAct=self.deferredWasActivation;
    self.deferredCommitAwaitingFirstFrame=NO;
    self.deferredWasActivation=NO;
    self.deferredAttemptedRole=nil;
    self.lastAppliedForcedRole=self.forcedRole;
    self.pendingForcedRoleSync=NO;
    self.activationPending=NO;
    self.completedDeferredSelection=@{
        @"ok":@YES,
        @"role":attempted,
        @"appliedRole":self.forcedRole?:@"auto",
        @"activation":@(wasAct)
    };
}
- (void)failDeferredCommitWithMessage:(NSString *)msg{
    NSString *attempted=self.deferredAttemptedRole?:(self.forcedRole?:@"auto");
    BOOL wasAct=self.deferredWasActivation;
    self.deferredCommitAwaitingFirstFrame=NO;
    self.deferredWasActivation=NO;
    self.deferredAttemptedRole=nil;
    self.activationPending=NO;
    self.pendingForcedRoleSync=NO;
    self.pendingCommit=NO;
    self.commitBaseSeed=-1;
    self.commitPushedAt=0;
    self.hasAppliedFrame=NO;
    self.directSlotActive=NO;
    self.forcedRole=self.lastAppliedForcedRole;
    self.role=self.lastAppliedForcedRole?:@"normal";
    self.lastRestoreError=msg?:@"系统全帧指针首帧未能生效，已恢复系统指针。";
    [self releaseBackgroundOverride];
    [self unregisterAllPrivateFrames];
    if(self.nativeBase&&(self.nativeBase.running||self.nativeBaseNeedsRestore)){
        NSDictionary *r=[self.nativeBase restore];
        if([r[@"ok"] boolValue]){
            self.nativeBaseNeedsRestore=NO;
        }else if([r[@"message"] length]){
            self.lastRestoreError=r[@"message"];
        }
    }
    self.running=NO;
    self.completedDeferredSelection=@{
        @"ok":@NO,
        @"role":attempted,
        @"appliedRole":self.lastAppliedForcedRole?:@"auto",
        @"activation":@(wasAct),
        @"message":self.lastRestoreError
    };
}
- (BOOL)resumeFromYieldAtTime:(double)now{
    BOOL hadDeferred=self.pendingForcedRoleSync||self.activationPending;
    BOOL wasAct=self.activationPending;
    NSString *attemptedRole=self.forcedRole?:@"auto";
    if(self.baseRestoredDuringYield){
        NSDictionary *r=[self.nativeBase applyMode:@"static" pointSize:self.pointSize forcedRole:self.forcedRole monitor:self.remote];
        if([r[@"code"] isEqual:@"uu-remote"]){
            self.remoteReason=@"uu-remote";
            self.yieldReason=@"uu-remote";
            self.yieldUntil=now+0.2;
            return NO;
        }
        if(![r[@"ok"] boolValue]){
            self.lastRestoreError=r[@"message"]?:@"恢复系统全帧底座失败。";
            CCLog([NSString stringWithFormat:@"skin base resume failed: %@",self.lastRestoreError]);
            if(hadDeferred){
                self.forcedRole=self.lastAppliedForcedRole;
                self.pendingForcedRoleSync=NO;
                self.activationPending=NO;
                self.deferredCommitAwaitingFirstFrame=NO;
                self.deferredWasActivation=NO;
                self.deferredAttemptedRole=nil;
                self.completedDeferredSelection=@{@"ok":@NO,@"role":attemptedRole,@"appliedRole":self.lastAppliedForcedRole?:@"auto",@"activation":@(wasAct),@"message":self.lastRestoreError};
            }
            self.running=NO;
            return NO;
        }
        self.nativeBaseNeedsRestore=YES;
        self.baseRestoredDuringYield=NO;
        if(hadDeferred){
            // Decouple static base install from live stream confirmation (P1-3):
            // keep activationPending / pendingForcedRoleSync armed until bg=1 + first frame commits.
            self.deferredCommitAwaitingFirstFrame=YES;
            self.deferredWasActivation=wasAct;
            self.deferredAttemptedRole=attemptedRole;
        }else{
            self.lastAppliedForcedRole=self.forcedRole;
        }
        self.needsNativeReapply=NO;
        self.pinnedSlotLastFrame=-1;
        self.pinnedSlotCovered=YES;
        self.pinnedVerifyAfterNextWrite=NO;
        [self.lastSlotFrameByRole removeAllObjects];
        [self.directSlotWrittenSlots removeAllObjects];
        [self rebuildInstalledSlotMap];
        if(!self.forcedRole)[self indexInstalledSlotTemplates:self.roles.allValues];
    }else if((self.pendingForcedRoleSync||self.activationPending)&&self.nativeBase.running){
        if(![self.nativeBase updateSlotsForForcedRole:self.forcedRole]){
            self.pendingForcedRoleSync=NO;
            self.activationPending=NO;
            self.deferredCommitAwaitingFirstFrame=NO;
            self.deferredWasActivation=NO;
            self.deferredAttemptedRole=nil;
            self.forcedRole=self.lastAppliedForcedRole;
            self.role=self.lastAppliedForcedRole?:@"normal";
            if([self.nativeBase hasInconsistentSlots]){
                self.lastRestoreError=@"离开安全输入后同步固定猫失败且回滚未完全恢复，已停止推帧并保留原备份。";
                CCLog(self.lastRestoreError);
                self.completedDeferredSelection=@{@"ok":@NO,@"role":attemptedRole,@"appliedRole":self.lastAppliedForcedRole?:@"auto",@"activation":@(wasAct),@"message":self.lastRestoreError};
                self.running=NO;
                return NO;
            }
            self.completedDeferredSelection=@{@"ok":@NO,@"role":attemptedRole,@"appliedRole":self.lastAppliedForcedRole?:@"auto",@"activation":@(wasAct),@"message":@"离开安全输入后同步固定猫失败，已保持原选择"};
        }else{
            self.deferredCommitAwaitingFirstFrame=YES;
            self.deferredWasActivation=wasAct;
            self.deferredAttemptedRole=attemptedRole;
            self.pinnedSlotLastFrame=-1;
            self.pinnedSlotCovered=YES;
            self.pinnedVerifyAfterNextWrite=NO;
            [self.lastSlotFrameByRole removeAllObjects];
            [self.directSlotWrittenSlots removeAllObjects];
            if(!self.forcedRole&&!self.hasIndexedAutoSlotTemplates)[self indexInstalledSlotTemplates:self.roles.allValues];
        }
    }
    self.yielding=NO;
    self.yieldReason=nil;
    self.yieldUntil=0;
    self.needsBackgroundRefresh=YES;
    self.frame=-1;
    self.started=now;
    self.hasAppliedFrame=NO;
    self.lastFingerprint=nil;
    self.recognizedSeed=-1;
    self.recognitionRetryAt=0;
    self.postWriteVerifyAt=0;
    self.pushRetryAt=0;
    self.lastPushAt=0;
    self.overrideCountedPushAt=0;
    self.overrideBurstCount=0;
    self.overrideBurstWindowStart=0;
    self.pointerEventSincePush=NO;
    self.lastPushMouseLocation=NSZeroPoint;
    return YES;
}
- (void)setShowInScreenshots:(BOOL)show{
    _showInScreenshots=show;
    if(self.running)[self tick];
}
- (NSDictionary *)applyPaused:(BOOL)paused{
    if(!self.running)return @{@"ok":@YES,@"paused":@NO};
    if(paused){
        self.paused=YES;
        self.remoteReason=nil;
        BOOL ok=[self enterYield:@"user-paused" restoreBase:YES until:0];
        if(!ok){
            self.paused=NO;
            return @{@"ok":@NO,@"paused":@NO,@"message":self.lastRestoreError?:@"系统指针恢复未通过，备份已保留。"};
        }
        BOOL clean=!self.backgroundEnabled&&!self.nativeBase.running&&!self.nativeBaseNeedsRestore;
        return @{@"ok":@(clean),@"paused":@(clean),@"message":clean?@"":@"指针尚未释放"};
    }
    self.paused=NO;
    [self.remote refreshAtTime:CCNow()];
    self.yieldUntil=0;
    [self tick];
    if(!self.running){
        return @{@"ok":@NO,@"paused":@NO,@"message":self.lastRestoreError?:@"恢复猫猫指针未完成"};
    }
    return @{@"ok":@YES,@"paused":@NO};
}
- (NSDictionary *)applyMode:(NSString *)mode pointSize:(NSInteger)pointSize{
    return [self applyMode:mode pointSize:pointSize forcedRole:nil];
}
- (NSDictionary *)applyMode:(NSString *)mode pointSize:(NSInteger)pointSize forcedRole:(NSString *)forcedRole{
    NSDictionary *restored=[self restore];
    if(![restored[@"ok"] boolValue])return restored;
    if(!self.available)return @{@"ok":@NO,@"message":self.unavailableReason};
    if(![self isConsoleSession])return @{@"ok":@NO,@"message":@"请在当前图形登录会话中启用。"};
    if(![@[@"full",@"compatible",@"smooth",@"static"] containsObject:mode]||!CCValidPointSize(pointSize))
        return @{@"ok":@NO,@"message":@"动画模式或尺寸非法。"};
    NSError *error=nil;
    NSDictionary *manifest=[self loadManifest:&error];
    if(!manifest)return @{@"ok":@NO,@"message":error.localizedDescription};
    if([self.remote refreshAtTime:CCNow()])
        return @{@"ok":@NO,@"code":@"uu-remote",@"message":@"正在为 UU 远程让位，未更改指针。"};

    NSMutableDictionary *roles=[NSMutableDictionary dictionary];
    NSMutableDictionary *roleIndices=[NSMutableDictionary dictionary];
    NSArray *manifestRoles=manifest[@"roles"];
    for(NSUInteger idx=0;idx<manifestRoles.count;idx++){
        NSDictionary *r=manifestRoles[idx];
        NSString *rid=r[@"id"];
        roles[rid]=r;
        roleIndices[rid]=@(idx);
    }
    NSString *initialForced=nil;
    if(forcedRole.length&&![forcedRole isEqual:@"auto"]){
        if(!roles[forcedRole])return @{@"ok":@NO,@"message":@"皮肤角色非法，已恢复。"};
        initialForced=forcedRole;
    }
    self.roles=roles;
    self.roleIndices=roleIndices;
    self.mode=mode;
    self.pointSize=pointSize;

    // 1. Index original macOS cursor templates BEFORE installing frame-0 cat base.
    [self loadTemplates:manifestRoles];

    // If Secure Input is active at startup, defer all system-slot writes until it clears.
    BOOL secureAtStart=[self isSecureInputEnabled];
    NSDictionary *baseResult=nil;
    if(!secureAtStart){
        // 2. Install frame-0 anti-flicker base via atomic journal + --guardian protection (single write even when pinned).
        baseResult=[self.nativeBase applyMode:@"static" pointSize:pointSize forcedRole:initialForced monitor:self.remote];
        if(![baseResult[@"ok"] boolValue])return baseResult;
        self.nativeBaseNeedsRestore=YES;
        [self rebuildInstalledSlotMap];
        // 3. Index WindowServer-normalized frame-0 cat templates from installed slots only.
        if(!initialForced)[self indexInstalledSlotTemplates:manifestRoles];
    }else{
        self.nativeBaseNeedsRestore=NO;
        [self.roleInstalledSlots removeAllObjects];
        [self.installedSlotsSet removeAllObjects];
        [self.pinnedHotSlots removeAllObjects];
    }

    self.running=YES;
    self.paused=NO;
    self.yielding=secureAtStart;
    self.baseRestoredDuringYield=secureAtStart;
    self.activationPending=secureAtStart;
    self.pendingForcedRoleSync=secureAtStart;
    self.deferredCommitAwaitingFirstFrame=NO;
    self.deferredWasActivation=NO;
    self.deferredAttemptedRole=nil;
    self.yieldReason=secureAtStart?@"secure-input":nil;
    self.remoteReason=nil;
    self.lastRestoreError=nil;
    self.completedDeferredSelection=nil;
    self.forcedRole=initialForced;
    self.lastAppliedForcedRole=secureAtStart?nil:initialForced;
    self.lastObservedSlotName=nil;
    self.yieldUntil=0;
    self.streamBackoffUntil=0;
    self.directSlotFallbackUntil=0;
    self.directSlotFailedRole=nil;
    self.observedDirectSlots=nil;
    self.pinnedSlotLastFrame=-1;
    self.pinnedSlotCovered=YES;
    self.pinnedVerifyAfterNextWrite=NO;
    self.postWriteVerifyAt=0;
    self.consecutiveStreamFailures=0;
    self.overrideBurstCount=0;
    self.overrideBurstWindowStart=0;
    self.overrideCountedPushAt=0;
    self.pointerEventSincePush=NO;
    self.lastPushMouseLocation=NSZeroPoint;
    self.needsBackgroundRefresh=YES;
    self.needsNativeReapply=NO;
    self.hasAppliedFrame=NO;
    self.appliedSeed=-1;
    self.recognizedSeed=-1;
    self.pendingCommit=NO;
    self.commitBaseSeed=-1;
    self.commitPushedAt=0;
    self.lastActivatedName=nil;
    self.lastStartFailStage=nil;
    self.lastBgError=kCGErrorSuccess;
    self.lastRegisterError=kCGErrorSuccess;
    self.lastActivateError=kCGErrorSuccess;
    self.lastSetOutSeed=-1;
    self.lastAfterSeed=-1;
    self.wakePosted=NO;
    self.externalScreenshot=NO;
    for(NSRunningApplication *a in NSWorkspace.sharedWorkspace.runningApplications)
        if(isScreenshotApp(a)&&!a.isTerminated){self.externalScreenshot=YES;break;}

    self.role=initialForced?:@"normal";
    self.frame=-1;
    self.started=CCNow();
    self.nextFrame=0;
    self.lastRecognition=0;
    self.recognitionRetryAt=0;
    self.pushRetryAt=0;
    self.lastPushAt=0;
    self.lastFingerprint=nil;
    self.renderedFrames=0;
    self.frameSwitches=0;
    self.directSlotUpdates=0;
    self.directSlotActive=NO;
    self.recognitionReads=0;
    self.tickSamples=0;
    self.lastTick=0;
    self.tickGapMax=0;
    self.tickWorkMax=0;
    memset(_tickGaps,0,sizeof(_tickGaps));
    [self.seenRoles removeAllObjects];
    [self.roleLastActiveAt removeAllObjects];
    [self.roleSavedStarted removeAllObjects];
    [self.lastSlotFrameByRole removeAllObjects];
    [self.directSlotWrittenSlots removeAllObjects];

    if(![self ensureFrameImagesForRole:self.role]){
        CCLog([NSString stringWithFormat:@"skin 2B frame decode failed role=%@",self.role?:@""]);
        [self restore];
        return @{@"ok":@NO,@"message":@"系统全帧光标素材准备失败，已恢复系统指针。"};
    }
    [self installPointerMonitor];
    if(!secureAtStart){
        [self tick];
        double startDeadline=CCNow()+0.045;
        int startRetries=0;
        while(self.running&&!self.hasAppliedFrame&&!self.yielding&&self.postWriteVerifyAt>0&&startRetries++<4){
            if(CCNow()>=startDeadline)break;
            // Startup aborted a stale write because foreground switched cursors mid-write;
            // clear stale fingerprint and re-read the new foreground cursor immediately within startup budget.
            self.lastFingerprint=nil;
            self.lastRecognition=0;
            self.postWriteVerifyAt=0;
            [self tick];
        }
    }

    BOOL handedOff=secureAtStart||self.remoteReason!=nil||[self.yieldReason isEqual:@"screenshot"]||[self.yieldReason isEqual:@"secure-input"];
    if(self.running&&!handedOff&&self.hasAppliedFrame&&self.pendingCommit){
        if(![self waitForPendingCommitUpToMs:30]){
            self.pendingCommit=NO;
            self.hasAppliedFrame=NO;
            self.lastStartFailStage=@"seed-commit-timeout";
        }
    }
    if(!self.running||(!handedOff&&!self.hasAppliedFrame)){
        CCLog([NSString stringWithFormat:@"skin 2B start failed stage=%@ running=%d applied=%d yield=%@ role=%@ frame=%ld bgErr=%d regErr=%d actErr=%d baseSeed=%d outSeed=%d afterSeed=%d pending=%d",
               self.lastStartFailStage?:@"unknown",self.running,self.hasAppliedFrame,self.yieldReason?:@"",
               self.role?:@"",(long)self.frame,(int)self.lastBgError,(int)self.lastRegisterError,(int)self.lastActivateError,
               self.commitBaseSeed,self.lastSetOutSeed,self.lastAfterSeed,self.pendingCommit]);
        [self restore];
        return @{@"ok":@NO,@"message":@"系统全帧指针未能激活，已恢复系统指针。"};
    }
    return @{@"ok":@YES,@"backend":@"screen-skin",@"engineMode":@"system-cursor-30fps",
             @"queued":@(secureAtStart),@"applied":@(!secureAtStart),
             @"role":initialForced?:@"auto",@"appliedRole":secureAtStart?@"auto":(initialForced?:@"auto"),
             @"message":secureAtStart?@"安全输入保护中，离开密码框后自动应用猫猫指针并开始确认。":@"系统全帧 30 fps 已进入 20 秒试用，确认后长期保持。",
             @"appliedSlots":secureAtStart?@0:(baseResult[@"appliedSlots"]?:@17),@"skipped":baseResult[@"skipped"]?:@[]};
}
- (int)pollMilliseconds{
    if(!self.running||self.paused||self.remoteReason)return 250;
    if(self.yielding){
        if([self.yieldReason isEqual:@"secure-input"]||[self.yieldReason isEqual:@"user-paused"]||[self.yieldReason isEqual:@"uu-remote"])return 250;
        return 50;
    }
    double now=CCNow();
    if(self.needsBackgroundRefresh)return 8;
    if(self.streamBackoffUntil>now)return MIN(250,MAX(16,(int)ceil((self.streamBackoffUntil-now)*1000.0)));
    double soonest=0;
    if(self.recognitionRetryAt>now)soonest=self.recognitionRetryAt;
    if(self.postWriteVerifyAt>0){
        double due=MAX(now,self.postWriteVerifyAt);
        if(!soonest||due<soonest)soonest=due;
    }
    if(self.pushRetryAt>now&&(!soonest||self.pushRetryAt<soonest))soonest=self.pushRetryAt;
    if(self.nextFrame>0&&(!soonest||self.nextFrame<soonest))soonest=self.nextFrame;
    if(self.pendingCommit){
        double checkAt=self.commitPushedAt+0.016;
        if(!soonest||checkAt<soonest)soonest=checkAt;
    }
    if(soonest>0)return MAX(1,MIN(34,(int)ceil((soonest-now)*1000.0)));
    return 250;
}
- (void)tick{
    if(!self.running)return;
    self.wakePosted=NO;
    double now=CCNow();
    if(self.lastTick){
        double gap=(now-self.lastTick)*1000.0;
        _tickGaps[MIN(127,(NSUInteger)ceil(gap))]++;
        self.tickSamples++;
        self.tickGapMax=MAX(self.tickGapMax,gap);
    }
    self.lastTick=now;

    if(self.paused){[self enterYield:@"user-paused" restoreBase:YES until:0];return;}
    // Only UU Remote yields; Skydive keeps full 30fps system-cursor streaming active without interruption.
    self.remoteReason=[self.remote activeAtTime:now]?@"uu-remote":nil;
    if(self.remoteReason){[self enterYield:self.remoteReason restoreBase:YES until:now+0.2];return;}
    if(self.externalScreenshot&&!self.showInScreenshots){[self enterYield:@"screenshot" restoreBase:YES until:now+0.05];return;}
    if([self isSecureInputEnabled]){[self enterYield:@"secure-input" restoreBase:NO until:0];return;}

    if(self.yielding){
        if(now<self.yieldUntil)return;
        if(![self resumeFromYieldAtTime:now])return;
    }

    if(self.streamBackoffUntil>0){
        if(now<self.streamBackoffUntil)return;
        self.streamBackoffUntil=0;
        self.consecutiveStreamFailures=0;
        self.overrideBurstCount=0;
        self.overrideBurstWindowStart=0;
        self.pointerEventSincePush=NO;
        self.pendingCommit=NO;
        self.commitBaseSeed=-1;
        self.commitPushedAt=0;
        self.lastActivatedName=nil;
        self.needsBackgroundRefresh=YES;
        self.lastFingerprint=nil;
        self.recognizedSeed=-1;
        self.recognitionRetryAt=0;
        self.postWriteVerifyAt=0;
        self.pushRetryAt=0;
    }

    if(self.needsNativeReapply){
        self.needsNativeReapply=NO;
        NSDictionary *re=[self.nativeBase reapplyIfNeeded];
        [self rebuildInstalledSlotMap];
        if([re[@"reapplied"] boolValue]){
            [self.lastSlotFrameByRole removeAllObjects];
            [self.directSlotWrittenSlots removeAllObjects];
            self.pinnedSlotLastFrame=-1;
        }
    }

    int currentSeed=[self currentCursorSeed];
    BOOL hasSeed=(currentSeed!=-1);
    BOOL commitInFlight=NO;
    if(self.pendingCommit&&hasSeed){
        if(currentSeed!=self.commitBaseSeed){
            self.pendingCommit=NO;
            if(self.deferredCommitAwaitingFirstFrame){
                // Path P async commit during deferred activation: confirm the live cursor actually
                // displays our frame before unlocking trial confirmation (never trust an unrelated external seed bump).
                NSString *liveKey=fingerprint(cursorImage([self currentSystemCursorObject]));
                if(liveKey&&[self hash:liveKey matchesRole:self.role frame:self.frame]){
                    self.consecutiveStreamFailures=0;
                    [self completeDeferredCommitSuccess];
                }else{
                    self.hasAppliedFrame=NO;
                    self.lastFingerprint=nil;
                    if(++self.consecutiveStreamFailures>=2){
                        self.lastStartFailStage=@"deferred-seed-commit-mismatch";
                        [self failDeferredCommitWithMessage:@"离开安全输入后猫猫指针首帧未能生效，已恢复系统指针。"];
                        return;
                    }
                }
            }else{
                self.consecutiveStreamFailures=0;
            }
        }else if(now-self.commitPushedAt>=0.015){
            // Still unchanged >=15ms after async CGSSetRegisteredCursor -> genuine silent drop.
            self.pendingCommit=NO;
            self.hasAppliedFrame=NO;
            self.appliedSeed=self.commitBaseSeed;
            self.recognizedSeed=self.commitBaseSeed;
            if(++self.consecutiveStreamFailures>=2){
                if(self.deferredCommitAwaitingFirstFrame){
                    self.lastStartFailStage=@"deferred-seed-commit-timeout";
                    [self failDeferredCommitWithMessage:@"离开安全输入后猫猫指针首帧未能生效，已恢复系统指针。"];
                    return;
                }
                self.streamBackoffUntil=now+0.5;
                self.recognitionRetryAt=0;
                self.pushRetryAt=0;
                return;
            }
        }else{
            commitInFlight=YES;
        }
    }
    BOOL overridden=!commitInFlight&&self.hasAppliedFrame&&hasSeed&&(currentSeed!=self.appliedSeed);
    BOOL recognitionReady=(now-self.lastRecognition>=1.0/30.0);
    BOOL recogRetryDue=self.recognitionRetryAt>0&&now>=self.recognitionRetryAt;
    BOOL postVerifyDue=self.postWriteVerifyAt>0&&now>=self.postWriteVerifyAt;
    if(recogRetryDue)self.recognitionRetryAt=0;
    if(self.pushRetryAt>0&&now>=self.pushRetryAt)self.pushRetryAt=0;
    // Never read back our own active frame via stale recognitionRetryAt when nobody overrode our seed;
    // postWriteVerifyAt is tracked independently and is never cancelled by ordinary frame writes.
    if(self.hasAppliedFrame&&hasSeed&&!overridden){
        recogRetryDue=NO;
        self.recognitionRetryAt=0;
    }

    BOOL roleChanged=NO;
    BOOL unseenOverride=overridden&&(!hasSeed||currentSeed!=self.recognizedSeed);
    if(!self.forcedRole&&(!self.lastFingerprint||unseenOverride||recogRetryDue||postVerifyDue)){
        if(self.lastFingerprint&&!recognitionReady){
            if(postVerifyDue)self.postWriteVerifyAt=self.lastRecognition+1.0/30.0;
            else if(!self.recognitionRetryAt)self.recognitionRetryAt=self.lastRecognition+1.0/30.0;
        }else{
            self.postWriteVerifyAt=0;
            self.recognitionReads++;
            self.lastRecognition=now;
            if(hasSeed)self.recognizedSeed=currentSeed;
            NSCursor *observed=[self currentSystemCursorObject];
            NSString *key=fingerprint(cursorImage(observed));
            if(key){
                self.lastFingerprint=key;
                NSString *detected=self.templates[key];
                NSString *ownRole=detected?nil:self.ownFrameRoles[key];
                if(ownRole){
                    if(!self.directSlotActive&&[ownRole isEqual:self.role]&&[self hash:key matchesRole:self.role frame:self.frame]){
                        // Observed our own currently active Path P frame (e.g. Shake-to-Locate); preserve Path P coverage.
                        self.recognized=YES;
                    }else{
                        NSArray<NSString *> *covered=[self directSlotsForObservedHash:key role:ownRole];
                        self.recognized=YES;
                        self.observedDirectSlots=covered;
                        self.lastObservedSlotName=(covered.count==1)?covered.firstObject:nil;
                        if(![ownRole isEqual:self.role]){
                            [self switchToRole:ownRole atTime:now resumeFromSlot:(covered.count>0)];
                            roleChanged=YES;
                        }
                    }
                }else{
                    self.recognized=(detected!=nil);
                    NSString *targetRole=detected?:@"normal";
                    NSArray<NSString *> *covered=detected?[self directSlotsForObservedHash:key role:targetRole]:nil;
                    self.observedDirectSlots=covered;
                    self.lastObservedSlotName=(covered.count==1)?covered.firstObject:nil;
                    if(![targetRole isEqual:self.role]){
                        [self switchToRole:targetRole atTime:now resumeFromSlot:(covered.count>0)];
                        roleChanged=YES;
                    }
                }
            }
            [self.seenRoles addObject:self.role];
        }
    }else if(self.forcedRole){
        if(![self.role isEqual:self.forcedRole]){
            [self switchToRole:self.forcedRole atTime:now resumeFromSlot:NO];
            self.recognized=YES;
            roleChanged=YES;
            [self.seenRoles addObject:self.role];
        }
        if(self.pinnedHotSlots.count>0&&(!self.lastFingerprint||unseenOverride||recogRetryDue||postVerifyDue)){
            if(self.lastFingerprint&&!recognitionReady){
                if(postVerifyDue)self.postWriteVerifyAt=self.lastRecognition+1.0/30.0;
                else if(!self.recognitionRetryAt)self.recognitionRetryAt=self.lastRecognition+1.0/30.0;
            }else{
                self.postWriteVerifyAt=0;
                self.recognitionReads++;
                self.lastRecognition=now;
                if(hasSeed)self.recognizedSeed=currentSeed;
                [self ensureFrameImagesForRole:self.forcedRole];
                NSCursor *observed=[self currentSystemCursorObject];
                NSString *key=fingerprint(cursorImage(observed));
                if(key){
                    self.lastFingerprint=key;
                    NSUInteger fCount=[self.roleFrameHashes[self.forcedRole] count];
                    if(self.pinnedSlotCovered){
                        if(self.pinnedSlotLastFrame>=0){
                            if([self hash:key matchesRole:self.forcedRole frame:self.pinnedSlotLastFrame]){
                                if(self.pinnedSlotLastFrame==0&&fCount>1)self.pinnedVerifyAfterNextWrite=YES;
                                else self.pinnedVerifyAfterNextWrite=NO;
                            }else{
                                // Active cursor is not showing our hot-slot frame (uncovered slot such as cursor.7/resize or custom CSS cursor).
                                self.pinnedSlotCovered=NO;
                                self.pinnedVerifyAfterNextWrite=NO;
                            }
                        }else{
                            BOOL matchesFrame0=[self hash:key matchesRole:self.forcedRole frame:0];
                            NSSet<NSString *> *inst=self.installedSlotTemplateSlots[key];
                            BOOL matchesHot=NO;
                            for(NSString *s in self.pinnedHotSlots)if([inst containsObject:s]){matchesHot=YES;break;}
                            if(matchesFrame0||matchesHot){
                                self.pinnedSlotCovered=YES;
                                self.pinnedVerifyAfterNextWrite=(fCount>1);
                            }else{
                                self.pinnedSlotCovered=NO;
                                self.pinnedVerifyAfterNextWrite=NO;
                            }
                        }
                    }else{
                        BOOL ownActivePrivate=(self.frame>=0&&[self hash:key matchesRole:self.forcedRole frame:self.frame]&&self.frame!=self.pinnedSlotLastFrame);
                        if(!ownActivePrivate){
                            if(self.pinnedSlotLastFrame>=1&&[self hash:key matchesRole:self.forcedRole frame:self.pinnedSlotLastFrame]){
                                self.pinnedSlotCovered=YES;
                                self.pinnedVerifyAfterNextWrite=(self.frame==self.pinnedSlotLastFrame&&fCount>1);
                            }else if(self.pinnedSlotLastFrame<=0){
                                BOOL matchesFrame0=[self hash:key matchesRole:self.forcedRole frame:0];
                                NSSet<NSString *> *inst=self.installedSlotTemplateSlots[key];
                                BOOL matchesHot=NO;
                                for(NSString *s in self.pinnedHotSlots)if([inst containsObject:s]){matchesHot=YES;break;}
                                if(matchesFrame0||matchesHot){
                                    self.pinnedSlotCovered=YES;
                                    self.pinnedVerifyAfterNextWrite=(fCount>1);
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    NSArray<NSString *> *directSlots=[self targetDirectSlotsForCurrentState];
    BOOL useDirectSlot=(directSlots.count>0);

    NSDictionary *role=self.roles[self.role],*variant=role[@"variants"][self.mode];
    NSInteger count=[variant[@"frames"] integerValue];
    double duration=[variant[@"secondsPerFrame"] doubleValue];
    double elapsed=MAX(0.0,now-self.started);
    NSInteger frame=(count>1&&duration>0)?(NSInteger)floor(elapsed/duration)%count:0;
    self.nextFrame=(count>1&&duration>0)?self.started+(floor(elapsed/duration)+1.0)*duration:0;

    BOOL frameChanged=(frame!=self.frame);
    // Pause live screen overwrites while waiting for a rate-limited recognition or (in auto mode)
    // an armed post-write verify, so a mid-write foreground role switch is never clobbered.
    BOOL waitingRecognition=(unseenOverride&&self.recognitionRetryAt>now)||(!self.forcedRole&&self.postWriteVerifyAt>0);

    // Stationary anti-fight guard (applies to BOTH Path S and Path P because both hold
    // SetsCursorInBackground=YES to repaint the live cursor on macOS 27.0.1 SkyLight).
    // Moving or 125 Hz sweeping never triggers backoff; only 3 independent external reclaims
    // within 0.35 s while the pointer is completely stationary back off cleanly (e.g. SecurityAgent).
    // Never clear burst count on an early no-change wakeup tick; clear only on real movement,
    // role switch, window expiry (> 0.35 s), or a confirmed un-overridden full frame advance.
    NSPoint mouse=[self currentMouseLocation];
    BOOL userPointerActive=(self.lastPushAt>0)&&(self.pointerEventSincePush||!NSEqualPoints(mouse,self.lastPushMouseLocation));
    if(userPointerActive||roleChanged||(self.overrideBurstCount>0&&now-self.overrideBurstWindowStart>0.35)){
        self.overrideBurstCount=0;
        self.overrideBurstWindowStart=0;
    }else if(overridden&&self.lastPushAt>0){
        if(self.overrideCountedPushAt!=self.lastPushAt){
            self.overrideCountedPushAt=self.lastPushAt;
            if(self.overrideBurstCount>0&&now-self.overrideBurstWindowStart<=0.35)self.overrideBurstCount++;
            else{self.overrideBurstCount=1;self.overrideBurstWindowStart=now;}
            if(self.overrideBurstCount>=3){
                self.overrideBurstCount=0;
                self.overrideBurstWindowStart=0;
                self.streamBackoffUntil=now+0.5;
                self.hasAppliedFrame=NO;
                self.recognitionRetryAt=0;
                self.pushRetryAt=0;
                return;
            }
        }
    }else if(!overridden&&!waitingRecognition&&self.hasAppliedFrame&&frameChanged&&self.lastPushAt>0&&
             self.overrideCountedPushAt!=self.lastPushAt&&(now-self.lastPushAt>=1.0/30.0-0.005)){
        // Previous push survived a full frame interval without any external override -> genuine calm.
        self.overrideBurstCount=0;
        self.overrideBurstWindowStart=0;
    }

    // Both Path S (CGSRegisterCursorWithImages(true, true)) and Path P (CGSSetRegisteredCursor) require
    // SetsCursorInBackground=YES on macOS 27.0.1 SkyLight to repaint the live on-screen cursor.
    if(!self.backgroundEnabled||self.needsBackgroundRefresh){
        self.needsBackgroundRefresh=NO;
        if(![self applyBackgroundCursor:YES]){
            self.lastStartFailStage=@"sets-cursor-in-background";
            if(self.deferredCommitAwaitingFirstFrame){
                [self failDeferredCommitWithMessage:@"离开安全输入后后台光标权限未能启用，已恢复系统指针。"];
                return;
            }
            self.streamBackoffUntil=now+0.5;
            self.hasAppliedFrame=NO;
            return;
        }
        self.backgroundEnabled=YES;
    }

    if(useDirectSlot){
        // Path S (M3): Direct in-place system-slot 30 fps streaming WITH SetsCursorInBackground=YES.
        // Secondary slots update with instantly=NO (0 extra seed bumps, keeps global table on Frame k
        // for 0 Frame-0 flicker under 125 Hz foreground re-sets); the last/active slot updates with
        // instantly=YES (0 ms synchronous live screen repaint with total seed delta = +1).
        BOOL switchedFromPrivate=!self.directSlotActive;
        self.directSlotActive=YES;
        BOOL dropRetryWaiting=(self.consecutiveStreamFailures>0&&!self.hasAppliedFrame&&self.pushRetryAt>now);
        BOOL needSlotUpdate=!waitingRecognition&&!dropRetryWaiting&&(!self.hasAppliedFrame||frameChanged||switchedFromPrivate);
        if(needSlotUpdate){
            if(![self ensureFrameImagesForRole:self.role]){
                self.lastStartFailStage=@"frame-images-missing";
                if(++self.consecutiveStreamFailures>=2){
                    if(self.deferredCommitAwaitingFirstFrame){
                        [self failDeferredCommitWithMessage:@"离开安全输入后光标素材准备失败，已恢复系统指针。"];
                        return;
                    }
                    self.streamBackoffUntil=now+0.5;
                    self.hasAppliedFrame=NO;
                }
                return;
            }
            int seedBeforeWrite=[self currentCursorSeed];
            BOOL preWriteChanged=(hasSeed&&seedBeforeWrite!=-1&&seedBeforeWrite!=currentSeed);
            if(preWriteChanged){
                // Foreground switched cursor during recognition read or lazy frame decode (even on first frame / unpin);
                // abort stale write immediately and re-verify without overwriting the foreground's new cursor.
                self.appliedSeed=currentSeed;
                self.recognizedSeed=-1;
                [self armPostWriteVerifyAt:MAX(now,self.lastRecognition+1.0/30.0)];
                [self postWakeEventIfNeeded];
                self.tickWorkMax=MAX(self.tickWorkMax,(CCNow()-now)*1000.0);
                return;
            }
            NSArray *imgs1=self.roleFrameImages1x[self.role],*imgs2=self.roleFrameImages2x[self.role];
            if(frame<0||(NSUInteger)frame>=imgs2.count)return;
            NSArray<NSString *> *h2=self.roleFrameHashes[self.role];
            NSArray<NSString *> *h1=self.roleFrameHashes1x[self.role];
            if(self.hasAppliedFrame&&!switchedFromPrivate&&frameChanged&&self.frame>=0&&
               (NSUInteger)frame<h2.count&&(NSUInteger)self.frame<h2.count&&
               h2[(NSUInteger)frame].length&&[h2[(NSUInteger)frame] isEqual:h2[(NSUInteger)self.frame]]&&
               ((NSUInteger)frame>=h1.count||(NSUInteger)self.frame>=h1.count||
                !h1[(NSUInteger)frame].length||[h1[(NSUInteger)frame] isEqual:h1[(NSUInteger)self.frame]])){
                // Consecutive frames in original .ani animations often hold identical pixels;
                // skip redundant WindowServer slot writes while advancing frame counter cleanly.
                if(self.forcedRole)self.pinnedSlotLastFrame=frame;
                else self.lastSlotFrameByRole[self.role]=@(frame);
                self.frame=frame;
                self.renderedFrames++;
                self.tickWorkMax=MAX(self.tickWorkMax,(CCNow()-now)*1000.0);
                return;
            }
            id obj1=((NSUInteger)frame<imgs1.count)?imgs1[(NSUInteger)frame]:NSNull.null;
            CGImageRef iso1=(obj1!=NSNull.null)?(__bridge CGImageRef)obj1:NULL;
            CGImageRef iso2=(__bridge CGImageRef)imgs2[(NSUInteger)frame];
            CGSize ptSize=CGSizeMake((CGFloat)self.pointSize,(CGFloat)self.pointSize);
            CGPoint hot=CGPointMake([role[@"hotspotX"] doubleValue]*self.pointSize,[role[@"hotspotY"] doubleValue]*self.pointSize);
            NSArray<NSString *> *orderedSlots=directSlots;
            if(directSlots.count>1&&self.lastObservedSlotName.length&&[directSlots containsObject:self.lastObservedSlotName]&&![directSlots.lastObject isEqual:self.lastObservedSlotName]){
                NSMutableArray<NSString *> *reordered=[NSMutableArray arrayWithCapacity:directSlots.count];
                for(NSString *s in directSlots)if(![s isEqual:self.lastObservedSlotName])[reordered addObject:s];
                [reordered addObject:self.lastObservedSlotName];
                orderedSlots=reordered;
            }
            NSUInteger updated=0;
            BOOL allUpdated=YES;
            self.lastSetOutSeed=-1;
            int preInstantSeed=seedBeforeWrite;
            for(NSUInteger idx=0;idx<orderedSlots.count;idx++){
                BOOL isLast=(idx+1==orderedSlots.count);
                if(isLast&&orderedSlots.count>1){
                    // Re-check seed after secondary instantly=NO slot writes so an intervening foreground
                    // role switch (even on first frame / unpin!) is never overwritten by a stale instantly=YES repaint.
                    int midSeed=[self currentCursorSeed];
                    if(hasSeed&&midSeed!=-1&&midSeed!=seedBeforeWrite){
                        self.appliedSeed=currentSeed;
                        self.recognizedSeed=-1;
                        [self armPostWriteVerifyAt:MAX(now,self.lastRecognition+1.0/30.0)];
                        [self postWakeEventIfNeeded];
                        self.tickWorkMax=MAX(self.tickWorkMax,(CCNow()-now)*1000.0);
                        return;
                    }
                }
                if([self updateSystemSlotNamed:orderedSlots[idx] size:ptSize hotSpot:hot image1x:iso1 image2x:iso2 instantly:isLast])updated++;
                else allUpdated=NO;
            }
            if(allUpdated&&updated==orderedSlots.count){
                double pushedAt=CCNow();
                int afterSeed=[self currentCursorSeed];
                int writeDelta=(hasSeed&&preInstantSeed!=-1&&afterSeed!=-1)?(afterSeed-preInstantSeed):1;
                // Empirical macOS 27.0.1 SkyLight contract (M3-5..M3-7 + CASE1..CASE5):
                // - bg=1 + pixels changed -> outSeed == preInstantSeed + 1, afterSeed == outSeed (clean repaint).
                // - bg=1 + identical pixels -> outSeed == preInstantSeed, afterSeed == preInstantSeed (acceptedDedup).
                // - bg=0 / silent drop -> synchronous failure: outSeed is garbage (-1 / 0xAAAAAAAA).
                // - External foreground change right after instantly=YES -> afterSeed != outSeed (even when outSeed == preInstantSeed!).
                int outSeed=self.lastSetOutSeed;
                BOOL outValid=(hasSeed&&preInstantSeed!=-1&&outSeed!=-1&&outSeed!=-1431655766);
                BOOL outMatchedDedup=(outValid&&outSeed==preInstantSeed);
                BOOL outMatchedRepaint=(outValid&&outSeed==preInstantSeed+1);
                BOOL outPlausible=(outValid&&(outMatchedDedup||outMatchedRepaint||(outSeed>preInstantSeed&&outSeed-preInstantSeed<=8)));
                BOOL silentDrop=(hasSeed&&preInstantSeed!=-1&&!outPlausible);
                BOOL externalAfterInstant=(hasSeed&&preInstantSeed!=-1&&afterSeed!=-1&&
                                           ((outValid&&afterSeed!=outSeed)||(!outValid&&afterSeed!=preInstantSeed)));
                BOOL externalDuringWrite=preWriteChanged||externalAfterInstant||
                    (hasSeed&&preInstantSeed!=-1&&afterSeed!=-1&&
                     ((outValid&&!outMatchedDedup&&!outMatchedRepaint)||writeDelta>1||writeDelta<0));
                BOOL suspiciousWrite=externalDuringWrite;
                self.lastAfterSeed=afterSeed;
                self.directSlotUpdates+=updated;
                if(silentDrop){
                    // Path S is synchronous: invalid outSeed means live repaint ALREADY failed at 0ms.
                    // Never reuse Path P's async pendingCommit (an unrelated external seed bump must NOT
                    // fake a deferred activation success!); keep hasAppliedFrame=NO and retry/rollback cleanly.
                    self.pendingCommit=NO;
                    self.commitBaseSeed=-1;
                    self.hasAppliedFrame=NO;
                    self.appliedSeed=preInstantSeed;
                    self.lastFingerprint=nil;
                    self.recognizedSeed=-1;
                    self.lastStartFailStage=@"direct-slot-silent-drop";
                    if(++self.consecutiveStreamFailures>=2){
                        if(self.deferredCommitAwaitingFirstFrame){
                            [self failDeferredCommitWithMessage:@"离开安全输入后猫猫指针首帧未能生效，已恢复系统指针。"];
                            return;
                        }
                        self.streamBackoffUntil=now+0.5;
                        self.recognitionRetryAt=0;
                        self.pushRetryAt=0;
                        return;
                    }
                    self.pushRetryAt=pushedAt+0.016;
                    self.tickWorkMax=MAX(self.tickWorkMax,(CCNow()-now)*1000.0);
                    return;
                }
                self.lastPushAt=pushedAt;
                self.lastPushMouseLocation=[self currentMouseLocation];
                self.pointerEventSincePush=NO;
                self.hasAppliedFrame=YES;
                self.recognitionRetryAt=0;
                self.pushRetryAt=0;
                self.frameSwitches++;
                if((NSUInteger)frame<h2.count&&h2[(NSUInteger)frame].length){
                    NSMutableSet<NSString *> *s=self.directSlotWrittenSlots[h2[(NSUInteger)frame]]?:[NSMutableSet set];
                    [s addObjectsFromArray:orderedSlots];
                    self.directSlotWrittenSlots[h2[(NSUInteger)frame]]=s;
                }
                if((NSUInteger)frame<h1.count&&h1[(NSUInteger)frame].length){
                    NSMutableSet<NSString *> *s=self.directSlotWrittenSlots[h1[(NSUInteger)frame]]?:[NSMutableSet set];
                    [s addObjectsFromArray:orderedSlots];
                    self.directSlotWrittenSlots[h1[(NSUInteger)frame]]=s;
                }
                if(self.forcedRole){
                    self.pinnedSlotLastFrame=frame;
                    if(self.pinnedVerifyAfterNextWrite&&frame!=0){
                        self.pinnedVerifyAfterNextWrite=NO;
                        suspiciousWrite=YES;
                    }
                }else{
                    self.lastSlotFrameByRole[self.role]=@(frame);
                }
                if(frameChanged){
                    self.frame=frame;
                    self.renderedFrames++;
                }
                self.pendingCommit=NO;
                self.commitBaseSeed=-1;
                self.consecutiveStreamFailures=0;
                if(externalAfterInstant){
                    // Preserve external cursor change occurring between instantly=YES and afterSeed read:
                    // do NOT swallow afterSeed into appliedSeed/recognizedSeed so next tick observes override & verifies.
                    self.appliedSeed=outValid?outSeed:preInstantSeed;
                    [self armPostWriteVerifyAt:MAX(pushedAt,self.lastRecognition+1.0/30.0)];
                    [self postWakeEventIfNeeded];
                }else{
                    self.appliedSeed=afterSeed;
                    if(hasSeed&&!suspiciousWrite)self.recognizedSeed=afterSeed;
                    if(suspiciousWrite)[self armPostWriteVerifyAt:MAX(pushedAt,self.lastRecognition+1.0/30.0)];
                }
                if(self.deferredCommitAwaitingFirstFrame)[self completeDeferredCommitSuccess];
                self.tickWorkMax=MAX(self.tickWorkMax,(CCNow()-now)*1000.0);
                return;
            }
            // Partial or full Path S slot write failure: never swallow; fall through immediately to Path P.
            self.lastStartFailStage=updated>0?@"direct-slot-partial-failure":@"direct-slot-update";
            self.directSlotFailedRole=self.role;
            self.directSlotFallbackUntil=now+0.5;
            self.directSlotActive=NO;
            self.hasAppliedFrame=NO;
            currentSeed=[self currentCursorSeed];
            hasSeed=(currentSeed!=-1);
        }else{
            if(!waitingRecognition&&overridden&&!roleChanged&&hasSeed){
                // Foreground app re-set the same system slot already holding Frame k; sync appliedSeed so
                // subsequent motion does not needlessly re-wake handlePointerEvent.
                self.appliedSeed=currentSeed;
                self.recognizedSeed=currentSeed;
            }
            self.tickWorkMax=MAX(self.tickWorkMax,(CCNow()-now)*1000.0);
            return;
        }
    }

    // Path P: Private per-connection 30 fps stream fallback (for skipped slots such as busy/Wait,
    // uninstalled aliases, uncovered pinned slots, partial Path S failures, or custom web CSS cursors).
    BOOL switchedFromDirect=self.directSlotActive;
    self.directSlotActive=NO;

    BOOL pushRateReady=(now-self.lastPushAt>=1.0/30.0);
    BOOL needPush=!waitingRecognition&&(!self.hasAppliedFrame||frameChanged||switchedFromDirect||(overridden&&pushRateReady));
    if(overridden&&!waitingRecognition&&!needPush){
        double retryAt=self.lastPushAt+1.0/30.0;
        if(!self.pushRetryAt||retryAt<self.pushRetryAt)self.pushRetryAt=retryAt;
    }
    if(needPush){
        NSArray<NSString *> *names=[self ensureFramesRegisteredForRole:self.role];
        NSString *frameName=(frame>=0&&(NSUInteger)frame<names.count)?names[(NSUInteger)frame]:nil;
        if(!frameName){
            self.lastStartFailStage=@"frame-pool-missing";
            if(++self.consecutiveStreamFailures>=2){
                if(self.deferredCommitAwaitingFirstFrame){
                    [self failDeferredCommitWithMessage:@"离开安全输入后私有光标池准备失败，已恢复系统指针。"];
                    return;
                }
                [self unregisterAllPrivateFrames];
                self.streamBackoffUntil=now+0.5;
                self.recognitionRetryAt=0;
                self.pushRetryAt=0;
            }
            return;
        }
        int seedBeforeWrite=[self currentCursorSeed];
        BOOL preWriteChanged=(hasSeed&&seedBeforeWrite!=-1&&seedBeforeWrite!=currentSeed);
        if(preWriteChanged){
            // Foreground switched cursor during lazy private-cursor registration (even on first frame / unpin);
            // abort stale activation and re-verify.
            self.appliedSeed=currentSeed;
            self.recognizedSeed=-1;
            [self armPostWriteVerifyAt:MAX(now,self.lastRecognition+1.0/30.0)];
            [self postWakeEventIfNeeded];
            self.tickWorkMax=MAX(self.tickWorkMax,(CCNow()-now)*1000.0);
            return;
        }

        if([self activateRegisteredCursorNamed:frameName]){
            double pushedAt=CCNow();
            int afterSeed=[self currentCursorSeed];
            BOOL suspiciousWrite=preWriteChanged||(hasSeed&&seedBeforeWrite!=-1&&afterSeed!=-1&&afterSeed!=seedBeforeWrite&&((afterSeed-seedBeforeWrite)>1||afterSeed<seedBeforeWrite));
            self.lastAfterSeed=afterSeed;
            self.lastActivatedName=frameName;
            self.lastPushAt=pushedAt;
            self.lastPushMouseLocation=[self currentMouseLocation];
            self.pointerEventSincePush=NO;
            self.hasAppliedFrame=YES;
            self.recognitionRetryAt=0;
            self.pushRetryAt=0;
            self.frameSwitches++;
            if(frameChanged){
                self.frame=frame;
                self.renderedFrames++;
            }
            if(hasSeed&&afterSeed==currentSeed){
                // macOS SkyLight CGSSetRegisteredCursor commits cursor seed asynchronously (~0.6ms later).
                // Sample pushedAt after lazy registration so commitPushedAt reflects actual push time.
                self.pendingCommit=YES;
                self.commitBaseSeed=currentSeed;
                self.commitPushedAt=pushedAt;
                self.appliedSeed=currentSeed+1;
                self.recognizedSeed=currentSeed+1;
            }else{
                self.pendingCommit=NO;
                self.consecutiveStreamFailures=0;
                if(suspiciousWrite&&hasSeed&&seedBeforeWrite!=-1&&afterSeed>seedBeforeWrite+1){
                    self.appliedSeed=seedBeforeWrite+1;
                    [self armPostWriteVerifyAt:MAX(pushedAt,self.lastRecognition+1.0/30.0)];
                    [self postWakeEventIfNeeded];
                }else{
                    self.appliedSeed=afterSeed;
                    if(hasSeed&&!suspiciousWrite)self.recognizedSeed=afterSeed;
                    if(suspiciousWrite)[self armPostWriteVerifyAt:MAX(pushedAt,self.lastRecognition+1.0/30.0)];
                }
                if(self.deferredCommitAwaitingFirstFrame)[self completeDeferredCommitSuccess];
            }
        }else{
            self.lastStartFailStage=@"activate-cursor";
            if(++self.consecutiveStreamFailures>=2){
                if(self.deferredCommitAwaitingFirstFrame){
                    [self failDeferredCommitWithMessage:@"离开安全输入后私有光标激活失败，已恢复系统指针。"];
                    return;
                }
                [self unregisterAllPrivateFrames];
                self.streamBackoffUntil=now+0.5;
                self.recognitionRetryAt=0;
                self.pushRetryAt=0;
            }
        }
    }
    self.tickWorkMax=MAX(self.tickWorkMax,(CCNow()-now)*1000.0);
}
- (BOOL)selectRole:(NSString *)role{
    if(role.length&&![role isEqual:@"auto"]&&!self.roles[role])return NO;
    NSString *nextForced=([role isEqual:@"auto"]||!role.length)?nil:role;
    BOOL changed=!((!nextForced&&!self.forcedRole)||[nextForced isEqual:self.forcedRole]);
    if(!changed&&self.hasAppliedFrame&&!self.pendingForcedRoleSync&&!self.activationPending)return YES;
    BOOL secureNow=[self isSecureInputEnabled]||(self.yielding&&[self.yieldReason isEqual:@"secure-input"]);
    BOOL deferNow=secureNow||(self.running&&(self.yielding||self.paused||self.baseRestoredDuringYield));
    if(deferNow){
        if(changed||self.pendingForcedRoleSync||self.activationPending){
            self.forcedRole=nextForced;
            self.pendingForcedRoleSync=YES;
            self.role=nextForced?:@"normal";
            self.frame=-1;
            self.hasAppliedFrame=NO;
            self.lastFingerprint=nil;
            self.recognizedSeed=-1;
            self.observedDirectSlots=nil;
            self.lastObservedSlotName=nil;
            self.directSlotFailedRole=nil;
            self.directSlotFallbackUntil=0;
            self.pinnedSlotLastFrame=-1;
            self.pinnedSlotCovered=YES;
            self.pinnedVerifyAfterNextWrite=NO;
            self.postWriteVerifyAt=0;
            [self.lastSlotFrameByRole removeAllObjects];
            [self.directSlotWrittenSlots removeAllObjects];
            [self.roleLastActiveAt removeAllObjects];
            [self.roleSavedStarted removeAllObjects];
        }
        if(self.running&&!self.yielding&&secureNow)[self enterYield:@"secure-input" restoreBase:NO until:0];
        return YES;
    }
    if(changed&&self.running&&self.nativeBase.running){
        if(![self.nativeBase updateSlotsForForcedRole:nextForced]){
            if([self.nativeBase hasInconsistentSlots]){
                [self releaseBackgroundOverride];
                [self unregisterAllPrivateFrames];
                self.lastRestoreError=@"固定角色底座切换与回滚未完全恢复，已停止推帧并保留原备份。";
                CCLog(self.lastRestoreError);
                self.running=NO;
            }
            return NO;
        }
        [self.lastSlotFrameByRole removeAllObjects];
        [self.directSlotWrittenSlots removeAllObjects];
        if(!nextForced&&!self.hasIndexedAutoSlotTemplates)[self indexInstalledSlotTemplates:self.roles.allValues];
    }
    BOOL wasAwaitingDeferred=self.deferredCommitAwaitingFirstFrame;
    self.forcedRole=nextForced;
    if(wasAwaitingDeferred){
        self.pendingForcedRoleSync=YES;
        self.deferredAttemptedRole=nextForced?:@"auto";
    }else{
        self.lastAppliedForcedRole=nextForced;
        self.pendingForcedRoleSync=NO;
    }
    self.lastFingerprint=nil;
    self.recognizedSeed=-1;
    self.pendingCommit=NO;
    self.commitBaseSeed=-1;
    self.commitPushedAt=0;
    self.lastActivatedName=nil;
    self.recognitionRetryAt=0;
    self.postWriteVerifyAt=0;
    self.pushRetryAt=0;
    self.frame=-1;
    self.hasAppliedFrame=NO;
    self.lastPushAt=0;
    self.overrideCountedPushAt=0;
    self.overrideBurstCount=0;
    self.overrideBurstWindowStart=0;
    self.pointerEventSincePush=NO;
    self.directSlotActive=NO;
    self.observedDirectSlots=nil;
    self.directSlotFailedRole=nil;
    self.directSlotFallbackUntil=0;
    self.pinnedSlotLastFrame=-1;
    self.pinnedSlotCovered=YES;
    self.pinnedVerifyAfterNextWrite=NO;
    [self.roleLastActiveAt removeAllObjects];
    [self.roleSavedStarted removeAllObjects];
    if(self.running)[self tick];
    if(wasAwaitingDeferred&&!self.pendingForcedRoleSync&&!self.activationPending&&self.running){
        // Direct selectRole call already settled the pending deferred commit synchronously;
        // avoid emitting a duplicate selection event on the subsequent tick.
        self.completedDeferredSelection=nil;
    }
    return self.running||!wasAwaitingDeferred;
}
- (NSDictionary *)performance{
    NSUInteger cumulative=0,p95=0,p99=0;
    for(NSUInteger i=0;i<128;i++){
        cumulative+=_tickGaps[i];
        if(!p95&&cumulative>=self.tickSamples*0.95)p95=i;
        if(!p99&&cumulative>=self.tickSamples*0.99)p99=i;
    }
    return @{@"tickSamples":@(self.tickSamples),@"tickGapP95Ms":@(p95),@"tickGapP99Ms":@(p99),
             @"tickGapMaxMs":@(self.tickGapMax),@"tickWorkMaxMs":@(self.tickWorkMax),
             @"recognitionReads":@(self.recognitionReads),@"frameSwitches":@(self.frameSwitches)};
}
- (NSDictionary *)status{
    NSPoint point=[self currentMouseLocation];
    NSString *pxKey=[NSString stringWithFormat:@"%ld",(long)self.pointSize*2];
    NSArray<NSString *> *hashes=self.roleFrameHashes[self.role];
    NSString *curHash=(self.frame>=0&&(NSUInteger)self.frame<hashes.count)?hashes[(NSUInteger)self.frame]:@"";
    return @{@"ok":@YES,@"backend":@"screen-skin",@"engineMode":@"system-cursor-30fps",
             @"running":@(self.running),@"paused":@(self.paused),@"yielding":@(self.yielding),
             @"yieldReason":self.yieldReason?:@"",@"showInScreenshots":@(self.showInScreenshots),
             @"remoteReason":self.remoteReason?:@"",@"lastError":self.lastRestoreError?:@"",@"pointerMonitor":@(self.pointerMonitor!=nil),
             @"backgroundEnabled":@(self.backgroundEnabled),@"nativeBaseRunning":@(self.nativeBase.running),
             @"directSlotActive":@(self.directSlotActive),@"directSlotUpdates":@(self.directSlotUpdates),
             @"streamActive":@(self.hasAppliedFrame),@"streamBackedOff":@(self.streamBackoffUntil>CCNow()),
             @"registeredPrivateCount":@(self.registeredPrivateNames.count),
             @"selection":self.forcedRole?:@"auto",@"appliedSelection":self.lastAppliedForcedRole?:@"auto",
             @"selectionQueued":@(self.pendingForcedRoleSync),@"activationDeferred":@(self.activationPending),@"performance":[self performance],
             @"hiddenByUs":@NO,@"systemCursorVisible":@([self isSystemCursorVisible]),
             @"role":self.role?:@"",@"recognized":@(self.recognized),
             @"seenRoles":self.seenRoles.allObjects?:@[],@"frame":@(self.frame),
             @"frameCount":self.roles[self.role][@"variants"][self.mode][@"frames"]?:@0,
             @"sourceSHA256":self.roles[self.role][@"variants"][self.mode][@"sheets"][pxKey][@"sha256"]?:@"",
             @"framePixelHash":curHash,@"renderedFrames":@(self.renderedFrames),
             @"pointSize":@(self.pointSize),@"displayPointSize":@(self.pointSize),
             @"windowNumber":@0,@"windowVisible":@NO,
             @"mouseX":@(point.x),@"mouseY":@(point.y)};
}
- (NSDictionary *)restore{
    BOOL wasRunning=self.running||self.backgroundEnabled||self.registeredPrivateNames.count>0||self.nativeBase.running||self.nativeBaseNeedsRestore;
    self.running=NO;
    self.paused=NO;
    self.yielding=NO;
    self.baseRestoredDuringYield=NO;
    self.activationPending=NO;
    self.pendingForcedRoleSync=NO;
    self.deferredCommitAwaitingFirstFrame=NO;
    self.deferredWasActivation=NO;
    self.deferredAttemptedRole=nil;
    self.yieldReason=nil;
    self.remoteReason=nil;
    self.forcedRole=nil;
    self.lastAppliedForcedRole=nil;
    self.lastObservedSlotName=nil;
    self.completedDeferredSelection=nil;
    self.streamBackoffUntil=0;
    self.directSlotFallbackUntil=0;
    self.directSlotFailedRole=nil;
    self.observedDirectSlots=nil;
    self.pinnedSlotLastFrame=-1;
    self.pinnedSlotCovered=YES;
    self.pinnedVerifyAfterNextWrite=NO;
    self.postWriteVerifyAt=0;
    self.hasIndexedAutoSlotTemplates=NO;
    self.consecutiveStreamFailures=0;
    self.overrideBurstCount=0;
    self.overrideBurstWindowStart=0;
    self.recognitionRetryAt=0;
    self.pushRetryAt=0;
    self.recognizedSeed=-1;
    self.lastPushAt=0;
    self.overrideCountedPushAt=0;
    self.pointerEventSincePush=NO;
    self.lastPushMouseLocation=NSZeroPoint;
    self.wakePosted=NO;
    [self removePointerMonitor];
    BOOL bgReleased=[self releaseBackgroundOverride];
    [self unregisterAllPrivateFrames];
    [self clearFrameImageCache];
    [self.roleInstalledSlots removeAllObjects];
    [self.installedSlotsSet removeAllObjects];
    [self.pinnedHotSlots removeAllObjects];
    [self.installedSlotTemplateSlots removeAllObjects];
    [self.directSlotWrittenSlots removeAllObjects];
    [self.lastSlotFrameByRole removeAllObjects];
    [self.roleLastActiveAt removeAllObjects];
    [self.roleSavedStarted removeAllObjects];
    self.directSlotActive=NO;
    NSDictionary *nativeRes=@{@"ok":@YES};
    if(self.nativeBase&&(self.nativeBase.running||self.nativeBaseNeedsRestore)){
        nativeRes=[self.nativeBase restore];
        if([nativeRes[@"ok"] boolValue])self.nativeBaseNeedsRestore=NO;
    }
    if(wasRunning)[self restoreSystemArrowCursor];
    self.roles=nil;
    self.roleIndices=nil;
    if(![nativeRes[@"ok"] boolValue])return nativeRes;
    if(!bgReleased){
        self.lastRestoreError=[NSString stringWithFormat:@"停止时后台光标权限释放失败（%d）。",(int)self.lastBgError];
        return @{@"ok":@NO,@"message":self.lastRestoreError};
    }
    return @{@"ok":@YES,@"message":@"系统全帧已停止，已原子恢复系统原指针。"};
}
- (void)dealloc{
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    [self restore];
}
@end
