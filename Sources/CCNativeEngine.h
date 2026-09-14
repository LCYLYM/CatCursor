#import "CCStorage.h"
@interface CCNativeEngine : NSObject
@property(nonatomic,readonly) BOOL available;
@property(nonatomic,readonly,copy) NSString *unavailableReason;
- (NSDictionary *)applyMode:(NSString *)mode pointSize:(NSInteger)pointSize;
- (NSDictionary *)restore;
- (NSDictionary *)diagnostics;
@end
