# Redistribute: a share of each stratum's value moved to the others.
# Forward values against naive loops, ForwardDiff gradients through a
# recurrence, and each hand-written pullback against a local ForwardDiff
# Jacobian of the Step in the step's values, state and the modifier's own
# parameters.

@testitem "Redistribute: conserving, against a naive loop" begin
    using ComposableRecurrences, LinearAlgebra
    CR = ComposableRecurrences
    K = [9.0 0.2 0.1; 0.3 9.0 0.2; 0.1 0.4 9.0]
    Ktrue = K - Diagonal(diag(K))
    v = [4.0, 2.0, 1.0]
    # The movement of a kernel and an origin intensity, written out.
    function naive(ε)
        out = vec(sum(Ktrue; dims = 1))
        return [
            (1 - ε[p] * out[p]) * v[p] +
                sum(ε[q] * Ktrue[p, q] * v[q] for q in 1:3 if q != p)
                for p in 1:3
        ]
    end
    E = [0.1 0.3; 0.2 0.1; 0.05 0.2]
    for (ε, εv) in (
            (0.1, fill(0.1, 3)), ([0.1, 0.2, 0.05], [0.1, 0.2, 0.05]),
            (E, E[:, 2]),
        )
        M = CR._kernel_movement(K, ε)
        @test M isa (ε isa AbstractMatrix ? TimeVarying : Matrix)
        # The kernel and intensity form builds the same movement.
        @test CR.Redistribute(K, ε).M == M
        @test CR.Redistribute(K, ε; leak = true) isa CR.Redistribute{true}
        x, s = copy(v), zeros(3)
        CR.forward!(CR.Redistribute(K, ε), CR.Step(), x, s, 2)
        @test x ≈ naive(εv)
        # What moves is conserved; the state is the arrivals in each stratum.
        @test sum(x) ≈ sum(v)
        @test s ≈ [
            sum(εv[q] * Ktrue[p, q] * v[q] for q in 1:3 if q != p) for p in 1:3
        ]
    end
    # The step is the product with the matrix.
    M = [0.7 0.2 0.0; 0.2 0.5 0.4; 0.1 0.3 0.6]
    x, s = copy(v), zeros(3)
    CR.forward!(CR.Redistribute(M), CR.Step(), x, s, 1)
    @test x ≈ M * v
    @test s ≈ M * v .- diag(M) .* v
end

@testitem "Redistribute: pullback with a zero state cotangent at some strata" setup = [ReferenceAD] begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    M = [0.7 0.2 0.1; 0.2 0.5 0.3; 0.1 0.3 0.6]
    v = [4.0, 2.0, 1.0]
    function step(x)
        Mx, vx = reshape(x[1:9], 3, 3), x[10:12]
        vv, ss = copy(vx), zeros(eltype(x), 3)
        CR.forward!(CR.Redistribute(Mx), CR.Step(), vv, ss, 1)
        return vcat(vv, ss)
    end
    J = ReferenceAD.jacobian(step, vcat(vec(M), v))
    # Zero state cotangents at the first and last strata, and at all of
    # them: each gives the transposed Jacobian's product.
    for s̄0 in ([0.0, -0.2, 0.0], zeros(3), [0.3, -0.2, 0.5])
        v̄0 = [0.7, 0.1, -0.4]
        expected = transpose(J) * vcat(v̄0, s̄0)
        m̄ = (; M = zeros(3, 3))
        grads = (; piece = m̄, v = copy(v̄0), s = copy(s̄0))
        CR.pullback!(grads, CR.Redistribute(M), CR.Step(), v, zeros(3), 1)
        @test vcat(vec(m̄.M), grads.v) ≈ expected
        @test grads.s == zeros(3)
        # A time-varying matrix and no mirror give the same input cotangent.
        tv = CR.Redistribute(TimeVarying(cat(M, M; dims = 3)))
        gt = (; piece = nothing, v = copy(v̄0), s = copy(s̄0))
        CR.pullback!(gt, tv, CR.Step(), v, zeros(3), 2)
        @test gt.v ≈ expected[10:12]
    end
end

