# Coefficients given by change points, checked against the dense
# `TimeVarying` array that repeats each value over its segment.

@testmodule PiecewiseChecks begin
    using ComposableRecurrences
    const CR = ComposableRecurrences

    # The segment of time `t` and the dense array of the change points `ps`
    # over `T` times, kernels padded with zeros to the longest.
    segment(starts, t) = findlast(<=(t), starts)
    pad(v, n) = [v; zeros(n - length(v))]
    function dense(ps, T)
        starts, vs = first.(ps), last.(ps)
        at(t) = vs[segment(starts, t)]
        v = first(vs)
        v isa Real && return [at(t) for t in 1:T]
        v isa PerStratum && return PerStratum(
            dense(starts .=> map(x -> x.x, vs), T)
        )
        if v isa AbstractVector
            n = maximum(length, vs)
            return reduce(hcat, [pad(at(t), n) for t in 1:T])
        end
        return cat([at(t) for t in 1:T]...; dims = ndims(v) + 1)
    end
    both(ps, T, I = CR.Secondary()) = (
        TimeVarying(ps, I), TimeVarying(dense(ps, T), I),
    )

    const T = 24
    const G = [[0.5, 0.3, 0.2], [0.2, 0.6, 0.1, 0.05], [0.1, 0.1, 0.4]]
    # Change points closer together than the kernel and far apart.
    const KS = [1 => G[1], 7 => G[2], 9 => G[3]]
    const GS = [
        1 => PerStratum([0.5 0.3 0.2; 0.4 0.4 0.1]),
        10 => PerStratum([0.1 0.2 0.3; 0.3 0.3 0.3]),
    ]
    const X = [1.0 + 0.3 * sin(k + t) for k in 1:2, t in 1:T]
    const R = [1.1 + 0.2 * cos(k * t) for k in 1:2, t in 1:T]
    const H = [1.0 2.0 1.5 0.5; 0.4 0.9 1.1 0.7]
end

@testitem "Change points: construction and checks" setup = [PiecewiseChecks] begin
    using ComposableRecurrences
    using ComposableRecurrences: Primary, Secondary
    CR = ComposableRecurrences
    (; KS, GS, dense) = PiecewiseChecks
    k = @inferred TimeVarying(KS)
    @test k isa TimeVarying{Secondary, <:CR._Piecewise{Matrix{Float64}}}
    @test k.x.starts == [1, 7, 9]
    # Shorter kernels are padded with zero weights.
    @test k.x.x == [0.5 0.2 0.1; 0.3 0.6 0.1; 0.2 0.1 0.4; 0.0 0.05 0.0]
    @test TimeVarying(KS, Primary()) isa TimeVarying{Primary, <:CR._Piecewise}
    # Numbers are stored as floats; couplings and per-stratum values stack.
    @test (@inferred TimeVarying([1 => 1, 5 => 2])).x.x == [1.0, 2.0]
    C = TimeVarying([1 => [1.0 0.0; 0.0 1.0], 4 => [0.5 0.5; 0.5 0.5]])
    @test size(C.x.x) == (2, 2, 2)
    @test TimeVarying(GS).x.x isa PerStratum{<:AbstractArray{Float64, 3}}
    # `TimeVarying` stays the outer wrapper.
    p = PerStratum(TimeVarying([1 => [1.0, 2.0], 3 => [3.0, 4.0]]))
    @test p.x.x.x == [1.0 3.0; 2.0 4.0]
    # Starts begin at 1 and rise; each is an integer; values share a form.
    @test_throws ArgumentError TimeVarying([2 => 1.0, 5 => 2.0])
    @test_throws ArgumentError TimeVarying([1 => 1.0, 5 => 2.0, 5 => 3.0])
    @test_throws ArgumentError TimeVarying([1 => 1.0, 4 => 2.0, 3 => 3.0])
    @test_throws ArgumentError TimeVarying([1.0 => 1.0])
    @test_throws ArgumentError TimeVarying(Pair{Int, Float64}[])
    @test_throws DimensionMismatch TimeVarying(
        [1 => ones(2, 2), 3 => ones(3, 3)]
    )
    @test_throws ArgumentError TimeVarying([1 => 1.0, 3 => [1.0]])
    # The slots check their shapes and indexing as for a dense array.
    @test_throws ArgumentError Recurrence(TimeVarying([1 => 0.5, 3 => 0.2]))
    @test_throws ArgumentError Recurrence(
        TimeVarying([1 => Pairwise(ones(2, 2, 2))])
    )
    @test_throws ArgumentError Recurrence([0.5]; coupling = TimeVarying(KS))
    @test_throws ArgumentError CR.Transform(
        +, TimeVarying([1 => 1.0, 3 => 2.0], Primary())
    )
    @test_throws DimensionMismatch Recurrence(TimeVarying(GS))(
        ones(3, 4); history = ones(3, 3)
    )
    @test occursin("change points [1, 7, 9]", CR._describe(TimeVarying(KS)))
    err = try
        TimeVarying([2 => 1.0, 5 => 2.0])
    catch e
        e
    end
    @test occursin("starts [2, 5]", sprint(showerror, err))
    # Pairs of an abstract type take the form their values share.
    q = TimeVarying([1 => PerStratum([0.1, 0.2]), 5 => PerStratum([1, 0])])
    @test q.x.x isa PerStratum{Matrix{Float64}}
    @test q.x.x.x == [0.1 1.0; 0.2 0.0]
    a = TimeVarying(Pair{Int, Any}[1 => [0.5, 0.5], 4 => [0.2, 0.8]])
    @test a.x.x == [0.5 0.2; 0.5 0.8]
    @test TimeVarying(Pair{Int, Any}[1 => 1, 4 => 2.5]).x.x == [1.0, 2.5]
    # `Pairwise` of change points is refused, as are Pairwise values above.
    @test_throws ArgumentError Pairwise(
        TimeVarying([1 => [1.0, 2.0], 3 => [3.0, 4.0]])
    )
    # `TimeVarying` takes neither another `TimeVarying` nor a value with no
    # time axis.
    @test_throws "cannot wrap another TimeVarying" TimeVarying(
        TimeVarying([1.0, 2.0])
    )
    @test_throws "TimeVarying wraps an array" TimeVarying(1.0)
