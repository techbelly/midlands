#!/usr/bin/env python3
# Makes the picture page's font: Source Serif 4 with every axis at rest, cut down to plain Latin text.
import shutil
from fontTools import subset
from fontTools.ttLib import TTFont
from fontTools.varLib import instancer

WHOLE = 'notebook/fonts/SourceSerif4.ttf'
OUT = 'site/fonts/picture-serif.ttf'
NAME = 'Picture Serif'
KEPT = set(map(chr, range(0x20, 0x7F))) | set('·–—‘’“”…×→')

font = TTFont(WHOLE)
at_rest = {axis.axisTag: axis.defaultValue for axis in font['fvar'].axes}
font = instancer.instantiateVariableFont(font, at_rest)

options = subset.Options()
options.layout_features = []
options.name_IDs = [0, 1, 2, 3, 4, 5, 6, 13, 14]
options.notdef_outline = True
options.hinting = False
subsetter = subset.Subsetter(options)
subsetter.populate(unicodes=[ord(c) for c in KEPT])
subsetter.subset(font)

for record in font['name'].names:
    if record.nameID in (1, 4, 16):
        record.string = NAME
    elif record.nameID == 6:
        record.string = NAME.replace(' ', '') + '-Regular'
    elif record.nameID == 3:
        record.string = NAME + ': a subset of Source Serif 4'
font.save(OUT)
shutil.copyfile('notebook/fonts/OFL.txt', 'site/fonts/OFL-SourceSerif.txt')

had = font.getBestCmap()
print(f'{OUT}: {len(had)} characters, with axes at rest {at_rest}')
