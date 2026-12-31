#!/usr/bin/env bash
# Reproduce one experiment, from the dataset to its figure.
#
#   ./reproduce.sh exp1     verification latency: HMF-Audit, BLAS, DHT-backed, EVSEB
#   ./reproduce.sh exp2a    localization latency by q: ACHP, fixed k=16 and k=4, level 1/4/8/16, EVSEB
#   ./reproduce.sh exp2b    localization latency by corrupted records: ACHP, fixed k=16 and k=4, level 1/4/8/16, EVSEB
#   ./reproduce.sh exp3     HMF-Audit component ablation
#   ./reproduce.sh robustness    ACHP sensitivity (K, p0, cost coefficients), cost-term ablation and
#                                mixed corruption: read counts replayed in memory, no database
#   ./reproduce.sh multiregion   HMF-Audit verification of batches spanning regions R0..R3 (four
#                                regions of one Cassandra, not a geographic deployment)
#
# By default the databases are the local Docker stack; FAIR_CLOUD=1 uses the
# cloud VMs (README.md, "Cloud setup"). The settings are those of the final cloud
# runs: the skewed 10,000,000-record dataset, 4 shards per region, 3 warm-ups and
# 20 repetitions.
#
#   --smoke         a small dataset and few repetitions: checks that the command
#                   runs end to end. Its numbers are not results.
#   --counts-only   exp2b only: replay all cases in memory and compare partition,
#                   node and round counts with the final run (no database)
#   --output DIR    default systems/experiments/results/reproduce/<exp>-<time>
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$ROOT/systems/experiments/scripts/lib.sh"

SKEWED="$SYSTEMS_DIR/fair-results-10m-skewed/spark_skewed_stratified_10000000.jsonl"
SKEWED_SHA256=731a633d74861c294a05edf1916ec36d7b607047f9e044b4e0b320d94dd51424
usage() { sed -n '2,/^set -euo/p' "${BASH_SOURCE[0]}" | sed '$d' | sed 's/^# \{0,1\}//' >&2; }

experiment="${1:-}"
[[ $# -gt 0 ]] && shift
smoke=0 counts_only=0 out=""
while [[ $# -gt 0 ]]; do
    case "$1" in
    --smoke) smoke=1; shift ;;
    --counts-only) counts_only=1; shift ;;
    --output) [[ $# -ge 2 ]] || die "--output needs a value"; out="$2"; shift 2 ;;
    -h | --help) usage; exit 0 ;;
    *) die "unknown option $1 (see --help)" ;;
    esac
done
case "$experiment" in
exp1 | exp2a | exp2b | exp3 | robustness | multiregion) ;;
-h | --help) usage; exit 0 ;;
*) usage; die "name one experiment: exp1, exp2a, exp2b, exp3, robustness or multiregion" ;;
esac
[[ $counts_only -eq 0 || "$experiment" == exp2b ]] || die "--counts-only applies to exp2b"
[[ $counts_only -eq 0 || $smoke -eq 0 ]] || die "--counts-only and --smoke exclude each other"

name="$experiment"
[[ $smoke -eq 0 ]] || name+="-smoke"
[[ $counts_only -eq 0 ]] || name+="-counts"
[[ -n "$out" ]] || out="$EXP_DIR/results/reproduce/$name-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$out"
out="$(cd "$out" && pwd)"

# ---------------------------------------------------------------- preflight
command -v go >/dev/null || die "go is not installed"
find_python
[[ -f "$SYSTEMS_DIR/hmf-audit/internal/localization/achp_bulk.go" ]] ||
    die "systems/hmf-audit lacks the code of the final runs; run: git submodule update --init"
# Settings of the final runs. Anything inherited from the shell would change them.
unset FAIR_QUERY_SET FAIR_BATCHES_FROM_HMF FAIR_ACHP_BULK FAIR_LOCALIZE_STRATEGY FAIR_LOCALIZE_K \
    FAIR_EXP2B_COUNTS FAIR_EXP2B_ALGS FAIR_EXP2B_EVSEB FAIR_EXP2B_SEED FAIR_ABLATION_BATCH_SIZES \
    FAIR_Q_LIST FAIR_SHARDS_PER_REGION FAIR_DHT_MAX_Q FAIR_ACHP_COSTS FAIR_ACHP_PREFETCH FAIR_ACHP_SEGROUNDS FAIR_ACHP_DEPTH FAIR_EXP2B_MIXED
export CGO_ENABLED=0

