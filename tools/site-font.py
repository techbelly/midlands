#!/usr/bin/env python3
# The site's font for code: JuliaMono, cut down to the characters the site
# shows in code (Nile, mooi, the equations, generated code), and renamed,
# as JuliaMono's licence asks of a changed copy.
#
# Most monospace fonts have no ⟦ or ⟧, and without them the columns of
# Nile's equations do not line up. JuliaMono has them, and Nile's other
# signs, at one width.
#
#   python3 tools/site-font.py path/to/JuliaMono-Regular.woff2
#
# needs fonttools and brotli (pip install fonttools brotli). The font is
# from https://github.com/cormullion/juliamono (SIL Open Font Licence 1.1,
# site/fonts/OFL.txt). Run it again when the site shows a character it has
# not shown before; it says which characters it kept.
import glob, sys
from fontTools import subset
from fontTools.ttLib import TTFont

SHOWN = ['gezira/*.nl', 'roda/*.nl', 'notebook/nl/*', 'umgeni/meaning/*.mooi', 'mooi/examples/**/*.mooi',
         'site/pages/*.html', 'site/src/**/*.elm']
NAME = 'Midlands Mono'
OUT = 'site/fonts/midlands-mono.woff2'

wanted = set(map(chr, range(0x20, 0x7F)))
for pattern in SHOWN:
    for path in glob.glob(pattern, recursive=True):
        wanted |= {c for c in open(path, encoding='utf-8').read() if ord(c) > 0x7F}
wanted |= set('αβγδεζηθικλμνξοπρστυφχψω')

font = TTFont(sys.argv[1])
had = font.getBestCmap()
missing = sorted(c for c in wanted if ord(c) not in had)
kept = sorted(c for c in wanted if ord(c) in had)

options = subset.Options()
options.flavor = 'woff2'
options.layout_features = []          # no ligatures: code is shown as it is written
options.name_IDs = [0, 1, 2, 3, 4, 5, 6, 13, 14]
options.notdef_outline = True
subsetter = subset.Subsetter(options)
subsetter.populate(unicodes=[ord(c) for c in kept])
subsetter.subset(font)

for record in font['name'].names:
    if record.nameID in (1, 4, 16):
        record.string = NAME
    elif record.nameID == 6:
        record.string = NAME.replace(' ', '') + '-Regular'
    elif record.nameID == 3:
        record.string = NAME + ': a subset of JuliaMono'
font.flavor = 'woff2'
font.save(OUT)

print(f'{OUT}: {len(kept)} characters')
print('beyond ASCII:', ''.join(c for c in kept if ord(c) > 0x7F))
if missing:
    print('not in JuliaMono, left to the fallback font:', ' '.join(f'{c} U+{ord(c):04X}' for c in missing))
