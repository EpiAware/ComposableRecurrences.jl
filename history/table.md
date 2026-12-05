|                                                                                    | v0.1.0            | 687c75aaa99a53...  | v0.1.0 / 687c75aaa99a53... |
|:-----------------------------------------------------------------------------------|:-----------------:|:------------------:|:--------------------------:|
| Convolution body/BLAS axpy per lag                                                 | 0.707 ± 0.0056 μs | 0.692 ± 0.0062 μs  | 1.02 ± 0.012               |
| Convolution body/native axpy per lag                                               | 0.419 ± 0.0074 μs | 0.414 ± 0.0059 μs  | 1.01 ± 0.023               |
| Convolution body/package                                                           | 0.707 ± 0.006 μs  | 0.319 ± 0.0073 μs  | 2.22 ± 0.054               |
| AD gradients/Matrix bvd_renewal_call T200_L20_S1/Mooncake reverse                  |                   | 20 ± 0.7 μs        |                            |
| Evaluation/Matrix delay_fixed T200_L20_S1                                          |                   | 1.06 ± 0.29 μs     |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S1/ForwardDiff                       |                   | 1.22 ± 0.65 ms     |                            |
| AD gradients/Matrix tv_piecewise_primary_k5 T200_L20_S1/Mooncake reverse           |                   | 21.8 ± 9.8 μs      |                            |
| AD gradients/Matrix delay_fixed T200_L20_S1/ForwardDiff                            |                   | 0.269 ± 0.023 ms   |                            |
| AD gradients/Matrix conv_fixed T200_L20_S1/ForwardDiff                             |                   | 0.25 ± 0.03 ms     |                            |
| AD gradients/Matrix delay_fixed T200_L20_S1/Mooncake reverse                       |                   | 7.06 ± 4.7 μs      |                            |
| AD gradients/Matrix random_walk T30_L1_S1/ForwardDiff                              |                   | 5.59 ± 4 μs        |                            |
| AD gradients/Matrix overview T200_L20_S3/ForwardDiff                               |                   | 2.99 ± 0.6 ms      |                            |
| AD gradients/Matrix bvd_patch T200_L20_S5/Mooncake reverse                         |                   | 0.104 ± 0.0049 ms  |                            |
| AD gradients/Matrix tv_piecewise_secondary_k5 T200_L20_S1/Mooncake reverse         |                   | 20.1 ± 9.5 μs      |                            |
| AD gradients/Matrix random_walk T30_L1_S1/Enzyme reverse                           |                   | 0.241 ± 0.1 μs     |                            |
| AD gradients/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/Enzyme reverse   |                   | 19 ± 11 μs         |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S1/Mooncake reverse                  |                   | 0.047 ± 0.0021 ms  |                            |
| AD gradients/Matrix bvd_renewal_call T200_L20_S1/Enzyme reverse                    |                   | 21.4 ± 1.1 μs      |                            |
| AD gradients/Matrix renewal T200_L20_S1/Mooncake reverse                           |                   | 11.5 ± 3.6 μs      |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S5/Enzyme reverse                    |                   | 0.14 ± 0.0097 ms   |                            |
| Evaluation/Matrix bvd_patches_call T200_L20_S5                                     |                   | 0.0472 ± 0.0023 ms |                            |
| AD gradients/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/ForwardDiff        |                   | 0.513 ± 0.045 ms   |                            |
| AD gradients/Matrix tv_piecewise_primary_k5 T200_L20_S1/ForwardDiff                |                   | 0.46 ± 0.046 ms    |                            |
| Evaluation/Matrix strata_mixing T200_L20_S5                                        |                   | 24.3 ± 1.5 μs      |                            |
| AD gradients/Matrix conv_fixed T200_L20_S1/Enzyme reverse                          |                   | 8.93 ± 6.5 μs      |                            |
| Evaluation/Matrix overview T200_L20_S3                                             |                   | 16 ± 6.7 μs        |                            |
| Evaluation/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1                      |                   | 5.5 ± 1.4 μs       |                            |
| AD gradients/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/ForwardDiff      |                   | 0.526 ± 0.034 ms   |                            |
| AD gradients/Matrix bvd_patch T200_L20_S5/Enzyme reverse                           |                   | 0.11 ± 0.012 ms    |                            |
| Evaluation/Matrix conv_fixed T200_L20_S1                                           |                   | 2.17 ± 1.5 μs      |                            |
| Evaluation/Matrix tv_piecewise_secondary_k5 T200_L20_S1                            |                   | 2.42 ± 2.5 μs      |                            |
| AD gradients/Matrix strata_mixing T200_L20_S5/Enzyme reverse                       |                   | 0.0815 ± 0.0045 ms |                            |
| AD gradients/Matrix tv_piecewise_secondary_k5 T200_L20_S1/ForwardDiff              |                   | 0.451 ± 0.056 ms   |                            |
| AD gradients/Matrix bvd_patch T200_L20_S5/ForwardDiff                              |                   | 11 ± 0.12 ms       |                            |
| AD gradients/Matrix tv_piecewise_primary_k5 T200_L20_S1/Enzyme reverse             |                   | 18.6 ± 11 μs       |                            |
| AD gradients/Matrix conv_fixed T200_L20_S1/Mooncake reverse                        |                   | 9.4 ± 5 μs         |                            |
| AD gradients/Matrix bvd_renewal_call T200_L20_S1/ForwardDiff                       |                   | 0.493 ± 0.042 ms   |                            |
| AD gradients/Matrix overview T200_L20_S3/Enzyme reverse                            |                   | 0.0479 ± 0.0058 ms |                            |
| Evaluation/Matrix bvd_patch T200_L20_S5                                            |                   | 0.0358 ± 0.0022 ms |                            |
| AD gradients/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/Enzyme reverse     |                   | 27.4 ± 11 μs       |                            |
| AD gradients/Matrix overview T200_L20_S3/Mooncake reverse                          |                   | 0.0485 ± 0.003 ms  |                            |
| AD gradients/Matrix renewal T200_L20_S1/Enzyme reverse                             |                   | 9.54 ± 0.53 μs     |                            |
| AD gradients/Matrix renewal T200_L20_S1/ForwardDiff                                |                   | 0.321 ± 0.026 ms   |                            |
| AD gradients/Matrix strata_mixing T200_L20_S5/ForwardDiff                          |                   | 10.4 ± 0.14 ms     |                            |
| Evaluation/Matrix bvd_patches_call T200_L20_S1                                     |                   | 16.7 ± 4.3 μs      |                            |
| AD gradients/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/Mooncake reverse   |                   | 27.8 ± 9.4 μs      |                            |
| Evaluation/Matrix random_walk T30_L1_S1                                            |                   | 0.08 ± 0.02 μs     |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S5/ForwardDiff                       |                   | 0.0341 ± 0.00048 s |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S1/Enzyme reverse                    |                   | 0.0518 ± 0.0017 ms |                            |
| Evaluation/Matrix bvd_renewal_call T200_L20_S1                                     |                   | 7.51 ± 0.3 μs      |                            |
| Evaluation/Matrix renewal T200_L20_S1                                              |                   | 3.2 ± 1.7 μs       |                            |
| AD gradients/Matrix strata_mixing T200_L20_S5/Mooncake reverse                     |                   | 0.0833 ± 0.0024 ms |                            |
| Evaluation/Matrix tv_piecewise_primary_k5 T200_L20_S1                              |                   | 2.79 ± 2.8 μs      |                            |
| Evaluation/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1                    |                   | 3.97 ± 2.9 μs      |                            |
| AD gradients/Matrix delay_fixed T200_L20_S1/Enzyme reverse                         |                   | 4.52 ± 6.3 μs      |                            |
| AD gradients/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/Mooncake reverse |                   | 25.2 ± 9.9 μs      |                            |
| AD gradients/Matrix random_walk T30_L1_S1/Mooncake reverse                         |                   | 0.911 ± 0.21 μs    |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S5/Mooncake reverse                  |                   | 0.132 ± 0.0062 ms  |                            |
| AD gradients/Matrix tv_piecewise_secondary_k5 T200_L20_S1/Enzyme reverse           |                   | 13.8 ± 10 μs       |                            |
| time_to_load                                                                       | 0.242 ± 0.0019 s  | 0.397 ± 0.0037 s   | 0.608 ± 0.0074             |