exp2b_settings() {
    export FAIR_ACHP_BULK=1 FAIR_EXP2B_COUNTS=1,2,4,8,16,32 FAIR_EXP2B_ALGS=ACHP,FIXED_K4,FIXED_K16,LEVEL_1,LEVEL_4,LEVEL_8,LEVEL_16
}

if [[ $counts_only -eq 1 ]]; then
    exp2b_settings
    note "replaying every Exp2B case in memory at the 10M layout (a few minutes, about 2 GB of RAM)"
    (cd "$SYSTEMS_DIR/hmf-audit" && FAIR_EXP2B_REPLAY=1 FAIR_EXP2B_OUT="$(winpath "$out")" \
        FAIR_EXP2B_REGIONS=2500000,2500000,2500000,2500000 FAIR_HMF_SHARDS_PER_REGION=4 \
        FAIR_HMF_SEGMENT_LEAVES="$SEGMENT_LEAVES" \
        go test ./benchmarks/latency -run '^TestExp2BCountsReplay$' -count 1 -timeout 0)
    "$PYTHON" "$(winpath "$EXP_DIR/check_exp2b_counts.py")" "$(winpath "$out/results/raw.csv")"
    exit 0
fi

if [[ "$experiment" == robustness ]]; then
    export FAIR_EXP2B_MIXED=1 FAIR_EXP2B_COUNTS=4,8,16,32
    export FAIR_EXP2B_ALGS=ACHP,LEVEL_16,ACHP_K4,ACHP_K64,ACHP_P0_1E5,ACHP_P0_1E1,ACHP_RTT_X10,ACHP_PARTITION_X10,ACHP_ROW_X100,ACHP_NO_IO,ACHP_NO_NET,ACHP_NO_VER,ACHP_NO_REMAINING
    note "replaying every case at the 10M layout without the bulk shortcut (tens of minutes, about 2 GB of RAM)"
    (cd "$SYSTEMS_DIR/hmf-audit" && FAIR_EXP2B_REPLAY=1 FAIR_EXP2B_OUT="$(winpath "$out")" \
        FAIR_EXP2B_REGIONS=2500000,2500000,2500000,2500000 FAIR_HMF_SHARDS_PER_REGION=4 \
        FAIR_HMF_SEGMENT_LEAVES="$SEGMENT_LEAVES" \
        go test ./benchmarks/latency -run '^TestExp2BCountsReplay$' -count 1 -timeout 0)
    "$PYTHON" "$(winpath "$EXP_DIR/summarize_robustness.py")" "$(winpath "$out/results/raw.csv")"
    exit 0
fi

command -v docker >/dev/null || die "docker is not installed"
docker info >/dev/null 2>&1 || die "the docker daemon is not running"
"$PYTHON" -c 'import matplotlib' >/dev/null 2>&1 ||
    die "python module 'matplotlib' is missing: $PYTHON -m pip install -r requirements.txt"

# ------------------------------------------------------------------ dataset
prepare_uniform() { # prepare_uniform <combined|subset>
    "$PYTHON" "$(winpath "$REPO_DIR/dataset/scripts/prepare_spark_10m.py")" --stop-after "$1"
}

if [[ $smoke -eq 1 ]]; then
    # Exp2B needs 68 segments per query, which 100k records do not have.
    per_region=25000
    [[ "$experiment" == exp2b || "$experiment" == multiregion ]] && per_region=150000
    [[ -f "$SOURCE_DATASET" || -f "$EXP_DIR/datasets/spark_stratified_$((per_region * 4)).jsonl" ]] || prepare_uniform combined
    data=(--per-region "$per_region")
    reps=(--count 3 --warmup 1 --bench-time 50ms)
else
    export FAIR_QUERY_SET=10000000-skewed
    if [[ ! -f "$SKEWED" ]]; then
        [[ -f "$EXISTING_10M_FILE" ]] || prepare_uniform subset
        note "deriving the skewed-tenant dataset from the uniform subset"
        "$PYTHON" "$(winpath "$REPO_DIR/dataset/scripts/retenant_subset.py")" \
            --input "$(winpath "$EXISTING_10M_FILE")" --output "$(winpath "$SKEWED")"
    fi
    note "checking the dataset's SHA-256"
    found="$(sha256_of "$SKEWED")"
    [[ "$found" == "$SKEWED_SHA256" ]] || die "$SKEWED has sha256 $found, expected $SKEWED_SHA256"
    export FAIR_DATASET_FILE="$SKEWED" FAIR_DATASET_SHA256="$found"
    data=(--dataset "$SKEWED")
    reps=(--count 20 --warmup 3 --bench-time 250ms)
