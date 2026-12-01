# CR inside Wren models

This folder checks ComposableRecurrences (CR) inside Wren.jl models, for
issue #899.
It has three Wren models that use CR, each with a hand-loop reference that
has the same parameters and log density.
It checks gradients, times `lp` and `lp_and_grad`, and records where CR and
Wren rub against each other.

## Set-up

- Julia 1.13.4, 4 cores, 1 Julia thread and 1 BLAS thread for timings.
- Wren.jl at rev `78821e9a` (WrenCore 0.2.5, WrenDists 0.1.4), pinned in
  `Project.toml`.
- CR at `ba05903` (branch `claude/amazing-shannon-6nrow8`), as a path
  source.
- Enzyme 0.13.220, Mooncake 0.5.74, Reactant on the CPU device.

```sh
julia --project=. -e 'using Pkg; Pkg.instantiate()'
./run_all.sh                 # all checks, timings and reproducers
julia --project=. summarise.jl
```

## Files

| file | what it does |
|:--|:--|
| `models.jl` | the three models, CR and hand versions, and simulated data |
| `check_primal.jl` | asserts CR and hand log densities agree |
| `ad_check.jl` | `test_ad` against ForwardDiff; checks CR rules run |
| `bench.jl`, `run_bench.sh` | `benchmark_model` in fresh processes, 3 rounds |
| `summarise.jl` | median timings table from `results/raw.tsv` |
| `reactant_check.jl` | `test_ad` and timings under `AutoReactant` |
| `compile_check.jl` | build time, runtime activity and inference |
| `repro/` | standalone reproducers for the Wren issues below |
| `run_all.sh` | regenerates everything in `results/` |
| `results/` | logs and raw timings from the runs reported here |

## Models

All use 60 time points, a 7-lag generation interval and a negative binomial
likelihood.
The log of the reproduction number is a random walk.

- (a) `renewal`: one series.
  `Recurrence(gi)` gives infections from 7 seed values; `Convolution(delay)`
  gives expected reports with a 10-lag delay.
  64 parameters.
- (b) `strata`: 5 strata.
  `Recurrence(gi; coupling = mixing(m, C), modifiers =
  (Depletion(PerStratum(pop)),))`, then
  `Convolution(PerStratum(delays))` with one delay per stratum.
  305 parameters.
- (c) `tvdelay`: model (a) with a delay that changes with infection time.
  The delay table `W` is built from two parameters and used as
  `Convolution(TimeVarying(W, Primary()))`.
  66 parameters.

`check_primal.jl` compares CR and hand log densities at a prior draw; the
largest relative difference is 1.3e-12 (strata;
`results/check_primal.log`).

## What works

- All three CR models pass `test_ad` against ForwardDiff on Enzyme reverse
  and Mooncake reverse.
  The largest gradient error for a CR model is 2.2e-11 (strata, Enzyme;
  `results/ad_check.log`).
  `test_ad` draws a new point each run; an earlier run gave at most 1.6e-9.
- CR's reverse rules run inside Wren on both backends for all three models.
  Profiles of `lp_and_grad` show frames from `recurrence_adjoint.jl` (the
  `Recurrence` rule) and the `Convolution` pullback.
  CR logged no message about falling back to plain AD.
- No CR method error came up under Wren's types or tracing.
  Flat parameter vectors reshaped to matrices, `Beta` and `LogNormal`
  scalars, and a delay table built inside the model all passed into CR
  without glue code.
- Under `AutoReactant(AutoEnzyme(; mode = Reverse))` on the CPU, all three
  CR models trace, compile and pass `test_ad`.
  The hand-loop models fail there on scalar indexing (see friction 1).
- `lp` and `lp_and_grad` infer for every model on both backends.

## Timings

Median over 3 rounds of `benchmark_model(model, adtype; seconds = 2.0)`,
each round a fresh process, with CR, hand and a repeat of CR (A/A) run in a
rotating order.
`grad A/A` is the repeat CR time over the first; it shows run-to-run noise
of about 15%.

| model | backend | `lp` CR (µs) | `lp` hand (µs) | grad CR (µs) | grad hand (µs) | grad CR / hand | grad A/A | allocs CR / hand |
|:--|:--|--:|--:|--:|--:|--:|--:|--:|
| renewal | Enzyme | 3.57 | 3.93 | 9.02 | 16.36 | 0.55 | 0.96 | 62 / 33 |
| renewal | Mooncake | 4.04 | 4.04 | 25.99 | 36.31 | 0.72 | 0.98 | 62 / 32 |
| strata | Enzyme | 28.76 | 24.47 | 66.14 | 107.10 | 0.62 | 0.98 | 143 / 98 |
| strata | Mooncake | 33.45 | 30.10 | 140.11 | 280.54 | 0.50 | 0.85 | 170 / 129 |
| tvdelay | Enzyme | 19.62 | 18.58 | 31.57 | 45.43 | 0.70 | 1.12 | 86 / 65 |
| tvdelay | Mooncake | 20.18 | 27.05 | 73.69 | 120.20 | 0.61 | 1.03 | 86 / 67 |

- The gradient with CR takes 0.5 to 0.7 times as long as with the hand
  loops in every case.
- `lp` is within noise, except strata, where CR is about 15% slower.
- CR allocates more often (20 to 45 more allocations per call),
  but its gradients are still faster.
- Per-round times are in `summarise.jl` output and `results/raw.tsv`.

