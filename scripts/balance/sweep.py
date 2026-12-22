#!/usr/bin/env python3
"""Массовый прогон баланса: сотни коротких забегов бота без отрисовки и отчёт, какое оружие, усиления и классы
выбиваются из ряда. Забеги идут внутри тестов (`BalanceSweepTests`), минута игры — около секунды.

  python3 scripts/balance/sweep.py --device <UDID> [--device <UDID> …]            # демо-игра движка
  python3 scripts/balance/sweep.py --project ../my-game --scheme MyGame --device <UDID> --runs 8 --waves 1,10,20
  python3 scripts/balance/sweep.py --report results.jsonl                          # только отчёт по готовым данным

Случаи делятся поровну между симуляторами (--device можно повторить; больше двух сразу — нагрузка на Mac).
Прокачка по стартовой волне: --upgrades '{"10": {"ballistics": 5, "vitality": 5}}'. Своё оружие для проверки усилений:
--weapon <id>. Свой тест у игры: файл Tests/BalanceSweepTests.swift движка — в её тестовой цели.

Как читать: «сила» — во сколько раз случай лучше середины своей группы (для усилений — лучше забега без них) по
нанесённому урону и пройденным волнам; «урон по герою» — сколько здоровья он теряет за минуту. Бот не человек: числа
годятся для сравнения между собой, а не как прогноз, до какой волны дойдёт игрок."""
import argparse
import json
import math
import os
import statistics as st
import subprocess
import sys
import tempfile
from collections import defaultdict
from pathlib import Path


def sh(cmd, **kw):
    return subprocess.run(cmd, check=False, text=True, capture_output=True, **kw)


def run(a) -> Path:
    project = Path(a.project).resolve()
    work = Path(a.work or tempfile.mkdtemp(prefix="sweep-"))
    work.mkdir(parents=True, exist_ok=True)
    derived = work / "derived"
    if not a.no_build:
        if (project / "project.yml").exists():
            sh(["xcodegen", "generate", "-q"], cwd=project)
        built = sh(["xcodebuild", "build-for-testing", "-scheme", a.scheme, "-destination", "generic/platform=iOS Simulator",
                    "ARCHS=arm64", "-derivedDataPath", str(derived)], cwd=project)
        if built.returncode:
            sys.exit("Сборка не удалась:\n" + "\n".join(l for l in built.stdout.splitlines() if "error:" in l)[:3000])
    plans = sorted((derived / "Build/Products").glob("*.xctestrun"), key=os.path.getmtime)
    if not plans:
        sys.exit(f"Нет сборки тестов в {derived}")
    config = {"groups": a.groups.split(","), "runs": a.runs, "seconds": a.seconds,
              "waves": [int(w) for w in a.waves.split(",")], "upgrades": json.loads(a.upgrades),
              "only": [x for x in a.only.split(",") if x], "shards": len(a.device)}
    if a.weapon:
        config["weapon"] = a.weapon
    jobs = []
    for i, device in enumerate(a.device):
        part = work / f"part{i}.jsonl"
        part.unlink(missing_ok=True)
        env = dict(os.environ, TEST_RUNNER_SWEEP=json.dumps(config | {"shard": i}), TEST_RUNNER_SWEEP_OUT=str(part))
        log = open(work / f"part{i}.log", "w")
        jobs.append((part, subprocess.Popen(
            ["xcodebuild", "test-without-building", "-xctestrun", str(plans[-1]), "-destination", f"id={device}",
             f"-only-testing:{a.tests}/BalanceSweepTests/testSweep"], env=env, stdout=log, stderr=subprocess.STDOUT)))
    out = work / "results.jsonl"
    failed = False
    with open(out, "w") as f:
        for part, job in jobs:
            failed |= job.wait() != 0
            if part.exists():
                f.write(part.read_text())
    if failed:
        print(f"ВНИМАНИЕ: часть прогона упала, отчёт — по сделанному (журналы: {work})", file=sys.stderr)
    return out


def mean_ci(values):
    """Среднее и полуширина 95% разброса среднего (по Стьюденту для малых выборок)"""
    m = st.fmean(values)
    n = len(values)
    if n < 2:
        return m, math.inf
    t = {2: 12.7, 3: 4.3, 4: 3.18, 5: 2.78, 6: 2.57, 7: 2.45, 8: 2.36, 9: 2.31, 10: 2.26}.get(n, 2.1 if n < 25 else 2.0)
    return m, t * st.stdev(values) / math.sqrt(n)


def score(r):
    """Сила забега: урон в секунду на полный срок (погибший раньше — потерял время) × пройденное"""
    span = max(r["seconds"], 1)
    return r["dealt"] / span, r["progress"], r["taken"] / max(r["maxHP"], 1) / span * 60 * 100


