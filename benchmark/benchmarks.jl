# PACKAGE-OWNED — scaffold writes this once and never overwrites it.
#
# Benchmark suite definition. Build a BenchmarkTools `BenchmarkGroup` named
# `SUITE`; the managed `run.jl` / `compare.jl` consume it. Put AD-gradient
# benchmarks under the `"AD gradients"` group so the comparison comment folds
# them into a compact per-(scenario x backend) matrix. Edit freely.

using BenchmarkTools
using ComposableRecurrences

const SUITE = BenchmarkGroup()

# Every entry below sets `evals = 1, seconds = 1, gctrial = false`.
# That is one evaluation per sample, for at most a second.
# The convolution body entries at the end take 100 evaluations a sample,
# since each is well under a microsecond.
# Setting `evals` marks an entry as tuned, so the `tune!` pass of the
# history workflow skips it rather than spending seconds per entry
# estimating an evaluation count.
# The pull request workflow also measures with `seconds = 1`. The entries
# keep BenchmarkTools' default sample count: a lower cap raises the minimum
# of the fastest entries and widens its spread between runs. The gradients
# of the `ad` tier are the exception (see `_GRADIENT_SAMPLES`).
# `gctrial = false` drops the full garbage collections before each entry.
# With every AD backend loaded the heap is large and each collection takes
# seconds. A full collection would not steady the entries that allocate,
# such as the primal `Evaluation` cases: their samples pay the heap's state,
# so their minimum moves between runs of the same code while their median
# does not. Read a change in such an entry from its median.

# BenchmarkTools runs full garbage collections (`gcscrub`) before every
# group it tunes or runs, whatever the entries set. The AD grid has a group
# per scenario, and with the AD backends loaded each collection takes
# seconds. Compiling a group allocates more than a tenth of the live heap,
# so the allocation threshold BenchmarkTools 1.9 adds would not skip them.
# A collection before a group does not change the minimum time reported,
# and Julia still collects as it allocates, so they are skipped here.
if isdefined(BenchmarkTools, :gcscrub)
    BenchmarkTools.gcscrub() = nothing
end

# The AD gradient grid, read from the package-owned `test/ADFixtures`
# registry: declare a scenario or a broken pair there, not here.
# Every timed function goes through `ADFixtures.direct_call`, which fails
# the run if the function is reached through the dynamic call the tests
# use: a backend's run-time lookup at that call takes a microsecond or
# more, which for a small scenario is most of the time.
using ADFixtures
import DifferentiationInterface as DI

# The history workflow times each tag with that tag's own `test/ADFixtures`
# (EpiAwarePackageTools 0.5.2). Fixtures from before this suite's registry
# calls, those of v0.1.0, cannot build its gradient grid or matrix cases,
# so such a revision times the convolution body alone.
const _CURRENT_FIXTURES = isdefined(ADFixtures, :benchmarked_backends)
_CURRENT_FIXTURES || @warn "test/ADFixtures predates this suite: " *
    "timing the convolution body alone"

# `BENCHMARK_TIER`: `pr`, the default when unset or empty, is small enough
# for a pull request job; `full` times everything below. `pr` leaves out the
# registry scenarios, the `NoAdjoint` and `loop` arms, the forward modes and
# the convolution methods, FFT included. `ad` times the registry gradients
# alone: it is the extra tier `benchmark-history.yaml` runs daily for the AD
# comparison page.
const _TIER = let tier = String(strip(get(ENV, "BENCHMARK_TIER", "")))
    isempty(tier) || tier in ("pr", "full", "ad") ||
        error("unknown BENCHMARK_TIER $tier; use pr, full or ad")
    tier
end
const _FULL = _TIER == "full"
const _AD_ONLY = _TIER == "ad"
# The `ad` tier keeps at most 1000 samples a gradient. Most entries fill
# BenchmarkTools' 10000, and the tier's merged results file then passes
# GitHub's 100 MB file limit, so the tier cannot be deployed.
const _GRADIENT_SAMPLES =
    _AD_ONLY ? 1000 : BenchmarkTools.DEFAULT_PARAMETERS.samples
# `BENCHMARK_LIST_ONLY=true` is set by the history workflow when it only
# reads the group and backend names, so each gradient gets a placeholder
# rather than being prepared.
const _LIST_ONLY = get(ENV, "BENCHMARK_LIST_ONLY", "") == "true"
const _PR_BACKENDS = ("ForwardDiff", "Mooncake reverse", "Enzyme reverse")

