#import "CCStorage.h"
#import <CommonCrypto/CommonDigest.h>
#import <ImageIO/ImageIO.h>
#import <Security/Security.h>
#import <Security/AuthSession.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <time.h>
#include <stdio.h>
#include <sys/time.h>

NSError *CCError(NSInteger code,NSString *message) {
    return [NSError errorWithDomain:@"org.local.CatCursorSafe" code:code userInfo:@{NSLocalizedDescriptionKey:message?:@"未知错误"}];
}
NSString *CCRestoreNotification(void){return @"org.local.CatCursorSafe.restoreAndQuit";}
NSString *CCSupportPath(void) {
    return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/CatCursorSafe"];
}
static NSString *Path(NSString *leaf){return [CCSupportPath() stringByAppendingPathComponent:leaf];}
static BOOL fail(NSError **e,NSInteger code,NSString *s){if(e)*e=CCError(code,s);return NO;}
BOOL CCEnsureSupport(NSError **error) {
    NSString *p=CCSupportPath();struct stat st;
    if(lstat(p.fileSystemRepresentation,&st)!=0){
        if(errno!=ENOENT)return fail(error,errno,@"无法检查本程序的数据目录。");
        if(![[NSFileManager defaultManager] createDirectoryAtPath:p withIntermediateDirectories:YES
                attributes:@{NSFilePosixPermissions:@0700} error:error])return NO;
        if(lstat(p.fileSystemRepresentation,&st)!=0)return fail(error,errno,@"无法读取数据目录。");
    }
    if(!S_ISDIR(st.st_mode)||S_ISLNK(st.st_mode)||st.st_uid!=getuid())
        return fail(error,1,@"数据目录不是当前用户拥有的普通目录，已拒绝写入。");
    if(chmod(p.fileSystemRepresentation,0700)!=0)return fail(error,errno,@"无法保护本程序的数据目录。");
    return YES;
}
static BOOL safeFD(int fd,NSError **error){
    struct stat st;if(fd<0)return fail(error,errno,@"无法打开本程序的数据文件。");
    if(fstat(fd,&st)!=0||!S_ISREG(st.st_mode)||st.st_uid!=getuid())
        return fail(error,1,@"拒绝访问不属于当前用户的非普通数据文件。");
    return YES;
}
int CCAcquireLock(NSError **error){
    if(!CCEnsureSupport(error))return -1;
    int fd=open(Path(@"engine.lock").fileSystemRepresentation,O_CREAT|O_RDWR|O_CLOEXEC|O_NOFOLLOW,0600);
    if(!safeFD(fd,error)){if(fd>=0)close(fd);return -1;}
    if(flock(fd,LOCK_EX|LOCK_NB)!=0){close(fd);fail(error,73,@"另一个指针工作进程或恢复进程仍在运行。");return -1;}
    return fd;
}
static NSData *readOwn(NSString *path,NSError **error){
    int fd=open(path.fileSystemRepresentation,O_RDONLY|O_CLOEXEC|O_NOFOLLOW);
    if(fd<0&&errno==ENOENT)return nil;
    if(!safeFD(fd,error)){if(fd>=0)close(fd);return nil;}
    struct stat st;if(fstat(fd,&st)!=0||st.st_size<1||st.st_size>64*1024*1024){close(fd);fail(error,2,@"恢复文件大小异常，已保留文件并停止。");return nil;}
    NSMutableData *data=[NSMutableData dataWithLength:(NSUInteger)st.st_size];size_t done=0;
    while(done<data.length){ssize_t n=read(fd,(char*)data.mutableBytes+done,data.length-done);
        if(n<0&&errno==EINTR)continue;
        if(n<=0){close(fd);fail(error,3,@"恢复文件读取不完整。");return nil;}done+=(size_t)n;}
    close(fd);return data;
}
NSDictionary *CCReadJournal(NSError **error){
    NSData *data=readOwn(Path(@"active-session.plist"),error);if(!data)return nil;
    id obj=[NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:error];
    if(![obj isKindOfClass:NSDictionary.class]||![obj[@"schema"] isKindOfClass:NSNumber.class]||
       ([obj[@"schema"] integerValue]!=1&&[obj[@"schema"] integerValue]!=2)||
       ![obj[@"originals"] isKindOfClass:NSArray.class]||[obj[@"originals"] count]<1||[obj[@"originals"] count]>128||
       ![obj[@"session"] isKindOfClass:NSString.class]){
        fail(error,4,@"恢复文件结构异常，已保留原文件。请不要删除数据目录。");return nil;}
    return obj;
}
static BOOL writeAtomic(NSData *data,NSString *destination,NSError **error){
    if(!CCEnsureSupport(error))return NO;
    NSString *tmp=Path([@".write-" stringByAppendingString:NSUUID.UUID.UUIDString]);
    int fd=open(tmp.fileSystemRepresentation,O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC|O_NOFOLLOW,0600);
    if(fd<0)return fail(error,errno,@"无法创建恢复快照临时文件。");
    size_t done=0;BOOL ok=YES;int saved=0;
    while(done<data.length){ssize_t n=write(fd,(const char*)data.bytes+done,data.length-done);
        if(n<0&&errno==EINTR)continue;
        if(n<=0){ok=NO;saved=errno;break;}done+=(size_t)n;}
    if(ok&&fsync(fd)!=0){ok=NO;saved=errno;}close(fd);
    if(ok&&rename(tmp.fileSystemRepresentation,destination.fileSystemRepresentation)!=0){ok=NO;saved=errno;}
    if(ok){int dir=open(CCSupportPath().fileSystemRepresentation,O_RDONLY|O_CLOEXEC);if(dir<0){ok=NO;saved=errno;}
        else{if(fsync(dir)!=0){ok=NO;saved=errno;}close(dir);}}
    if(!ok){unlink(tmp.fileSystemRepresentation);return fail(error,saved,@"恢复快照未能可靠保存；本次不会启用新指针。");}
    return YES;
}
BOOL CCWriteJournal(NSDictionary *journal,NSError **error){
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:journal format:NSPropertyListBinaryFormat_v1_0 options:0 error:error];
    if(!data)return NO;
    return writeAtomic(data,Path(@"active-session.plist"),error);
}
BOOL CCClearJournal(NSError **error){
    // Keep a last-known backup for inspection, but never automatically replay this archived file.
    NSString *src=Path(@"active-session.plist");
    if(rename(src.fileSystemRepresentation,Path(@"last-restored.plist").fileSystemRepresentation)!=0&&errno!=ENOENT)
        return fail(error,errno,@"指针已尝试恢复，但无法归档恢复快照。");
    int dir=open(CCSupportPath().fileSystemRepresentation,O_RDONLY|O_CLOEXEC);
    if(dir>=0){int r=fsync(dir);close(dir);if(r!=0)return fail(error,errno,@"恢复快照归档同步失败。");}
    return YES;
}
BOOL CCArchiveStaleJournal(NSError **error){
    if(rename(Path(@"active-session.plist").fileSystemRepresentation,Path(@"previous-login-session.plist").fileSystemRepresentation)!=0&&errno!=ENOENT)
        return fail(error,errno,@"无法归档上一个登录会话的备份。");
    return YES;
}
NSString *CCSessionIdentity(NSError **error){
    struct timeval boot={0};size_t size=sizeof(boot);
    SecuritySessionId sid=0;SessionAttributeBits attrs=0;
    OSStatus status=SessionGetInfo(callerSecuritySession,&sid,&attrs);
    if(sysctlbyname("kern.boottime",&boot,&size,NULL,0)!=0||status!=errSecSuccess){
        fail(error,5,@"无法确认当前开机与登录会话，安全起见不修改指针。");return nil;}
    return [NSString stringWithFormat:@"%ld.%d/uid=%u/session=%u",(long)boot.tv_sec,(int)boot.tv_usec,(unsigned)getuid(),(unsigned)sid];
}
BOOL CCIsConsoleSession(void){
    CFDictionaryRef raw=CGSessionCopyCurrentDictionary();if(!raw)return NO;
    NSDictionary *info=CFBridgingRelease(raw);
    return [info[(__bridge NSString*)kCGSessionOnConsoleKey] boolValue]&&
           [info[(__bridge NSString*)kCGSessionUserIDKey] unsignedIntValue]==getuid();
}
double CCNow(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return (double)t.tv_sec+(double)t.tv_nsec/1e9;}
void CCLog(NSString *message){
    if(!CCEnsureSupport(NULL))return;
    NSString *p=Path(@"events.jsonl");struct stat st;
    if(lstat(p.fileSystemRepresentation,&st)==0&&S_ISREG(st.st_mode)&&st.st_uid==getuid()&&st.st_size>2*1024*1024)
        rename(p.fileSystemRepresentation,Path(@"events.previous.jsonl").fileSystemRepresentation);
    NSData *d=[NSJSONSerialization dataWithJSONObject:@{@"time":@([NSDate date].timeIntervalSince1970),@"pid":@(getpid()),@"event":message?:@""} options:0 error:NULL];
    NSMutableData *line=[d mutableCopy];[line appendBytes:"\n" length:1];
    int fd=open(p.fileSystemRepresentation,O_APPEND|O_WRONLY|O_CREAT|O_CLOEXEC|O_NOFOLLOW,0600);
    if(fd>=0){if(safeFD(fd,NULL)){ssize_t ignored=write(fd,line.bytes,line.length);(void)ignored;}close(fd);}
}
NSString *CCSHA256(NSData *data){
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];CC_SHA256(data.bytes,(CC_LONG)data.length,digest);
    NSMutableString*s=[NSMutableString stringWithCapacity:64];for(unsigned i=0;i<sizeof(digest);i++)[s appendFormat:@"%02x",digest[i]];return s;
}
static NSString *themeRoot(void){return [NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"Theme"];}
NSDictionary *CCLoadManifest(NSError **error){
    NSData*d=[NSData dataWithContentsOfFile:[themeRoot() stringByAppendingPathComponent:@"manifest.json"] options:0 error:error];if(!d)return nil;
    id obj=[NSJSONSerialization JSONObjectWithData:d options:0 error:error];
    if(![obj isKindOfClass:NSDictionary.class]||![obj[@"schemaVersion"] isKindOfClass:NSNumber.class]||[obj[@"schemaVersion"] integerValue]!=1||
       ![obj[@"roles"] isKindOfClass:NSArray.class]||[obj[@"roles"] count]!=17){
        fail(error,6,@"随程序附带的素材清单损坏或缺失。");return nil;}
    return obj;
}
NSData *CCAssetData(NSDictionary *info,NSError **error){
    if(![info isKindOfClass:NSDictionary.class]){fail(error,7,@"素材清单记录非法。");return nil;}
    NSString*relative=info[@"file"];NSString*sha=info[@"sha256"];
    if(![relative isKindOfClass:NSString.class]||[relative hasPrefix:@"/"]||
       [relative.pathComponents containsObject:@".."]||![sha isKindOfClass:NSString.class]||sha.length!=64){
        fail(error,7,@"素材路径或校验值非法。");return nil;}
    NSString *root=[themeRoot() stringByResolvingSymlinksInPath];
    NSString *p=[[root stringByAppendingPathComponent:relative] stringByResolvingSymlinksInPath];
    if(![p hasPrefix:[root stringByAppendingString:@"/"]]){fail(error,7,@"素材路径越界。");return nil;}
    NSData*d=[NSData dataWithContentsOfFile:p options:0 error:error];if(!d)return nil;
    if(d.length>16*1024*1024||![CCSHA256(d) isEqualToString:sha]){fail(error,8,[NSString stringWithFormat:@"素材校验失败：%@",relative]);return nil;}
    return d;
}
NSDictionary *CCValidateAssets(void){
    NSMutableArray *errors=[NSMutableArray array];NSError *e=nil;NSDictionary*m=CCLoadManifest(&e);
    if(!m)return @{@"ok":@NO,@"errors":@[e.localizedDescription?:@"manifest missing"]};
    NSUInteger count=0,totalFrames=0;
    for(NSDictionary *role in m[@"roles"]){
        totalFrames+=[role[@"originalFrames"] unsignedIntegerValue];
        for(NSString*mode in @[@"compatible",@"full",@"smooth",@"static"]){
            NSDictionary*v=role[@"variants"][mode];NSUInteger frames=[v[@"frames"] unsignedIntegerValue];
            if(frames<1||frames>1024||([mode isEqual:@"compatible"]&&frames>24)) [errors addObject:@"动画帧数非法"];
            for(NSString *size in @[@"24",@"32",@"48",@"64",@"96"]){
                @autoreleasepool {
                    NSDictionary *a=v[@"sheets"][size];NSData*d=CCAssetData(a,&e);
                    if(!d){[errors addObject:e.localizedDescription?:@"asset missing"];continue;}
                    CGImageSourceRef src=CGImageSourceCreateWithData((__bridge CFDataRef)d,NULL);
                    CGImageRef im=src?CGImageSourceCreateImageAtIndex(src,0,NULL):NULL;
                    size_t expectedWidth=(size_t)size.integerValue;
                    size_t expectedHeight=expectedWidth*(size_t)frames;
                    if(!im||CGImageGetWidth(im)!=expectedWidth||CGImageGetHeight(im)!=expectedHeight)
                        [errors addObject:[NSString stringWithFormat:@"图像解码或尺寸错误：%@",a[@"file"]?:@"?"]];
                    if(im)CGImageRelease(im);if(src)CFRelease(src);count++;
                }
            }
        }
        if(!CCAssetData(role[@"originalSheet"],&e))[errors addObject:e.localizedDescription?:@"original sheet missing"];
    }
    return @{@"ok":@(errors.count==0),@"checkedSheets":@(count),@"originalFrames":@(totalFrames),@"roles":@([m[@"roles"] count]),@"errors":errors};
}