|                                                                                    | v0.1.0                | 687c75aaa99a53...         | v0.1.0 / 687c75aaa99a53... |
|:-----------------------------------------------------------------------------------|:---------------------:|:-------------------------:|:--------------------------:|
| Convolution body/BLAS axpy per lag                                                 | 0  allocs: 0 B        | 0  allocs: 0 B            |                            |
| Convolution body/native axpy per lag                                               | 0  allocs: 0 B        | 0  allocs: 0 B            |                            |
| Convolution body/package                                                           | 0  allocs: 0 B        | 0  allocs: 0 B            |                            |
| AD gradients/Matrix bvd_renewal_call T200_L20_S1/Mooncake reverse                  |                       | 0.055 k allocs: 30.1 kB   |                            |
| Evaluation/Matrix delay_fixed T200_L20_S1                                          |                       | 9  allocs: 5.33 kB        |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S1/ForwardDiff                       |                       | 1.89 k allocs: 7.91 MB    |                            |
| AD gradients/Matrix tv_piecewise_primary_k5 T200_L20_S1/Mooncake reverse           |                       | 0.089 k allocs: 0.035 MB  |                            |
| AD gradients/Matrix delay_fixed T200_L20_S1/ForwardDiff                            |                       | 0.182 k allocs: 0.842 MB  |                            |
| AD gradients/Matrix conv_fixed T200_L20_S1/ForwardDiff                             |                       | 0.23 k allocs: 1.18 MB    |                            |
| AD gradients/Matrix delay_fixed T200_L20_S1/Mooncake reverse                       |                       | 24  allocs: 15.9 kB       |                            |
| AD gradients/Matrix random_walk T30_L1_S1/ForwardDiff                              |                       | 20  allocs: 17.6 kB       |                            |
| AD gradients/Matrix overview T200_L20_S3/ForwardDiff                               |                       | 1.05 k allocs: 9.33 MB    |                            |
| AD gradients/Matrix bvd_patch T200_L20_S5/Mooncake reverse                         |                       | 0.159 k allocs: 0.13 MB   |                            |
| AD gradients/Matrix tv_piecewise_secondary_k5 T200_L20_S1/Mooncake reverse         |                       | 0.089 k allocs: 0.035 MB  |                            |
| AD gradients/Matrix random_walk T30_L1_S1/Enzyme reverse                           |                       | 9  allocs: 1.47 kB        |                            |
| AD gradients/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/Enzyme reverse   |                       | 0.105 k allocs: 29.9 kB   |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S1/Mooncake reverse                  |                       | 0.164 k allocs: 0.0598 MB |                            |
| AD gradients/Matrix bvd_renewal_call T200_L20_S1/Enzyme reverse                    |                       | 0.053 k allocs: 28.5 kB   |                            |
| AD gradients/Matrix renewal T200_L20_S1/Mooncake reverse                           |                       | 0.032 k allocs: 16.7 kB   |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S5/Enzyme reverse                    |                       | 0.154 k allocs: 0.288 MB  |                            |
| Evaluation/Matrix bvd_patches_call T200_L20_S5                                     |                       | 0.045 k allocs: 0.0821 MB |                            |
| AD gradients/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/ForwardDiff        |                       | 1.52 k allocs: 2.54 MB    |                            |
| AD gradients/Matrix tv_piecewise_primary_k5 T200_L20_S1/ForwardDiff                |                       | 0.953 k allocs: 2.76 MB   |                            |
| Evaluation/Matrix strata_mixing T200_L20_S5                                        |                       | 23  allocs: 0.0331 MB     |                            |
| AD gradients/Matrix conv_fixed T200_L20_S1/Enzyme reverse                          |                       | 29  allocs: 14.4 kB       |                            |
| Evaluation/Matrix overview T200_L20_S3                                             |                       | 22  allocs: 20.1 kB       |                            |
| Evaluation/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1                      |                       | 0.041 k allocs: 11.3 kB   |                            |
| AD gradients/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/ForwardDiff      |                       | 1.52 k allocs: 2.65 MB    |                            |
| AD gradients/Matrix bvd_patch T200_L20_S5/Enzyme reverse                           |                       | 0.12 k allocs: 0.135 MB   |                            |
| Evaluation/Matrix conv_fixed T200_L20_S1                                           |                       | 9  allocs: 5.14 kB        |                            |
| Evaluation/Matrix tv_piecewise_secondary_k5 T200_L20_S1                            |                       | 27  allocs: 9.73 kB       |                            |
| AD gradients/Matrix strata_mixing T200_L20_S5/Enzyme reverse                       |                       | 0.084 k allocs: 0.134 MB  |                            |
| AD gradients/Matrix tv_piecewise_secondary_k5 T200_L20_S1/ForwardDiff              |                       | 0.953 k allocs: 2.76 MB   |                            |
| AD gradients/Matrix bvd_patch T200_L20_S5/ForwardDiff                              |                       | 3.36 k allocs: 31.4 MB    |                            |
| AD gradients/Matrix tv_piecewise_primary_k5 T200_L20_S1/Enzyme reverse             |                       | 0.077 k allocs: 26.8 kB   |                            |
| AD gradients/Matrix conv_fixed T200_L20_S1/Mooncake reverse                        |                       | 0.036 k allocs: 18.4 kB   |                            |
| AD gradients/Matrix bvd_renewal_call T200_L20_S1/ForwardDiff                       |                       | 0.465 k allocs: 2.03 MB   |                            |
| AD gradients/Matrix overview T200_L20_S3/Enzyme reverse                            |                       | 0.092 k allocs: 0.074 MB  |                            |
| Evaluation/Matrix bvd_patch T200_L20_S5                                            |                       | 0.033 k allocs: 0.0338 MB |                            |
| AD gradients/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/Enzyme reverse     |                       | 0.105 k allocs: 28.9 kB   |                            |
| AD gradients/Matrix overview T200_L20_S3/Mooncake reverse                          |                       | 0.079 k allocs: 0.0695 MB |                            |
| AD gradients/Matrix renewal T200_L20_S1/Enzyme reverse                             |                       | 31  allocs: 20.1 kB       |                            |
| AD gradients/Matrix renewal T200_L20_S1/ForwardDiff                                |                       | 0.322 k allocs: 1.32 MB   |                            |
| AD gradients/Matrix strata_mixing T200_L20_S5/ForwardDiff                          |                       | 2.31 k allocs: 30.9 MB    |                            |
| Evaluation/Matrix bvd_patches_call T200_L20_S1                                     |                       | 0.038 k allocs: 17.9 kB   |                            |
| AD gradients/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/Mooncake reverse   |                       | 0.116 k allocs: 0.034 MB  |                            |
| Evaluation/Matrix random_walk T30_L1_S1                                            |                       | 4  allocs: 0.594 kB       |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S5/ForwardDiff                       |                       | 9.02 k allocs: 0.182 GB   |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S1/Enzyme reverse                    |                       | 0.134 k allocs: 0.0635 MB |                            |
| Evaluation/Matrix bvd_renewal_call T200_L20_S1                                     |                       | 15  allocs: 7.73 kB       |                            |
| Evaluation/Matrix renewal T200_L20_S1                                              |                       | 11  allocs: 5.53 kB       |                            |
| AD gradients/Matrix strata_mixing T200_L20_S5/Mooncake reverse                     |                       | 0.134 k allocs: 0.12 MB   |                            |
| Evaluation/Matrix tv_piecewise_primary_k5 T200_L20_S1                              |                       | 27  allocs: 9.73 kB       |                            |
| Evaluation/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1                    |                       | 0.041 k allocs: 11.7 kB   |                            |
| AD gradients/Matrix delay_fixed T200_L20_S1/Enzyme reverse                         |                       | 24  allocs: 16 kB         |                            |
| AD gradients/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/Mooncake reverse |                       | 0.116 k allocs: 0.0355 MB |                            |
| AD gradients/Matrix random_walk T30_L1_S1/Mooncake reverse                         |                       | 14  allocs: 1.86 kB       |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S5/Mooncake reverse                  |                       | 0.187 k allocs: 0.262 MB  |                            |
| AD gradients/Matrix tv_piecewise_secondary_k5 T200_L20_S1/Enzyme reverse           |                       | 0.077 k allocs: 26.8 kB   |                            |
| time_to_load                                                                       | 0.2 k allocs: 11.8 kB | 0.2 k allocs: 11.8 kB     | 1                          |

