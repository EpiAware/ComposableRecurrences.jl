# The depletion forms of `Depletion`: `Hazard`, `Floor` and a user's form.
# Forward values against naive loops, ForwardDiff gradients through a
# recurrence, and each hand-written pullback against a local ForwardDiff
# Jacobian of the Step in the step's values, state and the modifier's own
# parameters.

@testitem "Depletion: hazard form against a naive loop" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    g = [0.3, 0.5, 0.2]
    R = [2.5, 2.4, 2.2, 2.0, 1.8, 1.5, 1.2, 1.0]
    h = [2.0, 3.0, 4.0]
    N = 200.0
    function naive(α; seeded)
        pool = seeded ? max(N - sum(h), 0.0) : N
        y = copy(h)
        for t in eachindex(R)
            v = R[t] * sum(g[i] * y[end - i + 1] for i in 1:3)
            x = v / N * (pool / N)^(α - 1)
            push!(y, pool * (1 - exp(-x)))
            pool *= exp(-x)
        end
        return y[4:end]
    end
    for α in (1.0, 0.7, 1.6), seeded in (false, true)
        pool0 = seeded ? max(N - sum(h), 0.0) : N
        m = CR.Depletion(N, CR.Hazard(α); pools = (S = pool0,))
        @test Recurrence(g; modifiers = (m,))(R; history = h) ≈ naive(α; seeded)
    end
    # The default form is the hazard form, starting from N.
    @test Recurrence(g; modifiers = (CR.Depletion(N),))(R; history = h) ≈
        naive(1.0; seeded = false)
    # An empty starting pool draws nothing.
    m = CR.Depletion(5.0; pools = (S = max(5.0 - sum(h), 0.0),))
    @test all(iszero, Recurrence(g; modifiers = (m,))(R; history = h))
end

@testitem "Depletion: floor form against a naive loop" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    g = [0.3, 0.5, 0.2]
    R = fill(3.0, 12)
    h = [5.0, 6.0, 7.0]
    function naive(N, α)
        S = N
        y = copy(h)
        for t in eachindex(R)
            v = R[t] * sum(g[i] * y[end - i + 1] for i in 1:3)
            f = max(max(S / N, 0.0)^α, 1.0e-6)
            push!(y, f * v)
            S -= f * v
        end
        return y[4:end]
    end
    # A small pool drives S negative, so the floor binds.
    for N in (500.0, 60.0), α in (1.0, 1.4)
        m = CR.Depletion(N, CR.Floor(α))
        @test Recurrence(g; modifiers = (m,))(R; history = h) ≈ naive(N, α)
    end
end

@testitem "Depletion: the fixed default exponent matches an exponent of 1.0" setup = [ReferenceAD] begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    # Pools above, at and below zero, with values on both sides of the
    # hazard's switch between `expm1` and `exp`.
    for F in (CR.Hazard, CR.Floor), s in (80.0, 0.0, -3.0), v in (0.5, 150.0)
        s < 0 && F === CR.Hazard && continue
        @test all(
            CR._draw(F(true), v, s, 100.0) .≈ CR._draw(F(1.0), v, s, 100.0)
        )
        ᾱ = Ref(0.0)
        grads(ᾱ) = (; piece = (; α = ᾱ), v = 0.7, s = -0.2)
        fixed = CR._form_pullback(grads(ᾱ), F(true), v, s, 100.0)
        float = CR._form_pullback(grads(Ref(0.0)), F(1.0), v, s, 100.0)
        @test all(fixed[1:3] .≈ float[1:3])
        @test iszero(ᾱ[])
    end
    g = [0.3, 0.5, 0.2]
    h = [5.0, 6.0, 7.0]
    for F in (CR.Hazard, CR.Floor)
        fixed = Recurrence(g; modifiers = (CR.Depletion(60.0, F()),))
        float = Recurrence(g; modifiers = (CR.Depletion(60.0, F(1.0)),))
        @test fixed(fill(3.0, 12); history = h) ≈ float(
            fill(3.0, 12); history = h
        )
    end
    # With removals and with a protected pool.
    R = fill(3.0, 12)
    doses = TimeVarying(fill(0.5, 12))
    leaky(α) = CR.Depletion(
        60.0, CR.Hazard(α; weights = (S = 1, V = 0.3)),
        CR.Flow(:S => :V, doses; form = CR.Truncate()); pools = (:S, :V)
    )
    removals(α) = CR.Depletion(
        60.0, CR.Hazard(α), CR.Flow(:S => 0, doses; form = CR.Truncate())
    )
    for m in (removals, leaky)
        fixed = Recurrence(g; modifiers = (m(nothing),))
        float = Recurrence(g; modifiers = (m(1.0),))
        @test fixed(R; history = h) ≈ float(R; history = h)
    end
    # A Float32 population stays Float32.
    r32 = Recurrence(Float32.(g); modifiers = (CR.Depletion(60.0f0),))
    @test eltype(r32(fill(3.0f0, 12); history = Float32.(h))) == Float32
    # A dual population differentiates as with a float exponent.
    using ForwardDiff
    total(N, α) = sum(
        Recurrence(g; modifiers = (CR.Depletion(N, CR.Hazard(α)),))(
            R; history = h
        )
    )
    @test ReferenceAD.derivative(N -> total(N, true), 60.0) ≈
        ReferenceAD.derivative(N -> total(N, 1.0), 60.0)
    # `false` is a fixed exponent of zero for the built-in forms.
    @test CR.Depletion(60.0, CR.Hazard(false)).pieces[1].form.α === false
    for F in (CR.Hazard, CR.Floor)
        @test all(
            CR._draw(F(false), 2.0, 80.0, 100.0) .≈ CR._draw(
                F(0.0), 2.0, 80.0, 100.0
            )
        )
    end
    # Other forms hold no exponent, so a form is drawn as it is.
    struct Float64Form end
    CR.step(::Float64Form, θ, v, s) = (v, s - v)
    @test CR.Depletion(60.0, Float64Form()).pieces[1].form === Float64Form()
    @test CR._draw(Float64Form(), 2.0, 80.0, 60.0) === (2.0, 78.0)
