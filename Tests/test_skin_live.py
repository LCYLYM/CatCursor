"""Opt-in real WindowServer skin, role, animation and failure-recovery tests."""
import argparse, json, os, pathlib, select, signal, subprocess, time

ROOT=pathlib.Path(__file__).resolve().parents[1]
BINARY=pathlib.Path(os.environ.get('CC_TEST_BINARY',str(ROOT/'dist/CatCursor.app/Contents/MacOS/CatCursor')))
PROBE=ROOT/'build/cursor_surface_probe'
MANIFEST=json.loads((ROOT/'Resources/Theme/manifest.json').read_text())
RECORDS=[]

class Worker:
    def __init__(self):
        self.p=subprocess.Popen([str(BINARY),'--worker'],stdin=subprocess.PIPE,stdout=subprocess.PIPE,bufsize=0)
        self.last=0
        r=self.read();assert r['event']=='ready' and r['ok'],r
    def send(self,**command):
        self.p.stdin.write((json.dumps(command)+'\n').encode());self.p.stdin.flush()
    def read(self,timeout=15,ping=True):
        deadline=time.monotonic()+timeout
        while time.monotonic()<deadline:
            if ping and time.monotonic()-self.last>0.5:self.send(cmd='ping');self.last=time.monotonic()
            if select.select([self.p.stdout],[],[],0.1)[0]:
                line=self.p.stdout.readline()
                if not line:raise RuntimeError('Worker closed before response')
                return json.loads(line)
        raise TimeoutError('worker response')
    def call(self,**command):
        self.send(**command);return self.read()
    def activate(self,mode='full',size=32,role='normal',confirm=True):
        r=self.call(cmd='activate',mode=mode,size=size,role=role);assert r['event']=='trial' and r['ok'],r
        if confirm:assert self.call(cmd='confirm')['event']=='active'
        return self.status()
    def status(self):
        r=self.call(cmd='status');assert r['event']=='status',r;return r
    def close(self):
        if self.p.poll() is None:
            try:self.p.stdin.close()
            except BrokenPipeError:pass
            self.p.wait(timeout=30)

def inspect(window=0):
    return json.loads(subprocess.check_output([str(PROBE),'inspect'],env={**os.environ,'CC_TEST_WINDOW':str(window)},timeout=5))
def restored(window):
    end=time.monotonic()+8
    while time.monotonic()<end:
        s=inspect(window)
        if s['systemCursorVisible'] and not s['skinWindows']:return s
        time.sleep(.1)
    raise AssertionError(s)
def record(name,**facts):
    RECORDS.append({'test':name,'status':'PASS',**facts});print('PASS',name,flush=True)
def live(s):
    assert s['running'] and s['hiddenByUs'] and not s['systemCursorVisible'] and s['windowVisible'],s
    physical=inspect(s['windowNumber']);assert not physical['systemCursorVisible'] and len(physical['skinWindows'])==1,physical
    assert physical['skinWindows'][0]['alpha']==1,physical
    return physical

def quick():
    w=Worker()
    try:
        for mode in ['full','compatible','smooth','static']:
            for size in [24,32,48]:
                s=w.activate(mode,size);physical=live(s)
                time.sleep(.35 if mode in ["compatible","smooth"] else .12);later=w.status()
                assert later['renderedFrames']>s['renderedFrames'] or mode=='static',later
                assert w.call(cmd='restore')['ok'];restored(s['windowNumber'])
                record(f'{mode}-{size}',frameCount=s['frameCount'],visibleWindow=physical['skinWindows'][0])
        w.activate()
        for role in MANIFEST['roles']:
            assert w.call(cmd='select-role',role=role['id'])['ok']
            s=w.status();live(s)
            assert s['role']==role['id'],s
            v=role['variants']['full'];assert s['frameCount']==v['frames'] and s['sourceSHA256']==v['sheets']['64']['sha256'],s
            assert len(s['framePixelHash'])==64,s
            dx=abs(s['windowX']+role['hotspotX']*32-s['mouseX'])
            dy=abs(s['windowY']+32-role['hotspotY']*32-s['mouseY'])
            assert dx<=1.01 and dy<=1.01,(dx,dy,s)
            record('artwork-'+role['id'],frames=s['frameCount'],sourceSHA256=s['sourceSHA256'],hotspotErrorPoints=[dx,dy])
        assert w.call(cmd='select-role',role='auto')['ok']
        for role in ['normal','text','link','precision','unavailable','horizontal','vertical','move']:
            p=subprocess.Popen([str(PROBE),role,'2'],stdout=subprocess.PIPE)
            try:
                p.stdout.readline();time.sleep(.1);s=w.status()
                assert s['role']==role and s['recognized'],s
                record('automatic-'+role,observed=s['role'],systemCursorVisible=s['systemCursorVisible'])
            finally:p.wait(timeout=4)
        s=w.status();assert w.call(cmd='stop')['ok'];w.p.wait(timeout=10);restored(s['windowNumber'])
    finally:w.close()

def recoveries():
    w=Worker()
    try:
        s=w.activate(confirm=False);live(s)
        r=w.read(timeout=24);assert r['event']=='restored' and r['ok'],r
        restored(s['windowNumber']);record('20-second-trial',reason=r.get('reason'))
    finally:w.close()
    w=Worker()
    try:
        s=w.activate();w.send(cmd='status');w.read();r=w.read(timeout=16,ping=False)
        assert r['event']=='restored' and r['ok'],r
        w.p.wait(timeout=8);restored(s['windowNumber']);record('UI-heartbeat-loss',reason=r.get('reason'))
    finally:w.close()
    for mode in ['disconnect','SIGTERM','SIGKILL','SIGSTOP']:
        w=Worker()
        try:
            s=w.activate();live(s);started=time.monotonic()
            if mode=='disconnect':w.p.stdin.close()
            else:os.kill(w.p.pid,getattr(signal,mode))
            w.p.wait(timeout=30);restored(s['windowNumber'])
            record('recovery-'+mode,seconds=round(time.monotonic()-started,3),workerExit=w.p.returncode)
        finally:w.close()
        time.sleep(.25)

if __name__=='__main__':
    parser=argparse.ArgumentParser();parser.add_argument('--allow-cursor-changes',action='store_true');parser.add_argument('--section',choices=['quick','recovery'],required=True);args=parser.parse_args()
    if not args.allow_cursor_changes:parser.error('Explicit opt-in required: briefly displays skins and exercises recovery.')
    path=ROOT/'build'/f'skin-{args.section}-results.json'
    try:
        assert inspect()['systemCursorVisible'],'Start with a visible system cursor'
        (quick if args.section=='quick' else recoveries)()
    except BaseException as error:
        RECORDS.append({'test':'failure','status':'BLOCKED','error':repr(error)});raise
    finally:path.write_text(json.dumps(RECORDS,ensure_ascii=False,indent=2)+'\n')
