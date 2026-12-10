"""Build the Pam Punk Studio Cyrillic extension to Chakra Petch.

Requires fonttools and skia-pathops. Pass the directory of unmodified Google
Fonts TTFs (https://github.com/google/fonts/tree/main/ofl/chakrapetch) and a
separate output directory. The derived fonts remain under the SIL OFL 1.1.
"""

from argparse import ArgumentParser
from functools import reduce
from math import radians, tan
from pathlib import Path

import pathops
from fontTools.misc.roundTools import otRound
from fontTools.pens.recordingPen import DecomposingRecordingPen
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib import TTFont

import angular
import rounded


FAMILY = 'Chakra Petch Studio'
STYLES = ('Regular', 'Medium', 'SemiBold', 'Bold', 'BoldItalic')
# Uppercase and lowercase each use the matching ancestral letterform.
ALIASES = dict(zip(
    'АВСЕНКМОРТХасеіорухЁёІ',
    'ABCEHKMOPTXaceiopyxËëI',
    strict=True,
))


class Outlines:
    def __init__(self, source):
        self.source = source
        self.glyph_set = source.getGlyphSet()
        self.cmap = source.getBestCmap()
        self.drawn = {}
        self.cap = source['OS/2'].sCapHeight
        self.xheight = source['OS/2'].sxHeight

        # Measure the source faces so the new strokes track their weight.
        h = self.points('H')
        self.side = h[0][0]
        self.stem = h[1][0] - self.side
        self.bar = h[2][1] - h[8][1]
        o = self.points('o')
        self.lower_side = self.box('n')[0]
        self.lower_stem = min(x for x, _ in o[8:]) - o[0][0]
        self.lower_bar = min(y for _, y in o[8:])

    def recording(self, letter):
        source = ALIASES.get(letter, letter)
        pen = DecomposingRecordingPen(self.glyph_set)
        self.glyph_set[self.cmap[ord(source)]].draw(pen)
        return pen

    def points(self, letter):
        return [args[0] for op, args in self.recording(letter).value
                if op in ('moveTo', 'lineTo')]

    def path(self, letter):
        if letter in self.drawn:
            return self.drawn[letter][1]
        path = pathops.Path()
        self.recording(letter).replay(path.getPen())
        return path

    def width(self, letter):
        if letter in self.drawn:
            return self.drawn[letter][0]
        source = ALIASES.get(letter, letter)
        return self.source['hmtx'][self.cmap[ord(source)]][0]

    def box(self, letter):
        return self.path(letter).bounds

    @staticmethod
    def poly(*points):
        path = pathops.Path()
        path.moveTo(*points[0])
        for point in points[1:]:
            path.lineTo(*point)
        path.close()
        return path

    def rect(self, left, bottom, right, top):
        return self.poly((left, bottom), (left, top), (right, top), (right, bottom))

    def fit(self, letter, left, bottom, right, top, mirror=False):
        path = self.path(letter)
        x_min, y_min, x_max, y_max = path.bounds
        sx = (right - left) / (x_max - x_min)
        sy = (top - bottom) / (y_max - y_min)
        if mirror:
            sx = -sx
            left = right
        return path.transform(sx, 0, 0, sy, left - sx * x_min, bottom - sy * y_min)

    def glyph(self, letter, advance, *parts):
        def union(first, second):
            return pathops.op(first, second, pathops.PathOp.UNION, clockwise=True)

        outline = reduce(union, parts)
        self.drawn[letter] = (otRound(advance), pathops.simplify(outline, clockwise=True))


def draw_straights(font):
    height = font.xheight
    side = font.lower_side
    stem = font.lower_stem
    bar = font.lower_bar

    width = font.width('n')
    right = width - side
    font.glyph('н', width,
               font.rect(side, 0, side + stem, height),
               font.rect(right - stem, 0, right, height),
               font.rect(side, (height - bar) / 2, right, (height + bar) / 2))

    width = font.width('M') - 90
    cap_m = font.fit('M', side, 0, width - side, height)
    font.glyph('м', width, cap_m)

    width = font.width('T') - 50
    side = font.box('T')[0]
    mid = width / 2
    font.glyph('т', width,
               font.rect(side, height - bar, width - side, height),
               font.rect(mid - stem / 2, 0, mid + stem / 2, height))

    # Extend the original Y's right diagonal into a single Cyrillic tail.
    (left_join, left_top, left_inner, fork_left,
     fork_right, right_inner, right_top, right_join) = font.points('Y')[:8]

    def x_at_height(start, end, level):
        x, y = start
        end_x, end_y = end
        return x + (end_x - x) * (level - y) / (end_y - y)

    heel = x_at_height(fork_right, right_inner, font.bar)
    foot = heel - font.cap * 0.11
    toe = x_at_height(right_top, right_join, 0)
    font.glyph('У', font.width('Y'), font.poly(
        left_top, left_inner, fork_left, fork_right, right_inner, right_top,
        (toe, 0), (foot, 0), (foot, font.bar), (heel, font.bar), left_join,
    ))


