#import "CCApp.h"
#import "CCSession.h"
#import "CCStorage.h"
#import "CCSafety.h"
#import <ImageIO/ImageIO.h>
#import <Carbon/Carbon.h>
#import <QuartzCore/QuartzCore.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <math.h>
#include <string.h>

static const NSInteger kSizeSteps[5] = {24, 32, 40, 48, 64};
static NSInteger sizeForIndex(NSInteger idx){if(idx<0)idx=0;if(idx>4)idx=4;return kSizeSteps[idx];}
static NSInteger indexForSize(NSInteger size){
    for(NSInteger i=0;i<5;i++)if(kSizeSteps[i]==size)return i;
    return 1;
}

static NSImage *sfIcon(NSString *name, CGFloat ptSize, NSFontWeight weight){
    if(@available(macOS 11.0, *)){
        NSImage *im=[NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
        if(im){
            NSImageSymbolConfiguration *cfg=[NSImageSymbolConfiguration configurationWithPointSize:ptSize weight:weight];
            NSImage *styled=[im imageWithSymbolConfiguration:cfg];
            return styled?:im;
        }
    }
    return nil;
}

static NSImage *menuBarCatIcon(BOOL active, BOOL paused){
    NSImage *im=[NSImage imageWithSize:NSMakeSize(18,18) flipped:NO drawingHandler:^BOOL(NSRect rect){
        (void)rect;
        [NSColor.blackColor setStroke]; [NSColor.blackColor setFill];
        NSBezierPath *head=[NSBezierPath bezierPath];
        head.lineWidth=1.5; head.lineJoinStyle=NSLineJoinStyleRound; head.lineCapStyle=NSLineCapStyleRound;
        // Minimal cat silhouette: left ear -> top -> right ear -> cheeks -> chin
        [head moveToPoint:NSMakePoint(3.2,8.5)];
        [head lineToPoint:NSMakePoint(3.0,14.8)];
        [head lineToPoint:NSMakePoint(6.8,12.2)];
        [head lineToPoint:NSMakePoint(11.2,12.2)];
        [head lineToPoint:NSMakePoint(15.0,14.8)];
        [head lineToPoint:NSMakePoint(14.8,8.5)];
        [head curveToPoint:NSMakePoint(9.0,3.2) controlPoint1:NSMakePoint(14.8,5.0) controlPoint2:NSMakePoint(12.2,3.2)];
        [head curveToPoint:NSMakePoint(3.2,8.5) controlPoint1:NSMakePoint(5.8,3.2) controlPoint2:NSMakePoint(3.2,5.0)];
        [head closePath];
        if(active&&!paused){
            [head fill];
            [NSGraphicsContext.currentContext setCompositingOperation:NSCompositingOperationClear];
            [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(6.0,7.5,1.8,1.8)] fill];
            [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(10.2,7.5,1.8,1.8)] fill];
        }else{
            [head stroke];
            if(paused){
                NSBezierPath *bar=[NSBezierPath bezierPath]; bar.lineWidth=1.6;
                [bar moveToPoint:NSMakePoint(7.3,6.2)]; [bar lineToPoint:NSMakePoint(7.3,9.6)];
                [bar moveToPoint:NSMakePoint(10.7,6.2)]; [bar lineToPoint:NSMakePoint(10.7,9.6)];
                [bar stroke];
            }else{
                [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(6.2,7.6,1.5,1.5)] fill];
                [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(10.3,7.6,1.5,1.5)] fill];
            }
        }
        return YES;
    }];
    im.template=YES;
    return im;
}

static NSTextField *makeLabel(NSString *text, CGFloat size, NSFontWeight weight, NSColor *color){
    NSTextField *f=[NSTextField labelWithString:text?:@""];
    f.font=[NSFont systemFontOfSize:size weight:weight];
    f.textColor=color?:NSColor.labelColor;
    f.lineBreakMode=NSLineBreakByTruncatingTail;
    f.translatesAutoresizingMaskIntoConstraints=NO;
    return f;
}

// MARK: - Interactive Hero Stage Preview
@interface CCStageView : NSView
@property(nonatomic,strong) NSDictionary *role,*variant;
@property(nonatomic,strong) id sheet;
@property(nonatomic,strong) NSTimer *timer;
@property(nonatomic) NSInteger pointSize,pixels,animationFrame;
@property(nonatomic) double started,clickTime;
@property(nonatomic) NSPoint clickPoint;
@property(nonatomic) BOOL hasClick,paused;
- (void)loadRole:(NSDictionary *)role mode:(NSString *)mode pointSize:(NSInteger)size;
@end

@implementation CCStageView
- (BOOL)isFlipped{return YES;}
- (instancetype)initWithFrame:(NSRect)rect{
    self=[super initWithFrame:rect]; if(!self)return nil;
    self.wantsLayer=YES; self.layer.cornerRadius=16; self.layer.masksToBounds=YES;
    self.started=CCNow(); self.animationFrame=0;
    NSNotificationCenter *nc=NSNotificationCenter.defaultCenter;
    for(NSString *name in @[NSApplicationDidBecomeActiveNotification,NSApplicationDidResignActiveNotification,
                            NSApplicationDidHideNotification,NSApplicationDidUnhideNotification,
                            NSWindowDidChangeOcclusionStateNotification])
        [nc addObserver:self selector:@selector(previewVisibilityChanged:) name:name object:nil];
    return self;
}
- (void)viewDidMoveToWindow{
    [super viewDidMoveToWindow];
    [self updatePreviewTimer];
}
- (void)setPaused:(BOOL)paused{
    _paused=paused;
    [self updatePreviewTimer];
}
- (void)previewVisibilityChanged:(NSNotification *)note{
    if(note.object==NSApp||note.object==self.window)[self updatePreviewTimer];
}
- (void)updatePreviewTimer{
    BOOL visible=self.window.isVisible&&(self.window.occlusionState&NSWindowOcclusionStateVisible)
        &&NSApp.isActive&&!NSApp.isHidden&&!self.window.isMiniaturized;
    if(self.paused||!visible||([self.variant[@"frames"] integerValue]<=1&&!self.hasClick)){
        [self.timer invalidate];self.timer=nil;
        return;
    }
    if(self.timer)return;
    __weak CCStageView *weakSelf=self;
    self.timer=[NSTimer timerWithTimeInterval:1.0/30.0 repeats:YES block:^(NSTimer *t){
        (void)t; CCStageView *s=weakSelf;
        if(!s)return;
        BOOL redraw=NO;
        NSInteger n=[s.variant[@"frames"] integerValue]; double d=[s.variant[@"secondsPerFrame"] doubleValue];
        if(n>1&&d>0){
            NSInteger idx=(NSInteger)((CCNow()-s.started)/d)%n;
            if(idx!=s.animationFrame){s.animationFrame=idx;redraw=YES;}
        }
        if(s.hasClick){
            if(CCNow()-s.clickTime>0.45){s.hasClick=NO;[s updatePreviewTimer];}
            redraw=YES;
        }
        if(redraw)s.needsDisplay=YES;
    }];
    [NSRunLoop.mainRunLoop addTimer:self.timer forMode:NSRunLoopCommonModes];
}
- (void)dealloc{[NSNotificationCenter.defaultCenter removeObserver:self];[self.timer invalidate];}
- (void)loadRole:(NSDictionary *)role mode:(NSString *)mode pointSize:(NSInteger)size{
    NSDictionary *variant=role[@"variants"][mode];
    BOOL reuse=self.sheet&&self.variant==variant;
    self.role=role; self.variant=variant; self.pointSize=size; self.pixels=96;
    self.started=CCNow(); self.animationFrame=0;
    if(!reuse){
        CGImageRef decoded=CCLoadVariantStrip(role,mode,(size_t)self.pixels,NULL);
        self.sheet=decoded?CFBridgingRelease(decoded):nil;
    }
    [self updatePreviewTimer];
    self.needsDisplay=YES;
    [self.window invalidateCursorRectsForView:self];
}
- (void)resetCursorRects{
    [super resetCursorRects]; if(!self.sheet)return;
    CGImageRef frame=CGImageCreateWithImageInRect((__bridge CGImageRef)self.sheet,CGRectMake(0,0,self.pixels,self.pixels));
    if(!frame)return;
    NSImage *image=[[NSImage alloc]initWithCGImage:frame size:NSMakeSize(self.pointSize,self.pointSize)]; CGImageRelease(frame);
    NSCursor *c=[[NSCursor alloc]initWithImage:image hotSpot:NSMakePoint([self.role[@"hotspotX"] doubleValue]*self.pointSize,[self.role[@"hotspotY"] doubleValue]*self.pointSize)];
    [self addCursorRect:self.bounds cursor:c];
}
- (void)mouseDown:(NSEvent *)event{
    self.clickPoint=[self convertPoint:event.locationInWindow fromView:nil];
    self.hasClick=YES; self.clickTime=CCNow(); self.needsDisplay=YES;
    [self updatePreviewTimer];
}
- (void)drawRect:(NSRect)dirty{
    (void)dirty;
    [[NSColor.controlBackgroundColor colorWithAlphaComponent:0.95] setFill];
    NSRectFill(self.bounds);
    // Subtle checkerboard so light/dark cursor edges are both crisp.
    CGFloat step=18;
    NSColor *tile=[NSColor.separatorColor colorWithAlphaComponent:0.09];
    [tile setFill];
    for(int y=0;y<(int)ceil(self.bounds.size.height/step);y++)
        for(int x=0;x<(int)ceil(self.bounds.size.width/step);x++)
            if((x+y)%2==0)NSRectFill(NSMakeRect(x*step,y*step,step,step));
    // Hairline border
    NSBezierPath *border=[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(self.bounds,0.5,0.5) xRadius:16 yRadius:16];
    [[NSColor.separatorColor colorWithAlphaComponent:0.35] setStroke]; border.lineWidth=1; [border stroke];

    if(self.sheet){
        // Keep preview centered inside the safe area below top overlay badges (y: 38..212).
        CGFloat t=(CGFloat)(self.pointSize-24)/40.0;
        CGFloat side=floor(88.0+MAX(0,MIN(1,t))*52.0);
        CGFloat safeTop=38.0, safeHeight=MAX(side, self.bounds.size.height-safeTop-12.0);
        NSRect rect=NSMakeRect(floor((self.bounds.size.width-side)/2),floor(safeTop+(safeHeight-side)/2),side,side);
        CGImageRef raw=CGImageCreateWithImageInRect((__bridge CGImageRef)self.sheet,CGRectMake(0,self.animationFrame*self.pixels,self.pixels,self.pixels));
        if(raw){
            NSImage *im=[[NSImage alloc]initWithCGImage:raw size:NSMakeSize(self.pixels,self.pixels)]; CGImageRelease(raw);
            [im drawInRect:rect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:@{NSImageHintInterpolation:@(NSImageInterpolationHigh)}];
        }
        CGFloat hx=rect.origin.x+[self.role[@"hotspotX"] doubleValue]*side;
        CGFloat hy=rect.origin.y+[self.role[@"hotspotY"] doubleValue]*side;
        [[NSColor.controlAccentColor colorWithAlphaComponent:0.85] setStroke];
        NSBezierPath *cross=[NSBezierPath bezierPath]; cross.lineWidth=1.25;
        [cross moveToPoint:NSMakePoint(hx-6,hy)]; [cross lineToPoint:NSMakePoint(hx+6,hy)];
        [cross moveToPoint:NSMakePoint(hx,hy-6)]; [cross lineToPoint:NSMakePoint(hx,hy+6)];
        [cross stroke];
    }
    if(self.hasClick){
        CGFloat p=(CGFloat)MIN(1.0,(CCNow()-self.clickTime)/0.45);
        CGFloat r=6.0+p*18.0;
        [[NSColor.controlAccentColor colorWithAlphaComponent:(1.0-p)*0.8] setStroke];
        NSBezierPath *ring=[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(self.clickPoint.x-r,self.clickPoint.y-r,r*2,r*2)];
        ring.lineWidth=2.0; [ring stroke];
    }
}
@end

