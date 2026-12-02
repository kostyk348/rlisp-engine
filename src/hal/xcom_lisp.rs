// src/hal/xcom_lisp.rs — нативы загрузки оригинальных ассетов X-COM (PCK/TAB/BDY).
//
// Файлы игры не встраиваются: движок читает формат из папки data/xcom1,
// палитра — аргументом или из PALETTES.DAT. Без файлов игра работает на
// CC0-графике из assets/battle.

use super::core::{str_val, Hal};
use super::types::Tex;
use crate::interp::{env_define, int_val, need_args, resolve_path, Gc, Value};
use std::cell::RefCell;
use std::path::PathBuf;
use std::rc::Rc;

pub fn register(env: Gc, hal: &Rc<RefCell<Hal>>, root: PathBuf) {
    fn def<F: Fn(&[Value]) -> Result<Value, String> + 'static>(env: Gc, name: &str, f: F) {
        env_define(env, name, Value::Native(Rc::new(f), name.to_string()));
    }
    use need_args as need;

    // Пути не встраиваются: файлы игры остаются у игрока (лицензия), движок
    // только читает формат. Палитра — аргументом или PALETTES.DAT рядом.
    let r = root.clone();
    def(env, "pck-sprite-count", move |args| {
        need(args, 1)?;
        let tab = std::fs::read(resolve_path(&str_val(&args[0]), &r))
            .map_err(|e| format!("pck-sprite-count: {}", e))?;
        Ok(Value::Int(
            crate::hal::xcom_assets::sprite_count(&tab) as i64
        ))
    });
    let r = root.clone();
    let h = hal.clone();
    def(env, "pck-frame", move |args| {
        need(args, 3)?;
        let pck = std::fs::read(resolve_path(&str_val(&args[0]), &r))
            .map_err(|e| format!("pck-frame PCK: {}", e))?;
        let tab = std::fs::read(resolve_path(&str_val(&args[1]), &r))
            .map_err(|e| format!("pck-frame TAB: {}", e))?;
        let sprite = int_val(&args[2])?.max(0) as usize;
        let pal = match args.get(3) {
            Some(v) => {
                let name = str_val(v);
                if name.is_empty() {
                    crate::hal::xcom_assets::default_palette()
                } else {
                    let raw = std::fs::read(resolve_path(&name, &r))
                        .map_err(|e| format!("pck-frame палитра: {}", e))?;
                    crate::hal::xcom_assets::load_palette(&raw)?
                }
            }
            None => crate::hal::xcom_assets::default_palette(),
        };
        let (idx, w, hh) = crate::hal::xcom_assets::decode_sprite(&pck, &tab, sprite)?;
        if w == 0 || hh == 0 {
            return Ok(Value::Int(0));
        }
        let px = crate::hal::xcom_assets::to_rgba(&idx, w, hh, &pal);
        let mut hal = h.borrow_mut();
        hal.tex.push(Tex::new(w, hh, px.clone()));
        let id = hal.tex.len() as i64;
        hal.tex_register(id, w, hh, &px);
        Ok(Value::Int(id))
    });
    let r = root.clone();
    let h = hal.clone();
    def(env, "pck-frames", move |args| {
        need(args, 4)?;
        let pck = std::fs::read(resolve_path(&str_val(&args[0]), &r))
            .map_err(|e| format!("pck-frames PCK: {}", e))?;
        let tab = std::fs::read(resolve_path(&str_val(&args[1]), &r))
            .map_err(|e| format!("pck-frames TAB: {}", e))?;
        let first = int_val(&args[2])?.max(0) as usize;
        let count = int_val(&args[3])?.max(0) as usize;
        let pal = match args.get(4) {
            Some(v) => {
                let name = str_val(v);
                if name.is_empty() {
                    crate::hal::xcom_assets::default_palette()
                } else {
                    let raw = std::fs::read(resolve_path(&name, &r))
                        .map_err(|e| format!("pck-frames палитра: {}", e))?;
                    crate::hal::xcom_assets::load_palette(&raw)?
                }
            }
            None => crate::hal::xcom_assets::default_palette(),
        };
        let total = crate::hal::xcom_assets::sprite_count(&tab);
        let mut out = Vec::new();
        for i in 0..count {
            let idx = first + i;
            if idx >= total {
                break;
            }
            let (px_idx, w, hh) = crate::hal::xcom_assets::decode_sprite(&pck, &tab, idx)?;
            if w == 0 || hh == 0 {
                out.push(Value::Int(0));
                continue;
            }
            let px = crate::hal::xcom_assets::to_rgba(&px_idx, w, hh, &pal);
            let mut hal = h.borrow_mut();
            hal.tex.push(Tex::new(w, hh, px.clone()));
            let id = hal.tex.len() as i64;
            hal.tex_register(id, w, hh, &px);
            out.push(Value::Int(id));
        }
        Ok(Value::List(out))
    });
    let r = root.clone();
    let h = hal.clone();
    def(env, "bdy-frame", move |args| {
        need(args, 1)?;
        let bdy = std::fs::read(resolve_path(&str_val(&args[0]), &r))
            .map_err(|e| format!("bdy-frame: {}", e))?;
        let pal = match args.get(1) {
            Some(v) => {
                let name = str_val(v);
                if name.is_empty() {
                    crate::hal::xcom_assets::default_palette()
                } else {
                    let raw = std::fs::read(resolve_path(&name, &r))
                        .map_err(|e| format!("bdy-frame палитра: {}", e))?;
                    crate::hal::xcom_assets::load_palette(&raw)?
                }
            }
            None => crate::hal::xcom_assets::default_palette(),
        };
        let (idx, w, hh) = crate::hal::xcom_assets::decode_bdy(&bdy)?;
        let px = crate::hal::xcom_assets::to_rgba(&idx, w, hh, &pal);
        let mut hal = h.borrow_mut();
        hal.tex.push(Tex::new(w, hh, px.clone()));
        let id = hal.tex.len() as i64;
        hal.tex_register(id, w, hh, &px);
        Ok(Value::Int(id))
    });
}
