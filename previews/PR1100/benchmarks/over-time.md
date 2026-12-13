# Performance over time

How `ComposableRecurrences`'s benchmark suites have moved across recent revisions: an overall summary across the package first, then one section per suite.

## Summary

Each benchmark suite's headline timing across recent revisions.

| Suite            | Median ratio | Trend | Status |
|:---------------- |:------------:|:-----:|:------:|
| Convolution body |     1.28     |   ↗   | ⚠ reg  |
| AD gradients     |     n/a      |   →   |  n/a   |
| Evaluation       |     n/a      |   →   |  n/a   |
| time_to_load     |     3.33     |   ↗   | ⚠ reg  |

_Ratio: latest vs oldest shown revision (1.00 = no change, higher = slower/larger). ⚠ reg = at/above the regression threshold._

![Overall benchmark trend](overall_trend.png)

_Tables below show the most recent 3 revisions, columns labelled by commit date._

## Convolution body

### Time

| Benchmark           |      v0.1.0       | 2484f27cc4a8e0... | v0.1.0 / 2484f27cc4a8e0... |
|:------------------- |:-----------------:|:-----------------:|:--------------------------:|
| BLAS axpy per lag   | 0.78 ± 0.0056 μs  | 0.785 ± 0.009 μs  |       0.993 ± 0.013        |
| native axpy per lag | 0.493 ± 0.006 μs  | 0.494 ± 0.0049 μs |       0.998 ± 0.016        |
| package             | 0.784 ± 0.0055 μs | 0.355 ± 0.0051 μs |        2.21 ± 0.035        |

### Memory

| Benchmark           |     v0.1.0     | 2484f27cc4a8e0... | v0.1.0 / 2484f27cc4a8e0... |
|:------------------- |:--------------:|:-----------------:|:--------------------------:|
| BLAS axpy per lag   | 0  allocs: 0 B |  0  allocs: 0 B   |                            |
| native axpy per lag | 0  allocs: 0 B |  0  allocs: 0 B   |                            |
| package             | 0  allocs: 0 B |  0  allocs: 0 B   |                            |

## AD gradients

### Time