def report(path: Path, seconds_hint=None) -> str:
    rows = [json.loads(l) for l in path.read_text().splitlines() if l.strip()]
    if not rows:
        sys.exit("Нет ни одного забега")
    groups = defaultdict(lambda: defaultdict(list))
    for r in rows:
        t = r["test"]
        groups[(t["group"], t["wave"])][t["id"]].append(r)
    names = {"weapons": "Оружие", "perks": "Усиления (полный набор против забега без них)", "classes": "Классы",
             "world": "Погода и время суток (против ясного дня)", "encounters": "Встречи волны",
             "companions": "Спутники на первом и последнем уровне (против забега без них)",
             "weekly": "Забеги недели (герой, стволы и враги каждой недели)"}
    out = ["# Прогон баланса", "", f"Забегов: {len(rows)}. Бот один и тот же; сравнивайте строки между собой.", ""]
    flags = []
    for (group, wave), cases in sorted(groups.items()):
        if group == "encounters":
            out += [f"## Встречи волны — волна {wave}", "", "| id | выполнено | провалено | не сыграно | секунд | теряет HP | гибель |", "|---|---|---|---|---|---|---|"]
            for cid, rs in sorted(cases.items()):
                share = lambda what: sum(r.get("outcome") == what for r in rs) / len(rs) * 100
                out.append(f"| `{cid}` | {share('won'):.0f}% | {share('lost'):.0f}% | {share(None):.0f}% | {st.fmean(r['seconds'] for r in rs):.0f} | "
                           f"{st.fmean(r['taken'] / max(r['maxHP'], 1) for r in rs) * 100:.0f}% | {sum(r['died'] for r in rs) / len(rs) * 100:.0f}% |")
                if len(rs) >= 5 and (share("won") < 35 or share("won") > 97):
                    flags.append(f"- Встречи, волна {wave}: `{cid}` — {'почти не выполнить' if share('won') < 35 else 'не проиграть'} ({share('won'):.0f}%)")
            out.append("")
            continue
        base_id = {"perks": "control", "classes": "none", "world": "clear", "companions": "none"}.get(group)
        stats = {}
        full = max(r["seconds"] for rs in cases.values() for r in rs)
        for cid, rs in cases.items():
            # Пройденное погибшим раньше срока остаётся как есть: смерть и есть потеря
            power = [r["progress"] for r in rs]
            stats[cid] = dict(power=mean_ci(power), dps=st.fmean(score(r)[0] for r in rs), hurt=st.fmean(score(r)[2] for r in rs),
                              coins=st.fmean(r.get("coins", 0) / max(r["seconds"], 1) * 60 for r in rs),
                              died=sum(r["died"] for r in rs) / len(rs), n=len(rs))
        ref = stats[base_id]["power"][0] if base_id in stats else st.median(s["power"][0] for s in stats.values())
        ref_dps = stats[base_id]["dps"] if base_id in stats else st.median(s["dps"] for s in stats.values())
        ref_ci = stats[base_id]["power"][1] if base_id in stats else 0
        out += [f"## {names.get(group, group)} — старт с волны {wave}, до {full:.0f} с", "",
                "| id | волн пройдено | сила | урон/с | теряет HP/мин | монет/мин | гибель | вывод |", "|---|---|---|---|---|---|---|---|"]
        top = max(s["power"][0] for s in stats.values())
        if sum(s["power"][0] >= top * 0.97 for s in stats.values()) > len(stats) * 0.4:
            out.insert(-2, "Многие упёрлись в темп выхода врагов: чтобы увидеть разницу между сильными, поднимите волну или срок.")
            out.insert(-2, "")
        for cid, s in sorted(stats.items(), key=lambda kv: -kv[1]["power"][0]):
            m, ci = s["power"]
            ratio = m / ref if ref else math.nan
            noise = math.hypot(ci, ref_ci)
            verdict = ""
            if cid == base_id:
                verdict = "точка отсчёта"
            elif s["n"] >= 3 and ref:
                clear = abs(m - ref) > noise
                if clear and ratio >= 1.35:
                    verdict = "сильно выше"
                elif clear and ratio <= 0.7:
                    verdict = "сильно ниже"
                elif group in ("perks", "world") and not clear and abs(s["dps"] / ref_dps - 1) < 0.05 and abs(s["hurt"] - stats[base_id]["hurt"]) < 5:
                    verdict = "эффекта не видно"
            if verdict and cid != base_id:
                flags.append(f"- {names.get(group, group).split(' (')[0]}, волна {wave}: `{cid}` — {verdict} (×{ratio:.2f})")
            out.append(f"| `{cid}` | {m:.2f}" + ("" if math.isinf(ci) else f" ± {ci:.2f}") + f" | ×{ratio:.2f} | {s['dps']:.1f} | "
                       f"{s['hurt']:.0f}% | {s['coins']:.0f} | {s['died'] * 100:.0f}% | {verdict} |")
        out.append("")
    head = ["## Что бросается в глаза", ""] + (flags or ["Ничего: разброс внутри групп в пределах погрешности."]) + [""]
    return "\n".join(out[:4] + head + out[4:]) + "\n"


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--project", default=str(Path(__file__).resolve().parents[2]))
    p.add_argument("--scheme", default="HordeEngine")
    p.add_argument("--tests", help="тестовая цель (по умолчанию <scheme>Tests)")
    p.add_argument("--device", action="append", default=[], help="UDID симулятора; можно несколько")
    p.add_argument("--runs", type=int, default=4)
    p.add_argument("--seconds", type=float, default=150)
    p.add_argument("--waves", default="1,10")
    p.add_argument("--groups", default="weapons,perks,classes", help="ещё есть world — погода и время суток, encounters — задачи волны, companions — спутники, weekly — забеги этой и 11 следующих недель (волны — свои)")
    p.add_argument("--only", default="", help="только эти id, через запятую")
    p.add_argument("--weapon", help="оружие для проверки усилений и классов")
    p.add_argument("--upgrades", default="{}")
    p.add_argument("--work", help="папка сборки и данных (по умолчанию временная)")
    p.add_argument("--no-build", action="store_true", help="сборка в --work уже есть")
    p.add_argument("--out", help="куда записать отчёт .md (по умолчанию — на экран)")
    p.add_argument("--report", help="готовый results.jsonl: только отчёт")
    a = p.parse_args()
    a.tests = a.tests or a.scheme + "Tests"
    if a.report:
        path = Path(a.report)
    else:
        if not a.device:
            p.error("нужен --device <UDID симулятора> (xcrun simctl list devices booted)")
        path = run(a)
    text = report(path)
    if a.out:
        Path(a.out).write_text(text)
        print(f"Отчёт: {a.out}\nДанные: {path}")
    else:
        print(text)


if __name__ == "__main__":
    main()
