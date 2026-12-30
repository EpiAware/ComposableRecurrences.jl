# Delays from CensoredDistributions, differentiated by each backend. The
# delay masses come through the CensoredDistributions extension, so the
# gradient reaches the distribution's parameters through its CDF: a regular
# `IntervalCensored` delay, and a continuous one the extension double interval
# censors.
@testsnippet CensoredDelayAD begin
    using ComposableRecurrences, Distributions, CensoredDistributions
    using EpiAwareADTools: EpiAwareADTools, truncated_ad_safe
    using ADTypes
    using DifferentiationInterface: gradient

    const X = [1.0, 3.0, 2.0, 5.0, 4.0, 1.0, 2.0, 3.0]
    const W = [0.3, -0.2, 0.5, 0.1, -0.4, 0.2, 0.6, -0.1]
    interval(θ) = sum(
        W .* Convolution(
            interval_censored(LogNormal(θ[1], exp(θ[2])), 1.0); lags = 8
        )(X)
    )
    double(θ) = sum(
        W .* Convolution(LogNormal(θ[1], exp(θ[2])); lags = 8)(X)
    )
    # The number of lags is read from the delay itself and is held fixed.
    function counted(θ)
        d = LogNormal(θ[1], exp(θ[2]))
        lags = ComposableRecurrences.delay_lags(d; cutoff = 0.2)
        return sum(W .* Convolution(d; lags)(X))
    end
    # The longest delay given to the operators.
    function longest(θ)
        d = LogNormal(θ[1], exp(θ[2]))
        y = Convolution(d; max_delay = 9, cutoff = 0.2)(X)
        r = Recurrence(PerStratum([d, d]); max_delay = 9, cutoff = 0.2)
        z = r(ones(2, length(W)); history = ones(2, 9))
        return sum(W .* y) + sum(z * W)
    end
    # A fitted delay cut off at a fixed time.
    function cut(θ)
        d = truncated_ad_safe(Gamma(θ[1], exp(θ[2])); upper = 6.0)
        lags = ComposableRecurrences.delay_lags(d)
        return sum(W .* Convolution(d; lags)(X))
    end
    # A delay that is not a type from Distributions.
    struct OwnDelay{D}
        d::D
    end
    Distributions.cdf(o::OwnDelay, x::Real) = cdf(o.d, x)
    Base.minimum(o::OwnDelay) = minimum(o.d)
    Base.maximum(o::OwnDelay) = maximum(o.d)
    function EpiAwareADTools.primal_distribution(o::OwnDelay)
        return OwnDelay(EpiAwareADTools.primal_distribution(o.d))
    end
    function own_type(θ)
        d = Gamma(θ[1], exp(θ[2]))
        lags = ComposableRecurrences.delay_lags(OwnDelay(d); cutoff = 0.1)
        return sum(W .* Convolution(d; lags)(X))
    end
    # Counts scored against the masses of a short delay, the last of them where
    # its CDF is one to rounding.
    function scored(θ)
        d = LogNormal(θ[1] - 1.2, 0.45 * exp(θ[2]))
        m = ComposableRecurrences.delay_masses(d, 19)
        return sum(log, m) / 100
    end
    # Scaled laws whose own bound is the scale times infinity, cut off below at
    # zero and either left open or cut off above.
    scaled(θ) = 3.0 + exp(θ[2]) * Logistic(0.0, θ[1])
    masses_of(d) = sum(W .* ComposableRecurrences.delay_masses(d, 8))
    open_ended(θ) = masses_of(truncated(scaled(θ); lower = 0.0))
    closed(θ) = masses_of(truncated(scaled(θ), 0.0, 20.0))
    intervals(θ) = masses_of(
        interval_censored(truncated(scaled(θ); lower = 0.0), 1.0)
    )
    function central(f, θ; ε = 1.0e-6)
        return map(
            i -> (
                f(θ .+ ε .* (1:length(θ) .== i)) -
                    f(θ .- ε .* (1:length(θ) .== i))
            ) / 2ε, eachindex(θ)
        )
    end
    function check(backend)
        θ = [1.2, log(0.75)]
        for f in (
                interval, double, counted, longest, cut, own_type, scored,
                open_ended, closed, intervals,
            )
            g = gradient(f, backend, θ)
            @test g ≈ central(f, θ) rtol = 1.0e-5
            @test all(!iszero, g)
        end
        return nothing
    end
end

@testitem "Censored delays, ForwardDiff: gradients reach the delay's parameters" tags = [:ad, :forwarddiff] setup = [CensoredDelayAD] begin
    using ForwardDiff
    check(AutoForwardDiff())
end

@testitem "Censored delays, ReverseDiff: gradients reach the delay's parameters" tags = [:ad, :reversediff] setup = [CensoredDelayAD] begin
    using ReverseDiff
    check(AutoReverseDiff())
end

