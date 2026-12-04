#!/usr/bin/env python3
"""Generates Sources/PolymerBase/CollationTable.swift for Collation.swift.

Run from the repository root:  python3 Tools/GenCollation.py
Needs only python3 and its unicodedata module. The output is deterministic.

What it writes (all dense arrays, indexed by scalar):
  records  Latin letters in U+00C0-024F, U+1E00-1EFF and U+FB00-FB06: up to two base-letter
           primaries, up to two secondary marks, case and compatibility flags.
  folds    the same scalars folded as Foundation's .caseInsensitive + .diacriticInsensitive
           (NFD, marks dropped, full case fold): up to three scalars, 10 bits each; 0 = unchanged.
  symbols  primary rank of whitespace, punctuation and symbols (U+0000-00FF, U+2000-20CF).
  halfwidth  width folding of U+FF5F-FF9F.
  markRank secondary rank of the combining marks U+0300-036F.

The three ORDER lists below are the order in which Foundation's localizedStandardCompare (English)
sorts single characters. They were captured on macOS 26 and are data, not logic; regenerate them
only when the reference behaviour changes. The check "collation.foundation" holds golden values.
"""
import unicodedata as ud

# Lowercase Latin letters with a primary weight of their own, merged with a-z, in sort order.
LETTER_ORDER = [
    0x61, 0x1e9a, 0x62, 0x180, 0x183, 0x63, 0x23c, 0x188, 0x64, 0x18c, 0x221, 0x1e9f, 0x65, 0x247,
    0x1dd, 0x66, 0x192, 0x67, 0x1e5, 0x1a3, 0x68, 0x195, 0x69, 0x131, 0x6a, 0x237, 0x249, 0x6b,
    0x199, 0x6c, 0x19a, 0x234, 0x19b, 0x6d, 0x6e, 0x19e, 0x235, 0x14b, 0x6f, 0x223, 0x70, 0x1a5,
    0x71, 0x24b, 0x138, 0x72, 0x24d, 0x73, 0x23f, 0x1e9c, 0x1e9d, 0x1aa, 0x74, 0x167, 0x1ab,
    0x1ad, 0x236, 0x75, 0x76, 0x1efd, 0x77, 0x78, 0x79, 0x24f, 0x1b4, 0x1eff, 0x21d, 0x7a, 0x1b6,
    0x225, 0x240, 0x1ef, 0x1b9, 0x1ba, 0xfe, 0x1bf, 0x1a8, 0x1bd, 0x185, 0x242, 0x149,
]
# Whitespace, controls, punctuation, symbols and currency in sort order (U+0001-00BF, D7, F7, 2000-20BF).
SYMBOL_ORDER = [
    0x1, 0x2, 0x3, 0x4, 0x5, 0x6, 0x7, 0x8, 0xe, 0xf, 0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16,
    0x17, 0x18, 0x19, 0x1a, 0x1b, 0x1c, 0x1d, 0x1e, 0x1f, 0x7f, 0x80, 0x81, 0x82, 0x83, 0x84, 0x86,
    0x87, 0x88, 0x89, 0x8a, 0x8b, 0x8c, 0x8d, 0x8e, 0x8f, 0x90, 0x91, 0x92, 0x93, 0x94, 0x95, 0x96,
    0x97, 0x98, 0x99, 0x9a, 0x9b, 0x9c, 0x9d, 0x9e, 0x9f, 0xad, 0x200b, 0x200c, 0x200d, 0x200e,
    0x200f, 0x202a, 0x202b, 0x202c, 0x202d, 0x202e, 0x2060, 0x2061, 0x2062, 0x2063, 0x2064, 0x2066,
    0x2067, 0x2068, 0x2069, 0x206a, 0x206b, 0x206c, 0x206d, 0x206e, 0x206f, 0x9, 0xa, 0xb, 0xc, 0xd,
    0x85, 0x2028, 0x2029, 0x20, 0x2000, 0x2001, 0x2002, 0x2003, 0x2004, 0x2005, 0x2006, 0x2008,
    0x2009, 0x200a, 0x205f, 0xa0, 0x2007, 0x202f, 0x203e, 0x5f, 0x2017, 0x2d, 0x2010, 0x2011,
    0x2012, 0x2013, 0x2014, 0x2015, 0x2053, 0x2c, 0x3b, 0x204f, 0x3a, 0x21, 0x203c, 0x2049, 0xa1,
    0x3f, 0x2048, 0x2047, 0xbf, 0x203d, 0x2e, 0x2024, 0x2025, 0x2026, 0xb7, 0x2055, 0x2056, 0x2058,
    0x2059, 0x205a, 0x205b, 0x205c, 0x205d, 0x205e, 0x27, 0x2018, 0x2019, 0x201a, 0x201b, 0x2039,
    0x203a, 0x22, 0x201c, 0x201d, 0x201e, 0x201f, 0xab, 0xbb, 0x28, 0x29, 0x5b, 0x5d, 0x7b, 0x7d,
    0x2045, 0x2046, 0x2016, 0xa7, 0xb6, 0x204b, 0x40, 0x2a, 0x204e, 0x2051, 0x2f, 0x5c, 0x26,
    0x204a, 0x23, 0x25, 0x2030, 0x2031, 0x2020, 0x2021, 0x2022, 0x2023, 0x2027, 0x2043, 0x204c,
    0x204d, 0x2032, 0x2033, 0x2034, 0x2057, 0x2035, 0x2036, 0x2037, 0x2038, 0x203b, 0x203f, 0x2054,
    0x2040, 0x2050, 0x2041, 0x2042, 0x60, 0xb4, 0x5e, 0xaf, 0xa8, 0xb8, 0xb0, 0xa9, 0xae, 0x2b,
    0xb1, 0xf7, 0xd7, 0x3c, 0x3d, 0x3e, 0xac, 0x7c, 0xa6, 0x7e, 0x2052, 0x2044, 0xa4, 0xa2, 0x24,
    0xa3, 0xa5, 0x20a0, 0x20a1, 0x20a2, 0x20a3, 0x20a4, 0x20a5, 0x20a6, 0x20a9, 0x20aa, 0x20ab,
    0x20ac, 0x20ad, 0x20ae, 0x20af, 0x20b0, 0x20b1, 0x20b2, 0x20b3, 0x20b4, 0x20b5, 0x20b6, 0x20b7,
    0x20b8, 0x20b9, 0x20ba, 0x20bb, 0x20bc, 0x20bd, 0x20be, 0x20bf, 0x20a7, 0x20a8, 0x2065,
]
# Combining marks U+0300-036F in secondary-weight order.
MARK_ORDER = [
    0x34f, 0x332, 0x313, 0x343, 0x314, 0x301, 0x341, 0x300, 0x340, 0x306, 0x302, 0x30c, 0x30a,
    0x342, 0x308, 0x344, 0x30b, 0x303, 0x307, 0x338, 0x327, 0x328, 0x304, 0x30d, 0x30e, 0x312,
    0x315, 0x31a, 0x33d, 0x33e, 0x33f, 0x346, 0x34a, 0x34b, 0x34c, 0x350, 0x351, 0x352, 0x357,
    0x35b, 0x35d, 0x35e, 0x316, 0x317, 0x318, 0x319, 0x31c, 0x31d, 0x31e, 0x31f, 0x320, 0x329,
    0x32a, 0x32b, 0x32c, 0x32f, 0x333, 0x33a, 0x33b, 0x33c, 0x347, 0x348, 0x349, 0x34d, 0x34e,
    0x353, 0x354, 0x355, 0x356, 0x359, 0x35a, 0x35c, 0x35f, 0x362, 0x336, 0x337, 0x335, 0x305,
    0x309, 0x30f, 0x310, 0x311, 0x31b, 0x321, 0x322, 0x323, 0x324, 0x325, 0x326, 0x32d, 0x32e,
    0x330, 0x331, 0x334, 0x339, 0x345, 0x358, 0x360, 0x361, 0x363, 0x368, 0x369, 0x364, 0x36a,
    0x365, 0x36b, 0x366, 0x36c, 0x36d, 0x367, 0x36e, 0x36f,
]


