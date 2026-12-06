#!/usr/bin/env python3
"""Rasterize page operations from tools/render.lua with Pillow, using the plugin's fonts.
Usage: render.py ops.json out_prefix   -> out_prefix-1.png, out_prefix-2.png ..."""
import json, os, sys
from PIL import Image, ImageDraw, ImageFont
here = os.path.dirname(os.path.abspath(__file__))
fonts = os.path.join(here, '..', 'musescore.koplugin', 'fonts')
sys.path = [p for p in sys.path if p not in ('', '.')]
data = json.load(open(sys.argv[1]))
prefix = sys.argv[2]
sys.path.insert(0, here)
smufl = {}
for line in open(os.path.join(here, '..', 'musescore.koplugin', 'msczlib', 'smufl.lua')):
    line = line.strip()
    if '= { cp = 0x' in line:
        name = line.split('=')[0].strip()
        smufl[name] = int(line.split('cp = 0x')[1].split(',')[0].split(' ')[0], 16)
cache = {}
def font(kind, size):
    size = max(1, int(round(size)))
    key = (kind, size)
    if key not in cache:
        fn = {'music': 'Leland.otf', 'roman': 'Edwin-Roman.otf', 'bold': 'Edwin-Bold.otf',
              'italic': 'Edwin-Italic.otf'}[kind]
        cache[key] = ImageFont.truetype(os.path.join(fonts, fn), size)
    return cache[key]
W, H = data['width'], data['height']
for i, ops in enumerate(data['pages'], 1):
    img = Image.new('L', (W, H), 255)
    d = ImageDraw.Draw(img)
    for op in ops:
        k = op[0]
        if k == 'rect':
            x, y, w, h = op[1:5]
            import math
            if h < w and h < 6: h = max(round(y + h) - round(y), math.ceil(h - 0.05)); y = round(y); h = int(h)
            if w < h and w < 6: w = max(round(x + w) - round(x), math.ceil(w - 0.05)); x = round(x); w = int(w)
            d.rectangle([round(x), round(y), round(x + w) - 1, round(y + h) - 1] if w >= 1 and h >= 1
                        else [x, y, x + max(w, 1), y + max(h, 1)], fill=0)
        elif k == 'poly':
            pts = op[1]
            d.polygon(list(zip(pts[0::2], pts[1::2])), fill=0)
        elif k == 'glyph':
            name, x, y, em = op[1:5]
            d.text((x, y), chr(smufl[name]), font=font('music', em), fill=0, anchor='ls')
        elif k == 'text':
            s, x, y, size, kind = op[1:6]
            white = len(op) > 6 and op[6] == 'white'
            d.text((x, y), s, font=font(kind, size), fill=255 if white else 0, anchor='ls')
    out = f'{prefix}-{i}.png'
    img.save(out)
    print(out)
