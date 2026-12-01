# Interleaved comparison: HEAD at f1d5fd6 against 7b6a4ee at 7b6a4ee

3 rounds on one machine. Each round runs the base, the candidate and the base again, each in a fresh process, in an order that rotates by round.
A ratio is the candidate's time over the geometric mean of the two base runs, and the median over rounds is shown.
The band is the noise of the two base runs against each other: the larger of the 90th percentile over the target's cells and the cell's own largest.
A cell is faster or slower only when its minimum and its median are both outside their bands and every round agrees.

## Candidate against base

- Enzyme forward: 8 cells, 0 faster, 0 slower, 8 within noise.
- Enzyme reverse: 23 cells, 0 faster, 1 slower, 22 within noise.
- ForwardDiff: 25 cells, 0 faster, 0 slower, 25 within noise.
- Mooncake forward: 25 cells, 0 faster, 0 slower, 25 within noise.
- Mooncake reverse: 27 cells, 0 faster, 0 slower, 27 within noise.
- primal: 18 cells, 0 faster, 0 slower, 18 within noise.

Cells outside their noise band:

| target | case | size | arm | min ratio | band | median ratio | band | rounds (min) | verdict |
|:--|:--|:--|:--|--:|--:|--:|--:|:--|:--|
| Enzyme reverse | overview | T200_L20_S3 | NoAdjoint | 1.39 | ±21% | 1.62 | ±28% | 1.25 1.39 1.50 | **slower** |

<details><summary>Every cell</summary>

