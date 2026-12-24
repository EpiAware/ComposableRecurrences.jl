# Performance over time

How `ComposableRecurrences`'s benchmark suites have moved across recent revisions: an overall summary across the package first, then one section per suite.

## Summary

Each benchmark suite's headline timing across recent revisions.

| Suite            | Median ratio | Trend | Status |
|:---------------- |:------------:|:-----:|:------:|
| AD gradients     |     5.69     |   ↗   | ⚠ reg  |
| Convolution body |     1.27     |   ↗   | ⚠ reg  |
| Evaluation       |     0.81     |   ↘   |   ok   |
| time_to_load     |     2.5      |   ↗   | ⚠ reg  |

_Ratio: latest vs oldest shown revision (1.00 = no change, higher = slower/larger). ⚠ reg = at/above the regression threshold._

![Overall benchmark trend](overall_trend.png)

_Tables below show the most recent 3 revisions, columns labelled by commit date._

## AD gradients

### Time

| Benchmark                                                             |       v0.1.0       | 8229760495f614...  | v0.1.0 / 8229760495f614... |
|:--------------------------------------------------------------------- |:------------------:|:------------------:|:--------------------------:|
| Matrix bvd_renewal_call T200_L20_S1/Enzyme reverse                    | 0.0845 ± 0.0019 ms |   19.5 ± 0.83 μs   |        4.34 ± 0.21         |
| Matrix bvd_renewal_call T200_L20_S1/ForwardDiff                       |   1.94 ± 0.1 ms    |  0.482 ± 0.034 ms  |        4.02 ± 0.35         |
| Matrix bvd_renewal_call T200_L20_S1/Mooncake reverse                  | 0.102 ± 0.0092 ms  |   19.9 ± 0.53 μs   |        5.16 ± 0.48         |
| Matrix conv_fixed T200_L20_S1/Enzyme reverse                          |   10.8 ± 0.56 μs   |   7.43 ± 5.6 μs    |         1.46 ± 1.1         |
| Matrix conv_fixed T200_L20_S1/ForwardDiff                             |  0.729 ± 0.04 ms   |  0.24 ± 0.022 ms   |        3.03 ± 0.32         |
| Matrix conv_fixed T200_L20_S1/Mooncake reverse                        |   29.7 ± 1.2 μs    |   9.86 ± 4.2 μs    |         3.01 ± 1.3         |
| Matrix delay_fixed T200_L20_S1/Enzyme reverse                         |    12 ± 0.7 μs     |   3.64 ± 5.6 μs    |         3.3 ± 5.1          |
| Matrix delay_fixed T200_L20_S1/ForwardDiff                            |  0.823 ± 0.039 ms  |  0.306 ± 0.018 ms  |        2.69 ± 0.21         |
| Matrix delay_fixed T200_L20_S1/Mooncake reverse                       | 0.0439 ± 0.014 ms  |   9.43 ± 3.8 μs    |         4.66 ± 2.4         |
| Matrix overview T200_L20_S3/Enzyme reverse                            |  0.484 ± 0.014 ms  | 0.0468 ± 0.0055 ms |         10.3 ± 1.3         |
| Matrix overview T200_L20_S3/ForwardDiff                               |  11.2 ± 0.071 ms   |   2.92 ± 0.58 ms   |        3.83 ± 0.76         |
| Matrix overview T200_L20_S3/Mooncake reverse                          |  0.414 ± 0.031 ms  | 0.0496 ± 0.0094 ms |         8.33 ± 1.7         |
| Matrix random_walk T30_L1_S1/Enzyme reverse                           |   5.27 ± 0.29 μs   |  0.24 ± 0.041 μs   |          22 ± 3.9          |
| Matrix random_walk T30_L1_S1/ForwardDiff                              |   4.04 ± 0.58 μs   |   3.31 ± 3.7 μs    |         1.22 ± 1.4         |
| Matrix random_walk T30_L1_S1/Mooncake reverse                         |   10.7 ± 0.97 μs   |  0.886 ± 0.11 μs   |          12 ± 1.9          |
| Matrix renewal T200_L20_S1/Enzyme reverse                             | 0.0334 ± 0.0006 ms |   9.26 ± 0.44 μs   |        3.61 ± 0.18         |
| Matrix renewal T200_L20_S1/ForwardDiff                                |   1.5 ± 0.057 ms   |  0.31 ± 0.024 ms   |        4.82 ± 0.41         |
| Matrix renewal T200_L20_S1/Mooncake reverse                           | 0.0591 ± 0.0077 ms |    14.7 ± 2 μs     |        4.03 ± 0.77         |
| Matrix strata_mixing T200_L20_S5/Enzyme reverse                       |  0.662 ± 0.012 ms  | 0.0829 ± 0.0028 ms |        7.98 ± 0.31         |
| Matrix strata_mixing T200_L20_S5/ForwardDiff                          | 0.0421 ± 0.00044 s |   10.2 ± 0.15 ms   |        4.15 ± 0.076        |
| Matrix strata_mixing T200_L20_S5/Mooncake reverse                     |  0.554 ± 0.042 ms  | 0.0869 ± 0.0039 ms |        6.37 ± 0.56         |
| Matrix bvd_patches_call T200_L20_S1/ForwardDiff                       |                    |   1.2 ± 0.65 ms    |                            |
| Matrix bvd_patch T200_L20_S5/Mooncake reverse                         |                    | 0.101 ± 0.0063 ms  |                            |
| Matrix tv_piecewise_secondary_k5 T200_L20_S1/Mooncake reverse         |                    |   18.4 ± 7.7 μs    |                            |
| Matrix bvd_patches_call T200_L20_S1/Mooncake reverse                  |                    | 0.0458 ± 0.0018 ms |                            |
| Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/ForwardDiff        |                    |  0.499 ± 0.035 ms  |                            |
| Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/ForwardDiff      |                    |  0.509 ± 0.038 ms  |                            |
| Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/Mooncake reverse   |                    |   24.4 ± 7.4 μs    |                            |
| Matrix bvd_patches_call T200_L20_S1/Enzyme reverse                    |                    | 0.0496 ± 0.0013 ms |                            |
| Matrix bvd_patches_call T200_L20_S5/Mooncake reverse                  |                    | 0.131 ± 0.0089 ms  |                            |
| Matrix tv_piecewise_secondary_k5 T200_L20_S1/Enzyme reverse           |                    |   11.8 ± 8.5 μs    |                            |
| Matrix tv_piecewise_primary_k5 T200_L20_S1/Mooncake reverse           |                    |   18.8 ± 7.6 μs    |                            |
| Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/Enzyme reverse   |                    |    17 ± 9.9 μs     |                            |
| Matrix bvd_patches_call T200_L20_S5/Enzyme reverse                    |                    | 0.147 ± 0.0084 ms  |                            |
| Matrix tv_piecewise_primary_k5 T200_L20_S1/ForwardDiff                |                    |  0.437 ± 0.033 ms  |                            |
| Matrix bvd_patch T200_L20_S5/Enzyme reverse                           |                    |  0.11 ± 0.0097 ms  |                            |
| Matrix tv_piecewise_secondary_k5 T200_L20_S1/ForwardDiff              |                    |  0.421 ± 0.038 ms  |                            |
| Matrix bvd_patch T200_L20_S5/ForwardDiff                              |                    |  10.7 ± 0.085 ms   |                            |
| Matrix tv_piecewise_primary_k5 T200_L20_S1/Enzyme reverse             |                    |   12.4 ± 8.3 μs    |                            |
| Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/Enzyme reverse     |                    |    23.8 ± 10 μs    |                            |
| Matrix bvd_patches_call T200_L20_S5/ForwardDiff                       |                    | 0.0329 ± 0.00065 s |                            |
| Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/Mooncake reverse |                    |   23.2 ± 7.7 μs    |                            |

