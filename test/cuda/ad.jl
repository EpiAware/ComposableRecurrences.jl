# Reverse-mode AD backends end to end on CUDA arrays: Enzyme reverse and
# Mooncake reverse gradients of a loss through each case, on `CuArray`s,
# against ForwardDiff on the host. Prints a table of backend by case
# and the first frame of each failure. Not part of `Pkg.test`.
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
        # Enzyme stops with an error for a number beside device arrays.
        "Recurrence, lag 0 weight, a number" =>
            (θ -> rec(θ; same_day = 0.1), pmf),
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

function run_all()
    host = cases(identity, identity)
    dev = cases(CuArray, CuSparseMatrixCSR)
    rows = []
    for ((name, (fh, θh)), (_, (fd, _))) in zip(host, dev)
        ref = try
            gradient(fh, AutoForwardDiff(), θh)
        catch e
            msg = first(sprint(showerror, e), 120)
            push!(rows, (name, "host reference", "error: $msg"))
            continue
        end
        for (bname, b) in BACKENDS
            θd = CuArray(θh)
            result = try
                g = gradient(fd, b, θd)
                scale = max(1, maximum(abs.(ref)))
                err = maximum(abs.(Array(g) .- ref)) / scale
                err < 1.0e-8 ? "ok ($(round(err; sigdigits = 2)))" :
                    "WRONG (rel err $(round(err; sigdigits = 3)))"
            catch e
                msg = first(split(sprint(showerror, e), '\n'))
                "error: $(first(msg, 100)) [$(where_failed(catch_backtrace()))]"
            end
            push!(rows, (name, bname, result))
            println(rpad(name, 40), rpad(bname, 24), result)
            flush(stdout)
        end
    end
    return rows
end

rows = run_all()
println("\n| Case | Backend | Result |\n|:--|:--|:--|")
foreach(r -> println("| ", join(r, " | "), " |"), rows)
