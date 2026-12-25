# A `Depletion` with flows between its pools: waning protection and rate
# removals against naive loops, removals as the first count flow, the
# pullbacks against a local Jacobian, and the checks. Gradients through the
# rules on every backend, with derived removals and a derived waning rate,
# are in the AD registry's waning scenario.

@testitem "Depletion flows: waning against a naive loop" setup = [ReferenceAD, FlowChecks] begin
    using ComposableRecurrences, ForwardDiff
    CR = ComposableRecurrences
    (; flow_step, forms) = FlowChecks
    g = [0.5, 0.3, 0.2]
    R = [2.0 + 0.2 * sin(k + t) for k in 1:2, t in 1:6]
    h = [2.0 3.0 4.0; 1.0 1.0 2.0]
    N, σ = 200.0, 0.3
    doses = [3.0 4.0 5.0 5.0 6.0 6.0; 1.0 2.0 2.0 3.0 3.0 300.0]
    # The draw from both pools, then waning, then the doses capped by what
    # is left.
    function naive(R, ω)
        S, T = size(R)
        L = size(h, 2)
        Tp = promote_type(eltype(R), typeof(ω(1, 1)))
        Y = zeros(Tp, S, L + T)
        Y[:, 1:L] .= h
        u, w = fill(Tp(N), S), zeros(Tp, S)
        for t in 1:T, k in 1:S
            v = R[k, t] * sum(g[i] * Y[k, L + t - i] for i in eachindex(g))
            P = u[k] + σ * w[k]
            y = P * (1 - exp(-v / N))
            u[k] -= y * u[k] / P
            w[k] -= y * σ * w[k] / P
            u[k], w[k] = flow_step(
                [u[k], w[k]], Dict((2, 1) => ω(k, t)), Dict(),
                [(1, 2) => doses[k, t]]
            )
            Y[k, L + t] = y
        end
        return Y[:, (L + 1):end]
    end
    W = reshape(range(0.2, 1.4; length = 12), 2, 6)
    # The most general rate form and a derived one; the flows tests cover
    # every form.
    for (build, at, θ) in (forms.groups_time, forms.derived)
        function run(θ, R)
            d = CR.Depletion(
                N, CR.Hazard(; weights = (S = 1, V = σ)),
                CR.Flow(
                    :S => :V,
                    TimeVarying(PerStratum(doses)); form = CR.Truncate()
                ),
                CR.Flow(2 => 1, build(θ)); pools = (:S, :V)
            )
            return Recurrence(g; modifiers = (d,))(R; history = h)
        end
        ref(θ, R) = naive(R, (k, t) -> at(θ, k, t))
        @test run(θ, R) ≈ ref(θ, R)
        @test ReferenceAD.gradient(θ -> sum(W .* run(θ, R)), θ) ≈
            ReferenceAD.gradient(θ -> sum(W .* ref(θ, R)), θ)
        @test ReferenceAD.gradient(R -> sum(W .* run(θ, R)), R) ≈
            ReferenceAD.gradient(R -> sum(W .* ref(θ, R)), R)
    end
    # Removals are the first count flow, and no waning is the depletion
    # without flows.
    removals = TimeVarying(PerStratum(doses))
    d = CR.Depletion(
        N, CR.Hazard(; weights = (S = 1, V = σ)),
        CR.Flow(1 => 2, removals; form = CR.Truncate()); pools = (:S, :V)
    )
    explicit = CR.Depletion(
        N, CR.Hazard(; weights = (S = 1, V = σ)),
        CR.Flow(:S => :V, removals; form = CR.Truncate()); pools = (:S, :V)
    )
    still = CR.Depletion(
        N, CR.Hazard(; weights = (S = 1, V = σ)),
        CR.Flow(1 => 2, removals; form = CR.Truncate()), CR.Flow(2 => 1, 0.0);
        pools = (:S, :V)
    )
    y = Recurrence(g; modifiers = (d,))(R; history = h)
    @test Recurrence(g; modifiers = (explicit,))(R; history = h) == y
    @test Recurrence(g; modifiers = (still,))(R; history = h) ≈ y
end

