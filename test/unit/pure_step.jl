# A modifier written as a pure step: `step`, `init` and the optional
# `step_pullback`. Its forward pass against a hand loop, its rule against
# ForwardDiff with no AD backend, and its checks.

@testmodule PureSteps begin
    using ComposableRecurrences
    const CR = ComposableRecurrences

    # Exponential smoothing of the value, started at the last history value.
    struct Smooth{A}
        a::A
    end
    CR.init(::Smooth, θ, history) = last(history)
    function CR.step(::Smooth, θ, v, s)
        s′ = θ.a * s + (1 - θ.a) * v
        return s′, s′
    end

    # The same with its own pullback.
    struct SmoothHand{A}
        a::A
    end
    CR.init(::SmoothHand, θ, history) = last(history)
    function CR.step(::SmoothHand, θ, v, s)
        s′ = θ.a * s + (1 - θ.a) * v
        return s′, s′
    end
    function CR.step_pullback(::SmoothHand, θ, v, s, v̄′, s̄′)
        ȳ = v̄′ + s̄′
        return (1 - θ.a) * ȳ, θ.a * ȳ, (; a = (s - v) * ȳ)
    end

    # Saturation without a state.
    struct Saturate{K}
        κ::K
    end
    CR.isstateless(::Saturate) = true
    CR.step(::Saturate, θ, v, s) = (v * θ.κ / (θ.κ + v), nothing)

    # A share `a` of the first value of each pair of strata moves to the
    # second, and the state keeps what moved.
    struct Shift{A}
        a::A
    end
    CR.blocks(::Shift) = (2, 1)
    CR.init(::Shift, θ, history) = (θ.a * last(history[1]),)
    function CR.step(::Shift, θ, v, s)
        moved = θ.a * v[1]
        return (v[1] - moved, v[2] + moved), (moved,)
    end

    # Each pair of strata is damped by what the pair has added up so far,
    # which starts at the pair's last history values.
    struct PairDamp{A}
        a::A
    end
    CR.blocks(::PairDamp) = (2, 1)
    function CR.init(::PairDamp, θ, history)
        return (last(history[1]) + θ.a * last(history[2]),)
    end
    function CR.step(::PairDamp, θ, v, s)
        d = 1 + θ.a * s[1]
        return (v[1] / d, v[2] / d), (s[1] + v[1] + v[2],)
    end
    # The same started at one number for every entry of the state.
    struct PairDampFrom{A}
        a::A
    end
    CR.blocks(::PairDampFrom) = (2, 1)
    CR.init(::PairDampFrom, θ, history) = θ.a * first(history[1])
    CR.step(::PairDampFrom, θ, v, s) = CR.step(PairDamp(θ.a), θ, v, s)

    # A hand loop of a recurrence with independent strata and one pointwise
    # modifier, `stepper(k, t, v, s) -> (v′, s′)` from the states `s0`.
    function naive(g, R, h, s0, stepper)
        S, T = size(R)
        L = length(g)
        H = hcat(h, zeros(S, T))
        m = size(h, 2)
        s = copy(s0)
        for t in 1:T, k in 1:S
            v = R[k, t] * sum(g[l] * H[k, m + t - l] for l in 1:L)
            H[k, m + t], s[k] = stepper(k, t, v, s[k])
        end
        return H[:, (m + 1):end]
    end
end

@testitem "Pure step: a pointwise modifier matches a hand loop" setup = [PureSteps] begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    (; Smooth, Saturate, naive) = PureSteps
    g = [0.5, 0.3, 0.2]
    S, T = 3, 8
    R = [1.0 + 0.1 * sin(k + t) for k in 1:S, t in 1:T]
    h = [1.0 + 0.2 * k * l for k in 1:S, l in 1:3]
    smooth(a) = (k, t, v, s) -> (a(k, t) * s + (1 - a(k, t)) * v) .* (1, 1)
    A = [0.2 + 0.05 * k + 0.01 * t for k in 1:S, t in 1:T]
    cases = (
        0.3 => (k, t) -> 0.3,
        PerStratum(A[:, 1]) => (k, t) -> A[k, 1],
        TimeVarying(A[1, :]) => (k, t) -> A[1, t],
        TimeVarying(PerStratum(A)) => (k, t) -> A[k, t],
    )
    for (a, at) in cases
        r = Recurrence(g; modifiers = (Smooth(a),))
        @test r(R; history = h) ≈ naive(g, R, h, h[:, end], smooth(at))
        @test CR.uses_adjoint(r, CR.Run())
    end
    m = Smooth(0.3)
    @test CR.blocks(m) === (1, 1)
    @test CR.ispointwise(m)
    @test CR.nstate(m, 4) == 4
    # A single series, whose history is a vector.
    r = Recurrence(g; modifiers = (Smooth(0.3),))
    @test r(R[1, :]; history = h[1, :]) ≈
        vec(naive(g, R[1:1, :], h[1:1, :], h[1:1, end], smooth((k, t) -> 0.3)))
    # A stateless step gets no state and leaves the state as it was.
    κ = PerStratum([5.0, 6.0, 7.0])
    r = Recurrence(g; modifiers = (Saturate(κ),))
    sat = (k, t, v, s) -> (v * κ.x[k] / (κ.x[k] + v), s)
    @test r(R; history = h) ≈ naive(g, R, h, zeros(S), sat)
    v, s = [1.0, 2.0, 3.0], [9.0, 9.0, 9.0]
    CR._stage!(Saturate(κ), v, s, 1)
    @test s == [9.0, 9.0, 9.0]
    @test v ≈ [5 / 6, 12 / 8, 21 / 10]
    # The step allocates nothing and its result type is inferred.
    θ = (; a = 0.3)
    @test all((@inferred CR.step(m, θ, 1.0, 2.0)) .≈ (1.3, 1.3))
    @test all((@inferred CR._step(m, 1.0, 2.0, 1, 1)) .≈ (1.3, 1.3))
    g1 = (; piece = (; a = Ref(0.0)), v = 1.0, s = 0.5)
    @test (@inferred CR._step_pullback(g1, m, 1.0, 2.0, 1, 1)) isa NTuple{
        2, Float64,
    }
    # `CR` is a non-constant global here, so call through the module.
    function allocations(g, m)
        back(g, m) = ComposableRecurrences._step_pullback(g, m, 1.0, 2.0, 1, 1)
        back(g, m)
        return @allocated back(g, m)
    end
    coverage = Base.JLOptions().code_coverage != 0
    @test allocations(g1, m) == 0 skip = coverage
