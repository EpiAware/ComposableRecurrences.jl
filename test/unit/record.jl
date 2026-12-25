# What a call returns beside its output (`record`), a recurrence without a
# kernel and an unbounded share.

@testitem "Record: a field per marker, in a fixed order" begin
    using ComposableRecurrences, Test
    CR = ComposableRecurrences
    pool = CR.Depletion(PerStratum([50.0, 60.0]))
    K = [0.9 0.1; 0.2 0.8]
    R, h = fill(1.1, 2, 6), ones(2, 2)
    r = Recurrence([0.6, 0.3]; coupling = K, modifiers = (; pool))
    y = r(R; history = h)
    whole = r(R; history = h, record = (CR.Trace(), CR.Pressure(), CR.Resume()))
    @test keys(whole) == (:y, :state, :pressure, :trace)
    @test whole.pressure ≈ CR.pressure(r, y; history = h)
    @test whole.state.t == 7
    @test keys(whole.trace) == (:pool,)
    markers = (CR.Resume(), CR.Pressure(), CR.Trace())
    fields = (:state, :pressure, :trace)
    # Every subset of the markers, in either order, and a lone marker.
    @noinline call(r, R, h, record) = r(R; history = h, record)
    for picks in Iterators.product((false, true), (false, true), (false, true))
        chosen = Tuple(m for (m, p) in zip(markers, picks) if p)
        want = (:y, (f for (f, p) in zip(fields, picks) if p)...)
        for record in (chosen, reverse(chosen))
            out = @inferred call(r, R, h, record)
            @test keys(out) == want
            @test out.y == y
            for f in keys(out)
                f === :state && continue
                @test getfield(out, f) == getfield(whole, f)
            end
        end
        if length(chosen) == 1
            @test keys(@inferred call(r, R, h, only(chosen))) == want
        end
    end
    @test @inferred(call(r, R, h, ())) == (; y)
    @test r(R; history = h) == y
    @test_throws "record takes Resume(), Pressure() and Trace()" r(
        R; history = h, record = (CR.Step(),)
    )
    @test_throws ArgumentError r(R; history = h, record = CR.Init())
end

@testitem "Record: the return type follows from the argument types" begin
    using ComposableRecurrences, Test
    CR = ComposableRecurrences
    # The record reaches the call through a function that is not inlined,
    # so no constant reaches it; the trace is named, a tuple, or empty.
    @noinline call(r, R, h, record) = r(R; history = h, record)
    pool = CR.Depletion(PerStratum([50.0, 60.0]))
    clip = CR.Transform(clamp, 0.0, 9.0)
    R, h = fill(1.1, 2, 6), ones(2, 2)
    rec = (CR.Resume(), CR.Pressure(), CR.Trace())
    for (mods, n) in (
            ((; pool, clip), 1), ((pool, clip), 1), ((; clip), 0), ((), 0),
        )
        r = Recurrence([0.6, 0.3]; modifiers = mods)
        out = @inferred call(r, R, h, rec)
        @test keys(out) == (:y, :state, :pressure, :trace)
        @test length(out.trace) == n
        @test out.trace isa (mods isa NamedTuple ? NamedTuple : Tuple)
        @test @inferred(call(r, R, h, CR.Pressure())).pressure == out.pressure
    end
    # Through the scan of one lag and one series, and with the history
    # joined to the output.
    s = Recurrence([0.9])
    @test keys(@inferred call(s, fill(1.1, 5), [1.0], rec)) ==
        (:y, :state, :pressure, :trace)
    joined(r, R, h, record) = r(R; history = h, record, include_history = true)
    r = Recurrence([0.6, 0.3]; modifiers = (; pool))
    out = @inferred joined(r, R, h, rec)
    @test size(out.y) == size(out.pressure) == (2, 8)
    @test size(out.trace.pool) == (6, 8)
end

