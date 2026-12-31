// Route 2B (System-Cursor-Layer Full-Frame 30 fps + 17-Role Frame-0 Anti-Flicker Base)
// Offline & Opt-In WindowServer Regression Suite. Never mutates real system cursors unless
// explicitly invoked with --allow-cursor-changes.
#import "CCSkinEngine.h"
#import "CCNativeEngine.h"
#import "CCSafety.h"
#import "CCShake.h"
#import "../Sources/CCRemoteActivity.m"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

typedef NS_ENUM(NSInteger, CCSlotQueryState) {
    CCSlotStateMissing = 0,
    CCSlotStateExists = 1,
    CCSlotStateUnknown = 2,
};

@interface CCNativeEngine (P0AuditAccess)
- (CGError)queryRegisteredSlotDataSize:(NSString *)identifier size:(size_t *)outSize;
- (CCSlotQueryState)querySlotState:(NSString *)identifier;
- (CGError)removeRegisteredSlot:(NSString *)identifier globally:(BOOL)globally;
- (NSDictionary *)readJournal:(NSError **)error;
- (BOOL)writeJournal:(NSDictionary *)journal error:(NSError **)error;
- (BOOL)clearJournal:(NSError **)error;
- (NSString *)sessionIdentity:(NSError **)error;
- (NSDictionary *)loadManifest:(NSError **)error;
- (BOOL)isConsoleSession;
- (void)showArrow;
- (NSDictionary *)encodePayloadForRole:(NSDictionary *)role mode:(NSString *)mode pointSize:(NSInteger)pointSize error:(NSError **)error;
- (BOOL)registerEntry:(NSDictionary *)entry allowRetryRemove:(BOOL)allowRetry;
@end

@interface CCSkinEngine (Route2BTestAccess)
- (instancetype)initWithRemoteActivity:(CCRemoteActivity *)remote nativeEngine:(CCNativeEngine *)native;
- (BOOL)applyBackgroundCursor:(BOOL)enabled;
- (BOOL)isSystemCursorVisible;
- (BOOL)isSecureInputEnabled;
- (BOOL)isConsoleSession;
- (NSDictionary *)loadManifest:(NSError **)error;
- (int)currentCursorSeed;
- (NSCursor *)currentSystemCursorObject;
- (BOOL)registerPrivateCursorNamed:(NSString *)name size:(CGSize)size hotSpot:(CGPoint)hot image1x:(CGImageRef)img1x image2x:(CGImageRef)img2x;
- (BOOL)activateRegisteredCursorNamed:(NSString *)name;
- (void)removePrivateCursorNamed:(NSString *)name;
- (void)restoreSystemArrowCursor;
- (NSArray<NSString *> *)ensureFramesRegisteredForRole:(NSString *)rid;
- (BOOL)ensureFrameImagesForRole:(NSString *)rid;
- (BOOL)updateSystemSlotNamed:(NSString *)name size:(CGSize)size hotSpot:(CGPoint)hot image1x:(CGImageRef)img1x image2x:(CGImageRef)img2x instantly:(BOOL)instantly;
- (void)rebuildInstalledSlotMap;
- (void)loadTemplates:(NSArray *)roles;
- (void)indexInstalledSlotTemplates:(NSArray *)roles;
- (void)handlePointerEvent;
- (void)workspaceContextChanged:(NSNotification *)n;
- (BOOL)waitForPendingCommitUpToMs:(int)maxMs;
@end

@interface FixtureRemote : CCRemoteActivity
@property BOOL active;
@end
@implementation FixtureRemote
- (BOOL)refreshAtTime:(double)now{(void)now;return self.active;}
- (BOOL)activeAtTime:(double)now{(void)now;return self.active;}
@end

@interface FixtureSamples : CCRemoteActivity
@property(nonatomic,strong) NSNumber *value;
@end
@implementation FixtureSamples
- (NSString *)runningBundle{return nil;}
- (NSNumber *)readBundle:(NSString *)bundle{(void)bundle;return self.value;}
@end

// Isolated mock native base that verifies atomic journal/slot lifecycle without touching real macOS slots.
@interface MockNativeBase : CCNativeEngine
@property(nonatomic,readwrite) BOOL running;
@property(nonatomic,readwrite) BOOL hasInconsistentSlots;
@property(nonatomic) BOOL failRestore;
@property(nonatomic) BOOL failApply;
@property(nonatomic) BOOL failUpdateRole;
@property(nonatomic) NSUInteger applyCalls,restoreCalls,updateRoleCalls,reapplyCalls;
@property(nonatomic,copy) NSString *lastMode,*lastForcedRole;
@property(nonatomic,copy) NSArray<NSString *> *fakeInstalledSlots;
@property(nonatomic,copy) void (^onUpdateForcedRole)(NSString *forcedRole);
@property(nonatomic) NSInteger lastPointSize;
@end
@implementation MockNativeBase
@synthesize running=_mockRunning;
@synthesize hasInconsistentSlots=_mockInconsistent;
- (BOOL)available{return YES;}
- (NSArray<NSString *> *)installedSlotNames{return self.running?(self.fakeInstalledSlots?:@[]):@[];}
- (NSDictionary *)applyMode:(NSString *)mode pointSize:(NSInteger)pointSize forcedRole:(NSString *)forcedRole monitor:(CCRemoteActivity *)monitor{
    if([monitor refreshAtTime:CCNow()])return @{@"ok":@NO,@"code":@"uu-remote",@"message":@"uu"};
    if(self.failApply)return @{@"ok":@NO,@"message":@"mock-apply-failed"};
    self.applyCalls++;
    self.lastMode=mode;
    self.lastPointSize=pointSize;
    self.lastForcedRole=forcedRole;
    self.running=YES;
    self.hasInconsistentSlots=NO;
    return @{@"ok":@YES,@"backend":@"native",@"appliedSlots":@29,@"skipped":@[]};
}
- (BOOL)updateSlotsForForcedRole:(NSString *)forcedRole{
    if(!self.running||self.failUpdateRole)return NO;
    self.updateRoleCalls++;
    self.lastForcedRole=forcedRole;
    if(self.onUpdateForcedRole)self.onUpdateForcedRole(forcedRole);
    return YES;
}
- (NSDictionary *)reapplyIfNeeded{
    self.reapplyCalls++;
    return @{@"ok":@YES,@"reapplied":@YES};
}
- (NSDictionary *)restore{
    self.restoreCalls++;
    if(self.failRestore)return @{@"ok":@NO,@"message":@"mock-restore-failed"};
    self.running=NO;
    self.hasInconsistentSlots=NO;
    self.lastForcedRole=nil;
    return @{@"ok":@YES};
}
@end

// Production CCNativeEngine subclass overriding ONLY raw OS boundaries (NEVER querySlotState:)
// so real production querySlotState:, cc_restore_transaction, and updateSlotsForForcedRole: execute verbatim.
@interface FaultNativeEngine : CCNativeEngine
@property(nonatomic,strong) NSDictionary *fakeJournal;
@property(nonatomic,strong) NSDictionary *fakeManifest;
@property(nonatomic,copy) NSString *fakeSession;
@property(nonatomic) CGError fakeDataSizeErr;
@property(nonatomic) size_t fakeDataSizeVal;
@property(nonatomic) CGError fakeGlobalRemoveErr;
@property(nonatomic) CGError fakeLocalRemoveErr;
@property(nonatomic) NSUInteger clearJournalCalls,globalRemoveCalls,localRemoveCalls,registerCalls;
@property(nonatomic,strong) NSMutableDictionary<NSString *,NSString *> *slotPayloads;
@property(nonatomic,copy) BOOL (^onRegisterEntry)(NSDictionary *entry);
@end
@implementation FaultNativeEngine
- (instancetype)init{
    self=[super init];
    if(self){_slotPayloads=[NSMutableDictionary dictionary];}
    return self;
}
- (BOOL)available{return YES;}
- (BOOL)isConsoleSession{return YES;}
- (void)showArrow{}
- (NSDictionary *)readJournal:(NSError **)error{(void)error;return self.fakeJournal;}
- (BOOL)writeJournal:(NSDictionary *)journal error:(NSError **)error{(void)error;self.fakeJournal=journal;return YES;}
- (BOOL)clearJournal:(NSError **)error{(void)error;self.clearJournalCalls++;self.fakeJournal=nil;return YES;}
- (NSString *)sessionIdentity:(NSError **)error{(void)error;return self.fakeSession?:@"session-A";}
- (NSDictionary *)loadManifest:(NSError **)error{(void)error;return self.fakeManifest;}
- (CGError)queryRegisteredSlotDataSize:(NSString *)identifier size:(size_t *)outSize{
    (void)identifier;
    if(outSize)*outSize=self.fakeDataSizeVal;
    return self.fakeDataSizeErr;
}
- (CGError)removeRegisteredSlot:(NSString *)identifier globally:(BOOL)globally{
    (void)identifier;
    if(globally){self.globalRemoveCalls++;return self.fakeGlobalRemoveErr;}
    self.localRemoveCalls++;
    return self.fakeLocalRemoveErr;
}
- (NSDictionary *)encodePayloadForRole:(NSDictionary *)role mode:(NSString *)mode pointSize:(NSInteger)pointSize error:(NSError **)error{
    (void)mode;(void)error;
    NSString *rid=role[@"id"]?:@"normal";
    NSData *tag=[rid dataUsingEncoding:NSUTF8StringEncoding];
    return @{@"width":@(pointSize),@"height":@(pointSize),@"x":@4,@"y":@4,
             @"frames":@1,@"seconds":@(1.0/30.0),@"images":@[tag],@"pixelHashes":@[rid],@"tagRole":rid};
}
- (BOOL)registerEntry:(NSDictionary *)entry allowRetryRemove:(BOOL)allowRetry{
    (void)allowRetry;
    self.registerCalls++;
    if(self.onRegisterEntry&&!self.onRegisterEntry(entry))return NO;
    NSString *slot=entry[@"id"];
    NSString *tag=entry[@"tagRole"]?:@"unknown";
    if(slot)self.slotPayloads[slot]=tag;
    return YES;
}
@end

static NSString *cursorFingerprint32(NSCursor *c){
    CGImageRef im=[c.image CGImageForProposedRect:NULL context:nil hints:nil];
    if(!im)return nil;
    NSMutableData *buf=[NSMutableData dataWithLength:32*32*4];
    CGColorSpaceRef cs=CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx=CGBitmapContextCreate(buf.mutableBytes,32,32,8,32*4,cs,(CGBitmapInfo)(kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big));
    CGColorSpaceRelease(cs);
    CGContextSetInterpolationQuality(ctx,kCGInterpolationMedium);
    CGContextDrawImage(ctx,CGRectMake(0,0,32,32),im);
    CGContextRelease(ctx);
    return CCSHA256(buf);
}
static NSCursor *makeSyntheticCursor(uint8_t r,uint8_t g,uint8_t b,uint8_t tag){
    uint8_t px[32*32*4];
    for(int i=0;i<32*32;i++){
        px[i*4+0]=(i==0)?tag:r;
        px[i*4+1]=(i==1)?(uint8_t)(tag^0x5A):g;
        px[i*4+2]=(i==2)?(uint8_t)(tag+33):b;
        px[i*4+3]=255;
    }
    CGColorSpaceRef cs=CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx=CGBitmapContextCreate(px,32,32,8,32*4,cs,(CGBitmapInfo)(kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big));
    CGColorSpaceRelease(cs);
    CGImageRef im=CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    NSImage *nsim=[[NSImage alloc]initWithCGImage:im size:NSMakeSize(32,32)];
    CGImageRelease(im);
    return [[NSCursor alloc]initWithImage:nsim hotSpot:NSMakePoint(4,4)];
}

