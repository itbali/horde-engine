#!/usr/bin/env python3
"""Готовый трек → три слоя музыки по накалу: сам трек (низ), <имя>_tense (середина), <имя>_peak (верх).

Движок играет их вместе и поднимает слои, когда бой накаляется (Sources/Core/MusicManager.swift). Все слои вместе
звучат как исходный трек: разделение фильтрами Линквица — Райли (ffmpeg acrossover), сумма полос ровная. Настоящие дорожки (барабаны отдельно,
мелодия отдельно) звучат лучше — их кладут под теми же именами: длина и начало у всех трёх обязаны совпадать.

  python3 engine/scripts/kit/make_layers.py skins/<скин>/music/main_game_theme.mp3 [--split 250,2500] [--keep-low 0.35]
Исходник сохраняется в art/music/layers_src/ (или --out), сам файл трека заменяется нижним слоем; повторный запуск берёт исходник.
--keep-low — доля середины и верха, которая остаётся в нижнем слое, чтобы спокойный бой не звучал как из-под воды.
"""
import argparse
import shutil
import subprocess
from pathlib import Path


def run(*args):
    return subprocess.run(args, check=True, capture_output=True, text=True)


def length(path):
    return float(run("ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(path)).stdout)


def split(src: Path, out: Path, name: str, bounds, keep: float, bitrate: str):
    low, high = bounds
    graph = (f"[0:a]acrossover=split={low} {high}:order=4th[l][m][h];"
             f"[m]asplit[m1][m2];[h]asplit[h1][h2];"
             f"[m1]volume={keep}[mk];[h1]volume={keep}[hk];"
             "[l][mk][hk]amix=inputs=3:normalize=0[base];"
             f"[m2]volume={1 - keep}[tense];[h2]volume={1 - keep}[peak]")
    files = {"base": out / f"{name}.mp3", "tense": out / f"{name}_tense.mp3", "peak": out / f"{name}_peak.mp3"}
    args = ["ffmpeg", "-v", "error", "-y", "-i", str(src), "-filter_complex", graph]
    for label, path in files.items():
        args += ["-map", f"[{label}]", "-c:a", "libmp3lame", "-b:a", bitrate, "-map_metadata", "-1", str(path)]
    run(*args)
    seconds = [length(p) for p in files.values()]
    if max(seconds) - min(seconds) > 0.01:
        raise SystemExit(f"слои разной длины: {seconds}")
    for path in files.values():
        print(f"{path}  {length(path):.1f} с  {path.stat().st_size // 1024} КБ")


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("track", type=Path)
    ap.add_argument("--split", default="250,2500", help="границы полос, Гц")
    ap.add_argument("--keep-low", type=float, default=0.35)
    ap.add_argument("--bitrate", default="96k")
    ap.add_argument("--out", type=Path, help="куда хранить исходник")
    a = ap.parse_args()
    folder = a.track.parent
    keep = a.out or folder.parent.parent.parent / "art" / "music" / "layers_src"
    keep.mkdir(parents=True, exist_ok=True)
    original = keep / a.track.name
    if not original.exists():
        shutil.copy2(a.track, original)
    split(original, folder, a.track.stem, [int(x) for x in a.split.split(",")], a.keep_low, a.bitrate)


if __name__ == "__main__":
    main()
