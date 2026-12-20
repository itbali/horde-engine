#!/usr/bin/env python3
"""Карта занятых мест главного меню: где раскладка (`main_menu/layout.json`) ставит кнопки и надписи поверх фона.

Для промпта нового фона меню (Gemini и т. п.): прикладывается `<out>_<экран>_mask.png` — фон белый, занятые места
чёрные, — и в промпте «leave the black areas as plain empty wall». `<out>_<экран>_overlay.png` — то же поверх
нынешнего фона, для проверки глазами.

  python3 scripts/menu_zones.py --skin <папка скина> [--base <папка assets движка>] --out <префикс>

Элементы, привязанные к экрану (`frame: screen`), считаются для эталонного экрана: телефон 932×430 pt,
iPad 834×1194 pt (фон растянут с обрезкой, как в игре). Скрытые и только-отладочные — пунктиром не рисуются.
"""
import argparse
import json
from pathlib import Path

from PIL import Image, ImageDraw

SCREENS = {"phone": (932, 430), "pad": (834, 1194)}


def find(name: str, roots: list[Path]) -> Path | None:
    for root in roots:
        for ext in (".webp", ".png"):
            p = root / "main_menu" / (name + ext)
            if p.exists():
                return p
    return None


def zones(layout: dict, kind: str, roots: list[Path]):
    screen = layout[kind]
    bg_path = find(screen["background"], roots)
    bg = Image.open(bg_path).convert("RGB")
    W, H = bg.size
    sw, sh = SCREENS[kind]
    scale = max(sw / W, sh / H)                      # точек сцены на пиксель фона
    bx, by = (sw - W * scale) / 2, (sh - H * scale) / 2   # левый нижний угол фона в сцене
    rects = []
    for e in screen["elements"]:
        if e.get("hidden") or e.get("debugOnly"):
            continue
        at, off = e["at"], e.get("offset", [0, 0])
        if e.get("frame", "background") == "screen":
            cx, cy = at[0] * sw + off[0], sh - at[1] * sh + off[1]
        else:
            cx, cy = bx + at[0] * W * scale + off[0], by + (1 - at[1]) * H * scale + off[1]
        if e["kind"] == "art":
            img = find(e.get("image", e["id"] + "_blank"), roots)
            h = e["height"] * H * scale
            iw, ih = Image.open(img).size if img else (1, 1)
            w = h * iw / ih
        elif e["kind"] == "button":
            w, h = e.get("size", [150, 38])
        else:  # строка рекорда: ширина условная — 260 pt
            h = e["height"] * H * scale * 1.6
            w = 260
        # точки сцены → пиксели фона (y вниз)
        x0 = (cx - w / 2 - bx) / scale
        x1 = (cx + w / 2 - bx) / scale
        y0 = H - (cy + h / 2 - by) / scale
        y1 = H - (cy - h / 2 - by) / scale
        rects.append((e["id"], (x0, y0, x1, y1)))
    return bg, rects


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--skin", required=True)
    ap.add_argument("--base", default=str(Path(__file__).resolve().parents[1] / "assets"))
    ap.add_argument("--out", required=True)
    a = ap.parse_args()
    roots = [Path(a.skin), Path(a.base)]
    layout_path = next(p for p in (r / "main_menu/layout.json" for r in roots) if p.exists())
    layout = json.loads(layout_path.read_text())
    for kind in SCREENS:
        bg, rects = zones(layout, kind, roots)
        mask = Image.new("L", bg.size, 255)
        md = ImageDraw.Draw(mask)
        over = bg.copy()
        od = ImageDraw.Draw(over)
        for name, box in rects:
            md.rectangle(box, fill=0)
            od.rectangle(box, outline=(255, 0, 255), width=3)
            od.text((box[0] + 4, box[1] + 2), name, fill=(255, 0, 255))
        mask.save(f"{a.out}_{kind}_mask.png")
        over.save(f"{a.out}_{kind}_overlay.png")
        print(kind, bg.size, len(rects), "мест →", f"{a.out}_{kind}_mask.png")


if __name__ == "__main__":
    main()