@testitem "Depletion flows: susceptibles leaving at a rate or in counts" setup = [ReferenceAD] begin
    using ComposableRecurrences: Derived
    using ComposableRecurrences, ForwardDiff
    CR = ComposableRecurrences
    g, h, N = [0.3, 0.5, 0.2], [2.0, 3.0, 4.0], 500.0
    R = fill(2.2, 12)
    # The draw, then a rate `μ` out of the pool, then the removals `r`
    # capped by what is left.
    function naive(R, μ, r)
        T, L = length(R), length(h)
        Tp = promote_type(eltype(R), typeof(μ), typeof(r))
        y, s = vcat(Tp.(h), zeros(Tp, T)), Tp(N)
        for t in 1:T
            v = R[t] * sum(g[i] * y[L + t - i] for i in eachindex(g))
            y[L + t] = s * (1 - exp(-v / N))
            s = (s - y[L + t]) * exp(-μ)
            s -= min(r, max(s, zero(s)))
        end
        return y[(L + 1):end]
    end
    run(R, μ) = Recurrence(
        g; modifiers = (CR.Depletion(N, CR.Hazard(), CR.Flow(1 => 0, μ)),)
    )(R; history = h)
    @test run(R, 0.05) ≈ naive(R, 0.05, 0.0)
    @test ReferenceAD.derivative(μ -> sum(run(R, μ)), 0.05) ≈
        ReferenceAD.derivative(μ -> sum(naive(R, μ, 0.0)), 0.05)
    @test ReferenceAD.gradient(R -> sum(run(R, 0.05)), R) ≈
        ReferenceAD.gradient(R -> sum(naive(R, 0.05, 0.0)), R)
    d = CR.Depletion(N, CR.Hazard(), CR.Flow(1 => 0, 0.05))
    @test CR.ispointwise(d)
    @test CR.uses_adjoint(Recurrence(g; modifiers = (d,)), CR.Run())
    # Removals of any parameter form, a Derived one included, are the first
    # count flow's count.
    removals(r) = CR.Flow(:S => 0, r; form = CR.Truncate())
    removed(r) = Recurrence(
        g; modifiers = (CR.Depletion(N, CR.Hazard(), removals(r)),)
    )(R; history = h)
    @test removed(3.0) ≈ naive(R, 0.0, 3.0)
    @test removed(2 * Derived(identity, 1.5)) ≈ naive(R, 0.0, 3.0)
    @test ReferenceAD.derivative(r -> sum(removed(r)), 3.0) ≈
        ReferenceAD.derivative(r -> sum(naive(R, 0.0, r)), 3.0)
end