end

@testitem "Pure step: the rule matches ForwardDiff" setup = [AdjointCheck, PureSteps] begin
    using ComposableRecurrences
    (; Smooth, SmoothHand, Saturate, Shift, PairDamp, PairDampFrom) = PureSteps
    g = [0.5, 0.3, 0.2]
    S, T = 4, 7
    R = [1.0 + 0.1 * sin(k + t) for k in 1:S, t in 1:T]
    h = [1.0 + 0.2 * k * l for k in 1:S, l in 1:3]
    K = [i == j ? 0.7 : 0.1 for i in 1:S, j in 1:S]
    A = [0.2 + 0.05 * k + 0.01 * t for k in 1:S, t in 1:T]
    params = (
        0.3, PerStratum(A[:, 1]), TimeVarying(A[1, :]),
        TimeVarying(PerStratum(A)), 2 * CR.Derived(
            sqrt, PerStratum(A[:, 2] .^ 2)
        ),
    )
    # Independent strata take the series loop, coupled ones the step loop.
    # Each parameter with each modifier, each parameter with each loop and
    # each modifier with each loop, in ten calls: every one compiles afresh.
    steps, couplings = (Smooth, SmoothHand), (I, K)
    for (i, a) in enumerate(params), (j, M) in enumerate(steps)
        coupling = couplings[mod1(i + j, length(couplings))]
        op = Recurrence(g; coupling, modifiers = (M(a),))
        @test CR.uses_adjoint(op, CR.Run())
        @test pullback_matches(op, recargs(R, nothing, h)...)
    end
    for κ in (5.0, PerStratum([5.0, 6.0, 7.0, 8.0])), coupling in (I, K)
        op = Recurrence(g; coupling, modifiers = (Saturate(κ), Smooth(0.4)))
        @test pullback_matches(op, recargs(R, nothing, h)...)
    end
    # A single series, with the history a vector.
    op = Recurrence(g; modifiers = (Smooth(0.3),))
    @test pullback_matches(op, recargs(R[1, :], nothing, h[1, :])...)
    # Groups of two strata, with a parameter per group.
    for a in (0.2, PerStratum([0.1, 0.3])), coupling in (I, K)
        op = Recurrence(g; coupling, modifiers = (Shift(a),))
        @test CR.nstate(Shift(a), S) == 2
        @test CR.uses_adjoint(op, CR.Run())
        @test pullback_matches(op, recargs(R, nothing, h)...)
    end
    # A group's starting state is differentiated in its parameters and in
    # the histories of its strata.
    for M in (PairDamp, PairDampFrom), a in (0.2, PerStratum([0.1, 0.3]))
        op = Recurrence(g; coupling = K, modifiers = (M(a),))
        @test CR.uses_adjoint(op, CR.Run())
        @test pullback_matches(op, recargs(R, nothing, h)...)
    end
    # With a constant history only the parameters take a cotangent, the
    # same one as beside the history's.
    let m = PairDamp(PerStratum([0.1, 0.3])), s̄ = [0.7, -0.4]
        back(h̄) = begin
            ā = zeros(2)
            grads = (; piece = (; a = (; x = ā)), s = s̄, history = h̄)
            CR._init_back!(grads, m, zeros(2), h, 1)
            ā
        end
        @test back(nothing) == back(zero(h))
        @test !iszero(back(nothing))
    end
    # A parameter read from the recurrence's own recent outputs.
    κ = CR.Derived(exp, 0.5 * CR.Recent(2))
    op = Recurrence(g; modifiers = (Saturate(κ),))
    @test CR.uses_adjoint(op, CR.Run())
    @test pullback_matches(op, recargs(R, nothing, h)...)
end

