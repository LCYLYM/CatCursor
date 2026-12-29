// Opt-in WindowServer integration. Use only a fixture for the remote signals.
// No input injection, power assertions or connection to another device.
#import "CCSkinEngine.h"
#import "../Sources/CCRemoteActivity.m"
#import <QuartzCore/QuartzCore.h>
#include <unistd.h>

@interface CCSkinEngine (TestAccess)
- (void)observePointerSource:(pid_t)pid atTime:(double)now;
@end
@interface FixtureRemote : NSObject
@property BOOL active;
@end
@implementation FixtureRemote
- (void)invalidate{}
- (BOOL)activeAtTime:(double)now{(void)now;return self.active;}
@end
@interface ProbeSkin : CCSkinEngine
@property(nonatomic,strong) FixtureRemote *fixture;
@end
@implementation ProbeSkin
- (void)refreshRemoteMonitor{[self setValue:self.fixture forKey:@"remote"];}
@end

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
    BOOL pass=[r[@"hiddenByUs"] boolValue]==own&&[r[@"backgroundEnabled"] boolValue]==own&&
        [r[@"systemCursorVisible"] boolValue]!=own&&[r[@"windowVisible"] boolValue]==(own||covered)&&
        [r[@"yieldReason"] isEqual:reason]&&[r[@"covered"] boolValue]==covered;
    printf("%s %s own=%d background=%d system=%d panel=%d covered=%d yield=%s\n",pass?"PASS":"FAIL",label,
        [r[@"hiddenByUs"] boolValue],[r[@"backgroundEnabled"] boolValue],[r[@"systemCursorVisible"] boolValue],
        [r[@"windowVisible"] boolValue],[r[@"covered"] boolValue],[r[@"yieldReason"] UTF8String]);
    fflush(stdout);return pass;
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
    if(argc==1)return 0;
    if(argc!=2||strcmp(argv[1],"--allow-cursor-changes"))return 64;
    [NSApplication sharedApplication];[NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];[NSApp finishLaunching];
    int fd=CCAcquireLock(NULL);if(fd<0)return 73;
    ProbeSkin *skin=[ProbeSkin new];skin.fixture=[FixtureRemote new];skin.fixture.active=YES;
    NSPanel *blocker=nil;
    BOOL ok=YES;
    @try{
        if(![skin.status[@"systemCursorVisible"] boolValue]){puts("BLOCKED hidden baseline");return 2;}
        NSDictionary *r=[skin applyMode:@"full" pointSize:32];
        if(![r[@"ok"] boolValue]){NSLog(@"%@",r[@"message"]);return 3;}
        pump(skin,0.1);ok&=check(skin,"start during UU",NO,@"uu-remote",NO);
        skin.fixture.active=NO;pump(skin,0.45);
        ok&=check(skin,"UU ended",YES,@"",NO);
        NSPanel *panel=[skin valueForKey:@"panel"];
        assert(panel.ignoresMouseEvents&&!panel.canBecomeKeyWindow&&panel.worksWhenModal);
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
        skin.fixture.active=YES;pump(skin,0.08);
        ok&=check(skin,"overlap",NO,@"uu-remote",NO);
        skin.fixture.active=NO;pump(skin,0.08);
        ok&=check(skin,"Skydive remains",NO,@"skydive",NO);
        [skin setValue:@0 forKey:@"skydiveUntil"];pump(skin,0.45);
        ok&=check(skin,"both ended",YES,@"",NO);
        [skin applyPaused:YES];skin.fixture.active=YES;pump(skin,0.06);
        skin.fixture.active=NO;pump(skin,0.06);
        ok&=check(skin,"manual pause persists",NO,@"user-paused",NO);
        [skin applyPaused:NO];pump(skin,0.15);
        ok&=check(skin,"resume",YES,@"",NO);
    }@finally{
        [blocker orderOut:nil];[blocker close];[skin restore];usleep(80000);
        ok&=check(skin,"restore",NO,@"",NO);close(fd);
    }
    return ok?0:1;
}}
