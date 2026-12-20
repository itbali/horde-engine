#!/usr/bin/env python3
"""Вырезать из собранного .app картинки и звуки движка, которые игра не использует.

Движок кладёт в бандл всю папку engine/assets (запасной корень скина), а с ней — кадры врагов и боссов базового пакета,
их спрайты, анимированные препятствия и фоны биомов (у Timber Fury это было ~95 МБ из ~180). Код берёт эти файлы
только по именам из данных (`content/*.json`: sprite врага и босса, имена биомов и их предметов), поэтому список
к удалению строится тоже из данных:

  удаляется то, что названо в базовом пакете (engine/assets/content) и не названо в пакете игры
  (skins/<скин>/content).

Чего нет ни там, ни там (кадры героя и классов, props — «crate» и «buff_chest» код зовёт по имени,
эффекты, интерфейс), не трогается. Картинки и звуки движка, которые пакет перекрыл своими по тому же пути
(заглушки движка, музыка базы), уходят тоже: скин ищется первым, их не видно никогда. Проверка — тесты пакета игры (PackTests): они идут на этом же урезанном бандле
(каждый враг живёт и умирает, каждый босс дерётся, все картинки пакета на месте).

Шаг сборки в project.yml игры:
  python3 "$SRCROOT/engine/scripts/kit/prune_bundle.py" "$TARGET_BUILD_DIR/$UNLOCALIZED_RESOURCES_FOLDER_PATH/assets" \
      --pack "$SRCROOT/skins/$GAME_SKIN"
  PRUNE_ENGINE_ASSETS=NO — не вырезать (например, для сравнения)
"""
from __future__ import annotations

import json
import os
import shutil
import sys
from pathlib import Path

ENGINE = Path(__file__).resolve().parents[2]
BASE = ENGINE / "assets/content"
PACK = Path()  # skins/<скин>/content — задаётся аргументом --pack
MEDIA = {".webp", ".png", ".wav", ".mp3", ".m4a", ".caf"}


def names(content: Path) -> dict[str, set[str]]:
    """Имена, которыми пакет называет файлы: sprite врагов и боссов, биомы (с картами задания дня), предметы"""
    def load(name: str) -> dict:
        return json.loads((content / f"{name}.json").read_text())
    enemies, bosses, biomes = load("enemies"), load("bosses"), load("biomes")
    return {
        "enemies": {e.get("sprite", e["id"]) for e in enemies["enemies"]},
        "bosses": {b.get("sprite", b["id"]) for b in bosses["bosses"]},
        "biomes": {b["name"] for b in biomes["biomes"]} | set(biomes.get("daily", {}).values()),
        "items": {i["name"] for b in biomes["biomes"] for i in b.get("obstacles", []) + b.get("props", [])},
    }


def owner(rest: str, arts: set[str]) -> str | None:
    """Чей это файл: самое длинное имя, равное `rest` или начинающее его с «_» (enemy_tank_death → tank)"""
    found = [a for a in arts if rest == a or rest.startswith(a + "_")]
    return max(found, key=len) if found else None


def unused(rest: str, kind: str, base: dict, pack: dict) -> bool:
    """Файл базового существа, которого в пакете игры нет"""
    return owner(rest, base[kind]) is not None and owner(rest, pack[kind]) is None


def prune(assets: Path) -> None:
    base, pack = names(BASE), names(PACK)
    doomed: list[Path] = []
    chars = assets / "characters"
    for d in sorted(chars.iterdir()) if chars.is_dir() else []:
        if d.name.startswith("boss_"):
            if unused(d.name[len("boss_"):], "bosses", base, pack):
                doomed.append(d)
        elif d.name.startswith("enemy_"):
            if unused(d.name[len("enemy_"):], "enemies", base, pack):
                doomed.append(d)
    for f in sorted((assets / "enemies").glob("*.webp")):
        stem = f.stem
        if stem.startswith("boss_") and unused(stem[len("boss_"):], "bosses", base, pack):
            doomed.append(f)
        elif not stem.startswith("boss_") and unused(stem, "enemies", base, pack):
            doomed.append(f)
    gone_items = base["items"] - pack["items"]
    for folder in ("obstacles_anim", "obstacles"):
        for p in sorted((assets / folder).iterdir()) if (assets / folder).is_dir() else []:
            if p.name.split(".")[0] in gone_items:
                doomed.append(p)
    gone_biomes = base["biomes"] - pack["biomes"]
    for f in sorted((assets / "backgrounds").glob("bg_*")):
        if f.stem[len("bg_"):] in gone_biomes:
            doomed.append(f)
    # Картинка или звук движка, который пакет перекрыл своим файлом по тому же пути, не показывается никогда
    # (скин ищется первым): заглушки движка, музыка базы. Данные (json) не трогаем: переводы сливаются по ключам
    doomed_set = set(doomed)
    for f in sorted(assets.rglob("*")):
        if f.is_file() and f.suffix in MEDIA and (PACK.parent / f.relative_to(assets)).is_file():
            if not any(parent in doomed_set for parent in f.parents) and f not in doomed_set:
                doomed.append(f)

    total = 0
    for p in doomed:
        size = sum(x.stat().st_size for x in p.rglob("*") if x.is_file()) if p.is_dir() else p.stat().st_size
        total += size
        shutil.rmtree(p) if p.is_dir() else p.unlink()
    print(f"prune_bundle: убрано {len(doomed)} папок и файлов движка, {total / 1e6:.1f} МБ")


if __name__ == "__main__":
    if os.environ.get("PRUNE_ENGINE_ASSETS", "YES").upper() == "NO":
        print("prune_bundle: PRUNE_ENGINE_ASSETS=NO — пропуск")
        sys.exit(0)
    args = sys.argv[1:]
    if "--pack" not in args:
        print("error: нужен --pack <папка скина> (skins/<id>)")
        sys.exit(1)
    PACK = Path(args[args.index("--pack") + 1]) / "content"
    target = Path(args[0])
    if not target.is_dir():
        print(f"error: нет папки {target}")
        sys.exit(1)
    prune(target)
