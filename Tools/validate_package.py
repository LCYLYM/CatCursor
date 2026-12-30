#!/usr/bin/env python3
"""Offline delivery audit, Python standard library only. Never modifies cursors."""
from __future__ import annotations
import argparse, hashlib, json, math, plistlib, struct, sys, zipfile, zlib
from pathlib import Path

def png_info(path: Path):
    data=path.read_bytes()
    if not data.startswith(b'\x89PNG\r\n\x1a\n'):raise ValueError(f'Bad PNG signature: {path}')
    p=8; compressed=[]; dimensions=None; ended=False
    while p<len(data):
        if p+12>len(data):raise ValueError('Truncated PNG chunk')
        n=struct.unpack_from('>I',data,p)[0];kind=data[p+4:p+8];end=p+8+n
        if end+4>len(data):raise ValueError('PNG chunk out of bounds')
        body=data[p+8:end];crc=struct.unpack_from('>I',data,end)[0]
        if zlib.crc32(kind+body)&0xffffffff!=crc:raise ValueError('PNG CRC mismatch')
        if kind==b'IHDR':
            w,h,bits,color,compression,filtering,interlace=struct.unpack('>IIBBBBB',body)
            if not(w and h and bits==8 and color==6 and compression==0 and filtering==0 and interlace==0):raise ValueError('Unexpected bundled PNG encoding')
            dimensions=w,h
        if kind==b'IDAT':compressed.append(body)
        p=end+4
        if kind==b'IEND':ended=True;break
    if not ended or not dimensions or p!=len(data):raise ValueError('Malformed PNG structure')
    w,h=dimensions;decoded=zlib.decompress(b''.join(compressed))
    if len(decoded)!=h*(w*4+1):raise ValueError('PNG decompressed size mismatch')
    if any(decoded[y*(w*4+1)]>4 for y in range(h)):raise ValueError('PNG filter type invalid')
    return dimensions

def audit(root: Path):
    errors=[];checks=0;checked_files=set();slots=set();frames=0
    def check(ok,why):
        nonlocal checks
        checks+=1
        if not ok:errors.append(why)
    theme=root/'Resources/Theme';m=json.loads((theme/'manifest.json').read_text(encoding='utf-8'))
    check(m['schemaVersion']==1,'manifest schema');check(len(m['roles'])==17,'17 roles')
    check(m['creator']=='HappyCadogt','author retained')
    with zipfile.ZipFile(root/'Originals/Windows-V1.7-original.zip') as archive:
        check(archive.testzip() is None,'Windows archive CRC')
        for r in m['roles']:
            check(hashlib.sha256(archive.read(r['source'])).hexdigest()==r['sourceSHA256'],r['id']+' source hash')
            n=r['originalFrames'];frames+=n
            check(0<=r['hotspotX']<1 and 0<=r['hotspotY']<1,r['id']+' hotspot range')
            check(abs(r['hotspotX']*r['sourceWidth']-r['sourceHotspot'][0])<1e-9,r['id']+' hotspot x')
            check(abs(r['hotspotY']*r['sourceHeight']-r['sourceHotspot'][1])<1e-9,r['id']+' hotspot y')
            for name in r['macIdentifiers']:
                check(name not in slots,'duplicate slot '+name);slots.add(name)
            for mode,limit in [('compatible',min(n,24)),('full',n),('smooth',min(n,24)),('static',1)]:
                v=r['variants'][mode];check(v['frames']==limit,r['id']+' '+mode+' frame count')
                indices=v['sourceFrameIndices'];check(len(indices)==limit and all(0<=i<n for i in indices),r['id']+' sample bounds')
                check(indices==sorted(indices) and indices[0]==0,r['id']+' sample sequence')
                if mode=='full':check(indices==list(range(n)),r['id']+' full frame fidelity')
                if mode in ('compatible','full') and n>1:check(abs(v['frames']*v['secondsPerFrame']-n*r['sourceFrameSeconds'])<1e-8,r['id']+' loop duration')
                if mode=='smooth' and n>1:check(0.03<=v['secondsPerFrame']<=0.5,r['id']+' smooth timing range')
                for size in (24,32,48,64,96):
                    info=v['sheets'][str(size)];file=theme/info['file']
                    check(file.resolve().is_relative_to(theme.resolve()),'asset path outside theme')
                    check(hashlib.sha256(file.read_bytes()).hexdigest()==info['sha256'],str(file)+' SHA256')
                    check(png_info(file)==(size,size*limit),str(file)+' PNG encoding / dimensions')
                    checked_files.add(info['file'])
            original=r['originalSheet'];file=theme/original['file']
            check(hashlib.sha256(file.read_bytes()).hexdigest()==original['sha256'],r['id']+' original sheet hash')
            check(png_info(file)==(r['sourceWidth'],r['sourceHeight']*n),r['id']+' original dimensions')
            checked_files.add(original['file'])
    check(frames==1128,'1128 original frames');check(len(checked_files)==357,'357 PNG sheets');check(len(slots)==41,'41 candidate native slots')
    check(checked_files=={str(p.relative_to(theme)) for p in theme.rglob('*.png')},'no missing / stray PNG sheets')
    check((root/'Originals/公主の话.txt').is_file(),'author notice present')
    plist=plistlib.loads((root/'Resources/Info.plist').read_bytes());check(plist['CFBundleIdentifier']=='org.local.CatCursorSafe','bundle identifier')
    for name in ['Sources/main.m', 'Sources/CCApp.m', 'Sources/CCNativeEngine.m', 'Sources/CCSkinEngine.m', 'Sources/CCSkinEngine.h', 'Sources/CCShake.h', 'Sources/CCTestWindow.m', 'Sources/CCStorage.m', 'Sources/CCWorker.m', 'Sources/CCSafety.c', 'Tests/test_safety.c', 'Tests/test_converter.py', 'Tests/test_skin_live.py', 'Tests/cursor_surface_probe.m', 'Scripts/build.sh', 'Scripts/common.sh', 'Scripts/test.sh', 'Scripts/package-dmg.sh', 'CatCursor.xcodeproj/project.pbxproj', 'CatCursor.xcodeproj/xcshareddata/xcschemes/CatCursor.xcscheme', 'Resources/帮助.html', 'Resources/AppIcon.icns', 'README_先看这里.md', 'Docs/TESTING.md', 'THIRD_PARTY_NOTICES.md', 'LICENSE-CODE.txt']:
        check((root/name).is_file(),'required file missing: '+name)
    sources='\n'.join(p.read_text(encoding='utf-8') for p in (root/'Sources').glob('*') if p.is_file())
    for forbidden in ['CGSHideCursor(', 'CGSShowCursor(', 'CoreCursorUnregisterAll(', 'CGSSetCursorScale(']:
        check(forbidden not in sources,'unexpected broad mutation API '+forbidden)
    return {'ok':not errors,'checks':checks,'roles':17,'originalFrames':frames,'pngSheets':len(checked_files),'candidateSlots':len(slots),'errors':errors,'validationScope':'source-and-assets; live-system checks are separate'}

if __name__=='__main__':
    parser=argparse.ArgumentParser();parser.add_argument('--root',type=Path,default=Path(__file__).resolve().parents[1]);parser.add_argument('--output',type=Path);a=parser.parse_args()
    try:report=audit(a.root)
    except Exception as exc:report={'ok':False,'errors':[f'{type(exc).__name__}: {exc}']}
    text=json.dumps(report,ensure_ascii=False,indent=2)+'\n';print(text,end='')
    if a.output:a.output.write_text(text,encoding='utf-8')
    raise SystemExit(0 if report['ok'] else 1)
