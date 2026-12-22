#!/usr/bin/env python3
"""Демо-оформление движка: рисует все картинки и звуки по списку `assets/placeholder_manifest.json`.

Движку нужны файлы с определёнными именами и размерами (кадры героя и врагов, рамки HUD, иконки, фоны,
звуки). Настоящее оформление приносит игра своим пакетом (`skins/<id>/`) — а чтобы движок собирался и
запускался сам по себе, здесь всё это рисуется кодом: простые фигуры и синтезированные звуки.
Размеры и длительности — из списка, поэтому вёрстка экранов та же, что у настоящей игры.
Запись с `"pack": true` — картинка или звук демо-игры базового пакета (`assets/content`: враги, боссы, стволы,
биомы, классы, вещи…), а не файл, который ждёт код движка: игре со своим `assets/` она не нужна
(у зомби-игры scripts/check_engine_assets.py её не требует). Пометки ставит `scripts/kit/pack_art.py --tag`.

    python3 scripts/kit/make_placeholder_assets.py            # перерисовать всё (assets/, skins/night/, Resources/)
    python3 scripts/kit/make_placeholder_assets.py --only assets/hud

Нужны Pillow (с webp) и ffmpeg (mp3). Результат детерминирован: одно имя — одна картинка.
Всё, что рисует этот скрипт, — public domain (CC0), см. LICENSE-assets.md.
"""
import argparse
import colorsys
import hashlib
import json
import math
import os
import random
import struct
import subprocess
import tempfile
import wave
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[2]
MANIFEST = ROOT / "assets" / "placeholder_manifest.json"
TITLE = "HORDE ENGINE"


def seed(name):
    return int(hashlib.sha1(name.encode()).hexdigest()[:8], 16)


def hue_of(name):
    return (seed(name) % 360) / 360


def rgb(h, s, v, a=255):
    r, g, b = colorsys.hsv_to_rgb(h % 1, s, v)
    return (int(r * 255), int(g * 255), int(b * 255), a)


def font(size):
    for path in ("/System/Library/Fonts/Menlo.ttc", "/System/Library/Fonts/Supplemental/Courier New Bold.ttf",
                 "/usr/share/fonts/truetype/dejavu/DejaVuSansMono-Bold.ttf"):
        if os.path.exists(path):
            return ImageFont.truetype(path, size)
    return ImageFont.load_default()


def centered_text(d, box, text, size, fill):
    f = font(max(6, int(size)))
    l, t, r, b = d.textbbox((0, 0), text, font=f)
    x0, y0, x1, y1 = box
    d.text(((x0 + x1 - (r - l)) / 2 - l, (y0 + y1 - (b - t)) / 2 - t), text, font=f, fill=fill)


def frame_index(stem):
    digits = "".join(c for c in stem if c.isdigit())
    return int(digits[-3:]) if digits else 0


# MARK: Картинки по видам

