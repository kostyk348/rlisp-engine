//! Загрузка оригинальных ассетов X-COM: PCK + TAB + BDY.
//!
//! Форматы (как в UFO: Enemy Unknown / OpenXcom):
//! * **PCK** — спрайтовый лист в 8-битных индексах палитры с RLE.
//!   Заголовок каждого спрайта: `u32 pos`, `u8 w`, `u8 h` (8 байт),
//!   данные — пиксели, где `0xFF` означает «прозрачный прогон»:
//!   далее идёт один байт длины. Индекс 0 — прозрачность.
//! * **TAB** — по одному `u16` на спрайт: смещение начала спрайта в PCK.
//!   Число спрайтов = размер TAB / 2.
//! * **BDY** — фон 320×200, тот же RLE, без заголовков.
//!
//! Палитра — 768 байт RGB (`PALETTES.DAT` из оригинальной игры).
//! Модуль не требует библиотек и не паникует: любая ошибка — Err(строка).

/// Стандартный размер одного фона X-COM.
pub const BDY_W: usize = 320;
pub const BDY_H: usize = 200;

/// Палитра по умолчанию (VGA-подобная): используется, если файла палитры нет.
/// Первые 16 — классическая VGA-шкала, дальше градации по 6 уровням.
pub fn default_palette() -> Vec<[u8; 3]> {
    let vga16 = [
        [0, 0, 0],
        [0, 0, 168],
        [0, 168, 0],
        [0, 168, 168],
        [168, 0, 0],
        [168, 0, 168],
        [168, 84, 0],
        [168, 168, 168],
        [84, 84, 84],
        [84, 84, 252],
        [84, 252, 84],
        [84, 252, 252],
        [252, 84, 84],
        [252, 84, 252],
        [252, 252, 84],
        [252, 252, 252],
    ];
    let mut pal = Vec::with_capacity(256);
    pal.extend_from_slice(&vga16);
    for i in 0..240usize {
        let r = (i % 6) * 51;
        let g = ((i / 6) % 6) * 51;
        let b = ((i / 36) % 6) * 51;
        pal.push([r as u8, g as u8, b as u8]);
    }
    pal
}

/// Прочитать палитру из файла (768 байт RGB). Ошибка — если размер не тот.
pub fn load_palette(bytes: &[u8]) -> Result<Vec<[u8; 3]>, String> {
    if bytes.len() < 768 {
        return Err(format!("палитра: {} байт, нужно 768", bytes.len()));
    }
    let mut pal = Vec::with_capacity(256);
    for i in 0..256 {
        let o = i * 3;
        pal.push([bytes[o], bytes[o + 1], bytes[o + 2]]);
    }
    Ok(pal)
}

/// RLE-декодер строки PCK/BDY: возвращает индексы палитры (0 = прозрачный).
///
/// `limit` — сколько пикселей максимум нужно (обычно w*h спрайта).
fn decode_rle(data: &[u8], limit: usize) -> Result<Vec<u8>, String> {
    let mut out = Vec::with_capacity(limit);
    let mut i = 0usize;
    while i < data.len() && out.len() < limit {
        let b = data[i];
        i += 1;
        if b == 0xFF {
            if i >= data.len() {
                return Err("RLE: 0xFF без длины прогона".into());
            }
            let n = data[i] as usize;
            i += 1;
            for _ in 0..n {
                if out.len() >= limit {
                    break;
                }
                out.push(0);
            }
        } else {
            out.push(b);
        }
    }
    while out.len() < limit {
        out.push(0);
    }
    Ok(out)
}

/// Метаданные одного спрайта из PCK (позиция + размеры из заголовка).
#[derive(Clone, Copy, Debug)]
pub struct SpriteHead {
    pub pos: u32,
    pub w: u8,
    pub h: u8,
}

/// Прочитать заголовок спрайта по смещению из TAB.
pub fn sprite_head(pck: &[u8], tab: &[u8], sprite: usize) -> Result<SpriteHead, String> {
    let tab_len = tab.len() / 2;
    if sprite >= tab_len {
        return Err(format!("TAB: спрайт {} из {}", sprite, tab_len));
    }
    let pos = u16::from_le_bytes([tab[sprite * 2], tab[sprite * 2 + 1]]) as usize;
    if pos + 8 > pck.len() {
        return Err("PCK: заголовок спрайта за пределами файла".into());
    }
    let hdr_pos = u32::from_le_bytes([pck[pos], pck[pos + 1], pck[pos + 2], pck[pos + 3]]);
    let w = pck[pos + 4];
    let h = pck[pos + 5];
    Ok(SpriteHead { pos: hdr_pos, w, h })
}

/// Сколько спрайтов описано в TAB.
pub fn sprite_count(tab: &[u8]) -> usize {
    tab.len() / 2
}

