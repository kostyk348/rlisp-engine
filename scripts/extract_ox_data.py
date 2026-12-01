#!/usr/bin/env python3
"""extract_ox_data.py — вытаскивает боевые данные из .rul OpenXcom в Lisp-литералы.

Источник правды: bin/standard/xcom1/{countries,regions,alienMissions,ufos}.rul
Ничего не выдумываем: значения берутся как есть (fundingBase/fundingCap,
regionWeight/missionWeights, points/waves/timer, damageMax/speedMax/score).

Выход: assets/lisp/world/ox_data.lisp
Запуск: python scripts/extract_ox_data.py <путь-к-OpenXcom> assets/lisp/world/ox_data.lisp
"""
import re
import sys
from pathlib import Path


def parse_yaml_subset(text: str):
    """Мини-парсер YAML-подмножества .rul: block map/list, inline [a, b, c], скаляры."""
    lines = []
    for raw in text.splitlines():
        line = raw.split("#")[0].rstrip()
        if not line.strip():
            continue
        indent = len(line) - len(line.lstrip(" "))
        lines.append((indent, line.strip()))

    def scalar(s):
        s = s.strip()
        if s.startswith("[") and s.endswith("]"):
            inner = s[1:-1].strip()
            if not inner:
                return []
            return [scalar(x) for x in split_inline(inner)]
        if re.fullmatch(r"-?\d+", s):
            return int(s)
        if re.fullmatch(r"-?\d+\.\d+", s):
            return float(s)
        if s in ("true", "false"):
            return s == "true"
        return s.strip("\"'")

    def split_inline(s):
        out, depth, cur = [], 0, ""
        for ch in s:
            if ch == "[":
                depth += 1
            elif ch == "]":
                depth -= 1
            if ch == "," and depth == 0:
                out.append(cur)
                cur = ""
            else:
                cur += ch
        if cur.strip():
            out.append(cur)
        return out

    pos = 0

    def parse_block(indent):
        nonlocal pos
        if pos >= len(lines):
            return None
        cur_indent, first = lines[pos]
        if first.startswith("- "):
            return parse_list(indent)
        return parse_map(indent)

    def parse_map(indent):
        nonlocal pos
        result = {}
        while pos < len(lines):
            ind, content = lines[pos]
            if ind < indent:
                break
            if ind > indent:
                # продолжение предыдущего (вложенный блок уже съеден)
                pos += 1
                continue
            if content.startswith("- "):
                break
            m = re.match(r"^([^:]+):\s*(.*)$", content)
            if not m:
                pos += 1
                continue
            key, rest = m.group(1).strip(), m.group(2).strip()
            pos += 1
            if rest:
                result[key] = scalar(rest)
            else:
                nxt = lines[pos] if pos < len(lines) else (0, "")
                if nxt[1].startswith("- "):
                    result[key] = parse_list(nxt[0])
                elif nxt[0] > indent:
                    result[key] = parse_map(nxt[0])
                else:
                    result[key] = None
        return result

    def parse_list(indent):
        nonlocal pos
        items = []
        while pos < len(lines):
            ind, content = lines[pos]
            if ind < indent or not content.startswith("- "):
                break
            rest = content[2:].strip()
            pos += 1
            if rest and re.match(r"^[^:\[\]]+:\s", rest + " "):
                # элемент-мап с ключом в той же строке
                m = re.match(r"^([^:]+):\s*(.*)$", rest)
                item = {}
                key, val = m.group(1).strip(), m.group(2).strip()
                item[key] = scalar(val) if val else None
                deeper = parse_map(ind + 2) if pos < len(lines) and lines[pos][0] > ind else {}
                item.update(deeper or {})
                items.append(item)
            elif rest:
                items.append(scalar(rest))
            else:
                nxt = lines[pos] if pos < len(lines) else (0, "")
                items.append(parse_map(nxt[0]))
        return items

    return parse_block(0)


def load(root: Path, name: str):
    txt = (root / "bin/standard/xcom1" / name).read_text(encoding="utf-8", errors="replace")
    return parse_yaml_subset(txt)


def s(x):
    return str(x)


NAMES = {
    "STR_USA": "США", "STR_RUSSIA": "Россия", "STR_UK": "Великобритания",
    "STR_FRANCE": "Франция", "STR_GERMANY": "Германия", "STR_ITALY": "Италия",
    "STR_SPAIN": "Испания", "STR_CHINA": "Китай", "STR_JAPAN": "Япония",
    "STR_INDIA": "Индия", "STR_BRAZIL": "Бразилия", "STR_AUSTRALIA": "Австралия",
    "STR_NIGERIA": "Нигерия", "STR_SOUTH_AFRICA": "ЮАР", "STR_EGYPT": "Египет",
    "STR_CANADA": "Канада",
}



