#include "CCSafety.h"
#include <math.h>

void cc_session_init(CCSession *s,double now) {
    if (!s) return;
    s->phase=CC_IDLE;s->ui_heartbeat=now;s->trial_deadline=0;
}
void cc_session_begin(CCSession *s,double now) {
    if (!s) return;
    s->phase=CC_TRIAL;s->trial_deadline=now+CC_TRIAL_SECONDS;s->ui_heartbeat=now;
}
bool cc_session_confirm(CCSession *s,double now) {
    if (!s || s->phase!=CC_TRIAL || now>=s->trial_deadline) return false;
    s->phase=CC_ACTIVE;s->ui_heartbeat=now;return true;
}
CCDecision cc_session_tick(CCSession *s,double now,bool closed) {
    if (!s) return CC_CONTINUE;
    bool armed=s->phase==CC_TRIAL || s->phase==CC_ACTIVE;
    if (!armed) return CC_CONTINUE;
    CCDecision result=CC_CONTINUE;
    if (closed) result=CC_ROLLBACK_DISCONNECTED;
    else if (!isfinite(now) || now-s->ui_heartbeat>=CC_UI_LEASE_SECONDS || now<s->ui_heartbeat)
        result=CC_ROLLBACK_HEARTBEAT;
    else if (s->phase==CC_TRIAL && now>=s->trial_deadline) result=CC_ROLLBACK_TRIAL;
    if (result!=CC_CONTINUE) s->phase=CC_RECOVERING;
    return result;
}
bool cc_guard_expired(double now,double last,bool closed) {
    return closed || !isfinite(now) || !isfinite(last) || now<last || now-last>=CC_GUARD_LEASE_SECONDS;
}
bool cc_valid_geometry(double w,double h,double x,double y,size_t n,double duration) {
    return isfinite(w)&&isfinite(h)&&isfinite(x)&&isfinite(y)&&isfinite(duration)
        &&w>0&&h>0&&w<=128&&h<=128&&x>=0&&y>=0&&x<w&&y<h
        &&n>=1&&n<=1024&&duration>0&&duration<=30;
}
static bool valid(const CCOps *o,size_t n) {
    return o && o->arm_journal && o->apply_slot && o->restore_slot && o->clear_journal && n>0 && n<=CC_MAX_SLOTS;
}
CCResult cc_restore_transaction(const CCOps *o,size_t n) {
    if (!valid(o,n)) return CC_INVALID_PLAN;
    bool failed=false;
    // Restore the WHOLE write-ahead plan, including a slot whose registration reported an error.
    // A native call may mutate state before returning an error or crashing.
    for (size_t i=0;i<n;i++) if (o->restore_slot(o->context,i)!=0) failed=true;
    if (failed) return CC_RECOVERY_FAILED; // Never destroy the only backup on partial failure.
    if (o->clear_journal(o->context)!=0) return CC_CLEAR_FAILED;
    return CC_OK;
}
CCResult cc_apply_transaction(const CCOps *o,size_t n) {
    if (!valid(o,n)) return CC_INVALID_PLAN;
    if (o->arm_journal(o->context)!=0) return CC_ARM_FAILED; // Zero writes before durable backup.
    for (size_t i=0;i<n;i++) {
        if (o->apply_slot(o->context,i)!=0) {
            CCResult rollback=cc_restore_transaction(o,n);
            return rollback==CC_OK?CC_APPLY_FAILED_ROLLED_BACK:rollback;
        }
    }
    return CC_OK;
}
const char *cc_result_name(CCResult r) {
    switch(r) {
        case CC_OK:return "ok";
        case CC_INVALID_PLAN:return "invalid-plan";
        case CC_ARM_FAILED:return "backup-not-committed-no-cursors-changed";
        case CC_APPLY_FAILED_ROLLED_BACK:return "apply-failed-restored";
        case CC_RECOVERY_FAILED:return "restore-incomplete-backup-retained";
        case CC_CLEAR_FAILED:return "journal-clear-failed-backup-retained";
    }
    return "unknown";
}
