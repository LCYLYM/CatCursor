#import "CCNativeEngine.h"
#import "CCRemoteActivity.h"
#import "CCSafety.h"
#import <ImageIO/ImageIO.h>
#include <dlfcn.h>
#include <math.h>
#include <stdlib.h>
#include <unistd.h>

typedef int (*ConnectionFn)(void);
typedef CGError (*RegisterFn)(int,char*,bool,bool,CGSize,CGPoint,NSUInteger,CGFloat,CFArrayRef,int*);
typedef CGError (*CopyNamedFn)(int,char*,CGSize*,CGPoint*,NSUInteger*,CGFloat*,CFArrayRef*);
typedef CGError (*CopyCoreFn)(int,int,CFArrayRef*,CGSize*,CGPoint*,NSUInteger*,CGFloat*);
typedef CGError (*SetCoreFn)(int,int);
typedef CGError (*SetNamedFn)(int,char*,int*);
typedef CGError (*RemoveFn)(int,char*,bool);
typedef CGError (*DataSizeFn)(int,char*,size_t*);
typedef CGError (*SetSysFn)(int,int);

typedef struct {
    void *cg,*hi,*sky;
    ConnectionFn connection; RegisterFn reg; CopyNamedFn copyNamed; CopyCoreFn copyCore;
    SetCoreFn setCore; SetNamedFn setNamed; RemoveFn removeCur; DataSizeFn dataSize; SetSysFn setSys;
} NativeAPI;

typedef NS_ENUM(NSInteger, CCSlotQueryState) {
    CCSlotStateMissing = 0,
    CCSlotStateExists = 1,
    CCSlotStateUnknown = 2,
};

@interface CCNativeEngine () { NativeAPI _api; }
@property(nonatomic,readwrite) BOOL available,running,hasInconsistentSlots;
@property(nonatomic,readwrite,copy) NSString *unavailableReason;
@property(nonatomic,strong) NSMutableArray<NSString*> *operationErrors;
@property(nonatomic,strong) NSArray<NSDictionary*> *activeReplacements;
@property(nonatomic,strong) NSArray<NSString*> *lastSkipped;
@property(nonatomic,copy) NSString *activeMode,*primarySlot,*activeForcedRole;
@property(nonatomic) NSInteger activePointSize;
- (NSDictionary *)captureNamed:(NSString *)identifier includeBytes:(BOOL)includeBytes;
- (NSDictionary *)captureCore:(int)index identifier:(NSString *)identifier includeBytes:(BOOL)includeBytes;
- (CGError)queryRegisteredSlotDataSize:(NSString *)identifier size:(size_t *)outSize;
- (CCSlotQueryState)querySlotState:(NSString *)identifier;
- (CGError)removeRegisteredSlot:(NSString *)identifier globally:(BOOL)globally;
- (NSDictionary *)readJournal:(NSError **)error;
- (BOOL)writeJournal:(NSDictionary *)journal error:(NSError **)error;
- (BOOL)clearJournal:(NSError **)error;
- (NSString *)sessionIdentity:(NSError **)error;
- (NSDictionary *)loadManifest:(NSError **)error;
- (BOOL)isConsoleSession;
- (BOOL)registerEntry:(NSDictionary *)entry allowRetryRemove:(BOOL)allowRetry;
- (BOOL)restoreEntry:(NSDictionary *)entry;
@end