@testitem "Redistribute: a movement that varies over time" setup = [ReferenceAD] begin
    using ComposableRecurrences: Derived
    using ComposableRecurrences, ForwardDiff
    CR = ComposableRecurrences
    K = [0.0 0.3 0.1; 0.2 0.5 0.5; 0.4 0.2 0.0]
    E = [0.1 0.2; 0.3 0.05; 0.15 0.25]
    M = CR.Redistribute(K, E).M
    # Read from the kernel and the intensity, it equals the dense matrix of
    # each time's intensity, and its columns sum to one.
    @test size(M.x) == (3, 3, 2)
    slice(t) = [M.x[p, q, t] for p in 1:3, q in 1:3]
    for t in 1:2
        @test slice(t) ≈ CR.Redistribute(K, E[:, t]).M
        @test vec(sum(slice(t); dims = 1)) ≈ ones(3)
    end
    v, s̄0, v̄0 = [4.0, 2.0, 1.0], [0.3, -0.2, 0.5], [0.7, 0.1, -0.4]
    # The step and its pullback in the kernel and the intensity, against a
    # local Jacobian of the step built from them.
    function step(x, t)
        Kx, Ex, vx = reshape(x[1:9], 3, 3), reshape(x[10:15], 3, 2), x[16:18]
        vv, ss = copy(vx), zeros(eltype(x), 3)
        CR.forward!(CR.Redistribute(Kx, Ex), CR.Step(), vv, ss, t)
        return vcat(vv, ss)
    end
    for t in 1:2
        x = vcat(vec(K), vec(E), v)
        J = ReferenceAD.jacobian(y -> step(y, t), x)
        expected = transpose(J) * vcat(v̄0, s̄0)
        m̄ = (; M = (; x = (; K = zeros(3, 3), E = zeros(3, 2))))
        grads = (; piece = m̄, v = copy(v̄0), s = copy(s̄0))
        CR.pullback!(grads, CR.Redistribute(M), CR.Step(), v, zeros(3), t)
        x̄ = m̄.M.x
        @test vcat(vec(x̄.K), vec(x̄.E), grads.v) ≈ expected
        @test grads.s == zeros(3)
        # The value's cotangent matches the dense matrix of that time's.
        gm = (; piece = nothing, v = copy(v̄0), s = copy(s̄0))
        CR.pullback!(gm, CR.Redistribute(slice(t)), CR.Step(), v, zeros(3), 1)
        @test grads.v ≈ gm.v
    end
    # As a coupling on its own, as a spill reads it, it is the slice's
    # product, and with no mirror the pullback still gives the input's
    # cotangent.
    @test ndims(M.x) == 3
    for t in 1:2
        q = zeros(3)
        CR.forward!(M, CR.Pressure(), q, v, t)
        @test q ≈ slice(t) * v
        g0 = (; piece = nothing, v = copy(v̄0), s = copy(s̄0))
        CR.pullback!(g0, CR.Redistribute(M), CR.Step(), v, zeros(3), t)
        gd = (; piece = nothing, v = copy(v̄0), s = copy(s̄0))
        CR.pullback!(gd, CR.Redistribute(slice(t)), CR.Step(), v, zeros(3), 1)
        @test g0.v ≈ gd.v
    end
    # Its columns sum to one by construction, so Init does not check them.
    r = Recurrence([0.5]; modifiers = (CR.Redistribute(M),))
    @test size(@inferred(r(ones(3, 2); history = ones(3, 1)))) == (3, 2)
    @test_throws DimensionMismatch CR.Redistribute(K, ones(2, 2)).M
    # The parameter forms the kernel-and-intensity Redistribute took: a
    # PerStratum vector and strata × time matrix read as what they hold, and
    # any other parameter at each origin and time.
    entries(X) = [X.x[p, q, t] for p in 1:3, q in 1:3, t in 1:2]
    @test CR.Redistribute(K, PerStratum(E[:, 1])).M == CR.Redistribute(
        K, E[:, 1]
    ).M
    @test entries(CR.Redistribute(K, TimeVarying(PerStratum(E))).M) == entries(
        M
    )
    D = CR.Redistribute(K, Derived(exp, TimeVarying(PerStratum(log.(E))))).M
    @test entries(D) ≈ entries(M)
    @test entries(CR.Redistribute(K, TimeVarying([0.1, 0.2])).M) ≈
        entries(CR.Redistribute(K, [0.1 0.2; 0.1 0.2; 0.1 0.2]).M)
    @test_throws "ε is one value" CR.Redistribute(K, "fast").M
    @test_throws "S × S kernel matrix" CR.Redistribute([0.1, 0.2], 0.1).M
    # A parameter's strata are checked when the run starts.
    r3 = Recurrence([0.5]; modifiers = (CR.Redistribute(K, D.x.E),))
    @test size(r3(ones(3, 2); history = ones(3, 1))) == (3, 2)
    short = CR.Redistribute(K, Derived(exp, PerStratum([0.0, 0.0])))
    @test_throws DimensionMismatch Recurrence([0.5]; modifiers = (short,))(
        ones(3, 2); history = ones(3, 1)
    )
    # With one stratum nothing moves: the value passes on, the arrivals are
    # zero, and the kernel and intensity get no gradient.
    one = CR.Redistribute(fill(0.4, 1, 1), [0.2 0.3])
    x, s = [2.0], [5.0]
    CR.forward!(one, CR.Step(), x, s, 2)
    @test x == [2.0] && s == [0.0]
    m̄ = (; M = (; x = (; K = zeros(1, 1), E = zeros(1, 2))))
    g1 = (; piece = m̄, v = [0.7], s = [0.3])
    CR.pullback!(g1, one, CR.Step(), [2.0], zeros(1), 2)
    @test g1.v == [0.7] && g1.s == [0.0]
    @test all(iszero, m̄.M.x.K) && all(iszero, m̄.M.x.E)
