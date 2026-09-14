"""Measure actual window-position readback while the tester moves the mouse."""
import argparse,json,subprocess,time
from test_skin_live import Worker,ROOT,BINARY,MANIFEST,live,restored
if __name__=='__main__':
 p=argparse.ArgumentParser();p.add_argument('--allow-cursor-changes',action='store_true');p.add_argument('--label',required=True);args=p.parse_args()
 if not args.allow_cursor_changes:p.error('Explicit opt-in required')
 if args.label not in ['baseline','candidate','installed']:p.error('Invalid result label')
 w=Worker()
 try:
  s=w.activate('full',32,'normal');live(s);role=next(r for r in MANIFEST['roles'] if r['id']=='normal');out=ROOT/'build'/f'motion-{args.label}.json'
  observer=subprocess.Popen([str(ROOT/'build/cursor_motion_probe'),str(s['windowNumber']),str(role['hotspotX']*32),str(role['hotspotY']*32),'20',str(out)])
  print('READY: move across the dedicated test window',flush=True)
  while observer.poll() is None:time.sleep(.2);w.status()
  assert observer.returncode==0
  end=w.status();assert w.call(cmd='stop')['ok'];w.p.wait(timeout=10);restored(end['windowNumber'])
  result=json.loads(out.read_text());result['updatePerformance']=end.get('performance');result['windowAndRestoreStatus']='PASS';result['motionCoverageStatus']='PASS' if result['movingSamples']>=20 else 'BLOCKED';out.write_text(json.dumps(result,indent=2)+'\n');print(json.dumps(result),flush=True)
 finally:w.close()
