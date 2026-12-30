#import "CCSkinEngine.h"
#import "CCRemoteActivity.h"
#import "CCShake.h"
#import <Carbon/Carbon.h>
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>
#include <dlfcn.h>
#include <math.h>
#include <unistd.h>

static void *sky(void){static void *h;static dispatch_once_t once;dispatch_once(&once,^{h=dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",RTLD_LAZY|RTLD_LOCAL);});return h;}
static BOOL backgroundCursor(BOOL enabled){
    int(*connection)(void)=dlsym(sky(),"CGSMainConnectionID");
    CGError(*set)(int,int,CFStringRef,CFTypeRef)=dlsym(sky(),"CGSSetConnectionProperty");
    if(!connection||!set)return NO;
    int cid=connection();
    BOOL ok=set(cid,cid,CFSTR("SetsCursorInBackground"),enabled?kCFBooleanTrue:kCFBooleanFalse)==kCGErrorSuccess;
    void(*override)(int,bool)=dlsym(sky(),"CGSSetDockCursorOverride");
    if(override&&(ok||!enabled))override(cid,enabled);
    return ok;
}
static BOOL cursorVisible(void){
    static bool(*visible)(void); static dispatch_once_t once;
    dispatch_once(&once,^{visible=dlsym(sky(),"CGCursorIsVisible");});
    return visible?visible():YES;
}

// AppKit may defer window removal until the next event loop iteration.
// Verify the old window before handing off to the slower native event loop.
static BOOL windowRemoved(CGWindowID number){
    CFArrayRef windows=CGWindowListCreate(kCGWindowListOptionOnScreenOnly,kCGNullWindowID);
    if(!windows)return NO;
    BOOL removed=!CFArrayContainsValue(windows,CFRangeMake(0,CFArrayGetCount(windows)),(const void *)(uintptr_t)number);
    CFRelease(windows);
    return removed;
}

@interface CCSkinPanel : NSPanel
@end
@implementation CCSkinPanel
- (NSRect)constrainFrameRect:(NSRect)frameRect toScreen:(NSScreen *)screen{(void)screen;return frameRect;}
- (BOOL)canBecomeKeyWindow{return NO;}
- (BOOL)canBecomeMainWindow{return NO;}
@end

@interface CCSkinView : NSView
@property(nonatomic,strong) id image;
@end
@implementation CCSkinView
- (BOOL)isFlipped{return YES;}
- (void)drawRect:(NSRect)rect{
    (void)rect;[[NSColor clearColor] set];NSRectFillUsingOperation(self.bounds,NSCompositingOperationCopy);
    if(self.image){
        CGContextRef context=NSGraphicsContext.currentContext.CGContext;
        CGContextSaveGState(context);
        CGContextSetInterpolationQuality(context,kCGInterpolationHigh);
        CGContextTranslateCTM(context,0,self.bounds.size.height);CGContextScaleCTM(context,1,-1);
        CGContextDrawImage(context,self.bounds,(__bridge CGImageRef)self.image);
        CGContextRestoreGState(context);
    }
}
@end

// Compare only cursor artwork, never screen pixels or the contents of another app.
static NSData *cursorPixels(CGImageRef image,size_t side){
    if(!image||!side||side>256)return nil;
    NSMutableData *pixels=[NSMutableData dataWithLength:side*side*4];
    CGColorSpaceRef cs=CGColorSpaceCreateDeviceRGB();
    CGContextRef c=CGBitmapContextCreate(pixels.mutableBytes,side,side,8,side*4,cs,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs); if(!c)return nil;
    CGContextDrawImage(c,CGRectMake(0,0,side,side),image); CGContextRelease(c);
    return pixels;
}
static NSString *fingerprint(CGImageRef image){
    NSData *pixels=cursorPixels(image,32);
    return pixels?CCSHA256(pixels):nil;
}
static CGImageRef cursorImage(NSCursor *cursor){return [cursor.image CGImageForProposedRect:NULL context:nil hints:nil];}
static NSCursor *systemCursor(void){
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    return NSCursor.currentSystemCursor;
#pragma clang diagnostic pop
}
static BOOL sameCursor(NSCursor *a,NSCursor *b){
    if(!a||!b||!NSEqualSizes(a.image.size,b.image.size)||
        fabs(a.hotSpot.x-b.hotSpot.x)>0.5||fabs(a.hotSpot.y-b.hotSpot.y)>0.5)return NO;
    // Cropping and resampling a strip can round differently from resampling
    // an isolated frame. Compare at the actual cursor resolution instead.
    CGImageRef actual=cursorImage(a),expected=cursorImage(b);
    if(!actual||!expected)return NO;
    size_t side=CGImageGetWidth(actual);
    return [cursorPixels(actual,side) isEqual:cursorPixels(expected,side)];
}
static int cursorSeed(void){
    static int(*seed)(void); static dispatch_once_t once;
    dispatch_once(&once,^{seed=dlsym(sky(),"CGSCurrentCursorSeed");});
    return seed?seed():-1;
}
static BOOL isScreenshotApp(NSRunningApplication *a){
    NSString *b=a.bundleIdentifier?:@"";
    return [b isEqual:@"com.apple.screencaptureui"];
}

// Control Center can stall WindowServer submissions even outside its panel.
// Its status items and Xnip can both remain resident after a popover closes.
static NSString *panelKind(NSDictionary *window){
    if([window[(__bridge NSString *)kCGWindowLayer] intValue]<NSMainMenuWindowLevel)return nil;
    NSDictionary *bounds=window[(__bridge NSString *)kCGWindowBounds];
    CGRect rect;
    if(!bounds||!CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)bounds,&rect)||
       rect.size.width<100||rect.size.height<50)return nil;
    pid_t pid=[window[(__bridge NSString *)kCGWindowOwnerPID] intValue];
    if(pid<=0||pid==getpid())return nil;
    NSString *bundle=[NSRunningApplication runningApplicationWithProcessIdentifier:pid].bundleIdentifier;
    if([bundle isEqual:@"com.apple.controlcenter"])return @"control-center";
    if([bundle isEqual:@"com.apple.screencaptureui"])return @"screenshot";
    // Xnip stays resident. A menu item, editor or pinned image is not a capture.
    if([bundle isEqual:@"com.zzd.Xnip"]||[bundle isEqual:@"com.zzd.XnipHelper"]){
        for(NSScreen *screen in NSScreen.screens){
            NSNumber *display=screen.deviceDescription[@"NSScreenNumber"];
            if(display&&CGRectContainsRect(CGRectInset(rect,-1,-1),CGDisplayBounds(display.unsignedIntValue)))return @"screenshot";
        }
    }
    return nil;
}

@interface CCSkinEngine ()
@property(nonatomic,strong) CCSkinPanel *panel;
@property(nonatomic,strong) CCRemoteActivity *remote;
@property(nonatomic) BOOL backgroundEnabled;
@property(nonatomic,copy) NSString *remoteReason;
@property(nonatomic,strong) id pointerMonitor;
@property(nonatomic,copy) NSArray<NSRunningApplication *> *controllers;
@property(nonatomic) double skydiveUntil;
@property(nonatomic) double coveredSince,lastMovement,nextFrame;
@property(nonatomic) CGWindowID retiringWindow;
@property(nonatomic,strong) NSData *windowIDs;
@property(nonatomic,copy) NSString *panelReason;
@property(nonatomic) double nextPanelCheck,nextCursorAttempt,panelRetireDeadline;
@property(nonatomic,strong) NSCursor *panelCursor,*underlyingCursor;
@property(nonatomic) int panelSeed;
@property(nonatomic,strong) CCSkinView *view;
@property(nonatomic,strong) NSDictionary *roles,*sheets;
@property(nonatomic,strong) NSMutableDictionary *templates;
@property(nonatomic,copy) NSString *mode,*role,*lastFingerprint,*forcedRole,*yieldReason;
@property(nonatomic) NSInteger pointSize,frame;
@property(nonatomic) double started,lastRecognition,lastOrderFront;
@property(nonatomic) double yieldUntil,yieldEnteredAt,lastHideTime,lastShowTime,lastTick,tickGapMax,tickWorkMax,recognitionRetryUntil;
@property(nonatomic) NSPoint lastMousePoint,yieldMousePoint;
@property(nonatomic) BOOL running,hiddenByUs,hasHiddenOnce,recognized,paused,yielding,probingHide,externalScreenshot,needsBackgroundRefresh;
@property(nonatomic) NSUInteger renderedFrames,recognitionReads,tickSamples,consecutiveVisible,yieldStreak;
@property(nonatomic) int lastSeed;
@property(nonatomic,strong) NSMutableSet *seenRoles;
@end

@implementation CCSkinEngine {
    NSUInteger _tickGaps[128];
    CCShake _shake;
    NSRect _menuScreen;
    CGFloat _menuBottom;
    double _menuCursorUntil;
}
- (BOOL)available{return YES;}
- (NSString *)unavailableReason{return @"";}
- (instancetype)init{return [self initWithRemoteActivity:[CCRemoteActivity new]];}
- (instancetype)initWithRemoteActivity:(CCRemoteActivity *)remote{
    self=[super init];
    if(self){
        self.remote=remote;
        self.templates=[NSMutableDictionary dictionary]; self.frame=-1;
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
static BOOL isSkydive(NSString *bundleID){
    return [bundleID isEqual:@"com.openai.sky.dive"]||[bundleID isEqual:@"com.openai.sky.dive.agent"]||
           [bundleID isEqual:@"com.openai.sky.CUAService"];
}
- (void)observePointerSource:(pid_t)pid atTime:(double)now{
    if(pid<=0||!self.running||self.paused)return;
    for(NSRunningApplication *app in self.controllers){
        if(app.processIdentifier==pid&&!app.terminated){
            self.skydiveUntil=now+3.0;
            return;
        }
    }
}
- (void)refreshPointerMonitor{
    NSMutableArray *apps=[NSMutableArray array];
    for(NSRunningApplication *app in NSWorkspace.sharedWorkspace.runningApplications)
        if(isSkydive(app.bundleIdentifier)&&!app.terminated)[apps addObject:app];
    self.controllers=apps;
    if(!apps.count){
        if(self.pointerMonitor)[NSEvent removeMonitor:self.pointerMonitor];
        self.pointerMonitor=nil;
        return;
    }
    if(self.pointerMonitor)return;
    // Observe attribution only. Never intercept, modify, save or replay input.
    NSEventMask mask=NSEventMaskMouseMoved|NSEventMaskLeftMouseDown|NSEventMaskRightMouseDown|
        NSEventMaskOtherMouseDown|NSEventMaskLeftMouseDragged|NSEventMaskRightMouseDragged|
        NSEventMaskOtherMouseDragged|NSEventMaskScrollWheel;
    __weak CCSkinEngine *weakSelf=self;
    self.pointerMonitor=[NSEvent addGlobalMonitorForEventsMatchingMask:mask handler:^(NSEvent *event){
        CGEventRef cg=event.CGEvent;
        if(cg)[weakSelf observePointerSource:(pid_t)CGEventGetIntegerValueField(cg,kCGEventSourceUnixProcessID) atTime:CCNow()];
    }];
    if(!self.pointerMonitor)CCLog(@"Skydive 鼠标来源检测不可用，可手动暂停让位。");
}
- (void)workspaceAppLaunched:(NSNotification *)n{
    NSRunningApplication *app=n.userInfo[NSWorkspaceApplicationKey];
    if(self.running&&isSkydive(app.bundleIdentifier))[self refreshPointerMonitor];
    if(isScreenshotApp(app))self.externalScreenshot=YES;
}
- (void)workspaceAppTerminated:(NSNotification *)n{
    NSRunningApplication *app=n.userInfo[NSWorkspaceApplicationKey];
    if(self.running&&isSkydive(app.bundleIdentifier))[self refreshPointerMonitor];
    if(isScreenshotApp(app)){
        BOOL stillRunning=NO;
        for(NSRunningApplication *a in NSWorkspace.sharedWorkspace.runningApplications)
            if(isScreenshotApp(a)&&!a.isTerminated){stillRunning=YES;break;}
        if(!stillRunning){
            self.externalScreenshot=NO; self.yieldUntil=0; self.yieldStreak=0;
            self.consecutiveVisible=0; self.probingHide=NO;
            self.needsBackgroundRefresh=YES; self.lastOrderFront=0;
        }
    }
}
- (void)workspaceContextChanged:(NSNotification *)n{
    (void)n;
    // App activation (e.g. clicking the Dock), unhiding an app, Space switch, or wake
    // can reset WindowServer cursor visibility or panel ordering. Clear any transient
    // external-override cooldown immediately so the cat cursor resumes on the foreground app.
    if(!self.running)return;
    _menuScreen=NSZeroRect;
    self.windowIDs=nil;self.panelReason=nil;self.nextPanelCheck=0;
    if([n.name isEqual:NSWorkspaceDidWakeNotification])[self refreshPointerMonitor];
    self.needsBackgroundRefresh=YES;
    self.lastOrderFront=0;
    if(self.yielding&&[self.yieldReason isEqual:@"external-override"]){
        self.yielding=NO; self.yieldReason=nil; self.yieldUntil=0;
        self.probingHide=NO; self.consecutiveVisible=0; self.yieldStreak=0;
    }
}
- (void)screenChanged:(NSNotification *)n{
    _shake=(CCShake){0};
    if(self.running&&self.panel)self.view.needsDisplay=YES;
    [self workspaceContextChanged:n];
}
- (void)addCursor:(NSCursor *)cursor role:(NSString *)role{
    NSString *key=fingerprint(cursorImage(cursor)); if(key)self.templates[key]=role;
}
- (void)loadTemplates:(NSArray *)roles{
    [self.templates removeAllObjects];
    void *hi=dlopen("/System/Library/Frameworks/ApplicationServices.framework/Frameworks/HIServices.framework/HIServices",RTLD_LAZY|RTLD_LOCAL);
    int(*connection)(void)=dlsym(hi,"CGSMainConnectionID");
    CGError(*copyCore)(int,int,CFArrayRef*,CGSize*,CGPoint*,NSUInteger*,CGFloat*)=dlsym(hi,"CoreCursorCopyImages");
    CGError(*copyNamed)(int,char*,CGSize*,CGPoint*,NSUInteger*,CGFloat*,CFArrayRef*)=dlsym(sky(),"CGSCopyRegisteredCursorImages");
    if(connection){
        for(NSDictionary *role in roles){
            for(NSString *name in role[@"macIdentifiers"]){
                CFArrayRef raw=NULL; CGSize size={0}; CGPoint hot={0}; NSUInteger frames=0; CGFloat duration=0; CGError e=kCGErrorFailure;
                if([name hasPrefix:@"com.apple.cursor."]&&copyCore)
                    e=copyCore(connection(),name.pathExtension.intValue,&raw,&size,&hot,&frames,&duration);
                else if([name hasPrefix:@"com.apple.coregraphics."]&&![name hasSuffix:@"XOR"]&&![name hasSuffix:@"Ctx"]&&copyNamed)
                    e=copyNamed(connection(),(char*)name.UTF8String,&size,&hot,&frames,&duration,&raw);
                if(e==0&&raw){
                    for(id obj in (__bridge NSArray *)raw){
                        if(CFGetTypeID((__bridge CFTypeRef)obj)!=CGImageGetTypeID()||!frames)continue;
                        CGImageRef sheet=(__bridge CGImageRef)obj; size_t height=CGImageGetHeight(sheet)/frames;
                        if(!height)continue;
                        for(NSUInteger i=0;i<frames&&i<24;i++){
                            CGImageRef im=CGImageCreateWithImageInRect(sheet,CGRectMake(0,i*height,CGImageGetWidth(sheet),height));
                            NSString *key=fingerprint(im); if(key)self.templates[key]=role[@"id"];
                            if(im)CGImageRelease(im);
                        }
                    }
                }
                if(raw)CFRelease(raw);
            }
        }
    }
    if(hi)dlclose(hi);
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
- (BOOL)releaseSystemHide{
    if(!self.hiddenByUs)return YES;
    CGError e=CGDisplayShowCursor(kCGNullDirectDisplay);
    if(e==kCGErrorSuccess){self.hiddenByUs=NO;self.lastShowTime=CCNow();return YES;}
    return NO;
}
- (BOOL)releaseControl{
    [self clearPanelCursor];
    if(![self releaseSystemHide])return NO;
    if(self.backgroundEnabled){
        if(!backgroundCursor(NO))return NO;
        self.backgroundEnabled=NO;
    }
    return YES;
}
- (void)withdrawPanel{
    // A single visibility conflict only withdraws the overlay. Keep the
    // current gesture until a confirmed yield, occlusion or explicit reset.
    if(self.panel.visible){
        [self.panel orderOut:nil];
        [CATransaction flush];
    }
    self.coveredSince=0;
    if(self.view.hidden)self.view.hidden=NO;
}
// During Control Center transitions a moving NSPanel can block in AppKit
// for hundreds of milliseconds. Send the same full-frame artwork and hotspot
// to the system cursor instead. No named cursor registration or global theme.
- (void)clearPanelCursor{
    if(!self.panelCursor)return;
    int seed=cursorSeed();
    if((seed!=-1&&seed==self.panelSeed)||(seed==-1&&sameCursor(systemCursor(),self.panelCursor))){
        [(self.underlyingCursor?:NSCursor.arrowCursor) set];
    }
    self.panelCursor=nil;self.underlyingCursor=nil;
    self.panelRetireDeadline=0;
    self.lastFingerprint=nil;self.lastOrderFront=0;
}
- (BOOL)presentPanelCursor:(NSDictionary *)role frameChanged:(BOOL)changed{
    if(!self.view.image||!self.backgroundEnabled){[self clearPanelCursor];return NO;}
    BOOL first=!self.panelCursor;
    if(first||changed){
        CGFloat side=self.pointSize;
        NSImage *im=[[NSImage alloc]initWithCGImage:(__bridge CGImageRef)self.view.image size:NSMakeSize(side,side)];
        NSPoint hot=NSMakePoint([role[@"hotspotX"] doubleValue]*side,[role[@"hotspotY"] doubleValue]*side);
        NSCursor *next=[[NSCursor alloc]initWithImage:im hotSpot:hot];
        if(!next){[self clearPanelCursor];self.nextCursorAttempt=CCNow()+0.5;return NO;}
        [next set];
        self.panelCursor=next;
        self.lastSeed=self.panelSeed=cursorSeed();
        if(first&&!sameCursor(systemCursor(),next)){
            // Do not remove a working overlay if the foreground application
            // or OS rejected the custom cursor.
            [self clearPanelCursor];
            self.nextCursorAttempt=CCNow()+0.5;
            return NO;
        }
    }
    if(first){
        _shake=(CCShake){0};
        self.panelRetireDeadline=CCNow()+0.4;
        [self withdrawPanel];
    }
    if(self.hiddenByUs){
        // orderOut can remain pending during the opening animation. Recheck
        // on the next tick without blocking pause, remote handoff or exit.
        if(!windowRemoved((CGWindowID)self.panel.windowNumber)){
            if(CCNow()<self.panelRetireDeadline)return YES;
            [self clearPanelCursor];
            self.nextCursorAttempt=CCNow()+0.5;
            return NO;
        }
        if(![self releaseSystemHide]){
            [self clearPanelCursor];
            return NO;
        }
        // The menu can reset the cursor while AppKit removes the window.
        [self.panelCursor set];
        self.lastSeed=self.panelSeed=cursorSeed();
    }
    return YES;
}
- (void)enterYield:(NSString *)reason until:(double)until{
    _shake=(CCShake){0};
    _menuCursorUntil=0;
    self.yielding=YES; self.yieldReason=reason; self.yieldUntil=MAX(self.yieldUntil,until);
    self.probingHide=NO;
    if([self releaseSystemHide]){
        [self withdrawPanel];
        [self releaseControl];
    }
}
- (void)setShowInScreenshots:(BOOL)show{
    _showInScreenshots=show;
    // Apply before a capture starts. A resident tool can take a snapshot
    // before it presents any UI. Newer capture clients may ignore this hint.
    self.panel.sharingType=show?NSWindowSharingReadOnly:NSWindowSharingNone;
    if(self.running){
        self.windowIDs=nil;self.nextPanelCheck=0;
        [self tick];
    }
}
- (void)refreshPanelReason{
    CFArrayRef windows=CGWindowListCreate(kCGWindowListOptionOnScreenOnly|kCGWindowListExcludeDesktopElements,kCGNullWindowID);
    if(!windows)return;
    // CGWindowListCreate returns raw window numbers, not CF objects. Avoid
    // enumerating metadata on every movement when the window list is stable.
    CFIndex count=CFArrayGetCount(windows);
    NSMutableData *ids=[NSMutableData dataWithLength:count*sizeof(void *)];
    if(count)CFArrayGetValues(windows,CFRangeMake(0,count),ids.mutableBytes);
    if([ids isEqual:self.windowIDs]){
        CFRelease(windows);return;
    }
    NSArray *info=CFBridgingRelease(CGWindowListCreateDescriptionFromArray(windows));
    CFRelease(windows);
    if(!info)return;
    self.windowIDs=ids;
    self.panelReason=nil;
    for(NSDictionary *window in info){
        NSString *reason=panelKind(window);
        if([reason isEqual:@"screenshot"]){
            if(!self.showInScreenshots){self.panelReason=reason;break;}
        }else if(reason)self.panelReason=reason;
    }
}
- (void)checkPanelsAtTime:(double)now{
    // Check window IDs during movement, briefly after a menu interaction,
    // or until a detected panel closes. No background polling while idle.
    if(!self.nextPanelCheck||((self.panelReason||now-self.lastMovement<1.25)&&now>=self.nextPanelCheck)){
        self.nextPanelCheck=now+0.10;
        [self refreshPanelReason];
    }
}
// Use Cocoa screen coordinates, including the very top edge. The menu bar
// can extend below the status item itself on a display with a camera housing.
- (BOOL)overMenuBar:(NSPoint)point{
    if(!NSMouseInRect(point,_menuScreen,NO)){
        _menuScreen=NSZeroRect;
        for(NSScreen *display in NSScreen.screens){
            NSRect frame=display.frame;
            if(!NSMouseInRect(point,frame,NO))continue;
            _menuScreen=frame;
            CGFloat height=MAX(NSStatusBar.systemStatusBar.thickness,NSMaxY(frame)-NSMaxY(display.visibleFrame));
            if(@available(macOS 12.0,*))height=MAX(height,display.safeAreaInsets.top);
            _menuBottom=NSMaxY(frame)-height;
            break;
        }
    }
    return !NSIsEmptyRect(_menuScreen)&&point.y>=_menuBottom;
}
- (BOOL)useMenuCursorAt:(NSPoint)point time:(double)now{
    // Transfer while approaching the button. WindowServer can block for
    // hundreds of milliseconds once the popover starts to animate.
    BOOL overBar=[self overMenuBar:point];
    BOOL entering=overBar&&!self.panelCursor&&self.panel.visible&&!self.nextCursorAttempt;
    if(!entering)[self checkPanelsAtTime:now];
    // Bridge the delay between leaving the button and seeing its panel.
    // Once open, allow short gaps between adjacent Control Center panels.
    if([self.panelReason isEqual:@"control-center"])_menuCursorUntil=now+0.20;
    else if(overBar)_menuCursorUntil=now+1.25;
    return now<_menuCursorUntil;
}
- (NSDictionary *)applyPaused:(BOOL)paused{
    if(!self.running)return @{@"ok":@YES,@"paused":@NO};
    self.paused=paused;
    if(paused){self.remoteReason=nil;[self enterYield:@"user-paused" until:0];}
    else{
        [self.remote refreshAtTime:CCNow()];
        self.yielding=NO; self.yieldReason=nil; self.yieldUntil=0;
        self.probingHide=NO; self.consecutiveVisible=0; self.yieldStreak=0;
        self.needsBackgroundRefresh=YES; self.lastOrderFront=0;
        [self tick];
    }
    return @{@"ok":@(!paused||(!self.hiddenByUs&&!self.backgroundEnabled)),@"paused":@(self.paused)};
}
- (NSDictionary *)applyMode:(NSString *)mode pointSize:(NSInteger)pointSize{
    NSDictionary *restored=[self restore];
    if(![restored[@"ok"] boolValue])return restored;
    if(!CCIsConsoleSession())return @{@"ok":@NO,@"message":@"请在当前图形登录会话中启用。"};
    if(![@[@"full",@"compatible",@"smooth",@"static"] containsObject:mode]||!CCValidPointSize(pointSize))
        return @{@"ok":@NO,@"message":@"动画模式或尺寸非法。"};
    NSError *error=nil; NSDictionary *manifest=CCLoadManifest(&error);
    if(!manifest)return @{@"ok":@NO,@"message":error.localizedDescription};
    NSMutableDictionary *roles=[NSMutableDictionary dictionary],*sheets=[NSMutableDictionary dictionary];
    size_t pixels=(size_t)(pointSize*2);
    for(NSDictionary *role in manifest[@"roles"]){
        CGImageRef sheet=CCLoadVariantStrip(role,mode,pixels,&error);
        if(!sheet)return @{@"ok":@NO,@"message":error.localizedDescription?:@"素材解码失败。"};
        roles[role[@"id"]]=role; sheets[role[@"id"]]=CFBridgingRelease(sheet);
    }
    self.roles=roles; self.sheets=sheets; self.mode=mode; self.pointSize=pointSize;
    [self loadTemplates:manifest[@"roles"]];
    for(NSString *rid in sheets){
        CGImageRef im=CGImageCreateWithImageInRect((__bridge CGImageRef)sheets[rid],CGRectMake(0,0,pixels,pixels));
        NSString *key=fingerprint(im); if(key)self.templates[key]=rid;
        if(im)CGImageRelease(im);
    }
    self.panel=[[CCSkinPanel alloc]initWithContentRect:NSMakeRect(0,0,pointSize,pointSize)
                                             styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel
                                               backing:NSBackingStoreBuffered defer:NO];
    self.panel.title=@"CatCursorSkin";
    self.panel.sharingType=self.showInScreenshots?NSWindowSharingReadOnly:NSWindowSharingNone;
    self.windowIDs=nil;self.panelReason=nil;self.nextPanelCheck=0;self.nextCursorAttempt=0;
    self.panel.opaque=NO; self.panel.backgroundColor=NSColor.clearColor; self.panel.hasShadow=NO;
    self.panel.ignoresMouseEvents=YES;
    self.panel.animationBehavior=NSWindowAnimationBehaviorNone;
    self.panel.worksWhenModal=YES;
    // Use the highest public level, leaving WindowServer-reserved levels alone.
    self.panel.level=CGWindowLevelForKey(kCGMaximumWindowLevelKey);
    self.panel.collectionBehavior=NSWindowCollectionBehaviorCanJoinAllSpaces|NSWindowCollectionBehaviorFullScreenAuxiliary|NSWindowCollectionBehaviorStationary|NSWindowCollectionBehaviorIgnoresCycle;
    self.panel.hidesOnDeactivate=NO; self.panel.canHide=NO; self.panel.releasedWhenClosed=NO;
    self.view=[[CCSkinView alloc]initWithFrame:NSMakeRect(0,0,pointSize,pointSize)]; self.panel.contentView=self.view;
    [self.remote refreshAtTime:CCNow()]; [self refreshPointerMonitor];
    self.running=YES; self.paused=NO; self.yielding=NO; self.probingHide=NO; self.yieldReason=nil; self.yieldUntil=0; self.yieldEnteredAt=0;
    self.consecutiveVisible=0; self.yieldStreak=0; self.hasHiddenOnce=NO; self.lastHideTime=0; self.lastShowTime=0;
    self.lastOrderFront=0; self.needsBackgroundRefresh=YES; self.coveredSince=0;
    self.externalScreenshot=NO;
    for(NSRunningApplication *a in NSWorkspace.sharedWorkspace.runningApplications)
        if(isScreenshotApp(a)&&!a.isTerminated){self.externalScreenshot=YES;break;}
    self.lastMousePoint=NSEvent.mouseLocation; self.yieldMousePoint=self.lastMousePoint;
    self.lastMovement=CCNow(); self.nextFrame=0;
    self.role=@"normal"; self.frame=-1; self.started=CCNow(); self.lastRecognition=0; self.lastFingerprint=nil;
    self.renderedFrames=0; self.seenRoles=[NSMutableSet set]; self.recognitionReads=0;
    self.tickSamples=0; self.lastTick=0; self.tickGapMax=0; self.tickWorkMax=0; memset(_tickGaps,0,sizeof(_tickGaps));
    [self tick];
    for(int attempt=0;attempt<15&&self.running&&!self.yielding&&!self.panelCursor&&cursorVisible();attempt++){usleep(10000);[NSApp updateWindows];[self tick];}
    if(self.hiddenByUs&&!cursorVisible()&&!self.panel.visible)[self tick];
    BOOL handedOff=self.remoteReason||[self.yieldReason isEqual:@"screenshot"];
    BOOL presented=self.panelCursor?(!self.hiddenByUs&&cursorVisible()&&!self.panel.visible):(self.hiddenByUs&&!cursorVisible());
    if(!self.running||(!handedOff&&!presented)){
        CCLog([NSString stringWithFormat:@"skin start running=%d ownHide=%d visible=%d console=%d",self.running,self.hiddenByUs,cursorVisible(),CCIsConsoleSession()]);
        [self restore]; return @{@"ok":@NO,@"message":@"系统指针隐藏未通过回读，已恢复。"};
    }
    return @{@"ok":@YES,@"backend":@"screen-skin",@"message":@"完整全帧已进入 20 秒试用，确认后长期保持。",@"appliedSlots":@17,@"skipped":@[]};
}
// Keep the 4 ms movement path. Once stationary, wait for the next animation
// deadline, with an upper bound for the first movement or a cursor change.
- (int)pollMilliseconds{
    if(!self.running||self.paused||self.remoteReason)return 250;
    if(self.yielding)return 25;
    double now=CCNow();
    if(!self.hiddenByUs&&!self.view.hidden&&!self.panelCursor)return 4;
    // A newly entered control can reset the cursor several times in one
    // display frame. Check the seed promptly during that brief transition.
    if(self.panelCursor&&self.panelSeed!=-1&&now-self.lastMovement<0.12&&now-self.lastRecognition<0.08)return 1;
    if(now<self.panelRetireDeadline||now-self.lastMovement<0.12||self.probingHide||self.needsBackgroundRefresh)return 4;
    if(self.nextFrame<=0||self.view.hidden)return 12;
    return MAX(1,MIN(12,(int)ceil((self.nextFrame-now)*1000)));
}
// Full-Frame hides the hardware cursor, so its system magnification is
// invisible. Reuse the existing pointer samples and resize the same panel.
- (CGFloat)displaySideAtTime:(double)now delta:(NSPoint)delta{
    BOOL moving=delta.x!=0||delta.y!=0;
    if(!moving&&!_shake.holdUntil)return self.pointSize;
    if(self.view.hidden||self.probingHide||NSEvent.pressedMouseButtons){
        _shake=(CCShake){0};
        return self.pointSize;
    }
    if(moving&&cc_shake_move(&_shake,delta.x,delta.y,now)){
        // Check once per recognized reversal, not on every movement or idle tick.
        if([NSUserDefaults.standardUserDefaults boolForKey:@"CGDisableCursorLocationMagnification"]||
           (NSApp.currentSystemPresentationOptions&NSApplicationPresentationDisableCursorLocationAssistance)){
            _shake=(CCShake){0};
            return self.pointSize;
        }
        cc_shake_trigger(&_shake,now,NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion);
    }
    if(!_shake.holdUntil)return self.pointSize;
    double level=cc_shake_level(&_shake,now);
    if(now>=_shake.holdUntil&&level==0)_shake.holdUntil=0;
    return round(self.pointSize*(1+2*level));
}
- (void)tick{
    if(!self.running)return;
    double now=CCNow();
    if(self.lastTick){double gap=(now-self.lastTick)*1000;_tickGaps[MIN(127,(NSUInteger)ceil(gap))]++;self.tickSamples++;self.tickGapMax=MAX(self.tickGapMax,gap);}
    self.lastTick=now;

    if(self.paused){[self enterYield:@"user-paused" until:0];return;}
    self.remoteReason=[self.remote activeAtTime:now]?@"uu-remote":(now<self.skydiveUntil?@"skydive":nil);
    if(self.remoteReason){[self enterYield:self.remoteReason until:now+0.2];return;}
    if(IsSecureEventInputEnabled()){[self enterYield:@"secure-input" until:now+0.05];return;}
    if(self.externalScreenshot&&!self.showInScreenshots){[self enterYield:@"screenshot" until:now+0.05];return;}

    NSPoint curMouse=NSEvent.mouseLocation;
    NSPoint delta=NSMakePoint(curMouse.x-self.lastMousePoint.x,curMouse.y-self.lastMousePoint.y);
    BOOL pointerMoved=!NSEqualPoints(curMouse,self.lastMousePoint);
    self.lastMousePoint=curMouse;
    if(pointerMoved||NSEvent.pressedMouseButtons)self.lastMovement=now;
    BOOL useMenuCursor=[self useMenuCursorAt:curMouse time:now];
    if([self.panelReason isEqual:@"screenshot"]){[self enterYield:self.panelReason until:0];return;}
    if(!useMenuCursor)self.nextCursorAttempt=0;
    BOOL useCursor=useMenuCursor&&now>=self.nextCursorAttempt;

    if(self.yielding){
        BOOL wakeEarly=NO;
        if([self.yieldReason isEqual:@"external-override"]&&now-self.yieldEnteredAt>=0.06&&self.yieldStreak<=3){
            double dist=hypot(curMouse.x-self.yieldMousePoint.x,curMouse.y-self.yieldMousePoint.y);
            double threshold=self.yieldStreak<=2?24.0:64.0;
            if(dist>=threshold)wakeEarly=YES;
        }
        if(!wakeEarly&&now<self.yieldUntil){[self enterYield:self.yieldReason until:0];return;}
        BOOL silentProbe=[self.yieldReason isEqual:@"external-override"]&&self.yieldStreak>0;
        self.yielding=NO; self.yieldReason=nil; self.yieldUntil=0;
        self.consecutiveVisible=0; self.probingHide=silentProbe;
        self.needsBackgroundRefresh=YES; self.lastOrderFront=0;
    }

    if((self.needsBackgroundRefresh&&!self.view.hidden)||(useCursor&&!self.backgroundEnabled)){
        self.needsBackgroundRefresh=NO;
        if(!backgroundCursor(YES)){
            [self enterYield:@"background-denied" until:now+0.5];return;
        }
        self.backgroundEnabled=YES;
        if(self.panel)self.panel.level=CGWindowLevelForKey(kCGMaximumWindowLevelKey);
    }

    // Silent background probe after a persistent override (e.g. sitting over Dock): test hiding
    // without flashing the cat panel until WindowServer confirms the hardware cursor is hidden.
    if(self.probingHide){
        if(!self.hiddenByUs){
            CGError error=CGDisplayHideCursor(kCGNullDirectDisplay);
            if(error==kCGErrorSuccess){self.hiddenByUs=YES;self.lastHideTime=now;}
            else{[self enterYield:@"hide-denied" until:now+0.5];return;}
        }
        if(now-self.lastHideTime<0.05)return;
        if(!cursorVisible()){
            self.probingHide=NO; self.hasHiddenOnce=YES; self.consecutiveVisible=0; self.lastOrderFront=0;
        }else{
            self.probingHide=NO;
            self.yieldStreak=MIN(4,self.yieldStreak+1);
            double cooldown=self.yieldStreak==1?0.25:(self.yieldStreak==2?0.35:0.45);
            self.yieldMousePoint=curMouse; self.yieldEnteredAt=now;
            [self enterYield:@"external-override" until:now+cooldown];
            return;
        }
    }

    // Respect external cursor hiding (e.g. typing hide-while-typing or fullscreen video) only after startup,
    // when pointer is stationary, and outside our own Show async visibility window.
    if(!self.coveredSince&&self.hasHiddenOnce&&!self.hiddenByUs&&!pointerMoved&&now-self.lastShowTime>=0.12&&!cursorVisible()){
        [self withdrawPanel];
        return;
    }

    if(!useCursor&&self.panelCursor){
        // Hide the outgoing cursor before reordering the overlay. Restoring
        // the underlying cursor while hidden avoids a visible arrow flash.
        if(![self ensureHidden:now mouse:curMouse])return;
        [self clearPanelCursor];
    }
    int currentSeed=cursorSeed();
    BOOL hasSeed=currentSeed!=-1;
    BOOL seedChanged=hasSeed&&currentSeed!=self.lastSeed;
    BOOL overridden=self.panelCursor&&(hasSeed?currentSeed!=self.panelSeed:now-self.lastRecognition>=1.0/30);
    if(useCursor&&(!self.panelCursor||overridden)){
        NSCursor *observed=systemCursor();
        if(overridden&&sameCursor(observed,self.panelCursor)){
            overridden=NO;
            self.panelSeed=currentSeed;
        }else{
            self.underlyingCursor=observed;
            if(overridden){
                // Reassert the last frame before fingerprinting a new role.
                [self.panelCursor set];
                self.panelSeed=cursorSeed();
            }
        }
        self.lastRecognition=now;
    }
    if(!useCursor&&seedChanged)self.recognitionRetryUntil=now+0.1;
    BOOL artworkChanged=!self.lastFingerprint||(useCursor?(!self.panelCursor||overridden):
        (seedChanged||(now<self.recognitionRetryUntil&&now-self.lastRecognition>=1.0/60)||
         (!hasSeed&&now-self.lastRecognition>=1.0/30)));
    if(!self.forcedRole&&artworkChanged){
        self.lastSeed=self.panelCursor?self.panelSeed:currentSeed; self.recognitionReads++;
        NSCursor *cursor=useCursor?self.underlyingCursor:systemCursor();
        NSString *key=fingerprint(cursorImage(cursor));
        if(key&&![key isEqual:self.lastFingerprint]){
            self.lastFingerprint=key; NSString *role=self.templates[key]; self.recognized=role!=nil;
            role=role?:@"normal";
            if(![role isEqual:self.role]){self.role=role;self.started=now;self.frame=-1;}
        }
        [self.seenRoles addObject:self.role]; self.lastRecognition=now;
    }
    if(self.forcedRole&&![self.role isEqual:self.forcedRole]){
        self.role=self.forcedRole; self.frame=-1; self.started=now; self.recognized=YES; [self.seenRoles addObject:self.role];
    }

    NSDictionary *role=self.roles[self.role],*variant=role[@"variants"][self.mode];
    NSInteger count=[variant[@"frames"] integerValue]; double duration=[variant[@"secondsPerFrame"] doubleValue];
    NSInteger frame=count>1?(NSInteger)((now-self.started)/duration)%count:0;
    self.nextFrame=count>1&&duration>0?self.started+(floor((now-self.started)/duration)+1)*duration:0;
    BOOL frameChanged=frame!=self.frame;
    if(frameChanged){
        self.frame=frame; NSInteger pixels=self.pointSize*2;
        CGImageRef image=CGImageCreateWithImageInRect((__bridge CGImageRef)self.sheets[self.role],CGRectMake(0,frame*pixels,pixels,pixels));
        self.view.image=image?CFBridgingRelease(image):nil; self.renderedFrames++;
    }
    if(useCursor&&[self presentPanelCursor:role frameChanged:frameChanged]){
        self.tickWorkMax=MAX(self.tickWorkMax,(CCNow()-now)*1000);
        return;
    }
    CGFloat side=[self displaySideAtTime:now delta:delta];
    NSPoint mouse=artworkChanged||frameChanged?NSEvent.mouseLocation:curMouse;
    CGFloat hotX=[role[@"hotspotX"] doubleValue]*side,hotY=[role[@"hotspotY"] doubleValue]*side;
    NSPoint origin=NSMakePoint(floor(mouse.x-hotX),floor(mouse.y-(side-hotY)));
    NSRect previous=self.panel.frame;
    BOOL moved=!NSEqualPoints(origin,previous.origin);
    BOOL resized=previous.size.width!=side||previous.size.height!=side;
    if(resized){
        [self.panel setFrame:NSMakeRect(origin.x,origin.y,side,side) display:NO animate:NO];
        self.view.needsDisplay=YES;
    }else if(moved)[self.panel setFrameOrigin:origin];
    // Do not publish a second pointer until the system cursor is actually hidden.
    if(!self.view.hidden&&![self ensureHidden:now mouse:curMouse])return;
    BOOL newlyOrdered=!self.panel.isVisible;
    // Invalidating a withdrawn view can still make AppKit wait on a
    // WindowServer transaction. Redraw only on the overlay path.
    if(frameChanged||newlyOrdered)self.view.needsDisplay=YES;
    if(newlyOrdered||(!self.view.hidden&&(!self.lastOrderFront||
        ((moved||seedChanged)&&now-self.lastOrderFront>=0.12)))){
        [self.panel orderFrontRegardless];self.lastOrderFront=now;
    }
    // isVisible only means ordered onscreen. Leave an empty click-through
    // panel in the window list while covered so AppKit can report uncovering.
    // A new panel has no valid occlusion result until AppKit processes its
    // first order. Time spent blocked in orderFront is not time under a popup.
    if(newlyOrdered){
        self.coveredSince=0;
    }else if(!(self.panel.occlusionState&NSWindowOcclusionStateVisible)){
        if(!self.coveredSince){
            self.coveredSince=CCNow();
            [self.panel orderFrontRegardless];
        }else if(now-self.coveredSince>=0.05){
            if(([self releaseControl]||!self.hiddenByUs)&&!self.view.hidden){
                _shake=(CCShake){0};
                self.view.hidden=YES;
                [CATransaction flush];
            }
            return;
        }
    }else if(self.coveredSince){
        self.coveredSince=0;
        if(!self.backgroundEnabled){
            if(!backgroundCursor(YES)){[self enterYield:@"background-denied" until:now+0.5];return;}
            self.backgroundEnabled=YES;
        }
        if(self.view.hidden&&![self ensureHidden:now mouse:curMouse])return;
        self.view.hidden=NO;
        self.view.needsDisplay=YES;
    }
    if(self.view.needsDisplay)[self.view displayIfNeeded];
    if(newlyOrdered||moved||resized||frameChanged)[CATransaction flush];
    self.tickWorkMax=MAX(self.tickWorkMax,(CCNow()-now)*1000);
}
- (BOOL)ensureHidden:(double)now mouse:(NSPoint)mouse{
    if(self.hiddenByUs){
        if(!cursorVisible()){
            self.hasHiddenOnce=YES;self.consecutiveVisible=0;
            if(now-self.lastHideTime>=0.25)self.yieldStreak=0;
            return YES;
        }
        [self withdrawPanel];
        if(now-self.lastHideTime<0.05||![self releaseSystemHide])return NO;
        if(++self.consecutiveVisible>=4){
            self.yieldStreak=MIN(4,self.yieldStreak+1);
            self.yieldMousePoint=mouse;self.yieldEnteredAt=now;
            [self enterYield:@"external-override" until:now+(self.yieldStreak==1?0.25:(self.yieldStreak==2?0.35:0.45))];
            return NO;
        }
        if(!backgroundCursor(YES)){[self enterYield:@"background-denied" until:now+0.5];return NO;}
    }
    if(CGDisplayHideCursor(kCGNullDirectDisplay)!=kCGErrorSuccess){
        [self enterYield:@"hide-denied" until:now+0.5];
        return NO;
    }
    self.hiddenByUs=YES;self.lastHideTime=now;
    if(cursorVisible()){[self withdrawPanel];return NO;}
    return YES;
}
- (BOOL)selectRole:(NSString *)role{
    if(role.length&&![role isEqual:@"auto"]&&!self.roles[role])return NO;
    self.forcedRole=[role isEqual:@"auto"]||!role.length?nil:role; self.lastFingerprint=nil; [self tick]; return YES;
}
- (NSDictionary *)performance{
    NSUInteger cumulative=0,p95=0,p99=0;
    for(NSUInteger i=0;i<128;i++){cumulative+=_tickGaps[i];if(!p95&&cumulative>=self.tickSamples*0.95)p95=i;if(!p99&&cumulative>=self.tickSamples*0.99)p99=i;}
    return @{@"tickSamples":@(self.tickSamples),@"tickGapP95Ms":@(p95),@"tickGapP99Ms":@(p99),@"tickGapMaxMs":@(self.tickGapMax),@"tickWorkMaxMs":@(self.tickWorkMax),@"recognitionReads":@(self.recognitionReads)};
}
- (NSDictionary *)status{
    NSPoint point=NSEvent.mouseLocation;
    NSString *pxKey=[NSString stringWithFormat:@"%ld",(long)self.pointSize*2];
    return @{@"ok":@YES,@"backend":@"screen-skin",@"running":@(self.running),@"paused":@(self.paused),@"yielding":@(self.yielding),@"yieldReason":self.yieldReason?:@"",
             @"showInScreenshots":@(self.showInScreenshots),@"panelCursor":@(self.panelCursor!=nil),
             @"remoteReason":self.remoteReason?:@"",@"pointerMonitor":@(self.pointerMonitor!=nil),@"backgroundEnabled":@(self.backgroundEnabled),@"covered":@(self.view.hidden),
             @"selection":self.forcedRole?:@"auto",@"performance":[self performance],@"hiddenByUs":@(self.hiddenByUs),
             @"systemCursorVisible":@(cursorVisible()),@"role":self.role?:@"",@"recognized":@(self.recognized),
             @"seenRoles":self.seenRoles.allObjects?:@[],@"frame":@(self.frame),
             @"frameCount":self.roles[self.role][@"variants"][self.mode][@"frames"]?:@0,
             @"sourceSHA256":self.roles[self.role][@"variants"][self.mode][@"sheets"][pxKey][@"sha256"]?:@"",
             @"framePixelHash":fingerprint((__bridge CGImageRef)self.view.image)?:@"",@"renderedFrames":@(self.renderedFrames),
             @"pointSize":@(self.pointSize),@"displayPointSize":@(self.panelCursor?self.pointSize:self.panel.frame.size.width),
             @"windowNumber":@(self.panel?self.panel.windowNumber:0),@"windowVisible":@(self.panel.isVisible),
             @"mouseX":@(point.x),@"mouseY":@(point.y),@"windowX":@(self.panel.frame.origin.x),@"windowY":@(self.panel.frame.origin.y)};
}
- (NSDictionary *)restore{
    _shake=(CCShake){0};
    _menuScreen=NSZeroRect;_menuCursorUntil=0;
    self.windowIDs=nil;self.panelReason=nil;
    self.running=NO; self.paused=NO; self.yielding=NO; self.probingHide=NO; self.yieldReason=nil; self.forcedRole=nil;
    self.remoteReason=nil; self.skydiveUntil=0;
    if(self.pointerMonitor)[NSEvent removeMonitor:self.pointerMonitor];
    self.pointerMonitor=nil; self.controllers=nil;
    if(![self releaseControl])return @{@"ok":@NO,@"message":@"指针控制释放失败，恢复进程将继续处理。"};
    if(self.panel){
        NSInteger number=self.panel.windowNumber;
        if(number>0)self.retiringWindow=(CGWindowID)number;
        self.panel.alphaValue=0;
        [self.panel orderOut:nil];
        [self.panel close];
        self.panel=nil; self.view=nil; self.sheets=nil; self.roles=nil;
    }
    if(self.retiringWindow){
        [CATransaction flush];
        double limit=CCNow()+0.15;
        while(!windowRemoved(self.retiringWindow)){
            if(CCNow()>=limit)return @{@"ok":@NO,@"message":@"旧指针窗口尚未消失，已中止切换。请稍后重试。"};
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
            [NSApp updateWindows]; [CATransaction flush];
        }
        self.retiringWindow=0;
    }
    return @{@"ok":@YES,@"message":@"皮肤已停止，已释放本程序的指针控制。"};
}
- (void)dealloc{
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    [self restore];
}
@end
