#!/usr/bin/env python3
"""Compare an Experiment 2B raw.csv with the counts of the final cloud run.

    python check_exp2b_counts.py <raw.csv>

The corrupted records, partition reads, retrieved nodes and rounds follow from
the layout and the corruption seed, not from the machine, so a reproduction must
match them exactly. Latencies are not compared. Exit 0 when every case matches.
"""
import csv
import sys
from pathlib import Path

EXPECTED = Path(__file__).resolve().parent / "expected" / "exp2b_counts.csv"
KEY = ("algorithm", "query_id", "corruption_count", "corruption_locality", "repetition")


def load(path):
    with open(path, newline="", encoding="utf-8") as source:
        return {tuple(row[k] for k in KEY): row for row in csv.DictReader(source)}


def main():
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    expected, got = load(EXPECTED), load(sys.argv[1])
    # Algorithms the final run did not have (the LEVEL_k baselines) are not compared.
    compared = {key[0] for key in expected}
    got = {key: row for key, row in got.items() if key[0] in compared}
    missing, extra = set(expected) - set(got), set(got) - set(expected)
    different = []
    for key in sorted(set(expected) & set(got)):
        columns = [c for c in expected[key] if c not in KEY and expected[key][c] != got[key].get(c)]
        if columns:
            different.append((key, columns))
    print(f"expected {len(expected)} cases, got {len(got)}: {len(missing)} missing, "
          f"{len(extra)} unexpected, {len(different)} different")
    for key, columns in different[:5]:
        print("  " + "/".join(key) + ": " + ", ".join(
            f"{c} expected {expected[key][c]} got {got[key].get(c)}" for c in columns))
    sys.exit(1 if missing or extra or different else 0)


if __name__ == "__main__":
    main()