@testitem "Pure step: the interface checks" setup = [PureSteps] begin
    using ComposableRecurrences, Interfaces
    CR = ComposableRecurrences
    (; Smooth, SmoothHand, Saturate, Shift) = PureSteps
    step_ok(m, args) = CR._step_ok(m, CR.Step(), args)
    a = PerStratum([0.2, 0.3])
    @test step_ok(Smooth(a), ([2.0, 3.0], [1.0, 0.5], 1))
    @test step_ok(SmoothHand(a), ([2.0, 3.0], [1.0, 0.5], 1))
    @test step_ok(Saturate(5.0), ([2.0, 3.0], [0.0, 0.0], 1))
    @test step_ok(Shift(0.2), ([2.0, 3.0, 1.0, 4.0], [0.1, 0.2], 1))
    @test CR._pullback_ok(Smooth(a), CR.Step(), ([2.0, 3.0], [1.0, 0.5], 1))
    @test CR._pullback_ok(
        Shift(0.2), CR.Step(), ([2.0, 3.0, 1.0, 4.0], [0.1, 0.2], 1)
    )
    # A `step_pullback` that is wrong, and one that leaves out a parameter
    # the step depends on, fail.
    struct WrongBack{A}
        a::A
    end
    CR.step(::WrongBack, θ, v, s) = (θ.a * v, s)
    CR.init(::WrongBack, θ, history) = 0
    CR.step_pullback(::WrongBack, θ, v, s, v̄′, s̄′) = (
        v̄′, s̄′, (; a = v * v̄′),
    )
    @test !step_ok(WrongBack(0.3), ([2.0], [1.0], 1))
    struct NoParamBack{A}
        a::A
    end
    CR.step(::NoParamBack, θ, v, s) = (θ.a * v, s)
    CR.init(::NoParamBack, θ, history) = 0
    CR.step_pullback(::NoParamBack, θ, v, s, v̄′, s̄′) = (θ.a * v̄′, s̄′, (;))
    @test !step_ok(NoParamBack(0.3), ([2.0], [1.0], 1))
    # A step that reads a float parameter from the modifier instead of `θ`
    # fails: its gradient in that parameter would be silently zero.
    struct ReadsField{A}
        a::A
    end
    CR.step(m::ReadsField, θ, v, s) = (m.a * v, s)
    CR.init(::ReadsField, θ, history) = 0
    @test !step_ok(ReadsField(0.3), ([2.0], [1.0], 1))
    struct ReadsFieldForm{P}
        p::P
    end
    CR.step(f::ReadsFieldForm, θ, v, s) = (min(f.p * v, s), s - min(f.p * v, s))
    @test !step_ok(ReadsFieldForm(0.5), ([2.0], [80.0], 100.0))
    # A type whose constructor refuses the changed parameters cannot be
    # checked for that, so its step passes.
    struct Share{A}
        a::A
        function Share(a)
            0 <= a <= 1 || throw(ArgumentError("a share is between 0 and 1"))
            return new{typeof(a)}(a)
        end
    end
    CR.step(::Share, θ, v, s) = (θ.a * v, s)
    CR.init(::Share, θ, history) = 0
    @test step_ok(Share(0.9), ([2.0], [1.0], 1))
    # A step whose result type depends on a value does not infer.
    struct Unstable end
    CR.step(::Unstable, θ, v, s) = v > 1 ? (v, s) : (1, s)
    CR.init(::Unstable, θ, history) = 0
    @test !step_ok(Unstable(), ([2.0], [1.0], 1))
end

