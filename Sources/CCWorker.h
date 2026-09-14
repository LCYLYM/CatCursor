#import <Foundation/Foundation.h>
int CCRunWorker(void);
int CCRunNativeWorker(void);
int CCRunGuardian(pid_t expectedParent);
int CCRunRecovery(BOOL waitForWorker);
