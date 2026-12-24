# GPU times of a recurrence and of its gradient over many strata, with the
# kernels each launches, to compare the reverse pass with the forward one.
# Not part of `Pkg.test`. From the repository root:
#
#   julia --project=test/cuda --startup-file=no test/cuda/reverse.jl
#
# To time another version of the package, check out its `src` and `ext` and
# run the script again.
using CUDA, KernelAbstractions
using ComposableRecurrences
using ComposableRecurrences: ComposableRecurrences as CR
using Enzyme: Enzyme, Active, Const, Duplicated

CUDA.functional() || error("no functional CUDA GPU")
CUDA.allowscalar(false)

const L, T = 10, 100

# The minimum time of `f` in ms over ten calls, after one to compile it.
function best_ms(f)
    CUDA.@sync f()
    return minimum(1:10) do _
        1000 * CUDA.@elapsed CUDA.@sync f()
    end
end

renewal(R, g, h) = sum(abs2, Recurrence(g)(R; history = h))
function depleted(R, g, h)
    S = size(R, 1)
    pool = CR.Depletion(PerStratum(fill!(similar(R, S), 1.0f6)))
    return sum(abs2, Recurrence(g; modifiers = (pool,))(R; history = h))
end
function coupled(R, g, h)
    S = size(R, 1)
    C = fill!(similar(R, S, S), 1 / S)
    return sum(abs2, Recurrence(g; coupling = C)(R; history = h))
end

const MODE = Enzyme.set_runtime_activity(Enzyme.Reverse)
# The gradient in the gain alone, or in the kernel too.
function gradient!(loss, R, R̄, g, ḡ, h, fit_kernel)
    fill!(R̄, 0)
    fill!(ḡ, 0)
    kernel = fit_kernel ? Duplicated(g, ḡ) : Const(g)
    Enzyme.autodiff(
        MODE, Const(loss), Active, Duplicated(R, R̄), kernel, Const(h)
    )
    return R̄
end

function main()
    println(CUDA.name(CUDA.device()), ", Julia ", VERSION)
    println(
        "| Problem | Strata | Type | Forward, ms | Gradient in the gain, ms | ",
        "And in the kernel, ms | Ratios to forward |"
    )
    println("|:--|--:|:--|--:|--:|--:|:--|")
    sizes = (
        (renewal, (256, 1_000, 10_000, 100_000)),
        (depleted, (1_000, 100_000)), (coupled, (1_000,)),
    )
    for F in (Float64, Float32), (loss, strata) in sizes, S in strata
        g = CuArray(F.(range(1, 2; length = L) ./ 1.5L))
        R = CuArray(F.(1 .+ 0.1 .* sin.((1:S) .+ (1:T)')))
        h, R̄, ḡ = CUDA.ones(F, S, L), zero(R), zero(g)
        forward = best_ms(() -> loss(R, g, h))
        reverse = best_ms(() -> gradient!(loss, R, R̄, g, ḡ, h, false))
        both = best_ms(() -> gradient!(loss, R, R̄, g, ḡ, h, true))
        fmt(x) = round(x; sigdigits = 3)
        println(
            "| $loss | $S | $F | $(fmt(forward)) | $(fmt(reverse)) | ",
            "$(fmt(both)) | $(fmt(reverse / forward)), ",
            "$(fmt(both / forward)) |"
        )
        flush(stdout)
        S == 100_000 && F == Float32 && loss === renewal || continue
        # Every kernel launch, in order, with its threads and its time.
        println("\nThe launches of the renewal's gradient in its gain:")
        profile = CUDA.@profile trace = true gradient!(
            loss, R, R̄, g, ḡ, h, false
        )
        show(IOContext(stdout, :limit => false, :displaysize => (500, 400)), profile)
        println()
    end
    return nothing
end

main()
