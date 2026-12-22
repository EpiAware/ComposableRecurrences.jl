# `growth` of strata that do not mix solves each stratum as a series of its
# own. Each backend differentiates it for every form of kernel, gain and
# coupling that takes this route, as parameters and as constants beside them.
@testsnippet GrowthRoutesAD begin
    using ComposableRecurrences, ForwardDiff
    using ComposableRecurrences: growth
    using ADTypes
    using DifferentiationInterface: gradient
    using LinearAlgebra: Diagonal, I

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
end

@testitem "Growth of separate strata, ForwardDiff: the forms take this route" tags = [:ad, :forwarddiff] setup = [GrowthRoutesAD] begin
    for (k, γ, C) in FORMS
        r = Recurrence(k(θ0); coupling = C(θ0))
        @test ComposableRecurrences._separate(r.kernel, r.coupling, γ(θ0))
    end
    check_parameters(AutoForwardDiff())
end

@testitem "Growth of separate strata, ReverseDiff: every form" tags = [:ad, :reversediff] setup = [GrowthRoutesAD] begin
    using ReverseDiff
    check_parameters(AutoReverseDiff())
    check_constants(AutoReverseDiff())
end

@testitem "Growth of separate strata, ReverseDiff compiled: every form" tags = [:ad, :reversediff_compiled] setup = [GrowthRoutesAD] begin
    using ReverseDiff
    check_parameters(AutoReverseDiff(; compile = true))
    check_constants(AutoReverseDiff(; compile = true))
end

@testitem "Growth of separate strata, Mooncake reverse: every form" tags = [:ad, :mooncake, :mooncake_reverse] setup = [GrowthRoutesAD] begin
    using Mooncake
    check_parameters(AutoMooncake())
    check_constants(AutoMooncake())
end

@testitem "Growth of separate strata, Mooncake forward: every form" tags = [:ad, :mooncake, :mooncake_forward] setup = [GrowthRoutesAD] begin
    using Mooncake
    check_parameters(AutoMooncakeForward())
    check_constants(AutoMooncakeForward())
end

@testitem "Growth of separate strata, Enzyme reverse: every form" tags = [:ad, :enzyme, :enzyme_reverse] setup = [GrowthRoutesAD] begin
    using Enzyme
    check_parameters(AutoEnzyme(; mode = Enzyme.Reverse))
    check_constants(AutoEnzyme(; mode = Enzyme.Reverse))
end

@testitem "Growth of separate strata, Enzyme forward: every form" tags = [:ad, :enzyme, :enzyme_forward] setup = [GrowthRoutesAD] begin
    using Enzyme
    check_parameters(AutoEnzyme(; mode = Enzyme.Forward))
    check_constants(AutoEnzyme(; mode = Enzyme.Forward))
end
