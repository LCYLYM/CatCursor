// Read only position metadata for the supplied skin window; retain aggregate errors.
#import <Cocoa/Cocoa.h>
#include <math.h>
#include <unistd.h>
int main(int argc,const char *argv[]){@autoreleasepool{
 if(argc!=6)return 64;[NSApplication sharedApplication];int window=atoi(argv[1]);double hotX=atof(argv[2]),hotY=atof(argv[3]),duration=atof(argv[4]);NSString*out=[NSString stringWithUTF8String:argv[5]];
 double top=NSMaxY(NSScreen.screens.firstObject.frame),end=NSProcessInfo.processInfo.systemUptime+duration;NSPoint prior=NSEvent.mouseLocation;NSMutableArray *moving=[NSMutableArray array],*idle=[NSMutableArray array];NSUInteger missing=0,coordinateDisagreements=0;double coordinateDifferenceMax=0;
 while(NSProcessInfo.processInfo.systemUptime<end){@autoreleasepool{
  NSPoint appKitPoint=NSEvent.mouseLocation;CGEventRef event=CGEventCreate(NULL);CGPoint cgPoint=CGEventGetLocation(event);CFRelease(event);
  NSPoint pointer=NSMakePoint(cgPoint.x,top-cgPoint.y);double sourceError=hypot(pointer.x-appKitPoint.x,pointer.y-appKitPoint.y);if(sourceError>1)coordinateDisagreements++;coordinateDifferenceMax=MAX(coordinateDifferenceMax,sourceError);NSArray *windows=CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow,window));NSDictionary *entry=nil;for(NSDictionary *candidate in windows)if([candidate[(__bridge NSString*)kCGWindowNumber] intValue]==window){entry=candidate;break;}
  CGRect rect;BOOL valid=entry&&CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)entry[(__bridge NSString*)kCGWindowBounds],&rect);
  if(valid){double error=hypot(pointer.x-hotX-rect.origin.x,top-pointer.y-hotY-rect.origin.y);BOOL changed=hypot(pointer.x-prior.x,pointer.y-prior.y)>0.5;[(changed?moving:idle)addObject:@(error)];}else missing++;prior=pointer;usleep(4000);
 }}
 NSMutableDictionary *result=[NSMutableDictionary dictionaryWithDictionary:@{@"coordinateSourceDisagreements":@(coordinateDisagreements),@"coordinateDifferenceMaxPoints":@(coordinateDifferenceMax),@"missingWindows":@(missing),@"movingSamples":@(moving.count),@"idleSamples":@(idle.count)}];
 for(NSString *name in @[@"moving",@"idle"]){NSArray *a=[([name isEqual:@"moving"]?moving:idle) sortedArrayUsingSelector:@selector(compare:)];if(a.count){result[[name stringByAppendingString:@"ErrorP95Points"]]=a[MIN(a.count-1,(NSUInteger)(a.count*.95))];result[[name stringByAppendingString:@"ErrorMaxPoints"]]=a.lastObject;}}
 [[NSJSONSerialization dataWithJSONObject:result options:NSJSONWritingPrettyPrinted error:NULL]writeToFile:out atomically:YES];return 0;
}}