/// Декодировать один спрайт: индексы палитры размером w*h (0 = прозрачный).
pub fn decode_sprite(
    pck: &[u8],
    tab: &[u8],
    sprite: usize,
) -> Result<(Vec<u8>, usize, usize), String> {
    let hd = sprite_head(pck, tab, sprite)?;
    let (w, h) = (hd.w as usize, hd.h as usize);
    if w == 0 || h == 0 {
        return Ok((Vec::new(), 0, 0));
    }
    let start = hd.pos as usize;
    if start >= pck.len() {
        return Err("PCK: данные спрайта за пределами файла".into());
    }
    // до начала следующего спрайта (или конца файла)
    let end = if sprite + 1 < sprite_count(tab) {
        let next = sprite_head(pck, tab, sprite + 1)?;
        (next.pos as usize).min(pck.len())
    } else {
        pck.len()
    };
    if end <= start {
        return Err("PCK: пустой диапазон данных спрайта".into());
    }
    let idx = decode_rle(&pck[start..end], w * h)?;
    Ok((idx, w, h))
}

/// Декодировать фон BDY (320×200).
pub fn decode_bdy(bdy: &[u8]) -> Result<(Vec<u8>, usize, usize), String> {
    let idx = decode_rle(bdy, BDY_W * BDY_H)?;
    Ok((idx, BDY_W, BDY_H))
}

/// Индексы палитры → RGBA (0 остаётся прозрачным, как в оригинале).
pub fn to_rgba(idx: &[u8], w: usize, h: usize, pal: &[[u8; 3]]) -> Vec<u8> {
    let mut out = Vec::with_capacity(w * h * 4);
    for &i in idx.iter().take(w * h) {
        if i == 0 {
            out.extend_from_slice(&[0, 0, 0, 0]);
        } else {
            let c = pal.get(i as usize).copied().unwrap_or([255, 0, 255]);
            out.extend_from_slice(&[c[0], c[1], c[2], 255]);
        }
    }
    while out.len() < w * h * 4 {
        out.extend_from_slice(&[0, 0, 0, 0]);
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Собрать минимальный PCK: два спрайта 4×2.
    fn sample_pck() -> (Vec<u8>, Vec<u8>) {
        // спрайт 0: 4 прозрачных + 4 цвета 5
        let mut pck = Vec::new();
        let mut tab = Vec::new();
        // заголовок 0: pos сразу после заголовка = 8
        pck.extend_from_slice(&8u32.to_le_bytes());
        pck.extend_from_slice(&[4, 2]);
        pck.extend_from_slice(&[0, 0]);
        pck.extend_from_slice(&[0xFF, 4, 5, 5, 5, 5]);
        tab.extend_from_slice(&0u16.to_le_bytes());
        // спрайт 1: 8 пикселей цвета 9
        let pos = pck.len() as u32;
        pck.extend_from_slice(&(pos + 8).to_le_bytes());
        pck.extend_from_slice(&[4, 2]);
        pck.extend_from_slice(&[0, 0]);
        pck.extend(std::iter::repeat_n(9u8, 8));
        tab.extend_from_slice(&(pos as u16).to_le_bytes());
        (pck, tab)
    }

    #[test]
    fn pck_two_sprites() {
        let (pck, tab) = sample_pck();
        assert_eq!(sprite_count(&tab), 2);
        let (idx, w, h) = decode_sprite(&pck, &tab, 0).unwrap();
        assert_eq!((w, h), (4, 2));
        assert_eq!(idx.len(), 8);
        assert_eq!(&idx[..4], &[0, 0, 0, 0]);
        assert_eq!(&idx[4..], &[5, 5, 5, 5]);

        let (idx1, _, _) = decode_sprite(&pck, &tab, 1).unwrap();
        assert!(idx1.iter().all(|&v| v == 9));
    }

    #[test]
    fn pck_out_of_range() {
        let (pck, tab) = sample_pck();
        assert!(decode_sprite(&pck, &tab, 5).is_err());
    }

    #[test]
    fn bdy_dimensions() {
        // прогон из 64000 прозрачных — 1 байт значения + длина
        let mut bdy = vec![0xFF];
        bdy.push(255);
        bdy.extend(std::iter::repeat_n(0xFF, 252));
        bdy.extend(std::iter::repeat_n(255u8, 0));
        // просто убеждаемся, что декодер не падает и даёт нужный размер
        let (idx, w, h) = decode_bdy(&bdy).unwrap();
        assert_eq!((w, h), (BDY_W, BDY_H));
        assert_eq!(idx.len(), BDY_W * BDY_H);
    }

    #[test]
    fn palette_roundtrip() {
        let mut raw = vec![0u8; 768];
        raw[3] = 10;
        raw[4] = 20;
        raw[5] = 30;
        let pal = load_palette(&raw).unwrap();
        assert_eq!(pal[1], [10, 20, 30]);
        assert!(load_palette(&[0u8; 10]).is_err());
    }

    #[test]
    fn rgba_transparent_zero() {
        let pal = default_palette();
        let rgba = to_rgba(&[0, 1], 2, 1, &pal);
        assert_eq!(&rgba[0..4], &[0, 0, 0, 0]);
        assert_eq!(&rgba[4..8], &[0, 0, 168, 255]);
    }
}
