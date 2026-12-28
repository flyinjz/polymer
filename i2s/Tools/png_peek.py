# Prints a PNG's size and a coarse picture of it in characters (dark to light), so a CI log
# shows what a screenshot holds without downloading it. Standard library only.
#   python3 Tools/png_peek.py image.png [columns]
import struct, sys, zlib

def read(path):
    data = open(path, "rb").read()
    assert data[:8] == b"\x89PNG\r\n\x1a\n", "not a PNG"
    pos, idat, w = 8, b"", 0
    while pos < len(data):
        n, kind = struct.unpack(">I4s", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + n]
        if kind == b"IHDR":
            w, h, depth, ctype, _, _, interlace = struct.unpack(">IIBBBBB", body)
            assert depth == 8 and interlace == 0 and ctype in (2, 6), "only 8-bit RGB(A), not interlaced"
            bpp = 3 if ctype == 2 else 4
        elif kind == b"IDAT":
            idat += body
        pos += 12 + n
    raw, stride, rows, prev = zlib.decompress(idat), w * bpp, [], bytearray(w * bpp)
    for y in range(h):
        f, line = raw[y * (stride + 1)], bytearray(raw[y * (stride + 1) + 1:(y + 1) * (stride + 1)])
        for i in range(stride):
            a = line[i - bpp] if i >= bpp else 0
            b, c = prev[i], prev[i - bpp] if i >= bpp else 0
            if f == 1: line[i] = (line[i] + a) & 255
            elif f == 2: line[i] = (line[i] + b) & 255
            elif f == 3: line[i] = (line[i] + (a + b) // 2) & 255
            elif f == 4:
                p = a + b - c; pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                line[i] = (line[i] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        rows.append(line); prev = line
    return w, h, bpp, rows

path = sys.argv[1]; cols = int(sys.argv[2]) if len(sys.argv) > 2 else 40
w, h, bpp, rows = read(path)
ramp = " .:-=+*#%@"
cell = w / cols; lines = int(h / (cell * 2))
print(f"{path}: {w}x{h}")
for r in range(lines):
    y = int((r + 0.5) * cell * 2); out = ""
    for c in range(cols):
        x = int((c + 0.5) * cell); p = rows[y][x * bpp:x * bpp + 3]
        out += ramp[min(9, int((0.2126 * p[0] + 0.7152 * p[1] + 0.0722 * p[2]) / 256 * 10))]
    print("|" + out + "|")