// Materialize PNG pixels once; cropped animation frames must not decode the entire sheet again.
CGImageRef CCCreateDecodedImage(CGImageRef source) {
    if(!source)return NULL;
    size_t width=CGImageGetWidth(source),height=CGImageGetHeight(source);
    CGColorSpaceRef colors=CGColorSpaceCreateDeviceRGB();
    CGContextRef context=CGBitmapContextCreate(NULL,width,height,8,width*4,colors,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(colors);if(!context)return NULL;
    CGContextDrawImage(context,CGRectMake(0,0,width,height),source);
    CGImageRef result=CGBitmapContextCreateImage(context);CGContextRelease(context);return result;
}
BOOL CCValidPointSize(NSInteger pointSize) {
    return pointSize==24||pointSize==32||pointSize==40||pointSize==48||pointSize==64;
}
CGImageRef CCResampleStripImage(CGImageRef source,NSUInteger frames,size_t targetSide) {
    if(!source||frames<1||targetSide<1||targetSide>256)return NULL;
    size_t sw=CGImageGetWidth(source),sh=CGImageGetHeight(source);
    if(!sw||sh<frames||(sh%frames)!=0)return NULL;
    size_t frameH=sh/frames;
    CGColorSpaceRef cs=CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx=CGBitmapContextCreate(NULL,targetSide,targetSide*frames,8,targetSide*4,cs,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if(!ctx)return NULL;
    CGContextSetInterpolationQuality(ctx,kCGInterpolationHigh);
    for(NSUInteger i=0;i<frames;i++){
        CGImageRef crop=CGImageCreateWithImageInRect(source,CGRectMake(0,(CGFloat)(i*frameH),(CGFloat)sw,(CGFloat)frameH));
        if(!crop){CGContextRelease(ctx);return NULL;}
        // CGBitmapContext origin is bottom-left; frame 0 sits at the top of the strip.
        CGFloat destY=(CGFloat)((frames-1-i)*targetSide);
        CGContextDrawImage(ctx,CGRectMake(0,destY,(CGFloat)targetSide,(CGFloat)targetSide),crop);
        CGImageRelease(crop);
    }
    CGImageRef out=CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return out;
}
static CGImageRef decodeAssetSheet(NSDictionary *info,NSError **error) {
    NSData *d=CCAssetData(info,error);
    if(!d)return NULL;
    CGImageSourceRef src=CGImageSourceCreateWithData((__bridge CFDataRef)d,NULL);
    CGImageRef raw=src?CGImageSourceCreateImageAtIndex(src,0,(__bridge CFDictionaryRef)@{(__bridge NSString*)kCGImageSourceShouldCacheImmediately:@YES}):NULL;
    if(src)CFRelease(src);
    if(!raw){fail(error,8,@"素材图像解码失败。");return NULL;}
    CGImageRef decoded=CCCreateDecodedImage(raw);
    CGImageRelease(raw);
    if(!decoded)fail(error,8,@"素材像素解码失败。");
    return decoded;
}
CGImageRef CCLoadVariantStrip(NSDictionary *role,NSString *mode,size_t targetPixels,NSError **error) {
    NSDictionary *variant=role[@"variants"][mode];
    if(![variant isKindOfClass:NSDictionary.class]){fail(error,7,@"动画模式缺失。");return NULL;}
    NSString *key=[NSString stringWithFormat:@"%zu",targetPixels];
    if(variant[@"sheets"][key])return decodeAssetSheet(variant[@"sheets"][key],error);
    NSUInteger frames=[variant[@"frames"] unsignedIntegerValue];
    if(frames<1){fail(error,7,@"动画帧数非法。");return NULL;}
    if(targetPixels<=96&&variant[@"sheets"][@"96"]){
        CGImageRef base=decodeAssetSheet(variant[@"sheets"][@"96"],error);
        if(!base)return NULL;
        CGImageRef resampled=CCResampleStripImage(base,frames,targetPixels);
        CGImageRelease(base);
        if(!resampled)fail(error,8,@"素材重采样失败。");
        return resampled;
    }
    // For high-DPI sizes (>96 px, e.g. 64pt@2x = 128px), sample directly from lossless originalSheet.
    CGImageRef orig=decodeAssetSheet(role[@"originalSheet"],error);
    if(!orig)return NULL;
    NSArray *indices=variant[@"sourceFrameIndices"];
    NSUInteger origFrames=[role[@"originalFrames"] unsignedIntegerValue];
    size_t sw=CGImageGetWidth(orig),sh=CGImageGetHeight(orig);
    if(![indices isKindOfClass:NSArray.class]||indices.count!=frames||origFrames<1||sh!=sw*origFrames){
        CGImageRelease(orig);fail(error,8,@"原始素材索引异常。");return NULL;
    }
    CGColorSpaceRef cs=CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx=CGBitmapContextCreate(NULL,targetPixels,targetPixels*frames,8,targetPixels*4,cs,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if(!ctx){CGImageRelease(orig);fail(error,8,@"高清素材画布创建失败。");return NULL;}
    CGContextSetInterpolationQuality(ctx,kCGInterpolationHigh);
    for(NSUInteger i=0;i<frames;i++){
        NSUInteger srcIdx=[indices[i] unsignedIntegerValue];
        if(srcIdx>=origFrames){CGContextRelease(ctx);CGImageRelease(orig);fail(error,8,@"素材帧索引越界。");return NULL;}
        CGImageRef crop=CGImageCreateWithImageInRect(orig,CGRectMake(0,(CGFloat)(srcIdx*sw),(CGFloat)sw,(CGFloat)sw));
        if(!crop){CGContextRelease(ctx);CGImageRelease(orig);fail(error,8,@"素材帧裁剪失败。");return NULL;}
        CGFloat destY=(CGFloat)((frames-1-i)*targetPixels);
        CGContextDrawImage(ctx,CGRectMake(0,destY,(CGFloat)targetPixels,(CGFloat)targetPixels),crop);
        CGImageRelease(crop);
    }
    CGImageRelease(orig);
    CGImageRef out=CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    if(!out)fail(error,8,@"高清素材输出失败。");
    return out;
}
NSData *CCEncodePNG(CGImageRef image) {
    if(!image)return nil;
    NSMutableData *d=[NSMutableData data];
    CGImageDestinationRef dest=CGImageDestinationCreateWithData((__bridge CFMutableDataRef)d,CFSTR("public.png"),1,NULL);
    if(!dest)return nil;
    CGImageDestinationAddImage(dest,image,NULL);
    BOOL ok=CGImageDestinationFinalize(dest);
    CFRelease(dest);
    return ok?d:nil;
}