# ---- Marks: 7-bit secondary ids. Pseudo marks stand for strokes that have no combining form.
PSEUDO = {0xF0: 0x361, 0xDF: 0x36F}  # eth sorts just after U+0361; the sharp s mark after every real mark
order = []
for m in MARK_ORDER:
    order.append(m)
    for p, after in PSEUDO.items():
        if after == m:
            order.append(p)
MARK_ID = {cp: i + 1 for i, cp in enumerate(order)}
assert len(order) < 127
OTHER_MARK = 127
STROKE = {"ø": ("o", 0x338), "đ": ("d", 0x335), "ł": ("l", 0x335), "ħ": ("h", 0x335), "ð": ("d", 0xF0)}
EXPANSION = {"æ": ("ae", None), "œ": ("oe", None), "ß": ("ss", 0xDF)}  # letters, mark on the last one

# ---- Letters: 7-bit primary ids, 1-based positions in LETTER_ORDER.
LETTER_ID = {cp: i + 1 for i, cp in enumerate(LETTER_ORDER)}
assert len(LETTER_ORDER) < 127
OWN = {cp for cp in LETTER_ORDER if cp >= 0x80 and cp != 0xDF}  # sharp s is spelled out as ss


def letter_id(ch):
    lo = ch.lower()
    return LETTER_ID.get(ord(lo)) if len(lo) == 1 else None


