#import "CCStorage.h"
@class CCRemoteActivity;

@interface CCNativeEngine : NSObject
@property(nonatomic,readonly) BOOL available;
@property(nonatomic,readonly) BOOL running;
@property(nonatomic,readonly,copy) NSString *unavailableReason;
- (NSDictionary *)applyMode:(NSString *)mode pointSize:(NSInteger)pointSize monitor:(CCRemoteActivity *)monitor;
- (NSDictionary *)reapplyIfNeeded;
- (NSDictionary *)restore;
- (NSDictionary *)status;
- (NSDictionary *)diagnostics;
@end
