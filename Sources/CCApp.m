#import "CCApp.h"
#import "CCSession.h"
#import "CCStorage.h"
#import "CCSafety.h"
#import <ImageIO/ImageIO.h>
#import <Carbon/Carbon.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <math.h>
#include <string.h>

static NSTextField *label(NSString *text,CGFloat size,BOOL bold){
    NSTextField *f=[NSTextField wrappingLabelWithString:text];
    f.font=bold?[NSFont systemFontOfSize:size weight:NSFontWeightSemibold]:[NSFont systemFontOfSize:size];
    f.selectable=NO;return f;
}
static NSButton *button(NSString *title,id target,SEL action){
    NSButton*b=[NSButton buttonWithTitle:title target:target action:action];b.bezelStyle=NSBezelStyleRounded;return b;
}
static NSStackView *stack(NSArray<NSView*>*views,NSUserInterfaceLayoutOrientation orientation,CGFloat spacing){
    NSStackView*s=[NSStackView stackViewWithViews:views];s.orientation=orientation;s.spacing=spacing;
    s.alignment=orientation==NSUserInterfaceLayoutOrientationVertical?NSLayoutAttributeLeading:NSLayoutAttributeCenterY;
    s.translatesAutoresizingMaskIntoConstraints=NO;return s;
}

@interface CCPreview : NSView
@property(nonatomic,strong) NSDictionary *role;
@property(nonatomic,strong) NSDictionary *variant;
@property(nonatomic,strong) id sheet;
@property(nonatomic,strong) NSTimer *timer;
@property(nonatomic) NSInteger pointSize;
@property(nonatomic) NSInteger pixels;
@property(nonatomic) NSInteger animationFrame;
@property(nonatomic) double started;
@property(nonatomic) NSPoint clickPoint;
@property(nonatomic) BOOL hasClick,paused;
- (void)loadRole:(NSDictionary*)role mode:(NSString*)mode pointSize:(NSInteger)size;
@end
@implementation CCPreview
- (BOOL)isFlipped{return YES;}
- (instancetype)initWithFrame:(NSRect)rect{
    self=[super initWithFrame:rect];if(!self)return nil;self.started=CCNow();self.animationFrame=0;
    __weak CCPreview*weakSelf=self;
    self.timer=[NSTimer timerWithTimeInterval:1.0/30 repeats:YES block:^(NSTimer*t){
        (void)t;CCPreview*s=weakSelf;if(!s||s.paused||!NSApp.isActive||NSApp.isHidden||s.window.isMiniaturized||!(s.window.occlusionState&NSWindowOcclusionStateVisible))return;
        NSInteger n=[s.variant[@"frames"] integerValue];double d=[s.variant[@"secondsPerFrame"] doubleValue];
        if(n>1&&d>0){NSInteger index=(NSInteger)((CCNow()-s.started)/d)%n;if(index!=s.animationFrame){s.animationFrame=index;s.needsDisplay=YES;}}
    }];
    [NSRunLoop.mainRunLoop addTimer:self.timer forMode:NSRunLoopCommonModes];return self;
}
- (void)dealloc{[self.timer invalidate];}
- (void)loadRole:(NSDictionary*)role mode:(NSString*)mode pointSize:(NSInteger)size{
    self.role=role;self.variant=role[@"variants"][mode];self.pointSize=size;self.pixels=size*2;
    self.started=CCNow();self.animationFrame=0;self.hasClick=NO;
    NSDictionary *info=self.variant[@"sheets"][[NSString stringWithFormat:@"%ld",(long)self.pixels]];
    NSData*d=CCAssetData(info,NULL);CGImageSourceRef source=d?CGImageSourceCreateWithData((__bridge CFDataRef)d,NULL):NULL;
    CGImageRef im=source?CGImageSourceCreateImageAtIndex(source,0,NULL):NULL;if(source)CFRelease(source);
    CGImageRef decoded=CCCreateDecodedImage(im);if(im)CGImageRelease(im);self.sheet=decoded?CFBridgingRelease(decoded):nil;self.needsDisplay=YES;[self.window invalidateCursorRectsForView:self];
}
- (void)resetCursorRects{
    [super resetCursorRects];if(!self.sheet)return;
    CGImageRef frame=CGImageCreateWithImageInRect((__bridge CGImageRef)self.sheet,CGRectMake(0,0,self.pixels,self.pixels));if(!frame)return;
    NSImage*image=[[NSImage alloc]initWithCGImage:frame size:NSMakeSize(self.pointSize,self.pointSize)];CGImageRelease(frame);
    NSCursor*c=[[NSCursor alloc]initWithImage:image hotSpot:NSMakePoint([self.role[@"hotspotX"] doubleValue]*self.pointSize,[self.role[@"hotspotY"] doubleValue]*self.pointSize)];
    [self addCursorRect:self.bounds cursor:c];
}
- (void)mouseDown:(NSEvent*)event{self.clickPoint=[self convertPoint:event.locationInWindow fromView:nil];self.hasClick=YES;self.needsDisplay=YES;}
- (void)drawRect:(NSRect)dirty{
    (void)dirty;[NSColor.controlBackgroundColor setFill];NSRectFill(self.bounds);
    CGFloat step=16;for(int y=0;y<(int)ceil(self.bounds.size.height/step);y++)for(int x=0;x<(int)ceil(self.bounds.size.width/step);x++)
        if((x+y)%2==0){[[NSColor.separatorColor colorWithAlphaComponent:0.12] setFill];NSRectFill(NSMakeRect(x*step,y*step,step,step));}
    if(self.sheet){
        CGFloat side=MIN(190,MIN(self.bounds.size.width-40,self.bounds.size.height-30));
        NSRect rect=NSMakeRect((self.bounds.size.width-side)/2,(self.bounds.size.height-side)/2,side,side);
        CGImageRef raw=CGImageCreateWithImageInRect((__bridge CGImageRef)self.sheet,CGRectMake(0,self.animationFrame*self.pixels,self.pixels,self.pixels));
        if(raw){NSImage*im=[[NSImage alloc]initWithCGImage:raw size:NSMakeSize(self.pixels,self.pixels)];CGImageRelease(raw);
            [im drawInRect:rect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:@{NSImageHintInterpolation:@(NSImageInterpolationHigh)}];}
        CGFloat x=rect.origin.x+[self.role[@"hotspotX"] doubleValue]*side,y=rect.origin.y+[self.role[@"hotspotY"] doubleValue]*side;
        [NSColor.controlAccentColor setStroke];NSBezierPath*p=[NSBezierPath bezierPath];p.lineWidth=1.5;
        [p moveToPoint:NSMakePoint(x-7,y)];[p lineToPoint:NSMakePoint(x+7,y)];[p moveToPoint:NSMakePoint(x,y-7)];[p lineToPoint:NSMakePoint(x,y+7)];[p stroke];
    }
    if(self.hasClick){[NSColor.controlAccentColor setStroke];NSBezierPath*p=[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(self.clickPoint.x-8,self.clickPoint.y-8,16,16)];p.lineWidth=2;[p stroke];}
}
@end

