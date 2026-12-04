|                                                                                    | v0.1.0             | 6ef2937870c30a...  | v0.1.0 / 6ef2937870c30a... |
|:-----------------------------------------------------------------------------------|:------------------:|:------------------:|:--------------------------:|
| AD gradients/Matrix bvd_renewal_call T200_L20_S1/Enzyme reverse                    | 0.065 ± 0.011 ms   | 21 ± 7 μs          | 3.09 ± 1.2                 |
| AD gradients/Matrix bvd_renewal_call T200_L20_S1/ForwardDiff                       | 1.76 ± 0.043 ms    | 0.495 ± 0.02 ms    | 3.55 ± 0.17                |
| AD gradients/Matrix bvd_renewal_call T200_L20_S1/Mooncake reverse                  | 0.095 ± 0.021 ms   | 26.2 ± 3 μs        | 3.62 ± 0.89                |
| AD gradients/Matrix conv_fixed T200_L20_S1/Enzyme reverse                          | 18.1 ± 4.9 μs      | 3.29 ± 3 μs        | 5.5 ± 5.2                  |
| AD gradients/Matrix conv_fixed T200_L20_S1/ForwardDiff                             | 1.05 ± 0.042 ms    | 0.253 ± 0.028 ms   | 4.14 ± 0.48                |
| AD gradients/Matrix conv_fixed T200_L20_S1/Mooncake reverse                        | 0.045 ± 0.019 ms   | 10.3 ± 1.7 μs      | 4.38 ± 2                   |
| AD gradients/Matrix delay_fixed T200_L20_S1/Enzyme reverse                         | 16.5 ± 4.5 μs      | 3.62 ± 3.6 μs      | 4.55 ± 4.7                 |
| AD gradients/Matrix delay_fixed T200_L20_S1/ForwardDiff                            | 1.21 ± 0.49 ms     | 0.306 ± 0.026 ms   | 3.96 ± 1.6                 |
| AD gradients/Matrix delay_fixed T200_L20_S1/Mooncake reverse                       | 31.4 ± 3.1 μs      | 10.2 ± 2.3 μs      | 3.07 ± 0.75                |
| AD gradients/Matrix overview T200_L20_S3/Enzyme reverse                            | 0.33 ± 0.017 ms    | 0.0344 ± 0.022 ms  | 9.6 ± 6.1                  |
| AD gradients/Matrix overview T200_L20_S3/ForwardDiff                               | 19 ± 3.2 ms        | 2.29 ± 0.15 ms     | 8.29 ± 1.5                 |
| AD gradients/Matrix overview T200_L20_S3/Mooncake reverse                          | 0.375 ± 0.038 ms   | 0.0458 ± 0.003 ms  | 8.17 ± 0.99                |
| AD gradients/Matrix random_walk T30_L1_S1/Enzyme reverse                           | 4.16 ± 0.65 μs     | 0.17 ± 0.05 μs     | 24.4 ± 8.1                 |
| AD gradients/Matrix random_walk T30_L1_S1/ForwardDiff                              | 7.49 ± 1.8 μs      | 3.99 ± 0.68 μs     | 1.88 ± 0.55                |
| AD gradients/Matrix random_walk T30_L1_S1/Mooncake reverse                         | 10.2 ± 1.6 μs      | 0.782 ± 0.02 μs    | 13 ± 2.1                   |
| AD gradients/Matrix renewal T200_L20_S1/Enzyme reverse                             | 27.4 ± 1.5 μs      | 7.43 ± 0.68 μs     | 3.69 ± 0.39                |
| AD gradients/Matrix renewal T200_L20_S1/ForwardDiff                                | 1.38 ± 0.025 ms    | 0.449 ± 0.38 ms    | 3.07 ± 2.6                 |
| AD gradients/Matrix renewal T200_L20_S1/Mooncake reverse                           | 0.0604 ± 0.0098 ms | 11.2 ± 0.61 μs     | 5.39 ± 0.92                |
| AD gradients/Matrix strata_mixing T200_L20_S5/Enzyme reverse                       | 0.524 ± 0.03 ms    | 0.0579 ± 0.0049 ms | 9.05 ± 0.93                |
| AD gradients/Matrix strata_mixing T200_L20_S5/ForwardDiff                          | 0.0395 ± 0.0032 s  | 11.5 ± 0.89 ms     | 3.44 ± 0.39                |
| AD gradients/Matrix strata_mixing T200_L20_S5/Mooncake reverse                     | 0.467 ± 0.04 ms    | 0.0823 ± 0.0042 ms | 5.67 ± 0.57                |
| Convolution body/BLAS axpy per lag                                                 | 0.465 ± 0.0073 μs  | 0.517 ± 0.0072 μs  | 0.9 ± 0.019                |
| Convolution body/native axpy per lag                                               | 0.35 ± 0.0065 μs   | 0.409 ± 0.0082 μs  | 0.856 ± 0.023              |
| Convolution body/package                                                           | 0.464 ± 0.006 μs   | 0.213 ± 0.0024 μs  | 2.17 ± 0.037               |
| Evaluation/Matrix bvd_renewal_call T200_L20_S1                                     | 11.2 ± 0.48 μs     | 6.65 ± 2.6 μs      | 1.69 ± 0.65                |
| Evaluation/Matrix conv_fixed T200_L20_S1                                           | 3.4 ± 0.31 μs      | 1.76 ± 0.82 μs     | 1.93 ± 0.91                |
| Evaluation/Matrix delay_fixed T200_L20_S1                                          | 3.4 ± 1.4 μs       | 0.972 ± 0.21 μs    | 3.49 ± 1.6                 |
| Evaluation/Matrix overview T200_L20_S3                                             | 24 ± 1.1 μs        | 11.9 ± 0.69 μs     | 2.01 ± 0.15                |
| Evaluation/Matrix random_walk T30_L1_S1                                            | 0.39 ± 0.3 μs      | 0.07 ± 0.11 μs     | 5.57 ± 9.7                 |
| Evaluation/Matrix renewal T200_L20_S1                                              | 3.67 ± 1.2 μs      | 2.24 ± 0.2 μs      | 1.63 ± 0.56                |
| Evaluation/Matrix strata_mixing T200_L20_S5                                        | 28.8 ± 1.5 μs      | 18.7 ± 9.4 μs      | 1.54 ± 0.78                |
| AD gradients/Matrix bvd_patches_call T200_L20_S1/ForwardDiff                       |                    | 1.17 ± 0.079 ms    |                            |
| AD gradients/Matrix bvd_patch T200_L20_S5/Mooncake reverse                         |                    | 0.1 ± 0.0077 ms    |                            |
| AD gradients/Matrix tv_piecewise_secondary_k5 T200_L20_S1/Mooncake reverse         |                    | 20.3 ± 3.3 μs      |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S1/Mooncake reverse                  |                    | 0.0447 ± 0.0017 ms |                            |
| AD gradients/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/ForwardDiff        |                    | 0.592 ± 0.024 ms   |                            |
| Evaluation/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1                      |                    | 5.19 ± 3.4 μs      |                            |
| AD gradients/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/ForwardDiff      |                    | 0.743 ± 0.032 ms   |                            |
| Evaluation/Matrix tv_piecewise_secondary_k5 T200_L20_S1                            |                    | 2.74 ± 2.3 μs      |                            |
| Evaluation/Matrix bvd_patch T200_L20_S5                                            |                    | 27.4 ± 9.5 μs      |                            |
| AD gradients/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/Mooncake reverse   |                    | 26.7 ± 3.1 μs      |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S1/Enzyme reverse                    |                    | 0.0341 ± 0.0015 ms |                            |
| Evaluation/Matrix tv_piecewise_primary_k5 T200_L20_S1                              |                    | 4.37 ± 1.5 μs      |                            |
| Evaluation/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1                    |                    | 5.49 ± 3 μs        |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S5/Mooncake reverse                  |                    | 0.131 ± 0.0092 ms  |                            |
| AD gradients/Matrix tv_piecewise_secondary_k5 T200_L20_S1/Enzyme reverse           |                    | 13.7 ± 7.4 μs      |                            |
| AD gradients/Matrix tv_piecewise_primary_k5 T200_L20_S1/Mooncake reverse           |                    | 20.3 ± 3.1 μs      |                            |
| AD gradients/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/Enzyme reverse   |                    | 18.4 ± 4.5 μs      |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S5/Enzyme reverse                    |                    | 0.0995 ± 0.0083 ms |                            |
| Evaluation/Matrix bvd_patches_call T200_L20_S5                                     |                    | 0.0365 ± 0.0018 ms |                            |
| AD gradients/Matrix tv_piecewise_primary_k5 T200_L20_S1/ForwardDiff                |                    | 0.506 ± 0.051 ms   |                            |
| AD gradients/Matrix bvd_patch T200_L20_S5/Enzyme reverse                           |                    | 0.0766 ± 0.01 ms   |                            |
| AD gradients/Matrix tv_piecewise_secondary_k5 T200_L20_S1/ForwardDiff              |                    | 0.499 ± 0.03 ms    |                            |
| AD gradients/Matrix bvd_patch T200_L20_S5/ForwardDiff                              |                    | 14 ± 3.3 ms        |                            |
| AD gradients/Matrix tv_piecewise_primary_k5 T200_L20_S1/Enzyme reverse             |                    | 13.4 ± 5.8 μs      |                            |
| AD gradients/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/Enzyme reverse     |                    | 21 ± 6.4 μs        |                            |
| Evaluation/Matrix bvd_patches_call T200_L20_S1                                     |                    | 15.9 ± 3.4 μs      |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S5/ForwardDiff                       |                    | 0.042 ± 0.0028 s   |                            |
| AD gradients/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/Mooncake reverse |                    | 23.8 ± 8.3 μs      |                            |
| time_to_load                                                                       | 0.182 ± 0.0043 s   | 0.288 ± 0.0045 s   | 0.632 ± 0.018              |