end

@testitem "Depletion: a Bool exponent's hazard step on dual numbers" begin
    using ComposableRecurrences, ForwardDiff
    CR = ComposableRecurrences
    # The step with `α = true` or `false` against the exponent 1.0 or 0.0,
    # for floats and for dual numbers carrying the inputs' derivatives.
    v0, s0 = [0.5, 150.0, 20.0], [80.0, 60.0, 5.0]
    function step(v, s, α)
        out = map((x, y) -> CR._draw(CR.Hazard(α), x, y, 100.0), v, s)
        return vcat(first.(out), last.(out))
    end
    for (α, a) in ((true, 1.0), (false, 0.0))
        @test step(v0, s0, α) ≈ step(v0, s0, a)
        θ = vcat(v0, s0)
        J = ForwardDiff.jacobian(x -> step(x[1:3], x[4:6], α), θ)
        @test J ≈ ForwardDiff.jacobian(x -> step(x[1:3], x[4:6], a), θ)
    end
end

@testitem "Depletion: an exponent below one at an empty pool" begin
    using ComposableRecurrences, ForwardDiff
    CR = ComposableRecurrences
    # The hazard `v / N * (s / N)^(α - 1)` is infinite at an empty pool, or
    # `0 * Inf` with nothing asked for: nothing is drawn, and the pullback
    # is finite there and just above it.
    form = CR.Hazard()
    for α in (false, 0.0, 0.5), v in (0.0, 2.0), s in (0.0, 1.0e-320)
        θ = (; α, N = 100.0)
        @test CR.step(form, θ, v, s) == (iszero(v) ? (0.0, s) : (s, 0.0))
        v̄, s̄, θ̄ = CR.step_pullback(form, θ, v, s, 0.3, 0.7)
        @test all(isfinite, (v̄, s̄, θ̄...))
        # All of the pool is drawn, or all of it is left.
        @test s̄ == (iszero(v) ? 0.7 : 0.3)
    end
    # An epidemic that empties its population, with values and gradients.
    function total((R, N), α)
        pool = CR.Depletion(N, CR.Hazard(α))
        r = Recurrence([0.5, 0.5]; modifiers = (pool,))
        return sum(r(fill(R, 40); history = [1.0, 1.0]))
    end
    for α in (false, 0.0, 0.5)
        @test total([30.0, 100.0], α) ≈ 100
        ∇ = ForwardDiff.gradient(θ -> total(θ, α), [30.0, 100.0])
        @test ∇ ≈ [0.0, 1.0] atol = 1.0e-10
    end
end

