#import <Foundation/Foundation.h>

// Observes existing display assertions only. Never creates a power assertion.
@interface CCRemoteActivity : NSObject
- (instancetype)initWithBundlePath:(NSString *)bundlePath;
- (BOOL)activeAtTime:(double)now;
- (void)invalidate;
@end
