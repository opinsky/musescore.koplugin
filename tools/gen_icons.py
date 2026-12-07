#!/usr/bin/env python3
"""Generates the tab icons of the score's bottom panel (musescore.koplugin/icons/*.svg)
from Leland glyph outlines. Needs fontTools (pip install fonttools)."""
import os
from fontTools.ttLib import TTFont
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen

here = os.path.dirname(os.path.abspath(__file__))
plugin = os.path.join(here, '..', 'musescore.koplugin')
font = TTFont(os.path.join(plugin, 'fonts', 'Leland.otf'))
glyphs = font.getGlyphSet()
cmap = font.getBestCmap()
SPACE = 250  # font units per staff space (1000 per em)


def glyph(code, x, y, sp):
    """SVG path of a glyph with its origin at (x, y), sp pixels per staff space."""
    s = sp / SPACE
    pen = SVGPathPen(glyphs)
    glyphs[cmap[code]].draw(TransformPen(pen, (s, 0, 0, -s, x, y)))
    return f'<path d="{pen.getCommands()}"/>'


def svg(body):
    return ('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 48 48" width="48" height="48">'
            + body + '</svg>\n')


def write(name, body):
    path = os.path.join(plugin, 'icons', name + '.svg')
    os.makedirs(os.path.dirname(path), exist_ok=True)
    open(path, 'w').write(svg(body))


# Staff: five lines and a treble clef
lines = ''.join(f'<rect x="2" y="{y - 0.75}" width="44" height="1.5"/>' for y in (12, 18, 24, 30, 36))
write('mscz.staff', lines + glyph(0xE050, 9, 30, 6))

# Transposition: a flat and a sharp under an arrow
arrow = ('<rect x="8" y="5.25" width="28" height="1.5"/>'
         '<path d="M35 1.5 L41 6 L35 10.5 Z"/>')
write('mscz.transpose', arrow + glyph(0xE260, 9, 35, 10) + glyph(0xE262, 27, 31, 10))
print('ok')
