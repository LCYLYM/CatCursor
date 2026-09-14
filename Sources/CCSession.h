#import <Cocoa/Cocoa.h>
FOUNDATION_EXPORT NSDictionary *CCSessionSettings(void);
FOUNDATION_EXPORT BOOL CCSaveSessionSettings(NSDictionary *settings, NSError **error);
FOUNDATION_EXPORT BOOL CCSetLoginAgent(BOOL enabled, NSError **error);
FOUNDATION_EXPORT int CCRunSupervisor(void);
FOUNDATION_EXPORT int CCLockGUI(void);