### Memory

| Benchmark                                                             |          v0.1.0           |     8229760495f614...     | v0.1.0 / 8229760495f614... |
|:--------------------------------------------------------------------- |:-------------------------:|:-------------------------:|:--------------------------:|
| Matrix bvd_renewal_call T200_L20_S1/Enzyme reverse                    | 0.118 k allocs: 0.0363 MB |  0.053 k allocs: 28.5 kB  |            1.31            |
| Matrix bvd_renewal_call T200_L20_S1/ForwardDiff                       |  0.949 k allocs: 2.53 MB  |  0.465 k allocs: 2.03 MB  |            1.25            |
| Matrix bvd_renewal_call T200_L20_S1/Mooncake reverse                  | 1.91 k allocs: 0.0821 MB  |  0.055 k allocs: 30.1 kB  |            2.8             |
| Matrix conv_fixed T200_L20_S1/Enzyme reverse                          |  0.046 k allocs: 25.8 kB  |    29  allocs: 14.4 kB    |            1.78            |
| Matrix conv_fixed T200_L20_S1/ForwardDiff                             |  0.344 k allocs: 1.93 MB  |  0.23 k allocs: 1.18 MB   |            1.64            |
| Matrix conv_fixed T200_L20_S1/Mooncake reverse                        | 0.328 k allocs: 0.062 MB  |  0.036 k allocs: 18.4 kB  |            3.44            |
| Matrix delay_fixed T200_L20_S1/Enzyme reverse                         |  0.044 k allocs: 23.1 kB  |     24  allocs: 16 kB     |            1.44            |
| Matrix delay_fixed T200_L20_S1/ForwardDiff                            |  0.302 k allocs: 1.68 MB  | 0.182 k allocs: 0.842 MB  |            1.99            |
| Matrix delay_fixed T200_L20_S1/Mooncake reverse                       | 0.328 k allocs: 0.0566 MB |    24  allocs: 15.9 kB    |            3.64            |
| Matrix overview T200_L20_S3/Enzyme reverse                            |  1.51 k allocs: 0.235 MB  | 0.092 k allocs: 0.074 MB  |            3.18            |
| Matrix overview T200_L20_S3/ForwardDiff                               |  2.71 k allocs: 24.9 MB   |  1.05 k allocs: 9.33 MB   |            2.66            |
| Matrix overview T200_L20_S3/Mooncake reverse                          |  5.84 k allocs: 0.353 MB  | 0.079 k allocs: 0.0695 MB |            5.08            |
| Matrix random_walk T30_L1_S1/Enzyme reverse                           |  0.033 k allocs: 4.02 kB  |    9  allocs: 1.47 kB     |            2.73            |
| Matrix random_walk T30_L1_S1/ForwardDiff                              |  0.056 k allocs: 28.6 kB  |    20  allocs: 17.6 kB    |            1.63            |
| Matrix random_walk T30_L1_S1/Mooncake reverse                         |  0.327 k allocs: 11.7 kB  |    14  allocs: 1.86 kB    |            6.31            |
| Matrix renewal T200_L20_S1/Enzyme reverse                             |  0.043 k allocs: 26.8 kB  |    31  allocs: 20.1 kB    |            1.33            |
| Matrix renewal T200_L20_S1/ForwardDiff                                |  0.522 k allocs: 1.77 MB  |  0.322 k allocs: 1.32 MB  |            1.34            |
| Matrix renewal T200_L20_S1/Mooncake reverse                           |  1.7 k allocs: 0.0669 MB  |  0.032 k allocs: 16.7 kB  |            4.11            |
| Matrix strata_mixing T200_L20_S5/Enzyme reverse                       |  1.35 k allocs: 0.267 MB  | 0.084 k allocs: 0.134 MB  |            1.99            |
| Matrix strata_mixing T200_L20_S5/ForwardDiff                          | 3.46 k allocs: 0.0507 GB  |  2.31 k allocs: 30.9 MB   |            1.68            |
| Matrix strata_mixing T200_L20_S5/Mooncake reverse                     |  8.37 k allocs: 0.35 MB   |  0.134 k allocs: 0.12 MB  |            2.92            |
| Matrix bvd_patches_call T200_L20_S1/ForwardDiff                       |                           |  1.89 k allocs: 7.91 MB   |                            |
| Matrix bvd_patch T200_L20_S5/Mooncake reverse                         |                           |  0.159 k allocs: 0.13 MB  |                            |
| Matrix tv_piecewise_secondary_k5 T200_L20_S1/Mooncake reverse         |                           | 0.089 k allocs: 0.035 MB  |                            |
| Matrix bvd_patches_call T200_L20_S1/Mooncake reverse                  |                           | 0.164 k allocs: 0.0598 MB |                            |
| Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/ForwardDiff        |                           |  1.52 k allocs: 2.54 MB   |                            |
| Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/ForwardDiff      |                           |  1.52 k allocs: 2.65 MB   |                            |
| Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/Mooncake reverse   |                           | 0.116 k allocs: 0.034 MB  |                            |
| Matrix bvd_patches_call T200_L20_S1/Enzyme reverse                    |                           | 0.134 k allocs: 0.0635 MB |                            |
| Matrix bvd_patches_call T200_L20_S5/Mooncake reverse                  |                           | 0.187 k allocs: 0.262 MB  |                            |
| Matrix tv_piecewise_secondary_k5 T200_L20_S1/Enzyme reverse           |                           |  0.077 k allocs: 26.8 kB  |                            |
| Matrix tv_piecewise_primary_k5 T200_L20_S1/Mooncake reverse           |                           | 0.089 k allocs: 0.035 MB  |                            |
| Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/Enzyme reverse   |                           |  0.105 k allocs: 29.9 kB  |                            |
| Matrix bvd_patches_call T200_L20_S5/Enzyme reverse                    |                           | 0.154 k allocs: 0.288 MB  |                            |
| Matrix tv_piecewise_primary_k5 T200_L20_S1/ForwardDiff                |                           |  0.953 k allocs: 2.76 MB  |                            |
| Matrix bvd_patch T200_L20_S5/Enzyme reverse                           |                           |  0.12 k allocs: 0.135 MB  |                            |
| Matrix tv_piecewise_secondary_k5 T200_L20_S1/ForwardDiff              |                           |  0.953 k allocs: 2.76 MB  |                            |
| Matrix bvd_patch T200_L20_S5/ForwardDiff                              |                           |  3.36 k allocs: 31.4 MB   |                            |
| Matrix tv_piecewise_primary_k5 T200_L20_S1/Enzyme reverse             |                           |  0.077 k allocs: 26.8 kB  |                            |
| Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/Enzyme reverse     |                           |  0.105 k allocs: 28.9 kB  |                            |
| Matrix bvd_patches_call T200_L20_S5/ForwardDiff                       |                           |  9.02 k allocs: 0.182 GB  |                            |
| Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/Mooncake reverse |                           | 0.116 k allocs: 0.0355 MB |                            |

