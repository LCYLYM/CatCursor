#import "CCNativeEngine.h"
#import "CCSafety.h"
#import <ImageIO/ImageIO.h>
#include <dlfcn.h>
#include <math.h>
#include <stdlib.h>
#include <unistd.h>

// Interoperability declarations, not a linked private framework dependency.
// ABI checked against the upstream declarations documented in Docs/研究与边界.md.
typedef int (*ConnectionFn)(void);
typedef CGError (*RegisterFn)(int,char*,bool,bool,CGSize,CGPoint,NSUInteger,CGFloat,CFArrayRef,int*);
typedef CGError (*CopyNamedFn)(int,char*,CGSize*,CGPoint*,NSUInteger*,CGFloat*,CFArrayRef*);
typedef CGError (*CopyCoreFn)(int,int,CFArrayRef*,CGSize*,CGPoint*,NSUInteger*,CGFloat*);
typedef CGError (*SetCoreFn)(int,int);
typedef CGError (*SetNamedFn)(int,char*,int*);

typedef struct { void *cg,*hi,*sky; ConnectionFn connection;RegisterFn reg;CopyNamedFn copyNamed;CopyCoreFn copyCore;SetCoreFn setCore;SetNamedFn setNamed; } NativeAPI;
@interface CCNativeEngine () { NativeAPI _api; }
@property(nonatomic,readwrite) BOOL available;
@property(nonatomic,readwrite,copy) NSString *unavailableReason;
@property(nonatomic,strong) NSMutableArray<NSString*> *operationErrors;
- (NSDictionary *)capture:(NSString *)identifier original:(BOOL)original;
- (BOOL)registerEntry:(NSDictionary *)entry;
@end