end

@testitem "Change points: Convolution equals the dense kernel" tags = [:threads] setup = [ReferenceAD, PiecewiseChecks] begin
    using ComposableRecurrences
    using Base.ScopedValues: with
    CR = ComposableRecurrences
    (; KS, GS, X, T, both) = PiecewiseChecks
    for I in (CR.Secondary(), CR.Primary()), ps in (KS, GS), start in (
                1, 6, 9, 15,
            )
        p, d = both(ps, T, I)
        h = I isa CR.Primary ? nothing : X[:, 1:3]
        for stop in (start - 1, start + 2, T)
            @test Convolution(p)(X; history = h, start, stop) ≈
                Convolution(d)(X; history = h, start, stop)
        end
        ps === KS && @test Convolution(p)(X[1, :]; start) ≈ Convolution(d)(
            X[1, :]; start
        )
        @test Convolution(p)(X; history = h, gain = 0.5, add = 1.0) ≈
            Convolution(d)(X; history = h, gain = 0.5, add = 1.0)
        @test CR.contributions(Convolution(p), X; history = h, start) ≈
            CR.contributions(Convolution(d), X; history = h, start)
        with(CR.EXECUTOR => CR.Threaded(; min_work = 0, ntasks = 2)) do
            @test Convolution(p)(X; history = h) ≈ Convolution(d)(
                X; history = h
            )
        end
    end
    # Dual numbers take the same loops.
    using ForwardDiff
    f(form) = θ -> sum(Convolution(form([1 => θ[1:3], 5 => θ[4:6]], T))(X))
    pw(ps, T) = TimeVarying(ps, CR.Primary())
    dn(ps, T) = TimeVarying(PiecewiseChecks.dense(ps, T), CR.Primary())
    θ = [0.5, 0.3, 0.2, 0.1, 0.6, 0.3]
    @test ReferenceAD.gradient(f(pw), θ) ≈ ReferenceAD.gradient(f(dn), θ)
end