## Convolution body

### Time

| Benchmark           |      v0.1.0       | 8229760495f614... | v0.1.0 / 8229760495f614... |
|:------------------- |:-----------------:|:-----------------:|:--------------------------:|
| BLAS axpy per lag   | 0.789 ± 0.0067 μs | 0.797 ± 0.009 μs  |        0.99 ± 0.014        |
| native axpy per lag | 0.512 ± 0.013 μs  | 0.511 ± 0.011 μs  |         1 ± 0.035          |
| package             | 0.789 ± 0.0058 μs | 0.382 ± 0.012 μs  |        2.07 ± 0.067        |

### Memory

| Benchmark           |     v0.1.0     | 8229760495f614... | v0.1.0 / 8229760495f614... |
|:------------------- |:--------------:|:-----------------:|:--------------------------:|
| BLAS axpy per lag   | 0  allocs: 0 B |  0  allocs: 0 B   |                            |
| native axpy per lag | 0  allocs: 0 B |  0  allocs: 0 B   |                            |
| package             | 0  allocs: 0 B |  0  allocs: 0 B   |                            |

## Evaluation

### Time

| Benchmark                                            |       v0.1.0       | 8229760495f614...  | v0.1.0 / 8229760495f614... |
|:---------------------------------------------------- |:------------------:|:------------------:|:--------------------------:|
| Matrix bvd_renewal_call T200_L20_S1                  |    9.9 ± 1.5 μs    |    7.1 ± 1.9 μs    |        1.39 ± 0.43         |
| Matrix conv_fixed T200_L20_S1                        |   1.55 ± 0.42 μs   |  0.939 ± 0.28 μs   |        1.65 ± 0.66         |
| Matrix delay_fixed T200_L20_S1                       |   2.08 ± 1.9 μs    |   1.03 ± 0.41 μs   |          2.02 ± 2          |
| Matrix overview T200_L20_S3                          |   23.3 ± 2.5 μs    |     13 ± 2 μs      |         1.8 ± 0.34         |
| Matrix random_walk T30_L1_S1                         |   0.358 ± 0.2 μs   |  0.071 ± 0.01 μs   |         5.04 ± 2.9         |
| Matrix renewal T200_L20_S1                           |   4.36 ± 0.82 μs   |   2.6 ± 0.85 μs    |        1.68 ± 0.63         |
| Matrix strata_mixing T200_L20_S5                     | 0.0407 ± 0.0099 ms |    28 ± 7.4 μs     |        1.46 ± 0.52         |
| Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1   |                    |    4.56 ± 1 μs     |                            |
| Matrix tv_piecewise_secondary_k5 T200_L20_S1         |                    |   1.98 ± 1.7 μs    |                            |
| Matrix bvd_patch T200_L20_S5                         |                    |   26.6 ± 2.5 μs    |                            |
| Matrix tv_piecewise_primary_k5 T200_L20_S1           |                    |   2.27 ± 1.7 μs    |                            |
| Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1 |                    |   3.67 ± 2.6 μs    |                            |
| Matrix bvd_patches_call T200_L20_S5                  |                    | 0.0361 ± 0.0033 ms |                            |
| Matrix bvd_patches_call T200_L20_S1                  |                    |   13.4 ± 1.3 μs    |                            |

