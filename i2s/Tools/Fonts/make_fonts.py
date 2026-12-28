#!/usr/bin/env python3
"""Builds Resources/Fonts/Families: every weight, width and italic of the typefaces i2s offers.

Usage: python3 Tools/Fonts/make_fonts.py <sources> (needs fontTools and brotli). <sources> holds these, unpacked:
  geist/ (npm geist), plex-sans/ plex-serif/ plex-mono/ (npm @ibm/plex-*-variable), monaspace/ (npm monaspace-font),
  commit/ (npm @fontsource-variable/commit-mono), jetbrains/ sn-pro/ space-grotesk/ (npm @expo-google-fonts/*),
  inter/ (Debian fonts-inter-variable), iosevka/ (Debian fonts-iosevka).
A variable font is one file per slant and is kept whole. The others are one file a style, without hinting (Polymer
draws unhinted); Iosevka also keeps only the characters the
app's Iosevka has always had, without its thousands of alternate forms.
Satoshi is not here: its license forbids publishing the files. `Tools/fetch_satoshi.sh` gets it.
"""
import glob, io, os, sys
from fontTools import merge, subset
from fontTools.ttLib import TTFont
from fontTools.varLib import instancer

SRC = sys.argv[1]
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "Resources", "Fonts")
OUT = os.path.join(ROOT, "Families")
WEIGHTS = {100: "Thin", 200: "ExtraLight", 300: "Light", 400: "Regular", 500: "Medium", 600: "SemiBold", 700: "Bold", 800: "ExtraBold", 900: "Black"}


def find(pattern):
    hits = sorted(glob.glob(os.path.join(SRC, glob.escape(pattern).replace("[*][*]", "**").replace("[*]", "*")), recursive=True))
    assert hits, "no file for " + pattern
    return hits[0]


def save(font, name, unicodes=None, features=("*",)):
    font.flavor = None
    options = subset.Options(hinting=False, layout_features=list(features), name_IDs=["*"], notdef_outline=True, glyph_names=False, legacy_cmap=False,
                             drop_tables=["DSIG", "FFTM", "gasp", "TTFA", "meta"])
    s = subset.Subsetter(options)
    s.populate(unicodes=unicodes or font.getBestCmap().keys())
    s.subset(font)
    font.save(os.path.join(OUT, name))


def whole(path, name):
    f = TTFont(path)
    f.flavor = None
    f.save(os.path.join(OUT, name))


os.makedirs(OUT, exist_ok=True)
for stem, folder in (("Geist", "geist-sans"), ("GeistMono", "geist-mono")):
    whole(find(f"geist/**/{folder}/{stem}-Variable.ttf"), stem + ".ttf")
    whole(find(f"geist/**/{folder}/{stem}-Italic[wght].ttf"), stem + "-Italic.ttf")
for stem, folder in (("Sans", "plex-sans"), ("Serif", "plex-serif"), ("Mono", "plex-mono")):
    whole(find(f"{folder}/**/complete/ttf/IBM Plex {stem} Var-Roman.ttf"), f"IBMPlex{stem}.ttf")
    whole(find(f"{folder}/**/complete/ttf/IBM Plex {stem} Var-Italic.ttf"), f"IBMPlex{stem}-Italic.ttf")
whole(find("inter/**/InterVariable.ttf"), "Inter.ttf")
whole(find("inter/**/InterVariable-Italic.ttf"), "Inter-Italic.ttf")
# On the line metrics of the app's Monaspice, so that text stays put; a changed Monaspace may not keep the name.
for cut in ("Neon", "Argon", "Xenon", "Radon", "Krypton"):
    f = TTFont(find(f"monaspace/**/Monaspace{cut}VarVF[wght,wdth,slnt].woff2"))
    f["hhea"].ascent, f["hhea"].descent, f["hhea"].lineGap = 1990, -500, 0
    for n in f["name"].names:
        if n.nameID in (1, 3, 4, 6, 16, 25): n.string = n.toUnicode().replace("Monaspace", "Monaspice")
    f.flavor = None
    f.save(os.path.join(OUT, f"Monaspice{cut}.ttf"))
for stem, folder, weights, italics in (("JetBrainsMono", "jetbrains", range(100, 900, 100), True), ("SNPro", "sn-pro", range(200, 1000, 100), True),
                                       ("SpaceGrotesk", "space-grotesk", range(300, 800, 100), False)):
    for w in weights:
        for italic in (False, True) if italics else (False,):
            tail = "_Italic" if italic else ""
            save(TTFont(find(f"{folder}/**/{stem}_{w}{WEIGHTS[w]}{tail}.ttf")), f"{stem}-{w}{'i' if italic else ''}.ttf")
# Commit Mono comes in pieces by script: one weight of each, joined.
for w in range(200, 800, 100):
    for italic in (False, True):
        parts = []
        for script in ("latin", "extra", "greek"):
            f = instancer.instantiateVariableFont(TTFont(find(f"commit/**/commit-mono-{script}-wght-{'italic' if italic else 'normal'}.woff2")), {"wght": w})
            f.flavor = None
            path = f"/tmp/commit-{script}.ttf"
            f.save(path)
            parts.append(path)
        save(merge.Merger().merge(parts), f"CommitMono-{w}{'i' if italic else ''}.ttf")
have = set(TTFont(os.path.join(ROOT, "Iosevka-Regular.ttf")).getBestCmap())
keep = [c for c in have if c < 0x2C00 and not 0x2800 <= c < 0x2900]
NAMES = {**WEIGHTS, 900: "Heavy"}
for width in ("", "Extended"):
    for w, name in NAMES.items():
        for italic in (False, True):
            style = width + (name if w != 400 else "") + ("Italic" if italic else "")
            save(TTFont(find(f"iosevka/**/Iosevka-{style or 'Regular'}.ttf")), f"Iosevka{width}-{w}{'i' if italic else ''}.ttf", keep,
                 ("ccmp", "locl", "mark", "mkmk", "kern"))
print(len(os.listdir(OUT)), "files,", sum(os.path.getsize(os.path.join(OUT, f)) for f in os.listdir(OUT)) // 1024, "KB")