@testitem "Pure step: a float read from the modifier is an error" begin
    using ComposableRecurrences
    const CR = ComposableRecurrences
    g, R, h = [0.2, 0.3, 0.5], fill(1.1, 6), ones(3)
    run(m; kw...) = Recurrence(g; modifiers = (m,))(R; history = h, kw...)
    misread = r"read from the modifier"
    # The step, the init, the pullback and the trace each get the modifier
    # with its float parameters replaced.
    struct StepReads{A}
        a::A
    end
    CR.isstateless(::StepReads) = true
    CR.step(m::StepReads, θ, v, s) = (m.a * v, nothing)
    @test_throws misread run(StepReads(0.9))
    struct KeptReads{A}
        a::A
    end
    CR.init(::KeptReads, θ, history) = 0.0
    CR.step(m::KeptReads, θ, v, s) = (m.a * v, s)
    @test_throws misread run(KeptReads(0.9))
    struct TupleReads{A}
        a::A
    end
    CR.isstateless(::TupleReads) = true
    CR.step(m::TupleReads, θ, v, s) = (exp(-m.a[1]) * v, nothing)
    @test_throws misread run(TupleReads((0.9, 0.1)))
    struct InitReads{A}
        a::A
    end
    CR.init(m::InitReads, θ, history) = m.a + last(history)
    CR.step(::InitReads, θ, v, s) = (θ.a * v + s, s)
    @test_throws misread run(InitReads(0.9))
    struct TraceReads{A}
        a::A
    end
    CR.init(::TraceReads, θ, history) = 0
    CR.step(::TraceReads, θ, v, s) = (θ.a * v, s)
    CR.trace(m::TraceReads, θ, v, s, v′, s′) = (1 - m.a,)
    @test run(TraceReads(0.9)) isa Vector{Float64}
    @test_throws misread run(TraceReads(0.9); record = (CR.Trace(),))
    struct BackReads{A}
        a::A
    end
    CR.isstateless(::BackReads) = true
    CR.step(::BackReads, θ, v, s) = (θ.a * v, nothing)
    function CR.step_pullback(m::BackReads, θ, v, s, v̄′, s̄′)
        return m.a * v̄′, nothing, (; a = v * v̄′)
    end
    grads = (; piece = (; a = Ref(0.0)), v = 1.0, s = nothing)
    back() = CR._step_pullback(grads, BackReads(0.9), 2.0, nothing, 1, 1)
    @test_throws misread back()
    # The local-derivative route and a depletion form's draw too.
    struct RouteReads{A}
        a::A
    end
    CR.isstateless(::RouteReads) = true
    CR.step(m::RouteReads, θ, v, s) = (m.a * v, nothing)
    function CR.step_pullback(::RouteReads, θ, v, s, v̄′, s̄′)
        return θ.a * v̄′, nothing, (; a = v * v̄′)
    end
    route = CR._local_route(Recurrence(g; modifiers = (RouteReads(0.9),)))
    @test first(route.modifiers) isa CR._LocalRoute
    @test_throws misread route(R; history = h)
    struct FormReads{P}
        p::P
    end
    function CR.step(m::FormReads, θ, v, s)
        y = min(m.p * v * s / θ.N, s)
        return y, s - y
    end
    @test_throws misread run(CR.Depletion(100.0, FormReads(0.5)))
    # Each operation on the marker says so.
    for op in (+, -, *, /, ^, <, <=)
        @test_throws misread op(CR._InTheta(), CR._InTheta())
    end
    for op in (+, -, zero, one, inv, abs)
        @test_throws misread op(CR._InTheta())
    end
    # A mutable modifier is passed as it is.
    mutable struct MutableReads{A}
        a::A
    end
    @test CR._in_step(MutableReads(0.9)).a === 0.9
    # A field declared with a concrete float type cannot hold the marker,
    # so it reads as NaN.
    struct FixedReads
        a::Float64
    end
    CR.isstateless(::FixedReads) = true
    CR.step(m::FixedReads, θ, v, s) = (m.a * v, nothing)
    @test all(isnan, run(FixedReads(0.9)))
    # Fields that are not floats are those of the modifier, and the
    # replaced copy costs nothing.
    struct StepKeeps end
    CR.isstateless(::StepKeeps) = true
    CR.step(::StepKeeps, θ, v, s) = (v, nothing)
    struct Mixed{A, F}
        a::A
        flag::Bool
        n::Int
        f::F
    end
    CR.isstateless(::Mixed) = true
    function CR.step(m::Mixed, θ, v, s)
        return (m.flag ? m.n * m.f(θ.a * v) : v, nothing)
    end
    twice = Mixed(0.9, true, 1, v -> 2sqrt(v))
    @test run(Mixed(0.9, true, 2, sqrt)) ≈ run(twice)
    @test run(Mixed(0.9, false, 2, sqrt)) == run(StepKeeps())
    m = Mixed(0.9, true, 2, sqrt)
    seen = @inferred CR._in_step(m)
    @test seen.a isa CR._InTheta
    @test (seen.flag, seen.n, seen.f) === (true, 2, sqrt)
    allocated(m) = @allocated CR._in_step(m)
    allocated(m) # compiles it first
    @test allocated(m) == 0
end

@testitem "Pure step: ties take the branch of the values" setup = [AdjointCheck] begin
    using ComposableRecurrences
    # At `v == θ.c` the step takes the second branch, and so does its
    # derivative: a seeded dual number compares by its value.
    struct Kink{C}
        c::C
    end
    CR.isstateless(::Kink) = true
    CR.step(::Kink, θ, v, s) = (v > θ.c ? 2v : v * v / θ.c, nothing)
    m = Kink(2.0)
    g = (; piece = (; c = Ref(0.0)), v = 1.0, s = 0.0)
    v̄, _ = CR._step_pullback(g, m, 2.0, 0.0, 1, 1)
    @test v̄ ≈ 2.0
    @test g.piece.c[] ≈ -1.0
    # A guard on a zero value: the step returns zero and no NaN.
    struct Ratio{C}
        c::C
    end
    CR.isstateless(::Ratio) = true
    CR.step(::Ratio, θ, v, s) = (v > 0 ? θ.c * v / v : zero(v), nothing)
    g = (; piece = (; c = Ref(0.0)), v = 1.0, s = 0.0)
    v̄, _ = CR._step_pullback(g, Ratio(3.0), 0.0, 0.0, 1, 1)
    @test v̄ == 0.0
    @test g.piece.c[] == 0.0
    # A local derivative taken inside another: the two dual numbers still
    # compare by value, whichever is the outer one.
    tag(x, T) = typeof(ForwardDiff.Tag(x, T))
    inner(x, p) = ForwardDiff.Dual{tag(CR._TransformTag(), Float64)}(x, p)
    outer(x, p) = ForwardDiff.Dual{tag(CR._StepTag(), typeof(x))}(x, p)
    a, b = outer(inner(1.0, 1.0), inner(5.0, 0.0)), inner(1.0, -3.0)
    @test a == b && b == a
    @test !(a < b) && !(b < a) && a <= b
end

@testitem "Pure step: single precision and many inputs" setup = [AdjointCheck] begin
    using ComposableRecurrences
    struct Damp{A}
        a::A
    end
    CR.step(::Damp, θ, v, s) = (v / (1 + θ.a * s), s + v)
    CR.init(::Damp, θ, history) = 0
    m = Damp(0.5f0)
    g = (; piece = (; a = Ref(0.0f0)), v = 1.0f0, s = 0.5f0)
    @test (@inferred CR._step(m, 1.0f0, 2.0f0, 1, 1)) isa NTuple{2, Float32}
    @test (@inferred CR._step_pullback(g, m, 1.0f0, 2.0f0, 1, 1)) isa
        NTuple{2, Float32}
    @test g.piece.a[] isa Float32
    # A group of more values than one pass seeds takes further passes.
    struct Mean30 end
    CR.blocks(::Mean30) = (30, 0)
    CR.isstateless(::Mean30) = true
    function CR.step(::Mean30, θ, v, s)
        μ = sum(v) / 30
        return map(x -> x * μ, v), nothing
    end
    v = ntuple(i -> 1.0 + 0.1 * i, 30)
    v̄′ = ntuple(i -> cos(0.3 * i), 30)
    @test length(v) > CR._DUAL_CHUNK
    v̄, _ = CR._block_back(
        (; piece = nothing, v = v̄′, s = ()), Mean30(), v, (), 1, 1
    )
    f = x -> sum(v̄′ .* first(CR.step(Mean30(), (;), Tuple(x), nothing)))
    @test collect(v̄) ≈ ForwardDiff.gradient(f, collect(v))