// Fully isolated production-tick harness for Route 2B offline regression testing.
@interface OfflineRoute2BSkin : CCSkinEngine
@property BOOL fakeBackgroundOK;
@property BOOL fakeBackgroundDisableOK;
@property BOOL fakeSecureInput;
@property BOOL fakeActivateOK;
@property BOOL fakeDropSeedAdvance;
@property BOOL fakeAsyncSeedCommit;
@property double fakeAsyncCommitAt;
@property int fakeSeed;
@property NSPoint fakeMouseLocation;
@property NSUInteger bgEnableCalls,bgDisableCalls,activateCalls,removeCalls,restoreArrowCalls,cursorReadCalls,ensureRegisterCalls,slotUpdateCalls,instantSlotUpdateCalls;
@property(nonatomic,copy) NSString *lastActivatedFrameName,*activeDisplayedSlot;
@property(nonatomic,strong) NSCursor *fakeObservedCursor;
@property(nonatomic,strong) NSDictionary *fakeManifest;
@property(nonatomic,strong) NSSet<NSString *> *failingSlots;
@property(nonatomic,copy) void (^onSlotUpdate)(NSString *slotName);
@property(nonatomic,copy) void (^onEnsureFrameImages)(NSString *rid);
@property(nonatomic,copy) void (^onIndexSlotTemplates)(void);
@property(nonatomic,strong) NSMutableSet<NSString *> *livePrivateNames;
@property(nonatomic,strong) NSMutableDictionary<NSString *,NSCursor *> *frameCursors;
@property(nonatomic,strong) NSMutableDictionary<NSString *,NSCursor *> *slotCursors;
@end
@implementation OfflineRoute2BSkin
- (BOOL)available{return YES;}
- (BOOL)isConsoleSession{return YES;}
- (NSDictionary *)loadManifest:(NSError **)error{
    if(self.fakeManifest)return self.fakeManifest;
    return [super loadManifest:error];
}
- (void)loadTemplates:(NSArray *)roles{
    if(self.fakeManifest){
        [[self valueForKey:@"templates"] removeAllObjects];
        [[self valueForKey:@"installedSlotTemplateSlots"] removeAllObjects];
        [self setValue:@NO forKey:@"hasIndexedAutoSlotTemplates"];
        return;
    }
    [super loadTemplates:roles];
}
- (void)indexInstalledSlotTemplates:(NSArray *)roles{
    if(self.fakeManifest){
        if(self.onIndexSlotTemplates)self.onIndexSlotTemplates();
        return;
    }
    [super indexInstalledSlotTemplates:roles];
}
- (instancetype)initWithRemoteActivity:(CCRemoteActivity *)remote nativeEngine:(CCNativeEngine *)native{
    self=[super initWithRemoteActivity:remote nativeEngine:native];
    if(self){
        self.fakeBackgroundOK=YES;
        self.fakeBackgroundDisableOK=YES;
        self.fakeActivateOK=YES;
        self.fakeSeed=100;
        self.fakeMouseLocation=NSMakePoint(400,400);
        self.fakeObservedCursor=NSCursor.arrowCursor;
        self.livePrivateNames=[NSMutableSet set];
        self.frameCursors=[NSMutableDictionary dictionary];
        self.slotCursors=[NSMutableDictionary dictionary];
    }
    return self;
}
- (BOOL)applyBackgroundCursor:(BOOL)enabled{
    if(enabled){if(!self.fakeBackgroundOK)return NO; self.bgEnableCalls++; return YES;}
    if(!self.fakeBackgroundDisableOK){[self setValue:@(kCGErrorCannotComplete) forKey:@"lastBgError"];return NO;}
    self.bgDisableCalls++;
    if([self.frameCursors.allValues containsObject:self.fakeObservedCursor])self.fakeObservedCursor=NSCursor.arrowCursor;
    return YES;
}
- (BOOL)isSystemCursorVisible{return YES;}
- (BOOL)isSecureInputEnabled{return self.fakeSecureInput;}
- (int)currentCursorSeed{
    if(self.fakeAsyncCommitAt>0&&CCNow()>=self.fakeAsyncCommitAt){
        self.fakeAsyncCommitAt=0;
        self.fakeSeed++;
    }
    return self.fakeSeed;
}
- (NSPoint)currentMouseLocation{return self.fakeMouseLocation;}
- (NSCursor *)currentSystemCursorObject{self.cursorReadCalls++;return self.fakeObservedCursor?:NSCursor.arrowCursor;}
- (BOOL)registerPrivateCursorNamed:(NSString *)name size:(CGSize)size hotSpot:(CGPoint)hot image1x:(CGImageRef)img1x image2x:(CGImageRef)img2x{
    (void)size;(void)hot;(void)img1x;(void)img2x;
    [self.livePrivateNames addObject:name];
    return YES;
}
- (BOOL)activateRegisteredCursorNamed:(NSString *)name{
    self.activateCalls++;
    if(!self.fakeActivateOK||![self.livePrivateNames containsObject:name])return NO;
    self.lastActivatedFrameName=name;
    if(!self.fakeDropSeedAdvance){
        if(self.fakeAsyncSeedCommit)self.fakeAsyncCommitAt=CCNow()+0.002;
        else self.fakeSeed++;
        if(self.frameCursors[name])self.fakeObservedCursor=self.frameCursors[name];
    }
    return YES;
}
- (void)removePrivateCursorNamed:(NSString *)name{
    self.removeCalls++;
    [self.livePrivateNames removeObject:name];
    [self.frameCursors removeObjectForKey:name];
}
- (void)restoreSystemArrowCursor{
    self.restoreArrowCalls++;
    self.fakeObservedCursor=NSCursor.arrowCursor;
}
- (BOOL)updateSystemSlotNamed:(NSString *)name size:(CGSize)size hotSpot:(CGPoint)hot image1x:(CGImageRef)img1x image2x:(CGImageRef)img2x instantly:(BOOL)instantly{
    (void)img1x;
    self.slotUpdateCalls++;
    if(instantly)self.instantSlotUpdateCalls++;
    if(self.failingSlots&&[self.failingSlots containsObject:name])return NO;
    if(!img2x)return NO;
    NSImage *nsim=[[NSImage alloc]initWithCGImage:img2x size:size];
    NSCursor *updated=[[NSCursor alloc]initWithImage:nsim hotSpot:hot];
    self.slotCursors[name]=updated;
    // Faithful macOS 27.0.1 SkyLight CASE1..CASE5 physics:
    // - instantly=NO updates global slot table only (seed delta=0, no live repaint).
    // - instantly=YES with bg=1 and DIFFERENT pixels repaints live cursor (seed delta=+1, outSeed=newSeed).
    // - instantly=YES with bg=1 and IDENTICAL pixels deduplicates repaint (seed delta=0, outSeed=curSeed).
    // - instantly=YES with bg=0 or silent drop leaves screen frozen (seed delta=0, outSeed=0xAAAAAAAA).
    BOOL bgEnabled=[[self valueForKey:@"backgroundEnabled"] boolValue];
    if(instantly){
        if(bgEnabled&&!self.fakeDropSeedAdvance){
            NSString *oldH=self.fakeObservedCursor?cursorFingerprint32(self.fakeObservedCursor):nil;
            NSString *newH=cursorFingerprint32(updated);
            if(oldH&&newH&&[oldH isEqual:newH]){
                [self setValue:@(self.fakeSeed) forKey:@"lastSetOutSeed"];
            }else{
                self.fakeSeed++;
                [self setValue:@(self.fakeSeed) forKey:@"lastSetOutSeed"];
                self.fakeObservedCursor=updated;
            }
        }else{
            [self setValue:@(-1431655766) forKey:@"lastSetOutSeed"];
        }
    }
    if(self.onSlotUpdate)self.onSlotUpdate(name);
    return YES;
}
- (BOOL)ensureFrameImagesForRole:(NSString *)rid{
    NSMutableDictionary *imgs2Cache=[self valueForKey:@"roleFrameImages2x"];
    if(imgs2Cache[rid])return YES;
    NSDictionary *roles=[self valueForKey:@"roles"];
    NSDictionary *role=roles[rid];
    if(!role)return NO;
    if(self.onEnsureFrameImages)self.onEnsureFrameImages(rid);
    NSString *mode=[self valueForKey:@"mode"]?:@"full";
    NSUInteger count=[role[@"variants"][mode][@"frames"] unsignedIntegerValue];
    if(count<1)count=1;
    NSUInteger roleIdx=[[self valueForKey:@"roleIndices"][rid] unsignedIntegerValue];
    NSMutableArray *imgs1=[NSMutableArray arrayWithCapacity:count];
    NSMutableArray *imgs2=[NSMutableArray arrayWithCapacity:count];
    NSMutableArray *hashes=[NSMutableArray arrayWithCapacity:count];
    NSMutableArray *hashes1=[NSMutableArray arrayWithCapacity:count];
    NSMutableDictionary *ownRoles=[self valueForKey:@"ownFrameRoles"];
    NSMutableSet *nonZero=[self valueForKey:@"ownNonZeroFrameHashes"];
    for(NSUInteger i=0;i<count;i++){
        NSCursor *fc=makeSyntheticCursor((uint8_t)(20+roleIdx*40),(uint8_t)(30+(i%200)),(uint8_t)(180-(roleIdx*30)),(uint8_t)(i&0xFF));
        CGImageRef im=[fc.image CGImageForProposedRect:NULL context:nil hints:nil];
        [imgs1 addObject:(__bridge id)im];
        [imgs2 addObject:(__bridge id)im];
        NSString *name=[NSString stringWithFormat:@"org.local.CatCursorSafe.f.%lu.%lu",(unsigned long)roleIdx,(unsigned long)i];
        self.frameCursors[name]=fc;
        NSString *h=cursorFingerprint32(fc);
        [hashes addObject:h];
        [hashes1 addObject:h];
        ownRoles[h]=rid;
        if(i>0)[nonZero addObject:h];
    }
    [self valueForKey:@"roleFrameImages1x"][rid]=imgs1;
    imgs2Cache[rid]=imgs2;
    [self valueForKey:@"roleFrameHashes"][rid]=hashes;
    [self valueForKey:@"roleFrameHashes1x"][rid]=hashes1;
    return YES;
}
- (NSArray<NSString *> *)ensureFramesRegisteredForRole:(NSString *)rid{
    NSMutableDictionary *cache=[self valueForKey:@"roleFrameNames"];
    if(cache[rid])return cache[rid];
    if(![self ensureFrameImagesForRole:rid])return nil;
    self.ensureRegisterCalls++;
    NSArray *imgs2=[self valueForKey:@"roleFrameImages2x"][rid];
    NSUInteger count=imgs2.count;
    NSUInteger roleIdx=[[self valueForKey:@"roleIndices"][rid] unsignedIntegerValue];
    NSMutableArray *names=[NSMutableArray arrayWithCapacity:count];
    NSMutableArray *regList=[self valueForKey:@"registeredPrivateNames"];
    for(NSUInteger i=0;i<count;i++){
        NSString *name=[NSString stringWithFormat:@"org.local.CatCursorSafe.f.%lu.%lu",(unsigned long)roleIdx,(unsigned long)i];
        [self registerPrivateCursorNamed:name size:CGSizeMake(40,40) hotSpot:CGPointMake(4,4) image1x:NULL image2x:NULL];
        [names addObject:name];
        [regList addObject:name];
    }
    cache[rid]=names;
    return names;
}
@end
static void checkShake(void){
    for(int axis=0;axis<3;axis++){
        CCShake s={0};int hits=0;
        for(int i=0;i<32;i++){
            double d=(i/8)%2?-6:6;
            if(cc_shake_move(&s,axis==1?0:d,axis==0?0:d,1+i*0.01))hits++;
        }
        assert(hits==1);
    }
    CCShake drift={0},jitter={0},slow={0},jump={0},s={0};
    for(int i=0;i<80;i++){
        double sign=i%2?-1:1;
        assert(!cc_shake_move(&drift,50,0,1+i*0.01));
        assert(!cc_shake_move(&jitter,sign*12,-sign*8,1+i*0.01));
        assert(!cc_shake_move(&slow,sign*60,0,1+i*0.3));
        assert(!cc_shake_move(&jump,sign*900,0,1+i*0.03));
    }
    cc_shake_trigger(&s,2,false);
    assert(cc_shake_level(&s,2)==0&&cc_shake_level(&s,2.1)==1);
    cc_shake_trigger(&s,2.3,false);
    assert(cc_shake_level(&s,2.7)==1);
    double shrinking=cc_shake_level(&s,2.84);
    assert(shrinking>0&&shrinking<1);
    cc_shake_trigger(&s,2.84,false);
    assert(cc_shake_level(&s,2.84)==shrinking&&cc_shake_level(&s,3.55)==0);
    cc_shake_trigger(&s,4,true);
    assert(cc_shake_level(&s,4)==1&&cc_shake_level(&s,4.45)==0);
    puts("PASS shake math");
}
static void checkReconnect(void){
    FixtureSamples *monitor=[FixtureSamples new];
    monitor.value=@NO;assert(![monitor refreshAtTime:0]);
    monitor.value=@YES;assert([monitor refreshAtTime:1]);
    monitor.value=@NO;assert([monitor refreshAtTime:2]);
    assert([monitor refreshAtTime:5]);
    monitor.value=@YES;assert([monitor refreshAtTime:6]);
    monitor.value=@NO;assert([monitor refreshAtTime:7]);
    monitor.value=nil;assert([monitor refreshAtTime:12]);
    monitor.value=@NO;assert([monitor refreshAtTime:13]);
    assert([monitor refreshAtTime:17.99]);
    assert(![monitor refreshAtTime:18]);
    [monitor invalidate];
    monitor.value=nil;assert([monitor refreshAtTime:19]);
    [monitor invalidate];
    puts("PASS UU controller switches, unavailable samples and 5s stable release");
}
static OfflineRoute2BSkin *makeOfflineRoute2B(FixtureRemote *remote,MockNativeBase *base){
    OfflineRoute2BSkin *skin=[[OfflineRoute2BSkin alloc]initWithRemoteActivity:remote nativeEngine:base];
    NSDictionary *roles=@{
        @"normal":@{@"id":@"normal",@"hotspotX":@0.1,@"hotspotY":@0.1,
                    @"variants":@{@"full":@{@"frames":@206,@"secondsPerFrame":@(1.0/30.0)},
                                  @"static":@{@"frames":@1,@"secondsPerFrame":@(1.0/30.0)}}},
        @"text":@{@"id":@"text",@"hotspotX":@0.5,@"hotspotY":@0.5,
                  @"variants":@{@"full":@{@"frames":@12,@"secondsPerFrame":@(1.0/30.0)},
                                @"static":@{@"frames":@1,@"secondsPerFrame":@(1.0/30.0)}}},
        @"link":@{@"id":@"link",@"hotspotX":@0.2,@"hotspotY":@0.1,
                  @"variants":@{@"full":@{@"frames":@18,@"secondsPerFrame":@(1.0/30.0)},
                                @"static":@{@"frames":@1,@"secondsPerFrame":@(1.0/30.0)}}},
        @"precision":@{@"id":@"precision",@"hotspotX":@0.5,@"hotspotY":@0.5,
                       @"variants":@{@"full":@{@"frames":@1,@"secondsPerFrame":@(1.0/30.0)},
                                     @"static":@{@"frames":@1,@"secondsPerFrame":@(1.0/30.0)}}}
    };
    NSDictionary *indices=@{@"normal":@0,@"text":@1,@"link":@2,@"precision":@3};
    [base applyMode:@"static" pointSize:40 forcedRole:nil monitor:remote];
    [skin setValue:@YES forKey:@"nativeBaseNeedsRestore"];
    [skin setValue:roles forKey:@"roles"];
    [skin setValue:indices forKey:@"roleIndices"];
    [skin setValue:@"full" forKey:@"mode"];
    [skin setValue:@40 forKey:@"pointSize"];
    [skin setValue:@"normal" forKey:@"role"];
    [skin setValue:@(-1) forKey:@"frame"];
    [skin setValue:@YES forKey:@"running"];
    [skin setValue:@YES forKey:@"needsBackgroundRefresh"];
    NSMutableDictionary *tpl=[skin valueForKey:@"templates"];
    tpl[cursorFingerprint32(NSCursor.arrowCursor)]=@"normal";
    tpl[cursorFingerprint32(NSCursor.IBeamCursor)]=@"text";
    tpl[cursorFingerprint32(NSCursor.pointingHandCursor)]=@"link";
    tpl[cursorFingerprint32(NSCursor.crosshairCursor)]=@"precision";
    // Reset frame clock AFTER template hashing finishes so cold-start hashing (>33ms) never flakes frame-0 check.
    [skin setValue:@(CCNow()) forKey:@"started"];
    return skin;
}
static void checkRoute2BOffline(void){
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    [NSApp finishLaunching];

    FixtureRemote *remote=[FixtureRemote new];
    MockNativeBase *base=[MockNativeBase new];
    OfflineRoute2BSkin *skin=makeOfflineRoute2B(remote,base);

    @try {
        // 1. 30 fps wall-clock streaming: zero overlay window, zero hidden system cursor, advances frames
        [skin setValue:@(CCNow()) forKey:@"started"];
        [skin tick];
        NSDictionary *st=skin.status;
        assert([st[@"engineMode"] isEqual:@"system-cursor-30fps"]);
        assert([st[@"running"] boolValue]&&![st[@"windowVisible"] boolValue]&&![st[@"hiddenByUs"] boolValue]);
        assert([st[@"systemCursorVisible"] boolValue]&&[st[@"streamActive"] boolValue]&&[st[@"nativeBaseRunning"] boolValue]);
        assert([st[@"registeredPrivateCount"] unsignedIntegerValue]==206);
        assert([skin.lastActivatedFrameName isEqual:@"org.local.CatCursorSafe.f.0.0"]);
        assert([skin pollMilliseconds]>=1&&[skin pollMilliseconds]<=34);
        // Advance wall clock by 2 frames (~70ms) -> streams frame 2 cleanly
        [skin setValue:@(CCNow()-0.070) forKey:@"started"];
        [skin tick];
        assert([skin.status[@"frame"] integerValue]==2);
        assert([skin.lastActivatedFrameName isEqual:@"org.local.CatCursorSafe.f.0.2"]);
        assert([skin.status[@"renderedFrames"] unsignedIntegerValue]==2);
        puts("PASS Route 2B 30fps private-frame stream (zero overlay, zero hide, 206 frames)");

        // 2. Auto-role switch via unique base templates + 30Hz recognition cap under seed storm
        usleep(36000);
        skin.fakeObservedCursor=NSCursor.IBeamCursor;
        skin.fakeSeed+=1;
        [skin tick];
        assert([skin.status[@"role"] isEqual:@"text"]&&[skin.status[@"recognized"] boolValue]);
        assert([skin.lastActivatedFrameName hasPrefix:@"org.local.CatCursorSafe.f.1."]);
        NSUInteger readsBefore=skin.cursorReadCalls, pushesBefore=skin.activateCalls;
        for(int i=0;i<15;i++){skin.fakeSeed++;[skin tick];} // 15x seed storm in <33ms
        assert(skin.cursorReadCalls==readsBefore&&skin.activateCalls==pushesBefore); // 30Hz cap: 0 redundant reads/pushes & no false backoff!
        assert(![skin.status[@"streamBackedOff"] boolValue]);
        usleep(36000);
        skin.fakeObservedCursor=NSCursor.pointingHandCursor;
        skin.fakeSeed++;
        [skin tick];
        assert(skin.cursorReadCalls==readsBefore+1&&[skin.status[@"role"] isEqual:@"link"]);
        puts("PASS Route 2B auto-role recognition & 30Hz cursor read/push cap");

        // 3. Pinned cat updates nativeBase slots in-place without dropping journal, unpinning restores 17-role base
        NSUInteger upd0=base.updateRoleCalls, app0=base.applyCalls;
        assert([skin selectRole:@"normal"]);
        assert(base.updateRoleCalls==upd0+1&&[base.lastForcedRole isEqual:@"normal"]&&base.applyCalls==app0);
        skin.fakeObservedCursor=NSCursor.IBeamCursor;
        skin.fakeSeed++;
        [skin tick];
        assert([skin.status[@"role"] isEqual:@"normal"]); // Pinned role stays locked!
        assert([skin selectRole:@"auto"]);
        assert(base.updateRoleCalls==upd0+2&&base.lastForcedRole==nil);
        puts("PASS Route 2B pinned cat in-place base update & auto unpin");

        // 4. Static 1-frame role -> 0 switches/s, pollMilliseconds=250 (<=4 wakes/s), instant wake on seed change
        usleep(36000);
        skin.fakeObservedCursor=NSCursor.crosshairCursor;
        skin.fakeSeed++;
        [skin tick];
        assert([skin.status[@"role"] isEqual:@"precision"]&&[skin pollMilliseconds]==250);
        NSUInteger sw0=skin.activateCalls;
        [skin tick]; [skin tick]; [skin tick];
        assert(skin.activateCalls==sw0); // Zero redundant switches on 1-frame role!
        // Pointer monitor posts wake immediately when seed changes while sleeping at 250ms
        [skin setValue:@NO forKey:@"wakePosted"];
        skin.fakeSeed++;
        [skin handlePointerEvent];
        assert([[skin valueForKey:@"wakePosted"] boolValue]);
        usleep(36000);
        skin.fakeObservedCursor=NSCursor.arrowCursor;
        [skin tick];
        assert([skin.status[@"role"] isEqual:@"normal"]);
        puts("PASS Route 2B 1-frame static idle (0 switches/s, 250ms quiet, <1ms seed wakeup)");

        // 5. UU Remote + Skydive overlap: atomic nativeBase restore + private cleanup; auto resume after UU!
        NSUInteger rest0=base.restoreCalls, applyBeforeUU=base.applyCalls;
        remote.active=YES;
        [skin tick];
        assert([skin.status[@"yielding"] boolValue]&&[skin.status[@"yieldReason"] isEqual:@"uu-remote"]);
        assert(!base.running&&base.restoreCalls==rest0+1);
        assert(skin.livePrivateNames.count==0&&[skin.status[@"registeredPrivateCount"] unsignedIntegerValue]==0);
        assert(![skin.status[@"backgroundEnabled"] boolValue]&&[skin pollMilliseconds]==250);
        remote.active=NO;
        [skin setValue:@(CCNow()-1.0) forKey:@"yieldUntil"];
        [skin tick];
        assert(![skin.status[@"yielding"] boolValue]&&base.running&&base.applyCalls==applyBeforeUU+1);
        assert([skin.status[@"streamActive"] boolValue]&&[skin.status[@"role"] isEqual:@"normal"]);
        puts("PASS Route 2B UU yield atomic restore, private cleanup, and automatic resume");

        // 6. Manual pause persists across UU end & restores nativeBase cleanly; resume restarts 30fps stream
        NSUInteger restPause=base.restoreCalls;
        NSDictionary *pr=[skin applyPaused:YES];
        assert([pr[@"ok"] boolValue]&&[pr[@"paused"] boolValue]&&!base.running&&base.restoreCalls==restPause+1);
        assert(skin.livePrivateNames.count==0&&[skin pollMilliseconds]==250);
        remote.active=YES; [skin tick];
        remote.active=NO; [skin tick];
        assert(skin.paused&&!base.running); // Manual pause stays paused!
        NSDictionary *rr=[skin applyPaused:NO];
        assert([rr[@"ok"] boolValue]&&![rr[@"paused"] boolValue]&&base.running&&[skin.status[@"streamActive"] boolValue]);
        puts("PASS Route 2B manual pause atomic restore, persistence across UU, and resume");

        // 7. Secure Input (+ P2 wake reapply retention) & Touch ID / SecurityAgent stationary anti-fight (ATTACK_2C)
        skin.fakeSecureInput=YES;
        [skin tick];
        assert([skin.status[@"yielding"] boolValue]&&[skin.status[@"yieldReason"] isEqual:@"secure-input"]);
        assert(![skin.status[@"backgroundEnabled"] boolValue]&&[skin.status[@"systemCursorVisible"] boolValue]);
        // [P2] Wake during secure-input must preserve needsNativeReapply until secure-input ends!
        NSUInteger reappBeforeWake=base.reapplyCalls;
        [skin workspaceContextChanged:[NSNotification notificationWithName:NSWorkspaceDidWakeNotification object:nil]];
        skin.fakeSecureInput=NO;
        [skin setValue:@(CCNow()-1.0) forKey:@"yieldUntil"];
        [skin tick];
        assert(![skin.status[@"yielding"] boolValue]&&[skin.status[@"streamActive"] boolValue]);
        assert(base.reapplyCalls==reappBeforeWake+1);
        // Silent OS seed drop (SecurityAgent ignoring background set) -> backs off cleanly after 2 dropped async commits (>=15ms)
        skin.fakeDropSeedAdvance=YES;
        [skin setValue:@(CCNow()-0.15) forKey:@"started"];
        [skin tick]; // push #1 (pendingCommit=YES)
        usleep(20000);
        [skin setValue:@(CCNow()-0.25) forKey:@"started"];
        [skin tick]; // drop #1 detected (>=15ms), push #2 (pendingCommit=YES)
        usleep(20000);
        [skin setValue:@(CCNow()-0.35) forKey:@"started"];
        [skin tick]; // drop #2 detected (>=15ms) -> backoff!
        assert([skin.status[@"streamBackedOff"] boolValue]&&![skin.status[@"streamActive"] boolValue]&&[skin.status[@"systemCursorVisible"] boolValue]);
        skin.fakeDropSeedAdvance=NO;
        [skin setValue:@(CCNow()-1.0) forKey:@"streamBackoffUntil"];
        [skin tick]; [skin tick];
        assert([skin.status[@"streamActive"] boolValue]);
        // [ATTACK_2C] Completely stationary mouse under external security-layer reclaim across 3 consecutive ~35ms frames -> backs off cleanly!
        [skin setValue:@(CCNow()) forKey:@"started"];
        [skin setValue:@0 forKey:@"frame"];
        skin.fakeMouseLocation=NSMakePoint(420,420);
        // Push one clean frame at fixed coordinate so lastPushMouseLocation=(420,420) and pointerEventSincePush=NO
        usleep(35000);
        [skin tick];
        assert([skin.status[@"streamActive"] boolValue]);
        for(int i=0;i<3;i++){
            // External security layer reclaims cursor while pointer is completely stationary (no handlePointerEvent, same coords)
            skin.fakeObservedCursor=NSCursor.arrowCursor;
            skin.fakeSeed++;
            usleep(35000);
            [skin tick];
            if(i<2)assert(![skin.status[@"streamBackedOff"] boolValue]&&[skin.status[@"streamActive"] boolValue]);
        }
        assert([skin.status[@"streamBackedOff"] boolValue]&&![skin.status[@"streamActive"] boolValue]);
        // [P1-2] Backoff expiry immediately re-reads current cursor role on the very first tick!
        skin.fakeObservedCursor=NSCursor.pointingHandCursor;
        [skin setValue:@(CCNow()-1.0) forKey:@"streamBackoffUntil"];
        [skin tick];
        assert(![skin.status[@"streamBackedOff"] boolValue]&&[skin.status[@"streamActive"] boolValue]);
        assert([skin.status[@"role"] isEqual:@"link"]&&[skin.status[@"recognized"] boolValue]);
        puts("PASS Route 2B secure-input wake reapply, ATTACK_2C stationary anti-fight & P1-2 role refresh");

        // 8. [P0-1] R4 Audit 5-step self-detection loop regression + Shake-to-Locate self-frame seed bump
        usleep(36000);
        skin.fakeObservedCursor=NSCursor.IBeamCursor;
        skin.fakeSeed++;
        [skin tick]; // Step 1: entered text frame 0
        assert([skin.status[@"role"] isEqual:@"text"]&&[skin.status[@"frame"] integerValue]==0&&[skin.status[@"recognized"] boolValue]);
        [skin setValue:@(CCNow()-0.036) forKey:@"started"];
        [skin setValue:@(CCNow()-0.036) forKey:@"lastPushAt"];
        [skin setValue:@(CCNow()-0.036) forKey:@"lastRecognition"];
        [skin tick]; // Step 2: pushed text frame 1 (fakeObservedCursor is now text frame 1!)
        assert([skin.status[@"role"] isEqual:@"text"]&&[skin.status[@"frame"] integerValue]==1&&[skin.status[@"recognized"] boolValue]);
        // Step 3: editor re-sets IBeam mid-frame (<16ms after frame 1 push)
        skin.fakeObservedCursor=NSCursor.IBeamCursor;
        skin.fakeSeed++;
        [skin tick];
        assert([skin.status[@"role"] isEqual:@"text"]&&[skin.status[@"frame"] integerValue]==1&&[skin.status[@"recognized"] boolValue]);
        // Step 4: frame 2 pushed -> clears any pending retry timers & updates fakeObservedCursor to text frame 2
        [skin setValue:@(CCNow()-0.070) forKey:@"started"];
        [skin tick];
        assert([skin.status[@"role"] isEqual:@"text"]&&[skin.status[@"frame"] integerValue]==2&&[skin.status[@"recognized"] boolValue]);
        assert([[skin valueForKey:@"recognitionRetryAt"] doubleValue]==0&&[[skin valueForKey:@"pushRetryAt"] doubleValue]==0);
        // Step 5: subsequent tick past old retry window must NOT fall back to normal
        usleep(36000);
        [skin tick];
        assert([skin.status[@"role"] isEqual:@"text"]&&[skin.status[@"recognized"] boolValue]);
        // Step 6: Shake-to-Locate / DPI seed bump while OUR OWN text frame 2 is on screen -> ownFrameRoles preserves role=text!
        skin.fakeSeed++;
        [skin setValue:@(CCNow()-0.04) forKey:@"lastRecognition"];
        [skin tick];
        assert([skin.status[@"role"] isEqual:@"text"]&&[skin.status[@"recognized"] boolValue]);
        puts("PASS Route 2B P0-1 self-detection loop guard & ownFrameRoles recognition");

        // 9. [P0-2] R5 Audit ATTACK_2A/2B/2D/2E: real handlePointerEvent + real wall-clock pacing (zero KVC timestamp faking)
        // [ATTACK_2A] 125 Hz IBeam drag (16 steps @ 8ms = ~128ms) -> 0 false freezes!
        for(int step=0;step<16;step++){
            usleep(8000);
            skin.fakeMouseLocation=NSMakePoint(450+step*2,420);
            skin.fakeObservedCursor=NSCursor.IBeamCursor;
            skin.fakeSeed++;
            [skin handlePointerEvent];
            [skin tick];
            assert(![skin.status[@"streamBackedOff"] boolValue]&&[skin.status[@"streamActive"] boolValue]);
            assert([skin.status[@"role"] isEqual:@"text"]);
        }
        // [ATTACK_2B] 30 Hz out-of-phase custom web CSS cursor (offset 9ms after each push, 6 cycles) -> 0 false freezes!
        NSCursor *customWebCursor=makeSyntheticCursor(0x55,0xAA,0x33,0x77);
        for(int cycle=0;cycle<6;cycle++){
            usleep(9000);
            skin.fakeMouseLocation=NSMakePoint(500+cycle*4,430);
            skin.fakeObservedCursor=customWebCursor;
            skin.fakeSeed++;
            [skin handlePointerEvent];
            [skin tick];
            assert(![skin.status[@"streamBackedOff"] boolValue]&&[skin.status[@"streamActive"] boolValue]);
            usleep(26000);
            [skin tick];
            assert(![skin.status[@"streamBackedOff"] boolValue]&&[skin.status[@"streamActive"] boolValue]);
        }
        // [ATTACK_2D] 125 Hz 1-frame static role (precision, 16 steps @ 8ms) -> 0 false freezes!
        usleep(35000);
        skin.fakeMouseLocation=NSMakePoint(540,440);
        skin.fakeObservedCursor=NSCursor.crosshairCursor;
        skin.fakeSeed++;
        [skin handlePointerEvent];
        [skin tick];
        assert([skin.status[@"role"] isEqual:@"precision"]);
        for(int step=0;step<16;step++){
            usleep(8000);
            skin.fakeMouseLocation=NSMakePoint(542+step*2,440);
            skin.fakeObservedCursor=NSCursor.crosshairCursor;
            skin.fakeSeed++;
            [skin handlePointerEvent];
            [skin tick];
            assert(![skin.status[@"streamBackedOff"] boolValue]&&[skin.status[@"streamActive"] boolValue]);
        }
        // [ATTACK_2E] 125 Hz pinned cat mode (16 steps @ 8ms) -> 0 false freezes!
        assert([skin selectRole:@"normal"]);
        for(int step=0;step<16;step++){
            usleep(8000);
            skin.fakeMouseLocation=NSMakePoint(580+step*2,440);
            skin.fakeObservedCursor=NSCursor.IBeamCursor;
            skin.fakeSeed++;
            [skin handlePointerEvent];
            [skin tick];
            assert(![skin.status[@"streamBackedOff"] boolValue]&&[skin.status[@"streamActive"] boolValue]);
            assert([skin.status[@"role"] isEqual:@"normal"]);
        }
        assert([skin selectRole:@"auto"]);
        puts("PASS Route 2B P0-2 ATTACK_2A/2B/2D/2E (125Hz drag/static/pinned & 30Hz out-of-phase web = 0 freezes)");

        // 10. [P1-1] Sleep/wake & consecutive activate failures clear stale private pool and auto-rebuild
        [skin setValue:@(CCNow()-0.036) forKey:@"lastPushAt"];
        [skin setValue:@(CCNow()-0.036) forKey:@"lastRecognition"];
        skin.fakeObservedCursor=NSCursor.arrowCursor;
        skin.fakeSeed++;
        [skin tick];
        assert([skin.status[@"role"] isEqual:@"normal"]&&skin.livePrivateNames.count>0);
        NSUInteger regBeforeWake=skin.ensureRegisterCalls;
        [skin workspaceContextChanged:[NSNotification notificationWithName:NSWorkspaceDidWakeNotification object:nil]];
        assert(skin.livePrivateNames.count==0&&[skin.status[@"registeredPrivateCount"] unsignedIntegerValue]==0);
        [skin tick];
        assert(skin.ensureRegisterCalls==regBeforeWake+1&&skin.livePrivateNames.count>0&&[skin.status[@"streamActive"] boolValue]);
        // Simulate WindowServer dropping private cursors (2 consecutive activate failures) -> clears cache & rebuilds
        NSUInteger regBeforeEvict=skin.ensureRegisterCalls;
        skin.fakeActivateOK=NO;
        [skin setValue:@(CCNow()-0.04) forKey:@"started"];
        [skin tick];
        [skin setValue:@(CCNow()-0.08) forKey:@"started"];
        [skin tick];
        assert([skin.status[@"streamBackedOff"] boolValue]&&skin.livePrivateNames.count==0&&[skin.status[@"registeredPrivateCount"] unsignedIntegerValue]==0);
        skin.fakeActivateOK=YES;
        [skin setValue:@(CCNow()-1.0) forKey:@"streamBackoffUntil"];
        [skin tick];
        assert(skin.ensureRegisterCalls==regBeforeEvict+1&&skin.livePrivateNames.count>0&&[skin.status[@"streamActive"] boolValue]);
        puts("PASS Route 2B P1-1 wake & WindowServer eviction private-pool self-healing rebuild");

        // 11. Async macOS 27 CGSSetRegisteredCursor seed commit (~2ms after return):
        //     startup waitForPendingCommitUpToMs settles cleanly, steady 30fps has 0 false overrides & 0 extra cursor reads,
        //     and genuine silent drop still fails startup settle honestly!
        skin.fakeAsyncSeedCommit=YES;
        [skin setValue:@NO forKey:@"hasAppliedFrame"];
        [skin setValue:@(-1) forKey:@"frame"];
        [skin setValue:@(CCNow()) forKey:@"started"];
        [skin tick]; // Returns immediately with pendingCommit=YES & hasAppliedFrame=YES (0ms seed unchanged!)
        assert([skin.status[@"streamActive"] boolValue]&&[[skin valueForKey:@"pendingCommit"] boolValue]);
        assert([skin waitForPendingCommitUpToMs:30]);
        assert(![[skin valueForKey:@"pendingCommit"] boolValue]);
        NSUInteger asyncReads0=skin.cursorReadCalls;
        for(int f=1;f<=4;f++){
            usleep(36000);
            [skin setValue:@(CCNow()-f*0.036) forKey:@"started"];
            [skin tick];
            assert([skin.status[@"streamActive"] boolValue]&&![skin.status[@"streamBackedOff"] boolValue]);
            assert([skin.status[@"frame"] integerValue]==f);
        }
        assert(skin.cursorReadCalls==asyncReads0); // 0 false overrides across 4 async-commit 30fps frames!
        // Genuine silent drop on startup fails waitForPendingCommitUpToMs honestly
        skin.fakeAsyncCommitAt=0;
        skin.fakeDropSeedAdvance=YES;
        [skin setValue:@NO forKey:@"hasAppliedFrame"];
        [skin setValue:@(-1) forKey:@"frame"];
        [skin tick];
        assert([[skin valueForKey:@"pendingCommit"] boolValue]);
        assert(![skin waitForPendingCommitUpToMs:10]);
        skin.fakeDropSeedAdvance=NO;
        skin.fakeAsyncSeedCommit=NO;
        [skin setValue:@NO forKey:@"pendingCommit"];
        [skin setValue:@(CCNow()-0.04) forKey:@"started"];
        [skin tick];
        puts("PASS Route 2B async macOS 27 seed-commit startup settle, 30fps streaming & silent-drop rejection");

        // 12. Built-in screenshot yield & opt-in showInScreenshots
        [skin setValue:@YES forKey:@"externalScreenshot"];
        [skin tick];
        assert([skin.status[@"yielding"] boolValue]&&[skin.status[@"yieldReason"] isEqual:@"screenshot"]&&!base.running);
        skin.showInScreenshots=YES;
        [skin setValue:@(CCNow()-1.0) forKey:@"yieldUntil"];
        [skin tick];
        assert(![skin.status[@"yielding"] boolValue]&&base.running&&[skin.status[@"streamActive"] boolValue]);
        [skin setValue:@NO forKey:@"externalScreenshot"];
        skin.showInScreenshots=NO;
        puts("PASS Route 2B built-in screenshot yield & opt-in retention");

        // 12. Failed nativeBase restore during UU must stop engine honestly (never fake success),
        //     an unstarted skin's restore must NEVER touch an unrelated nativeBase/journal,
        //     and invalid forcedRole rejects cleanly before touching nativeBase.
        MockNativeBase *unrelatedBase=[MockNativeBase new];
        OfflineRoute2BSkin *idleSkin=[[OfflineRoute2BSkin alloc]initWithRemoteActivity:remote nativeEngine:unrelatedBase];
        assert([[idleSkin restore][@"ok"] boolValue]&&unrelatedBase.restoreCalls==0);
        NSDictionary *badRole=[idleSkin applyMode:@"full" pointSize:40 forcedRole:@"nonexistent_role"];
        assert(![badRole[@"ok"] boolValue]&&unrelatedBase.applyCalls==0);
        base.failRestore=YES;
        remote.active=YES;
        [skin tick];
        assert(!skin.running);
        base.failRestore=NO;
        remote.active=NO;
        [skin restore];
        assert(skin.livePrivateNames.count==0&&!base.running);
        puts("PASS Route 2B failed-restore stop, journal isolation, invalid forcedRole & zero-residue cleanup");
    } @finally {
        base.failRestore=NO;
        [skin restore];
    }
}
static void checkDirectSlotZeroFlicker(void){
    FixtureRemote *remote=[FixtureRemote new];
    MockNativeBase *base=[MockNativeBase new];
    base.fakeInstalledSlots=@[
        @"com.apple.coregraphics.ArrowS",
        @"com.apple.coregraphics.IBeamS",
        @"com.apple.cursor.2",
        @"com.apple.cursor.13",
        @"com.apple.cursor.7"
    ];
    OfflineRoute2BSkin *skin=[[OfflineRoute2BSkin alloc]initWithRemoteActivity:remote nativeEngine:base];
    NSDictionary *roles=@{
        @"normal":@{@"id":@"normal",@"hotspotX":@0.1,@"hotspotY":@0.1,
                    @"macIdentifiers":@[@"com.apple.coregraphics.ArrowS"],
                    @"variants":@{@"full":@{@"frames":@206,@"secondsPerFrame":@(1.0/30.0)}}},
        @"text":@{@"id":@"text",@"hotspotX":@0.2,@"hotspotY":@0.3,
                  @"macIdentifiers":@[@"com.apple.coregraphics.IBeamS"],
                  @"variants":@{@"full":@{@"frames":@140,@"secondsPerFrame":@(1.0/30.0)}}},
        @"link":@{@"id":@"link",@"hotspotX":@0.2,@"hotspotY":@0.1,
                  @"macIdentifiers":@[@"com.apple.cursor.2",@"com.apple.cursor.13"],
                  @"variants":@{@"full":@{@"frames":@94,@"secondsPerFrame":@(1.0/30.0)}}},
        @"busy":@{@"id":@"busy",@"hotspotX":@0.5,@"hotspotY":@0.5,
                  @"macIdentifiers":@[@"com.apple.coregraphics.Wait"],
                  @"variants":@{@"full":@{@"frames":@44,@"secondsPerFrame":@(1.0/30.0)}}},
        @"precision":@{@"id":@"precision",@"hotspotX":@0.5,@"hotspotY":@0.5,
                       @"macIdentifiers":@[@"com.apple.cursor.7"],
                       @"variants":@{@"full":@{@"frames":@1,@"secondsPerFrame":@(1.0/30.0)}}}
    };
    NSDictionary *indices=@{@"normal":@0,@"text":@1,@"link":@2,@"busy":@3,@"precision":@4};
    [base applyMode:@"static" pointSize:40 forcedRole:nil monitor:remote];
    [skin setValue:@YES forKey:@"nativeBaseNeedsRestore"];
    [skin setValue:roles forKey:@"roles"];
    [skin setValue:indices forKey:@"roleIndices"];
    [skin setValue:@"full" forKey:@"mode"];
    [skin setValue:@40 forKey:@"pointSize"];
    [skin setValue:@"normal" forKey:@"role"];
    [skin setValue:@(-1) forKey:@"frame"];
    [skin setValue:@(CCNow()) forKey:@"started"];
    [skin setValue:@YES forKey:@"running"];
    [skin rebuildInstalledSlotMap];
    NSMutableDictionary *tpl=[skin valueForKey:@"templates"];
    NSMutableDictionary *instSlots=[skin valueForKey:@"installedSlotTemplateSlots"];
    NSString *hArrow=cursorFingerprint32(NSCursor.arrowCursor);
    NSString *hIBeam=cursorFingerprint32(NSCursor.IBeamCursor);
    NSString *hLink=cursorFingerprint32(NSCursor.pointingHandCursor);
    NSString *hCross=cursorFingerprint32(NSCursor.crosshairCursor);
    tpl[hArrow]=@"normal"; instSlots[hArrow]=[NSMutableSet setWithObject:@"com.apple.coregraphics.ArrowS"];
    tpl[hIBeam]=@"text"; instSlots[hIBeam]=[NSMutableSet setWithObject:@"com.apple.coregraphics.IBeamS"];
    tpl[hLink]=@"link"; instSlots[hLink]=[NSMutableSet setWithArray:@[@"com.apple.cursor.2",@"com.apple.cursor.13"]];
    tpl[hCross]=@"precision"; instSlots[hCross]=[NSMutableSet setWithObject:@"com.apple.cursor.7"];
    [skin setValue:@YES forKey:@"hasIndexedAutoSlotTemplates"];
    skin.slotCursors[@"com.apple.coregraphics.ArrowS"]=NSCursor.arrowCursor;
    skin.slotCursors[@"com.apple.coregraphics.IBeamS"]=NSCursor.IBeamCursor;
    skin.slotCursors[@"com.apple.cursor.2"]=NSCursor.pointingHandCursor;
    skin.slotCursors[@"com.apple.cursor.13"]=NSCursor.pointingHandCursor;
    skin.slotCursors[@"com.apple.cursor.7"]=NSCursor.crosshairCursor;
    skin.activeDisplayedSlot=@"com.apple.coregraphics.ArrowS";
    skin.fakeObservedCursor=skin.slotCursors[@"com.apple.coregraphics.ArrowS"];
    __weak OfflineRoute2BSkin *weakSkin=skin;
    NSArray<NSString *> *installedList=base.fakeInstalledSlots;
    base.onUpdateForcedRole=^(NSString *forcedRole){
        OfflineRoute2BSkin *s=weakSkin; if(!s)return;
        if(forcedRole.length){
            [s ensureFrameImagesForRole:forcedRole];
            NSUInteger rIdx=[[s valueForKey:@"roleIndices"][forcedRole] unsignedIntegerValue];
            NSCursor *f0=s.frameCursors[[NSString stringWithFormat:@"org.local.CatCursorSafe.f.%lu.0",(unsigned long)rIdx]];
            if(f0){
                for(NSString *sn in installedList)s.slotCursors[sn]=f0;
                if(s.activeDisplayedSlot)s.fakeObservedCursor=s.slotCursors[s.activeDisplayedSlot];
            }
        }else{
            s.slotCursors[@"com.apple.coregraphics.ArrowS"]=NSCursor.arrowCursor;
            s.slotCursors[@"com.apple.coregraphics.IBeamS"]=NSCursor.IBeamCursor;
            s.slotCursors[@"com.apple.cursor.2"]=NSCursor.pointingHandCursor;
            s.slotCursors[@"com.apple.cursor.13"]=NSCursor.pointingHandCursor;
            s.slotCursors[@"com.apple.cursor.7"]=NSCursor.crosshairCursor;
            if(s.activeDisplayedSlot)s.fakeObservedCursor=s.slotCursors[s.activeDisplayedSlot];
        }
    };

    @try {
        // 17. M3 Direct active-slot 30fps streaming (with SetsCursorInBackground=YES for live SkyLight repaint):
        //     zero overlay, live stationary progression, and zero 125Hz IBeam Frame-0 strobe!
        [skin tick];
        assert([skin.status[@"directSlotActive"] boolValue]&&[skin.status[@"backgroundEnabled"] boolValue]);
        assert([skin.status[@"registeredPrivateCount"] unsignedIntegerValue]==0);
        // Advance normal to frame 2 so ArrowS holds normal Frame 2 (NOT Frame 0!) AND live screen updates!
        [skin setValue:@(CCNow()-0.070) forKey:@"started"];
        [skin tick];
        assert([skin.status[@"role"] isEqual:@"normal"]&&[skin.status[@"frame"] integerValue]==2);
        NSString *normalFrame2Hash=cursorFingerprint32(skin.slotCursors[@"com.apple.coregraphics.ArrowS"]);
        assert([cursorFingerprint32(skin.fakeObservedCursor) isEqual:normalFrame2Hash]);

        // Enter text (IBeamS)
        usleep(36000);
        skin.activeDisplayedSlot=@"com.apple.coregraphics.IBeamS";
        skin.fakeObservedCursor=skin.slotCursors[@"com.apple.coregraphics.IBeamS"];
        skin.fakeSeed++;
        [skin handlePointerEvent];
        [skin tick];
        assert([skin.status[@"role"] isEqual:@"text"]&&[skin.status[@"directSlotActive"] boolValue]&&[skin.status[@"backgroundEnabled"] boolValue]);
        NSString *textFrame0Hash=cursorFingerprint32(skin.slotCursors[@"com.apple.coregraphics.IBeamS"]);

        // Stationary hover over IBeamS: live screen MUST advance through 3 distinct frames with zero pointer motion!
        NSMutableSet<NSString *> *stationaryHashes=[NSMutableSet set];
        for(int f=1;f<=3;f++){
            [skin setValue:@(CCNow()-(f+0.2)/30.0) forKey:@"started"];
            [skin tick];
            assert([skin.status[@"role"] isEqual:@"text"]&&[skin.status[@"frame"] integerValue]==f);
            NSString *lh=cursorFingerprint32(skin.fakeObservedCursor);
            assert(lh&&![lh isEqual:textFrame0Hash]);
            [stationaryHashes addObject:lh];
        }
        assert(stationaryHashes.count==3);

        // Simulate 125 Hz browser/Electron sweeping across text (32 steps @ 8ms = ~256ms = ~7-8 animation frames):
        // Every 8ms, foreground app calls [NSCursor.IBeamCursor set] -> WindowServer displays IBeamS!
        NSUInteger writesBefore=skin.slotUpdateCalls;
        int frame0Strobes=0;
        NSInteger maxFrameSeen=0;
        for(int step=0;step<32;step++){
            usleep(8000);
            skin.fakeMouseLocation=NSMakePoint(420+step*3,300);
            // Foreground app re-sets IBeam -> WindowServer renders whatever is inside IBeamS!
            skin.fakeObservedCursor=skin.slotCursors[@"com.apple.coregraphics.IBeamS"];
            skin.fakeSeed++;
            [skin handlePointerEvent];
            [skin tick];
            assert([skin.status[@"role"] isEqual:@"text"]&&[skin.status[@"directSlotActive"] boolValue]);
            assert([skin.status[@"backgroundEnabled"] boolValue]&&![skin.status[@"streamBackedOff"] boolValue]);
            NSInteger curF=[skin.status[@"frame"] integerValue];
            if(curF>maxFrameSeen)maxFrameSeen=curF;
            if(maxFrameSeen>=1){
                NSString *curHash=cursorFingerprint32(skin.fakeObservedCursor);
                if([curHash isEqual:textFrame0Hash])frame0Strobes++;
            }
        }
        NSUInteger sweepWrites=skin.slotUpdateCalls-writesBefore;
        assert(maxFrameSeen>=8&&frame0Strobes==0&&sweepWrites<=11);

        // Brief 40ms gap over ArrowS (normal) then back to text -> preserves text animation phase (never resets to Frame 0!)
        // AND verifies ownFrameRoles recognizes ArrowS holding normal Frame 2!
        usleep(36000);
        skin.activeDisplayedSlot=@"com.apple.coregraphics.ArrowS";
        skin.fakeObservedCursor=skin.slotCursors[@"com.apple.coregraphics.ArrowS"];
        assert([cursorFingerprint32(skin.fakeObservedCursor) isEqual:normalFrame2Hash]);
        skin.fakeSeed++;
        [skin handlePointerEvent];
        [skin tick];
        assert([skin.status[@"role"] isEqual:@"normal"]&&[skin.status[@"recognized"] boolValue]);
        usleep(40000);
        skin.activeDisplayedSlot=@"com.apple.coregraphics.IBeamS";
        skin.fakeObservedCursor=skin.slotCursors[@"com.apple.coregraphics.IBeamS"];
        skin.fakeSeed++;
        [skin handlePointerEvent];
        [skin tick];
        assert([skin.status[@"role"] isEqual:@"text"]&&[skin.status[@"frame"] integerValue]>=8);
        puts("PASS Route 2C/M3 direct-slot live progression & 125Hz IBeam sweep (0 Frame-0 strobes, phase preserved)");

        // 18. Seamless Path S <-> Path P switching on custom web cursor & Pinned Cat multi-slot single-instant write
        NSCursor *customWeb=makeSyntheticCursor(0x66,0x99,0x22,0x88);
        usleep(36000);
        skin.activeDisplayedSlot=nil;
        skin.fakeObservedCursor=customWeb;
        skin.fakeSeed++;
        [skin handlePointerEvent];
        [skin tick];
        assert(![skin.status[@"directSlotActive"] boolValue]&&[skin.status[@"backgroundEnabled"] boolValue]&&[skin.status[@"streamActive"] boolValue]);
        // Return to IBeamS -> resumes Path S cleanly while keeping SetsCursorInBackground=YES (zero toggle thrashing!)
        usleep(36000);
        skin.activeDisplayedSlot=@"com.apple.coregraphics.IBeamS";
        skin.fakeObservedCursor=skin.slotCursors[@"com.apple.coregraphics.IBeamS"];
        skin.fakeSeed++;
        [skin handlePointerEvent];
        [skin tick];
        assert([skin.status[@"directSlotActive"] boolValue]&&[skin.status[@"backgroundEnabled"] boolValue]&&[skin.status[@"role"] isEqual:@"text"]);
        // Pinned Single Cat mode uses direct hot slots (ArrowS/IBeamS/cursor.2/cursor.13):
        // Secondary slots pass instantly=NO (delta=0), only final slot passes instantly=YES (total seed delta==+1)!
        assert([skin selectRole:@"normal"]);
        assert([skin.status[@"directSlotActive"] boolValue]&&[skin.status[@"backgroundEnabled"] boolValue]);
        NSUInteger slotsBeforePinFrame=skin.slotUpdateCalls, instBeforePinFrame=skin.instantSlotUpdateCalls;
        int seedBeforePinFrame=skin.fakeSeed;
        [skin setValue:@(CCNow()-0.045) forKey:@"started"];
        [skin tick];
        assert(skin.slotUpdateCalls-slotsBeforePinFrame==4);
        assert(skin.instantSlotUpdateCalls-instBeforePinFrame==1);
        assert(skin.fakeSeed-seedBeforePinFrame==1);
        NSString *pinnedFrame0Hash=cursorFingerprint32(skin.frameCursors[@"org.local.CatCursorSafe.f.0.0"]);
        int pinnedStrobes=0; NSInteger pinnedMaxF=0;
        for(int step=0;step<16;step++){
            usleep(8000);
            skin.fakeMouseLocation=NSMakePoint(500+step*2,310);
            skin.fakeObservedCursor=skin.slotCursors[@"com.apple.coregraphics.IBeamS"];
            skin.fakeSeed++;
            [skin handlePointerEvent];
            [skin tick];
            assert([skin.status[@"role"] isEqual:@"normal"]&&[skin.status[@"directSlotActive"] boolValue]);
            NSInteger curF=[skin.status[@"frame"] integerValue];
            if(curF>pinnedMaxF)pinnedMaxF=curF;
            if(pinnedMaxF>=1&&[cursorFingerprint32(skin.fakeObservedCursor) isEqual:pinnedFrame0Hash])pinnedStrobes++;
        }
        assert(pinnedMaxF>=3&&pinnedStrobes==0);
        assert([skin selectRole:@"auto"]);
        puts("PASS Route 2C/M3 Path S <-> Path P custom-cursor fallback & pinned-cat 4-slot single-instant zero-flicker");
    } @finally {
        [skin restore];
    }
}

