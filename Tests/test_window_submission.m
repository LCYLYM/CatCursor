// Compare the same window before and after servicing AppKit's deferred updates.
#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#include <unistd.h>
static void drain(void){NSEvent*event;while((event=[NSApp nextEventMatchingMask:NSEventMaskAny untilDate:NSDate.distantPast inMode:NSDefaultRunLoopMode dequeue:YES]))[NSApp sendEvent:event];}
static BOOL bounds(NSWindow*window,CGRect*rect){NSArray*list=CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow,(CGWindowID)window.windowNumber));for(NSDictionary*entry in list)if([entry[(__bridge NSString*)kCGWindowNumber] integerValue]==window.windowNumber)return CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)entry[(__bridge NSString*)kCGWindowBounds],rect);return NO;}
int main(int argc,const char*argv[]){if(argc!=2||strcmp(argv[1],"--allow-window-display"))return 64;@autoreleasepool{
 [NSApplication sharedApplication];[NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];[NSApp finishLaunching];
 NSPanel*p=[[NSPanel alloc]initWithContentRect:NSMakeRect(300,300,24,24) styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];p.title=@"CatCursor position diagnostic";p.ignoresMouseEvents=YES;p.hasShadow=NO;p.level=NSFloatingWindowLevel;p.backgroundColor=NSColor.systemTealColor;p.releasedWhenClosed=NO;[p orderFrontRegardless];[CATransaction flush];int failed=0;
 for(int explicitFlush=0;explicitFlush<2;explicitFlush++){
  int deferred=0,missing=0;double maxDifference=0,maxCall=0,t=NSProcessInfo.processInfo.systemUptime;
  for(int i=0;i<120;i++){@autoreleasepool{usleep(4000);drain();double started=NSProcessInfo.processInfo.systemUptime;
   [p setFrameOrigin:NSMakePoint(300+(i%60)*2,300)];[p.contentView displayIfNeeded];if(explicitFlush)[CATransaction flush];maxCall=MAX(maxCall,(NSProcessInfo.processInfo.systemUptime-started)*1000);
   CGRect immediate,settled;BOOL first=bounds(p,&immediate);drain();BOOL second=bounds(p,&settled);if(!first||!second){missing++;continue;}
   double difference=hypot(immediate.origin.x-settled.origin.x,immediate.origin.y-settled.origin.y);if(difference>.1)deferred++;maxDifference=MAX(maxDifference,difference);
  }}printf("explicitFlush=%d changedAfterRunLoop=%d/120 missing=%d maxDifference=%.2fpt maxCall=%.2fms duration=%.2fs\n",explicitFlush,deferred,missing,maxDifference,maxCall,NSProcessInfo.processInfo.systemUptime-t);fflush(stdout);if(explicitFlush&&(deferred||missing))failed=1;
 }[p orderOut:nil];[p close];return failed;
}}
