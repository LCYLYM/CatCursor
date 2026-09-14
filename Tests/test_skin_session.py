"""Observe window/role/lease behavior even when the desktop starts cursor-hidden.

A hidden baseline always leaves the overall result BLOCKED: returning to it does
not prove that the original physical cursor is visible. The strict live suite
remains the acceptance test for visible-cursor restoration.
"""
import argparse,json,time
import test_skin_live as checks

if __name__=='__main__':
    parser=argparse.ArgumentParser();parser.add_argument('--allow-cursor-changes',action='store_true');args=parser.parse_args()
    if not args.allow_cursor_changes:parser.error('Explicit opt-in required')
    baseline=checks.inspect();observations=[];results=[]
    def observe_restoration(window):
        deadline=time.monotonic()+8
        while time.monotonic()<deadline:
            state=checks.inspect(window)
            if not state['skinWindows']:
                observations.append(state);return state
            time.sleep(.1)
        raise AssertionError(state)
    def record(name,**facts):
        results.append({'test':name,'windowRoleOrLeaseChecks':'PASS',**facts});print('Observed',name,flush=True)
    checks.restored=observe_restoration;checks.record=record
    report={'status':'BLOCKED','baseline':baseline,'checks':results,'restorationObservations':observations}
    try:
        checks.quick();checks.recoveries()
        report['status']='PASS' if baseline['systemCursorVisible'] and all(s['systemCursorVisible'] for s in observations) else 'BLOCKED'
        if report['status']=='BLOCKED':report['reason']='Physical original cursor visibility was not established; window removal, role recognition and lease checks do not replace it.'
    except BaseException as error:report['error']=repr(error);raise
    finally:(checks.ROOT/'build/skin-session-results.json').write_text(json.dumps(report,ensure_ascii=False,indent=2)+'\n')
