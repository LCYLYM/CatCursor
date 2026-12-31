// Link the production worker and lease checks without either cursor backend
// or CCStorage. No WindowServer cursor calls, real locks or user preferences.
#import "CCWorker.h"
#import "CCRemoteActivity.h"
#import "CCNativeEngine.h"
#import "CCSkinEngine.h"
#include <fcntl.h>
#include <unistd.h>

double CCNow(void){return NSProcessInfo.processInfo.systemUptime;}
void CCLog(NSString *text){(void)text;}
int CCAcquireLock(NSError **error){(void)error;return open("/dev/null",O_RDONLY|O_CLOEXEC);}
NSDictionary *CCValidateAssets(void){return @{@"ok":@YES};}
NSDictionary *CCReadJournal(NSError **error){(void)error;return nil;}

#ifndef OBSERVE_LIVE_UU
@implementation CCRemoteActivity
- (BOOL)activeAtTime:(double)now{(void)now;return access(getenv("CC_FIXTURE_UU"),F_OK)==0;}
- (BOOL)refreshAtTime:(double)now{return [self activeAtTime:now];}
- (void)invalidate{}
@end
#endif

@implementation CCNativeEngine {
    NSUInteger _applies,_restores,_reapplies;
    NSString *_mode;
    NSInteger _size;
}
- (BOOL)available{return YES;}
- (BOOL)hasInconsistentSlots{return NO;}
- (NSString *)unavailableReason{return @"";}
- (NSDictionary *)applyMode:(NSString *)mode pointSize:(NSInteger)size monitor:(CCRemoteActivity *)monitor{
    return [self applyMode:mode pointSize:size forcedRole:nil monitor:monitor];
}
- (NSDictionary *)applyMode:(NSString *)mode pointSize:(NSInteger)size forcedRole:(NSString *)forcedRole monitor:(CCRemoteActivity *)monitor{
    (void)forcedRole;
    if([monitor refreshAtTime:CCNow()])abort();
    _running=YES;_mode=mode;_size=size;_applies++;
    return @{@"ok":@YES,@"backend":@"native"};
}
- (BOOL)updateSlotsForForcedRole:(NSString *)forcedRole{(void)forcedRole;return _running;}
- (NSArray<NSString *> *)installedSlotNames{return @[];}
- (NSDictionary *)restore{
    if(_running){
        _restores++;
        _running=NO;
        if(getenv("CC_FIXTURE_RESTORE_FAIL"))return @{@"ok":@NO,@"message":@"fixture"};
    }
    return @{@"ok":@YES};
}
- (NSDictionary *)reapplyIfNeeded{_reapplies++;return @{@"ok":@YES,@"reapplied":@YES};}
- (NSDictionary *)status{
    return @{@"running":@(_running),@"mode":_mode?:@"",@"size":@(_size),
             @"applies":@(_applies),@"restores":@(_restores),@"reapplies":@(_reapplies)};
}
- (NSDictionary *)diagnostics{abort();}
@end