static void *symbol(NativeAPI *a,const char *name){
    void *s=dlsym(RTLD_DEFAULT,name);
    if(!s&&a->sky)s=dlsym(a->sky,name);
    if(!s&&a->cg)s=dlsym(a->cg,name);
    if(!s&&a->hi)s=dlsym(a->hi,name);
    return s;
}
static BOOL validIdentifier(NSString *s){
    if(![s isKindOfClass:NSString.class]||s.length>96)return NO;
    if([s hasPrefix:@"com.apple.cursor."]){
        NSString *n=[s substringFromIndex:17]; NSScanner *scan=[NSScanner scannerWithString:n]; int i=-1;
        return [scan scanInt:&i]&&scan.isAtEnd&&i>=0&&i<=43;
    }
    if(![s hasPrefix:@"com.apple.coregraphics."])return NO;
    NSSet *allowed=[NSSet setWithArray:@[@"Arrow",@"ArrowS",@"ArrowCtx",@"IBeam",@"IBeamS",@"IBeamXOR",@"Wait",@"Move",@"Help",@"NotAllowed",@"PointingHand",@"ResizeUpDown",@"ResizeLeftRight"]];
    return [allowed containsObject:[s substringFromIndex:23]];
}
static BOOL isPlaceholder(CGImageRef im){
    size_t w=CGImageGetWidth(im),h=CGImageGetHeight(im);
    if(w>32||h>32)return NO;
    if(!w||!h)return YES;
    unsigned char *p=calloc(w*h,4); if(!p)return YES;
    CGColorSpaceRef cs=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx=CGBitmapContextCreate(p,w,h,8,w*4,cs,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if(!ctx){free(p);return YES;}
    CGContextDrawImage(ctx,CGRectMake(0,0,w,h),im); CGContextRelease(ctx);
    BOOL all=YES;
    for(size_t i=0;i<w*h;i++)if(p[4*i]!=255||p[4*i+1]!=0||p[4*i+2]!=0||p[4*i+3]!=255){all=NO;break;}
    free(p); return all;
}
static NSString *pixelHash(CGImageRef image){
    size_t w=CGImageGetWidth(image),h=CGImageGetHeight(image);
    if(!w||!h||w>1024||h>32768||w*h>16*1024*1024)return nil;
    NSMutableData *pixels=[NSMutableData dataWithLength:w*h*4];
    CGColorSpaceRef cs=CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx=CGBitmapContextCreate(pixels.mutableBytes,w,h,8,w*4,cs,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if(!ctx)return nil;
    CGContextDrawImage(ctx,CGRectMake(0,0,w,h),image); CGContextRelease(ctx);
    return [NSString stringWithFormat:@"%zux%zu:%@",w,h,CCSHA256(pixels)];
}
static NSArray *imageHashes(NSArray *datas){
    NSMutableArray *hashes=[NSMutableArray array];
    for(NSData *data in datas){
        CGImageSourceRef src=CGImageSourceCreateWithData((__bridge CFDataRef)data,NULL);
        CGImageRef im=src?CGImageSourceCreateImageAtIndex(src,0,NULL):NULL;
        if(src)CFRelease(src);
        if(!im)return nil;
        NSString *hash=pixelHash(im); CGImageRelease(im);
        if(!hash)return nil;
        [hashes addObject:hash];
    }
    return hashes;
}
static BOOL metadataEqual(NSDictionary *expected,NSDictionary *actual){
    if(!expected||!actual||[expected[@"frames"] unsignedIntegerValue]!=[actual[@"frames"] unsignedIntegerValue])return NO;
    for(NSString *k in @[@"width",@"height",@"x",@"y"])
        if(fabs([expected[k] doubleValue]-[actual[k] doubleValue])>0.05)return NO;
    NSArray *expHashes=expected[@"pixelHashes"]?:imageHashes(expected[@"images"]);
    return expHashes&&[expHashes isEqual:actual[@"pixelHashes"]];
}
static BOOL validEntry(NSDictionary *d){
    if(![d isKindOfClass:NSDictionary.class]||!validIdentifier(d[@"id"]))return NO;
    if([d[@"removeOnRestore"] boolValue])return YES;
    if(![d[@"images"] isKindOfClass:NSArray.class]||[d[@"images"] count]<1||[d[@"images"] count]>16)return NO;
    for(NSString *key in @[@"width",@"height",@"x",@"y",@"frames",@"seconds"])
        if(![d[key] isKindOfClass:NSNumber.class])return NO;
    if(!cc_valid_geometry([d[@"width"] doubleValue],[d[@"height"] doubleValue],[d[@"x"] doubleValue],[d[@"y"] doubleValue],[d[@"frames"] unsignedIntegerValue],[d[@"seconds"] doubleValue]))return NO;
    for(id b in d[@"images"])if(![b isKindOfClass:NSData.class]||[b length]>16*1024*1024)return NO;
    return YES;
}
static BOOL isPrimaryArrow(NSString *name){
    return [name isEqual:@"com.apple.coregraphics.ArrowS"]||
           [name isEqual:@"com.apple.coregraphics.Arrow"]||
           [name isEqual:@"com.apple.cursor.0"];
}

typedef struct {
    __unsafe_unretained CCNativeEngine *engine;
    __unsafe_unretained NSArray *originals;
    __unsafe_unretained NSArray *replacements;
    __unsafe_unretained NSDictionary *journal;
    __unsafe_unretained NSMutableArray *applied;
    __unsafe_unretained NSMutableArray *skipped;
} Transaction;

static int arm(void *v){
    Transaction *t=v; NSError *e=nil;
    if(![t->engine writeJournal:t->journal error:&e]){[t->engine.operationErrors addObject:e.localizedDescription?:@"backup write failed"];return -1;}
    return 0;
}
static int applyOne(void *v,size_t i){
    Transaction *t=v; NSDictionary *entry=t->replacements[i]; NSString *slot=entry[@"id"];
    BOOL ok=[t->engine registerEntry:entry allowRetryRemove:YES];
    if(ok&&isPrimaryArrow(slot)){
        // Verify independent CoreCursor 0 consumer sees the new artwork.
        NSDictionary *consumer=[t->engine captureCore:0 identifier:@"com.apple.cursor.0" includeBytes:NO];
        if(consumer&&!metadataEqual(entry,consumer)){
            [t->engine.operationErrors addObject:[NSString stringWithFormat:@"主箭头 %@ 写入后系统消费者仍返回原图。",slot]];
            ok=NO;
        }
    }
    if(ok){[t->applied addObject:entry];return 0;}
    if(isPrimaryArrow(slot))return -1;
    // Non-primary slot failure: restore just this slot and degrade gracefully instead of aborting the whole pack.
    [t->engine restoreEntry:t->originals[i]];
    [t->skipped addObject:[NSString stringWithFormat:@"%@（该槽位当前系统未接受，已跳过）",slot]];
    return 0;
}
static int restoreOne(void *v,size_t i){
    Transaction *t=v;
    return [t->engine restoreEntry:t->originals[i]]?0:-1;
}
static int clearJournal(void *v){
    Transaction *t=v; NSError *e=nil;
    if(![t->engine clearJournal:&e]){[t->engine.operationErrors addObject:e.localizedDescription?:@"journal clear failed"];return -1;}
    return 0;
}

@implementation CCNativeEngine
- (instancetype)init{
    self=[super init]; if(!self)return nil;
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
    _api.removeCur=(RemoveFn)symbol(&_api,"CGSRemoveRegisteredCursor");
    _api.dataSize=(DataSizeFn)symbol(&_api,"CGSGetRegisteredCursorDataSize");
    _api.setSys=(SetSysFn)symbol(&_api,"CGSSetSystemDefinedCursor");
    self.available=_api.connection&&_api.reg&&_api.copyNamed&&_api.copyCore&&_api.setCore;
    self.unavailableReason=self.available?@"":@"当前系统未提供原生指针接口，请切换到完整全帧模式。";
    return self;
}
- (void)dealloc{if(_api.cg)dlclose(_api.cg);if(_api.hi)dlclose(_api.hi);if(_api.sky)dlclose(_api.sky);}

- (NSDictionary *)packageCaptured:(NSString *)identifier size:(CGSize)size hot:(CGPoint)hot frames:(NSUInteger)frames seconds:(CGFloat)seconds images:(NSArray *)images includeBytes:(BOOL)includeBytes{
    if(frames==1&&seconds<=0)seconds=1.0/30.0;
    if(!cc_valid_geometry(size.width,size.height,hot.x,hot.y,frames,seconds)||images.count<1||images.count>16||(includeBytes&&frames>24))return nil;
    NSMutableArray *datas=[NSMutableArray array],*hashes=[NSMutableArray array];
    for(id obj in images){
        if(CFGetTypeID((__bridge CFTypeRef)obj)!=CGImageGetTypeID())return nil;
        CGImageRef im=(__bridge CGImageRef)obj; size_t w=CGImageGetWidth(im),h=CGImageGetHeight(im);
        if(w<1||h<1||w>1024||h>32768||w*h>16*1024*1024||isPlaceholder(im))return nil;
        if(w<(size_t)ceil(size.width)||h<(size_t)ceil(size.height)*frames)return nil;
        NSString *hash=pixelHash(im); if(!hash)return nil;
        [hashes addObject:hash];
        if(includeBytes){NSData *data=CCEncodePNG(im); if(!data)return nil; [datas addObject:data];}
    }
    return @{@"id":identifier,@"width":@(size.width),@"height":@(size.height),@"x":@(hot.x),@"y":@(hot.y),@"frames":@(frames),@"seconds":@(seconds),@"images":datas,@"pixelHashes":hashes,@"removeOnRestore":@NO};
}
- (NSDictionary *)captureNamed:(NSString *)identifier includeBytes:(BOOL)includeBytes{
    if(!self.available||!validIdentifier(identifier))return nil;
    CGSize size=CGSizeZero; CGPoint hot=CGPointZero; NSUInteger frames=0; CGFloat seconds=0; CFArrayRef raw=NULL;
    CGError err=_api.copyNamed(_api.connection(),(char*)identifier.UTF8String,&size,&hot,&frames,&seconds,&raw);
    if(err!=kCGErrorSuccess||!raw){if(raw)CFRelease(raw);return nil;}
    return [self packageCaptured:identifier size:size hot:hot frames:frames seconds:seconds images:CFBridgingRelease(raw) includeBytes:includeBytes];
}
- (NSDictionary *)captureCore:(int)index identifier:(NSString *)identifier includeBytes:(BOOL)includeBytes{
    if(!self.available||index<0||index>43)return nil;
    CGSize size=CGSizeZero; CGPoint hot=CGPointZero; NSUInteger frames=0; CGFloat seconds=0; CFArrayRef raw=NULL;
    CGError err=_api.copyCore(_api.connection(),index,&raw,&size,&hot,&frames,&seconds);
    if(err!=kCGErrorSuccess||!raw){if(raw)CFRelease(raw);return nil;}
    return [self packageCaptured:identifier size:size hot:hot frames:frames seconds:seconds images:CFBridgingRelease(raw) includeBytes:includeBytes];
}
- (CGError)queryRegisteredSlotDataSize:(NSString *)identifier size:(size_t *)outSize{
    if(!_api.connection||!_api.dataSize||!validIdentifier(identifier))return kCGErrorNotImplemented;
    int cid=_api.connection();
    if(!cid)return kCGErrorInvalidConnection;
    return _api.dataSize(cid,(char*)identifier.UTF8String,outSize);
}
- (CCSlotQueryState)querySlotState:(NSString *)identifier{
    if(!validIdentifier(identifier))return CCSlotStateUnknown;
    size_t sz=0;
    CGError err=[self queryRegisteredSlotDataSize:identifier size:&sz];
    if(err==kCGErrorSuccess)return sz>0?CCSlotStateExists:CCSlotStateUnknown;
    if(err==kCGErrorRangeCheck)return CCSlotStateMissing;
    return CCSlotStateUnknown;
}
- (CGError)removeRegisteredSlot:(NSString *)identifier globally:(BOOL)globally{
    if(!_api.connection||!_api.removeCur||!validIdentifier(identifier))return kCGErrorNotImplemented;
    int cid=_api.connection();
    if(!cid)return kCGErrorInvalidConnection;
    return _api.removeCur(cid,(char*)identifier.UTF8String,(bool)globally);
}
- (NSDictionary *)readJournal:(NSError **)error{return CCReadJournal(error);}
- (BOOL)writeJournal:(NSDictionary *)journal error:(NSError **)error{return CCWriteJournal(journal,error);}
- (BOOL)clearJournal:(NSError **)error{return CCClearJournal(error);}
- (NSString *)sessionIdentity:(NSError **)error{return CCSessionIdentity(error);}
- (NSDictionary *)loadManifest:(NSError **)error{return CCLoadManifest(error);}
- (BOOL)isConsoleSession{return CCIsConsoleSession();}
- (BOOL)registerEntry:(NSDictionary *)entry allowRetryRemove:(BOOL)allowRetry{
    if(!validEntry(entry)||[entry[@"removeOnRestore"] boolValue]){[self.operationErrors addObject:@"拒绝注册无效指针记录。"];return NO;}
    NSMutableArray *images=[NSMutableArray array];
    for(NSData *data in entry[@"images"]){
        CGImageSourceRef src=CGImageSourceCreateWithData((__bridge CFDataRef)data,NULL);
        CGImageRef image=src?CGImageSourceCreateImageAtIndex(src,0,NULL):NULL; if(src)CFRelease(src);
        if(!image){[self.operationErrors addObject:@"指针图片无法解码。"];return NO;}
        size_t w=CGImageGetWidth(image),h=CGImageGetHeight(image);
        if(!w||!h||w>1024||h>32768||w*h>16*1024*1024){CGImageRelease(image);[self.operationErrors addObject:@"拒绝超限图像。"];return NO;}
        [images addObject:(__bridge id)image]; CGImageRelease(image);
    }
    NSString *name=entry[@"id"]; int cid=_api.connection();
    for(int pass=0;pass<2;pass++){
        if(pass==1){
            if(!allowRetry||!_api.removeCur)break;
            // Clear same-size/same-frame WindowServer cache before retrying registration.
            _api.removeCur(cid,(char*)name.UTF8String,true);
            usleep(10000);
        }
        int seed=0;
        CGError error=_api.reg(cid,(char*)name.UTF8String,true,true,
            CGSizeMake([entry[@"width"] doubleValue],[entry[@"height"] doubleValue]),
            CGPointMake([entry[@"x"] doubleValue],[entry[@"y"] doubleValue]),
            [entry[@"frames"] unsignedIntegerValue],[entry[@"seconds"] doubleValue],(__bridge CFArrayRef)images,&seed);
        if(error!=kCGErrorSuccess){
            if(pass==1||!allowRetry){[self.operationErrors addObject:[NSString stringWithFormat:@"%@ 注册失败（%d）",name,error]];CCLog(self.operationErrors.lastObject);}
            continue;
        }
        NSDictionary *check=nil;
        for(int attempt=0;attempt<3;attempt++){
            if(attempt)usleep(15000);
            check=[self captureNamed:name includeBytes:NO];
            if(metadataEqual(entry,check))return YES;
        }
        if(pass==1||!allowRetry){
            CCLog([NSString stringWithFormat:@"native readback mismatch %@ expectedFrames=%@ actualFrames=%@",name,entry[@"frames"],check[@"frames"]]);
        }
    }
    return NO;
}
- (BOOL)restoreEntry:(NSDictionary *)entry{
    if(!validEntry(entry))return NO;
    NSString *name=entry[@"id"];
    if([entry[@"removeOnRestore"] boolValue]){
        CGError eGlobal=[self removeRegisteredSlot:name globally:YES];
        if(eGlobal!=kCGErrorSuccess){
            (void)[self removeRegisteredSlot:name globally:NO];
        }
        CCSlotQueryState state=[self querySlotState:name];
        if(eGlobal==kCGErrorSuccess&&state==CCSlotStateExists){
            usleep(10000);
            state=[self querySlotState:name];
        }
        if(state==CCSlotStateMissing)return YES;
        [self.operationErrors addObject:[NSString stringWithFormat:@"%@ 编号槽移除未确认（remove=%d state=%ld），已保留原备份。",name,(int)eGlobal,(long)state]];
        CCLog(self.operationErrors.lastObject);
        return NO;
    }
    return [self registerEntry:entry allowRetryRemove:YES];
}
- (void)showArrow{
    if(!self.available)return;
    int cid=_api.connection();
    if(_api.setSys)_api.setSys(cid,0);
    if(_api.setCore)_api.setCore(cid,0);
}
- (NSDictionary *)encodePayloadForRole:(NSDictionary *)role mode:(NSString *)mode pointSize:(NSInteger)pointSize error:(NSError **)error{
    NSDictionary *variant=role[@"variants"][mode];
    if(!variant||[variant[@"frames"] unsignedIntegerValue]>24){
        if(error)*error=CCError(9,@"原生接口最多支持 24 帧，请选择顺滑或切换系统全帧模式。");
        return nil;
    }
    NSMutableArray *imageData=[NSMutableArray array];
    for(NSNumber *scale in @[@1,@2]){
        CGImageRef strip=CCLoadVariantStrip(role,mode,(size_t)(pointSize*scale.integerValue),error);
        if(!strip)return nil;
        NSData *pngData=CCEncodePNG(strip); CGImageRelease(strip);
        if(!pngData){if(error)*error=CCError(8,@"素材编码失败；未修改指针。");return nil;}
        [imageData addObject:pngData];
    }
    NSArray *repHashes=imageHashes(imageData);
    return @{@"width":@(pointSize),@"height":@(pointSize),
             @"x":@([role[@"hotspotX"] doubleValue]*pointSize),@"y":@([role[@"hotspotY"] doubleValue]*pointSize),
             @"frames":variant[@"frames"],@"seconds":variant[@"secondsPerFrame"],
             @"images":imageData,@"pixelHashes":repHashes?:@[]};
}
- (NSDictionary *)applyMode:(NSString *)mode pointSize:(NSInteger)pointSize monitor:(CCRemoteActivity *)monitor{
    return [self applyMode:mode pointSize:pointSize forcedRole:nil monitor:monitor];
}
- (NSDictionary *)applyMode:(NSString *)mode pointSize:(NSInteger)pointSize forcedRole:(NSString *)forcedRole monitor:(CCRemoteActivity *)monitor{
    [self.operationErrors removeAllObjects]; NSError *error=nil;
    if(!self.available)return @{@"ok":@NO,@"message":self.unavailableReason};
    NSOperatingSystemVersion os=NSProcessInfo.processInfo.operatingSystemVersion;
    if(os.majorVersion<13)return @{@"ok":@NO,@"message":@"原生指针模式需要 macOS 13 或更高版本。"};
    if(![@[@"compatible",@"full",@"smooth",@"static"] containsObject:mode]||!CCValidPointSize(pointSize))
        return @{@"ok":@NO,@"message":@"动画模式或尺寸非法。"};
    if(![self isConsoleSession])return @{@"ok":@NO,@"message":@"当前不是前台图形登录会话，未修改指针。"};
    NSDictionary *pending=[self readJournal:&error];
    if(error||pending)return @{@"ok":@NO,@"message":error.localizedDescription?:@"存在尚未恢复的会话，请先恢复再切换。"};
    NSString *identity=[self sessionIdentity:&error]; if(!identity)return @{@"ok":@NO,@"message":error.localizedDescription};
    NSDictionary *manifest=[self loadManifest:&error]; if(!manifest)return @{@"ok":@NO,@"message":error.localizedDescription};

    NSString *pinnedID=(forcedRole.length&&![forcedRole isEqual:@"auto"])?forcedRole:nil;
    NSDictionary *pinnedPayload=nil;
    if(pinnedID){
        NSDictionary *pinnedRole=nil;
        for(NSDictionary *r in manifest[@"roles"])if([r[@"id"] isEqual:pinnedID]){pinnedRole=r;break;}
        if(!pinnedRole)return @{@"ok":@NO,@"message":@"固定指针角色非法。"};
        if([pinnedRole[@"variants"][mode][@"frames"] unsignedIntegerValue]>24)
            return @{@"ok":@NO,@"code":@"native-frame-limit",@"message":@"原生接口最多支持 24 帧，请选择顺滑或切换系统全帧模式。"};
        pinnedPayload=[self encodePayloadForRole:pinnedRole mode:mode pointSize:pointSize error:&error];
        if(!pinnedPayload)return @{@"ok":@NO,@"message":error.localizedDescription?:@"缺少素材；未修改指针。"};
    }

    __attribute__((objc_precise_lifetime)) NSMutableArray *originals=[NSMutableArray array],*replacements=[NSMutableArray array],*skipped=[NSMutableArray array];
    NSMutableSet *seen=[NSMutableSet set];
    CCSlotQueryState arrowSState=[self querySlotState:@"com.apple.coregraphics.ArrowS"];
    CCSlotQueryState arrowState=[self querySlotState:@"com.apple.coregraphics.Arrow"];
    CCSlotQueryState ibeamSState=[self querySlotState:@"com.apple.coregraphics.IBeamS"];
    CCSlotQueryState ibeamState=[self querySlotState:@"com.apple.coregraphics.IBeam"];
    if(arrowSState==CCSlotStateUnknown||arrowState==CCSlotStateUnknown){
        return @{@"ok":@NO,@"message":@"无法可靠查询主箭头槽位状态，未修改指针。"};
    }
    BOOL hasNamedArrowS=(arrowSState==CCSlotStateExists);
    BOOL hasNamedArrow=hasNamedArrowS||(arrowState==CCSlotStateExists);
    BOOL hasNamedIBeamS=(ibeamSState==CCSlotStateExists);
    BOOL hasNamedIBeam=hasNamedIBeamS||(ibeamState==CCSlotStateExists);

    for(NSDictionary *role in manifest[@"roles"]){
        NSArray *ids=role[@"macIdentifiers"]; if(!ids.count)continue;
        NSDictionary *payload=pinnedPayload;
        if(!payload){
            NSDictionary *variant=role[@"variants"][mode];
            if([variant[@"frames"] unsignedIntegerValue]>24)return @{@"ok":@NO,@"code":@"native-frame-limit",@"message":@"原生接口最多支持 24 帧，请选择顺滑或切换系统全帧模式。"};
            payload=[self encodePayloadForRole:role mode:mode pointSize:pointSize error:&error];
            if(!payload)return @{@"ok":@NO,@"message":error.localizedDescription?:@"缺少素材；未修改指针。"};
        }
        for(NSString *name in ids){
            if(!validIdentifier(name)||[seen containsObject:name])continue;
            [seen addObject:name];
            // On macOS 26+, ArrowS/IBeamS are the canonical backing slots that drive Arrow/IBeam and CoreCursor 0/1.
            if([name isEqual:@"com.apple.coregraphics.Arrow"]&&hasNamedArrowS)continue;
            if([name isEqual:@"com.apple.coregraphics.IBeam"]&&(hasNamedIBeamS||ibeamSState==CCSlotStateUnknown))continue;
            CCSlotQueryState slotState=[self querySlotState:name];
            if(slotState==CCSlotStateUnknown){
                if(isPrimaryArrow(name))return @{@"ok":@NO,@"message":@"无法可靠查询主箭头槽位状态，未修改指针。"};
                [skipped addObject:[NSString stringWithFormat:@"%@（槽位状态未知，保持原状）",name]];
                continue;
            }
            // Skip legacy cursor.0/1 when system uses named Arrow/IBeam and numbered slot is confirmed absent.
            if([name isEqual:@"com.apple.cursor.0"]&&hasNamedArrow&&slotState==CCSlotStateMissing)continue;
            if([name isEqual:@"com.apple.cursor.1"]&&(hasNamedIBeam||ibeamSState==CCSlotStateUnknown||ibeamState==CCSlotStateUnknown)&&slotState==CCSlotStateMissing)continue;
            if([name hasPrefix:@"com.apple.coregraphics."]&&slotState==CCSlotStateMissing)continue;

            NSDictionary *base=nil;
            if(slotState==CCSlotStateExists){
                base=[self captureNamed:name includeBytes:YES];
                if(!base){[skipped addObject:[NSString stringWithFormat:@"%@（原图超限或不可备份，保持原状）",name]];continue;}
            }else if([name hasPrefix:@"com.apple.cursor."]&&slotState==CCSlotStateMissing){
                base=[self captureCore:name.pathExtension.intValue identifier:name includeBytes:YES];
                if(!base){[skipped addObject:[NSString stringWithFormat:@"%@（未初始化，保持原状）",name]];continue;}
                NSMutableDictionary *m=[base mutableCopy]; m[@"removeOnRestore"]=@YES; base=m;
            }else continue;

            NSMutableDictionary *replacement=[payload mutableCopy];
            replacement[@"id"]=name;
            if(!validEntry(replacement))return @{@"ok":@NO,@"message":@"指针参数校验失败。"};
            if(isPrimaryArrow(name)){[originals insertObject:base atIndex:0];[replacements insertObject:replacement atIndex:0];}
            else{[originals addObject:base];[replacements addObject:replacement];}
        }
    }
    if(originals.count==0||!isPrimaryArrow(originals[0][@"id"])||originals.count>CC_MAX_SLOTS){
        return @{@"ok":@NO,@"message":@"无法可靠备份主箭头，已拒绝原生启用。",@"skipped":skipped};
    }
    // Preparing the artwork and snapshot takes time. A connection can begin
    // after the worker's initial check. Recheck before the first write.
    if([monitor refreshAtTime:CCNow()])return @{@"ok":@NO,@"code":@"uu-remote",@"message":@"正在为 UU 远程让位，未更改指针。"};
    __attribute__((objc_precise_lifetime)) NSDictionary *journal=@{@"schema":@2,@"session":identity,@"token":NSUUID.UUID.UUIDString,
        @"created":NSDate.date,@"mode":mode,@"pointSize":@(pointSize),@"originals":originals};
    NSMutableArray *applied=[NSMutableArray array];
    Transaction tx={self,originals,replacements,journal,applied,skipped};
    CCOps ops={&tx,arm,applyOne,restoreOne,clearJournal};
    CCResult result=cc_apply_transaction(&ops,originals.count);
    [self showArrow];
    if(result==CC_OK){
        self.running=YES; self.hasInconsistentSlots=NO; self.activeReplacements=[applied copy]; self.lastSkipped=[skipped copy];
        self.activeMode=mode; self.activePointSize=pointSize; self.primarySlot=originals[0][@"id"];
        self.activeForcedRole=pinnedID;
    }else{self.running=NO; self.hasInconsistentSlots=NO; self.activeReplacements=nil; self.activeForcedRole=nil;}
    CCLog([NSString stringWithFormat:@"native apply mode=%@ size=%ld applied=%lu skipped=%lu result=%s",mode,(long)pointSize,(unsigned long)applied.count,(unsigned long)skipped.count,cc_result_name(result)]);
    return @{@"ok":@(result==CC_OK),@"backend":@"native",@"result":@(result),
             @"message":result==CC_OK?@"轻量 24 帧已进入 20 秒试用，确认后长期保持。":[NSString stringWithFormat:@"原生启用未完成：%s。",cc_result_name(result)],
             @"appliedSlots":@(result==CC_OK?applied.count:0),@"skipped":skipped,@"errors":[self.operationErrors copy]};
}
- (BOOL)updateSlotsForForcedRole:(NSString *)forcedRole{
    if(!self.running||!self.activeReplacements.count)return NO;
    NSString *target=(forcedRole.length&&![forcedRole isEqual:@"auto"])?forcedRole:nil;
    if(!self.hasInconsistentSlots&&((!target&&!self.activeForcedRole)||[target isEqual:self.activeForcedRole]))return YES;
    NSDictionary *manifest=[self loadManifest:NULL];
    if(!manifest)return NO;
    NSMutableDictionary<NSString *,NSDictionary *> *slotToRole=[NSMutableDictionary dictionary];
    NSDictionary *pinnedRole=nil;
    for(NSDictionary *r in manifest[@"roles"]){
        if(target&&[r[@"id"] isEqual:target])pinnedRole=r;
        for(NSString *slot in r[@"macIdentifiers"])if(!slotToRole[slot])slotToRole[slot]=r;
    }
    if(target&&!pinnedRole)return NO;
    // Prepare the complete payload plan for all slots BEFORE writing any slot.
    NSMutableDictionary<NSString *,NSDictionary *> *payloadCache=[NSMutableDictionary dictionary];
    NSMutableArray<NSDictionary *> *planned=[NSMutableArray arrayWithCapacity:self.activeReplacements.count];
    for(NSDictionary *old in self.activeReplacements){
        NSString *slot=old[@"id"];
        NSDictionary *role=pinnedRole?:slotToRole[slot];
        if(!role){[planned addObject:old];continue;}
        NSString *rid=role[@"id"];
        NSDictionary *payload=payloadCache[rid];
        if(!payload){
            payload=[self encodePayloadForRole:role mode:self.activeMode pointSize:self.activePointSize error:NULL];
            if(!payload)return NO;
            payloadCache[rid]=payload;
        }
        NSMutableDictionary *rep=[payload mutableCopy];
        rep[@"id"]=slot;
        if(!validEntry(rep))return NO;
        [planned addObject:rep];
    }
    NSArray<NSDictionary *> *previous=[self.activeReplacements copy];
    NSUInteger attempted=0;
    BOOL allOK=YES;
    for(NSUInteger i=0;i<planned.count;i++){
        attempted=i+1;
        if(![self registerEntry:planned[i] allowRetryRemove:YES]){
            allOK=NO;
            break;
        }
    }
    if(allOK){
        self.activeReplacements=[planned copy];
        self.activeForcedRole=target;
        self.hasInconsistentSlots=NO;
        [self showArrow];
        return YES;
    }
    // Roll back every attempted slot (including the slot that reported failure) so no mixed base remains.
    BOOL rollbackOK=YES;
    for(NSUInteger i=0;i<attempted;i++){
        if(![self registerEntry:previous[i] allowRetryRemove:YES])rollbackOK=NO;
    }
    [self showArrow];
    if(!rollbackOK){
        self.hasInconsistentSlots=YES;
        [self.operationErrors addObject:@"固定角色底座更新失败且回滚未完全恢复，已保留原备份。"];
        CCLog(self.operationErrors.lastObject);
    }else{
        self.hasInconsistentSlots=NO;
        CCLog([NSString stringWithFormat:@"native forced-role update failed target=%@ attempted=%lu/%lu rolled-back=1",
               target?:@"auto",(unsigned long)attempted,(unsigned long)planned.count]);
    }
    return NO;
}
- (NSArray<NSString *> *)installedSlotNames{
    if(!self.running||!self.activeReplacements.count)return @[];
    NSMutableArray<NSString *> *names=[NSMutableArray arrayWithCapacity:self.activeReplacements.count];
    for(NSDictionary *entry in self.activeReplacements){
        NSString *name=entry[@"id"];
        if(name.length)[names addObject:name];
    }
    return [names copy];
}
- (NSDictionary *)reapplyIfNeeded{
    if(!self.running||!self.activeReplacements.count||!self.primarySlot)return @{@"ok":@YES,@"reapplied":@NO};
    NSDictionary *primary=self.activeReplacements[0];
    NSDictionary *current=[self captureNamed:self.primarySlot includeBytes:NO];
    if(metadataEqual(primary,current))return @{@"ok":@YES,@"reapplied":@NO};
    NSUInteger refreshed=0;
    for(NSDictionary *entry in self.activeReplacements)if([self registerEntry:entry allowRetryRemove:YES])refreshed++;
    [self showArrow];
    CCLog([NSString stringWithFormat:@"native reapply refreshed=%lu/%lu",(unsigned long)refreshed,(unsigned long)self.activeReplacements.count]);
    return @{@"ok":@(refreshed>0),@"reapplied":@YES,@"appliedSlots":@(refreshed)};
}
- (NSDictionary *)status{
    return @{@"ok":@YES,@"backend":@"native",@"running":@(self.running),@"mode":self.activeMode?:@"",
             @"pointSize":@(self.activePointSize),@"appliedSlots":@(self.activeReplacements.count),
             @"skipped":self.lastSkipped?:@[]};
}
- (NSDictionary *)diagnostics{
    NSMutableArray *slots=[NSMutableArray array];
    NSDictionary *manifest=CCLoadManifest(NULL);
    for(NSDictionary *role in manifest[@"roles"]){
        for(NSString *name in role[@"macIdentifiers"]){
            CCSlotQueryState st=[self querySlotState:name];
            NSString *stName=(st==CCSlotStateExists)?@"exists":((st==CCSlotStateMissing)?@"missing":@"unknown");
            NSMutableDictionary *slot=[NSMutableDictionary dictionaryWithDictionary:@{@"id":name,@"exists":@(st==CCSlotStateExists),@"state":stName}];
            NSDictionary *reg=[self captureNamed:name includeBytes:NO];
            if(reg){NSMutableDictionary *s=[reg mutableCopy];[s removeObjectForKey:@"images"];slot[@"registered"]=s;}
            if([name hasPrefix:@"com.apple.cursor."]){
                NSDictionary *cons=[self captureCore:name.pathExtension.intValue identifier:name includeBytes:NO];
                if(cons){NSMutableDictionary *s=[cons mutableCopy];[s removeObjectForKey:@"images"];slot[@"consumer"]=s;}
            }
            [slots addObject:slot];
        }
    }
    bool(*visible)(void)=symbol(&_api,"CGCursorIsVisible");
    return @{@"systemCursorVisible":visible?@(visible()):NSNull.null,@"available":@(self.available),@"os":NSProcessInfo.processInfo.operatingSystemVersionString,@"slots":slots};
}
- (NSDictionary *)restore{
    [self.operationErrors removeAllObjects]; NSError *error=nil;
    NSDictionary *journal=[self readJournal:&error];
    if(!journal){
        if(error==nil){self.running=NO; self.hasInconsistentSlots=NO; self.activeReplacements=nil; self.activeForcedRole=nil;}
        return @{@"ok":@(error==nil),@"message":error.localizedDescription?:@"没有待恢复的原生指针会话。"};
    }
    NSString *identity=[self sessionIdentity:&error]; if(!identity)return @{@"ok":@NO,@"message":error.localizedDescription};
    if(![identity isEqualToString:journal[@"session"]]){
        BOOL ok=CCArchiveStaleJournal(&error); CCLog(@"Older boot/login snapshot archived without replay.");
        if(ok){self.running=NO; self.hasInconsistentSlots=NO; self.activeReplacements=nil; self.activeForcedRole=nil;}
        return @{@"ok":@(ok),@"message":ok?@"旧会话备份已归档，未重放到当前登录会话。":error.localizedDescription};
    }
    if(!self.available)return @{@"ok":@NO,@"message":@"无法调用恢复接口；原备份已保留。"};
    __attribute__((objc_precise_lifetime)) NSArray *originals=journal[@"originals"];
    for(id d in originals)if(!validEntry(d))return @{@"ok":@NO,@"message":@"恢复文件校验失败；未丢弃备份。"};
    NSMutableArray *unused=[NSMutableArray array];
    Transaction tx={self,originals,@[],journal,unused,unused};
    CCOps ops={&tx,arm,applyOne,restoreOne,clearJournal};
    CCResult r=cc_restore_transaction(&ops,originals.count);
    [self showArrow];
    if(r==CC_OK){self.running=NO; self.hasInconsistentSlots=NO; self.activeReplacements=nil; self.activeForcedRole=nil;}
    CCLog([NSString stringWithFormat:@"native restore result=%s",cc_result_name(r)]);
    return @{@"ok":@(r==CC_OK),@"result":@(r),@"message":r==CC_OK?@"已恢复系统原指针并完成像素校验。":@"部分槽位恢复未通过，备份已保留。",@"errors":[self.operationErrors copy]};
}
@end