fi

run() { # run <experiment script> <output subdirectory> [args...]
    local script="$1" sub="$2"
    shift 2
    bash "$SCRIPTS_DIR/$script" "${data[@]}" --output "$out/$sub" "$@"
}
figure() { "$PYTHON" "$(winpath "$EXP_DIR/paper_figures.py")" "$1" "$(winpath "$out")"; }

# ---------------------------------------------------------------- experiments
case "$experiment" in
exp1)
    run exp1_verification.sh hmf "${reps[@]}" --systems hmf-audit
    # BLAS has its own query set: the same batches expressed as keyword queries.
    (
        [[ $smoke -eq 1 ]] || export FAIR_QUERY_SET=10000000-skewed-attr
        run exp1_verification.sh blas "${reps[@]}" --systems blas
    )
    run exp1_verification.sh tree "${reps[@]}" --systems dht-backed,evseb --records-from-hmf
    figure exp1
    ;;
exp2a)
    export FAIR_ACHP_BULK=1
    run exp2_localization.sh achp "${reps[@]}" --systems hmf-audit,evseb
    for k in 16 4; do
        FAIR_LOCALIZE_STRATEGY=fixed FAIR_LOCALIZE_K=$k run exp2_localization.sh "k$k" "${reps[@]}" --systems hmf-audit
    done
    # Level-by-level fixed depth: k levels of every suspect branch per round.
    for k in 1 4 8 16; do
        FAIR_ACHP_DEPTH=$k run exp2_localization.sh "level$k" "${reps[@]}" --systems hmf-audit
    done
    figure exp2a
    ;;
exp2b)
    exp2b_settings
    export FAIR_EXP2B_EVSEB=1
    # 2B fixes its own protocol (3 warm-ups, 20 repetitions per case).
    bash "$SCRIPTS_DIR/exp2b_localization.sh" "${data[@]}" --output "$out"
    figure exp2b
    if [[ $smoke -eq 0 ]]; then
        "$PYTHON" "$(winpath "$EXP_DIR/check_exp2b_counts.py")" \
            "$(winpath "$out/exp2_localization/exp2b/results/raw.csv")"
    fi
    ;;
exp3)
    export FAIR_ABLATION_BATCH_SIZES=1,16,64,256,1024,4096
    # The 100k query set has no HMF-Audit queries above q = 16.
    [[ $smoke -eq 0 ]] || export FAIR_ABLATION_BATCH_SIZES=1,16
    run exp3_ablation.sh . "${reps[@]}"
    ;;
multiregion)
    # Batches of 4q records: each region's native q-record query, proved together. The query
    # files are generated from the dataset the run uses.
    records=10000000 dataset_file="$SKEWED"
    if [[ $smoke -eq 1 ]]; then
        records=600000
        dataset_file="$EXP_DIR/datasets/spark_stratified_600000.jsonl"
        [[ -f "$dataset_file" ]] || die "run './reproduce.sh exp2b --smoke' once to build $dataset_file"
    fi
    queries="$EXP_DIR/native-queries/multiregion-$records"
    if [[ ! -f "$queries/R0_queries.json" ]]; then
        "$PYTHON" -c 'import numpy' >/dev/null 2>&1 || die "python module 'numpy' is missing"
        mkdir -p "$queries"
        note "generating the per-region queries (parses the whole dataset)"
        "$PYTHON" "$(winpath "$EXP_DIR/native-queries/parse_dataset.py")" \
            "$(winpath "$dataset_file")" "$(winpath "$out/parsed.npz")"
        for region in R0 R1 R2 R3; do
            "$PYTHON" "$(winpath "$EXP_DIR/native-queries/find_queries.py")" \
                "$(winpath "$out/parsed.npz")" "$(winpath "$out/$region.json")" "$region" 4
        done
        "$PYTHON" "$(winpath "$EXP_DIR/native-queries/make_multiregion.py")" "$(winpath "$queries")" \
            "$(winpath "$out/R0.json")" "$(winpath "$out/R1.json")" \
            "$(winpath "$out/R2.json")" "$(winpath "$out/R3.json")"
        sha256_of "$dataset_file" >"$queries/dataset.sha256"
        # Required by the loader; HMF-Audit does not read it.
        echo '{"queries": []}' >"$queries/dht_evseb_queries.json"
        rm -f "$out/parsed.npz"
    fi
    export FAIR_QUERY_SET="multiregion-$records"
    run exp1_verification.sh hmf "${reps[@]}" --systems hmf-audit
    ;;
esac
note "$experiment finished: $out"
