// src/hal/tile_lisp.rs — нативы рендера карты боя и 3D-глобуса.
//
// tilemap-draw: (tilemap-draw tiles w h cam-x cam-y palette)
//   tiles   — f32vec/вектор из w*h кодов (0 пол, 1 стена, 2 укрытие, 3 вода)
//   palette — 12 чисел: по 3 (r g b 0..1) на код
//   Возвращает число нарисованных плиток (проверяется в тестах/пробах).
//
// globe-draw: (globe-draw tex-id cx cy radius yaw pitch)
//   tex-id — хэндл текстуры-развёртки (equirectangular), например карты мира
//   Возвращает число пикселей диска.

use super::core::Hal;
use super::tilemap::{draw_globe, draw_iso_map, TileStyle};
use crate::interp::{env_define, int_val, need_args, num_val, Value};
use std::cell::RefCell;
use std::rc::Rc;

fn f32_list(v: &Value) -> Result<Vec<f32>, String> {
    match v {
        Value::F32Vec(r) => Ok(r.borrow().iter().copied().collect()),
        Value::Vector(r) => {
            let b = r.borrow();
            let mut out = Vec::with_capacity(b.len());
            for x in b.iter() {
                out.push(num_val(x)? as f32);
            }
            Ok(out)
        }
        Value::List(l) => {
            let mut out = Vec::with_capacity(l.len());
            for x in l {
                out.push(num_val(x)? as f32);
            }
            Ok(out)
        }
        // cons-цепочка (cons в этом движке отличается от Value::List)
        Value::Cons(_) => {
            let mut out = Vec::new();
            let mut cur = v.clone();
            let mut guard = 0;
            while guard < 100_000 {
                match cur {
                    Value::Cons(g) => {
                        let (car_v, cdr_v) = crate::gc::pair_get(g);
                        out.push(num_val(&car_v)? as f32);
                        cur = cdr_v;
                    }
                    _ => break,
                }
                guard += 1;
            }
            Ok(out)
        }
        _ => Err("ожидался вектор чисел (f32vec/vector/list)".into()),
    }
}

pub fn register(env: crate::interp::Gc, hal: &Rc<RefCell<Hal>>) {
    fn def<F: Fn(&[Value]) -> Result<Value, String> + 'static>(
        env: crate::interp::Gc,
        name: &str,
        f: F,
    ) {
        env_define(env, name, Value::Native(Rc::new(f), name.to_string()));
    }
    use need_args as need;

    let h = hal.clone();
    def(env, "tilemap-draw", move |args| {
        need(args, 6)?;
        let tiles = f32_list(&args[0])?;
        let w = int_val(&args[1])?.max(1);
        let hh = int_val(&args[2])?.max(1);
        let cam_x = int_val(&args[3])? as i32;
        let cam_y = int_val(&args[4])? as i32;
        let pal = f32_list(&args[5])?;
        if pal.len() < 12 || pal.len() % 3 != 0 {
            return Err(format!(
                "tilemap-draw: палитра {} значений, нужно кратно 3 (минимум 12)",
                pal.len()
            ));
        }
        let mut style = Vec::with_capacity(pal.len() / 3);
        for c in pal.chunks(3) {
            style.push(TileStyle::new(c[0], c[1], c[2]));
        }
        let mut codes = Vec::with_capacity((w * hh) as usize);
        for i in 0..(w * hh) as usize {
            codes.push(*tiles.get(i).unwrap_or(&0.0) as u8);
        }
        let mut hal = h.borrow_mut();
        let fw = hal.w as i32;
        let fh = hal.h as i32;
        let n = draw_iso_map(
            &codes,
            w as i32,
            hh as i32,
            &style,
            cam_x,
            cam_y,
            &mut hal.fb,
            fw,
            fh,
        );
        Ok(Value::Int(n as i64))
    });

    let h = hal.clone();
    def(env, "globe-draw", move |args| {
        need(args, 6)?;
        let id = int_val(&args[0])?;
        let cx = int_val(&args[1])? as i32;
        let cy = int_val(&args[2])? as i32;
        let radius = int_val(&args[3])? as i32;
        let yaw = num_val(&args[4])? as f32;
        let pitch = num_val(&args[5])? as f32;
        let mut hal = h.borrow_mut();
        let (tw, th, px) = {
            let idx = (id - 1).max(0) as usize;
            match hal.tex.get(idx) {
                Some(t) if t.w > 0 && t.h > 0 => (t.w as i32, t.h as i32, t.px.clone()),
                _ => return Err(format!("globe-draw: нет текстуры {}", id)),
            }
        };
        let fw = hal.w as i32;
        let fh = hal.h as i32;
        let n = draw_globe(&px, tw, th, cx, cy, radius, yaw, pitch, &mut hal.fb, fw, fh);
        Ok(Value::Int(n as i64))
    });
}