// =========================================================================
// Codex Audit Round 1 Fault Regression Suite (P0 + P1-1..P1-6)
// =========================================================================
static void checkCodexAuditFaultRegressions(void){
    FixtureRemote *remote=[FixtureRemote new];

    // 19. [A · P0] Raw dataSize boundary classification (NEVER overrides querySlotState:):
    //     1004 / 1001 / 1011 / (err=0,size=0) MUST all classify as Unknown -> global+local remove each once,
    //     clear==0, journal retained, subsequent applyMode refused; ONLY 1007 (kCGErrorRangeCheck) confirms Missing.
    {
        FaultNativeEngine *native=[FaultNativeEngine new];
        NSDictionary *journal=@{
            @"schema":@2,
            @"session":@"session-A",
            @"originals":@[@{@"id":@"com.apple.cursor.7",@"removeOnRestore":@YES}]
        };
        NSDictionary *manifest=@{@"schemaVersion":@1,@"roles":@[@{
            @"id":@"normal",@"hotspotX":@0.1,@"hotspotY":@0.1,
            @"macIdentifiers":@[@"com.apple.coregraphics.ArrowS"],
            @"variants":@{@"static":@{@"frames":@1,@"secondsPerFrame":@(1.0/30.0)}}
        }]};
        native.fakeManifest=manifest;
        struct { CGError err; size_t sz; CGError globErr; } unknownCases[5]={
            {kCGErrorCannotComplete, 0, kCGErrorCannotComplete},
            {kCGErrorIllegalArgument, 0, kCGErrorCannotComplete},
            {kCGErrorNoneAvailable, 0, kCGErrorCannotComplete},
            {kCGErrorSuccess, 0, kCGErrorCannotComplete},
            {kCGErrorNotImplemented, 0, kCGErrorSuccess}, // Even when global remove returns 0, Unknown MUST still retain backup!
        };
        for(int i=0;i<5;i++){
            [native setValue:@YES forKey:@"running"];
            native.fakeJournal=journal;
            native.globalRemoveCalls=0; native.localRemoveCalls=0; native.clearJournalCalls=0; native.registerCalls=0;
            native.fakeGlobalRemoveErr=unknownCases[i].globErr;
            native.fakeLocalRemoveErr=kCGErrorCannotComplete;
            native.fakeDataSizeErr=unknownCases[i].err;
            native.fakeDataSizeVal=unknownCases[i].sz;
            NSDictionary *r=[native restore];
            assert(![r[@"ok"] boolValue]&&[r[@"result"] intValue]==CC_RECOVERY_FAILED);
            NSUInteger expectedLocal=(unknownCases[i].globErr==kCGErrorSuccess)?0:1;
            assert(native.globalRemoveCalls==1&&native.localRemoveCalls==expectedLocal);
            assert(native.clearJournalCalls==0&&native.fakeJournal!=nil&&native.running);
            // Subsequent applyMode must refuse because original journal is preserved!
            NSDictionary *a=[native applyMode:@"static" pointSize:40 forcedRole:nil monitor:remote];
            assert(![a[@"ok"] boolValue]&&native.registerCalls==0);
        }
        // Global remove fails, local remove returns 0, slot still Exists (err=0, sz=6400) -> STILL refuse clear!
        native.fakeJournal=journal;
        native.clearJournalCalls=0;
        native.fakeGlobalRemoveErr=kCGErrorCannotComplete;
        native.fakeLocalRemoveErr=kCGErrorSuccess;
        native.fakeDataSizeErr=kCGErrorSuccess;
        native.fakeDataSizeVal=6400;
        assert(![[native restore][@"ok"] boolValue]&&native.clearJournalCalls==0&&native.fakeJournal!=nil&&native.running);

        // Confirmed Missing: ONLY kCGErrorRangeCheck (1007) -> restore succeeds, clears journal, sets running=NO!
        native.fakeGlobalRemoveErr=kCGErrorSuccess;
        native.fakeDataSizeErr=kCGErrorRangeCheck;
        native.fakeDataSizeVal=0;
        NSDictionary *rOK=[native restore];
        assert([rOK[@"ok"] boolValue]&&native.clearJournalCalls==1&&native.fakeJournal==nil&&!native.running);

        // applyMode refuses when primary slot dataSize returns Unknown (1001/1004/1011/(0,0))!
        native.fakeDataSizeErr=kCGErrorIllegalArgument;
        native.fakeDataSizeVal=0;
        native.registerCalls=0;
        NSDictionary *rRef=[native applyMode:@"static" pointSize:40 forcedRole:nil monitor:remote];
        assert(![rRef[@"ok"] boolValue]&&native.registerCalls==0&&!native.running);
        puts("PASS Codex [A/P0] raw dataSize 1004/1001/1011/(0,0) -> Unknown retains backup; 1007 -> ConfirmedMissing");
    }

    // 20. [P1-1 + B] Pause/UU restore failure AND Path P SetsCursorInBackground=NO failure MUST NOT be swallowed
    {
        MockNativeBase *base=[MockNativeBase new];
        OfflineRoute2BSkin *skin=makeOfflineRoute2B(remote,base);
        @try {
            [skin tick];
            assert(skin.running&&base.running&&[skin.status[@"backgroundEnabled"] boolValue]);
            // Case 1: nativeBase restore failure on pause -> ok=NO, paused=NO, running=NO
            base.failRestore=YES;
            NSDictionary *pr=[skin applyPaused:YES];
            assert(![pr[@"ok"] boolValue]&&![pr[@"paused"] boolValue]&&!skin.running&&[skin.status[@"lastError"] length]>0);
        } @finally {
            base.failRestore=NO;
            [skin restore];
        }
        // Case 2 [B]: SetsCursorInBackground=NO fails while nativeBase restore SUCCEEDS ->
        //             pause MUST fail (not fake pausedOK=1!), base STILL restored, backgroundEnabled stays YES, running=NO!
        MockNativeBase *base2=[MockNativeBase new];
        OfflineRoute2BSkin *skin2=makeOfflineRoute2B(remote,base2);
        @try {
            [skin2 tick];
            assert(skin2.running&&base2.running&&[skin2.status[@"backgroundEnabled"] boolValue]);
            skin2.fakeBackgroundDisableOK=NO;
            NSDictionary *pr2=[skin2 applyPaused:YES];
            assert(![pr2[@"ok"] boolValue]&&![pr2[@"paused"] boolValue]&&!skin2.running);
            assert([skin2.status[@"backgroundEnabled"] boolValue]&&!base2.running&&[skin2.status[@"lastError"] length]>0);
        } @finally {
            skin2.fakeBackgroundDisableOK=YES;
            [skin2 restore];
        }
        // Case 3 [B]: UU yield when SetsCursorInBackground=NO fails (nativeBase restore succeeds) ->
        //             running=NO, lastError non-empty (so CCWorker emits automaticStopped!), base restored!
        MockNativeBase *base3=[MockNativeBase new];
        OfflineRoute2BSkin *skin3=makeOfflineRoute2B(remote,base3);
        @try {
            [skin3 tick];
            assert(skin3.running&&base3.running&&[skin3.status[@"backgroundEnabled"] boolValue]);
            skin3.fakeBackgroundDisableOK=NO;
            remote.active=YES;
            [skin3 tick];
            assert(!skin3.running&&[skin3.status[@"backgroundEnabled"] boolValue]&&!base3.running);
            assert([skin3.status[@"lastError"] length]>0);
        } @finally {
            remote.active=NO;
            skin3.fakeBackgroundDisableOK=YES;
            [skin3 restore];
        }
        puts("PASS Codex [B/P1-1] pause/UU fail honestly on nativeBase restore fail AND SetsCursorInBackground=NO fail");
    }

    // 20b. [D · P1] Atomic updateSlotsForForcedRole rollback on partial failure + double-failure stop/journal retention
    {
        FaultNativeEngine *native=[FaultNativeEngine new];
        NSDictionary *manifest=@{@"schemaVersion":@1,@"roles":@[
            @{@"id":@"normal",@"hotspotX":@0.1,@"hotspotY":@0.1,
              @"macIdentifiers":@[@"com.apple.coregraphics.ArrowS"],
              @"variants":@{@"static":@{@"frames":@1,@"secondsPerFrame":@(1.0/30.0)}}},
            @{@"id":@"text",@"hotspotX":@0.2,@"hotspotY":@0.3,
              @"macIdentifiers":@[@"com.apple.coregraphics.IBeamS"],
              @"variants":@{@"static":@{@"frames":@1,@"secondsPerFrame":@(1.0/30.0)}}}
        ]};
        native.fakeManifest=manifest;
        [native setValue:@YES forKey:@"running"];
        [native setValue:@"static" forKey:@"activeMode"];
        [native setValue:@40 forKey:@"activePointSize"];
        NSDictionary *eArrow=@{@"id":@"com.apple.coregraphics.ArrowS",@"width":@40,@"height":@40,@"x":@4,@"y":@4,
                               @"frames":@1,@"seconds":@(1.0/30.0),@"images":@[[@"normal" dataUsingEncoding:NSUTF8StringEncoding]],@"tagRole":@"normal"};
        NSDictionary *eIBeam=@{@"id":@"com.apple.coregraphics.IBeamS",@"width":@40,@"height":@40,@"x":@4,@"y":@4,
                               @"frames":@1,@"seconds":@(1.0/30.0),@"images":@[[@"text" dataUsingEncoding:NSUTF8StringEncoding]],@"tagRole":@"text"};
        [native setValue:@[eArrow,eIBeam] forKey:@"activeReplacements"];
        native.slotPayloads[@"com.apple.coregraphics.ArrowS"]=@"normal";
        native.slotPayloads[@"com.apple.coregraphics.IBeamS"]=@"text";

        // Fail 2nd slot (IBeamS) when switching auto -> text; rollback MUST restore ArrowS back to normal AND re-register IBeamS!
        __block int failCount=0;
        native.onRegisterEntry=^BOOL(NSDictionary *entry){
            if([entry[@"id"] isEqual:@"com.apple.coregraphics.IBeamS"]&&failCount==0){failCount++;return NO;}
            return YES;
        };
        assert(![native updateSlotsForForcedRole:@"text"]);
        assert(!native.hasInconsistentSlots);
        assert([native.slotPayloads[@"com.apple.coregraphics.ArrowS"] isEqual:@"normal"]);
        assert([native.slotPayloads[@"com.apple.coregraphics.IBeamS"] isEqual:@"text"]);
        // Re-requesting auto keeps clean non-mixed base!
        native.onRegisterEntry=nil;
        assert([native updateSlotsForForcedRole:@"auto"]);
        assert([native.slotPayloads[@"com.apple.coregraphics.ArrowS"] isEqual:@"normal"]);
        assert([native.slotPayloads[@"com.apple.coregraphics.IBeamS"] isEqual:@"text"]);

        // Double failure: 2nd slot fails AND rollback of ArrowS fails -> hasInconsistentSlots=YES,
        // CCSkinEngine stops streaming and retains active-session journal!
        native.fakeJournal=@{@"schema":@2,@"session":@"session-A",@"originals":@[eArrow]};
        native.clearJournalCalls=0;
        __block int calls=0;
        native.onRegisterEntry=^BOOL(NSDictionary *entry){
            (void)entry;
            calls++;
            return calls==1; // 1st write succeeds (ArrowS->text), 2nd fails (IBeamS), rollback fails!
        };
        OfflineRoute2BSkin *dSkin=[[OfflineRoute2BSkin alloc]initWithRemoteActivity:remote nativeEngine:native];
        [dSkin setValue:@YES forKey:@"running"];
        [dSkin setValue:@YES forKey:@"nativeBaseNeedsRestore"];
        [dSkin setValue:@{@"normal":manifest[@"roles"][0],@"text":manifest[@"roles"][1]} forKey:@"roles"];
        [dSkin setValue:@{@"normal":@0,@"text":@1} forKey:@"roleIndices"];
        [dSkin setValue:@"static" forKey:@"mode"];
        [dSkin setValue:@40 forKey:@"pointSize"];
        assert(![dSkin selectRole:@"text"]);
        assert(native.hasInconsistentSlots&&!dSkin.running&&native.clearJournalCalls==0&&native.fakeJournal!=nil);
        assert([dSkin.status[@"lastError"] length]>0);
        // Because hasInconsistentSlots==YES, retrying auto is NOT skipped by early return and heals slots!
        native.onRegisterEntry=nil;
        assert([native updateSlotsForForcedRole:@"auto"]);
        assert(!native.hasInconsistentSlots&&[native.slotPayloads[@"com.apple.coregraphics.ArrowS"] isEqual:@"normal"]);
        puts("PASS Codex [D/P1] atomic updateSlotsForForcedRole rollback prevents mixed base & double-fail retains journal");
    }

    // Shared Direct-Slot harness for P1-2, P1-3, P1-4, P1-5
    MockNativeBase *base=[MockNativeBase new];
    base.fakeInstalledSlots=@[
        @"com.apple.coregraphics.ArrowS",
        @"com.apple.coregraphics.IBeamS",
        @"com.apple.cursor.2",
        @"com.apple.cursor.13",
        @"com.apple.cursor.7"
    ];
    OfflineRoute2BSkin *skin=[[OfflineRoute2BSkin alloc]initWithRemoteActivity:remote nativeEngine:base];
    NSDictionary *roles=@{
        @"normal":@{@"id":@"normal",@"hotspotX":@0.1,@"hotspotY":@0.1,
                    @"macIdentifiers":@[@"com.apple.coregraphics.ArrowS"],
                    @"variants":@{@"full":@{@"frames":@206,@"secondsPerFrame":@(1.0/30.0)}}},
        @"text":@{@"id":@"text",@"hotspotX":@0.2,@"hotspotY":@0.3,
                  @"macIdentifiers":@[@"com.apple.coregraphics.IBeamS"],
                  @"variants":@{@"full":@{@"frames":@140,@"secondsPerFrame":@(1.0/30.0)}}},
        @"link":@{@"id":@"link",@"hotspotX":@0.2,@"hotspotY":@0.1,
                  @"macIdentifiers":@[@"com.apple.cursor.2",@"com.apple.cursor.13"],
                  @"variants":@{@"full":@{@"frames":@94,@"secondsPerFrame":@(1.0/30.0)}}},
        @"precision":@{@"id":@"precision",@"hotspotX":@0.5,@"hotspotY":@0.5,
                       @"macIdentifiers":@[@"com.apple.cursor.7"],
                       @"variants":@{@"full":@{@"frames":@1,@"secondsPerFrame":@(1.0/30.0)}}}
    };
    NSDictionary *indices=@{@"normal":@0,@"text":@1,@"link":@2,@"precision":@3};
    [base applyMode:@"static" pointSize:40 forcedRole:nil monitor:remote];
    [skin setValue:@YES forKey:@"nativeBaseNeedsRestore"];
    [skin setValue:roles forKey:@"roles"];
    [skin setValue:indices forKey:@"roleIndices"];
    [skin setValue:@"full" forKey:@"mode"];
    [skin setValue:@40 forKey:@"pointSize"];
    [skin setValue:@"normal" forKey:@"role"];
    [skin setValue:@(-1) forKey:@"frame"];
    [skin setValue:@(CCNow()) forKey:@"started"];
    [skin setValue:@YES forKey:@"running"];
    [skin rebuildInstalledSlotMap];

    NSMutableDictionary *tpl=[skin valueForKey:@"templates"];
    NSMutableDictionary *instSlots=[skin valueForKey:@"installedSlotTemplateSlots"];
    NSCursor *uninstalledTextAlias=makeSyntheticCursor(0x12,0x88,0xDD,0x42);
    NSString *hArrow=cursorFingerprint32(NSCursor.arrowCursor);
    NSString *hIBeam=cursorFingerprint32(NSCursor.IBeamCursor);
    NSString *hLink=cursorFingerprint32(NSCursor.pointingHandCursor);
    NSString *hCross=cursorFingerprint32(NSCursor.crosshairCursor);
    NSString *hAlias=cursorFingerprint32(uninstalledTextAlias);
    tpl[hArrow]=@"normal"; instSlots[hArrow]=[NSMutableSet setWithObject:@"com.apple.coregraphics.ArrowS"];
    tpl[hIBeam]=@"text"; instSlots[hIBeam]=[NSMutableSet setWithObject:@"com.apple.coregraphics.IBeamS"];
    tpl[hAlias]=@"text"; // Uninstalled alias of text (e.g. IBeamCursorForVerticalLayout) -> NOT in instSlots!
    tpl[hLink]=@"link"; instSlots[hLink]=[NSMutableSet setWithArray:@[@"com.apple.cursor.2",@"com.apple.cursor.13"]];
    tpl[hCross]=@"precision"; instSlots[hCross]=[NSMutableSet setWithObject:@"com.apple.cursor.7"];
    [skin setValue:@YES forKey:@"hasIndexedAutoSlotTemplates"];

    skin.slotCursors[@"com.apple.coregraphics.ArrowS"]=NSCursor.arrowCursor;
    skin.slotCursors[@"com.apple.coregraphics.IBeamS"]=NSCursor.IBeamCursor;
    skin.slotCursors[@"com.apple.cursor.2"]=NSCursor.pointingHandCursor;
    skin.slotCursors[@"com.apple.cursor.13"]=NSCursor.pointingHandCursor;
    skin.slotCursors[@"com.apple.cursor.7"]=NSCursor.crosshairCursor;
    skin.activeDisplayedSlot=@"com.apple.coregraphics.ArrowS";
    skin.fakeObservedCursor=skin.slotCursors[@"com.apple.coregraphics.ArrowS"];
    __weak OfflineRoute2BSkin *weakSkin=skin;
    NSArray<NSString *> *installedList=base.fakeInstalledSlots;
    base.onUpdateForcedRole=^(NSString *forcedRole){
        OfflineRoute2BSkin *s=weakSkin; if(!s)return;
        if(forcedRole.length){
            [s ensureFrameImagesForRole:forcedRole];
            NSUInteger rIdx=[[s valueForKey:@"roleIndices"][forcedRole] unsignedIntegerValue];
            NSCursor *f0=s.frameCursors[[NSString stringWithFormat:@"org.local.CatCursorSafe.f.%lu.0",(unsigned long)rIdx]];
            if(f0){
                for(NSString *sn in installedList)s.slotCursors[sn]=f0;
                if(s.activeDisplayedSlot)s.fakeObservedCursor=s.slotCursors[s.activeDisplayedSlot];
            }
        }else{
            s.slotCursors[@"com.apple.coregraphics.ArrowS"]=NSCursor.arrowCursor;
            s.slotCursors[@"com.apple.coregraphics.IBeamS"]=NSCursor.IBeamCursor;
            s.slotCursors[@"com.apple.cursor.2"]=NSCursor.pointingHandCursor;
            s.slotCursors[@"com.apple.cursor.13"]=NSCursor.pointingHandCursor;
            s.slotCursors[@"com.apple.cursor.7"]=NSCursor.crosshairCursor;
            if(s.activeDisplayedSlot)s.fakeObservedCursor=s.slotCursors[s.activeDisplayedSlot];
        }
    };

    @try {
        [skin tick];
        assert([skin.status[@"directSlotActive"] boolValue]&&[skin.status[@"backgroundEnabled"] boolValue]);

        // 21. [P1-2] Auto mode uninstalled alias (e.g. IBeamCursorForVerticalLayout) takes Path P;
        //     Pinned cat entering uncovered cursor.7 or custom CSS cursor seamlessly takes Path P & returns to Path S!
        usleep(36000);
        skin.activeDisplayedSlot=nil;
        skin.fakeObservedCursor=uninstalledTextAlias;
        skin.fakeSeed++;
        [skin handlePointerEvent];
        [skin tick];
        assert([skin.status[@"role"] isEqual:@"text"]&&[skin.status[@"recognized"] boolValue]);
        assert(![skin.status[@"directSlotActive"] boolValue]&&[skin.status[@"backgroundEnabled"] boolValue]&&[skin.status[@"streamActive"] boolValue]);
        // Return to installed IBeamS -> resumes Path S cleanly
        usleep(36000);
        skin.activeDisplayedSlot=@"com.apple.coregraphics.IBeamS";
        skin.fakeObservedCursor=skin.slotCursors[@"com.apple.coregraphics.IBeamS"];
        skin.fakeSeed++;
        [skin handlePointerEvent];
        [skin tick];
        assert([skin.status[@"role"] isEqual:@"text"]&&[skin.status[@"directSlotActive"] boolValue]&&[skin.status[@"backgroundEnabled"] boolValue]);

        // Pinned cat on IBeamS -> Frame 2 via Path S -> move onto cursor.7 (static Frame 0) -> Path P 30fps!
        assert([skin selectRole:@"normal"]);
        [skin setValue:@(CCNow()-0.070) forKey:@"started"];
        [skin tick];
        assert([skin.status[@"role"] isEqual:@"normal"]&&[skin.status[@"frame"] integerValue]==2);
        assert([skin.status[@"directSlotActive"] boolValue]&&[skin.status[@"backgroundEnabled"] boolValue]);
        // Hover cursor.7 (uncovered installed slot holding static normal Frame 0!)
        usleep(36000);
        skin.activeDisplayedSlot=@"com.apple.cursor.7";
        skin.fakeObservedCursor=skin.slotCursors[@"com.apple.cursor.7"];
        skin.fakeSeed++;
        [skin handlePointerEvent];
        [skin tick];
        assert([skin.status[@"role"] isEqual:@"normal"]&&![skin.status[@"directSlotActive"] boolValue]);
        assert([skin.status[@"backgroundEnabled"] boolValue]&&[skin.status[@"streamActive"] boolValue]);
        [skin setValue:@(CCNow()-0.140) forKey:@"started"];
        [skin tick];
        assert([skin.status[@"frame"] integerValue]==4&&[skin.status[@"backgroundEnabled"] boolValue]);
        // Hover custom web CSS cursor while pinned -> stays Path P 30fps!
        NSCursor *customCSS=makeSyntheticCursor(0xCC,0x33,0x99,0x11);
        usleep(36000);
        skin.activeDisplayedSlot=nil;
        skin.fakeObservedCursor=customCSS;
        skin.fakeSeed++;
        [skin handlePointerEvent];
        [skin tick];
        assert([skin.status[@"role"] isEqual:@"normal"]&&![skin.status[@"directSlotActive"] boolValue]&&[skin.status[@"backgroundEnabled"] boolValue]);
        // Return to IBeamS (still holding pinnedSlotLastFrame == 2!) -> seamlessly returns to Path S!
        usleep(36000);
        skin.activeDisplayedSlot=@"com.apple.coregraphics.IBeamS";
        skin.fakeObservedCursor=skin.slotCursors[@"com.apple.coregraphics.IBeamS"];
        skin.fakeSeed++;
        [skin handlePointerEvent];
        [skin tick];
        assert([skin.status[@"role"] isEqual:@"normal"]&&[skin.status[@"directSlotActive"] boolValue]&&[skin.status[@"backgroundEnabled"] boolValue]);
        assert([skin selectRole:@"auto"]);
        puts("PASS Codex [P1-2] auto uninstalled alias -> Path P & pinned cat cursor.7/CSS -> Path P -> hot-slot Path S");

        // 22. [C · P1-3 + M3] Real pollMilliseconds-driven postWriteVerifyAt (NEVER clobbers mid-write role switch!),
        //     cold-slot cursor.7 pin immediate live animation + foreground re-set -> Path P,
        //     AND Path S silent-drop + stationary 3-override anti-fight guards!
        usleep(36000);
        skin.activeDisplayedSlot=@"com.apple.coregraphics.ArrowS";
        skin.fakeObservedCursor=skin.slotCursors[@"com.apple.coregraphics.ArrowS"];
        skin.fakeSeed++;
        [skin tick];
        assert([skin.status[@"role"] isEqual:@"normal"]);
        __block BOOL firedMidWrite=NO;
        skin.onSlotUpdate=^(NSString *slotName){
            OfflineRoute2BSkin *s=weakSkin;
            if(!firedMidWrite&&[slotName isEqual:@"com.apple.coregraphics.ArrowS"]&&s){
                firedMidWrite=YES;
                // Foreground switches to IBeamS right during our ArrowS write and STOPS moving!
                s.activeDisplayedSlot=@"com.apple.coregraphics.IBeamS";
                s.fakeObservedCursor=s.slotCursors[@"com.apple.coregraphics.IBeamS"];
                s.fakeSeed++;
            }
        };
        [skin setValue:@(CCNow()-0.125) forKey:@"started"]; // 125ms phase: nextFrame due in ~8ms, well before 33ms verify!
        [skin tick];
        skin.onSlotUpdate=nil;
        assert(firedMidWrite&&[[skin valueForKey:@"postWriteVerifyAt"] doubleValue]>0);
        NSUInteger readsBeforeVerify=skin.cursorReadCalls;
        BOOL syncedText=NO;
        for(int step=0;step<6;step++){
            int waitMs=[skin pollMilliseconds];
            assert(waitMs>=1&&waitMs<=34);
            usleep((useconds_t)(waitMs+1)*1000);
            [skin tick];
            if([skin.status[@"role"] isEqual:@"text"]){syncedText=YES;break;}
        }
        assert(syncedText&&skin.cursorReadCalls>readsBeforeVerify&&[skin.status[@"directSlotActive"] boolValue]);
        assert([[skin valueForKey:@"postWriteVerifyAt"] doubleValue]==0);

        // (2) Hover cold slot cursor.7 FIRST, then pin normal at 62ms phase:
        //     Under M3-5, hot-slot instantly=YES immediately animates live cursor past Frame 0;
        //     if foreground then re-asserts cursor.7 (Frame 0), engine escapes cleanly to Path P 30fps!
        usleep(36000);
        skin.activeDisplayedSlot=@"com.apple.cursor.7";
        skin.fakeObservedCursor=skin.slotCursors[@"com.apple.cursor.7"];
        skin.fakeSeed++;
        [skin tick];
        assert([skin.status[@"role"] isEqual:@"precision"]);
        assert([skin selectRole:@"normal"]);
        NSString *coldFrame0Hash=cursorFingerprint32(skin.slotCursors[@"com.apple.cursor.7"]);
        [skin setValue:@(CCNow()-0.062) forKey:@"started"]; // 62ms phase: frame 1 now!
        [skin tick];
        assert(![cursorFingerprint32(skin.fakeObservedCursor) isEqual:coldFrame0Hash]); // M3-5 live screen updated past Frame 0 immediately!
        // Now foreground re-asserts cursor.7 (holding static Frame 0) -> real pollMilliseconds escapes to Path P!
        NSUInteger coldReads0=skin.cursorReadCalls;
        skin.fakeObservedCursor=skin.slotCursors[@"com.apple.cursor.7"];
        skin.fakeSeed++;
        BOOL escapedColdToPathP=NO;
        for(int step=0;step<8;step++){
            int waitMs=[skin pollMilliseconds];
            assert(waitMs>=1&&waitMs<=34);
            usleep((useconds_t)(waitMs+1)*1000);
            [skin tick];
            if(![skin.status[@"directSlotActive"] boolValue]&&[skin.status[@"backgroundEnabled"] boolValue]){
                escapedColdToPathP=YES;
                break;
            }
        }
        assert(escapedColdToPathP&&skin.cursorReadCalls>coldReads0&&[skin.status[@"streamActive"] boolValue]);
        assert(![cursorFingerprint32(skin.fakeObservedCursor) isEqual:coldFrame0Hash]);
        assert([skin selectRole:@"auto"]);

        // (3) [M3] Path S accepted pixel-dedup (bg=1 SAME pixels -> outSeed==baseSeed -> NOT a silent drop!)
        //     vs genuine silent-drop detection (bg=0 / dropped -> outSeed!=baseSeed -> pendingCommit -> backoff!)
        usleep(36000);
        skin.activeDisplayedSlot=@"com.apple.coregraphics.IBeamS";
        skin.fakeObservedCursor=skin.slotCursors[@"com.apple.coregraphics.IBeamS"];
        skin.fakeSeed++;
        [skin tick];
        assert([skin.status[@"role"] isEqual:@"text"]&&[skin.status[@"directSlotActive"] boolValue]);
        // Re-apply identical pixels on startup/re-entry (fakeObservedCursor already == text Frame 0) with bg=1 -> acceptedDedup!
        int seedBeforeDedup=skin.fakeSeed;
        skin.fakeObservedCursor=skin.frameCursors[@"org.local.CatCursorSafe.f.1.0"];
        [skin setValue:@NO forKey:@"hasAppliedFrame"];
        [skin setValue:@(-1) forKey:@"frame"];
        [skin setValue:@(CCNow()) forKey:@"started"];
        [skin tick];
        assert(skin.fakeSeed==seedBeforeDedup&&[[skin valueForKey:@"lastSetOutSeed"] intValue]==seedBeforeDedup);
        assert(![[skin valueForKey:@"pendingCommit"] boolValue]&&[skin.status[@"streamActive"] boolValue]&&![skin.status[@"streamBackedOff"] boolValue]);
        // Now inject genuine synchronous Path S silent drop (outSeed=0xAAAAAAAA != baseSeed):
        // MUST NOT arm async pendingCommit, MUST keep streamActive=NO, and backs off on 2nd drop (>=16ms)!
        skin.fakeDropSeedAdvance=YES;
        NSString *frozenHash=cursorFingerprint32(skin.fakeObservedCursor);
        [skin setValue:@(CCNow()-0.15) forKey:@"started"];
        [skin tick];
        assert(![[skin valueForKey:@"pendingCommit"] boolValue]&&![skin.status[@"streamActive"] boolValue]);
        assert([skin.status[@"directSlotActive"] boolValue]&&[cursorFingerprint32(skin.fakeObservedCursor) isEqual:frozenHash]);
        usleep(20000);
        [skin setValue:@(CCNow()-0.25) forKey:@"started"];
        [skin tick];
        assert([skin.status[@"streamBackedOff"] boolValue]&&![skin.status[@"streamActive"] boolValue]);
        skin.fakeDropSeedAdvance=NO;
        [skin setValue:@(CCNow()-1.0) forKey:@"streamBackoffUntil"];
        [skin tick];
        assert(![skin.status[@"streamBackedOff"] boolValue]&&[skin.status[@"streamActive"] boolValue]&&[skin.status[@"directSlotActive"] boolValue]);

        // [R4 bg=0 control] Explicitly verify bg=0 + instantly=YES leaves screen & seed frozen (outSeed=0xAAAAAAAA),
        // and bg=1 + instantly=NO updates slot table without touching screen or seed!
        {
            BOOL savedBG=[[skin valueForKey:@"backgroundEnabled"] boolValue];
            NSCursor *diffCursor=makeSyntheticCursor(0xEE,0x11,0x44,0x99);
            CGImageRef diffImg=[diffCursor.image CGImageForProposedRect:NULL context:nil hints:nil];
            NSCursor *screenBefore=skin.fakeObservedCursor;
            int seedBefore=skin.fakeSeed;
            [skin setValue:@NO forKey:@"backgroundEnabled"];
            assert([skin updateSystemSlotNamed:@"com.apple.coregraphics.IBeamS" size:CGSizeMake(40,40) hotSpot:CGPointMake(4,4) image1x:diffImg image2x:diffImg instantly:YES]);
            assert(skin.fakeSeed==seedBefore&&skin.fakeObservedCursor==screenBefore);
            assert([[skin valueForKey:@"lastSetOutSeed"] intValue]==-1431655766);
            assert([cursorFingerprint32(skin.slotCursors[@"com.apple.coregraphics.IBeamS"]) isEqual:cursorFingerprint32(diffCursor)]);
            [skin setValue:@YES forKey:@"backgroundEnabled"];
            assert([skin updateSystemSlotNamed:@"com.apple.coregraphics.IBeamS" size:CGSizeMake(40,40) hotSpot:CGPointMake(4,4) image1x:diffImg image2x:diffImg instantly:NO]);
            assert(skin.fakeSeed==seedBefore&&skin.fakeObservedCursor==screenBefore);
            [skin setValue:@(savedBG) forKey:@"backgroundEnabled"];
            skin.slotCursors[@"com.apple.coregraphics.IBeamS"]=NSCursor.IBeamCursor;
        }

        // (4) [M3 + R4 P1-2] Stationary anti-fight guard:
        //     (a) Ordinary 3 overrides with 3ms no-change idle ticks interleaved -> MUST still back off!
        skin.fakeMouseLocation=NSMakePoint(420,420);
        usleep(35000);
        [skin setValue:@(CCNow()-0.40) forKey:@"started"];
        [skin tick];
        assert([skin.status[@"directSlotActive"] boolValue]&&[skin.status[@"streamActive"] boolValue]);
        for(int i=0;i<3;i++){
            // Insert a 3ms no-change wakeup tick BEFORE each external reclaim (R4 P1-2 repro #2)
            usleep(3000);
            [skin tick];
            assert(![skin.status[@"streamBackedOff"] boolValue]);
            skin.fakeObservedCursor=skin.slotCursors[@"com.apple.coregraphics.IBeamS"];
            skin.fakeSeed++;
            usleep(32000);
            [skin tick];
            if(i<2)assert(![skin.status[@"streamBackedOff"] boolValue]&&[skin.status[@"streamActive"] boolValue]);
        }
        assert([skin.status[@"streamBackedOff"] boolValue]&&![skin.status[@"streamActive"] boolValue]);
        [skin setValue:@(CCNow()-1.0) forKey:@"streamBackoffUntil"];
        [skin tick];
        assert(![skin.status[@"streamBackedOff"] boolValue]&&[skin.status[@"role"] isEqual:@"text"]&&[skin.status[@"directSlotActive"] boolValue]);

        //     (b) Synchronous reclaim right after instantly=YES (before afterSeed read) while stationary (R4 P1-2 repro #1) -> backs off within <=6 ticks!
        skin.fakeMouseLocation=NSMakePoint(420,420);
        __block int syncReclaims=0;
        skin.onSlotUpdate=^(NSString *slotName){
            OfflineRoute2BSkin *s=weakSkin;
            if(s&&[slotName isEqual:@"com.apple.coregraphics.IBeamS"]){
                syncReclaims++;
                s.fakeObservedCursor=NSCursor.IBeamCursor;
                s.fakeSeed++;
            }
        };
        BOOL syncBackedOff=NO;
        for(int step=0;step<8;step++){
            int waitMs=[skin pollMilliseconds];
            assert(waitMs>=1&&waitMs<=34);
            usleep((useconds_t)(waitMs+2)*1000);
            [skin tick];
            if([skin.status[@"streamBackedOff"] boolValue]){syncBackedOff=YES;break;}
        }
        skin.onSlotUpdate=nil;
        assert(syncBackedOff&&syncReclaims>=3&&syncReclaims<=5&&![skin.status[@"streamActive"] boolValue]);
        [skin setValue:@(CCNow()-1.0) forKey:@"streamBackoffUntil"];
        [skin tick];
        assert(![skin.status[@"streamBackedOff"] boolValue]&&[skin.status[@"role"] isEqual:@"text"]&&[skin.status[@"directSlotActive"] boolValue]);

        // (5) [R4 P1-1 #1] Multi-slot mid-write role switch: on link ([cursor.2, cursor.13]), foreground switches to
        //     IBeamS right after cursor.2 (instantly=NO) -> cursor.13 (instantly=YES) MUST be skipped and text takes over!
        usleep(36000);
        skin.activeDisplayedSlot=@"com.apple.cursor.13";
        skin.fakeObservedCursor=skin.slotCursors[@"com.apple.cursor.13"];
        skin.fakeSeed++;
        [skin handlePointerEvent];
        [skin tick];
        assert([skin.status[@"role"] isEqual:@"link"]&&[skin.status[@"directSlotActive"] boolValue]);
        __block BOOL midMultiFired=NO, cursor13WrittenAfterSwitch=NO;
        skin.onSlotUpdate=^(NSString *slotName){
            OfflineRoute2BSkin *s=weakSkin;
            if(!s)return;
            if(!midMultiFired&&[slotName isEqual:@"com.apple.cursor.2"]){
                midMultiFired=YES;
                s.activeDisplayedSlot=@"com.apple.coregraphics.IBeamS";
                s.fakeObservedCursor=s.slotCursors[@"com.apple.coregraphics.IBeamS"];
                s.fakeSeed++;
            }else if(midMultiFired&&[slotName isEqual:@"com.apple.cursor.13"]){
                cursor13WrittenAfterSwitch=YES;
            }
        };
        usleep(36000);
        [skin tick];
        skin.onSlotUpdate=nil;
        assert(midMultiFired&&!cursor13WrittenAfterSwitch);
        BOOL multiSwitchedText=NO;
        for(int step=0;step<8;step++){
            int waitMs=[skin pollMilliseconds];
            assert(waitMs>=1&&waitMs<=34);
            usleep((useconds_t)(waitMs+2)*1000);
            [skin tick];
            if([skin.status[@"role"] isEqual:@"text"]&&[skin.status[@"frame"] integerValue]>=1){multiSwitchedText=YES;break;}
        }
        assert(multiSwitchedText&&[skin.status[@"directSlotActive"] boolValue]);

        // (6) [R4 P1-1 #2] Same-pixel dedup (precision on cursor.7: before==out) followed immediately by foreground
        //     switching to IBeamS before afterSeed read (after==before+1) -> MUST detect external change & animate text!
        usleep(36000);
        [skin ensureFrameImagesForRole:@"precision"];
        NSCursor *precF0=skin.frameCursors[@"org.local.CatCursorSafe.f.3.0"];
        assert(precF0!=nil);
        skin.slotCursors[@"com.apple.cursor.7"]=precF0;
        skin.activeDisplayedSlot=@"com.apple.cursor.7";
        skin.fakeObservedCursor=precF0;
        skin.fakeSeed++;
        [skin handlePointerEvent];
        __block BOOL dedupSwitchFired=NO;
        skin.onSlotUpdate=^(NSString *slotName){
            OfflineRoute2BSkin *s=weakSkin;
            if(!dedupSwitchFired&&s&&[slotName isEqual:@"com.apple.cursor.7"]){
                dedupSwitchFired=YES;
                // Triggered right after acceptedDedup (outSeed == beforeSeed), before afterSeed is read!
                s.activeDisplayedSlot=@"com.apple.coregraphics.IBeamS";
                s.fakeObservedCursor=s.slotCursors[@"com.apple.coregraphics.IBeamS"];
                s.fakeSeed++;
            }
        };
        [skin tick];
        skin.onSlotUpdate=nil;
        assert(dedupSwitchFired&&[skin pollMilliseconds]<=34);
        BOOL dedupSwitchedText=NO;
        for(int step=0;step<8;step++){
            int waitMs=[skin pollMilliseconds];
            assert(waitMs>=1&&waitMs<=34);
            usleep((useconds_t)(waitMs+2)*1000);
            [skin tick];
            if([skin.status[@"role"] isEqual:@"text"]&&[skin.status[@"frame"] integerValue]>=1){dedupSwitchedText=YES;break;}
        }
        assert(dedupSwitchedText&&[skin.status[@"directSlotActive"] boolValue]);

        // (7) [R5 P1-1 #1] Unpin (selectRole:@"auto", hasAppliedFrame==NO!) mid-multi-slot switch:
        //     Hover link -> pin normal -> unpin to auto while foreground switches cursor.2 -> IBeamS ->
        //     MUST abort stale cursor.13 instantly=YES even with hasAppliedFrame==NO, and enter text!
        usleep(36000);
        skin.activeDisplayedSlot=@"com.apple.cursor.13";
        skin.fakeObservedCursor=skin.slotCursors[@"com.apple.cursor.13"];
        skin.fakeSeed++;
        [skin handlePointerEvent];
        [skin tick];
        assert([skin.status[@"role"] isEqual:@"link"]);
        assert([skin selectRole:@"normal"]);
        __block BOOL unpinMidFired=NO, unpinCursor13Written=NO;
        skin.onSlotUpdate=^(NSString *slotName){
            OfflineRoute2BSkin *s=weakSkin;
            if(!s)return;
            if(!unpinMidFired&&[slotName isEqual:@"com.apple.cursor.2"]){
                unpinMidFired=YES;
                s.activeDisplayedSlot=@"com.apple.coregraphics.IBeamS";
                s.fakeObservedCursor=s.slotCursors[@"com.apple.coregraphics.IBeamS"];
                s.fakeSeed++;
            }else if(unpinMidFired&&[slotName isEqual:@"com.apple.cursor.13"]){
                unpinCursor13Written=YES;
            }
        };
        assert([skin selectRole:@"auto"]);
        skin.onSlotUpdate=nil;
        assert(unpinMidFired&&!unpinCursor13Written);
        BOOL unpinSwitchedText=NO;
        for(int step=0;step<8;step++){
            int waitMs=[skin pollMilliseconds];
            assert(waitMs>=1&&waitMs<=34);
            usleep((useconds_t)(waitMs+2)*1000);
            [skin tick];
            if([skin.status[@"role"] isEqual:@"text"]&&[skin.status[@"frame"] integerValue]>=1){unpinSwitchedText=YES;break;}
        }
        assert(unpinSwitchedText&&[skin.status[@"directSlotActive"] boolValue]);

        // (8) [R5 P1-1 #2] Cold first startup (applyMode:, zero warm-up, hasAppliedFrame==NO) mid-multi-slot switch:
        //     Start on link ([cursor.2, cursor.13]), foreground switches to IBeamS right after cursor.2 ->
        //     MUST abort stale cursor.13, retry cleanly inside applyMode:, return ok=YES and land on text!
        {
            MockNativeBase *coldBase=[MockNativeBase new];
            coldBase.fakeInstalledSlots=@[@"com.apple.coregraphics.IBeamS",@"com.apple.cursor.2",@"com.apple.cursor.13"];
            OfflineRoute2BSkin *coldSkin=[[OfflineRoute2BSkin alloc]initWithRemoteActivity:remote nativeEngine:coldBase];
            coldSkin.fakeManifest=@{@"schemaVersion":@1,@"roles":@[
                @{@"id":@"normal",@"hotspotX":@0.1,@"hotspotY":@0.1,
                  @"macIdentifiers":@[@"com.apple.coregraphics.ArrowS"],
                  @"variants":@{@"full":@{@"frames":@12,@"secondsPerFrame":@(1.0/30.0)}}},
                @{@"id":@"text",@"hotspotX":@0.2,@"hotspotY":@0.3,
                  @"macIdentifiers":@[@"com.apple.coregraphics.IBeamS"],
                  @"variants":@{@"full":@{@"frames":@12,@"secondsPerFrame":@(1.0/30.0)}}},
                @{@"id":@"link",@"hotspotX":@0.2,@"hotspotY":@0.1,
                  @"macIdentifiers":@[@"com.apple.cursor.2",@"com.apple.cursor.13"],
                  @"variants":@{@"full":@{@"frames":@12,@"secondsPerFrame":@(1.0/30.0)}}}
            ]};
            coldSkin.slotCursors[@"com.apple.coregraphics.IBeamS"]=NSCursor.IBeamCursor;
            coldSkin.slotCursors[@"com.apple.cursor.2"]=NSCursor.pointingHandCursor;
            coldSkin.slotCursors[@"com.apple.cursor.13"]=NSCursor.pointingHandCursor;
            coldSkin.activeDisplayedSlot=@"com.apple.cursor.13";
            coldSkin.fakeObservedCursor=NSCursor.pointingHandCursor;
            __weak OfflineRoute2BSkin *weakCold=coldSkin;
            coldSkin.onIndexSlotTemplates=^{
                OfflineRoute2BSkin *s=weakCold; if(!s)return;
                NSMutableDictionary *t=[s valueForKey:@"templates"];
                NSMutableDictionary *is=[s valueForKey:@"installedSlotTemplateSlots"];
                NSString *hl=cursorFingerprint32(NSCursor.pointingHandCursor);
                NSString *ht=cursorFingerprint32(NSCursor.IBeamCursor);
                t[hl]=@"link"; is[hl]=[NSMutableSet setWithArray:@[@"com.apple.cursor.2",@"com.apple.cursor.13"]];
                t[ht]=@"text"; is[ht]=[NSMutableSet setWithObject:@"com.apple.coregraphics.IBeamS"];
                [s setValue:@YES forKey:@"hasIndexedAutoSlotTemplates"];
            };
            __block BOOL coldMidFired=NO, coldCursor13Written=NO;
            coldSkin.onSlotUpdate=^(NSString *slotName){
                OfflineRoute2BSkin *s=weakCold; if(!s)return;
                if(!coldMidFired&&[slotName isEqual:@"com.apple.cursor.2"]){
                    coldMidFired=YES;
                    s.activeDisplayedSlot=@"com.apple.coregraphics.IBeamS";
                    s.fakeObservedCursor=s.slotCursors[@"com.apple.coregraphics.IBeamS"];
                    s.fakeSeed++;
                }else if(coldMidFired&&[slotName isEqual:@"com.apple.cursor.13"]){
                    coldCursor13Written=YES;
                }
            };
            @try {
                NSDictionary *cr=[coldSkin applyMode:@"full" pointSize:40];
                assert([cr[@"ok"] boolValue]&&coldMidFired&&!coldCursor13Written);
                assert([coldSkin.status[@"role"] isEqual:@"text"]&&[coldSkin.status[@"directSlotActive"] boolValue]&&[coldSkin.status[@"streamActive"] boolValue]);
            } @finally {
                coldSkin.onSlotUpdate=nil;
                [coldSkin restore];
            }
        }
        puts("PASS Codex [C/M3 + R4/R5 P1-1/P1-2] cold-start/unpin/multi-slot/dedup switches, bg=0, sync-reclaim & 3ms-idle anti-fight");

        // 23. [P1-4] Play text to Frame 73 -> leave 2s -> return to text -> advances smoothly to Frame 74 (NOT 0!)
        double frameDur=1.0/30.0;
        [skin setValue:@(CCNow()-(73.2*frameDur)) forKey:@"started"];
        [skin tick];
        assert([skin.status[@"role"] isEqual:@"text"]&&[skin.status[@"frame"] integerValue]==73);
        NSString *textFrame73Hash=cursorFingerprint32(skin.slotCursors[@"com.apple.coregraphics.IBeamS"]);
        // Switch away to ArrowS (normal)
        usleep(36000);
        skin.activeDisplayedSlot=@"com.apple.coregraphics.ArrowS";
        skin.fakeObservedCursor=skin.slotCursors[@"com.apple.coregraphics.ArrowS"];
        skin.fakeSeed++;
        [skin handlePointerEvent];
        [skin tick];
        assert([skin.status[@"role"] isEqual:@"normal"]);
        // Simulate 2.0 seconds away from text (> 0.5s brief-gap window)
        [skin valueForKey:@"roleLastActiveAt"][@"text"]=@(CCNow()-2.0);
        usleep(36000);
        skin.activeDisplayedSlot=@"com.apple.coregraphics.IBeamS";
        skin.fakeObservedCursor=skin.slotCursors[@"com.apple.coregraphics.IBeamS"];
        assert([cursorFingerprint32(skin.fakeObservedCursor) isEqual:textFrame73Hash]);
        skin.fakeSeed++;
        [skin handlePointerEvent];
        [skin tick];
        assert([skin.status[@"role"] isEqual:@"text"]&&[skin.status[@"frame"] integerValue]==74);
        assert([skin.status[@"directSlotActive"] boolValue]);
        puts("PASS Codex [P1-4] revisit text Frame 73 after 2s advances smoothly to Frame 74 (no jump to 0)");

        // 24. [P1-5] Partial Path S slot write failure falls back to Path P; failed unpin rejects cleanly & unpin never pollutes templates
        usleep(36000);
        NSUInteger activateBeforePartial=skin.activateCalls;
        skin.activeDisplayedSlot=@"com.apple.cursor.13";
        skin.fakeObservedCursor=skin.slotCursors[@"com.apple.cursor.13"];
        skin.fakeSeed++;
        skin.failingSlots=[NSSet setWithObject:@"com.apple.cursor.13"]; // cursor.2 succeeds, active cursor.13 fails!
        [skin handlePointerEvent];
        [skin tick];
        assert([skin.status[@"role"] isEqual:@"link"]);
        assert(![skin.status[@"directSlotActive"] boolValue]&&[skin.status[@"backgroundEnabled"] boolValue]&&[skin.status[@"streamActive"] boolValue]);
        assert(skin.activateCalls==activateBeforePartial+1&&[skin.lastActivatedFrameName hasPrefix:@"org.local.CatCursorSafe.f.2."]);
        skin.failingSlots=nil;
        // Move back to ArrowS -> recovers cleanly to Path S
        usleep(36000);
        skin.activeDisplayedSlot=@"com.apple.coregraphics.ArrowS";
        skin.fakeObservedCursor=skin.slotCursors[@"com.apple.coregraphics.ArrowS"];
        skin.fakeSeed++;
        [skin handlePointerEvent];
        [skin tick];
        assert([skin.status[@"role"] isEqual:@"normal"]&&[skin.status[@"directSlotActive"] boolValue]&&[skin.status[@"backgroundEnabled"] boolValue]);
        // Pin normal -> simulate failed unpin (updateSlotsForForcedRole returns NO) -> selectRole:@"auto" returns NO & keeps forcedRole!
        assert([skin selectRole:@"normal"]);
        [skin setValue:@(CCNow()-0.175) forKey:@"started"];
        [skin tick];
        assert([skin.status[@"frame"] integerValue]==5);
        base.failUpdateRole=YES;
        assert(![skin selectRole:@"auto"]);
        assert([[skin.status[@"selection"] description] isEqual:@"normal"]);
        base.failUpdateRole=NO;
        assert([skin selectRole:@"auto"]);
        assert([[skin.status[@"selection"] description] isEqual:@"auto"]);
        NSDictionary *afterTemplates=[skin valueForKey:@"templates"];
        NSSet *nonZeroHashes=[skin valueForKey:@"ownNonZeroFrameHashes"];
        for(NSString *nz in nonZeroHashes)assert(afterTemplates[nz]==nil);
        puts("PASS Codex [P1-5] partial Path S write fallback -> Path P, failed unpin rollback & 0 mid-frame template pollution");
    } @finally {
        skin.failingSlots=nil;
        skin.onSlotUpdate=nil;
        base.failUpdateRole=NO;
        [skin restore];
    }

    // 25. [P1-6] Secure Input: pollMilliseconds==250, 0 slot writes on startup & selectRole, auto-apply on exit
    {
        MockNativeBase *secBase=[MockNativeBase new];
        secBase.fakeInstalledSlots=@[@"com.apple.coregraphics.ArrowS",@"com.apple.coregraphics.IBeamS"];
        OfflineRoute2BSkin *secSkin=[[OfflineRoute2BSkin alloc]initWithRemoteActivity:remote nativeEngine:secBase];
        secSkin.fakeManifest=@{@"schemaVersion":@1,@"roles":@[
            @{@"id":@"normal",@"hotspotX":@0.1,@"hotspotY":@0.1,
              @"macIdentifiers":@[@"com.apple.coregraphics.ArrowS"],
              @"variants":@{@"full":@{@"frames":@12,@"secondsPerFrame":@(1.0/30.0)}}},
            @{@"id":@"text",@"hotspotX":@0.2,@"hotspotY":@0.3,
              @"macIdentifiers":@[@"com.apple.coregraphics.IBeamS"],
              @"variants":@{@"full":@{@"frames":@12,@"secondsPerFrame":@(1.0/30.0)}}}
        ]};
        @try {
            // Startup during Secure Input WITH pre-selected pinned role -> queued=YES, applied=NO, appliedSlots=0,
            // activationDeferred=YES, selectionQueued=YES, 0 native apply calls, 0 slot writes, 250ms quiet poll!
            secSkin.fakeSecureInput=YES;
            NSDictionary *startRes=[secSkin applyMode:@"full" pointSize:40 forcedRole:@"text"];
            assert([startRes[@"ok"] boolValue]&&[startRes[@"queued"] boolValue]&&![startRes[@"applied"] boolValue]);
            assert([startRes[@"role"] isEqual:@"text"]&&[startRes[@"appliedRole"] isEqual:@"auto"]&&[startRes[@"appliedSlots"] integerValue]==0);
            assert(secSkin.running&&secSkin.yielding&&[secSkin.status[@"yieldReason"] isEqual:@"secure-input"]);
            assert(secSkin.activationDeferred&&secSkin.selectionQueued&&[secSkin.status[@"activationDeferred"] boolValue]);
            assert([secSkin.status[@"appliedSelection"] isEqual:@"auto"]);
            assert(secBase.applyCalls==0&&secSkin.slotUpdateCalls==0&&secSkin.activateCalls==0);
            assert([secSkin pollMilliseconds]==250);
            // Repeating selectRole on the SAME pre-selected role during Secure Input MUST stay queued (not fake applied)!
            assert([secSkin selectRole:@"text"]);
            assert(secSkin.activationDeferred&&secSkin.selectionQueued&&[secSkin.status[@"appliedSelection"] isEqual:@"auto"]);
            assert(secBase.applyCalls==0&&secBase.updateRoleCalls==0&&secSkin.slotUpdateCalls==0&&secSkin.activateCalls==0);
            assert([secSkin pollMilliseconds]==250);
            // Leaving Secure Input -> automatically installs nativeBase with deferred forcedRole="text" & emits applied result!
            secSkin.fakeSecureInput=NO;
            [secSkin tick];
            NSDictionary *defOK=[secSkin consumeDeferredSelectionResult];
            assert(defOK&&[defOK[@"ok"] boolValue]&&[defOK[@"appliedRole"] isEqual:@"text"]);
            assert(!secSkin.activationDeferred&&!secSkin.selectionQueued&&[secSkin.status[@"appliedSelection"] isEqual:@"text"]);
            assert(!secSkin.yielding&&secBase.applyCalls==1&&[secBase.lastForcedRole isEqual:@"text"]);
            assert([secSkin.status[@"streamActive"] boolValue]&&[secSkin.status[@"role"] isEqual:@"text"]);
            // Enter Secure Input mid-session -> 250ms quiet poll; selectRole:@"normal" queued with 0 writes;
            // exit with updateSlotsForForcedRole failure -> rolls back cleanly to "text" and reports ok=NO!
            secSkin.fakeSecureInput=YES;
            [secSkin tick];
            assert(secSkin.yielding&&[secSkin pollMilliseconds]==250);
            NSUInteger updBefore=secBase.updateRoleCalls, slotBefore=secSkin.slotUpdateCalls;
            assert([secSkin selectRole:@"normal"]);
            assert(secSkin.selectionQueued&&[secSkin.status[@"appliedSelection"] isEqual:@"text"]);
            assert(secBase.updateRoleCalls==updBefore&&secSkin.slotUpdateCalls==slotBefore&&[secSkin pollMilliseconds]==250);
            secBase.failUpdateRole=YES;
            secSkin.fakeSecureInput=NO;
            [secSkin tick];
            NSDictionary *defFail=[secSkin consumeDeferredSelectionResult];
            assert(defFail&&![defFail[@"ok"] boolValue]&&[defFail[@"appliedRole"] isEqual:@"text"]);
            assert(secSkin.running&&!secSkin.selectionQueued&&[secSkin.status[@"selection"] isEqual:@"text"]&&[secSkin.status[@"appliedSelection"] isEqual:@"text"]);
            // Retry during Secure Input and succeed on exit
            secBase.failUpdateRole=NO;
            secSkin.fakeSecureInput=YES;
            [secSkin tick];
            assert([secSkin selectRole:@"normal"]&&secSkin.selectionQueued);
            secSkin.fakeSecureInput=NO;
            [secSkin tick];
            NSDictionary *defOK2=[secSkin consumeDeferredSelectionResult];
            assert(defOK2&&[defOK2[@"ok"] boolValue]&&[defOK2[@"appliedRole"] isEqual:@"normal"]);
            assert(!secSkin.yielding&&secBase.updateRoleCalls==updBefore+1&&[secBase.lastForcedRole isEqual:@"normal"]);
            assert([secSkin.status[@"streamActive"] boolValue]&&[secSkin.status[@"role"] isEqual:@"normal"]);
        } @finally {
            secBase.failUpdateRole=NO;
            secSkin.fakeSecureInput=NO;
            [secSkin restore];
        }
        puts("PASS Codex [E/P1-6] Secure Input 250ms quiet poll, 0 writes, queued vs applied & deferred fail rollback");

        // 26. [R4 P1-3] Deferred Secure Input activation MUST NOT report ok=YES if bg=1 fails or first frame silent-drops!
        //     Case A: fakeBackgroundOK=NO on Secure Input exit -> rolls back nativeBase, stops engine, emits ok=NO!
        {
            MockNativeBase *bgBase=[MockNativeBase new];
            bgBase.fakeInstalledSlots=@[@"com.apple.coregraphics.ArrowS",@"com.apple.coregraphics.IBeamS"];
            OfflineRoute2BSkin *bgSkin=[[OfflineRoute2BSkin alloc]initWithRemoteActivity:remote nativeEngine:bgBase];
            bgSkin.fakeManifest=secSkin.fakeManifest;
            @try {
                bgSkin.fakeSecureInput=YES;
                NSDictionary *sr=[bgSkin applyMode:@"full" pointSize:40 forcedRole:@"text"];
                assert([sr[@"ok"] boolValue]&&[sr[@"queued"] boolValue]&&![sr[@"applied"] boolValue]);
                assert(bgSkin.activationDeferred&&bgSkin.selectionQueued);
                bgSkin.fakeBackgroundOK=NO;
                bgSkin.fakeSecureInput=NO;
                [bgSkin tick];
                NSDictionary *res=[bgSkin consumeDeferredSelectionResult];
                assert(res&&![res[@"ok"] boolValue]&&[res[@"appliedRole"] isEqual:@"auto"]);
                assert(!bgSkin.running&&!bgBase.running&&bgBase.restoreCalls>=1);
                assert(![bgSkin.status[@"streamActive"] boolValue]&&!bgSkin.activationDeferred&&!bgSkin.selectionQueued);
            } @finally {
                bgSkin.fakeBackgroundOK=YES;
                bgSkin.fakeSecureInput=NO;
                [bgSkin restore];
            }
        }
        //     Case B: First frame continuously silent-dropped on Secure Input exit -> stays activationDeferred=YES
        //             during pendingCommit (cannot confirm!), then rolls back nativeBase & emits ok=NO on 2nd drop!
        {
            MockNativeBase *dropBase=[MockNativeBase new];
            dropBase.fakeInstalledSlots=@[@"com.apple.coregraphics.ArrowS",@"com.apple.coregraphics.IBeamS"];
            OfflineRoute2BSkin *dropSkin=[[OfflineRoute2BSkin alloc]initWithRemoteActivity:remote nativeEngine:dropBase];
            dropSkin.fakeManifest=secSkin.fakeManifest;
            @try {
                dropSkin.fakeSecureInput=YES;
                NSDictionary *sr=[dropSkin applyMode:@"full" pointSize:40 forcedRole:@"text"];
                assert([sr[@"ok"] boolValue]&&[sr[@"queued"] boolValue]&&![sr[@"applied"] boolValue]);
                dropSkin.fakeDropSeedAdvance=YES;
                dropSkin.fakeSecureInput=NO;
                // Tick 1: base installs, first frame silent-drops -> MUST stay deferred & emit NO premature ok=YES!
                [dropSkin tick];
                assert(dropSkin.running&&dropSkin.activationDeferred&&dropSkin.selectionQueued);
                assert([dropSkin consumeDeferredSelectionResult]==nil);
                // Tick 2 (>=15ms): drop #1 detected, retries frame -> STILL deferred!
                usleep(20000);
                [dropSkin tick];
                assert(dropSkin.running&&dropSkin.activationDeferred&&dropSkin.selectionQueued);
                assert([dropSkin consumeDeferredSelectionResult]==nil);
                // Tick 3 (>=15ms): drop #2 -> rolls back nativeBase, stops engine, emits ok=NO appliedRole=auto!
                usleep(20000);
                [dropSkin tick];
                NSDictionary *res=[dropSkin consumeDeferredSelectionResult];
                assert(res&&![res[@"ok"] boolValue]&&[res[@"appliedRole"] isEqual:@"auto"]);
                assert(!dropSkin.running&&!dropBase.running&&dropBase.restoreCalls>=1);
                assert(![dropSkin.status[@"streamActive"] boolValue]&&!dropSkin.activationDeferred&&!dropSkin.selectionQueued);
            } @finally {
                dropSkin.fakeDropSeedAdvance=NO;
                dropSkin.fakeSecureInput=NO;
                [dropSkin restore];
            }
        }
        //     Case C [R5 P1-3]: Path S known synchronous silent drop (directSlotActive==YES, outSeed==0xAAAAAAAA)
        //                       followed by an UNRELATED foreground custom cursor switch (seed+1 + handlePointerEvent)
        //                       MUST NEVER promote the external seed bump into a deferred activation success!
        {
            MockNativeBase *sDropBase=[MockNativeBase new];
            sDropBase.fakeInstalledSlots=@[@"com.apple.coregraphics.ArrowS",@"com.apple.coregraphics.IBeamS"];
            OfflineRoute2BSkin *sDropSkin=[[OfflineRoute2BSkin alloc]initWithRemoteActivity:remote nativeEngine:sDropBase];
            sDropSkin.fakeManifest=secSkin.fakeManifest;
            @try {
                sDropSkin.fakeSecureInput=YES;
                NSDictionary *sr=[sDropSkin applyMode:@"full" pointSize:40 forcedRole:@"text"];
                assert([sr[@"ok"] boolValue]&&[sr[@"queued"] boolValue]&&![sr[@"applied"] boolValue]);
                assert([sDropSkin selectRole:@"text"]&&sDropSkin.activationDeferred&&sDropSkin.selectionQueued);
                // Force live cursor to match text Frame 0 so exit runs Path S (directSlotActive==YES)!
                NSCursor *textF0=sDropSkin.frameCursors[@"org.local.CatCursorSafe.f.1.0"];
                assert(textF0!=nil);
                sDropSkin.fakeObservedCursor=textF0;
                sDropSkin.fakeDropSeedAdvance=YES;
                sDropSkin.fakeSecureInput=NO;
                // Tick 1: base installs, Path S hits synchronous drop -> directSlotActive=YES, pendingCommit=NO, still deferred!
                [sDropSkin tick];
                assert(sDropSkin.running&&[sDropSkin.status[@"directSlotActive"] boolValue]);
                assert(![[sDropSkin valueForKey:@"pendingCommit"] boolValue]&&![sDropSkin.status[@"streamActive"] boolValue]);
                assert(sDropSkin.activationDeferred&&sDropSkin.selectionQueued&&[sDropSkin consumeDeferredSelectionResult]==nil);
                // Before Tick 2, foreground switches to an unrelated synthetic custom cursor and bumps seed+1!
                NSCursor *unrelatedExt=makeSyntheticCursor(0xAA,0xBB,0xCC,0xDD);
                sDropSkin.fakeObservedCursor=unrelatedExt;
                sDropSkin.fakeSeed++;
                [sDropSkin handlePointerEvent];
                usleep(20000);
                [sDropSkin tick];
                // MUST NOT emit ok=YES! Either already rolled back (ok=NO) or still deferred awaiting 2nd failure!
                NSDictionary *rMid=[sDropSkin consumeDeferredSelectionResult];
                if(rMid){
                    assert(![rMid[@"ok"] boolValue]&&[rMid[@"appliedRole"] isEqual:@"auto"]);
                }else{
                    assert(sDropSkin.activationDeferred&&sDropSkin.selectionQueued);
                    // Even if foreground bumps seed again on next tick while drop persists, MUST still reject & roll back!
                    usleep(20000);
                    [sDropSkin tick];
                    rMid=[sDropSkin consumeDeferredSelectionResult];
                    assert(rMid&&![rMid[@"ok"] boolValue]&&[rMid[@"appliedRole"] isEqual:@"auto"]);
                }
                assert(!sDropSkin.running&&!sDropBase.running&&sDropBase.restoreCalls>=1);
                assert(![sDropSkin.status[@"streamActive"] boolValue]&&!sDropSkin.activationDeferred&&!sDropSkin.selectionQueued);
            } @finally {
                sDropSkin.fakeDropSeedAdvance=NO;
                sDropSkin.fakeSecureInput=NO;
                [sDropSkin restore];
            }
        }
        puts("PASS Codex [R4/R5 P1-3] deferred Secure Input rejects bg-fail, Path P/S drop & external seed+1 spoofing with rollback");
    }
}
int main(int argc,const char **argv){@autoreleasepool{
    NSString *type=(__bridge NSString *)kIOPMAssertionTypeKey,*level=(__bridge NSString *)kIOPMAssertionLevelKey;
    NSString *display=(__bridge NSString *)kIOPMAssertPreventUserIdleDisplaySleep;
    assert(hasDisplayAssertion(@[@{type:display,level:@255}]));
    assert(!hasDisplayAssertion(@[@{type:display,level:@0}]));
    assert(!hasDisplayAssertion(@[@{type:@"PreventUserIdleSystemSleep",level:@255}]));
    assert(!hasDisplayAssertion(@[]));
    assert(matchesUU(@"/Fixture.app",@"/Fixture.app/Contents/Helpers/UURemoteServer"));
    assert(!matchesUU(@"/Fixture.app",@"/Other.app/Contents/Helpers/UURemoteServer"));
    assert(!matchesUU(@"/Fixture.app",@"/Fixture.app/Contents/MacOS/UURemote"));
    puts("PASS display assertion and helper filters");
    checkReconnect();
    checkShake();
    checkRoute2BOffline();
    checkDirectSlotZeroFlicker();
    checkCodexAuditFaultRegressions();
    if(argc==1)return 0;
    if(argc!=2||strcmp(argv[1],"--allow-cursor-changes"))return 64;
    // Opt-in real WindowServer Route 2B integration check (requires no other worker holding engine.lock).
    [NSApplication sharedApplication];[NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];[NSApp finishLaunching];
    int fd=CCAcquireLock(NULL);if(fd<0)return 73;
    FixtureRemote *fixture=[FixtureRemote new];
    CCSkinEngine *liveSkin=[[CCSkinEngine alloc]initWithRemoteActivity:fixture];
    BOOL ok=YES;
    @try {
        NSDictionary *r=[liveSkin applyMode:@"full" pointSize:40];
        ok&=[r[@"ok"] boolValue]&&[liveSkin.status[@"streamActive"] boolValue]&&[liveSkin.status[@"nativeBaseRunning"] boolValue];
        usleep(120000);[liveSkin tick];
        ok&=[liveSkin.status[@"renderedFrames"] unsignedIntegerValue]>=2;
        fixture.active=YES;[liveSkin tick];
        ok&=[liveSkin.status[@"yielding"] boolValue]&&![liveSkin.status[@"nativeBaseRunning"] boolValue];
        fixture.active=NO;usleep(250000);[liveSkin tick];
        ok&=![liveSkin.status[@"yielding"] boolValue]&&[liveSkin.status[@"nativeBaseRunning"] boolValue];
    } @finally {
        NSDictionary *fin=[liveSkin restore];
        ok&=[fin[@"ok"] boolValue]&&[liveSkin.status[@"registeredPrivateCount"] unsignedIntegerValue]==0;
        close(fd);
    }
    printf("%s live Route 2B integration\n",ok?"PASS":"FAIL");
    return ok?0:1;
}}