static void *symbol(NativeAPI *a,const char *name){
    void *s=dlsym(RTLD_DEFAULT,name);if(!s&&a->cg)s=dlsym(a->cg,name);if(!s&&a->hi)s=dlsym(a->hi,name);if(!s&&a->sky)s=dlsym(a->sky,name);return s;
}
static BOOL validIdentifier(NSString*s){
    if(![s isKindOfClass:NSString.class]||s.length>96)return NO;
    if([s hasPrefix:@"com.apple.cursor."]){NSString *n=[s substringFromIndex:17];NSScanner *scan=[NSScanner scannerWithString:n];int i=-1;return [scan scanInt:&i]&&scan.isAtEnd&&i>=0&&i<=43;}
    if(![s hasPrefix:@"com.apple.coregraphics."])return NO;
    NSSet *allowed=[NSSet setWithArray:@[@"Arrow",@"ArrowS",@"IBeam",@"IBeamS",@"IBeamXOR",@"Wait",@"Move",@"Help",@"NotAllowed",@"PointingHand",@"ResizeUpDown",@"ResizeLeftRight"]];
    return [allowed containsObject:[s substringFromIndex:23]];
}
static NSData *png(CGImageRef image){
    NSMutableData*d=[NSMutableData data];CGImageDestinationRef dest=CGImageDestinationCreateWithData((__bridge CFMutableDataRef)d,CFSTR("public.png"),1,NULL);
    if(!dest)return nil;CGImageDestinationAddImage(dest,image,NULL);BOOL ok=CGImageDestinationFinalize(dest);CFRelease(dest);return ok?d:nil;
}
static BOOL placeholder(CGImageRef im){
    size_t w=CGImageGetWidth(im),h=CGImageGetHeight(im);if(w>32||h>32)return NO;
    if(!w||!h)return YES;
    unsigned char *p=calloc(w*h,4);if(!p)return YES;CGColorSpaceRef cs=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx=CGBitmapContextCreate(p,w,h,8,w*4,cs,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);CGColorSpaceRelease(cs);
    if(!ctx){free(p);return YES;}CGContextDrawImage(ctx,CGRectMake(0,0,w,h),im);CGContextRelease(ctx);
    BOOL all=YES;for(size_t i=0;i<w*h;i++)if(p[4*i]!=255||p[4*i+1]!=0||p[4*i+2]!=0||p[4*i+3]!=255){all=NO;break;}free(p);return all;
}
static NSString *pixelHash(CGImageRef image){
    size_t w=CGImageGetWidth(image),h=CGImageGetHeight(image);
    if(!w||!h||w>1024||h>32768||w*h>16*1024*1024)return nil;
    NSMutableData *pixels=[NSMutableData dataWithLength:w*h*4];
    CGColorSpaceRef cs=CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx=CGBitmapContextCreate(pixels.mutableBytes,w,h,8,w*4,cs,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);CGColorSpaceRelease(cs);
    if(!ctx)return nil;CGContextDrawImage(ctx,CGRectMake(0,0,w,h),image);CGContextRelease(ctx);
    return [NSString stringWithFormat:@"%zux%zu:%@",w,h,CCSHA256(pixels)];
}
static NSArray *imageHashes(NSArray *datas){
    NSMutableArray *hashes=[NSMutableArray array];
    for(NSData *data in datas){CGImageSourceRef src=CGImageSourceCreateWithData((__bridge CFDataRef)data,NULL);CGImageRef im=src?CGImageSourceCreateImageAtIndex(src,0,NULL):NULL;if(src)CFRelease(src);if(!im)return nil;NSString *hash=pixelHash(im);CGImageRelease(im);if(!hash)return nil;[hashes addObject:hash];}return hashes;
}
static BOOL metadataEqual(NSDictionary*a,NSDictionary*b){
    if(!a||!b||[a[@"frames"] unsignedIntegerValue]!=[b[@"frames"] unsignedIntegerValue])return NO;
    for(NSString*k in @[@"width",@"height",@"x",@"y"])
        if(fabs([a[k] doubleValue]-[b[k] doubleValue])>0.02)return NO;
    // Timing may be quantized by WindowServer; frame count, geometry and hotspot must agree.
    return [imageHashes(a[@"images"]) isEqual:b[@"pixelHashes"]];
}
static BOOL validEntry(NSDictionary*d){
    if(![d isKindOfClass:NSDictionary.class]||!validIdentifier(d[@"id"])||![d[@"images"] isKindOfClass:NSArray.class]||[d[@"images"] count]<1||[d[@"images"] count]>16)return NO;
    for(NSString *key in @[@"width",@"height",@"x",@"y",@"frames",@"seconds"])if(![d[key] isKindOfClass:NSNumber.class])return NO;
    if(!cc_valid_geometry([d[@"width"] doubleValue],[d[@"height"] doubleValue],[d[@"x"] doubleValue],[d[@"y"] doubleValue],[d[@"frames"] unsignedIntegerValue],[d[@"seconds"] doubleValue]))return NO;
    for(id b in d[@"images"])if(![b isKindOfClass:NSData.class]||[b length]>16*1024*1024)return NO;
    return YES;
}

typedef struct { __unsafe_unretained CCNativeEngine *engine;__unsafe_unretained NSArray *originals;__unsafe_unretained NSArray *replacements;__unsafe_unretained NSDictionary *journal; } Transaction;
static int arm(void *v){Transaction*t=v;NSError*e=nil;if(!CCWriteJournal(t->journal,&e)){[t->engine.operationErrors addObject:e.localizedDescription?:@"backup write failed"];return -1;}return 0;}
static int applyOne(void*v,size_t i){
    Transaction*t=v;NSDictionary *entry=t->replacements[i];
    if(![t->engine registerEntry:entry])return -1;
    NSDictionary *consumer=[t->engine capture:entry[@"id"] original:YES];
    if(!metadataEqual(entry,consumer)){
        [t->engine.operationErrors addObject:[NSString stringWithFormat:@"系统实际使用的槽位 %@ 未采用主题：注册内容已写入，但 CoreCursor 返回原图。",entry[@"id"]]];return -1;
    }return 0;
}
static int restoreOne(void*v,size_t i){Transaction*t=v;return [t->engine registerEntry:t->originals[i]]?0:-1;}
static int clear(void*v){Transaction*t=v;NSError*e=nil;if(!CCClearJournal(&e)){[t->engine.operationErrors addObject:e.localizedDescription?:@"journal clear failed"];return -1;}return 0;}