// MARK: - Main Controller
@interface CCAppController ()
@property(nonatomic,strong) NSWindow *window;
@property(nonatomic,strong) NSPopover *guide;
@property(nonatomic,strong) NSArray *guideSteps;
@property(nonatomic) NSUInteger guideIndex;
@property(nonatomic,strong) CCStageView *stage;
@property(nonatomic,strong) NSTextField *roleBadge,*modeHint,*sizeValueLabel,*feedbackLabel;
@property(nonatomic,strong) NSButton *pinButton,*loginIconButton,*moreButton,*primaryButton,*secondaryButton;
@property(nonatomic,strong) NSButton *screenshotCheckbox;
@property(nonatomic,strong) NSSegmentedControl *backendSegment;
@property(nonatomic,strong) NSSlider *sizeSlider;
@property(nonatomic,strong) NSMutableArray<NSButton*> *roleButtons;
@property(nonatomic,strong) NSStatusItem *statusItem;
@property(nonatomic,strong) NSMenuItem *menuStatusItem,*menuPauseItem,*menuRestoreItem,*menuStaticItem,*menuCompatItem;
@property(nonatomic,strong) NSTask *worker;
@property(nonatomic,strong) NSPipe *inputPipe,*outputPipe;
@property(nonatomic,strong) NSMutableData *readBuffer;
@property(nonatomic,strong) NSTimer *heartbeat;
@property(nonatomic,strong) NSArray *roles;
@property(nonatomic,strong) NSDictionary *lastEvent,*confirmedSettings;
@property(nonatomic,copy) NSString *runningBackend,*runningMode,*nativeVariant,*remoteReason,*confirmedAppliedRole;
@property(nonatomic) NSInteger selectedRoleIndex,runningSize;
@property(nonatomic) NSUInteger roleRequestSeq,latestRoleRequestSeq,activationRequestSeq;
@property(nonatomic) BOOL ready,busy,active,trial,paused,closing,autoConfirm,suspended,systemEnding,fixedRole,staticDebug;
@property(nonatomic) BOOL hasPendingRoleSelection,pendingRoleShouldPersist,roleSelectionQueued,activationDeferred;
@property(nonatomic) double nextRetry,trialDeadline;
@property(nonatomic) NSUInteger retryCount;
@property(nonatomic) EventHotKeyRef hotKey;
@property(nonatomic) EventHandlerRef eventHandler;
@end

static OSStatus rescueHotkey(EventHandlerCallRef next,EventRef event,void *context){
    (void)next;(void)event;
    CCAppController *c=(__bridge CCAppController *)context;
    [c performSelectorOnMainThread:@selector(restore:) withObject:nil waitUntilDone:NO];
    return noErr;
}

@implementation CCAppController
- (NSString *)selectedBackend{return self.backendSegment.selectedSegment==1?@"native":@"skin";}
- (NSString *)selectedMode{
    if(self.staticDebug)return @"static";
    if([[self selectedBackend] isEqual:@"skin"])return @"full";
    return [self.nativeVariant isEqual:@"compatible"]?@"compatible":@"smooth";
}
- (NSInteger)selectedPointSize{return sizeForIndex(self.sizeSlider.integerValue);}
- (NSString *)selectedRoleID{
    if(self.selectedRoleIndex<0||self.selectedRoleIndex>=(NSInteger)self.roles.count)return @"normal";
    return self.roles[self.selectedRoleIndex][@"id"]?:@"normal";
}
- (BOOL)settingsChangedWhileActive{
    if(!self.active)return NO;
    return ![self.runningBackend isEqual:[self selectedBackend]]||
           ![self.runningMode isEqual:[self selectedMode]]||
           self.runningSize!=[self selectedPointSize];
}

- (void)applicationDidFinishLaunching:(NSNotification *)n{
    (void)n; NSError *e=nil; NSDictionary *m=CCLoadManifest(&e);
    self.roles=m[@"roles"]?:@[];
    self.nativeVariant=@"smooth";
    self.selectedRoleIndex=0;
    self.confirmedSettings=CCSessionSettings();
    [self buildMainMenu];
    [self buildWindow];
    [self buildStatusItem];
    [self installRescueKey];
    [self loadSavedSelections];
    [self syncStageAndStrip];
    if(![NSProcessInfo.processInfo.arguments containsObject:@"--background"]){
        [self.window makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES];
    }
    [[NSDistributedNotificationCenter defaultCenter] addObserver:self selector:@selector(externalStop:) name:CCRestoreNotification() object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(screenParametersChanged:) name:NSApplicationDidChangeScreenParametersNotification object:nil];
    NSNotificationCenter *nc=NSWorkspace.sharedWorkspace.notificationCenter;
    [nc addObserver:self selector:@selector(systemEnding:) name:NSWorkspaceWillPowerOffNotification object:nil];
    [nc addObserver:self selector:@selector(sessionSuspended:) name:NSWorkspaceWillSleepNotification object:nil];
    [nc addObserver:self selector:@selector(sessionSuspended:) name:NSWorkspaceSessionDidResignActiveNotification object:nil];
    [nc addObserver:self selector:@selector(sessionResumed:) name:NSWorkspaceDidWakeNotification object:nil];
    [nc addObserver:self selector:@selector(sessionResumed:) name:NSWorkspaceSessionDidBecomeActiveNotification object:nil];

    __weak CCAppController *weakSelf=self;
    self.heartbeat=[NSTimer timerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *t){
        (void)t; CCAppController *s=weakSelf; if(!s)return;
        if(s.worker.isRunning)[s send:@{@"cmd":@"ping",@"reportRemote":@YES}];
        if(!s.closing&&!s.suspended&&!s.paused&&!s.remoteReason.length&&[s.confirmedSettings[@"enabled"] boolValue]&&
           CCNow()>=s.nextRetry&&!s.busy&&!s.active&&!s.trial&&s.retryCount<3){
            s.nextRetry=CCNow()+10; s.retryCount++;
            if(!s.worker.isRunning)[s launchWorker:nil];
            else if(s.ready)[s resumeConfirmed];
        }
        if(s.trial){
            NSInteger left=(NSInteger)ceil(MAX(0,s.trialDeadline-CCNow()));
            s.primaryButton.title=[NSString stringWithFormat:@"保留使用（%ld 秒）",(long)left];
            if(left<=0)s.primaryButton.enabled=NO;
        }
    }];
    [NSRunLoop.mainRunLoop addTimer:self.heartbeat forMode:NSRunLoopCommonModes];
    if(!m){[self showFeedback:e.localizedDescription error:YES];return;}
    [self launchWorker:nil];
}

- (void)loadSavedSelections{
    NSDictionary *saved=self.confirmedSettings;
    self.screenshotCheckbox.state=[saved[@"showInScreenshots"] boolValue]?NSControlStateValueOn:NSControlStateValueOff;
    NSString *backend=saved[@"backend"];
    if([backend isEqual:@"native"])self.backendSegment.selectedSegment=1;
    else self.backendSegment.selectedSegment=0;
    NSString *mode=saved[@"mode"];
    if([mode isEqual:@"compatible"])self.nativeVariant=@"compatible";
    else if([mode isEqual:@"static"])self.staticDebug=YES;
    NSInteger sz=[saved[@"size"] integerValue];
    self.sizeSlider.integerValue=sz?indexForSize(sz):1;
    NSString *role=saved[@"role"];
    self.fixedRole=(role&&![role isEqual:@"auto"]);
    for(NSUInteger i=0;i<self.roles.count;i++)
        if([self.roles[i][@"id"] isEqual:role]){self.selectedRoleIndex=(NSInteger)i;break;}
    BOOL loginOn=saved[@"login"]?[saved[@"login"] boolValue]:YES;
    self.loginIconButton.state=loginOn?NSControlStateValueOn:NSControlStateValueOff;
    [self refreshLoginIconAppearance];
}

