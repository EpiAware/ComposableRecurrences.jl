# The pieces a stepwise method is built from, through every backend: a
# coupling within each batch, a kernel and a gain shared by strata, a
# history with a batch axis, and a run resumed from a selected state.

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
        h = reshape(θ[(end - S * L * B + 1):end], S, L, B)
        r, gain = model(θ, batch)
        a = r(gain; history = h, stop = A, record = Resume())
        # The batches kept, each a block of `S` strata.
        rows = vec((kept' .- 1) .* S .+ (1:S))
        rk, gk = model(θ, batch[rows])
        y = rk(gk; state = select(a.state, kept; each = S), stop = T)
        first_part = reshape(permutedims(a.y, (1, 3, 2)), S * B, A)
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