@testitem "Change points: Recurrence equals the dense kernel" tags = [:threads] setup = [PiecewiseChecks] begin
    using ComposableRecurrences
    using LinearAlgebra: I
    using Base.ScopedValues: with
    CR = ComposableRecurrences
    (; KS, GS, R, H, T, both) = PiecewiseChecks
    # Each indexing and piece set with a dense coupling, and with `I` for the
    # per-stratum kernels, whose strata then run apart.
    K = [0.9 0.1; 0.2 0.8]
    for ix in (CR.Secondary(), CR.Primary()), ps in (KS, GS)
        p, d = both(ps, T, ix)
        seed = (; history = H, start = ix isa CR.Primary ? 5 : 1)
        for C in (ps === GS ? (I, K) : (K,))
            rp, rd = Recurrence(p; coupling = C), Recurrence(d; coupling = C)
            @test rp(R; seed...) ≈ rd(R; seed...)
        end
        # A resumed call carries on through the change points: the stop
        # falls before a change point of each piece set (9 for KS, 10 for
        # GS), which the resumed run then crosses.
        rp, rd = Recurrence(p; coupling = K), Recurrence(d; coupling = K)
        y1, st = rp(R; seed..., stop = 8, record = CR.Resume())
        @test hcat(y1, rp(R; state = st)) ≈ rd(R; seed...)
        ps === KS && @test Recurrence(
            p
        )(R[1, :]; history = H[1, :], start = 5) ≈
            Recurrence(d)(R[1, :]; history = H[1, :], start = 5)
    end
    p, d = both(GS, T)
    with(CR.EXECUTOR => CR.Threaded(; min_work = 0, ntasks = 2)) do
        @test Recurrence(p; coupling = K)(R; history = H) ≈
            Recurrence(d; coupling = K)(R; history = H)
    end
    # A kernel from change points as a route.
    p, d = both(KS, T)
    rp = Recurrence(Pairwise(K => [0.3, 0.2], 0.5I => p))
    rd = Recurrence(Pairwise(K => [0.3, 0.2], 0.5I => d))
    @test rp(R; history = H) ≈ rd(R; history = H)
    # The last value holds past the dense array's end.
    long = vcat(R[1, :], R[1, :])
    d2 = TimeVarying(PiecewiseChecks.dense(KS, 2T))
    @test Recurrence(p)(long; history = H[1, :]) ≈ Recurrence(d2)(
        long; history = H[1, :]
    )
end

@testitem "Change points: one segment, a change after stop, a change every step" setup = [PiecewiseChecks] begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    (; G, X, R, H, T, both) = PiecewiseChecks
    cases = (
        [1 => G[2]],
        [1 => G[1], T + 5 => G[2]],
        [t => G[mod1(t, 3)] for t in 1:T],
    )
    for ix in (CR.Secondary(), CR.Primary()), ps in cases
        p, d = both(ps, T, ix)
        h = ix isa CR.Primary ? nothing : X[:, 1:3]
        @test Convolution(p)(X; history = h) ≈ Convolution(d)(X; history = h)
        @test Convolution(p)(X; history = h, start = 5, stop = 9) ≈
            Convolution(d)(X; history = h, start = 5, stop = 9)
        start = ix isa CR.Primary ? 5 : 1
        @test Recurrence(p)(R; history = H, start) ≈ Recurrence(d)(
            R; history = H, start
        )
    end
    # One segment is the fixed kernel.
    p = TimeVarying([1 => G[2]])
    @test Convolution(p)(X; history = X[:, 1:3]) ≈ Convolution(G[2])(
        X; history = X[:, 1:3]
    )
    @test Recurrence(p)(R; history = H) ≈ Recurrence(G[2])(R; history = H)
    p = TimeVarying([1 => G[2]], CR.Primary())
    @test Convolution(p)(X) ≈ Convolution(G[2])(X)
    @test Recurrence(p)(R; history = H, start = 5) ≈ Recurrence(G[2])(
        R; history = H, start = 5
    )
end

