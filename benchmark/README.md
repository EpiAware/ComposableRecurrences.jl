# Benchmarks

Three tools time the package.
Each runs `matrix.jl`, one fresh process a target, on one Julia thread and
one BLAS thread.

## Compare two revisions: `ab.jl`

```sh
julia benchmark/ab.jl --base=origin/main --rounds=3
```

A round runs the base, the candidate and the base again, one process at a
time, in an order that rotates by round.
The two base runs time the same code, so their ratio is the noise of the
machine: the A/A band.
A cell is called faster or slower only when its minimum and its median are
both outside their bands and every round agrees.
The report is `ab-results/REPORT.md`, and `ab-results/ab.tsv` holds its
rows.
Both revisions are checked out as worktrees of commits, with this
checkout's `benchmark` and `test/ADFixtures` folders copied over them, so
commit the package changes to be timed first.

## Keep a history: `suite/run.jl`

```sh
julia benchmark/suite/run.jl --no-save            # print only
julia benchmark/suite/run.jl                      # save to benchmark-results
julia benchmark/suite/run.jl --store=DIR          # save to a directory
```

Run it by hand on one named machine, not on CI.
A run is one file under `runs/<machine>/`, named by time and commit, with
the commit, the machine and the AD package versions in its head.
`<machine>` is `BENCHMARK_MACHINE`, or the CPU model and thread count.
Each target runs twice, and the spread of the two is the run's noise band.
Saving rewrites `history.html` beside `runs/`: a page that compares two
runs and charts every run in commit order, one machine at a time.
`--release` labels a run with the release's tag.

## Time a modifier's routes: `gradient_routes`

`ComposableRecurrences.gradient_routes` is the tool for users.
Given a recurrence with a user's modifier it checks the modifier's
`step_pullback` and then times the gradient with it, with the local
derivative and by plain AD, on host arrays and on a device.
See its docstring.

## Figures: `figures.jl`

```sh
julia --project=docs benchmark/figures.jl ab-results docs/src/assets/benchmarks
```

It draws the figures of the performance page from an `ab.jl` result
directory and from the device and route timings in `benchmark/results`.

## Older tools

`run.jl` and `compare.jl` are managed files that the CI workflows call.
`matrix.jl` runs the full grid once and `matrix_report.jl` tabulates it.
`threshold.jl`, `methods.jl` and `step_pullback_ab.jl` are one-off studies.
