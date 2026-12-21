#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = ["numpy", "pillow"]
# ///
"""Комиксы пакета: страницы (art/story/pages/<сцена>.png|jpg) → панели <пакет>/story/<сцена>_<n>.webp
и <пакет>/story/story.json с подписями из art/story/captions.json (ключи перевода — английский текст).
Запуск из корня игры:

  uv run engine/scripts/sprites/build_story.py --pack skins/<пакет> --finale-after <id босса>

captions.json — {"<сцена>": ["подпись панели 1", …]}, null — панель без подписи; сцены — intro, boss_<id>, finale.
Без --finale-after остаётся босс из прежнего story.json. Формат и показ — skins/README.md, «Комиксы».

Панели ищутся по полям: цвет бумаги берётся по краям страницы; строки, почти целиком из бумаги, делят страницу
на ряды, столбцы внутри ряда — на панели (рисунок, залезший на поле, их не склеивает). Порядок — сверху вниз,
слева направо. Рамку панели срезаем: движок рисует свою, косую. Страница, где панелей не столько, сколько
подписей, пропускается с предупреждением."""
import argparse
import json
from pathlib import Path

import numpy as np
from PIL import Image


def panels(page: Path) -> list[Image.Image]:
    im = Image.open(page).convert("RGB")
    a = np.asarray(im).astype(np.int32)
    h, w, _ = a.shape
    edge = np.concatenate([a[:6].reshape(-1, 3), a[-6:].reshape(-1, 3), a[:, :6].reshape(-1, 3), a[:, -6:].reshape(-1, 3)])
    paper = np.median(edge, axis=0)
    diff = np.abs(a - paper).sum(axis=2)
    blank = diff <= 60

    def bands(fraction: np.ndarray, length: int) -> list[tuple[int, int]]:
        """Отрезки, где поле не сплошное (панели), по доле «бумаги» в строке/столбце; поле — доля > 0,85"""
        solid = fraction <= 0.85
        spans, start = [], None
        for k, on in enumerate(list(solid) + [False]):
            if on and start is None:
                start = k
            elif not on and start is not None:
                if k - start > 0.12 * length:
                    spans.append((start, k))
                start = None
        return spans

    # Сначала ряды по горизонтальным полям, затем в каждом ряду — панели по вертикальным полям
    # (перекрытие поля рисунком — рога, лапа — не склеивает панели: поле считается по доле бумаги)
    boxes = []
    for y0, y1 in bands(blank.mean(axis=1), h):
        for x0, x1 in bands(blank[y0:y1].mean(axis=0), w):
            boxes.append((x0, y0, x1, y1))
    out = []
    for x0, y0, x1, y1 in boxes:
        pad = max(6, int(0.012 * min(w, h)))
        out.append(im.crop((x0 + pad, y0 + pad, x1 - pad, y1 - pad)))
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--pack", type=Path, required=True, help="папка пакета (skins/<id> или assets)")
    ap.add_argument("--art", type=Path, default=Path("art/story"), help="папка с pages/ и captions.json")
    ap.add_argument("--finale-after", help="id босса, после первой победы над которым идёт сцена finale")
    args = ap.parse_args()
    if not args.pack.is_dir():
        ap.error(f"нет папки пакета {args.pack} (запуск — из корня игры)")
    pages, out = args.art / "pages", args.pack / "story"
    captions = json.loads((args.art / "captions.json").read_text())
    out.mkdir(parents=True, exist_ok=True)
    target = out / "story.json"
    finale_after = args.finale_after
    if finale_after is None and target.exists():
        finale_after = json.loads(target.read_text()).get("finaleAfter")

    story = {"_comment": "Собрано build_story.py движка из art/story (подписи — ключи перевода)"}
    if finale_after:
        story["finaleAfter"] = finale_after
    story["scenes"] = {}
    for key, caps in captions.items():
        page = next((p for p in [pages / f"{key}.png", pages / f"{key}.jpg"] if p.exists()), None)
        if page is None:
            print(f"{key}: нет страницы")
            continue
        found = panels(page)
        if len(found) != len(caps):
            print(f"{key}: панелей {len(found)}, подписей {len(caps)} — пропуск")
            continue
        scene = []
        for i, (img, cap) in enumerate(zip(found, caps), 1):
            img.thumbnail((960, 960))
            name = f"{key}_{i}"
            img.save(out / f"{name}.webp", "WEBP", quality=86, method=6)
            scene.append({"image": name, "caption": cap} if cap else {"image": name})
        story["scenes"][key] = {"panels": scene}
        print(f"{key}: {len(scene)} панели", [im.size for im in found])
    if ("finale" in story["scenes"]) != bool(finale_after):
        print("внимание: финал покажется, только если есть и сцена finale, и босс --finale-after")
    target.write_text(json.dumps(story, ensure_ascii=False, indent=1) + "\n")


if __name__ == "__main__":
    main()
