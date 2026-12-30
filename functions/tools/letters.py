# Turns a font into the outlines functions/look-letters.js draws with, so the server needs no fonts.
#
#   python3 functions/tools/letters.py <font.woff2 or .ttf> functions/letters/<name>.json [weight]
#
# Needs fonttools and brotli. Only fonts with an open licence that allows it (OFL).
import json
import sys

from fontTools.pens.boundsPen import BoundsPen
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.ttLib import TTFont

LETTERS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789 .,:;!?'’\"“”&-–/()+#$%·ÀÁÂÃÄÅÆÇÈÉÊËÌÍÎÏÑÒÓÔÕÖØÙÚÛÜÝŒàáâãäåæçèéêëìíîïñòóôõöøùúûüýÿœß"

font = TTFont(sys.argv[1])
if len(sys.argv) > 3:
    from fontTools.varLib.instancer import instantiateVariableFont
    font = instantiateVariableFont(font, {"wght": float(sys.argv[3])})
glyphs, names, unit = font.getGlyphSet(), font.getBestCmap(), font["head"].unitsPerEm
out = {}
for letter in LETTERS:
    name = names.get(ord(letter))
    if not name:
        continue
    pen, box = SVGPathPen(glyphs, ntos=lambda n: str(round(n))), BoundsPen(glyphs)
    glyphs[name].draw(pen)
    glyphs[name].draw(box)
    out[letter] = [round(glyphs[name].width), pen.getCommands(), [round(n) for n in box.bounds] if box.bounds else None]
json.dump({"unit": unit, "glyphs": out}, open(sys.argv[2], "w"), ensure_ascii=False, separators=(",", ":"))
print(sys.argv[2], len(out), "letters")
