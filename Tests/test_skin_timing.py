"""Explicit live sustained-animation and native-image preservation check."""
import json,subprocess,time
from test_skin_live import Worker,BINARY,ROOT,live,restored
if __name__=='__main__':
    import sys
    if '--allow-cursor-changes' not in sys.argv:raise SystemExit('Pass --allow-cursor-changes to run live checks')
    def snapshot():return json.loads(subprocess.check_output([str(BINARY),'--inspect-cursors'],timeout=10))['slots']
    before=snapshot();w=Worker()
    try:
        start=w.activate('full',48,'normal');live(start);t=time.monotonic();observed=[]
        while time.monotonic()-t<15:
            time.sleep(.25);observed.append(w.status())
        elapsed=time.monotonic()-t;last=observed[-1];fps=(last['renderedFrames']-start['renderedFrames'])/elapsed
        assert fps>=25,(fps,last)
        assert all(x['frameCount']==206 and not x['systemCursorVisible'] and x['windowVisible'] for x in observed)
        usage=subprocess.check_output(['ps','-p',str(w.p.pid),'-o','%cpu=,rss='],text=True).strip()
        assert w.call(cmd='stop')['ok'];w.p.wait(timeout=10);restored(last['windowNumber'])
        assert before==snapshot(),'Native cursor registrations changed'
        result={'status':'PASS','seconds':elapsed,'renderedFPS':fps,'framesPerLoop':206,'samples':len(observed),'nativeCursorSnapshotUnchanged':True,'processCPUPercentAndRSSKiB':usage}
        (ROOT/'build/skin-timing-results.json').write_text(json.dumps(result,indent=2)+'\n');print(json.dumps(result),flush=True)
    finally:w.close()