| Benchmark                                                             | v0.1.0 | 2484f27cc4a8e0...  | v0.1.0 / 2484f27cc4a8e0... |
|:--------------------------------------------------------------------- |:------:|:------------------:|:--------------------------:|
| Matrix bvd_renewal_call T200_L20_S1/Mooncake reverse                  |        |   19.7 ± 0.59 μs   |                            |
| Matrix bvd_patches_call T200_L20_S1/ForwardDiff                       |        |  0.995 ± 0.58 ms   |                            |
| Matrix tv_piecewise_primary_k5 T200_L20_S1/Mooncake reverse           |        |   18.8 ± 7.3 μs    |                            |
| Matrix delay_fixed T200_L20_S1/ForwardDiff                            |        |  0.25 ± 0.024 ms   |                            |
| Matrix conv_fixed T200_L20_S1/ForwardDiff                             |        |  0.213 ± 0.02 ms   |                            |
| Matrix delay_fixed T200_L20_S1/Mooncake reverse                       |        |   9.18 ± 3.7 μs    |                            |
| Matrix random_walk T30_L1_S1/ForwardDiff                              |        |    6.2 ± 3.8 μs    |                            |
| Matrix overview T200_L20_S3/ForwardDiff                               |        |   1.99 ± 0.59 ms   |                            |
| Matrix bvd_patch T200_L20_S5/Mooncake reverse                         |        | 0.0998 ± 0.0064 ms |                            |
| Matrix tv_piecewise_secondary_k5 T200_L20_S1/Mooncake reverse         |        |   18.4 ± 7.5 μs    |                            |
| Matrix random_walk T30_L1_S1/Enzyme reverse                           |        |   0.2 ± 0.051 μs   |                            |
| Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/Enzyme reverse   |        |   15.4 ± 6.5 μs    |                            |
| Matrix bvd_patches_call T200_L20_S1/Mooncake reverse                  |        | 0.0446 ± 0.0035 ms |                            |
| Matrix bvd_renewal_call T200_L20_S1/Enzyme reverse                    |        |   14.4 ± 0.93 μs   |                            |
| Matrix renewal T200_L20_S1/Mooncake reverse                           |        |   13.4 ± 3.5 μs    |                            |
| Matrix bvd_patches_call T200_L20_S5/Enzyme reverse                    |        | 0.0936 ± 0.0094 ms |                            |
| Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/ForwardDiff        |        |  0.466 ± 0.042 ms  |                            |
| Matrix tv_piecewise_primary_k5 T200_L20_S1/ForwardDiff                |        |  0.403 ± 0.051 ms  |                            |
| Matrix conv_fixed T200_L20_S1/Enzyme reverse                          |        |   4.84 ± 3.4 μs    |                            |
| Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/ForwardDiff      |        |  0.592 ± 0.036 ms  |                            |
| Matrix bvd_patch T200_L20_S5/Enzyme reverse                           |        | 0.0724 ± 0.0058 ms |                            |
| Matrix strata_mixing T200_L20_S5/Enzyme reverse                       |        | 0.0564 ± 0.0035 ms |                            |
| Matrix tv_piecewise_secondary_k5 T200_L20_S1/ForwardDiff              |        |  0.402 ± 0.056 ms  |                            |
| Matrix bvd_patch T200_L20_S5/ForwardDiff                              |        |   10.3 ± 0.57 ms   |                            |
| Matrix tv_piecewise_primary_k5 T200_L20_S1/Enzyme reverse             |        |   13.3 ± 5.6 μs    |                            |
| Matrix conv_fixed T200_L20_S1/Mooncake reverse                        |        |    8.66 ± 4 μs     |                            |
| Matrix bvd_renewal_call T200_L20_S1/ForwardDiff                       |        |  0.402 ± 0.029 ms  |                            |
| Matrix overview T200_L20_S3/Enzyme reverse                            |        | 0.0333 ± 0.015 ms  |                            |
| Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/Enzyme reverse     |        |   18.2 ± 6.6 μs    |                            |
| Matrix overview T200_L20_S3/Mooncake reverse                          |        | 0.0492 ± 0.0041 ms |                            |
| Matrix renewal T200_L20_S1/Enzyme reverse                             |        |   6.72 ± 0.39 μs   |                            |
| Matrix renewal T200_L20_S1/ForwardDiff                                |        |  0.367 ± 0.023 ms  |                            |
| Matrix strata_mixing T200_L20_S5/ForwardDiff                          |        |   8.49 ± 0.56 ms   |                            |
| Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/Mooncake reverse   |        |   23.5 ± 7.2 μs    |                            |
| Matrix bvd_patches_call T200_L20_S5/ForwardDiff                       |        |   27.9 ± 0.82 ms   |                            |
| Matrix bvd_patches_call T200_L20_S1/Enzyme reverse                    |        | 0.034 ± 0.0018 ms  |                            |
| Matrix strata_mixing T200_L20_S5/Mooncake reverse                     |        | 0.0838 ± 0.0041 ms |                            |
| Matrix delay_fixed T200_L20_S1/Enzyme reverse                         |        |   5.37 ± 3.7 μs    |                            |
| Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/Mooncake reverse |        |   19.4 ± 7.3 μs    |                            |
| Matrix random_walk T30_L1_S1/Mooncake reverse                         |        |  0.866 ± 0.084 μs  |                            |
| Matrix bvd_patches_call T200_L20_S5/Mooncake reverse                  |        | 0.125 ± 0.0097 ms  |                            |
| Matrix tv_piecewise_secondary_k5 T200_L20_S1/Enzyme reverse           |        |    12 ± 5.4 μs     |                            |

### Memory