- (void)buildMainMenu{
    NSMenu *main=[NSMenu new]; NSMenuItem *appItem=[NSMenuItem new]; [main addItem:appItem];
    NSMenu *app=[NSMenu new]; appItem.submenu=app;
    NSMenuItem *about=[[NSMenuItem alloc]initWithTitle:@"关于 CatCursor" action:@selector(help:) keyEquivalent:@""]; about.target=self; [app addItem:about];
    [app addItem:NSMenuItem.separatorItem];
    NSMenuItem *r=[[NSMenuItem alloc]initWithTitle:@"恢复系统指针" action:@selector(restore:) keyEquivalent:@"r"]; r.target=self;
    r.keyEquivalentModifierMask=NSEventModifierFlagCommand|NSEventModifierFlagOption|NSEventModifierFlagControl; [app addItem:r];
    NSMenuItem *hide=[[NSMenuItem alloc]initWithTitle:@"隐藏窗口" action:@selector(hide:) keyEquivalent:@"h"]; hide.target=NSApp; [app addItem:hide];
    NSMenuItem *q=[[NSMenuItem alloc]initWithTitle:@"恢复并退出" action:@selector(quit:) keyEquivalent:@"q"]; q.target=self; [app addItem:q];
    NSMenuItem *winItem=[NSMenuItem new]; winItem.title=@"窗口"; [main addItem:winItem];
    NSMenu *w=[NSMenu new]; winItem.submenu=w;
    NSMenuItem *show=[[NSMenuItem alloc]initWithTitle:@"打开面板" action:@selector(showWindow:) keyEquivalent:@"1"]; show.target=self; [w addItem:show];
    NSMenuItem *min=[[NSMenuItem alloc]initWithTitle:@"最小化" action:@selector(performMiniaturize:) keyEquivalent:@"m"]; [w addItem:min];
    NSApp.mainMenu=main;
}