@testitem "Change points: couplings and parameters equal the dense form" setup = [PiecewiseChecks] begin
    using ComposableRecurrences
    using ComposableRecurrences: Depletion, Transform
    CR = ComposableRecurrences
    (; R, H, T, both) = PiecewiseChecks
    g = [0.5, 0.3, 0.2]
    Cp, Cd = both([1 => [0.9 0.1; 0.2 0.8], 8 => [0.6 0.0; 0.1 0.5]], T)
    @test Recurrence(g; coupling = Cp)(R; history = H) ≈
        Recurrence(g; coupling = Cd)(R; history = H)
    ap, ad = both([1 => 0.3, 9 => -0.1], T)
    bp, bd = both([1 => PerStratum([0.1, 0.2]), 5 => PerStratum([0.3, 0.0])], T)
    np, nd = both([1 => 60.0, 12 => 80.0], T)
    for (mp, md) in (
            ((Transform(+, ap),), (Transform(+, ad),)),
            ((Transform(+, bp),), (Transform(+, bd),)),
            (
                (Depletion(np; pools = (S = 50.0,)),),
                (Depletion(nd; pools = (S = 50.0,)),),
            ),
            ((Transform(*, bp),), (Transform(*, bd),)),
            ((Transform(clamp, ap, 2.0),), (Transform(clamp, ad, 2.0),)),
        )
        @test Recurrence(g; modifiers = mp)(R; history = H) ≈
            Recurrence(g; modifiers = md)(R; history = H)
    end
    # Integer per-stratum values are made floats, as a dense array's are.
    ints = [1 => PerStratum([60, 70]), 12 => PerStratum([80, 90])]
    floats = [1 => PerStratum([60.0, 70.0]), 12 => PerStratum([80.0, 90.0])]
    ni, nf = TimeVarying(ints), TimeVarying(PiecewiseChecks.dense(floats, T))
    run(N) = Recurrence(g; modifiers = (Depletion(N; pools = (S = 50.0,)),))(
        R; history = H
    )
    @test run(ni) ≈ run(nf)
    @test CR.param(ap, 1, 8) == 0.3 && CR.param(ap, 1, 9) == -0.1
    @test CR.param(bp, 2, 30) == 0.0
    x̄ = (; x = (; x = zeros(2), starts = nothing))
    CR.add_param!(x̄, ap, 1.5, 1, 10)
    @test x̄.x.x == [0.0, 1.5]
    @test_throws ArgumentError CR.Flow(
        :O => 0, TimeVarying([1 => 0.2, 3 => 1.5]); form = CR.Share()
    )
    @test CR.Flow(
        :O => 0, TimeVarying([1 => 0.2, 3 => 0.5]); form = CR.Share()
    ).demand isa TimeVarying
end

@testitem "Adjoint: coefficients from change points" tags = [:threads] setup = [AdjointCheck, PiecewiseChecks] begin
    using ComposableRecurrences
    using ComposableRecurrences: Derived
    using Base.ScopedValues: with
    (; KS, GS, X, R, H, T) = PiecewiseChecks
    # Each indexing and piece set once, with the start at the first step for
    # one piece set and after a change point for the other. The Recurrence
    # and the constant-kernel checks run for two of them: Secondary() kernels
    # with a dense coupling, and Primary() per-stratum ones with `I`.
    K = [0.9 0.1; 0.2 0.8]
    for ix in (CR.Secondary(), CR.Primary()), ps in (KS, GS)
        start = ps === KS ? 1 : 8
        c = Convolution(TimeVarying(ps, ix))
        h = ix isa CR.Primary ? nothing : X[:, 1:2]
        @test pullback_matches(c, X, true, nothing, h, start, nothing)
        @test pullback_matches(c, X, 0.5, 1.0, h, start, 15)
        (ix isa CR.Primary) == (ps === GS) || continue
        @test constant_kernel_matches(c, X, true, nothing, h, start, nothing)
        seed = ix isa CR.Primary ? 5 : start
        r = Recurrence(TimeVarying(ps, ix); coupling = ps === GS ? I : K)
        @test pullback_matches(r, recargs(R, nothing, H; start = seed)...)
        @test constant_kernel_matches(
            r, recargs(R, nothing, H; start = seed)...
        )
    end
    g = [0.5, 0.3, 0.2]
    C = TimeVarying([1 => [0.9 0.1; 0.2 0.8], 8 => [0.6 0.0; 0.1 0.5]])
    @test pullback_matches(
        Recurrence(g; coupling = C), recargs(R, nothing, H)...
    )
    a = TimeVarying([1 => 0.3, 9 => -0.1])
    b = TimeVarying([1 => PerStratum([0.1, 0.2]), 5 => PerStratum([0.3, 0.0])])
    mods = (
        CR.Transform(+, a), CR.Transform(+, b), CR.Transform(
            *, Derived(exp, a)
        ),
    )
    @test pullback_matches(
        Recurrence(g; modifiers = mods), recargs(R, nothing, H)...
    )
    # The lag contributions, and a route that reads its kernel step by step.
    for ix in (CR.Secondary(), CR.Primary()), ps in (KS, GS)
        (ix isa CR.Primary) == (ps === GS) || continue
        op = CR._Contributions(
            Convolution(TimeVarying(ps, ix)), CR.Secondary()
        )
        h = ix isa CR.Primary ? nothing : X[:, 1:2]
        @test pullback_matches(op, X, 0.5, h, 1, nothing)
    end
    for ix in (CR.Secondary(), CR.Primary())
        r = Recurrence(Pairwise(K => [0.3, 0.2], 0.5I => TimeVarying(KS, ix)))
        @test pullback_matches(r, recargs(R, nothing, H; start = 5)...)
    end
    ex = CR.Threaded(; min_work = 0, ntasks = 2)
    with(CR.EXECUTOR => ex) do
        @test pullback_matches(
            Recurrence(TimeVarying(KS)), recargs(R, nothing, H)...
        )
        c = Convolution(TimeVarying(GS))
        @test pullback_matches(c, X, true, nothing, X[:, 1:2], 1, nothing)
    end
