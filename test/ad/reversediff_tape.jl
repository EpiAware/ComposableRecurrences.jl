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

@testitem "ReverseDiff tape: growth of a wrapped array of parameters" tags = [:ad, :reversediff] begin
    using ComposableRecurrences, ForwardDiff, ReverseDiff
    using ComposableRecurrences: growth
    using LinearAlgebra: Diagonal
    using SparseArrays: sparse
    g, R = [0.1, 0.3, 0.4, 0.2], PerStratum([1.5, 1.2, 0.9])
    K = [0.8 0.1 0.1; 0.1 0.8 0.1; 0.1 0.1 0.8]
    couplings = (
        Diagonal, d -> Diagonal(view(d, 1:3)), d -> transpose(K .* d),
        d -> [K[i, j] * d[j] for i in 1:3, j in 1:3],
        d -> sparse([1, 2, 3, 1, 2, 3], [1, 2, 3, 2, 3, 1], vcat(d, d)),
    )
    # The gain is a constant, then a parameter as well.
    rate(C, d, R) = sum(growth(Recurrence(g; coupling = C(d)), R).rate)
    x = [1.0, 1.2, 0.5]
    for C in couplings,
            f in (d -> rate(C, d, R), d -> rate(C, d, PerStratum(2d)))

        ∇ = ForwardDiff.gradient(f, x)
        @test ReverseDiff.gradient(f, x) ≈ ∇
        # A compiled tape recorded at another point solves for the root again.
        tape = ReverseDiff.compile(ReverseDiff.GradientTape(f, [0.8, 0.9, 1.3]))
        @test ReverseDiff.gradient!(tape, x) ≈ ∇
    end
end

@testitem "ReverseDiff tape: a weight on lag 0 is solved for again on each replay" tags = [:ad, :reversediff_compiled] begin
    using ComposableRecurrences, ForwardDiff, ReverseDiff
    using ComposableRecurrences: growth, growth_gain
    using LinearAlgebra: Diagonal
    g, h, H = fill(0.1, 7), ones(7), ones(2, 7)
    day(w) = Recurrence(g; same_day = w)
    fs = (
        θ -> sum(day(θ[2])(θ[1]; history = h, stop = 3)),
        θ -> sum(day(0.6)(θ[1]; history = h, stop = 3)),
        θ -> sum(day(θ[2])(2.0; history = h, stop = 3)),
        θ -> sum(day(θ[2])(θ[1]; history = h, stop = 3, add = 0.5 * θ[1])),
        θ -> sum(day(θ[2])([θ[1], 1.2, θ[1]]; history = h)),
        θ -> sum(
            day(PerStratum([θ[2], 0.1]))(θ[1]; history = H, stop = 3)
        ),
        θ -> sum(
            Recurrence(g; same_day = θ[2], coupling = Diagonal([θ[1], 0.5]))(
                1.2; history = H, stop = 3
            )
        ),
        θ -> growth(day(θ[2]), θ[1]).rate,
        θ -> sum(growth(day(θ[2]), PerStratum([θ[1], 1.1])).rate),
        θ -> growth_gain(day(θ[2]), 0.1 * θ[1]),
    )
    # On the first and last points the chains end, on the others they do not.
    points = ([1.1, 0.2], [2.0, 0.6], [2.2, 0.7], [0.9, 0.3])
    for f in fs, recorded in points
        tape = ReverseDiff.compile(ReverseDiff.GradientTape(f, recorded))
        for x in points
            out = ReverseDiff.DiffResults.GradientResult(x)
            ReverseDiff.gradient!(out, tape, x)
            y, ∇ = f(x), ForwardDiff.gradient(f, x)
            @test ReverseDiff.DiffResults.value(out) ≈ y nans = true
            @test ReverseDiff.DiffResults.gradient(out) ≈ ∇ nans = true
        end
    end
end
