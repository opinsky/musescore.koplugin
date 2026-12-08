#!/usr/bin/env python3
"""Generates the project logo (docs/logo.svg) and the GitHub social preview
(docs/social-preview.svg) from Leland and Edwin glyph outlines, so the SVGs need
no fonts to display. Needs fontTools (pip install fonttools). PNG copies:
    magick -background none -density 192 docs/logo.svg -resize 512x512 docs/logo.png
    magick -density 96 docs/social-preview.svg docs/social-preview.png
"""
import os
from fontTools.ttLib import TTFont
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen

here = os.path.dirname(os.path.abspath(__file__))
root = os.path.join(here, '..')
fonts = os.path.join(root, 'musescore.koplugin', 'fonts')

BEZEL = '#2b2d31'
PAPER = '#f5f2ea'
INK = '#1c1c1e'
ACCENT = '#b5523b'   # chord symbols
MUTED = '#b9b3a6'    # title and composer placeholders


class Font:
    def __init__(self, name):
        f = TTFont(os.path.join(fonts, name))
        self.glyphs = f.getGlyphSet()
        self.cmap = f.getBestCmap()
        self.upm = f['head'].unitsPerEm
        self.hmtx = f['hmtx']

    def path(self, code, x, y, size):
        """Path data of one glyph, origin at (x, y), size = pixels per em. Returns (d, advance)."""
        s = size / self.upm
        name = self.cmap[code]
        pen = SVGPathPen(self.glyphs, ntos=lambda v: f'{v:.2f}'.rstrip('0').rstrip('.'))
        self.glyphs[name].draw(TransformPen(pen, (s, 0, 0, -s, x, y)))
        return pen.getCommands(), self.hmtx[name][0] * s

    def width(self, string, size):
        return sum(self.hmtx[self.cmap[ord(c)]][0] for c in string) * size / self.upm

    def text(self, string, x, y, size, fill, anchor='start', max_width=None):
        if max_width and self.width(string, size) > max_width:
            size *= max_width / self.width(string, size)
        width = self.width(string, size)
        if anchor == 'middle':
            x -= width / 2
        out = []
        for c in string:
            d, adv = self.path(ord(c), x, y, size)
            if d:
                out.append(d)
            x += adv
        return f'<path fill="{fill}" d="{" ".join(out)}"/>'


leland = Font('Leland.otf')
edwin = Font('Edwin-Roman.otf')
edwin_bold = Font('Edwin-Bold.otf')


def staff(x0, x1, y0, sp, notes, chords, final=False):
    """One staff with a treble clef. notes: list of (x, step, kind, group) where step 0 is
    the bottom line, kind 'q' (black) or 'h' (half); notes sharing a group get one beam."""
    lw = sp * 0.13
    out = [f'<rect x="{x0}" y="{y0 + i * sp - lw / 2:.2f}" width="{x1 - x0}" height="{lw:.2f}"/>'
           for i in range(5)]
    yof = lambda step: y0 + 4 * sp - step * sp / 2
    em = sp * 4
    d, _ = leland.path(0xE050, x0 + sp * 0.4, yof(2), em)          # G clef on the G line
    out.append(f'<path d="{d}"/>')
    d, _ = leland.path(0xE260, x0 + sp * 3.3, yof(4), em)           # B flat: D minor
    out.append(f'<path d="{d}"/>')
    head_w = sp * 1.18
    stem_w = sp * 0.12
    groups = {}
    for x, step, kind, group in notes:
        d, _ = leland.path(0xE0A4 if kind == 'q' else 0xE0A3, x, yof(step), em)
        out.append(f'<path d="{d}"/>')
        groups.setdefault(group, []).append((x, step))
    for group, members in groups.items():
        top = yof(max(s for _, s in members)) - sp * 3.0
        for x, step in members:
            sx = x + head_w - stem_w
            out.append(f'<rect x="{sx:.2f}" y="{top:.2f}" width="{stem_w:.2f}" '
                       f'height="{yof(step) - top - sp * 0.15:.2f}"/>')
        if group and len(members) > 1:
            xa = members[0][0] + head_w - stem_w
            xb = members[-1][0] + head_w
            for k in range(2 if group.startswith('s') else 1):
                y = top + k * sp * 0.75
                out.append(f'<rect x="{xa:.2f}" y="{y:.2f}" width="{xb - xa:.2f}" height="{sp * 0.5:.2f}"/>')
    bw = sp * 0.16
    if final:
        out.append(f'<rect x="{x1 - sp * 0.9:.2f}" y="{y0}" width="{bw:.2f}" height="{4 * sp}"/>')
        out.append(f'<rect x="{x1 - sp * 0.5:.2f}" y="{y0}" width="{sp * 0.5:.2f}" height="{4 * sp}"/>')
    else:
        out.append(f'<rect x="{x1 - bw:.2f}" y="{y0}" width="{bw:.2f}" height="{4 * sp}"/>')
    for x, name in chords:
        out.append(edwin_bold.text(name, x, y0 - sp * 2.5, sp * 2.1, ACCENT))
    return ''.join(out)


