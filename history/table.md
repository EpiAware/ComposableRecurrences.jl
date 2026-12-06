|                                                                                    | v0.1.0            | 0e0d06e7a8afa6...  | v0.1.0 / 0e0d06e7a8afa6... |
|:-----------------------------------------------------------------------------------|:-----------------:|:------------------:|:--------------------------:|
| Convolution body/BLAS axpy per lag                                                 | 0.793 ± 0.0063 μs | 0.558 ± 0.0051 μs  | 1.42 ± 0.017               |
| Convolution body/native axpy per lag                                               | 0.499 ± 0.0071 μs | 0.392 ± 0.013 μs   | 1.27 ± 0.047               |
| Convolution body/package                                                           | 0.791 ± 0.008 μs  | 0.196 ± 0.0045 μs  | 4.04 ± 0.1                 |
| AD gradients/Matrix bvd_renewal_call T200_L20_S1/Mooncake reverse                  |                   | 23.4 ± 0.7 μs      |                            |
| Evaluation/Matrix delay_fixed T200_L20_S1                                          |                   | 1.04 ± 1.4 μs      |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S1/ForwardDiff                       |                   | 1.66 ± 0.62 ms     |                            |
| AD gradients/Matrix tv_piecewise_primary_k5 T200_L20_S1/Mooncake reverse           |                   | 22.2 ± 11 μs       |                            |
| AD gradients/Matrix delay_fixed T200_L20_S1/ForwardDiff                            |                   | 0.477 ± 0.017 ms   |                            |
| AD gradients/Matrix conv_fixed T200_L20_S1/ForwardDiff                             |                   | 0.364 ± 0.017 ms   |                            |
| AD gradients/Matrix delay_fixed T200_L20_S1/Mooncake reverse                       |                   | 9.57 ± 5.2 μs      |                            |
| AD gradients/Matrix random_walk T30_L1_S1/ForwardDiff                              |                   | 9.12 ± 5.4 μs      |                            |
| AD gradients/Matrix overview T200_L20_S3/ForwardDiff                               |                   | 3.36 ± 0.68 ms     |                            |
| AD gradients/Matrix bvd_patch T200_L20_S5/Mooncake reverse                         |                   | 0.13 ± 0.005 ms    |                            |
| AD gradients/Matrix tv_piecewise_secondary_k5 T200_L20_S1/Mooncake reverse         |                   | 24.3 ± 11 μs       |                            |
| AD gradients/Matrix random_walk T30_L1_S1/Enzyme reverse                           |                   | 0.231 ± 0.051 μs   |                            |
| AD gradients/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/Enzyme reverse   |                   | 15.7 ± 9.2 μs      |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S1/Mooncake reverse                  |                   | 0.0589 ± 0.0016 ms |                            |
| AD gradients/Matrix bvd_renewal_call T200_L20_S1/Enzyme reverse                    |                   | 16.7 ± 0.9 μs      |                            |
| AD gradients/Matrix renewal T200_L20_S1/Mooncake reverse                           |                   | 13.9 ± 5.2 μs      |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S5/Enzyme reverse                    |                   | 0.114 ± 0.0074 ms  |                            |
| Evaluation/Matrix bvd_patches_call T200_L20_S5                                     |                   | 0.0465 ± 0.002 ms  |                            |
| AD gradients/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/ForwardDiff        |                   | 0.719 ± 0.045 ms   |                            |
| AD gradients/Matrix tv_piecewise_primary_k5 T200_L20_S1/ForwardDiff                |                   | 0.649 ± 0.045 ms   |                            |
| Evaluation/Matrix strata_mixing T200_L20_S5                                        |                   | 25.9 ± 10 μs       |                            |
| AD gradients/Matrix conv_fixed T200_L20_S1/Enzyme reverse                          |                   | 6.6 ± 4.9 μs       |                            |
| Evaluation/Matrix overview T200_L20_S3                                             |                   | 15.4 ± 1.3 μs      |                            |
| Evaluation/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1                      |                   | 5.41 ± 1.3 μs      |                            |
| AD gradients/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/ForwardDiff      |                   | 0.964 ± 0.047 ms   |                            |
| AD gradients/Matrix bvd_patch T200_L20_S5/Enzyme reverse                           |                   | 0.0893 ± 0.0076 ms |                            |
| Evaluation/Matrix conv_fixed T200_L20_S1                                           |                   | 0.972 ± 0.27 μs    |                            |
| Evaluation/Matrix tv_piecewise_secondary_k5 T200_L20_S1                            |                   | 2.26 ± 2.6 μs      |                            |
| AD gradients/Matrix strata_mixing T200_L20_S5/Enzyme reverse                       |                   | 0.0708 ± 0.0037 ms |                            |
| AD gradients/Matrix tv_piecewise_secondary_k5 T200_L20_S1/ForwardDiff              |                   | 0.641 ± 0.041 ms   |                            |
| AD gradients/Matrix bvd_patch T200_L20_S5/ForwardDiff                              |                   | 16.3 ± 0.62 ms     |                            |
| AD gradients/Matrix tv_piecewise_primary_k5 T200_L20_S1/Enzyme reverse             |                   | 12.8 ± 8 μs        |                            |
| AD gradients/Matrix conv_fixed T200_L20_S1/Mooncake reverse                        |                   | 8.38 ± 5.5 μs      |                            |
| AD gradients/Matrix bvd_renewal_call T200_L20_S1/ForwardDiff                       |                   | 0.656 ± 0.057 ms   |                            |
| AD gradients/Matrix overview T200_L20_S3/Enzyme reverse                            |                   | 0.0402 ± 0.0072 ms |                            |
| Evaluation/Matrix bvd_patch T200_L20_S5                                            |                   | 0.0346 ± 0.0015 ms |                            |
| AD gradients/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/Enzyme reverse     |                   | 20.3 ± 9 μs        |                            |
| AD gradients/Matrix overview T200_L20_S3/Mooncake reverse                          |                   | 0.0641 ± 0.0029 ms |                            |
| AD gradients/Matrix renewal T200_L20_S1/Enzyme reverse                             |                   | 7.85 ± 0.5 μs      |                            |
| AD gradients/Matrix renewal T200_L20_S1/ForwardDiff                                |                   | 0.608 ± 0.026 ms   |                            |
| AD gradients/Matrix strata_mixing T200_L20_S5/ForwardDiff                          |                   | 13.9 ± 0.8 ms      |                            |
| Evaluation/Matrix bvd_patches_call T200_L20_S1                                     |                   | 16.4 ± 3.4 μs      |                            |
| AD gradients/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/Mooncake reverse   |                   | 25.1 ± 10 μs       |                            |
| Evaluation/Matrix random_walk T30_L1_S1                                            |                   | 0.08 ± 0.03 μs     |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S5/ForwardDiff                       |                   | 0.05 ± 0.0015 s    |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S1/Enzyme reverse                    |                   | 0.0425 ± 0.0018 ms |                            |
| Evaluation/Matrix bvd_renewal_call T200_L20_S1                                     |                   | 7.54 ± 0.3 μs      |                            |
| Evaluation/Matrix renewal T200_L20_S1                                              |                   | 3.31 ± 1.7 μs      |                            |
| AD gradients/Matrix strata_mixing T200_L20_S5/Mooncake reverse                     |                   | 0.109 ± 0.0033 ms  |                            |
| Evaluation/Matrix tv_piecewise_primary_k5 T200_L20_S1                              |                   | 2.71 ± 2.7 μs      |                            |
| Evaluation/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1                    |                   | 4.64 ± 3.9 μs      |                            |
| AD gradients/Matrix delay_fixed T200_L20_S1/Enzyme reverse                         |                   | 6.82 ± 5 μs        |                            |
| AD gradients/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/Mooncake reverse |                   | 22.4 ± 11 μs       |                            |
| AD gradients/Matrix random_walk T30_L1_S1/Mooncake reverse                         |                   | 1.05 ± 0.19 μs     |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S5/Mooncake reverse                  |                   | 0.167 ± 0.0066 ms  |                            |
| AD gradients/Matrix tv_piecewise_secondary_k5 T200_L20_S1/Enzyme reverse           |                   | 15.3 ± 8.2 μs      |                            |
| time_to_load                                                                       | 0.19 ± 0.00062 s  | 0.32 ± 0.0015 s    | 0.596 ± 0.0034             |

|                                                                                    | v0.1.0                | 0e0d06e7a8afa6...         | v0.1.0 / 0e0d06e7a8afa6... |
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

