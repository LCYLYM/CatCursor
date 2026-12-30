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

@interface CCNativeEngine () { NativeAPI _api; }
@property(nonatomic,readwrite) BOOL available,running;
@property(nonatomic,readwrite,copy) NSString *unavailableReason;
@property(nonatomic,strong) NSMutableArray<NSString*> *operationErrors;
@property(nonatomic,strong) NSArray<NSDictionary*> *activeReplacements;
@property(nonatomic,strong) NSArray<NSString*> *lastSkipped;
@property(nonatomic,copy) NSString *activeMode,*primarySlot;
@property(nonatomic) NSInteger activePointSize;
- (NSDictionary *)captureNamed:(NSString *)identifier includeBytes:(BOOL)includeBytes;
- (NSDictionary *)captureCore:(int)index identifier:(NSString *)identifier includeBytes:(BOOL)includeBytes;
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
    if(!CCWriteJournal(t->journal,&e)){[t->engine.operationErrors addObject:e.localizedDescription?:@"backup write failed"];return -1;}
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
    if(!CCClearJournal(&e)){[t->engine.operationErrors addObject:e.localizedDescription?:@"journal clear failed"];return -1;}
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
- (BOOL)slotExistsInRegistry:(NSString *)identifier{
    if(!_api.dataSize)return YES;
    size_t sz=0;
    return _api.dataSize(_api.connection(),(char*)identifier.UTF8String,&sz)==kCGErrorSuccess&&sz>0;
}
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
        if(!_api.removeCur)return NO;
        int cid=_api.connection();
        CGError e=_api.removeCur(cid,(char*)name.UTF8String,true);
        if(e!=kCGErrorSuccess)e=_api.removeCur(cid,(char*)name.UTF8String,false);
        return e==kCGErrorSuccess||![self slotExistsInRegistry:name];
    }
    return [self registerEntry:entry allowRetryRemove:YES];
}
- (void)showArrow{
    if(!self.available)return;
    int cid=_api.connection();
    if(_api.setSys)_api.setSys(cid,0);
    if(_api.setCore)_api.setCore(cid,0);
}
- (NSDictionary *)applyMode:(NSString *)mode pointSize:(NSInteger)pointSize monitor:(CCRemoteActivity *)monitor{
    [self.operationErrors removeAllObjects]; NSError *error=nil;
    if(!self.available)return @{@"ok":@NO,@"message":self.unavailableReason};
    NSOperatingSystemVersion os=NSProcessInfo.processInfo.operatingSystemVersion;
    if(os.majorVersion<13)return @{@"ok":@NO,@"message":@"原生指针模式需要 macOS 13 或更高版本，可切换到完整全帧模式。"};
    if(![@[@"compatible",@"full",@"smooth",@"static"] containsObject:mode]||!CCValidPointSize(pointSize))
        return @{@"ok":@NO,@"message":@"动画模式或尺寸非法。"};
    if(!CCIsConsoleSession())return @{@"ok":@NO,@"message":@"当前不是前台图形登录会话，未修改指针。"};
    NSDictionary *pending=CCReadJournal(&error);
    if(error||pending)return @{@"ok":@NO,@"message":error.localizedDescription?:@"存在尚未恢复的会话，请先恢复再切换。"};
    NSString *identity=CCSessionIdentity(&error); if(!identity)return @{@"ok":@NO,@"message":error.localizedDescription};
    NSDictionary *manifest=CCLoadManifest(&error); if(!manifest)return @{@"ok":@NO,@"message":error.localizedDescription};

    __attribute__((objc_precise_lifetime)) NSMutableArray *originals=[NSMutableArray array],*replacements=[NSMutableArray array],*skipped=[NSMutableArray array];
    NSMutableSet *seen=[NSMutableSet set];
    BOOL hasNamedArrowS=[self slotExistsInRegistry:@"com.apple.coregraphics.ArrowS"];
    BOOL hasNamedArrow=hasNamedArrowS||[self slotExistsInRegistry:@"com.apple.coregraphics.Arrow"];
    BOOL hasNamedIBeamS=[self slotExistsInRegistry:@"com.apple.coregraphics.IBeamS"];
    BOOL hasNamedIBeam=hasNamedIBeamS||[self slotExistsInRegistry:@"com.apple.coregraphics.IBeam"];

    for(NSDictionary *role in manifest[@"roles"]){
        NSArray *ids=role[@"macIdentifiers"]; if(!ids.count)continue;
        NSDictionary *variant=role[@"variants"][mode];
        if([variant[@"frames"] unsignedIntegerValue]>24)return @{@"ok":@NO,@"code":@"native-frame-limit",@"message":@"原生接口最多支持 24 帧，请选择顺滑或切换完整全帧模式。"};
        NSMutableArray *imageData=[NSMutableArray array];
        for(NSNumber *scale in @[@1,@2]){
            CGImageRef strip=CCLoadVariantStrip(role,mode,(size_t)(pointSize*scale.integerValue),&error);
            if(!strip)return @{@"ok":@NO,@"message":error.localizedDescription?:@"缺少素材；未修改指针。"};
            NSData *pngData=CCEncodePNG(strip); CGImageRelease(strip);
            if(!pngData)return @{@"ok":@NO,@"message":@"素材编码失败；未修改指针。"};
            [imageData addObject:pngData];
        }
        NSArray *repHashes=imageHashes(imageData);
        for(NSString *name in ids){
            if(!validIdentifier(name)||[seen containsObject:name])continue;
            [seen addObject:name];
            // On macOS 26+, ArrowS/IBeamS are the canonical backing slots that drive Arrow/IBeam and CoreCursor 0/1.
            if([name isEqual:@"com.apple.coregraphics.Arrow"]&&hasNamedArrowS)continue;
            if([name isEqual:@"com.apple.coregraphics.IBeam"]&&hasNamedIBeamS)continue;
            // Skip legacy cursor.0/1 when system uses named Arrow/IBeam and numbered slot is unregistered.
            if([name isEqual:@"com.apple.cursor.0"]&&hasNamedArrow&&![self slotExistsInRegistry:name])continue;
            if([name isEqual:@"com.apple.cursor.1"]&&hasNamedIBeam&&![self slotExistsInRegistry:name])continue;
            if([name hasPrefix:@"com.apple.coregraphics."]&&![self slotExistsInRegistry:name])continue;

            NSDictionary *base=nil;
            if([self slotExistsInRegistry:name]){
                base=[self captureNamed:name includeBytes:YES];
                if(!base){[skipped addObject:[NSString stringWithFormat:@"%@（原图超限或不可备份，保持原状）",name]];continue;}
            }else if([name hasPrefix:@"com.apple.cursor."]){
                base=[self captureCore:name.pathExtension.intValue identifier:name includeBytes:YES];
                if(!base){[skipped addObject:[NSString stringWithFormat:@"%@（未初始化，保持原状）",name]];continue;}
                NSMutableDictionary *m=[base mutableCopy]; m[@"removeOnRestore"]=@YES; base=m;
            }else continue;

            NSDictionary *replacement=@{@"id":name,@"width":@(pointSize),@"height":@(pointSize),
                @"x":@([role[@"hotspotX"] doubleValue]*pointSize),@"y":@([role[@"hotspotY"] doubleValue]*pointSize),
                @"frames":variant[@"frames"],@"seconds":variant[@"secondsPerFrame"],@"images":imageData,@"pixelHashes":repHashes?:@[]};
            if(!validEntry(replacement))return @{@"ok":@NO,@"message":@"指针参数校验失败。"};
            if(isPrimaryArrow(name)){[originals insertObject:base atIndex:0];[replacements insertObject:replacement atIndex:0];}
            else{[originals addObject:base];[replacements addObject:replacement];}
        }
    }
    if(originals.count==0||!isPrimaryArrow(originals[0][@"id"])||originals.count>CC_MAX_SLOTS){
        return @{@"ok":@NO,@"message":@"无法可靠备份主箭头，已拒绝原生启用；可切换到完整全帧模式。",@"skipped":skipped};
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
        self.running=YES; self.activeReplacements=[applied copy]; self.lastSkipped=[skipped copy];
        self.activeMode=mode; self.activePointSize=pointSize; self.primarySlot=originals[0][@"id"];
    }else{self.running=NO; self.activeReplacements=nil;}
    CCLog([NSString stringWithFormat:@"native apply mode=%@ size=%ld applied=%lu skipped=%lu result=%s",mode,(long)pointSize,(unsigned long)applied.count,(unsigned long)skipped.count,cc_result_name(result)]);
    return @{@"ok":@(result==CC_OK),@"backend":@"native",@"result":@(result),
             @"message":result==CC_OK?@"稳定原生已进入 20 秒试用，确认后长期保持。":[NSString stringWithFormat:@"原生启用未完成：%s。",cc_result_name(result)],
             @"appliedSlots":@(result==CC_OK?applied.count:0),@"skipped":skipped,@"errors":[self.operationErrors copy]};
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
            NSMutableDictionary *slot=[NSMutableDictionary dictionaryWithDictionary:@{@"id":name,@"exists":@([self slotExistsInRegistry:name])}];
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
    self.running=NO; self.activeReplacements=nil;
    NSDictionary *journal=CCReadJournal(&error);
    if(!journal)return @{@"ok":@(error==nil),@"message":error.localizedDescription?:@"没有待恢复的原生指针会话。"};
    NSString *identity=CCSessionIdentity(&error); if(!identity)return @{@"ok":@NO,@"message":error.localizedDescription};
    if(![identity isEqualToString:journal[@"session"]]){
        BOOL ok=CCArchiveStaleJournal(&error); CCLog(@"Older boot/login snapshot archived without replay.");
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
    CCLog([NSString stringWithFormat:@"native restore result=%s",cc_result_name(r)]);
    return @{@"ok":@(r==CC_OK),@"result":@(r),@"message":r==CC_OK?@"已恢复系统原指针并完成像素校验。":@"部分槽位恢复未通过，备份已保留。",@"errors":[self.operationErrors copy]};
}
@end