end

@testitem "Pure step: floats out of the derivative's reach take plain AD" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    # A float array that is not a parameter is not differentiated by the
    # local derivative, so the operator takes plain AD and says why.
    struct Table{A}
        a::A
    end
    CR.isstateless(::Table) = true
    CR.step(m::Table, θ, v, s) = (v * θ.a[1], nothing)
    empty!(CR._PLAIN_NOTED)
    op = @test_logs (
        :debug, r"Table holds floats in a field that is not a parameter",
    ) min_level = Base.CoreLogging.Debug Recurrence(
        [0.5]; modifiers = (Table([0.5, 0.2]),)
    )
    @test !CR.uses_adjoint(op, CR.Run())
    @test op(1.0; history = [1.0], stop = 3) ≈ [0.25, 0.0625, 0.015625]
    # Integers, ranges and index vectors are structure, and reach the step
    # as they are.
    struct Pick{I, A}
        index::I
        a::A
    end
    CR.isstateless(::Pick) = true
    CR.step(::Pick, θ, v, s) = (v * θ.a * θ.index[1], nothing)
    op = Recurrence([0.5]; modifiers = (Pick([2, 3], 0.5),))
    @test CR.uses_adjoint(op, CR.Run())
    @test op(1.0; history = [1.0], stop = 2) ≈ [0.5, 0.25]
    # A modifier with `forward!` and no `pullback!` takes plain AD.
    struct Whole end
    function CR.forward!(::Whole, ::CR.Step, v, s, t)
        v ./= sum(v)
        return nothing
    end
    op = Recurrence([0.5]; modifiers = (Whole(),))
    @test !CR.uses_adjoint(op, CR.Run())
    # Its call routes to plain AD, and the rule called directly says why
    # rather than failing inside a step.
    args = (CR._run_args(op, ones(3), [1.0], nothing, nothing, 1)..., nothing)
    @test CR._route_val(op, args...) === Val(:plain)
    y, cache = CR._run_forward(op, args...)
    grads = (; piece = nothing, y = one.(y), args = map(_ -> nothing, args))
    @test_throws "Whole has no pullback!" CR._run_pullback!(grads, op, cache)
    # A whole-step modifier whose starting state is set by `forward!` with
    # no `pullback!` beside it takes plain AD too, and the operator says
    # what is missing.
    struct StartsAt{A}
        a::A
    end
    CR.forward!(m::StartsAt, ::CR.Init, s, history) = (fill!(s, m.a); nothing)
    CR.forward!(m::StartsAt, ::CR.Step, v, s, t) = (v .+= s; nothing)
    function CR.pullback!(grads, m::StartsAt, ::CR.Step, v, s, t)
        grads.s .+= grads.v
        return nothing
    end
    @test !CR.uses_adjoint(StartsAt(0.1), CR.Step())
    empty!(CR._PLAIN_NOTED)
    why = r"StartsAt has a forward! for Init\(\) and no pullback! for it"
    op = @test_logs (
        :debug, why,
    ) min_level = Base.CoreLogging.Debug Recurrence(
        [0.5]; modifiers = (StartsAt(0.1),)
    )
    @test !CR.uses_adjoint(op, CR.Run())
    @test op(1.0; history = [1.0], stop = 2) ≈ [0.6, 0.4]
end

@testitem "Pure step: a typed step is an error at the call" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    # A typed method is not found for the untyped call, so the call says
    # what to change rather than running without the step.
    struct TypedHalve end
    CR.isstateless(::TypedHalve) = true
    CR.step(::TypedHalve, θ, v::Real, s) = (v / 2, nothing)
    r = Recurrence([0.5]; modifiers = (TypedHalve(),))
    @test_throws ArgumentError r(1.0; history = [1.0], stop = 2)
    @test_throws "types its arguments after the modifier" r(
        1.0; history = [1.0], stop = 2
    )
    # A step that returns the value alone is said at the call too, for a
    # stateless modifier and for one that keeps state.
    struct OnlyValue end
    CR.isstateless(::OnlyValue) = true
    CR.step(::OnlyValue, θ, v, s) = v / 2
    struct OnlyValueKept end
    CR.init(::OnlyValueKept, θ, history) = 0
    CR.step(::OnlyValueKept, θ, v, s) = v / 2
    for m in (OnlyValue(), OnlyValueKept())
        r = Recurrence([0.5]; modifiers = (m,))
        @test_throws "returns the new value and state" r(
            1.0; history = [1.0], stop = 2
        )
    end
end

