#!/usr/bin/env bash
# EXPERIMENT (see README.md): every script, one Julia process at a time.
set -uo pipefail
cd "$(dirname "$0")/../.."
export OPENBLAS_NUM_THREADS=1 MKL_NUM_THREADS=1
run() {
    julia --project=benchmark --startup-file=no --threads=1 \
        "benchmark/composite/$1.jl" "${@:3}" \
        > "benchmark/composite/results/$2.txt" 2>&1
}
run fixed_cost fixed_cost
run stepwise stepwise
run device device
run ad ad_mooncake mooncake
run ad ad_enzyme enzyme
run ad ad_forwarddiff forwarddiff
