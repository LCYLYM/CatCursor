#import <Cocoa/Cocoa.h>
#import <CoreGraphics/CoreGraphics.h>
FOUNDATION_EXPORT NSError *CCError(NSInteger code,NSString *message);
FOUNDATION_EXPORT NSString *CCSupportPath(void);
FOUNDATION_EXPORT BOOL CCEnsureSupport(NSError **error);
FOUNDATION_EXPORT int CCAcquireLock(NSError **error);
FOUNDATION_EXPORT NSDictionary *CCReadJournal(NSError **error);
FOUNDATION_EXPORT BOOL CCWriteJournal(NSDictionary *journal,NSError **error);
FOUNDATION_EXPORT BOOL CCClearJournal(NSError **error);
FOUNDATION_EXPORT BOOL CCArchiveStaleJournal(NSError **error);
FOUNDATION_EXPORT NSString *CCSessionIdentity(NSError **error);
FOUNDATION_EXPORT BOOL CCIsConsoleSession(void);
FOUNDATION_EXPORT void CCLog(NSString *message);
FOUNDATION_EXPORT double CCNow(void);
FOUNDATION_EXPORT NSString *CCSHA256(NSData *data);
FOUNDATION_EXPORT NSDictionary *CCLoadManifest(NSError **error);
FOUNDATION_EXPORT NSData *CCAssetData(NSDictionary *info,NSError **error);
FOUNDATION_EXPORT NSDictionary *CCValidateAssets(void);
FOUNDATION_EXPORT NSString *CCRestoreNotification(void);

FOUNDATION_EXPORT CGImageRef CCCreateDecodedImage(CGImageRef source) CF_RETURNS_RETAINED;
FOUNDATION_EXPORT BOOL CCValidPointSize(NSInteger pointSize);
FOUNDATION_EXPORT CGImageRef CCResampleStripImage(CGImageRef source,NSUInteger frames,size_t targetSide) CF_RETURNS_RETAINED;
FOUNDATION_EXPORT CGImageRef CCLoadVariantStrip(NSDictionary *role,NSString *mode,size_t targetPixels,NSError **error) CF_RETURNS_RETAINED;
FOUNDATION_EXPORT NSData *CCEncodePNG(CGImageRef image);
