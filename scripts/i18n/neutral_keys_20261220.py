"""Нейтральные ключи вместо «zombies» в строках интерфейса движка + сверка: каждая строка обеих игр на 5 языках
читается так же, как до переименования.

Разовая миграция 20.12.2026 (уже применена): старые английские строки первой игры — её вход, поэтому слово
«zombie» здесь остаётся — исключение из docs/RENAMES.md, раздел E."""
import json, re, sys
from pathlib import Path
ENGINE = Path(sys.argv[1]); PACK = Path(sys.argv[2])  # skins/lumberjack
MAP = {
 "Backpack is empty — loot drops from zombies and bosses": "Backpack is empty — loot drops from enemies and bosses",
 "Kill %d elite zombies": "Kill %d elite enemies",
 "Kill %d zombies": "Kill %d enemies",
 "Kill %d zombies in %@": "Kill %d enemies in %@",
 "Three times more elite zombies": "Three times more elite enemies",
 "Weapon: %@ · zombies of wave %d": "Weapon: %@ · enemies of wave %d",
 "Zombies are 25% faster": "Enemies are 25% faster",
 "Zombies come in double packs": "Enemies come in double packs",
 "GOLDEN ZOMBIE!": "GOLDEN ENEMY!",
}
LANGS = ["en", "ru", "de", "es", "pt"]
def table(root, lang):
    p = root / "i18n" / f"{lang}.json"
    return json.loads(p.read_text()) if p.exists() else {}
def resolve(lang, keys, with_pack):
    t = dict(table(ENGINE / "assets", lang))
    if with_pack: t.update(table(PACK, lang))
    return {k: t.get(k, k) for k in keys}
before = {(g, l): resolve(l, MAP.keys(), g == "pack") for g in ("zombie", "pack") for l in LANGS}

# 1) код движка: L("старый") → L("новый")
n = 0
for f in (ENGINE / "Sources").rglob("*.swift"):
    s = f.read_text(); o = s
    for old, new in MAP.items():
        s = s.replace(f'"{old}"', f'"{new}"')
    if s != o: f.write_text(s); n += 1
print("файлов кода:", n)
# 2) переводы движка и пакета: ключ переименовать, значение то же
for root in (ENGINE / "assets", PACK):
    for lang in LANGS:
        p = root / "i18n" / f"{lang}.json"
        if not p.exists(): continue
        d = json.loads(p.read_text())
        out = {}
        for k, v in d.items():
            out[MAP.get(k, k)] = v
        p.write_text(json.dumps(out, ensure_ascii=False, indent=2 if root == PACK else 1, sort_keys=root != PACK) + "\n")
# 3) английский зомби-игры: прежний текст под новыми ключами
en = ENGINE / "assets/i18n/en.json"
d = json.loads(en.read_text()) if en.exists() else {}
for old, new in MAP.items(): d[new] = old
en.write_text(json.dumps(d, ensure_ascii=False, indent=1) + "\n")

after = {(g, l): resolve(l, MAP.values(), g == "pack") for g in ("zombie", "pack") for l in LANGS}
bad = 0
for key in before:
    b = list(before[key].values()); a = list(after[key].values())
    for i, (x, y) in enumerate(zip(b, a)):
        if x != y: print("РАЗНИЦА", key, repr(x), "→", repr(y)); bad += 1
print("сверка:", "ок" if not bad else f"{bad} расхождений", f"({len(before)} таблиц × {len(MAP)} строк)")
