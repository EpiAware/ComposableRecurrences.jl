#!/usr/bin/env bash
# Regenerates everything in `results/`: the primal and gradient checks, the
# timing rounds, the Reactant checks, the compile checks and the Wren
# reproducers. The primal and gradient checks stop the script on failure.
# The Reactant checks report the hand-loop failures in their logs instead.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p results
julia --project=. check_primal.jl > results/check_primal.log 2>&1
julia --project=. ad_check.jl > results/ad_check.log 2>&1
./run_bench.sh > results/bench.log 2>&1
julia --project=. reactant_check.jl > results/reactant.log 2>&1
julia --project=. reactant_check.jl ka > results/reactant_ka.log 2>&1
: > results/compile_check.log
for m in renewal strata tvdelay; do
    for v in cr hand; do
        echo "== $m $v" >> results/compile_check.log
        julia --project=. --threads=1 compile_check.jl "$m" "$v" \
            2>&1 | grep -v "^\[ Info: Loop" >> results/compile_check.log
    done
done
julia --project=. repro/nb_nan.jl 2>&1 | grep -v Info > results/nb_nan.log
julia --project=. repro/batch_fallback.jl 2>&1 |
    grep -E "^(enzyme|reactant):|Info" | cut -c1-220 \
    > results/batch_fallback.log