@testitem "Depletion flows: pullbacks against a local Jacobian" setup = [ModifierChecks] begin
    using ComposableRecurrences
    using ComposableRecurrences: Derived
    CR = ComposableRecurrences
    (; check_pullback) = ModifierChecks
    flatten = ModifierChecks.flat_pool
    # Each builder reads its parameters in the order `flat_pool` gives the
    # pool's mirror: N, heterogeneity, the protected pool's start, its
    # weight, then the flows' parameters in order. `a` is the count each
    # flow set carries and `α` the heterogeneity.
    flow_sets = (
        # Waning, a share leaving the protected pool and a count into it.
        (
            x -> CR.Depletion(
                PerStratum(x[1:2]),
                CR.Hazard(x[3]; weights = (S = 1, V = PerStratum(x[5:6]))),
                CR.Flow(1 => 2, x[7]; form = CR.Truncate()),
                CR.Flow(2 => 1, PerStratum(x[8:9])),
                CR.Flow(2 => 0, TimeVarying(x[10:11]); form = CR.Share());
                pools = (S = nothing, V = x[4])
            ),
            (a, α) -> [
                100.0, 80.0, α, 0.0, 0.3, 0.5, a, 0.1, 1.0e-9, 0.0, 0.05,
            ],
        ),
        # A rate out of the pool, waning and a count into the protected pool.
        (
            x -> CR.Depletion(
                PerStratum(x[1:2]), CR.Hazard(
                    x[3]; weights = (S = 1, V = x[5])
                ),
                CR.Flow(1 => 0, x[6]),
                CR.Flow(2 => 1, x[7]),
                CR.Flow(1 => 2, x[8]; form = CR.Truncate());
                pools = (S = nothing, V = x[4])
            ),
            (a, α) -> [100.0, 80.0, α, 0.0, 0.3, 0.02, 0.1, a],
        ),
        # Removals alone, and a single count out of the system.
        (
            x -> CR.Depletion(
                x[1], CR.Hazard(x[2]; weights = (S = 1, V = x[4])),
                CR.Flow(:S => :V, x[5]; form = CR.Truncate());
                pools = (S = nothing, V = x[3])
            ),
            (a, α) -> [100.0, α, 0.0, 0.3, a],
        ),
        (
            x -> CR.Depletion(
                x[1], CR.Hazard(x[2]; weights = (S = 1, V = x[4])),
                CR.Flow(1 => 0, x[5]; form = CR.Truncate());
                pools = (S = nothing, V = x[3])
            ),
            (a, α) -> [100.0, α, 0.0, 0.3, a],
        ),
        # Counts whose demands are `Derived`: a map with closed-form
        # partials, one with a local derivative, and one without floats.
        (
            x -> CR.Depletion(
                x[1], CR.Hazard(x[2]; weights = (S = 1, V = x[4])),
                CR.Flow(
                    :S => :V,
                    Derived(*, x[5], TimeVarying(x[6:7])); form = CR.Truncate()
                ),
                CR.Flow(
                    :V => 0,
                    Derived(
                        (b, c) -> b * exp(c), x[8], x[9]
                    ); form = CR.Truncate()
                ),
                CR.Flow(:S => 0, Derived(identity, 1); form = CR.Truncate());
                pools = (S = nothing, V = x[3])
            ),
            (a, α) -> [100.0, α, 0.0, 0.3, a, 1.0, 0.5, 2.0, 0.1],
        ),
    )
    # Pools full, and one stratum's pools empty so the draw comes from the
    # pool alone; counts that are taken whole, capped and negative. At an
    # empty pool the exponent's derivative holds `log(0)`, so it is one
    # there.
    pools = (
        ([60.0, 50.0, 20.0, 10.0], (1.0, 1.4)), (
            [0.0, 50.0, 0.0, 10.0], (1.0,),
        ),
    )
    for (build, θ) in flow_sets, (s, αs) in pools, α in αs, a in (
                2.0, 70.0, -3.0,
            )
        c = check_pullback(build, θ(a, α), [3.0, 1.5], s, 2; flatten)
        @test c.v && c.s && c.θ
    end
    # A rate and a count out of the one pool, pointwise.
    pointwise(x) = CR.Depletion(
        x[1], CR.Hazard(x[2]), CR.Flow(1 => 0, x[3]),
        CR.Flow(1 => 0, x[4]; form = CR.Truncate())
    )
    for (s, αs) in (([60.0, 50.0], (1.0, 1.2)), ([0.0, 50.0], (1.0,))), α in αs,
            a in (2.0, 70.0, -3.0)
        c = check_pullback(
            pointwise, [100.0, α, 0.05, a], [3.0, 1.5], s, 1; flatten
        )
        @test c.v && c.s && c.θ
    end
end

@testitem "Depletion flows: check their options" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    @test_throws (
        "Flow(2 => 1) names pool 2, but the pools are (:S,)"
    ) CR.Depletion(
        100.0, CR.Hazard(), CR.Flow(2 => 1, 0.1)
    )
    @test_throws "0.1 is not a draw or a Flow" CR.Depletion(
        100.0, CR.Hazard(), 0.1
    )
    @test_throws "the parts of a Depletion are given one by one" CR.Depletion(
        100.0, CR.Hazard(), (CR.Flow(:S => 0, 0.1),)
    )
    # A vector of flows splats into the pieces.
    @test CR.Depletion(100.0, CR.Hazard(), [CR.Flow(:S => 0, 0.1)]...).pieces ==
        CR.Depletion(100.0, CR.Hazard(), CR.Flow(:S => 0, 0.1)).pieces
    @test_throws ArgumentError CR.Depletion(
        100.0, CR.Hazard(), CR.Flow(:S => 0, [1.0, 2.0]; form = CR.Truncate())
    )
    d = CR.Depletion(
        100.0, CR.Hazard(), CR.Flow(1 => 0, PerStratum([0.1, 0.2, 0.3]))
    )
    r = Recurrence([0.5]; modifiers = (d,))
    @test_throws "demand of Flow(1 => 0) has 3 strata, expected 2" r(
        ones(2, 3); history = ones(2, 1)
    )
