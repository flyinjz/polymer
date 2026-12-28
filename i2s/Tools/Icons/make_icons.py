#!/usr/bin/env python3
"""Builds Resources/Fonts/I2SIcons.ttf and Sources/I2S/Core/IconPackCodes.swift from five icon packs.

Usage: python3 Tools/Icons/make_icons.py <node_modules> (needs fontTools and picosvg). <node_modules> holds the npm
packages @iconify-json/ph, tabler, material-symbols, ri and carbon.

`roles.txt` names the icon of each pack for every icon role of the app; a leading * asks for the solid drawing, which
the player's buttons use in every style. Each pack's icons keep their own size against each other and are scaled as one
to the size of the app's Material icons; like those, a glyph is as wide as its ink and sits around the same middle line.
Codes are in plane 16 (private use), 0x200 apart by pack style, in the order of roles.txt: only ever add at its end.
"""
import json, os, re, statistics, sys
from fontTools.fontBuilder import FontBuilder
from fontTools.pens.boundsPen import BoundsPen
from fontTools.pens.cu2quPen import Cu2QuPen
from fontTools.pens.recordingPen import DecomposingRecordingPen, RecordingPen
from fontTools.pens.transformPen import TransformPen
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.svgLib.path import parse_path
from fontTools.ttLib import TTFont
from picosvg.svg import SVG

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..", "..")
MODULES = sys.argv[1]
ROWS = [l.rstrip("\n").split("|") for l in open(os.path.join(HERE, "roles.txt")) if l.strip()]
# Marks made of lines alone. Phosphor draws the filled ones as a box with the mark cut out, Remix
# as arrowheads: the filled styles keep the lines.
LINES = re.compile(r"^(arrow|chevron|ellipsis|line\.3|list\.|text\.|repeat|shuffle|plus$|window|scope|magnifying|waveform|slider|chart\.line|badge\.|play\.|dot\.radio|power|help|info|minus)")


def phosphor(style):
    def names(role, n, solid):
        if solid: return [n + "-fill"]
        if style == "-fill": return [n + ("-bold" if LINES.match(role) else "-fill")]
        return [n + style]
    return names


STYLES = [  # case in IconPack, column of roles.txt, package, the icon's names to try in order
    ("phosphor", 1, "ph", phosphor("")), ("phosphorLight", 1, "ph", phosphor("-light")),
    ("phosphorBold", 1, "ph", phosphor("-bold")), ("phosphorFill", 1, "ph", phosphor("-fill")),
    ("tabler", 2, "tabler", lambda r, n, s: [n + "-filled"] if s else [n]),
    ("tablerFilled", 2, "tabler", lambda r, n, s: [n + "-filled", n]),
    ("materialSymbols", 3, "material-symbols", lambda r, n, s: [n + "-rounded"] if s else [n + "-outline-rounded", n + "-rounded"]),
    ("materialSymbolsFilled", 3, "material-symbols", lambda r, n, s: [n + "-rounded"]),
    ("remix", 4, "ri", lambda r, n, s: [n + "-fill"] if s else [n + "-line", n]),
    ("remixFill", 4, "ri", lambda r, n, s: [n + ("-line" if LINES.match(r) and not s else "-fill"), n]),
    ("carbon", 5, "carbon", lambda r, n, s: [n + "--filled--alt", n + "-filled-alt", n + "--filled", n + "-filled"] if s else [n]),
]
UPM, MIDDLE, UNIT = 2048, 614, 85.2  # the Material icons' own: units a point of their 24 x 24 grid, and the middle line


def outline(pack, name):
    icon = pack["icons"].get(name)
    if icon is None:
        alias = pack["aliases"][name]
        icon = {**pack["icons"][alias["parent"]], **alias}
    w, h = icon.get("width", pack.get("width", 16)), icon.get("height", pack.get("height", 16))
    body = icon["body"].replace("currentColor", "#000")
    svg = SVG.fromstring(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}">{body}</svg>').topicosvg()
    pen = RecordingPen()
    for shape in svg.shapes():
        if shape.opacity: parse_path(shape.as_path().d, pen)
    if icon.get("hFlip"):
        flipped = RecordingPen()
        pen.replay(TransformPen(flipped, (-1, 0, 0, 1, w, 0)))
        pen = flipped
    scaled = RecordingPen()
    pen.replay(TransformPen(scaled, (24 / h, 0, 0, 24 / h, 0, 0)))
    b = BoundsPen(None)
    scaled.replay(b)
    return scaled, b.bounds


