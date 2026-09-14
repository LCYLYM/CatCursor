#!/usr/bin/env python3
"""Rebuild the bundled assets from the supplied Windows archive.
Optional MAINTAINER tool only: Python 3.10+ and Pillow are required.
The macOS build does NOT run this tool or require Python/Pillow/network access.
CUR AND masks, ANI sequence/rate, fractional hotspots and source attribution are retained.
"""
from __future__ import annotations
import argparse, hashlib, io, json, math, struct, zipfile
from pathlib import Path
from PIL import Image

ROLE_TABLE = [
 ('normal','普通选择','Normal.ani',[0],['Arrow','ArrowS']),
 ('help','帮助选择','Help.cur',[40],['Help']),
 ('working','后台运行','Working.ani',[4],[]),
 ('busy','忙碌等待','Busy.ani',[],['Wait']),
 ('precision','精确选择','Precision.cur',[7,8],[]),
 ('text','文本选择','Text.ani',[1],['IBeam','IBeamXOR','IBeamS']),
 ('handwriting','手写','Handwriting.cur',[],[]),
 ('unavailable','不可用','Unavailable.cur',[3],['NotAllowed']),
 ('vertical','垂直调整大小','Vertical.ani',[21,22,23,31,32,36],['ResizeUpDown']),
 ('horizontal','水平调整大小','Horizontal.ani',[17,18,19,27,28,38],['ResizeLeftRight']),
 ('diagonal1','西北—东南调整','Diagonal1.cur',[33,34,35],[]),
 ('diagonal2','东北—西南调整','Diagonal2.cur',[29,30,37],[]),
 ('move','移动','Move.cur',[39],['Move']),
 ('alternate','备用选择','Alternate.cur',[],[]),
 ('link','链接选择','Link.ani',[13],['PointingHand']),
 ('person','人员选择','Person.cur',[],[]),
 ('pin','位置选择','Pin.cur',[],[]),
]

def checked_slice(d: bytes, start: int, length: int) -> bytes:
    if start < 0 or length < 0 or start + length > len(d):
        raise ValueError('Truncated or out-of-range cursor data')
    return d[start:start+length]

