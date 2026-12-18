# The built-in modifiers together: the piece interface, gradients through a
# recurrence, inference, wrapper nesting and parameter shapes.

@testitem "Built-in modifiers implement the piece interface" begin
    using ComposableRecurrences, Interfaces
    CR = ComposableRecurrences
    for T in (CR.Depletion, CR.Hazard, CR.Floor, CR.Transform, CR.Redistribute)
        @test Interfaces.implements(CR.PieceInterface, T)
    end
end

@testitem "Built-in modifiers: ForwardDiff through a recurrence" setup = [ReferenceAD] begin
    using ComposableRecurrences, ForwardDiff
    CR = ComposableRecurrences
    g = [0.3, 0.5, 0.2]
    h = [1.0 2.0 3.0; 0.5 1.0 1.0; 0.0 0.0 1.0]
    K = [0.0 0.2 0.1; 0.3 0.0 0.2; 0.1 0.4 0.0]
    R = [2.0 1.9 1.8 1.7 1.6; 1.2 1.3 1.4 1.5 1.6; 0.8 0.9 1.0 1.1 1.2]
    w = reshape(range(0.5, 2.0; length = 15), 3, 5)
    function loss(θ)
        mods = (
            CR.Redistribute(K, θ[1]),
            CR.Depletion(
                PerStratum(θ[2:4]), CR.Hazard(θ[5]);
                pools = (
                    S = PerStratum(max.(θ[2:4] .- vec(sum(h; dims = 2)), 0)),
                )
            ),
            CR.Transform(+, θ[6]),
            CR.Transform(clamp, 0.0, θ[7]),
        )
        return sum(w .* Recurrence(g; modifiers = mods)(R; history = h))
    end
    θ = [0.05, 300.0, 200.0, 150.0, 1.2, 0.3, 50.0]
    ∇ = ReferenceAD.gradient(loss, θ)
    fd = map(eachindex(θ)) do i
        e = zeros(length(θ))
        e[i] = 1.0e-6 * max(1.0, abs(θ[i]))
        (loss(θ + e) - loss(θ - e)) / (2e[i])
    end
    @test ∇ ≈ fd rtol = 1.0e-5
    @test all(!iszero, ∇[1:6])
end

@testitem "Wrapper nesting is normalised" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    S, L, T = 2, 3, 6
    G = rand(S, L, T)
    B = rand(S, T)
    h = rand(S, L)
    R = 1 .+ rand(S, T)
    # Either order builds one object, TimeVarying outermost.
    for I in (CR.Secondary(), CR.Primary())
        a = TimeVarying(PerStratum(G), I)
        b = PerStratum(TimeVarying(G, I))
        @test typeof(a) === typeof(b) && a.x.x === b.x.x
    end
    P4 = rand(S, S, L, T)
    pa = Recurrence(TimeVarying(Pairwise(P4)))
    pb = Recurrence(Pairwise(TimeVarying(P4)))
    @test typeof(pa) === typeof(pb) && pa.kernel.x.x === pb.kernel.x.x
    @test pa(R; history = h) == pb(R; history = h)
    ra = Recurrence(TimeVarying(PerStratum(G)))
    rb = Recurrence(PerStratum(TimeVarying(G)))
    @test typeof(ra) === typeof(rb) && ra.kernel.x.x === rb.kernel.x.x
    @test ra(R; history = h) == rb(R; history = h)
    ca = Convolution(TimeVarying(PerStratum(G), CR.Primary()))
    cb = Convolution(PerStratum(TimeVarying(G, CR.Primary())))
    @test typeof(ca) === typeof(cb)
    @test ca(R) == cb(R)
    # And for modifier parameters.
    for build in (
            b -> CR.Transform(+, b), b -> CR.Depletion(b), b -> CR.Transform(
                clamp, 0.0, b
            ),
        )
        ma, mb = build(TimeVarying(PerStratum(B))), build(
                PerStratum(TimeVarying(B))
            )
        @test typeof(ma) === typeof(mb)
        g = [0.3, 0.2, 0.1]
        @test Recurrence(g; modifiers = (ma,))(R; history = h) ==
            Recurrence(g; modifiers = (mb,))(R; history = h)
    end
end

@testitem "Built-in modifiers: a Recurrence infers its return type" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    K = [0.0 0.3; 0.2 0.0]
    # Depletion nests a form struct in a modifier tuple in the Recurrence,
    # a depth that inference's recursion limit can widen to `Any`.
    for m in (
            CR.Depletion(100.0),
            CR.Depletion(100.0, CR.Floor()),
            CR.Depletion(
                PerStratum([100.0, 50.0]), CR.Hazard(1.5);
                pools = (S = PerStratum([97.0, 46.0]),)
            ),
            CR.Transform(
                +, 0.5
            ), CR.Transform(clamp, 0.0, 5.0), CR.Redistribute(K, 0.1),
        )
        r = Recurrence([0.5, 0.5]; modifiers = (m,))
        @test (@inferred r(fill(1.1, 2, 6); history = ones(2, 2))) isa
            Matrix{Float64}
    end
    r = Recurrence(
        Float32[0.5, 0.5];
        modifiers = (CR.Depletion(100.0f0), CR.Transform(clamp, 0.0f0, 5.0f0))
    )
    @test (@inferred r(fill(1.1f0, 6); history = ones(Float32, 2))) isa
        Vector{Float32}
