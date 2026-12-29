# Parameter ranges: a value outside its range is an error where it is given
# and NaN inside a run, as when a reused tape replays a fitted value; and a
# group that sums to zero or less gives NaN, not a total that disappears.

@testitem "A pool weight outside 0 to 1 is an error" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    pools = (S = 10.0, V = 40.0)
    for w in (2.0, -0.5, 2)
        form = CR.Hazard(; weights = (S = 1, V = w))
        @test_throws "weight is between 0 and 1" CR.Depletion(
            100.0, form; pools
        )
    end
    form = CR.Hazard(; weights = (S = 1, V = 0.5))
    y = Recurrence([1.0]; modifiers = CR.Depletion(100.0, form; pools))(
        ones(3); history = [1.0], add = 500.0
    )
    @test all(>=(0), y)
end

@testitem "Allocate divides by the true sum of a small group" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    run(v, total) = vec(
        Recurrence([0.0]; modifiers = (CR.Allocate([1:2], total),))(
            ones(2, 1); history = zeros(2, 1), add = reshape(v, 2, 1)
        )
    )
    @test run([1.0, 3.0], 10.0) ≈ [2.5, 7.5]
    @test run([1.0e-18, 3.0e-18], 10.0) ≈ [2.5, 7.5]
    # A group that sums to zero or less cannot carry its total.
    @test all(isnan, run([0.0, 0.0], 10.0))
    @test all(isnan, run([-1.0, 0.5], 10.0))
    # A total of zero is nothing to share out.
    @test run([0.0, 0.0], 0.0) == [0.0, 0.0]
end

@testitem "Allocate takes a non-negative total and a fraction in 0 to 1" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    @test_throws "total is non-negative" CR.Allocate([1:2], -10.0)
    @test_throws "fraction is between 0 and 1" CR.Allocate(
        [1:2], 10.0; imports = (1.5, [0 1.0; 1.0 0])
    )
end

@testitem "Allocate with a pattern that places nothing" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    run(P) = vec(
        Recurrence(
            [0.0]; modifiers = (CR.Allocate([1:2], 10.0; imports = (0.3, P)),)
        )(ones(2, 1); history = zeros(2, 1), add = [1.0; 3.0;;])
    )
    # No imports: the whole total goes by the values.
    @test run(zeros(2, 2)) ≈ [2.5, 7.5]
    # Imports: 0.3 of the total by the pattern `[3, 1]`, the rest by the
    # values.
    @test run([0 1.0; 1.0 0]) ≈ 7 .* [1, 3] ./ 4 .+ 3 .* [3, 1] ./ 4
end

@testitem "A share moved by Redistribute is between 0 and 1" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    run(m) = Recurrence([0.0]; modifiers = (m,))(
        ones(2, 2); history = zeros(2, 1), add = [0.0 0.0; 4.0 4.0]
    )
    K = [0 1.0; 1.0 0]
    @test run(CR.Redistribute(K, 0.5))[:, 1] ≈ [2.0, 2.0]
    for ε in (1.5, -0.5)
        @test_throws "every entry of M" run(CR.Redistribute(K, ε))
    end
    @test_throws "every entry of M" run(
        CR.Redistribute([1.5 0.0; -0.5 1.0])
    )
    # An intensity over time is checked against the column sums of K.
    @test_throws "ε is between 0 and 1" run(
        CR.Redistribute(K, [1.5 1.5; 0.5 0.5])
    )
    @test_throws "every entry of M" run(CR.Redistribute(-K, 0.5))
    @test_throws "K is non-negative" run(
        CR.Redistribute(-K, [0.5 0.5; 0.5 0.5])
    )
    # Each origin is checked against its own column: the share moved is valid
    # though the largest sum times the largest intensity is above one.
    K = [0 2.0; 0.5 0]
    ε = [1.5 1.5; 0.4 0.4]
    M = CR.Redistribute(K, ε).M.x
    @test M[2, 1, 1] ≈ 0.75 && M[1, 2, 1] ≈ 0.8
    @test_throws "ε is between 0 and 1" CR.Redistribute(K, reverse(ε; dims = 1))
    @test_throws "ε is between 0 and 1" CR.Redistribute(
        K, Matrix{Any}(reverse(ε; dims = 1))
    )
    # NaN is not refused, in an intensity or a matrix.
    @test CR.Redistribute(K, [NaN 1.5; 0.4 0.4]) isa CR.Redistribute
    @test any(isnan, run(CR.Redistribute([NaN 0.0; 1.0 1.0])))
end

