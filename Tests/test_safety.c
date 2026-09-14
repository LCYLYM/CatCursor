#include "CCSafety.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
typedef struct { int journal,arm_fail,apply_fail,restore_fail,clear_fail; int applied,restored,cleared; int value[CC_MAX_SLOTS]; } Mock;
static int arm(void *v){Mock*m=v;if(m->arm_fail)return -1;m->journal=1;return 0;}
static int apply(void*v,size_t i){Mock*m=v;assert(m->journal);m->value[i]=99;m->applied++;return (int)i==m->apply_fail?-1:0;}
static int restore(void*v,size_t i){Mock*m=v;assert(m->journal);m->restored++;if((int)i==m->restore_fail)return -1;m->value[i]=(int)i;return 0;}
static int clear(void*v){Mock*m=v;if(m->clear_fail)return -1;m->journal=0;m->cleared++;return 0;}
static Mock fresh(void){Mock m={0};m.apply_fail=m.restore_fail=-1;for(int i=0;i<CC_MAX_SLOTS;i++)m.value[i]=i;return m;}
static CCOps ops(Mock*m){CCOps o={m,arm,apply,restore,clear};return o;}
int main(void){
    unsigned tests=0;
    for(int count=1;count<=CC_MAX_SLOTS;count++){
        Mock m=fresh();CCOps o=ops(&m);
        assert(cc_apply_transaction(&o,count)==CC_OK);assert(m.journal);assert(m.applied==count);
        assert(cc_restore_transaction(&o,count)==CC_OK);assert(!m.journal);tests++;
        for(int failure=0;failure<count;failure++){
            m=fresh();o=ops(&m);m.apply_fail=failure;
            assert(cc_apply_transaction(&o,count)==CC_APPLY_FAILED_ROLLED_BACK);
            assert(m.restored==count&&!m.journal);
            for(int i=0;i<count;i++) assert(m.value[i]==i);
            tests++;
        }
    }
    Mock m=fresh();CCOps o=ops(&m);m.arm_fail=1;
    assert(cc_apply_transaction(&o,4)==CC_ARM_FAILED);assert(m.applied==0&&m.restored==0);tests++;
    m=fresh();o=ops(&m);m.apply_fail=2;m.restore_fail=1;
    assert(cc_apply_transaction(&o,4)==CC_RECOVERY_FAILED);assert(m.journal&&m.restored==4&&m.cleared==0);
    m.restore_fail=-1;assert(cc_restore_transaction(&o,4)==CC_OK);assert(!m.journal);tests++;
    m=fresh();o=ops(&m);m.journal=1;m.clear_fail=1;
    assert(cc_restore_transaction(&o,4)==CC_CLEAR_FAILED);assert(m.journal);tests++;
    assert(cc_apply_transaction(&o,0)==CC_INVALID_PLAN);assert(cc_apply_transaction(&o,129)==CC_INVALID_PLAN);tests+=2;
    CCSession s;cc_session_init(&s,0);assert(s.phase==CC_IDLE);cc_session_begin(&s,10);
    s.ui_heartbeat=29;assert(cc_session_tick(&s,29.9,false)==CC_CONTINUE);
    assert(!cc_session_confirm(&s,30));assert(cc_session_tick(&s,30,false)==CC_ROLLBACK_TRIAL);tests++;
    cc_session_begin(&s,100);assert(cc_session_confirm(&s,101));assert(s.phase==CC_ACTIVE);
    assert(cc_session_tick(&s,112.9,false)==CC_CONTINUE);assert(cc_session_tick(&s,113,false)==CC_ROLLBACK_HEARTBEAT);tests++;
    cc_session_begin(&s,0);assert(cc_session_tick(&s,0.1,true)==CC_ROLLBACK_DISCONNECTED);tests++;
    assert(!cc_guard_expired(19.9,0,false));assert(cc_guard_expired(20,0,false));assert(cc_guard_expired(1,0,true));tests++;
    assert(cc_valid_geometry(32,32,0,0,206,1.0/30));assert(!cc_valid_geometry(32,32,32,0,1,0.1));
    assert(!cc_valid_geometry(NAN,32,0,0,1,0.1));assert(!cc_valid_geometry(32,32,0,0,0,0.1));tests++;
    printf("PASS: %u production-C safety scenarios (including every failure index for plans of 1..128 slots)\n",tests);
    return 0;
}