- (void)buildStatusItem{
    self.statusItem=[NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    self.statusItem.button.image=menuBarCatIcon(NO,NO);
    self.statusItem.button.toolTip=@"CatCursor";
    NSMenu *m=[NSMenu new];
    self.menuStatusItem=[[NSMenuItem alloc]initWithTitle:@"未启用" action:nil keyEquivalent:@""];
    self.menuStatusItem.enabled=NO; [m addItem:self.menuStatusItem];
    [m addItem:NSMenuItem.separatorItem];
    self.menuPauseItem=[[NSMenuItem alloc]initWithTitle:@"暂停让位" action:@selector(togglePause:) keyEquivalent:@""];
    self.menuPauseItem.target=self; self.menuPauseItem.hidden=YES; [m addItem:self.menuPauseItem];
    NSMenuItem *open=[[NSMenuItem alloc]initWithTitle:@"打开控制面板" action:@selector(showWindow:) keyEquivalent:@""]; open.target=self; [m addItem:open];
    self.menuRestoreItem=[[NSMenuItem alloc]initWithTitle:@"恢复系统指针" action:@selector(restore:) keyEquivalent:@""]; self.menuRestoreItem.target=self; [m addItem:self.menuRestoreItem];
    [m addItem:NSMenuItem.separatorItem];
    NSMenuItem *quit=[[NSMenuItem alloc]initWithTitle:@"恢复并退出" action:@selector(quit:) keyEquivalent:@""]; quit.target=self; [m addItem:quit];
    self.statusItem.menu=m;
}

- (void)buildWindow{
    NSWindowStyleMask mask=NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable|NSWindowStyleMaskFullSizeContentView;
    self.window=[[NSWindow alloc]initWithContentRect:NSMakeRect(0,0,520,572) styleMask:mask backing:NSBackingStoreBuffered defer:NO];
    self.window.title=@"CatCursor"; self.window.titleVisibility=NSWindowTitleHidden;
    self.window.titlebarAppearsTransparent=YES; self.window.movableByWindowBackground=YES;
    self.window.delegate=self; self.window.releasedWhenClosed=NO;
    [self.window center];

    NSVisualEffectView *root=[[NSVisualEffectView alloc]initWithFrame:self.window.contentView.bounds];
    root.material=NSVisualEffectMaterialWindowBackground; root.blendingMode=NSVisualEffectBlendingModeBehindWindow;
    root.state=NSVisualEffectStateFollowsWindowActiveState;
    root.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
    self.window.contentView=root;

    // 1. Minimal Top Bar
    NSTextField *brand=makeLabel(@"CatCursor",14,NSFontWeightSemibold,NSColor.labelColor);
    NSTextField *ver=makeLabel(@"V1.7 · 2.1.5",11,NSFontWeightMedium,NSColor.secondaryLabelColor);
    self.loginIconButton=[NSButton buttonWithTitle:@"" target:self action:@selector(loginChanged:)];
    self.loginIconButton.bordered=NO; self.loginIconButton.buttonType=NSButtonTypeToggle;
    self.loginIconButton.imageScaling=NSImageScaleProportionallyDown;
    self.loginIconButton.translatesAutoresizingMaskIntoConstraints=NO;
    self.loginIconButton.toolTip=@"登录自动开启";

    self.moreButton=[NSButton buttonWithTitle:@"" target:self action:@selector(showMoreMenu:)];
    self.moreButton.bordered=NO; self.moreButton.imageScaling=NSImageScaleProportionallyDown;
    self.moreButton.translatesAutoresizingMaskIntoConstraints=NO;
    self.moreButton.image=sfIcon(@"ellipsis.circle",15,NSFontWeightRegular);
    if(!self.moreButton.image)self.moreButton.title=@"···";
    self.moreButton.toolTip=@"更多选项";

    [root addSubview:brand]; [root addSubview:ver];
    [root addSubview:self.loginIconButton]; [root addSubview:self.moreButton];

    // 2. Hero Interactive Stage
    self.stage=[[CCStageView alloc]initWithFrame:NSZeroRect];
    self.stage.translatesAutoresizingMaskIntoConstraints=NO;
    [root addSubview:self.stage];

    NSView *badgeWrap=[NSView new]; badgeWrap.wantsLayer=YES; badgeWrap.layer.cornerRadius=9;
    badgeWrap.layer.backgroundColor=[NSColor.windowBackgroundColor colorWithAlphaComponent:0.82].CGColor;
    badgeWrap.translatesAutoresizingMaskIntoConstraints=NO;
    self.roleBadge=makeLabel(@"",11,NSFontWeightMedium,NSColor.labelColor);
    [badgeWrap addSubview:self.roleBadge];
    [self.stage addSubview:badgeWrap];

    self.pinButton=[NSButton buttonWithTitle:@" 固定此猫" target:self action:@selector(togglePinRole:)];
    self.pinButton.bezelStyle=NSBezelStyleRecessed; self.pinButton.showsBorderOnlyWhileMouseInside=NO;
    self.pinButton.font=[NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
    self.pinButton.image=sfIcon(@"pin",11,NSFontWeightMedium);
    self.pinButton.imagePosition=NSImageLeft;
    self.pinButton.translatesAutoresizingMaskIntoConstraints=NO;
    self.pinButton.toolTip=@"全桌面固定使用这只猫猫（系统全帧 30 帧模式）";
    [self.stage addSubview:self.pinButton];

    // 3. Visual Horizontal Cat Strip (17 cats by icon, clipped cleanly with overlay scroller)
    NSScrollView *stripScroll=[NSScrollView new];
    stripScroll.hasHorizontalScroller=YES; stripScroll.hasVerticalScroller=NO;
    stripScroll.scrollerStyle=NSScrollerStyleOverlay;
    stripScroll.autohidesScrollers=YES; stripScroll.drawsBackground=NO; stripScroll.borderType=NSNoBorder;
    stripScroll.wantsLayer=YES; stripScroll.layer.masksToBounds=YES;
    stripScroll.translatesAutoresizingMaskIntoConstraints=NO;
    NSView *stripDoc=[[NSView alloc]initWithFrame:NSMakeRect(0,0,MAX(480,(CGFloat)self.roles.count*54+8),68)];
    self.roleButtons=[NSMutableArray array];
    for(NSUInteger i=0;i<self.roles.count;i++){
        NSDictionary *r=self.roles[i];
        NSButton *b=[[NSButton alloc]initWithFrame:NSMakeRect(4+i*54,10,48,48)];
        b.bordered=NO; b.title=@""; b.tag=(NSInteger)i; b.target=self; b.action=@selector(selectRoleTile:);
        b.wantsLayer=YES; b.layer.cornerRadius=11; b.layer.borderWidth=1.5;
        b.toolTip=[NSString stringWithFormat:@"%@（%@ 帧）",r[@"title"],r[@"originalFrames"]];
        NSData *d=CCAssetData(r[@"variants"][@"static"][@"sheets"][@"64"],NULL);
        if(d){NSImage *im=[[NSImage alloc]initWithData:d]; im.size=NSMakeSize(34,34); b.image=im; b.imageScaling=NSImageScaleProportionallyDown;}
        [stripDoc addSubview:b]; [self.roleButtons addObject:b];
    }
    stripScroll.documentView=stripDoc;
    [root addSubview:stripScroll];

    // 4. Compact Mode & Size Card
    NSView *card=[NSView new]; card.wantsLayer=YES; card.layer.cornerRadius=12;
    card.layer.backgroundColor=[NSColor.controlBackgroundColor colorWithAlphaComponent:0.65].CGColor;
    card.layer.borderWidth=1; card.layer.borderColor=[NSColor.separatorColor colorWithAlphaComponent:0.28].CGColor;
    card.translatesAutoresizingMaskIntoConstraints=NO;
    [root addSubview:card];

    self.backendSegment=[NSSegmentedControl segmentedControlWithLabels:@[@"系统全帧",@"轻量 24 帧"]
                                                          trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                target:self action:@selector(optionsChanged:)];
    self.backendSegment.segmentStyle=NSSegmentStyleRounded;
    self.backendSegment.selectedSegment=0;
    self.backendSegment.translatesAutoresizingMaskIntoConstraints=NO;
    NSImage *film=sfIcon(@"film.stack",12,NSFontWeightMedium);
    NSImage *shield=sfIcon(@"checkmark.shield",12,NSFontWeightMedium);
    if(film)[self.backendSegment setImage:film forSegment:0];
    if(shield)[self.backendSegment setImage:shield forSegment:1];
    self.modeHint=makeLabel(@"",11,NSFontWeightRegular,NSColor.secondaryLabelColor);

    NSImageView *smallCur=[[NSImageView alloc]initWithFrame:NSZeroRect];
    smallCur.image=sfIcon(@"cursorarrow",11,NSFontWeightRegular); smallCur.contentTintColor=NSColor.secondaryLabelColor;
    smallCur.translatesAutoresizingMaskIntoConstraints=NO;
    NSImageView *largeCur=[[NSImageView alloc]initWithFrame:NSZeroRect];
    largeCur.image=sfIcon(@"cursorarrow",16,NSFontWeightMedium); largeCur.contentTintColor=NSColor.secondaryLabelColor;
    largeCur.translatesAutoresizingMaskIntoConstraints=NO;

    self.sizeSlider=[NSSlider sliderWithValue:1 minValue:0 maxValue:4 target:self action:@selector(optionsChanged:)];
    self.sizeSlider.numberOfTickMarks=5; self.sizeSlider.allowsTickMarkValuesOnly=YES; self.sizeSlider.continuous=YES;
    self.sizeSlider.translatesAutoresizingMaskIntoConstraints=NO;
    self.sizeValueLabel=makeLabel(@"32 pt",12,NSFontWeightMedium,NSColor.labelColor);
    self.sizeValueLabel.font=[NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightMedium];
    self.sizeValueLabel.alignment=NSTextAlignmentRight;
    self.screenshotCheckbox=[NSButton checkboxWithTitle:@"系统截屏时保留猫猫" target:self action:@selector(screenshotChanged:)];
    self.screenshotCheckbox.translatesAutoresizingMaskIntoConstraints=NO;
    [self.screenshotCheckbox setContentCompressionResistancePriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    [card addSubview:self.screenshotCheckbox];

    [card addSubview:self.backendSegment]; [card addSubview:self.modeHint];
    [card addSubview:smallCur]; [card addSubview:self.sizeSlider]; [card addSubview:largeCur]; [card addSubview:self.sizeValueLabel];

    // 5. Context-Aware Primary Action Dock
    self.primaryButton=[NSButton buttonWithTitle:@"启用猫猫指针" target:self action:@selector(primaryAction:)];
    self.primaryButton.bezelStyle=NSBezelStyleRounded;
    if(@available(macOS 11.0, *))self.primaryButton.controlSize=NSControlSizeLarge;
    self.primaryButton.keyEquivalent=@"\r"; self.primaryButton.translatesAutoresizingMaskIntoConstraints=NO;

    self.secondaryButton=[NSButton buttonWithTitle:@"恢复原指针" target:self action:@selector(secondaryAction:)];
    self.secondaryButton.bezelStyle=NSBezelStyleRounded;
    if(@available(macOS 11.0, *))self.secondaryButton.controlSize=NSControlSizeLarge;
    self.secondaryButton.keyEquivalent=@"\x1b"; self.secondaryButton.translatesAutoresizingMaskIntoConstraints=NO;

    NSStackView *actionRow=[NSStackView stackViewWithViews:@[self.primaryButton,self.secondaryButton]];
    actionRow.orientation=NSUserInterfaceLayoutOrientationHorizontal; actionRow.spacing=10;
    actionRow.distribution=NSStackViewDistributionFillProportionally;
    actionRow.translatesAutoresizingMaskIntoConstraints=NO;
    [root addSubview:actionRow];

    self.feedbackLabel=makeLabel(@"",11,NSFontWeightRegular,NSColor.secondaryLabelColor);
    self.feedbackLabel.alignment=NSTextAlignmentCenter;
    [root addSubview:self.feedbackLabel];

    [NSLayoutConstraint activateConstraints:@[
        [brand.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:78],
        [brand.topAnchor constraintEqualToAnchor:root.topAnchor constant:13],
        [ver.leadingAnchor constraintEqualToAnchor:brand.trailingAnchor constant:8],
        [ver.centerYAnchor constraintEqualToAnchor:brand.centerYAnchor],
        [self.moreButton.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-16],
        [self.moreButton.centerYAnchor constraintEqualToAnchor:brand.centerYAnchor],
        [self.moreButton.widthAnchor constraintEqualToConstant:24], [self.moreButton.heightAnchor constraintEqualToConstant:24],
        [self.loginIconButton.trailingAnchor constraintEqualToAnchor:self.moreButton.leadingAnchor constant:-6],
        [self.loginIconButton.centerYAnchor constraintEqualToAnchor:brand.centerYAnchor],
        [self.loginIconButton.widthAnchor constraintEqualToConstant:24], [self.loginIconButton.heightAnchor constraintEqualToConstant:24],

        [self.stage.topAnchor constraintEqualToAnchor:root.topAnchor constant:48],
        [self.stage.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:20],
        [self.stage.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-20],
        [self.stage.heightAnchor constraintEqualToConstant:224],

        [badgeWrap.topAnchor constraintEqualToAnchor:self.stage.topAnchor constant:10],
        [badgeWrap.leadingAnchor constraintEqualToAnchor:self.stage.leadingAnchor constant:10],
        [self.roleBadge.topAnchor constraintEqualToAnchor:badgeWrap.topAnchor constant:3],
        [self.roleBadge.bottomAnchor constraintEqualToAnchor:badgeWrap.bottomAnchor constant:-3],
        [self.roleBadge.leadingAnchor constraintEqualToAnchor:badgeWrap.leadingAnchor constant:8],
        [self.roleBadge.trailingAnchor constraintEqualToAnchor:badgeWrap.trailingAnchor constant:-8],

        [self.pinButton.topAnchor constraintEqualToAnchor:self.stage.topAnchor constant:9],
        [self.pinButton.trailingAnchor constraintEqualToAnchor:self.stage.trailingAnchor constant:-10],

        [stripScroll.topAnchor constraintEqualToAnchor:self.stage.bottomAnchor constant:16],
        [stripScroll.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:20],
        [stripScroll.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-20],
        [stripScroll.heightAnchor constraintEqualToConstant:68],

        [card.topAnchor constraintEqualToAnchor:stripScroll.bottomAnchor constant:16],
        [card.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:20],
        [card.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-20],
        [card.heightAnchor constraintEqualToConstant:98],

        [self.backendSegment.topAnchor constraintEqualToAnchor:card.topAnchor constant:14],
        [self.backendSegment.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:14],
        [self.modeHint.centerYAnchor constraintEqualToAnchor:self.backendSegment.centerYAnchor],
        [self.modeHint.leadingAnchor constraintEqualToAnchor:self.backendSegment.trailingAnchor constant:12],
        [self.modeHint.trailingAnchor constraintLessThanOrEqualToAnchor:card.trailingAnchor constant:-14],

        [smallCur.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
        [smallCur.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-16],
        [smallCur.widthAnchor constraintEqualToConstant:16],
        [self.sizeSlider.leadingAnchor constraintEqualToAnchor:smallCur.trailingAnchor constant:8],
        [self.sizeSlider.centerYAnchor constraintEqualToAnchor:smallCur.centerYAnchor],
        [largeCur.leadingAnchor constraintEqualToAnchor:self.sizeSlider.trailingAnchor constant:8],
        [largeCur.centerYAnchor constraintEqualToAnchor:smallCur.centerYAnchor],
        [largeCur.widthAnchor constraintEqualToConstant:20],
        [self.sizeValueLabel.leadingAnchor constraintEqualToAnchor:largeCur.trailingAnchor constant:8],
        [self.screenshotCheckbox.leadingAnchor constraintEqualToAnchor:self.sizeValueLabel.trailingAnchor constant:18],
        [self.screenshotCheckbox.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-14],
        [self.screenshotCheckbox.centerYAnchor constraintEqualToAnchor:smallCur.centerYAnchor],
        [self.sizeValueLabel.centerYAnchor constraintEqualToAnchor:smallCur.centerYAnchor],
        [self.sizeValueLabel.widthAnchor constraintEqualToConstant:44],

        [actionRow.topAnchor constraintEqualToAnchor:card.bottomAnchor constant:16],
        [actionRow.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:20],
        [actionRow.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-20],
        [actionRow.heightAnchor constraintEqualToConstant:40],

        [self.feedbackLabel.topAnchor constraintEqualToAnchor:actionRow.bottomAnchor constant:12],
        [self.feedbackLabel.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:20],
        [self.feedbackLabel.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-20],
    ]];
}

// MARK: - Visual Sync & Actions
- (void)refreshLoginIconAppearance{
    BOOL on=(self.loginIconButton.state==NSControlStateValueOn);
    NSImage *im=sfIcon(on?@"bolt.circle.fill":@"bolt.circle",16,on?NSFontWeightSemibold:NSFontWeightRegular);
    self.loginIconButton.image=im;
    self.loginIconButton.contentTintColor=on?NSColor.controlAccentColor:NSColor.secondaryLabelColor;
    if(!im)self.loginIconButton.title=on?@"自启开":@"自启关";
    self.loginIconButton.toolTip=on?@"已开启登录自动使用（点击关闭）":@"开启登录自动使用";
}

- (void)syncStageAndStrip{
    if(!self.roles.count)return;
    NSInteger idx=MAX(0,MIN((NSInteger)self.roles.count-1,self.selectedRoleIndex));
    NSDictionary *r=self.roles[idx];
    NSString *mode=[self selectedMode];
    NSInteger pt=[self selectedPointSize];
    [self.stage loadRole:r mode:mode pointSize:pt];
    NSDictionary *v=r[@"variants"][mode];
    self.roleBadge.stringValue=[NSString stringWithFormat:@"%@ · %@ 帧",r[@"title"],v[@"frames"]?:@1];
    self.sizeValueLabel.stringValue=[NSString stringWithFormat:@"%ld pt",(long)pt];
    BOOL isSkin=[[self selectedBackend] isEqual:@"skin"];
    self.pinButton.hidden=!isSkin;
    self.pinButton.title=self.fixedRole?@" 已固定此猫":@" 固定此猫";
    self.pinButton.image=sfIcon(self.fixedRole?@"pin.fill":@"pin",11,NSFontWeightMedium);
    self.pinButton.contentTintColor=self.fixedRole?NSColor.controlAccentColor:NSColor.secondaryLabelColor;
    self.modeHint.stringValue=self.staticDebug?@"静态首帧 · 排查模式":
        (isSkin?@"系统光标层 30 fps 全帧原画 · 可固定单只猫":@"零后台换帧 · 仅写入系统槽位 · 24 帧上限");
    for(NSUInteger i=0;i<self.roleButtons.count;i++){
        NSButton *b=self.roleButtons[i];
        BOOL sel=((NSInteger)i==idx);
        b.layer.borderColor=sel?NSColor.controlAccentColor.CGColor:NSColor.clearColor.CGColor;
        b.layer.backgroundColor=sel?[NSColor.controlAccentColor colorWithAlphaComponent:0.14].CGColor:
                                    [NSColor.controlBackgroundColor colorWithAlphaComponent:0.45].CGColor;
    }
    [self updateControls];
}

- (void)applyUIForRoleID:(NSString *)roleID{
    if(!roleID.length||[roleID isEqual:@"auto"]){
        self.fixedRole=NO;
    }else{
        self.fixedRole=YES;
        for(NSUInteger i=0;i<self.roles.count;i++)
            if([self.roles[i][@"id"] isEqual:roleID]){self.selectedRoleIndex=(NSInteger)i;break;}
    }
    [self syncStageAndStrip];
}

- (void)requestRoleSelectionWithPrevIndex:(NSInteger)prevIdx prevFixed:(BOOL)prevFixed{
    [self syncStageAndStrip];
    if(!((self.active||self.trial)&&!self.busy&&[self.runningBackend isEqual:@"skin"]))return;
    NSString *targetRole=self.fixedRole?[self selectedRoleID]:@"auto";
    if(!self.confirmedAppliedRole.length){
        if(prevFixed&&prevIdx>=0&&prevIdx<(NSInteger)self.roles.count)
            self.confirmedAppliedRole=self.roles[(NSUInteger)prevIdx][@"id"]?:@"auto";
        else self.confirmedAppliedRole=@"auto";
    }
    NSUInteger seq=++self.roleRequestSeq;
    self.hasPendingRoleSelection=YES;
    self.latestRoleRequestSeq=seq;
    self.roleSelectionQueued=NO;
    self.pendingRoleShouldPersist=self.active;
    if(![self send:@{@"cmd":@"select-role",@"role":targetRole,@"seq":@(seq)}]){
        self.hasPendingRoleSelection=NO;
        self.roleSelectionQueued=NO;
        self.pendingRoleShouldPersist=NO;
        [self applyUIForRoleID:self.confirmedAppliedRole];
        [self showFeedback:@"切换固定猫未送达，已保持原设置" error:YES];
    }else{
        [self updateControls];
    }
}

- (void)selectRoleTile:(NSButton *)sender{
    NSInteger prevIdx=self.selectedRoleIndex;
    BOOL prevFixed=self.fixedRole;
    self.selectedRoleIndex=sender.tag;
    if(self.fixedRole)[self requestRoleSelectionWithPrevIndex:prevIdx prevFixed:prevFixed];
    else [self syncStageAndStrip];
}

- (void)togglePinRole:(id)sender{
    (void)sender;
    NSInteger prevIdx=self.selectedRoleIndex;
    BOOL prevFixed=self.fixedRole;
    self.fixedRole=!self.fixedRole;
    [self requestRoleSelectionWithPrevIndex:prevIdx prevFixed:prevFixed];
}

- (void)optionsChanged:(id)sender{(void)sender;[self syncStageAndStrip];}

- (void)screenshotChanged:(NSButton *)sender{
    BOOL show=sender.state==NSControlStateValueOn;
    NSMutableDictionary *settings=[self.confirmedSettings mutableCopy]?:[NSMutableDictionary new];
    settings[@"showInScreenshots"]=@(show);
    if(![self persist:settings]){
        sender.state=show?NSControlStateValueOff:NSControlStateValueOn;
        return;
    }
    if((self.active||self.trial)&&[self.runningBackend isEqual:@"skin"]){
        if(![self send:@{@"cmd":@"screenshot-visibility",@"showInScreenshots":@(show)}])
            [self showFeedback:@"偏好已保存，重新启用系统全帧后生效" error:YES];
    }
}

- (void)showFeedback:(NSString *)text error:(BOOL)error{
    self.feedbackLabel.stringValue=text?:@"";
    self.feedbackLabel.textColor=error?NSColor.systemRedColor:NSColor.secondaryLabelColor;
}

- (void)updateControls{
    self.stage.paused=(self.active||self.trial)&&!self.paused&&[self.runningBackend isEqual:@"skin"];
    BOOL interactive=!self.busy&&!self.closing;
    self.backendSegment.enabled=interactive; self.sizeSlider.enabled=interactive;
    self.pinButton.enabled=interactive; self.loginIconButton.enabled=interactive;
    BOOL skinSelected=[[self selectedBackend] isEqual:@"skin"];
    self.screenshotCheckbox.enabled=interactive&&skinSelected;
    self.screenshotCheckbox.toolTip=skinSelected?@"控制 macOS 系统截屏时是否保留猫猫；系统光标层不拦截第三方录屏工具（如 OBS / Skydive）是否采集光标。":@"轻量 24 帧由系统或截图工具的“显示鼠标指针”选项决定。";

    BOOL dirty=[self settingsChangedWhileActive];
    if(self.trial){
        self.primaryButton.title=@"保留使用";
        self.primaryButton.image=sfIcon(@"checkmark.circle.fill",14,NSFontWeightSemibold);
        self.primaryButton.bezelColor=NSColor.controlAccentColor;
        self.primaryButton.enabled=interactive&&!self.hasPendingRoleSelection&&!self.activationDeferred;
        self.secondaryButton.hidden=NO;
        self.secondaryButton.title=@"还原";
        self.secondaryButton.image=sfIcon(@"arrow.uturn.backward",13,NSFontWeightMedium);
        self.secondaryButton.enabled=self.worker.isRunning&&interactive;
    }else if(self.active){
        if(dirty){
            self.primaryButton.title=@"应用新设置";
            self.primaryButton.image=sfIcon(@"arrow.triangle.2.circlepath",13,NSFontWeightSemibold);
            self.primaryButton.bezelColor=NSColor.controlAccentColor;
        }else if(self.paused){
            self.primaryButton.title=@"继续猫猫指针";
            self.primaryButton.image=sfIcon(@"play.fill",13,NSFontWeightSemibold);
            self.primaryButton.bezelColor=NSColor.controlAccentColor;
        }else{
            self.primaryButton.title=@"暂停让位";
            self.primaryButton.image=sfIcon(@"pause.fill",13,NSFontWeightMedium);
            self.primaryButton.bezelColor=nil;
        }
        self.primaryButton.enabled=self.ready&&interactive;
        self.secondaryButton.hidden=NO;
        self.secondaryButton.title=@"恢复原指针";
        self.secondaryButton.image=sfIcon(@"arrow.uturn.backward",13,NSFontWeightMedium);
        self.secondaryButton.enabled=self.worker.isRunning&&interactive;
    }else{
        self.primaryButton.title=@"启用猫猫指针";
        self.primaryButton.image=sfIcon(@"play.fill",13,NSFontWeightSemibold);
        self.primaryButton.bezelColor=NSColor.controlAccentColor;
        self.primaryButton.enabled=self.ready&&interactive;
        self.secondaryButton.hidden=YES;
    }
    self.primaryButton.imagePosition=NSImageLeft;
    self.secondaryButton.imagePosition=NSImageLeft;

    BOOL remote=self.remoteReason.length&&!self.paused;
    BOOL waiting=remote&&!self.active&&!self.trial;
    if(waiting){
        self.primaryButton.title=@"UU 远程让位中";
        self.primaryButton.enabled=NO;
        self.secondaryButton.hidden=![self.confirmedSettings[@"enabled"] boolValue];
        self.secondaryButton.title=@"保持系统指针";
        self.secondaryButton.enabled=self.worker.isRunning&&interactive;
    }
    self.statusItem.button.image=menuBarCatIcon(self.active||self.trial,self.paused||remote);
    NSString *modeText=[self.runningBackend isEqual:@"skin"]?@"系统全帧":@"轻量 24 帧";
    if(self.active){
        self.menuStatusItem.title=self.paused?[NSString stringWithFormat:@"%@ · 已暂停",modeText]:[NSString stringWithFormat:@"%@ · %ld pt 运行中",modeText,(long)self.runningSize];
        if(remote)self.menuStatusItem.title=[NSString stringWithFormat:@"%@ · 正在为 UU 远程让位",modeText];
        self.menuPauseItem.hidden=NO;
        self.menuPauseItem.title=self.paused?@"继续猫猫指针":@"暂停让位（截图/远程）";
    }else if(self.trial){
        self.menuStatusItem.title=@"试用倒计时中"; self.menuPauseItem.hidden=YES;
    }else{
        self.menuStatusItem.title=waiting?@"正在为 UU 远程让位":@"未启用"; self.menuPauseItem.hidden=YES;
    }
    self.menuRestoreItem.enabled=self.worker.isRunning&&!self.closing;
}

- (void)primaryAction:(id)sender{
    if(self.trial){[self confirm:sender];return;}
    if(self.active){
        if([self settingsChangedWhileActive]){[self apply:sender];return;}
        [self togglePause:sender]; return;
    }
    [self apply:sender];
}
- (void)secondaryAction:(id)sender{[self restore:sender];}

- (void)togglePause:(id)sender{
    (void)sender; if(!self.active||self.busy)return;
    self.busy=YES; [self updateControls];
    if(![self send:@{@"cmd":self.paused?@"resume":@"pause"}]){self.busy=NO;[self updateControls];}
}

- (void)showMoreMenu:(NSButton *)sender{
    NSMenu *m=[NSMenu new];
    NSMenuItem *compat=[[NSMenuItem alloc]initWithTitle:@"原生使用原速 24 帧（默认优化顺滑）" action:@selector(toggleCompat:) keyEquivalent:@""];
    compat.target=self; compat.state=[self.nativeVariant isEqual:@"compatible"]?NSControlStateValueOn:NSControlStateValueOff;
    [m addItem:compat];
    NSMenuItem *st=[[NSMenuItem alloc]initWithTitle:@"静态首帧排查模式" action:@selector(toggleStatic:) keyEquivalent:@""];
    st.target=self; st.state=self.staticDebug?NSControlStateValueOn:NSControlStateValueOff;
    [m addItem:st];
    [m addItem:NSMenuItem.separatorItem];
    NSMenuItem *tour=[[NSMenuItem alloc]initWithTitle:@"快速引导" action:@selector(startGuide:) keyEquivalent:@""]; tour.target=self; [m addItem:tour];
    NSMenuItem *help=[[NSMenuItem alloc]initWithTitle:@"使用说明" action:@selector(help:) keyEquivalent:@""]; help.target=self; [m addItem:help];
    [m addItem:NSMenuItem.separatorItem];
    NSMenuItem *diag=[[NSMenuItem alloc]initWithTitle:@"复制诊断信息" action:@selector(copyDiagnostics:) keyEquivalent:@""]; diag.target=self; [m addItem:diag];
    NSMenuItem *logs=[[NSMenuItem alloc]initWithTitle:@"打开日志目录" action:@selector(openLogs:) keyEquivalent:@""]; logs.target=self; [m addItem:logs];
    NSMenuItem *rec=[[NSMenuItem alloc]initWithTitle:@"重连指针引擎" action:@selector(launchWorker:) keyEquivalent:@""]; rec.target=self; rec.enabled=!self.worker.isRunning&&!self.closing; [m addItem:rec];
    [m addItem:NSMenuItem.separatorItem];
    NSMenuItem *author=[[NSMenuItem alloc]initWithTitle:@"原作者 happycatdogt" action:@selector(authorLink:) keyEquivalent:@""]; author.target=self; [m addItem:author];
    NSMenuItem *adapter=[[NSMenuItem alloc]initWithTitle:@"改装 by 生鱼安乐" action:@selector(adapterLink:) keyEquivalent:@""]; adapter.target=self; [m addItem:adapter];
    [m popUpMenuPositioningItem:nil atLocation:NSMakePoint(0,sender.bounds.size.height+4) inView:sender];
}
- (void)toggleCompat:(id)sender{
    (void)sender;
    self.nativeVariant=[self.nativeVariant isEqual:@"compatible"]?@"smooth":@"compatible";
    [self syncStageAndStrip];
}
- (void)toggleStatic:(id)sender{(void)sender;self.staticDebug=!self.staticDebug;[self syncStageAndStrip];}

// MARK: - Worker IPC
- (BOOL)send:(NSDictionary *)message{
    if(!self.worker.isRunning||!self.inputPipe)return NO;
    NSData *d=[NSJSONSerialization dataWithJSONObject:message options:0 error:NULL]; if(!d)return NO;
    NSMutableData *line=[d mutableCopy]; [line appendBytes:"\n" length:1];
    ssize_t n=write(self.inputPipe.fileHandleForWriting.fileDescriptor,line.bytes,line.length);
    return n==(ssize_t)line.length;
}
- (void)launchWorker:(id)sender{
    (void)sender; if(self.worker.isRunning)return;
    self.outputPipe.fileHandleForReading.readabilityHandler=nil;
    [self.inputPipe.fileHandleForWriting closeFile]; [self.outputPipe.fileHandleForReading closeFile];
    self.remoteReason=nil; self.ready=NO; self.busy=YES; self.trial=NO; self.active=NO; self.paused=NO;
    self.hasPendingRoleSelection=NO; self.roleSelectionQueued=NO; self.pendingRoleShouldPersist=NO; self.activationDeferred=NO; self.confirmedAppliedRole=nil;
    self.readBuffer=[NSMutableData data];
    self.worker=[NSTask new]; self.inputPipe=[NSPipe pipe]; self.outputPipe=[NSPipe pipe];
    self.worker.executableURL=NSBundle.mainBundle.executableURL; self.worker.arguments=@[@"--worker"];
    self.worker.standardInput=self.inputPipe.fileHandleForReading;
    self.worker.standardOutput=self.outputPipe.fileHandleForWriting;
    self.worker.standardError=NSFileHandle.fileHandleWithStandardError;
    __weak CCAppController *weakSelf=self;
    self.worker.terminationHandler=^(NSTask *t){
        int exitStatus=t.terminationStatus;
        dispatch_async(dispatch_get_main_queue(),^{
            CCAppController *s=weakSelf; if(!s||s.worker!=t)return;
            s.ready=NO; s.busy=NO; s.trial=NO; s.active=NO; s.paused=NO; s.remoteReason=nil; [s updateControls];
            if(s.closing){[NSApp replyToApplicationShouldTerminate:YES];return;}
            if(exitStatus!=0)[s showFeedback:@"指针引擎已自动重启保护，点击更多可重连。" error:YES];
        });
    };
    NSError *error=nil;
    if(![self.worker launchAndReturnError:&error]){self.busy=NO;[self showFeedback:error.localizedDescription error:YES];[self updateControls];return;}
    [self.inputPipe.fileHandleForReading closeFile]; [self.outputPipe.fileHandleForWriting closeFile];
    int input=self.inputPipe.fileHandleForWriting.fileDescriptor;
    fcntl(input,F_SETFL,fcntl(input,F_GETFL)|O_NONBLOCK);
    __weak NSTask *launchedTask=self.worker;
    self.outputPipe.fileHandleForReading.readabilityHandler=^(NSFileHandle *handle){
        NSData *d=handle.availableData; if(d.length==0){handle.readabilityHandler=nil;return;}
        dispatch_async(dispatch_get_main_queue(),^{CCAppController *s=weakSelf;if(s&&s.worker==launchedTask)[s consume:d];});
    };
    [self showFeedback:@"正在检查恢复保护……" error:NO]; [self updateControls];
}
- (void)consume:(NSData *)chunk{
    [self.readBuffer appendData:chunk];
    if(self.readBuffer.length>1024*1024){[self showFeedback:@"消息超限，已停止。" error:YES];[self send:@{@"cmd":@"stop"}];return;}
    while(YES){
        const void *nl=memchr(self.readBuffer.bytes,'\n',self.readBuffer.length); if(!nl)break;
        NSUInteger length=(const char *)nl-(const char *)self.readBuffer.bytes;
        NSData *line=[self.readBuffer subdataWithRange:NSMakeRange(0,length)];
        [self.readBuffer replaceBytesInRange:NSMakeRange(0,length+1) withBytes:NULL length:0];
        id m=[NSJSONSerialization JSONObjectWithData:line options:0 error:NULL];
        if([m isKindOfClass:NSDictionary.class])[self event:m];
    }
}
- (void)event:(NSDictionary *)m{
    NSString *event=m[@"event"];
    if([event isEqual:@"screenshot-visibility"]){
        if(![m[@"ok"] boolValue])[self showFeedback:@"截图偏好已保存，重新启用系统全帧后生效" error:YES];
        return;
    }
    if([event isEqual:@"remote"]){
        BOOL wasWaiting=self.remoteReason.length&&!self.active&&!self.trial;
        self.remoteReason=m[@"reason"];
        if(!self.paused){
            if(self.remoteReason.length)[self showFeedback:@"正在为 UU 远程让位，使用系统指针" error:NO];
            else if(wasWaiting){
                self.retryCount=0;self.nextRetry=CCNow();
                [self showFeedback:[self.confirmedSettings[@"enabled"] boolValue]?@"准备恢复已确认的设置":@"UU 让位已结束，可重新启用" error:NO];
            }else [self showFeedback:@"" error:NO];
        }
        [self updateControls];
        return;
    }
    if([event isEqual:@"reapplied"])return;
    if([event isEqual:@"confirm-deferred"]){
        self.busy=NO;
        self.hasPendingRoleSelection=YES;
        if([m[@"queued"] boolValue])self.roleSelectionQueued=YES;
        [self showFeedback:m[@"message"]?:@"安全输入保护或角色切换尚未应用，请稍候再保留使用" error:NO];
        [self updateControls];
        return;
    }
    if([event isEqual:@"selection"]){
        BOOL selOK=[m[@"ok"] boolValue];
        BOOL queued=[m[@"queued"] boolValue];
        BOOL applied=m[@"applied"]?[m[@"applied"] boolValue]:(selOK&&!queued);
        NSString *replyRole=[m[@"role"] isKindOfClass:NSString.class]?m[@"role"]:@"";
        NSString *appliedRole=[m[@"appliedRole"] isKindOfClass:NSString.class]?m[@"appliedRole"]:@"";
        NSNumber *seqNum=[m[@"seq"] isKindOfClass:NSNumber.class]?m[@"seq"]:nil;
        // A seq-less completion (e.g. initial deferred activation from an unsequenced activate) is ONLY
        // latest if no newer select-role request has been issued since activationRequestSeq (P1-4).
        BOOL isLatest=seqNum?(seqNum.unsignedIntegerValue==self.latestRoleRequestSeq):(self.latestRoleRequestSeq==self.activationRequestSeq);

        if(selOK&&applied&&replyRole.length){
            self.confirmedAppliedRole=replyRole;
        }else if(!queued&&appliedRole.length){
            self.confirmedAppliedRole=appliedRole;
        }

        if(selOK&&queued){
            if(isLatest){
                self.hasPendingRoleSelection=YES;
                self.roleSelectionQueued=YES;
                [self showFeedback:m[@"message"]?:@"安全输入保护中，离开后自动应用固定猫" error:NO];
                [self updateControls];
            }
            return;
        }
        if(!isLatest){
            // Older activation completion arrived after a newer select-role request:
            // update confirmedAppliedRole baseline & trialDeadline, clear activationDeferred if applied,
            // but NEVER clear hasPendingRoleSelection, rewrite UI, persist, or unlock confirm!
            if(selOK&&applied){
                if([m[@"deadline"] isKindOfClass:NSNumber.class])self.trialDeadline=[m[@"deadline"] doubleValue];
                self.activationDeferred=NO;
            }
            [self updateControls];
            return;
        }

        BOOL shouldPersist=self.pendingRoleShouldPersist&&self.active;
        BOOL wasDeferredActivation=self.activationDeferred;
        self.hasPendingRoleSelection=NO;
        self.roleSelectionQueued=NO;
        self.pendingRoleShouldPersist=NO;
        self.activationDeferred=NO;
        if(selOK&&applied){
            if([m[@"deadline"] isKindOfClass:NSNumber.class])self.trialDeadline=[m[@"deadline"] doubleValue];
            NSString *finalRole=self.confirmedAppliedRole.length?self.confirmedAppliedRole:(replyRole.length?replyRole:@"auto");
            [self applyUIForRoleID:finalRole];
            if(shouldPersist){
                NSMutableDictionary *saved=[self.confirmedSettings mutableCopy]?:[NSMutableDictionary new];
                saved[@"role"]=finalRole;
                [self persist:saved];
            }
            [self showFeedback:(wasDeferredActivation&&self.trial)?@"猫猫指针已应用，手感正常请点“保留使用”":@"" error:NO];
        }else{
            NSString *rollbackRole=self.confirmedAppliedRole.length?self.confirmedAppliedRole:@"auto";
            [self applyUIForRoleID:rollbackRole];
            if(shouldPersist&&![self.confirmedSettings[@"role"] isEqual:rollbackRole]){
                NSMutableDictionary *saved=[self.confirmedSettings mutableCopy]?:[NSMutableDictionary new];
                saved[@"role"]=rollbackRole;
                [self persist:saved];
            }
            [self showFeedback:m[@"message"]?:@"切换固定猫失败，已恢复原选择" error:YES];
        }
        [self updateControls];
        return;
    }
    if(![event isEqual:@"paused"])self.remoteReason=nil;
    self.lastEvent=m; BOOL ok=[m[@"ok"] boolValue]; self.busy=NO;
    if([event isEqual:@"deferred"]){
        self.autoConfirm=NO;self.trial=NO;self.active=NO;self.paused=NO;
        self.hasPendingRoleSelection=NO; self.roleSelectionQueued=NO; self.pendingRoleShouldPersist=NO; self.activationDeferred=NO;
        self.remoteReason=m[@"reason"];
        [self showFeedback:[self.confirmedSettings[@"enabled"] boolValue]?@"UU 远程结束后会恢复已确认的设置":@"UU 远程让位中，结束后请重新启用" error:NO];
    }else if([event isEqual:@"ready"]){
        self.ready=ok; self.active=NO; self.trial=NO; self.paused=NO; self.nextRetry=CCNow()+1.5;
        self.hasPendingRoleSelection=NO; self.roleSelectionQueued=NO; self.pendingRoleShouldPersist=NO; self.activationDeferred=NO;
        [self showFeedback:ok?@"":(m[@"message"]?:@"引擎未就绪") error:!ok];
    }else if([event isEqual:@"trial"]){
        self.trial=YES; self.active=NO; self.paused=NO;
        self.trialDeadline=[m[@"deadline"] doubleValue];
        self.runningBackend=[m[@"backend"] isEqual:@"screen-skin"]?@"skin":@"native";
        if([m[@"seq"] isKindOfClass:NSNumber.class])self.activationRequestSeq=[m[@"seq"] unsignedIntegerValue];
        else self.activationRequestSeq=self.latestRoleRequestSeq;
        BOOL trialQueued=[m[@"queued"] boolValue]||(m[@"applied"]&&![m[@"applied"] boolValue]);
        if(trialQueued){
            self.activationDeferred=YES;
            self.hasPendingRoleSelection=YES;
            self.roleSelectionQueued=YES;
            self.pendingRoleShouldPersist=NO;
            self.confirmedAppliedRole=[m[@"appliedRole"] isKindOfClass:NSString.class]&&[m[@"appliedRole"] length]?m[@"appliedRole"]:@"auto";
            self.autoConfirm=NO;
            [self showFeedback:m[@"message"]?:@"安全输入保护中，离开密码框应用后再保留使用" error:NO];
        }else{
            self.activationDeferred=NO;
            if([m[@"appliedRole"] isKindOfClass:NSString.class]&&[m[@"appliedRole"] length])
                self.confirmedAppliedRole=m[@"appliedRole"];
            else
                self.confirmedAppliedRole=self.fixedRole?[self selectedRoleID]:@"auto";
            [self showFeedback:@"20 秒确认期，手感正常请点“保留使用”" error:NO];
        }
    }else if([event isEqual:@"active"]){
        self.trial=NO; self.active=YES; self.paused=NO; self.retryCount=0;
        self.activationDeferred=NO;
        self.runningBackend=[m[@"backend"] isEqual:@"screen-skin"]?@"skin":@"native";
        [self showFeedback:@"关闭窗口后仍在后台生效 · ⌃⌥⌘R 随时还原" error:NO];
        if(![self.confirmedSettings[@"enabled"] boolValue]){
            NSMutableDictionary *settings=[self.confirmedSettings mutableCopy]?:[NSMutableDictionary new];
            settings[@"enabled"]=@YES; [self persist:settings];
        }
    }else if([event isEqual:@"paused"]){
        self.paused=[m[@"paused"] boolValue];
        [self showFeedback:!ok?m[@"message"]:(self.paused?@"已临时让位，恢复系统原指针":([self.remoteReason isEqual:@"uu-remote"]?@"正在为 UU 远程让位，使用系统指针":@"")) error:!ok];
    }else if([event isEqual:@"restored"]){
        self.trial=NO; self.active=NO; self.paused=NO;
        self.hasPendingRoleSelection=NO; self.roleSelectionQueued=NO; self.pendingRoleShouldPersist=NO; self.activationDeferred=NO;
        if(!ok||[m[@"automaticStopped"] boolValue]){self.retryCount=3;[self disableAutomatic];}
        [self showFeedback:ok?@"已恢复系统原指针":(m[@"message"]?:@"恢复未完成") error:!ok];
        if(self.closing){self.closing=NO;[NSApp replyToApplicationShouldTerminate:NO];}
    }else if([event isEqual:@"stopped"]){
        self.trial=NO; self.active=NO; self.paused=NO;
        self.hasPendingRoleSelection=NO; self.roleSelectionQueued=NO; self.pendingRoleShouldPersist=NO; self.activationDeferred=NO;
        if(self.closing)[NSApp replyToApplicationShouldTerminate:YES];
    }else if([event isEqual:@"error"]||[event isEqual:@"fatal"]){
        self.trial=NO; self.active=NO; self.paused=NO;
        self.hasPendingRoleSelection=NO; self.roleSelectionQueued=NO; self.pendingRoleShouldPersist=NO; self.activationDeferred=NO;
        if([m[@"automaticStopped"] boolValue]){self.retryCount=3;[self disableAutomatic];}
        if([event isEqual:@"fatal"])self.ready=NO;
        [self showFeedback:m[@"message"]?:@"操作未完成" error:YES];
        if(self.closing){self.closing=NO;[NSApp replyToApplicationShouldTerminate:NO];}
    }
    [self updateControls];
    if([event isEqual:@"trial"]&&self.autoConfirm&&!self.activationDeferred&&!self.hasPendingRoleSelection){self.autoConfirm=NO;[self confirm:nil];}
}

- (NSArray *)conflictingApps{
    NSMutableArray *names=[NSMutableArray array];
    for(NSRunningApplication *a in NSWorkspace.sharedWorkspace.runningApplications){
        NSString *b=a.bundleIdentifier.lowercaseString?:@""; NSString *n=a.localizedName.lowercaseString?:@"";
        if([b containsString:@"mousecape"]||[b containsString:@"macursor"]||[b isEqual:@"com.scm.cursor-theme"]||
           [n isEqual:@"mousecape"]||[n isEqual:@"macursor"])
            [names addObject:a.localizedName?:b];
    }
    return names;
}

- (void)apply:(id)sender{
    (void)sender; if(!self.ready||self.busy)return;
    if([self.remoteReason isEqual:@"uu-remote"]){[self showFeedback:@"请在 UU 远程结束后应用新设置" error:NO];return;}
    self.autoConfirm=NO; self.retryCount=0;
    NSArray *conflicts=[self conflictingApps];
    if(conflicts.count){
        NSAlert *a=[NSAlert new]; a.messageText=@"检测到其他指针软件正在运行";
        a.informativeText=[NSString stringWithFormat:@"请先退出 %@，避免互相覆盖。",[conflicts componentsJoinedByString:@"、"]];
        [a runModal]; return;
    }
    NSMutableDictionary *saved=[self.confirmedSettings mutableCopy]?:[NSMutableDictionary new];
    saved[@"enabled"]=@NO; [self persist:saved];
    self.runningBackend=[self selectedBackend]; self.runningMode=[self selectedMode]; self.runningSize=[self selectedPointSize];
    self.busy=YES; self.trial=NO; [self updateControls];
    [self showFeedback:@"正在应用猫猫指针……" error:NO];
    NSString *initialRole=self.fixedRole?[self selectedRoleID]:@"auto";
    NSUInteger actSeq=++self.roleRequestSeq;
    self.latestRoleRequestSeq=actSeq;
    self.activationRequestSeq=actSeq;
    self.confirmedAppliedRole=nil;
    self.hasPendingRoleSelection=NO; self.roleSelectionQueued=NO; self.pendingRoleShouldPersist=NO; self.activationDeferred=NO;
    NSDictionary *cmd=@{@"cmd":@"activate",@"backend":self.runningBackend,@"mode":self.runningMode,
                        @"showInScreenshots":self.confirmedSettings[@"showInScreenshots"]?:@NO,
                        @"size":@(self.runningSize),@"role":initialRole,@"seq":@(actSeq)};
    if(![self send:cmd]){self.busy=NO;[self showFeedback:@"无法连接指针引擎，请点右上角重连。" error:YES];[self updateControls];}
}

- (void)confirm:(id)sender{
    (void)sender; if(!self.trial||self.busy)return;
    if(self.hasPendingRoleSelection||self.activationDeferred){
        [self showFeedback:self.roleSelectionQueued?@"安全输入保护中，请离开密码框待猫猫指针应用后再保留使用":@"正在切换固定猫，请稍候再保留使用" error:NO];
        return;
    }
    if(![self.confirmedSettings[@"enabled"] boolValue]){
        NSString *roleToSave=self.confirmedAppliedRole.length?self.confirmedAppliedRole:(self.fixedRole?[self selectedRoleID]:@"auto");
        NSDictionary *settings=@{@"enabled":@NO,@"login":@(self.loginIconButton.state==NSControlStateValueOn),
                                 @"showInScreenshots":self.confirmedSettings[@"showInScreenshots"]?:@NO,
                                 @"backend":self.runningBackend?:@"skin",@"mode":self.runningMode?:@"full",
                                 @"size":@(self.runningSize?:32),@"role":roleToSave};
        if(![self persist:settings])return;
        NSError *error=nil;
        if(!CCSetLoginAgent([settings[@"login"] boolValue],&error)){[self showFeedback:error.localizedDescription error:YES];return;}
    }
    self.busy=YES; [self updateControls];
    if(![self send:@{@"cmd":@"confirm"}]){self.busy=NO;[self showFeedback:@"确认未送达，请稍候重试。" error:YES];[self updateControls];}
}

- (void)restore:(id)sender{
    (void)sender; [self disableAutomatic]; self.paused=NO;
    if(self.worker.isRunning){self.busy=YES;[self updateControls];[self send:@{@"cmd":@"restore"}];}
    else [self launchWorker:nil];
}

// MARK: - Lifecycle & Self-Healing
- (void)screenParametersChanged:(NSNotification *)n{
    (void)n;
    if(self.active&&!self.paused&&[self.runningBackend isEqual:@"native"]&&self.worker.isRunning){
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.5*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            if(self.active&&!self.paused&&[self.runningBackend isEqual:@"native"])[self send:@{@"cmd":@"reapply"}];
        });
    }
}
- (void)systemEnding:(NSNotification *)n{(void)n;self.systemEnding=YES;}
- (void)sessionSuspended:(NSNotification *)n{
    (void)n; self.suspended=YES; self.autoConfirm=NO;
    if(self.worker.isRunning&&[self.runningBackend isEqual:@"skin"])[self send:@{@"cmd":@"restore"}];
}
- (void)sessionResumed:(NSNotification *)n{
    (void)n; self.suspended=NO; self.retryCount=0; self.nextRetry=CCNow()+1.5;
    if(self.active&&!self.paused&&[self.runningBackend isEqual:@"native"]&&self.worker.isRunning){
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.6*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            if(self.active&&!self.paused&&[self.runningBackend isEqual:@"native"])[self send:@{@"cmd":@"reapply"}];
        });
    }
}
- (void)showWindow:(id)sender{(void)sender;[self.window makeKeyAndOrderFront:nil];[NSApp activateIgnoringOtherApps:YES];}
- (void)quit:(id)sender{(void)sender;[self disableAutomatic];[NSApp terminate:nil];}
- (void)externalStop:(NSNotification *)n{(void)n;[self disableAutomatic];[NSApp terminate:nil];}
- (BOOL)windowShouldClose:(NSWindow *)w{[self endGuide:nil];[w orderOut:nil];return NO;}
- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)flag{(void)app;(void)flag;[self showWindow:nil];return YES;}
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)app{
    (void)app; if(!self.systemEnding)[self disableAutomatic];
    if(!self.worker.isRunning)return NSTerminateNow;
    if(self.closing)return NSTerminateLater;
    self.closing=YES; [self updateControls]; [self showFeedback:@"正在恢复系统指针并退出……" error:NO];
    if(![self send:@{@"cmd":@"stop"}])[self.inputPipe.fileHandleForWriting closeFile];
    return NSTerminateLater;
}
- (void)applicationWillTerminate:(NSNotification *)n{
    (void)n; [self.heartbeat invalidate]; self.outputPipe.fileHandleForReading.readabilityHandler=nil;
    if(self.hotKey)UnregisterEventHotKey(self.hotKey); if(self.eventHandler)RemoveEventHandler(self.eventHandler);
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [[NSDistributedNotificationCenter defaultCenter] removeObserver:self];
    [NSStatusBar.systemStatusBar removeStatusItem:self.statusItem];
}
- (void)installRescueKey{
    EventTypeSpec type={kEventClassKeyboard,kEventHotKeyPressed}; EventHandlerRef handler=NULL; EventHotKeyRef key=NULL;
    OSStatus e=InstallApplicationEventHandler(rescueHotkey,1,&type,(__bridge void *)self,&handler);
    if(e==noErr){EventHotKeyID ident={'CCSR',1};e=RegisterEventHotKey(kVK_ANSI_R,cmdKey|optionKey|controlKey,ident,GetApplicationEventTarget(),0,&key);}
    self.eventHandler=handler; self.hotKey=key;
    if(e!=noErr)CCLog(@"Global restore shortcut unavailable (possibly reserved).");
}

