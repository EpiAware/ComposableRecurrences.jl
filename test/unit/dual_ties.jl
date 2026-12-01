# The local derivatives compare their dual numbers by value, so at a tie
# between values each derivative is that of the branch the plain step takes.
# One test per predicate, with the tied arguments in both orders and against
# a plain number, so a tie broken by the partials fails in one of them.

@testmodule TieChecks begin
    using ComposableRecurrences
    const CR = ComposableRecurrences

    # A step that branches on `p(v, c)`, and one that branches on `p(c, v)`.
    struct Tie{P, C}
        p::P
        c::C
    end
    CR.isstateless(::Tie) = true
    function CR.step(m::Tie, θ, v, s)
        return (m.p(v, θ.c) ? 2v + 5 * θ.c : 3v + 7 * θ.c, nothing)
    end
    struct Flipped{P, C}
        p::P
        c::C
    end
    CR.isstateless(::Flipped) = true
    function CR.step(m::Flipped, θ, v, s)
        return (m.p(θ.c, v) ? 2v + 5 * θ.c : 3v + 7 * θ.c, nothing)
    end
    # The same against a plain number, which the step does not differentiate.
    struct Fixed{P}
        p::P
        c::Int
    end
    CR.isstateless(::Fixed) = true
    function CR.step(m::Fixed, θ, v, s)
        return (m.p(v, θ.c) ? 2v : 3v, nothing)
    end
    struct FixedFlipped{P}
        p::P
        c::Int
    end
    CR.isstateless(::FixedFlipped) = true
    function CR.step(m::FixedFlipped, θ, v, s)
        return (m.p(θ.c, v) ? 2v : 3v, nothing)
    end

    # The cotangents `(v̄, c̄)` of the step's local derivative at the tie
    # `v = c = x`, for a unit output cotangent.
    function grads(m, x)
        θ = CR._theta(m, 1, 1)
        v̄, _, θ̄ = CR._local_grads(m, θ, x, nothing, 1.0, nothing, Val(true))
        return v̄, get(θ̄, :c, nothing)
    end
    # The derivative of the branch the plain numbers take.
    branch(taken) = taken ? (2.0, 5.0) : (3.0, 7.0)

    # Every check of one predicate at the tie `x`.
    function tie_ok(p, x)
        taken = p(x, x)
        both = grads(Tie(p, x), x) == branch(taken) &&
            grads(Flipped(p, x), x) == branch(taken)
        n = Int(x)
        plain = first(grads(Fixed(p, n), x)) == first(branch(p(x, n))) &&
            first(grads(FixedFlipped(p, n), x)) == first(branch(p(n, x)))
        return both && plain
    end

    # The same branch on a map's local derivative, which has its own tag.
    function map_ok(p, x)
        f = (a, b) -> p(a, b) ? 2a + 5b : 3a + 7b
        y, ∂ = CR._forward_value_and_derivative(f, (x, x))
        return y == f(x, x) && ∂ == branch(p(x, x))
    end
end

@testitem "Dual ties: < takes the branch of the values" setup = [TieChecks] begin
    @test !(1.0 < 1.0)
    @test TieChecks.tie_ok(<, 1.0)
    @test TieChecks.map_ok(<, 1.0)
end

@testitem "Dual ties: <= takes the branch of the values" setup = [TieChecks] begin
    @test 1.0 <= 1.0
    @test TieChecks.tie_ok(<=, 1.0)
    @test TieChecks.map_ok(<=, 1.0)
end

@testitem "Dual ties: isless takes the branch of the values" setup = [TieChecks] begin
    @test !isless(1.0, 1.0)
    @test TieChecks.tie_ok(isless, 1.0)
    @test TieChecks.map_ok(isless, 1.0)
end

@testitem "Dual ties: == takes the branch of the values" setup = [TieChecks] begin
    @test 1.0 == 1.0
    @test TieChecks.tie_ok(==, 1.0)
    @test TieChecks.map_ok(==, 1.0)
end

@testitem "Dual ties: isequal takes the branch of the values" setup = [TieChecks] begin
    @test isequal(1.0, 1.0)
    @test TieChecks.tie_ok(isequal, 1.0)
    @test TieChecks.map_ok(isequal, 1.0)
end

@testitem "Dual ties: iszero takes the branch of the values" begin
    using ComposableRecurrences
    const CR = ComposableRecurrences
    # `x > 0 ? y / x : 0` written with `iszero`: at `x = 0` the step returns
    # zero, and so does its derivative, where a seeded `x` read as nonzero
    # would divide zero by zero.
    struct Guarded{C}
        c::C
    end
    CR.isstateless(::Guarded) = true
    function CR.step(::Guarded, θ, v, s)
        return (iszero(v) ? 4v + θ.c : θ.c / v, nothing)
    end
    m = Guarded(0.0)
    θ = CR._theta(m, 1, 1)
    @test first(CR.step(m, θ, 0.0, nothing)) == 0.0
    v̄, _, θ̄ = CR._local_grads(m, θ, 0.0, nothing, 1.0, nothing, Val(true))
    @test v̄ == 4.0
    @test θ̄.c == 1.0
    f = a -> iszero(a) ? 4a : 9a
    y, ∂ = CR._forward_value_and_derivative(f, (0.0,))
    @test y == 0.0
    @test ∂ == (4.0,)
    # Away from the tie the other branch is taken.
    v̄, _, θ̄ = CR._local_grads(m, θ, 2.0, nothing, 1.0, nothing, Val(true))
    @test v̄ == 0.0
    @test θ̄.c == 0.5
end

@testitem "Dual ties: a recurrence's gradient follows the plain branch" setup = [
    TieChecks,
] begin
    using ComposableRecurrences
    const CR = ComposableRecurrences
    # The kernel-free run stays at the tie `v = c = 1`, so every step takes
    # the branch `1 <= 1`, with slope 2 in the value and 5 in `c`.
    loss(c) = sum(
        Recurrence([1.0]; modifiers = (TieChecks.Tie(<=, c),))(
            ; history = [1.0], stop = 1
        )
    )
    @test loss(1.0) == 7.0
    r = Recurrence([1.0]; modifiers = (TieChecks.Tie(<=, 1.0),))
    y, cache = CR.forward(r, CR.Run(); history = [1.0], stop = 1)
    @test y == [7.0]
end
