#import "CCStorage.h"
@interface CCSkinEngine : NSObject
@property(nonatomic,readonly) BOOL available;
@property(nonatomic,readonly) BOOL running;
@property(nonatomic,readonly) NSString *unavailableReason;
- (NSDictionary *)applyMode:(NSString *)mode pointSize:(NSInteger)pointSize;
- (NSDictionary *)restore;
- (void)tick;
- (BOOL)selectRole:(NSString *)role;
- (NSDictionary *)status;
@end
