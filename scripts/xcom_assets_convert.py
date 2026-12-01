#!/usr/bin/env python3
"""Конвертер оригинальных ассетов X-COM (PCK/TAB/BDY) в PNG.

Зачем: движок умеет читать PCK/TAB/BDY напрямую (нативы pck-frame,
pck-frames, bdy-frame, pck-sprite-count), но для отладки и для тех, кто
хочет посмотреть спрайты в обычном просмотрщике, нужен экспорт в PNG.

Оригинальные файлы в репозиторий не входят (проприетарная лицензия):
укажите путь к своей установке, например
    python scripts/xcom_assets_convert.py --data "C:/GAMES/XCOM/UFO" --out out/

Формат:
  PCK — заголовок спрайта: u32 pos, u8 w, u8 h; далее RLE:
        0xFF <n> — n прозрачных пикселей, иначе байт = индекс палитры.
  TAB — u16 на спрайт: смещение в PCK.
  BDY — фон 320x200, тот же RLE без заголовков.
  PALETTES.DAT — 768 байт RGB.

Без --data скрипт собирает синтетический набор для проверки пайплайна
(--selftest) в assets/xcom_orig_sample/.
"""

import argparse
import struct
from pathlib import Path

BG_W, BG_H = 320, 200


def load_palette(path: Path):
    raw = path.read_bytes()
    if len(raw) < 768:
        raise SystemExit(f"палитра {path}: {len(raw)} байт, нужно 768")
    return [tuple(raw[i * 3:i * 3 + 3]) for i in range(256)]


def rle_decode(data: bytes, limit: int) -> bytes:
    out = bytearray()
    i = 0
    while i < len(data) and len(out) < limit:
        b = data[i]
        i += 1
        if b == 0xFF:
            if i >= len(data):
                break
            out.extend(b"\x00" * data[i])
            i += 1
        else:
            out.append(b)
    if len(out) < limit:
        out.extend(b"\x00" * (limit - len(out)))
    return bytes(out[:limit])


def pck_sprites(pck: Path, tab: Path):
    pck_bytes = pck.read_bytes()
    tab_bytes = tab.read_bytes()
    n = len(tab_bytes) // 2
    offsets = [struct.unpack_from("<H", tab_bytes, i * 2)[0] for i in range(n)]
    sprites = []
    for i, off in enumerate(offsets):
        if off + 8 > len(pck_bytes):
            break
        data_pos, w, h = struct.unpack_from("<IBB", pck_bytes, off)
        end = offsets[i + 1] if i + 1 < len(offsets) else len(pck_bytes)
        idx = rle_decode(pck_bytes[data_pos:end], w * h)
        sprites.append((w, h, idx))
    return sprites


def to_rgba(w: int, h: int, idx: bytes, pal):
    px = bytearray()
    for v in idx[: w * h]:
        if v == 0:
            px.extend((0, 0, 0, 0))
        else:
            r, g, b = pal[v]
            px.extend((r, g, b, 255))
    return bytes(px)


def write_png(path: Path, w: int, h: int, rgba: bytes):
    """Минимальный PNG без зависимостей (zlib из stdlib)."""
    import zlib

    raw = bytearray()
    stride = w * 4
    for y in range(h):
        raw.append(0)
        raw.extend(rgba[y * stride:(y + 1) * stride])

    def chunk(tag: bytes, data: bytes) -> bytes:
        return (struct.pack(">I", len(data)) + tag + data
                + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF))

    ihdr = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr)
                     + chunk(b"IDAT", zlib.compress(bytes(raw), 9))
                     + chunk(b"IEND", b""))


def encode_pck(sprites):
    """Собрать PCK/TAB из списка (w, h, индексы) — для самопроверки."""
    pck = bytearray()
    tab = bytearray()
    for w, h, idx in sprites:
        tab.extend(struct.pack("<H", len(pck)))
        body = bytearray()
        run = 0
        for v in idx:
            if v == 0:
                run += 1
                if run == 255:
                    body.extend((0xFF, 255))
                    run = 0
            else:
                if run:
                    body.extend((0xFF, run))
                    run = 0
                body.append(v)
        if run:
            body.extend((0xFF, run))
        header_pos = len(pck) + 8
        pck.extend(struct.pack("<IBB", header_pos, w, h) + b"\x00\x00" + body)
    return bytes(pck), bytes(tab)