end

@testitem "Depletion flows: resume, Float32 and inference" begin
    using ComposableRecurrences, Test
    CR = ComposableRecurrences
    g, h = [0.3, 0.5, 0.2], [5.0]
    R = fill(2.0, 12)
    ω = TimeVarying(collect(range(0.0, 0.2; length = 12)))
    d = CR.Depletion(
        500.0, CR.Hazard(; weights = (S = 1, V = 0.3)),
        CR.Flow(
            :S => :V, 3.0; form = CR.Truncate()
        ), CR.Flow(2 => 1, ω); pools = (:S, :V)
    )
    r = Recurrence(g; modifiers = (d,))
    y = r(R; history = h)
    y1, st = r(R[1:5]; history = h, record = CR.Resume())
    @test vcat(y1, r(R; state = st)) ≈ y
    # Inside a function the pool names are constants, so the `Depletion`
    # infers.
    build() = ComposableRecurrences.Depletion(
        500.0, ComposableRecurrences.Hazard(; weights = (S = 1, V = 0.3)),
        ComposableRecurrences.Flow(:V => :S, 0.1); pools = (:S, :V)
    )
    @inferred build()
    @inferred CR._block_step(d, (2.0,), (400.0, 50.0), 3, 1)
    # Float32 throughout gives the Float64 values in Float32.
    d32 = CR.Depletion(
        500.0f0, CR.Hazard(1.0f0; weights = (S = 1, V = 0.3f0)),
        CR.Flow(:S => :V, 3.0f0; form = CR.Truncate()),
        CR.Flow(2 => 1, TimeVarying(Float32.(ω.x))); pools = (:S, :V)
    )
    y32 = Recurrence(Float32.(g); modifiers = (d32,))(
        Float32.(R); history = Float32.(h)
    )
    @test y32 isa Vector{Float32}
    @test y32 ≈ y rtol = 1.0e-5
end

@testitem "Depletion flows: more than 32 flows" setup = [AdjointCheck] begin
    using ComposableRecurrences, Test
    # Two linked pools among 40, the rest joined by rate, share and count
    # flows that move nothing, run as the two pools alone; the step infers
    # and neither pass allocates per step.
    P, T = 40, 12
    names = Tuple(Symbol(:p, i) for i in 1:P)
    form(i) = i == 35 ? CR.Share() : i == 36 ? CR.Truncate() : nothing
    function link(i)
        f = form(i)
        e = names[i] => names[i + 1]
        return f === nothing ? CR.Flow(e, 0.0) : CR.Flow(e, 0.0; form = f)
    end
    rest = Tuple(link(i) for i in 3:(P - 1))
    many = CR.Depletion(
        CR.Flow(:p1 => :p2, 0.1), CR.Flow(:p2 => 0, 0.2), rest...; pools = names
    )
    two = CR.Depletion(
        CR.Flow(:p1 => :p2, 0.1), CR.Flow(:p2 => 0, 0.2); pools = (:p1, :p2)
    )
    g = [0.5, 0.3]
    R = [1.0 + 0.1 * sin(k + t) for k in 1:P, t in 1:T]
    h = [1.0 + 0.1 * k for k in 1:P, _ in 1:2]
    r = Recurrence(g; modifiers = (many,))
    fs = only(many.pieces)
    @test CR._group_leaves_each(fs, nothing, 1, 0.0, Val(P)) ===
        ntuple(i -> CR._group_leaves(fs, i, nothing, 1, 0.0), P)
    y = @inferred r(R; history = h)
    @test y[1:2, :] ≈ Recurrence(g; modifiers = (two,))(
        R[1:2, :]; history = h[1:2, :]
    )
    # A call over four times the steps allocates as often, forward and back.
    long = repeat(R, 1, 4)
    r(long; history = h)
    @test (@allocations r(R; history = h)) == (
        @allocations r(long; history = h)
    )
    function back_allocations(x)
        xs = (r, recargs(x, nothing, h)...)
        y, cache = CR._run_forward(xs...)
        ms = zero_mirror(xs)
        grads = (; piece = first(ms), y = one.(y), args = Base.tail(ms))
        return @allocations CR._run_pullback!(grads, r, cache)
    end
    back_allocations(R)
    back_allocations(long)
    @test back_allocations(R) == back_allocations(long)
    @test pullback_matches(r, recargs(R, nothing, h)...)
