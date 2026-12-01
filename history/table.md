|                                                                                    | v0.1.0             | cc9c04e6d782e7...  | v0.1.0 / cc9c04e6d782e7... |
|:-----------------------------------------------------------------------------------|:------------------:|:------------------:|:--------------------------:|
| AD gradients/Matrix bvd_renewal_call T200_L20_S1/Enzyme reverse                    | 0.0907 ± 0.0079 ms | 0.035 ± 0.0068 ms  | 2.59 ± 0.55                |
| AD gradients/Matrix bvd_renewal_call T200_L20_S1/ForwardDiff                       | 2.91 ± 0.43 ms     | 0.991 ± 0.12 ms    | 2.94 ± 0.57                |
| AD gradients/Matrix bvd_renewal_call T200_L20_S1/Mooncake reverse                  | 0.154 ± 0.026 ms   | 0.0481 ± 0.012 ms  | 3.19 ± 0.94                |
| AD gradients/Matrix conv_fixed T200_L20_S1/Enzyme reverse                          | 20.8 ± 8.2 μs      | 8.99 ± 6.7 μs      | 2.32 ± 2                   |
| AD gradients/Matrix conv_fixed T200_L20_S1/ForwardDiff                             | 0.404 ± 0.045 ms   | 0.313 ± 0.039 ms   | 1.29 ± 0.22                |
| AD gradients/Matrix conv_fixed T200_L20_S1/Mooncake reverse                        | 0.0688 ± 0.027 ms  | 17.1 ± 2.8 μs      | 4.03 ± 1.7                 |
| AD gradients/Matrix delay_fixed T200_L20_S1/Enzyme reverse                         | 15.8 ± 8.9 μs      | 8.88 ± 7.5 μs      | 1.78 ± 1.8                 |
| AD gradients/Matrix delay_fixed T200_L20_S1/ForwardDiff                            | 0.416 ± 0.05 ms    | 0.37 ± 0.052 ms    | 1.13 ± 0.21                |
| AD gradients/Matrix delay_fixed T200_L20_S1/Mooncake reverse                       | 0.0665 ± 0.029 ms  | 17.1 ± 3 μs        | 3.89 ± 1.8                 |
| AD gradients/Matrix overview T200_L20_S3/Enzyme reverse                            | 0.527 ± 0.084 ms   | 0.0653 ± 0.016 ms  | 8.08 ± 2.4                 |
| AD gradients/Matrix overview T200_L20_S3/ForwardDiff                               | 12.1 ± 1.4 ms      | 3.86 ± 0.68 ms     | 3.14 ± 0.66                |
| AD gradients/Matrix overview T200_L20_S3/Mooncake reverse                          | 0.608 ± 0.081 ms   | 0.0948 ± 0.012 ms  | 6.41 ± 1.2                 |
| AD gradients/Matrix random_walk T30_L1_S1/Enzyme reverse                           | 4.98 ± 0.45 μs     | 0.281 ± 0.03 μs    | 17.7 ± 2.5                 |
| AD gradients/Matrix random_walk T30_L1_S1/ForwardDiff                              | 7.44 ± 1.2 μs      | 2.93 ± 0.94 μs     | 2.54 ± 0.91                |
| AD gradients/Matrix random_walk T30_L1_S1/Mooncake reverse                         | 14.5 ± 1.3 μs      | 1.5 ± 0.16 μs      | 9.68 ± 1.3                 |
| AD gradients/Matrix renewal T200_L20_S1/Enzyme reverse                             | 0.0404 ± 0.014 ms  | 10.2 ± 1.1 μs      | 3.96 ± 1.4                 |
| AD gradients/Matrix renewal T200_L20_S1/ForwardDiff                                | 2.65 ± 0.36 ms     | 0.422 ± 0.062 ms   | 6.29 ± 1.3                 |
| AD gradients/Matrix renewal T200_L20_S1/Mooncake reverse                           | 0.101 ± 0.028 ms   | 17.2 ± 0.81 μs     | 5.87 ± 1.6                 |
| AD gradients/Matrix strata_mixing T200_L20_S5/Enzyme reverse                       | 0.724 ± 0.13 ms    | 0.0884 ± 0.011 ms  | 8.18 ± 1.8                 |
| AD gradients/Matrix strata_mixing T200_L20_S5/ForwardDiff                          | 0.0663 ± 0.0051 s  | 14.4 ± 0.83 ms     | 4.61 ± 0.44                |
| AD gradients/Matrix strata_mixing T200_L20_S5/Mooncake reverse                     | 0.733 ± 0.11 ms    | 0.154 ± 0.047 ms   | 4.77 ± 1.6                 |
| Convolution body/BLAS axpy per lag                                                 | 0.791 ± 0.096 μs   | 0.798 ± 0.086 μs   | 0.991 ± 0.16               |
| Convolution body/native axpy per lag                                               | 0.513 ± 0.078 μs   | 0.525 ± 0.085 μs   | 0.978 ± 0.22               |
| Convolution body/package                                                           | 0.789 ± 0.012 μs   | 0.43 ± 0.058 μs    | 1.83 ± 0.25                |
| Evaluation/Matrix bvd_renewal_call T200_L20_S1                                     | 17.4 ± 3.8 μs      | 11 ± 0.87 μs       | 1.58 ± 0.37                |
| Evaluation/Matrix conv_fixed T200_L20_S1                                           | 1.91 ± 3.8 μs      | 3.05 ± 1.7 μs      | 0.626 ± 1.3                |
| Evaluation/Matrix delay_fixed T200_L20_S1                                          | 4.96 ± 2.2 μs      | 2.94 ± 1.9 μs      | 1.69 ± 1.3                 |
| Evaluation/Matrix overview T200_L20_S3                                             | 0.0428 ± 0.0063 ms | 20.5 ± 2.9 μs      | 2.09 ± 0.43                |
| Evaluation/Matrix random_walk T30_L1_S1                                            | 0.521 ± 0.26 μs    | 0.13 ± 0.071 μs    | 4.01 ± 3                   |
| Evaluation/Matrix renewal T200_L20_S1                                              | 7.57 ± 3.8 μs      | 4 ± 0.4 μs         | 1.89 ± 0.97                |
| Evaluation/Matrix strata_mixing T200_L20_S5                                        | 0.0539 ± 0.0077 ms | 0.0355 ± 0.0058 ms | 1.52 ± 0.33                |
| AD gradients/Matrix bvd_patches_call T200_L20_S1/ForwardDiff                       |                    | 2.08 ± 0.13 ms     |                            |
| AD gradients/Matrix bvd_patch T200_L20_S5/Mooncake reverse                         |                    | 0.195 ± 0.028 ms   |                            |
| AD gradients/Matrix tv_piecewise_secondary_k5 T200_L20_S1/Mooncake reverse         |                    | 0.0333 ± 0.0059 ms |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S1/Mooncake reverse                  |                    | 0.0767 ± 0.011 ms  |                            |
| AD gradients/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/ForwardDiff        |                    | 0.785 ± 0.075 ms   |                            |
| Evaluation/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1                      |                    | 7.87 ± 5.2 μs      |                            |
| AD gradients/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/ForwardDiff      |                    | 0.79 ± 0.088 ms    |                            |
| Evaluation/Matrix tv_piecewise_secondary_k5 T200_L20_S1                            |                    | 2.7 ± 3.3 μs       |                            |
| Evaluation/Matrix bvd_patch T200_L20_S5                                            |                    | 0.0528 ± 0.0027 ms |                            |
| AD gradients/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/Mooncake reverse   |                    | 0.0424 ± 0.012 ms  |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S1/Enzyme reverse                    |                    | 0.0564 ± 0.0077 ms |                            |
| Evaluation/Matrix tv_piecewise_primary_k5 T200_L20_S1                              |                    | 3.39 ± 4.1 μs      |                            |
| Evaluation/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1                    |                    | 9.69 ± 3.9 μs      |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S5/Mooncake reverse                  |                    | 0.245 ± 0.035 ms   |                            |
| AD gradients/Matrix tv_piecewise_secondary_k5 T200_L20_S1/Enzyme reverse           |                    | 19.1 ± 9.7 μs      |                            |
| AD gradients/Matrix tv_piecewise_primary_k5 T200_L20_S1/Mooncake reverse           |                    | 0.0333 ± 0.0057 ms |                            |
| AD gradients/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/Enzyme reverse   |                    | 26.7 ± 11 μs       |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S5/Enzyme reverse                    |                    | 0.174 ± 0.023 ms   |                            |
| Evaluation/Matrix bvd_patches_call T200_L20_S5                                     |                    | 0.0678 ± 0.0093 ms |                            |
| AD gradients/Matrix tv_piecewise_primary_k5 T200_L20_S1/ForwardDiff                |                    | 0.635 ± 0.056 ms   |                            |
| AD gradients/Matrix bvd_patch T200_L20_S5/Enzyme reverse                           |                    | 0.13 ± 0.024 ms    |                            |
| AD gradients/Matrix tv_piecewise_secondary_k5 T200_L20_S1/ForwardDiff              |                    | 0.621 ± 0.062 ms   |                            |
| AD gradients/Matrix bvd_patch T200_L20_S5/ForwardDiff                              |                    | 18.8 ± 4.2 ms      |                            |
| AD gradients/Matrix tv_piecewise_primary_k5 T200_L20_S1/Enzyme reverse             |                    | 22.4 ± 12 μs       |                            |
| AD gradients/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/Enzyme reverse     |                    | 29.2 ± 11 μs       |                            |
| Evaluation/Matrix bvd_patches_call T200_L20_S1                                     |                    | 25.4 ± 7.4 μs      |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S5/ForwardDiff                       |                    | 0.0619 ± 0.0054 s  |                            |
| AD gradients/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/Mooncake reverse |                    | 0.0407 ± 0.018 ms  |                            |
| time_to_load                                                                       | 0.245 ± 0.0059 s   | 0.362 ± 0.033 s    | 0.679 ± 0.063              |