end

@testitem "Redistribute: checks its matrix" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    M = [0.9 0.2 0.0; 0.1 0.7 0.3; 0.0 0.1 0.7]
    @test_throws DimensionMismatch CR.Redistribute(ones(2, 3))
    @test_throws DimensionMismatch CR.Redistribute(TimeVarying(ones(2, 3, 4)))
    @test_throws "M is an S × S matrix" CR.Redistribute([0.5, 0.5])
    @test_throws "a TimeVarying coupling" CR.Redistribute(
        TimeVarying(ones(2, 2))
    )
    @test_throws DimensionMismatch CR.Redistribute(M, ones(2, 2))
    @test_throws "S × S kernel matrix" CR.Redistribute([0.1, 0.2], 0.1)
    @test_throws "leak is true or false" CR.Redistribute{1}(M)
    # The leak flag is a type parameter; the constructor is still inferred,
    # so a scalar held in the matrix keeps its gradient under Enzyme.
    @test @inferred(CR.Redistribute(M)) isa CR.Redistribute{false}
    leaky_redistribute(M) = ComposableRecurrences.Redistribute(M; leak = true)
    @test @inferred(leaky_redistribute(M)) isa CR.Redistribute{true}
    # So is the kernel and intensity form, for each kind of intensity.
    K = [0.0 0.3 0.1; 0.2 0.0 0.5; 0.4 0.2 0.0]
    E = [0.1 0.2; 0.3 0.05; 0.15 0.25]
    for ε in (
            0.1, [0.1, 0.2, 0.05], E, PerStratum([0.1, 0.2, 0.05]),
            TimeVarying(PerStratum(E)), TimeVarying([0.1, 0.2]),
            CR.Derived(exp, TimeVarying(PerStratum(log.(E)))), 0.1 * CR.Recent(
                3
            ),
        )
        @test @inferred(CR.Redistribute(K, ε)) isa CR.Redistribute{false}
        leaky_movement(K, ε) = ComposableRecurrences.Redistribute(
            K, ε; leak = true
        )
        @test @inferred(leaky_movement(K, ε)) isa CR.Redistribute{true}
    end
    # A leak flag from a variable goes in as the type parameter.
    for leak in (false, true)
        r = @inferred CR.Redistribute{leak}(M)
        @test r isa CR.Redistribute{leak}
        @test r.M == M
        @test CR.Redistribute(M; leak) isa CR.Redistribute{leak}
    end
    @test_throws TypeError CR.Redistribute(M; leak = 1)
    # The matrix is checked against the strata and its columns once per
    # call, in Init, and on a resumed state.
    r = Recurrence([0.5, 0.5]; modifiers = (CR.Redistribute(M),))
    @test_throws "coupling is (3, 3), expected (2, 2)" r(
        ones(2, 4); history = ones(2, 2)
    )
    r2 = Recurrence(
        [0.5, 0.5]; modifiers = (CR.Redistribute(M[1:2, 1:2] ./ [1.0 0.9]),)
    )
    _, state = r2(
        ones(2, 4); history = ones(2, 2), stop = 2, record = CR.Resume()
    )
    @test_throws DimensionMismatch r(ones(2, 4); state)
    # Columns that do not sum to one are an error unless they may leak, and
    # a leaky column may still not sum to more than one.
    lost = [0.8 0.2 0.0; 0.1 0.7 0.3; 0.0 0.1 0.6]
    for (m, msg) in (
            (CR.Redistribute(lost), "must sum to one"),
            (
                CR.Redistribute(TimeVarying(cat(M, lost; dims = 3))),
                "must sum to one",
            ),
            (
                CR.Redistribute(lost .+ 0.2; leak = true),
                "must sum to at most one",
            ),
        )
        r = Recurrence([0.5]; modifiers = (m,))
        @test_throws msg r(ones(3, 2); history = ones(3, 1))
    end
    leaky = Recurrence([0.5]; modifiers = (CR.Redistribute(lost; leak = true),))
    y = leaky(ones(3, 1); history = ones(3, 1))
    @test vec(y) ≈ 0.5 .* vec(sum(lost; dims = 2))
    @test sum(y) < 1.5
