#!/usr/bin/env python3
"""Ключи перевода из кода и проверка таблиц assets/i18n/<язык>.json.

Ключ — английский текст. Откуда берутся ключи:
  - первый аргумент `L("…")` в Sources/;
  - строки внутри блока, помеченного комментарием `// i18n-keys` (до закрывающей скобки;
    у словаря — значения);
  - `name:`, `description:` и `skillNote:` каталогов в коде (навыки, улучшения, специализации) — переводятся при показе;
  - текстовые поля пакета игры assets/content/*.json (враги, боссы, оружие, навыки, апгрейды, классы, вещи
    и комплекты, усиления забега): `name`, `shortName`, `about`, `description`, `title`, `details`, `skillNote`, `deathTip`
    и списки `card` (в rules.json — только `drops.ammo.title`);
  - надписи главного меню assets/main_menu/layout.json (`text`, `title`) и тексты skin.json (`loading.tips`, `share.title`,
    `dailyReminder.texts`);
  - подписи комиксов story/story.json (`caption`).

Проверки: у каждого языка есть все ключи; спецификаторы (%d, %@, %.1f) те же и в том же
количестве; нет лишних ключей; короткие подписи кнопок не длиннее бюджета.

  python3 scripts/i18n/check.py              # проверка всех языков (код выхода 1 — есть ошибки)
  python3 scripts/i18n/check.py --keys FILE  # записать список ключей (JSON) — для переводчиков
  python3 engine/scripts/i18n/check.py --assets assets   # из игры: её тексты против кода движка
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / "Sources"
# Папка оформления и данных: движок — свой assets/; игра, у которой движок — подмодуль, проверяет свою:
# `python3 engine/scripts/i18n/check.py --assets assets` (код движка — из engine/Sources, тексты — игры)
ASSETS = Path(sys.argv[sys.argv.index("--assets") + 1]).resolve() if "--assets" in sys.argv else ROOT / "assets"
CONTENT = ASSETS / "content"
OUT = ASSETS / "i18n"
LANGS = ["ru", "es", "de", "pt"]
CATALOGS = ["SkillCatalog.swift", "UpgradeCatalog.swift", "ClassProgress.swift"]
# Подписи на маленьких кнопках и плашках: не длиннее, символов (Menlo моноширинный)
BUDGET = {
    "NEW GAME": 12, "QUICK PLAY": 14, "ARMORY": 10, "SETTINGS": 12, "GO": 5, "WEAPONS": 11, "UPGRADES": 11,
    "SKILLS": 11, "CLASS": 11, "EQUIP": 10, "UNEQUIP": 10, "MAX": 6, "FREE": 8, "MAXED": 10, "CLOSE": 10, "BUY": 10,
    "DASH": 6, "SELL ALL": 12, "HP": 4, "SPD": 4, "ARM": 4, "DDG": 4, "CRT": 4, "C.D": 4, "DMG": 4, "F.R": 4,
    "RPM": 5, "MAG": 4, "RLD": 4, "PICK": 5, "STS": 4, "CDR": 4, "TUR": 4, "Helmet": 9, "Armor": 9, "Gloves": 9,
    "Boots": 9, "Mod": 9, "AUTO": 6, "SLOT": 8, "RARITY": 8, "BEST": 8,
}
STRING = r'"((?:[^"\\]|\\.)*)"'


def unescape(s: str) -> str:
    return s.encode().decode("unicode_escape").encode("latin-1").decode("utf-8") if "\\" in s else s


def keys() -> list[str]:
    found: dict[str, str] = {}
    for path in sorted(SRC.rglob("*.swift")):
        text = path.read_text()
        rel = path.relative_to(ROOT) if path.is_relative_to(ROOT) else path
        for m in re.finditer(r'\bL\(' + STRING, text):
            found.setdefault(unescape(m.group(1)), f"{rel}")
        for m in re.finditer(r'//\s*i18n-keys', text):
            # блок от метки до закрывающей скобки того же уровня
            start = text.rfind("[", 0, m.start())
            depth, i = 0, start
            while i < len(text):
                if text[i] == "[":
                    depth += 1
                elif text[i] == "]":
                    depth -= 1
                    if depth == 0:
                        break
                i += 1
            block = text[start:i]
            pairs = re.findall(STRING + r'\s*:\s*' + STRING, block)
            values = [v for _, v in pairs] if pairs else re.findall(STRING, block)
            for v in values:
                found.setdefault(unescape(v), f"{rel}")
        if path.name in CATALOGS:
            for m in re.finditer(r'\b(?:name|description|skillNote):\s*' + STRING, text):
                found.setdefault(unescape(m.group(1)), f"{rel}")
    # Пакет игры: тексты врагов, боссов, стволов, навыков, апгрейдов, классов, вещей, комплектов, усилений
    # (в biomes.json `name` — имена картинок)
    def walk(node, path, fields=("name", "shortName", "about", "description", "title", "details", "skillNote", "deathTip", "hint"), lists=("card",)):
        if isinstance(node, dict):
            if node.get("debugOnly"):  # отладочное (полигон) не переводится
                return
            for field in fields:
                if isinstance(node.get(field), str) and node[field]:
                    found.setdefault(node[field], str(path))
            for field in lists:
                for v in node.get(field) or []:
                    if isinstance(v, str) and v:
                        found.setdefault(v, str(path))
            for value in node.values():
                walk(value, path, fields, lists)
        elif isinstance(node, list):
            for value in node:
                walk(value, path, fields, lists)
    for path in sorted(CONTENT.glob("*.json")):
        if path.name == "biomes.json":
            continue
        walk(json.loads(path.read_text()), path)
    # Главное меню: подписи нарисованных кнопок и плашек
    menu = ASSETS / "main_menu/layout.json"
    if menu.exists():
        walk(json.loads(menu.read_text()), menu, fields=("text", "title"), lists=())
    # Советы загрузки: skin.json папки оформления (у базы — assets/skin.json)
    skin = ASSETS / "skin.json"
    if skin.exists():
        look = json.loads(skin.read_text())
        texts = list((look.get("loading") or {}).get("tips") or [])
        # Службы платформы: текст «Поделиться» и напоминаний
        texts += [t for t in [(look.get("share") or {}).get("title")] if t]
        texts += (look.get("dailyReminder") or {}).get("texts") or []
        for text in texts:
            found.setdefault(text, str(skin))
    # Комиксы пакета: подписи панелей
    story = ASSETS / "story/story.json"
    if story.exists():
        for scene in json.loads(story.read_text())["scenes"].values():
            for panel in scene["panels"]:
                if panel.get("caption"):
                    found.setdefault(panel["caption"], str(story))
    bad = [k for k in found if "\\(" in k]
    if bad:
        sys.exit("интерполяция внутри ключа (нужен %d/%@): " + ", ".join(bad))
    return sorted(found)


def specs(s: str) -> list[str]:
    # Без флага «пробел»: «+10% damage» — это текст, а не спецификатор
    return sorted(re.sub(r'%\d+\$', '%', x) for x in re.findall(r'%(?:\d+\$)?\d*(?:\.\d+)?(?:ld|[d@f])', s))


def main() -> int:
    all_keys = keys()
    if "--keys" in sys.argv:
        out = sys.argv[sys.argv.index("--keys") + 1]
        Path(out).write_text(json.dumps(all_keys, ensure_ascii=False, indent=1))
        print(f"{len(all_keys)} ключей → {out}")
        return 0
    errors = 0
    for lang in LANGS:
        path = OUT / f"{lang}.json"
        table = json.loads(path.read_text()) if path.exists() else {}
        missing = [k for k in all_keys if not table.get(k)]
        extra = [k for k in table if k not in all_keys]
        spec = [k for k in all_keys if table.get(k) and specs(k) != specs(table[k])]
        long_ = [k for k, n in BUDGET.items() if table.get(k) and len(table[k]) > n]
        bang = [k for k in all_keys if table.get(k) and k.endswith("!") and not table[k].endswith("!")]
        print(f"{lang}: {len(all_keys) - len(missing)}/{len(all_keys)}"
              + (f", нет {len(missing)}" if missing else "") + (f", лишних {len(extra)}" if extra else ""))
        for k in missing[:15]:
            print(f"   нет: {k!r}")
        for k in spec:
            print(f"   спецификаторы: {k!r} → {table[k]!r}")
        for k in long_:
            print(f"   длинно (> {BUDGET[k]}): {k!r} → {table[k]!r}")
        for k in bang:
            print(f"   без «!» в конце (по нему выбирается плашка): {k!r} → {table[k]!r}")
        for k in extra[:10]:
            print(f"   лишний: {k!r}")
        errors += len(missing) + len(spec) + len(long_) + len(bang)
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
