# The blockwise modifier role: the default vector step and pullback loop a
# group step, `nstate` follows the blocks, and a depletion with a protected
# pool is blockwise.

@testmodule BlockChecks begin
    using ComposableRecurrences
    const CR = ComposableRecurrences

    # Two compartments per group: a share `a` of the first moves to the
    # second, and the state keeps what moved. Written with its own pullback.
    struct Move{A}
        a::A
    end
    CR.blocks(::Move) = (2, 1)
    function CR.step(::Move, θ, v, s)
        x = θ.a * v[1]
        return (v[1] - x, v[2] + x), (x,)
    end
    CR.init(::Move, θ, history) = 0
    function CR.step_pullback(::Move, θ, v, s, v̄′, s̄′)
        c = v̄′[2] + s̄′[1] - v̄′[1]
        return (v̄′[1] + θ.a * c, v̄′[2]), (zero(c),), (; a = c * v[1])
    end

    # The same step as a pure step, without a pullback.
    struct MovePlain{A}
        a::A
    end
    CR.blocks(::MovePlain) = (2, 1)
    function CR.step(::MovePlain, θ, v, s)
        x = θ.a * v[1]
        return (v[1] - x, v[2] + x), (x,)
    end
    CR.init(::MovePlain, θ, history) = 0

    # A renewal over `G` groups of two compartments with the move written
    # out.
    function naive(g, R, h, a)
        S, T = size(R)
        G = S ÷ 2
        L = length(g)
        Tp = promote_type(eltype(R), eltype(h), typeof(a(1, 1)))
        Y = zeros(Tp, S, L + T)
        Y[:, 1:L] .= h
        for t in 1:T
            v = [
                R[k, t] * sum(g[i] * Y[k, L + t - i] for i in 1:L) for k in 1:S
            ]
            for j in 1:G
                x = a(j, t) * v[j]
                v[j] -= x
                v[G + j] += x
            end
            Y[:, L + t] .= v
        end
        return Y[:, (L + 1):end]
    end
end

@testitem "Blocks: a user modifier against a naive loop" setup = [ReferenceAD, BlockChecks] begin
    using ComposableRecurrences, ForwardDiff
    CR = ComposableRecurrences
    (; Move, MovePlain, naive) = BlockChecks
    g = [0.5, 0.3, 0.2]
    R = [1.0 + 0.1 * sin(k + t) for k in 1:6, t in 1:8]
    h = [1.0 + 0.2 * k * l for k in 1:6, l in 1:3]
    W = reshape(range(0.2, 1.4; length = 48), 6, 8)
    for M in (Move, MovePlain)
        run(θ, R) = Recurrence(g; modifiers = (M(PerStratum(θ)),))(
            R; history = h
        )
        ref(θ, R) = naive(g, R, h, (j, t) -> θ[j])
        θ = [0.1, 0.3, 0.5]
        @test run(θ, R) ≈ ref(θ, R)
        @test ReferenceAD.gradient(θ -> sum(W .* run(θ, R)), θ) ≈
            ReferenceAD.gradient(θ -> sum(W .* ref(θ, R)), θ)
        @test ReferenceAD.gradient(R -> sum(W .* run(θ, R)), R) ≈
            ReferenceAD.gradient(R -> sum(W .* ref(θ, R)), R)
        @test CR.nstate(M(0.1), 6) == 3
        @test !CR.ispointwise(M(0.1))
    end
    @test CR.uses_adjoint(Recurrence(g; modifiers = (Move(0.1),)), CR.Run())
    @test CR.uses_adjoint(
        Recurrence(g; modifiers = (MovePlain(0.1),)), CR.Run()
    )
    # The state keeps what moved at the last step.
    moved = Recurrence([1.0]; modifiers = (Move(0.25),))
    _, st = moved(; history = [4.0, 0.0][:, :], stop = 1, record = CR.Resume())
    @test only(st.states) == [1.0]
    r = Recurrence(g; modifiers = (Move(0.1),))
    @test_throws "needs a multiple of 2 strata, got 3" r(
        ones(3, 4); history = ones(3, 3)
    )