def figure(im, key, stem, night):
    """Персонаж: тело, голова, глаза; номер кадра качает фигуру; смерть — фигура ложится и бледнеет"""
    w, h = im.size
    d = ImageDraw.Draw(im)
    hue = hue_of(key.split("/")[1] if "/" in key else key)
    i = frame_index(stem)
    dying = "death" in key
    attack = "attack" in key or "skill" in key
    bob = math.sin(i * 1.1) * h * 0.03
    fade = max(60, 255 - i * 18) if dying else 255
    body = rgb(hue, 0.55, 0.75, fade)
    dark = rgb(hue, 0.6, 0.35, fade)
    cx, cy = w / 2, h * 0.55 + bob
    bw, bh = w * 0.34, h * 0.36
    if dying:
        bw, bh = bw * (1 + i * 0.08), bh * max(0.25, 1 - i * 0.12)
        cy = h * 0.7
    d.ellipse((cx - bw / 2, cy - bh / 2, cx + bw / 2, cy + bh / 2), fill=body, outline=dark, width=max(1, w // 40))
    hr = min(w, h) * 0.13
    hy = cy - bh / 2 - hr * 0.6
    d.ellipse((cx - hr, hy - hr, cx + hr, hy + hr), fill=body, outline=dark, width=max(1, w // 40))
    e = hr * 0.25
    for dx in (-hr * 0.4, hr * 0.4):
        d.ellipse((cx + dx - e, hy - e, cx + dx + e, hy + e), fill=(255, 255, 255, fade))
    if attack:
        ang = -0.8 + (i % 6) * 0.35
        x1, y1 = cx + math.cos(ang) * w * 0.4, cy + math.sin(ang) * h * 0.4
        d.line((cx, cy, x1, y1), fill=rgb(0.1, 0.2, 0.9, fade), width=max(2, w // 20))


def burst(im, key, stem, night):
    """Эффект: кольца, растут и тают по кадрам"""
    w, h = im.size
    d = ImageDraw.Draw(im)
    hue = hue_of(key.split("/")[1] if "/" in key else key)
    i = frame_index(stem)
    t = min(1, (i + 1) / 10)
    r = min(w, h) / 2 * (0.3 + 0.65 * t)
    a = int(230 * (1 - t * 0.7))
    for k in range(3):
        rr = r * (1 - k * 0.28)
        d.ellipse((w / 2 - rr, h / 2 - rr, w / 2 + rr, h / 2 + rr), outline=rgb(hue, 0.6, 1, a), width=max(1, int(min(w, h) / 24)))
    rr = r * 0.2
    d.ellipse((w / 2 - rr, h / 2 - rr, w / 2 + rr, h / 2 + rr), fill=rgb(hue, 0.3, 1, a))


def block(im, key, stem, night):
    """Препятствие или предмет на земле: камень-многоугольник"""
    w, h = im.size
    d = ImageDraw.Draw(im)
    rnd = random.Random(seed(key.rsplit("/", 1)[0] if "obstacles_anim" in key else key))
    hue = hue_of(key)
    i = frame_index(stem) if "obstacles_anim" in key else 0
    pts = []
    for k in range(7):
        ang = k / 7 * math.tau + rnd.uniform(-0.2, 0.2)
        rad = rnd.uniform(0.78, 0.95)
        pts.append((w / 2 + math.cos(ang) * w / 2 * rad, h / 2 + math.sin(ang) * h / 2 * rad))
    pulse = 0.55 + 0.1 * math.sin(i * 0.7)
    d.polygon(pts, fill=rgb(hue, 0.35, pulse), outline=rgb(hue, 0.4, 0.25), width=max(1, w // 30))


INK = (255, 255, 255, 255)


def cloud(d, w, h):
    for x, y, r in ((0.36, 0.42, 0.13), (0.52, 0.36, 0.17), (0.66, 0.44, 0.12)):
        d.ellipse(((x - r) * w, (y - r) * h, (x + r) * w, (y + r) * h), fill=INK)
    d.rounded_rectangle((0.24 * w, 0.42 * h, 0.78 * w, 0.56 * h), radius=int(0.07 * h), fill=INK)


def rain_sign(d, w, h):
    cloud(d, w, h)
    for x in (0.34, 0.5, 0.66):
        d.line((x * w, 0.64 * h, (x - 0.06) * w, 0.8 * h), fill=(150, 210, 255, 255), width=max(2, w // 18))


def fog_sign(d, w, h):
    for i, (a, b) in enumerate(((0.26, 0.66), (0.34, 0.76), (0.22, 0.6), (0.36, 0.74))):
        y = (0.32 + i * 0.13) * h
        d.line((a * w, y, b * w, y), fill=INK, width=max(2, w // 16))


def snow_sign(d, w, h):
    for k in range(3):
        a = k * math.pi / 3 + math.pi / 6
        dx, dy = math.cos(a) * w * 0.28, math.sin(a) * h * 0.28
        d.line((w / 2 - dx, h / 2 - dy, w / 2 + dx, h / 2 + dy), fill=INK, width=max(2, w // 18))


def moon_sign(d, w, h):
    r = 0.27
    pts = [(0.5 + r * math.cos(t), 0.5 + r * math.sin(t)) for t in [math.radians(a) for a in range(50, 311, 10)]]
    inner = [(0.62 + 0.2 * math.cos(t), 0.5 + 0.21 * math.sin(t)) for t in [math.radians(a) for a in range(290, 69, -10)]]
    d.polygon([(x * w, y * h) for x, y in pts + inner], fill=(255, 235, 160, 255))


OUTLINE = (45, 32, 28, 255)


def shapes(d, w, h, items):
    """Рисунок из простых фигур: (вид, точки в долях стороны, цвет)"""
    line = max(2, w // 40)
    for kind, box, fill in items:
        pts = [(x * w, y * h) for x, y in zip(box[::2], box[1::2])]
        flat = tuple(c for p in pts for c in p)
        if kind == "oval":
            d.ellipse(flat, fill=fill, outline=OUTLINE, width=line)
        elif kind == "box":
            d.rounded_rectangle(flat, radius=w // 24, fill=fill, outline=OUTLINE, width=line)
        elif kind == "poly":
            d.polygon(pts, fill=fill, outline=OUTLINE, width=line)
        else:
            d.line(flat, fill=fill, width=line * 2)


WOOD, STONE, STEEL, GOLD, SLIME = (150, 98, 56, 255), (140, 138, 150, 255), (92, 96, 112, 255), (255, 205, 70, 255), (120, 200, 90, 255)


def well_sign(d, w, h):
    shapes(d, w, h, [("line", (0.24, 0.58, 0.24, 0.28), WOOD), ("line", (0.76, 0.58, 0.76, 0.28), WOOD), ("poly", (0.12, 0.32, 0.5, 0.08, 0.88, 0.32), (190, 80, 60, 255)),
                     ("line", (0.5, 0.3, 0.5, 0.55), OUTLINE), ("box", (0.16, 0.56, 0.84, 0.92), STONE), ("oval", (0.2, 0.5, 0.8, 0.68), (70, 130, 200, 255))])


def cart_sign(d, w, h):
    shapes(d, w, h, [("box", (0.24, 0.2, 0.5, 0.54), GOLD), ("box", (0.48, 0.14, 0.74, 0.54), GOLD), ("poly", (0.08, 0.5, 0.92, 0.5, 0.82, 0.74, 0.18, 0.74), WOOD),
                     ("oval", (0.16, 0.62, 0.42, 0.92), STEEL), ("oval", (0.58, 0.62, 0.84, 0.92), STEEL)])


def nest_sign(d, w, h):
    shapes(d, w, h, [("oval", (0.06, 0.42, 0.94, 0.94), SLIME), ("oval", (0.16, 0.2, 0.52, 0.66), SLIME), ("oval", (0.46, 0.1, 0.86, 0.64), SLIME),
                     ("oval", (0.34, 0.54, 0.66, 0.8), (40, 60, 40, 255))])


def chest_sign(d, w, h):
    shapes(d, w, h, [("box", (0.08, 0.2, 0.92, 0.56), WOOD), ("box", (0.08, 0.46, 0.92, 0.88), WOOD), ("line", (0.1, 0.24, 0.9, 0.86), STEEL),
                     ("line", (0.9, 0.24, 0.1, 0.86), STEEL), ("oval", (0.38, 0.4, 0.62, 0.66), GOLD)])


def trader_sign(d, w, h):
    shapes(d, w, h, [("box", (0.3, 0.46, 0.7, 0.94), (235, 215, 180, 255)), ("poly", (0.06, 0.5, 0.2, 0.22, 0.5, 0.08, 0.8, 0.22, 0.94, 0.5), (200, 60, 60, 255)),
                     ("oval", (0.28, 0.24, 0.42, 0.36), INK), ("oval", (0.56, 0.2, 0.72, 0.34), INK), ("oval", (0.38, 0.58, 0.44, 0.66), OUTLINE),
                     ("oval", (0.56, 0.58, 0.62, 0.66), OUTLINE)])


def wall_sign(d, w, h):
    rows = [(0.1, (0.06, 0.42, 0.7, 0.94)), (0.37, (0.06, 0.28, 0.6, 0.94)), (0.64, (0.06, 0.42, 0.7, 0.94))]
    shapes(d, w, h, [("box", (a, y, b, y + 0.27), STONE) for y, xs in rows for a, b in zip(xs, xs[1:])] + [("line", (0.52, 0.12, 0.44, 0.4, 0.56, 0.62, 0.48, 0.9), OUTLINE)])


def hole_sign(d, w, h):
    shapes(d, w, h, [("oval", (0.04, 0.3, 0.96, 0.94), WOOD), ("oval", (0.18, 0.42, 0.82, 0.84), (18, 14, 16, 255)), ("line", (0.4, 0.2, 0.4, 0.66), GOLD),
                     ("line", (0.6, 0.2, 0.6, 0.66), GOLD), ("line", (0.4, 0.32, 0.6, 0.32), GOLD), ("line", (0.4, 0.48, 0.6, 0.48), GOLD)])


def rope_sign(d, w, h):
    shapes(d, w, h, [("poly", (0.2, 0.02, 0.8, 0.02, 0.94, 0.92, 0.06, 0.92), (255, 240, 170, 110)), ("oval", (0.24, 0.8, 0.76, 0.96), STONE),
                     ("line", (0.5, 0.02, 0.46, 0.3, 0.54, 0.6, 0.5, 0.86), WOOD), ("oval", (0.4, 0.26, 0.54, 0.38), WOOD), ("oval", (0.46, 0.54, 0.6, 0.66), WOOD)])


def root_sign(d, w, h):
    shapes(d, w, h, [("oval", (0.0, 0.16, 0.5, 0.86), (84, 58, 44, 255)), ("oval", (0.46, 0.1, 1.0, 0.8), (98, 68, 50, 255)), ("oval", (0.2, 0.4, 0.8, 1.0), (72, 50, 40, 255)),
                     ("line", (0.1, 0.3, 0.36, 0.6, 0.3, 0.9), WOOD), ("line", (0.9, 0.24, 0.62, 0.5, 0.74, 0.86), WOOD)])


def pup_sign(d, w, h):
    fur = (176, 122, 74, 255)
    shapes(d, w, h, [("line", (0.14, 0.5, 0.06, 0.28), fur), ("oval", (0.1, 0.42, 0.66, 0.78), fur), ("box", (0.16, 0.7, 0.26, 0.94), fur), ("box", (0.48, 0.7, 0.58, 0.94), fur),
                     ("oval", (0.52, 0.2, 0.9, 0.58), fur), ("poly", (0.56, 0.3, 0.52, 0.06, 0.7, 0.22), SLIME), ("oval", (0.84, 0.38, 0.96, 0.5), OUTLINE), ("oval", (0.7, 0.3, 0.78, 0.38), OUTLINE)])


def firefly_sign(d, w, h):
    shapes(d, w, h, [("oval", (0.02, 0.34, 0.44, 0.84), (255, 220, 90, 255)), ("oval", (0.3, 0.36, 0.72, 0.74), (90, 70, 60, 255)), ("oval", (0.6, 0.3, 0.94, 0.66), (120, 84, 64, 255)),
                     ("oval", (0.24, 0.06, 0.48, 0.46), (220, 240, 255, 200)), ("oval", (0.46, 0.04, 0.7, 0.42), (220, 240, 255, 200)), ("oval", (0.76, 0.4, 0.86, 0.5), INK)])


def kettle_sign(d, w, h):
    shapes(d, w, h, [("line", (0.5, 0.24, 0.5, 0.08), OUTLINE), ("oval", (0.12, 0.02, 0.88, 0.12), STEEL), ("poly", (0.7, 0.62, 0.98, 0.32, 0.98, 0.44, 0.8, 0.76), GOLD),
                     ("oval", (0.16, 0.26, 0.82, 0.9), (214, 150, 70, 255)), ("oval", (0.5, 0.44, 0.7, 0.64), (170, 230, 255, 255)), ("line", (0.14, 0.4, 0.04, 0.58, 0.16, 0.76), STEEL)])


# Значки, которым мало буквы: рядом стоят несколько похожих
PICTOGRAMS = {"weather_rain": rain_sign, "weather_fog": fog_sign, "weather_snow": snow_sign, "time_night": moon_sign,
              "task_well": well_sign, "task_cart": cart_sign, "task_nest": nest_sign, "task_trader": trader_sign, "task_burrow": hole_sign}
# Предметы и гости встреч (`encounters/`): игрок должен узнать их с первого взгляда
ENCOUNTERS = {"well": well_sign, "honey_cart": cart_sign, "slime_nest": nest_sign, "sealed_chest": chest_sign,
              "mushroom_trader": trader_sign, "old_wall": wall_sign, "burrow_hole": hole_sign, "ladder_down": hole_sign,
              "rope_up": rope_sign, "root_wall": root_sign}


COMPANIONS = {"root_pup": pup_sign, "firefly": firefly_sign, "kettle_drone": kettle_sign}


def companion(im, key, stem, night):
    w, h = im.size
    COMPANIONS.get(stem, pup_sign)(ImageDraw.Draw(im), w, h)


def encounter(im, key, stem, night):
    w, h = im.size
    ENCOUNTERS.get(stem, chest_sign)(ImageDraw.Draw(im), w, h)


def icon(im, key, stem, night):
    """Иконка: плашка с рамкой и буквой"""
    w, h = im.size
    d = ImageDraw.Draw(im)
    hue = hue_of(key)
    m = max(1, min(w, h) // 14)
    rad = min(w, h) // 5
    d.rounded_rectangle((m, m, w - m - 1, h - m - 1), radius=rad, fill=rgb(hue, 0.5, 0.55), outline=rgb(hue, 0.3, 0.95), width=max(1, m))
    if stem in PICTOGRAMS:
        PICTOGRAMS[stem](d, w, h)
        return
    letter = stem.replace("hd_", "").replace("spec_", "").replace("perk_", "")[:1].upper() or "?"
    centered_text(d, (0, 0, w, h), letter, min(w, h) * 0.5, (255, 255, 255, 255))


def weapon(im, key, stem, night):
    """Оружие: рукоять и ударная часть по длине картинки"""
    w, h = im.size
    d = ImageDraw.Draw(im)
    hue = hue_of(key)
    d.rounded_rectangle((w * 0.04, h * 0.42, w * 0.6, h * 0.58), radius=h // 10, fill=rgb(0.08, 0.5, 0.45))
    d.rounded_rectangle((w * 0.55, h * 0.2, w * 0.96, h * 0.8), radius=h // 6, fill=rgb(hue, 0.35, 0.85), outline=rgb(hue, 0.4, 0.3), width=max(1, h // 16))


def panel(im, key, stem, night):
    """Рамка интерфейса: панель на всю картинку"""
    w, h = im.size
    d = ImageDraw.Draw(im)
    base = 0.6 if night else 0.08
    m = max(1, min(w, h) // 16)
    d.rounded_rectangle((0, 0, w - 1, h - 1), radius=min(w, h) // 6, fill=rgb(base, 0.25, 0.22, 235), outline=rgb(base, 0.2, 0.75), width=m)


def ground(im, key, stem, night):
    """Фон уровня: плитка двух тонов и крапинки"""
    w, h = im.size
    d = ImageDraw.Draw(im)
    hue = hue_of(key)
    rnd = random.Random(seed(key))
    cell = 64
    for y in range(0, h, cell):
        for x in range(0, w, cell):
            v = 0.32 if (x // cell + y // cell) % 2 else 0.36
            d.rectangle((x, y, x + cell, y + cell), fill=rgb(hue, 0.3, v))
    for _ in range(w * h // 900):
        x, y = rnd.randrange(w), rnd.randrange(h)
        d.rectangle((x, y, x + 2, y + 2), fill=rgb(hue, 0.25, rnd.uniform(0.2, 0.5)))


def screen(im, key, stem, night):
    """Фон меню, обложка, иконка приложения: градиент и надпись"""
    w, h = im.size
    d = ImageDraw.Draw(im)
    top, bottom = ((0.62, 0.5, 0.35), (0.65, 0.6, 0.08)) if night else ((0.08, 0.45, 0.35), (0.02, 0.5, 0.08))
    for y in range(h):
        t = y / max(1, h - 1)
        d.line((0, y, w, y), fill=rgb(top[0], top[1], top[2] + (bottom[2] - top[2]) * t))
    if "icon" in key:
        centered_text(d, (0, 0, w, h), "H", h * 0.6, (255, 230, 150, 255))
    elif "flash" in key:
        d.rectangle((0, 0, w, h), fill=(255, 255, 255, 40))
    else:
        centered_text(d, (0, h * 0.04, w, h * 0.22), TITLE, min(w / 12, h * 0.1), (255, 230, 150, 255))


def painter(path):
    parts = path.split("/")
    top = parts[1] if parts[0] in ("assets",) or parts[:2] == ["skins", "night"] else parts[0]
    if parts[:2] == ["skins", "night"]:
        top = parts[2]
    stem = Path(path).stem
    if path.startswith("Resources/") or stem.startswith("icon"):
        return screen
    if top in ("characters", "enemies") or stem.startswith("player"):
        return figure
    if top == "effects":
        return burst
    if top in ("obstacles", "obstacles_anim", "props"):
        return block
    if top == "encounters":
        return encounter
    if top == "companions":
        return companion
    if top == "weapons":
        return weapon
    if top == "backgrounds":
        return ground
    if top == "main_menu" and ("background" in stem or stem.endswith("_bg") or "_bg_" in stem or "flash" in stem):
        return screen
    if top in ("hud", "main_menu"):
        return panel
    if stem == "cover" or top == "cover.webp":
        return screen
    return icon


def draw_image(path, spec):
    night = path.startswith("skins/night")
    im = Image.new("RGBA", (spec["w"], spec["h"]), (0, 0, 0, 0))
    paint = painter(path)
    if spec.get("opaque") and paint not in (ground, screen):
        paint = screen if "main_menu" in path or path.endswith("cover.webp") else ground
    paint(im, path.split("/", 1)[1] if path.startswith("assets/") else path, Path(path).stem, night)
    out = ROOT / path
    out.parent.mkdir(parents=True, exist_ok=True)
    if path.endswith(".png"):
        im.convert("RGB" if spec.get("opaque") else "RGBA").save(out)
    else:
        im.save(out, "WEBP", lossless=True, quality=80, method=4)


# MARK: Звуки

SR = 22050


def synth(name, seconds):
    rnd = random.Random(seed(name))
    n = max(1, int(SR * seconds))
    s = []
    f0 = 220 + seed(name) % 440
    for k in range(n):
        t = k / SR
        env = math.exp(-t * 6 / max(0.2, seconds))
        if any(x in name for x in ("shot", "explosion", "hurt")):
            v = rnd.uniform(-1, 1) * env
        elif any(x in name for x in ("roar", "death")):
            v = math.sin(math.tau * (90 - 40 * t / seconds) * t) * env + rnd.uniform(-0.2, 0.2) * env
        else:
            v = math.sin(math.tau * f0 * (1 + t) * t) * env
        s.append(v * 0.6)
    return s


def music(name, seconds):
    """Петля: арпеджио по четырём аккордам. <трек>_tense и <трек>_peak — слои по накалу боя в том же ладу и темпе:
    бас-пульс и дробь, играют вместе с самим треком"""
    track, _, layer = name.rpartition("_")
    if layer in ("tense", "peak"):
        return music_layer(track, layer, seconds)
    base = 110 * (1 + seed(name) % 3 / 4)
    chords = [(0, 4, 7), (5, 9, 12), (7, 11, 14), (3, 7, 10)]
    n = int(SR * seconds)
    s = []
    step = 0.18
    for k in range(n):
        t = k / SR
        bar = int(t / (step * 12)) % 4
        note = chords[bar][int(t / step) % 3]
        f = base * 2 ** (note / 12) * 2
        local = (t % step) / step
        v = 0.25 * math.sin(math.tau * f * t) * (1 - local) + 0.15 * math.sin(math.tau * base * 2 ** (chords[bar][0] / 12) * t)
        s.append(v)
    return s


def music_layer(track, layer, seconds):
    base = 110 * (1 + seed(track) % 3 / 4)
    roots = [0, 5, 7, 3]
    rnd = random.Random(seed(track + layer))
    step = 0.18
    s = []
    for k in range(int(SR * seconds)):
        t = k / SR
        root = base * 2 ** (roots[int(t / (step * 12)) % 4] / 12)
        if layer == "tense":
            local = (t % (step * 2)) / (step * 2)
            s.append(0.35 * math.sin(math.tau * root / 2 * t) * math.exp(-5 * local))
        else:
            local = (t % step) / step
            s.append(0.22 * rnd.uniform(-1, 1) * math.exp(-14 * local) + 0.12 * math.sin(math.tau * root * 4 * t) * (1 - local))
    return s


def write_wav(path, samples):
    with wave.open(str(path), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(b"".join(struct.pack("<h", int(max(-1, min(1, v)) * 32000)) for v in samples))


def draw_sound(path, spec):
    out = ROOT / path
    out.parent.mkdir(parents=True, exist_ok=True)
    stem = Path(path).stem
    is_music = "/music/" in path
    seconds = min(spec["seconds"], 30.0) if is_music else min(max(spec["seconds"], 0.1), 2.0)
    samples = music(stem, seconds) if is_music else synth(stem, seconds)
    if path.endswith(".wav"):
        write_wav(out, samples)
        return
    with tempfile.TemporaryDirectory() as tmp:
        wav = Path(tmp) / "a.wav"
        write_wav(wav, samples)
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", str(wav), "-codec:a", "libmp3lame", "-b:a", "96k", str(out)], check=True)


def derived(path):
    """icon.icns / icon.ico — из icon.png рядом"""
    out = ROOT / path
    src = out.with_name("icon.png")
    if path.endswith((".icns", ".ico")) and src.exists():
        Image.open(src).convert("RGBA").save(out)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--only", help="префикс пути: перерисовать только его")
    a = ap.parse_args()
    manifest = json.loads(MANIFEST.read_text())
    later = []
    for path, spec in sorted(manifest.items()):
        if a.only and not path.startswith(a.only):
            continue
        if "w" in spec:
            draw_image(path, spec)
        elif "seconds" in spec:
            draw_sound(path, spec)
        elif spec.get("derived"):
            later.append(path)
    for path in later:
        derived(path)
    print(f"готово: {len(manifest) if not a.only else 'часть'} файлов по {MANIFEST.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
