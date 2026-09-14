// Independent AppKit consumer for live cursor role and visibility verification.
#import <Cocoa/Cocoa.h>
#include <dlfcn.h>
#include <unistd.h>
int main(int argc,const char*argv[]){@autoreleasepool{
    [NSApplication sharedApplication];void *h=dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",RTLD_LAZY);
    int(*cid)(void)=dlsym(h,"CGSMainConnectionID");CGError(*property)(int,int,CFStringRef,CFTypeRef)=dlsym(h,"CGSSetConnectionProperty");bool(*visible)(void)=dlsym(h,"CGCursorIsVisible");
    NSCursor *held=nil;
    if(argc>1&&strcmp(argv[1],"inspect")!=0){NSDictionary *roles=@{@"normal":NSCursor.arrowCursor,@"text":NSCursor.IBeamCursor,@"link":NSCursor.pointingHandCursor,@"precision":NSCursor.crosshairCursor,@"unavailable":NSCursor.operationNotAllowedCursor,@"horizontal":NSCursor.resizeLeftRightCursor,@"vertical":NSCursor.resizeUpDownCursor,@"move":NSCursor.openHandCursor};
        NSCursor *cursor=roles[[NSString stringWithUTF8String:argv[1]]];if(!cursor)return 64;
        if(!cid||!property||property(cid(),cid(),CFSTR("SetsCursorInBackground"),kCFBooleanTrue))return 1;
        held=cursor;[cursor set];usleep(20000);
    }
    NSArray *windows=CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly,kCGNullWindowID));NSMutableArray *skins=[NSMutableArray array];
    for(NSDictionary *window in windows)if([window[(__bridge NSString*)kCGWindowNumber] intValue]==atoi(getenv("CC_TEST_WINDOW")?:"0"))[skins addObject:@{@"number":window[(__bridge NSString*)kCGWindowNumber],@"bounds":window[(__bridge NSString*)kCGWindowBounds],@"alpha":window[(__bridge NSString*)kCGWindowAlpha],@"layer":window[(__bridge NSString*)kCGWindowLayer]}];
    NSData *data=[NSJSONSerialization dataWithJSONObject:@{@"systemCursorVisible":visible?@(visible()):NSNull.null,@"skinWindows":skins} options:0 error:NULL];fwrite(data.bytes,1,data.length,stdout);puts("");fflush(stdout);
    if(argc>2){double end=NSDate.timeIntervalSinceReferenceDate+atof(argv[2]);while(NSDate.timeIntervalSinceReferenceDate<end){[held set];usleep(10000);}}return 0;
}}