@testitem "Pure step: a state needs an init the call can see" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    run(m) = Recurrence([0.5]; modifiers = (m,))(1.0; history = [4.0], stop = 2)
    step(θ, v, s) = (v + s, θ.a * s)
    # Without an `init` the call stops: the state has no default.
    struct NoStart{A}
        a::A
    end
    CR.step(::NoStart, θ, v, s) = step(θ, v, s)
    @test_throws ArgumentError run(NoStart(0.5))
    why = "NoStart keeps state and has no init(::NoStart, θ, history)"
    @test_throws why run(NoStart(0.5))
    # A typed `init` is not seen by the call, so it stops too, where it
    # would otherwise start from a state the method did not set.
    struct TypedStart{A}
        a::A
    end
    CR.step(::TypedStart, θ, v, s) = step(θ, v, s)
    CR.init(::TypedStart, θ::NamedTuple, history) = last(history)
    @test_throws "write it with θ, history untyped" run(TypedStart(0.5))
    struct TypedHistory{A}
        a::A
    end
    CR.step(::TypedHistory, θ, v, s) = step(θ, v, s)
    CR.init(::TypedHistory, θ, history::Vector{Float64}) = last(history)
    @test_throws "TypedHistory keeps state and has no init" run(
        TypedHistory(0.5)
    )
    # The same step with an untyped `init`, and with a declared zero start.
    struct Starts{A}
        a::A
    end
    CR.step(::Starts, θ, v, s) = step(θ, v, s)
    CR.init(::Starts, θ, history) = last(history)
    @test run(Starts(0.5)) == [6.0, 5.0]
    struct ZeroStart{A}
        a::A
    end
    CR.step(::ZeroStart, θ, v, s) = step(θ, v, s)
    CR.init(::ZeroStart, θ, history) = 0
    @test run(ZeroStart(0.5)) == [2.0, 1.0]
    # A step that keeps no state says so and needs no `init`; a blockwise
    # one with no state entries keeps none either.
    struct Stateless{A}
        a::A
    end
    CR.isstateless(::Stateless) = true
    CR.step(::Stateless, θ, v, s) = (θ.a * v, nothing)
    @test run(Stateless(0.5)) == [1.0, 0.25]
    struct Swapped end
    CR.blocks(::Swapped) = (2, 0)
    CR.step(::Swapped, θ, v, s) = ((v[2], v[1]), ())
    r = Recurrence([1.0]; modifiers = (Swapped(),))
    @test r(1.0; history = [1.0; 2.0;;], stop = 1) == [2.0; 1.0;;]
end

@testitem "Pure step: a trace needs a trace the call can see" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    function traced(m)
        r = Recurrence([0.5]; modifiers = (m,))
        run = r(1.0; history = [4.0], stop = 2, record = CR.Trace())
        return only(run.trace)
    end
    step(v, s) = (v + s, s / 2)
    struct NoTrace end
    CR.init(::NoTrace, θ, history) = last(history)
    CR.step(::NoTrace, θ, v, s) = step(v, s)
    # The run itself needs no `trace`.
    r = Recurrence([0.5]; modifiers = (NoTrace(),))
    @test r(1.0; history = [4.0], stop = 2) == [6.0, 5.0]
    @test_throws ArgumentError traced(NoTrace())
    why = "NoTrace keeps state and has no trace(::NoTrace, θ, v, s, v′, s′)"
    @test_throws why traced(NoTrace())
    # A typed `trace` is not seen, so it is an error and not a record of
    # something else.
    struct TypedTrace end
    CR.init(::TypedTrace, θ, history) = last(history)
    CR.step(::TypedTrace, θ, v, s) = step(v, s)
    CR.trace(::TypedTrace, θ::NamedTuple, v, s, v′, s′) = (v - s′,)
    @test_throws "write it with θ, v, s, v′, s′ untyped" traced(TypedTrace())
    # The state after the step, declared.
    struct StateTrace end
    CR.init(::StateTrace, θ, history) = last(history)
    CR.step(::StateTrace, θ, v, s) = step(v, s)
    CR.trace(::StateTrace, θ, v, s, v′, s′) = (s′,)
    @test traced(StateTrace()) == [2.0 1.0]
end

@testitem "The step check fails a typed whole-step Init or Trace" begin
    using ComposableRecurrences, Interfaces
    CR = ComposableRecurrences
    step_ok(m) = Interfaces.test(
        CR.PieceInterface{(:step,)}, typeof(m),
        [
            Interfaces.Arguments(;
                piece = m, role = CR.Step(), args = ([1.0, 2.0], zeros(2), 1)
            ),
        ];
        show = false
    )
    # A typed `forward!` for `Init()` or `Trace()` is not called, and the
    # default takes its place without an error, so the check fails it.
    struct TypedInit end
    CR.forward!(::TypedInit, ::CR.Step, v, s, t) = nothing
    CR.forward!(::TypedInit, ::CR.Init, s::Vector, history) = (s .= 1; nothing)
    struct TypedRecord end
    CR.forward!(::TypedRecord, ::CR.Step, v, s, t) = nothing
    function CR.forward!(::TypedRecord, ::CR.Trace, r::Vector, v, s, v′, s′, t)
        return nothing
    end
    struct Untyped end
    CR.forward!(::Untyped, ::CR.Step, v, s, t) = nothing
    CR.forward!(::Untyped, ::CR.Init, s, history) = (s .= 1; nothing)
    @test !step_ok(TypedInit())
    @test !step_ok(TypedRecord())
    @test step_ok(Untyped())
end