end

@testitem "Redistribute pullback matches the local Jacobian" setup = [ModifierChecks] begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    v, s = [4.0, 2.0, 1.0], [0.3, 0.1, 0.2]
    M = [0.7, 0.2, 0.1, 0.2, 0.5, 0.3, 0.0, 0.4, 0.6]
    c = ModifierChecks.check_pullback(
        θ -> CR.Redistribute(reshape(θ, 3, 3)), M, v, s, 1
    )
    @test c.v && c.s && c.θ
    @test all(!iszero, c.θ̄)
    # A matrix per time reads its slice at `t`.
    MT = vcat(M, 0.9 .* M)
    for t in (1, 2)
        c = ModifierChecks.check_pullback(
            θ -> CR.Redistribute(TimeVarying(reshape(θ, 3, 3, 2))), MT, v, s, t
        )
        @test c.v && c.s && c.θ
        @test all(iszero, c.θ̄[(9 * (2 - t) + 1):(9 * (3 - t))])
    end
    # A kernel's movement, read through its intensity at `t`.
    KE = [
        0.0,
        0.3,
        0.1,
        0.2,
        0.0,
        0.4,
        0.1,
        0.2,
        0.0,
        0.3,
        0.2,
        0.6,
        0.5,
        0.4,
        0.1,
    ]
    for t in (1, 2)
        c = ModifierChecks.check_pullback(
            θ -> CR.Redistribute(
                reshape(θ[1:9], 3, 3), reshape(θ[10:15], 3, 2)
            ),
            KE, v, s, t
        )
        @test c.v && c.s && c.θ
    end
end

@testitem "Redistribute: a movement's pullback matches the general one" setup = [ModifierChecks] begin
    using ComposableRecurrences, Random
    CR = ComposableRecurrences
    # The movement's own pullback against the general one through its
    # entries: an intensity per origin and time or a parameter over time,
    # a constant `K` or intensity (a `nothing` mirror), and some state
    # cotangents zero, which skip the diagonal.
    rng = Xoshiro(3)
    general = Tuple{Any, CR.Redistribute, CR.Step, Any, Any, Any}
    flat(x::Base.RefValue) = [x[]]
    flat(x::AbstractArray) = vec(copy(x))
    flat(::Nothing) = Float64[]
    flat(x::NamedTuple) = reduce(vcat, map(flat, values(x)); init = Float64[])
    for n in (2, 3, 5), per_origin in (true, false),
            constant in (:none, :K, :E), zero_some in (false, true)
        K = rand(rng, n, n) .* 0.2
        ε = per_origin ? rand(rng, n, 4) .* 0.5 :
            TimeVarying(rand(rng, 4) .* 0.5)
        m = CR.Redistribute(K, ε)
        v, v̄0, s̄0 = rand(rng, n), randn(rng, n), randn(rng, n)
        zero_some && (s̄0[1:2:end] .= 0)
        function run(f)
            x̄ = ModifierChecks.mirror(m).M.x
            x̄ = (;
                K = constant === :K ? nothing : x̄.K,
                E = constant === :E ? nothing : x̄.E,
            )
            g = (; piece = (; M = (; x = x̄)), v = copy(v̄0), s = copy(s̄0))
            f(g)
            return g.v, g.s, flat(x̄)
        end
        fused = run(g -> CR.pullback!(g, m, CR.Step(), v, zeros(n), 3))
        ref = run(
            g -> invoke(
                CR.pullback!, general, g, m, CR.Step(), v, zeros(n), 3
            )
        )
        for (a, b) in zip(fused, ref)
            @test a ≈ b atol = 1.0e-13
        end
    end
end