| target | case | size | arm | min ratio | band | median ratio | band | rounds (min) | verdict |
|:--|:--|:--|:--|--:|--:|--:|--:|:--|:--|
| Enzyme forward | overview | T200_L20_S3 | NoAdjoint | 1.06 | ±17% | 1.11 | ±13% | 1.02 1.10 | within noise |
| Enzyme forward | overview | T200_L20_S3 | loop | 0.97 | ±17% | 1.07 | ±13% | 1.14 0.83 | within noise |
| Enzyme forward | overview | T200_L20_S3 | rule | 0.99 | ±17% | 1.04 | ±13% | 1.02 0.96 | within noise |
| Enzyme forward | renewal | T200_L20_S1 | NoAdjoint | 1.17 | ±17% | 1.04 | ±13% | 1.20 1.13 | within noise |
| Enzyme forward | renewal | T200_L20_S1 | rule | 1.01 | ±17% | 0.99 | ±13% | 1.05 0.97 | within noise |
| Enzyme forward | strata_mixing | T200_L20_S5 | NoAdjoint | 1.08 | ±18% | 1.15 | ±13% | 1.10 1.07 | within noise |
| Enzyme forward | strata_mixing | T200_L20_S5 | loop | 1.03 | ±17% | 1.17 | ±13% | 0.99 1.08 | within noise |
| Enzyme forward | strata_mixing | T200_L20_S5 | rule | 0.98 | ±17% | 1.00 | ±13% | 0.99 0.98 | within noise |
| Enzyme reverse | bvd_renewal_call | T200_L20_S1 | NoAdjoint | 1.00 | ±21% | 1.00 | ±28% | 0.98 1.00 1.02 | within noise |
| Enzyme reverse | bvd_renewal_call | T200_L20_S1 | loop | 1.15 | ±27% | 1.14 | ±28% | 1.16 1.15 1.06 | within noise |
| Enzyme reverse | bvd_renewal_call | T200_L20_S1 | rule | 0.89 | ±21% | 0.85 | ±28% | 0.85 0.89 0.94 | within noise |
| Enzyme reverse | conv_fixed | T200_L20_S1 | NoAdjoint | 1.00 | ±21% | 0.98 | ±28% | 1.07 1.00 0.98 | within noise |
| Enzyme reverse | conv_fixed | T200_L20_S1 | loop | 1.11 | ±25% | 1.10 | ±28% | 1.11 1.07 1.27 | within noise |
| Enzyme reverse | conv_fixed | T200_L20_S1 | rule | 0.92 | ±21% | 0.93 | ±28% | 0.94 0.92 0.90 | within noise |
| Enzyme reverse | delay_fixed | T200_L20_S1 | NoAdjoint | 1.02 | ±21% | 0.98 | ±28% | 1.05 0.91 1.02 | within noise |
| Enzyme reverse | delay_fixed | T200_L20_S1 | accumulate | 1.00 | ±21% | 1.05 | ±28% | 1.06 0.91 1.00 | within noise |
| Enzyme reverse | delay_fixed | T200_L20_S1 | loop | 1.02 | ±21% | 1.01 | ±28% | 1.03 1.01 1.02 | within noise |
| Enzyme reverse | delay_fixed | T200_L20_S1 | rule | 0.96 | ±21% | 0.97 | ±28% | 0.95 1.05 0.96 | within noise |
| Enzyme reverse | overview | T200_L20_S3 | NoAdjoint | 1.39 | ±21% | 1.62 | ±28% | 1.25 1.39 1.50 | **slower** |
| Enzyme reverse | overview | T200_L20_S3 | loop | 1.02 | ±26% | 1.07 | ±29% | 1.10 1.02 1.01 | within noise |
| Enzyme reverse | overview | T200_L20_S3 | rule | 0.97 | ±21% | 1.00 | ±28% | 0.97 1.05 0.94 | within noise |
| Enzyme reverse | random_walk | T30_L1_S1 | NoAdjoint | 1.01 | ±21% | 0.89 | ±36% | 1.01 1.04 1.01 | within noise |
| Enzyme reverse | random_walk | T30_L1_S1 | accumulate | 0.95 | ±36% | 0.97 | ±28% | 0.84 0.95 1.13 | within noise |
| Enzyme reverse | random_walk | T30_L1_S1 | loop | 0.85 | ±55% | 0.88 | ±28% | 0.85 0.90 0.84 | within noise |
| Enzyme reverse | random_walk | T30_L1_S1 | rule | 0.92 | ±21% | 0.63 | ±67% | 1.02 0.92 0.81 | within noise |
| Enzyme reverse | renewal | T200_L20_S1 | NoAdjoint | 1.04 | ±21% | 1.00 | ±48% | 1.04 1.01 1.12 | within noise |
| Enzyme reverse | renewal | T200_L20_S1 | rule | 0.99 | ±25% | 0.98 | ±28% | 1.03 0.74 0.99 | within noise |
| Enzyme reverse | strata_mixing | T200_L20_S5 | NoAdjoint | 1.12 | ±21% | 1.11 | ±33% | 1.15 0.96 1.12 | within noise |
| Enzyme reverse | strata_mixing | T200_L20_S5 | accumulate | 0.94 | ±21% | 1.00 | ±28% | 0.96 0.84 0.94 | within noise |
| Enzyme reverse | strata_mixing | T200_L20_S5 | loop | 0.91 | ±21% | 0.82 | ±28% | 0.93 0.91 0.88 | within noise |
| Enzyme reverse | strata_mixing | T200_L20_S5 | rule | 1.02 | ±22% | 0.95 | ±28% | 0.98 1.02 1.05 | within noise |
| ForwardDiff | bvd_renewal_call | T200_L20_S1 | NoAdjoint | 0.97 | ±47% | 1.02 | ±24% | 1.42 0.94 0.97 | within noise |
| ForwardDiff | bvd_renewal_call | T200_L20_S1 | loop | 0.98 | ±22% | 0.96 | ±24% | 1.02 0.98 0.92 | within noise |
| ForwardDiff | bvd_renewal_call | T200_L20_S1 | rule | 1.33 | ±54% | 1.06 | ±28% | 1.42 1.07 1.33 | within noise |
| ForwardDiff | conv_fixed | T200_L20_S1 | NoAdjoint | 0.94 | ±22% | 0.85 | ±44% | 0.91 0.99 0.94 | within noise |
| ForwardDiff | conv_fixed | T200_L20_S1 | loop | 0.99 | ±22% | 1.04 | ±24% | 1.10 0.98 0.99 | within noise |
| ForwardDiff | conv_fixed | T200_L20_S1 | rule | 0.96 | ±22% | 0.97 | ±24% | 0.95 0.96 1.01 | within noise |
| ForwardDiff | delay_fixed | T200_L20_S1 | NoAdjoint | 0.92 | ±22% | 1.02 | ±24% | 1.21 0.92 0.85 | within noise |
| ForwardDiff | delay_fixed | T200_L20_S1 | accumulate | 1.11 | ±40% | 1.07 | ±26% | 1.18 0.80 1.11 | within noise |
| ForwardDiff | delay_fixed | T200_L20_S1 | loop | 1.07 | ±22% | 1.07 | ±24% | 1.00 1.14 1.07 | within noise |
| ForwardDiff | delay_fixed | T200_L20_S1 | rule | 1.02 | ±22% | 1.02 | ±34% | 1.02 1.00 1.02 | within noise |
| ForwardDiff | overview | T200_L20_S3 | NoAdjoint | 0.85 | ±22% | 0.84 | ±36% | 1.02 0.77 0.85 | within noise |
| ForwardDiff | overview | T200_L20_S3 | accumulate | 0.88 | ±22% | 0.83 | ±29% | 0.88 0.93 0.84 | within noise |
| ForwardDiff | overview | T200_L20_S3 | copy loop | 0.98 | ±22% | 0.94 | ±24% | 0.98 0.87 1.25 | within noise |
| ForwardDiff | overview | T200_L20_S3 | loop | 0.96 | ±22% | 0.97 | ±24% | 0.96 0.88 0.98 | within noise |
| ForwardDiff | overview | T200_L20_S3 | rule | 0.92 | ±22% | 0.92 | ±24% | 0.95 0.70 0.92 | within noise |
| ForwardDiff | random_walk | T30_L1_S1 | NoAdjoint | 0.99 | ±28% | 1.03 | ±24% | 1.30 0.99 0.94 | within noise |
| ForwardDiff | random_walk | T30_L1_S1 | accumulate | 1.10 | ±22% | 1.10 | ±24% | 1.10 1.01 1.34 | within noise |
| ForwardDiff | random_walk | T30_L1_S1 | loop | 0.93 | ±27% | 0.98 | ±32% | 0.90 0.93 1.34 | within noise |
| ForwardDiff | random_walk | T30_L1_S1 | rule | 0.96 | ±22% | 0.99 | ±24% | 0.95 0.96 1.16 | within noise |
| ForwardDiff | renewal | T200_L20_S1 | NoAdjoint | 1.12 | ±30% | 1.03 | ±24% | 1.16 0.68 1.12 | within noise |
| ForwardDiff | renewal | T200_L20_S1 | rule | 1.12 | ±22% | 1.01 | ±24% | 1.00 1.12 1.15 | within noise |
| ForwardDiff | strata_mixing | T200_L20_S5 | NoAdjoint | 0.92 | ±22% | 0.87 | ±24% | 0.82 0.92 1.04 | within noise |
| ForwardDiff | strata_mixing | T200_L20_S5 | accumulate | 0.86 | ±29% | 0.89 | ±24% | 0.86 0.80 1.07 | within noise |
| ForwardDiff | strata_mixing | T200_L20_S5 | loop | 1.01 | ±22% | 0.98 | ±24% | 1.01 0.98 1.10 | within noise |
| ForwardDiff | strata_mixing | T200_L20_S5 | rule | 0.84 | ±22% | 0.97 | ±24% | 0.96 0.79 0.84 | within noise |
| Mooncake forward | bvd_renewal_call | T200_L20_S1 | NoAdjoint | 1.08 | ±26% | 1.06 | ±22% | 1.01 1.18 1.08 | within noise |
| Mooncake forward | bvd_renewal_call | T200_L20_S1 | loop | 1.00 | ±26% | 1.02 | ±22% | 1.00 0.92 1.03 | within noise |
| Mooncake forward | bvd_renewal_call | T200_L20_S1 | rule | 1.02 | ±59% | 0.99 | ±97% | 1.06 1.02 0.85 | within noise |
| Mooncake forward | conv_fixed | T200_L20_S1 | NoAdjoint | 0.94 | ±26% | 0.99 | ±22% | 0.94 0.91 1.00 | within noise |
| Mooncake forward | conv_fixed | T200_L20_S1 | loop | 1.02 | ±26% | 0.99 | ±22% | 1.02 0.96 1.04 | within noise |
| Mooncake forward | conv_fixed | T200_L20_S1 | rule | 1.01 | ±26% | 1.07 | ±22% | 0.99 1.01 1.07 | within noise |
| Mooncake forward | delay_fixed | T200_L20_S1 | NoAdjoint | 0.93 | ±26% | 0.97 | ±22% | 0.94 0.93 0.87 | within noise |
| Mooncake forward | delay_fixed | T200_L20_S1 | accumulate | 1.00 | ±27% | 1.00 | ±22% | 0.98 1.17 1.00 | within noise |
| Mooncake forward | delay_fixed | T200_L20_S1 | loop | 1.03 | ±26% | 1.01 | ±27% | 0.96 1.03 1.14 | within noise |
| Mooncake forward | delay_fixed | T200_L20_S1 | rule | 0.94 | ±26% | 0.96 | ±22% | 0.93 0.94 0.94 | within noise |
| Mooncake forward | overview | T200_L20_S3 | NoAdjoint | 0.98 | ±26% | 0.96 | ±22% | 0.98 0.85 1.25 | within noise |
| Mooncake forward | overview | T200_L20_S3 | accumulate | 1.03 | ±26% | 0.98 | ±22% | 1.11 1.03 0.97 | within noise |
| Mooncake forward | overview | T200_L20_S3 | copy loop | 1.02 | ±26% | 0.99 | ±22% | 1.23 0.81 1.02 | within noise |
| Mooncake forward | overview | T200_L20_S3 | loop | 0.87 | ±26% | 0.91 | ±24% | 0.86 0.87 0.93 | within noise |
| Mooncake forward | overview | T200_L20_S3 | rule | 1.12 | ±26% | 1.17 | ±22% | 1.12 0.93 1.13 | within noise |
| Mooncake forward | random_walk | T30_L1_S1 | NoAdjoint | 0.98 | ±65% | 0.95 | ±53% | 0.93 0.98 1.31 | within noise |
| Mooncake forward | random_walk | T30_L1_S1 | accumulate | 1.02 | ±26% | 1.04 | ±22% | 1.10 1.02 0.99 | within noise |
| Mooncake forward | random_walk | T30_L1_S1 | loop | 0.97 | ±30% | 0.97 | ±22% | 0.97 0.87 1.08 | within noise |
| Mooncake forward | random_walk | T30_L1_S1 | rule | 1.00 | ±39% | 1.00 | ±29% | 0.94 1.00 1.17 | within noise |
| Mooncake forward | renewal | T200_L20_S1 | NoAdjoint | 0.98 | ±26% | 0.97 | ±22% | 1.03 0.97 0.98 | within noise |
| Mooncake forward | renewal | T200_L20_S1 | rule | 0.92 | ±26% | 1.01 | ±22% | 0.92 0.90 1.16 | within noise |
| Mooncake forward | strata_mixing | T200_L20_S5 | NoAdjoint | 0.99 | ±26% | 0.99 | ±22% | 0.98 0.99 1.04 | within noise |
| Mooncake forward | strata_mixing | T200_L20_S5 | accumulate | 1.06 | ±26% | 1.06 | ±22% | 1.07 0.96 1.06 | within noise |
| Mooncake forward | strata_mixing | T200_L20_S5 | loop | 1.03 | ±44% | 1.03 | ±44% | 1.00 1.03 1.15 | within noise |
| Mooncake forward | strata_mixing | T200_L20_S5 | rule | 0.97 | ±26% | 0.97 | ±24% | 0.97 0.88 1.02 | within noise |
| Mooncake reverse | bvd_renewal_call | T200_L20_S1 | NoAdjoint | 0.92 | ±25% | 0.84 | ±38% | 0.92 1.01 0.89 | within noise |
| Mooncake reverse | bvd_renewal_call | T200_L20_S1 | handrule | 0.98 | ±25% | 0.97 | ±38% | 1.00 0.91 0.98 | within noise |
| Mooncake reverse | bvd_renewal_call | T200_L20_S1 | loop | 0.87 | ±25% | 0.99 | ±38% | 1.01 0.87 0.85 | within noise |
| Mooncake reverse | bvd_renewal_call | T200_L20_S1 | rule | 1.08 | ±25% | 1.03 | ±38% | 1.02 1.10 1.08 | within noise |
| Mooncake reverse | conv_fixed | T200_L20_S1 | NoAdjoint | 0.94 | ±25% | 0.97 | ±39% | 0.94 0.84 1.01 | within noise |
| Mooncake reverse | conv_fixed | T200_L20_S1 | loop | 0.85 | ±46% | 0.85 | ±175% | 0.85 0.83 1.00 | within noise |
| Mooncake reverse | conv_fixed | T200_L20_S1 | rule | 1.11 | ±25% | 1.02 | ±38% | 1.01 1.19 1.11 | within noise |
| Mooncake reverse | delay_fixed | T200_L20_S1 | NoAdjoint | 1.08 | ±32% | 1.05 | ±38% | 1.08 1.03 1.09 | within noise |
| Mooncake reverse | delay_fixed | T200_L20_S1 | accumulate | 0.88 | ±54% | 0.91 | ±44% | 1.02 0.72 0.88 | within noise |
| Mooncake reverse | delay_fixed | T200_L20_S1 | loop | 0.78 | ±29% | 0.79 | ±64% | 0.75 0.91 0.78 | within noise |
| Mooncake reverse | delay_fixed | T200_L20_S1 | rule | 0.97 | ±25% | 0.96 | ±38% | 0.97 1.42 0.88 | within noise |
| Mooncake reverse | overview | T200_L20_S3 | NoAdjoint | 0.99 | ±25% | 0.96 | ±38% | 0.89 1.00 0.99 | within noise |
| Mooncake reverse | overview | T200_L20_S3 | accumulate | 0.91 | ±37% | 0.93 | ±64% | 0.95 0.88 0.91 | within noise |
| Mooncake reverse | overview | T200_L20_S3 | copy loop | 0.86 | ±25% | 0.94 | ±38% | 0.91 0.86 0.85 | within noise |
| Mooncake reverse | overview | T200_L20_S3 | handrule | 0.77 | ±27% | 0.94 | ±38% | 0.77 0.76 1.11 | within noise |
| Mooncake reverse | overview | T200_L20_S3 | loop | 1.06 | ±25% | 1.05 | ±38% | 1.06 1.07 0.93 | within noise |
| Mooncake reverse | overview | T200_L20_S3 | rule | 0.90 | ±25% | 0.81 | ±48% | 0.90 0.87 1.08 | within noise |
| Mooncake reverse | random_walk | T30_L1_S1 | NoAdjoint | 1.00 | ±25% | 0.99 | ±38% | 0.99 1.00 1.11 | within noise |
| Mooncake reverse | random_walk | T30_L1_S1 | accumulate | 1.01 | ±25% | 0.95 | ±38% | 0.95 1.04 1.01 | within noise |
| Mooncake reverse | random_walk | T30_L1_S1 | loop | 1.01 | ±25% | 1.01 | ±38% | 0.90 1.03 1.01 | within noise |
| Mooncake reverse | random_walk | T30_L1_S1 | rule | 1.16 | ±25% | 0.95 | ±38% | 1.16 1.20 0.99 | within noise |
| Mooncake reverse | renewal | T200_L20_S1 | NoAdjoint | 1.07 | ±25% | 1.08 | ±38% | 1.13 1.07 1.03 | within noise |
| Mooncake reverse | renewal | T200_L20_S1 | rule | 0.85 | ±25% | 0.93 | ±38% | 0.85 1.01 0.83 | within noise |
| Mooncake reverse | strata_mixing | T200_L20_S5 | NoAdjoint | 0.97 | ±25% | 0.94 | ±38% | 0.97 0.92 1.01 | within noise |
| Mooncake reverse | strata_mixing | T200_L20_S5 | accumulate | 1.04 | ±25% | 1.11 | ±38% | 1.08 1.04 1.03 | within noise |
| Mooncake reverse | strata_mixing | T200_L20_S5 | loop | 1.04 | ±25% | 1.02 | ±38% | 0.98 1.09 1.04 | within noise |
| Mooncake reverse | strata_mixing | T200_L20_S5 | rule | 1.00 | ±49% | 0.88 | ±38% | 0.81 1.06 1.00 | within noise |
| primal | bvd_renewal_call | T200_L20_S1 | loop | 0.97 | ±19% | 0.96 | ±63% | 1.00 0.97 0.97 | within noise |
| primal | bvd_renewal_call | T200_L20_S1 | rule | 1.01 | ±19% | 0.99 | ±63% | 1.01 1.06 1.00 | within noise |
| primal | conv_fixed | T200_L20_S1 | loop | 1.00 | ±19% | 0.97 | ±63% | 1.00 0.98 1.00 | within noise |
| primal | conv_fixed | T200_L20_S1 | rule | 0.98 | ±67% | 0.98 | ±63% | 0.89 0.98 0.98 | within noise |
| primal | delay_fixed | T200_L20_S1 | accumulate | 1.00 | ±19% | 1.00 | ±63% | 1.02 1.00 0.98 | within noise |
| primal | delay_fixed | T200_L20_S1 | loop | 0.99 | ±19% | 0.99 | ±81% | 0.97 0.99 1.02 | within noise |
| primal | delay_fixed | T200_L20_S1 | rule | 0.94 | ±19% | 1.02 | ±63% | 0.92 0.94 1.48 | within noise |
| primal | overview | T200_L20_S3 | accumulate | 0.98 | ±19% | 1.00 | ±63% | 0.94 1.05 0.98 | within noise |
| primal | overview | T200_L20_S3 | copy loop | 0.97 | ±25% | 0.90 | ±63% | 0.97 0.90 1.10 | within noise |
| primal | overview | T200_L20_S3 | loop | 1.03 | ±19% | 1.04 | ±63% | 1.03 1.04 1.01 | within noise |
| primal | overview | T200_L20_S3 | rule | 0.98 | ±80% | 1.03 | ±93% | 0.98 0.98 0.74 | within noise |
| primal | random_walk | T30_L1_S1 | accumulate | 0.94 | ±21% | 0.75 | ±69% | 0.94 0.91 0.97 | within noise |
| primal | random_walk | T30_L1_S1 | loop | 1.04 | ±19% | 1.19 | ±63% | 0.97 1.14 1.04 | within noise |
| primal | random_walk | T30_L1_S1 | rule | 0.99 | ±19% | 0.58 | ±219% | 1.01 0.99 0.95 | within noise |
| primal | renewal | T200_L20_S1 | rule | 1.00 | ±19% | 1.00 | ±63% | 0.99 1.00 1.00 | within noise |
| primal | strata_mixing | T200_L20_S5 | accumulate | 1.00 | ±19% | 1.03 | ±63% | 0.98 1.00 1.01 | within noise |
| primal | strata_mixing | T200_L20_S5 | loop | 0.99 | ±22% | 0.92 | ±68% | 0.99 1.13 0.92 | within noise |
| primal | strata_mixing | T200_L20_S5 | rule | 1.03 | ±19% | 1.02 | ±63% | 1.06 0.97 1.03 | within noise |