def selftest(out_dir: Path):
    """Синтетический набор: 4 «юнита» 32x40 и фон 320x200."""
    out_dir.mkdir(parents=True, exist_ok=True)
    pal = [(0, 0, 0)] * 256
    for i in range(1, 256):
        pal[i] = ((i * 7) % 256, (i * 13) % 256, (i * 29) % 256)
    (out_dir / "PALETTES.DAT").write_bytes(bytes(v for c in pal for v in c))

    sprites = []
    for s in range(4):
        w, h = 32, 40
        idx = bytearray(w * h)
        for y in range(h):
            for x in range(w):
                cx, cy = x - w // 2, y - h // 2
                # силуэт: голова + тело, цвет зависит от спрайта
                inside = (cx * cx + (cy + 8) ** 2 < 36) or (abs(cx) < 9 and -6 < cy < 18)
                if inside:
                    idx[y * w + x] = 32 + s * 40 + (y % 8)
        sprites.append((w, h, bytes(idx)))

    pck, tab = encode_pck(sprites)
    (out_dir / "UNITS.PCK").write_bytes(pck)
    (out_dir / "UNITS.TAB").write_bytes(tab)

    # фон: горизонтальные полосы + «дорога» посередине
    bg = bytearray(BG_W * BG_H)
    for y in range(BG_H):
        for x in range(BG_W):
            if 90 < x < 230:
                bg[y * BG_W + x] = 60 + (y % 12)
            else:
                bg[y * BG_W + x] = 20 + ((x + y) % 9)
    (out_dir / "BACK01.BDY").write_bytes(bytes(bg))

    # проверка обратным разбором
    back = pck_sprites(out_dir / "UNITS.PCK", out_dir / "UNITS.TAB")
    assert len(back) == 4, f"спрайтов {len(back)}"
    assert back[0][0] == 32 and back[0][1] == 40
    assert back[0][2] == sprites[0][2], "индексы спрайта не совпали после roundtrip"
    assert len(rle_decode((out_dir / "BACK01.BDY").read_bytes(), BG_W * BG_H)) == BG_W * BG_H
    print(f"selftest OK: 4 спрайта 32x40 + фон {BG_W}x{BG_H} → {out_dir}")
    return out_dir


def main() -> int:
    ap = argparse.ArgumentParser(description="PCK/TAB/BDY ↔ PNG")
    ap.add_argument("--data", type=Path, help="папка с файлами X-COM (UFO)")
    ap.add_argument("--out", type=Path, default=Path("out/pck"))
    ap.add_argument("--selftest", action="store_true",
                    help="собрать синтетический набор в assets/xcom_orig_sample")
    args = ap.parse_args()

    if args.selftest or not args.data:
        selftest(Path("assets/xcom_orig_sample"))
        return 0

    data, out = args.data, args.out
    out.mkdir(parents=True, exist_ok=True)
    pal_path = data / "PALETTES.DAT"
    if not pal_path.exists():
        raise SystemExit(f"нет палитры: {pal_path}")
    pal = load_palette(pal_path)

    pairs = sorted(p.stem for p in data.glob("*.PCK"))
    done = 0
    for stem in pairs:
        pck, tab = data / f"{stem}.PCK", data / f"{stem}.TAB"
        if not tab.exists():
            continue
        sprites = pck_sprites(pck, tab)
        for i, (w, h, idx) in enumerate(sprites):
            if w == 0 or h == 0:
                continue
            write_png(out / f"{stem}_{i:03d}.png", w, h, to_rgba(w, h, idx, pal))
        print(f"{stem}: {len(sprites)} спрайтов")
        done += 1

    for bdy in sorted(data.glob("*.BDY")):
        idx = rle_decode(bdy.read_bytes(), BG_W * BG_H)
        write_png(out / f"{bdy.stem}.png", BG_W, BG_H, to_rgba(BG_W, BG_H, idx, pal))
        print(f"{bdy.name}: фон {BG_W}x{BG_H}")
        done += 1

    if not done:
        print("ничего не найдено (ожидались *.PCK/*.TAB/*.BDY)")
    print("готово:", out)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
