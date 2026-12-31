#!/usr/bin/env python3
"""Summarise the robustness replay of Experiment 2B.

    python summarize_robustness.py <raw.csv>

For every algorithm: how many cases read exactly what default ACHP reads
(partitions, nodes and rounds), the mean of each over all cases, and whether any
case was wrong. Counts only; the replay's latencies mean nothing.
"""
import csv
import sys
from collections import defaultdict
from pathlib import Path

KEY = ("query_id", "corruption_count", "corruption_locality", "repetition")
COUNTS = ("partition_reads", "nodes_retrieved", "retrieval_rounds")


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    path = Path(sys.argv[1])
    with path.open(newline="", encoding="utf-8") as source:
        rows = list(csv.DictReader(source))
    by_algorithm = defaultdict(dict)
    wrong = defaultdict(int)
    for row in rows:
        name = row["algorithm"]
        by_algorithm[name][tuple(row[k] for k in KEY)] = tuple(float(row[c]) for c in COUNTS)
        wrong[name] += row["correct"] != "true"
    base = by_algorithm.get("ACHP", {})
    out = [["algorithm", "cases", "same_as_achp", "mean_partition_reads", "mean_nodes", "mean_rounds", "wrong_cases"]]
    for name, cases in by_algorithm.items():
        same = sum(base.get(key) == value for key, value in cases.items())
        means = [sum(v[i] for v in cases.values()) / len(cases) for i in range(len(COUNTS))]
        out.append([name, len(cases), same, *(f"{m:.2f}" for m in means), wrong[name]])
    with path.with_name("robustness.csv").open("w", newline="", encoding="utf-8") as sink:
        csv.writer(sink).writerows(out)
    for line in out:
        print("  ".join(f"{str(cell):<20}" for cell in line).rstrip())


if __name__ == "__main__":
    main()