# The backends the package targets: ForwardDiff, and Enzyme and Mooncake in
# forward and reverse mode. The registry also lists ReverseDiff, which the AD
# tests still run, but the suite does not time it.
#
# `BENCHMARK_BACKENDS`, a comma-separated list of these backend names and
# `primal`, limits the suite to those parts, so a workflow can split it
# across jobs: each backend's gradients, and `primal` for the primal
# timings and the convolution groups, whose gradients are all Mooncake's.
# Unset or empty, the suite times every part of its tier.
# `BENCHMARK_MATRIX=false` also leaves out the matrix cases' gradients,
# so a job times only the registry grid; the `primal` groups follow
# `BENCHMARK_BACKENDS` alone.
const _ALL_BACKENDS = _CURRENT_FIXTURES ?
    ADFixtures.benchmarked_backends() : NamedTuple[]
const _SELECTED = let spec = strip(get(ENV, "BENCHMARK_BACKENDS", ""))
    if isempty(spec)
        nothing
    else
        names = Set(
            String(strip(n)) for n in split(spec, ",") if !isempty(strip(n))
        )
        known = Set(["primal"; [e.name for e in _ALL_BACKENDS]])
        unknown = setdiff(names, known)
        isempty(unknown) || !_CURRENT_FIXTURES || error(
            "unknown BENCHMARK_BACKENDS $(join(sort!(collect(unknown)), ", "))"
        )
        names
    end
end
# `BENCHMARK_AD_BACKEND`, one backend name, is what the kit's benchmark
# workflows set to give each AD backend its own runner. It keeps that
# backend's gradients only and leaves out `primal`, on top of
# `BENCHMARK_BACKENDS`.
const _ONLY = let only = String(strip(get(ENV, "BENCHMARK_AD_BACKEND", "")))
    isempty(only) || only in [e.name for e in _ALL_BACKENDS] ||
        !_CURRENT_FIXTURES || error("unknown BENCHMARK_AD_BACKEND $only")
    only
end
_selected(name) = !(_AD_ONLY && name == "primal") &&
    (isempty(_ONLY) || name == _ONLY) &&
    (_SELECTED === nothing || name in _SELECTED)
const BENCHMARK_BACKENDS = filter(e -> _selected(e.name), _ALL_BACKENDS)

# The tag of an `"AD gradients"` group whose functions are all called
# directly. A result file whose group lacks it timed the registry scenarios
# through the tests' dynamic call, so its registry times do not compare
# with the times of a file that carries it.
const DIRECT_CALL_TAG = "direct call"

let grad = BenchmarkGroup([DIRECT_CALL_TAG])
    for entry in (_FULL || _AD_ONLY ? BENCHMARK_BACKENDS : ())
        for scen in ADFixtures.scenarios()
            ADFixtures.exclusion_reason(scen.name, entry.name) === nothing ||
                continue
            if _LIST_ONLY
                haskey(grad, scen.name) ||
                    (grad[scen.name] = BenchmarkGroup())
                grad[scen.name][entry.name] = @benchmarkable nothing
                continue
            end
            f = ADFixtures.direct_call(scen.f)
            prep = try
                DI.prepare_gradient(f, entry.backend, scen.x, scen.contexts...)
            catch
                @warn "no gradient prep" scen.name entry.name
                continue
            end
            haskey(grad, scen.name) ||
                (grad[scen.name] = BenchmarkGroup())
            grad[scen.name][entry.name] = @benchmarkable(
                DI.gradient(
                    $f, $prep, $(entry.backend), $(scen.x),
                    $(scen.contexts)...
                ),
                evals = 1, seconds = 1, gctrial = false,
                samples = _GRADIENT_SAMPLES
            )
        end
    end
    SUITE["AD gradients"] = grad
end

# The `ci` tier of the benchmark matrix (`matrix.jl` runs the full grid):
# each case's primal, and, in the `full` tier, its gradient on every
# benchmarked backend in three arms: the operator as users call it, under
# `NoAdjoint`, and, where the case has one, the hand-written `loop`
# baseline. The comparison comment then shows each backend's rule gain and
# its ratio to the loop. The `pr` tier times the `rule` arm only.
# On the forward modes and ForwardDiff the rule and `NoAdjoint` arms run the
# same code, as the rules are reverse rules; both are timed so every backend
# covers the same cells.
# Plain Enzyme reverse is wrong on a repeated sparse `mul!`, so it skips the
# sparse cases.
# Each gradient is taken once here, so an arm a backend cannot run is left
# out with a warning rather than failing the whole run.
# The history workflow runs this script, and the
# registry, against older releases: a case or arm needing a feature the
# loaded version lacks is left out (`MatrixCases.available`, and
# `ADFixtures.supports` for the scenarios above), and one that still fails
# to build or run is skipped with a warning.
using ADFixtures: MatrixCases

