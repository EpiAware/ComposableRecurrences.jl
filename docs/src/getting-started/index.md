# [Getting started](@id getting-started)

ComposableRecurrences builds models from two operators.
A [`Recurrence`](@ref) computes each value from its own past values, such as infections from earlier infections.
A [`Convolution`](@ref) weights the past values of another series, such as reported cases from earlier infections.
The [home page](../index.md) shows one model built from both, and lists the related packages.

## Where to start

Read these pages in order when the package is new to you.

1. [Three towns, step by step](@ref tutorial-three-towns) builds the home page's model one part at a time.
2. The [API overview](@ref api-overview) says what each part of the package is, and links the page that covers it.
3. [Time units](@ref time-units) covers weekly data, weekly parameters and delays given in days.

The remaining pages in this section are tutorials, and each builds one model.
[Infectious disease models](@ref infectious-disease-models) lists model features, such as vaccination or a bed cap, with the tutorial that builds each.
[Renewal then delay](@ref tutorial-renewal-delay) is the first of them.

The other sections answer narrower questions.

- [AD, GPU and performance](@ref adjoints-backends) covers gradients, threads, GPU arrays and timings against hand-written code.
- [Operators](@ref explanation-operators), [Shapes and couplings](@ref explanation-shapes-couplings) and [Modifiers](@ref explanation-modifiers) explain how the parts work.
- [Writing new types](@ref extending) shows how to add a modifier, a coupling or a depletion form.
- The [Public API](@ref public-api) holds every docstring.

## [Extensions](@id extensions-overview)

Each extension loads by itself when you load its packages alongside ComposableRecurrences.
None is needed to build or run a model.

| Load | Adds | Page |
|---|---|---|
| `using Distributions` | Discrete distributions as delay kernels | [Distributions](@ref extension-distributions) |
| `using CensoredDistributions, Distributions` | Continuous distributions as delay kernels | [CensoredDistributions](@ref extension-censored-distributions) |
| `using Enzyme` | Enzyme reverse-mode rules | [Enzyme](@ref extension-enzyme) |
| `using Mooncake` | Mooncake reverse-mode rules | [Mooncake](@ref extension-mooncake) |
| `using ADTypes, Enzyme, EnzymeTestUtils` | A tester for a new Enzyme rule | [EnzymeTestUtils](@ref extension-enzyme-test-utils) |
| `using FFTW` | FFT lag sums for long kernels | [FFTW](@ref extension-fftw) |
| `using Functors` | Conversion of every float, such as to `Float32` | [Functors](@ref extension-functors) |
| `using LogExpFunctions` | Derivatives of `logistic`, `logit` and `log1pexp` | [LogExpFunctions](@ref extension-log-exp-functions) |
| `using KernelAbstractions` | The `Parallel` executor | [KernelAbstractions](@ref extension-kernel-abstractions) |
| `using CUDA, KernelAbstractions`, or another GPU array package | Calls on GPU arrays | [GPUArrays](@ref extension-gpuarrays) |
| `using Reactant` | Compiled calls on traced arrays | [Reactant](@ref extension-reactant) |
| `using Reactant, KernelAbstractions` | Traced loops over strata as one kernel | [Reactant kernels](@ref extension-reactant-kernel-abstractions) |

## Getting help

For usage questions, ask on the [Julia Discourse](https://discourse.julialang.org) or the [epinowcast community forum](https://community.epinowcast.org).
Please use [GitHub issues](https://github.com/EpiAware/ComposableRecurrences.jl/issues) for bug reports and feature requests only.
