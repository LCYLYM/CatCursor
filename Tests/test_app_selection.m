// Links the REAL production build/arm64/CCApp.o object to verify Codex [E]:
// 1. Burst select-role text(ok) -> link(ok) -> text(fail) aligns UI and persisted settings to "link" (never "text").
// 2. Secure Input queued reply does NOT persist early and blocks trial confirm until applied or rolled back.
#import "CCApp.h"
#import "CCSession.h"
#import "CCStorage.h"
#include <assert.h>
#include <stdio.h>

// Safe in-memory session/login-agent stubs: test_app_selection NEVER touches LaunchAgents or user preferences!
NSDictionary *CCSessionSettings(void){return @{};}
BOOL CCSaveSessionSettings(NSDictionary *settings,NSError **error){(void)settings;(void)error;return YES;}
BOOL CCSetLoginAgent(BOOL enabled,NSError **error){(void)enabled;(void)error;return YES;}
int CCRunSupervisor(void){return 0;}
int CCLockGUI(void){return -1;}

@interface CCAppController (SelectionTestAccess)
@property(nonatomic,strong) NSArray *roles;
@property(nonatomic,strong) NSDictionary *confirmedSettings;
@property(nonatomic,copy) NSString *runningBackend,*runningMode,*confirmedAppliedRole;
@property(nonatomic) NSInteger selectedRoleIndex,runningSize;
@property(nonatomic) NSUInteger retryCount;
@property(nonatomic) BOOL ready,busy,active,trial,paused,closing,autoConfirm,suspended,fixedRole,hasPendingRoleSelection,roleSelectionQueued,activationDeferred;
- (NSString *)selectedRoleID;
- (void)selectRoleTile:(NSButton *)sender;
- (void)togglePinRole:(id)sender;
- (void)apply:(id)sender;
- (void)confirm:(id)sender;
- (void)resumeConfirmed;
- (void)sessionSuspended:(NSNotification *)n;
- (void)sessionResumed:(NSNotification *)n;
- (void)event:(NSDictionary *)m;
- (BOOL)send:(NSDictionary *)message;
- (BOOL)persist:(NSDictionary *)settings;
- (void)syncStageAndStrip;
- (void)updateControls;
- (void)showFeedback:(NSString *)text error:(BOOL)error;
@end

@interface MemoryAppController : CCAppController
@property(nonatomic,strong) NSMutableArray<NSDictionary *> *sentCommands;
@property(nonatomic,strong) NSMutableArray<NSDictionary *> *persistedSnapshots;
@property(nonatomic,copy) NSString *lastFeedback;
@end
@implementation MemoryAppController
- (instancetype)init{
    self=[super init];
    if(self){
        _sentCommands=[NSMutableArray array];
        _persistedSnapshots=[NSMutableArray array];
    }
    return self;
}
- (BOOL)send:(NSDictionary *)message{[self.sentCommands addObject:[message copy]];return YES;}
- (BOOL)persist:(NSDictionary *)settings{
    self.confirmedSettings=[settings copy];
    [self.persistedSnapshots addObject:[settings copy]];
    return YES;
}
- (void)syncStageAndStrip{}
- (void)updateControls{}
- (void)showFeedback:(NSString *)text error:(BOOL)error{(void)error;self.lastFeedback=text;}
- (NSArray *)conflictingApps{return @[];}
- (NSString *)selectedBackend{return @"skin";}
- (NSString *)selectedMode{return @"full";}
- (NSInteger)selectedPointSize{return 40;}
@end

