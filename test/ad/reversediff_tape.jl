# Proof that the ReverseDiff rule fires: a `Recurrence` or `Convolution` call
# with tracked values runs the operator's `pullback!` once, and the same call
# under `NoAdjoint` runs none. The gradients of the rule are checked against
# the ForwardDiff reference by the registry's scenarios.
@testitem "ReverseDiff tape: the rule runs once per call, unless the call is NoAdjoint" tags = [:ad, :reversediff] begin
    using ComposableRecurrences
    using ComposableRecurrences: ComposableRecurrences as CR
    using ADTypes: AutoForwardDiff, AutoReverseDiff
    using DifferentiationInterface: gradient
    import ForwardDiff, ReverseDiff

    h0 = [1.0, 0.5, 0.2]
    x0 = [0.9, 1.1, 1.2, 0.8, 1.0, 1.3]
    k0 = [0.5, 0.3]
    on_gain(w) = θ -> sum(abs2, w(Recurrence(k0))(θ; history = h0))
    on_kernel(w) = θ -> sum(abs2, w(Recurrence(θ))(x0; history = h0))
    on_history(w) = θ -> sum(abs2, w(Recurrence(k0))(x0; history = θ))
    on_delay(w) = θ -> sum(abs2, w(Convolution(θ))(x0))
    cases = (
        (on_gain, x0), (on_kernel, k0), (on_history, h0), (on_delay, k0),
    )
    for (make, θ) in cases, (w, fires) in (
                (identity, true), (CR.NoAdjoint, false),
            )
        f = make(w)
        n0 = CR._PULLBACK_CALLS[]
        @test gradient(f, AutoReverseDiff(), θ) ≈ gradient(
            f, AutoForwardDiff(), θ
        )
        @test (CR._PULLBACK_CALLS[] > n0) == fires
    end
end
