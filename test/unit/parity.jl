# A user's copy of the built-in hazard depletion, written through the
# public route alone, gives what the built-in gives on each way a model is
# run. `benchmark/parity.jl` times the same pairs.

@testsnippet HazardCopy begin
    using ComposableRecurrences, Adapt
    using ComposableRecurrences: ComposableRecurrences as CR
    include(joinpath(pkgdir(CR), "benchmark", "docs_draw.jl"))
    CR.ntrace(::DrawPullback, S) = 3S
    CR.trace(::DrawPullback, θ, v, s, v′, s′) = (s′, v′, v - v′)
    function Adapt.adapt_structure(to, m::DrawPullback)
        return DrawPullback(adapt(to, m.N), adapt(to, m.pool))
    end
    # The built-in and the copy on `S` strata, with an input and a history.
    function pair(S; L = 4, T = 12)
        g = [0.4, 0.3, 0.2, 0.1]
        N = [500.0 * (1 + 0.1 * k) for k in 1:S]
        h = [3.0 + k + 0.1 * i for k in 1:S, i in 1:L]
        pool = N .- vec(sum(h; dims = 2))
        R = [1.4 + 0.2 * sin(k + t) for k in 1:S, t in 1:T]
        builtin = CR.Depletion(PerStratum(N); pools = (S = PerStratum(pool),))
        user = DrawPullback(PerStratum(N), PerStratum(pool))
        make(m) = Recurrence(g; modifiers = (m,))
        return make(builtin), make(user), R, h
    end
    # The rule's cotangents of the input, the history and the parameters.
    function cotangents(op, x, h, w)
        args = (CR._run_args(op, x, h, nothing, nothing, 1)..., nothing)
        @assert CR._route_val(op, args...) === Val(:rule)
        _, cache = CR._run_forward(op, args...)
        # A buffer for each array argument, in its own place.
        ḡ = map(a -> a isa AbstractArray ? zero(a) : nothing, args)
        piece = CR._zero_mirror(op)
        CR._run_pullback!((; piece, y = copy(w), args = ḡ), op, cache)
        at = findfirst(a -> a === h, args)
        return Array(first(ḡ)), Array(ḡ[at]), piece
    end
    weights(x) = cos.(0.37 .* reshape(1:length(x), size(x)))
end

@testitem "Parity: a user copy of the hazard depletion runs as the built-in" setup = [
    HazardCopy,
] tags = [:threads] begin
    using Base.ScopedValues: with
    for S in (1, 3, 40)
        b, u, R, h = pair(S)
        @test u(R; history = h) ≈ b(R; history = h)
        threaded(r) = with(
            () -> r(R; history = h), CR.EXECUTOR => CR.Threaded()
        )
        @test threaded(u) ≈ threaded(b)
        # Recorded: the pools, the values drawn and what they leave.
        tb = b(R; history = h, record = CR.Trace())
        tu = u(R; history = h, record = CR.Trace())
        @test tu.y ≈ tb.y
        @test only(tu.trace) ≈ only(tb.trace)
        # Resumed at half, against the whole run.
        function resumed(r)
            y, state = r(R; history = h, stop = 6, record = CR.Resume())
            return hcat(y, r(R; state))
        end
        @test resumed(u) ≈ resumed(b)
        @test resumed(u) ≈ u(R; history = h)
    end
end

@testitem "Parity: the rule gives the user copy the built-in's cotangents" setup = [
    HazardCopy,
] begin
    for S in (1, 3)
        b, u, R, h = pair(S)
        x̄b, h̄b, pb = cotangents(b, R, h, weights(R))
        x̄u, h̄u, pu = cotangents(u, R, h, weights(R))
        @test x̄u ≈ x̄b
        @test h̄u ≈ h̄b
        # The population and the starting pool, as each type holds them.
        draw = only(only(pb.modifiers).pieces)
        user = only(pu.modifiers)
        @test user.N.x ≈ draw.N.x
        @test user.pool.x ≈ only(pb.modifiers).pools.S.x
    end
end

@testitem "Parity: the user copy runs on a device array as the built-in" setup = [
    HazardCopy,
] begin
    using JLArrays
    JLArrays.allowscalar(false)
    b, u, R, h = pair(3)
    bd, ud = adapt(JLArray, b), adapt(JLArray, u)
    Rd, hd, wd = JLArray(R), JLArray(h), JLArray(weights(R))
    @test Array(ud(Rd; history = hd)) ≈ b(R; history = h)
    @test Array(ud(Rd; history = hd)) ≈ Array(bd(Rd; history = hd))
    x̄b, h̄b, _ = cotangents(bd, Rd, hd, wd)
    x̄u, h̄u, _ = cotangents(ud, Rd, hd, wd)
    x̄, h̄, _ = cotangents(b, R, h, weights(R))
    @test x̄u ≈ x̄b ≈ x̄
    @test h̄u ≈ h̄b ≈ h̄
end