end

@testitem "Blocks: group pullbacks against a local Jacobian" setup = [BlockChecks, ModifierChecks] begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    (; Move) = BlockChecks
    (; check_pullback) = ModifierChecks
    mirror(m) = (; a = (; x = zero(m.a.x)))
    flat(m̄) = m̄.a.x
    c = check_pullback(
        θ -> Move(PerStratum(θ)), [0.1, 0.3, 0.5], [
            2.0, 1.0, 3.0, 0.5, 0.2, 0.1,
        ],
        [0.3, 0.2, 0.1], 1; mirror_of = mirror, flatten = flat
    )
    @test c.v
    @test c.s
    @test c.θ
    # A depletion with a protected pool steps each stratum's value and two
    # pools; its group pullback runs through the default loop.
    pmirror(m) = (;
        pools = nothing,
        pieces = (
            (;
                form = (; α = Ref(0.0)), N = (; x = zero(m.pieces[1].N.x)),
                weights = (nothing, (; x = zero(m.pieces[1].weights[2].x))),
                first = nothing, overflow = nothing,
            ),
            ((; demand = Ref(0.0), form = nothing),),
        ),
    )
    pflat(m̄) = vcat(
        m̄.pieces[1].N.x, m̄.pieces[1].form.α[], only(m̄.pieces[2]).demand[],
        m̄.pieces[1].weights[2].x
    )
    build(θ) = CR.Depletion(
        PerStratum(θ[1:2]),
        CR.Hazard(θ[3]; weights = (S = 1, V = PerStratum(θ[5:6]))),
        CR.Flow(1 => 2, θ[4]; form = CR.Truncate()); pools = (:S, :V)
    )
    for removals in (2.0, 70.0, -1.0), heterogeneity in (1.0, 1.4)
        pc = check_pullback(
            build, [100.0, 80.0, heterogeneity, removals, 0.3, 0.5], [3.0, 1.5],
            [60.0, 50.0, 20.0, 10.0], 1; mirror_of = pmirror, flatten = pflat
        )
        @test pc.v
        @test pc.s
        @test pc.θ
    end
end

