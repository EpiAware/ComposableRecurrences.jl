|                                                                                    | v0.1.0            | 00f1d1d401e96e...  | v0.1.0 / 00f1d1d401e96e... |
|:-----------------------------------------------------------------------------------|:-----------------:|:------------------:|:--------------------------:|
| Convolution body/BLAS axpy per lag                                                 | 0.711 ± 0.0062 μs | 0.703 ± 0.006 μs   | 1.01 ± 0.012               |
| Convolution body/native axpy per lag                                               | 0.419 ± 0.0071 μs | 0.418 ± 0.0058 μs  | 1 ± 0.022                  |
| Convolution body/package                                                           | 0.711 ± 0.006 μs  | 0.321 ± 0.0082 μs  | 2.22 ± 0.06                |
| AD gradients/Matrix bvd_renewal_call T200_L20_S1/Mooncake reverse                  |                   | 20 ± 0.7 μs        |                            |
| Evaluation/Matrix delay_fixed T200_L20_S1                                          |                   | 1.06 ± 1.5 μs      |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S1/ForwardDiff                       |                   | 1.21 ± 0.63 ms     |                            |
| AD gradients/Matrix tv_piecewise_primary_k5 T200_L20_S1/Mooncake reverse           |                   | 18.4 ± 7.6 μs      |                            |
| AD gradients/Matrix delay_fixed T200_L20_S1/ForwardDiff                            |                   | 0.263 ± 0.017 ms   |                            |
| AD gradients/Matrix conv_fixed T200_L20_S1/ForwardDiff                             |                   | 0.238 ± 0.022 ms   |                            |
| AD gradients/Matrix delay_fixed T200_L20_S1/Mooncake reverse                       |                   | 9.36 ± 3.8 μs      |                            |
| AD gradients/Matrix random_walk T30_L1_S1/ForwardDiff                              |                   | 5.8 ± 1.3 μs       |                            |
| AD gradients/Matrix overview T200_L20_S3/ForwardDiff                               |                   | 2.92 ± 0.54 ms     |                            |
| AD gradients/Matrix bvd_patch T200_L20_S5/Mooncake reverse                         |                   | 0.103 ± 0.0068 ms  |                            |
| AD gradients/Matrix tv_piecewise_secondary_k5 T200_L20_S1/Mooncake reverse         |                   | 18.4 ± 7.9 μs      |                            |
| AD gradients/Matrix random_walk T30_L1_S1/Enzyme reverse                           |                   | 0.251 ± 0.049 μs   |                            |
| AD gradients/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/Enzyme reverse   |                   | 21.8 ± 10 μs       |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S1/Mooncake reverse                  |                   | 0.046 ± 0.0022 ms  |                            |
| AD gradients/Matrix bvd_renewal_call T200_L20_S1/Enzyme reverse                    |                   | 19.6 ± 7.6 μs      |                            |
| AD gradients/Matrix renewal T200_L20_S1/Mooncake reverse                           |                   | 14.5 ± 4 μs        |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S5/Enzyme reverse                    |                   | 0.14 ± 0.0089 ms   |                            |
| Evaluation/Matrix bvd_patches_call T200_L20_S5                                     |                   | 0.0604 ± 0.0031 ms |                            |
| AD gradients/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/ForwardDiff        |                   | 0.499 ± 0.041 ms   |                            |
| AD gradients/Matrix tv_piecewise_primary_k5 T200_L20_S1/ForwardDiff                |                   | 0.435 ± 0.038 ms   |                            |
| Evaluation/Matrix strata_mixing T200_L20_S5                                        |                   | 0.0317 ± 0.002 ms  |                            |
| AD gradients/Matrix conv_fixed T200_L20_S1/Enzyme reverse                          |                   | 5.84 ± 5.4 μs      |                            |
| Evaluation/Matrix overview T200_L20_S3                                             |                   | 19.8 ± 1.7 μs      |                            |
| Evaluation/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1                      |                   | 6.99 ± 0.92 μs     |                            |
| AD gradients/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/ForwardDiff      |                   | 0.508 ± 0.035 ms   |                            |
| AD gradients/Matrix bvd_patch T200_L20_S5/Enzyme reverse                           |                   | 0.109 ± 0.0096 ms  |                            |
| Evaluation/Matrix conv_fixed T200_L20_S1                                           |                   | 2.38 ± 1.5 μs      |                            |
| Evaluation/Matrix tv_piecewise_secondary_k5 T200_L20_S1                            |                   | 2.52 ± 2.9 μs      |                            |
| AD gradients/Matrix strata_mixing T200_L20_S5/Enzyme reverse                       |                   | 0.0812 ± 0.0033 ms |                            |
| AD gradients/Matrix tv_piecewise_secondary_k5 T200_L20_S1/ForwardDiff              |                   | 0.416 ± 0.035 ms   |                            |
| AD gradients/Matrix bvd_patch T200_L20_S5/ForwardDiff                              |                   | 10.8 ± 0.17 ms     |                            |
| AD gradients/Matrix tv_piecewise_primary_k5 T200_L20_S1/Enzyme reverse             |                   | 13 ± 8.5 μs        |                            |
| AD gradients/Matrix conv_fixed T200_L20_S1/Mooncake reverse                        |                   | 9.8 ± 4.2 μs       |                            |
| AD gradients/Matrix bvd_renewal_call T200_L20_S1/ForwardDiff                       |                   | 0.478 ± 0.049 ms   |                            |
| AD gradients/Matrix overview T200_L20_S3/Enzyme reverse                            |                   | 0.0459 ± 0.0043 ms |                            |
| Evaluation/Matrix bvd_patch T200_L20_S5                                            |                   | 0.0454 ± 0.0019 ms |                            |
| AD gradients/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/Enzyme reverse     |                   | 25.7 ± 9.7 μs      |                            |
| AD gradients/Matrix overview T200_L20_S3/Mooncake reverse                          |                   | 0.0502 ± 0.0037 ms |                            |
| AD gradients/Matrix renewal T200_L20_S1/Enzyme reverse                             |                   | 9.16 ± 0.45 μs     |                            |
| AD gradients/Matrix renewal T200_L20_S1/ForwardDiff                                |                   | 0.316 ± 0.027 ms   |                            |
| AD gradients/Matrix strata_mixing T200_L20_S5/ForwardDiff                          |                   | 10.4 ± 0.24 ms     |                            |
| Evaluation/Matrix bvd_patches_call T200_L20_S1                                     |                   | 19.4 ± 4.7 μs      |                            |
| AD gradients/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/Mooncake reverse   |                   | 24.2 ± 7.4 μs      |                            |
| Evaluation/Matrix random_walk T30_L1_S1                                            |                   | 0.101 ± 0.011 μs   |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S5/ForwardDiff                       |                   | 0.0343 ± 0.0014 s  |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S1/Enzyme reverse                    |                   | 0.061 ± 0.015 ms   |                            |
| Evaluation/Matrix bvd_renewal_call T200_L20_S1                                     |                   | 8.97 ± 0.32 μs     |                            |
| Evaluation/Matrix renewal T200_L20_S1                                              |                   | 3.71 ± 0.27 μs     |                            |
| AD gradients/Matrix strata_mixing T200_L20_S5/Mooncake reverse                     |                   | 0.0883 ± 0.004 ms  |                            |
| Evaluation/Matrix tv_piecewise_primary_k5 T200_L20_S1                              |                   | 3 ± 2.9 μs         |                            |
| Evaluation/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1                    |                   | 5.06 ± 3.3 μs      |                            |
| AD gradients/Matrix delay_fixed T200_L20_S1/Enzyme reverse                         |                   | 3.71 ± 5.6 μs      |                            |
| AD gradients/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/Mooncake reverse |                   | 23.6 ± 7.8 μs      |                            |
| AD gradients/Matrix random_walk T30_L1_S1/Mooncake reverse                         |                   | 0.895 ± 0.14 μs    |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S5/Mooncake reverse                  |                   | 0.136 ± 0.0061 ms  |                            |
| AD gradients/Matrix tv_piecewise_secondary_k5 T200_L20_S1/Enzyme reverse           |                   | 12 ± 8.3 μs        |                            |
| time_to_load                                                                       | 0.239 ± 0.0025 s  | 0.392 ± 0.0005 s   | 0.611 ± 0.0065             |

|                                                                                    | v0.1.0                | 00f1d1d401e96e...         | v0.1.0 / 00f1d1d401e96e... |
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