def draw_accents(font):
    left, bottom, right, top = font.box('\u0306')
    half_width = (right - left) / 2
    mark_height = top - bottom
    for letter, base in (('Й', 'И'), ('й', 'и'), ('Ў', 'У'), ('ў', 'у')):
        x_min, _, x_max, top = font.box(base)
        center = (x_min + x_max) / 2
        if letter == 'ў':
            center = font.width(base) / 2
        mark_bottom = top + (62 if letter.isupper() else 64)
        breve = font.fit('\u0306', center - half_width, mark_bottom,
                         center + half_width, mark_bottom + mark_height)
        font.glyph(letter, font.width(base), font.path(base), breve)

    # Give both dots their own space in repeated Ї/ї and mixed-case filenames.
    for letter, source in (('Ї', 'Ï'), ('ї', 'ï')):
        left, _, right, _ = font.box(source)
        margin = font.side * 0.8
        outline = font.path(source).transform(translateX=margin - left)
        font.glyph(letter, right - left + margin * 2, outline)


def install(font, outlines, italic=False):
    styles = font['name']
    cmap = font.getBestCmap()
    glyph_order = list(font.getGlyphOrder())
    glyf = font['glyf']
    additions = {ord(letter): cmap[ord(source)] for letter, source in ALIASES.items()}
    slant = tan(radians(-font['post'].italicAngle)) if italic else 0
    # Match the sidebearing shift used by the original Italic H.
    shift = font['hmtx'][cmap[ord('H')]][1] - outlines.side
    for letter, (advance, path) in sorted(outlines.drawn.items()):
        name = f'uni{ord(letter):04X}'
        if italic:
            path = path.transform(1, 0, slant, 1, shift, 0)
        pen = TTGlyphPen(None)
        path.draw(pen)
        glyph = pen.glyph(round=otRound)
        glyf[name] = glyph
        glyph.recalcBounds(glyf)
        font['hmtx'][name] = (advance, glyph.xMin)
        glyph_order.append(name)
        additions[ord(letter)] = name
    font.setGlyphOrder(glyph_order)

    for table in font['cmap'].tables:
        if table.isUnicode():
            table.cmap.update(additions)
    font['OS/2'].recalcUnicodeRanges(font)
    font['OS/2'].recalcCodePageRanges(font)
    if 'DSIG' in font:
        del font['DSIG']

    font['head'].fontRevision = 1.001
    for record in styles.names:
        if record.nameID in (1, 3, 4, 6, 16, 18, 21, 25):
            value = record.toUnicode().replace('Chakra Petch', FAMILY)
            record.string = value.replace('ChakraPetch', 'ChakraPetchStudio')
    postscript_name = styles.getDebugName(6)
    styles.setName(f'1.001;{postscript_name}', 3, 3, 1, 0x409)
    styles.setName('Version 1.001', 5, 3, 1, 0x409)
    styles.setName('Cyrillic extension to Chakra Petch for Pam Punk Studio.', 10, 3, 1, 0x409)


def build(source_dir, destination):
    if source_dir.resolve() == destination.resolve():
        raise ValueError('Use a separate output directory for the derived fonts.')
    destination.mkdir(parents=True, exist_ok=True)
    for style in STYLES:
        file = f'ChakraPetch-{style}.ttf'
        italic = style == 'BoldItalic'
        design = 'ChakraPetch-Bold.ttf' if italic else file
        with TTFont(source_dir / design) as upright:
            if upright['name'].getDebugName(1) not in ('Chakra Petch', 'Chakra Petch ' + style):
                raise ValueError(f'Expected an unmodified Chakra Petch face in {design}.')
            outlines = Outlines(upright)
            angular.draw(outlines)
            rounded.draw(outlines)
            draw_straights(outlines)
            draw_accents(outlines)
            with TTFont(source_dir / file, recalcTimestamp=False) as output:
                install(output, outlines, italic)
                output.save(destination / file)


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('destination', type=Path)
    args = parser.parse_args()
    build(args.source, args.destination)