@testitem "Blocks: a pure group step without a pullback is differentiated locally" setup = [
    AdjointCheck, BlockChecks,
] begin
    using ComposableRecurrences, ForwardDiff
    (; Move, MovePlain) = BlockChecks
    flat(x) = collect(Iterators.flatten(x))
    # One group's local derivative matches the hand pullback, with a scalar
    # parameter and with the entry of a per-stratum one at the group.
    for (a, mirror) in (
            (0.3, () -> (; a = Ref(0.0))),
            (PerStratum([0.1, 0.3, 0.5]), () -> (; a = (; x = zeros(3)))),
        )
        m̄h, m̄l = mirror(), mirror()
        gh = (; piece = m̄h, v = (0.7, -0.2), s = (0.4,))
        gl = (; piece = m̄l, v = (0.7, -0.2), s = (0.4,))
        args = ((2.0, 1.0), (0.5,), 4, 2)
        @test flat(CR._block_back(gl, MovePlain(a), args...)) ≈
            flat(CR._block_back(gh, Move(a), args...))
        @test m̄l.a isa Ref ? m̄l.a[] ≈ m̄h.a[] : m̄l.a.x ≈ m̄h.a.x
        # Without a parameter cotangent to fill, only the values' are given.
        g0 = (; piece = nothing, v = (0.7, -0.2), s = (0.4,))
        @test flat(CR._block_back(g0, MovePlain(a), args...)) ≈
            flat(CR._block_back(gh, Move(a), args...))
    end
    @test CR._modifier_adjoint(
        MovePlain(PerStratum([0.1, 0.3, 0.5]))
    ) === :pullback
    g = [0.5, 0.3, 0.2]
    R = [1.0 + 0.1 * sin(k + t) for k in 1:6, t in 1:8]
    h = [1.0 + 0.2 * k * l for k in 1:6, l in 1:3]
    op = Recurrence(g; modifiers = (MovePlain(PerStratum([0.1, 0.3, 0.5])),))
    @test pullback_matches(op, recargs(R, nothing, h)...)
    # A group step that holds floats in a field that is not a parameter is
    # out of the local derivative's reach, so it takes plain AD, and the
    # operator says so.
    struct MoveIndexed{A}
        a::A
    end
    CR.blocks(::MoveIndexed) = (2, 1)
    function CR.step(::MoveIndexed, θ, v, s)
        return CR.step(Move(θ.a[1]), (; a = θ.a[1]), v, s)
    end
    CR.init(::MoveIndexed, θ, history) = 0
    empty!(CR._PLAIN_NOTED)
    why = r"MoveIndexed holds floats in a field that is not a parameter"
    op = @test_logs (:debug, why) min_level = Base.CoreLogging.Debug Recurrence(
        g; modifiers = (MoveIndexed([0.1, 0.3, 0.5]),)
    )
    @test !CR.uses_adjoint(op, CR.Run())
    # A depletion's group step keeps its own pullback.
    d = CR.Depletion(
        100.0, CR.Hazard(; weights = (S = 1, V = 0.3)),
        CR.Flow(1 => 2, 1.0; form = CR.Truncate()); pools = (:S, :V)
    )
    @test CR._modifier_adjoint(d) === :pullback
    # A blockwise depletion whose form holds floats out of the local
    # derivative's reach takes plain AD.
    struct IndexedShare{W}
        w::W
    end
    function CR.step(::IndexedShare, θ, v, s)
        y = min(v * θ.w[1], s)
        return y, s - y
    end
    dd = CR.Depletion(
        10.0, CR.Flow(:O => 0, 0.1; form = CR.Share()),
        IndexedShare([0.5, 0.4]); pools = (O = 0.0,)
    )
    @test CR._blocks(dd) !== nothing
    @test !CR.uses_adjoint(dd, CR.Step())
    @test CR._modifier_adjoint(dd) === :none
    @test !CR.uses_adjoint(Recurrence([0.5, 0.3]; modifiers = (dd,)), CR.Run())
end

@testitem "Blocks: a protected pool is blockwise" begin
    using ComposableRecurrences, Interfaces
    CR = ComposableRecurrences
    d = CR.Depletion(
        100.0, CR.Hazard(; weights = (S = 1, V = 0.3)),
        CR.Flow(1 => 2, 1.0; form = CR.Truncate()); pools = (:S, :V)
    )
    @test CR.blocks(d) == (1, 2)
    @test CR.blocks(CR.Depletion(100.0)) === (1, 1)
    @test CR._blocks(CR.Depletion(100.0)) === nothing
    @test CR.nstate(d, 3) == 6
    @test !CR.ispointwise(d)
    obj = Interfaces.Arguments(;
        piece = d, role = CR.Step(), args = (
            [2.0, 3.0], [80.0, 60.0, 10.0, 5.0], 2,
        )
    )
    init = Interfaces.Arguments(;
        piece = d, role = CR.Init(), args = (zeros(4), ones(2, 3))
    )
    blockwise = CR.PieceInterface{(:nstate,)}
    @test Interfaces.test(blockwise, typeof(d), (obj, init); show = false)
    # A depletion is pointwise unless its pools make it blockwise.
    @test CR.ispointwise(
        CR.Depletion(
            100.0, CR.Hazard(), CR.Flow(:S => 0, 1.0; form = CR.Truncate())
        )
    )
end

