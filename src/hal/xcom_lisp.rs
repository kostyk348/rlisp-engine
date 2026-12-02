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

fn read_asset(name: &str, root: &std::path::Path) -> Result<Vec<u8>, String> {
    // 1) файл, который пользователь закинул в приложение/браузер
    if let Some(b) = super::assets::get(name) {
        return Ok(b);
    }
    // 2) файловая система (нативный прогон)
    let p = resolve_path(name, root);
    std::fs::read(&p).map_err(|e| format!("{}: {}", name, e))
}

pub fn register(env: Gc, hal: &Rc<RefCell<Hal>>, root: PathBuf) {
    fn def<F: Fn(&[Value]) -> Result<Value, String> + 'static>(env: Gc, name: &str, f: F) {
        env_define(env, name, Value::Native(Rc::new(f), name.to_string()));
    }
    use need_args as need;

    // ——— виртуальные ассеты: файлы, закинутые пользователем ———
    def(env, "asset-put", move |args| {
        need(args, 2)?;
        let name = str_val(&args[0]);
        let bytes: Vec<u8> = match &args[1] {
            Value::F32Vec(r) => r.borrow().iter().map(|v| *v as u8).collect(),
            Value::Vector(r) => {
                let b = r.borrow();
                let mut out = Vec::with_capacity(b.len());
                for x in b.iter() {
                    out.push(int_val(x)? as u8);
                }
                out
            }
            Value::List(l) => {
                let mut out = Vec::with_capacity(l.len());
                for x in l {
                    out.push(int_val(x)? as u8);
                }
                out
            }
            _ => return Err("asset-put: байты — f32vec/вектор/список".into()),
        };
        let n = super::assets::put(&name, bytes);
        Ok(Value::Int(n as i64))
    });
    def(env, "asset-has?", move |args| {
        need(args, 1)?;
        Ok(Value::Bool(super::assets::has(&str_val(&args[0]))))
    });
    def(env, "asset-list", move |_args| {
        let names = super::assets::names();
        Ok(Value::List(names.into_iter().map(Value::Str).collect()))
    });
    def(env, "asset-clear", move |_args| {
        super::assets::clear();
        Ok(Value::Nil)
    });

    // Пути не встраиваются: файлы игры остаются у игрока (лицензия), движок
    // только читает формат. Палитра — аргументом или PALETTES.DAT рядом.
    let r = root.clone();
    def(env, "pck-sprite-count", move |args| {
        need(args, 1)?;
        let tab = read_asset(&str_val(&args[0]), &r)
            .map_err(|e| format!("pck-sprite-count: {}", e))?;
        Ok(Value::Int(
            crate::hal::xcom_assets::sprite_count(&tab) as i64
        ))
    });
    let r = root.clone();
    let h = hal.clone();
    def(env, "pck-frame", move |args| {
        need(args, 3)?;
        let pck = read_asset(&str_val(&args[0]), &r)
            .map_err(|e| format!("pck-frame PCK: {}", e))?;
        let tab = read_asset(&str_val(&args[1]), &r)
            .map_err(|e| format!("pck-frame TAB: {}", e))?;
        let sprite = int_val(&args[2])?.max(0) as usize;
        let pal = match args.get(3) {
            Some(v) => {
                let name = str_val(v);
                if name.is_empty() {
                    crate::hal::xcom_assets::default_palette()
                } else {
                    let raw = read_asset(&name, &r)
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
        let pck = read_asset(&str_val(&args[0]), &r)
            .map_err(|e| format!("pck-frames PCK: {}", e))?;
        let tab = read_asset(&str_val(&args[1]), &r)
            .map_err(|e| format!("pck-frames TAB: {}", e))?;
        let first = int_val(&args[2])?.max(0) as usize;
        let count = int_val(&args[3])?.max(0) as usize;
        let pal = match args.get(4) {
            Some(v) => {
                let name = str_val(v);
                if name.is_empty() {
                    crate::hal::xcom_assets::default_palette()
                } else {
                    let raw = read_asset(&name, &r)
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
        let bdy = read_asset(&str_val(&args[0]), &r)
            .map_err(|e| format!("bdy-frame: {}", e))?;
        let pal = match args.get(1) {
            Some(v) => {
                let name = str_val(v);
                if name.is_empty() {
                    crate::hal::xcom_assets::default_palette()
                } else {
                    let raw = read_asset(&name, &r)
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