@interface CCAppController ()
@property(nonatomic,strong) NSWindow *window;
@property(nonatomic,strong) NSPopover *guide;
@property(nonatomic,strong) NSArray *guideSteps;
@property(nonatomic) NSUInteger guideIndex;
@property(nonatomic,strong) NSTableView *table;
@property(nonatomic,strong) CCPreview *preview;
@property(nonatomic,strong) NSTextField *statusLabel,*detailLabel,*previewLabel,*noteLabel;
@property(nonatomic,strong) NSPopUpButton *modePopup,*sizePopup;
@property(nonatomic,strong) NSButton *applyButton,*confirmButton,*restoreButton,*reconnectButton,*fixedRoleButton,*loginButton;
@property(nonatomic,strong) NSStatusItem *statusItem;
@property(nonatomic,strong) NSTask *worker;
@property(nonatomic,strong) NSPipe *inputPipe,*outputPipe;
@property(nonatomic,strong) NSMutableData *readBuffer;
@property(nonatomic,strong) NSTimer *heartbeat;
@property(nonatomic,strong) NSArray *roles;
@property(nonatomic,strong) NSDictionary *lastEvent;
@property(nonatomic) BOOL ready,busy,active,trial,closing,autoConfirm,suspended,systemEnding;
@property(nonatomic,strong) NSDictionary *confirmedSettings;
@property(nonatomic) double nextRetry;
@property(nonatomic) NSUInteger retryCount;
@property(nonatomic) double trialDeadline;
@property(nonatomic) EventHotKeyRef hotKey;
@property(nonatomic) EventHandlerRef eventHandler;
@end
static OSStatus rescueHotkey(EventHandlerCallRef next,EventRef event,void*context){
    (void)next;(void)event;CCAppController*c=(__bridge CCAppController*)context;[c performSelector:@selector(restore:) withObject:nil];return noErr;
}
@implementation CCAppController
- (NSString*)mode{NSInteger n=self.modePopup.indexOfSelectedItem;return n==1?@"full":n==2?@"smooth":n==3?@"static":@"compatible";}
- (NSInteger)pointSize{return self.sizePopup.indexOfSelectedItem==0?24:self.sizePopup.indexOfSelectedItem==2?48:32;}
- (void)applicationDidFinishLaunching:(NSNotification*)n{
    (void)n;NSError*e=nil;NSDictionary*m=CCLoadManifest(&e);self.roles=m[@"roles"]?:@[];
    [self buildMenu];[self buildWindow];[self buildStatusItem];[self installRescueKey];
    self.confirmedSettings=CCSessionSettings();
    NSDictionary *saved=self.confirmedSettings;
    NSArray *modes=@[@"compatible",@"full",@"smooth",@"static"];
    NSUInteger index=[modes indexOfObject:saved[@"mode"]];if(index!=NSNotFound)[self.modePopup selectItemAtIndex:index];
    NSInteger size=[saved[@"size"] integerValue];if(size)[self.sizePopup selectItemAtIndex:size==24?0:size==48?2:1];
    NSString *role=saved[@"role"];self.fixedRoleButton.state=role&&![role isEqual:@"auto"]?NSControlStateValueOn:NSControlStateValueOff;
    for(NSUInteger i=0;i<self.roles.count;i++)if([self.roles[i][@"id"] isEqual:role])[self.table selectRowIndexes:[NSIndexSet indexSetWithIndex:i] byExtendingSelection:NO];
    self.loginButton.state=saved[@"login"]?([saved[@"login"] boolValue]?NSControlStateValueOn:NSControlStateValueOff):NSControlStateValueOn;
    [self optionsChanged:nil];
    if(![NSProcessInfo.processInfo.arguments containsObject:@"--background"]){[self.window makeKeyAndOrderFront:nil];[NSApp activateIgnoringOtherApps:YES];}
    [[NSDistributedNotificationCenter defaultCenter]addObserver:self selector:@selector(externalStop:) name:CCRestoreNotification() object:nil];
    NSNotificationCenter*nc=NSWorkspace.sharedWorkspace.notificationCenter;
    [nc addObserver:self selector:@selector(systemEnding:) name:NSWorkspaceWillPowerOffNotification object:nil];
    [nc addObserver:self selector:@selector(sessionSuspended:) name:NSWorkspaceWillSleepNotification object:nil];
    [nc addObserver:self selector:@selector(sessionSuspended:) name:NSWorkspaceSessionDidResignActiveNotification object:nil];
    [nc addObserver:self selector:@selector(sessionResumed:) name:NSWorkspaceDidWakeNotification object:nil];
    [nc addObserver:self selector:@selector(sessionResumed:) name:NSWorkspaceSessionDidBecomeActiveNotification object:nil];
    __weak CCAppController*weakSelf=self;
    self.heartbeat=[NSTimer timerWithTimeInterval:0.5 repeats:YES block:^(NSTimer*t){(void)t;CCAppController*s=weakSelf;
        if(s.worker.isRunning)[s send:@{@"cmd":@"ping"}];
        if(!s.closing&&!s.suspended&&[s.confirmedSettings[@"enabled"] boolValue]&&CCNow()>=s.nextRetry&&!s.busy&&!s.active&&!s.trial&&s.retryCount<3){
            s.nextRetry=CCNow()+10;s.retryCount++;
            if(!s.worker.isRunning)[s launchWorker:nil];else if(s.ready)[s resumeConfirmed];
        }
        if(s.trial){NSInteger left=(NSInteger)ceil(MAX(0,s.trialDeadline-CCNow()));s.confirmButton.title=[NSString stringWithFormat:@"保留使用（%ld 秒）",(long)left];
            if(left<=0)s.confirmButton.enabled=NO;}
    }];[NSRunLoop.mainRunLoop addTimer:self.heartbeat forMode:NSRunLoopCommonModes];
    if(!m){[self showStatus:e.localizedDescription error:YES];return;}
    [self launchWorker:nil];
}
- (void)buildMenu{
    NSMenu*main=[NSMenu new];NSMenuItem*appItem=[NSMenuItem new];[main addItem:appItem];
    NSMenu*app=[NSMenu new];appItem.submenu=app;
    NSMenuItem*about=[[NSMenuItem alloc]initWithTitle:@"关于猫猫指针" action:@selector(about:) keyEquivalent:@""];about.target=self;[app addItem:about];
    [app addItem:NSMenuItem.separatorItem];
    NSMenuItem*r=[[NSMenuItem alloc]initWithTitle:@"恢复原指针" action:@selector(restore:) keyEquivalent:@"r"];r.target=self;r.keyEquivalentModifierMask=NSEventModifierFlagCommand|NSEventModifierFlagOption|NSEventModifierFlagControl;[app addItem:r];
    NSMenuItem*hide=[[NSMenuItem alloc]initWithTitle:@"隐藏控制面板" action:@selector(hide:) keyEquivalent:@"h"];hide.target=NSApp;[app addItem:hide];
    NSMenuItem*q=[[NSMenuItem alloc]initWithTitle:@"恢复并退出" action:@selector(terminate:) keyEquivalent:@"q"];q.action=@selector(quit:);q.target=self;[app addItem:q];
    NSMenuItem*windowItem=[NSMenuItem new];windowItem.title=@"窗口";[main addItem:windowItem];NSMenu*w=[NSMenu new];windowItem.submenu=w;
    NSMenuItem*show=[[NSMenuItem alloc]initWithTitle:@"显示猫猫指针" action:@selector(showWindow:) keyEquivalent:@"1"];show.target=self;[w addItem:show];
    NSMenuItem*min=[[NSMenuItem alloc]initWithTitle:@"最小化" action:@selector(performMiniaturize:) keyEquivalent:@"m"];[w addItem:min];
    NSApp.mainMenu=main;
}
- (void)buildStatusItem{
    self.statusItem=[NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    self.statusItem.button.title=@"猫猫 ○";self.statusItem.button.toolTip=@"猫猫指针：尚未启用";
    NSMenu*m=[NSMenu new];
    for(NSArray*entry in @[@[@"打开控制面板",NSStringFromSelector(@selector(showWindow:))],@[@"恢复原指针",NSStringFromSelector(@selector(restore:))],@[@"恢复并退出",NSStringFromSelector(@selector(quit:))]]){
        NSMenuItem*i=[[NSMenuItem alloc]initWithTitle:entry[0] action:NSSelectorFromString(entry[1]) keyEquivalent:@""];i.target=self;[m addItem:i];}
    self.statusItem.menu=m;
}
- (void)buildWindow{
    self.window=[[NSWindow alloc]initWithContentRect:NSMakeRect(0,0,960,800) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
    self.window.title=@"猫猫指针 · 原作全帧皮肤";self.window.delegate=self;self.window.releasedWhenClosed=NO;
    self.window.minSize=NSMakeSize(930,795);[self.window center];
    NSView*root=self.window.contentView;
    NSTextField*title=label(@"猫猫指针",27,YES);
    NSTextField*subtitle=label(@"普通的鼠标指针 V1.5  ·  原作者 HappyCadogt  ·  17 种素材完整内置",13,NO);subtitle.textColor=NSColor.secondaryLabelColor;
    self.statusLabel=label(@"正在启动恢复保护……",13,YES);
    NSButton *author=button(@"原作者 happycatdogt",self,@selector(authorLink:));
    NSButton *adapter=button(@"改装by 生鱼安乐",self,@selector(adapterLink:));
    NSStackView *credits=stack(@[author,adapter],NSUserInterfaceLayoutOrientationHorizontal,8);
    NSStackView*header=stack(@[title,subtitle,credits,self.statusLabel],NSUserInterfaceLayoutOrientationVertical,6);
    self.modePopup=[[NSPopUpButton alloc]initWithFrame:NSZeroRect pullsDown:NO];
    [self.modePopup addItemsWithTitles:@[@"兼容动画 · 每圈最多 24 帧",@"原始全帧 · 30 fps",@"平滑 24 帧 · 时间融合",@"静态 · 故障排查"]];[self.modePopup selectItemAtIndex:1];self.modePopup.target=self;self.modePopup.action=@selector(optionsChanged:);
    self.sizePopup=[[NSPopUpButton alloc]initWithFrame:NSZeroRect pullsDown:NO];[self.sizePopup addItemsWithTitles:@[@"小 · 24 pt",@"标准 · 32 pt",@"大 · 48 pt"]];[self.sizePopup selectItemAtIndex:1];self.sizePopup.target=self;self.sizePopup.action=@selector(optionsChanged:);
    self.applyButton=button(@"试用这套指针",self,@selector(apply:));self.applyButton.keyEquivalent=@"\r";
    self.confirmButton=button(@"保留使用",self,@selector(confirm:));self.confirmButton.hidden=YES;
    self.restoreButton=button(@"恢复原指针",self,@selector(restore:));self.restoreButton.keyEquivalent=@"\x1b";
    self.fixedRoleButton=[NSButton checkboxWithTitle:@"固定使用所选素材" target:self action:@selector(optionsChanged:)];
    NSStackView*options=stack(@[self.modePopup,self.sizePopup,self.fixedRoleButton],NSUserInterfaceLayoutOrientationHorizontal,8);
    NSStackView*actions=stack(@[self.applyButton,self.confirmButton,self.restoreButton],NSUserInterfaceLayoutOrientationHorizontal,8);
    self.loginButton=[NSButton checkboxWithTitle:@"确认后登录自动使用，并在异常退出后恢复运行" target:self action:@selector(loginChanged:)];self.loginButton.state=NSControlStateValueOn;
    NSStackView*controls=stack(@[options,actions,self.loginButton],NSUserInterfaceLayoutOrientationVertical,8);
    self.noteLabel=label(@"默认完整播放原作动画。首次应用有 20 秒自动恢复保护。",12,NO);self.noteLabel.textColor=NSColor.secondaryLabelColor;
    NSScrollView*scroll=[NSScrollView new];scroll.hasVerticalScroller=YES;scroll.borderType=NSBezelBorder;scroll.translatesAutoresizingMaskIntoConstraints=NO;
    self.table=[NSTableView new];NSTableColumn*column=[[NSTableColumn alloc]initWithIdentifier:@"role"];column.title=@"原作素材";column.width=254;[self.table addTableColumn:column];
    self.table.delegate=self;self.table.dataSource=self;self.table.rowHeight=42;self.table.headerView=nil;self.table.intercellSpacing=NSMakeSize(0,2);self.table.selectionHighlightStyle=NSTableViewSelectionHighlightStyleRegular;scroll.documentView=self.table;
    [scroll.widthAnchor constraintEqualToConstant:265].active=YES;
    self.preview=[[CCPreview alloc]initWithFrame:NSMakeRect(0,0,400,300)];self.preview.translatesAutoresizingMaskIntoConstraints=NO;
    self.previewLabel=label(@"",13,YES);
    NSTextField*previewHint=label(@"十字标记为点击热点。勾选“固定使用所选素材”，可在所有应用使用这一款皮肤。",12,NO);previewHint.textColor=NSColor.secondaryLabelColor;
    NSStackView*previewStack=stack(@[self.previewLabel,self.preview,previewHint],NSUserInterfaceLayoutOrientationVertical,10);
    [self.preview.widthAnchor constraintEqualToAnchor:previewStack.widthAnchor].active=YES;
    [self.preview.heightAnchor constraintGreaterThanOrEqualToConstant:220].active=YES;
    NSStackView*middle=stack(@[scroll,previewStack],NSUserInterfaceLayoutOrientationHorizontal,18);middle.alignment=NSLayoutAttributeTop;
    [scroll.heightAnchor constraintEqualToAnchor:middle.heightAnchor].active=YES;[previewStack.heightAnchor constraintEqualToAnchor:middle.heightAnchor].active=YES;
    [middle.heightAnchor constraintGreaterThanOrEqualToConstant:310].active=YES;
    self.detailLabel=label(@"确认后记住当前皮肤。关闭窗口收起到菜单栏；“恢复原指针”停止自动替换，⌘Q 恢复并退出。",12,NO);self.detailLabel.textColor=NSColor.secondaryLabelColor;
    [self.detailLabel.heightAnchor constraintGreaterThanOrEqualToConstant:42].active=YES;
    NSButton*copy=button(@"复制诊断",self,@selector(copyDiagnostics:));NSButton*logs=button(@"打开日志",self,@selector(openLogs:));
    self.reconnectButton=button(@"重新检查 / 连接",self,@selector(launchWorker:));
    NSButton*help=button(@"使用与恢复说明",self,@selector(help:));
    NSButton*tour=button(@"新手引导",self,@selector(startGuide:));
    NSStackView*footer=stack(@[copy,logs,self.reconnectButton,tour,help],NSUserInterfaceLayoutOrientationHorizontal,8);
    NSStackView*all=stack(@[header,controls,self.noteLabel,middle,self.detailLabel,footer],NSUserInterfaceLayoutOrientationVertical,16);
    [root addSubview:all];[NSLayoutConstraint activateConstraints:@[[all.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:22],[all.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-22],[all.topAnchor constraintEqualToAnchor:root.topAnchor constant:20],[all.bottomAnchor constraintEqualToAnchor:root.bottomAnchor constant:-20]]];
    for(NSView*v in @[header,self.noteLabel,middle,self.detailLabel])[v.widthAnchor constraintEqualToAnchor:all.widthAnchor].active=YES;
    if(self.roles.count){[self.table selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];[self optionsChanged:nil];}
    [self updateControls];
}
- (NSInteger)numberOfRowsInTableView:(NSTableView*)table{(void)table;return self.roles.count;}
- (NSView*)tableView:(NSTableView*)table viewForTableColumn:(NSTableColumn*)column row:(NSInteger)row{
    (void)column;NSTableCellView*cell=[table makeViewWithIdentifier:@"roleCell" owner:self];
    if(!cell){cell=[[NSTableCellView alloc]initWithFrame:NSMakeRect(0,0,260,42)];cell.identifier=@"roleCell";
        NSImageView*image=[[NSImageView alloc]initWithFrame:NSMakeRect(7,5,32,32)];cell.imageView=image;[cell addSubview:image];
        NSTextField*f=label(@"",12,NO);f.frame=NSMakeRect(46,3,210,36);f.autoresizingMask=NSViewWidthSizable;cell.textField=f;[cell addSubview:f];}
    NSDictionary*r=self.roles[row];BOOL mapped=[r[@"macIdentifiers"] count]>0;
    cell.textField.stringValue=[NSString stringWithFormat:@"%@  ·  %@ 帧\n%@",r[@"title"],r[@"originalFrames"],mapped?@"系统角色 / 固定使用":@"可固定使用"];
    NSData*d=CCAssetData(r[@"variants"][@"static"][@"sheets"][@"32"],NULL);cell.imageView.image=d?[[NSImage alloc]initWithData:d]:nil;return cell;
}
- (void)tableViewSelectionDidChange:(NSNotification*)n{(void)n;[self optionsChanged:nil];}
- (void)optionsChanged:(id)sender{
    (void)sender;NSInteger row=self.table.selectedRow;if(row<0||row>=(NSInteger)self.roles.count)return;
    NSDictionary*r=self.roles[row];NSString*mode=[self mode];NSDictionary*v=r[@"variants"][mode];
    [self.preview loadRole:r mode:mode pointSize:[self pointSize]];
    NSUInteger n=[v[@"frames"] unsignedIntegerValue];
    self.previewLabel.stringValue=[NSString stringWithFormat:@"%@  ·  %@ / %@ 帧%@",r[@"title"],v[@"frames"],r[@"originalFrames"],n>1?[NSString stringWithFormat:@"  ·  %.3f 秒 / 圈",n*[v[@"secondsPerFrame"] doubleValue]]:@""];
    self.noteLabel.stringValue=[mode isEqual:@"full"]?@"完整播放原作全部动画帧，保留每圈时长。皮肤跟随系统指针类型切换，退出自动恢复。":
        [mode isEqual:@"smooth"]?@"每圈最多24帧：融合采样时刻附近的原始帧，保留循环时长；可能有轻微拖影，不等于24fps。全帧模式独立保留。":
        [mode isEqual:@"static"]?@"静态模式使用原作第一帧；尺寸与热点仍随比例匹配。更改选项后，需要再次点击“试用”。":
        @"兼容动画最多 24 帧，循环时长不变，因此部分动作会较原作跳帧。更改选项后，需要再次点击“试用”。";
    if((self.active||self.trial)&&!self.busy)[self send:@{@"cmd":@"select-role",@"role":self.fixedRoleButton.state==NSControlStateValueOn?r[@"id"]:@"auto"}];
    if(self.active){NSMutableDictionary *saved=[self.confirmedSettings mutableCopy];saved[@"role"]=self.fixedRoleButton.state==NSControlStateValueOn?r[@"id"]:@"auto";[self persist:saved];}
    [self updateControls];
}
- (void)showStatus:(NSString*)text error:(BOOL)error{
    self.statusLabel.stringValue=text?:@"";self.statusLabel.textColor=error?NSColor.systemRedColor:NSColor.labelColor;
}
- (void)updateControls{
    self.preview.paused=self.active||self.trial;
    self.applyButton.enabled=self.ready&&!self.busy&&!self.closing;
    self.restoreButton.enabled=self.worker.isRunning&&!self.busy&&!self.closing;
    self.fixedRoleButton.enabled=!self.busy&&!self.closing;
    self.modePopup.enabled=!self.busy&&!self.closing;self.sizePopup.enabled=!self.busy&&!self.closing;
    self.confirmButton.hidden=!self.trial;self.confirmButton.enabled=self.trial&&!self.busy&&!self.closing;
    self.reconnectButton.enabled=!self.worker.isRunning&&!self.closing;
    self.statusItem.button.title=self.active||self.trial?@"猫猫 ●":@"猫猫 ○";
    self.statusItem.button.toolTip=self.active?@"猫猫指针：已启用；菜单可恢复":self.trial?@"猫猫指针：试用中":@"猫猫指针：未启用";
}
- (BOOL)send:(NSDictionary*)message{
    if(!self.worker.isRunning||!self.inputPipe)return NO;
    NSData*d=[NSJSONSerialization dataWithJSONObject:message options:0 error:NULL];if(!d)return NO;
    NSMutableData*line=[d mutableCopy];[line appendBytes:"\n" length:1];
    ssize_t n=write(self.inputPipe.fileHandleForWriting.fileDescriptor,line.bytes,line.length);
    return n==(ssize_t)line.length;
}
- (void)launchWorker:(id)sender{
    (void)sender;if(self.worker.isRunning)return;
    self.outputPipe.fileHandleForReading.readabilityHandler=nil;
    [self.inputPipe.fileHandleForWriting closeFile];[self.outputPipe.fileHandleForReading closeFile];
    self.ready=NO;self.busy=YES;self.trial=NO;self.active=NO;self.readBuffer=[NSMutableData data];
    self.worker=[NSTask new];self.inputPipe=[NSPipe pipe];self.outputPipe=[NSPipe pipe];
    self.worker.executableURL=NSBundle.mainBundle.executableURL;self.worker.arguments=@[@"--worker"];
    self.worker.standardInput=self.inputPipe.fileHandleForReading;self.worker.standardOutput=self.outputPipe.fileHandleForWriting;
    self.worker.standardError=NSFileHandle.fileHandleWithStandardError;
    __weak CCAppController*weakSelf=self;
    self.worker.terminationHandler=^(NSTask*t){int exitStatus=t.terminationStatus;dispatch_async(dispatch_get_main_queue(),^{CCAppController*s=weakSelf;if(!s||s.worker!=t)return;
        s.ready=NO;s.busy=NO;s.trial=NO;s.active=NO;[s updateControls];
        if(s.closing){[NSApp replyToApplicationShouldTerminate:YES];return;}
        if(exitStatus!=0)[s showStatus:@"工作进程异常退出；独立恢复进程会尝试还原。请保留备份，稍后点击重新检查。" error:YES];
    });};
    NSError*error=nil;if(![self.worker launchAndReturnError:&error]){self.busy=NO;[self showStatus:error.localizedDescription error:YES];[self updateControls];return;}
    [self.inputPipe.fileHandleForReading closeFile];[self.outputPipe.fileHandleForWriting closeFile];
    int input=self.inputPipe.fileHandleForWriting.fileDescriptor;fcntl(input,F_SETFL,fcntl(input,F_GETFL)|O_NONBLOCK);
    __weak NSTask*launchedTask=self.worker;
    self.outputPipe.fileHandleForReading.readabilityHandler=^(NSFileHandle*handle){
        NSData*d=handle.availableData;if(d.length==0){handle.readabilityHandler=nil;return;}
        dispatch_async(dispatch_get_main_queue(),^{CCAppController*s=weakSelf;if(s&&s.worker==launchedTask)[s consume:d];});
    };
    [self showStatus:@"正在检查素材、备份与独立恢复进程……" error:NO];[self updateControls];
}
- (void)consume:(NSData*)chunk{
    [self.readBuffer appendData:chunk];if(self.readBuffer.length>1024*1024){[self showStatus:@"诊断消息超限，已请求停止。" error:YES];[self send:@{@"cmd":@"stop"}];return;}
    while(YES){const void*nl=memchr(self.readBuffer.bytes,'\n',self.readBuffer.length);if(!nl)break;
        NSUInteger length=(const char*)nl-(const char*)self.readBuffer.bytes;
        NSData*line=[self.readBuffer subdataWithRange:NSMakeRange(0,length)];[self.readBuffer replaceBytesInRange:NSMakeRange(0,length+1) withBytes:NULL length:0];
        id m=[NSJSONSerialization JSONObjectWithData:line options:0 error:NULL];if([m isKindOfClass:NSDictionary.class])[self event:m];}
}
- (void)event:(NSDictionary*)m{
    if([m[@"event"] isEqual:@"selection"])return;
    self.lastEvent=m;NSString*event=m[@"event"];BOOL ok=[m[@"ok"] boolValue];self.busy=NO;
    if([event isEqual:@"ready"]){self.ready=ok;self.active=NO;self.trial=NO;self.nextRetry=CCNow()+2;}
    else if([event isEqual:@"trial"]){self.trial=YES;self.active=NO;self.trialDeadline=[m[@"deadline"] doubleValue];
        self.detailLabel.stringValue=[NSString stringWithFormat:@"本次载入 %@ 种皮肤素材。20 秒内不点“保留使用”会自动恢复。",m[@"appliedSlots"]?:@0];}
    else if([event isEqual:@"active"]){self.trial=NO;self.active=YES;self.retryCount=0;self.detailLabel.stringValue=@"皮肤正在播放，面板预览已暂停以降低占用。关闭窗口或 ⌘H 收起面板继续使用；恢复按钮、⌃⌥⌘R 或退出可还原并停止自动替换。";}
    else if([event isEqual:@"restored"]){self.trial=NO;self.active=NO;
        self.detailLabel.stringValue=ok?@"已结束本次主题会话。素材与程序仍保留，随时可以再次启用。":@"恢复未完全通过，备份仍保留。请复制诊断，必要时运行紧急恢复；不要先删除数据目录。";
        if(self.closing){self.closing=NO;[NSApp replyToApplicationShouldTerminate:NO];}}
    else if([event isEqual:@"stopped"]){self.trial=NO;self.active=NO;if(self.closing)[NSApp replyToApplicationShouldTerminate:YES];}
    else if([event isEqual:@"error"]||[event isEqual:@"fatal"]){self.trial=NO;self.active=NO;
        if([event isEqual:@"fatal"])self.ready=NO;
        self.detailLabel.stringValue=[NSString stringWithFormat:@"%@\n%@",[m[@"errors"] isKindOfClass:NSArray.class]?[m[@"errors"] componentsJoinedByString:@"；"]:@"",@"完整记录可通过“复制诊断”或“打开日志”查看。恢复失败时不会清除备份。"];
        if(self.closing){self.closing=NO;[NSApp replyToApplicationShouldTerminate:NO];}}
    [self showStatus:[event isEqual:@"active"]?@"正在使用猫猫指针；关闭窗口收起面板，恢复按钮可停止自动替换。":(m[@"message"]?:event) error:!ok];[self updateControls];
    if([event isEqual:@"trial"]&&self.autoConfirm){self.autoConfirm=NO;[self confirm:nil];}
    if([event isEqual:@"active"]){
        NSMutableDictionary *settings=[self.confirmedSettings mutableCopy]?:[NSMutableDictionary new];settings[@"enabled"]=@YES;
        [self persist:settings];
    }
}
- (NSArray*)conflictingApps{
    NSMutableArray*names=[NSMutableArray array];for(NSRunningApplication*a in NSWorkspace.sharedWorkspace.runningApplications){
        NSString*b=a.bundleIdentifier.lowercaseString?:@"";NSString*n=a.localizedName.lowercaseString?:@"";
        if([b containsString:@"mousecape"]||[b containsString:@"macursor"]||[n isEqual:@"mousecape"]||[n isEqual:@"macursor"])[names addObject:a.localizedName?:b];}
    return names;
}
- (void)apply:(id)sender{
    (void)sender;if(!self.ready||self.busy)return;self.autoConfirm=NO;self.retryCount=0;
    NSArray*conflicts=[self conflictingApps];if(conflicts.count){NSAlert*a=[NSAlert new];a.messageText=@"请先退出其他指针主题程序";a.informativeText=[NSString stringWithFormat:@"检测到：%@。同时运行可能互相覆盖恢复结果。请退出它们，再点击试用。",[conflicts componentsJoinedByString:@"、"]];[a runModal];return;}
    NSMutableDictionary *saved=[self.confirmedSettings mutableCopy]?:[NSMutableDictionary new];saved[@"enabled"]=@NO;[self persist:saved];
    self.busy=YES;self.trial=NO;[self updateControls];[self showStatus:@"正在载入皮肤并启动 20 秒恢复保护……" error:NO];
    if(![self send:@{@"cmd":@"activate",@"mode":[self mode],@"size":@([self pointSize]),@"role":self.fixedRoleButton.state==NSControlStateValueOn?self.roles[MAX(0,self.table.selectedRow)][@"id"]:@"auto"}]){self.busy=NO;[self showStatus:@"无法连接工作进程，请重新检查。" error:YES];[self updateControls];}
}
- (void)confirm:(id)sender{(void)sender;if(self.trial&&!self.busy){
    if(![self.confirmedSettings[@"enabled"] boolValue]){
        NSDictionary *settings=@{@"enabled":@NO,@"login":@(self.loginButton.state==NSControlStateValueOn),@"mode":[self mode],@"size":@([self pointSize]),@"role":self.fixedRoleButton.state==NSControlStateValueOn?self.roles[MAX(0,self.table.selectedRow)][@"id"]:@"auto"};
        if(![self persist:settings])return;
        NSError *error=nil;if(!CCSetLoginAgent([settings[@"login"] boolValue],&error)){[self showStatus:error.localizedDescription error:YES];return;}
    }
self.busy=YES;[self updateControls];if(![self send:@{@"cmd":@"confirm"}]){self.busy=NO;[self showStatus:@"确认未送达，请等待自动恢复或重新连接。" error:YES];[self updateControls];}}}
- (void)restore:(id)sender{(void)sender;[self disableAutomatic];if(self.worker.isRunning){self.busy=YES;[self updateControls];[self send:@{@"cmd":@"restore"}];}else [self launchWorker:nil];}
- (void)systemEnding:(NSNotification*)n{(void)n;self.systemEnding=YES;}
- (void)sessionSuspended:(NSNotification*)n{(void)n;self.suspended=YES;self.autoConfirm=NO;if(self.worker.isRunning)[self send:@{@"cmd":@"restore"}];}
- (void)sessionResumed:(NSNotification*)n{(void)n;self.suspended=NO;self.retryCount=0;self.nextRetry=CCNow()+2;}
- (void)showWindow:(id)sender{(void)sender;[self.window makeKeyAndOrderFront:nil];[NSApp activateIgnoringOtherApps:YES];}
- (void)quit:(id)sender{(void)sender;[self disableAutomatic];[NSApp terminate:nil];}
- (void)externalStop:(NSNotification*)n{(void)n;[self disableAutomatic];[NSApp terminate:nil];}
- (BOOL)windowShouldClose:(NSWindow*)w{[self endGuide:nil];[w orderOut:nil];return NO;}
- (BOOL)applicationShouldHandleReopen:(NSApplication*)app hasVisibleWindows:(BOOL)flag{(void)app;(void)flag;[self showWindow:nil];return YES;}
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication*)app{
    (void)app;if(!self.systemEnding)[self disableAutomatic];if(!self.worker.isRunning)return NSTerminateNow;
    if(self.closing)return NSTerminateLater;self.closing=YES;[self updateControls];
    [self showStatus:@"正在恢复原指针并退出……" error:NO];
    if(![self send:@{@"cmd":@"stop"}]){[self.inputPipe.fileHandleForWriting closeFile];}
    return NSTerminateLater;
}
- (void)applicationWillTerminate:(NSNotification*)n{
    (void)n;[self.heartbeat invalidate];self.outputPipe.fileHandleForReading.readabilityHandler=nil;
    if(self.hotKey)UnregisterEventHotKey(self.hotKey);if(self.eventHandler)RemoveEventHandler(self.eventHandler);
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];[[NSDistributedNotificationCenter defaultCenter]removeObserver:self];
    [NSStatusBar.systemStatusBar removeStatusItem:self.statusItem];
}
- (void)installRescueKey{
    EventTypeSpec type={kEventClassKeyboard,kEventHotKeyPressed};EventHandlerRef handler=NULL;EventHotKeyRef key=NULL;
    OSStatus e=InstallApplicationEventHandler(rescueHotkey,1,&type,(__bridge void*)self,&handler);
    if(e==noErr){EventHotKeyID ident={'CCSR',1};e=RegisterEventHotKey(kVK_ANSI_R,cmdKey|optionKey|controlKey,ident,GetApplicationEventTarget(),0,&key);}
    self.eventHandler=handler;self.hotKey=key;if(e!=noErr)CCLog(@"Global restore shortcut unavailable (possibly reserved); buttons and watchdog remain available.");
}
- (void)copyDiagnostics:(id)sender{
    (void)sender;NSDictionary*d=@{@"app":@"CatCursorSafe 1.2.0",@"os":NSProcessInfo.processInfo.operatingSystemVersionString,
        @"modeSelected":[self mode],@"pointSizeSelected":@([self pointSize]),@"lastWorkerEvent":self.lastEvent?:@{},
        @"notice":@"此诊断不含屏幕截图、键盘输入或其他应用内容。"};
    NSData*data=[NSJSONSerialization dataWithJSONObject:d options:NSJSONWritingPrettyPrinted error:NULL];
    [NSPasteboard.generalPasteboard clearContents];[NSPasteboard.generalPasteboard setString:[[NSString alloc]initWithData:data encoding:NSUTF8StringEncoding] forType:NSPasteboardTypeString];
    self.detailLabel.stringValue=@"诊断已复制到剪贴板。日志文件记录启用和恢复详情。";
}
- (void)openLogs:(id)sender{(void)sender;CCEnsureSupport(NULL);[NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:CCSupportPath()]];}
- (void)help:(id)sender{
    (void)sender;NSString*p=[NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"帮助.html"];
    [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:p]];
}
- (BOOL)persist:(NSDictionary*)settings{
    NSError *error=nil;if(!CCSaveSessionSettings(settings,&error)){[self showStatus:error.localizedDescription error:YES];return NO;}
    self.confirmedSettings=settings;return YES;
}
- (void)disableAutomatic{
    self.autoConfirm=NO;NSMutableDictionary*s=[self.confirmedSettings mutableCopy]?:[NSMutableDictionary new];s[@"enabled"]=@NO;[self persist:s];
}
- (void)resumeConfirmed{
    if(!self.ready||self.busy||self.suspended||![self.confirmedSettings[@"enabled"] boolValue])return;
    if([self conflictingApps].count){[self showStatus:@"检测到其他指针程序，自动使用已暂停。退出其他程序后可重新试用。" error:YES];return;}
    self.autoConfirm=YES;self.busy=YES;
    NSDictionary*s=self.confirmedSettings;
    if(![self send:@{@"cmd":@"activate",@"mode":s[@"mode"]?:@"full",@"size":s[@"size"]?:@32,@"role":s[@"role"]?:@"auto"}]){self.busy=NO;self.autoConfirm=NO;}
    [self updateControls];
}
- (void)loginChanged:(id)sender{
    (void)sender;BOOL enabled=self.loginButton.state==NSControlStateValueOn;
    NSMutableDictionary*s=[self.confirmedSettings mutableCopy]?:[NSMutableDictionary new];s[@"login"]=@(enabled);
    NSError *error=nil;if(!CCSetLoginAgent(enabled,&error)){self.loginButton.state=NSControlStateValueOff;s[@"login"]=@NO;[self showStatus:error.localizedDescription error:YES];}
    [self persist:s];
}
- (void)authorLink:(id)sender{(void)sender;[NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"https://b23.tv/9GbiRGo"]];}
- (void)adapterLink:(id)sender{(void)sender;[NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:@"https://github.com/LCYLYM"]];}
- (void)startGuide:(id)sender{
    (void)sender;[self.guide close];
    NSData *data=[NSData dataWithContentsOfFile:[NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"Tutorial.json"]];
    self.guideSteps=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]:nil;
    self.guideIndex=0;[self showGuideStep];
}
- (void)showGuideStep{
    [self.guide close];if(self.guideIndex>=self.guideSteps.count)return;
    NSDictionary *step=self.guideSteps[self.guideIndex];
    NSViewController *content=[NSViewController new];content.view=[[NSView alloc]initWithFrame:NSMakeRect(0,0,370,210)];
    NSTextField *heading=label(step[@"title"],16,YES);heading.frame=NSMakeRect(18,170,334,25);[content.view addSubview:heading];
    NSTextField *body=label(step[@"body"],13,NO);body.frame=NSMakeRect(18,58,334,108);[content.view addSubview:body];
    NSButton *end=button(@"结束引导",self,@selector(endGuide:));end.frame=NSMakeRect(16,14,100,30);[content.view addSubview:end];
    NSButton *next=button(self.guideIndex+1==self.guideSteps.count?@"完成":@"下一步",self,@selector(nextGuide:));next.frame=NSMakeRect(252,14,100,30);[content.view addSubview:next];
    NSDictionary *anchors=@{@"options":self.modePopup,@"apply":self.applyButton,@"confirm":self.confirmButton.hidden?self.applyButton:self.confirmButton,@"login":self.loginButton,@"restore":self.restoreButton};
    NSView *anchor=anchors[step[@"anchor"]]?:self.applyButton;
    self.guide=[NSPopover new];self.guide.behavior=NSPopoverBehaviorApplicationDefined;self.guide.contentViewController=content;self.guide.contentSize=NSMakeSize(370,210);
    [self.guide showRelativeToRect:anchor.bounds ofView:anchor preferredEdge:NSRectEdgeMaxY];
}
- (void)nextGuide:(id)sender{
    (void)sender;NSDictionary *step=self.guideSteps[self.guideIndex];NSString *requirement=step[@"requires"];
    if(([requirement isEqual:@"trial"]&&!self.trial&&!self.active)||([requirement isEqual:@"active"]&&!self.active)){
        [self showStatus:[requirement isEqual:@"active"]?@"请先在倒计时内点击保留使用，再继续引导。":@"请先点击面板中的试用按钮。" error:NO];return;
    }
    self.guideIndex++;[self showGuideStep];
}
- (void)endGuide:(id)sender{(void)sender;[self.guide close];self.guide=nil;}
- (void)about:(id)sender{[self help:sender];}
@end