@testitem "Blocks: a protected pool runs one stratum in the series step" tags = [:threads] setup = [
    AdjointCheck,
] begin
    using ComposableRecurrences, LinearAlgebra, JLArrays
    using Base.ScopedValues: with
    pools(N) = CR.Depletion(
        N, CR.Hazard(; weights = (S = 1, V = 0.3)),
        CR.Flow(:S => :V, 2.0; form = CR.Truncate()), CR.Flow(:V => :S, 0.05);
        pools = (:S, :V)
    )
    g = [0.3, 0.4, 0.2]
    for S in (1, 3)
        d = pools(CR.PerStratum(fill(500.0, S)))
        r = Recurrence(g; modifiers = (d,))
        H = zeros(4, S)
        # Each group is one stratum, so on the host one stratum runs on its
        # own, but not several, nor when the run writes the pools' trace. On
        # a device buffer any number does, as one kernel for the run.
        @test CR._independent(I, g, r.modifiers, nothing, H) == (S == 1)
        sinks = CR._sinks(
            Val(:trace), H, Float64, r.modifiers, (zeros(2S),), S, 5
        )
        @test !CR._independent(I, g, r.modifiers, sinks, H)
        @test CR._series_ok(d, nothing, JLArray(H))
        # The records a rule's forward run keeps take the series step too.
        rec = (CR._records(H, Float64, d, zeros(2S), S, 5),)
        @test CR._independent(I, g, r.modifiers, rec, H) == (S == 1)
        R = [1.3 + 0.1 * sin(k + t) for k in 1:S, t in 1:30]
        h = ones(S, 3)
        # A dense identity coupling takes the coupled step on the same values.
        rc = Recurrence(g; coupling = Matrix(1.0I, S, S), modifiers = (d,))
        @test r(R; history = h) ≈ rc(R; history = h)
        y, tr = r(R; history = h, record = CR.Trace())
        yc, trc = rc(R; history = h, record = CR.Trace())
        @test first(tr) ≈ first(trc)
        @test pullback_matches(r, recargs(R, nothing, h)...)
        # Strata split across tasks add into their own pool cotangents.
        with(CR.EXECUTOR => CR.Threaded(; min_work = 0, ntasks = S)) do
            @test r(R; history = h) ≈ rc(R; history = h)
            @test pullback_matches(r, recargs(R, nothing, h)...)
        end
    end
    # One series, as a vector.
    r = Recurrence(g; modifiers = (pools(500.0),))
    R = [1.3 + 0.1 * sin(t) for t in 1:30]
    @test r(R; history = ones(3)) ≈ vec(
        r(reshape(R, 1, :); history = ones(1, 3))
    )
    @test pullback_matches(r, recargs(R, nothing, ones(3))...)
end

