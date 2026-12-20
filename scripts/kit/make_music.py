#!/usr/bin/env python3
"""Трек из Gemini (art/music/raw/*.mp3 или ролик с дорожкой) → музыка игры skins/<скин>/music/<имя>.mp3.

Как у треков первой игры на движке: MP3 128 кбит/с, 44,1 кГц, стерео, громкость −14 LUFS, пик −1 dBTP.
Тишина в начале и конце срезается; в начале — 30 мс нарастания, в конце — 1,5 с затухания: MusicManager крутит трек
по кругу (numberOfLoops = -1), и место склейки без этого щёлкает.

  python3 engine/scripts/kit/make_music.py art/music/raw/menu_theme_a.mp3 menu_theme [--skin <id>]
Запуск из корня игры; скин — --skin, иначе GAME_SKIN, иначе единственная папка в skins/.
Имена треков движка: menu_theme, main_game_theme, boss_theme.
"""
import json
import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(os.environ.get("GAME_ROOT", ".")).resolve()
TARGET = dict(I=-14.0, TP=-1.0, LRA=11.0)


def run(*args: str) -> str:
    return subprocess.run(args, check=True, capture_output=True, text=True).stderr


def duration(path: Path) -> float:
    out = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", str(path)],
                         check=True, capture_output=True, text=True).stdout
    return float(out)


def main(src: Path, name: str, skin: str) -> None:
    out = ROOT / "skins" / skin / "music" / f"{name}.mp3"
    out.parent.mkdir(parents=True, exist_ok=True)
    wav = out.with_suffix(".trim.wav")
    # Срезать тишину с обоих концов (порог −50 дБ): areverse дважды — тот же фильтр для конца
    trim = ("silenceremove=start_periods=1:start_threshold=-50dB,areverse,"
            "silenceremove=start_periods=1:start_threshold=-50dB,areverse")
    run("ffmpeg", "-y", "-hide_banner", "-i", str(src), "-vn", "-ac", "2", "-ar", "44100", "-af", trim, str(wav))
    length = duration(wav)
    target = ":".join(f"{k}={v}" for k, v in TARGET.items())
    # Первый проход loudnorm — замер, второй — точная нормировка по нему
    report = run("ffmpeg", "-hide_banner", "-i", str(wav), "-af", f"loudnorm={target}:print_format=json", "-f", "null", "-")
    m = json.loads(report[report.rindex("{"):report.rindex("}") + 1])
    norm = (f"loudnorm={target}:measured_I={m['input_i']}:measured_TP={m['input_tp']}:measured_LRA={m['input_lra']}"
            f":measured_thresh={m['input_thresh']}:offset={m['target_offset']}:linear=true")
    fades = f"afade=t=in:d=0.03,afade=t=out:st={length - 1.5:.2f}:d=1.5"
    run("ffmpeg", "-y", "-hide_banner", "-i", str(wav), "-af", f"{norm},{fades},aresample=44100",
        "-c:a", "libmp3lame", "-b:a", "128k", "-ar", "44100", "-ac", "2", "-map_metadata", "-1", str(out))
    wav.unlink()
    check = run("ffmpeg", "-hide_banner", "-i", str(out), "-af", "loudnorm=print_format=summary", "-f", "null", "-")
    lufs = [l.strip() for l in check.splitlines() if "Input Integrated" in l or "Input True Peak" in l]
    print(out, f"{duration(out):.1f} s", *lufs)


def default_skin() -> str:
    if os.environ.get("GAME_SKIN"):
        return os.environ["GAME_SKIN"]
    skins = [p.name for p in (ROOT / "skins").iterdir() if p.is_dir()] if (ROOT / "skins").is_dir() else []
    if len(skins) != 1:
        sys.exit(f"укажите --skin (папки в skins/: {skins})")
    return skins[0]


if __name__ == "__main__":
    args = sys.argv[1:]
    skin = args[args.index("--skin") + 1] if "--skin" in args else default_skin()
    main(Path(args[0]), args[1], skin)
