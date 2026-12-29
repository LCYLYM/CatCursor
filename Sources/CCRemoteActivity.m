#import "CCRemoteActivity.h"
#import <IOKit/pwr_mgt/IOPMLib.h>
#include <dlfcn.h>
#include <libproc.h>
#include <notify.h>

// IOPMLibPrivate.h. Registration is optional. With no notification support,
// check on the existing skin heartbeat only while UU is running.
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
@property(atomic,strong) NSNumber *latest;
@property(atomic) BOOL reading,needsRetry;
@end

@implementation CCRemoteActivity {
    NSString *_bundle;
    NotifyAssertions _notify;
    int _token;
    BOOL _initialRead;
    double _nextCheck;
}
- (instancetype)initWithBundlePath:(NSString *)bundlePath{
    if((self=[super init])){
        _bundle=bundlePath.stringByResolvingSymlinksInPath;
        _initialRead=YES;
        NotifyAssertions fn=dlsym(RTLD_DEFAULT,"IOPMAssertionNotify");
        if(fn&&notify_register_check(assertionChanges,&_token)==NOTIFY_STATUS_OK){
            if(fn(assertionChanges,RegisterChanges)==kIOReturnSuccess)_notify=fn;
            else notify_cancel(_token);
        }
    }
    return self;
}
- (BOOL)activeAtTime:(double)now{
    if(now<_nextCheck||self.reading)return self.latest.boolValue;
    _nextCheck=now+(_notify&&!self.needsRetry?0.1:1.0);
    if(_notify){
        int changed=0;
        if(notify_check(_token,&changed)!=NOTIFY_STATUS_OK)[self invalidate];
        else if(!changed&&!_initialRead&&!self.needsRetry)return self.latest.boolValue;
    }
    // Check once before hiding. Further powerd queries must not stall tracking.
    if(_initialRead){
        _initialRead=NO;
        self.latest=readActivity(_bundle);
        self.needsRetry=!self.latest;
    }else{
        self.reading=YES;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{
            NSNumber *value=readActivity(self->_bundle);
            if(value)self.latest=value;
            self.needsRetry=!value;
            self.reading=NO;
        });
    }
    return self.latest.boolValue;
}
- (void)invalidate{
    if(_notify){
        _notify(assertionChanges,DeregisterChanges);
        notify_cancel(_token);
        _notify=NULL;
    }
}
- (void)dealloc{[self invalidate];}
@end