@testitem "Blocks: one group of several strata runs in the series step" tags = [:threads] setup = [
    AdjointCheck, BlockChecks,
] begin
    using ComposableRecurrences, LinearAlgebra, JLArrays
    using Base.ScopedValues: with
    g = [0.3, 0.4, 0.2]
    floor_ = CR.Transform(clamp, 0.0, Inf)
    # Shares, a count from outside, a split and a hazard between three pools.
    flows(G) = CR.Depletion(
        CR.Flow(
            :u => :c, CR.TimeVarying([0.1 + 0.05 * sin(t) for t in 1:30]);
            form = CR.Share()
        ),
        CR.Flow(0 => :u, CR.PerStratum(fill(2.0, G)); form = CR.Truncate()),
        CR.Flow((:u, :c) => 0, 1.5; form = CR.Split()),
        CR.Flow(:b => 0, 0.2);
        pools = (:u, :c, :b)
    )
    move = BlockChecks.MovePlain(0.3)
    cases = (
        (G -> (flows(G),), 3), (G -> (flows(G), floor_), 3),
        (G -> (floor_, flows(G)), 3), (G -> (move,), 2),
        (G -> (floor_, move, floor_), 2),
    )
    for (modifiers, n) in cases, G in (1, 2)
        S = n * G
        ms = modifiers(G)
        r = Recurrence(g; modifiers = ms)
        H = zeros(4, S)
        # On the host one group steps on its own, and several take the
        # vector step, as a traced run does; on a device any number steps
        # on its own.
        @test CR._independent(I, g, ms, nothing, H) == (G == 1)
        @test CR._independent(I, g, ms, nothing, JLArray(H))
        states = map(m -> zeros(CR.nstate(m, S)), ms)
        sinks = CR._sinks(Val(:trace), H, Float64, ms, states, S, 5)
        @test !CR._independent(I, g, ms, sinks, H)
        rec = map((m, s) -> CR._records(H, Float64, m, s, S, 5), ms, states)
        @test CR._independent(I, g, ms, rec, H) == (G == 1)
        R = [1.3 + 0.1 * sin(k + t) for k in 1:S, t in 1:30]
        h = [1.0 + 0.2 * cos(k + i) for k in 1:S, i in 1:3]
        # A dense identity coupling takes the coupled step on the same values.
        rc = Recurrence(g; coupling = Matrix(1.0I, S, S), modifiers = ms)
        @test r(R; history = h) ≈ rc(R; history = h)
        st = r(R; history = h, record = CR.Resume()).state
        stc = rc(R; history = h, record = CR.Resume()).state
        @test all(map(≈, st.states, stc.states))
        # A plain call of one group fills a strata × time buffer that becomes
        # the output; the rule's forward run keeps a time × strata one. The
        # two agree exactly.
        @test r(R; history = h) == first(
            CR._run_forward(r, recargs(R, nothing, h)...)
        )
        @test CR._strata_major(
            Float64, CR.Serial(), r, R, nothing, h, nothing, 3, S
        ) ==
            (G == 1)
        @test pullback_matches(r, recargs(R, nothing, h)...)
        @test pullback_matches(r, recargs(R, 0.2, h; start = 3)...)
        with(CR.EXECUTOR => CR.Threaded(; min_work = 0, ntasks = 2)) do
            @test r(R; history = h) ≈ rc(R; history = h)
            @test pullback_matches(r, recargs(R, nothing, h)...)
        end
    end
    # Blockwise modifiers whose groups differ in size share no unit.
    mixed = (flows(2), move)
    @test !CR._independent(I, g, mixed, nothing, zeros(4, 6))
    @test !CR._independent(I, g, mixed, nothing, JLArray(zeros(4, 6)))
    # The series step of one group allocates nothing per step.
    r = Recurrence(g; modifiers = (flows(1), floor_))
    R = [1.3 + 0.1 * sin(k + t) for k in 1:3, t in 1:30]
    h = ones(3, 3)
    r(R; history = h)
    short = @allocated r(view(R, :, 1:10); history = h)
    @test @allocated(r(R; history = h)) - short < 3 * 20 * 8 * 3
end

