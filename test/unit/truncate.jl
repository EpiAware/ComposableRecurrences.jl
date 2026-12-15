# Truncate() and Truncate(κ): draws up to what the pool holds, against a
# naive loop, with the pullback against a local ForwardDiff Jacobian and the
# smooth minimum's bounds.

@testitem "Truncate: values and gradients against a naive loop" setup = [ReferenceAD] begin
    using ComposableRecurrences, ForwardDiff
    CR = ComposableRecurrences
    g = [0.3, 0.5, 0.2]
    R = [2.5 + 0.3 * sin(t) for t in 1:12]
    h = [2.0, 3.0, 4.0]
    w = range(0.5, 1.5; length = 12)
    # A renewal whose draws stop when a pool of `b` runs out.
    function naive(R, b, κ)
        L = length(g)
        y = zeros(promote_type(eltype(R), typeof(b), typeof(κ)), L + 12)
        y[1:L] .= h
        s = b
        for t in 1:12
            v = R[t] * sum(g[i] * y[L + t - i] for i in 1:L)
            c = max(s, 0)
            lo, hi = minmax(v, c)
            # (v^(-1/κ) + c^(-1/κ))^(-κ), written to stay finite.
            y[L + t] = κ == 0 ? min(v, c) :
                (lo > 0 ? lo * (1 + (lo / hi)^(1 / κ))^(-κ) : lo)
            s -= y[L + t]
        end
        return y[(L + 1):end]
    end
    form(κ) = κ == 0 ? CR.Truncate() : CR.Truncate(κ)
    run(R, b, κ) = Recurrence(
        g; modifiers = (CR.Depletion(b, form(κ)),)
    )(R; history = h)
    for κ in (0.0, 0.1), b in (40.0, 300.0)
        y = run(R, b, κ)
        @test y ≈ naive(R, b, κ)
        @test sum(y) <= b + 1.0e-9
        @test ReferenceAD.gradient(R -> sum(w .* run(R, b, κ)), R) ≈
            ReferenceAD.gradient(R -> sum(w .* naive(R, b, κ)), R)
        @test ReferenceAD.derivative(b -> sum(w .* run(R, b, κ)), b) ≈
            ReferenceAD.derivative(b -> sum(w .* naive(R, b, κ)), b)
    end
    # The pool of 40 runs out, so the draws stop at its size.
    @test sum(run(R, 40.0, 0.0)) ≈ 40.0
    @test run(R, 40.0, 0.0)[end] == 0.0
    # A pool that never runs out leaves the renewal as it is.
    @test run(R, 1.0e6, 0.0) ≈ Recurrence(g)(R; history = h)
end

@testitem "Truncate: pullback against a local Jacobian" setup = [ReferenceAD] begin
    using ComposableRecurrences, ForwardDiff
    CR = ComposableRecurrences
    points = (
        (2.0, 80.0), (2.0, 1.5), (3.0, -1.0), (0.0, 4.0), (-0.5, 2.0),
        (1.0, 0.0), (4.0, 4.5), (2.0, 2.0), (2.0, Inf),
    )
    for κ in (nothing, 0.1, 0.4), (v, s) in points
        form(κ) = κ === nothing ? CR.Truncate() : CR.Truncate(κ)
        θ = κ === nothing ? Float64[] : [κ]
        J = ReferenceAD.jacobian([v, s, 100.0, θ...]) do x
            f = κ === nothing ? CR.Truncate() : CR.Truncate(x[4])
            collect(CR._draw(f, x[1], x[2], x[3]))
        end
        ȳ, s̄ = 0.7, -0.3
        κ̄ = Ref(0.0)
        grads = (; piece = (; κ = κ̄), v = ȳ, s = s̄)
        back = CR._form_pullback(grads, form(κ), v, s, 100.0)
        expected = transpose(J) * [ȳ, s̄]
        @test collect(back) ≈ expected[1:3]
        κ === nothing || @test κ̄[] ≈ expected[4] atol = 1.0e-12
    end
end