end

@testitem "Modifiers: a user modifier's parameters are checked against the strata" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    struct Scale{A}
        a::A
    end
    CR.step(::Scale, θ, v, s) = (v * θ.a, s)
    CR.init(::Scale, θ, history) = 0
    # Two values per group, one group per pair of strata.
    struct PairScale{A}
        a::A
    end
    CR.blocks(::PairScale) = (2, 0)
    CR.step(::PairScale, θ, v, s) = ((v[1] * θ.a, v[2] * θ.a), ())
    run(m, S) = Recurrence([0.4, 0.3]; modifiers = (m,))(
        fill(1.2, S, 4); history = ones(S, 2)
    )
    @test size(run(Scale(PerStratum([0.5, 0.8, 1.1])), 3)) == (3, 4)
    @test_throws DimensionMismatch("a has 4 strata, expected 3") run(
        Scale(PerStratum([1.0, 2.0, 3.0, 4.0])), 3
    )
    @test_throws DimensionMismatch("a has 2 strata, expected 3") run(
        Scale(PerStratum([1.0, 2.0])), 3
    )
    @test_throws DimensionMismatch("a has 2 strata, expected 3") run(
        Scale(TimeVarying(PerStratum(ones(2, 4)))), 3
    )
    @test_throws DimensionMismatch("a has 2 strata, expected 3") run(
        Scale(CR.Derived(*, 2.0, PerStratum([1.0, 2.0]))), 3
    )
    # A blockwise modifier's parameters have one entry per group.
    @test size(run(PairScale(PerStratum([0.5, 0.8])), 4)) == (4, 4)
    @test_throws DimensionMismatch("a has 4 groups, expected 2") run(
        PairScale(PerStratum(ones(4))), 4
    )
    @test_throws DimensionMismatch("a has 3 groups, expected 2") run(
        PairScale(CR.Derived(*, 2.0, PerStratum(ones(3)))), 4
    )
    # Strata that do not split into groups are reported as such, not as a
    # parameter mismatch.
    @test_throws r"multiple of 2 strata" run(PairScale(PerStratum(ones(2))), 3)
    # A whole-step modifier is checked only against the rows it declares.
    struct Mix{A}
        a::A
    end
    function CR.forward!(m::Mix, ::CR.Step, v, s, t)
        v .*= CR.param.(Ref(m.a), eachindex(v), t)
        return nothing
    end
    # Undeclared, it is not checked: two rows run on two strata.
    @test size(run(Mix(PerStratum([1.0, 2.0])), 2)) == (2, 4)
    # A bare array read with param says which wrappers to use.
    @test_throws ArgumentError run(Mix([1.0, 2.0, 3.0]), 3)
    @test_throws r"PerStratum\(x\).*TimeVarying\(x\)" run(
        Mix([1.0, 2.0, 3.0]), 3
    )
    CR.param_rows(::Mix, S) = S
    @test size(run(Mix(PerStratum([0.5, 0.8, 1.1])), 3)) == (3, 4)
    # A scalar field has no rows to check.
    @test size(run(Mix(0.5), 3)) == (3, 4)
    @test_throws DimensionMismatch("a has 2 rows, expected 3") run(
        Mix(PerStratum([1.0, 2.0])), 3
    )
    @test_throws DimensionMismatch("a has 2 rows, expected 3") run(
        Mix(TimeVarying(PerStratum(ones(2, 4)))), 3
    )
    # A resumed call checks the same rows.
    good = Recurrence([0.4, 0.3]; modifiers = (Mix(PerStratum(ones(3))),))
    (; state) = good(
        fill(1.2, 3, 4); history = ones(3, 2), record = CR.Resume()
    )
    short = Recurrence([0.4, 0.3]; modifiers = (Mix(PerStratum(ones(2))),))
    @test_throws DimensionMismatch("a has 2 rows, expected 3") short(
        fill(1.2, 3, 8); state
    )
    # A declaration of `nothing` skips the check.
    CR.param_rows(::Mix, S) = nothing
    @test size(run(Mix(PerStratum([1.0, 2.0])), 2)) == (2, 4)
    # The built-in modifiers keep their own checks and messages.
    @test_throws DimensionMismatch("θ has 4 strata, expected 3") run(
        CR.Transform(*, PerStratum(ones(4))), 3
    )
    @test size(run(CR.Depletion(PerStratum([50.0, 60.0, 70.0])), 3)) == (3, 4)
    # A scalar or time-only parameter has no strata to check.
    @test size(run(Scale(TimeVarying(fill(0.5, 4))), 3)) == (3, 4)
    @test size(run(Scale(0.5), 3)) == (3, 4)
    # The check walks a modifier's fields without allocating.
    m = Scale(PerStratum([0.5, 0.8, 1.1]))
    CR._check_modifier_params(m, 3)
    @test (@allocated CR._check_modifier_params(m, 3)) == 0