### Memory

| Benchmark                                            |          v0.1.0           |     8229760495f614...     | v0.1.0 / 8229760495f614... |
|:---------------------------------------------------- |:-------------------------:|:-------------------------:|:--------------------------:|
| Matrix bvd_renewal_call T200_L20_S1                  |  0.035 k allocs: 10.1 kB  |    15  allocs: 7.73 kB    |            1.31            |
| Matrix conv_fixed T200_L20_S1                        |    12  allocs: 8.38 kB    |    9  allocs: 5.14 kB     |            1.63            |
| Matrix delay_fixed T200_L20_S1                       |    10  allocs: 6.92 kB    |    9  allocs: 5.33 kB     |            1.3             |
| Matrix overview T200_L20_S3                          | 0.052 k allocs: 0.0399 MB |    22  allocs: 20.1 kB    |            2.03            |
| Matrix random_walk T30_L1_S1                         |    15  allocs: 1.19 kB    |    4  allocs: 0.594 kB    |             2              |
| Matrix renewal T200_L20_S1                           |    19  allocs: 7.48 kB    |    11  allocs: 5.53 kB    |            1.35            |
| Matrix strata_mixing T200_L20_S5                     | 0.044 k allocs: 0.0432 MB |   23  allocs: 0.0331 MB   |            1.3             |
| Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1   |                           |  0.041 k allocs: 11.3 kB  |                            |
| Matrix tv_piecewise_secondary_k5 T200_L20_S1         |                           |    27  allocs: 9.73 kB    |                            |
| Matrix bvd_patch T200_L20_S5                         |                           | 0.033 k allocs: 0.0338 MB |                            |
| Matrix tv_piecewise_primary_k5 T200_L20_S1           |                           |    27  allocs: 9.73 kB    |                            |
| Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1 |                           |  0.041 k allocs: 11.7 kB  |                            |
| Matrix bvd_patches_call T200_L20_S5                  |                           | 0.045 k allocs: 0.0821 MB |                            |
| Matrix bvd_patches_call T200_L20_S1                  |                           |  0.038 k allocs: 17.9 kB  |                            |