def device(tx=0, ty=0, scale=1):
    """The e-reader (wide bezel on the left, as on a Kindle Scribe) with a page of music,
    in a 256 x 256 box."""
    sp = 7.5
    body = [
        f'<rect x="38" y="16" width="184" height="224" rx="16" fill="{BEZEL}"/>',
        f'<rect x="68" y="26" width="144" height="204" rx="3" fill="{PAPER}"/>',
        # header: transposition, title, composer
        f'<rect x="76" y="36" width="24" height="3.5" rx="1.75" fill="{MUTED}"/>',
        f'<rect x="116" y="34.5" width="48" height="6" rx="3" fill="{INK}" opacity="0.75"/>',
        f'<rect x="180" y="36" width="24" height="3.5" rx="1.75" fill="{MUTED}"/>',
        f'<g fill="{INK}">',
        staff(76, 204, 86, sp, [
            (114, 1, 'q', 's1'), (124, 3, 'q', 's1'), (134, 5, 'q', 's1'), (144, 3, 'q', 's1'),
            (161, 4, 'q', 'e1'), (174, 2, 'q', 'e1'),
            (188, 0, 'q', ''),
        ], [(113, 'Dm'), (160, 'A7')]),
        staff(76, 204, 176, sp, [
            (114, 4, 'q', 'e2'), (127, 6, 'q', 'e2'),
            (142, 5, 'q', 's2'), (151, 3, 'q', 's2'), (160, 2, 'q', 's2'), (169, 1, 'q', 's2'),
            (182, 2, 'h', ''),
        ], [(113, 'Gm'), (148, 'A7'), (180, 'Dm')], final=True),
        '</g>',
    ]
    return f'<g transform="translate({tx} {ty}) scale({scale})">' + ''.join(body) + '</g>'


def write(name, text):
    path = os.path.join(root, 'docs', name)
    open(path, 'w').write(text)
    print('wrote', os.path.relpath(path, root))


write('logo.svg', '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 256 256" width="256" height="256">'
      + device() + '</svg>\n')

W, H = 1280, 640
preview = [
    f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {W} {H}" width="{W}" height="{H}">',
    f'<rect width="{W}" height="{H}" fill="{PAPER}"/>',
    device(70, 70, 500 / 256),
    edwin_bold.text('musescore.koplugin', 600, 285, 72, INK, max_width=610),
    edwin.text('MuseScore scores on KOReader e-readers', 602, 345, 36, INK, max_width=610),
    edwin.text('Transposition (B♭, E♭) · key change · concert chords · fit to page',
               602, 400, 24, '#5a5650', max_width=610),
    '</svg>\n',
]
write('social-preview.svg', ''.join(preview))
