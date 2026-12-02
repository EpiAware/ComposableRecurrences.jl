# [Performance against hand-written loops and gradients](@id performance-summary)

This page compares the run time of the package with hand-written code for the same models, and gives the cost of a gradient relative to a forward run.
Every figure is drawn by `benchmark/figures.jl` from recorded timings when the docs are built, and each states the machine and revision of its timings.
[Performance over time](@ref benchmarks) follows the tracked suite from commit to commit, and the [AD comparison](@ref ad-comparison) times each backend on every scenario of the AD tests.

```@setup performance
using ComposableRecurrences
include(
    joinpath(pkgdir(ComposableRecurrences), "docs", "performance_page.jl")
)
loops_figure, loops_text = hand_loops()
plain_figure, plain_text = plain_ad()
rules_figure, rules_text = hand_rules()
tracked_figure, tracked_text = tracked()
```

## What is timed

An example is the model of one tutorial or one kernel of a patch model ported from hand-written loops, at the largest size timed for it.
The kernels are the examples named "backend", and [Porting a patch model from hand-written loops](@ref tutorial-backend-case-study) describes three of them.
The example "three towns" is the model of [Three towns, step by step](@ref tutorial-three-towns).
Each example is timed by up to four methods:

- the package, as a user calls it;
- a hand-written loop, a preallocated loop of the same model that the same backend differentiates;
- plain AD, the package with its [rules](@ref adjoint-routing) turned off by [`NoAdjoint`](@ref ComposableRecurrences.NoAdjoint), so that the backend differentiates the loop of the operator;
- hand-written rules, the hand-written loop with reverse rules written for Mooncake, for the examples that have them.

Each method is timed on the forward run and on the gradient by ForwardDiff, Mooncake reverse and Enzyme reverse.
The statistic is the minimum time, and each figure gives the time of the package over the time of the other method, so a ratio below 1 means the package is faster.

```@example performance
provenance_note() # hide
```

## [Against hand-written loops](@id benchmarks-hand-written)

```@example performance
loops_figure # hide
```

```@example performance
loops_text # hide
```

The forward run and ForwardDiff call no rule, so their ratios compare the loop of the operator with the hand-written loop.
On Mooncake reverse and Enzyme reverse the package runs its rules, and the hand-written loop is differentiated by the backend.

## Against plain AD

The rules are reverse passes, so only the two reverse backends have a time without them.

```@example performance
plain_figure # hide
```

```@example performance
plain_text # hide
```

An example with no mark on Enzyme reverse is one where Enzyme does not return a gradient of the loop without the rule.

## Against hand-written rules

```@example performance
rules_figure # hide
```

```@example performance
rules_text # hide
```

## Gradient cost on the tracked suite

The benchmark history workflow times a fixed set of cases on every commit to `main`: the forward run of each, and its gradient on each backend.
The figure gives each gradient time over the time of the forward run of the same case.

```@example performance
tracked_figure # hide
```

```@example performance
tracked_text # hide
```

ForwardDiff takes one pass per parameter, and each of these cases has at least one parameter per step.

## Reproducing the timings

Each example is a case in `test/ADFixtures/src/matrix_cases.jl`.
`task -t benchmark/Taskfile.yml matrix-docs` checks every hand-written loop against the package, times the examples and rewrites `benchmark/results/docs.csv`.
`julia --project=benchmark benchmark/run.jl` runs the tracked suite.
`benchmark/README.md` describes the other tools, among them the interleaved comparison of two revisions with a noise band.
