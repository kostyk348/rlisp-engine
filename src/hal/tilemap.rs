// src/hal/tilemap.rs — быстрый рендер тактической карты и 3D-глобуса.
//
// Зачем натив: карта боя 50×50 в изометрии — это ~2500 ромбов; если рисовать
// их из Lisp по одному, кадр уходит в десятки миллисекунд (замер: 7000
// gpu-fill-rect ≈ 245 мс). Здесь весь цикл на Rust: отсечение по камере,
// растеризация ромбов, фон и 3D-глобус — по одному вызову на кадр.
//
// Детерминизм: рисуем только по данным (тайлы, камера, палитра), никакого
// времени и случайности — хеш кадра остаётся воспроизводимым.

/// Описание палитры тайлов: RGB 0..1 для каждого кода.
#[derive(Clone, Copy)]
pub struct TileStyle {
    pub top: [f32; 3],
    pub side: [f32; 3],
}

impl TileStyle {
    pub fn new(r: f32, g: f32, b: f32) -> Self {
        Self {
            top: [r, g, b],
            side: [r * 0.62, g * 0.62, b * 0.62],
        }
    }
}

/// Ромб изометрической плитки: ширина `w`, высота `w/2`.
/// Возвращает список горизонтальных полос (x0, x1, y) для заливки.
fn diamond_rows(cx: i32, cy: i32, w: i32, h: i32) -> Vec<(i32, i32, i32)> {
    let mut rows = Vec::with_capacity(h.max(1) as usize);
    let half = h / 2;
    for i in 0..h {
        // ширина строки растёт к середине и убывает к низу
        let d = if i <= half { i } else { h - 1 - i };
        let rw = (w / 2) * (d + 1) / (half + 1);
        rows.push((cx - rw, cx + rw, cy + i - half));
    }
    rows
}

/// Нарисовать карту в изометрии с камерой.
///
/// * `tiles` — коды тайлов (0 пол, 1 стена, 2 укрытие, 3 вода), w*h;
/// * `style` — палитра для кодов 0..=3;
/// * `cam` — смещение камеры в пикселях (уже с учётом центра);
/// * `fb` — фреймбуфер RGBA, `fb_w`×`fb_h`.
#[allow(clippy::too_many_arguments)] // фреймбуфер и камера — плоские параметры рендера
pub fn draw_iso_map(
    tiles: &[u8],
    w: i32,
    h: i32,
    style: &[TileStyle],
    cam_x: i32,
    cam_y: i32,
    fb: &mut [u8],
    fb_w: i32,
    fb_h: i32,
) -> usize {
    let tw = 24; // ширина ромба
    let th = 12; // высота ромба
    let mut drawn = 0usize;
    // порядок отрисовки: сверху-вниз по экранной Y (y_sort), чтобы ближние
    // ряды перекрывали дальние
    for ty in 0..h {
        for tx in 0..w {
            let idx = (ty * w + tx) as usize;
            let code = *tiles.get(idx).unwrap_or(&0) as usize;
            let code = code.min(style.len().saturating_sub(1));
            // изометрия: экран = ((tx - ty) * tw/2, (tx + ty) * th/2)
            let sx = (tx - ty) * (tw / 2) + cam_x;
            let sy = (tx + ty) * (th / 2) + cam_y;
            if sx + tw < 0 || sy + th < 0 || sx > fb_w || sy > fb_h {
                continue;
            }
            let st = &style[code];
            // шахматная подсветка: соседние ромбы чуть отличаются, иначе
            // одноцветный пол сливается в плоское пятно
            let k = if ((tx + ty) & 1) == 0 { 1.0 } else { 0.90 };
            let top = [st.top[0] * k, st.top[1] * k, st.top[2] * k];
            for (x0, x1, y) in diamond_rows(sx, sy, tw, th) {
                hline(fb, fb_w, fb_h, x0, x1, y, top, 1.0);
            }
            // боковая грань для стен: два пикселя вниз под ромбом
            if code == 1 || code == 2 || code == 4 {
                for (x0, x1, y) in diamond_rows(sx, sy + 4, tw, th) {
                    hline(fb, fb_w, fb_h, x0, x1, y + th / 2, st.side, 1.0);
                }
            }
            drawn += 1;
        }
    }
    drawn
}

#[inline]
#[allow(clippy::too_many_arguments)] // строка растеризуется в общий фреймбуфер
fn hline(fb: &mut [u8], fb_w: i32, fb_h: i32, x0: i32, x1: i32, y: i32, col: [f32; 3], a: f32) {
    if y < 0 || y >= fb_h {
        return;
    }
    let xs = x0.max(0);
    let xe = x1.min(fb_w - 1);
    if xe < xs {
        return;
    }
    let r = (col[0].clamp(0.0, 1.0) * 255.0) as u8;
    let g = (col[1].clamp(0.0, 1.0) * 255.0) as u8;
    let b = (col[2].clamp(0.0, 1.0) * 255.0) as u8;
    let ia = (a.clamp(0.0, 1.0) * 255.0) as u16;
    for x in xs..=xe {
        let o = ((y * fb_w + x) * 4) as usize;
        if o + 3 >= fb.len() {
            break;
        }
        if ia >= 255 {
            fb[o] = r;
            fb[o + 1] = g;
            fb[o + 2] = b;
            fb[o + 3] = 255;
        } else {
            let inv = 255 - ia;
            fb[o] = ((fb[o] as u16 * inv + r as u16 * ia) / 255) as u8;
            fb[o + 1] = ((fb[o + 1] as u16 * inv + g as u16 * ia) / 255) as u8;
            fb[o + 2] = ((fb[o + 2] as u16 * inv + b as u16 * ia) / 255) as u8;
        }
    }
}

