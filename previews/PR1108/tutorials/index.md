# Getting started

This page is for new users.

ComposableRecurrences builds discrete-time models from two operators. A [`Recurrence`](/lib/public#ComposableRecurrences.Recurrence) computes each value of a series from its own past values, as infections arise from earlier infections. A [`Convolution`](/lib/public#ComposableRecurrences.Convolution) computes each value from the past values of another series, as reported cases follow infections after a delay. The [home page](../index.md) states one model built from both and lists the related packages.

## Set up

Each page names the packages it loads. The docs environment of the repository has them all, at versions that work together:

```sh
git clone https://github.com/EpiAware/ComposableRecurrences.jl
cd ComposableRecurrences.jl
julia --project=docs -e 'using Pkg; Pkg.instantiate()'
julia --project=docs
```

## Reading order
1. [Three towns, step by step](/tutorials/getting-started/three-towns#tutorial-three-towns) builds the model of the home page one part at a time.

2. The [API overview](/explanation/api-overview#api-overview) defines each concept of the package and links the page that covers it.

3. [Time units](/tutorials/getting-started/time-units#time-units) covers data, parameters and delays in units other than the step of the model.

4. The [tutorials](/tutorials/index#tutorials) each build one model, and the [FAQ](/how-to/faq#infectious-disease-models) lists model features with the page that builds each.

## Tutorials

Each tutorial builds one model, states its equations before its code and can be read alone after [Three towns, step by step](/tutorials/getting-started/three-towns#tutorial-three-towns).
- Transmission: a renewal process with depletion and a reporting delay ([Renewal then delay](/tutorials/transmission/renewal-then-delay#tutorial-renewal-delay)), [imported cases](/tutorials/transmission/imported-cases#tutorial-imports), [the reproduction number from a run](/tutorials/transmission/reproduction-number#tutorial-reproduction-number), [latent processes driving the reproduction number](/tutorials/transmission/latent-processes#tutorial-latent-rt) and [branching processes](/tutorials/transmission/transform#tutorial-branching).

- Populations and places: [vaccination](/tutorials/populations-and-places/vaccination#tutorial-vaccination) as flows between pools, and [spatial models](/tutorials/populations-and-places/spatial-strata#tutorial-spatial-strata) of places that mix.

- Delays and reporting: [the reporting triangle, case reproduction number and expected descendants](/tutorials/delays-and-reporting/three-towns-forward#tutorial-three-towns-forward), [clinical outcomes](/tutorials/delays-and-reporting/clinical-outcomes#tutorial-clinical-outcomes), [time-varying delays and kernels](/tutorials/delays-and-reporting/time-varying-delays#tutorial-time-varying-kernels), [occupancy and capacity](/tutorials/delays-and-reporting/occupancy#tutorial-occupancy) and [nowcasting](/tutorials/delays-and-reporting/nowcasting#tutorial-nowcasting).

- Forecasting and fitting: [forecasting](/tutorials/forecasting-and-fitting/forecasting#tutorial-forecasting) by continuing a run, [conjugate estimation of the reproduction number](/tutorials/forecasting-and-fitting/conjugate-reproduction-number#tutorial-conjugate-rt), [estimation from overdispersed counts](/tutorials/forecasting-and-fitting/overdispersed-reproduction-number#tutorial-conjugate-overdispersion) and [particle filtering of a renewal model](/tutorials/forecasting-and-fitting/particle-filter#tutorial-particle-filter).

The operators are ordinary differentiable Julia functions, so any fitting approach works with them. This includes conjugate updates, particle filters, optimisation, and MCMC with [Turing.jl](https://turinglang.org) or a similar package. For Bayesian fitting we recommend [Wren.jl](https://juliabayes.org/Wren.jl/).

## Other sections
- [Operators](/explanation/operators#explanation-operators), [Shapes and couplings](/explanation/shapes-and-couplings#explanation-shapes-couplings) and [Modifiers](/explanation/modifiers#explanation-modifiers) give the equations behind each concept.

- [Gradient rules, AD backends, executors and GPU arrays](/explanation/adjoints-and-backends#adjoints-backends) gives the code each AD backend, executor and array type runs.

- [Performance](/benchmarks/performance#performance-summary) gives timings against hand-written loops and gradients.

- [Writing new types](/developer/extending#extending) shows how to write a modifier, a coupling or a depletion form.

- The [Public API](/lib/public#public-api) holds every docstring.

## Extensions

An extension loads when its packages are loaded with ComposableRecurrences. No extension is needed to build or run a model.

| Load                                         | Adds                                                         | Page                                                                                                |
|:-------------------------------------------- |:------------------------------------------------------------ |:--------------------------------------------------------------------------------------------------- |
| `Distributions`                              | Discrete distributions as kernels                            | [Distributions](/extensions/distributions#extension-distributions)                                  |
| `CensoredDistributions`, `Distributions`     | Continuous distributions as kernels                          | [CensoredDistributions](/extensions/censored-distributions#extension-censored-distributions)        |
| `Distributions`, `EpiAwareADTools`           | The number of lags of a delay with differentiated parameters | [EpiAwareADTools](/extensions/epi-aware-adtools#extension-epiaware-ad-tools)                        |
| `Enzyme`                                     | The rules of the operators for Enzyme                        | [Enzyme](/extensions/enzyme#extension-enzyme)                                                       |
| `Mooncake`                                   | The rules of the operators for Mooncake                      | [Mooncake](/extensions/mooncake#extension-mooncake)                                                 |
| `ReverseDiff`                                | One tape node for an operator's call                         | [ReverseDiff](/extensions/reverse-diff#extension-reversediff)                                       |
| `ADTypes`, `Enzyme`, `EnzymeTestUtils`       | `test_adjoint` for Enzyme                                    | [EnzymeTestUtils](/extensions/enzyme-test-utils#extension-enzyme-test-utils)                        |
| `FFTW`                                       | Lag sums of a `Convolution` by fast Fourier transform        | [FFTW](/extensions/fftw#extension-fftw)                                                             |
| `Functors`                                   | `convert_floats`, such as to `Float32`                       | [Functors](/extensions/functors#extension-functors)                                                 |
| `LogExpFunctions`                            | Derivatives of `logistic`, `logit` and `log1pexp`            | [LogExpFunctions](/extensions/log-exp-functions#extension-log-exp-functions)                        |
| `KernelAbstractions`                         | The `Parallel` executor                                      | [KernelAbstractions](/extensions/kernel-abstractions#extension-kernel-abstractions)                 |
| `KernelAbstractions` and a GPU array package | Calls on GPU arrays                                          | [GPUArrays](/extensions/gpuarrays#extension-gpuarrays)                                              |
| `Reactant`                                   | Compiled calls on traced arrays                              | [Reactant](/extensions/reactant#extension-reactant)                                                 |
| `Reactant`, `KernelAbstractions`             | Traced loops over strata as one kernel                       | [Reactant kernels](/extensions/reactant-kernel-abstractions#extension-reactant-kernel-abstractions) |

## Getting help

Usage questions go to the [Julia Discourse](https://discourse.julialang.org) or the [epinowcast community forum](https://community.epinowcast.org). Bug reports and feature requests go to [GitHub issues](https://github.com/EpiAware/ComposableRecurrences.jl/issues).
