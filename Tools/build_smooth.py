"""Deterministic temporal filtering; leaves all existing variants unchanged."""
import hashlib
import json
from pathlib import Path
import numpy as np
from PIL import Image

root = Path(__file__).resolve().parents[1] / 'Resources/Theme'
manifest_path = root / 'manifest.json'
manifest = json.loads(manifest_path.read_text())
for role in manifest['roles']:
    full = role['variants']['full']
    count = full['frames']
    target = min(24, count)
    variant = dict(frames=target, secondsPerFrame=full['secondsPerFrame']*count/target,
                   sourceFrameIndices=role['variants']['compatible']['sourceFrameIndices'],
                   method='premultiplied-alpha linear-light temporal integration, 180-degree shutter, 9 samples', sheets={})
    for size, desc in full['sheets'].items():
        side = int(size)
        source = np.asarray(Image.open(root/desc['file']).convert('RGBA'), dtype=np.float32).reshape(count,side,side,4)/255
        alpha = source[...,3:4]
        rgb = source[...,:3]
        linear = np.where(rgb<=0.04045,rgb/12.92,((rgb+0.055)/1.055)**2.4)
        premult = np.concatenate((linear*alpha,alpha),axis=-1)
        frames=[]
        for i in range(target):
            if count<=24:
                frames.append(np.rint(source[i]*255).astype('uint8')); continue
            accumulated=np.zeros_like(premult[0])
            # Centered exposure, cyclic boundary; fractional-time interpolation.
            for sample in range(9):
                t=(i*count/target + ((sample+0.5)/9-0.5)*0.5*count/target)%count
                j=int(t); fraction=t-j
                accumulated += ((1-fraction)*premult[j]+fraction*premult[(j+1)%count])/9
            a=accumulated[...,3:4]
            linear=np.divide(accumulated[...,:3],a,out=np.zeros_like(accumulated[...,:3]),where=a>1e-8)
            rgb=np.where(linear<=0.0031308,12.92*linear,1.055*np.maximum(linear,0)**(1/2.4)-0.055)
            frames.append(np.rint(np.clip(np.concatenate((rgb,a),axis=-1),0,1)*255).astype('uint8'))
        sheet=Image.fromarray(np.concatenate(frames,axis=0),'RGBA')
        rel=f'smooth/{role["id"]}-{size}.png'
        destination=root/rel; destination.parent.mkdir(exist_ok=True)
        sheet.save(destination,optimize=True)
        variant['sheets'][size]=dict(file=rel,sha256=hashlib.sha256(destination.read_bytes()).hexdigest(),width=side,height=side*target)
    role['variants']['smooth']=variant
manifest['appAssetVersion']='1.0.2'
manifest_path.write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
print('Generated smooth variant for',len(manifest['roles']),'roles; full/compatible/static untouched.')
