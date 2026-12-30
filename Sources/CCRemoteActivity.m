#import "CCRemoteActivity.h"
#import <AppKit/AppKit.h>
#import <IOKit/pwr_mgt/IOPMLib.h>
#include <dlfcn.h>
#include <libproc.h>
#include <notify.h>

// IOPMLibPrivate.h. Registration is optional. With no notification support,
// check on the existing worker heartbeat only while UU is running.
static char assertionChanges[]="com.apple.system.powermanagement.assertions.anychange";
typedef IOReturn (*NotifyAssertions)(char *,int);
enum { RegisterChanges=1, DeregisterChanges=2 };

static BOOL hasDisplayAssertion(NSArray *assertions){
    for(NSDictionary *item in assertions){
        if(![item[(__bridge NSString *)kIOPMAssertionTypeKey] isEqual:(__bridge NSString *)kIOPMAssertPreventUserIdleDisplaySleep])continue;
        NSNumber *level=item[(__bridge NSString *)kIOPMAssertionLevelKey];
        if(!level||level.intValue==kIOPMAssertionLevelOn)return YES;
    }
    return NO;
}

static BOOL matchesUU(NSString *bundle,NSString *executable){
    if(!bundle.length||!executable.length)return NO;
    return [executable isEqual:[bundle stringByAppendingPathComponent:@"Contents/Helpers/UURemoteServer"]];
}

static NSNumber *readActivity(NSString *bundle){
    CFDictionaryRef raw=NULL;
    if(IOPMCopyAssertionsByProcess(&raw)!=kIOReturnSuccess||!raw)return nil;
    NSDictionary *byPID=CFBridgingRelease(raw);
    for(NSNumber *pid in byPID){
        if(!hasDisplayAssertion(byPID[pid]))continue;
        char path[PROC_PIDPATHINFO_MAXSIZE]={0};
        if(proc_pidpath(pid.intValue,path,sizeof(path))>0&&matchesUU(bundle,@(path)))return @YES;
    }
    return @NO;
}

@interface CCRemoteActivity ()
@property(atomic,strong) NSNumber *sample;
@property(atomic) BOOL reading;
@end

@implementation CCRemoteActivity {
    NSString *_bundle;
    NotifyAssertions _notify;
    int _token;
    BOOL _observing,_refreshNeeded,_pending,_blocked,_needsRetry;
    double _nextCheck,_verifyBy,_clearAt,_issuedAt;
}
- (NSString *)runningBundle{
    for(NSRunningApplication *app in [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.netease.uuremote"]){
        if(!app.terminated&&app.bundleURL.path.length)return app.bundleURL.path.stringByResolvingSymlinksInPath;
    }
    return nil;
}
- (void)workspaceChanged:(NSNotification *)note{
    NSRunningApplication *app=note.userInfo[NSWorkspaceApplicationKey];
    if([note.name isEqual:NSWorkspaceDidWakeNotification]||[app.bundleIdentifier isEqual:@"com.netease.uuremote"])
        _refreshNeeded=YES;
}
- (void)stopNotifications{
    if(_notify){
        _notify(assertionChanges,DeregisterChanges);
        notify_cancel(_token);
        _notify=NULL;
    }
}
- (void)observeBundle{
    if(!_observing){
        NSNotificationCenter *nc=NSWorkspace.sharedWorkspace.notificationCenter;
        for(NSString *name in @[NSWorkspaceDidLaunchApplicationNotification,NSWorkspaceDidTerminateApplicationNotification,NSWorkspaceDidWakeNotification])
            [nc addObserver:self selector:@selector(workspaceChanged:) name:name object:nil];
        _observing=YES;
    }
    _refreshNeeded=NO;
    NSString *bundle=[self runningBundle];
    if(_bundle==bundle||[_bundle isEqual:bundle])return;
    [self stopNotifications];
    _bundle=bundle;
    if(!_bundle)return;
    NotifyAssertions fn=dlsym(RTLD_DEFAULT,"IOPMAssertionNotify");
    if(fn&&notify_register_check(assertionChanges,&_token)==NOTIFY_STATUS_OK){
        if(fn(assertionChanges,RegisterChanges)==kIOReturnSuccess)_notify=fn;
        else notify_cancel(_token);
    }
}
- (NSNumber *)readBundle:(NSString *)bundle{
    return bundle?readActivity(bundle):@NO;
}
// UU can release and recreate its display assertion when the controller
// changes. Require a fresh negative sample at least five seconds after the
// first one. Neither a failed query nor a timer alone authorizes a takeover.
- (void)acceptSample:(NSNumber *)value atTime:(double)now{
    _needsRetry=!value;
    if(!value||value.boolValue){
        _blocked=YES; _clearAt=0;
    }else if(_blocked){
        if(!_clearAt)_clearAt=now+5.0;
        else if(now>=_clearAt){_blocked=NO;_clearAt=0;}
    }
    _verifyBy=now+(_needsRetry||_clearAt?1.0:2.0);
    _nextCheck=now+(_notify&&!_needsRetry?0.1:1.0);
}
- (void)consumeSampleAtTime:(double)now{
    if(!_pending||self.reading)return;
    _pending=NO;
    NSNumber *value=self.sample;
    // A read queued before the deadline can arrive late under load.
    if(_clearAt&&_issuedAt<_clearAt&&now>=_clearAt&&value&&!value.boolValue){
        _verifyBy=_nextCheck=now;
        return;
    }
    [self acceptSample:value atTime:now];
}
- (BOOL)refreshAtTime:(double)now{
    [self consumeSampleAtTime:now];
    // Discard an older, still in-flight read. It can only set sample/reading.
    _pending=NO;
    [self observeBundle];
    [self acceptSample:[self readBundle:_bundle] atTime:now];
    return _blocked;
}
- (BOOL)activeAtTime:(double)now{
    if(!_observing||_refreshNeeded)return [self refreshAtTime:now];
    if(!_bundle&&!_blocked)return NO;
    [self consumeSampleAtTime:now];
    if(now<_nextCheck||self.reading)return _blocked;
    if(!_bundle)return [self refreshAtTime:now];
    _nextCheck=now+(_notify&&!_needsRetry?0.1:1.0);
    if(_notify){
        int changed=0;
        if(notify_check(_token,&changed)!=NOTIFY_STATUS_OK)[self stopNotifications];
        else if(!changed&&now<_verifyBy)return _blocked;
    }
    // An occasional full read covers missed/coalesced notifications.
    NSString *bundle=_bundle;
    _issuedAt=now;
    _pending=YES;
    self.reading=YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
        self.sample=[self readBundle:bundle];
        self.reading=NO;
    });
    return _blocked;
}
- (void)invalidate{
    if(_observing)[NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    [self stopNotifications];
    _observing=_pending=_blocked=_refreshNeeded=NO;
    _bundle=nil; _clearAt=0;
}
- (void)dealloc{[self invalidate];}
@end
