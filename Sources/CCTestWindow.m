#import <Cocoa/Cocoa.h>
@interface CCTestCursorView:NSView
@property(nonatomic,strong) NSArray *cursors,*names;
@property(nonatomic) NSUInteger clicks;
@end
@implementation CCTestCursorView
- (BOOL)isFlipped{return YES;}
- (instancetype)initWithFrame:(NSRect)frame{self=[super initWithFrame:frame];if(self){self.cursors=@[NSCursor.arrowCursor,NSCursor.IBeamCursor,NSCursor.pointingHandCursor,NSCursor.crosshairCursor,NSCursor.operationNotAllowedCursor,NSCursor.resizeLeftRightCursor,NSCursor.resizeUpDownCursor,NSCursor.openHandCursor,NSCursor.closedHandCursor];self.names=@[@"普通选择",@"文本选择",@"链接选择",@"精确选择",@"不可用",@"水平调整",@"垂直调整",@"移动（张手）",@"移动（握手）"];}return self;}
- (void)resetCursorRects{[super resetCursorRects];for(NSUInteger i=0;i<self.cursors.count;i++)[self addCursorRect:NSMakeRect((i%3)*220,(i/3)*150,220,150) cursor:self.cursors[i]];}
- (void)drawRect:(NSRect)dirty{(void)dirty;[[NSColor colorWithWhite:0.96 alpha:1]setFill];NSRectFill(self.bounds);for(NSUInteger i=0;i<self.names.count;i++){NSRect r=NSMakeRect((i%3)*220+5,(i/3)*150+5,210,140);[[NSColor colorWithWhite:i%2?0.88:0.94 alpha:1]setFill];[[NSBezierPath bezierPathWithRoundedRect:r xRadius:10 yRadius:10]fill];[self.names[i] drawAtPoint:NSMakePoint(r.origin.x+18,r.origin.y+18) withAttributes:@{NSFontAttributeName:[NSFont systemFontOfSize:18],NSForegroundColorAttributeName:NSColor.blackColor}];}[[NSString stringWithFormat:@"已收到 %lu 次真实点击",(unsigned long)self.clicks]drawAtPoint:NSMakePoint(16,458) withAttributes:@{NSFontAttributeName:[NSFont systemFontOfSize:14],NSForegroundColorAttributeName:NSColor.blackColor}];}
- (void)mouseDown:(NSEvent*)event{NSPoint p=[self convertPoint:event.locationInWindow fromView:nil];NSInteger index=(NSInteger)(p.y/150)*3+(NSInteger)(p.x/220);if(index>=0&&index<(NSInteger)self.cursors.count)[(NSCursor*)self.cursors[index] set];self.clicks++;self.needsDisplay=YES;}
@end
@interface CCTestDelegate:NSObject<NSApplicationDelegate,NSWindowDelegate>
@property(nonatomic,strong) NSWindow *window;
@end
@implementation CCTestDelegate
- (void)applicationDidFinishLaunching:(NSNotification*)note{(void)note;self.window=[[NSWindow alloc]initWithContentRect:NSMakeRect(0,0,660,490) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];self.window.title=@"指针交互验证";self.window.contentView=[[CCTestCursorView alloc]initWithFrame:NSMakeRect(0,0,660,490)];self.window.delegate=self;self.window.releasedWhenClosed=NO;[self.window center];[self.window makeKeyAndOrderFront:nil];[NSApp activateIgnoringOtherApps:YES];}
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication*)app{(void)app;return YES;}
@end
int CCRunCursorTestWindow(void){[NSApplication sharedApplication];[NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];__attribute__((objc_precise_lifetime)) CCTestDelegate*d=[CCTestDelegate new];NSApp.delegate=d;[NSApp run];return 0;}