@testitem "Blocks: shapes, resume and mixed modifiers" setup = [AdjointCheck, BlockChecks] begin
    using ComposableRecurrences
    (; Move) = BlockChecks
    # No state: two compartments swap a share each step.
    struct Swap{A}
        a::A
    end
    CR.blocks(::Swap) = (2, 0)
    function CR.step(::Swap, θ, v, s)
        x = θ.a * (v[1] - v[2])
        return (v[1] - x, v[2] + x), ()
    end
    @test CR.nstate(Swap(0.1), 4) == 0
    swap = Recurrence([1.0]; modifiers = (Swap(0.25),))
    y = swap(; history = [4.0, 1.0, 0.0, 2.0][:, :], stop = 1)
    # Group 1 is entries 1 and 3, group 2 entries 2 and 4.
    @test vec(y) ≈ [4.0 - 1.0, 1.0 + 0.25, 1.0, 2.0 - 0.25]
    # Two values and two state entries per group, with its own pullback.
    struct Keep{A}
        a::A
    end
    CR.blocks(::Keep) = (2, 2)
    function CR.step(::Keep, θ, v, s)
        return (v[1] * θ.a, v[2] + s[1]), (s[1] + v[1], s[2] + 1)
    end
    CR.init(::Keep, θ, history) = 0
    function CR.step_pullback(::Keep, θ, v, s, v̄′, s̄′)
        v̄ = (v̄′[1] * θ.a + s̄′[1], v̄′[2])
        s̄ = (v̄′[2] + s̄′[1], s̄′[2])
        return v̄, s̄, (; a = v̄′[1] * v[1])
    end
    @test CR.uses_adjoint(Keep(0.5), CR.Step())
    @test CR.nstate(Keep(0.5), 6) == 6
    # Resume: a run split in two matches one run, and a wrong state length
    # is named.
    g = [0.5, 0.5]
    R = [1.0 + 0.1 * sin(k + t) for k in 1:4, t in 1:6]
    h = ones(4, 2)
    r = Recurrence(g; modifiers = (Keep(0.9),))
    y = r(R; history = h)
    y1, st = r(R[:, 1:3]; history = h, record = CR.Resume())
    @test hcat(y1, r(R; state = st)) ≈ y
    bad = CR.State(st.history, (zeros(3),), st.t, st.widths)
    @test_throws "expected nstate" r(R; state = bad)
    # Blockwise, pointwise and vector modifiers together: the pullback
    # matches ForwardDiff. The AD workflow checks that the Mooncake rule
    # runs it ("Blocks: blockwise, pointwise and vector modifiers under the
    # rule" in test/ad/adjoints.jl).
    K = [0.0 0.1 0.0 0.0; 0.1 0.0 0.0 0.0; 0.0 0.0 0.0 0.1; 0.0 0.0 0.1 0.0]
    ms = (
        CR.Transform(clamp, 0.0, 50.0), Move(PerStratum([0.2, 0.4])), Keep(0.8),
        CR.Redistribute(K, 0.5),
    )
    @test CR.uses_adjoint(
        Recurrence(
            g; modifiers = (Move(0.1), Keep(0.5), CR.Transform(clamp, 0.0, 1.0))
        ),
        CR.Run()
    )
    @test pullback_matches(
        Recurrence(g; modifiers = ms), recargs(R, nothing, h)...
    )
    # A malformed shape is named.
    struct Odd end
    CR.blocks(::Odd) = (0, 1)
    @test_throws "got (0, 1)" CR.nstate(Odd(), 2)
    # A shape that is not a tuple, such as a `Val`, is named too.
    struct ValShape end
    CR.blocks(::ValShape) = Val((2, 1))
    @test_throws (
        "blocks(m) is nothing or a tuple (nv, ns), got Val{(2, 1)}()"
    ) CR.nstate(
        ValShape(), 2
    )
    @test !CR.ispointwise(ValShape())
    # A declared shape without a `step` has no step to run, and the call
    # says so.
    struct GroupOnly end
    CR.blocks(::GroupOnly) = (1, 1)
    r = Recurrence([1.0]; modifiers = (GroupOnly(),))
    @test_throws "has blocks (1, 1) and no step(m, θ, v, s)" r(
        1.0; history = [1.0], stop = 1
    )
end