@implementation CCNativeEngine
- (instancetype)init{
    self=[super init];if(!self)return nil;
    self.operationErrors=[NSMutableArray array];
    _api.cg=dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics",RTLD_LAZY|RTLD_LOCAL);
    _api.hi=dlopen("/System/Library/Frameworks/ApplicationServices.framework/Frameworks/HIServices.framework/HIServices",RTLD_LAZY|RTLD_LOCAL);
    _api.sky=dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",RTLD_LAZY|RTLD_LOCAL);
    _api.connection=(ConnectionFn)symbol(&_api,"CGSMainConnectionID");
    if(!_api.connection)_api.connection=(ConnectionFn)symbol(&_api,"_CGSDefaultConnection");
    _api.reg=(RegisterFn)symbol(&_api,"CGSRegisterCursorWithImages");
    _api.copyNamed=(CopyNamedFn)symbol(&_api,"CGSCopyRegisteredCursorImages");
    _api.copyCore=(CopyCoreFn)symbol(&_api,"CoreCursorCopyImages");
    _api.setCore=(SetCoreFn)symbol(&_api,"CoreCursorSet");
    _api.setNamed=(SetNamedFn)symbol(&_api,"CGSSetRegisteredCursor");
    self.available=_api.connection&&_api.reg&&_api.copyNamed&&_api.copyCore&&_api.setCore&&_api.setNamed;
    self.unavailableReason=self.available?@"":@"当前系统未提供所需的指针注册/读取接口。程序已进入只读状态，没有修改指针。";
    return self;
}
- (void)dealloc{if(_api.cg)dlclose(_api.cg);if(_api.hi)dlclose(_api.hi);if(_api.sky)dlclose(_api.sky);}
- (NSDictionary*)capture:(NSString*)identifier original:(BOOL)original{
    if(!self.available||!validIdentifier(identifier))return nil;
    CGSize size=CGSizeZero;CGPoint hot=CGPointZero;NSUInteger frames=0;CGFloat seconds=0;CFArrayRef raw=NULL;
    int cid=_api.connection();CGError error;
    if(original&&[identifier hasPrefix:@"com.apple.cursor."]){
        int index=identifier.pathExtension.intValue;
        error=_api.copyCore(cid,index,&raw,&size,&hot,&frames,&seconds);
    }else error=_api.copyNamed(cid,(char*)identifier.UTF8String,&size,&hot,&frames,&seconds,&raw);
    if(error!=kCGErrorSuccess||!raw){if(raw)CFRelease(raw);return nil;}
    NSArray *images=CFBridgingRelease(raw);
    if(frames==1&&seconds<=0)seconds=1.0/30;
    if(!cc_valid_geometry(size.width,size.height,hot.x,hot.y,frames,seconds)||images.count<1||images.count>16||(original&&frames>24))return nil;
    NSMutableArray *datas=[NSMutableArray array],*hashes=[NSMutableArray array];
    for(id obj in images){
        if(CFGetTypeID((__bridge CFTypeRef)obj)!=CGImageGetTypeID())return nil;
        CGImageRef im=(__bridge CGImageRef)obj;size_t w=CGImageGetWidth(im),h=CGImageGetHeight(im);
        if(w<1||h<1||w>1024||h>32768||w*h>16*1024*1024||placeholder(im))return nil;
        if(w<(size_t)ceil(size.width)||h<(size_t)ceil(size.height)*frames)return nil;
        NSString *hash=pixelHash(im);if(!hash)return nil;[hashes addObject:hash];
        // Original image bytes are retained for recovery; every readback verifies pixels.
        if(original){NSData *data=png(im);if(!data)return nil;[datas addObject:data];}
    }
    return @{@"id":identifier,@"width":@(size.width),@"height":@(size.height),@"x":@(hot.x),@"y":@(hot.y),@"frames":@(frames),@"seconds":@(seconds),@"images":datas,@"pixelHashes":hashes};
}
- (BOOL)registerEntry:(NSDictionary*)entry{
    if(!validEntry(entry)){[self.operationErrors addObject:@"拒绝注册无效指针记录。"];return NO;}
    NSMutableArray *images=[NSMutableArray array];
    for(NSData *data in entry[@"images"]){
        CGImageSourceRef src=CGImageSourceCreateWithData((__bridge CFDataRef)data,NULL);
        CGImageRef image=src?CGImageSourceCreateImageAtIndex(src,0,NULL):NULL;if(src)CFRelease(src);
        if(!image){[self.operationErrors addObject:@"指针图片无法解码。"];return NO;}
        size_t w=CGImageGetWidth(image),h=CGImageGetHeight(image);
        if(!w||!h||w>1024||h>32768||w*h>16*1024*1024){CGImageRelease(image);[self.operationErrors addObject:@"拒绝超限图像。"];return NO;}
        [images addObject:(__bridge id)image];CGImageRelease(image);
    }
    NSString *name=entry[@"id"];int seed=0;
    CGError error=_api.reg(_api.connection(),(char*)name.UTF8String,true,true,
        CGSizeMake([entry[@"width"] doubleValue],[entry[@"height"] doubleValue]),
        CGPointMake([entry[@"x"] doubleValue],[entry[@"y"] doubleValue]),
        [entry[@"frames"] unsignedIntegerValue],[entry[@"seconds"] doubleValue],(__bridge CFArrayRef)images,&seed);
    if(error!=kCGErrorSuccess){[self.operationErrors addObject:[NSString stringWithFormat:@"%@ 注册失败（%d）",name,error]];CCLog(self.operationErrors.lastObject);return NO;}
    int activateSeed=0;
    CGError activateError=_api.setNamed(_api.connection(),(char*)name.UTF8String,&activateSeed);
    NSDictionary *check=nil;
    for(int attempt=0;attempt<3;attempt++){
        if(attempt)usleep(20000);
        check=[self capture:name original:NO];
        if(metadataEqual(entry,check))break;
    }
    NSString *detail=[NSString stringWithFormat:@"%@ register=%d activate=%d seed=%d expected=[%@,%@,%@,%@,%@] actual=[%@,%@,%@,%@,%@]",name,error,activateError,seed,entry[@"frames"],entry[@"width"],entry[@"height"],entry[@"x"],entry[@"y"],check[@"frames"],check[@"width"],check[@"height"],check[@"x"],check[@"y"]];
    CCLog([detail stringByAppendingFormat:@" pixelsMatch=%d",[imageHashes(entry[@"images"]) isEqual:check[@"pixelHashes"]]]);
    if(!metadataEqual(entry,check)){[self.operationErrors addObject:[@"命名注册回读不一致：" stringByAppendingString:detail]];return NO;}
    return YES;
}
- (void)showArrow{
    if(!self.available)return;int seed=0;
    (void)seed;_api.setCore(_api.connection(),0);
    // No cursor hide/show imbalance, no global scale/color writes, no Dock override.
}
- (NSDictionary*)applyMode:(NSString*)mode pointSize:(NSInteger)pointSize{
    [self.operationErrors removeAllObjects];NSError *error=nil;
    if(!self.available)return @{@"ok":@NO,@"message":self.unavailableReason};
    NSOperatingSystemVersion os=NSProcessInfo.processInfo.operatingSystemVersion;
    if(os.majorVersion<13||os.majorVersion>26)return @{@"ok":@NO,@"message":@"本版本仅允许在 macOS 13–26 尝试原生后端；其他版本保持只读，需先适配验证。"};
    if(![@[@"compatible",@"full",@"smooth",@"static"] containsObject:mode]||![@[@24,@32,@48] containsObject:@(pointSize)])return @{@"ok":@NO,@"message":@"动画模式或尺寸非法。"};
    if(!CCIsConsoleSession())return @{@"ok":@NO,@"message":@"当前不是前台图形登录会话，未修改指针。"};
    NSDictionary *pending=CCReadJournal(&error);
    if(error||pending)return @{@"ok":@NO,@"message":error.localizedDescription?:@"存在尚未恢复的会话，请先恢复再切换。"};
    NSString *identity=CCSessionIdentity(&error);if(!identity)return @{@"ok":@NO,@"message":error.localizedDescription};
    NSDictionary *manifest=CCLoadManifest(&error);if(!manifest)return @{@"ok":@NO,@"message":error.localizedDescription};
    for(NSDictionary *role in manifest[@"roles"]){
        if([role[@"macIdentifiers"] count]&&[role[@"variants"][mode][@"frames"] unsignedIntegerValue]>24)
            return @{@"ok":@NO,@"code":@"native-frame-limit",@"message":@"原生接口每圈最多接受 24 帧。请选择兼容、平滑或静态模式；原始全帧可在预览区播放。"};
    }
    __attribute__((objc_precise_lifetime)) NSMutableArray *originals=[NSMutableArray array],*replacements=[NSMutableArray array],*skipped=[NSMutableArray array];
    NSMutableSet *seen=[NSMutableSet set];
    for(NSDictionary *role in manifest[@"roles"]){
        NSDictionary *variant=role[@"variants"][mode];NSMutableArray *imageData=[NSMutableArray array];
        for(NSNumber *scale in @[@1,@2]){
            NSString *s=[NSString stringWithFormat:@"%ld",(long)(pointSize*scale.integerValue)];
            NSData*d=CCAssetData(variant[@"sheets"][s],&error);
            if(!d){[self showArrow];return @{@"ok":@NO,@"message":error.localizedDescription?:@"缺少素材；没有应用新主题。"};}
            [imageData addObject:d];
        }
        for(NSString *name in role[@"macIdentifiers"]){
            if(![name hasPrefix:@"com.apple.cursor."]){[skipped addObject:[name stringByAppendingString:@"（系统内置命名资源，保持原样）"]];continue;}
            if(!validIdentifier(name)||[seen containsObject:name]){[self showArrow];return @{@"ok":@NO,@"message":@"素材清单包含非法或重复的系统槽位。"};}
            [seen addObject:name];
            if(os.majorVersion<26&&([name hasSuffix:@".ArrowS"]||[name hasSuffix:@".IBeamS"]))continue;
            NSDictionary*base=[self capture:name original:YES];
            if(!base&&[name hasPrefix:@"com.apple.cursor."]){
                // Lazy system slots may need initialization. This changes only the displayed
                // cursor, never unregisters or rewrites all system cursors.
                _api.setCore(_api.connection(),name.pathExtension.intValue);
                base=[self capture:name original:YES];
            }
            if(!base){[skipped addObject:[NSString stringWithFormat:@"%@（无法取得可靠备份，保持原状）",name]];continue;}
            NSDictionary *replacement=@{@"id":name,@"width":@(pointSize),@"height":@(pointSize),
                @"x":@([role[@"hotspotX"] doubleValue]*pointSize),@"y":@([role[@"hotspotY"] doubleValue]*pointSize),
                @"frames":variant[@"frames"],@"seconds":variant[@"secondsPerFrame"],@"images":imageData};
            if(!validEntry(replacement)){[self showArrow];return @{@"ok":@NO,@"message":@"指针参数未通过验证；没有启用新主题。"};}
            [originals addObject:base];[replacements addObject:replacement];
        }
    }
    [self showArrow];
    BOOL hasArrow=NO;for(NSDictionary*d in originals)if([d[@"id"] isEqual:@"com.apple.cursor.0"])hasArrow=YES;
    if(!hasArrow||originals.count==0||originals.count>CC_MAX_SLOTS)return @{@"ok":@NO,@"message":@"无法可靠备份主箭头，已拒绝启用。系统指针未被主题替换。",@"skipped":skipped};
    __attribute__((objc_precise_lifetime)) NSDictionary *journal=@{@"schema":@1,@"session":identity,@"token":NSUUID.UUID.UUIDString,
        @"created":NSDate.date,@"mode":mode,@"pointSize":@(pointSize),@"originals":originals};
    Transaction tx={self,originals,replacements,journal};CCOps ops={&tx,arm,applyOne,restoreOne,clear};
    CCResult result=cc_apply_transaction(&ops,originals.count);[self showArrow];
    CCLog([NSString stringWithFormat:@"apply mode=%@ size=%ld slots=%lu result=%s",mode,(long)pointSize,(unsigned long)originals.count,cc_result_name(result)]);
    return @{@"ok":@(result==CC_OK),@"result":@(result),@"message":result==CC_OK?@"主题已进入 20 秒试用，请确认是否保留。":[NSString stringWithFormat:@"启用未完成：%s。%@",cc_result_name(result),result==CC_APPLY_FAILED_ROLLED_BACK?@"已回读确认恢复原指针。":@"请查看诊断，备份在恢复成功前不会清除。"],
             @"appliedSlots":@(result==CC_OK?originals.count:0),@"skipped":skipped,@"errors":[self.operationErrors copy]};
}
- (NSDictionary *)diagnostics{
    NSMutableArray *slots=[NSMutableArray array];
    NSDictionary *manifest=CCLoadManifest(NULL);
    for(NSDictionary *role in manifest[@"roles"]){
        for(NSString *name in role[@"macIdentifiers"]){
            if(![name hasPrefix:@"com.apple.cursor."])continue;
            NSMutableDictionary *slot=[NSMutableDictionary dictionaryWithDictionary:@{@"id":name}];
            for(NSString *surface in @[@"registered",@"consumer"]){
                NSDictionary *capture=[self capture:name original:[surface isEqual:@"consumer"]];
                if(capture){NSMutableDictionary *summary=[capture mutableCopy];[summary removeObjectForKey:@"images"];slot[surface]=summary;}
            }
            [slots addObject:slot];
        }
    }
    bool(*visible)(void)=symbol(&_api,"CGCursorIsVisible");
    return @{@"systemCursorVisible":visible?@(visible()):NSNull.null,@"available":@(self.available),@"os":NSProcessInfo.processInfo.operatingSystemVersionString,@"slots":slots};
}
- (NSDictionary*)restore{
    [self.operationErrors removeAllObjects];NSError *error=nil;NSDictionary *journal=CCReadJournal(&error);
    if(!journal)return @{@"ok":@(error==nil),@"message":error.localizedDescription?:@"没有待恢复的指针会话。"};
    NSString *identity=CCSessionIdentity(&error);if(!identity)return @{@"ok":@NO,@"message":error.localizedDescription};
    if(![identity isEqualToString:journal[@"session"]]){
        BOOL ok=CCArchiveStaleJournal(&error);CCLog(@"Older boot/login snapshot archived without replay.");
        return @{@"ok":@(ok),@"message":ok?@"备份属于上一次开机或登录，已归档；不会把旧会话图像写入当前会话。":error.localizedDescription};
    }
    if(!self.available)return @{@"ok":@NO,@"message":@"当前系统无法调用恢复接口；原备份已保留。请退出本程序并注销登录，让系统重建指针。"};
    __attribute__((objc_precise_lifetime)) NSArray *originals=journal[@"originals"];
    for(id d in originals)if(!validEntry(d))return @{@"ok":@NO,@"message":@"恢复文件校验失败；未丢弃备份，请不要删除数据目录。"};
    Transaction tx={self,originals,@[],journal};CCOps ops={&tx,arm,applyOne,restoreOne,clear};
    CCResult r=cc_restore_transaction(&ops,originals.count);[self showArrow];
    CCLog([NSString stringWithFormat:@"restore result=%s",cc_result_name(r)]);
    return @{@"ok":@(r==CC_OK),@"result":@(r),@"message":r==CC_OK?@"已恢复启用前的指针，并回读确认图像像素、帧数、尺寸与热点。":@"恢复未全部通过，请保留备份并运行紧急恢复；仍异常时退出程序后注销登录。",@"errors":[self.operationErrors copy]};
}
@end
