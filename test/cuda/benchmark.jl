# GPU timings of a renewal, a coupled renewal, a depletion and a delay
# convolution, against one CPU thread, and a profile of a renewal at 1,000
# strata. Prints a markdown table, minimum of a few runs in ms. Not part of
# `Pkg.test`. From the repository root:
#
#   julia --project=test/cuda --startup-file=no test/cuda/benchmark.jl
#
# Set `CR_BENCH_QUICK=1` to run the smaller sizes only.
using CUDA, KernelAbstractions, Adapt
using ComposableRecurrences
using ComposableRecurrences: ComposableRecurrences as CR
using LinearAlgebra: I

CUDA.functional() || error("no functional CUDA GPU")
CUDA.allowscalar(false)

const QUICK = get(ENV, "CR_BENCH_QUICK", "0") == "1"

# The problems of the issue's table: each builds its call for `S` strata and
# `T` steps, in float type `F`, on arrays made by `A`.
renewal_pmf(F, L) = F.(collect(range(1.0, 2.0; length = L)) ./ (1.5L))
# Centred on one, so a long renewal neither overflows nor vanishes in Float32.
inputs(F, S, T) = F.(1 .+ 0.1 .* sin.((1:S) .+ (1:T)'))

function renewal(A, F, S, T)
    r = Recurrence(A(renewal_pmf(F, 10)))
    R, h = A(inputs(F, S, T)), A(fill(F(1), S, 10))
    return () -> r(R; history = h)
end
function coupled(A, F, S, T)
    C = F.(Matrix(0.5I, S, S) .+ 0.5 / S)
    r = Recurrence(A(renewal_pmf(F, 10)); coupling = A(C))
    R, h = A(inputs(F, S, T)), A(fill(F(1), S, 10))
    return () -> r(R; history = h)
end
function depletion(A, F, S, T)
    r = Recurrence(
        A(renewal_pmf(F, 10)); modifiers = (
            CR.Depletion(PerStratum(A(fill(F(1.0e6), S)))),
            CR.Transform(+, PerStratum(A(fill(F(0.01), S)))),
        )
    )
    R, h = A(F(1.5) .* inputs(F, S, T)), A(fill(F(1), S, 10))
    return () -> r(R; history = h)
end
function delay(A, F, S, T)
    c = Convolution(A(renewal_pmf(F, 60)))
    x = A(inputs(F, S, T))
    return () -> c(x)
end

const PROBLEMS = [
    (
        "Renewal, 10 lags", renewal, QUICK ? [(1, 1_000), (1_000, 1_000)] :
            [(1, 10_000), (1_000, 10_000), (10_000, 5_000)],
    ),
    (
        "Renewal + dense coupling", coupled, QUICK ? [(100, 1_000)] :
            [(100, 10_000), (1_000, 10_000)],
    ),
    (
        "SIR-like Depletion + Transform(+)", depletion,
        QUICK ? [(1_000, 1_000)] : [(1_000, 10_000), (10_000, 5_000)],
    ),
    (
        "Delay convolution, 60 lags", delay, QUICK ? [(1_000, 1_000)] :
            [(1_000, 10_000), (10_000, 5_000)],
    ),
]

# The minimum time of `f` in ms over a few runs, after a warm-up run, and
# its result on the host.
function best_ms(f, sync; runs = 3)
    y = f()
    sync()
    t = Inf
    for _ in 1:runs
        t0 = time_ns()
        f()
        sync()
        t = min(t, (time_ns() - t0) / 1.0e6)
    end
    return t, Array(y)
end

fmt(x) = x >= 100 ? string(round(Int, x)) : string(round(x; sigdigits = 3))

function main()
    println(
        "| Problem | S × T | CPU F64 | GPU F64 | GPU F32 |",
        " speed-up F64 / F32 | max rel err F64 / F32 |"
    )
    println("|:--|:--|--:|--:|--:|:--|:--|")
    for (name, make, sizes) in PROBLEMS, (S, T) in sizes
        on_cpu = make(identity, Float64, S, T)
        cpu, ycpu = best_ms(on_cpu, () -> nothing; runs = 1)
        g64, y64 = best_ms(make(CuArray, Float64, S, T), CUDA.synchronize)
        g32, y32 = best_ms(make(CuArray, Float32, S, T), CUDA.synchronize)
        rel(y) = maximum(abs.(y .- ycpu)) / maximum(abs.(ycpu))
        println(
            "| $name | $S × $T | $(fmt(cpu)) | $(fmt(g64)) | $(fmt(g32)) | ",
            "$(fmt(cpu / g64)) / $(fmt(cpu / g32)) | ",
            "$(round(rel(y64); sigdigits = 2)) / ",
            "$(round(rel(y32); sigdigits = 2)) |"
        )
        flush(stdout)
    end
    println(
        "\nCUDA.@profile of a renewal at 1,000 strata, ",
        "10,000 steps (Float64):"
    )
    f = renewal(CuArray, Float64, 1_000, QUICK ? 1_000 : 10_000)
    f()
    CUDA.synchronize()
    return display(CUDA.@profile f())
end

main()
