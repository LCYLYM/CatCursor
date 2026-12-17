"""Maintainer-only CUR/ANI regressions. Needs Pillow; macOS app/build do not."""
import importlib.util, io, json, struct, unittest, zipfile
from pathlib import Path
from PIL import Image
ROOT=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('convert',ROOT/'Tools/convert_assets.py');convert=importlib.util.module_from_spec(spec);spec.loader.exec_module(convert)

def cur_dib(bits=8,alpha=False,transparent=False,topdown=False):
    w=h=2;stride=((w*bits+31)//32)*4
    palette=b'\xff\xff\xff\0\0\0\0\0' if bits==8 else b''
    if bits==8: row=b'\0\1\0\0'
    elif bits==24:row=b'\xff\xff\xff\0\0\0\0\0'
    else:row=b'\xff\xff\xff'+bytes([128 if alpha else 0])+b'\0\0\0'+bytes([255 if alpha else 0])
    mask=(b'\x80\0\0\0' if transparent else b'\0'*4)*h
    header=struct.pack('<IiiHHIIiiII',40,w,(-1 if topdown else 1)*h*2,1,bits,0,stride*h,0,0,2 if bits==8 else 0,0)
    dib=header+palette+row*h+mask
    return struct.pack('<HHH',0,2,1)+struct.pack('<BBBBHHII',2,2,0,0,1,1,len(dib),22)+dib

def chunk(tag,data):return tag+struct.pack('<I',len(data))+data+(b'\0' if len(data)%2 else b'')
def ani(icons,sequence=None,rates=None):
    steps=len(sequence) if sequence is not None else len(icons)
    header=struct.pack('<9I',36,len(icons),steps,0,0,0,0,2,3 if sequence is not None else 1)
    body=b'ACON'+chunk(b'anih',header)+chunk(b'LIST',b'fram'+b''.join(chunk(b'icon',i) for i in icons))
    if sequence is not None:body+=chunk(b'seq ',struct.pack('<'+'I'*len(sequence),*sequence))
    if rates is not None:body+=chunk(b'rate',struct.pack('<'+'I'*len(rates),*rates))
    return b'RIFF'+struct.pack('<I',len(body))+body

class CursorTests(unittest.TestCase):
    def test_palette_reserved_alpha_is_not_transparency(self):
        im,hot=convert.decode_cur(cur_dib());self.assertEqual(im.getpixel((0,0)),(255,255,255,255));self.assertEqual(hot,(1,1))
    def test_palette_and_mask_is_transparency(self):
        im,_=convert.decode_cur(cur_dib(transparent=True));self.assertEqual(im.getpixel((0,0)),(0,0,0,0));self.assertEqual(im.getpixel((1,0)),(0,0,0,255))
    def test_32bit_alpha(self):
        im,_=convert.decode_cur(cur_dib(32,alpha=True));self.assertEqual(im.getpixel((0,0)),(255,255,255,128))
    def test_32bit_zero_alpha_uses_and_mask(self):
        im,_=convert.decode_cur(cur_dib(32,transparent=True));self.assertEqual(im.getpixel((0,0))[3],0);self.assertEqual(im.getpixel((1,0))[3],255)
    def test_32bit_and_mask_overrides_alpha(self):
        im,_=convert.decode_cur(cur_dib(32,alpha=True,transparent=True));self.assertEqual(im.getpixel((0,0)),(0,0,0,0))
    def test_24bit_and_topdown(self):
        im,_=convert.decode_cur(cur_dib(24,transparent=True,topdown=True));self.assertEqual(im.getpixel((0,0))[3],0)
    def test_truncated_cur(self):
        with self.assertRaises(ValueError):convert.decode_cur(cur_dib()[:-1])
    def test_bad_hotspot(self):
        d=bytearray(cur_dib());struct.pack_into('<H',d,10,99)
        with self.assertRaises(ValueError):convert.decode_cur(bytes(d))
    def test_png_hotspot_validation(self):
        im=Image.new('RGBA',(2,2));b=io.BytesIO();im.save(b,format='PNG');payload=b.getvalue()
        d=struct.pack('<HHH',0,2,1)+struct.pack('<BBBBHHII',2,2,0,0,99,1,len(payload),22)+payload
        with self.assertRaises(ValueError):convert.decode_cur(d)
    def test_ani_sequence_and_timing(self):
        frames,hot,rates=convert.read_cursor(ani([cur_dib(),cur_dib(transparent=True)],[1,0,1],[2,4,6]))
        self.assertEqual(len(frames),3);self.assertEqual(rates,[2/60,4/60,6/60]);self.assertEqual(frames[0].getpixel((0,0))[3],0);self.assertEqual(frames[1].getpixel((0,0))[3],255)
    def test_bad_ani_index(self):
        with self.assertRaises(ValueError):convert.read_cursor(ani([cur_dib()],[9],[2]))
    def test_bad_ani_rate(self):
        with self.assertRaises(ValueError):convert.read_cursor(ani([cur_dib()],None,[0]))
    def test_truncated_riff(self):
        with self.assertRaises(ValueError):convert.read_cursor(ani([cur_dib()])[:-1])
    def test_uniform_sampling_retains_timing_distribution(self):
        self.assertEqual(convert.uniform_indices([1,1,2],4),[0,1,2,2])
    def test_every_original_pixel_and_hotspot(self):
        # All 1128 V1.7 source frames are compared byte-for-byte with the lossless sheets.
        m=json.loads((ROOT/'Resources/Theme/manifest.json').read_text());count=0
        with zipfile.ZipFile(ROOT/'Originals/Windows-V1.7-original.zip') as z:
            for r in m['roles']:
                frames,hot,delays=convert.read_cursor(z.read(r['source']));self.assertEqual(list(hot),r['sourceHotspot'])
                sheet=Image.open(ROOT/'Resources/Theme'/r['originalSheet']['file']).convert('RGBA')
                for i,frame in enumerate(frames):
                    self.assertEqual(sheet.crop((0,i*frame.height,frame.width,(i+1)*frame.height)).tobytes(),frame.tobytes());count+=1
        self.assertEqual(count,1128)

if __name__=='__main__':unittest.main(verbosity=2)
