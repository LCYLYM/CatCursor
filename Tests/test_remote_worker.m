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
- (NSString *)unavailableReason{return @"";}
- (NSDictionary *)applyMode:(NSString *)mode pointSize:(NSInteger)size monitor:(CCRemoteActivity *)monitor{
    if([monitor refreshAtTime:CCNow()])abort();
    _running=YES;_mode=mode;_size=size;_applies++;
    return @{@"ok":@YES,@"backend":@"native"};
}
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

// Full-Frame activation must be blocked before reaching the renderer.
@implementation CCSkinEngine
- (instancetype)initWithRemoteActivity:(CCRemoteActivity *)remote{(void)remote;return [super init];}
- (NSDictionary *)restore{return @{@"ok":@YES};}
- (NSDictionary *)status{return @{@"running":@NO};}
- (int)pollMilliseconds{return 250;}
- (void)tick{abort();}
- (NSDictionary *)applyMode:(NSString *)mode pointSize:(NSInteger)size{(void)mode;(void)size;abort();}
- (NSDictionary *)applyPaused:(BOOL)paused{(void)paused;abort();}
- (BOOL)selectRole:(NSString *)role{(void)role;abort();}
@end

int main(int argc,const char **argv){@autoreleasepool{
    if(argc==3&&!strcmp(argv[1],"--guardian"))return CCRunGuardian(atoi(argv[2]));
    if(argc==2&&!strcmp(argv[1],"--worker"))return CCRunWorker();
    return 64;
}}
