# One unit's carried run: one stratum, or one group of a blockwise modifier,
# on either buffer layout, with its first values recorded or taken again.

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
        Yc, c = CR._run_forward(r, args...)
        @test Yc == Y
        # Up to three lags the buffer is strata × time, and one lag records
        # no values.
        @test c.major == (L <= 3)
        @test size(c.H) == (c.major ? (2, L + T) : (L + T, 2))
        @test size(first(c.rec).V, 2) == (L == 1 ? 0 : T)
        @test pullback_matches(r, args...)
        @test pullback_matches(CR._WithState(r), args...)
        # With an add series the values are recorded.
        added = recargs(R, rand(rng, 2, T), h)
        _, ca = CR._run_forward(r, added...)
        @test size(first(ca.rec).V, 2) == T
        @test pullback_matches(r, added...)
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
        _, c = CR._run_forward(r, args...)
        @test c.major
        # Only the first modifier's values are taken again.
        @test size(c.rec[1].V, 2) == 0
        @test size(c.rec[2].V, 2) == T
        @test pullback_matches(r, args...)
        @test r(R; history = h) == first(CR._run_forward(r, args...))
    end
    # The same run with several lags against one lag padded with zeros.
    one = Recurrence([0.8]; modifiers = (BlockChecks.Move(0.3),))
    padded = Recurrence([0.8, 0.0, 0.0, 0.0]; modifiers = (BlockChecks.Move(0.3),))
    @test one(R; history = h) ≈ padded(R; history = h)
end

@testitem "Carried: one stratum takes a one-lag run's values again" setup = [AdjointCheck, AdjointModifiers] begin
    using ComposableRecurrences
    rng = Xoshiro(23)
    T = 9
    for L in (1, 2), m in (PoolDepletion(40.0), Hazard(40.0))
        g = rand(rng, L) ./ L
        gain, h = 0.5 .+ rand(rng, T), rand(rng, L)
        r = Recurrence(g; modifiers = (m,))
        args = recargs(gain, nothing, h)
        _, c = CR._run_forward(r, args...)
        @test !c.major
        @test size(first(c.rec).V, 2) == (L == 1 ? 0 : T)
        @test pullback_matches(r, args...)
        # A number added is taken again with the values; a series is not.
        @test pullback_matches(r, recargs(gain, 0.2, h)...)
        series = recargs(gain, rand(rng, T), h)
        _, cs = CR._run_forward(r, series...)
        @test size(first(cs.rec).V, 2) == T
        @test pullback_matches(r, series...)
        # A later modifier's values are recorded.
        r2 = Recurrence(g; modifiers = (m, CR.Transform(clamp, 0.0, 30.0)))
        _, c2 = CR._run_forward(r2, args...)
        @test size(c2.rec[2].V, 2) == T
        @test pullback_matches(r2, args...)
    end
end

@testitem "Carried: a restored forward run's output shares the buffer" setup = [AdjointCheck, BlockChecks] begin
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
    Y, c = CR._run_forward_restored(r, args...)
    @test c.major
    @test pointer(Y) == pointer(c.H, 2 * 2 + 1)
    Yc, cc = CR._run_forward(r, args...)
    @test pointer(Yc) != pointer(cc.H, 2 * 2 + 1)
    @test agrees(r, args)
    # One series: the rows after the history.
    r1 = Recurrence([0.6, 0.2])
    args1 = recargs(0.5 .+ rand(rng, T), nothing, rand(rng, 2))
    y, c1 = CR._run_forward_restored(r1, args1...)
    @test pointer(y) == pointer(c1.H, 2 + 1)
    @test agrees(r1, args1)
    # Strata held time × strata are copied out in either run.
    r4 = Recurrence(fill(0.2, 4))
    args4 = recargs(0.5 .+ rand(rng, 2, T), nothing, rand(rng, 2, 4))
    _, c4 = CR._run_forward_restored(r4, args4...)
    @test !c4.major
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
