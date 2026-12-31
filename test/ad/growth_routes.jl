# `growth` of strata that do not mix solves each stratum as a series of its
# own. Each backend differentiates it for every form of kernel, gain and
# coupling that takes this route, as parameters and as constants beside them.
# Strata that mix take the largest eigenvalue of a matrix, whose vectors are
# held fixed, so `growth_gain` is differentiated for couplings of each kind, as
# is `growth` of strata that mix and share one kernel.
@testsnippet GrowthRoutesAD begin
    using ComposableRecurrences, ForwardDiff
    using ComposableRecurrences: growth
    using ADTypes
    using DifferentiationInterface: gradient
    using LinearAlgebra: Diagonal, I, dot, eigen

    # The parameters: a kernel for each of two strata, a gain and a factor for
    # each. A shared kernel and a gain that is a number take the first of them.
    const θ0 = [0.3, 0.2, 0.2, 0.3, 0.1, 0.1, 0.2, 0.4, 1.4, 0.9, 1.2, 0.8]
    const FIXED = 0.9 .* θ0
    shared(θ) = θ[1:4]
    each(θ) = PerStratum(reshape(θ[1:8], 2, 4))
    one_row(θ) = PerStratum(reshape(θ[1:4], 1, 4))
    none(θ) = true
    number(θ) = θ[9]
    gains(θ) = PerStratum(θ[9:10])
    entry(θ) = θ[9:9]
    factors(θ) = Diagonal(θ[11:12])
    factor(θ) = Diagonal(θ[11:11])
    identity_(θ) = I
    # A coupling `I` with a kernel and gain that name no strata is one series.
    const FORMS = [
        (shared, none, factors), (shared, number, factors),
        (shared, gains, factors), (shared, gains, identity_),
        (each, none, factors), (each, none, identity_),
        (each, number, factors), (each, number, identity_),
        (each, gains, factors), (each, gains, identity_),
        (one_row, entry, factor), (one_row, entry, identity_),
    ]
    rate(k, γ, C) = sum(sin, growth(Recurrence(k; coupling = C), γ).rate)
    function check(backend, loss)
        g = gradient(loss, backend, θ0)
        @test collect(g) ≈ ForwardDiff.gradient(loss, θ0)
        return nothing
    end
    # Every part is a parameter.
    function check_parameters(backend)
        @testset "$k, $γ, $C" for (k, γ, C) in FORMS
            check(backend, θ -> rate(k(θ), γ(θ), C(θ)))
        end
        return nothing
    end
    # The kernel is a constant, then the gain, then the coupling.
    function check_constants(backend)
        @testset "$k, $γ, $C" for (k, γ, C) in FORMS
            γ === none && C === identity_ ||
                check(backend, θ -> rate(k(FIXED), γ(θ), C(θ)))
            γ === none || check(backend, θ -> rate(k(θ), γ(FIXED), C(θ)))
            C === identity_ || check(backend, θ -> rate(k(θ), γ(θ), C(FIXED)))
        end
        return nothing
    end
    # Rows of equal sums, columns of equal sums, neither, and blocks.
    const COUPLINGS = [
        [0.8 0.2; 0.3 0.7], [0.6 0.3 0.1; 0.2 0.5 0.3; 0.25 0.25 0.5],
        [0.8 0.3; 0.2 0.7], [0.9 0.2; 0.1 0.4],
        [0.8 0.2 0.0; 0.3 0.7 0.0; 0.0 0.0 0.5],
    ]
    # `1 / (λ(K) Σ_l g_l exp(-ρ l))`, with `u vᵀ / uᵀ v` the derivative of `λ`.
    function check_gains(backend)
        @testset "gain, coupling $K" for K in COUPLINGS
            S = size(K, 1)
            g = [0.5, 0.3, 0.2]
            gain(x) = ComposableRecurrences.growth_gain(
                Recurrence(g .* one(eltype(x)); coupling = reshape(x, S, S)),
                0.1
            )
            top(E) = real.(E.vectors[:, argmax(real.(E.values))])
            u, v = top(eigen(collect(K'))), top(eigen(K))
            λ, k = dot(u, K, v) / dot(u, v), sum(g .* exp.(-0.1 .* (1:3)))
            ∇ = -(u * v') ./ (dot(u, v) * λ^2 * k)
            @test collect(gradient(gain, backend, vec(K))) ≈ vec(∇)
        end
        return nothing
    end
    # Strata that mix and share one kernel take the rate of one series, whose
    # gain is the largest eigenvalue. The reference repeats the kernel for each
    # stratum, which takes the general solve.
    function check_mixed(backend)
        weights(k, S) = PerStratum(repeat(k', S))
        function loss(kernel, w)
            return function (k, R, K)
                S = length(R)
                r = Recurrence(kernel(k, S); coupling = K, same_day = w)
                out = growth(r, PerStratum(R))
                return sin(out.rate) + sum(cos.(1:S) .* out.profile)
            end
        end
        @testset "coupling $K, same day $w" for K in COUPLINGS, w in (0, 0.1)
            S = size(K, 1)
            k, R = [0.3, 0.2, 0.3], [1.4, 0.9, 1.1][1:S]
            parts = (k, R, vec(K))
            θ = reduce(vcat, parts)
            split(x) = (x[1:3], x[4:(3 + S)], reshape(x[(4 + S):end], S, S))
            one = loss((k, S) -> k, w)
            each = loss(weights, w)
            ∇ = ForwardDiff.gradient(x -> each(split(x)...), θ)
            @test collect(gradient(x -> one(split(x)...), backend, θ)) ≈ ∇
            # The gain alone is a parameter.
            @test collect(gradient(R -> one(k, R, K), backend, R)) ≈
                ∇[4:(3 + S)]
        end
        return nothing
    end
end

@testitem "Growth of separate strata, ForwardDiff: the forms take this route" tags = [:ad, :forwarddiff] setup = [GrowthRoutesAD] begin
    for (k, γ, C) in FORMS
        r = Recurrence(k(θ0); coupling = C(θ0))
        @test ComposableRecurrences._separate(r.kernel, r.coupling, γ(θ0))
    end
    check_parameters(AutoForwardDiff())
    check_gains(AutoForwardDiff())
    check_mixed(AutoForwardDiff())
end

@testitem "Growth of separate strata, ReverseDiff: every form" tags = [:ad, :reversediff] setup = [GrowthRoutesAD] begin
    using ReverseDiff
    check_parameters(AutoReverseDiff())
    check_constants(AutoReverseDiff())
    check_gains(AutoReverseDiff())
    check_mixed(AutoReverseDiff())
end

@testitem "Growth of separate strata, ReverseDiff compiled: every form" tags = [:ad, :reversediff_compiled] setup = [GrowthRoutesAD] begin
    using ReverseDiff
    check_parameters(AutoReverseDiff(; compile = true))
    check_constants(AutoReverseDiff(; compile = true))
    check_gains(AutoReverseDiff(; compile = true))
    check_mixed(AutoReverseDiff(; compile = true))
end

@testitem "Growth of separate strata, Mooncake reverse: every form" tags = [:ad, :mooncake, :mooncake_reverse] setup = [GrowthRoutesAD] begin
    using Mooncake
    check_parameters(AutoMooncake())
    check_constants(AutoMooncake())
    check_gains(AutoMooncake())
    check_mixed(AutoMooncake())
end

@testitem "Growth of separate strata, Mooncake forward: every form" tags = [:ad, :mooncake, :mooncake_forward] setup = [GrowthRoutesAD] begin
    using Mooncake
    check_parameters(AutoMooncakeForward())
    check_constants(AutoMooncakeForward())
    check_gains(AutoMooncakeForward())
    check_mixed(AutoMooncakeForward())
end

@testitem "Growth of separate strata, Enzyme reverse: every form" tags = [:ad, :enzyme, :enzyme_reverse] setup = [GrowthRoutesAD] begin
    using Enzyme
    check_parameters(AutoEnzyme(; mode = Enzyme.Reverse))
    check_constants(AutoEnzyme(; mode = Enzyme.Reverse))
    check_gains(AutoEnzyme(; mode = Enzyme.Reverse))
    # The loss holds data beside the parameters.
    check_mixed(
        AutoEnzyme(;
            mode = Enzyme.Reverse, function_annotation = Enzyme.Const
        )
    )
end

@testitem "Growth of separate strata, Enzyme forward: every form" tags = [:ad, :enzyme, :enzyme_forward] setup = [GrowthRoutesAD] begin
    using Enzyme
    check_parameters(AutoEnzyme(; mode = Enzyme.Forward))
    check_constants(AutoEnzyme(; mode = Enzyme.Forward))
    check_gains(AutoEnzyme(; mode = Enzyme.Forward))
    # The loss holds data beside the parameters.
    check_mixed(
        AutoEnzyme(;
            mode = Enzyme.Forward, function_annotation = Enzyme.Const
        )
    )
end

@testitem "Growth and its gain, Enzyme forward: a gradient of a gradient" tags = [:ad, :enzyme, :enzyme_forward] setup = [GrowthRoutesAD] begin
    using Enzyme
    using DifferentiationInterface: SecondOrder, hessian
    # The numbers of the inner pass do not show the outer one, so the steps
    # that carry a second derivative are taken for plain numbers too.
    kernel(x) = [0.5, 0.3, 0.2] .* x[5]
    recurrence(x) = Recurrence(kernel(x); coupling = reshape(x[1:4], 2, 2))
    gain(x) = ComposableRecurrences.growth_gain(recurrence(x), 0.1)
    mixed(x) = growth(recurrence(x), PerStratum(x[6:7])).rate
    series(x) = growth(Recurrence(kernel(x)), x[6]).rate
    # Over this many lags the sums are scaled to keep them from overflowing.
    long(x) = [kernel(x); zeros(eltype(x), 597)]
    long_series(x) = growth(Recurrence(long(x)), 4 * x[6]).rate
    long_decline(x) = growth(Recurrence(long(x)), x[6] / 7).rate
    function long_mixed(x)
        r = Recurrence(long(x); coupling = reshape(x[1:4], 2, 2))
        return growth(r, PerStratum(4 .* x[6:7])).rate
    end
    forward = AutoEnzyme(; mode = Enzyme.Forward)
    x = [vec(COUPLINGS[1]); 1.0; 1.3; 1.2]
    for f in (gain, mixed, series, long_series, long_decline, long_mixed)
        @testset "$f" begin
            @test hessian(f, SecondOrder(forward, forward), x) ≈
                ForwardDiff.hessian(f, x)
        end
    end
end