def record(c):
    """Packed collation record of one scalar, or 0 when it is not a Latin letter we describe."""
    lo = c.lower()
    if len(lo) == 1 and ord(lo) in OWN:
        return LETTER_ID[ord(lo)] | (int(c != lo) << 28)
    d = ud.normalize("NFKD", c)
    compat = ud.normalize("NFD", c) != d
    letters, marks = [], []  # letters: (id, upper)
    for ch in d:
        if ud.combining(ch):
            marks.append(MARK_ID.get(ord(ch), OTHER_MARK))
            continue
        low = ch.lower()
        if low in EXPANSION:
            expanded, mark = EXPANSION[low]
            compat = compat or mark is None
            letters += [(LETTER_ID[ord(x)], ch != low) for x in expanded]
            if mark:
                marks.append(MARK_ID[mark])
        elif low in STROKE:
            base, mark = STROKE[low]
            letters.append((LETTER_ID[ord(base)], ch != low))
            marks.append(MARK_ID[mark])
        elif len(low) == 1 and ("a" <= low <= "z" or ord(low) in OWN):
            letters.append((LETTER_ID[ord(low)], ch != low))
        else:
            return 0
    if not 1 <= len(letters) <= 2 or len(marks) > 2:
        return 0
    letters += [(0, False)] * (2 - len(letters))
    marks += [0] * (2 - len(marks))
    return (letters[0][0] | letters[1][0] << 7 | marks[0] << 14 | marks[1] << 21
            | int(letters[0][1]) << 28 | int(letters[1][1]) << 29 | int(compat) << 30)


def fold(c):
    """Foundation's .caseInsensitive + .diacriticInsensitive for one scalar."""
    x = "".join(ch for ch in ud.normalize("NFD", c) if not ud.combining(ch)).casefold()
    return "".join(ch for ch in ud.normalize("NFD", x) if not ud.combining(ch))


def pack_fold(c):
    f = fold(c)
    if f == c.lower():
        return 0  # plain lowercasing (the standard library's) gives the same
    cps = [ord(ch) for ch in f]
    assert len(cps) <= 3 and all(0 < cp < 1024 for cp in cps), hex(ord(c))
    return cps[0] | (cps[1] if len(cps) > 1 else 0) << 10 | (cps[2] if len(cps) > 2 else 0) << 20


BLOCKS = [range(0xC0, 0x250), range(0x1E00, 0x1F00), range(0xFB00, 0xFB07)]
scalars = [chr(cp) for block in BLOCKS for cp in block]
records = [record(c) for c in scalars]
folds = [pack_fold(c) for c in scalars]

symbol_rank = {cp: i + 1 for i, cp in enumerate(SYMBOL_ORDER)}
symbols_low = [symbol_rank.get(cp, 0) for cp in range(0x100)]
symbols_gp = [symbol_rank.get(cp, 0) for cp in range(0x2000, 0x20D0)]
currency_rank = symbol_rank[0xA4]
halfwidth = [ord(ud.normalize("NFKC", chr(cp))) for cp in range(0xFF5F, 0xFFA0)]
mark_rank = [MARK_ID[cp] for cp in range(0x300, 0x370)]
ascii_letters = [LETTER_ID[ord(ch)] for ch in "abcdefghijklmnopqrstuvwxyz"]


def emit(name, doc, values, per_line=20):
    lines = [", ".join(str(v) for v in values[i:i + per_line]) for i in range(0, len(values), per_line)]
    return "    /// %s\n    static let %s: [%s] = [\n%s,\n    ]\n" % (
        doc, name, "UInt32" if name in ("records", "folds") else ("UInt16" if name != "markRank" and name != "asciiLetters" else "UInt8"),
        ",\n".join("        " + l for l in lines))


out = [
    "// Generated by Tools/GenCollation.py. Do not edit; change the generator and run it again.\n",
    "enum CollationTable {\n",
    "    /// First rank of the currency symbols in `symbolsLow` and `symbolsGeneralPunctuation` (they sort last).\n",
    "    static let currencyRank: UInt16 = %d\n\n" % currency_rank,
    emit("records", "Letter records for U+00C0-024F, U+1E00-1EFF, U+FB00-FB06 (in that order). Bits: primary 0-6, 7-13; marks 14-20, 21-27; upper 28, 29; compatibility 30.", records),
    "\n",
    emit("folds", "Folded text of the same scalars, three 10-bit scalars; 0 means plain lowercasing.", folds),
    "\n",
    emit("symbolsLow", "Primary rank of whitespace, controls, punctuation and symbols in U+0000-00FF (0: not one).", symbols_low),
    "\n",
    emit("symbolsGeneralPunctuation", "The same for U+2000-20CF.", symbols_gp),
    "\n",
    emit("halfwidth", "Width-folded scalars for U+FF5F-FF9F.", halfwidth, 12),
    "\n",
    emit("markRank", "Secondary rank of the combining marks U+0300-036F.", mark_rank, 28),
    "\n",
    emit("asciiLetters", "Primary id of a-z.", ascii_letters, 26),
    "}\n",
]
with open("Sources/PolymerBase/CollationTable.swift", "w") as f:
    f.write("".join(out))
