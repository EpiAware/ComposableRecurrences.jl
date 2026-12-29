# [Getting started](@id getting-started)

This page is for new users.

ComposableRecurrences builds discrete-time models from two operators.
A [`Recurrence`](@ref) computes each value of a series from its own past values, as infections arise from earlier infections.
A [`Convolution`](@ref) computes each value from the past values of another series, as reported cases follow infections after a delay.
The [home page](../index.md) states one model built from both and lists the related packages.

## [Set up](@id setup)

Each page names the packages it loads.
The docs environment of the repository has them all, at versions that work together:

```sh
git clone https://github.com/EpiAware/ComposableRecurrences.jl
cd ComposableRecurrences.jl
julia --project=docs -e 'using Pkg; Pkg.instantiate()'
julia --project=docs
```

## Reading order

1. [Three towns, step by step](@ref tutorial-three-towns) builds the model of the home page one part at a time.
2. The [API overview](@ref api-overview) defines each concept of the package and links the page that covers it.
3. [Time units](@ref time-units) covers data, parameters and delays in units other than the step of the model.
4. The [tutorials](@ref tutorials) each build one model, and the [FAQ](@ref infectious-disease-models) lists model features with the page that builds each.

## [Tutorials](@id tutorials)

Each tutorial builds one model, states its equations before its code and can be read alone after [Three towns, step by step](@ref tutorial-three-towns).

- Transmission: a renewal process with depletion and a reporting delay ([Renewal then delay](@ref tutorial-renewal-delay)), [imported cases](@ref tutorial-imports), [the reproduction number from a run](@ref tutorial-reproduction-number), [latent processes driving the reproduction number](@ref tutorial-latent-rt) and [branching processes](@ref tutorial-branching).
- Populations and places: [vaccination](@ref tutorial-vaccination) as flows between pools, and [spatial models](@ref tutorial-spatial-strata) of places that mix.
- Delays and reporting: [the reporting triangle, case reproduction number and expected descendants](@ref tutorial-three-towns-forward), [clinical outcomes](@ref tutorial-clinical-outcomes), [time-varying delays and kernels](@ref tutorial-time-varying-kernels), [occupancy and capacity](@ref tutorial-occupancy) and [nowcasting](@ref tutorial-nowcasting).
- Forecasting and fitting: [forecasting](@ref tutorial-forecasting) by continuing a run, [conjugate estimation of the reproduction number](@ref tutorial-conjugate-rt), [estimation from overdispersed counts](@ref tutorial-conjugate-overdispersion) and [particle filtering of a renewal model](@ref tutorial-particle-filter).

The operators are ordinary differentiable Julia functions, so any fitting approach works with them.
This includes conjugate updates, particle filters, optimisation, and MCMC with [Turing.jl](https://turinglang.org) or a similar package.
For Bayesian fitting we recommend [Wren.jl](https://juliabayes.org/Wren.jl/).

## Other sections

- [Operators](@ref explanation-operators), [Shapes and couplings](@ref explanation-shapes-couplings) and [Modifiers](@ref explanation-modifiers) give the equations behind each concept.
- [Gradient rules, AD backends, executors and GPU arrays](@ref adjoints-backends) gives the code each AD backend, executor and array type runs.
- [Performance](@ref performance-summary) gives timings against hand-written loops and gradients.
- [Writing new types](@ref extending) shows how to write a modifier, a coupling or a depletion form.
- The [Public API](@ref public-api) holds every docstring.

## [Extensions](@id extensions-overview)

An extension loads when its packages are loaded with ComposableRecurrences.
No extension is needed to build or run a model.

| Load | Adds | Page |
|:--|:--|:--|
| `Distributions` | Discrete distributions as kernels | [Distributions](@ref extension-distributions) |
| `CensoredDistributions`, `Distributions` | Continuous distributions as kernels | [CensoredDistributions](@ref extension-censored-distributions) |
| `Distributions`, `EpiAwareADTools` | The number of lags of a delay with differentiated parameters | [EpiAwareADTools](@ref extension-epiaware-ad-tools) |
| `Enzyme` | The rules of the operators for Enzyme | [Enzyme](@ref extension-enzyme) |
| `Mooncake` | The rules of the operators for Mooncake | [Mooncake](@ref extension-mooncake) |
| `ReverseDiff` | One tape node for an operator's call | [ReverseDiff](@ref extension-reversediff) |
| `ADTypes`, `Enzyme`, `EnzymeTestUtils` | `test_adjoint` for Enzyme | [EnzymeTestUtils](@ref extension-enzyme-test-utils) |
| `ADTypes`, `DifferentiationInterface` | `gradient_routes`, the gradient time of a recurrence by route | [DifferentiationInterface](@ref extension-differentiation-interface) |
| `FFTW` | Lag sums of a `Convolution` by fast Fourier transform | [FFTW](@ref extension-fftw) |
| `Functors` | `convert_floats`, such as to `Float32` | [Functors](@ref extension-functors) |
| `LogExpFunctions` | Derivatives of `logistic`, `logit` and `log1pexp` | [LogExpFunctions](@ref extension-log-exp-functions) |
| `KernelAbstractions` | The `Parallel` executor | [KernelAbstractions](@ref extension-kernel-abstractions) |
| `KernelAbstractions` and a GPU array package | Calls on GPU arrays | [GPUArrays](@ref extension-gpuarrays) |
| `Reactant` | Compiled calls on traced arrays | [Reactant](@ref extension-reactant) |
| `Reactant`, `KernelAbstractions` | Traced loops over strata as one kernel | [Reactant kernels](@ref extension-reactant-kernel-abstractions) |

## Getting help

Usage questions go to the [Julia Discourse](https://discourse.julialang.org) or the [epinowcast community forum](https://community.epinowcast.org).
Bug reports and feature requests go to [GitHub issues](https://github.com/EpiAware/ComposableRecurrences.jl/issues).