end

@testitem "Depletion flows: tuple folds and their loops agree" begin
    using ComposableRecurrences, Test
    CR = ComposableRecurrences
    # The unrolled folds and the loops taken for a tuple of unknown length
    # give the same results over entries of mixed types.
    xs = (1, 2.5, 3.0f0, 4)
    op(acc, x, k) = acc + k * x
    @test CR._tuple_fold(op, 0.0, xs) == CR._fold_loop(op, 0.0, xs) == 31.0
    step(s, x, k) = (s + x * k, s + x)
    @test CR._tuple_scan(step, 0, xs) == CR._scan_loop(step, 0, xs)
    @test CR._tuple_scan(step, 0, xs) == (1, 6.0, 12.5, 22.5)
    fwd(s, x, k) = (s + x, s)
    back(b, x, kept, k) = 2b + kept * k
    @test CR._tuple_forward_back(fwd, back, 0, 0.0, xs) ==
        CR._forward_back_loop(fwd, back, 0, 0.0, xs)
    @test CR._tuple_forward_back(fwd, back, 0, 0.0, xs) == 254.0
    @test CR._fold_loop(op, 1, ()) == CR._tuple_fold(op, 1, ()) == 1
    @test CR._scan_loop(step, 0, ()) == CR._tuple_scan(step, 0, ()) == ()
end

@testitem "Depletion flows: ends in the type" begin
    using ComposableRecurrences, Test
    using ComposableRecurrences: ConstructionBase
    CR = ComposableRecurrences
    # A flow's ends are its type's, and placing it reads its positions from
    # them, so the step's selects at a pool index fold.
    f = CR.Flow(:V => :S, 0.1)
    @test (CR._from(f), CR._to(f)) === (:V, :S)
    d = CR.Depletion(
        500.0, CR.Hazard(), f, CR.Flow(:S => 0, 0.2); pools = (:S, :V)
    )
    p = d.pieces[2]
    @test map(CR._from, p) === (2, 1)
    @test map(CR._to, p) === (1, 0)
    @test (p[1].from, p[1].to) === (2, 1)
    # Positions given as numbers are checked against the pools.
    @test map(
        CR._from, CR.Depletion(CR.Flow(2 => 1, 0.1); pools = (:S, :V)).pieces[1]
    ) === (2,)
    @test_throws "names pool 3" CR.Depletion(
        CR.Flow(3 => 1, 0.1); pools = (:S, :V)
    )
    @test_throws "names pool :W" CR.Depletion(
        CR.Flow(:W => :S, 0.1); pools = (:S, :V)
    )
    # A rebuild from the fields, as a local derivative makes, keeps them.
    q = ConstructionBase.constructorof(typeof(p[1]))(2, 1, 0.3, p[1].form)
    @test typeof(q) == typeof(p[1]) && q.demand == 0.3
    # Moving the ends means a new flow: a rebuild to valid but different
    # ends throws, so the rebuild's type is the flow's.
    @test_throws "keeps its ends" ConstructionBase.setproperties(
        f, (; from = :W)
    )
    @test_throws "keeps its ends" ConstructionBase.setproperties(
        p[1], (; to = 0)
    )
    # The placed type infers from the flow's type, wherever the flow was
    # built, and so does a call of a recurrence holding it.
    # Imported by name: a global alias of the module would not infer.
    using ComposableRecurrences: Depletion, Flow, Hazard
    place(f) = Depletion(
        500.0, Hazard(), f, Flow(:S => 0, 0.2); pools = (:S, :V)
    )
    @test (@inferred place(f)) isa CR.Depletion
    rec = Recurrence([0.5]; modifiers = (place(f),))
    @test (@inferred rec(fill(2.0, 6); history = [5.0])) isa Vector{Float64}
    # Ends known only at run time still build and run the same.
    ends = (:V, :S)
    g = CR.Flow(ends[1] => ends[2], 0.1)
    r(f) = Recurrence(
        [0.5]; modifiers = (
            CR.Depletion(500.0, CR.Hazard(), f; pools = (:S, :V)),
        )
    )
    @test r(g)(fill(2.0, 6); history = [5.0]) == r(f)(
        fill(2.0, 6); history = [5.0]
    )