end

@testitem "Shapes with one reading need no wrapper; shapes with two name both" begin
    using ComposableRecurrences, Test
    CR = ComposableRecurrences
    R, h = fill(1.1, 2, 6), ones(2, 2)
    # A modifier parameter's matrix is strata × time.
    rate = [0.1 * k + 0.01 * t for k in 1:2, t in 1:6]
    bare = CR.Transform(+, rate)
    wrapped = CR.Transform(+, TimeVarying(PerStratum(rate)))
    @test typeof(bare) == typeof(wrapped)
    @test all(CR.param(bare.θ, k, t) == rate[k, t] for k in 1:2, t in 1:6)
    @test Recurrence([0.5]; modifiers = (bare,))(R; history = h) ==
        Recurrence([0.5]; modifiers = (wrapped,))(R; history = h)
    # As are the matrices in a tuple of parameters and in clamp's bounds.
    pair = CR.Transform((v, θ...) -> v + θ[1] * θ[2], (rate, 2.0))
    @test pair.θ[1] isa TimeVarying
    bounds = CR.Transform(clamp, 0.0, fill(2.0, 2, 6))
    @test bounds.θ[2] isa TimeVarying
    # A coupling's third axis is time.
    C2 = cat([0.9 0.1; 0.2 0.8], [0.8 0.2; 0.3 0.7]; dims = 3)
    C = C2[:, :, [1, 2, 1, 2, 1, 2]]
    @test Recurrence([0.5]; coupling = C)(R; history = h) ==
        Recurrence([0.5]; coupling = TimeVarying(C))(R; history = h)
    # A vector parameter, a kernel matrix and a three-dimensional kernel
    # have two readings, and the error names both.
    @test_throws "one value per stratum or one per time" CR.Transform(
        +, [0.1, 0.2]
    )
    @test_throws "lags × time" Recurrence(ones(2, 3))
    @test_throws "strata × strata × lags" Convolution(ones(2, 3, 4))
end

@testitem "Shapes with one reading: Depletion, Flow and Allocate take bare matrices" begin
    using ComposableRecurrences, Test
    CR = ComposableRecurrences
    S, T = 3, 6
    R = [1.2 + 0.05 * k + 0.01 * t for k in 1:S, t in 1:T]
    h = [1.0 + 0.1 * k for k in 1:S, l in 1:2]
    wrap(x) = TimeVarying(PerStratum(x))
    run(m) = Recurrence([0.5, 0.3]; modifiers = (m,))(R; history = h)
    # A population and a flow's demand over strata and time, not symmetric,
    # so a transposed read would show.
    N = [100.0 + 10 * k + t for k in 1:S, t in 1:T]
    rate = [0.01 * k + 0.002 * t for k in 1:S, t in 1:T]
    pool(N, r) = CR.Depletion(
        N, CR.Hazard(; weights = (S = 1, V = 0.5)), CR.Flow(:S => :V, r);
        pools = (S = nothing, V = 0.0)
    )
    @test typeof(pool(N, rate)) == typeof(pool(wrap(N), wrap(rate)))
    @test run(pool(N, rate)) == run(pool(wrap(N), wrap(rate)))
    # A group's total and import fraction over groups and time, and an
    # import pattern over time.
    groups = [1:2, 3:3]
    total = [5.0 + g + 0.5 * t for g in 1:2, t in 1:T]
    frac = [0.1 * g + 0.01 * t for g in 1:2, t in 1:T]
    P = cat(fill([0.0 0.5 0.5; 0.5 0.0 0.5; 0.5 0.5 0.0], T)...; dims = 3)
    bare = CR.Allocate(groups, total; imports = (frac, P))
    wrapped = CR.Allocate(
        groups, wrap(total); imports = (wrap(frac), TimeVarying(P))
    )
    @test typeof(bare) == typeof(wrapped)
    @test run(bare) == run(wrapped)
    # A fixed S × S pattern stays a matrix.
    P1 = P[:, :, 1]
    fixed = CR.Allocate(groups, total; imports = (frac, P1))
    @test fixed.imports.pattern === P1
    @test run(fixed) == run(bare)
    # A vector still has two readings and is refused.
    @test_throws "one value per stratum or one per time" CR.Flow(
        :S => :V, [0.1, 0.2]
    )
end
