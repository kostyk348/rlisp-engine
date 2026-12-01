#!/usr/bin/env python3
"""slice_sprites.py — нарезка CC0-полосы спрайтов на отдельные PNG без внешних библиотек.

Движок умеет блитить только целую текстуру, поэтому спрайт-лист режется заранее.
Поддержан 8-битный PNG (RGB/RGBA, без interlace) — этого достаточно для Kenney/OGA.

  python scripts/slice_sprites.py assets/battle/units.png assets/battle/unit 32 32
"""
import struct
import sys
import zlib
from pathlib import Path


def read_png(path: Path):
    data = path.read_bytes()
    assert data[:8] == b"\x89PNG\r\n\x1a\n", "не PNG"
    pos = 8
    w = h = bit = ctype = None
    idat = b""
    while pos < len(data):
        (ln,) = struct.unpack(">I", data[pos:pos + 4])
        tag = data[pos + 4:pos + 8]
        chunk = data[pos + 8:pos + 8 + ln]
        pos += 12 + ln
        if tag == b"IHDR":
            w, h, bit, ctype, comp, filt, inter = struct.unpack(">IIBBBBB", chunk)
            assert bit == 8 and inter == 0, "нужен 8-бит без interlace"
        elif tag == b"IDAT":
            idat += chunk
        elif tag == b"IEND":
            break
    raw = zlib.decompress(idat)
    ch = {0: 1, 2: 3, 4: 2, 6: 4}[ctype]
    stride = w * ch
    out = bytearray(w * h * 4)
    prev = bytearray(stride)
    p = 0
    for y in range(h):
        f = raw[p]
        p += 1
        line = bytearray(raw[p:p + stride])
        p += stride
        for i in range(stride):
            a = line[i - ch] if i >= ch else 0
            b = prev[i]
            c = prev[i - ch] if i >= ch else 0
            if f == 1:
                line[i] = (line[i] + a) & 0xFF
            elif f == 2:
                line[i] = (line[i] + b) & 0xFF
            elif f == 3:
                line[i] = (line[i] + ((a + b) >> 1)) & 0xFF
            elif f == 4:
                pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                line[i] = (line[i] + pr) & 0xFF
        prev = line
        for x in range(w):
            o = (y * w + x) * 4
            if ch == 4:
                out[o:o + 4] = line[x * 4:x * 4 + 4]
            elif ch == 3:
                out[o:o + 3] = line[x * 3:x * 3 + 3]
                out[o + 3] = 255
            elif ch == 1:
                v = line[x]
                out[o:o + 4] = bytes([v, v, v, 255])
    return w, h, out


def write_png(path: Path, w, h, rgba: bytes):
    def chunk(tag, data):
        return (struct.pack(">I", len(data)) + tag + data
                + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF))

    rows = b"".join(b"\x00" + rgba[y * w * 4:(y + 1) * w * 4] for y in range(h))
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr)
                     + chunk(b"IDAT", zlib.compress(rows, 9)) + chunk(b"IEND", b""))


def main():
    src = Path(sys.argv[1])
    prefix = sys.argv[2]
    tw, th = int(sys.argv[3]), int(sys.argv[4])
    w, h, px = read_png(src)
    cols, rows = w // tw, h // th
    n = 0
    for ry in range(rows):
        for rx in range(cols):
            tile = bytearray(tw * th * 4)
            for y in range(th):
                s = ((ry * th + y) * w + rx * tw) * 4
                tile[y * tw * 4:(y + 1) * tw * 4] = px[s:s + tw * 4]
            out = Path("%s_%02d.png" % (prefix, n))
            write_png(out, tw, th, tile)
            n += 1
    print("нарезано:", n, "спрайтов", tw, "x", th, "из", src.name)


if __name__ == "__main__":
    main()
