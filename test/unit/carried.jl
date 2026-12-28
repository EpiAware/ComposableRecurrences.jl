# One unit's carried run: one stratum, or one group of a blockwise modifier,
# on either buffer layout, against a local Jacobian.

@testitem "Carried: one group against a naive loop, by lags" setup = [AdjointCheck, BlockChecks] begin
    using ComposableRecurrences
    rng = Xoshiro(21)
    T = 7
    for L in 1:5, M in (BlockChecks.Move, BlockChecks.MovePlain)
        g = rand(rng, L) ./ L
        R, h = 0.5 .+ rand(rng, 2, T), rand(rng, 2, L)
        r = Recurrence(g; modifiers = (M(0.3),))
        Y = r(R; history = h)
        @test Y ≈ BlockChecks.naive(g, R, h, (j, t) -> 0.3)
        args = recargs(R, nothing, h)
        @test first(CR._run_forward(r, args...)) == Y
        @test pullback_matches(r, args...)
        @test pullback_matches(CR._WithState(r), args...)
        @test pullback_matches(r, recargs(R, rand(rng, 2, T), h)...)
    end
end

@testitem "Carried: a group after a pointwise modifier, and without a kernel" setup = [AdjointCheck, BlockChecks] begin
    using ComposableRecurrences
    rng = Xoshiro(22)
    T = 6
    R, h = 0.5 .+ rand(rng, 2, T), rand(rng, 2, 1)
    scale = CR.Transform(*, 0.9)
    for ms in (
            (scale, BlockChecks.Move(0.3)), (BlockChecks.MovePlain(0.3), scale),
        )
        r = Recurrence(; modifiers = ms)
        args = recargs(R, nothing, h)
        @test pullback_matches(r, args...)
        @test r(R; history = h) == first(CR._run_forward(r, args...))
    end
    # The same run with several lags against one lag padded with zeros.
    move = (BlockChecks.Move(0.3),)
    one = Recurrence([0.8]; modifiers = move)
    padded = Recurrence([0.8, 0.0, 0.0, 0.0]; modifiers = move)
    @test one(R; history = h) ≈ padded(R; history = h)
end

@testitem "Carried: one stratum, with and without an add input" setup = [AdjointCheck, AdjointModifiers] begin
    using ComposableRecurrences
    rng = Xoshiro(23)
    T = 9
    for L in (1, 2), m in (PoolDepletion(40.0), Hazard(40.0))
        g = rand(rng, L) ./ L
        gain, h = 0.5 .+ rand(rng, T), rand(rng, L)
        r = Recurrence(g; modifiers = (m,))
        args = recargs(gain, nothing, h)
        @test pullback_matches(r, args...)
        @test pullback_matches(r, recargs(gain, 0.2, h)...)
        @test pullback_matches(r, recargs(gain, rand(rng, T), h)...)
        r2 = Recurrence(g; modifiers = (m, CR.Transform(clamp, 0.0, 30.0)))
        @test pullback_matches(r2, args...)
    end
end

@testitem "Carried: a restored forward run agrees with a recorded one" setup = [AdjointCheck, BlockChecks] begin
    using ComposableRecurrences
    rng = Xoshiro(24)
    T = 5
    # The rule's cotangents from the cache of either forward run.
    function cotangents(forward, r, args)
        xs = (r, args...)
        y, cache = forward(xs...)
        ms = zero_mirror(xs)
        grads = (; piece = first(ms), y = one.(y), args = Base.tail(ms))
        CR._run_pullback!(grads, r, cache)
        return mirror_vec(ms, xs)
    end
    function agrees(r, args)
        return first(CR._run_forward_restored(r, args...)) ==
            first(CR._run_forward(r, args...)) &&
            cotangents(CR._run_forward_restored, r, args) ≈
            cotangents(CR._run_forward, r, args)
    end
    # Strata held strata × time: the output is the columns after the history.
    r = Recurrence([0.6, 0.2]; modifiers = (BlockChecks.Move(0.3),))
    args = recargs(0.5 .+ rand(rng, 2, T), nothing, rand(rng, 2, 2))
    @test agrees(r, args)
    # One series: the rows after the history.
    r1 = Recurrence([0.6, 0.2])
    args1 = recargs(0.5 .+ rand(rng, T), nothing, rand(rng, 2))
    @test agrees(r1, args1)
    # Strata held time × strata are copied out in either run.
    r4 = Recurrence(fill(0.2, 4))
    args4 = recargs(0.5 .+ rand(rng, 2, T), nothing, rand(rng, 2, 4))
    @test agrees(r4, args4)
    # A run with no steps has an empty output of its own.
    for (op, none) in (
            (r, recargs(1.0, nothing, rand(rng, 2, 2); stop = 0)),
            (r1, recargs(1.0, nothing, rand(rng, 2); stop = 0)),
        )
        Y0, c0 = CR._run_forward_restored(op, none...)
        @test size(Y0, ndims(Y0)) == 0
        Ȳ0, _ = CR._shared_shadow(op, Y0, c0)
        @test size(Ȳ0) == size(Y0)
    end
