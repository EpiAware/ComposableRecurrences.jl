# The lookups that route a modifier read the method tables with `hasmethod`.
# Each must fold to a constant from the modifier's type, so a route costs
# nothing per call, and must see a method defined later.

@testmodule LookupCases begin
    using ComposableRecurrences
    const CR = ComposableRecurrences

    struct Pure{A}
        a::A
    end
    CR.step(::Pure, θ, v, s) = (θ.a * v, s)
    struct Whole end
    CR.forward!(::Whole, ::CR.Step, v, s, t) = nothing
    struct Bare end

    # A branch that changes the return type: it infers only when the lookup
    # folds.
    branch(f, m) = f(m) ? 1 : 2.0
    const LOOKUPS = (
        CR._canonical, CR._has_init, CR._has_step_pullback, CR._has_trace,
        CR._has_whole_step, CR._has_whole_pullback, CR._has_whole_init,
        CR._has_whole_init_pullback, CR._has_whole_trace,
        m -> CR.uses_adjoint(m, CR.Step()), m -> CR.blocks(m) === nothing,
        m -> CR.uses_adjoint(m, CR.Pressure()),
    )
    const PIECES = (
        Pure(0.5), Whole(), Bare(), CR.Transform(*, 2.0), CR.Depletion(10.0),
        CR.Redistribute([0.9 0.1; 0.1 0.9]),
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
    CR.step(::Late, θ, v, s) = (θ.a * v, s + v)
    starts(m) = CR._has_init(m) ? 1 : 2.0
    r = Recurrence([0.5, 0.5]; modifiers = (Late(0.5),))
    run(r) = r(1.0; history = ones(2), stop = 2, record = CR.Trace())
    @test !CR._has_init(Late(0.5))
    @test starts(Late(0.5)) === 2.0
    @test only(run(r).trace)[1] == 1.0
    @eval CR.init(::Late, θ, history) = 10 * last(history)
    @test Base.invokelatest(CR._has_init, Late(0.5))
    @test Base.invokelatest(starts, Late(0.5)) === 1
    @test only(Base.invokelatest(run, r).trace)[1] == 11.0
end
