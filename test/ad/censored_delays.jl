# Delays from CensoredDistributions, differentiated by each backend. The
# delay masses come through the CensoredDistributions extension, so the
# gradient reaches the distribution's parameters through its CDF: a regular
# `IntervalCensored` delay, and a continuous one the extension double interval
# censors.
@testsnippet CensoredDelayAD begin
    using ComposableRecurrences, Distributions, CensoredDistributions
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
        k = ComposableRecurrences.delay_kernel(
            LogNormal(θ[1], exp(θ[2])); cutoff = 0.2
        )
        return sum(W .* Convolution(k)(X))
    end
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
        for f in (interval, double, counted)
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
