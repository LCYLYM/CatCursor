#import "CCSkinEngine.h"
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>
#include <dlfcn.h>
#include <math.h>
#include <unistd.h>

static void *sky(void){static void *handle;static dispatch_once_t once;dispatch_once(&once,^{handle=dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",RTLD_LAZY|RTLD_LOCAL);});return handle;}
static BOOL backgroundCursor(BOOL enabled){
    int(*connection)(void)=dlsym(sky(),"CGSMainConnectionID");
    CGError(*set)(int,int,CFStringRef,CFTypeRef)=dlsym(sky(),"CGSSetConnectionProperty");
    if(!connection||!set)return NO;
    void(*override)(int,bool)=dlsym(sky(),"CGSSetDockCursorOverride");
    if(override)override(connection(),enabled);
    return set(connection(),connection(),CFSTR("SetsCursorInBackground"),enabled?kCFBooleanTrue:kCFBooleanFalse)==kCGErrorSuccess;
}
static BOOL cursorVisible(void){bool(*visible)(void)=dlsym(sky(),"CGCursorIsVisible");return visible?visible():YES;}

@interface CCSkinView : NSView
@property(nonatomic,strong) id image;
@end
@implementation CCSkinView
- (BOOL)isFlipped{return YES;}
- (void)drawRect:(NSRect)rect{
    (void)rect;[[NSColor clearColor] set];NSRectFillUsingOperation(self.bounds,NSCompositingOperationCopy);
    if(self.image){CGContextRef context=NSGraphicsContext.currentContext.CGContext;
        CGContextSaveGState(context);CGContextTranslateCTM(context,0,self.bounds.size.height);CGContextScaleCTM(context,1,-1);
        CGContextDrawImage(context,self.bounds,(__bridge CGImageRef)self.image);CGContextRestoreGState(context);}
}
@end

// Compare only cursor artwork, never screen pixels or the contents of another app.
static NSString *fingerprint(CGImageRef image){
    if(!image)return nil;
    unsigned char pixels[32*32*4]={0};CGColorSpaceRef cs=CGColorSpaceCreateDeviceRGB();
    CGContextRef c=CGBitmapContextCreate(pixels,32,32,8,128,cs,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);CGColorSpaceRelease(cs);
    if(!c)return nil;CGContextDrawImage(c,CGRectMake(0,0,32,32),image);CGContextRelease(c);
    return CCSHA256([NSData dataWithBytes:pixels length:sizeof(pixels)]);
}
static CGImageRef cursorImage(NSCursor *cursor){return [cursor.image CGImageForProposedRect:NULL context:nil hints:nil];}

@interface CCSkinEngine ()
@property(nonatomic,strong) NSPanel *panel;
@property(nonatomic,strong) CCSkinView *view;
@property(nonatomic,strong) NSDictionary *roles,*sheets;
@property(nonatomic,strong) NSMutableDictionary *templates;
@property(nonatomic,copy) NSString *mode,*role,*lastFingerprint,*forcedRole;
@property(nonatomic) NSInteger pointSize,frame;
@property(nonatomic) double started,lastRecognition;
@property(nonatomic) BOOL running,hiddenByUs,recognized;
@property(nonatomic) NSUInteger renderedFrames,recognitionReads,tickSamples;
@property(nonatomic) int lastSeed;
@property(nonatomic) double lastTick,tickGapMax,tickWorkMax,recognitionRetryUntil;
@property(nonatomic,strong) NSMutableSet *seenRoles;
@end
@implementation CCSkinEngine {
    NSUInteger _tickGaps[128];
}
- (BOOL)available{return YES;}
- (NSString *)unavailableReason{return @"";}
- (instancetype)init{self=[super init];if(self){self.templates=[NSMutableDictionary dictionary];self.frame=-1;}return self;}
- (void)addCursor:(NSCursor*)cursor role:(NSString*)role{
    NSString *key=fingerprint(cursorImage(cursor));if(key)self.templates[key]=role;
}
- (void)loadTemplates:(NSArray*)roles{
    [self.templates removeAllObjects];
    void *hi=dlopen("/System/Library/Frameworks/ApplicationServices.framework/Frameworks/HIServices.framework/HIServices",RTLD_LAZY|RTLD_LOCAL);
    int(*connection)(void)=dlsym(hi,"CGSMainConnectionID");
    CGError(*copyCore)(int,int,CFArrayRef*,CGSize*,CGPoint*,NSUInteger*,CGFloat*)=dlsym(hi,"CoreCursorCopyImages");
    CGError(*copyNamed)(int,char*,CGSize*,CGPoint*,NSUInteger*,CGFloat*,CFArrayRef*)=dlsym(hi,"CGSCopyRegisteredCursorImages");
    if(connection&&copyCore){for(NSDictionary *role in roles){for(NSString *name in role[@"macIdentifiers"]){
        if(![name hasPrefix:@"com.apple.cursor."]&&![name isEqual:@"com.apple.coregraphics.Wait"])continue;
        CFArrayRef raw=NULL;CGSize size={0};CGPoint hot={0};NSUInteger frames=0;CGFloat duration=0;
        CGError e=[name hasPrefix:@"com.apple.cursor."]?copyCore(connection(),name.pathExtension.intValue,&raw,&size,&hot,&frames,&duration):(copyNamed?copyNamed(connection(),(char*)name.UTF8String,&size,&hot,&frames,&duration,&raw):kCGErrorFailure);
        if(e==0&&raw){
            for(id obj in (__bridge NSArray*)raw){CGImageRef sheet=(__bridge CGImageRef)obj;
                if(CFGetTypeID((__bridge CFTypeRef)obj)!=CGImageGetTypeID()||!frames)continue;
                size_t height=CGImageGetHeight(sheet)/frames;
                for(NSUInteger i=0;i<frames&&i<24;i++){CGImageRef im=CGImageCreateWithImageInRect(sheet,CGRectMake(0,i*height,CGImageGetWidth(sheet),height));NSString *key=fingerprint(im);if(key)self.templates[key]=role[@"id"];if(im)CGImageRelease(im);}
            }
        }if(raw)CFRelease(raw);
    }}}
    if(hi)dlclose(hi);
    [self addCursor:NSCursor.arrowCursor role:@"normal"];
    [self addCursor:NSCursor.IBeamCursor role:@"text"];
    [self addCursor:NSCursor.pointingHandCursor role:@"link"];
    [self addCursor:NSCursor.crosshairCursor role:@"precision"];
    [self addCursor:NSCursor.operationNotAllowedCursor role:@"unavailable"];
    [self addCursor:NSCursor.resizeLeftRightCursor role:@"horizontal"];
    [self addCursor:NSCursor.resizeUpDownCursor role:@"vertical"];
    [self addCursor:NSCursor.openHandCursor role:@"move"];
    [self addCursor:NSCursor.closedHandCursor role:@"move"];
    [self addCursor:NSCursor.dragCopyCursor role:@"alternate"];
    [self addCursor:NSCursor.dragLinkCursor role:@"alternate"];
}
- (NSDictionary *)applyMode:(NSString *)mode pointSize:(NSInteger)pointSize{
    [self restore];
    if(!CCIsConsoleSession())return @{@"ok":@NO,@"message":@"请在当前图形登录会话中启用。"};
    if(![@[@"full",@"compatible",@"smooth",@"static"] containsObject:mode]||![@[@24,@32,@48] containsObject:@(pointSize)])return @{@"ok":@NO,@"message":@"动画模式或尺寸非法。"};
    NSError *error=nil;NSDictionary *manifest=CCLoadManifest(&error);if(!manifest)return @{@"ok":@NO,@"message":error.localizedDescription};
    NSMutableDictionary *roles=[NSMutableDictionary dictionary],*sheets=[NSMutableDictionary dictionary];
    for(NSDictionary *role in manifest[@"roles"]){
        NSDictionary *variant=role[@"variants"][mode];NSData *data=CCAssetData(variant[@"sheets"][[NSString stringWithFormat:@"%ld",(long)pointSize*2]],&error);
        CGImageSourceRef source=data?CGImageSourceCreateWithData((__bridge CFDataRef)data,NULL):NULL;
        CGImageRef sheet=source?CGImageSourceCreateImageAtIndex(source,0,(__bridge CFDictionaryRef)@{(__bridge NSString*)kCGImageSourceShouldCacheImmediately:@YES}):NULL;if(source)CFRelease(source);
        if(sheet){CGImageRef decoded=CCCreateDecodedImage(sheet);CGImageRelease(sheet);sheet=decoded;}
        if(!sheet)return @{@"ok":@NO,@"message":error.localizedDescription?:@"素材解码失败。"};
        roles[role[@"id"]]=role;sheets[role[@"id"]]=CFBridgingRelease(sheet);
    }
    self.roles=roles;self.sheets=sheets;self.mode=mode;self.pointSize=pointSize;
    [self loadTemplates:manifest[@"roles"]];
    for(NSString *role in sheets){CGImageRef im=CGImageCreateWithImageInRect((__bridge CGImageRef)sheets[role],CGRectMake(0,0,pointSize*2,pointSize*2));NSString *key=fingerprint(im);if(key)self.templates[key]=role;if(im)CGImageRelease(im);}
    self.panel=[[NSPanel alloc]initWithContentRect:NSMakeRect(0,0,pointSize,pointSize) styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
    self.panel.title=@"CatCursorSkin";
    self.panel.opaque=NO;self.panel.backgroundColor=NSColor.clearColor;self.panel.hasShadow=NO;self.panel.ignoresMouseEvents=YES;
    self.panel.level=CGWindowLevelForKey(kCGCursorWindowLevelKey)-1;
    self.panel.collectionBehavior=NSWindowCollectionBehaviorCanJoinAllSpaces|NSWindowCollectionBehaviorFullScreenAuxiliary|NSWindowCollectionBehaviorStationary|NSWindowCollectionBehaviorIgnoresCycle;
    self.panel.hidesOnDeactivate=NO;self.panel.releasedWhenClosed=NO;
    self.view=[[CCSkinView alloc]initWithFrame:NSMakeRect(0,0,pointSize,pointSize)];self.panel.contentView=self.view;
    if(!backgroundCursor(YES)){[self restore];return @{@"ok":@NO,@"message":@"当前系统未允许后台控制指针，已停止。"};}
    self.running=YES;self.role=@"normal";self.frame=-1;self.started=CCNow();self.lastRecognition=0;self.lastFingerprint=nil;self.renderedFrames=0;self.seenRoles=[NSMutableSet set];self.recognitionReads=0;self.tickSamples=0;self.lastTick=0;self.tickGapMax=0;self.tickWorkMax=0;memset(_tickGaps,0,sizeof(_tickGaps));
    [self tick];
    // WindowServer publishes cursor visibility asynchronously to shared memory.
    for(int attempt=0;attempt<12&&self.running&&cursorVisible();attempt++){usleep(10000);[NSApp updateWindows];[self tick];}
    if(!self.running||cursorVisible()){CCLog([NSString stringWithFormat:@"skin start running=%d ownHide=%d visible=%d console=%d",self.running,self.hiddenByUs,cursorVisible(),CCIsConsoleSession()]);[self restore];return @{@"ok":@NO,@"message":@"系统指针隐藏未通过回读，已恢复。"};}
    return @{@"ok":@YES,@"backend":@"screen-skin",@"message":@"猫猫皮肤已进入 20 秒试用，请确认是否保留。",@"appliedSlots":@17,@"skipped":@[]};
}
- (void)tick{
    if(!self.running)return;
    double now=CCNow();
    if(self.lastTick){double gap=(now-self.lastTick)*1000;_tickGaps[MIN(127,(NSUInteger)ceil(gap))]++;self.tickSamples++;self.tickGapMax=MAX(self.tickGapMax,gap);}self.lastTick=now;
    // The shared cursor seed changes when artwork changes; it does not fetch pixels.
    static int(*seed)(void);static dispatch_once_t once;dispatch_once(&once,^{seed=dlsym(sky(),"CGSCurrentCursorSeed");});
    int currentSeed=seed?seed():0;
    BOOL seedChanged=seed&&currentSeed!=self.lastSeed;
    // WindowServer can publish its seed before the matching cursor image is readable.
    // Re-read briefly after a transition, then keep the settled image cached.
    if(seedChanged)self.recognitionRetryUntil=now+.1;
    BOOL artworkChanged=!self.lastFingerprint||seedChanged||
        (now<self.recognitionRetryUntil&&now-self.lastRecognition>=1.0/60)||
        (!seed&&now-self.lastRecognition>=1.0/30);
    if(!self.forcedRole&&artworkChanged){
        self.lastSeed=currentSeed;self.recognitionReads++;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        NSCursor *cursor=NSCursor.currentSystemCursor;
#pragma clang diagnostic pop
        NSString *key=fingerprint(cursorImage(cursor));
        if(key&&![key isEqual:self.lastFingerprint]){
            self.lastFingerprint=key;NSString *role=self.templates[key];self.recognized=role!=nil;
            // Custom application cursors use the theme's normal pointer while preserving its actual hotspot location.
            role=role?:@"normal";
            if(![role isEqual:self.role]){self.role=role;self.started=now;self.frame=-1;}
        }
        [self.seenRoles addObject:self.role];self.lastRecognition=now;
    }
    if(self.forcedRole&&![self.role isEqual:self.forcedRole]){self.role=self.forcedRole;self.frame=-1;self.started=now;self.recognized=YES;[self.seenRoles addObject:self.role];}
    NSDictionary *role=self.roles[self.role],*variant=role[@"variants"][self.mode];
    NSInteger count=[variant[@"frames"] integerValue];double duration=[variant[@"secondsPerFrame"] doubleValue];
    NSInteger frame=count>1?(NSInteger)((now-self.started)/duration)%count:0;
    BOOL frameChanged=frame!=self.frame;
    if(frameChanged){self.frame=frame;NSInteger pixels=self.pointSize*2;
        CGImageRef image=CGImageCreateWithImageInRect((__bridge CGImageRef)self.sheets[self.role],CGRectMake(0,frame*pixels,pixels,pixels));
        self.view.image=image?CFBridgingRelease(image):nil;self.view.needsDisplay=YES;self.renderedFrames++;
    }
    NSPoint mouse=NSEvent.mouseLocation;CGFloat hotX=[role[@"hotspotX"] doubleValue]*self.pointSize,hotY=[role[@"hotspotY"] doubleValue]*self.pointSize;
    NSPoint origin=NSMakePoint(floor(mouse.x-hotX),floor(mouse.y-(self.pointSize-hotY)));
    BOOL moved=!NSEqualPoints(origin,self.panel.frame.origin);
    if(moved)[self.panel setFrameOrigin:origin];
    if(!self.panel.isVisible)[self.panel orderFrontRegardless];
    [self.view displayIfNeeded];
    // The worker pumps AppKit manually. Commit this position now instead of
    // leaving it in an implicit transaction until the next event-loop pass.
    if(moved||frameChanged)[CATransaction flush];
    if(self.hiddenByUs&&cursorVisible()){CGDisplayShowCursor(kCGNullDirectDisplay);self.hiddenByUs=NO;}
    self.tickWorkMax=MAX(self.tickWorkMax,(CCNow()-now)*1000);
    if(!self.hiddenByUs){CGError error=CGDisplayHideCursor(kCGNullDirectDisplay);self.hiddenByUs=error==kCGErrorSuccess;if(error!=kCGErrorSuccess){[self restore];CCLog(@"系统指针隐藏失败，已停止皮肤。");}}
}
- (BOOL)selectRole:(NSString *)role{
    if(role.length&&![role isEqual:@"auto"]&&!self.roles[role])return NO;
    self.forcedRole=[role isEqual:@"auto"]||!role.length?nil:role;self.lastFingerprint=nil;[self tick];return YES;
}
- (NSDictionary *)performance{
    NSUInteger cumulative=0,p95=0,p99=0;
    for(NSUInteger i=0;i<128;i++){cumulative+=_tickGaps[i];if(!p95&&cumulative>=self.tickSamples*.95)p95=i;if(!p99&&cumulative>=self.tickSamples*.99)p99=i;}
    return @{@"tickSamples":@(self.tickSamples),@"tickGapP95Ms":@(p95),@"tickGapP99Ms":@(p99),@"tickGapMaxMs":@(self.tickGapMax),@"tickWorkMaxMs":@(self.tickWorkMax),@"recognitionReads":@(self.recognitionReads)};
}
- (NSDictionary *)status{
    NSPoint point=NSEvent.mouseLocation;
    return @{@"ok":@YES,@"backend":@"screen-skin",@"running":@(self.running),@"selection":self.forcedRole?:@"auto",@"performance":[self performance],@"hiddenByUs":@(self.hiddenByUs),@"systemCursorVisible":@(cursorVisible()),@"role":self.role?:@"",@"recognized":@(self.recognized),@"seenRoles":self.seenRoles.allObjects?:@[],@"frame":@(self.frame),@"frameCount":self.roles[self.role][@"variants"][self.mode][@"frames"]?:@0,@"sourceSHA256":self.roles[self.role][@"variants"][self.mode][@"sheets"][[NSString stringWithFormat:@"%ld",(long)self.pointSize*2]][@"sha256"]?:@"",@"framePixelHash":fingerprint((__bridge CGImageRef)self.view.image)?:@"",@"renderedFrames":@(self.renderedFrames),@"pointSize":@(self.pointSize),@"windowNumber":@(self.panel?self.panel.windowNumber:0),@"windowVisible":@(self.panel.isVisible),@"mouseX":@(point.x),@"mouseY":@(point.y),@"windowX":@(self.panel.frame.origin.x),@"windowY":@(self.panel.frame.origin.y)};
}
- (NSDictionary *)restore{
    self.running=NO;self.forcedRole=nil;
    if(self.hiddenByUs){CGError e=CGDisplayShowCursor(kCGNullDirectDisplay);if(e!=kCGErrorSuccess)return @{@"ok":@NO,@"message":@"系统指针显示失败，恢复进程将继续处理。"};self.hiddenByUs=NO;}
    backgroundCursor(NO);
    [self.panel orderOut:nil];[self.panel close];self.panel=nil;self.view=nil;self.sheets=nil;self.roles=nil;
    return @{@"ok":@YES,@"message":@"皮肤已停止，已释放本程序的指针控制。"};
}
- (void)dealloc{[self restore];}
@end
