# Lags: a kernel with weights on a few lags. Its runs, pressures, growth and
# reverse pass against the dense kernel with zeros between the lags, for
# each form of weights, as routes and in a convolution, its runs and rule
# on JLArrays, and its checks.

@testsnippet LagsCases begin
    using ComposableRecurrences
    using ComposableRecurrences: ComposableRecurrences as CR, Lags, Primary
    using LinearAlgebra: Diagonal, I
    const lags = [1, 3, 7]
    const w = [0.3, 0.2, 0.4]
    const W = [0.3 0.2 0.4; 0.1 0.5 0.2; 0.4 0.1 0.3]
    const S, T = 3, 20
    # Weights of a few lags placed on their lags of a dense array, along
    # axis `dim`, zero between them; lag `l` sits at `l + o`, so a
    # convolution's lag 0 is at 1.
    function scatter_lags(lags, A, dim; o = 0)
        n = maximum(lags) + o
        K = zeros(eltype(A), ntuple(d -> d == dim ? n : size(A, d), ndims(A)))
        for (j, l) in enumerate(lags)
            selectdim(K, dim, l + o) .= selectdim(A, dim, j)
        end
        return K
    end
    # The dense kernel with the same weights, zero between the lags.
    dense_of(lags, x::AbstractVector; o = 0) = scatter_lags(lags, x, 1; o)
    function dense_of(lags, x::PerStratum; o = 0)
        return PerStratum(scatter_lags(lags, x.x, 2; o))
    end
    function dense_of(lags, x::Pairwise; o = 0)
        return Pairwise(scatter_lags(lags, x.x, 3; o))
    end
    function dense_of(lags, x::CR.Gather; o = 0)
        return CR.Gather(dense_of(lags, x.p; o), x.rows)
    end
    function dense_of(
            lags, x::TimeVarying{I, <:AbstractMatrix}; o = 0
        ) where {I}
        return TimeVarying{I}(scatter_lags(lags, x.x, 1; o))
    end
    function dense_of(lags, x::TimeVarying{I, <:PerStratum}; o = 0) where {I}
        return TimeVarying{I}(PerStratum(scatter_lags(lags, x.x.x, 2; o)))
    end
    function dense_of(lags, x::TimeVarying{I, <:Pairwise}; o = 0) where {I}
        return TimeVarying{I}(Pairwise(scatter_lags(lags, x.x.x, 3; o)))
    end
    dense_of(k::Lags; o = 0) = dense_of(k.lags, k.x; o)
    R1 = 1 .+ 0.1 .* sin.(1:T)
    h1 = 1 .+ 0.05 .* (1:7)
    RS = 1 .+ 0.1 .* sin.((1:S) .+ (1:T)')
    HS = 1 .+ 0.05 .* ((1:S) .+ (1:7)')
    # Shared and per-stratum weights, with a dense or `Diagonal` coupling
    # or a modifier.
    cases = (
        (w, (; coupling = fill(0.3, S, S))),
        (PerStratum(W), (; coupling = Diagonal([0.9, 1.0, 1.1]))),
        (PerStratum(W), (; modifiers = (CR.Depletion(200.0),))),
    )
    # Every other form of weights, with the history it takes: weights per
    # time read at the value's own time (`Primary()`) take none, so a run
    # starts from its add input.
    added(h) = h === nothing ? RS : nothing
    G = [0.3 * (1 + 0.2 * sin(i + t)) for i in 1:3, t in 1:T]
    GS = [
        W[a, i] * (1 + 0.2 * sin(a + i + t)) for a in 1:S, i in 1:3, t in 1:T
    ]
    P = [0.1 * (1 + 0.3 * sin(a + 2b + i)) for a in 1:S, b in 1:S, i in 1:3]
    PT = [
        P[a, b, i] * (1 + 0.1 * cos(t))
            for a in 1:S, b in 1:S, i in 1:3, t in 1:T
    ]
    forms = (
        (CR.Gather(PerStratum(W[1:2, :]), [1, 2, 2]), (;), HS),
        (Pairwise(P), (;), HS),
        (TimeVarying(G), (; coupling = fill(0.3, S, S)), HS),
        (TimeVarying(G, Primary()), (;), nothing),
        (
            TimeVarying(PerStratum(GS)),
            (; modifiers = (CR.Depletion(200.0),)), HS,
        ),
        (TimeVarying(PerStratum(GS), Primary()), (;), nothing),
        (TimeVarying(Pairwise(PT)), (;), HS),
    )
    # Routes, one shared and one with weights per stratum.
    routes(k1, k2) = Pairwise(fill(0.2, S, S) => k1, I => k2)
    lag_routes = routes(Lags([2, 5], [0.3, 0.2]), Lags(lags, PerStratum(W)))
    dense_routes = routes(
        dense_of([2, 5], [0.3, 0.2]), dense_of(lags, PerStratum(W))
    )
    # Convolutions, from lag 0, with a history or without.
    conv_lags = [0, 2, 5]
    conv_forms = (
        (w, HS),
        (PerStratum(W), HS),
        (TimeVarying(G), HS),
        (TimeVarying(PerStratum(GS), Primary()), nothing),
    )
end

@testitem "Lags: runs and grows as the dense kernel with zeros between the lags" setup = [LagsCases] begin
    r = Recurrence(Lags(lags, w))
    d = Recurrence(dense_of(lags, w))
    @test r(R1; history = h1) ≈ d(R1; history = h1)
    @test r(; history = h1, add = R1) ≈ d(; history = h1, add = R1)
    # With lag 1 first the chained run carries it, for one lag or two.
    for k in (Lags([1], [0.9]), Lags([1, 7], [0.5, 0.4]))
        a, b = Recurrence(k), Recurrence(dense_of(k))
        @test a(R1; history = h1) ≈ b(R1; history = h1)
        @test a(R1; history = h1, start = 4) ≈ b(R1; history = h1, start = 4)
    end
    for (x, kw) in cases
        a = Recurrence(Lags(lags, x); kw...)
        b = Recurrence(dense_of(lags, x); kw...)
        rec = (CR.Resume(), CR.Pressure())
        ya = a(RS; history = HS, record = rec)
        yb = b(RS; history = HS, record = rec)
        @test ya.y ≈ yb.y
        @test ya.pressure ≈ yb.pressure
        @test CR.pressure(a, ya.y; history = HS) ≈ ya.pressure
        # Resumed part-way, it continues the whole run; time is absolute.
        first_half = a(RS; history = HS, stop = 8, record = CR.Resume())
        @test a(RS; state = first_half.state) ≈ ya.y[:, 9:end]
    end
    for (x, kw, h) in forms
        a = Recurrence(Lags(lags, x); kw...)
        b = Recurrence(dense_of(lags, x); kw...)
        y = a(RS; history = h, add = added(h))
        @test y ≈ b(RS; history = h, add = added(h))
        @test CR.pressure(a, y; history = h) ≈ CR.pressure(b, y; history = h)
    end
    @test Recurrence(lag_routes)(RS; history = HS) ≈
        Recurrence(dense_routes)(RS; history = HS)
    # A convolution reads lag 0; its transpose and terms are the dense one's.
    for (x, h) in conv_forms
        a = Convolution(Lags(conv_lags, x))
        b = Convolution(dense_of(conv_lags, x; o = 1))
        @test CR._nlags(a.kernel) == 6
        @test a(RS; history = h) ≈ b(RS; history = h)
        @test a(RS; history = h, start = 4, stop = 15, gain = 2.0) ≈
            b(RS; history = h, start = 4, stop = 15, gain = 2.0)
        @test a'(RS; start = 2, stop = 15) ≈ b'(RS; start = 2, stop = 15)
        for ix in (CR.Secondary(), Primary())
            @test CR.contributions(a, RS; history = h, indexing = ix) ≈
                CR.contributions(b, RS; history = h, indexing = ix)
        end
    end
    @test Convolution(Lags([0, 4], [0.5, 0.5]))(R1; history = h1) ≈
        Convolution([0.5, 0, 0, 0, 0.5])(R1; history = h1)
    # Growth runs the operator, so it reads only the lags too.
    @test CR.growth(r, 1.2).rate ≈ CR.growth(d, 1.2).rate
    @test CR.growth_gain(r, 0.05) ≈ CR.growth_gain(d, 0.05)
    for x in (PerStratum(W), Pairwise(P))
        kw = x isa Pairwise ? (;) : (; coupling = fill(0.3, S, S))
        ga = CR.growth(Recurrence(Lags(lags, x); kw...), 1.1)
        gb = CR.growth(Recurrence(dense_of(lags, x); kw...), 1.1)
        @test ga.rate ≈ gb.rate
        @test ga.profile ≈ gb.profile
    end
end

@testitem "Lags: the rule's reverse pass matches ForwardDiff" setup = [LagsCases, AdjointCheck] begin
    # One series runs one, two or more lags in its own loop.
    for k in (Lags([7], [0.9]), Lags([1, 7], [0.5, 0.4]), Lags(lags, w))
        r = Recurrence(k)
        @test r(R1; history = h1) ≈ Recurrence(dense_of(k))(R1; history = h1)
        @test CR.uses_adjoint(r, CR.Run())
        @test pullback_matches(
            r, CR._run_args(r, R1, h1, nothing, nothing, 1)..., nothing
        )
    end
    for (x, kw) in cases
        a = Recurrence(Lags(lags, x); kw...)
        args = CR._run_args(a, RS, HS, nothing, nothing, 1)
        @test CR.uses_adjoint(a, CR.Run())
        @test pullback_matches(a, args..., nothing)
    end
    for (x, kw, h) in forms
        a = Recurrence(Lags(lags, x); kw...)
        @test CR.uses_adjoint(a, CR.Run())
        @test pullback_matches(
            a, CR._run_args(a, RS, h, nothing, added(h), 1)..., nothing
        )
        h === nothing && continue
        y = a(RS; history = h)
        @test pullback_matches(CR._Pressure(a), y, h, 1)
    end
    a = Recurrence(lag_routes)
    @test pullback_matches(
        a, CR._run_args(a, RS, HS, nothing, nothing, 1)..., nothing
    )
    for (x, h) in conv_forms
        c = Convolution(Lags(conv_lags, x))
        @test pullback_matches(c, RS, true, nothing, h, 1, nothing)
        @test pullback_matches(c', RS, nothing, 1, nothing)
        @test pullback_matches(
            CR._Contributions(c, CR.Secondary()), RS, true, h, 1, nothing
        )
    end
    # The weights' gradient is the dense kernel's at the lags read.
    f(v) = sum(Recurrence(Lags(lags, v))(R1; history = h1))
    g(k) = sum(Recurrence(k)(R1; history = h1))
    @test ForwardDiff.gradient(f, w) ≈
        ForwardDiff.gradient(g, dense_of(lags, w))[lags]
end

@testitem "Lags: checks, depth and float conversion" setup = [LagsCases] begin
    using Functors, ForwardDiff
    @test_throws "from 0" Lags([-1, 2], [1.0, 1.0])
    @test_throws "starts at lag 1" Recurrence(Lags([0, 2], [1.0, 1.0]))
    @test_throws "starts at lag 1" Recurrence(
        Pairwise(fill(0.1, 3, 3) => Lags([0, 1], [1.0, 1.0]))
    )
    @test_throws "increasing" Lags([3, 2], [1.0, 1.0])
    @test_throws "increasing" Lags([2, 2], [1.0, 1.0])
    @test_throws DimensionMismatch Lags(Int[], [1.0])
    @test_throws DimensionMismatch Lags([1, 2], [1.0])
    @test_throws DimensionMismatch Lags([1, 2], PerStratum(ones(3, 3)))
    @test_throws DimensionMismatch Recurrence(
        TimeVarying(Lags([1, 2], ones(3, 5)))
    )
    @test_throws "integer lags" Lags([1.0, 2.0], [1.0, 1.0])
    @test_throws "Lags weights" Lags([1, 2], "weights")
    @test_throws "Lags weights are given" Lags(
        [1, 2], TimeVarying(CR.Survival([0.1, 0.2]), Primary())
    )
    @test_throws "FFTMethod" Convolution(
        Lags([0, 2], [1.0, 1.0]); method = CR.FFTMethod()
    )
    @test_throws "not a Convolution" Convolution(
        Lags([0, 2], Pairwise(P[:, :, 1:2]))
    )
    # The wrappers of the weights wrap a kernel on a few lags too.
    @test PerStratum(Lags(lags, W)).x isa PerStratum
    @test Pairwise(Lags(lags, P)).x isa Pairwise
    k = TimeVarying(PerStratum(Lags(lags, GS)), Primary())
    @test k.x isa TimeVarying{Primary, <:PerStratum}
    @test Recurrence(k)(RS; add = RS) ≈ Recurrence(dense_of(k))(RS; add = RS)
    # Weights per time cover the run, and weights read at the value's own
    # time take no history.
    r = Recurrence(Lags(lags, TimeVarying(G)))
    @test_throws DimensionMismatch r(RS; history = HS, stop = T + 1)
    r = Recurrence(Lags(lags, TimeVarying(G, Primary())))
    @test_throws "Primary()" r(RS; history = HS)
    @test_throws "coupling" Recurrence(
        Lags(lags, Pairwise(P)); coupling = fill(0.3, S, S)
    )
    r = Recurrence(Lags(lags, PerStratum(W)))
    @test_throws DimensionMismatch r(ones(2, T); history = ones(2, 7))
    @test occursin("Lags", sprint(show, MIME"text/plain"(), r))
    # Each step does the work of the lags read, in a buffer as deep as the
    # largest; weights that mix strata read each stratum's.
    k = Lags([52], [1.0])
    @test CR._nlags(k) == 52
    @test CR._kwork(k, 1, 52) == 1
    @test CR._kwork(Lags(lags, Pairwise(P)), S, 7) == 3S
    # Hardware floats and dual numbers chain; other numbers, such as traced
    # ones, take the general step.
    @test CR._chain(k, (), Float64) isa CR._Chained
    @test CR._chain(k, (), ForwardDiff.Dual{Nothing, Float64, 1}) isa
        CR._Chained
    @test CR._chain(k, (), BigFloat) === k
    @test Recurrence(k)(big.(R1); history = big.(ones(52))) ≈
        Recurrence(k)(R1; history = ones(52))
    # The buffer still reaches back to the largest lag.
    r = Recurrence(Lags([2, 52], [0.5, 0.5]))
    h = collect(1.0:52.0)
    @test r(; history = h, stop = 1) ≈ [0.5 * h[51] + 0.5 * h[1]]
    # One series with a 1 × s history takes over its buffer as its output.
    y = r(; history = reshape(h, 1, :), add = R1)
    @test y isa Matrix && size(y) == (1, T)
    @test vec(y) ≈ r(; history = h, add = R1)
    # Floats convert, the lags stay integers.
    r = Recurrence(Lags(lags, PerStratum(W)))
    r32 = CR.convert_floats(Float32, r)
    @test r32.kernel.lags == lags
    @test eltype(r32.kernel.lags) == Int
    @test eltype(r32.kernel.x.x) == Float32
    @test eltype(r32(Float32.(RS); history = Float32.(HS))) == Float32
    c32 = CR.convert_floats(Float32, Convolution(Lags([0, 2], [0.5, 0.5])))
    @test c32.kernel.lags == [0, 2]
    @test eltype(c32(Float32.(RS))) == Float32
end

@testitem "JLArrays: the rule passes of a kernel on a few lags match the CPU" setup = [DeviceRules] begin
    using ComposableRecurrences: Lags
    S = 5
    # Shared weights with independent strata, weights per stratum with
    # strata a dense coupling mixes, weights per time and pairwise ones.
    w = pmf[[1, L]]
    G = [w[i] * (1 + 0.1 * sin(i + t)) for i in 1:2, t in 1:T]
    P = [w[i] * (1 + 0.1 * sin(a + 2b)) / S for a in 1:S, b in 1:S, i in 1:2]
    cases = (
        (Lags([1, L], w), I),
        (Lags([2, L], PerStratum(repeat(pmf[[2, L]]', S))), dense(S)),
        (Lags([1, L], TimeVarying(G)), I),
        (Lags([1, L], Pairwise(P)), I),
    )
    for (kernel, coupling) in cases
        host = recurrence_case(coupling, S, false; kernel)
        device = recurrence_case(coupling, S, true; kernel)
        @test device[1].kernel.lags isa JLArray
        @test inferred_route(device[1], device[2]...) === Val(:rule)
        matches_host(host..., device..., S)
    end
    GS = repeat(reshape(G, 1, 2, T), S)
    for kernel in (
            Lags([0, L], w), Lags([0, 2], TimeVarying(PerStratum(GS))),
        )
        host = convolution_case(kernel, S, false)
        device = convolution_case(kernel, S, true)
        @test inferred_route(device[1], device[2]...) === Val(:rule)
        matches_host(host..., device..., S)
    end
end

@testitem "Lags: no lags is an identity kernel of depth 0" begin
    using ComposableRecurrences, ForwardDiff
    using ComposableRecurrences: ComposableRecurrences as CR, Lags
    k = Lags(Int[], Float64[])
    r = Recurrence(k)
    a = [1.0, 2.0, 3.0]
    @test k.depth == 0
    @test (@inferred r(1.0; add = a)) == a
    @test r(fill(2.0, 3); add = a) == a
    @test_throws ArgumentError r(fill(2.0, 3))
    @test r(1.0; history = Float64[], add = a) == a
    @test CR.pressure(r, a) == zeros(3)
    @test reverse(r)(ones(3); add = a) == a
    # The strata take their add input, and weights per stratum have no columns.
    A = [1.0 2.0; 3.0 4.0]
    @test r(1.0; add = A) == A
    per = Recurrence(Lags(Int[], PerStratum(zeros(2, 0))))
    @test per(1.0; add = A) == A
    # One type whatever the order.
    @test typeof(k) == typeof(Lags([1], [0.5]))
    # A depletion runs on the add input.
    pool = Recurrence(k; modifiers = (CR.Depletion(10.0),))
    none = Recurrence([0.0]; modifiers = (CR.Depletion(10.0),))
    @test pool(1.0; add = a) ≈ none(1.0; history = [0.0], add = a)
    @test ForwardDiff.gradient(x -> sum(abs2, r(1.0; add = x)), a) == 2 .* a
end

@testitem "Lags: a Convolution reads only the lags given" begin
    using ComposableRecurrences, ForwardDiff, Random
    using ComposableRecurrences: ComposableRecurrences as CR, Lags
    rng = Xoshiro(2)
    lags, w = [0, 3, 7], [0.5, 0.2, 0.3]
    dense = zeros(8)
    dense[lags .+ 1] = w
    x, X, h = rand(rng, 20), rand(rng, 3, 20), rand(rng, 3, 5)
    @test Convolution(Lags(lags, w))(x) ≈ Convolution(dense)(x)
    for (sparse, full) in (
            (Lags(lags, w), dense),
            (
                Lags(lags, PerStratum(repeat(w', 3))),
                PerStratum(repeat(dense', 3)),
            ),
        )
        c, d = Convolution(sparse), Convolution(full)
        @test c(X; history = h) ≈ d(X; history = h)
        @test c(X; gain = 2.0, start = 3, stop = 15) ≈
            d(X; gain = 2.0, start = 3, stop = 15)
    end
    @test Convolution(Lags(lags, w))'(x) ≈ Convolution(dense)'(x)
    # The derivative with respect to the weights is the dense one's at them.
    f(k) = sum(abs2, Convolution(Lags(lags, k))(x))
    g(k) = begin
        d = zeros(eltype(k), 8)
        d[lags .+ 1] = k
        sum(abs2, Convolution(d)(x))
    end
    @test ForwardDiff.gradient(f, w) ≈ ForwardDiff.gradient(g, w)
    @test_throws ArgumentError Convolution(Lags([1], [1.0]); lags = 1)
    @test_throws "Direct" Convolution(
        Lags([1], [1.0]); method = CR.FFTMethod()
    )
end