@testitem "Record: a recurrence without a kernel carries its value forward" setup = [ReferenceAD, AdjointCheck] begin
    using ComposableRecurrences, Test
    T = 6
    leave = CR.Flow((:u, :c) => 0, TimeVarying(fill(0.4, T)); form = CR.Split())
    flows(a) = CR.Depletion(
        CR.Flow(:u => :c, a; form = CR.Share()),
        CR.Flow(0 => :u, TimeVarying(fill(2.0, T)); form = CR.Truncate()),
        leave; pools = (:u, :c)
    )
    floor_ = CR.Transform(clamp, 0.0, Inf)
    bare = Recurrence(; modifiers = (flows(0.3), floor_))
    kernel = Recurrence([true]; modifiers = (flows(0.3), floor_))
    @test typeof(bare) == typeof(kernel)
    h = [6.0; 2.0;;]
    @test bare(; history = h, stop = T) == kernel(; history = h, stop = T)
    # The pools fix the strata, so a call without a history starts from
    # zeros of both pools.
    y0 = bare(; stop = T)
    @test size(y0) == (2, T)
    @test y0 == kernel(; history = zeros(2, 1), stop = T)
    @test y0 == bare(; history = zeros(2, 0), stop = T)
    # With no modifier that fixes them the default stays one series.
    @test Recurrence()(; add = [1.0, 2.0, 3.0]) == [1.0, 3.0, 6.0]
    @test Recurrence(; coupling = 0.5 * CR.I)(; add = ones(2, 3)) ==
        Recurrence([true]; coupling = 0.5 * CR.I)(; add = ones(2, 3))
    # Gradients of the two forms agree.
    loss(r, θ) = sum(abs2, r(θ[1]; history = reshape(θ[2:3], 2, 1), stop = T))
    θ = [1.1, 6.0, 2.0]
    with_kernel(a) = Recurrence([true]; modifiers = (flows(a), floor_))
    without(a) = Recurrence(; modifiers = (flows(a), floor_))
    g_bare = ReferenceAD.gradient(z -> loss(without(z[4]), z), [θ; 0.3])
    g_kernel = ReferenceAD.gradient(z -> loss(with_kernel(z[4]), z), [θ; 0.3])
    @test g_bare == g_kernel
    @test pullback_matches(bare, recargs(1.1, nothing, h; stop = T)...)
end

@testitem "Record: an unbounded share is a Derived share" setup = [ReferenceAD] begin
    using ComposableRecurrences, Test
    using ComposableRecurrences: Derived
    CR = ComposableRecurrences
    T = 5
    @test CR.Share() == CR.Share(; bounded = true)
    @test repr(CR.Share(; bounded = false)) ==
        "ComposableRecurrences.Share(bounded = false)"
    @test_throws "between 0 and 1" CR.Flow(:u => 0, 1.5; form = CR.Share())
    @test CR.Flow(
        :u => 0, 1.5; form = CR.Share(; bounded = false)
    ).demand == 1.5
    # The module by a local name, so a model built per draw infers.
    function unbounded(a, κ)
        M = ComposableRecurrences
        return M.Depletion(
            M.Flow(:u => :c, TimeVarying(a); form = M.Share(; bounded = false)),
            M.Flow(:u => 0, κ; form = M.Share(; bounded = false)),
            M.Flow(0 => :u, TimeVarying(fill(3.0, 5)); form = M.Truncate());
            pools = (:u, :c)
        )
    end
    derived(a, κ) = CR.Depletion(
        CR.Flow(:u => :c, Derived(identity, TimeVarying(a)); form = CR.Share()),
        CR.Flow(:u => 0, Derived(identity, κ); form = CR.Share()),
        CR.Flow(0 => :u, TimeVarying(fill(3.0, T)); form = CR.Truncate());
        pools = (:u, :c)
    )
    run(d) = Recurrence(; modifiers = (d,))(; stop = T)
    a = [0.2, 0.6, 1.2, 0.4, 0.3]
    @test run(unbounded(a, 0.1)) == run(derived(a, 0.1))
    θ = [a; 0.1]
    g1 = ReferenceAD.gradient(z -> sum(run(unbounded(z[1:T], z[end]))), θ)
    g2 = ReferenceAD.gradient(z -> sum(run(derived(z[1:T], z[end]))), θ)
    @test g1 ≈ g2
    # The choice is a value, not part of the type, so a model built per
    # draw infers, also when the choice is made at run time.
    @test (@inferred unbounded(a, 0.1)) isa CR.Depletion
    @test typeof(CR.Share(; bounded = false)) == typeof(CR.Share())
    flag = Ref(false)
    @test (@inferred CR.Share(; bounded = flag[])) isa CR.Share
    flow(bounded) = CR.Flow(:u => 0, 0.1; form = CR.Share(; bounded))
    @test typeof(flow(false)) == typeof(flow(true))
end