end

@testitem "Adjoint: a single series carries its value across change points" setup = [AdjointCheck, PiecewiseChecks] begin
    using ComposableRecurrences
    (; KS, GS, R, H) = PiecewiseChecks
    # One stratum with no modifiers carries its last value from step to
    # step, and in reverse its cotangent, across each change point of its
    # kernel; a gain, an add input and a late start shift what it carries.
    GS1 = [t => PerStratum(g.x[1:1, :]) for (t, g) in GS]
    for ix in (CR.Secondary(), CR.Primary()), ps in (KS, GS1), start in (
                1, 5, 8,
            )
        r = Recurrence(TimeVarying(ps, ix))
        one_row = ps === KS
        h = one_row ? H[1, :] : H[1:1, :]
        gain = one_row ? R[1, :] : R[1:1, :]
        seed = ix isa CR.Primary ? max(start, 5) : start
        @test pullback_matches(
            r, recargs(gain, 0.1 .* gain, h; start = seed)...
        )
        @test pullback_matches(r, recargs(gain, nothing, h; start = seed)...)
    end
    # Fixed kernels, from a late start, and with no history at all.
    g = [0.5, 0.3, 0.2]
    for k in (g, PerStratum(reshape(g, 1, :)))
        one_row = k isa Vector
        h = one_row ? H[1, :] : H[1:1, :]
        gain = one_row ? R[1, :] : R[1:1, :]
        r = Recurrence(k)
        @test pullback_matches(r, recargs(gain, 0.1 .* gain, h; start = 8)...)
        empty = one_row ? zeros(0) : zeros(1, 0)
        @test pullback_matches(r, recargs(gain, 0.1 .* gain, empty)...)
    end
    # A kernel with no lags reads no last value.
    @test pullback_matches(
        Recurrence(Float64[]), recargs(R[1, :], R[1, :], zeros(0))...
    )
end

@testitem "Change points: in-order reverse sums equal the @simd ones" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    # Numbers other than IEEE floats take plain loops; the sums agree.
    w, H = [0.2, 0.5, 0.3, 0.1], [0.1 * (i + 2k) for i in 1:9, k in 1:2]
    kb, H̄ = zeros(4), zeros(9, 2)
    CR._span_back!(kb, w, 0.7, H, H̄, 3, 2, 4, 2)
    kb2, H̄2 = zeros(BigFloat, 4), zeros(BigFloat, 9, 2)
    CR._span_back!(kb2, big.(w), 0.7, big.(H), H̄2, 3, 2, 4, 2)
    @test kb2 ≈ kb
    @test H̄2 ≈ H̄
    w̄, X̄ = zeros(4), zeros(9, 2)
    CR._tail_back!(w̄, X̄, w, H, 0.4, 1, 8, 1, 3)
    w̄2, X̄2 = zeros(BigFloat, 4), zeros(BigFloat, 9, 2)
    CR._tail_back!(w̄2, X̄2, big.(w), big.(H), 0.4, 1, 8, 1, 3)
    @test w̄2 ≈ w̄
    @test X̄2 ≈ X̄
end

@testitem "Piecewise: a kernel read oldest first is rebuilt from its parts" begin
    using ComposableRecurrences
    using ConstructionBase: constructorof
    CR = ComposableRecurrences
    g = CR._oldest_first(TimeVarying([1 => [0.2, 0.3], 5 => [0.3, 0.2]]))
    h = constructorof(typeof(g))(g.ks, g.starts)
    @test h isa typeof(g)
    @test h.cols == g.cols
end

@testitem "Recurrence: an empty history takes the layout of the input and a fixed number of strata" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    @test size(CR._fixed_history(ones(3), Val(2))) == (2, 0)
    @test size(CR._fixed_history(ones(3), nothing)) == (0,)
end
