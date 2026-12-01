# Benchmarks

Every tool here times cells of `matrix.jl`: a case at a size, in an arm, on a target.
A target is the primal or the gradient on one AD backend, and each target runs in its own process on one Julia thread and one BLAS thread.

## Compare two revisions: `ab.jl`

```sh
julia benchmark/ab.jl --base=origin/main --cand=HEAD --rounds=3
```

A round runs the base, the candidate and the base again, one process at a time, in an order that rotates by round.
For round $r$ and a cell with base times $b_r$ and $b'_r$ and candidate time $c_r$,

```math
a_r = \log \frac{b'_r}{b_r}, \qquad d_r = \log \frac{c_r}{\sqrt{b_r b'_r}},
```

where $a_r$ is the A/A log ratio and $d_r$ the candidate's.
The noise band of a cell is the larger of the 90th percentile of $|a|$ over the cells and rounds of its target, and its own largest $|a_r|$.
A cell is faster or slower when the median of $d_r$ is outside the band and every $d_r$ has the same sign, for the minimum time and for the median time.
Any other cell is within noise.

The revisions are checked out as worktrees of commits, with this checkout's `benchmark`, `test/ADFixtures` and `test/usecases/references` folders and one resolved manifest copied onto both.
`ab-results/REPORT.md` holds the report and `ab-results/ab.tsv` its rows.
A rerun with the same `--out` resumes the run with the same commits.

## Record a commit: `suite/run.jl`

```sh
julia benchmark/suite/run.jl --no-save      # print only
julia benchmark/suite/run.jl                # save to the benchmark-results branch
julia benchmark/suite/run.jl --store=DIR    # save to a directory
```

The suite is run by hand on one named machine.
A run is one file, `runs/<machine>/<UTC time>-<short sha>.tsv`, whose head records the commit, the machine and the AD package versions.
`<machine>` is `BENCHMARK_MACHINE`, or the CPU model and thread count.
Each target runs `--repeats` times (default 2), and a target's noise band is the 90th percentile of the absolute log ratio between repeats.
Saving rewrites `history.html` beside `runs/`, which compares two runs and plots every run in commit order, one machine at a time.
A run with uncommitted changes is not saved.
`--release` labels a run `v<version>` and requires that tag on the commit.

## Time a modifier's gradient routes: `routes/run.jl`

```sh
julia --project=benchmark/routes benchmark/routes/run.jl
```

It calls `ComposableRecurrences.gradient_routes` on the modifier of `docs_modifier.jl` at 1 to 1000 strata, on host arrays, JLArrays and OpenCL arrays run by pocl, and writes `results/routes.tsv`.
JLArrays and pocl both execute on the CPU.

## Figures: `figures.jl`

```sh
julia --project=docs benchmark/figures.jl ab-results docs/src/assets/benchmarks
```

It draws the figures of the performance page from `ab.tsv` and `results/routes.tsv`.

## Other scripts

`run.jl` and `compare.jl` are managed files called by the CI workflows.
`matrix.jl` runs the full grid once and `matrix_report.jl` tabulates it.
`threshold.jl`, `methods.jl` and `step_pullback_ab.jl` are single studies.
