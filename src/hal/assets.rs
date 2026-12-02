// src/hal/assets.rs — виртуальные ассеты: файлы, которые пользователь
// закинул в браузер (или в приложение) без файловой системы.
//
// Зачем: WASM не имеет доступа к диску. Оригинальные ассеты X-COM
// (UNITS.PCK/TAB, PALETTES.DAT, BACK01.BDY) пользователь перетаскивает в окно
// или выбирает через <input type=file>, JS передаёт байты в rl_asset,
// а нативы pck-frame/bdy-frame/texture-load ищут файл здесь раньше, чем на диске.
//
// Ключ — имя файла в нижнем регистре (basename), чтобы путь в Lisp
// ("data/xcom1/UNITS.PCK") совпадал с загруженным ("UNITS.PCK").

use std::cell::RefCell;
use std::collections::HashMap;

thread_local! {
    static VIRTUAL: RefCell<HashMap<String, Vec<u8>>> = RefCell::new(HashMap::new());
}

/// basename в нижнем регистре: и путь, и имя из диалога приводятся к одному виду
pub fn key_of(name: &str) -> String {
    let base = name
        .rsplit(['/', '\\'])
        .next()
        .unwrap_or(name)
        .trim()
        .to_string();
    base.to_lowercase()
}

pub fn put(name: &str, bytes: Vec<u8>) -> usize {
    let k = key_of(name);
    let n = bytes.len();
    VIRTUAL.with(|m| m.borrow_mut().insert(k, bytes));
    n
}

pub fn get(name: &str) -> Option<Vec<u8>> {
    let k = key_of(name);
    VIRTUAL.with(|m| m.borrow().get(&k).cloned())
}

pub fn has(name: &str) -> bool {
    let k = key_of(name);
    VIRTUAL.with(|m| m.borrow().contains_key(&k))
}

/// Имена загруженных файлов (для интерфейса: «графика X-COM загружена»)
pub fn names() -> Vec<String> {
    VIRTUAL.with(|m| m.borrow().keys().cloned().collect())
}

pub fn clear() {
    VIRTUAL.with(|m| m.borrow_mut().clear());
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn key_is_basename_lowercase() {
        assert_eq!(key_of("data/xcom1/UNITS.PCK"), "units.pck");
        assert_eq!(key_of("C:\\games\\PALETTES.DAT"), "palettes.dat");
        assert_eq!(key_of("UNITS.TAB"), "units.tab");
    }

    #[test]
    fn put_get_roundtrip() {
        clear();
        put("data/xcom1/UNITS.PCK", vec![1, 2, 3]);
        assert!(has("UNITS.PCK"));
        assert_eq!(get("units.pck").unwrap(), vec![1, 2, 3]);
        assert!(names().contains(&"units.pck".to_string()));
        clear();
        assert!(!has("units.pck"));
    }
}
