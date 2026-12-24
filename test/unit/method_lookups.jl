# The lookups that route a modifier read the method tables.
# Each must fold to a constant from the modifier's type, so a route costs
# nothing per call, and must see a method defined later.

@testmodule LookupCases begin
    using ComposableRecurrences
    const CR = ComposableRecurrences

    struct Pure{A}
        a::A
    end
    CR.step(::Pure, θ, v, s) = (θ.a * v, s)
    CR.init(::Pure, θ, history) = 0
    struct Whole end
    CR.forward!(::Whole, ::CR.Step, v, s, t) = nothing
    struct Bare end
    struct Coupled{A}
        a::A
    end
    CR.couple(::Coupled, θ, p, t) = θ.a .* p

    # A branch that changes the return type: it infers only when the lookup
    # folds.
    branch(f, m) = f(m) ? 1 : 2.0
    const LOOKUPS = (
        CR._canonical, CR._has_init, CR._has_step_pullback, CR._has_trace,
        CR._has_output_pullback,
        CR._has_whole_step, CR._has_whole_pullback, CR._has_whole_init,
        CR._has_whole_init_pullback, CR._has_whole_trace,
        m -> CR.uses_adjoint(m, CR.Step()), m -> CR.blocks(m) === nothing,
        m -> CR.uses_adjoint(m, CR.Pressure()), CR._has_couple,
        CR._has_couple_pullback, CR._has_pressure_pullback,
        CR._linear_coupling,
    )
    const PIECES = (
        Pure(0.5), Whole(), Bare(), CR.Transform(*, 2.0), CR.Depletion(10.0),
        CR.Redistribute([0.9 0.1; 0.1 0.9]), Coupled(0.5), [0.9 0.1; 0.1 0.9],
    )
end

@testitem "Method lookups fold to constants" setup = [LookupCases] begin
    using Test
    for f in LookupCases.LOOKUPS, m in LookupCases.PIECES
        @test (@inferred LookupCases.branch(f, m)) isa Real
        LookupCases.branch(f, m)
        @test (@allocated LookupCases.branch(f, m)) == 0
    end
end

@testitem "Method lookups see a method defined later" begin
    using ComposableRecurrences
    const CR = ComposableRecurrences
    struct Late{A}
        a::A
    end
    CR.step(::Late, θ, v, s) = (θ.a * v + s, s)
    starts(m) = CR._has_init(m) ? 1 : 2.0
    r = Recurrence([0.5, 0.5]; modifiers = (Late(0.5),))
    run(r) = r(1.0; history = ones(2), stop = 2)
    @test !CR._has_init(Late(0.5))
    @test starts(Late(0.5)) === 2.0
    @test_throws "Late keeps state and has no init" run(r)
    @eval CR.init(::Late, θ, history) = 10 * last(history)
    @test Base.invokelatest(CR._has_init, Late(0.5))
    @test Base.invokelatest(starts, Late(0.5)) === 1
    @test Base.invokelatest(run, r)[1] == 10.5
end

@testitem "A blockwise step's state trace reverses with one state entry" begin
    using ComposableRecurrences, ForwardDiff
    const CR = ComposableRecurrences
    # Two values and one state entry per group, and a trace that is the
    # state after the step.
    struct Moved{A}
        a::A
    end
    CR.blocks(::Moved) = (2, 1)
    function CR.step(::Moved, θ, v, s)
        x = θ.a * v[1]
        return (v[1] - x, v[2] + x), (s[1] + x,)
    end
    CR.init(::Moved, θ, history) = 0
    CR.trace(::Moved, θ, v, s, v′, s′) = s′
    m = Moved(0.3)
    r̄ = (0.7,)
    v, s = (1.0, 2.0), (0.5,)
    v̄, s̄, v̄′, s̄′ = CR._unit_trace_back(
        nothing, m, r̄, v, s, CR.step(m, (; a = 0.3), v, s)..., 1, 1
    )
    @test v̄ == (0.0, 0.0)
    @test s̄ == (0.0,)
    @test v̄′ == (0.0, 0.0)
    @test s̄′ == (0.7,)
    # A pointwise step's is its one entry.
    struct Kept{A}
        a::A
    end
    CR.step(::Kept, θ, v, s) = (θ.a * v, s + v)
    CR.init(::Kept, θ, history) = 0
    CR.trace(::Kept, θ, v, s, v′, s′) = (s′,)
    @test CR._unit_trace_back(
        nothing, Kept(0.3), r̄, 1.0, 0.5, 0.3, 1.5, 1, 1
    ) ==
        (0.0, 0.0, 0.0, 0.7)
    # Through a call: the gradient of a loss on the trace.
    function loss(a)
        r = Recurrence([0.6, 0.4]; modifiers = (Moved(a[1]),))
        run = r(fill(1.1, 4, 3); history = ones(4, 2), record = CR.Trace())
        return sum(abs2, only(run.trace)) + sum(run.y)
    end
    g = ForwardDiff.gradient(loss, [0.3])
    r = Recurrence([0.6, 0.4]; modifiers = (Moved(0.3),))
    @test CR.uses_adjoint(r, CR.Run())
    @test isfinite(only(g))