@testitem "Depletion: the population is finite and not negative" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    for form in (CR.Hazard(), CR.Floor()),
            N in (-5.0, Inf, PerStratum([10.0, -1.0]), TimeVarying([5.0, Inf]))
        @test_throws "N is finite and non-negative" CR.Depletion(N, form)
    end
    # NaN passes, so that a sampler's proposal gives a NaN output.
    r = Recurrence([1.0]; modifiers = (CR.Depletion(NaN),))
    @test all(isnan, r([2.0, 2.0]; history = [1.0]))
    # A capacity that is never reached is one way to have no cap.
    m = CR.Depletion(Inf, CR.Truncate(; into = :O); pools = (O = 0.0,))
    @test Recurrence([1.0]; modifiers = (m,))([2.0]; history = [1.0]) == [2.0]
end

@testitem "Depletion: a population of zero has no infections" setup = [ReferenceAD] begin
    using ComposableRecurrences, ReverseDiff
    CR = ComposableRecurrences
    R, h = [1.5, 1.4, 1.2, 1.1], [1.0, 1.0]
    for form in (
            CR.Hazard(), CR.Hazard(false), CR.Hazard(0.5), CR.Hazard(2.0),
            CR.Floor(), CR.Floor(0.5), CR.Truncate(), CR.Truncate(0.1),
        )
        alone(θ) = Recurrence(
            [0.5, 0.5]; modifiers = (CR.Depletion(θ[1], form),)
        )(θ[2:5]; history = h)
        # An empty group beside one with people.
        beside(θ) = Recurrence(
            [0.5, 0.5]; modifiers = (CR.Depletion(PerStratum(θ[1:2]), form),)
        )(repeat(θ[3:6]', 2); history = ones(2, 2))
        @test alone([0.0; R]) == zeros(4)
        y = beside([0.0; 100.0; R])
        @test y[1, :] == zeros(4)
        @test y[2, :] ≈ alone([100.0; R])
        for (f, θ) in ((alone, [0.0; R]), (beside, [0.0; 100.0; R]))
            loss(θ) = sum(abs2, f(θ) .+ 1)
            ∇ = ReferenceAD.gradient(loss, θ)
            @test all(isfinite, ∇)
            @test ReverseDiff.gradient(loss, θ) ≈ ∇
        end
    end
end

@testitem "Truncate: a NaN pool, and a softness's slope where the ratio underflows" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    for κ in (nothing, 0.1), pool in (NaN, -NaN)
        @test all(isnan, CR.step(CR.Truncate(κ), (; κ), 2.0, pool))
    end
    back = CR.step_pullback(
        CR.Truncate(0.1), (; κ = 0.1), 1.0e-200, 1.0e200, 1.0, 0.0
    )
    @test back == (1.0, 0.0, (; κ = 0.0))
end

@testitem "Depletion: a Bool exponent infers" begin
    using ComposableRecurrences
    # Imported by name: a global alias of the module would not infer.
    using ComposableRecurrences: Depletion, Hazard, Floor
    function run(form, R)
        pool = Depletion(60.0, form)
        return Recurrence([0.3, 0.5]; modifiers = (pool,))(R; history = [1.0])
    end
    for form in (Hazard(false), Floor(false), Hazard(true))
        @test @inferred(run(form, fill(1.2, 5))) isa Vector{Float64}
    end
end

@testitem "Depletion: one population per stratum" begin
    using ComposableRecurrences
    using ComposableRecurrences: Derived
    CR = ComposableRecurrences
    h = [1.0 2.0; 3.0 1.0]
    N = [100.0, 50.0]
    init(m, h) = (s = zeros(size(h, 1)); CR._init!(m, s, h, 1); s)
    m = CR.Depletion(
        PerStratum(N); pools = (S = PerStratum(N .- vec(sum(h; dims = 2))),)
    )
    @test init(m, h) ≈ [97.0, 46.0]
    @test init(CR.Depletion(80.0), h) == [80.0, 80.0]
    @test init(CR.Depletion(PerStratum(N)), h) == N
    # A call checks the population and the pools against its strata.
    call(m) = Recurrence([0.5]; modifiers = (m,))(ones(2, 3); history = h)
    @test_throws DimensionMismatch call(
        CR.Depletion(PerStratum([1.0, 2.0, 3.0]))
    )
    @test_throws DimensionMismatch call(
        CR.Depletion(80.0; pools = (S = PerStratum([1.0, 2.0, 3.0]),))
    )
    # A plain array is not a parameter; the starting pool does not vary over
    # time.
    @test_throws ArgumentError CR.Depletion(N)
    @test_throws "or Derived(f, args...)" CR.Depletion(N)
    @test_throws ArgumentError CR.Depletion(1.0; pools = (S = TimeVarying(N),))
    @test_throws "does not vary over time, got TimeVarying(" CR.Depletion(
        1.0; pools = (S = TimeVarying(N),)
    )
    # The starting pool is not negative.
    @test_throws "pools is non-negative, got -1.0" CR.Depletion(
        80.0; pools = (S = -1.0,)
    )
    @test_throws "pools is non-negative, got -2.0" CR.Depletion(
        PerStratum([80.0, 80.0]); pools = (S = PerStratum([1.0, -2.0]),)
    )
    # A share is a form for flows only.
    @test_throws "Share() is not a draw or a Flow" CR.Depletion(
        80.0, CR.Share()
    )
    r = Recurrence([0.4, 0.6]; coupling = [0.9 0.1; 0.2 0.8], modifiers = (m,))
    y = r(fill(1.5, 2, 6); history = h)
    @test size(y) == (2, 6)
    @test all(y .>= 0)
end

@testitem "Depletion pullback matches the local Jacobian" setup = [ModifierChecks] begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    v, s = [3.0, 0.5, 8.0], [150.0, 40.0, 90.0]
    for F in (CR.Hazard, CR.Floor), α in (1.0, 0.8, 1.3)
        # Scalar N and per-stratum N, each with the exponent as a parameter.
        c = ModifierChecks.check_pullback(
            θ -> CR.Depletion(θ[2], F(θ[1])),
            [α, 200.0], v, s, 3
        )
        @test c.v && c.s && c.θ
        @test all(!iszero, c.θ̄)
        c = ModifierChecks.check_pullback(
            θ -> CR.Depletion(PerStratum(θ[2:4]), F(θ[1])),
            [α, 200.0, 60.0, 100.0], v, s, 3
        )
        @test c.v && c.s && c.θ
    end
    # The floor binds on the second stratum (negative pool).
    c = ModifierChecks.check_pullback(
        θ -> CR.Depletion(PerStratum(θ[2:4]), CR.Floor(θ[1])),
        [1.0, 200.0, 60.0, 100.0], v, [150.0, -5.0, 90.0], 1
    )
    @test c.v && c.s && c.θ
    # An exhausted pool (a seed larger than N) has a finite hazard pullback.
    m = CR.Depletion(200.0, CR.Hazard(1.3))
    v̄, s̄ = [0.5, 1.0, 0.2], [0.3, -0.2, 0.1]
    CR._vector_pullback!(
        (; piece = ModifierChecks.mirror(m), v = v̄, s = s̄), m, v,
        [150.0, 0.0, 90.0], 1
    )
    @test all(isfinite, v̄) && all(isfinite, s̄)
end

@testitem "Depletion: a population that varies over time" begin
    using ComposableRecurrences
    using ComposableRecurrences: Derived
    CR = ComposableRecurrences
    g = [0.3, 0.5, 0.2]
    h = [2.0 3.0 4.0; 1.0 1.0 2.0]
    T = 9
    # The gain is read at absolute time.
    R = [2.5 - 0.1t + 0.3k for k in 1:2, t in 1:T]
    Nt = [100.0 + 2t + 5k for k in 1:2, t in 1:T]
    # The hazard draw with the population read at each step's time.
    function naive(N, pool0)
        y = copy(h)
        pool = copy(pool0)
        for t in (size(h, 2) + 1):T
            v = R[:, t] .* [
                sum(g[i] * y[k, end - i + 1] for i in 1:3) for k in 1:2
            ]
            x = v ./ N[:, t]
            y = hcat(y, pool .* (1 .- exp.(-x)))
            pool .*= exp.(-x)
        end
        return y[:, (size(h, 2) + 1):end]
    end
    start = size(h, 2) + 1
    run(m) = Recurrence(g; modifiers = (m,))(R; history = h, start)
    pool0 = [90.0, 95.0]
    @test run(
        CR.Depletion(
            TimeVarying(PerStratum(Nt)); pools = (S = PerStratum(pool0),)
        )
    ) ≈ naive(Nt, pool0)
    @test run(CR.Depletion(TimeVarying(Nt[1, :]); pools = (S = 90.0,))) ≈
        naive(repeat(Nt[1:1, :], 2), [90.0, 90.0])
    # A Derived population, and the default pool is the population at the
    # call's first time.
    grow = Derived(
        (a, b) -> a + b, PerStratum([105.0, 110.0]), TimeVarying(2.0 .* (1:T))
    )
    @test run(CR.Depletion(grow)) ≈ naive(Nt, Nt[:, start])
    # An integer population is stored as floats.
    @test CR.Depletion(TimeVarying(1:T)).pieces[1].N.x == float.(1:T)
    @test CR.Depletion(
        TimeVarying(PerStratum(round.(Int, Nt)))
    ).pieces[1].N.x.x == Nt
    # Shapes are checked against the strata and the times.
    @test_throws DimensionMismatch run(
        CR.Depletion(TimeVarying(PerStratum(Nt[1:1, :])))
    )
    @test_throws DimensionMismatch run(CR.Depletion(TimeVarying(Nt[1, 1:4])))
    @test_throws ArgumentError CR.Depletion(TimeVarying(Nt[1, :], CR.Primary()))
end

@testitem "Depletion: negative removals add to the pool" setup = [ReferenceAD] begin
    using ComposableRecurrences, ForwardDiff
    CR = ComposableRecurrences
    g, h = [0.3, 0.5, 0.2], [2.0, 3.0, 4.0]
    b = [1.0, 0.0, 3.0, 2.0, 0.5, 4.0, 1.0, 2.0]
    T = length(h) + length(b)
    R = [2.5 - 0.15t for t in 1:T]
    births = [zeros(length(h)); b]
    N = 50.0 .+ cumsum(births)
    function naive(R, births)
        y = h .+ zero(eltype(births))
        pool = 40.0 + zero(eltype(births))
        for t in (length(h) + 1):T
            v = R[t] * sum(g[i] * y[end - i + 1] for i in 1:3)
            x = v / N[t]
            push!(y, pool * (1 - exp(-x)))
            pool = pool * exp(-x) + births[t]
        end
        return y[(length(h) + 1):end]
    end
    function run(R, births)
        d = CR.Depletion(
            TimeVarying(N), CR.Hazard(),
            CR.Flow(:S => 0, TimeVarying(-births); form = CR.Truncate());
            pools = (S = 40.0,)
        )
        return Recurrence(g; modifiers = (d,))(
            R; history = h, start = length(h) + 1
        )
    end
    @test run(R, births) ≈ naive(R, births)
    W = collect(range(0.5, 1.5; length = length(b)))
    @test ReferenceAD.gradient(x -> sum(W .* run(R, x)), births) ≈
        ReferenceAD.gradient(x -> sum(W .* naive(R, x)), births)
    # The removal and its pullback take the negative arm.
    @test CR._removal(-2.0, 5.0) == -2.0
    @test CR._removal(-2.0, -1.0) == -2.0
    @test CR._removal_pullback(-2.0, 5.0, 0.7) == (0.7, 0.0)
    # With a protected pool a removal moves from the unprotected pool to the
    # protected one, and a negative removal adds to the unprotected pool only.
    function step(r)
        d = CR.Depletion(
            20.0, CR.Hazard(; weights = (S = 1, V = 0.5)),
            CR.Flow(1 => 2, r; form = CR.Truncate()); pools = (:S, :V)
        )
        return CR._block_step(d, (0.0,), (10.0, 4.0), 1, 1)
    end
    @test step(3.0) == ((0.0,), (7.0, 7.0))
    @test step(-2.0) == ((0.0,), (12.0, 4.0))
end

@testitem "Depletion pullback with a time-varying population" setup = [ModifierChecks] begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    v, s = [3.0, 0.5, 8.0], [150.0, 40.0, 90.0]
    for F in (CR.Hazard, CR.Floor), t in (1, 2)
        c = ModifierChecks.check_pullback(
            θ -> CR.Depletion(TimeVarying(θ[2:3]), F(θ[1])),
            [1.2, 200.0, 180.0], v, s, t
        )
        @test c.v && c.s && c.θ
        @test iszero(c.θ̄[4 - t])
        c = ModifierChecks.check_pullback(
            θ -> CR.Depletion(
                TimeVarying(PerStratum(reshape(θ[2:7], 3, 2))), F(θ[1]),
                CR.Flow(:S => 0, TimeVarying(θ[8:9]); form = CR.Truncate())
            ),
            [1.0, 200.0, 60.0, 100.0, 210.0, 70.0, 90.0, -3.0, 2.0], v, s, t
        )
        @test c.v && c.s && c.θ
    end
    # The default pool is the population at the call's first time, so its
    # cotangent lands there.
    m = CR.Depletion(TimeVarying(PerStratum([100.0 110.0; 60.0 70.0])))
    for t0 in (1, 2)
        m̄ = ModifierChecks.mirror(m)
        CR._init_back!(
            (; piece = m̄, s = [0.7, -1.2], history = nothing), m,
            zeros(2), ones(2, 1), t0
        )
        @test m̄.pieces[1].N.x.x[:, t0] == [0.7, -1.2]
        @test all(iszero, m̄.pieces[1].N.x.x[:, 3 - t0])
    end
end

@testitem "Depletion init pullback matches ForwardDiff" setup = [ReferenceAD, ModifierChecks] begin
    using ComposableRecurrences, ForwardDiff
    CR = ComposableRecurrences
    h = [1.0 2.0 3.0; 4.0 5.0 6.0; 50.0 60.0 70.0]
    s̄ = [0.7, -1.2, 0.4]
    for N0 in ([100.0, 40.0, 60.0], [80.0]), with_pool0 in (false, true)
        n = length(N0)
        wrap(x) = n == 1 ? x[1] : PerStratum(x)
        build(θ) = with_pool0 ?
            CR.Depletion(wrap(θ[1:n]); pools = (S = wrap(θ[(n + 1):(2n)]),)) :
            CR.Depletion(wrap(θ[1:n]))
        function pool(θ)
            s = zeros(eltype(θ), 3)
            CR._init!(build(θ), s, h, 1)
            return s
        end
        θ = with_pool0 ? vcat(N0, 0.9 .* N0) : N0
        expected = transpose(ReferenceAD.jacobian(pool, θ)) * s̄
        m = build(θ)
        m̄ = ModifierChecks.mirror(m)
        grads = (; piece = m̄, s = s̄, history = nothing)
        CR._init_back!(grads, m, zeros(3), h, 1)
        N̄ = ModifierChecks.flat(m̄.pieces[1].N)
        @test vcat(N̄, ModifierChecks.flat(m̄.pools)) ≈ expected
    end
end

@testitem "Variants: the form slot takes a form struct" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    struct NotAForm end
    err = try
        CR.Depletion(1.0, NotAForm())
        nothing
    catch e
        e
    end
    @test err isa ArgumentError
    @test occursin("NotAForm", err.msg) &&
        occursin("step(form, θ, v, s)", err.msg)
    @test_throws ArgumentError CR.Depletion(1.0, :floor)
    @test_throws ":floor is not a draw or a Flow" CR.Depletion(1.0, :floor)
    # A form with a pure step is a form, and keeps a Float32 run in Float32.
    struct Float32Form end
    CR.step(::Float32Form, θ, v, s) = (v, s - v)
    m = CR.Depletion(100.0f0, Float32Form())
    @test m.pieces[1].N isa Float32 && m.pieces[1].form === Float32Form()
    y = Recurrence(Float32[0.5, 0.5]; modifiers = (m,))(
        fill(1.0f0, 3); history = Float32[1, 1]
    )
    @test eltype(y) == Float32
    # A step that types its arguments after the form is not a form's step.
    struct RealForm end
    CR.step(::RealForm, θ, v::Real, s::Real) = (v, s - v)
    @test_throws "RealForm() is not a draw or a Flow" CR.Depletion(
        1.0, RealForm()
    )
end

@testitem "Variants: one path per step" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    for form in (CR.Hazard(), CR.Floor(), CR.Truncate(), CR.Truncate(0.1))
        m = CR.Depletion(100.0, form)
        @test m isa CR.Depletion{
            <:Any, <:Tuple{CR._DrawFrom{typeof(form), Float64}},
        }
        # The built-in maths is the form's Step.
        @test CR._step(m, 2.0, 80.0, 1, 1) == CR._draw(form, 2.0, 80.0, 100.0)
        # A step compiles to one path: no dispatch on the form at run time.
        # Its check for runtime dispatch runs with JET, in test/jet.
        @test (@inferred CR._step(m, 2.0, 80.0, 1, 1)) isa
            Tuple{Float64, Float64}
    end
    default_depletion() = ComposableRecurrences.Depletion(1.0)
    @test (@inferred default_depletion()) isa
        CR.Depletion{<:Any, <:Tuple{CR._DrawFrom{typeof(CR.Hazard()), Float64}}}
end

@testitem "Variants: a user depletion form, with and without a pullback" setup = [ReferenceAD, ModifierChecks] begin
    using ComposableRecurrences, ForwardDiff
    CR = ComposableRecurrences
    # Take what is asked, up to the pool.
    struct Linear end
    function CR.step(::Linear, θ, v, s)
        y = min(v, s)
        return y, s - y
    end
    # It holds an exponent it does not read, whose cotangent is zero.
    struct LinearWithPullback{A}
        α::A
    end
    LinearWithPullback() = LinearWithPullback(1.0)
    function CR.step(::LinearWithPullback, θ, v, s)
        y = min(v, s)
        return y, s - y
    end
    function CR.step_pullback(::LinearWithPullback, θ, v, s, v̄′, s̄′)
        take = v < s
        v̄ = take ? v̄′ - s̄′ : zero(v̄′)
        s̄ = take ? s̄′ : v̄′
        return v̄, s̄, (; α = zero(θ.α), N = zero(θ.N))
    end
    h = [1.0, 2.0]
    function naive(R, N)
        y, pool = promote_type(eltype(R), typeof(N)).(h), N
        for t in eachindex(R)
            v = R[t] * (0.5 * y[end] + 0.5 * y[end - 1])
            push!(y, min(v, pool))
            pool -= y[end]
        end
        return y[3:end]
    end
    R = fill(2.0, 8)
    ∇ref = ReferenceAD.gradient(θ -> sum(naive(θ[2:end], θ[1])), vcat(100.0, R))
    for form in (Linear(), LinearWithPullback())
        d = CR.Depletion(100.0, form)
        y = Recurrence([0.5, 0.5]; modifiers = (d,))(R; history = h)
        @test y ≈ naive(R, 100.0)
        # The pool runs out, so both branches of the form are used.
        @test y[end] < R[end] * (0.5 * y[end - 1] + 0.5 * y[end - 2])
        run(θ) = Recurrence(
            [0.5, 0.5]; modifiers = (CR.Depletion(θ[1], form),)
        )(
            θ[2:end]; history = h
        )
        @test ReferenceAD.gradient(θ -> sum(run(θ)), vcat(100.0, R)) ≈ ∇ref
    end
    # The pullback matches the local Jacobian on both branches.
    c = ModifierChecks.check_pullback(
        θ -> CR.Depletion(θ[2], LinearWithPullback(θ[1])),
        [1.0, 100.0], [2.0, 5.0], [4.0, 3.0], 1
    )
    @test c.v && c.s && c.θ
end

@testitem "Depletion: a dual population keeps an integer heterogeneity plain" setup = [ReferenceAD] begin
    using ComposableRecurrences, ForwardDiff
    CR = ComposableRecurrences
    using ForwardDiff: Dual
    exponent_of(m) = m.pieces[1].form.α
    @test exponent_of(CR.Depletion(Dual(100.0, 1.0), CR.Hazard(1))) === 1.0
    @test exponent_of(
        CR.Depletion(Dual(100.0f0, 1.0f0), CR.Hazard(2))
    ) === 2.0f0
    @test exponent_of(
        CR.Depletion(Dual(Dual(100.0, 1.0), 1.0), CR.Hazard(1))
    ) === 1.0
    @test exponent_of(CR.Depletion(100.0f0, CR.Hazard(1))) === 1.0f0
    # The built-in forms default to a fixed exponent of one, held as
    # `nothing` so the form stores no byte for it.
    @test exponent_of(CR.Depletion(Dual(100.0, 1.0))) === nothing
    @test exponent_of(CR.Depletion(100.0f0, CR.Floor())) === nothing
    @test sizeof(CR.Hazard()) == 0
    # A dual exponent at an empty pool takes the primal exponent, as the
    # pullback gives the exponent no cotangent there.
    @test (@inferred CR._pool_power(0.0, Dual(0.0, 1.0))) === Dual(1.0, 0.0)
    @test CR._pool_power(0.5, Dual(2.0, 1.0)) == Dual(0.25, 0.25 * log(0.5))
    # A plain power keeps its value at an empty pool, with a zero exponent
    # tangent when the exponent is zero.
    @test (@inferred CR._pool_power(0.0, 0.0)) === 1.0
    @test (@inferred CR._pool_power(0.0f0, 1.0f0)) === 0.0f0
    @test CR._pool_power(0.25, 0.5) === 0.5
    @test CR._pool_power(Dual(0.0, 1.0), 0.0) === Dual(1.0, 0.0)
    @test isnan(CR._pool_power(NaN, 0.5))
    # A NaN share or exponent stays NaN in the value and the tangent.
    @test all(isnan, ForwardDiff.partials(CR._pool_power(NaN, Dual(1.0, 1.0))))
    @test isnan(ForwardDiff.value(CR._pool_power(0.0, Dual(NaN, 1.0))))
    grads(ᾱ) = (; piece = (; α = ᾱ), v = 1.0, s = 0.0)
    ᾱ = Ref(0.0)
    CR._form_pullback(grads(ᾱ), CR.Hazard(2.0), 1.0, NaN, 1.0)
    @test isnan(ᾱ[])
    ᾱ = Ref(0.0)
    CR._form_pullback(grads(ᾱ), CR.Hazard(2.0), 1.0, 0.0, 1.0)
    @test ᾱ[] == 0
    # At an empty pool a dual exponent would give `log(0) * 0 = NaN`.
    g, h, R = [0.3, 0.5, 0.2], [5.0], fill(2.0, 6)
    W = collect(range(0.5, 1.5; length = 6))
    pools = (
        (θ, F, α) -> CR.Depletion(θ[1], F(α); pools = (S = θ[2],)),
        (θ, F, α) -> CR.Depletion(
            θ[1], F(α; weights = (S = 1, V = 0.3)); pools = (
                S = θ[2], V = nothing,
            )
        ),
    )
    for F in (CR.Hazard, CR.Floor), α in (1, 2), pool in pools
        function f(θ)
            d = pool(θ, F, α)
            return sum(W .* Recurrence(g; modifiers = (d,))(R; history = h))
        end
        θ = [100.0, 0.0]
        ∇ = ReferenceAD.gradient(f, θ)
        @test all(isfinite, ∇)
        e = 1.0e-7
        @test ∇[1] ≈ (f(θ + [e, 0]) - f(θ - [e, 0])) / 2e atol = 1.0e-6
        @test ∇[2] ≈ (f(θ + [0, e]) - f(θ)) / e rtol = 1.0e-4 atol = 1.0e-6
    end
end

@testitem "Hazard: one exponential gives exp(-x) and expm1(-x)" begin
    using ComposableRecurrences, ForwardDiff
    CR = ComposableRecurrences
    xs = (-3.0, -1.0e-12, 0.0, 1.0e-12, 0.4999, 0.5, 0.5001, 5.0, 40.0, Inf)
    for x in (xs..., Float32.(xs)...)
        e, em = CR._exp_neg(x)
        @test e ≈ exp(-x) && em ≈ expm1(-x)
        @test typeof(e) === typeof(x) && typeof(em) === typeof(x)
        d = ForwardDiff.Dual(x, one(x))
        de, dem = CR._exp_neg(d)
        @test ForwardDiff.value(
            de
        ) ≈ exp(-x) && ForwardDiff.value(dem) ≈ expm1(-x)
        @test ForwardDiff.partials(de)[1] ≈ -exp(-x)
        @test ForwardDiff.partials(dem)[1] ≈ -exp(-x)
    end
    @test all(isnan, CR._exp_neg(NaN))
    # Other numbers take both exponentials.
    @test CR._exp_neg(big(0.25)) == (exp(-big(0.25)), expm1(-big(0.25)))
end

@testitem "Depletion: a bare form among the modifiers is refused" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    g = [0.2, 0.3, 0.1]
    for form in (CR.Hazard(), CR.Hazard(0.7), CR.Floor(), CR.Truncate(0.1))
        name = string(nameof(typeof(form)))
        err = try
            Recurrence(g; modifiers = (form,))
            nothing
        catch e
            e
        end
        @test err isa ArgumentError
        @test occursin("Depletion(N, $name(...))", sprint(showerror, err))
        mods = (CR.Transform(+, 0.0), form)
        @test_throws ArgumentError Recurrence(g; modifiers = mods)
        @test Recurrence(g; modifiers = (CR.Depletion(100.0, form),)) isa
            Recurrence
    end
end

@testitem "Hazard: a subnormal population draws nothing from no infections" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    for T in (Float64, Float32)
        N = nextfloat(zero(T))
        θ = (; α = nothing, N)
        @test CR.step(CR.Hazard(), θ, zero(T), N) === (zero(T), N)
        @test CR.step(CR.Hazard(), θ, one(T), N) == (N, zero(T))
    end
end