@testitem "Blocks: tuple_blocks(m) = true routes (1, 1) through 1-tuple ABI" setup = [ReferenceAD] begin
    using ComposableRecurrences, Interfaces
    const CR = ComposableRecurrences

    struct TupleSmooth{A}
        a::A
    end
    CR.blocks(::TupleSmooth) = (1, 1)
    CR.tuple_blocks(::TupleSmooth) = true
    function CR.init(::TupleSmooth, θ, history)
        history isa Tuple{Any} ||
            error("expected 1-tuple history, got $(typeof(history))")
        return (last(only(history)),)
    end
    function CR.step(::TupleSmooth, θ, v, s)
        v isa Tuple{Any} || error("expected 1-tuple v, got $(typeof(v))")
        s isa Tuple{Any} || error("expected 1-tuple s, got $(typeof(s))")
        s′ = θ.a * only(s) + (1 - θ.a) * only(v)
        return (s′,), (s′,)
    end
    CR.ntrace(::TupleSmooth, S) = 2S
    function CR.trace(::TupleSmooth, θ, v, s, v′, s′)
        v isa Tuple{Any} && s isa Tuple{Any} && v′ isa Tuple{Any} &&
            s′ isa Tuple{Any} || error("expected 1-tuples in trace")
        return (only(s′), only(v) - only(s′))
    end

    m = TupleSmooth(0.4)
    @test CR.blocks(m) === (1, 1)
    @test CR.tuple_blocks(m) === true
    @test CR._blocks(m) === Val((1, 1))
    @test !CR._strata_loop(m)
    @test CR.ispointwise(m)
    @test CR.nstate(m, 3) == 3

    step_obj = Interfaces.Arguments(;
        piece = m, role = CR.Step(), args = ([1.0, 2.0], [0.5, 0.6], 1)
    )
    init_obj = Interfaces.Arguments(;
        piece = m, role = CR.Init(), args = ([0.0, 0.0], [1.0 2.0; 3.0 4.0])
    )
    @test Interfaces.test(
        CR.PieceInterface, typeof(m), (step_obj, init_obj); show = false
    )

    function naive_smooth(g, R, h, a)
        S, T = size(R)
        L = length(g)
        Tp = promote_type(eltype(R), eltype(h), eltype(a))
        Y = zeros(Tp, S, L + T)
        Y[:, 1:L] .= h
        s = Tp.(h[:, end])
        tr = zeros(Tp, 2S, T)
        for t in 1:T
            for k in 1:S
                v = R[k, t] * sum(g[i] * Y[k, L + t - i] for i in 1:L)
                ak = a isa AbstractVector ? a[k] : a
                s′ = ak * s[k] + (1 - ak) * v
                Y[k, L + t] = s′
                tr[k, t] = s′
                tr[S + k, t] = v - s′
                s[k] = s′
            end
        end
        return Y[:, (L + 1):end], tr
    end

    g = [0.6, 0.4]
    R = [1.0 + 0.1 * sin(k + t) for k in 1:3, t in 1:6]
    h = [1.0 + 0.2 * k * l for k in 1:3, l in 1:2]
    a = [0.2, 0.5, 0.8]
    W = reshape(range(0.1, 1.0; length = 18), 3, 6)

    function rec(θ)
        return Recurrence(g; modifiers = (TupleSmooth(PerStratum(θ)),))(
            R; history = h
        )
    end
    ref(θ) = first(naive_smooth(g, R, h, θ))
    @test rec(a) ≈ ref(a)
    @test ReferenceAD.gradient(θ -> sum(W .* rec(θ)), a) ≈
        ReferenceAD.gradient(θ -> sum(W .* ref(θ)), a)

    run_tr = Recurrence(g; modifiers = (TupleSmooth(PerStratum(a)),))(
        R; history = h, record = CR.Trace()
    )
    ref_y, ref_tr = naive_smooth(g, R, h, a)
    @test run_tr.y ≈ ref_y
    @test only(run_tr.trace) ≈ ref_tr
    Wt = reshape(range(0.2, 1.2; length = 36), 6, 6)
    tr_loss(θ) = sum(
        Wt .* only(
            Recurrence(g; modifiers = (TupleSmooth(PerStratum(θ)),))(
                R; history = h, record = CR.Trace()
            ).trace
        )
    )
    ref_tr_loss(θ) = sum(Wt .* last(naive_smooth(g, R, h, θ)))
    @test ReferenceAD.gradient(tr_loss, a) ≈
        ReferenceAD.gradient(ref_tr_loss, a)

    # Single series (1D)
    y1 = Recurrence(g; modifiers = (TupleSmooth(0.3),))(
        vec(R[1, :]); history = vec(h[1, :])
    )
    @test y1 ≈ vec(first(naive_smooth(g, R[1:1, :], h[1:1, :], 0.3)))

    struct BadTupleFlag end
    CR.blocks(::BadTupleFlag) = (1, 1)
    CR.tuple_blocks(::BadTupleFlag) = :yes
    @test_throws "tuple_blocks(m) must be a Bool, got :yes" CR.nstate(
        BadTupleFlag(), 2
    )
end