- (void)copyDiagnostics:(id)sender{
    (void)sender;
    NSDictionary *d=@{@"app":[@"CatCursor " stringByAppendingString:[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"]?:@""],@"remoteReason":self.remoteReason?:@"",@"theme":@"V1.7",@"os":NSProcessInfo.processInfo.operatingSystemVersionString,
                      @"backendSelected":[self selectedBackend],@"modeSelected":[self selectedMode],
                      @"pointSizeSelected":@([self selectedPointSize]),@"lastWorkerEvent":self.lastEvent?:@{},
                      @"notice":@"不含屏幕截图、键盘输入或个人路径信息。"};
    NSData *data=[NSJSONSerialization dataWithJSONObject:d options:NSJSONWritingPrettyPrinted error:NULL];
    [NSPasteboard.generalPasteboard clearContents];
    [NSPasteboard.generalPasteboard setString:[[NSString alloc]initWithData:data encoding:NSUTF8StringEncoding] forType:NSPasteboardTypeString];
    [self showFeedback:@"诊断信息已复制" error:NO];
}
- (void)openLogs:(id)sender{(void)sender;CCEnsureSupport(NULL);[NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:CCSupportPath()]];}
- (void)help:(id)sender{(void)sender;[NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:[NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"帮助.html"]]];}
- (BOOL)persist:(NSDictionary *)settings{
    NSError *error=nil; if(!CCSaveSessionSettings(settings,&error)){[self showFeedback:error.localizedDescription error:YES];return NO;}
    self.confirmedSettings=settings; return YES;
}
- (void)disableAutomatic{
    self.autoConfirm=NO; self.retryCount=3;
    NSMutableDictionary *s=[self.confirmedSettings mutableCopy]?:[NSMutableDictionary new];
    s[@"enabled"]=@NO;
    if(![self persist:s])self.confirmedSettings=s;
}
- (void)resumeConfirmed{
    if(!self.ready||self.busy||self.suspended||self.paused||self.remoteReason.length||![self.confirmedSettings[@"enabled"] boolValue])return;
    if([self conflictingApps].count){[self showFeedback:@"检测到其他指针软件，自动启用已暂停。" error:YES];return;}
    self.autoConfirm=YES; self.busy=YES;
    NSDictionary *s=self.confirmedSettings;
    self.runningBackend=s[@"backend"]?:@"skin";
    self.runningMode=s[@"mode"]?:([self.runningBackend isEqual:@"native"]?@"smooth":@"full");
    self.runningSize=[s[@"size"] integerValue]?:32;
    NSString *savedRole=s[@"role"]?:@"auto";
    NSUInteger actSeq=++self.roleRequestSeq;
    self.latestRoleRequestSeq=actSeq;
    self.activationRequestSeq=actSeq;
    self.confirmedAppliedRole=nil;
    self.hasPendingRoleSelection=NO; self.roleSelectionQueued=NO; self.pendingRoleShouldPersist=NO; self.activationDeferred=NO;
    if(![self send:@{@"cmd":@"activate",@"backend":self.runningBackend,@"mode":self.runningMode,@"size":@(self.runningSize),
                     @"showInScreenshots":s[@"showInScreenshots"]?:@NO,@"role":savedRole,@"seq":@(actSeq)}]){
        self.busy=NO; self.autoConfirm=NO;
    }
    [self updateControls];
}
- (void)loginChanged:(id)sender{
    (void)sender; BOOL enabled=(self.loginIconButton.state==NSControlStateValueOn);
    NSMutableDictionary *s=[self.confirmedSettings mutableCopy]?:[NSMutableDictionary new]; s[@"login"]=@(enabled);
    NSError *error=nil;
    if(!CCSetLoginAgent(enabled,&error)){
        self.loginIconButton.state=NSControlStateValueOff; s[@"login"]=@NO;
        [self showFeedback:error.localizedDescription error:YES];
    }else{[self showFeedback:enabled?@"已开启登录自动使用":@"已关闭登录自动使用" error:NO];}
    [self refreshLoginIconAppearance]; [self persist:s];
}
- (void)authorLink:(id)sender{(void)sender;[NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"https://b23.tv/9GbiRGo"]];}
- (void)adapterLink:(id)sender{(void)sender;[NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"https://github.com/LCYLYM"]];}

