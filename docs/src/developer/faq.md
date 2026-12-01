# [Developer FAQ](@id developer-faq)

## Changes do not show up

Load [Revise](https://github.com/timholy/Revise.jl) before the package, so edits reload without restarting Julia.

## Running a subset of the tests

The test entry point takes `skip_quality`, `quality_only`, `readme_only`, `usecase_only` and `threads_only`.

```bash
julia --project=test test/runtests.jl skip_quality
```

For finer control, filter test items by name or tag with TestItemRunner.

```julia
using TestItemRunner
run_tests("test"; filter = ti -> occursin("Depletion", ti.name))
```