def load_yaml_items(path):
    """Плоский разбор .rul: {type: {поле: значение}} — достаточно для items.rul."""
    text = path.read_text(encoding="utf-8", errors="ignore")
    items = {}
    for block in re.split(r"\n  - type: ", text)[1:]:
        lines = block.split("\n")
        tid = lines[0].strip()
        d, i = {}, 0
        while i < len(lines):
            ln = lines[i]
            m = re.match(r"\s+(\w+):\s*(\S+)\s*$", ln)
            if m:
                k, v = m.group(1), m.group(2)
                try:
                    d[k] = int(float(v))
                except ValueError:
                    d[k] = v.strip('"')
            if re.match(r"\s+compatibleAmmo:", ln):
                for nxt in lines[i + 1:]:
                    t = nxt.strip()
                    if t.startswith("- "):
                        d["ammo"] = t[2:].strip()
                        break
                    if t and not t.startswith("-"):
                        break
            i += 1
        items[tid] = d
    return items

def main():
    root = Path(sys.argv[1])
    out = Path(sys.argv[2])

    countries = load(root, "countries.rul")["countries"]
    regions = load(root, "regions.rul")["regions"]
    missions = load(root, "alienMissions.rul")["alienMissions"]
    ufos = load(root, "ufos.rul")["ufos"]

    # страна → регион: по метке на глобусе (labelLon/labelLat), сопоставление с
    # areas регионов — единственная связка, которой у OpenXcom нет явно.
    def in_area(lon, lat, box):
        lon0, lon1, lat0, lat1 = box[0], box[1], box[2], box[3]
        if lon0 <= lon1:
            lon_ok = lon0 <= lon <= lon1
        else:
            lon_ok = lon >= lon0 or lon <= lon1
        return lon_ok and lat0 <= lat <= lat1

    region_of = {}
    for r in regions:
        rtype = s(r["type"])
        boxes = r.get("areas") or []
        for c in countries:
            if s(c["type"]) in region_of:
                continue
            lon, lat = c.get("labelLon"), c.get("labelLat")
            if lon is None or lat is None:
                continue
            for b in boxes:
                if len(b) >= 4 and in_area(float(lon), float(lat), b):
                    region_of[s(c["type"])] = rtype.replace("STR_", "").lower()
                    break

    lines = []
    lines.append(";; ox_data.lisp — СГЕНЕРИРОВАНО scripts/extract_ox_data.py из OpenXcom")
    lines.append(";; Источник: bin/standard/xcom1/*.rul (SupSuper/OpenXcom, GPL-3.0).")
    lines.append(";; Значения не выдуманы: fundingBase/fundingCap, regionWeight/missionWeights,")
    lines.append(";; points/waves, damageMax/speedMax/score взяты из файлов как есть.")
    lines.append("")

    # страны: (id name fundingBase fundingCap region lon lat)
    lines.append("(define *ox-countries*")
    lines.append("  (list")
    for c in countries:
        t = s(c["type"]).replace("STR_", "").lower()
        areas = c.get("areas") or []
        areas_lisp = " ".join(
            "(list %s %s %s %s)" % (a[0], a[1], a[2], a[3])
            for a in areas if len(a) >= 4
        )
        lines.append(
            '   (list "%s" "%s" %d %d "%s" %s %s (list %s))'
            % (
                t,
                NAMES.get(s(c["type"]), t.replace("_", " ").title()),
                int(c.get("fundingBase", 0)),
                int(c.get("fundingCap", 0)),
                region_of.get(s(c["type"]), "north_america"),
                c.get("labelLon", 0),
                c.get("labelLat", 0),
                areas_lisp,
            )
        )
    lines.append("   ))")
    lines.append("")

    # регионы: (id cost weight ((mission . weight) ...))
    lines.append("(define *ox-regions*")
    lines.append("  (list")
    for r in regions:
        rtype = s(r["type"]).replace("STR_", "").lower()
        mw = r.get("missionWeights") or {}
        mws = " ".join(
            '(list "%s" %d)' % (s(k).replace("STR_", "").lower(), int(v))
            for k, v in mw.items()
            if isinstance(v, int)
        )
        areas_r = r.get("areas") or []
        areas_r_lisp = " ".join(
            "(list %s %s %s %s)" % (a[0], a[1], a[2], a[3])
            for a in areas_r if len(a) >= 4
        )
        lines.append(
            '   (list "%s" %d %d (list %s) (list %s))'
            % (rtype, int(r.get("cost", 0) or 0), int(r.get("regionWeight", 0) or 0), mws,
               areas_r_lisp)
        )
    lines.append("   ))")
    lines.append("")

    # миссии: (id points ((ufo count timer) ...) raceWeights-упрощённо)
    lines.append("(define *ox-missions*")
    lines.append("  (list")
    for m in missions:
        mtype = s(m["type"]).replace("STR_", "").lower()
        waves = []
        for w in m.get("waves") or []:
            if isinstance(w, dict) and w.get("ufo"):
                waves.append(
                    '(list "%s" %d %d)'
                    % (
                        s(w["ufo"]).replace("STR_", "").lower(),
                        int(w.get("count", 1) or 1),
                        int(w.get("timer", 0) or 0),
                    )
                )
        # раса с максимальным весом на позднем месяце (9) — «кто прилетает»
        race = "sectoid"
        rw = m.get("raceWeights") or {}
        if isinstance(rw, dict) and rw:
            last = rw[max(rw.keys(), key=lambda k: int(k))]
            if isinstance(last, dict) and last:
                race = s(max(last.items(), key=lambda kv: kv[1])[0]).replace("STR_", "").lower()
        lines.append(
            '   (list "%s" %d "%s" (list %s))'
            % (mtype, int(m.get("points", 0) or 0), race, " ".join(waves))
        )
    lines.append("   ))")
    lines.append("")

    # НЛО: (id damageMax speedMax power range score breakOff reload)
    lines.append("(define *ox-ufos*")
    lines.append("  (list")
    for u in ufos:
        utype = s(u["type"]).replace("STR_", "").lower()
        lines.append(
            '   (list "%s" %d %d %d %d %d %d %d)'
            % (
                utype,
                int(u.get("damageMax", 0) or 0),
                int(u.get("speedMax", 0) or 0),
                int(u.get("power", 0) or 0),
                int(u.get("range", 0) or 0),
                int(u.get("score", 0) or 0),
                int(u.get("breakOffTime", 0) or 0),
                int(u.get("reload", 0) or 0),
            )
        )
    lines.append("   ))")

    # исследования: name cost points dependencies needItem
    research = load(root, "research.rul").get("research") or []
    lines.append("")
    lines.append("(define *ox-research*")
    lines.append("  (list")
    for r in research:
        name = s(r.get("name", "")).replace("STR_", "")
        deps = r.get("dependencies") or []
        deps_lisp = " ".join('"%s"' % s(d).replace("STR_", "") for d in deps)
        lines.append(
            '   (list "%s" %d %d (list %s) %s)'
            % (name, int(r.get("cost", 0) or 0), int(r.get("points", 0) or 0),
               deps_lisp, "#t" if r.get("needItem") else "#f")
        )
    lines.append("   ))")

    # базы: постройки (стоимость, время, содержание, эффекты)
    facs = load(root, "facilities.rul").get("facilities") or []
    lines.append("")
    lines.append(";; (id название цена время_дней содержание размер labs workshops персонал радар защита склад)")
    lines.append("(define *ox-facilities*")
    lines.append("  (list")
    for f in facs:
        fid = s(f.get("type", "")).replace("STR_", "")
        size = 2 if f.get("spriteShape") == 2 or f.get("lift") else 1
        lines.append(
            '   (list "%s" %d %d %d %d %d %d %d %d %d %d)'
            % (
                fid,
                int(f.get("buildCost", 0) or 0),
                int(f.get("buildTime", 0) or 0),
                int(f.get("monthlyCost", 0) or 0),
                size,
                int(f.get("labs", 0) or 0),
                int(f.get("workshops", 0) or 0),
                int(f.get("personnel", 0) or 0),
                int(f.get("radarRange", 0) or 0),
                int(f.get("defense", 0) or 0),
                int(f.get("storage", 0) or 0),
            )
        )
    lines.append("   ))")

    # язык: KEY: "текст" (en-US.yml) — нужны названия и статьи UFOpaedia
    texts = {}
    lang_path = root / "bin/standard/xcom1/Language/en-US.yml"
    if lang_path.exists():
        for line in lang_path.read_text(encoding="utf-8", errors="replace").splitlines():
            m = re.match(r'^\s*([A-Z0-9_]+):\s*"(.*)"\s*$', line)
            if m:
                texts[m.group(1)] = m.group(2)

    # производство: (id цена время_дней место требования предметы)
    manuf = load(root, "manufacture.rul").get("manufacture") or []
    lines.append("")
    lines.append(";; (id цена дни место (требуемые темы) (нужные предметы))")
    lines.append("(define *ox-manufacture*")
    lines.append("  (list")
    for m in manuf:
        mid = s(m.get("name", "")).replace("STR_", "")
        req = m.get("requires") or []
        req_lisp = " ".join('"%s"' % s(x).replace("STR_", "") for x in req)
        items = m.get("requiredItems") or {}
        items_lisp = " ".join('(list "%s" %d)' % (s(k).replace("STR_", ""), int(v))
                              for k, v in items.items())
        lines.append(
            '   (list "%s" %d %d %d (list %s) (list %s))'
            % (mid, int(m.get("cost", 0) or 0),
               max(1, int((m.get("time", 24) or 24) / 24)),
               int(m.get("space", 0) or 0), req_lisp, items_lisp)
        )
    lines.append("   ))")

    # UFOpaedia: статьи по темам исследований (название + текст из en-US.yml)
    research_names = [s(r.get("name", "")).replace("STR_", "") for r in research]
    lines.append("")
    lines.append(";; (id заголовок статья)")
    lines.append("(define *ox-upedia*")
    lines.append("  (list")
    up_count = 0
    for rid in research_names:
        key = "STR_" + rid
        body = texts.get(key + "_UFOPEDIA", "")
        if not body:
            continue
        title = texts.get(key, rid.replace("_", " ").title())
        body = body.replace('"', "'").replace("\\", "/")
        title = title.replace('"', "'")
        lines.append('   (list "%s" "%s" "%s")' % (rid, title[:60], body[:400]))
        up_count += 1
    lines.append("   ))")

    # ── оружие: battleType 1 (огнестрел/энерго), урон из патрона ──
    items_rul = load_yaml_items(root / "bin/standard/xcom1/items.rul")
    weapons = []
    for tid, d in items_rul.items():
        if d.get("battleType") == 1:
            ammo = d.get("ammo", "")
            ad = items_rul.get(ammo, {})
            weapons.append((tid, d.get("accuracySnap", 60), d.get("tuSnap", 25),
                            ammo, ad.get("power", 20), ad.get("clipSize", 10)))
    weapons.sort()
    lines.append("")
    lines.append(";; оружие: (id точность TU патрон урон ёмкость) — items.rul")
    lines.append("(define *ox-weapons*")
    lines.append("  (list")
    for w in weapons:
        lines.append('   (list "%s" %d %d "%s" %d %d)' % w)
    lines.append("   ))")

    # ── крафты и их оружие (crafts.rul / craftWeapons.rul) ──
    crafts_rul = load_yaml_items(root / "bin/standard/xcom1/crafts.rul")
    crafts = sorted((t, d.get("fuelMax", 0), d.get("damageMax", 0), d.get("speedMax", 0),
                     d.get("weapons", 0), d.get("costBuy", 0))
                    for t, d in crafts_rul.items())
    lines.append("")
    lines.append(";; крафты: (id топливо прочность скорость слоты цена)")
    lines.append("(define *ox-crafts*")
    lines.append("  (list")
    for c in crafts:
        lines.append('   (list "%s" %d %d %d %d %d)' % c)
    lines.append("   ))")

    cw_rul = load_yaml_items(root / "bin/standard/xcom1/craftWeapons.rul")
    cws = sorted((t, d.get("damage", 0), d.get("range", 0), d.get("accuracy", 0))
                 for t, d in cw_rul.items())
    lines.append("")
    lines.append(";; оружие крафтов: (id урон дальность точность)")
    lines.append("(define *ox-craft-weapons*")
    lines.append("  (list")
    for c in cws:
        lines.append('   (list "%s" %d %d %d)' % c)
    lines.append("   ))")

    # ── броня (armors.rul) ──
    arm_rul = load_yaml_items(root / "bin/standard/xcom1/armors.rul")
    armors = sorted((t, d.get("frontArmor", 0), d.get("sideArmor", 0),
                     d.get("rearArmor", 0), d.get("underArmor", 0))
                    for t, d in arm_rul.items())
    lines.append("")
    lines.append(";; броня: (id фронт бок тыл низ)")
    lines.append("(define *ox-armors*")
    lines.append("  (list")
    for a in armors:
        lines.append('   (list "%s" %d %d %d %d)' % a)
    lines.append("   ))")

    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text("\n".join(lines) + "\n", encoding="utf-8")

    print("страны:", len(countries))
    print("регионы:", len(regions))
    print("миссии:", len(missions))
    print("НЛО:", len(ufos))
    print("исследований:", len(research))
    print("построек:", len(facs))
    print("производство:", len(manuf))
    print("статей UFOpaedia:", up_count)
    print("крафтов:", len(crafts), "| оружия крафтов:", len(cws), "| оружие солдат:", len(weapons))
    print("броня:", len(armors))
    print("регион не определён у:", [s(c["type"]) for c in countries if s(c["type"]) not in region_of])
    print("записано:", out)


if __name__ == "__main__":
    main()
