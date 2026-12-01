#!/usr/bin/env python3
"""make_map_ne.py — карта мира для гейоскейпа.

Основа: Natural Earth 110m (public domain) — узнаваемые континенты и границы стран.
Сверху: зоны стран OpenXcom из countries.rul (тонкие рамки) — совпадают с игровой логикой
(эти боксы используются для попадания НЛО и реакции страны).

Рендер в 2× с даунсэмплом (сглаживание берегов), PNG без внешних библиотек.
Выход: assets/geoscape/map.png (640x320)
"""
import json
import struct
import sys
import zlib
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from extract_ox_data import parse_yaml_subset  # noqa: E402

W, H = 640, 320
SS = 2
OW, OH = W * SS, H * SS


def write_png(path, w, h, rows):
    raw = b"".join(b"\x00" + bytes(r) for r in rows)

    def chunk(tag, data):
        return (struct.pack(">I", len(data)) + tag + data
                + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF))

    ihdr = struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr)
                     + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


def project(lon, lat):
    return ((lon + 180.0) / 360.0 * OW, (90.0 - lat) / 180.0 * OH)


def rings_of(geom):
    t = geom["type"]
    if t == "Polygon":
        return [geom["coordinates"][0]]
    if t == "MultiPolygon":
        return [poly[0] for poly in geom["coordinates"]]
    return []


def fill_poly(buf, pts, col):
    """Сканлайн, even-odd — для карты достаточно (дыры игнорируются)."""
    n = len(pts)
    if n < 3:
        return
    ys = [p[1] for p in pts]
    y0 = max(0, int(min(ys)))
    y1 = min(OH - 1, int(max(ys)) + 1)
    for y in range(y0, y1 + 1):
        yc = y + 0.5
        xs = []
        j = n - 1
        for i in range(n):
            yi, yj = pts[i][1], pts[j][1]
            if (yi > yc) != (yj > yc):
                xi, xj = pts[i][0], pts[j][0]
                xs.append(xi + (yc - yi) * (xj - xi) / (yj - yi))
            j = i
        xs.sort()
        for k in range(0, len(xs) - 1, 2):
            xa = max(0, int(xs[k] + 0.5))
            xb = min(OW - 1, int(xs[k + 1] - 0.5))
            for x in range(xa, xb + 1):
                buf[y][x] = col


def main():
    root = Path(sys.argv[1])
    here = Path(__file__).parent.parent
    out = Path(sys.argv[2])

    land = json.loads((here / "assets/geoscape/src/land.geojson").read_text(encoding="utf-8"))
    borders = json.loads((here / "assets/geoscape/src/countries.geojson").read_text(encoding="utf-8"))

    # океан с градиентом по широте
    buf = []
    for y in range(OH):
        lat = 90.0 - 180.0 * (y + 0.5) / OH
        k = 1.0 - 0.25 * abs(lat) / 90.0
        buf.append([(int(11 * k), int(26 * k), int(52 * k))] * OW)

    # сетка 30°
    grid = (18, 34, 58)
    for x in range(0, OW, OW // 12):
        for y in range(OH):
            buf[y][x] = grid
    for y in range(0, OH, OH // 6):
        for x in range(OW):
            buf[y][x] = grid

    # суша
    for f in land["features"]:
        for ring in rings_of(f["geometry"]):
            fill_poly(buf, [project(c[0], c[1]) for c in ring], (58, 86, 58))

    # страны: лёгкая вариация тона + тёмные границы
    for f in borders["features"]:
        for ring in rings_of(f["geometry"]):
            pts = [project(c[0], c[1]) for c in ring]
            fill_poly(buf, pts, (70, 96, 66))
            for i in range(len(pts)):
                x0, y0 = pts[i]
                x1, y1 = pts[(i + 1) % len(pts)]
                steps = int(max(abs(x1 - x0), abs(y1 - y0))) + 1
                if steps > 4000:
                    continue
                for s in range(steps):
                    t = s / steps
                    x = int(x0 + (x1 - x0) * t)
                    y = int(y0 + (y1 - y0) * t)
                    if 0 <= x < OW and 0 <= y < OH:
                        buf[y][x] = (40, 58, 44)

    # зоны стран OpenXcom (тонкие рамки) — игровая география на карте
    countries = parse_yaml_subset(
        (root / "bin/standard/xcom1/countries.rul").read_text(encoding="utf-8", errors="replace")
    )["countries"]
    zone_col = (118, 148, 96)
    for c in countries:
        for b in c.get("areas") or []:
            if len(b) < 4:
                continue
            lon0, lon1, lat0, lat1 = b[0], b[1], b[2], b[3]
            la0, la1 = -lat1, -lat0          # у OpenXcom север отрицательный
            boxes = [(lon0, lon1)] if lon0 <= lon1 else [(lon0, 180.0), (-180.0, lon1)]
            for (x0l, x1l) in boxes:
                px0, py0 = project(x0l, la0)
                px1, py1 = project(x1l, la1)
                x0, x1 = int(min(px0, px1)), int(max(px0, px1))
                y0, y1 = int(min(py0, py1)), int(max(py0, py1))
                for x in range(max(0, x0), min(OW, x1 + 1)):
                    if 0 <= y0 < OH:
                        buf[y0][x] = zone_col
                    if 0 <= y1 < OH:
                        buf[y1][x] = zone_col
                for y in range(max(0, y0), min(OH, y1 + 1)):
                    if 0 <= x0 < OW:
                        buf[y][x0] = zone_col
                    if 0 <= x1 < OW:
                        buf[y][x1] = zone_col

    # даунсэмпл SS×SS
    rows = []
    for y in range(H):
        row = []
        for x in range(W):
            r = g = b = 0
            for dy in range(SS):
                src = buf[y * SS + dy]
                for dx in range(SS):
                    p = src[x * SS + dx]
                    r += p[0]
                    g += p[1]
                    b += p[2]
            k = SS * SS
            row.extend((r // k, g // k, b // k))
        rows.append(row)

    out.parent.mkdir(parents=True, exist_ok=True)
    write_png(out, W, H, rows)
    print("карта:", out, W, "x", H)


if __name__ == "__main__":
    main()