@testitem "A vector intensity of one value is used for every origin" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    K = [0 1.0; 1.0 0]
    @test CR.Redistribute(K, [0.5]).M == CR.Redistribute(K, 0.5).M
    @test_throws DimensionMismatch CR.Redistribute(K, [0.1, 0.2, 0.3])
    @test_throws DimensionMismatch CR.Redistribute(
        K, PerStratum([0.1, 0.2, 0.3])
    )
end

@testitem "Rounding does not refuse a movement of everyone" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    W = [0 0.7 0.1; 0.3 0 0.9; 0.1 0.2 0]
    W ./= sum(W; dims = 1) .* prevfloat(1.0, 2)
    @test any(>(1), sum(W; dims = 1))
    for ε in (1.0, ones(3), ones(3, 2), CR.Derived(identity, 1.0))
        r = Recurrence([1.0]; modifiers = CR.Redistribute(W, ε))
        @test r(ones(3, 1); history = ones(3, 1)) ≈ sum(W; dims = 2)
    end
end

@testitem "The diagonal of K stays where it is" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    # Column sums of 9.3, but each origin moves 0.3 of 0.1 to the others.
    K = [9.0 0.2; 0.3 9.0]
    run(ε) = Recurrence([0.0]; modifiers = (CR.Redistribute(K, ε),))(
        ones(2, 2); history = zeros(2, 1), add = ones(2, 2)
    )
    @test all(isfinite, run(0.3))
    @test all(isfinite, run([0.3 0.3; 0.3 0.3]))
    @test all(isfinite, run(CR.Derived(x -> x, TimeVarying(fill(0.3, 2)))))
end

@testitem "Hazard with no population and a pool left is NaN" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    run(pool) = Recurrence(
        [1.0]; modifiers = CR.Depletion(0.0, CR.Hazard(); pools = (S = pool,))
    )(ones(3); history = [1.0], add = 5.0)
    @test all(isnan, run(10.0))
    # An empty pool in no population draws nothing.
    @test run(0.0) == zeros(3)
end

@testitem "modifiers and a Convolution kernel are checked when built" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    @test_throws "modifiers is a modifier" Recurrence([1.0]; modifiers = 3.0)
    k = CR.Gather(PerStratum([0.5 0.3; 0.2 0.1]), [1, 1, 2])
    @test_throws "a Gather kernel is for a Recurrence" Convolution(k)
end

@testitem "A reused ReverseDiff tape refuses a value outside its range" begin
    using ComposableRecurrences, ReverseDiff
    CR = ComposableRecurrences
    # Each records a tape at a value in range and replays it outside: a
    # constant weight is checked at the start of each call, and a total or
    # fraction read at each step is NaN there.
    function weight(θ)
        form = CR.Hazard(; weights = (S = 1, V = θ[1]))
        m = CR.Depletion(100.0, form; pools = (S = 10.0, V = 40.0))
        return sum(
            Recurrence([1.0]; modifiers = m)(
                ones(3); history = [1.0], add = 500.0
            )
        )
    end
    function total(θ)
        m = CR.Allocate([1:2], PerStratum(θ))
        return sum(
            Recurrence([0.5]; modifiers = (m,))(
                ones(2, 3); history = ones(2, 1)
            )
        )
    end
    function fraction(θ)
        P = [0 1.0; 1.0 0]
        m = CR.Allocate([1:2], 10.0; imports = (PerStratum(θ), P))
        return sum(
            Recurrence([0.5]; modifiers = (m,))(
                ones(2, 3); history = [1.0; 2.0;;]
            )
        )
    end
    tape = ReverseDiff.compile(ReverseDiff.GradientTape(weight, [0.3]))
    grad = zeros(1)
    @test all(isfinite, ReverseDiff.gradient!(grad, tape, [0.3]))
    @test_throws "weight is between 0 and 1" ReverseDiff.gradient!(
        grad, tape, [1.5]
    )
    for (f, inside, outside) in (
            (total, [10.0], [-10.0]),
            (fraction, [0.3], [1.5]),
        )
        t = ReverseDiff.compile(ReverseDiff.GradientTape(f, inside))
        ∇ = similar(inside)
        @test all(isfinite, ReverseDiff.gradient!(∇, t, inside))
        ReverseDiff.gradient!(∇, t, outside)
        @test isnan(ReverseDiff.value(t.tape.output))
        @test all(isnan, ∇)
    end
end

