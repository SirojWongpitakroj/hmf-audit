#!/usr/bin/env python3
"""Figures of Experiments 1, 2A and 2B from the runs of reproduce.sh.

    python paper_figures.py exp1  <output dir>    expects hmf/, blas/, tree/
    python paper_figures.py exp2a <output dir>    expects achp/, k16/, k4/
    python paper_figures.py exp2b <output dir>    expects exp2_localization/exp2b/results/

Each writes one PNG and a CSV of the plotted values into <output dir>. Points
are p50 with a whisker to p95. Experiment 3's figure is written by
postprocess.py exp3.
"""
import csv
import sys
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt

# series name -> (legend label, colour, marker)
STYLE = {
    "HMF-Audit": ("HMF-Audit", "#2a78d6", "o"),
    "BLAS": ("BLAS", "#1baf7a", "^"),
    "DHT-backed": ("DHT-backed", "#eb6834", "s"),
    "EVSEB": ("EVSEB", "#eda100", "D"),
    "ACHP": ("HMF-Audit ACHP", "#2a78d6", "o"),
    "K16": ("HMF-Audit fixed-depth (k = 16)", "#eb6834", "s"),
    "K4": ("HMF-Audit fixed-depth (k = 4)", "#1baf7a", "^"),
}


def read(path):
    if not Path(path).is_file():
        sys.exit(f"error: missing {path}")
    with open(path, newline="", encoding="utf-8") as source:
        return list(csv.DictReader(source))


def plot(out, name, title, panels, xlabel, ylabel):
    """panels: [(panel title, {series: {x: (p50, p95)}})]"""
    figure, axes = plt.subplots(1, len(panels), figsize=(13.6, 5.8), sharey=True)
    table = [["panel", "series", "x", "p50_ms", "p95_ms"]]
    for axis, (panel, series) in zip(axes, panels):
        ticks = sorted({x for points in series.values() for x in points})
        for key, points in series.items():
            label, colour, marker = STYLE[key]
            xs = sorted(points)
            medians = [points[x][0] for x in xs]
            upper = [max(points[x][1] - points[x][0], 0.0) for x in xs]
            axis.errorbar(xs, medians, yerr=[[0.0] * len(xs), upper], color=colour, marker=marker,
                          label=label, linewidth=2.5, capsize=3)
            table += [[panel, label, x, points[x][0], points[x][1]] for x in xs]
        axis.set_xscale("log", base=2)
        axis.set_yscale("log")
        axis.set_xticks(ticks)
        axis.set_xticklabels([str(x) for x in ticks])
        axis.minorticks_off()
        axis.set_title(panel)
        axis.set_xlabel(xlabel)
        axis.grid(True, which="major", alpha=0.25)
    axes[0].set_ylabel(ylabel)
    axes[0].legend(loc="upper left")
    figure.suptitle(title)
    figure.tight_layout()
    figure.savefig(out / f"{name}.png", dpi=170)
    plt.close(figure)
    with open(out / f"{name}.csv", "w", newline="", encoding="utf-8") as destination:
        csv.writer(destination).writerows(table)
    print(f"figure: {out / (name + '.png')}")


def latency_points(rows, system, distribution):
    return {int(r["requested_count_q"]): (float(r["p50_ms"]), float(r["p95_ms"]))
            for r in rows if r["system"] == system and r["query_distribution"] == distribution}


def by_distribution(series_sources):
    """series_sources: [(series name, system in the CSV, rows)]"""
    panels = []
    for distribution in ("clustered", "scattered"):
        series = {name: latency_points(rows, system, distribution) for name, system, rows in series_sources}
        panels.append((f"{distribution.capitalize()} queries", {k: v for k, v in series.items() if v}))
    return panels


def exp1(out):
    summary = "exp1_verification/latency_summary.csv"
    hmf, blas, tree = (read(out / part / summary) for part in ("hmf", "blas", "tree"))
    sources = [("HMF-Audit", "HMF-Audit", hmf), ("BLAS", "BLAS", blas),
               ("DHT-backed", "DHT-backed", tree), ("EVSEB", "EVSEB", tree)]
    plot(out, "verification_latency", "Verification latency (Experiment 1)", by_distribution(sources),
         "Requested records, q", "Verification latency (ms)")


def exp2a(out):
    summary = "exp2_localization/latency_summary.csv"
    achp, k16, k4 = (read(out / part / summary) for part in ("achp", "k16", "k4"))
    sources = [("ACHP", "HMF-Audit", achp), ("K16", "HMF-Audit", k16), ("K4", "HMF-Audit", k4),
               ("EVSEB", "EVSEB", achp)]
    plot(out, "exp2a", "Tamper localization latency (Experiment 2A)", by_distribution(sources),
         "Requested records, q", "Localization latency (ms)")


def exp2b(out):
    results = out / "exp2_localization" / "exp2b" / "results"
    rows = read(results / "summary.csv")
    if (results / "evseb_summary.csv").is_file():
        rows += read(results / "evseb_summary.csv")
    names = {"ACHP": "ACHP", "K16": "FIXED_K16", "K4": "FIXED_K4", "EVSEB": "EVSEB"}
    panels = []
    for locality, panel in (("clustered", "Clustered corruption (one segment)"),
                            ("scattered", "Scattered corruption (max spread)")):
        series = {}
        for key, algorithm in names.items():
            # m = 1 is one shared case ("common") and appears in both panels.
            series[key] = {int(r["corruption_count"]): (float(r["p50_latency_ms"]), float(r["p95_latency_ms"]))
                           for r in rows if r["algorithm"] == algorithm and r["p50_latency_ms"]
                           and r["corruption_locality"] in (locality, "common")}
        panels.append((panel, {k: v for k, v in series.items() if v}))
    plot(out, "exp2b", "Localization latency by corruption count (Experiment 2B)", panels,
         "Corrupted records, m", "Localization latency (ms)")


if __name__ == "__main__":
    commands = {"exp1": exp1, "exp2a": exp2a, "exp2b": exp2b}
    if len(sys.argv) != 3 or sys.argv[1] not in commands:
        sys.exit(__doc__)
    commands[sys.argv[1]](Path(sys.argv[2]).resolve())
