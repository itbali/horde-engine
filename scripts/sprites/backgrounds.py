#!/usr/bin/env python3
"""Фоны биомов из картинок Gemini: бесшовность, пиксельная сетка, яркость под игру.

  python3 -I scripts/sprites/backgrounds.py all          # все фоны с подобранными настройками (SETTINGS)
  python3 -I scripts/sprites/backgrounds.py ruins [исходник] [--light 1.2] [--contrast 0.75] [--out файл]

1. Бесшовность (ph-memory 59333b): смешиваем с копией, сдвинутой на половину, по каждой оси отдельно —
   маска 1 в центре, 0 у краёв (smoothstep): у краёв картинка заменяется серединой копии, а у копии
   края уже стыкуются, потому что это бывшая середина.
2. Пиксельная сетка (алмаз ai-pixel-art-true-grid): клетка = медиана своей внутренней части,
   `cells` клеток на сторону. Сохраняется клетка в пиксель (512 px): игра растягивает её без сглаживания
   на плитку 800 pt — пиксель фона 1,56 pt, как у старых фонов (1024 px на 400 pt, пиксель 4 px).
3. Палитра: `colors` цветов на весь фон — пиксель-арт, а не шум JPEG.
4. Яркость и контраст — к старому фону того же биома (`light` — доля его средней яркости):
   герой и зомби должны читаться на фоне так же, как раньше.
Результат — assets/backgrounds/bg_<биом>.webp (lossless), исходники Gemini и старые фоны — art/backgrounds.
"""
import argparse
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
ART = ROOT / "art/backgrounds"
OUT = ROOT / "assets/backgrounds"
SIZE = 1024


def smoothstep(x: np.ndarray) -> np.ndarray:
    return x * x * (3 - 2 * x)


