"""Real-process CPU, animation and update-cadence measurement; opt-in cursor changes."""
import argparse,json,time,subprocess,hashlib,pathlib
import test_skin_live as live

def cpu_seconds(pid):
    fields=subprocess.check_output(['ps','-p',str(pid),'-o','time='],text=True).strip().split(':')
    value=0.
    for field in fields:value=value*60+float(field)
    return value

def measure(binary):
    live.BINARY=pathlib.Path(binary);w=live.Worker()
    try:
        state=w.activate('full',32,'auto');live.live(state)
        for _ in range(8):time.sleep(.25);w.status()
        first=w.status();cpu=cpu_seconds(w.p.pid);started=time.monotonic()
        samples=[]
        while time.monotonic()-started<10:time.sleep(.25);samples.append(w.status())
        elapsed=time.monotonic()-started;used=cpu_seconds(w.p.pid)-cpu;last=samples[-1]
        fps=(last['renderedFrames']-first['renderedFrames'])/elapsed
        assert all(s['running'] and s['windowVisible'] and not s['systemCursorVisible'] for s in samples)
        assert fps>=25 or last['frameCount']==1,(fps,last)
        assert w.call(cmd='stop')['ok'];w.p.wait(timeout=10);restored=live.restored(last['windowNumber'])
        return {'binarySHA256':hashlib.sha256(live.BINARY.read_bytes()).hexdigest(),'cpuPercentOneCore':round(100*used/elapsed,2),'elapsedSeconds':elapsed,'renderedFPS':fps,'role':last['role'],'performance':last.get('performance'),'restored':restored}
    finally:w.close()

if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('--allow-cursor-changes',action='store_true');p.add_argument('--baseline');args=p.parse_args()
    if not args.allow_cursor_changes:p.error('Explicit opt-in required')
    candidate=live.BINARY;results={}
    if args.baseline:results['baseline']=measure(args.baseline)
    results['candidate']=measure(candidate)
    (live.ROOT/'build/skin-performance-results.json').write_text(json.dumps(results,indent=2)+'\n');print(json.dumps(results),flush=True)
