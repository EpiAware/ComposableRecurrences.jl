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

renewal(g, S) = Recurrence(g)
function depleted(g, S)
    pool = CR.Depletion(PerStratum(fill!(similar(g, S), 1.0f6)))
    return Recurrence(g; modifiers = (pool,))
end
coupled(g, S) = Recurrence(g; coupling = fill!(similar(g, S, S), 1 / S))

# The package's forward and reverse passes, as an AD backend's rule runs them,
# for the gradient in the gain `R`, or in the operator's parameters too.
function gradient!(r, R, R̄, h, fit_operator)
    args = (CR._run_args(r, R, h, nothing, nothing, 1)..., nothing)
    y, cache = CR._run_forward(r, args...)
    piece = fit_operator ? CR._zero_mirror(r) : nothing
    rest = map(_ -> nothing, Base.tail(args))
    CR._run_pullback!((; piece, y = 2 .* y, args = (R̄, rest...)), r, cache)
    return piece
end

function main()
    println(CUDA.name(CUDA.device()), ", Julia ", VERSION)
    println(
        "| Problem | Strata | Type | Forward, ms | Gradient in the gain, ms | ",
        "And in the operator, ms | Ratios to forward |"
    )
    println("|:--|--:|:--|--:|--:|--:|:--|")
    sizes = (
        (renewal, (256, 1_000, 10_000, 100_000)),
        (depleted, (1_000, 100_000)), (coupled, (1_000,)),
    )
    for F in (Float64, Float32), (build, strata) in sizes, S in strata
        g = CuArray(F.(range(1, 2; length = L) ./ 1.5L))
        R = CuArray(F.(1 .+ 0.1 .* sin.((1:S) .+ (1:T)')))
        h, R̄, r = CUDA.ones(F, S, L), zero(R), build(g, S)
        forward = best_ms(() -> r(R; history = h))
        reverse = best_ms(() -> gradient!(r, R, R̄, h, false))
        both = best_ms(() -> gradient!(r, R, R̄, h, true))
        fmt(x) = round(x; sigdigits = 3)
        println(
            "| $build | $S | $F | $(fmt(forward)) | $(fmt(reverse)) | ",
            "$(fmt(both)) | $(fmt(reverse / forward)), ",
            "$(fmt(both / forward)) |"
        )
        flush(stdout)
        S == 100_000 && F == Float32 && build === renewal || continue
        # Every kernel launch, in order, with its threads and its time.
        println("\nThe launches of the renewal's gradient in its gain:")
        profile = CUDA.@profile trace = true gradient!(r, R, R̄, h, false)
        wide = IOContext(stdout, :limit => false, :displaysize => (500, 400))
        show(wide, profile)
        println()
    end
    return nothing
end

main()
