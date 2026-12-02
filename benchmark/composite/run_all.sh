#!/usr/bin/env bash
# EXPERIMENT (see README.md): every script, one Julia process at a time.
set -uo pipefail
cd "$(dirname "$0")/../.."
export OPENBLAS_NUM_THREADS=1 MKL_NUM_THREADS=1
run() {
    julia --project=benchmark --startup-file=no --threads=1 \
        "benchmark/composite/$1.jl" "${@:2}" \
        > "benchmark/composite/results/${3:-$1}.txt" 2>&1
}
run fixed_cost
run stepwise
run device
run ad mooncake ad_mooncake
run ad enzyme ad_enzyme
run ad forwarddiff ad_forwarddiff