def decode_cur(data: bytes):
    if len(data) < 22: raise ValueError('CUR too short')
    reserved, kind, count = struct.unpack_from('<HHH',data)
    if reserved != 0 or kind != 2 or not 1 <= count <= 64:
        raise ValueError('Expected a Windows CUR container')
    entries=[]
    for i in range(count):
        w,h,colors,rsv,hx,hy,length,offset=struct.unpack('<BBBBHHII',checked_slice(data,6+16*i,16))
        entries.append((w or 256,h or 256,hx,hy,length,offset))
    w,h,hx,hy,length,offset=max(entries,key=lambda x:x[0]*x[1])
    if not (0<=hx<w and 0<=hy<h):raise ValueError('Hotspot outside CUR')
    dib=checked_slice(data,offset,length)
    if dib.startswith(b'\x89PNG\r\n\x1a\n'):
        image=Image.open(io.BytesIO(dib)).convert('RGBA')
        if image.size != (w,h): raise ValueError('PNG dimensions disagree with CUR directory')
        return image,(hx,hy)
    if len(dib)<40: raise ValueError('DIB header missing')
    hs,dw,dh,planes,bpp,compression,image_size,xppm,yppm,used,important=struct.unpack_from('<IiiHHIIiiII',dib)
    if hs<40 or dw!=w or abs(dh)!=h*2 or planes!=1 or bpp not in (1,4,8,24,32) or compression!=0:
        raise ValueError(f'Unsupported DIB layout {dw,dh,bpp,compression}')
    palette=[]
    if bpp<=8:
        n=used or (1<<bpp)
        for i in range(n):
            b,g,r,a=checked_slice(dib,hs+4*i,4);palette.append((r,g,b,255))
    pixel_start=hs+len(palette)*4
    stride=((w*bpp+31)//32)*4
    mask_stride=((w+31)//32)*4
    pixels=checked_slice(dib,pixel_start,stride*h)
    mask=checked_slice(dib,pixel_start+stride*h,mask_stride*h)
    rgba=bytearray(w*h*4)
    alpha_present=bpp==32 and any(pixels[y*stride+x*4+3] for y in range(h) for x in range(w))
    for y in range(h):
        sy=h-1-y if dh>0 else y
        row=pixels[sy*stride:(sy+1)*stride]
        for x in range(w):
            if bpp==32:
                b,g,r,a=row[x*4:x*4+4]
                if not alpha_present:a=255
            elif bpp==24:
                b,g,r=row[x*3:x*3+3];a=255
            else:
                shift=8-bpp-(x*bpp)%8
                idx=(row[(x*bpp)//8]>>shift)&((1<<bpp)-1)
                if idx>=len(palette):raise ValueError('Palette index out of range')
                r,g,b,a=palette[idx]
            if mask[sy*mask_stride+x//8] & (0x80>>(x%8)):a=0
            if a==0:r=g=b=0
            i=(y*w+x)*4;rgba[i:i+4]=bytes((r,g,b,a))
    if not (0<=hx<w and 0<=hy<h):raise ValueError('Hotspot outside CUR')
    return Image.frombytes('RGBA',(w,h),bytes(rgba)),(hx,hy)

def riff_chunks(data: bytes, start: int, end: int):
    if end>len(data):raise ValueError('RIFF length outside file')
    while start+8<=end:
        tag,size=struct.unpack_from('<4sI',data,start);body=start+8
        if body+size>end:raise ValueError('RIFF child outside parent')
        yield tag, data[body:body+size]
        start=body+size+(size&1)
    if start not in (end,end+1):raise ValueError('Malformed RIFF padding')

def read_cursor(data: bytes):
    if not data.startswith(b'RIFF'):
        im,hot=decode_cur(data);return [im],hot,[1/30]
    if data[8:12]!=b'ACON':raise ValueError('Not ANI ACON')
    end=8+struct.unpack_from('<I',data,4)[0]
    if end!=len(data):raise ValueError('ANI size mismatch')
    header=None;icons=[];rates=None;sequence=None
    for tag,body in riff_chunks(data,12,end):
        if tag==b'anih':header=struct.unpack('<9I',body)
        elif tag==b'rate':rates=list(struct.unpack('<'+'I'*(len(body)//4),body))
        elif tag==b'seq ':sequence=list(struct.unpack('<'+'I'*(len(body)//4),body))
        elif tag==b'LIST' and body[:4]==b'fram':
            icons.extend(b for t,b in riff_chunks(body,4,len(body)) if t==b'icon')
    if not header:raise ValueError('ANI header missing')
    cb,nframes,nsteps,cx,cy,bpp,planes,jif,flags=header
    if cb!=36 or nframes!=len(icons) or not flags&1 or not 1<=nsteps<=4096:raise ValueError('Unsupported ANI header')
    sequence=sequence if flags&2 else list(range(nsteps))
    if sequence is None or len(sequence)!=nsteps or max(sequence)>=nframes:raise ValueError('Bad ANI sequence')
    rates=rates or [jif]*nsteps
    if len(rates)!=nsteps or min(rates)<1:raise ValueError('Bad ANI rate table')
    decoded=[decode_cur(icon) for icon in icons]
    if len({(im.size,hot) for im,hot in decoded})!=1:raise ValueError('Variable frame canvas/hotspot needs explicit normalization')
    return [decoded[i][0] for i in sequence],decoded[0][1],[v/60 for v in rates]

def uniform_indices(delays: list[float], count: int):
    total=sum(delays); result=[];j=0;end=delays[0]
    for i in range(count):
        t=i*total/count
        while j+1<len(delays) and end<=t+1e-10:j+=1;end+=delays[j]
        result.append(j)
    return result

def convert(source: Path, output: Path):
    output.mkdir(parents=True,exist_ok=True)
    roles=[]
    with zipfile.ZipFile(source) as z:
        for rid,title,name,core,named in ROLE_TABLE:
            raw=z.read(name);frames,hot,delays=read_cursor(raw)
            if max(delays)-min(delays)>1e-10:raise ValueError('Bundled native full mode expects uniform source frame durations')
            role={'id':rid,'title':title,'source':name,'sourceSHA256':hashlib.sha256(raw).hexdigest(),
                  'originalFrames':len(frames),'sourceWidth':frames[0].width,'sourceHeight':frames[0].height,
                  'hotspotX':hot[0]/frames[0].width,'hotspotY':hot[1]/frames[0].height,
                  'sourceHotspot':list(hot),'sourceFrameSeconds':delays[0],
                  'macIdentifiers':[f'com.apple.cursor.{i}' for i in core]+[f'com.apple.coregraphics.{n}' for n in named],
                  'variants':{}}
            for mode,n in [('compatible',min(24,len(frames))),('full',len(frames)),('static',1)]:
                indices=uniform_indices(delays,n) if mode!='static' else [0]
                variant={'frames':n,'secondsPerFrame':sum(delays)/n if n>1 else 1/30,
                         'sourceFrameIndices':indices,'sheets':{}}
                for size in [24,32,48,64,96]:
                    sheet=Image.new('RGBA',(size,size*n))
                    # Pillow's RGBA LANCZOS resizing handles premultiplied alpha internally.
                    for i,src in enumerate(indices):
                        image=frames[src].resize((size,size),Image.Resampling.LANCZOS)
                        sheet.paste(image,(0,i*size))
                    rel=f'{mode}/{rid}-{size}.png'; dest=output/rel;dest.parent.mkdir(exist_ok=True)
                    sheet.save(dest,optimize=True)
                    variant['sheets'][str(size)]={'file':rel,'sha256':hashlib.sha256(dest.read_bytes()).hexdigest(),
                                                  'width':size,'height':size*n}
                role['variants'][mode]=variant
            # Original pixels, no resampling, complete animation for auditing / future backends.
            original=Image.new('RGBA',(frames[0].width,frames[0].height*len(frames)))
            for i,frame in enumerate(frames):original.paste(frame,(0,i*frame.height))
            dest=output/f'original/{rid}.png';dest.parent.mkdir(exist_ok=True);original.save(dest,optimize=True)
            role['originalSheet']={'file':f'original/{rid}.png','sha256':hashlib.sha256(dest.read_bytes()).hexdigest()}
            roles.append(role)
            print(f'{name}: {len(frames)} frames; source {frames[0].size}; hotspot {hot}; mapped {len(role["macIdentifiers"])} slots',flush=True)
    manifest={'schemaVersion':1,'themeVersion':'1.5','appAssetVersion':'1.0.0',
              'title':'普通的鼠标指针 V1.5（修复版）','creator':'HappyCadogt',
              'licenseNotice':'原作者免费发布；免费学习交流，传播请声明作者。未经原作者许可请勿出售素材或宣称拥有素材版权。',
              'sourceOfArtwork':'Windows archive supplied by the user; Linux archive is retained unmodified for reference.',
              'animationNote':'兼容动画最多 24 帧，保持原循环时长；完整动画为实验模式，不宣称所有 macOS 原生后端支持超过 24 帧。',
              'roles':roles}
    (output/'manifest.json').write_text(json.dumps(manifest,ensure_ascii=False,indent=2)+'\n',encoding='utf-8')
    return manifest

if __name__=='__main__':
    ap=argparse.ArgumentParser();ap.add_argument('source',type=Path);ap.add_argument('output',type=Path)
    args=ap.parse_args();convert(args.source,args.output)