@testitem "Censored delays, ReverseDiff compiled: gradients reach the delay's parameters" tags = [:ad, :reversediff_compiled] setup = [CensoredDelayAD] begin
    using ReverseDiff
    check(AutoReverseDiff(; compile = true))
end

@testitem "Censored delays, Mooncake forward: gradients reach the delay's parameters" tags = [:ad, :mooncake, :mooncake_forward] setup = [CensoredDelayAD] begin
    using Mooncake
    check(AutoMooncakeForward())
end

@testitem "Censored delays, Enzyme forward: gradients reach the delay's parameters" tags = [:ad, :enzyme, :enzyme_forward] setup = [CensoredDelayAD] begin
    using Enzyme
    # The series is constant beside the active kernel.
    check(AutoEnzyme(; mode = Enzyme.set_runtime_activity(Enzyme.Forward)))
end

@testitem "Censored delays, Mooncake reverse: gradients reach the delay's parameters" tags = [:ad, :mooncake, :mooncake_reverse] setup = [CensoredDelayAD] begin
    using Mooncake
    check(AutoMooncake())
end

@testitem "Censored delays, Enzyme reverse: gradients reach the delay's parameters" tags = [:ad, :enzyme, :enzyme_reverse] setup = [CensoredDelayAD] begin
    using Enzyme
    check(AutoEnzyme(; mode = Enzyme.Reverse))
end

@testitem "Censored delays, ReverseDiff: the check of the bound leaves no gradient" tags = [:ad, :reversediff] setup = [CensoredDelayAD] begin
    using ReverseDiff
    checked(θ) = (
        ComposableRecurrences._check_no_mass_below_zero(
            truncated(scaled(θ); lower = 0.0)
        );
        θ[1]
    )
    @test ReverseDiff.gradient(checked, [1.2, 0.2]) == [1.0, 0.0]
end

@testitem "Censored delays, ReverseDiff compiled: a replay keeps the tail" tags = [:ad, :reversediff_compiled] setup = [CensoredDelayAD] begin
    using ForwardDiff, ReverseDiff
    # Recorded where every mass is large, and where the last ones are small.
    wide, narrow = [2.5, log(2.0)], [1.2, log(0.75)]
    for (from, to) in ((wide, narrow), (narrow, wide))
        tape = ReverseDiff.compile(ReverseDiff.GradientTape(scored, from))
        @test ReverseDiff.gradient!(zeros(2), tape, to) ≈
            ForwardDiff.gradient(scored, to)
    end
end

@testitem "Censored delays, ReverseDiff compiled: a replay recounts the lags" tags = [:ad, :reversediff_compiled] setup = [CensoredDelayAD] begin
    using ComposableRecurrences, Distributions, CensoredDistributions
    using ForwardDiff, ReverseDiff
    short, long = [0.5, 0.4], [2.0, 0.5]
    function reports(θ; kwargs...)
        d = LogNormal(θ[1], θ[2])
        lags = ComposableRecurrences.delay_lags(d; cutoff = 0.05, kwargs...)
        return sum(abs2, Convolution(d; lags)(1.0:40.0))
    end
    function recorded(f)
        tape = ReverseDiff.compile(ReverseDiff.GradientTape(f, short))
        return θ -> ReverseDiff.gradient!(zeros(2), tape, θ)
    end
    # The lags of the short delay leave out most of the long one.
    own = recorded(reports)
    @test own(short) ≈ ForwardDiff.gradient(reports, short)
    @test_throws "recorded with 5 lags" own(long)
    @test own(short) ≈ ForwardDiff.gradient(reports, short)
    given(m) = θ -> reports(θ; max_delay = m)
    @test_throws "max_delay = 12 leaves out" recorded(given(12))(long)
    # With the lags fixed a replay is right for each family of delay.
    for law in (LogNormal, Gamma)
        f(θ) = sum(abs2, Convolution(law(θ[1], θ[2]); lags = 61)(1.0:40.0))
        @test recorded(f)(long) ≈ ForwardDiff.gradient(f, long)
    end
    # A mixture's parameters are followed through its components.
    mixed(θ) = MixtureModel(
        [LogNormal(θ[1], θ[2]), LogNormal(θ[1] + 0.1, 0.4)], [0.5, 0.5]
    )
    # So are those of a delay that is not a type from Distributions.
    owned(θ) = OwnDelay(LogNormal(θ[1], θ[2]))
    for law in (mixed, owned)
        tallied(θ) = θ[1] * ComposableRecurrences.delay_lags(law(θ))
        @test_throws "a gradient recorded with" recorded(tallied)(long)
    end
    # A type whose values cannot be read is an error, not a count that a replay
    # would keep.
    struct Unreadable{D}
        d::D
    end
    unread(θ) = ComposableRecurrences.delay_lags(Unreadable(Gamma(θ[1], θ[2])))
    @test_throws ArgumentError recorded(θ -> θ[1] * unread(θ))
end
