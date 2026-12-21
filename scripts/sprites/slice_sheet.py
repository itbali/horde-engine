#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = ["numpy", "pillow", "scipy"]
# ///
"""Нарезка сгенерированной спрайт-сетки (Gemini / Nano Banana) на кадры анимации.

Сетка от модели не бывает ровной: клетки разной ширины, персонаж гуляет по
клетке, в правом нижнем углу стоит значок Gemini. Поэтому режем не по сетке,
а по силуэтам: убираем фон, находим связные области, раскладываем их по рядам
и ставим каждый кадр на общий холст так, чтобы голова стояла на одной
вертикали, а линия земли ряда — на нижнем крае холста (покачивание корпуса
в беге сохраняется).

Пример:
  uv run scripts/sprites/slice_sheet.py sheet.png --rows run:8,idle:6 \
      --key magenta --height 320 --out build/player

Результат: <out>/<анимация>_NN.png (RGBA), <out>/preview_*.gif, <out>/contact.png,
<out>/meta.json (размер холста, якорь, число кадров).
"""
from __future__ import annotations

import argparse
import json
from pathlib import Path

import numpy as np
from PIL import Image
from scipy import ndimage


def foreground_mask(rgb: np.ndarray, key: str, alpha: np.ndarray | None = None) -> np.ndarray:
    """Маска персонажа (True) по цвету фона (или по альфе, если лист с прозрачным фоном)."""
    if key == "alpha":
        if alpha is None:
            raise ValueError("--key alpha: у листа нет альфа-канала")
        return alpha >= 128
    r, g, b = (rgb[..., i].astype(int) for i in range(3))
    if key == "light":
        # «Прозрачный» лист, где модель оставила светлую полупрозрачную подложку: фон —
        # почти белый и бесцветный; альфу не смотрим, она там у всего листа частичная
        mx = np.maximum(np.maximum(r, g), b)
        mn = np.minimum(np.minimum(r, g), b)
        return ~((mn > 165) & (mx - mn < 45))
    if key == "magenta":
        # «Пурпурность» фона: R и B высокие, G низкий. Тёмно-фиолетовый костюм
        # даёт min(R,B)-G около 20–50, чистый фон — 255, смесь с фоном на краю — 100+.
        magentaness = np.minimum(r, b) - g
        return magentaness < 90
    if key == "green":
        greenness = g - np.maximum(r, b)
        return greenness < 90
    if key == "auto-grey":
        # Серый бетон (как в сетке инженера): низкая насыщенность и средняя/высокая
        # яркость. Персонаж — либо насыщенный цвет, либо очень тёмный контур.
        mx = np.maximum(np.maximum(r, g), b)
        mn = np.minimum(np.minimum(r, g), b)
        chroma = mx - mn
        light = (r * 299 + g * 587 + b * 114) // 1000
        return (chroma > 45) | (light < 80)
    raise ValueError(key)


def clean_mask(mask: np.ndarray, fill_holes_below: int) -> np.ndarray:
    mask = ndimage.binary_opening(mask, iterations=1)
    if fill_holes_below > 0:
        holes = ndimage.binary_fill_holes(mask) & ~mask
        lab, n = ndimage.label(holes)
        if n:
            sizes = ndimage.sum(holes, lab, range(1, n + 1))
            small = np.isin(lab, np.nonzero(sizes < fill_holes_below)[0] + 1)
            mask = mask | small
    return mask


def find_sprites(mask: np.ndarray, min_area_frac: float):
    """Крупные связные области = кадры. Мелкие крошки прилипают к ближайшему
    кадру, если лежат рядом с его рамкой; иначе выбрасываются (значок Gemini)."""
    lab, n = ndimage.label(mask)
    if n == 0:
        return [], lab
    sizes = ndimage.sum(mask, lab, range(1, n + 1))
    big = sizes.max()
    objs = ndimage.find_objects(lab)
    sprites, crumbs = [], []
    for i, sl in enumerate(objs):
        item = {"labels": [i + 1], "y0": sl[0].start, "y1": sl[0].stop, "x0": sl[1].start, "x1": sl[1].stop, "area": sizes[i]}
        (sprites if sizes[i] >= big * min_area_frac else crumbs).append(item)
    for c in crumbs:
        best, best_d = None, None
        for s in sprites:
            dx = max(s["x0"] - c["x1"], c["x0"] - s["x1"], 0)
            dy = max(s["y0"] - c["y1"], c["y0"] - s["y1"], 0)
            d = max(dx, dy)
            if best_d is None or d < best_d:
                best, best_d = s, d
        if best is not None and best_d <= 12:
            best["labels"].append(c["labels"][0])
            for k, f in (("y0", min), ("x0", min), ("y1", max), ("x1", max)):
                best[k] = f(best[k], c[k])
    return sprites, lab


