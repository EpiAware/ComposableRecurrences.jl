# AbstractParameter: a parameter written by a user from `param` and
# `add_param!` alone, as a modifier parameter and in arithmetic, against the
# dense `TimeVarying` it interpolates.

@testsnippet KnotParameter begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    # A value interpolated linearly over time between values at knot times,
    # constant before the first knot and after the last.
    struct Knots{V} <: CR.AbstractParameter
        times::Vector{Int}
        values::V
    end
    # The knot interval of time `t` and the weight of its right end.
    function knot_weight(x::Knots, t)
        i = clamp(searchsortedlast(x.times, t), 1, length(x.times) - 1)
        t0, t1 = x.times[i], x.times[i + 1]
        return i, clamp((t - t0) / (t1 - t0), 0, 1)
    end
    function CR.param(x::Knots, k, t)
        i, w = knot_weight(x, t)
        return (1 - w) * x.values[i] + w * x.values[i + 1]
    end
    function CR.add_param!(x̄, x::Knots, v, k, t)
        i, w = knot_weight(x, t)
        CR.add_cotangent!(CR.cotangent(x̄, :values), (1 - w) * v, i)
        CR.add_cotangent!(CR.cotangent(x̄, :values), w * v, i + 1)
        return nothing
    end
    # The same values as a dense parameter over `T` times.
    dense(x::Knots, T) = TimeVarying([CR.param(x, 1, t) for t in 1:T])
end

@testitem "AbstractParameter: a user's parameter reads as its dense form" setup = [KnotParameter] begin
    T = 8
    knots = Knots([1, 4, 8], [0.9, 1.3, 0.7])
    R = fill(1.2, T)
    run(β) = Recurrence([0.5, 0.3]; modifiers = (CR.Transform(*, β),))(
        R; history = ones(2)
    )
    @test CR.param(knots, 1, 1) == 0.9
    @test CR.param(knots, 1, 6) ≈ 1.0
    @test run(knots) ≈ run(dense(knots, T))
    # Arithmetic with a parameter on either side builds a `Derived`.
    @test 0.5 * knots isa CR.Derived
    @test run(0.5 * knots + 0.1) ≈
        run(TimeVarying(0.5 .* dense(knots, T).x .+ 0.1))
    @test run(-knots) ≈ run(TimeVarying(-dense(knots, T).x))
    @test run(knots * knots) ≈ run(TimeVarying(dense(knots, T).x .^ 2))
    # And with a computed kernel on the other side.
    h = [0.2, 0.3]
    @test knots * CR.Survival(h) isa CR.Derived
    @test CR.Increments(CR.Survival(h)) - knots isa CR.Derived
end

@testitem "AbstractParameter: a user's parameter takes its gradient" setup = [KnotParameter] begin
    using DifferentiationInterface, ForwardDiff, Mooncake
    T = 8
    R = fill(1.2, T)
    function loss(v)
        β = Knots([1, 4, 8], v)
        r = Recurrence([0.5, 0.3]; modifiers = (CR.Transform(*, β),))
        return sum(r(R; history = ones(2)))
    end
    v = [0.9, 1.3, 0.7]
    reference = gradient(loss, AutoForwardDiff(), v)
    @test gradient(loss, AutoMooncake(; config = nothing), v) ≈ reference
    # The rule applies: the parameter is read from its own `param`.
    β = Knots([1, 8], v[1:2])
    r = Recurrence([0.5, 0.3]; modifiers = (CR.Transform(*, β),))
    @test CR.uses_adjoint(r, CR.Run())
end