|                                                                                    | v0.1.0                    | cc9c04e6d782e7...         | v0.1.0 / cc9c04e6d782e7... |
|:-----------------------------------------------------------------------------------|:-------------------------:|:-------------------------:|:--------------------------:|
| AD gradients/Matrix bvd_renewal_call T200_L20_S1/Enzyme reverse                    | 0.118 k allocs: 0.0363 MB | 0.053 k allocs: 28.5 kB   | 1.31                       |
| AD gradients/Matrix bvd_renewal_call T200_L20_S1/ForwardDiff                       | 0.949 k allocs: 2.53 MB   | 0.465 k allocs: 2.03 MB   | 1.25                       |
| AD gradients/Matrix bvd_renewal_call T200_L20_S1/Mooncake reverse                  | 1.91 k allocs: 0.0821 MB  | 0.057 k allocs: 0.0325 MB | 2.53                       |
| AD gradients/Matrix conv_fixed T200_L20_S1/Enzyme reverse                          | 0.046 k allocs: 25.8 kB   | 29  allocs: 14.4 kB       | 1.78                       |
| AD gradients/Matrix conv_fixed T200_L20_S1/ForwardDiff                             | 0.344 k allocs: 1.93 MB   | 0.23 k allocs: 1.18 MB    | 1.64                       |
| AD gradients/Matrix conv_fixed T200_L20_S1/Mooncake reverse                        | 0.328 k allocs: 0.062 MB  | 0.036 k allocs: 18.5 kB   | 3.43                       |
| AD gradients/Matrix delay_fixed T200_L20_S1/Enzyme reverse                         | 0.044 k allocs: 23.1 kB   | 24  allocs: 16 kB         | 1.44                       |
| AD gradients/Matrix delay_fixed T200_L20_S1/ForwardDiff                            | 0.302 k allocs: 1.68 MB   | 0.182 k allocs: 0.842 MB  | 1.99                       |
| AD gradients/Matrix delay_fixed T200_L20_S1/Mooncake reverse                       | 0.328 k allocs: 0.0566 MB | 24  allocs: 15.9 kB       | 3.64                       |
| AD gradients/Matrix overview T200_L20_S3/Enzyme reverse                            | 1.51 k allocs: 0.235 MB   | 0.091 k allocs: 0.074 MB  | 3.18                       |
| AD gradients/Matrix overview T200_L20_S3/ForwardDiff                               | 2.71 k allocs: 24.9 MB    | 1.05 k allocs: 9.33 MB    | 2.66                       |
| AD gradients/Matrix overview T200_L20_S3/Mooncake reverse                          | 5.84 k allocs: 0.353 MB   | 0.078 k allocs: 0.0695 MB | 5.08                       |
| AD gradients/Matrix random_walk T30_L1_S1/Enzyme reverse                           | 0.033 k allocs: 4.02 kB   | 9  allocs: 1.47 kB        | 2.73                       |
| AD gradients/Matrix random_walk T30_L1_S1/ForwardDiff                              | 0.056 k allocs: 28.6 kB   | 20  allocs: 17.6 kB       | 1.63                       |
| AD gradients/Matrix random_walk T30_L1_S1/Mooncake reverse                         | 0.327 k allocs: 11.7 kB   | 14  allocs: 1.86 kB       | 6.31                       |
| AD gradients/Matrix renewal T200_L20_S1/Enzyme reverse                             | 0.043 k allocs: 26.8 kB   | 31  allocs: 20.1 kB       | 1.33                       |
| AD gradients/Matrix renewal T200_L20_S1/ForwardDiff                                | 0.522 k allocs: 1.77 MB   | 0.322 k allocs: 1.32 MB   | 1.34                       |
| AD gradients/Matrix renewal T200_L20_S1/Mooncake reverse                           | 1.7 k allocs: 0.0669 MB   | 0.034 k allocs: 19.8 kB   | 3.45                       |
| AD gradients/Matrix strata_mixing T200_L20_S5/Enzyme reverse                       | 1.35 k allocs: 0.267 MB   | 0.083 k allocs: 0.134 MB  | 1.99                       |
| AD gradients/Matrix strata_mixing T200_L20_S5/ForwardDiff                          | 3.46 k allocs: 0.0507 GB  | 2.31 k allocs: 30.9 MB    | 1.68                       |
| AD gradients/Matrix strata_mixing T200_L20_S5/Mooncake reverse                     | 8.37 k allocs: 0.35 MB    | 0.133 k allocs: 0.12 MB   | 2.92                       |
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
| AD gradients/Matrix bvd_patches_call T200_L20_S1/ForwardDiff                       |                           | 1.93 k allocs: 7.91 MB    |                            |
| AD gradients/Matrix bvd_patch T200_L20_S5/Mooncake reverse                         |                           | 0.158 k allocs: 0.129 MB  |                            |
| AD gradients/Matrix tv_piecewise_secondary_k5 T200_L20_S1/Mooncake reverse         |                           | 0.089 k allocs: 0.035 MB  |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S1/Mooncake reverse                  |                           | 0.173 k allocs: 0.0602 MB |                            |
| AD gradients/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/ForwardDiff        |                           | 1.52 k allocs: 2.54 MB    |                            |
| Evaluation/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1                      |                           | 0.041 k allocs: 11.3 kB   |                            |
| AD gradients/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/ForwardDiff      |                           | 1.52 k allocs: 2.65 MB    |                            |
| Evaluation/Matrix tv_piecewise_secondary_k5 T200_L20_S1                            |                           | 27  allocs: 9.73 kB       |                            |
| Evaluation/Matrix bvd_patch T200_L20_S5                                            |                           | 0.033 k allocs: 0.0338 MB |                            |
| AD gradients/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/Mooncake reverse   |                           | 0.118 k allocs: 0.0369 MB |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S1/Enzyme reverse                    |                           | 0.136 k allocs: 0.0636 MB |                            |
| Evaluation/Matrix tv_piecewise_primary_k5 T200_L20_S1                              |                           | 27  allocs: 9.73 kB       |                            |
| Evaluation/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1                    |                           | 0.041 k allocs: 11.7 kB   |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S5/Mooncake reverse                  |                           | 0.196 k allocs: 0.262 MB  |                            |
| AD gradients/Matrix tv_piecewise_secondary_k5 T200_L20_S1/Enzyme reverse           |                           | 0.077 k allocs: 26.8 kB   |                            |
| AD gradients/Matrix tv_piecewise_primary_k5 T200_L20_S1/Mooncake reverse           |                           | 0.089 k allocs: 0.035 MB  |                            |
| AD gradients/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/Enzyme reverse   |                           | 0.105 k allocs: 29.9 kB   |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S5/Enzyme reverse                    |                           | 0.156 k allocs: 0.288 MB  |                            |
| Evaluation/Matrix bvd_patches_call T200_L20_S5                                     |                           | 0.046 k allocs: 0.0821 MB |                            |
| AD gradients/Matrix tv_piecewise_primary_k5 T200_L20_S1/ForwardDiff                |                           | 0.953 k allocs: 2.76 MB   |                            |
| AD gradients/Matrix bvd_patch T200_L20_S5/Enzyme reverse                           |                           | 0.119 k allocs: 0.135 MB  |                            |
| AD gradients/Matrix tv_piecewise_secondary_k5 T200_L20_S1/ForwardDiff              |                           | 0.953 k allocs: 2.76 MB   |                            |
| AD gradients/Matrix bvd_patch T200_L20_S5/ForwardDiff                              |                           | 3.36 k allocs: 31.4 MB    |                            |
| AD gradients/Matrix tv_piecewise_primary_k5 T200_L20_S1/Enzyme reverse             |                           | 0.077 k allocs: 26.8 kB   |                            |
| AD gradients/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/Enzyme reverse     |                           | 0.105 k allocs: 28.9 kB   |                            |
| Evaluation/Matrix bvd_patches_call T200_L20_S1                                     |                           | 0.039 k allocs: 18 kB     |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S5/ForwardDiff                       |                           | 9.21 k allocs: 0.182 GB   |                            |
| AD gradients/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/Mooncake reverse |                           | 0.118 k allocs: 0.0386 MB |                            |
| time_to_load                                                                       | 0.2 k allocs: 11.8 kB     | 0.2 k allocs: 11.8 kB     | 1                          |