</details>

## The package's rule against the other arms

The ratio is the `rule` arm's time over the named arm's, in the candidate: below one the package is faster.

| target | case | size | against | min ratio | band | median ratio | band | rounds (min) | verdict |
|:--|:--|:--|:--|--:|--:|--:|--:|:--|:--|
| Enzyme forward | bvd_renewal_call | T200_L20_S1 | NoAdjoint | 0.89 | ±17% | 0.99 | ±18% | 0.93 0.84 | within noise |
| Enzyme forward | bvd_renewal_call | T200_L20_S1 | loop | 0.66 | ±17% | 0.73 | ±31% | 0.67 0.65 | **faster** |
| Enzyme forward | delay_fixed | T200_L20_S1 | NoAdjoint | 0.88 | ±17% | 0.85 | ±18% | 0.84 0.91 | within noise |
| Enzyme forward | delay_fixed | T200_L20_S1 | loop | 0.50 | ±17% | 0.51 | ±18% | 0.45 0.55 | **faster** |
| Enzyme forward | overview | T200_L20_S3 | NoAdjoint | 0.88 | ±17% | 0.95 | ±18% | 1.02 0.88 0.80 | within noise |
| Enzyme forward | overview | T200_L20_S3 | loop | 1.30 | ±17% | 1.33 | ±18% | 1.30 1.32 1.03 | **slower** |
| Enzyme forward | renewal | T200_L20_S1 | NoAdjoint | 0.84 | ±17% | 0.91 | ±18% | 0.78 0.84 0.97 | within noise |
| Enzyme forward | strata_mixing | T200_L20_S5 | NoAdjoint | 0.98 | ±17% | 0.94 | ±18% | 0.87 0.99 0.98 | within noise |
| Enzyme forward | strata_mixing | T200_L20_S5 | accumulate | 0.07 | ±17% | 0.08 | ±18% | 0.07 0.07 | **faster** |
| Enzyme forward | strata_mixing | T200_L20_S5 | loop | 1.05 | ±17% | 1.06 | ±21% | 1.05 0.94 1.34 | within noise |
| Enzyme reverse | bvd_renewal_call | T200_L20_S1 | NoAdjoint | 0.74 | ±25% | 0.75 | ±33% | 0.74 0.78 0.74 | **faster** |
| Enzyme reverse | bvd_renewal_call | T200_L20_S1 | loop | 0.50 | ±29% | 0.52 | ±33% | 0.49 0.52 0.50 | **faster** |
| Enzyme reverse | conv_fixed | T200_L20_S1 | NoAdjoint | 0.19 | ±25% | 0.20 | ±33% | 0.19 0.19 0.19 | **faster** |
| Enzyme reverse | conv_fixed | T200_L20_S1 | loop | 0.12 | ±30% | 0.14 | ±33% | 0.12 0.12 0.11 | **faster** |
| Enzyme reverse | delay_fixed | T200_L20_S1 | NoAdjoint | 0.15 | ±25% | 0.16 | ±33% | 0.15 0.17 0.15 | **faster** |
| Enzyme reverse | delay_fixed | T200_L20_S1 | accumulate | 0.05 | ±25% | 0.03 | ±33% | 0.05 0.06 0.05 | **faster** |
| Enzyme reverse | delay_fixed | T200_L20_S1 | loop | 0.03 | ±25% | 0.02 | ±33% | 0.02 0.03 0.03 | **faster** |
| Enzyme reverse | overview | T200_L20_S3 | NoAdjoint | 0.28 | ±39% | 0.23 | ±33% | 0.29 0.28 0.26 | **faster** |
| Enzyme reverse | overview | T200_L20_S3 | loop | 0.45 | ±25% | 0.47 | ±33% | 0.45 0.44 0.48 | **faster** |
| Enzyme reverse | random_walk | T30_L1_S1 | NoAdjoint | 0.71 | ±25% | 0.99 | ±59% | 0.71 0.71 0.72 | within noise |
| Enzyme reverse | random_walk | T30_L1_S1 | accumulate | 0.79 | ±41% | 0.51 | ±74% | 0.79 0.81 0.69 | within noise |
| Enzyme reverse | random_walk | T30_L1_S1 | loop | 0.84 | ±51% | 0.69 | ±97% | 0.84 0.84 0.80 | within noise |
| Enzyme reverse | renewal | T200_L20_S1 | NoAdjoint | 0.58 | ±25% | 0.63 | ±50% | 0.62 0.48 0.58 | **faster** |
| Enzyme reverse | strata_mixing | T200_L20_S5 | NoAdjoint | 0.25 | ±25% | 0.29 | ±33% | 0.25 0.28 0.25 | **faster** |
| Enzyme reverse | strata_mixing | T200_L20_S5 | accumulate | 0.04 | ±25% | 0.04 | ±33% | 0.04 0.04 0.04 | **faster** |
| Enzyme reverse | strata_mixing | T200_L20_S5 | loop | 0.22 | ±25% | 0.26 | ±33% | 0.22 0.24 0.22 | **faster** |
| ForwardDiff | bvd_renewal_call | T200_L20_S1 | NoAdjoint | 1.09 | ±29% | 1.11 | ±30% | 1.07 1.09 1.22 | within noise |
| ForwardDiff | bvd_renewal_call | T200_L20_S1 | loop | 0.39 | ±59% | 0.39 | ±28% | 0.39 0.33 0.39 | **faster** |
| ForwardDiff | conv_fixed | T200_L20_S1 | NoAdjoint | 1.00 | ±29% | 0.95 | ±28% | 1.00 0.90 1.14 | within noise |
| ForwardDiff | conv_fixed | T200_L20_S1 | loop | 0.77 | ±30% | 0.76 | ±29% | 0.74 0.77 0.88 | within noise |
| ForwardDiff | delay_fixed | T200_L20_S1 | NoAdjoint | 1.06 | ±29% | 1.06 | ±33% | 1.00 1.06 1.07 | within noise |
| ForwardDiff | delay_fixed | T200_L20_S1 | accumulate | 0.10 | ±29% | 0.07 | ±28% | 0.10 0.12 0.07 | **faster** |
| ForwardDiff | delay_fixed | T200_L20_S1 | loop | 0.92 | ±29% | 1.04 | ±39% | 1.02 0.91 0.92 | within noise |
| ForwardDiff | overview | T200_L20_S3 | NoAdjoint | 1.04 | ±29% | 1.05 | ±28% | 1.04 0.90 1.08 | within noise |
| ForwardDiff | overview | T200_L20_S3 | accumulate | 0.05 | ±29% | 0.06 | ±28% | 0.06 0.04 0.05 | **faster** |
| ForwardDiff | overview | T200_L20_S3 | copy loop | 0.05 | ±29% | 0.07 | ±32% | 0.06 0.05 0.05 | **faster** |
| ForwardDiff | overview | T200_L20_S3 | loop | 0.41 | ±29% | 0.52 | ±28% | 0.42 0.40 0.41 | **faster** |
| ForwardDiff | random_walk | T30_L1_S1 | NoAdjoint | 0.95 | ±30% | 0.97 | ±28% | 0.73 0.95 1.05 | within noise |
| ForwardDiff | random_walk | T30_L1_S1 | accumulate | 0.44 | ±29% | 0.46 | ±28% | 0.45 0.44 0.36 | **faster** |
| ForwardDiff | random_walk | T30_L1_S1 | loop | 0.62 | ±29% | 0.69 | ±36% | 0.67 0.62 0.47 | **faster** |
| ForwardDiff | renewal | T200_L20_S1 | NoAdjoint | 1.00 | ±46% | 1.00 | ±28% | 0.87 1.30 1.00 | within noise |
| ForwardDiff | strata_mixing | T200_L20_S5 | NoAdjoint | 0.92 | ±29% | 1.08 | ±28% | 1.18 0.92 0.86 | within noise |
| ForwardDiff | strata_mixing | T200_L20_S5 | accumulate | 0.08 | ±31% | 0.09 | ±28% | 0.09 0.08 0.07 | **faster** |
| ForwardDiff | strata_mixing | T200_L20_S5 | loop | 0.33 | ±29% | 0.39 | ±28% | 0.36 0.32 0.33 | **faster** |
| Mooncake forward | bvd_renewal_call | T200_L20_S1 | NoAdjoint | 0.97 | ±81% | 0.97 | ±96% | 0.97 0.95 0.98 | within noise |
| Mooncake forward | bvd_renewal_call | T200_L20_S1 | loop | 0.57 | ±86% | 0.59 | ±96% | 0.54 0.63 0.57 | within noise |
| Mooncake forward | conv_fixed | T200_L20_S1 | NoAdjoint | 1.05 | ±34% | 1.03 | ±34% | 1.05 1.13 1.00 | within noise |
| Mooncake forward | conv_fixed | T200_L20_S1 | loop | 0.88 | ±34% | 0.97 | ±34% | 0.87 0.88 0.92 | within noise |
| Mooncake forward | delay_fixed | T200_L20_S1 | NoAdjoint | 1.02 | ±34% | 1.00 | ±34% | 0.98 1.02 1.05 | within noise |
| Mooncake forward | delay_fixed | T200_L20_S1 | accumulate | 0.11 | ±34% | 0.09 | ±34% | 0.11 0.11 0.11 | **faster** |
| Mooncake forward | delay_fixed | T200_L20_S1 | loop | 0.62 | ±34% | 0.78 | ±34% | 0.62 0.64 0.56 | within noise |
| Mooncake forward | overview | T200_L20_S3 | NoAdjoint | 1.01 | ±34% | 1.04 | ±34% | 1.01 1.11 0.96 | within noise |
| Mooncake forward | overview | T200_L20_S3 | accumulate | 0.05 | ±34% | 0.07 | ±34% | 0.05 0.05 0.06 | **faster** |
| Mooncake forward | overview | T200_L20_S3 | copy loop | 0.07 | ±34% | 0.08 | ±34% | 0.06 0.07 0.07 | **faster** |
| Mooncake forward | overview | T200_L20_S3 | loop | 0.80 | ±34% | 0.89 | ±47% | 0.82 0.71 0.80 | within noise |
| Mooncake forward | random_walk | T30_L1_S1 | NoAdjoint | 0.97 | ±34% | 0.98 | ±34% | 0.96 1.00 0.97 | within noise |
| Mooncake forward | random_walk | T30_L1_S1 | accumulate | 0.04 | ±34% | 0.04 | ±34% | 0.04 0.04 0.04 | **faster** |
| Mooncake forward | random_walk | T30_L1_S1 | loop | 0.75 | ±38% | 0.65 | ±34% | 0.84 0.70 0.75 | within noise |
| Mooncake forward | renewal | T200_L20_S1 | NoAdjoint | 0.98 | ±34% | 0.98 | ±34% | 0.96 0.98 1.10 | within noise |
| Mooncake forward | strata_mixing | T200_L20_S5 | NoAdjoint | 0.97 | ±34% | 0.97 | ±34% | 0.97 0.85 0.98 | within noise |
| Mooncake forward | strata_mixing | T200_L20_S5 | accumulate | 0.54 | ±34% | 0.54 | ±34% | 0.54 0.47 0.55 | **faster** |
| Mooncake forward | strata_mixing | T200_L20_S5 | loop | 0.99 | ±41% | 0.99 | ±41% | 0.99 0.79 1.01 | within noise |
| Mooncake reverse | bvd_renewal_call | T200_L20_S1 | NoAdjoint | 0.39 | ±50% | 0.41 | ±59% | 0.39 0.36 0.41 | **faster** |
| Mooncake reverse | bvd_renewal_call | T200_L20_S1 | handrule | 1.17 | ±45% | 1.20 | ±59% | 1.11 1.27 1.17 | within noise |
| Mooncake reverse | bvd_renewal_call | T200_L20_S1 | loop | 0.40 | ±45% | 0.35 | ±59% | 0.33 0.44 0.40 | **faster** |
| Mooncake reverse | conv_fixed | T200_L20_S1 | NoAdjoint | 0.28 | ±45% | 0.26 | ±59% | 0.28 0.32 0.25 | **faster** |
| Mooncake reverse | conv_fixed | T200_L20_S1 | loop | 0.15 | ±45% | 0.16 | ±175% | 0.15 0.20 0.15 | **faster** |
| Mooncake reverse | delay_fixed | T200_L20_S1 | NoAdjoint | 0.22 | ±45% | 0.23 | ±59% | 0.22 0.27 0.22 | **faster** |
| Mooncake reverse | delay_fixed | T200_L20_S1 | accumulate | 0.05 | ±53% | 0.03 | ±63% | 0.05 0.07 0.05 | **faster** |
| Mooncake reverse | delay_fixed | T200_L20_S1 | loop | 0.15 | ±45% | 0.16 | ±71% | 0.15 0.16 0.15 | **faster** |
| Mooncake reverse | overview | T200_L20_S3 | NoAdjoint | 0.15 | ±45% | 0.18 | ±59% | 0.19 0.15 0.15 | **faster** |
| Mooncake reverse | overview | T200_L20_S3 | accumulate | 0.03 | ±50% | 0.02 | ±103% | 0.03 0.03 0.02 | **faster** |
| Mooncake reverse | overview | T200_L20_S3 | copy loop | 0.03 | ±45% | 0.03 | ±59% | 0.03 0.03 0.03 | **faster** |
| Mooncake reverse | overview | T200_L20_S3 | handrule | 0.75 | ±45% | 0.72 | ±59% | 0.77 0.75 0.56 | within noise |
| Mooncake reverse | overview | T200_L20_S3 | loop | 0.07 | ±45% | 0.08 | ±60% | 0.07 0.07 0.07 | **faster** |
| Mooncake reverse | random_walk | T30_L1_S1 | NoAdjoint | 0.63 | ±45% | 0.66 | ±59% | 0.63 0.77 0.60 | within noise |
| Mooncake reverse | random_walk | T30_L1_S1 | accumulate | 0.17 | ±45% | 0.16 | ±59% | 0.17 0.20 0.15 | **faster** |
| Mooncake reverse | random_walk | T30_L1_S1 | loop | 0.77 | ±45% | 0.58 | ±59% | 0.77 0.79 0.65 | within noise |
| Mooncake reverse | renewal | T200_L20_S1 | NoAdjoint | 0.21 | ±45% | 0.22 | ±59% | 0.21 0.24 0.20 | **faster** |
| Mooncake reverse | strata_mixing | T200_L20_S5 | NoAdjoint | 0.18 | ±46% | 0.18 | ±59% | 0.17 0.20 0.18 | **faster** |
| Mooncake reverse | strata_mixing | T200_L20_S5 | accumulate | 0.03 | ±47% | 0.03 | ±59% | 0.03 0.03 0.03 | **faster** |
| Mooncake reverse | strata_mixing | T200_L20_S5 | loop | 0.10 | ±71% | 0.10 | ±59% | 0.11 0.10 0.09 | **faster** |
| primal | bvd_renewal_call | T200_L20_S1 | loop | 0.99 | ±63% | 0.97 | ±172% | 0.97 0.99 1.01 | within noise |
| primal | conv_fixed | T200_L20_S1 | loop | 0.27 | ±77% | 0.41 | ±172% | 0.28 0.27 0.24 | within noise |
| primal | delay_fixed | T200_L20_S1 | accumulate | 0.06 | ±63% | 0.08 | ±172% | 0.06 0.05 0.09 | **faster** |
| primal | delay_fixed | T200_L20_S1 | loop | 0.18 | ±63% | 0.31 | ±172% | 0.18 0.17 0.28 | **faster** |
| primal | overview | T200_L20_S3 | accumulate | 0.10 | ±82% | 0.09 | ±172% | 0.10 0.09 0.10 | **faster** |
| primal | overview | T200_L20_S3 | copy loop | 0.12 | ±125% | 0.11 | ±172% | 0.12 0.13 0.12 | **faster** |
| primal | overview | T200_L20_S3 | loop | 0.59 | ±75% | 0.69 | ±172% | 0.59 0.59 0.59 | within noise |
| primal | random_walk | T30_L1_S1 | accumulate | 0.83 | ±63% | 0.79 | ±409% | 0.85 0.83 0.81 | within noise |
| primal | random_walk | T30_L1_S1 | loop | 0.56 | ±63% | 0.49 | ±231% | 0.62 0.53 0.56 | within noise |
| primal | strata_mixing | T200_L20_S5 | accumulate | 0.18 | ±63% | 0.13 | ±172% | 0.18 0.16 0.18 | **faster** |
| primal | strata_mixing | T200_L20_S5 | loop | 0.62 | ±63% | 0.68 | ±172% | 0.62 0.58 0.73 | within noise |

