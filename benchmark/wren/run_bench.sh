#!/usr/bin/env bash
# Three rounds of fresh processes. Each round runs every model as CR, as
# hand loops and as CR again (the A/A pair), in an order that rotates
# between rounds.
set -euo pipefail
cd "$(dirname "$0")"
rm -f results/raw.tsv
orders=("cr hand cr2" "hand cr2 cr" "cr2 cr hand")
for round in 1 2 3; do
    for model in renewal strata tvdelay; do
        for label in ${orders[$((round - 1))]}; do
            version=${label%2}
            julia --project=. --threads=1 bench.jl \
                "$model" "$version" "$label" "$round"
        done
    done
done
