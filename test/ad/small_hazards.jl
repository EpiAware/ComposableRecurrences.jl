# The masses of a delay from its hazard, differentiated by each backend where
# the hazard is far below the precision of a float near one, and where the last
# hazard is one.
@testsnippet SmallHazards begin
    using ComposableRecurrences
    using ComposableRecurrences: Increments, Normalised, Primary, Survival
    using ADTypes
    using DifferentiationInterface: DifferentiationInterface as DI
    using ForwardDiff

    const LAGS = 5
    const X = [1.0, 3.0, 2.0, 5.0, 4.0, 1.0]
    const W = [0.3, -0.2, 0.5, 0.1, -0.4, 0.2]
    delayed(k) = Convolution(TimeVarying(k, Primary()))(X)
    # Reports in logs, as a likelihood of an expected count reads them.
    masses(θ) = sum(
        W .* log.(delayed(Increments(1 - Survival(exp.(θ[1:LAGS])))))
    )
    function normalised(θ)
        k = Normalised(Increments(1 - Survival(exp.(θ[1:LAGS]))))
        return sum(W .* log.(delayed(k)))
    end
    # A hazard by the day a report lands, with one of one on the last lag.
    function by_day(θ)
        level = exp.(θ[1:LAGS])
        hazard = [level[1:(LAGS - 1)]; one(eltype(level))]
        return sum(W .* delayed(Increments(1 - Survival(hazard))))
    end
    const POINTS = [
        collect(log(scale) .+ 0.1 .* (1:LAGS))
            for scale in (0.1, 1.0e-8, 1.0e-17)
    ]
    function check(backend)
        for f in (masses, normalised, by_day)
            # Prepared at one point and run at each, so a compiled tape replays.
            prep = DI.prepare_gradient(f, backend, first(POINTS))
            for θ in POINTS
                @test DI.gradient(f, prep, backend, θ) ≈
                    ForwardDiff.gradient(f, θ)
            end
            # A hazard above one is no survival, on a replayed tape too.
            θ = [first(POINTS)[1:2]; 0.2; first(POINTS)[4:end]]
            @test any(isnan, DI.gradient(f, prep, backend, θ))
        end
        return nothing
    end
end

@testitem "Small hazards, ForwardDiff: the gradient against the closed form" tags = [:ad, :forwarddiff] setup = [SmallHazards] begin
    # The mass at lag `l` is `h_l Π_{j < l} (1 - h_j)`.
    function closed(θ)
        h = exp.(θ)
        w = [h[l] * prod(1 .- h[1:(l - 1)]) for l in 1:LAGS]
        dw = [
            l == j ? w[l] : (l > j ? -w[l] * h[j] / (1 - h[j]) : 0.0)
                for l in 1:LAGS, j in 1:LAGS
        ]
        y = [sum(w[l] * X[t - l + 1] for l in 1:min(t, LAGS)) for t in 1:6]
        return [
            sum(
                W[t] / y[t] * sum(
                    dw[l, j] * X[t - l + 1] for l in 1:min(t, LAGS)
                ) for t in 1:6
            ) for j in 1:LAGS
        ]
    end
    for θ in POINTS
        @test ForwardDiff.gradient(masses, θ) ≈ closed(θ)
    end
end

@testitem "Small hazards, ReverseDiff: gradients of the masses" tags = [:ad, :reversediff] setup = [SmallHazards] begin
    using ReverseDiff
    check(AutoReverseDiff())
end

@testitem "Small hazards, ReverseDiff compiled: gradients of the masses" tags = [:ad, :reversediff_compiled] setup = [SmallHazards] begin
    using ReverseDiff
    check(AutoReverseDiff(; compile = true))
end

@testitem "Small hazards, Mooncake reverse: gradients of the masses" tags = [:ad, :mooncake, :mooncake_reverse] setup = [SmallHazards] begin
    using Mooncake
    check(AutoMooncake())
end

@testitem "Small hazards, Mooncake forward: gradients of the masses" tags = [:ad, :mooncake, :mooncake_forward] setup = [SmallHazards] begin
    using Mooncake
    check(AutoMooncakeForward())
end

@testitem "Small hazards, Enzyme reverse: gradients of the masses" tags = [:ad, :enzyme, :enzyme_reverse] setup = [SmallHazards] begin
    using Enzyme
    check(AutoEnzyme(; mode = Enzyme.Reverse))
end

@testitem "Small hazards, Enzyme forward: gradients of the masses" tags = [:ad, :enzyme, :enzyme_forward] setup = [SmallHazards] begin
    using Enzyme
    check(AutoEnzyme(; mode = Enzyme.Forward))
end
