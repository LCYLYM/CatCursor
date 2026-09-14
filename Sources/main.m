#import <Cocoa/Cocoa.h>
#import "CCApp.h"
#import "CCSession.h"
#import "CCWorker.h"
#import "CCStorage.h"
#import "CCNativeEngine.h"
#include <signal.h>
#include <unistd.h>
#include <errno.h>
#include <stdlib.h>
#include <limits.h>
#include <stdio.h>
#include <string.h>

int CCRunCursorTestWindow(void);
int main(int argc,const char*argv[]){
    @autoreleasepool {
        signal(SIGPIPE,SIG_IGN);
        if(argc>1){
            NSString*mode=[NSString stringWithUTF8String:argv[1]];
            if([mode isEqual:@"--supervisor"])return CCRunSupervisor();
            if([mode isEqual:@"--background"])goto gui;
            if([mode isEqual:@"--cursor-test-window"])return CCRunCursorTestWindow();
            if([mode isEqual:@"--worker-native"])return CCRunNativeWorker();
            if([mode isEqual:@"--worker"])return CCRunWorker();
            if([mode isEqual:@"--guardian"]&&argc==3){char*end=NULL;long parent=strtol(argv[2],&end,10);if(!end||*end||parent<=1||parent>INT_MAX)return 64;return CCRunGuardian((pid_t)parent);}
            if([mode isEqual:@"--recover"])return CCRunRecovery(NO);
            if([mode isEqual:@"--stop-and-recover"]){
                [[NSDistributedNotificationCenter defaultCenter]postNotificationName:CCRestoreNotification() object:nil userInfo:nil deliverImmediately:YES];
                return CCRunRecovery(YES);
            }
            if([mode isEqual:@"--inspect-cursors"]){
                [NSApplication sharedApplication];[NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
                NSData *d=[NSJSONSerialization dataWithJSONObject:[[CCNativeEngine new] diagnostics] options:NSJSONWritingPrettyPrinted error:NULL];fwrite(d.bytes,1,d.length,stdout);fputc('\n',stdout);return 0;
            }
            if([mode isEqual:@"--self-test"]){
                // This path never initializes or invokes the private cursor backend.
                NSDictionary*r=CCValidateAssets();NSData*d=[NSJSONSerialization dataWithJSONObject:r options:NSJSONWritingPrettyPrinted error:NULL];
                fwrite(d.bytes,1,d.length,stdout);fputc('\n',stdout);return [r[@"ok"] boolValue]?0:1;
            }
            fprintf(stderr,"Usage: CatCursor [--self-test | --inspect-cursors | --recover | --stop-and-recover]\n");return 64;
        }
gui:;
        int guiLock=CCLockGUI();
        if(guiLock<0)return 0;
        [NSApplication sharedApplication];[NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        // Only GUI instances are registered with LaunchServices; worker and guardian use NSTask.
        for(NSRunningApplication*a in [NSRunningApplication runningApplicationsWithBundleIdentifier:@"org.local.CatCursorSafe"]){
            if(a.processIdentifier!=getpid()&&a.activationPolicy==NSApplicationActivationPolicyRegular){[a activateWithOptions:NSApplicationActivateIgnoringOtherApps];return 0;}}
        __attribute__((objc_precise_lifetime)) CCAppController*delegate=[CCAppController new];NSApp.delegate=delegate;[NSApp run];close(guiLock);
        return 0;
    }
}