def group_rows(sprites, expected: list[int]):
    """Раскладка по рядам: сортировка по центру Y и разрез по самым большим скачкам."""
    sprites = sorted(sprites, key=lambda s: (s["y0"] + s["y1"]) / 2)
    cy = [(s["y0"] + s["y1"]) / 2 for s in sprites]
    nrows = len(expected)
    gaps = np.diff(cy)
    cuts = sorted(np.argsort(gaps)[::-1][: nrows - 1] + 1) if nrows > 1 else []
    rows, prev = [], 0
    for c in list(cuts) + [len(sprites)]:
        rows.append(sorted(sprites[prev:c], key=lambda s: s["x0"]))
        prev = c
    return rows


def head_anchor_x(alpha: np.ndarray) -> float:
    """X-якорь кадра — центр масс верхней трети силуэта (голова/шлем почти не
    качается вбок, в отличие от рук и ног)."""
    ys = np.nonzero(alpha.any(axis=1))[0]
    top, bottom = ys[0], ys[-1]
    head = alpha[top : top + max(1, (bottom - top) // 3)]
    xs = np.nonzero(head)[1]
    return float(xs.mean())


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("sheet")
    ap.add_argument("--rows", required=True, help="имя:кадров через запятую, сверху вниз: run:8,idle:6")
    ap.add_argument("--key", default="magenta", choices=["magenta", "green", "auto-grey", "alpha", "light"])
    ap.add_argument("--height", type=int, default=0, help="высота персонажа в выходных кадрах, px (0 — как в исходнике)")
    ap.add_argument("--fill-holes", type=int, default=0, help="заливать дыры в силуэте меньше N px")
    ap.add_argument("--min-area", type=float, default=0.25, help="доля от самого крупного силуэта, чтобы считаться кадром")
    ap.add_argument("--erode", type=int, default=1, help="срезать N px края силуэта (остатки фона на кромке)")
    ap.add_argument("--height-from", default="idle", help="анимация, по которой меряется рост персонажа")
    ap.add_argument("--export", default=None, help="папка ассетов игры: кадры .webp без потерь + meta.json")
    ap.add_argument("--outline-color", default=None,
                    help="R,G,B: перекрасить пиксели с пурпурным оттенком (контур, «подхваченный» с фона) в этот цвет")
    ap.add_argument("--fps", type=float, default=12)
    ap.add_argument("--out", required=True)
    args = ap.parse_args()

    spec = [(name, int(n)) for name, n in (p.split(":") for p in args.rows.split(","))]
    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)

    rgba_src = np.array(Image.open(args.sheet).convert("RGBA"))
    rgb = rgba_src[..., :3]
    mask = clean_mask(foreground_mask(rgb, args.key, rgba_src[..., 3]), args.fill_holes)
    sprites, lab = find_sprites(mask, args.min_area)
    rows = group_rows(sprites, [n for _, n in spec])

    report = []
    for (name, n), row in zip(spec, rows):
        report.append(f"{name}: найдено {len(row)}, ожидалось {n}")
    print("\n".join(report))
    for (name, n), row in zip(spec, rows):
        if len(row) != n:
            raise SystemExit(f"ряд {name}: {len(row)} силуэтов вместо {n} — смотри маску {out/'mask.png'}")

    Image.fromarray((mask * 255).astype(np.uint8)).save(out / "mask.png")

    # Вырезаем каждый кадр с собственной маской (только его метки)
    frames = []  # (anim, idx, rgba crop, anchor_x в кропе, bottom в листе, top в листе)
    for (name, _), row in zip(spec, rows):
        ground = max(s["y1"] for s in row)  # линия земли ряда — самая нижняя стопа
        for i, s in enumerate(row):
            sl = (slice(s["y0"], s["y1"]), slice(s["x0"], s["x1"]))
            own = np.isin(lab[sl], s["labels"])
            if args.erode > 0:
                own = ndimage.binary_erosion(own, iterations=args.erode)
            crop = rgba_src[sl].copy()
            if args.outline_color:
                # Модель иногда рисует контур цветом фона: насыщенный пурпур (G≈0 при высоких R и B)
                c = crop[..., :3].astype(int)
                tinted = (np.minimum(c[..., 0], c[..., 2]) - c[..., 1]) > 40
                crop[..., :3][tinted] = [int(v) for v in args.outline_color.split(",")]
            crop[..., 3] = np.where(own, 255, 0)
            frames.append({
                "anim": name, "i": i, "crop": crop,
                "ax": head_anchor_x(own),
                "lift": ground - s["y1"],  # насколько кадр выше линии земли
            })

    # Общий холст: вмещает любой кадр при выравнивании по якорю
    left = max(f["ax"] for f in frames)
    right = max(f["crop"].shape[1] - f["ax"] for f in frames)
    up = max(f["crop"].shape[0] + f["lift"] for f in frames)
    # Рост персонажа меряем по стойке (самый устойчивый размер): тогда обычный
    # и окровавленный листы одной анимации получают один и тот же масштаб
    ref = [f for f in frames if f["anim"] == args.height_from] or frames
    char_h = int(np.median([f["crop"].shape[0] for f in ref]))
    scale = args.height / char_h if args.height else 1.0
    pad = 4
    cw = int(np.ceil((max(left, right) * 2) * scale)) + 2 * pad
    ch = int(np.ceil(up * scale)) + 2 * pad
    anchor_x, ground_y = cw / 2, ch - pad

    result = {}
    for f in frames:
        im = Image.fromarray(f["crop"])
        if scale != 1.0:
            w, h = im.size
            im = im.resize((max(1, round(w * scale)), max(1, round(h * scale))), Image.LANCZOS)
        canvas = Image.new("RGBA", (cw, ch), (0, 0, 0, 0))
        x = round(anchor_x - f["ax"] * scale)
        y = round(ground_y - f["lift"] * scale - im.size[1])
        canvas.alpha_composite(im, (x, y))
        # Подчистка полупрозрачной кромки после ресайза: альфа 0 или 255
        a = np.array(canvas)
        a[..., 3] = np.where(a[..., 3] >= 128, 255, 0)
        canvas = Image.fromarray(a)
        path = out / f"{f['anim']}_{f['i'] + 1:02d}.png"
        canvas.save(path)
        result.setdefault(f["anim"], []).append(canvas)

    meta = {
        "canvas": [cw, ch],
        "anchor": [anchor_x / cw, (ch - ground_y) / ch],  # доля от ширины / от низа (anchorPoint SpriteKit)
        "character_height_px": round(char_h * scale),
        "animations": {k: len(v) for k, v in result.items()},
        "source": str(Path(args.sheet).name),
    }
    (out / "meta.json").write_text(json.dumps(meta, ensure_ascii=False, indent=2))
    if args.export:
        exp = Path(args.export)
        exp.mkdir(parents=True, exist_ok=True)
        for old in exp.glob("*.webp"):
            old.unlink()
        for anim, ims in result.items():
            for i, im in enumerate(ims):
                im.save(exp / f"{anim}_{i + 1:02d}.webp", "WEBP", lossless=True, quality=100, method=6)
        (exp / "meta.json").write_text(json.dumps(meta, ensure_ascii=False, indent=2))

    # Превью: GIF на тёмном и светлом фоне + контактный лист
    for bgname, color in (("dark", (40, 40, 48)), ("light", (205, 205, 195))):
        for anim, ims in result.items():
            seq = []
            for im in ims:
                bg = Image.new("RGBA", im.size, color + (255,))
                bg.alpha_composite(im)
                seq.append(bg.convert("RGB").resize((im.size[0] * 2 // 2, im.size[1] * 2 // 2)))
            seq[0].save(out / f"preview_{anim}_{bgname}.gif", save_all=True, append_images=seq[1:],
                        duration=int(1000 / args.fps), loop=0)
    maxn = max(len(v) for v in result.values())
    sheet = Image.new("RGBA", (cw * maxn, ch * len(result)), (40, 40, 48, 255))
    for r, (anim, ims) in enumerate(result.items()):
        for c, im in enumerate(ims):
            sheet.alpha_composite(im, (c * cw, r * ch))
            # тонкая линия земли и якоря для проверки дрожания
            px = sheet.load()
            for xx in range(c * cw, (c + 1) * cw):
                px[xx, r * ch + int(ground_y)] = (255, 80, 80, 255)
            for yy in range(r * ch, (r + 1) * ch):
                px[c * cw + int(anchor_x), yy] = (80, 200, 255, 255)
    sheet.save(out / "contact.png")
    print(json.dumps(meta, ensure_ascii=False))


if __name__ == "__main__":
    main()
