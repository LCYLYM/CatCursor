// Opt-in WindowServer integration. Use only a fixture for the remote signals.
// No input injection, power assertions or connection to another device.
#import "CCSkinEngine.h"
#import "CCShake.h"
#import "../Sources/CCRemoteActivity.m"
#import <QuartzCore/QuartzCore.h>
#include <unistd.h>

@interface CCSkinEngine (TestAccess)
- (void)observePointerSource:(pid_t)pid atTime:(double)now;
- (CGFloat)displaySideAtTime:(double)now delta:(NSPoint)delta;
- (void)withdrawPanel;
- (void)checkPanelsAtTime:(double)now;
- (BOOL)overMenuBar:(NSPoint)point;
- (BOOL)useMenuCursorAt:(NSPoint)point time:(double)now;
@end
// Simulate only the open panel. The cursor and window calls still go to macOS.
@interface FixtureSkin : CCSkinEngine
@property BOOL controlCenter;
@property BOOL onBar;
- (BOOL)checkScreenEdges;
@end
@implementation FixtureSkin
- (BOOL)overMenuBar:(NSPoint)point{(void)point;return self.onBar;}
- (BOOL)checkScreenEdges{
    for(NSScreen *display in NSScreen.screens){
        NSRect frame=display.frame;
        if(![super overMenuBar:NSMakePoint(NSMidX(frame),NSMaxY(frame))]||
           ![super overMenuBar:NSMakePoint(NSMidX(frame),NSMaxY(frame)-12)]||
           [super overMenuBar:NSMakePoint(NSMidX(frame),NSMidY(frame))])return NO;
    }
    return YES;
}
- (void)checkPanelsAtTime:(double)now{
    if(self.controlCenter)[self setValue:@"control-center" forKey:@"panelReason"];
    else [super checkPanelsAtTime:now];
}
@end
static void checkShake(void){
    for(int axis=0;axis<3;axis++){
        CCShake s={0};int hits=0;
        for(int i=0;i<32;i++){
            double d=(i/8)%2?-6:6;
            if(cc_shake_move(&s,axis==1?0:d,axis==0?0:d,1+i*0.01))hits++;
        }
        assert(hits==1);
    }
    CCShake drift={0},jitter={0},slow={0},jump={0},s={0};
    for(int i=0;i<80;i++){
        double sign=i%2?-1:1;
        assert(!cc_shake_move(&drift,50,0,1+i*0.01));
        assert(!cc_shake_move(&jitter,sign*12,-sign*8,1+i*0.01));
        assert(!cc_shake_move(&slow,sign*60,0,1+i*0.3));
        assert(!cc_shake_move(&jump,sign*900,0,1+i*0.03));
    }
    cc_shake_trigger(&s,2,false);
    assert(cc_shake_level(&s,2)==0&&cc_shake_level(&s,2.1)==1);
    cc_shake_trigger(&s,2.3,false);
    assert(cc_shake_level(&s,2.7)==1);
    double shrinking=cc_shake_level(&s,2.84);
    assert(shrinking>0&&shrinking<1);
    cc_shake_trigger(&s,2.84,false);
    assert(cc_shake_level(&s,2.84)==shrinking&&cc_shake_level(&s,3.55)==0);
    cc_shake_trigger(&s,4,true);
    assert(cc_shake_level(&s,4)==1&&cc_shake_level(&s,4.45)==0);
    puts("PASS shake axes, drift, jitter, slow motion, jumps, retrigger and reduced motion");
}
@interface FixtureRemote : CCRemoteActivity
@property BOOL active;
@end
@implementation FixtureRemote
- (BOOL)refreshAtTime:(double)now{(void)now;return self.active;}
- (BOOL)activeAtTime:(double)now{(void)now;return self.active;}
@end
@interface FixtureSamples : CCRemoteActivity
@property(nonatomic,strong) NSNumber *value;
@end
@implementation FixtureSamples
- (NSString *)runningBundle{return nil;}
- (NSNumber *)readBundle:(NSString *)bundle{(void)bundle;return self.value;}
@end
static void checkReconnect(void){
    FixtureSamples *monitor=[FixtureSamples new];
    monitor.value=@NO;assert(![monitor refreshAtTime:0]);
    monitor.value=@YES;assert([monitor refreshAtTime:1]);
    monitor.value=@NO;assert([monitor refreshAtTime:2]);
    assert([monitor refreshAtTime:5]); // Controller switch, three-second gap.
    monitor.value=@YES;assert([monitor refreshAtTime:6]);
    monitor.value=@NO;assert([monitor refreshAtTime:7]);
    monitor.value=nil;assert([monitor refreshAtTime:12]); // Unknown resets the grace period.
    monitor.value=@NO;assert([monitor refreshAtTime:13]);
    assert([monitor refreshAtTime:17.99]);
    assert(![monitor refreshAtTime:18]);
    [monitor invalidate];
    monitor.value=nil;assert([monitor refreshAtTime:19]);
    [monitor invalidate];
    puts("PASS controller switches, unavailable samples and stable release");
}
static void pump(CCSkinEngine *skin,double duration){
    double end=CCNow()+duration;
    do{@autoreleasepool{
        NSEvent *e;
        for(int i=0;i<32&&(e=[NSApp nextEventMatchingMask:NSEventMaskAny untilDate:NSDate.distantPast inMode:NSDefaultRunLoopMode dequeue:YES]);i++)
            [NSApp sendEvent:e];
        [skin tick]; usleep(5000);
    }}while(CCNow()<end);
}
static BOOL check(CCSkinEngine *s,const char *label,BOOL own,NSString *reason,BOOL covered){
    NSDictionary *r=s.status;
    BOOL pass=![r[@"panelCursor"] boolValue]&&[r[@"hiddenByUs"] boolValue]==own&&[r[@"backgroundEnabled"] boolValue]==own&&
        [r[@"systemCursorVisible"] boolValue]!=own&&[r[@"windowVisible"] boolValue]==(own||covered)&&
        [r[@"yieldReason"] isEqual:reason]&&[r[@"covered"] boolValue]==covered;
    printf("%s %s own=%d background=%d system=%d panel=%d covered=%d yield=%s\n",pass?"PASS":"FAIL",label,
        [r[@"hiddenByUs"] boolValue],[r[@"backgroundEnabled"] boolValue],[r[@"systemCursorVisible"] boolValue],
        [r[@"windowVisible"] boolValue],[r[@"covered"] boolValue],[r[@"yieldReason"] UTF8String]);
    fflush(stdout);return pass;
}
static NSData *pixels(CGImageRef image,size_t side){
    if(!image||!side||side>256)return nil;
    NSMutableData *data=[NSMutableData dataWithLength:side*side*4];
    CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx=CGBitmapContextCreate(data.mutableBytes,side,side,8,side*4,space,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if(!ctx)return nil;
    CGContextDrawImage(ctx,CGRectMake(0,0,side,side),image);
    CGContextRelease(ctx);
    return data;
}
static BOOL checkPanelCat(CCSkinEngine *skin,const char *label){
    NSDictionary *r=skin.status;
    NSDictionary *role=[skin valueForKey:@"roles"][@"link"];
    CGImageRef sheet=(__bridge CGImageRef)[skin valueForKey:@"sheets"][@"link"];
    NSInteger frame=[r[@"frame"] integerValue];
    CGImageRef expected=CGImageCreateWithImageInRect(sheet,CGRectMake(0,frame*64,64,64));
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    NSCursor *cursor=NSCursor.currentSystemCursor;
#pragma clang diagnostic pop
    CGImageRef actual=[cursor.image CGImageForProposedRect:NULL context:nil hints:nil];
    size_t side=actual?CGImageGetWidth(actual):0;
    BOOL pass=[r[@"selection"] isEqual:@"link"]&&[r[@"role"] isEqual:@"link"]&&
        [r[@"panelCursor"] boolValue]&&[r[@"backgroundEnabled"] boolValue]&&![r[@"yielding"] boolValue]&&
        ![r[@"windowVisible"] boolValue]&&![r[@"hiddenByUs"] boolValue]&&[r[@"systemCursorVisible"] boolValue]&&
        NSEqualSizes(cursor.image.size,NSMakeSize(32,32))&&fabs(cursor.hotSpot.x-32*[role[@"hotspotX"] doubleValue])<0.5&&
        fabs(cursor.hotSpot.y-32*[role[@"hotspotY"] doubleValue])<0.5&&[pixels(actual,side) isEqual:pixels(expected,side)];
    if(expected)CGImageRelease(expected);
    printf("%s %s frame=%ld\n",pass?"PASS":"FAIL",label,(long)frame);
    return pass;
}
int main(int argc,const char **argv){@autoreleasepool{
    NSString *type=(__bridge NSString *)kIOPMAssertionTypeKey,*level=(__bridge NSString *)kIOPMAssertionLevelKey;
    NSString *display=(__bridge NSString *)kIOPMAssertPreventUserIdleDisplaySleep;
    assert(hasDisplayAssertion(@[@{type:display,level:@255}]));
    assert(!hasDisplayAssertion(@[@{type:display,level:@0}]));
    assert(!hasDisplayAssertion(@[@{type:@"PreventUserIdleSystemSleep",level:@255}]));
    assert(!hasDisplayAssertion(@[]));
    assert(matchesUU(@"/Fixture.app",@"/Fixture.app/Contents/Helpers/UURemoteServer"));
    assert(!matchesUU(@"/Fixture.app",@"/Other.app/Contents/Helpers/UURemoteServer"));
    assert(!matchesUU(@"/Fixture.app",@"/Fixture.app/Contents/MacOS/UURemote"));
    puts("PASS display assertion and helper filters");
    checkReconnect();
    checkShake();
    if(argc==1)return 0;
    if(argc!=2||strcmp(argv[1],"--allow-cursor-changes"))return 64;
    [NSApplication sharedApplication];[NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];[NSApp finishLaunching];
    int fd=CCAcquireLock(NULL);if(fd<0)return 73;
    FixtureRemote *fixture=[FixtureRemote new];fixture.active=YES;
    FixtureSkin *skin=[[FixtureSkin alloc]initWithRemoteActivity:fixture];
    NSPanel *blocker=nil;
    BOOL ok=YES;
    @try{
        if(![skin.status[@"systemCursorVisible"] boolValue]){puts("BLOCKED hidden baseline");return 2;}
        NSDictionary *r=[skin applyMode:@"full" pointSize:32];
        if(![r[@"ok"] boolValue]){NSLog(@"%@",r[@"message"]);return 3;}
        pump(skin,0.1);ok&=check(skin,"start during UU",NO,@"uu-remote",NO);
        fixture.active=NO;pump(skin,0.45);
        ok&=check(skin,"UU ended",YES,@"",NO);
        NSPanel *panel=[skin valueForKey:@"panel"];
        assert(panel.ignoresMouseEvents&&!panel.canBecomeKeyWindow&&panel.worksWhenModal);
        assert(!skin.showInScreenshots&&panel.sharingType==NSWindowSharingNone);
        [skin setValue:@YES forKey:@"externalScreenshot"];
        pump(skin,0.12);ok&=check(skin,"default screenshot",NO,@"screenshot",NO);
        skin.showInScreenshots=YES;
        pump(skin,0.22);ok&=check(skin,"opted in screenshot",YES,@"",NO);
        assert(panel.sharingType==NSWindowSharingReadOnly);
        fixture.active=YES;pump(skin,0.08);
        ok&=check(skin,"UU overrides screenshot preference",NO,@"uu-remote",NO);
        fixture.active=NO;[skin setValue:@NO forKey:@"externalScreenshot"];
        skin.showInScreenshots=NO;pump(skin,0.3);
        assert(panel.sharingType==NSWindowSharingNone);
        ok&=check(skin,"capture ended",YES,@"",NO);
        ok&=[skin selectRole:@"link"];
        ok&=[skin checkScreenEdges];
        skin.onBar=YES;pump(skin,0.12);
        ok&=checkPanelCat(skin,"menu bar before press");
        // The pointer can leave the button before the opening animation
        // publishes the popover. There must be no trip back to the overlay.
        skin.onBar=NO;pump(skin,0.08);
        ok&=checkPanelCat(skin,"button released, panel still absent");
        ok&=[skin useMenuCursorAt:NSZeroPoint time:CCNow()+0.8];
        skin.controlCenter=YES;pump(skin,0.18);
        ok&=checkPanelCat(skin,"Control Center pinned cat");
        NSNumber *firstFrame=skin.status[@"frame"];
        pump(skin,0.12);ok&=checkPanelCat(skin,"Control Center animation");
        ok&=![firstFrame isEqual:skin.status[@"frame"]];
        [skin applyPaused:YES];pump(skin,0.08);
        ok&=check(skin,"pause in Control Center",NO,@"user-paused",NO);
        [skin applyPaused:NO];pump(skin,0.1);
        ok&=checkPanelCat(skin,"Control Center resume");
        fixture.active=YES;pump(skin,0.08);
        ok&=check(skin,"UU in Control Center",NO,@"uu-remote",NO);
        fixture.active=NO;pump(skin,0.28);
        ok&=checkPanelCat(skin,"Control Center after UU");
        [skin setValue:@YES forKey:@"externalScreenshot"];pump(skin,0.08);
        ok&=check(skin,"capture in Control Center",NO,@"screenshot",NO);
        [skin setValue:@NO forKey:@"externalScreenshot"];pump(skin,0.12);
        ok&=checkPanelCat(skin,"Control Center after capture");
        skin.controlCenter=NO;
        [skin setValue:nil forKey:@"panelReason"];pump(skin,0.07);
        ok&=checkPanelCat(skin,"gap between panels");
        pump(skin,0.23);
        ok&=check(skin,"Control Center closed",YES,@"",NO);
        ok&=[skin selectRole:@"auto"];
        // Replay only deltas. The real pointer stays at the same hotspot.
        double t=CCNow();
        for(int i=0;i<4;i++)
            [skin displaySideAtTime:t-(3-i)*0.06 delta:NSMakePoint(i%2?-60:60,0)];
        // A transient ordering conflict must not consume an ongoing gesture.
        [skin withdrawPanel];
        pump(skin,0.14);
        BOOL disabled=[NSUserDefaults.standardUserDefaults boolForKey:@"CGDisableCursorLocationMagnification"]||
            (NSApp.currentSystemPresentationOptions&NSApplicationPresentationDisableCursorLocationAssistance);
        CGFloat expected=disabled?32:96;
        printf("shake panel=%.0f content=%.0f expected=%.0f\n",panel.frame.size.width,panel.contentView.bounds.size.width,expected);
        ok&=panel.frame.size.width==expected&&panel.contentView.bounds.size.width==expected;
        ok&=[skin.status[@"pointSize"] integerValue]==32&&panel.ignoresMouseEvents;
        ok&=check(skin,"shake",YES,@"",NO);
        fixture.active=YES;pump(skin,0.04);
        ok&=check(skin,"UU during shake",NO,@"uu-remote",NO);
        fixture.active=NO;pump(skin,0.25);
        ok&=panel.frame.size.width==32&&panel.contentView.bounds.size.width==32;
        ok&=check(skin,"normal size after UU",YES,@"",NO);
        blocker=[[NSPanel alloc]initWithContentRect:NSInsetRect(panel.frame,-28,-28)
            styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
        blocker.opaque=YES;blocker.ignoresMouseEvents=YES;blocker.hasShadow=NO;blocker.releasedWhenClosed=NO;
        blocker.animationBehavior=NSWindowAnimationBehaviorNone;blocker.level=NSPopUpMenuWindowLevel;
        [blocker orderFrontRegardless];[CATransaction flush];pump(skin,0.15);
        ok&=check(skin,"ordinary popup",YES,@"",NO);
        // Lower only the test panel to reproduce an unavoidable higher-level overlay.
        panel.level=NSFloatingWindowLevel;[blocker orderFrontRegardless];[CATransaction flush];pump(skin,0.33);
        ok&=check(skin,"covered",NO,@"",YES);
        [blocker orderOut:nil];pump(skin,0.35);
        ok&=check(skin,"uncovered",YES,@"",NO);
        NSArray *controllers=[skin valueForKey:@"controllers"];
        printf("Skydive sources=%lu monitor=%d\n",(unsigned long)controllers.count,[skin.status[@"pointerMonitor"] boolValue]);
        if(!controllers.count)[skin setValue:@[NSRunningApplication.currentApplication] forKey:@"controllers"];
        pid_t pid=[[[skin valueForKey:@"controllers"] firstObject] processIdentifier];
        [skin observePointerSource:0 atTime:CCNow()];pump(skin,0.05);
        ok&=check(skin,"unattributed input",YES,@"",NO);
        for(NSRunningApplication *app in controllers){
            [skin setValue:@0 forKey:@"skydiveUntil"];
            [skin observePointerSource:app.processIdentifier atTime:CCNow()];
            ok&=[[skin valueForKey:@"skydiveUntil"] doubleValue]>CCNow();
        }
        [skin observePointerSource:pid atTime:CCNow()];pump(skin,0.1);
        ok&=check(skin,"Skydive",NO,@"skydive",NO);
        fixture.active=YES;pump(skin,0.08);
        ok&=check(skin,"overlap",NO,@"uu-remote",NO);
        fixture.active=NO;pump(skin,0.08);
        ok&=check(skin,"Skydive remains",NO,@"skydive",NO);
        [skin setValue:@0 forKey:@"skydiveUntil"];pump(skin,0.45);
        ok&=check(skin,"both ended",YES,@"",NO);
        [skin applyPaused:YES];fixture.active=YES;pump(skin,0.06);
        fixture.active=NO;pump(skin,0.06);
        ok&=check(skin,"manual pause persists",NO,@"user-paused",NO);
        [skin applyPaused:NO];pump(skin,0.15);
        ok&=check(skin,"resume",YES,@"",NO);
    }@finally{
        [blocker orderOut:nil];[blocker close];[skin restore];usleep(80000);
        ok&=check(skin,"restore",NO,@"",NO);close(fd);
    }
    return ok?0:1;
}}
