#import "CCStorage.h"
@class CCRemoteActivity;

@interface CCNativeEngine : NSObject
@property(nonatomic,readonly) BOOL available;
@property(nonatomic,readonly) BOOL running;
@property(nonatomic,readonly) BOOL hasInconsistentSlots;
@property(nonatomic,readonly,copy) NSString *unavailableReason;
- (NSDictionary *)applyMode:(NSString *)mode pointSize:(NSInteger)pointSize monitor:(CCRemoteActivity *)monitor;
- (NSDictionary *)applyMode:(NSString *)mode pointSize:(NSInteger)pointSize forcedRole:(NSString *)forcedRole monitor:(CCRemoteActivity *)monitor;
- (BOOL)updateSlotsForForcedRole:(NSString *)forcedRole;
- (NSArray<NSString *> *)installedSlotNames;
- (NSDictionary *)reapplyIfNeeded;
- (NSDictionary *)restore;
- (NSDictionary *)status;
- (NSDictionary *)diagnostics;
@end
