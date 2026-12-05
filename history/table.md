|                                                                                    | v0.1.0             | 4c1f2d52dcdd55...  | v0.1.0 / 4c1f2d52dcdd55... |
|:-----------------------------------------------------------------------------------|:------------------:|:------------------:|:--------------------------:|
| Convolution body/BLAS axpy per lag                                                 | 0.433 ± 0.021 μs   | 0.521 ± 0.013 μs   | 0.83 ± 0.045               |
| Convolution body/native axpy per lag                                               | 0.419 ± 0.00028 μs | 0.409 ± 0.011 μs   | 1.03 ± 0.028               |
| Convolution body/package                                                           | 0.433 ± 0.023 μs   | 0.329 ± 0.0089 μs  | 1.32 ± 0.077               |
| AD gradients/Matrix bvd_renewal_call T200_L20_S1/Mooncake reverse                  |                    | 27.8 ± 0.63 μs     |                            |
| Evaluation/Matrix delay_fixed T200_L20_S1                                          |                    | 1.24 ± 1.1 μs      |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S1/ForwardDiff                       |                    | 1.49 ± 0.43 ms     |                            |
| AD gradients/Matrix tv_piecewise_primary_k5 T200_L20_S1/Mooncake reverse           |                    | 26.9 ± 12 μs       |                            |
| AD gradients/Matrix delay_fixed T200_L20_S1/ForwardDiff                            |                    | 0.423 ± 0.043 ms   |                            |
| AD gradients/Matrix conv_fixed T200_L20_S1/ForwardDiff                             |                    | 0.309 ± 0.035 ms   |                            |
| AD gradients/Matrix delay_fixed T200_L20_S1/Mooncake reverse                       |                    | 8.76 ± 4.9 μs      |                            |
| AD gradients/Matrix random_walk T30_L1_S1/ForwardDiff                              |                    | 4.47 ± 5.2 μs      |                            |
| AD gradients/Matrix overview T200_L20_S3/ForwardDiff                               |                    | 3.21 ± 0.45 ms     |                            |
| AD gradients/Matrix bvd_patch T200_L20_S5/Mooncake reverse                         |                    | 0.165 ± 0.0083 ms  |                            |
| AD gradients/Matrix tv_piecewise_secondary_k5 T200_L20_S1/Mooncake reverse         |                    | 26.4 ± 12 μs       |                            |
| AD gradients/Matrix random_walk T30_L1_S1/Enzyme reverse                           |                    | 0.241 ± 0.03 μs    |                            |
| AD gradients/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/Enzyme reverse   |                    | 16.8 ± 10 μs       |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S1/Mooncake reverse                  |                    | 0.0723 ± 0.0016 ms |                            |
| AD gradients/Matrix bvd_renewal_call T200_L20_S1/Enzyme reverse                    |                    | 19 ± 0.81 μs       |                            |
| AD gradients/Matrix renewal T200_L20_S1/Mooncake reverse                           |                    | 15.9 ± 4.2 μs      |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S5/Enzyme reverse                    |                    | 0.14 ± 0.0082 ms   |                            |
| Evaluation/Matrix bvd_patches_call T200_L20_S5                                     |                    | 0.0493 ± 0.0044 ms |                            |
| AD gradients/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/ForwardDiff        |                    | 0.635 ± 0.048 ms   |                            |
| AD gradients/Matrix tv_piecewise_primary_k5 T200_L20_S1/ForwardDiff                |                    | 0.539 ± 0.064 ms   |                            |
| Evaluation/Matrix strata_mixing T200_L20_S5                                        |                    | 29.7 ± 2.9 μs      |                            |
| AD gradients/Matrix conv_fixed T200_L20_S1/Enzyme reverse                          |                    | 3.3 ± 4.3 μs       |                            |
| Evaluation/Matrix overview T200_L20_S3                                             |                    | 18.5 ± 2.2 μs      |                            |
| Evaluation/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1                      |                    | 5.68 ± 0.6 μs      |                            |
| AD gradients/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/ForwardDiff      |                    | 0.84 ± 0.065 ms    |                            |
| AD gradients/Matrix bvd_patch T200_L20_S5/Enzyme reverse                           |                    | 0.109 ± 0.0091 ms  |                            |
| Evaluation/Matrix conv_fixed T200_L20_S1                                           |                    | 2 ± 1 μs           |                            |
| Evaluation/Matrix tv_piecewise_secondary_k5 T200_L20_S1                            |                    | 2.21 ± 2.1 μs      |                            |
| AD gradients/Matrix strata_mixing T200_L20_S5/Enzyme reverse                       |                    | 0.0806 ± 0.0033 ms |                            |
| AD gradients/Matrix tv_piecewise_secondary_k5 T200_L20_S1/ForwardDiff              |                    | 0.543 ± 0.069 ms   |                            |
| AD gradients/Matrix bvd_patch T200_L20_S5/ForwardDiff                              |                    | 15 ± 0.58 ms       |                            |
| AD gradients/Matrix tv_piecewise_primary_k5 T200_L20_S1/Enzyme reverse             |                    | 17.2 ± 7.3 μs      |                            |
| AD gradients/Matrix conv_fixed T200_L20_S1/Mooncake reverse                        |                    | 12.2 ± 6.6 μs      |                            |
| AD gradients/Matrix bvd_renewal_call T200_L20_S1/ForwardDiff                       |                    | 0.611 ± 0.068 ms   |                            |
| AD gradients/Matrix overview T200_L20_S3/Enzyme reverse                            |                    | 0.046 ± 0.0041 ms  |                            |
| Evaluation/Matrix bvd_patch T200_L20_S5                                            |                    | 0.0391 ± 0.0027 ms |                            |
| AD gradients/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/Enzyme reverse     |                    | 24.4 ± 9.5 μs      |                            |
| AD gradients/Matrix overview T200_L20_S3/Mooncake reverse                          |                    | 0.0708 ± 0.0026 ms |                            |
| AD gradients/Matrix renewal T200_L20_S1/Enzyme reverse                             |                    | 9.03 ± 0.43 μs     |                            |
| AD gradients/Matrix renewal T200_L20_S1/ForwardDiff                                |                    | 0.53 ± 0.027 ms    |                            |
| AD gradients/Matrix strata_mixing T200_L20_S5/ForwardDiff                          |                    | 12.3 ± 0.43 ms     |                            |
| Evaluation/Matrix bvd_patches_call T200_L20_S1                                     |                    | 16.7 ± 3.4 μs      |                            |
| AD gradients/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/Mooncake reverse   |                    | 29.7 ± 12 μs       |                            |
| Evaluation/Matrix random_walk T30_L1_S1                                            |                    | 0.096 ± 0.089 μs   |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S5/ForwardDiff                       |                    | 0.0418 ± 0.0014 s  |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S1/Enzyme reverse                    |                    | 0.0492 ± 0.0013 ms |                            |
| Evaluation/Matrix bvd_renewal_call T200_L20_S1                                     |                    | 9.4 ± 0.38 μs      |                            |
| Evaluation/Matrix renewal T200_L20_S1                                              |                    | 3.26 ± 1.2 μs      |                            |
| AD gradients/Matrix strata_mixing T200_L20_S5/Mooncake reverse                     |                    | 0.133 ± 0.0031 ms  |                            |
| Evaluation/Matrix tv_piecewise_primary_k5 T200_L20_S1                              |                    | 2.7 ± 2.1 μs       |                            |
| Evaluation/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1                    |                    | 4.26 ± 2.6 μs      |                            |
| AD gradients/Matrix delay_fixed T200_L20_S1/Enzyme reverse                         |                    | 3.64 ± 5.4 μs      |                            |
| AD gradients/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/Mooncake reverse |                    | 27.5 ± 12 μs       |                            |
| AD gradients/Matrix random_walk T30_L1_S1/Mooncake reverse                         |                    | 1.18 ± 0.11 μs     |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S5/Mooncake reverse                  |                    | 0.202 ± 0.0089 ms  |                            |
| AD gradients/Matrix tv_piecewise_secondary_k5 T200_L20_S1/Enzyme reverse           |                    | 13.2 ± 8.6 μs      |                            |
| time_to_load                                                                       | 0.239 ± 0.00029 s  | 0.389 ± 0.0014 s   | 0.614 ± 0.0024             |

|                                                                                    | v0.1.0                | 4c1f2d52dcdd55...         | v0.1.0 / 4c1f2d52dcdd55... |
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

