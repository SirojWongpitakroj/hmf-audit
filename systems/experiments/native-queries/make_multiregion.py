#!/usr/bin/env python3
"""Build HMF-Audit batches that span several regions from per-region query files.

    python make_multiregion.py <out_dir> <R0.json> <R1.json> [<R2.json> <R3.json>]

The inputs are find_queries.py outputs for different regions of one dataset. Batch
(shape, q_total, set) is the union of each region's (shape, q_total/regions, set)
query: its ALL ranges, tagged with their region, proved by one HPP proof. "clustered"
therefore means clustered inside each region. <out_dir> receives R0_queries.json,
the name the benchmark reads. Cells a region lacks are skipped and reported.
"""
import json
import sys
from pathlib import Path

# Batch sizes the post-processor accepts and the paper plots; other totals are left out.
SIZES = (64, 256, 1024, 4096)



def ranges_of(entry):
    if entry.get("ranges"):
        return [dict(part, region=part.get("region") or entry["region"]) for part in entry["ranges"]]
    return [{"region": entry["region"], "tenant": entry["tenant"], "service": entry["service"],
             "log_type": entry["log_type"], "time_range": entry["time_range"], "returns": entry["q"]}]


def main():
    if len(sys.argv) < 4:
        sys.exit(__doc__)
    out = Path(sys.argv[1])
    files = [json.loads(Path(p).read_text(encoding="utf-8")) for p in sys.argv[2:]]
    cells = [{(e["shape"], e["q"], e["set"]): e for e in f["queries"]
              if e["scheme"] == "HMF-Audit" and not e.get("note")} for f in files]
    regions = [f["region"] for f in files]
    if len(set(regions)) != len(regions):
        sys.exit(f"each input must be a different region, got {regions}")
    queries = []
    for key in sorted(cells[0]):
        if not all(key in c for c in cells[1:]):
            print(f"skipped {key}: not present in every region", file=sys.stderr)
            continue
        shape, per_region, number = key
        if per_region * len(cells) not in SIZES:
            continue
        parts = [c[key] for c in cells]
        ordinals = sorted(o for part in parts for o in part["record_ordinals"])
        queries.append({"scheme": "HMF-Audit", "region": regions[0], "shape": shape,
                        "q": per_region * len(parts), "set": number, "returns": len(ordinals),
                        "ranges": [r for part in parts for r in ranges_of(part)],
                        "record_ordinals": ordinals})
    if not queries:
        sys.exit("no cell is present in every region")
    out.mkdir(parents=True, exist_ok=True)
    (out / "R0_queries.json").write_text(
        json.dumps(dict(files[0], regions=regions, queries=queries), indent=1) + "\n", encoding="utf-8")
    print(f"wrote {len(queries)} batches over {', '.join(regions)} to {out}")


if __name__ == "__main__":
    main()