@testitem "A computed value outside its range is NaN in the step" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    # A weight computed from a constant is read at each step.
    w = CR.Derived(x -> 2x, PerStratum([0.9]))
    form = CR.Hazard(; weights = (S = 1, V = w))
    m = CR.Depletion(100.0, form; pools = (S = 10.0, V = 40.0))
    y = Recurrence([1.0]; modifiers = m)(ones(3); history = [1.0], add = 50.0)
    @test all(isnan, y)
    # An intensity computed in the run that moves more than an origin holds.
    ε = CR.Derived(x -> 2x, TimeVarying(fill(0.75, 2)))
    r = Recurrence([0.0]; modifiers = (CR.Redistribute([0 1.0; 1.0 0], ε),))
    y = r(ones(2, 2); history = zeros(2, 1), add = [1.0 1.0; 4.0 4.0])
    @test any(isnan, y)
    ok = CR.Derived(x -> 2x, TimeVarying(fill(0.25, 2)))
    r = Recurrence([0.0]; modifiers = (CR.Redistribute([0 1.0; 1.0 0], ok),))
    @test all(isfinite, r(ones(2, 2); history = zeros(2, 1), add = ones(2, 2)))
end

@testitem "A replayed negative population is NaN in the Hazard step" begin
    using ComposableRecurrences, ReverseDiff
    CR = ComposableRecurrences
    f(θ) = sum(
        Recurrence([1.0]; modifiers = CR.Depletion(θ[1]))(
            ones(3); history = [1.0], add = 5.0
        )
    )
    t = ReverseDiff.compile(ReverseDiff.GradientTape(f, [100.0]))
    ∇ = zeros(1)
    @test all(isfinite, ReverseDiff.gradient!(∇, t, [100.0]))
    ReverseDiff.gradient!(∇, t, [-5.0])
    @test isnan(ReverseDiff.value(t.tape.output))
end

@testitem "A replayed negative population or pool is NaN in the step" begin
    using ComposableRecurrences, ReverseDiff
    CR = ComposableRecurrences
    run(m, h) = sum(
        Recurrence([0.5, 0.5]; modifiers = (m,))(1.5; history = h, stop = 5)
    )
    one = ones(2)
    two = ones(2, 2)
    cases = (
        (x -> CR.Depletion(x[1]), [50.0], one),
        (x -> CR.Depletion(PerStratum([x[1], 50.0])), [50.0], two),
        (x -> CR.Depletion(x[1], CR.Floor()), [50.0], one),
        (x -> CR.Depletion(100.0; pools = (S = x[1],)), [50.0], one),
        (
            x -> CR.Depletion(100.0, CR.Floor(); pools = (S = x[1],)),
            [50.0], one,
        ),
        (x -> CR.Depletion(PerStratum(x)), [50.0, 50.0], two),
    )
    for (f, x0, h) in cases
        t = ReverseDiff.compile(ReverseDiff.GradientTape(x -> run(f(x), h), x0))
        ∇ = zeros(length(x0))
        @test all(isfinite, ReverseDiff.gradient!(∇, t, x0))
        x1 = copy(x0)
        x1[1] = -5.0
        ReverseDiff.gradient!(∇, t, x1)
        @test isnan(ReverseDiff.value(t.tape.output))
    end
end

@testitem "A computed negative population or pool is NaN in the step" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    run(m) = Recurrence([0.5, 0.5]; modifiers = (m,))(
        1.5; history = [1.0, 1.0], stop = 5
    )
    x = CR.Derived(+, -5.0, PerStratum([0.0]))
    @test all(isnan, run(CR.Depletion(x)))
    @test all(isnan, run(CR.Depletion(x, CR.Floor())))
    @test all(isnan, run(CR.Depletion(100.0; pools = (S = x,))))
    @test all(isnan, run(CR.Depletion(100.0, CR.Floor(); pools = (S = x,))))
    # A population or pool of zero draws nothing.
    @test all(iszero, run(CR.Depletion(0.0, CR.Floor())))
    @test all(iszero, run(CR.Depletion(100.0; pools = (S = 0.0,))))
end

@testitem "An empty Allocate group leaves the total's gradient finite" begin
    using ComposableRecurrences, ForwardDiff, ReverseDiff
    CR = ComposableRecurrences
    # The second group holds no strata, so its total is not shared out; its
    # pullback still multiplies an empty sum, which must not give NaN.
    f(θ) = sum(
        Recurrence([0.5]; modifiers = (CR.Allocate([1:2, 3:2], θ[1]),))(
            ones(2, 3); history = ones(2, 1)
        )
    )
    @test ForwardDiff.gradient(f, [6.0]) ≈ [3.0]
    @test ReverseDiff.gradient(f, [6.0]) ≈ [3.0]
end