/// 3D-глобус: ортографическая проекция текстуры-развёртки (equirectangular).
///
/// Для каждого пикселя экрана считается точка на сфере (обратная проекция),
/// из неё — широта/долгота с учётом поворота и наклона, затем выборка из
/// текстуры. Освещение — простой ламберт от направления света.
/// Пиксели вне диска остаются прозрачными.
#[allow(clippy::too_many_arguments)] // текстура, камера и фреймбуфер — плоские параметры рендера
pub fn draw_globe(
    tex: &[u8],
    tex_w: i32,
    tex_h: i32,
    cx: i32,
    cy: i32,
    radius: i32,
    yaw: f32,
    pitch: f32,
    fb: &mut [u8],
    fb_w: i32,
    fb_h: i32,
) -> usize {
    if radius <= 0 || tex_w <= 0 || tex_h <= 0 {
        return 0;
    }
    let (sin_y, cos_y) = (yaw.sin(), yaw.cos());
    let (sin_p, cos_p) = (pitch.sin(), pitch.cos());
    let r2 = (radius * radius) as f32;
    let mut pixels = 0usize;
    let y0 = (cy - radius).max(0);
    let y1 = (cy + radius).min(fb_h - 1);
    let x0 = (cx - radius).max(0);
    let x1 = (cx + radius).min(fb_w - 1);
    // свет: сверху-слева-спереди
    let light = [-0.45f32, -0.35, 0.82];
    for py in y0..=y1 {
        let dy = (py - cy) as f32;
        for px in x0..=x1 {
            let dx = (px - cx) as f32;
            let d2 = dx * dx + dy * dy;
            if d2 > r2 {
                continue;
            }
            let dz = (r2 - d2).sqrt();
            // нормаль
            let n = [dx / radius as f32, dy / radius as f32, dz / radius as f32];
            // поворот по pitch (вокруг X), затем yaw (вокруг Y)
            let x1r = n[0];
            let y1r = n[1] * cos_p - n[2] * sin_p;
            let z1r = n[1] * sin_p + n[2] * cos_p;
            let x2r = x1r * cos_y + z1r * sin_y;
            let z2r = -x1r * sin_y + z1r * cos_y;
            let y2r = y1r;
            // сфера → текстурные координаты
            let lat = y2r.clamp(-1.0, 1.0).asin();
            let lon = x2r.atan2(z2r);
            let u = ((lon / std::f32::consts::PI + 1.0) * 0.5 * (tex_w - 1) as f32) as i32;
            let v = ((-lat / std::f32::consts::FRAC_PI_2 + 1.0) * 0.5 * (tex_h - 1) as f32) as i32;
            let u = u.clamp(0, tex_w - 1);
            let v = v.clamp(0, tex_h - 1);
            let ti = ((v * tex_w + u) * 4) as usize;
            if ti + 3 >= tex.len() {
                continue;
            }
            let shade = (n[0] * light[0] + n[1] * light[1] + n[2] * light[2]).max(0.18);
            let r = (tex[ti] as f32 * shade) as u8;
            let g = (tex[ti + 1] as f32 * shade) as u8;
            let b = (tex[ti + 2] as f32 * shade * 1.06).min(255.0) as u8;
            let o = ((py * fb_w + px) * 4) as usize;
            if o + 3 >= fb.len() {
                continue;
            }
            fb[o] = r;
            fb[o + 1] = g;
            fb[o + 2] = b;
            fb[o + 3] = 255;
            pixels += 1;
        }
    }
    pixels
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn iso_draws_diamonds() {
        let tiles = vec![0u8, 1, 2, 3];
        let style = [
            TileStyle::new(0.1, 0.2, 0.1),
            TileStyle::new(0.4, 0.4, 0.4),
            TileStyle::new(0.3, 0.3, 0.2),
            TileStyle::new(0.1, 0.2, 0.5),
        ];
        let mut fb = vec![0u8; 64 * 48 * 4];
        let n = draw_iso_map(&tiles, 2, 2, &style, 16, 8, &mut fb, 64, 48);
        assert_eq!(n, 4);
        assert!(fb.iter().any(|&v| v != 0), "кадр пуст");
    }

    #[test]
    fn iso_camera_culls() {
        let tiles = vec![0u8; 50 * 50];
        let style = [TileStyle::new(0.1, 0.1, 0.1); 4];
        let mut fb = vec![0u8; 32 * 24 * 4];
        // камера далеко в сторону — рисовать нечего
        let n = draw_iso_map(&tiles, 50, 50, &style, 100000, 100000, &mut fb, 32, 24);
        assert_eq!(n, 0);
    }

    #[test]
    fn globe_fills_disk_only() {
        let tex = vec![200u8; 32 * 16 * 4];
        let mut fb = vec![0u8; 64 * 64 * 4];
        let n = draw_globe(&tex, 32, 16, 32, 32, 20, 0.5, 0.3, &mut fb, 64, 64);
        assert!(n > 800, "глобус слишком мал: {n}");
        // угол кадра не тронут
        assert_eq!(&fb[0..4], &[0, 0, 0, 0]);
    }

    #[test]
    fn globe_zero_radius_safe() {
        let tex = vec![0u8; 4];
        let mut fb = vec![0u8; 16];
        assert_eq!(draw_globe(&tex, 1, 1, 8, 8, 0, 0.0, 0.0, &mut fb, 2, 2), 0);
    }
}