@testitem "Truncate: the smooth minimum" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    draw(κ, v, s) = first(CR._draw(CR.Truncate(κ), v, s, 1.0))
    for κ in (0.05, 0.3)
        @test draw(κ, 3.0, 3.0) ≈ 3.0 * 2.0^(-κ)
        @test draw(κ, 0.0, 3.0) == 0.0
        @test draw(κ, 3.0, 0.0) == 0.0
        @test draw(κ, 3.0, -2.0) == 0.0
        @test draw(κ, -1.0, 3.0) == -1.0
        for (v, s) in ((1.0, 4.0), (4.0, 1.0), (2.0, 2.5))
            @test 0 <= draw(κ, v, s) <= min(v, s)
            @test draw(κ, s, v) ≈ draw(κ, v, s)
        end
    end
    @test draw(0.01, 1.0, 2.0) ≈ 1.0
    # The exact form takes the value asked for on a tie and returns a NaN
    # pool's NaN, as a depletion's removals do.
    y, s = CR._draw(CR.Truncate(), 2.0, 2.0, 1.0)
    @test (y, s) == (2.0, 0.0)
    @test isnan(first(CR._draw(CR.Truncate(), 2.0, NaN, 1.0)))
    @test isnan(first(CR._draw(CR.Truncate(), NaN, 2.0, 1.0)))
    # Smooth through the tie: the derivatives match on either side.
    lo = CR._soft_min_back(0.2, 3.0 - 1.0e-9, 3.0, 1.0)
    hi = CR._soft_min_back(0.2, 3.0 + 1.0e-9, 3.0, 1.0)
    @test collect(lo) ≈ collect(hi) atol = 1.0e-6
end

@testitem "Truncate: checks and the rule" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    @test_throws "in [0, 1), got 1.5" CR.Truncate(1.5)
    @test_throws "in [0, 1), got -0.1" CR.Truncate(-0.1)
    @test_throws "a number or nothing, got :soft" CR.Truncate(:soft)
    # A zero softness is the exact minimum, with no cotangent for κ.
    for (v, s) in ((2.0, 3.0), (3.0, 2.0), (2.0, 2.0), (2.0, -1.0), (-1.0, 2.0))
        @test CR._draw(CR.Truncate(0.0), v, s, 1.0) == CR._draw(
            CR.Truncate(), v, s, 1.0
        )
        @test CR._soft_min_back(0.0, v, max(s, 0.0), 0.7) ==
            CR._soft_min_back(nothing, v, max(s, 0.0), 0.7)
    end
    @test CR.Truncate(0.1f0).κ isa Float32
    # Mixed argument types promote, so the step infers one type.
    for form in (CR.Truncate(), CR.Truncate(0.1), CR.Truncate(0.1f0))
        @inferred CR._draw(form, 2.0, 1.5f0, 1.0)
        @inferred CR._draw(form, 2.0f0, 1.5f0, 1.0)
        @inferred CR._draw(form, 0.0f0, 1.5, 1.0)
    end
    # Each form's constructor infers, with its symbols as literals.
    using ComposableRecurrences: Truncate, ToQueue, ToStratum
    for make in (
            () -> Truncate(), () -> Truncate(0.1), () -> Truncate(0.1f0),
            () -> Truncate(0.0), () -> Truncate(; into = :O),
            () -> Truncate(; into = :O, overflow = ToStratum()),
            () -> Truncate(; into = :O, overflow = ToQueue()),
            () -> Truncate(; weights = (S = 1, V = 0.5)),
            () -> Truncate(0.1; into = :S),
        )
        @test @inferred(make()) isa Truncate
    end
    for form in (CR.Truncate(), CR.Truncate(0.2))
        d = CR.Depletion(50.0, form)
        @test CR.uses_adjoint(d, CR.Step())
        @test CR.uses_adjoint(
            Recurrence([0.5, 0.5]; modifiers = (d,)), CR.Run()
        )
    end
    # A protected pool draws through the form too.
    d = CR.Depletion(
        20.0, CR.Truncate(; weights = (S = 1, V = 0.5)),
        CR.Flow(1 => 2, TimeVarying(fill(2.0, 6)); form = CR.Truncate());
        pools = (:S, :V)
    )
    y = Recurrence([1.0]; modifiers = (d,))(fill(3.0, 6); history = [2.0])
    @test sum(y) <= 20.0 + 1.0e-9
end

@testitem "Truncate: the shared minimum matches each form" setup = [ReferenceAD] begin
    using ComposableRecurrences, ForwardDiff
    CR = ComposableRecurrences
    # `_soft_min` gives each form's draw from its softness `κ`, so a
    # modifier that admits up to a free capacity can reuse the forms' minimum.
    for form in (CR.Truncate(), CR.Truncate(0.2)), (v, s) in (
                (2.0, 3.0), (3.0, 2.0), (2.0, 2.0),
            )
        κ = form.κ
        y = CR._soft_min(κ, v, s)
        @test y == first(CR._draw(form, v, s, 1.0))
        back = CR._soft_min_back(κ, v, s, 0.7)
        @test collect(back[1:2]) ≈ 0.7 .* ReferenceAD.gradient(
            x -> CR._soft_min(κ, x[1], x[2]), [v, s]
        )
    end
    @test CR.Truncate().κ === nothing
    @test CR.Truncate(0.3).κ == 0.3
end
