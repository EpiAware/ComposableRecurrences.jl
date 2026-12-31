# Mooncake differentiates a call with ReverseDiff loaded. The call holds a
# route that records on a ReverseDiff tape, and a build with code coverage
# does not fold it away, so its type reaches Mooncake's `tangent_type`, which
# does not end on a `TapeNode`. The extension gives a tape node no tangent.
@testitem "Mooncake: a tape node has no tangent, and a call with ReverseDiff loaded differentiates" tags = [:ad, :mooncake, :mooncake_reverse, :reversediff] begin
    using ComposableRecurrences
    using ComposableRecurrences: ComposableRecurrences as CR
    using ADTypes: AutoMooncake, AutoForwardDiff
    using DifferentiationInterface: gradient
    import Mooncake, ReverseDiff, ForwardDiff

    @test Mooncake.tangent_type(ReverseDiff.TapeNode) === Mooncake.NoTangent

    g, R, h = [0.5, 0.3, 0.2], fill(1.1, 2, 6), ones(2, 3)
    span(θ, n) = range(θ[1], θ[2]; length = n)
    loss(θ) = sum(
        abs2,
        Recurrence(
            g; modifiers = (CR.Depletion(PerStratum(span(80 .* θ, 2))),)
        )(R; history = h)
    )
    θ = [0.4, 0.7]
    @test gradient(loss, AutoMooncake(; config = nothing), θ) ≈
        gradient(loss, AutoForwardDiff(), θ)
end