@testitem "Pure step: a constant init has no derivative" begin
    using ComposableRecurrences, ForwardDiff
    CR = ComposableRecurrences
    # A starting state that is not a dual number of the pass is constant in
    # the parameters and the history, so the passes over them stop.
    G = typeof(ForwardDiff.Tag(CR._StepTag(), Float64))
    d = ForwardDiff.Dual{G}(1.0, 1.0)
    @test CR._has_partials(d, G)
    @test CR._has_partials((0, d), G)
    @test !CR._has_partials(0, G)
    @test !CR._has_partials((0.0, false), G)
    @test !CR._has_partials(ForwardDiff.Dual{Nothing}(1.0, 1.0), G)
    struct FromZero end
    CR.init(::FromZero, θ, history) = 0
    CR.step(::FromZero, θ, v, s) = (v + s, s + v)
    struct FromLast end
    CR.init(::FromLast, θ, history) = last(history)
    CR.step(::FromLast, θ, v, s) = (v + s, s + v)
    function history_cotangent(m)
        grads = (; piece = nothing, s = [1.0, 2.0], history = zeros(2, 3))
        CR._init_back!(grads, m, zeros(2), ones(2, 3), 1)
        return grads.history
    end
    @test history_cotangent(FromZero()) == zeros(2, 3)
    @test history_cotangent(FromLast()) == [0.0 0.0 1.0; 0.0 0.0 2.0]
    # A history longer than one pass seeds: an `init` that reads only its
    # last entry keeps that entry's cotangent, found in the last pass.
    function long_cotangent(m)
        grads = (; piece = nothing, s = [1.0, 2.0], history = zeros(2, 30))
        CR._init_back!(grads, m, zeros(2), ones(2, 30), 1)
        return grads.history
    end
    @test long_cotangent(FromZero()) == zeros(2, 30)
    @test long_cotangent(FromLast()) == [zeros(2, 29) [1.0, 2.0]]
end

@testitem "Pure step: init reads its parameters at the call's start" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    # The state starts at the parameter, and each step adds it to the value
    # and keeps it, so the output shows the time `init` read.
    struct StartAt{A}
        a::A
    end
    CR.init(::StartAt, θ, history) = θ.a
    CR.step(::StartAt, θ, v, s) = (v + s, s)
    a = TimeVarying([10.0, 20.0, 30.0, 40.0])
    r = Recurrence([0.0]; modifiers = (StartAt(a),))
    @test r(1.0; history = [1.0], stop = 2) == [10.0, 10.0]
    @test r(1.0; history = [1.0], start = 3, stop = 4) == [30.0, 30.0]
end

@testitem "Pure step: a depletion form" setup = [AdjointCheck] begin
    using ComposableRecurrences, Interfaces
    # A draw of a fixed share `p` of the pool-weighted value, a pure step
    # whose parameters hold the population as `θ.N`.
    struct ShareForm{P}
        p::P
    end
    function CR.step(::ShareForm, θ, v, s)
        y = min(θ.p * v * s / θ.N, s)
        return y, s - y
    end
    @test CR._is_form(ShareForm(0.5))
    d = CR.Depletion(100.0, ShareForm(0.5))
    @test CR.uses_adjoint(d, CR.Step())
    g = [0.5, 0.3]
    S, T = 2, 6
    R = [1.0 + 0.1 * sin(k + t) for k in 1:S, t in 1:T]
    h = [1.0 + 0.2 * k * l for k in 1:S, l in 1:2]
    op = Recurrence(g; modifiers = (d,))
    @test CR.uses_adjoint(op, CR.Run())
    @test pullback_matches(op, recargs(R, nothing, h)...)
    @test CR._step_ok(ShareForm(0.5), CR.Step(), ([2.0], [80.0], 100.0))
    @test CR._pullback_ok(ShareForm(0.5), CR.Step(), ([2.0], [80.0], 100.0))
end