Reactant on the CPU, CR models only, counts capped at 40 (friction 3), one
2 s run each (`results/reactant.log`):

| model | first `test_ad` (s) | grad error | `lp` (µs) | `lp_and_grad` (µs) |
|:--|--:|--:|--:|--:|
| renewal | 58 | 1.2e-12 | 161 | 255 |
| strata | 20 | 2.2e-11 | 215 | 309 |
| tvdelay | 10 | 5.5e-12 | 187 | 356 |

With KernelAbstractions and Adapt also loaded the gradients take 235, 345
and 272 µs (`results/reactant_ka.log`).
These are 10 to 30 times the Enzyme times above.
The first `test_ad` time includes compiling Reactant itself.

Compile cost in a fresh process (`results/compile_check.log`), seconds to
build `VecModel`, which compiles the gradient:

| model | Enzyme CR | Enzyme hand | Mooncake CR | Mooncake hand |
|:--|--:|--:|--:|--:|
| renewal | 89 | 53 | 40 | 36 |
| strata | 110 | 83 | 53 | 51 |
| tvdelay | 80 | 55 | 50 | 45 |

Enzyme ran first in each process, so its times include compiling shared
code; the CR minus hand differences are the useful part.
CR adds 25 to 36 s to the Enzyme build and 2 to 5 s to the Mooncake build.
After the build, the first `lp_and_grad` takes 0.01 s on Enzyme and 0.13 to
0.2 s on Mooncake.

Wren turned on Enzyme runtime activity for strata, for both the CR and the
hand version, and not for the other models.

## Points of friction

### 1. Element-wise model code fails under Reactant

The hand loops index traced arrays one element at a time, which Reactant
refuses (`Scalar indexing is disallowed`).
The same happened in our first versions of the models' own code, outside
CR: `nb(μ[t], φ)` in a loop, `Matrix{T}(I, S, S)` in `mixing`, and a
comprehension in `delay_table`.
Rewriting these as broadcasts fixed them.
CR itself traced without changes.

Reproducer: `julia --project=. reactant_check.jl renewal` (the hand
version fails).

Recommendation: nothing in CR.
A sentence in CR's docs saying that CR operators trace under Reactant, and
that code around them must be written with broadcasts, would help.

### 2. Wren `@batch` falls back to an unbatched loop that does not differentiate

`@batch` only batches when distribution arguments are plain index
expressions such as `p[t]`.
With `NegativeBinomial(φ, φ / (φ + μ[t]))` Wren prints an `@info` and runs
the loop unbatched.
Building the gradient for that loop then fails on plain Enzyme reverse
(`EnzymeRuntimeException`, `jl_call calling convention not implemented`),
with or without Reactant loaded.
Under Reactant it fails with
`TypeError: in new, expected DataType, got Type{Memory{Any}}`.
Writing `p = φ ./ (φ .+ μ)` before the loop and `p[t]` inside it works on
every backend.
This does not involve CR.
We did not check Mooncake on this reproducer.

Reproducer: `repro/batch_fallback.jl`; output in
`results/batch_fallback.log`.

Recommendation: upstream Wren issue.

### 3. WrenDists `NegativeBinomial` returns NaN under Reactant for large counts

For one observation with mean 10, a count of 50 gives a finite log density
under Reactant, while 176 gives NaN.
Plain Enzyme gives finite values for both.
This does not involve CR.
`reactant_check.jl` caps counts at 40 to work around it.

Reproducer: `repro/nb_nan.jl`.

| count | Reactant `lp` | Enzyme `lp` |
|--:|--:|--:|
| 50 | -10.93 | -10.93 |
| 100 | -18.11 | -18.11 |
| 150 | -25.48 | -25.48 |
| 176 | NaN | -29.35 |

Output in `results/nb_nan.log`.

Recommendation: upstream Wren issue.

### 4. A `Primary()` delay takes no history

`Convolution(TimeVarying(W, Primary()))(x; history = h)` throws an
`ArgumentError`, because column `τ` of `W` belongs to infection time `τ`
and there is no column for times before 1.
Model (c) therefore ignores infections from before time 1, while model (a)
counts the seeds.
To include them, a user puts the seeds at the start of `x` and adds columns
to `W`.

Recommendation: nothing; the error message already says what to do.
An example in the `TimeVarying` docs would make it easier to find.

### 5. Reactant gradients cost hundreds of µs per call

The Reactant gradient times above are 10 to 30 times the Enzyme times for
these sizes.
#899 found that this is mostly Wren's per-call transfer to and from the
device, and the times here are similar for all three models.

Recommendation: nothing in CR.

### 6. Building the `Recurrence` inside the model body

The models build `Recurrence` and `Convolution` inside the `@wren`
function, so they are rebuilt on each call.
This needed no special handling, and CR is still faster than the hand
loops.
We did not measure building them outside the model separately.

Recommendation: nothing.

## Do we need a Wren extension?

No.
CR works inside Wren models with no glue: its rules run under Enzyme and
Mooncake, and its operators trace under Reactant.
Each friction point is either in Wren (2, 3, 5), in model code around CR
(1), or a documented design choice (4).

## Not run

- Reactant on a GPU: no GPU in this environment.
- Reactant timings for the hand loops: they do not trace (friction 1).
- Enzyme forward mode, ForwardDiff timings and samplers: outside the
  scope of #899.
- Sizes other than 60 time points and 5 strata.
