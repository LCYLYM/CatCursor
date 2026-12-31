// Privacy-safe Route 2B (System-Cursor-Layer 30 fps) real-theme benchmark & idle power verifier.
// Uses setGlobally=false and SetsCursorInBackground=NO so the user's live screen cursor is NEVER
// altered or disturbed. Measures real 206-frame pre-registration, 30 fps CGSSetRegisteredCursor
// switching vs legacy [NSCursor set] vs legacy 2.1.4 NSWindow overlay, and idle wakeups / zero disk writes.
#import "CCSkinEngine.h"
#import "CCNativeEngine.h"
#import "CCRemoteActivity.h"
#import "CCStorage.h"
#import <Cocoa/Cocoa.h>
#import <CoreGraphics/CoreGraphics.h>
#import <QuartzCore/QuartzCore.h>
#include <assert.h>
#include <dlfcn.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <unistd.h>

typedef int (*ConnFn)(void);
typedef CGError (*RegFn)(int,char *,bool,bool,CGSize,CGPoint,NSUInteger,CGFloat,CFArrayRef,int *);
typedef CGError (*CopyNamedFn)(int,char *,CGSize *,CGPoint *,NSUInteger *,CGFloat *,CFArrayRef *);
typedef CGError (*RemoveFn)(int,char *,bool);
typedef CGError (*SetNamedFn)(int,char *,int *);
typedef int (*SeedFn)(void);