@testitem "Pure step: runs on a device array" setup = [PureSteps] begin
    using ComposableRecurrences, JLArrays
    using Adapt: Adapt, adapt
    CR = ComposableRecurrences
    (; Smooth, Shift) = PureSteps
    JLArrays.allowscalar(false)
    # Pure steps whose state starts at zero, beside those with an `init`.
    struct Lag{A}
        a::A
    end
    function CR.step(::Lag, θ, v, s)
        s′ = θ.a * s + (1 - θ.a) * v
        return v + s′, s′
    end
    CR.init(::Lag, θ, history) = 0
    struct Pair2{A}
        a::A
    end
    CR.blocks(::Pair2) = (2, 1)
    function CR.step(::Pair2, θ, v, s)
        x = θ.a * v[1] + 0.1 * s[1]
        return (v[1] - x, v[2] + x), (x,)
    end
    CR.init(::Pair2, θ, history) = 0
    Adapt.adapt_structure(to, m::Lag) = Lag(adapt(to, m.a))
    Adapt.adapt_structure(to, m::Pair2) = Pair2(adapt(to, m.a))
    T, L, S = 12, 3, 4
    g = [0.5, 0.3, 0.2]
    x = 1 .+ 0.5 .* abs.(sin.((1:S) .+ (1:T)'))
    h = [1.0 + 0.2 * k * l for k in 1:S, l in 1:L]
    W = cos.((1:S) .* 0.3 .+ (1:T)' .* 0.1)
    A = [0.2 + 0.05 * k + 0.01 * t for k in 1:S, t in 1:T]
    # The output, the input's and history's cotangents and the mirror after
    # the rule's forward pass and pullback, on the host or on the device.
    function passes(m, dev)
        r = Recurrence(g; modifiers = (m,))
        op = dev ? adapt(JLArray, r) : r
        xd, hd = dev ? (JLArray(x), JLArray(h)) : (x, h)
        args = (CR._run_args(op, xd, hd, nothing, nothing, 1)..., nothing)
        dev && @test CR._route_val(op, args...) === Val(:rule)
        y, cache = CR._run_forward(op, args...)
        piece = CR._zero_mirror(op)
        rest = map(
            a -> a isa AbstractArray ? zero(a) : nothing, Base.tail(args)
        )
        grads = (
            ; piece, y = dev ? JLArray(W) : W, args = (zero(args[1]), rest...),
        )
        CR._run_pullback!(grads, op, cache)
        host(a) = a isa AbstractArray ? Array(a) : a
        return Array(y), map(host, grads.args), piece
    end
    agree(a::AbstractArray, b::AbstractArray) = Array(a) ≈ b
    agree(a::Base.RefValue, b::Base.RefValue) = a[] ≈ b[]
    agree(a::Union{Tuple, NamedTuple}, b::Union{Tuple, NamedTuple}) =
        all(map(agree, values(a), values(b)))
    agree(::Nothing, ::Nothing) = true
    Adapt.adapt_structure(to, m::Smooth) = Smooth(adapt(to, m.a))
    Adapt.adapt_structure(to, m::Shift) = Shift(adapt(to, m.a))
    ms = (
        Smooth(0.3), Lag(PerStratum(A[:, 1])), Lag(TimeVarying(A[1, :])),
        Lag(TimeVarying(PerStratum(A))), Shift(0.2),
        Pair2(PerStratum([0.1, 0.3])), Smooth(PerStratum(A[:, 1])),
        Smooth(TimeVarying(PerStratum(A))), Shift(PerStratum([0.1, 0.3])),
    )
    @testset "$(nameof(typeof(m))) with $(nameof(typeof(m.a)))" for m in ms
        y0, ḡ0, p̄0 = passes(m, false)
        y1, ḡ1, p̄1 = passes(m, true)
        @test y1 ≈ y0
        @test all(map((a, b) -> a === b || a ≈ b, ḡ1, ḡ0))
        @test agree(p̄1, p̄0)
    end
end

@testitem "Pure step: a non-finite cotangent reaches every input" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    # The local derivative is the step on dual numbers, so it follows IEEE
    # arithmetic as forward mode does: a zero partial times a `NaN` or
    # infinite cotangent is `NaN`, and no such cotangent is dropped. A
    # pullback written by hand, or a reverse-mode backend, leaves an input
    # the output does not read untouched.
    f(z) = (2 * z[1], 3 * z[2])
    g = CR._dual_back(f, (1.0, 1.0), (Inf, 1.0))
    @test first(g) == Inf
    @test isnan(last(g))
    # A partial that is zero at the point is the same.
    @test all(isnan, CR._dual_back(z -> (z[1]^2, z[2]), (0.0, 1.0), (Inf, 1.0)))
end

@testitem "Pure step: a pullback may read the output, and trailing args do not ask for it" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    struct ReadsOutput{A}
        a::A
    end
    struct TrailingArgs{A}
        a::A
    end
    const Damped = Union{ReadsOutput, TrailingArgs}
    CR.init(::Damped, θ, history) = 0.5
    CR.step(::Damped, θ, v, s) = (y = v * exp(-θ.a * s); (y, s + y))
    back(θ, v, s, v̄, s̄, y) = (
        w = v̄ + s̄;
        (w * exp(-θ.a * s), s̄ - w * θ.a * y, (; a = -w * s * y))
    )
    const READS = Ref(0)
    function CR.step_pullback(m::ReadsOutput, θ, v, s, v̄, s̄)
        return back(θ, v, s, v̄, s̄, first(CR.step(m, θ, v, s)))
    end
    function CR.step_pullback(::ReadsOutput, θ, v, s, v̄, s̄, y)
        READS[] += 1
        return back(θ, v, s, v̄, s̄, y)
    end
    function CR.step_pullback(m::TrailingArgs, θ, v, args...)
        s, v̄, s̄ = args
        length(args) == 3 || error("called with the output")
        return back(θ, v, s, v̄, s̄, first(CR.step(m, θ, v, s)))
    end
    @test CR._has_output_pullback(ReadsOutput(0.1))
    @test !CR._has_output_pullback(TrailingArgs(0.1))
    @test CR._has_step_pullback(TrailingArgs(0.1))
    h, R = [1.0, 2.0], [1.1, 0.9, 1.3, 1.2]
    for M in (ReadsOutput, TrailingArgs)
        f(a) = Recurrence([0.6, 0.4]; modifiers = (M(a),))
        out, c = CR._run_forward(f(0.1), R, nothing, h, nothing, 1, 4)
        ḡ = (;
            piece = (;
                kernel = zeros(2), coupling = nothing,
                modifiers = ((; a = Ref(0.0)),),
            ), y = ones(4),
            args = (zeros(4), nothing, zeros(2), nothing),
        )
        CR.pullback!(ḡ, f(0.1), CR.Run(), c)
        loss(a) = sum(f(a)(R; history = h))
        @test only(ḡ.piece.modifiers).a[] ≈
            (loss(0.1 + 1.0e-6) - loss(0.1 - 1.0e-6)) / 2.0e-6 rtol = 1.0e-6
    end
    @test READS[] == 4
end