packs = {p: json.load(open(os.path.join(MODULES, "@iconify-json", p, "icons.json"))) for p in {s[2] for s in STYLES}}
material = TTFont(os.path.join(ROOT, "Resources", "Fonts", "SymbolsNerdFont-Regular.ttf"))
source = open(os.path.join(ROOT, "Sources", "I2S", "Core", "IconRoles.swift")).read()
table = source[source.index("static let material:"):]
codes = {r: int(c, 16) for r, c in re.findall(r'"([^"]+)": 0x([0-9A-F]+)', table[:table.index("]\n")])}
assert [r[0] for r in ROWS] and set(codes) == {r[0] for r in ROWS}, "roles.txt and IconRoles differ"
glyphs, cmap = material.getGlyphSet(), material.getBestCmap()


def material_size(role):
    b = BoundsPen(glyphs)
    glyphs[cmap[codes[role]]].draw(b)
    return max(b.bounds[2] - b.bounds[0], b.bounds[3] - b.bounds[1]) / UNIT


order, charmap, built, metrics, scales = [".notdef"], {}, {".notdef": TTGlyphPen(None).glyph()}, {".notdef": (UPM // 2, 0)}, {}
for k, (case, column, package, names) in enumerate(STYLES):
    pack, drawn = packs[package], []
    for row in ROWS:
        cell = row[column]
        solid, name = cell.startswith("*"), cell.lstrip("*")
        found = next((n for n in names(row[0], name, solid) if n in pack["icons"] or n in pack.get("aliases", {})), None)
        assert found, f"{package} has no {name} for {row[0]}"
        drawn.append((row[0], *outline(pack, found)))
    # One factor for every style of a pack, so that switching style never changes the size.
    if package not in scales:
        scales[package] = statistics.median(material_size(r) / max(b[2] - b[0], b[3] - b[1]) for r, _, b in drawn)
    s = UNIT * scales[package]
    for i, (role, pen, b) in enumerate(drawn):
        g = f"{case}.{i}"
        tt = TTGlyphPen(None)
        pen.replay(TransformPen(Cu2QuPen(tt, 1.0, reverse_direction=False), (s, 0, 0, -s, -b[0] * s, MIDDLE + 12 * s)))
        order.append(g); built[g] = tt.glyph(); metrics[g] = (max(1, round((b[2] - b[0]) * s)), 0)
        charmap[0x100000 + k * 0x200 + i] = g

fb = FontBuilder(UPM, isTTF=True)
fb.setupGlyphOrder(order)
fb.setupCharacterMap(charmap)
fb.setupGlyf(built)
fb.setupHorizontalMetrics(metrics)
fb.setupHorizontalHeader(ascent=1638, descent=-410)
fb.setupNameTable({"familyName": "I2S Icons", "styleName": "Regular",
                   "copyright": "Icons from Phosphor (MIT), Tabler (MIT), Material Symbols (Apache 2.0), Remix Icon (Remix Icon License 1.0) and Carbon (Apache 2.0)."})
fb.setupOS2(sTypoAscender=1638, sTypoDescender=-410, usWinAscent=1638, usWinDescent=410)
fb.setupPost(keepGlyphNames=False)
fb.save(os.path.join(ROOT, "Resources", "Fonts", "I2SIcons.ttf"))
with open(os.path.join(ROOT, "Sources", "I2S", "Core", "IconPackCodes.swift"), "w") as f:
    f.write("// Generated by Tools/Icons/make_icons.py. Do not edit; change roles.txt and run it again.\n\n"
            "/// The packs drawn in I2SIcons.ttf: a style's code for a role is its base plus the role's place in `order`.\n"
            "enum IconPackCodes {\n    static let order = [\n")
    line = "       "
    for r in ROWS:
        item = f' "{r[0]}",'
        if len(line) + len(item) > 140: f.write(line + "\n"); line = "       "
        line += item
    f.write(line + "\n    ]\n\n    static let bases: [IconPack: UInt32] = [\n")
    f.write("".join(f"        .{case}: 0x{0x100000 + k * 0x200:X},\n" for k, (case, *_) in enumerate(STYLES)))
    f.write("    ]\n}\n")
print(len(order) - 1, "icons; scales", {k: round(v, 3) for k, v in scales.items()}, os.path.getsize(os.path.join(ROOT, "Resources", "Fonts", "I2SIcons.ttf")) // 1024, "KB")