# Left out with `BENCHMARK_MATRIX=false` (see `BENCHMARK_BACKENDS` above)
# and in the `ad` tier.
const _MATRIX = get(ENV, "BENCHMARK_MATRIX", "true") != "false" &&
    !_AD_ONLY && _CURRENT_FIXTURES
# The `pr` tier times only the `rule` arm, on its three backends.
const _MATRIX_ARMS = _FULL ? ("rule", "NoAdjoint", "loop") : ("rule",)
const _MATRIX_BACKENDS = _FULL ? BENCHMARK_BACKENDS :
    filter(e -> e.name in _PR_BACKENDS, BENCHMARK_BACKENDS)

if _MATRIX
    let eval_group = BenchmarkGroup(), grad = SUITE["AD gradients"]
        for c in MatrixCases.CASES, z in MatrixCases.sizes(c, "ci")
            MatrixCases.available(c) || continue
            label = "Matrix $(c.name) $(z)"
            f, θ = try
                built = MatrixCases.build(c, z, "rule")
                first(built)(last(built))
                built
            catch
                @warn "matrix case not built" c.name
                continue
            end
            f = ADFixtures.direct_call(f)
            _selected("primal") && (
                eval_group[label] = @benchmarkable(
                    $f($θ), evals = 1, seconds = 1, gctrial = false
                )
            )
            for arm in _MATRIX_ARMS, entry in _MATRIX_BACKENDS
                arm in MatrixCases.arms(c) && MatrixCases.available(c, arm) ||
                    continue
                c.sparse && entry.name == "Enzyme reverse" && continue
                name = arm == "rule" ? label :
                    arm == "loop" ? "Loop $label" : "NoAdjoint $label"
                if _LIST_ONLY
                    haskey(grad, name) || (grad[name] = BenchmarkGroup())
                    grad[name][entry.name] = @benchmarkable nothing
                    continue
                end
                f, θ = MatrixCases.build(c, z, arm)
                f = ADFixtures.direct_call(f)
                prep = try
                    p = DI.prepare_gradient(f, entry.backend, copy(θ))
                    DI.gradient(f, p, entry.backend, θ)
                    p
                catch
                    @warn "no gradient" label arm entry.name
                    continue
                end
                haskey(grad, name) || (grad[name] = BenchmarkGroup())
                grad[name][entry.name] = @benchmarkable(
                    DI.gradient($f, $prep, $(entry.backend), $θ),
                    evals = 1, seconds = 1, gctrial = false
                )
            end
        end
        isempty(eval_group) || (SUITE["Evaluation"] = eval_group)
    end
end

# The fixed-kernel convolution body against the forms it replaced, at
# `T = 200`, `L = 20`: BLAS `axpy!` per lag, a native loop per lag, and the
# package's body. A Julia or BLAS upgrade that reorders them shows up here.
using LinearAlgebra: axpy!

function _bench_conv_per_lag!(axpy, y, c, X, m)
    T = length(y)
    for d in 0:(length(c) - 1)
        j0 = max(1, d + 1 - m)
        j0 > T && break
        axpy(c[d + 1], view(X, (m + j0 - d):(m + T - d), 1), view(y, j0:T))
    end
    return y
end
function _bench_native_axpy!(α, x, y)
    @inbounds @simd ivdep for i in eachindex(x, y)
        y[i] += α * x[i]
    end
    return y
end

_selected("primal") && let body = BenchmarkGroup(), T = 200, L = 20
    c = fill(1 / L, L)
    X = ones(L + T, 1)
    y = zeros(T)
    body["BLAS axpy per lag"] = @benchmarkable(
        _bench_conv_per_lag!(axpy!, $y, $c, $X, $L),
        evals = 100, seconds = 1, gctrial = false
    )
    body["native axpy per lag"] = @benchmarkable(
        _bench_conv_per_lag!(_bench_native_axpy!, $y, $c, $X, $L),
        evals = 100, seconds = 1, gctrial = false
    )
    x = ones(L + T)
    # Its arguments changed after 0.2.0.
    if isdefined(ComposableRecurrences, :_convolve_shifted!) &&
            applicable(ComposableRecurrences._convolve_shifted!, y, c, x, 1, L)
        body["package"] = @benchmarkable(
            ComposableRecurrences._convolve_shifted!($y, $c, $x, 1, $L),
            evals = 100, seconds = 1, gctrial = false
        )
    end
    SUITE["Convolution body"] = body
end

