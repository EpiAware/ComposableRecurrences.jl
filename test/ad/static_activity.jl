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
        # Inlined, as Enzyme refuses a constant array in a struct that a
        # function returns unless the function is inlined, which code
        # coverage can stop.
        @inline pool(N) = (CR.Depletion(PerStratum(N)),)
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

@testsnippet ConstantGlobals begin
    using ComposableRecurrences
    using Enzyme: Enzyme, Const
    using ForwardDiff: ForwardDiff
    using LinearAlgebra: Diagonal
    import ComposableRecurrences as CR

    # Data in constant globals, as a script or a model holds it, whose arrays
    # the compiler knows as constants where the loss passes them on.
    const S, T = 3, 12
    const g = [0.2, 0.3, 0.5]
    const K = [0.8 0.1 0.1; 0.2 0.7 0.1; 0.1 0.2 0.7]
    const Kt = [K[i, j] * (1 + 0.01t) for i in 1:S, j in 1:S, t in 1:T]
    const h = [1.0 + 0.1i + 0.05l for i in 1:S, l in 1:3]
    const N = fill(1000.0, S)
    const Nt = fill(1000.0, S, T)
    const A = fill(0.1, S, T)
    const R = [1.0 + 0.1sin(i + t) for i in 1:S, t in 1:T]
    const x1, h1 = R[1, :], h[1, :]
    const D, W0 = Diagonal([0.9, 1.0, 1.1]), [0.1, 0.2, 0.05]

    # The operators are built in the loss, or in a function inlined into it:
    # a call that returns one built from constants needs runtime activity.
    @inline function renewal(θ; kwargs...)
        r = Recurrence(g; kwargs...)
        return sum(abs2, r(reshape(θ, S, T); history = h))
    end
    @inline function pressure(θ; kwargs...)
        r = Recurrence(g; kwargs...)
        return sum(abs2, CR.pressure(r, reshape(θ, S, T); history = h))
    end
    @inline pool(N; kwargs...) = (CR.Depletion(N, CR.Hazard(false); kwargs...),)
    @inline function convolved(x, gain, add, history)
        return sum(abs2, Convolution(g)(x; gain, add, history))
    end
    constant_cases = [
        ("a coupling", θ -> renewal(θ; coupling = K), vec(R)),
        ("a coupling over time", θ -> renewal(θ; coupling = Kt), vec(R)),
        (
            "a population",
            θ -> renewal(θ; modifiers = pool(PerStratum(N))), vec(R),
        ),
        (
            "a population over time",
            θ -> renewal(θ; modifiers = pool(TimeVarying(PerStratum(Nt)))),
            vec(R),
        ),
        (
            "a modifier's matrix",
            θ -> renewal(θ; modifiers = (CR.Transform(+, A),)), vec(R),
        ),
        ("the coupling of a pressure", θ -> pressure(θ; coupling = K), vec(R)),
        (
            "the outputs and history of a pressure",
            θ -> sum(abs2, CR.pressure(Recurrence(θ), x1; history = h1)), g,
        ),
        (
            "a convolution's kernel, gain, imports and history",
            θ -> convolved(reshape(θ, S, T), R, A, h), vec(R),
        ),
        (
            "a convolution's kernel, inputs, imports and history",
            θ -> convolved(R, reshape(θ, S, T), A, h), vec(R),
        ),
        (
            "a convolution's kernel, inputs, gain and history",
            θ -> convolved(R, R, reshape(θ, S, T), h), vec(A),
        ),
        (
            "a convolution's kernel, inputs, gain and imports",
            θ -> convolved(R, R, A, reshape(θ, S, :)), vec(h),
        ),
        (
            "a convolution of one series",
            θ -> sum(abs2, Convolution(g)(θ; gain = x1, history = h1)), x1,
        ),
        (
            "a convolution's transpose",
            θ -> sum(abs2, Convolution(g)'(reshape(θ, S, :); tail = h)), vec(R),
        ),
        (
            "a weight on lag 0, a Diagonal coupling and imports",
            θ -> sum(
                abs2, Recurrence(
                    g; same_day = PerStratum(W0), coupling = D
                )(reshape(θ, S, T); history = h, add = A)
            ), vec(R),
        ),
        (
            "the pressure of a weight on lag 0",
            θ -> pressure(θ; same_day = PerStratum(W0), coupling = D), vec(R),
        ),
    ]
    # An array made in the loss counts as differentiated, and only the reverse
    # rule takes apart an operator that holds one beside constant arrays.
    reverse_cases = [
        (
            "a population and a pool from it",
            θ -> renewal(
                θ; modifiers = pool(
                    PerStratum(N);
                    pools = (S = PerStratum(N .- vec(sum(h; dims = 2))),)
                )
            ), vec(R),
        ),
        (
            "a history of one value per stratum",
            θ -> sum(
                abs2, Recurrence([1.0]; coupling = K)(
                    reshape(θ, S, T); history = PerStratum(N)
                )
            ), vec(R),
        ),
        (
            "a flow's demand",
            θ -> renewal(
                θ; modifiers = (
                    CR.Depletion(
                        PerStratum(N), CR.Hazard(), CR.Flow(
                            0 => :S, TimeVarying(x1); form = CR.Truncate()
                        )
                    ),
                )
            ), vec(R),
        ),
    ]
    function test_constant_cases(mode, cases)
        @testset "$name" for (name, f, θ) in cases
            G = only(Enzyme.gradient(mode, Const(f), copy(θ)))
            @test collect(G) ≈ ForwardDiff.gradient(f, θ)
        end
    end
end

@testitem "Enzyme reverse in its default mode takes constant globals" tags = [:ad, :enzyme, :enzyme_reverse] setup = [ConstantGlobals] begin
    test_constant_cases(Enzyme.Reverse, [constant_cases; reverse_cases])
end

@testitem "Enzyme forward in its default mode takes constant globals" tags = [:ad, :enzyme, :enzyme_forward] setup = [ConstantGlobals] begin
    test_constant_cases(Enzyme.Forward, constant_cases)
end

@testsnippet UntypedGlobals begin
    using CensoredDistributions, ComposableRecurrences
    using Distributions: Gamma
    using Enzyme: Enzyme, Const
    using ForwardDiff: ForwardDiff
    import ComposableRecurrences as CR

    # Data in globals that are not constant, as at the REPL. The types of the
    # arguments are found as the loss runs, and a call that packs its
    # keywords there gets each as its own tangent, a wrong gradient.
    module Data
    x, h, tail = fill(1.1, 8), [2.0, 3.0], [0.4, 0.2]
    a, w, width = 0.3, 0.1, 1.0
    end
    x() = fill(1.1, 8)
    h() = [2.0, 3.0]
    kernel(θ) = [exp(θ[1]), exp(θ[2])]
    untyped_cases = [
        (
            "a history",
            θ -> Recurrence(kernel(θ))(Data.x; history = Data.h),
        ),
        (
            "a history of one number",
            θ -> Recurrence(kernel(θ))(x(); history = Data.a),
        ),
        (
            "imports",
            θ -> Recurrence(kernel(θ))(x(); history = h(), add = Data.a),
        ),
        (
            "chosen times",
            θ -> Recurrence(kernel(θ))(x(); history = Data.h, at = [2, 7]),
        ),
        (
            "a weight on lag 0",
            θ -> Recurrence(kernel(θ); same_day = Data.w)(
                x(); history = h()
            ),
        ),
        (
            "plain AD",
            θ -> CR.NoAdjoint(Recurrence(kernel(θ)))(x(); history = Data.h),
        ),
        (
            "a reversed recurrence",
            θ -> reverse(Recurrence(kernel(θ)))(x(); tail = Data.h),
        ),
        (
            "a resumed recurrence",
            function (θ)
                r = Recurrence(kernel(θ))
                _, state = r(x(); history = h(), record = CR.Resume())
                return first(CR.advance!(r, state, 1.1; add = Data.a))
            end,
        ),
        (
            "a pressure",
            θ -> CR.pressure(Recurrence(kernel(θ)), x(); history = Data.h),
        ),
        ("a growth rate", θ -> CR.growth(Recurrence(kernel(θ)), Data.a).rate),
        (
            "a convolution's arrays",
            θ -> Convolution(kernel(θ))(
                Data.x; gain = Data.x, add = Data.x, history = Data.h
            ),
        ),
        (
            "a convolution's numbers",
            θ -> Convolution(kernel(θ))(x(); gain = Data.a, add = Data.a),
        ),
        (
            "a convolution's transpose",
            θ -> Convolution(kernel(θ))'(Data.x; tail = Data.tail),
        ),
        (
            "contributions",
            θ -> CR.contributions(
                Convolution(kernel(θ)), Data.x; gain = Data.a
            ),
        ),
        (
            "the width of a delay's lags",
            θ -> CR.delay_masses(
                Gamma(exp(θ[1]), exp(θ[2])), 6; width = Data.width
            ),
        ),
    ]
    function test_untyped_cases(mode)
        θ = log.([0.5, 0.3])
        @testset "$name, $m" for (name, f) in untyped_cases,
                m in (mode, Enzyme.set_runtime_activity(mode))

            loss = θ -> sum(abs2, f(θ))
            G = only(Enzyme.gradient(m, Const(loss), θ))
            @test collect(G) ≈ ForwardDiff.gradient(loss, θ)
        end
    end
end

@testitem "Enzyme reverse takes untyped globals" tags = [:ad, :enzyme, :enzyme_reverse] setup = [UntypedGlobals] begin
    test_untyped_cases(Enzyme.Reverse)
end

@testitem "Enzyme forward takes untyped globals" tags = [:ad, :enzyme, :enzyme_forward] setup = [UntypedGlobals] begin
    test_untyped_cases(Enzyme.Forward)
end

@testitem "Enzyme forward refuses an array that is its own tangent" tags = [:ad, :enzyme, :enzyme_forward] setup = [UntypedGlobals] begin
    # The type of an operator in such a global is found as the loss runs too,
    # so its call packs its keywords.
    module Operators
    using ComposableRecurrences
    r = Recurrence([0.5, 0.3])
    strata = Recurrence([0.5]; coupling = [0.8 0.2; 0.3 0.7])
    c = Convolution([0.5, 0.3])
    n = ComposableRecurrences.NoAdjoint(r)
    seed, batches = PerStratum([2.0, 3.0]), ones(2, 2, 2)
    end
    θ = fill(1.1, 8)
    cases = [
        ("a recurrence", θ -> Operators.r(θ; history = Data.h)),
        ("imports", θ -> Operators.r(θ; history = h(), add = Data.x)),
        ("plain AD", θ -> Operators.n(θ; history = Data.h)),
        ("a convolution", θ -> Operators.c(θ; history = Data.h)),
        (
            "a history of one value per stratum",
            θ -> Operators.strata([θ θ]'; history = Operators.seed),
        ),
        (
            "a batch axis",
            θ -> Operators.r(
                reshape(θ, 2, 2, 2); history = Operators.batches
            ),
        ),
    ]
    # Enzyme can refuse the call itself, before the rule does.
    refused(msg) = occursin("is its own tangent", msg) ||
        occursin("EnzymeRuntimeActivityError", msg)
    @testset "$name" for (name, f) in cases
        loss = θ -> sum(abs2, f(θ))
        @test_throws refused Enzyme.gradient(
            Enzyme.Forward, Const(loss), θ
        )
        mode = Enzyme.set_runtime_activity(Enzyme.Forward)
        G = only(Enzyme.gradient(mode, Const(loss), θ))
        @test collect(G) ≈ ForwardDiff.gradient(loss, θ)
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

# A weight on lag 0 changes the gain and the add, so each of them, the weight
# and the kernel is a constant beside the others in turn.
@testsnippet SameDayConstants begin
    using ComposableRecurrences
    using Enzyme: Enzyme, Const
    using ForwardDiff: ForwardDiff

    function check_same_day(mode)
        g, G, R, h = [0.4, 0.3], [0.4 0.3; 0.3 0.3], fill(1.2, 6), [2.0, 3.0]
        a = collect(range(0.0, 1.0; length = 6))
        A, H, W = [a'; 2a'], [h'; h'], fill(0.2, 6)
        kernel(θ) = θ[1:2]
        gain(θ) = θ[3:8]
        gains(θ) = reshape(θ[3:14], 2, 6)
        weight(θ) = θ[15]
        weights(θ) = PerStratum(θ[15:16])
        # Each call is written out, as an operator holding constants beside
        # parameters is only given to one that is inlined.
        cases = [
            "add" => θ -> sum(
                sin, Recurrence(kernel(θ); same_day = weight(θ))(
                    gain(θ); history = h, add = a
                )
            ),
            "add and weight" => θ -> sum(
                sin, Recurrence(kernel(θ); same_day = 0.2)(
                    gain(θ); history = h, add = a
                )
            ),
            "add and weight over time" => θ -> sum(
                sin, Recurrence(kernel(θ); same_day = TimeVarying(W))(
                    gain(θ); history = h, add = a
                )
            ),
            "add and gain" => θ -> sum(
                sin, Recurrence(kernel(θ); same_day = weight(θ))(
                    R; history = h, add = a
                )
            ),
            "gain" => θ -> sum(
                sin, Recurrence(kernel(θ); same_day = weight(θ))(
                    R; history = h
                )
            ),
            "add and kernel" => θ -> sum(
                sin, Recurrence(g; same_day = weight(θ))(
                    gain(θ); history = h, add = a
                )
            ),
            "add and kernel of each stratum" => θ -> sum(
                sin, Recurrence(PerStratum(G); same_day = weights(θ))(
                    PerStratum(θ[3:4]); history = H, add = A
                )
            ),
            "add over strata" => θ -> sum(
                sin, Recurrence(kernel(θ); same_day = weights(θ))(
                    gains(θ); history = H, add = A
                )
            ),
        ]
        θ = [0.4, 0.3, fill(1.1, 12)..., 0.2, 0.1]
        @testset "$name" for (name, f) in cases
            ∇ = only(Enzyme.gradient(mode, Const(f), θ))
            @test collect(∇) ≈ ForwardDiff.gradient(f, θ)
        end
        return nothing
    end
end

@testitem "Enzyme reverse in its default mode: a weight on lag 0 beside constants" tags = [:ad, :enzyme, :enzyme_reverse] setup = [SameDayConstants] begin
    check_same_day(Enzyme.Reverse)
end

@testitem "Enzyme forward in its default mode: a weight on lag 0 beside constants" tags = [:ad, :enzyme, :enzyme_forward] setup = [SameDayConstants] begin
    check_same_day(Enzyme.Forward)
end

@testsnippet GrowthConstants begin
    using ComposableRecurrences
    # Its hooks must not reach a gradient that another backend takes.
    using ReverseDiff: ReverseDiff
    using Enzyme: Enzyme, Const
    using ForwardDiff: ForwardDiff
    using LinearAlgebra: Diagonal
    import ComposableRecurrences as CR

    const w = [0.6, 0.4]
    const W = PerStratum([0.6 0.4; 0.3 0.7])
    const K = [0.9 0.1; 0.5 0.5]
    const R = PerStratum([1.2, 0.8])
    const P = CR.Pairwise(cat(K, 0.5 .* K; dims = 3))
    const Wt = TimeVarying(PerStratum(cat(W.x, W.x; dims = 3)))
    const D = Diagonal([0.9, 0.8])
    coupling(θ) = [θ[1] θ[2]; θ[3] θ[4]]
    # Inlined, as a call that is passed the recurrence needs runtime activity.
    @inline rate(r, gain) = sum(CR.growth(r, gain).rate)
    constant_growth = [
        ("weights", θ -> rate(Recurrence(w; coupling = coupling(θ)), 1.2)),
        ("coupling", θ -> rate(Recurrence(θ[1:2]; coupling = K), 1.2)),
        (
            "weights and gain",
            θ -> rate(Recurrence(w; coupling = coupling(θ)), R),
        ),
        (
            "weights and coupling",
            θ -> rate(Recurrence(w; coupling = K), PerStratum(θ[1:2])),
        ),
        (
            "weights per stratum",
            θ -> rate(Recurrence(W; coupling = coupling(θ)), 1.2),
        ),
        ("strata alone", θ -> rate(Recurrence(W), PerStratum(θ[1:2]))),
        ("one series", θ -> rate(Recurrence(w), θ[1])),
        ("shared weights", θ -> rate(Recurrence(w), PerStratum(θ[1:2]))),
        ("a gain", θ -> rate(Recurrence(θ[1:2]), R)),
        (
            "weights over time",
            θ -> rate(Recurrence(Wt; coupling = coupling(θ)), 1.2),
        ),
        ("weights that mix", θ -> rate(Recurrence(P), PerStratum(θ[1:2]))),
        (
            "weights on a few lags",
            θ -> rate(
                Recurrence(CR.Lags([1, 3], w); coupling = coupling(θ)), 1.2
            ),
        ),
        (
            "Diagonal coupling",
            θ -> rate(Recurrence(θ[1:2]; coupling = D), 1.2),
        ),
        (
            "weights, for the gain",
            θ -> CR.growth_gain(Recurrence(w; coupling = coupling(θ)), 0.1),
        ),
        (
            "weights beside a weight on lag 0",
            θ -> rate(
                Recurrence(w; same_day = θ[4] / 5, coupling = coupling(θ)), 1.2
            ),
        ),
        (
            "weights beside a weight on lag 0, for the gain",
            θ -> CR.growth_gain(
                Recurrence(w; same_day = θ[4] / 5, coupling = coupling(θ)), 0.1
            ),
        ),
        (
            "coupling, for the gain",
            θ -> CR.growth_gain(Recurrence(θ[1:2]; coupling = K), 0.1),
        ),
    ]
    function test_constant_growth(mode)
        θ = [0.9, 0.1, 0.5, 0.5]
        @testset "constant $name" for (name, f) in constant_growth
            G = only(Enzyme.gradient(mode, Const(f), copy(θ)))
            @test collect(G) ≈ ForwardDiff.gradient(f, θ)
        end
    end
end

@testitem "Growth beside constant globals, Enzyme reverse in its default mode" tags = [:ad, :enzyme, :enzyme_reverse] setup = [GrowthConstants] begin
    test_constant_growth(Enzyme.Reverse)
end

@testitem "Growth beside constant globals, Enzyme forward in its default mode" tags = [:ad, :enzyme, :enzyme_forward] setup = [GrowthConstants] begin
    test_constant_growth(Enzyme.Forward)
end

# An operator of constant and differentiated arguments, each given to Enzyme as
# an argument. A convolution reads the input itself or a copy of it, by the
# history and the times asked for.
@testmodule MixedArguments begin
    using ComposableRecurrences
    using Enzyme: Enzyme, Active, Const, Duplicated
    using ForwardDiff: ForwardDiff
    using Test

    convolve(kernel, x, ::Nothing; kw...) =
        sum(abs2, Convolution(kernel)(x; kw...))
    convolve(kernel, x, h; kw...) =
        sum(abs2, Convolution(kernel)(x; history = h, kw...))
    on_series(k, x, h) = convolve(k, x, h)
    on_strata(K, X, H) = convolve(PerStratum(K), X, H)
    late(k, x, h) = convolve(k, x, h; start = 3, stop = 5)
    at_times(k, x, h) = convolve(k, x, h; at = [4, 2])
    sparse_times(k, x, h) = convolve(k, x, h; at = [70, 130])
    # Inlined, as Enzyme's default mode refuses a call that takes an operator
    # with constant arrays beside fitted ones.
    @inline recur(r, h) = sum(abs2, r(fill(1.1, 2, 6); history = h))
    coupled(k, C, h) = recur(Recurrence(k; coupling = C), h)
    function pooled(k, N, h)
        pool = ComposableRecurrences.Depletion(PerStratum(N))
        return recur(Recurrence(k; modifiers = (pool,)), h)
    end
    # Two routes, one with a constant coupling, and a recurrence that takes
    # plain AD.
    function routed(k, C, h)
        r = Recurrence(Pairwise([0.5 0.1; 0.2 0.4] => k, C => [0.2, 0.1]))
        return recur(r, h) +
            recur(ComposableRecurrences.NoAdjoint(r), h)
    end

    # A state stepped in place, one time at a time.
    function advanced(k, N, h)
        CR = ComposableRecurrences
        R = fill(1.1, 2, 6)
        r = Recurrence(
            k; coupling = [0.8 0.2; 0.3 0.7],
            modifiers = (CR.Depletion(PerStratum(N)),)
        )
        (; y, state) = r(R; history = h, stop = 1, record = CR.Resume())
        total = sum(abs2, y)
        for t in 2:6
            (; y, state) = CR.advance!(r, state, R; stop = t)
            total += sum(abs2, y)
        end
        return total
    end

    function derivative(::Enzyme.ReverseMode, f, x, annotated)
        dx = zero(x)
        Enzyme.autodiff(
            Enzyme.Reverse, Const(f), Active, annotated(Duplicated(x, dx))...
        )
        return dx
    end
    function derivative(::Enzyme.ForwardMode, f, x, annotated)
        return map(eachindex(x)) do i
            dx = zero(x)
            dx[i] = 1
            only(
                Enzyme.autodiff(
                    Enzyme.Forward, Const(f), annotated(Duplicated(x, dx))...
                )
            )
        end
    end
    function check(mode, f, args, ::Val{i}) where {i}
        put(z, wrap) = ntuple(j -> j == i ? z : wrap(args[j]), Val(3))
        g = derivative(mode, f, copy(args[i]), z -> put(z, Const))
        ref = ForwardDiff.gradient(z -> f(put(z, identity)...), args[i])
        return @test vec(g) ≈ vec(ref)
    end
    function check(mode)
        x, X = [1.0, 2.0, 3.0, 4.0], [1.0 2.0 3.0 4.0; 2.0 1.0 0.5 1.0]
        k, K = [0.5, 0.3], [0.3 0.1; -0.2 0.4]
        recurrences = (coupled, pooled, routed, advanced)
        cases = (
            ("series", on_series, k, x, (zeros(0), [1.0], [1.0, 2.0])),
            (
                "strata, shared kernel", on_series, k, X,
                (ones(2, 0), ones(2, 1)),
            ),
            ("a kernel per stratum", on_strata, K, X, (ones(2, 0), ones(2, 1))),
            ("later times", late, k, x, (zeros(0), [1.0])),
            ("at times", at_times, k, x, ([1.0],)),
            ("at a few late times", sparse_times, k, sin.(1:130), ([1.0],)),
            ("coupling", coupled, k, [0.8 0.2; 0.3 0.7], (ones(2, 2),)),
            ("population", pooled, k, [60.0, 80.0], (ones(2, 2),)),
            ("routes", routed, k, [0.8 0.2; 0.3 0.7], (ones(2, 2),)),
            ("a step at a time", advanced, k, [60.0, 80.0], (ones(2, 2),)),
        )
        return @testset "$name, history $(h === nothing ? h : size(h))" for (
                    name, f, k, x, hs,
                ) in cases, h in (f in recurrences ? hs : (nothing, hs...))

            check(mode, f, (k, x, h), Val(1))
            check(mode, f, (k, x, h), Val(2))
            h === nothing || isempty(h) || check(mode, f, (k, x, h), Val(3))
        end
    end
end

@testitem "An operator beside constant arguments, Enzyme reverse in its default mode" tags = [:ad, :enzyme, :enzyme_reverse] setup = [MixedArguments] begin
    MixedArguments.check(MixedArguments.Enzyme.Reverse)
end

@testitem "An operator beside constant arguments, Enzyme forward in its default mode" tags = [:ad, :enzyme, :enzyme_forward] setup = [MixedArguments] begin
    MixedArguments.check(MixedArguments.Enzyme.Forward)
end

# Under runtime activity an array passed with itself as its shadow is
# constant: its rule leaves it as it is and gives the other arguments their
# derivatives. Without it the array is a direction like any other, which gives
# its derivative or an error, never a derivative that leaves it out.
@testitem "Enzyme: an array that is its own shadow, in each family of rules" tags = [:ad, :enzyme, :enzyme_reverse] begin
    using ComposableRecurrences, Enzyme, FFTW, ForwardDiff
    using ComposableRecurrences: ComposableRecurrences as CR
    using LinearAlgebra: dot
    total(y) = sum(abs2, y) + sum(y)
    wave(dims...) = [1 + 0.4 * sin(3i) for i in LinearIndices(dims)]
    K = [0.8 0.1 0.1; 0.2 0.7 0.1; 0.1 0.2 0.7]
    g, X, H = [0.4, 0.3, 0.2, 0.1], wave(3, 12), wave(3, 4)
    cases = (
        convolution = (
            (g, x, h, a) -> total(
                Convolution(g)(x; history = h, gain = a)
            ),
            (g, X[1, :], H[1, :], X[2, :]),
        ),
        moving = (
            (g, P, X) -> total(Convolution(CR.Moving(g, P))(X)), (g, K, X),
        ),
        recurrence = (
            (g, K, N, R, H) -> total(
                Recurrence(
                    g; coupling = K, modifiers = CR.Depletion(PerStratum(N))
                )(R; history = H)
            ),
            (g, K, [60.0, 90.0, 70.0], X, H),
        ),
        one_lag = (
            (k, a, h) -> total(Recurrence(k)(1.0; history = h, add = a)),
            ([0.6], X[1, :], [0.3]),
        ),
        pressure = (
            (g, K, X, H) -> total(
                CR.pressure(Recurrence(g; coupling = K), X; history = H)
            ),
            (g, K, X, H),
        ),
        growth = (
            (g, K, R) -> CR.growth(
                Recurrence(g; coupling = K), PerStratum(R)
            ).rate,
            (g, K, [1.4, 1.1, 0.9]),
        ),
        table = (
            (F, X) -> total(
                Convolution(
                    TimeVarying(
                        CR.Increments(TimeVarying(F, CR.Primary())),
                        CR.Primary()
                    )
                )(X)
            ),
            (cumsum(wave(4, 12); dims = 1) ./ 8, X),
        ),
    )
    # The transform's rule takes buffers, so it is called on its own; its
    # reference is the direct sum.
    function transformed(g, X)
        Y = zeros(300, 1)
        CR._fft_convolve!(Y, g, X, 0, 1)
        return total(Y)
    end
    direct(g, X) = total(Convolution(g)(vec(X)))
    rules = (;
        cases..., transform = (
            transformed, (wave(40) ./ 40, wave(300, 1)), direct,
        ),
    )
    # The derivatives with argument `j` its own shadow and `ds` the others'.
    function run(mode, f, xs, ds, j)
        args = ntuple(
            i -> Duplicated(xs[i], i == j ? xs[i] : ds[i]), length(xs)
        )
        mode isa Enzyme.ReverseMode || return Enzyme.autodiff(
            mode, Const(f), args...
        )
        return Enzyme.autodiff(mode, Const(f), Active, args...)
    end
    @testset "$name, argument $j" for (name, case) in pairs(rules),
            j in eachindex(case[2])

        f, xs = case
        plain = last(case) isa Function ? last(case) : f
        ref = map(eachindex(xs)) do i
            at(x) = plain(ntuple(n -> n == i ? x : xs[n], length(xs))...)
            ForwardDiff.gradient(at, xs[i])
        end
        others = filter(!=(j), eachindex(xs))
        ys, ds = deepcopy(xs), map(zero, xs)
        run(Enzyme.set_runtime_activity(Reverse), f, ys, ds, j)
        @test ys == xs
        @test all(i -> isapprox(ds[i], ref[i]; rtol = 1.0e-8), others)
        vs = map(x -> cos.(x), xs)
        slope = sum(i -> dot(ref[i], vs[i]), others)
        d = only(run(Enzyme.set_runtime_activity(Forward), f, ys, vs, j))
        @test ys == xs
        @test d ≈ slope
        d = try
            only(run(Forward, f, ys, vs, j))
        catch e
            e isa ArgumentError || rethrow()
            @test occursin("its own tangent", e.msg)
            nothing
        end
        @test ys == xs
        @test d === nothing || d ≈ slope + dot(ref[j], xs[j])
    end
end
