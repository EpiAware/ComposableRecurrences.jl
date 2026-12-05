|                                                                                    | v0.1.0            | dd22dfccbb3c9c...  | v0.1.0 / dd22dfccbb3c9c... |
|:-----------------------------------------------------------------------------------|:-----------------:|:------------------:|:--------------------------:|
| Convolution body/BLAS axpy per lag                                                 | 0.788 ± 0.01 μs   | 0.782 ± 0.0043 μs  | 1.01 ± 0.014               |
| Convolution body/native axpy per lag                                               | 0.497 ± 0.0054 μs | 0.494 ± 0.0066 μs  | 1.01 ± 0.017               |
| Convolution body/package                                                           | 0.788 ± 0.0067 μs | 0.356 ± 0.0057 μs  | 2.21 ± 0.04                |
| AD gradients/Matrix bvd_renewal_call T200_L20_S1/Mooncake reverse                  |                   | 23.6 ± 0.74 μs     |                            |
| Evaluation/Matrix delay_fixed T200_L20_S1                                          |                   | 0.88 ± 0.82 μs     |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S1/ForwardDiff                       |                   | 1.23 ± 0.68 ms     |                            |
| AD gradients/Matrix tv_piecewise_primary_k5 T200_L20_S1/Mooncake reverse           |                   | 22.3 ± 11 μs       |                            |
| AD gradients/Matrix delay_fixed T200_L20_S1/ForwardDiff                            |                   | 0.267 ± 0.027 ms   |                            |
| AD gradients/Matrix conv_fixed T200_L20_S1/ForwardDiff                             |                   | 0.249 ± 0.032 ms   |                            |
| AD gradients/Matrix delay_fixed T200_L20_S1/Mooncake reverse                       |                   | 8.46 ± 5.2 μs      |                            |
| AD gradients/Matrix random_walk T30_L1_S1/ForwardDiff                              |                   | 5.72 ± 3.3 μs      |                            |
| AD gradients/Matrix overview T200_L20_S3/ForwardDiff                               |                   | 2.97 ± 0.58 ms     |                            |
| AD gradients/Matrix bvd_patch T200_L20_S5/Mooncake reverse                         |                   | 0.13 ± 0.0061 ms   |                            |
| AD gradients/Matrix tv_piecewise_secondary_k5 T200_L20_S1/Mooncake reverse         |                   | 24.4 ± 11 μs       |                            |
| AD gradients/Matrix random_walk T30_L1_S1/Enzyme reverse                           |                   | 0.23 ± 0.14 μs     |                            |
| AD gradients/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/Enzyme reverse   |                   | 15.7 ± 7.1 μs      |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S1/Mooncake reverse                  |                   | 0.0581 ± 0.002 ms  |                            |
| AD gradients/Matrix bvd_renewal_call T200_L20_S1/Enzyme reverse                    |                   | 13 ± 0.78 μs       |                            |
| AD gradients/Matrix renewal T200_L20_S1/Mooncake reverse                           |                   | 14.2 ± 5.2 μs      |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S5/Enzyme reverse                    |                   | 0.0789 ± 0.0059 ms |                            |
| Evaluation/Matrix bvd_patches_call T200_L20_S5                                     |                   | 0.0377 ± 0.0017 ms |                            |
| AD gradients/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/ForwardDiff        |                   | 0.517 ± 0.053 ms   |                            |
| AD gradients/Matrix tv_piecewise_primary_k5 T200_L20_S1/ForwardDiff                |                   | 0.465 ± 0.086 ms   |                            |
| Evaluation/Matrix strata_mixing T200_L20_S5                                        |                   | 19.9 ± 7.6 μs      |                            |
| AD gradients/Matrix conv_fixed T200_L20_S1/Enzyme reverse                          |                   | 2.96 ± 2.7 μs      |                            |
| Evaluation/Matrix overview T200_L20_S3                                             |                   | 12.5 ± 0.46 μs     |                            |
| Evaluation/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1                      |                   | 4.26 ± 0.68 μs     |                            |
| AD gradients/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/ForwardDiff      |                   | 0.531 ± 0.05 ms    |                            |
| AD gradients/Matrix bvd_patch T200_L20_S5/Enzyme reverse                           |                   | 0.0647 ± 0.0074 ms |                            |
| Evaluation/Matrix conv_fixed T200_L20_S1                                           |                   | 0.714 ± 0.22 μs    |                            |
| Evaluation/Matrix tv_piecewise_secondary_k5 T200_L20_S1                            |                   | 1.3 ± 1.7 μs       |                            |
| AD gradients/Matrix strata_mixing T200_L20_S5/Enzyme reverse                       |                   | 0.0473 ± 0.0029 ms |                            |
| AD gradients/Matrix tv_piecewise_secondary_k5 T200_L20_S1/ForwardDiff              |                   | 0.459 ± 0.091 ms   |                            |
| AD gradients/Matrix bvd_patch T200_L20_S5/ForwardDiff                              |                   | 10.9 ± 0.16 ms     |                            |
| AD gradients/Matrix tv_piecewise_primary_k5 T200_L20_S1/Enzyme reverse             |                   | 12.4 ± 6.1 μs      |                            |
| AD gradients/Matrix conv_fixed T200_L20_S1/Mooncake reverse                        |                   | 10.7 ± 5.6 μs      |                            |
| AD gradients/Matrix bvd_renewal_call T200_L20_S1/ForwardDiff                       |                   | 0.484 ± 0.057 ms   |                            |
| AD gradients/Matrix overview T200_L20_S3/Enzyme reverse                            |                   | 29.6 ± 8.1 μs      |                            |
| Evaluation/Matrix bvd_patch T200_L20_S5                                            |                   | 26.8 ± 0.71 μs     |                            |
| AD gradients/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/Enzyme reverse     |                   | 17.9 ± 7.7 μs      |                            |
| AD gradients/Matrix overview T200_L20_S3/Mooncake reverse                          |                   | 0.0598 ± 0.0031 ms |                            |
| AD gradients/Matrix renewal T200_L20_S1/Enzyme reverse                             |                   | 6.39 ± 0.53 μs     |                            |
| AD gradients/Matrix renewal T200_L20_S1/ForwardDiff                                |                   | 0.304 ± 0.036 ms   |                            |
| AD gradients/Matrix strata_mixing T200_L20_S5/ForwardDiff                          |                   | 10.3 ± 0.33 ms     |                            |
| Evaluation/Matrix bvd_patches_call T200_L20_S1                                     |                   | 12.6 ± 0.48 μs     |                            |
| AD gradients/Matrix tv_piecewise_renewal_primary_k5 T200_L20_S1/Mooncake reverse   |                   | 26.3 ± 11 μs       |                            |
| Evaluation/Matrix random_walk T30_L1_S1                                            |                   | 0.081 ± 0.009 μs   |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S5/ForwardDiff                       |                   | 0.038 ± 0.0016 s   |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S1/Enzyme reverse                    |                   | 30.1 ± 1 μs        |                            |
| Evaluation/Matrix bvd_renewal_call T200_L20_S1                                     |                   | 7.15 ± 0.31 μs     |                            |
| Evaluation/Matrix renewal T200_L20_S1                                              |                   | 2.44 ± 1 μs        |                            |
| AD gradients/Matrix strata_mixing T200_L20_S5/Mooncake reverse                     |                   | 0.106 ± 0.0032 ms  |                            |
| Evaluation/Matrix tv_piecewise_primary_k5 T200_L20_S1                              |                   | 1.75 ± 1.7 μs      |                            |
| Evaluation/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1                    |                   | 2.91 ± 1.8 μs      |                            |
| AD gradients/Matrix delay_fixed T200_L20_S1/Enzyme reverse                         |                   | 5.52 ± 3.7 μs      |                            |
| AD gradients/Matrix tv_piecewise_renewal_secondary_k5 T200_L20_S1/Mooncake reverse |                   | 22.5 ± 11 μs       |                            |
| AD gradients/Matrix random_walk T30_L1_S1/Mooncake reverse                         |                   | 1.1 ± 0.17 μs      |                            |
| AD gradients/Matrix bvd_patches_call T200_L20_S5/Mooncake reverse                  |                   | 0.164 ± 0.0069 ms  |                            |
| AD gradients/Matrix tv_piecewise_secondary_k5 T200_L20_S1/Enzyme reverse           |                   | 12.2 ± 6.6 μs      |                            |
| time_to_load                                                                       | 0.149 ± 0.0021 s  | 0.26 ± 0.0068 s    | 0.572 ± 0.017              |

|                                                                                    | v0.1.0                | dd22dfccbb3c9c...         | v0.1.0 / dd22dfccbb3c9c... |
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