end

@testitem "Carried: which layout a run takes" setup = [AdjointCheck, BlockChecks, AdjointModifiers] begin
    using ComposableRecurrences
    rng = Xoshiro(25)
    T = 5
    # Groups: strata × time up to the strata-major lag limit.
    for L in 1:(CR._STRATA_MAJOR_LAGS + 1)
        r = Recurrence(rand(rng, L) ./ L; modifiers = (BlockChecks.Move(0.3),))
        R, h = 0.5 .+ rand(rng, 2, T), rand(rng, 2, L)
        _, c = CR._run_forward(r, recargs(R, nothing, h)...)
        @test c.major == (L <= CR._STRATA_MAJOR_LAGS)
    end
    r = Recurrence([0.7]; modifiers = (Hazard(40.0), CR.Transform(*, 0.9)))
    _, c = CR._run_forward(r, recargs(0.5 .+ rand(rng, T), nothing, [1.0])...)
    @test !c.major
    # A restored run's output is the columns of its buffer after the history.
    r2 = Recurrence([0.6, 0.2]; modifiers = (BlockChecks.Move(0.3),))
    args = recargs(0.5 .+ rand(rng, 2, T), nothing, rand(rng, 2, 2))
    Y, c2 = CR._run_forward_restored(r2, args...)
    @test pointer(Y) == pointer(c2.H, 2 * 2 + 1)
    Yc, cc = CR._run_forward(r2, args...)
    @test pointer(Yc) != pointer(cc.H, 2 * 2 + 1)
end

@testitem "Carried: one stratum agrees with the same one of two" setup = [AdjointCheck, AdjointModifiers] begin
    using ComposableRecurrences
    G = PerStratum([0.1 0.2; 0.5 0.3])
    R, h = [1.1 0.9 1.2 1.3; 1.0 1.2 0.8 1.1], [1.0 2.0; 1.5 0.5]
    # Two strata take the general step, one its own row of their kernel.
    for modifiers in ((), (CR.Transform(clamp, 0.0, 30.0),), (Hazard(40.0),))
        both = Recurrence(G; modifiers)(R; history = h)
        for k in 1:2
            r = Recurrence(CR.Gather(G, [k]); modifiers)
            args = recargs(R[k:k, :], nothing, h[k:k, :])
            @test first(CR._run_forward(r, args...)) ≈ both[k:k, :] rtol =
                8 * eps()
            @test pullback_matches(r, args...)
        end
    end
end

@testitem "Carried: the pressure's own cotangent reaches the last value" setup = [AdjointCheck] begin
    using ComposableRecurrences, LinearAlgebra
    rng = Xoshiro(26)
    T = 6
    clamped = (CR.Transform(clamp, 0.0, 30.0),)
    # One series, or one stratum, for each kernel that runs in one loop.
    for L in (1, 3), modifiers in ((), clamped), J in (I, 0.8I)
        g = rand(rng, L) ./ L
        R, h = 0.5 .+ rand(rng, T), rand(rng, L)
        for k in (g, CR.Lags([1, L + 1], [0.4, 0.5]))
            hk = k isa CR.Lags ? rand(rng, L + 1) : h
            r = CR._WithTrace(Recurrence(k; coupling = J, modifiers))
            @test pullback_matches(r, recargs(R, nothing, hk)...)
        end
        r = Recurrence(PerStratum(g'[:, :]); coupling = J, modifiers)
        args = recargs(R'[:, :], nothing, h'[:, :])
        @test pullback_matches(CR._WithTrace(r), args...)
    end
    # One group of strata that a modifier steps together.
    flows = CR.Depletion(
        CR.Flow(1 => 2, 0.3), CR.Flow(2 => 3, 0.2), CR.Flow(3 => 1, 0.1);
        pools = (:A, :B, :C)
    )
    r = Recurrence([1.0]; modifiers = (flows,))
    args = recargs(0.5 .+ rand(rng, 3, T), nothing, rand(rng, 3, 1))
    @test pullback_matches(CR._WithTrace(r), args...)
end