def seamless(img: np.ndarray, band: float = 0.5) -> np.ndarray:
    """Бесшовность по X, потом по Y. band — доля половины стороны, где идёт переход."""
    out = img.astype(np.float32)
    for axis in (1, 0):
        n = out.shape[axis]
        shifted = np.roll(out, n // 2, axis=axis)
        # Расстояние до ближайшего края, 0…1 (1 — центр)
        t = 1 - np.abs(np.arange(n) - (n - 1) / 2) / ((n - 1) / 2)
        mask = smoothstep(np.clip(t / band, 0, 1))
        shape = [1, 1, 1]
        shape[axis] = n
        mask = mask.reshape(shape)
        out = out * mask + shifted * (1 - mask)
    return out


def seam_error(img: np.ndarray) -> float:
    """Средний скачок на стыке плиток против среднего скачка между соседними столбцами внутри."""
    a = img.astype(np.float32)
    inner = np.abs(np.diff(a, axis=1)).mean() + np.abs(np.diff(a, axis=0)).mean()
    seam = np.abs(a[:, 0] - a[:, -1]).mean() + np.abs(a[0] - a[-1]).mean()
    return seam / inner


def pixel_cells(img: np.ndarray, cells: int) -> np.ndarray:
    h, w, _ = img.shape
    step = w / cells
    out = np.zeros((cells, cells, 3), np.float32)
    margin = max(0, int(step * 0.2))
    for r in range(cells):
        y0, y1 = int(round(r * step)), int(round((r + 1) * step))
        for c in range(cells):
            x0, x1 = int(round(c * step)), int(round((c + 1) * step))
            block = img[y0 + margin:max(y0 + margin + 1, y1 - margin), x0 + margin:max(x0 + margin + 1, x1 - margin)]
            out[r, c] = np.median(block.reshape(-1, 3), 0)
    return out


def luminance(a: np.ndarray) -> np.ndarray:
    return a[..., 0] * 0.299 + a[..., 1] * 0.587 + a[..., 2] * 0.114


def match_light(img: np.ndarray, reference: np.ndarray, light: float, contrast: float) -> np.ndarray:
    """Средняя яркость — `light` от образца, разброс — `contrast` от образца (цвета сохраняют оттенок)."""
    lum, ref = luminance(img), luminance(reference)
    target_mean, target_std = ref.mean() * light, ref.std() * contrast
    new_lum = (lum - lum.mean()) / max(lum.std(), 1e-3) * target_std + target_mean
    scale = (new_lum / np.maximum(lum, 1))[..., None]
    return np.clip(img * scale, 0, 255)


# Как собраны фоны в игре (17.12.2026): исходник art/backgrounds/<биом>_gemini_v1.jpg, яркость и разброс —
# от старого фона биома (у фонов задания дня старого нет — от старых руин). Подобрано по снимкам в игре:
# у завода и плоти старые фоны почти чёрные — светлее; у вулкана исходник пятнистый — разброс ниже.
RUINS = "old/bg_ruins.webp"
SETTINGS = {
    "ruins": {}, "laboratory": {}, "swamp": {}, "graveyard": {}, "hive": {},
    "horde": {"light": 1.2},
    "factory": {"light": 1.6},
    "flesh": {"light": 1.3},
    "volcano": {"contrast": 0.55},
    "crystal": {"contrast": 1.0},
    "daily_survive": {"reference": RUINS, "light": 2.3, "contrast": 1.0},
    "daily_kill": {"reference": RUINS, "light": 1.9, "contrast": 1.0},
    "daily_elites": {"reference": RUINS, "light": 1.15, "contrast": 1.0},
    "daily_boss": {"reference": RUINS, "light": 1.0, "contrast": 1.0},
}


def build(biome: str, source: Path, out: Path, cells: int = 512, light: float = 1.0, contrast: float = 0.75,
          colors: int = 48, band: float = 0.3, reference: str | None = None) -> None:
    src = np.asarray(Image.open(source).convert("RGB").resize((SIZE, SIZE), Image.LANCZOS)).astype(np.float32)
    tiled = seamless(src, band)
    ref = np.asarray(Image.open(ART / (reference or f"old/bg_{biome}.webp")).convert("RGB")).astype(np.float32)
    lit = match_light(tiled, ref, light, contrast)
    small = Image.fromarray(pixel_cells(lit, cells).round().astype(np.uint8))
    small = small.quantize(colors=colors, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE).convert("RGB")
    # Клетка в пиксель: игра рисует такой фон без сглаживания на плитке 800 pt (BackgroundManager)
    small.save(out, lossless=True)
    print(f"{biome}: стык {seam_error(src):.2f} → {seam_error(tiled):.2f}, {cells} клеток, {colors} цветов → "
          f"{out.relative_to(ROOT) if out.is_relative_to(ROOT) else out}")


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("biome", help="биом или all — все фоны из SETTINGS")
    p.add_argument("source", nargs="?", help="исходник (по умолчанию art/backgrounds/<биом>_gemini_v1.jpg)")
    p.add_argument("--cells", type=int)
    p.add_argument("--light", type=float, help="средняя яркость — доля образца")
    p.add_argument("--contrast", type=float, help="разброс яркости — доля образца")
    p.add_argument("--colors", type=int)
    p.add_argument("--band", type=float)
    p.add_argument("--reference", help="образец яркости в art/backgrounds (по умолчанию old/bg_<биом>.webp)")
    p.add_argument("--out", help="куда положить webp (по умолчанию assets/backgrounds/bg_<биом>.webp)")
    args = p.parse_args()
    for biome in SETTINGS if args.biome == "all" else [args.biome]:
        options = dict(SETTINGS.get(biome, {}))
        options.update({k: v for k in ("cells", "light", "contrast", "colors", "band", "reference")
                        if (v := getattr(args, k)) is not None})
        source = ROOT / args.source if args.source else ART / f"{biome}_gemini_v1.jpg"
        out = Path(args.out) if args.out else OUT / f"bg_{biome}.webp"
        build(biome, source, out, **options)


if __name__ == "__main__":
    main()
