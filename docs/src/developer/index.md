# [Developer documentation](@id developer)

These pages are for people who change the package or add types to it.

## Where things are

The source is grouped by concept, under `src/`.

| Directory | Holds |
|---|---|
| `operators/` | `Recurrence`, `Convolution`, their calls and the recurrence's reverse pass |
| `kernels/`, `shapes/`, `parameters/` | kernels, delay masses, the shape wrappers and computed parameters |
| `couplings/`, `modifiers/`, `depletion/` | the built-in couplings, modifiers and depletion forms |
| `interface/` | the methods a new type implements, and the checks on them |
| `adjoints/` | when a call takes its rule, the local derivative and the executors |

Each optional package has one file under `ext/`.
The gradient scenarios shared by the tests, the benchmarks and the docs are in `test/ADFixtures`.

## Where to go next

- To add a modifier, coupling or depletion form, start with [Writing new types](@ref extending), which builds one and checks it.
  The pages after it are worked examples of one kind of type each.
- To change the package itself, read [Contributing](@ref contributing) for the workflow, the checks and the writing style.
- To test or time a change, read [Testing and benchmarking](@ref testing).
- To publish a version, read the [Release process](@ref release-process).
- The [Developer FAQ](@ref developer-faq) answers common questions.

This repository takes its shared configuration and test infrastructure from [EpiAwarePackageTools](https://github.com/EpiAware/EpiAwarePackageTools.jl), whose documentation lists the files it manages.
