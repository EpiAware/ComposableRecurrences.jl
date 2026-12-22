# Enzyme in its default mode, with static activity: constant and active
# arguments mixed, for a convolution, a recurrence and each rule.

@testitem "Enzyme reverse with a constant input and an active kernel" tags = [:ad, :enzyme, :enzyme_reverse] begin
    using ComposableRecurrences
    using Enzyme: Enzyme, Const
    using ForwardDiff: ForwardDiff
    import ComposableRecurrences as CR

    # Locals, so each closure captures concrete types.
    cases = let s = collect(range(1.0, 3.0; length = 12)),
            S = collect(reshape(range(0.5, 2.0; length = 24), 2, 12)),
            h = [0.5, 1.5], L = 3, N = [60.0], S0 = PerStratum([50.0]),
            ι = fill(0.1, 8),
            P = collect(reshape(range(0.1, 0.5; length = L * 12), L, 12))
        [
            ("fixed", θ -> sum(Convolution(θ)(s)), [0.2, 0.5, 0.3]),
            (
                "fixed, history", θ -> sum(Convolution(θ)(s; history = h)),
                [0.2, 0.5, 0.3],
            ),
            (
                "fixed, strata", θ -> sum(Convolution(θ)(S; history = [h h]')),
                [0.2, 0.5, 0.3],
            ),
            (
                "Secondary",
                θ -> sum(Convolution(TimeVarying(reshape(θ, L, 12)))(s)),
                vec(P),
            ),
            (
                "Primary",
                θ -> sum(
                    Convolution(TimeVarying(reshape(θ, L, 12), CR.Primary()))(s)
                ),
                vec(P),
            ),
            (
                "Recurrence, constant history",
                θ -> sum(Recurrence(θ)(fill(1.1, 8); history = [1.0, 2.0])),
                [0.3, 0.4],
            ),
            (
                "Depletion, constant population",
                θ -> sum(
                    Recurrence(
                        θ; modifiers = (
                            CR.Depletion(PerStratum(N); pools = (S = S0,)),
                            CR.Transform(+, TimeVarying(ι)),
                        )
                    )(fill(1.1, 1, 8); history = [1.0 2.0])
                ),
                [0.3, 0.4],
            ),
            (
                "Recurrence, strata",
                θ -> sum(
                    Recurrence(θ)(fill(1.1, 2, 8); history = [1.0 2.0; 0.5 1.0])
                ),
                [0.3, 0.4],
            ),
        ]
    end
    @testset "$name" for (name, f, θ) in cases
        g = only(Enzyme.gradient(Enzyme.Reverse, Const(f), θ))
        @test g ≈ ForwardDiff.gradient(f, θ)
    end
end

@testitem "Enzyme reverse in its default mode takes each rule" tags = [:ad, :enzyme, :enzyme_reverse] begin
    using ComposableRecurrences
    using Enzyme: Enzyme, Const
    using ForwardDiff: ForwardDiff
    import ComposableRecurrences as CR

    struct Scale{A}
        a::A
    end
    CR.isstateless(::Scale) = true
    CR.step(::Scale, θ, v, s) = (θ.a * v, nothing)

    # The loss holds its constant arrays as captured locals, as a model
    # holds its data: an operator built from them inside the loss, with a
    # constant or an active coupling, population or parameter.
    cases = let S = 3, T = 12, g = [0.2, 0.3, 0.5],
            K = [0.8 0.1 0.1; 0.2 0.7 0.1; 0.1 0.2 0.7],
            R = [1.0 + 0.1 * sin(i + t) for i in 1:S, t in 1:T],
            h = [1.0 + 0.1 * i + 0.05 * l for i in 1:S, l in 1:3],
            N = fill(1000.0, S)
        gain(θ) = reshape(θ, S, T)
        pool(N) = (CR.Depletion(PerStratum(N)),)
        [
            (
                "constant coupling",
                θ -> sum(Recurrence(g; coupling = K)(gain(θ); history = h)),
                vec(R),
            ),
            (
                "active coupling",
                θ -> sum(
                    Recurrence(g; coupling = reshape(θ, S, S))(R; history = h)
                ),
                vec(K),
            ),
            (
                "constant population",
                θ -> sum(
                    Recurrence(g; modifiers = pool(N))(gain(θ); history = h)
                ),
                vec(R),
            ),
            (
                "active population",
                θ -> sum(Recurrence(g; modifiers = pool(θ))(R; history = h)),
                N,
            ),
            (
                "a pure step's parameter",
                θ -> sum(
                    Recurrence(g; modifiers = (Scale(θ[1]),))(R; history = h)
                ),
                [0.9],
            ),
            (
                "a constant pure step",
                θ -> sum(
                    Recurrence(g; modifiers = (Scale(0.9),))(
                        gain(θ); history = h
                    )
                ),
                vec(R),
            ),
        ]
    end
    @testset "$name" for (name, f, θ) in cases
        g = only(Enzyme.gradient(Enzyme.Reverse, Const(f), copy(θ)))
        @test g ≈ ForwardDiff.gradient(f, θ)
    end
end

@testitem "Enzyme reverse in its default mode takes constant pools" tags = [:ad, :enzyme, :enzyme_reverse] begin
    using ComposableRecurrences
    using Enzyme: Enzyme, Const
    using ForwardDiff: ForwardDiff
    import ComposableRecurrences as CR

    # Data in constant globals and pools built from it inside the loss, as a
    # script holds them.
    const w = collect(1.0:14.0) .^ 2 .* exp.(-(1.0:14.0))
    const g = w ./ sum(w)
    const seed = fill(50.0, 1, 14)
    const population = [6.0e7]
    const daily = fill(6.0e7, 1, 120)
    const R = fill(1.1, 1, 120)

    function loss(R, N)
        S0 = population .- vec(sum(seed; dims = 2))
        pool = CR.Depletion(
            N, CR.Hazard(false); pools = (S = PerStratum(S0),)
        )
        return sum(log.(Recurrence(g; modifiers = (pool,))(R; history = seed)))
    end
    @testset "$name" for (name, f) in (
            ("a population per stratum", R -> loss(R, PerStratum(population))),
            (
                "a population over time",
                R -> loss(R, TimeVarying(PerStratum(daily))),
            ),
            (
                "a population from change points",
                R -> loss(R, TimeVarying([1 => 6.0e7, 60 => 5.0e7])),
            ),
        )
        G = only(Enzyme.gradient(Enzyme.Reverse, Const(f), R))
        @test G ≈ ForwardDiff.gradient(f, R)
    end
end

@testitem "Enzyme mirror modes" tags = [:ad, :enzyme, :enzyme_reverse] begin
    using ComposableRecurrences, Enzyme
    ext = Base.get_extension(
        ComposableRecurrences, :ComposableRecurrencesEnzymeExt
    )
    x = rand(3)
    dx = zero(x)
    # Under runtime activity a shadow that is its primal gets no mirror;
    # without it, such a shadow is refused.
    @test ext._unshared(x, x, ext._Shared()) === nothing
    @test ext._unshared(x, dx, ext._Shared()) === dx
    @test ext._unshared(x, dx, ext._Distinct()) === dx
    @test_throws ArgumentError ext._unshared(x, x, ext._Distinct())
    @test_throws ArgumentError ext._unshared(x, dx, x, ext._Distinct())
end