int main(void){@autoreleasepool{
    [NSApplication sharedApplication];
    MemoryAppController *app=[MemoryAppController new];
    app.roles=@[
        @{@"id":@"normal",@"title":@"正常"},
        @{@"id":@"text",@"title":@"文本"},
        @{@"id":@"link",@"title":@"链接"}
    ];
    app.runningBackend=@"skin";
    app.runningMode=@"full";
    app.runningSize=40;
    app.ready=YES;
    app.active=YES;
    app.confirmedSettings=@{@"enabled":@YES,@"backend":@"skin",@"mode":@"full",@"size":@40,@"role":@"auto"};
    app.confirmedAppliedRole=@"auto";
    app.selectedRoleIndex=0;
    app.fixedRole=NO;

    // 1. Codex [E] exact repro: burst text(seq=1) -> link(seq=2) -> text(seq=3), replies ok, ok, fail
    NSButton *bText=[NSButton new]; bText.tag=1;
    NSButton *bLink=[NSButton new]; bLink.tag=2;
    app.selectedRoleIndex=1;
    [app togglePinRole:nil];   // sends text (seq=1)
    [app selectRoleTile:bLink]; // sends link (seq=2)
    [app selectRoleTile:bText]; // sends text (seq=3)
    assert(app.sentCommands.count==3);
    assert([app.sentCommands[0][@"role"] isEqual:@"text"]&&[app.sentCommands[0][@"seq"] unsignedIntegerValue]==1);
    assert([app.sentCommands[1][@"role"] isEqual:@"link"]&&[app.sentCommands[1][@"seq"] unsignedIntegerValue]==2);
    assert([app.sentCommands[2][@"role"] isEqual:@"text"]&&[app.sentCommands[2][@"seq"] unsignedIntegerValue]==3);
    assert(app.persistedSnapshots.count==0); // Never persisted before confirmation!

    // Reply #1: text(seq=1) ok -> MUST NOT clear pending or persist!
    [app event:@{@"event":@"selection",@"ok":@YES,@"applied":@YES,@"queued":@NO,@"role":@"text",@"appliedRole":@"text",@"seq":@1}];
    assert(app.hasPendingRoleSelection&&app.persistedSnapshots.count==0);
    // Reply #2: link(seq=2) ok -> advances confirmedAppliedRole="link", MUST NOT clear pending or persist yet!
    [app event:@{@"event":@"selection",@"ok":@YES,@"applied":@YES,@"queued":@NO,@"role":@"link",@"appliedRole":@"link",@"seq":@2}];
    assert(app.hasPendingRoleSelection&&[app.confirmedAppliedRole isEqual:@"link"]&&app.persistedSnapshots.count==0);
    // Reply #3: text(seq=3) FAIL -> rolls back UI AND persists authoritative worker role "link"!
    [app event:@{@"event":@"selection",@"ok":@NO,@"applied":@NO,@"queued":@NO,@"role":@"text",@"appliedRole":@"link",@"seq":@3}];
    assert(!app.hasPendingRoleSelection&&app.fixedRole&&[[app selectedRoleID] isEqual:@"link"]);
    assert([app.confirmedSettings[@"role"] isEqual:@"link"]&&app.persistedSnapshots.count==1);
    puts("PASS Codex [E] CCApp burst text(ok)->link(ok)->text(fail) aligns UI and persisted settings to link");

    // 2. Secure Input queued -> NO early persistence; trial confirm blocked until applied/failed!
    [app.sentCommands removeAllObjects];
    [app.persistedSnapshots removeAllObjects];
    app.active=NO; app.trial=YES;
    app.confirmedSettings=@{@"enabled":@NO,@"backend":@"skin",@"mode":@"full",@"size":@40,@"role":@"link"};
    [app selectRoleTile:bText]; // sends text (seq=4)
    assert(app.sentCommands.count==1&&[app.sentCommands[0][@"seq"] unsignedIntegerValue]==4);
    [app event:@{@"event":@"selection",@"ok":@YES,@"applied":@NO,@"queued":@YES,@"role":@"text",@"appliedRole":@"link",@"seq":@4}];
    assert(app.hasPendingRoleSelection&&app.roleSelectionQueued&&app.persistedSnapshots.count==0);
    // Trial confirm MUST refuse while queued!
    [app confirm:nil];
    assert(app.sentCommands.count==1&&app.persistedSnapshots.count==0);
    // Deferred apply fails after leaving Secure Input -> rolls back UI to "link", disk untouched, unblocks confirm!
    [app event:@{@"event":@"selection",@"ok":@NO,@"applied":@NO,@"queued":@NO,@"role":@"text",@"appliedRole":@"link",@"seq":@4}];
    assert(!app.hasPendingRoleSelection&&!app.roleSelectionQueued&&app.fixedRole&&[[app selectedRoleID] isEqual:@"link"]);
    assert(app.persistedSnapshots.count==0);

    // 3. Active mode Secure Input queued -> NO early persistence -> deferred apply succeeds -> persists "text"!
    app.trial=NO; app.active=YES;
    app.confirmedSettings=@{@"enabled":@YES,@"backend":@"skin",@"mode":@"full",@"size":@40,@"role":@"link"};
    [app selectRoleTile:bText]; // sends text (seq=5)
    [app event:@{@"event":@"selection",@"ok":@YES,@"applied":@NO,@"queued":@YES,@"role":@"text",@"appliedRole":@"link",@"seq":@5}];
    assert(app.hasPendingRoleSelection&&app.roleSelectionQueued&&app.persistedSnapshots.count==0);
    [app event:@{@"event":@"selection",@"ok":@YES,@"applied":@YES,@"queued":@NO,@"role":@"text",@"appliedRole":@"text",@"seq":@5}];
    assert(!app.hasPendingRoleSelection&&!app.roleSelectionQueued&&[[app selectedRoleID] isEqual:@"text"]);
    assert([app.confirmedSettings[@"role"] isEqual:@"text"]&&app.persistedSnapshots.count==1);
    puts("PASS Codex [E] CCApp Secure Input queued blocks early persist/trial confirm & settles on final applied/failed");

    // 4. [R3-E] First activation in Secure Input with pre-selected pinned "text":
    //    trial(queued=YES, applied=NO, appliedSlots=0) MUST NOT treat "text" as confirmedAppliedRole,
    //    MUST clear autoConfirm and block confirm until deferred selection settles!
    [app.sentCommands removeAllObjects];
    [app.persistedSnapshots removeAllObjects];
    app.active=NO; app.trial=NO; app.busy=NO; app.autoConfirm=YES;
    app.confirmedSettings=@{@"enabled":@NO,@"backend":@"skin",@"mode":@"full",@"size":@40,@"role":@"auto"};
    app.selectedRoleIndex=1; app.fixedRole=YES; // Pre-selected pinned "text"
    app.confirmedAppliedRole=nil;
    [app event:@{@"event":@"trial",@"ok":@YES,@"backend":@"screen-skin",@"deadline":@(CCNow()+20.0),
                 @"queued":@YES,@"applied":@NO,@"role":@"text",@"appliedRole":@"auto",@"appliedSlots":@0}];
    assert(app.trial&&app.activationDeferred&&app.hasPendingRoleSelection&&app.roleSelectionQueued&&!app.autoConfirm);
    assert([app.confirmedAppliedRole isEqual:@"auto"]&&app.sentCommands.count==0&&app.persistedSnapshots.count==0);
    // Manual confirm click MUST be refused with 0 sends and 0 persistence!
    [app confirm:nil];
    assert(app.sentCommands.count==0&&app.persistedSnapshots.count==0);
    // Worker confirm-deferred event keeps trial=YES, busy=NO, active=NO!
    app.busy=YES;
    [app event:@{@"event":@"confirm-deferred",@"ok":@NO,@"queued":@YES,@"message":@"waiting"}];
    assert(app.trial&&!app.active&&!app.busy&&app.hasPendingRoleSelection);
    // Leaving Secure Input applies "text" -> clears activationDeferred & updates confirmedAppliedRole="text"!
    [app event:@{@"event":@"selection",@"ok":@YES,@"applied":@YES,@"queued":@NO,@"role":@"text",@"appliedRole":@"text",@"deadline":@(CCNow()+20.0)}];
    assert(!app.activationDeferred&&!app.hasPendingRoleSelection&&!app.roleSelectionQueued&&[app.confirmedAppliedRole isEqual:@"text"]);
    puts("PASS Codex [R3-E] CCApp first Secure Input pre-selected activation blocks confirm until applied");

    // 5. [R3-B] Sleep restore failure (restored ok=NO, automaticStopped=YES) disables automatic re-enable
    //    so waking up NEVER auto-activates; stop failure during closing cancels quit & disables auto!
    [app.sentCommands removeAllObjects];
    [app.persistedSnapshots removeAllObjects];
    app.trial=NO; app.active=YES; app.ready=YES; app.busy=NO; app.suspended=NO; app.retryCount=0;
    app.confirmedSettings=@{@"enabled":@YES,@"backend":@"skin",@"mode":@"full",@"size":@40,@"role":@"text"};
    [app sessionSuspended:nil];
    [app event:@{@"event":@"restored",@"ok":@NO,@"automaticStopped":@YES,@"message":@"fixture release failed"}];
    assert(!app.active&&![app.confirmedSettings[@"enabled"] boolValue]&&app.retryCount==3);
    [app sessionResumed:nil];
    [app resumeConfirmed];
    assert(app.sentCommands.count==0); // Wake MUST NOT auto-activate after failed sleep restore!
    puts("PASS Codex [R3-B] CCApp sleep restore failure disables automatic re-enable across wake");

    // 6. [R4 P1-4] Stale activation completion (BOTH seq-less AND older-seq) sandwiched between
    //    link(seq=N) request and its reply MUST NOT clear pending, overwrite UI, unlock confirm, or save old "text"!
    [app.sentCommands removeAllObjects];
    [app.persistedSnapshots removeAllObjects];
    app.active=NO; app.trial=NO; app.busy=NO; app.autoConfirm=NO; app.ready=YES;
    app.confirmedSettings=@{@"enabled":@NO,@"backend":@"skin",@"mode":@"full",@"size":@40,@"role":@"auto"};
    app.selectedRoleIndex=1; app.fixedRole=YES; // Pre-selected "text"
    app.confirmedAppliedRole=nil;
    // (a) Simulate unsequenced initial trial(queued=YES) then user selects "link" (assigns newer seq)
    [app event:@{@"event":@"trial",@"ok":@YES,@"backend":@"screen-skin",@"deadline":@(CCNow()+20.0),
                 @"queued":@YES,@"applied":@NO,@"role":@"text",@"appliedRole":@"auto",@"appliedSlots":@0}];
    assert(app.trial&&app.activationDeferred&&app.hasPendingRoleSelection);
    [app selectRoleTile:bLink];
    assert(app.sentCommands.count==1&&[app.sentCommands[0][@"cmd"] isEqual:@"select-role"]&&[app.sentCommands[0][@"role"] isEqual:@"link"]);
    NSNumber *linkSeq=app.sentCommands[0][@"seq"];
    assert(linkSeq!=nil&&app.hasPendingRoleSelection&&[[app selectedRoleID] isEqual:@"link"]);
    // Deliver a SEQ-LESS older activation completion for "text" BEFORE link's reply arrives!
    [app event:@{@"event":@"selection",@"ok":@YES,@"applied":@YES,@"queued":@NO,@"role":@"text",@"appliedRole":@"text",@"deadline":@(CCNow()+20.0)}];
    // MUST update confirmedAppliedRole="text" & clear activationDeferred, but KEEP pending=YES & UI on "link"!
    assert([app.confirmedAppliedRole isEqual:@"text"]&&!app.activationDeferred);
    assert(app.hasPendingRoleSelection&&app.fixedRole&&[[app selectedRoleID] isEqual:@"link"]);
    // User clicking Confirm right now MUST be blocked (0 confirm commands, 0 saved "text"!)
    [app confirm:nil];
    assert(app.sentCommands.count==1&&app.persistedSnapshots.count==0);
    // Now link(seq=linkSeq) reply arrives -> clears pending, keeps UI on "link", confirm now saves "link"!
    [app event:@{@"event":@"selection",@"ok":@YES,@"applied":@YES,@"queued":@NO,@"role":@"link",@"appliedRole":@"link",@"seq":linkSeq}];
    assert(!app.hasPendingRoleSelection&&[app.confirmedAppliedRole isEqual:@"link"]&&[[app selectedRoleID] isEqual:@"link"]);
    [app confirm:nil];
    assert(app.sentCommands.count==2&&[app.sentCommands[1][@"cmd"] isEqual:@"confirm"]);
    assert(app.persistedSnapshots.count==1&&[app.confirmedSettings[@"role"] isEqual:@"link"]);
    // (b) Sequenced activate(seq=A) -> trial(queued,seq=A) -> select-role(link,seq=B) -> old selection(text,seq=A)
    [app.sentCommands removeAllObjects];
    [app.persistedSnapshots removeAllObjects];
    app.active=NO; app.trial=NO; app.busy=NO; app.autoConfirm=NO;
    app.confirmedSettings=@{@"enabled":@NO,@"backend":@"skin",@"mode":@"full",@"size":@40,@"role":@"auto"};
    app.selectedRoleIndex=1; app.fixedRole=YES;
    [app apply:nil];
    assert(app.sentCommands.count==1&&[app.sentCommands[0][@"cmd"] isEqual:@"activate"]&&app.sentCommands[0][@"seq"]!=nil);
    NSNumber *actSeq=app.sentCommands[0][@"seq"];
    [app event:@{@"event":@"trial",@"ok":@YES,@"backend":@"screen-skin",@"deadline":@(CCNow()+20.0),
                 @"queued":@YES,@"applied":@NO,@"role":@"text",@"appliedRole":@"auto",@"appliedSlots":@0,@"seq":actSeq}];
    [app selectRoleTile:bLink];
    NSNumber *linkSeq2=app.sentCommands[1][@"seq"];
    assert(linkSeq2.unsignedIntegerValue>actSeq.unsignedIntegerValue&&app.hasPendingRoleSelection);
    [app.persistedSnapshots removeAllObjects];
    [app event:@{@"event":@"selection",@"ok":@YES,@"applied":@YES,@"queued":@NO,@"role":@"text",@"appliedRole":@"text",@"seq":actSeq,@"deadline":@(CCNow()+20.0)}];
    assert(app.hasPendingRoleSelection&&[app.confirmedAppliedRole isEqual:@"text"]&&[[app selectedRoleID] isEqual:@"link"]);
    [app confirm:nil];
    assert(app.sentCommands.count==2&&app.persistedSnapshots.count==0);
    [app event:@{@"event":@"selection",@"ok":@YES,@"applied":@YES,@"queued":@NO,@"role":@"link",@"appliedRole":@"link",@"seq":linkSeq2}];
    assert(!app.hasPendingRoleSelection&&[app.confirmedAppliedRole isEqual:@"link"]);
    [app confirm:nil];
    assert(app.sentCommands.count==3&&[app.sentCommands[2][@"cmd"] isEqual:@"confirm"]&&[app.confirmedSettings[@"role"] isEqual:@"link"]);
    puts("PASS Codex [R4 P1-4] stale seq-less & older-seq activation completions never clobber newer select-role");
    return 0;
}}
