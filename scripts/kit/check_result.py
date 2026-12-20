"""Проверка скачанной генерации: не референс ли это (Gemini показывает приложенный референс картинкой
в сообщении, и дочерний агент дважды забрал его вместо ответа).
  python3 scripts/check_result.py <результат> <референс>...
Код 0 — результат свой; 1 — почти совпадает с одним из референсов (печатает, с каким).

Сравнение — в цвете и только по рисунку (пиксели не цвета фона-маджента хотя бы в одной из картинок): листы на
одном фоне по яркости почти равны, и прежняя проверка в оттенках серого браковала настоящие ответы (20.12.2026:
лист оружия и правка волка). Копия референса даёт ~0, свой рисунок — десятки."""
import os
import sys

import numpy as np
from PIL import Image


def small(path: str) -> np.ndarray:
    return np.asarray(Image.open(path).convert("RGB").resize((256, 128), Image.BILINEAR), dtype=float)


def art_mask(a: np.ndarray) -> np.ndarray:
    r, g, b = a[..., 0], a[..., 1], a[..., 2]
    magenta = (r > 200) & (b > 200) & (g < 80)
    return ~magenta


out = small(sys.argv[1])
limit = float(os.environ.get("SAME_DIFF", 4))
for ref in sys.argv[2:]:
    r = small(ref)
    mask = art_mask(out) | art_mask(r)
    diff = np.abs(out - r)[mask].mean() if mask.any() else 0.0
    if diff < limit:
        print(f"SAME {ref} diff={diff:.1f}")
        sys.exit(1)
sys.exit(0)