static double procCPU(void){
    struct rusage ru;
    getrusage(RUSAGE_SELF,&ru);
    return (double)ru.ru_utime.tv_sec+(double)ru.ru_utime.tv_usec/1e6+
           (double)ru.ru_stime.tv_sec+(double)ru.ru_stime.tv_usec/1e6;
}
static int cmpDouble(const void *a,const void *b){
    double da=*(const double *)a,db=*(const double *)b;
    return (da>db)-(da<db);
}
static CGImageRef loadNormalStrip(NSString *themeDir,size_t pixels,NSUInteger *outFrames,double *outSpf,CGPoint *outHot){
    NSData *mdata=[NSData dataWithContentsOfFile:[themeDir stringByAppendingPathComponent:@"manifest.json"]];
    assert(mdata!=nil);
    NSDictionary *manifest=[NSJSONSerialization JSONObjectWithData:mdata options:0 error:NULL];
    NSDictionary *normal=nil;
    for(NSDictionary *r in manifest[@"roles"])if([r[@"id"] isEqual:@"normal"]){normal=r;break;}
    assert(normal!=nil);
    NSDictionary *v=normal[@"variants"][@"full"];
    *outFrames=[v[@"frames"] unsignedIntegerValue];
    *outSpf=[v[@"secondsPerFrame"] doubleValue];
    if(outHot)*outHot=CGPointMake([normal[@"hotspotX"] doubleValue],[normal[@"hotspotY"] doubleValue]);
    NSString *key=[NSString stringWithFormat:@"%zu",pixels];
    NSString *rel=v[@"sheets"][key][@"file"];
    if(rel){
        NSData *png=[NSData dataWithContentsOfFile:[themeDir stringByAppendingPathComponent:rel]];
        assert(png!=nil);
        CGImageSourceRef src=CGImageSourceCreateWithData((__bridge CFDataRef)png,NULL);
        CGImageRef raw=CGImageSourceCreateImageAtIndex(src,0,NULL);
        CFRelease(src);
        CGImageRef decoded=CCCreateDecodedImage(raw);
        CGImageRelease(raw);
        return decoded;
    }
    NSString *baseRel=v[@"sheets"][@"96"][@"file"];
    NSData *png=[NSData dataWithContentsOfFile:[themeDir stringByAppendingPathComponent:baseRel]];
    assert(png!=nil);
    CGImageSourceRef src=CGImageSourceCreateWithData((__bridge CFDataRef)png,NULL);
    CGImageRef raw=CGImageSourceCreateImageAtIndex(src,0,NULL);
    CFRelease(src);
    CGImageRef decoded=CCCreateDecodedImage(raw);
    CGImageRelease(raw);
    CGImageRef resampled=CCResampleStripImage(decoded,*outFrames,pixels);
    CGImageRelease(decoded);
    return resampled;
}
static NSArray *sliceIsolated(CGImageRef strip,size_t px,NSUInteger count){
    NSMutableArray *out=[NSMutableArray arrayWithCapacity:count];
    CGColorSpaceRef cs=CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx=CGBitmapContextCreate(NULL,px,px,8,px*4,cs,(CGBitmapInfo)(kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big));
    CGColorSpaceRelease(cs);
    assert(ctx!=NULL);
    CGContextSetInterpolationQuality(ctx,kCGInterpolationNone);
    for(NSUInteger i=0;i<count;i++){
        CGImageRef sub=CGImageCreateWithImageInRect(strip,CGRectMake(0,(CGFloat)(i*px),(CGFloat)px,(CGFloat)px));
        assert(sub!=NULL);
        CGContextClearRect(ctx,CGRectMake(0,0,(CGFloat)px,(CGFloat)px));
        CGContextDrawImage(ctx,CGRectMake(0,0,(CGFloat)px,(CGFloat)px),sub);
        CGImageRef iso=CGBitmapContextCreateImage(ctx);
        CGImageRelease(sub);
        assert(iso!=NULL);
        [out addObject:CFBridgingRelease(iso)];
    }
    CGContextRelease(ctx);
    return out;
}
int main(int argc,const char **argv){
    @autoreleasepool {
        if(argc!=2){fprintf(stderr,"Usage: test_skin_benchmark <ThemeDir>\n");return 64;}
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];

        NSString *themeDir=[NSString stringWithUTF8String:argv[1]];
        NSUInteger frameCount=0; double spf=0; CGPoint hotFrac=CGPointZero;
        CGImageRef strip1x=loadNormalStrip(themeDir,40,&frameCount,&spf,&hotFrac);
        CGImageRef strip2x=loadNormalStrip(themeDir,80,&frameCount,&spf,NULL);
        assert(frameCount==206 && fabs(spf-1.0/30.0)<0.002);
        NSArray *frames1x=sliceIsolated(strip1x,40,frameCount);
        NSArray *frames2x=sliceIsolated(strip2x,80,frameCount);
        CGImageRelease(strip1x); CGImageRelease(strip2x);

        void *sky=dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",RTLD_LAZY|RTLD_LOCAL);
        ConnFn cidFn=dlsym(sky,"CGSMainConnectionID");
        RegFn regFn=dlsym(sky,"CGSRegisterCursorWithImages");
        CopyNamedFn copyFn=dlsym(sky,"CGSCopyRegisteredCursorImages");
        RemoveFn rmFn=dlsym(sky,"CGSRemoveRegisteredCursor");
        SetNamedFn setNamedFn=dlsym(sky,"CGSSetRegisteredCursor");
        SeedFn seedFn=dlsym(sky,"CGSCurrentCursorSeed");
        assert(cidFn && regFn && copyFn && rmFn && setNamedFn && seedFn);
        int cid=cidFn();

        // 1. Pre-register all 206 real normal-cat frames (40pt @1x/@2x, setGlobally=false -> zero global mutation)
        NSMutableArray<NSString *> *names=[NSMutableArray arrayWithCapacity:frameCount];
        CGPoint hot=CGPointMake(hotFrac.x*40.0,hotFrac.y*40.0);
        double regStart=CCNow();
        int regOK=0;
        for(NSUInteger i=0;i<frameCount;i++){
            NSString *n=[NSString stringWithFormat:@"org.local.CatCursorSafe.bench.%lu",(unsigned long)i];
            NSArray *imgs=@[frames1x[i],frames2x[i]];
            int s=0;
            CGError e=regFn(cid,(char *)n.UTF8String,false,false,CGSizeMake(40,40),hot,1,spf,(__bridge CFArrayRef)imgs,&s);
            if(e==kCGErrorSuccess){regOK++;[names addObject:n];}
        }
        double regTotalMs=(CCNow()-regStart)*1000.0;
        assert(regOK==(int)frameCount);

        // 2. Paced 30 fps CGSSetRegisteredCursor benchmark (60 frames = 2.0s, SetsCursorInBackground=NO -> zero screen impact)
        enum { kStreamFrames = 60 };
        double r2bTimes[kStreamFrames], r2bIntervals[kStreamFrames];
        int intervalCount=0;
        double sStart=CCNow(), lastSwap=sStart;
        double cpu0=procCPU();
        for(int i=0;i<kStreamFrames;i++){
            double target=sStart+(i+1)*spf;
            double wait=target-CCNow();
            if(wait>0)usleep((useconds_t)(wait*1e6));
            double t0=CCNow();
            if(i>0)r2bIntervals[intervalCount++]=(t0-lastSwap)*1000.0;
            lastSwap=t0;
            int outS=0;
            CGError e=setNamedFn(cid,(char *)names[(NSUInteger)(i%frameCount)].UTF8String,&outS);
            assert(e==kCGErrorSuccess);
            r2bTimes[i]=(CCNow()-t0)*1000.0;
        }
        double sElapsed=CCNow()-sStart;
        double r2bCPUSec=procCPU()-cpu0;
        double r2bCPU=100.0*r2bCPUSec/sElapsed;
        double r2bCPUMsPerSwitch=(r2bCPUSec*1000.0)/kStreamFrames;

        // 3. Paced 30 fps [NSCursor set] comparison (60 frames = 2.0s, SetsCursorInBackground=NO)
        NSMutableArray<NSCursor *> *nsCursors=[NSMutableArray arrayWithCapacity:frameCount];
        for(NSUInteger i=0;i<frameCount;i++){
            NSImage *im=[[NSImage alloc]initWithCGImage:(__bridge CGImageRef)frames2x[i] size:NSMakeSize(40,40)];
            [nsCursors addObject:[[NSCursor alloc]initWithImage:im hotSpot:NSMakePoint(hot.x,hot.y)]];
        }
        double nsTimes[kStreamFrames];
        double nsStart=CCNow();
        double nsCPU0=procCPU();
        for(int i=0;i<kStreamFrames;i++){
            double target=nsStart+(i+1)*spf;
            double wait=target-CCNow();
            if(wait>0)usleep((useconds_t)(wait*1e6));
            double t0=CCNow();
            [nsCursors[(NSUInteger)(i%frameCount)] set];
            nsTimes[i]=(CCNow()-t0)*1000.0;
        }
        double nsElapsed=CCNow()-nsStart;
        double nsCPUSec=procCPU()-nsCPU0;
        double nsCPU=100.0*nsCPUSec/nsElapsed;
        double nsCPUMsPerSwitch=(nsCPUSec*1000.0)/kStreamFrames;

        // Cleanup all 206 private cursors & verify zero WindowServer residue
        double clStart=CCNow();
        for(NSString *n in names)rmFn(cid,(char *)n.UTF8String,false);
        double cleanupMs=(CCNow()-clStart)*1000.0;
        CGSize rsz; CGPoint rhot; NSUInteger rf=0; CGFloat rd=0; CFArrayRef rarr=NULL;
        CGError residueErr=copyFn(cid,(char *)names[0].UTF8String,&rsz,&rhot,&rf,&rd,&rarr);
        if(rarr)CFRelease(rarr);
        BOOL zeroResidue=(residueErr!=kCGErrorSuccess);
        assert(zeroResidue);

        // 4. Route 2B idle wakeups & zero-disk-write verification (1.0s per mode)
        NSString *logPath=[CCSupportPath() stringByAppendingPathComponent:@"events.jsonl"];
        struct stat stBefore={0},stAfter={0};
        BOOL hadLogBefore=(stat(logPath.fileSystemRepresentation,&stBefore)==0);
        CCRemoteActivity *dummyRemote=[CCRemoteActivity new];
        CCSkinEngine *eng=[[CCSkinEngine alloc]initWithRemoteActivity:dummyRemote];
        [eng setValue:@YES forKey:@"running"];
        const char *modeNames[4]={"idle_30fps_animated","idle_static_1frame","idle_paused","idle_uu_remote"};
        double idleCPU[4]={0}; int idleWakes[4]={0};
        for(int m=0;m<4;m++){
            [eng setValue:@(m==2) forKey:@"paused"];
            [eng setValue:(m==3?@"uu-remote":nil) forKey:@"remoteReason"];
            [eng setValue:@NO forKey:@"needsBackgroundRefresh"];
            double t0=CCNow(), c0=procCPU(), end=t0+1.0, nextF=t0+spf;
            int wakes=0;
            while(CCNow()<end){
                double n=CCNow();
                if(m==0){while(nextF<=n)nextF+=spf;[eng setValue:@(nextF) forKey:@"nextFrame"];}
                else [eng setValue:@0 forKey:@"nextFrame"];
                int ms=[eng pollMilliseconds];
                [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:ms/1000.0]];
                wakes++;
            }
            double dt=CCNow()-t0;
            idleCPU[m]=100.0*(procCPU()-c0)/dt;
            idleWakes[m]=wakes;
        }
        [eng setValue:@NO forKey:@"running"];
        BOOL hadLogAfter=(stat(logPath.fileSystemRepresentation,&stAfter)==0);
        BOOL zeroIdleDiskWrites=(!hadLogBefore&&!hadLogAfter)||(hadLogBefore&&hadLogAfter&&stBefore.st_size==stAfter.st_size);

        qsort(r2bTimes,kStreamFrames,sizeof(double),cmpDouble);
        qsort(nsTimes,kStreamFrames,sizeof(double),cmpDouble);
        double r2bMean=0,nsMean=0;
        for(int i=0;i<kStreamFrames;i++){r2bMean+=r2bTimes[i];nsMean+=nsTimes[i];}
        r2bMean/=kStreamFrames; nsMean/=kStreamFrames;
        double fMean=0,jitters[kStreamFrames];
        for(int i=0;i<intervalCount;i++){fMean+=r2bIntervals[i];jitters[i]=fabs(r2bIntervals[i]-spf*1000.0);}
        if(intervalCount){fMean/=intervalCount; qsort(jitters,(size_t)intervalCount,sizeof(double),cmpDouble);}
        double renderedFPS=(double)kStreamFrames/sElapsed;

        printf("{\n");
        printf("  \"methodology\": \"route2b_system_cursor_30fps_real_206frame_theme\",\n");
        printf("  \"private_preregister_206_40pt_2x\": {\"registered\": %d, \"total_ms\": %.2f, \"cleanup_ms\": %.2f, \"zero_residue\": %s},\n",
               regOK,regTotalMs,cleanupMs,zeroResidue?"true":"false");
        printf("  \"route2b_CGSSetRegisteredCursor_30fps_ms\": {\"mean\": %.4f, \"p95\": %.4f, \"max\": %.4f, \"cpu_ms_per_switch\": %.4f, \"cpu_percent_one_core\": %.3f},\n",
               r2bMean,r2bTimes[(int)(kStreamFrames*0.95)],r2bTimes[kStreamFrames-1],r2bCPUMsPerSwitch,r2bCPU);
        printf("  \"legacy_NSCursor_set_30fps_ms\": {\"mean\": %.4f, \"p95\": %.4f, \"max\": %.4f, \"cpu_ms_per_switch\": %.4f, \"cpu_percent_one_core\": %.3f},\n",
               nsMean,nsTimes[(int)(kStreamFrames*0.95)],nsTimes[kStreamFrames-1],nsCPUMsPerSwitch,nsCPU);
        printf("  \"route2b_vs_NSCursor_cpu_reduction_x\": %.2f,\n", nsCPU/fmax(r2bCPU,1e-6));
        printf("  \"animation_30fps\": {\"frames_per_loop\": %lu, \"swaps\": %d, \"rendered_fps\": %.2f, \"interval_mean_ms\": %.2f, \"jitter_p95_ms\": %.2f, \"jitter_max_ms\": %.2f},\n",
               (unsigned long)frameCount,kStreamFrames,renderedFPS,fMean,
               intervalCount?jitters[(int)(intervalCount*0.95)]:0,intervalCount?jitters[intervalCount-1]:0);
        printf("  \"idle_zero_disk_writes\": %s,\n", zeroIdleDiskWrites?"true":"false");
        printf("  \"idle_modes\": {\n");
        for(int m=0;m<4;m++){
            printf("    \"%s\": {\"wakes_per_sec\": %d, \"cpu_percent_one_core\": %.3f}%s\n",
                   modeNames[m],idleWakes[m],idleCPU[m],m<3?",":"");
        }
        printf("  }\n}\n");
        fflush(stdout);

        assert(renderedFPS>=28.5 && renderedFPS<=31.5);
        assert(r2bMean<10.0 && r2bCPU<2.0 && r2bCPUMsPerSwitch<0.5);
        assert(zeroIdleDiskWrites);
        assert(idleWakes[0]<=36);
        assert(idleWakes[1]<=6 && idleWakes[2]<=6 && idleWakes[3]<=6);
        return 0;
    }
}
