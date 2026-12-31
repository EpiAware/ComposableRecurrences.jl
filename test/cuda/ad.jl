# Reverse-mode AD backends end to end on CUDA arrays: Enzyme reverse and
# Mooncake reverse gradients of a loss through each case, on `CuArray`s,
# against ForwardDiff on the host. Each gradient is taken twice. Prints a
# table of backend by case and the first frame of each failure. Not part of
# `Pkg.test`.
# From the repository root:
#
#   julia --project=test/cuda --startup-file=no test/cuda/ad.jl
using CUDA, KernelAbstractions
using CUDA.CUSPARSE: CuSparseMatrixCSR
using ComposableRecurrences
using ComposableRecurrences: ComposableRecurrences as CR
using ADTypes: AutoEnzyme, AutoForwardDiff, AutoMooncake
using DifferentiationInterface: gradient
using Enzyme: Enzyme
using ForwardDiff: ForwardDiff
using Mooncake: Mooncake
using LinearAlgebra: Diagonal, I
using SparseArrays: sparse

CUDA.functional() || error("no functional CUDA GPU")
CUDA.allowscalar(false)

const S, T, L = 8, 40, 5

# Each case is a loss of a parameter vector `θ`, built with arrays moved by
# `A` (`identity` on the host, `CuArray` on the device) and sparse matrices
# by `sp`.
function cases(A, sp)
    pmf = collect(range(1.0, 2.0; length = L)) ./ (1.5L)
    R = A(1 .+ 0.5 .* abs.(sin.((1:S) .+ (1:T)')))
    h = A(fill(1.0, S, L))
    W = A(cos.(0.37 .* reshape(1:(S * T), S, T)))
    C = Matrix(0.5I, S, S) .+ 0.5 / S
    Cs = copy(C)
    Cs[abs.(Cs) .< 0.1] .= 0
    G = pmf .* (1 .+ 0.1 .* sin.((1:L) .+ (1:T)'))
    hz = 0.1 .+ 0.05 .* sin.(1:T)
    day = 0.1 .+ 0.05 .* cos.(1:S)
    # `kernel_weights` reads the hazard up to `n + L - 1`.
    n = T - L + 1
    half = T ÷ 2
    loss(y) = sum(W .* y)
    # Built once: the backends differentiate the run, not the sparse type's
    # construction.
    Csp = sp(sparse(Cs))
    rec(θ; kw...) = loss(Recurrence(θ; kw...)(R; history = h))
    return [
        "Recurrence, dense kernel" => (rec, pmf),
        "Recurrence, TimeVarying kernel" =>
            (θ -> rec(TimeVarying(reshape(θ, L, T))), vec(G)),
        "Recurrence, dense coupling" =>
            (θ -> rec(θ; coupling = A(C)), pmf),
        "Recurrence, CSR coupling" =>
            (θ -> rec(θ; coupling = Csp), pmf),
        # A weight on lag 0 per stratum, constant and fitted, then beside
        # couplings: a diagonal one is solved for at once, a dense one step by
        # step.
        "Recurrence, lag 0 weight per stratum" =>
            (θ -> rec(θ; same_day = PerStratum(A(day))), pmf),
        "Recurrence, fitted lag 0 weight per stratum" => (
            θ -> loss(
                Recurrence(A(pmf); same_day = PerStratum(θ))(R; history = h)
            ), day,
        ),
        "Recurrence, lag 0 weight, diagonal coupling" => (
            θ -> rec(
                θ; same_day = PerStratum(A(day)),
                coupling = Diagonal(A(fill(0.9, S)))
            ), pmf,
        ),
        "Recurrence, lag 0 weight, dense coupling" => (
            θ -> rec(θ; same_day = PerStratum(A(day)), coupling = A(C)), pmf,
        ),
        "Recurrence, lag 0 weight over time" => (
            θ -> rec(θ; same_day = TimeVarying(A(hz))), pmf,
        ),
        # Not `sum(abs2, y)`, which Enzyme refuses on `CuArray`s whatever `y`
        # comes from.
        "Recurrence, lag 0 weight, stopped early" => (
            θ -> sum(
                A(cos.(0.37 .* reshape(1:(S * half), S, half))) .*
                    Recurrence(θ; same_day = PerStratum(A(day)))(
                    R; history = h, stop = half
                )
            ), pmf,
        ),
        "Recurrence, lag 0 weight, a number" =>
            (θ -> rec(θ; same_day = 0.1), pmf),
        "Recurrence, lag 0 weight, a number, one series" => (
            θ -> sum(
                A(hz) .* Recurrence(θ; same_day = 0.1)(
                    A(1 .+ hz); history = A(ones(L))
                )
            ), pmf,
        ),
        "Recurrence, lag 0 weight, a number, coupling 0.9I" =>
            (θ -> rec(θ; same_day = 0.1, coupling = 0.9I), pmf),
        "Convolution, fixed kernel" =>
            (θ -> loss(Convolution(θ)(R)), pmf),
        "Convolution, computed kernel" => (
            θ -> loss(
                Convolution(
                    TimeVarying(
                        A(pmf) * CR.Survival(TimeVarying(θ)), CR.Primary()
                    )
                )(R)
            ), hz,
        ),
        "pressure" => (
            θ -> begin
                r = Recurrence(θ; coupling = A(C))
                loss(CR.pressure(r, r(R; history = h); history = h))
            end, pmf,
        ),
        "kernel_weights" => (
            θ -> sum(
                A(cos.(0.37 .* reshape(1:(L * n), L, n))) .* CR.kernel_weights(
                    TimeVarying(
                        1 - CR.Survival(CR.Derived(*, A(pmf), TimeVarying(θ))),
                        CR.Primary()
                    ), n
                )
            ), hz,
        ),
        "Modifiers, Depletion and Redistribute" => (
            θ -> rec(
                θ; modifiers = (
                    CR.Depletion(200.0, CR.Hazard()),
                    CR.Redistribute(A(0.9 .* C); leak = true),
                )
            ), pmf,
        ),
        "growth, strata that do not mix" => (
            θ -> sum(
                A(cos.(1:S)) .* CR.growth(
                    Recurrence(θ; coupling = Diagonal(A(0.9 .+ 0.01 .* (1:S)))),
                    PerStratum(A(1 .+ 0.1 .* (1:S)))
                ).rate
            ), pmf,
        ),
        "contributions, Primary reporting triangle" => (
            θ -> sum(
                CR.contributions(
                    Convolution(θ), R; gain = 0.7, indexing = CR.Primary()
                )
            ), pmf,
        ),
        "Recurrence, Resume() state" => (
            θ -> begin
                r = Recurrence(
                    θ; modifiers = (CR.Depletion(200.0, CR.Hazard()),)
                )
                res = r(R; history = h, stop = 20, record = CR.Resume())
                loss(hcat(res.y, r(R; state = res.state)))
            end, pmf,
        ),
        "window_sums" => (
            θ -> sum(CR.window_sums(Convolution(θ)(R), [10, 25, 40])), pmf,
        ),
        "Convolution transpose" => (
            θ -> loss(transpose(Convolution(θ))(R)), pmf,
        ),
    ]
end

const BACKENDS = [
    "Enzyme reverse" => AutoEnzyme(;
        mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
        function_annotation = Enzyme.Const
    ),
    "Mooncake reverse" => AutoMooncake(; config = nothing),
    "ForwardDiff on device" => AutoForwardDiff(),
]

# The first frame of an error inside a package, to say where it failed.
function where_failed(bt)
    for fr in stacktrace(bt)
        file = string(fr.file)
        packages = r"ComposableRecurrences|Enzyme|Mooncake|GPUArrays|CUDA"
        occursin(packages, file) &&
            return "$(fr.func) at $(basename(file)):$(fr.line)"
    end
    return "?"
end

# How far the gradient `g` is from the reference `ref`.
function compared(g, ref)
    err = maximum(abs.(Array(g) .- ref)) / max(1, maximum(abs.(ref)))
    err < 1.0e-8 && return "ok ($(round(err; sigdigits = 2)))"
    return "WRONG (rel err $(round(err; sigdigits = 3)))"
end

# The result of `gradient(f, b, θ)` against `ref`, or its error.
function result_of(f, b, θ, ref)
    return try
        compared(gradient(f, b, θ), ref)
    catch e
        msg = first(split(sprint(showerror, e), '\n'))
        "error: $(first(msg, 100)) [$(where_failed(catch_backtrace()))]"
    end
end

function run_all()
    host = cases(identity, identity)
    rows = []
    for (i, (name, (fh, θh))) in enumerate(host)
        ref = try
            gradient(fh, AutoForwardDiff(), θh)
        catch e
            msg = first(sprint(showerror, e), 120)
            push!(rows, (name, "host reference", "error: $msg", ""))
            continue
        end
        for (bname, b) in BACKENDS
            # New arrays each time, as a backend that frees an array it does
            # not own makes every later use of that array fail.
            _, (fd, _) = cases(CuArray, CuSparseMatrixCSR)[i]
            θd = CuArray(θh)
            first_call = result_of(fd, b, θd, ref)
            # An array freed too often fails at its next use.
            GC.gc(true)
            CUDA.reclaim()
            second_call = result_of(fd, b, θd, ref)
            push!(rows, (name, bname, first_call, second_call))
            println(
                rpad(name, 52), rpad(bname, 24), first_call,
                "; second call: ", second_call
            )
            flush(stdout)
        end
    end
    return rows
end

rows = run_all()
println("\n| Case | Backend | First call | Second call |\n|:--|:--|:--|:--|")
foreach(r -> println("| ", join(r, " | "), " |"), rows)
