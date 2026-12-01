#!/usr/bin/env bash
# Runs the gradient checks, then the timing rounds, logging to `results/`.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p results
julia --project=. ad_check.jl > results/ad_check.log 2>&1
./run_bench.sh > results/bench.log 2>&1