| Benchmark                                                             | v0.1.0 |     2484f27cc4a8e0...     | v0.1.0 / 2484f27cc4a8e0... |
|:--------------------------------------------------------------------- |:------:|:-------------------------:|:--------------------------:|
| Matrix bvd_renewal_call T200_L20_S1/Mooncake reverse                  |        |  0.055 k allocs: 30.1 kB  |                            |
| Matrix bvd_patches_call T200_L20_S1/ForwardDiff                       |        |  1.89 k allocs: 7.91 MB   |                            |
| Matrix tv_piecewise_primary_k5 T200_L20_S1/Mooncake reverse           |        | 0.089 k allocs: 0.035 MB  |                            |
| Matrix delay_fixed T200_L20_S1/ForwardDiff                            |        | 0.182 k allocs: 0.842 MB  |                            |
| Matrix conv_fixed T200_L20_S1/ForwardDiff                             |        |  0.23 k allocs: 1.18 MB   |                            |
| Matrix delay_fixed T200_L20_S1/Mooncake reverse                       |        |    24  allocs: 15.9 kB    |                            |
| Matrix random_walk T30_L1_S1/ForwardDiff                              |        |    20  allocs: 17.6 kB    |                            |
| Matrix overview T200_L20_S3/ForwardDiff                               |        |  1.05 k allocs: 9.33 MB   |                            |
| Matrix bvd_patch T200_L20_S5/Mooncake reverse                         |        |  0.159 k allocs: 0.13 MB  |                            |
| Matrix tv_piecewise_secondary_k5 T200_L20_S1/Mooncake reverse         |        | 0.089 k allocs: 0.035 MB  |                            |
| Matrix random_walk T30_L1_S1/Enzyme reverse                           |        |    9  allocs: 1.47 kB     |                            |
| Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/Enzyme reverse   |        |  0.105 k allocs: 29.9 kB  |                            |
| Matrix bvd_patches_call T200_L20_S1/Mooncake reverse                  |        | 0.164 k allocs: 0.0598 MB |                            |
| Matrix bvd_renewal_call T200_L20_S1/Enzyme reverse                    |        |  0.053 k allocs: 28.5 kB  |                            |
| Matrix renewal T200_L20_S1/Mooncake reverse                           |        |  0.032 k allocs: 16.7 kB  |                            |
| Matrix bvd_patches_call T200_L20_S5/Enzyme reverse                    |        | 0.154 k allocs: 0.288 MB  |                            |
| Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/ForwardDiff        |        |  1.52 k allocs: 2.54 MB   |                            |
| Matrix tv_piecewise_primary_k5 T200_L20_S1/ForwardDiff                |        |  0.953 k allocs: 2.76 MB  |                            |
| Matrix conv_fixed T200_L20_S1/Enzyme reverse                          |        |    29  allocs: 14.4 kB    |                            |
| Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/ForwardDiff      |        |  1.52 k allocs: 2.65 MB   |                            |
| Matrix bvd_patch T200_L20_S5/Enzyme reverse                           |        |  0.12 k allocs: 0.135 MB  |                            |
| Matrix strata_mixing T200_L20_S5/Enzyme reverse                       |        | 0.084 k allocs: 0.134 MB  |                            |
| Matrix tv_piecewise_secondary_k5 T200_L20_S1/ForwardDiff              |        |  0.953 k allocs: 2.76 MB  |                            |
| Matrix bvd_patch T200_L20_S5/ForwardDiff                              |        |  3.36 k allocs: 31.4 MB   |                            |
| Matrix tv_piecewise_primary_k5 T200_L20_S1/Enzyme reverse             |        |  0.077 k allocs: 26.8 kB  |                            |
| Matrix conv_fixed T200_L20_S1/Mooncake reverse                        |        |  0.036 k allocs: 18.4 kB  |                            |
| Matrix bvd_renewal_call T200_L20_S1/ForwardDiff                       |        |  0.465 k allocs: 2.03 MB  |                            |
| Matrix overview T200_L20_S3/Enzyme reverse                            |        | 0.092 k allocs: 0.074 MB  |                            |
| Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/Enzyme reverse     |        |  0.105 k allocs: 28.9 kB  |                            |
| Matrix overview T200_L20_S3/Mooncake reverse                          |        | 0.079 k allocs: 0.0695 MB |                            |
| Matrix renewal T200_L20_S1/Enzyme reverse                             |        |    31  allocs: 20.1 kB    |                            |
| Matrix renewal T200_L20_S1/ForwardDiff                                |        |  0.322 k allocs: 1.32 MB  |                            |
| Matrix strata_mixing T200_L20_S5/ForwardDiff                          |        |  2.31 k allocs: 30.9 MB   |                            |
| Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/Mooncake reverse   |        | 0.116 k allocs: 0.034 MB  |                            |
| Matrix bvd_patches_call T200_L20_S5/ForwardDiff                       |        |  9.02 k allocs: 0.182 GB  |                            |
| Matrix bvd_patches_call T200_L20_S1/Enzyme reverse                    |        | 0.134 k allocs: 0.0635 MB |                            |
| Matrix strata_mixing T200_L20_S5/Mooncake reverse                     |        |  0.134 k allocs: 0.12 MB  |                            |
| Matrix delay_fixed T200_L20_S1/Enzyme reverse                         |        |     24  allocs: 16 kB     |                            |
| Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/Mooncake reverse |        | 0.116 k allocs: 0.0355 MB |                            |
| Matrix random_walk T30_L1_S1/Mooncake reverse                         |        |    14  allocs: 1.86 kB    |                            |
| Matrix bvd_patches_call T200_L20_S5/Mooncake reverse                  |        | 0.187 k allocs: 0.262 MB  |                            |
| Matrix tv_piecewise_secondary_k5 T200_L20_S1/Enzyme reverse           |        |  0.077 k allocs: 26.8 kB  |                            |

## Evaluation

### Time