|                                                                                    | v0.1.0                    | 6ef2937870c30a...         | v0.1.0 / 6ef2937870c30a... |
|:-----------------------------------------------------------------------------------|:-------------------------:|:-------------------------:|:--------------------------:|
| AD gradients/Matrix bvd_renewal_call T200_L20_S1/Enzyme reverse                    | 0.118 k allocs: 0.0363 MB | 0.053 k allocs: 28.5 kB   | 1.31                       |
| AD gradients/Matrix bvd_renewal_call T200_L20_S1/ForwardDiff                       | 0.949 k allocs: 2.53 MB   | 0.465 k allocs: 2.03 MB   | 1.25                       |
| AD gradients/Matrix bvd_renewal_call T200_L20_S1/Mooncake reverse                  | 1.91 k allocs: 0.0821 MB  | 0.055 k allocs: 30.1 kB   | 2.8                        |
| AD gradients/Matrix conv_fixed T200_L20_S1/Enzyme reverse                          | 0.046 k allocs: 25.8 kB   | 29  allocs: 14.4 kB       | 1.78                       |
| AD gradients/Matrix conv_fixed T200_L20_S1/ForwardDiff                             | 0.344 k allocs: 1.93 MB   | 0.23 k allocs: 1.18 MB    | 1.64                       |
| AD gradients/Matrix conv_fixed T200_L20_S1/Mooncake reverse                        | 0.328 k allocs: 0.062 MB  | 0.036 k allocs: 18.4 kB   | 3.44                       |
| AD gradients/Matrix delay_fixed T200_L20_S1/Enzyme reverse                         | 0.044 k allocs: 23.1 kB   | 24  allocs: 16 kB         | 1.44                       |
| AD gradients/Matrix delay_fixed T200_L20_S1/ForwardDiff                            | 0.302 k allocs: 1.68 MB   | 0.182 k allocs: 0.842 MB  | 1.99                       |
| AD gradients/Matrix delay_fixed T200_L20_S1/Mooncake reverse                       | 0.328 k allocs: 0.0566 MB | 24  allocs: 15.9 kB       | 3.64                       |
| AD gradients/Matrix overview T200_L20_S3/Enzyme reverse                            | 1.51 k allocs: 0.235 MB   | 0.092 k allocs: 0.074 MB  | 3.18                       |
| AD gradients/Matrix overview T200_L20_S3/ForwardDiff                               | 2.71 k allocs: 24.9 MB    | 1.05 k allocs: 9.33 MB    | 2.66                       |
| AD gradients/Matrix overview T200_L20_S3/Mooncake reverse                          | 5.84 k allocs: 0.353 MB   | 0.079 k allocs: 0.0695 MB | 5.08                       |
| AD gradients/Matrix random_walk T30_L1_S1/Enzyme reverse                           | 0.033 k allocs: 4.02 kB   | 9  allocs: 1.47 kB        | 2.73                       |
| AD gradients/Matrix random_walk T30_L1_S1/ForwardDiff                              | 0.056 k allocs: 28.6 kB   | 20  allocs: 17.6 kB       | 1.63                       |
| AD gradients/Matrix random_walk T30_L1_S1/Mooncake reverse                         | 0.327 k allocs: 11.7 kB   | 14  allocs: 1.86 kB       | 6.31                       |
| AD gradients/Matrix renewal T200_L20_S1/Enzyme reverse                             | 0.043 k allocs: 26.8 kB   | 31  allocs: 20.1 kB       | 1.33                       |
| AD gradients/Matrix renewal T200_L20_S1/ForwardDiff                                | 0.522 k allocs: 1.77 MB   | 0.322 k allocs: 1.32 MB   | 1.34                       |
| AD gradients/Matrix renewal T200_L20_S1/Mooncake reverse                           | 1.7 k allocs: 0.0669 MB   | 0.032 k allocs: 16.7 kB   | 4.11                       |
| AD gradients/Matrix strata_mixing T200_L20_S5/Enzyme reverse                       | 1.35 k allocs: 0.267 MB   | 0.084 k allocs: 0.134 MB  | 1.99                       |
| AD gradients/Matrix strata_mixing T200_L20_S5/ForwardDiff                          | 3.46 k allocs: 0.0507 GB  | 2.31 k allocs: 30.9 MB    | 1.68                       |
| AD gradients/Matrix strata_mixing T200_L20_S5/Mooncake reverse                     | 8.37 k allocs: 0.35 MB    | 0.134 k allocs: 0.12 MB   | 2.92                       |
| Convolution body/BLAS axpy per lag                                                 | 0  allocs: 0 B            | 0  allocs: 0 B            |                            |
| Convolution body/native axpy per lag                                               | 0  allocs: 0 B            | 0  allocs: 0 B            |                            |
| Convolution body/package                                                           | 0  allocs: 0 B            | 0  allocs: 0 B            |                            |
| Evaluation/Matrix bvd_renewal_call T200_L20_S1                                     | 0.035 k allocs: 10.1 kB   | 15  allocs: 7.73 kB       | 1.31                       |
| Evaluation/Matrix conv_fixed T200_L20_S1                                           | 12  allocs: 8.38 kB       | 9  allocs: 5.14 kB        | 1.63                       |
| Evaluation/Matrix delay_fixed T200_L20_S1                                          | 10  allocs: 6.92 kB       | 9  allocs: 5.33 kB        | 1.3                        |
| Evaluation/Matrix overview T200_L20_S3                                             | 0.052 k allocs: 0.0399 MB | 22  allocs: 20.1 kB       | 2.03                       |
| Evaluation/Matrix random_walk T30_L1_S1                                            | 15  allocs: 1.19 kB       | 4  allocs: 0.594 kB       | 2                          |
| Evaluation/Matrix renewal T200_L20_S1                                              | 19  allocs: 7.48 kB       | 11  allocs: 5.53 kB       | 1.35                       |
| Evaluation/Matrix strata_mixing T200_L20_S5                                        | 0.044 k allocs: 0.0432 MB | 23  allocs: 0.0331 MB     | 1.3                        |
| AD gradients/Matrix bvd_patches_call T200_L20_S1/ForwardDiff                       |                           | 1.89 k allocs: 7.91 MB    |                            |
| AD gradients/Matrix bvd_patch T200_L20_S5/Mooncake reverse                         |                           | 0.159 k allocs: 0.13 MB   |                            |
| AD gradients/Matrix tv_piecewise_secondary_k5 T200_L20_S1/Mooncake reverse         |                           | 0.089 k allocs: 0.035 MB  |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S1/Mooncake reverse                  |                           | 0.164 k allocs: 0.0598 MB |                            |
| AD gradients/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/ForwardDiff        |                           | 1.52 k allocs: 2.54 MB    |                            |
| Evaluation/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1                      |                           | 0.041 k allocs: 11.3 kB   |                            |
| AD gradients/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/ForwardDiff      |                           | 1.52 k allocs: 2.65 MB    |                            |
| Evaluation/Matrix tv_piecewise_secondary_k5 T200_L20_S1                            |                           | 27  allocs: 9.73 kB       |                            |
| Evaluation/Matrix bvd_patch T200_L20_S5                                            |                           | 0.033 k allocs: 0.0338 MB |                            |
| AD gradients/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/Mooncake reverse   |                           | 0.116 k allocs: 0.034 MB  |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S1/Enzyme reverse                    |                           | 0.134 k allocs: 0.0635 MB |                            |
| Evaluation/Matrix tv_piecewise_primary_k5 T200_L20_S1                              |                           | 27  allocs: 9.73 kB       |                            |
| Evaluation/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1                    |                           | 0.041 k allocs: 11.7 kB   |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S5/Mooncake reverse                  |                           | 0.187 k allocs: 0.262 MB  |                            |
| AD gradients/Matrix tv_piecewise_secondary_k5 T200_L20_S1/Enzyme reverse           |                           | 0.077 k allocs: 26.8 kB   |                            |
| AD gradients/Matrix tv_piecewise_primary_k5 T200_L20_S1/Mooncake reverse           |                           | 0.089 k allocs: 0.035 MB  |                            |
| AD gradients/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/Enzyme reverse   |                           | 0.105 k allocs: 29.9 kB   |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S5/Enzyme reverse                    |                           | 0.154 k allocs: 0.288 MB  |                            |
| Evaluation/Matrix bvd_patches_call T200_L20_S5                                     |                           | 0.045 k allocs: 0.0821 MB |                            |
| AD gradients/Matrix tv_piecewise_primary_k5 T200_L20_S1/ForwardDiff                |                           | 0.953 k allocs: 2.76 MB   |                            |
| AD gradients/Matrix bvd_patch T200_L20_S5/Enzyme reverse                           |                           | 0.12 k allocs: 0.135 MB   |                            |
| AD gradients/Matrix tv_piecewise_secondary_k5 T200_L20_S1/ForwardDiff              |                           | 0.953 k allocs: 2.76 MB   |                            |
| AD gradients/Matrix bvd_patch T200_L20_S5/ForwardDiff                              |                           | 3.36 k allocs: 31.4 MB    |                            |
| AD gradients/Matrix tv_piecewise_primary_k5 T200_L20_S1/Enzyme reverse             |                           | 0.077 k allocs: 26.8 kB   |                            |
| AD gradients/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/Enzyme reverse     |                           | 0.105 k allocs: 28.9 kB   |                            |
| Evaluation/Matrix bvd_patches_call T200_L20_S1                                     |                           | 0.038 k allocs: 17.9 kB   |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S5/ForwardDiff                       |                           | 9.02 k allocs: 0.182 GB   |                            |
| AD gradients/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/Mooncake reverse |                           | 0.116 k allocs: 0.0355 MB |                            |
| time_to_load                                                                       | 0.2 k allocs: 11.8 kB     | 0.2 k allocs: 11.8 kB     | 1                          |

