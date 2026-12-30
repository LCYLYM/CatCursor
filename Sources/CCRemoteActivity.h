#import <Foundation/Foundation.h>

// Observes existing display assertions only. Never creates a power assertion.
@interface CCRemoteActivity : NSObject
// Use one monitor across both engines. All methods run on the worker thread.
// Refresh synchronously at a handoff. The drawing path uses cached samples.
- (BOOL)refreshAtTime:(double)now;
- (BOOL)activeAtTime:(double)now;
- (void)invalidate;
@end