// Full-Frame activation must be blocked before reaching the renderer,
// except in dedicated skin failure fault scenarios gated by CC_FIXTURE_SKIN_*.
@implementation CCSkinEngine {
    BOOL _skinRunning,_skinPaused,_skinQueued,_skinActDeferred;
    NSString *_skinRemoteReason,*_skinLastError,*_skinAppliedRole,*_skinQueuedRole;
    NSDictionary *_skinDeferredResult;
    CCRemoteActivity *_skinRemote;
}
- (BOOL)available{return YES;}
- (BOOL)running{return _skinRunning;}
- (BOOL)paused{return _skinPaused;}
- (BOOL)selectionQueued{return _skinQueued;}
- (BOOL)activationDeferred{return _skinActDeferred;}
- (NSString *)remoteReason{return _skinRemoteReason;}
- (instancetype)initWithRemoteActivity:(CCRemoteActivity *)remote{
    self=[super init];
    if(self){_skinRemote=remote;_skinAppliedRole=@"auto";}
    return self;
}
- (NSDictionary *)restore{
    BOOL wasRun=_skinRunning;
    _skinRunning=NO;_skinPaused=NO;_skinQueued=NO;_skinActDeferred=NO;_skinRemoteReason=nil;_skinDeferredResult=nil;
    if(wasRun&&getenv("CC_FIXTURE_SKIN_RESTORE_ON_CMD_FAIL")){
        return @{@"ok":@NO,@"message":@"fixture skin restore/stop release failed"};
    }
    return @{@"ok":@YES};
}
- (NSDictionary *)consumeDeferredSelectionResult{
    NSDictionary *r=_skinDeferredResult; _skinDeferredResult=nil; return r;
}
- (NSDictionary *)status{
    return @{@"running":@(_skinRunning),@"paused":@(_skinPaused),
             @"selectionQueued":@(_skinQueued),@"activationDeferred":@(_skinActDeferred),
             @"appliedSelection":_skinAppliedRole?:@"auto",
             @"remoteReason":_skinRemoteReason?:@"",@"lastError":_skinLastError?:@""};
}
- (int)pollMilliseconds{return (_skinQueued||_skinActDeferred)?20:250;}
- (void)tick{
    if(!getenv("CC_FIXTURE_SKIN_ENABLE"))abort();
    if(_skinRunning&&(_skinQueued||_skinActDeferred)&&getenv("CC_FIXTURE_SKIN_DEFER_DONE")){
        NSString *donePath=[NSString stringWithUTF8String:getenv("CC_FIXTURE_SKIN_DEFER_DONE")];
        if(access(donePath.fileSystemRepresentation,F_OK)==0){
            _skinQueued=NO; _skinActDeferred=NO;
            if(getenv("CC_FIXTURE_SKIN_DEFER_FAIL")){
                _skinDeferredResult=@{@"ok":@NO,@"role":_skinQueuedRole?:@"auto",@"appliedRole":_skinAppliedRole?:@"auto",@"message":@"deferred apply failed"};
            }else{
                _skinAppliedRole=_skinQueuedRole?:@"auto";
                _skinDeferredResult=@{@"ok":@YES,@"role":_skinAppliedRole,@"appliedRole":_skinAppliedRole};
            }
            _skinQueuedRole=nil;
        }
    }
    if(_skinRunning&&[_skinRemote activeAtTime:CCNow()]){
        _skinRemoteReason=@"uu-remote";
        if(getenv("CC_FIXTURE_SKIN_RESTORE_FAIL")){
            _skinLastError=@"fixture skin UU restore failed";
            _skinRunning=NO;
        }
    }
}
- (NSDictionary *)applyMode:(NSString *)mode pointSize:(NSInteger)size{
    return [self applyMode:mode pointSize:size forcedRole:nil];
}
- (NSDictionary *)applyMode:(NSString *)mode pointSize:(NSInteger)size forcedRole:(NSString *)forcedRole{
    (void)mode;(void)size;
    if(!getenv("CC_FIXTURE_SKIN_ENABLE"))abort();
    if([_skinRemote refreshAtTime:CCNow()])return @{@"ok":@NO,@"code":@"uu-remote"};
    _skinRunning=YES;_skinPaused=NO;_skinRemoteReason=nil;_skinLastError=nil;_skinDeferredResult=nil;
    if(getenv("CC_FIXTURE_SKIN_DEFER_START")){
        _skinActDeferred=YES; _skinQueued=YES;
        _skinQueuedRole=forcedRole.length?forcedRole:@"auto";
        _skinAppliedRole=@"auto";
        return @{@"ok":@YES,@"backend":@"screen-skin",@"queued":@YES,@"applied":@NO,
                 @"role":_skinQueuedRole,@"appliedRole":@"auto",@"appliedSlots":@0};
    }
    _skinActDeferred=NO; _skinQueued=NO;
    _skinAppliedRole=forcedRole.length?forcedRole:@"auto";
    return @{@"ok":@YES,@"backend":@"screen-skin",@"queued":@NO,@"applied":@YES,
             @"role":_skinAppliedRole,@"appliedRole":_skinAppliedRole,@"appliedSlots":@29};
}
- (NSDictionary *)applyPaused:(BOOL)paused{
    if(!getenv("CC_FIXTURE_SKIN_ENABLE"))abort();
    if(paused&&getenv("CC_FIXTURE_SKIN_PAUSE_FAIL")){
        _skinLastError=@"fixture skin pause restore failed";
        _skinRunning=NO;_skinPaused=NO;
        return @{@"ok":@NO,@"paused":@NO,@"message":_skinLastError};
    }
    _skinPaused=paused;
    return @{@"ok":@YES,@"paused":@(paused)};
}
- (BOOL)selectRole:(NSString *)role{
    if(!getenv("CC_FIXTURE_SKIN_ENABLE"))abort();
    if(getenv("CC_FIXTURE_SKIN_SELECT_FAIL"))return NO;
    if(!role.length)return NO;
    if(getenv("CC_FIXTURE_SKIN_DEFER_DONE")){
        _skinQueued=YES; _skinQueuedRole=role;
        return YES;
    }
    _skinAppliedRole=role;
    return YES;
}
@end

int main(int argc,const char **argv){@autoreleasepool{
    if(argc==3&&!strcmp(argv[1],"--guardian"))return CCRunGuardian(atoi(argv[2]));
    if(argc==2&&!strcmp(argv[1],"--worker"))return CCRunWorker();
    return 64;
}}