end

@testitem "Depletion flows: the rule records no state flows never read" setup = [AdjointCheck] begin
    using ComposableRecurrences, Test
    # Flows alone act on the values, so the forward pass keeps only the
    # starting state; a draw reads its pool, so it keeps one per step.
    flows = CR.Depletion(
        CR.Flow(:u => :c, 0.3; form = CR.Share()),
        CR.Flow(0 => :u, TimeVarying(fill(1.0, 8)); form = CR.Truncate());
        pools = (:u, :c)
    )
    R = [1.0 + 0.1 * sin(k + t) for k in 1:2, t in 1:8]
    h = [2.0 1.0; 3.0 1.5]
    for (m, kept) in ((flows, false), (CR.Depletion(50.0), true))
        r = Recurrence([0.6, 0.3]; modifiers = (m,))
        _, cache = CR._run_forward(r, recargs(R, nothing, h)...)
        # A guard on the memory saved: a matrix is a record per step.
        S = only(cache.rec).S
        @test (S isa AbstractMatrix) == kept
        @test pullback_matches(r, recargs(R, nothing, h)...)
        # The trace reads the recorded state too.
        @test pullback_matches(CR._WithTrace(r), recargs(R, nothing, h)...)
    end
end

@testitem "Depletion flows: named flows name the trace's rows" begin
    using ComposableRecurrences, Test
    CR = ComposableRecurrences
    # Two groups of two pools: unconfirmed patients confirmed at a share,
    # and confirmed patients leaving at a share.
    function flows(a, b; named = true)
        n = named ? (:confirm, :leave) : (nothing, nothing)
        return CR.Depletion(
            CR.Flow(:u => :c, a; form = CR.Share(), name = n[1]),
            CR.Flow(:c => 0, b; form = CR.Share(), name = n[2]);
            pools = (:u, :c)
        )
    end
    h = [6.0; 2.0; 10.0; 4.0;;]
    named, plain = flows(0.5, 0.25), flows(0.5, 0.25; named = false)
    @test CR.trace_rows(named, 4) == (confirm = 2, leave = 2)
    @test CR.trace_rows(plain, 4) === nothing
    run(d) = Recurrence([true]; modifiers = (; d))(;
        history = h, stop = 3, record = CR.Trace()
    )
    out, ref = run(named), run(plain)
    # Each flow's amounts, a row per group, are the plain trace's rows.
    m = ref.trace.d
    @test out.trace.d isa NamedTuple
    @test out.trace.d.confirm == m[1:2, :]
    @test out.trace.d.leave == m[3:4, :]
    @test out.y == ref.y
    # The name is part of the type, so a model built per draw infers.
    function per_draw(a, b)
        M = ComposableRecurrences
        return M.Depletion(
            M.Flow(:u => :c, a; form = M.Share(), name = :confirm),
            M.Flow(:c => 0, b; form = M.Share(), name = :leave);
            pools = (:u, :c)
        )
    end
    @test (@inferred per_draw(0.4, 0.2)) isa CR.Depletion
    f = CR.Flow(:u => 0, 0.2; form = CR.Share(), name = :out)
    g = CR.constructorof(typeof(f))(f.from, f.to, 0.3, f.form)
    @test CR._flow_name(g) === :out
    @test_throws "a flow's name is a Symbol" CR.Flow(:u => 0, 0.2; name = "out")
    mixed = CR.Depletion(
        f, CR.Flow(:c => 0, 0.1; form = CR.Share()); pools = (:u, :c)
    )
    @test CR.trace_rows(mixed, 4) === nothing
    @test_throws "different names" CR.Depletion(
        f, CR.Flow(:c => 0, 0.1; form = CR.Share(), name = :out);
        pools = (:u, :c)
    )
    # A name repeats across a draw only in error.
    @test_throws "different names" CR.Depletion(
        10.0, f, CR.Hazard(), CR.Flow(
            :c => 0, 0.1; form = CR.Share(), name = :out
        );
        pools = (:u, :c)
    )
end
