#ifndef CC_SAFETY_H
#define CC_SAFETY_H
#include <stdbool.h>
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
#define CC_MAX_SLOTS 128
#define CC_TRIAL_SECONDS 20.0
#define CC_UI_LEASE_SECONDS 12.0
#define CC_GUARD_LEASE_SECONDS 20.0

typedef enum { CC_IDLE, CC_TRIAL, CC_ACTIVE, CC_RECOVERING, CC_FAILED } CCPhase;
typedef struct { CCPhase phase; double ui_heartbeat; double trial_deadline; } CCSession;
typedef enum { CC_CONTINUE, CC_ROLLBACK_TRIAL, CC_ROLLBACK_DISCONNECTED, CC_ROLLBACK_HEARTBEAT } CCDecision;
void cc_session_init(CCSession *s, double now);
void cc_session_begin(CCSession *s, double now);
bool cc_session_confirm(CCSession *s, double now);
CCDecision cc_session_tick(CCSession *s, double now, bool input_closed);
bool cc_guard_expired(double now, double last_heartbeat, bool input_closed);
bool cc_valid_geometry(double width,double height,double x,double y,size_t frames,double seconds);

typedef struct {
    void *context;
    int (*arm_journal)(void *context);
    int (*apply_slot)(void *context, size_t index);
    int (*restore_slot)(void *context, size_t index);
    int (*clear_journal)(void *context);
} CCOps;
typedef enum { CC_OK, CC_INVALID_PLAN, CC_ARM_FAILED, CC_APPLY_FAILED_ROLLED_BACK,
               CC_RECOVERY_FAILED, CC_CLEAR_FAILED } CCResult;
CCResult cc_restore_transaction(const CCOps *ops,size_t count);
CCResult cc_apply_transaction(const CCOps *ops,size_t count);
const char *cc_result_name(CCResult result);
#ifdef __cplusplus
}
#endif
#endif
