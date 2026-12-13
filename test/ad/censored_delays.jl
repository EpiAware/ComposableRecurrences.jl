# Delays from CensoredDistributions, differentiated by each backend. The
# delay masses come through the CensoredDistributions extension, so the
# gradient reaches the distribution's parameters through its CDF: a regular
# `IntervalCensored` delay, and a continuous one the extension double interval
# censors.
@testsnippet CensoredDelayAD begin
    using ComposableRecurrences, Distributions, CensoredDistributions
    using CensoredDistributions: interval_censored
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
        for f in (interval, double)
            g = gradient(f, backend, θ)
            @test g ≈ central(f, θ) rtol = 1.0e-5
            @test all(!iszero, g)
        end
        return nothing
    end
end

@testitem "Censored delays, ForwardDiff: IntervalCensored and double interval censored delays" tags = [:ad, :forwarddiff] setup = [CensoredDelayAD] begin
    using ForwardDiff
    check(AutoForwardDiff())
end

@testitem "Censored delays, ReverseDiff: IntervalCensored and double interval censored delays" tags = [:ad, :reversediff] setup = [CensoredDelayAD] begin
    using ReverseDiff
    check(AutoReverseDiff())
end

@testitem "Censored delays, Mooncake reverse: IntervalCensored and double interval censored delays" tags = [:ad, :mooncake, :mooncake_reverse] setup = [CensoredDelayAD] begin
    using Mooncake
    check(AutoMooncake())
end

@testitem "Censored delays, Enzyme reverse: IntervalCensored and double interval censored delays" tags = [:ad, :enzyme, :enzyme_reverse] setup = [CensoredDelayAD] begin
    using Enzyme
    check(AutoEnzyme(; mode = Enzyme.Reverse))
end