- (void)startGuide:(id)sender{
    (void)sender; [self.guide close];
    NSData *data=[NSData dataWithContentsOfFile:[NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"Tutorial.json"]];
    self.guideSteps=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]:nil;
    self.guideIndex=0; [self showGuideStep];
}
- (void)showGuideStep{
    [self.guide close]; if(self.guideIndex>=self.guideSteps.count)return;
    NSDictionary *step=self.guideSteps[self.guideIndex];
    NSViewController *content=[NSViewController new]; content.view=[[NSView alloc]initWithFrame:NSMakeRect(0,0,340,170)];
    NSTextField *heading=[NSTextField wrappingLabelWithString:step[@"title"]?:@""];
    heading.font=[NSFont systemFontOfSize:14 weight:NSFontWeightSemibold]; heading.frame=NSMakeRect(16,132,308,22); [content.view addSubview:heading];
    NSTextField *body=[NSTextField wrappingLabelWithString:step[@"body"]?:@""];
    body.font=[NSFont systemFontOfSize:12]; body.textColor=NSColor.secondaryLabelColor; body.frame=NSMakeRect(16,52,308,74); [content.view addSubview:body];
    NSButton *end=[NSButton buttonWithTitle:@"关闭" target:self action:@selector(endGuide:)]; end.bezelStyle=NSBezelStyleRounded; end.frame=NSMakeRect(16,14,76,28); [content.view addSubview:end];
    NSButton *next=[NSButton buttonWithTitle:self.guideIndex+1==self.guideSteps.count?@"完成":@"下一步" target:self action:@selector(nextGuide:)]; next.bezelStyle=NSBezelStyleRounded; next.frame=NSMakeRect(248,14,76,28); [content.view addSubview:next];
    NSDictionary *anchors=@{@"options":self.backendSegment,@"apply":self.primaryButton,@"confirm":self.primaryButton,@"login":self.loginIconButton,@"restore":self.secondaryButton.hidden?self.primaryButton:self.secondaryButton};
    NSView *anchor=anchors[step[@"anchor"]]?:self.primaryButton;
    self.guide=[NSPopover new]; self.guide.behavior=NSPopoverBehaviorApplicationDefined;
    self.guide.contentViewController=content; self.guide.contentSize=NSMakeSize(340,170);
    [self.guide showRelativeToRect:anchor.bounds ofView:anchor preferredEdge:NSRectEdgeMaxY];
}
- (void)nextGuide:(id)sender{
    (void)sender; NSDictionary *step=self.guideSteps[self.guideIndex]; NSString *req=step[@"requires"];
    if(([req isEqual:@"trial"]&&!self.trial&&!self.active)||([req isEqual:@"active"]&&!self.active)){
        [self showFeedback:[req isEqual:@"active"]?@"请先点击“保留使用”再继续":@"请先点击“启用猫猫指针”" error:NO]; return;
    }
    self.guideIndex++; [self showGuideStep];
}
- (void)endGuide:(id)sender{(void)sender;[self.guide close];self.guide=nil;}
@end
