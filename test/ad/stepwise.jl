# The pieces a stepwise method is built from, through every backend: a
# coupling within each batch, a kernel and a gain shared by strata, a
# history with a batch axis, a run resumed from a selected state, and a
# state advanced in place and passed through its flat vector.

@testitem "Batches, shared parameters and a selected state match ForwardDiff" tags = [:ad, :forwarddiff, :reversediff, :reversediff_compiled, :mooncake, :mooncake_reverse, :mooncake_forward, :enzyme, :enzyme_reverse, :enzyme_forward] setup = [JobBackends] begin
    using ComposableRecurrences
    using ComposableRecurrences: ComposableRecurrences as CR
    using ComposableRecurrences: Batched, Depletion, Gather, Resume, select
    using ADTypes: AutoEnzyme, AutoForwardDiff, AutoMooncake,
        AutoMooncakeForward, AutoReverseDiff
    using DifferentiationInterface: gradient
    import Enzyme, ForwardDiff, Mooncake, ReverseDiff
    S, B, L, T, A = 2, 3, 3, 8, 4
    # Each batch reads its own kernel and reproduction number, and each
    # stratum of a batch its own population.
    batch = repeat(1:B; inner = S)
    stratum = repeat(1:S, B)
    W = [cos(0.3 * k + 0.2 * t) for k in 1:(S * B), t in 1:T]
    pop = [60.0, 90.0]
    kept = [3, 1, 3]
    function model(θ, rows)
        G = reshape(θ[1:(B * L)], B, L)
        K = reshape(θ[(B * L + 1):(B * L + S * S)], S, S)
        R = θ[(B * L + S * S + 1):(B * L + S * S + B)]
        r = Recurrence(
            Gather(PerStratum(G), rows); coupling = Batched(K),
            modifiers = (Depletion(Gather(PerStratum(pop), stratum[rows])),)
        )
        return r, Gather(PerStratum(R), rows)
    end
    function loss(θ)
        h = reshape(θ[(end - S * L * B + 1):end], S, B, L)
        r, gain = model(θ, batch)
        a = r(gain; history = h, stop = A, record = Resume())
        # The batches kept, each a block of `S` strata.
        rows = vec((kept' .- 1) .* S .+ (1:S))
        rk, gk = model(θ, batch[rows])
        y = rk(gk; state = select(a.state, kept; each = S), stop = T)
        first_part = reshape(a.y, S * B, A)
        return sum(view(W, :, 1:A) .* log.(first_part)) +
            sum(view(W, :, (A + 1):T) .* log.(y))
    end
    g = [0.5, 0.3, 0.2]
    θ = vcat(
        vec([g[l] * (1 + 0.1 * b) for b in 1:B, l in 1:L]),
        vec([0.8 0.2; 0.3 0.7]), [1.2, 1.5, 0.9],
        vec(
            [
                1.0 + 0.1 * s + 0.05 * l + 0.2 * b
                    for s in 1:S, l in 1:L, b in 1:B
            ]
        )
    )
    ref = gradient(loss, AutoForwardDiff(), θ)
    @test all(!iszero, ref)
    reverse_modes = job_backends(
        :mooncake_reverse => AutoMooncake(; config = nothing),
        :enzyme_reverse => AutoEnzyme(;
            mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
            function_annotation = Enzyme.Const
        ),
    )
    # A reverse mode with a rule takes it for each of the two calls.
    for backend in reverse_modes
        n0 = CR._PULLBACK_CALLS[]
        @test gradient(loss, backend, θ) ≈ ref
        @test CR._PULLBACK_CALLS[] >= n0 + 2
    end
    others = job_backends(
        :reversediff => AutoReverseDiff(),
        :reversediff_compiled => AutoReverseDiff(; compile = true),
        :mooncake_forward => AutoMooncakeForward(; config = nothing),
        :enzyme_forward => AutoEnzyme(;
            mode = Enzyme.set_runtime_activity(Enzyme.Forward),
            function_annotation = Enzyme.Const
        ),
    )
    for backend in others
        @test gradient(loss, backend, θ) ≈ ref
    end
end

@testitem "A state advanced a step at a time, selected and passed through its vector, matches ForwardDiff" tags = [:ad, :forwarddiff, :mooncake, :mooncake_reverse, :mooncake_forward, :enzyme, :enzyme_reverse, :enzyme_forward] setup = [JobBackends] begin
    using ComposableRecurrences
    using ComposableRecurrences: ComposableRecurrences as CR
    using ComposableRecurrences: Depletion, Resume, advance!, select
    using ADTypes: AutoEnzyme, AutoForwardDiff, AutoMooncake,
        AutoMooncakeForward
    using DifferentiationInterface: gradient
    import Enzyme, ForwardDiff, Mooncake
    # Constants, so the loss infers.
    const S, L, T = 3, 3, 6
    const W = [cos(0.3 * k + 0.2 * t) for k in 1:S, t in 1:T]
    const kept = [3, 1, 3]
    # The parameters are the kernel, a gain per stratum, the populations
    # and the values before time 1, one for each stratum.
    function loss(θ)
        g, R, pop = θ[1:L], θ[(L + 1):(L + S)], θ[(L + S + 1):(L + 2S)]
        seed = θ[(L + 2S + 1):end]
        r = Recurrence(g; modifiers = (Depletion(PerStratum(pop)),))
        gain = PerStratum(R)
        history = PerStratum(seed)
        state = r(gain; history, stop = 0, record = Resume()).state
        total = zero(eltype(θ))
        for t in 1:(T ÷ 2)
            (; y, state) = advance!(r, state, gain)
            total += sum(view(W, :, t) .* log.(vec(y)))
            # Through the flat vector, as a method that keeps one does.
            state = CR.State(state, vec(state); t = state.t)
        end
        # The strata kept, with their parameters, step on.
        rk = Recurrence(g; modifiers = (Depletion(PerStratum(pop[kept])),))
        state = select(state, kept)
        for t in (T ÷ 2 + 1):T
            (; y, state) = advance!(rk, state, PerStratum(R[kept]))
            total += sum(view(W, :, t) .* log.(vec(y)))
        end
        return total + sum(vec(state))
    end
    θ = vcat(
        [0.5, 0.3, 0.2], [1.2, 1.5, 0.9], [60.0, 90.0, 70.0], [1.0, 2.0, 1.5]
    )
    ref = gradient(loss, AutoForwardDiff(), θ)
    @test all(!iszero, ref)
    backends = job_backends(
        :mooncake_reverse => AutoMooncake(; config = nothing),
        :enzyme_reverse => AutoEnzyme(;
            mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
            function_annotation = Enzyme.Const
        ),
        :mooncake_forward => AutoMooncakeForward(; config = nothing),
        :enzyme_forward => AutoEnzyme(;
            mode = Enzyme.set_runtime_activity(Enzyme.Forward),
            function_annotation = Enzyme.Const
        ),
    )
    for backend in backends
        @test gradient(loss, backend, θ) ≈ ref
    end
end

# A returned state's history is a window on the run's buffer, so a loss
# that reads the series and the state takes the cotangents of both into the
# one buffer. Short runs keep the whole buffer under the window and long
# runs move its last rows, for one series and for strata.
@testitem "A loss on the returned series and state matches finite differences under each rule" tags = [:ad, :mooncake, :mooncake_reverse, :enzyme, :enzyme_reverse] setup = [JobBackends] begin
    using ComposableRecurrences
    using ComposableRecurrences: ComposableRecurrences as CR
    using ComposableRecurrences: Depletion, Resume
    using ADTypes: AutoEnzyme, AutoMooncake
    using DifferentiationInterface: gradient
    import Enzyme, Mooncake
    backends = job_backends(
        :mooncake_reverse => AutoMooncake(; config = nothing),
        :enzyme_reverse => AutoEnzyme(;
            mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
            function_annotation = Enzyme.Const
        ),
    )
    const L = 3
    function central(f, θ; h = 1.0e-6)
        return map(eachindex(θ)) do i
            e = (1:length(θ)) .== i
            (f(θ .+ h .* e) - f(θ .- h .* e)) / (2h)
        end
    end
    # The sizes are type parameters, so `shape` and the loss infer.
    function check(::Val{S}, ::Val{T}) where {S, T}
        shape(x) = S == 1 ? x : repeat(x', S)
        Wy = [cos(0.4 * k + 0.3 * t) for k in 1:S, t in 1:T]
        Wh = [sin(0.5 * k + 0.7 * l) for k in 1:S, l in 1:L]
        function loss(θ)
            r = Recurrence(θ[1:L]; modifiers = (Depletion(60.0),))
            gain = shape(θ[(L + 1):(L + T)])
            h = shape(θ[(L + T + 1):end])
            (; y, state) = r(gain; history = h, record = Resume())
            return sum(vec(Wy) .* vec(y)) +
                sum(vec(Wh) .* vec(collect(state.history))) +
                sum(state.states[1])
        end
        θ = [0.3; 0.4; 0.2; fill(1.1, T); 1.0; 2.0; 1.5]
        ref = central(loss, θ)
        for backend in backends
            n0 = CR._PULLBACK_CALLS[]
            @test gradient(loss, backend, θ) ≈ ref rtol = 1.0e-6
            @test CR._PULLBACK_CALLS[] > n0
        end
    end
    for S in (1, 3), T in (4, 20)
        check(Val(S), Val(T))
    end
end