## time_to_load

### Time

| Benchmark    |     v0.1.0      | 8229760495f614... | v0.1.0 / 8229760495f614... |
|:------------ |:---------------:|:-----------------:|:--------------------------:|
| time_to_load | 0.241 ± 0.002 s | 0.399 ± 0.0072 s  |       0.602 ± 0.012        |

### Memory

| Benchmark    |        v0.1.0         |   8229760495f614...   | v0.1.0 / 8229760495f614... |
|:------------ |:---------------------:|:---------------------:|:--------------------------:|
| time_to_load | 0.2 k allocs: 11.8 kB | 0.2 k allocs: 11.8 kB |             1              |

## Skipped & broken benchmarks

_No known skipped or broken benchmarks._

## Per-benchmark timelines

&lt;details&gt; &lt;summary&gt;Show 2 plots&lt;/summary&gt;

&lt;/details&gt;

## About these benchmarks

The suite times a fixed set of cases of the benchmark matrix at one size each. The "Evaluation" group is the forward run of each case. The "AD gradients" group is its gradient on ForwardDiff, Mooncake reverse and Enzyme reverse. The "Convolution body" group is the lag sum of a convolution against two loops over lags.

Each entry takes one evaluation per sample for up to a second. The runs are on shared GitHub-hosted runners, so a single point of the history carries their noise.

[Performance](/benchmarks/performance#performance-summary) compares the package with hand-written loops and gradients, and gives the cost of each gradient relative to the forward run. Run the suite locally with `julia --project=benchmark benchmark/run.jl`.