# A seasonal series that reads lag 52, or
# lags 1 and 52, as a dense kernel and as `Lags`, beside a dense lag-1 kernel.
# A `Lags` step reads only its lags, so lag 52 costs about what lag 1 does.
# The same lags per week (`TimeVarying`) and in a convolution from lag 0.
if _selected("primal") && isdefined(ComposableRecurrences, :Lags)
    let lags = BenchmarkGroup(), T = 200
        add = sin.(1:T)
        h1, h52 = ones(1, 1), ones(1, 52)
        Lags = ComposableRecurrences.Lags
        G = 0.5 .+ 0.1 .* sin.((1:2) .+ (1:T)')
        dense_G = vcat(G[1:1, :], zeros(50, T), G[2:2, :])
        cases = (
            ("dense lag 1", Recurrence([1.0]), h1),
            ("dense lag 52", Recurrence(vcat(zeros(51), 1.0)), h52),
            ("Lags lag 52", Recurrence(Lags([52], [1.0])), h52),
            ("dense lags 1 and 52", Recurrence(vcat(0.5, zeros(50), 0.5)), h52),
            ("Lags lags 1 and 52", Recurrence(Lags([1, 52], [0.5, 0.5])), h52),
            (
                "dense lags 1 and 52 per time",
                Recurrence(TimeVarying(dense_G)), h52,
            ),
            (
                "Lags lags 1 and 52 per time",
                Recurrence(Lags([1, 52], TimeVarying(G))), h52,
            ),
        )
        for (name, r, h) in cases
            lags[name] = @benchmarkable(
                $r(; history = $h, add = $add),
                evals = 100, seconds = 1, gctrial = false
            )
        end
        x = 1 .+ 0.1 .* sin.(1:T)
        convolutions = (
            ("dense convolution lags 0 and 52", vcat(0.5, zeros(51), 0.5)),
            ("Lags convolution lags 0 and 52", Lags([0, 52], [0.5, 0.5])),
        )
        for (name, k) in convolutions
            c = Convolution(k)
            lags[name] = @benchmarkable(
                $c($x), evals = 100, seconds = 1, gctrial = false
            )
        end
        SUITE["Seasonal lags"] = lags
    end
end

# Direct against FFT lag sums, forward and Mooncake gradient, either side of
# the crossover: FFT pays only for long kernels.
using FFTW: FFTW
using Mooncake: Mooncake
using ADTypes: AutoMooncake

if _FULL && _selected("primal") && isdefined(ComposableRecurrences, :FFTMethod)
    let methods = BenchmarkGroup()
        backend = AutoMooncake(; config = nothing)
        sizes = (
            (1, 200, 32), (1, 200, 64), (1, 300, 60), (1, 2000, 32),
            (1, 2000, 100), (1, 20000, 500), (50, 200, 64),
        )
        arms = (
            ("Direct", ComposableRecurrences.Direct()),
            ("FFT", ComposableRecurrences.FFTMethod()),
        )
        for (S, T, L) in sizes, (name, method) in arms
            x = S == 1 ? rand(T) : rand(S, T)
            w = rand(size(x)...)
            label = "S $S T $T L $L"
            haskey(methods, label) || (methods[label] = BenchmarkGroup())
            c = Convolution(fill(1 / L, L); method)
            methods[label]["$name forward"] = @benchmarkable(
                $c($x), evals = 1, seconds = 1, gctrial = false
            )
            loss = k -> sum(w .* Convolution(k; method)(x))
            k = fill(1 / L, L)
            prep = DI.prepare_gradient(loss, backend, k)
            methods[label]["$name Mooncake gradient"] = @benchmarkable(
                DI.gradient($loss, $prep, $backend, $k),
                evals = 1, seconds = 1, gctrial = false
            )
        end
        SUITE["Convolution methods"] = methods
    end
end

# A kernel per stratum and a history before the first time, beside the plain
# call: all three sum in the layout of the input. A form that goes back to a
# transposed copy takes two to three times as long.
if _selected("primal") && isdefined(ComposableRecurrences, :PerStratum)
    let forms = BenchmarkGroup(), S = 50, T = 120, L = 7
        backend = AutoMooncake(; config = nothing)
        x, h = rand(S, T), rand(S, L)
        k, K = fill(1 / L, L), fill(1 / L, S, L)
        cases = (
            ("shared kernel", k, k -> Convolution(k)(x)),
            ("shared kernel, history", k, k -> Convolution(k)(x; history = h)),
            (
                "kernel per stratum", K,
                K -> Convolution(ComposableRecurrences.PerStratum(K))(x),
            ),
        )
        for (name, k, f) in cases
            loss = k -> sum(f(k))
            prep = DI.prepare_gradient(loss, backend, k)
            forms["$name forward"] = @benchmarkable(
                $f($k), evals = 1, seconds = 1, gctrial = false
            )
            forms["$name Mooncake gradient"] = @benchmarkable(
                DI.gradient($loss, $prep, $backend, $k),
                evals = 1, seconds = 1, gctrial = false
            )
        end
        SUITE["Convolution forms"] = forms
    end
end
