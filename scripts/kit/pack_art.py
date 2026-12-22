#!/usr/bin/env python3
"""Пометка "pack" в манифесте заглушек: какие картинки и звуки называет базовый пакет (`assets/content`), а не код движка.

Запись `"pack": true` — оформление демо-игры (её враги, боссы, стволы, карты, классы, вещи, усиления, метки и снаряды).
Игре со своим `assets/` такие файлы не нужны: проверка зомби-игры (её scripts/check_engine_assets.py) их пропускает и
требует только остальные — файлы, которые ждёт код движка. Поменяли пакет демо — перепометить:

    python3 scripts/kit/pack_art.py          # сводка: сколько пакетных и сколько движка, по папкам
    python3 scripts/kit/pack_art.py --tag    # переписать пометки в assets/placeholder_manifest.json
    python3 scripts/kit/pack_art.py --check  # код выхода 1, если пометки разошлись с пакетом

Пакетным считается файл, чьё имя выводится из данных пакета (`enemies/<sprite>`, `characters/boss_<sprite>_skill/`,
`effects/telegraph_<стиль>`, `items/<id>`…) и которое код движка не зовёт по имени (эффект или иконка в
кавычках в Sources — движковые: `emp`, `explosion`, `skull`…). Слои музыки по накалу (`music/<трек>_tense`, `_peak`) — тоже пакетные: они
необязательны, и у игры со своей музыкой их может не быть.
"""
import collections
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CONTENT = ROOT / "assets/content"
MANIFEST = ROOT / "assets/placeholder_manifest.json"
# Декор, который код ставит по имени (ящик с лутом, сундук баффа) — движковый, даже если его называет карта
ENGINE_PROPS = {"crate", "buff_chest", "buff_chest_open", "loot_chest"}
MUSIC_LAYERS = ("_tense", "_peak")


def pack_prefixes() -> set[str]:
    """Пути (без расширения) и папки, которые называет пакет"""
    load = lambda name: json.loads((CONTENT / f"{name}.json").read_text())
    enemies, bosses, weapons, biomes = load("enemies"), load("bosses"), load("weapons"), load("biomes")
    classes, items, perks, upgrades = load("classes"), load("items"), load("perks"), load("upgrades")
    out = set()
    for e in enemies["enemies"]:
        s = e.get("sprite", e["id"])
        out |= {f"characters/enemy_{s}", f"enemies/{s}"}
        special = e.get("special") or {}
        if special.get("telegraph"):
            out.add(f"effects/telegraph_{special['telegraph']}")
        if special.get("effect"):
            out.add(f"effects/{special['effect']}")
        out |= {f"effects/{d['effect']}" for d in e.get("onDeath", []) if d.get("effect")}
    out |= {f"sfx/{r}" for r in enemies.get("roars", []) + bosses.get("roars", [])}
    for b in bosses["bosses"]:
        s = b.get("sprite", b["id"])
        out |= {f"characters/boss_{s}", f"enemies/boss_{s}", f"sfx/boss_death_{s}", f"effects/telegraph_{s}"}
        out |= {f"effects/telegraph_{v}" for v in (b.get("telegraph") or {}).values()}
        for key in ("shot", "area", "mist"):
            if (b.get(key) or {}).get("effect"):
                out.add(f"effects/{b[key]['effect']}")
        if (b.get("summonStyle") or {}).get("birthEffect"):
            out.add(f"effects/{b['summonStyle']['birthEffect']}")
    for w in weapons["weapons"]:
        out.add(f"weapons/{w.get('icon', w['id'])}")
        if (w.get("look") or {}).get("effect"):
            out.add(f"effects/{w['look']['effect']}")
    for b in biomes["biomes"]:
        out.add(f"backgrounds/bg_{b['name']}")
        for o in b.get("obstacles", []):
            out |= {f"obstacles/{o['name']}", f"obstacles_anim/{o['name']}"}
        for o in b.get("props", []):
            if o["name"] not in ENGINE_PROPS:
                out |= {f"props/{o['name']}", f"obstacles_anim/{o['name']}"}
    for c in classes["classes"]:
        skin = c.get("skin", c["id"])
        out |= {f"characters/{skin}", f"characters/{skin}_damage", f"characters/{skin}_death", f"classes/{c['id']}_icon"}
        out |= {f"classes/spec_{s['id']}" for s in c.get("specs", [])}
    out |= {f"items/{i['id']}" for i in items["items"]}
    out |= {f"ui_icons/{p['icon']}" for p in perks["perks"]}
    out |= {f"skills/{u['icon']}" for u in upgrades["upgrades"]}
    if (CONTENT / "world.json").exists():
        world = load("world")
        conditions = world.get("weather", {}).get("kinds", []) + world.get("dayCycle", {}).get("phases", [])
        out |= {f"ui_icons/{c['icon']}" for c in conditions if c.get("icon")}
    if (CONTENT / "encounters.json").exists():
        for k in load("encounters")["kinds"]:
            out |= {f"encounters/{k['sprite']}", f"ui_icons/{k['icon']}"}
            if k.get("hidden"):
                out.add(f"encounters/{k['hidden']['sprite']}")
        for d in load("encounters").get("dungeons", []):
            out |= {f"encounters/{d[key]}" for key in ("wall", "down", "exit") if d.get(key)}
            if d.get("field", {}).get("icon"):
                out.add(f"ui_icons/{d['field']['icon']}")
    if (CONTENT / "companions.json").exists():
        for c in load("companions")["companions"]:
            out |= {f"companions/{c['sprite']}", f"characters/{c['sprite']}"}
    return out


def pack_keys(manifest: dict) -> set[str]:
    prefixes = pack_prefixes()
    sources = "\n".join(p.read_text() for p in (ROOT / "Sources").rglob("*.swift"))

    def is_pack(key: str) -> bool:
        if not key.startswith("assets/"):
            return False
        rest = key[len("assets/"):]
        stem = rest.rsplit(".", 1)[0]
        if rest.startswith("music/") and stem.endswith(MUSIC_LAYERS):
            return True
        for p in prefixes:
            own = stem == p or rest.startswith(p + "/")
            # кадры и картинки вариантов: enemy_<sprite>_death, <sprite>_fire, <класс>_icon_damage
            variant = stem.startswith(p + "_") and p.split("/")[0] in ("characters", "enemies", "classes")
            if own or variant:
                return not (p.startswith(("effects/", "ui_icons/")) and f'"{p.split("/")[1]}"' in sources)
        return False

    return {k for k in manifest if is_pack(k)}


def main() -> int:
    manifest = json.loads(MANIFEST.read_text())
    packs = pack_keys(manifest)
    if "--check" in sys.argv:
        wrong = sorted(k for k, v in manifest.items() if bool(v.get("pack")) != (k in packs))
        for k in wrong[:30]:
            print(f"pack_art: пометка расходится с пакетом: {k}")
        return 1 if wrong else 0
    if "--tag" in sys.argv:
        for k, v in manifest.items():
            v.pop("pack", None)
            if k in packs:
                v["pack"] = True
        MANIFEST.write_text(json.dumps(manifest, indent=0, sort_keys=True, ensure_ascii=False) + "\n")
    by_folder = lambda keys: dict(collections.Counter(k.split("/")[1] for k in keys))
    print(f"{len(manifest)} записей: пакетных {len(packs)} {by_folder(packs)}")
    print(f"движка {len(manifest) - len(packs)}: {by_folder(k for k in manifest if k not in packs and k.startswith('assets/'))}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
