#!/usr/bin/env python3
"""Render README artwork from bundled cursor frames. Requires Pillow.

No screen capture or desktop access. GIFs are artwork previews, not recordings.
"""
from pathlib import Path
import json
from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[1]
THEME = ROOT / 'Resources/Theme'
OUT = ROOT / 'Docs/media'
ROLES = json.loads((THEME / 'manifest.json').read_text())['roles']
INDEX = {r['id']: r for r in ROLES}
INK = '#282923'
PAPER = '#f7f4eb'
MUTED = '#77796b'


def font(size, bold=False):
    choices = [
        '/System/Library/Fonts/Supplemental/Arial Bold.ttf' if bold else '/System/Library/Fonts/Supplemental/Arial.ttf',
        'DejaVuSans-Bold.ttf' if bold else 'DejaVuSans.ttf',
    ]
    for path in choices:
        try:
            return ImageFont.truetype(path, size)
        except OSError:
            pass
    return ImageFont.load_default(size=size)


SHEETS = {r['id']: Image.open(THEME / r['originalSheet']['file']).convert('RGBA') for r in ROLES}


def sprite(role, index=0, size=116):
    r = INDEX[role]
    w, h = r['sourceWidth'], r['sourceHeight']
    i = index % r['originalFrames']
    im = SHEETS[role].crop((0, i*h, w, (i+1)*h))
    return im.resize((size, size), Image.Resampling.LANCZOS)


def put(im, role, x, y, size=116, index=0):
    im.paste(sprite(role, index, size), (x, y), sprite(role, index, size))


def text(draw, xy, value, size=20, color=INK, bold=False):
    draw.text(xy, value, font=font(size, bold), fill=color)


def hero():
    im = Image.new('RGB', (1200, 560), PAPER)
    d = ImageDraw.Draw(im)
    d.rounded_rectangle((34, 32, 1166, 528), radius=32, outline='#dadbc9', width=2)
    text(d, (76, 68), 'HAPPYCATDOGT\'S CURSORS / MACOS EDITION', 17, MUTED, True)
    text(d, (72, 133), 'CatCursor', 96, bold=True)
    text(d, (78, 252), 'Your favorite cat cursors, now on Mac.', 29)
    total_frames = sum(r['originalFrames'] for r in ROLES)
    text(d, (78, 307), f'17 cursor roles  /  {total_frames:,} original frames  /  V1.7', 20, MUTED)
    d.rounded_rectangle((78, 375, 291, 423), radius=24, fill='#dce7b9')
    text(d, (102, 388), 'Made for macOS', 20, bold=True)
    text(d, (78, 474), 'Artwork: happycatdogt   /   macOS adaptation: LCYLYM', 16, MUTED)
    d.ellipse((797, 110, 1129, 442), fill='#e5eaca')
    put(im, 'normal', 829, 138, 270, 100)
    put(im, 'working', 708, 345, 110, 8)
    put(im, 'link', 1050, 349, 100)
    im.save(OUT / 'cover.png')


def gallery():
    im = Image.new('RGB', (1200, 890), PAPER)
    d = ImageDraw.Draw(im)
    text(d, (48, 32), 'Meet the whole family.', 42, bold=True)
    text(d, (50, 91), 'All 17 original cursor roles. Pick a favorite, or let the pointer change with context.', 19, MUTED)
    for i, r in enumerate(ROLES):
        x, y = 42 + (i % 6)*187, 147 + (i // 6)*231
        d.rounded_rectangle((x, y, x+174, y+210), radius=20, fill='#ffffff', outline='#e8e6dd')
        put(im, r['id'], x+29, y+20, index=r['originalFrames']//2)
        label = r['id'].replace('diagonal', 'diagonal ').capitalize()
        text(d, (x+17, y+160), label, 19, bold=True)
        text(d, (x+17, y+185), f"{r['originalFrames']} " + ('frame' if r['originalFrames']==1 else 'frames'), 13, MUTED)
    text(d, (48, 853), 'Original artwork by happycatdogt. Enlarged asset previews.', 16, MUTED)
    im.save(OUT / 'gallery.png')


def animation(name, roles, dark=False):
    width, height = 720, 280
    bg = '#232720' if dark else PAPER
    fg = '#f3f1e7' if dark else INK
    count = max(INDEX[r]['originalFrames'] for r in roles)
    frames = []
    for i in range(count):
        im = Image.new('RGB', (width, height), bg)
        d = ImageDraw.Draw(im)
        text(d, (28, 20), 'THE ORIGINAL ANIMATION', 15, fg, True)
        for j, role in enumerate(roles):
            x = 44 + j*232
            put(im, role, x+24, 62, 140, i)
            text(d, (x+24, 220), role.capitalize(), 19, fg)
        text(d, (28, 255), 'Asset preview / happycatdogt', 12, '#a3a68e' if dark else MUTED)
        frames.append(im.quantize(colors=128, method=Image.Quantize.MEDIANCUT))
    # GIF stores centiseconds: 30/30/40 ms preserves the original 30 fps average.
    durations = [round((i+1)*100/30)*10-round(i*100/30)*10 for i in range(count)]
    frames[0].save(OUT / name, save_all=True, append_images=frames[1:], loop=0,
                   duration=durations, disposal=2, optimize=False)


if __name__ == '__main__':
    OUT.mkdir(parents=True, exist_ok=True)
    hero()
    gallery()
    animation('everyday.gif', ['normal', 'working', 'busy'])
    animation('details.gif', ['text', 'link', 'move'], dark=True)
    print('Rendered four artwork previews from bundled original frames.')