end

@testitem "ismodifier follows from the type" setup = [LookupCases] begin
    using ComposableRecurrences
    const CR = ComposableRecurrences
    built = (
        CR.Depletion(10.0), CR.Transform(*, 2.0),
        CR.Redistribute([0.9 0.1; 0.1 0.9]), CR.Allocate([1:2, 3:3], 1.0),
        CR.Depletion(CR.Flow(:U => :C, 0.3); pools = (:U, :C)),
    )
    @test all(CR.ismodifier, built)
    @test CR.ismodifier(LookupCases.Pure(0.5))
    @test CR.ismodifier(LookupCases.Whole())
    others = (
        LookupCases.Bare(), 0.5, nothing, [0.5], CR.Hazard(), CR.Floor(),
        CR.Truncate(), CR.Flow(:U => :C, 0.3),
    )
    @test !any(CR.ismodifier, others)
    for m in (built..., others..., LookupCases.Pure(0.5), LookupCases.Whole())
        @test (@inferred LookupCases.branch(CR.ismodifier, m)) isa Real
        @test (@allocated LookupCases.branch(CR.ismodifier, m)) == 0
    end
end

@testitem "A kernel-free recurrence is a cumulative sum" begin
    using ComposableRecurrences
    x = [1.0, 2.0, 3.0, 0.5]
    @test Recurrence()(; history = [0.0], add = x) == cumsum(x)
    @test Recurrence()(; history = [2.0], add = x) == 2 .+ cumsum(x)
    @test Recurrence()(; history = [2.0], add = x, include_history = true) ==
        [2.0; 2 .+ cumsum(x)]
    X = [1.0 2.0 3.0; 0.5 0.5 0.5]
    @test Recurrence()(; history = zeros(2, 1), add = X) == cumsum(X; dims = 2)
    # An autoregressive path of order one.
    ϕ = 0.5
    y = Recurrence([ϕ])(; history = [0.0], add = x)
    @test y ≈ accumulate((a, b) -> ϕ * a + b, x; init = 0.0)
end

@testitem "A zero mirror has a concrete type and takes its cotangents" begin
    using ComposableRecurrences
    const CR = ComposableRecurrences
    # A struct with a float parameter and a field that holds no float: a
    # mirror built by mapping over the field names infers as a NamedTuple
    # with an abstract field tuple, and a cotangent added into a `Ref` of
    # such a mirror can be lost.
    struct Flagged{A, B}
        α::A
        flag::B
    end
    CR.step(::Flagged, θ, v, s) = (θ.α * v, s)
    CR.init(::Flagged, θ, history) = 0
    m = Flagged(1.5, Val(true))
    @test isconcretetype(Base.promote_op(CR._zero_mirror, typeof(m)))
    @test (@inferred CR._zero_mirror(m)) isa NamedTuple
    for piece in (
            CR.Depletion(10.0), CR.Transform(*, 2.0), CR.Hazard(1.5),
            CR.Depletion(CR.Flow(:U => :C, 0.3); pools = (:U, :C)),
            Recurrence([0.5, 0.5]; modifiers = (CR.Depletion(10.0),)),
        )
        @test isconcretetype(Base.promote_op(CR._zero_mirror, typeof(piece)))
    end
    function added(m)
        m̄ = CR._zero_mirror(m)
        CR._add_theta!(m̄, m, (; α = 0.5), 1, 1)
        return m̄
    end
    @test added(m).α[] == 0.5
end