| Benchmark                                            | v0.1.0 | 2484f27cc4a8e0...  | v0.1.0 / 2484f27cc4a8e0... |
|:---------------------------------------------------- |:------:|:------------------:|:--------------------------:|
| Matrix delay_fixed T200_L20_S1                       |        |   1.24 ± 1.1 μs    |                            |
| Matrix bvd_patches_call T200_L20_S5                  |        | 0.0538 ± 0.0046 ms |                            |
| Matrix strata_mixing T200_L20_S5                     |        |   30.3 ± 2.6 μs    |                            |
| Matrix overview T200_L20_S3                          |        |    19 ± 2.1 μs     |                            |
| Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1   |        |   5.79 ± 0.58 μs   |                            |
| Matrix conv_fixed T200_L20_S1                        |        |   2.05 ± 1.1 μs    |                            |
| Matrix tv_piecewise_secondary_k5 T200_L20_S1         |        |   2.21 ± 2.2 μs    |                            |
| Matrix bvd_patch T200_L20_S5                         |        | 0.0397 ± 0.0026 ms |                            |
| Matrix bvd_patches_call T200_L20_S1                  |        |    17 ± 3.6 μs     |                            |
| Matrix random_walk T30_L1_S1                         |        |   0.1 ± 0.015 μs   |                            |
| Matrix bvd_renewal_call T200_L20_S1                  |        |   9.66 ± 0.34 μs   |                            |
| Matrix renewal T200_L20_S1                           |        |   3.28 ± 0.31 μs   |                            |
| Matrix tv_piecewise_primary_k5 T200_L20_S1           |        |   2.73 ± 2.2 μs    |                            |
| Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1 |        |   4.41 ± 2.5 μs    |                            |

### Memory

| Benchmark                                            | v0.1.0 |     2484f27cc4a8e0...     | v0.1.0 / 2484f27cc4a8e0... |
|:---------------------------------------------------- |:------:|:-------------------------:|:--------------------------:|
| Matrix delay_fixed T200_L20_S1                       |        |    9  allocs: 5.33 kB     |                            |
| Matrix bvd_patches_call T200_L20_S5                  |        | 0.045 k allocs: 0.0821 MB |                            |
| Matrix strata_mixing T200_L20_S5                     |        |   23  allocs: 0.0331 MB   |                            |
| Matrix overview T200_L20_S3                          |        |    22  allocs: 20.1 kB    |                            |
| Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1   |        |  0.041 k allocs: 11.3 kB  |                            |
| Matrix conv_fixed T200_L20_S1                        |        |    9  allocs: 5.14 kB     |                            |
| Matrix tv_piecewise_secondary_k5 T200_L20_S1         |        |    27  allocs: 9.73 kB    |                            |
| Matrix bvd_patch T200_L20_S5                         |        | 0.033 k allocs: 0.0338 MB |                            |
| Matrix bvd_patches_call T200_L20_S1                  |        |  0.038 k allocs: 17.9 kB  |                            |
| Matrix random_walk T30_L1_S1                         |        |    4  allocs: 0.594 kB    |                            |
| Matrix bvd_renewal_call T200_L20_S1                  |        |    15  allocs: 7.73 kB    |                            |
| Matrix renewal T200_L20_S1                           |        |    11  allocs: 5.53 kB    |                            |
| Matrix tv_piecewise_primary_k5 T200_L20_S1           |        |    27  allocs: 9.73 kB    |                            |
| Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1 |        |  0.041 k allocs: 11.7 kB  |                            |

## time_to_load

### Time

| Benchmark    |      v0.1.0       | 2484f27cc4a8e0... | v0.1.0 / 2484f27cc4a8e0... |
|:------------ |:-----------------:|:-----------------:|:--------------------------:|
| time_to_load | 0.185 ± 0.00066 s |  0.301 ± 0.002 s  |       0.616 ± 0.0047       |

### Memory

| Benchmark    |        v0.1.0         |   2484f27cc4a8e0...   | v0.1.0 / 2484f27cc4a8e0... |
|:------------ |:---------------------:|:---------------------:|:--------------------------:|
| time_to_load | 0.2 k allocs: 11.8 kB | 0.2 k allocs: 11.8 kB |             1              |

## Skipped & broken benchmarks

_No known skipped or broken benchmarks._

## Per-benchmark timelines

&lt;details&gt; &lt;summary&gt;Show 1 plot&lt;/summary&gt;

&lt;/details&gt;

## About these benchmarks

The suite times a fixed set of cases of the benchmark matrix at one size each. The "Evaluation" group is the forward run of each case. The "AD gradients" group is its gradient on ForwardDiff, Mooncake reverse and Enzyme reverse. The "Convolution body" group is the lag sum of a convolution against two loops over lags.

Each entry takes one evaluation per sample for up to a second. The runs are on shared GitHub-hosted runners, so a single point of the history carries their noise.

[Performance](/benchmarks/performance#performance-summary) compares the package with hand-written loops and gradients, and gives the cost of each gradient relative to the forward run. Run the suite locally with `julia --project=benchmark benchmark/run.jl`.
