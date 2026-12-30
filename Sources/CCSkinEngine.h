#import "CCStorage.h"
@class CCRemoteActivity;

@interface CCSkinEngine : NSObject
@property(nonatomic,readonly) BOOL available;
@property(nonatomic,readonly) BOOL running;
@property(nonatomic,readonly) BOOL paused;
@property(nonatomic,readonly) BOOL yielding;
@property(nonatomic) BOOL showInScreenshots;
@property(nonatomic,readonly) NSString *remoteReason;
@property(nonatomic,readonly) NSString *unavailableReason;
- (instancetype)initWithRemoteActivity:(CCRemoteActivity *)remote;
- (NSDictionary *)applyMode:(NSString *)mode pointSize:(NSInteger)pointSize;
- (NSDictionary *)restore;
- (NSDictionary *)applyPaused:(BOOL)paused;
- (int)pollMilliseconds;
- (void)tick;
- (BOOL)selectRole:(NSString *)role;
- (NSDictionary *)status;
@end
