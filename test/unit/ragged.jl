# Time-varying kernels given as a vector of columns of different lengths,
# checked against hand loops and against the same columns padded with zeros
# into a dense lags × time kernel.

@testmodule RaggedChecks begin
    using ComposableRecurrences
    const CR = ComposableRecurrences

    # The columns padded with zeros to the longest, as a dense kernel.
    function pad(ks, L = maximum(length, ks))
        return [i <= length(k) ? k[i] : zero(eltype(k)) for i in 1:L, k in ks]
    end
    # Weight `i` of column `c`, zero past its end.
    at(ks, i, c) = 1 <= c <= length(ks) && i <= length(ks[c]) ? ks[c][i] : 0.0

    const T = 10
    # An empty column, columns shorter and longer than the window reaches,
    # and the longest (5) in the middle.
    const NS = [3, 0, 1, 5, 2, 4, 1, 3, 2, 6]
    const KS = [[0.3 / i + 0.01 * c for i in 1:n] for (c, n) in enumerate(NS)]
    const X = [1.0 + 0.3 * sin(k + t) for k in 1:2, t in 1:T]
    const R = [1.1 + 0.2 * cos(k * t) for k in 1:2, t in 1:T]
    const H = [1.0 2.0 1.5 0.5 0.8 1.2; 0.4 0.9 1.1 0.7 0.3 0.6]
end

@testitem "Ragged kernel: Convolution equals a hand loop and the padded kernel" setup = [Reference, RaggedChecks] begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    (; pad, at, KS, X, T) = RaggedChecks
    D = maximum(length, KS)
    h = X[:, 1:3]
    # Secondary: column `t` weights the inputs reaching output `t`.
    c = Convolution(TimeVarying(KS))
    @test c(X; history = h) ≈
        naive_convolution((t, k, d) -> at(KS, d + 1, t), X, D; hist = h)
    # Primary: column `s` spreads the input at time `s`.
    p = Convolution(TimeVarying(KS, CR.Primary()))
    @test p(X) ≈ naive_convolution((t, k, d) -> at(KS, d + 1, t - d), X, D)
    for I in (CR.Secondary(), CR.Primary()), start in (1, 4), stop in (7, T)
        hist = I isa CR.Primary ? nothing : h
        ragged = Convolution(TimeVarying(KS, I))
        dense = Convolution(TimeVarying(pad(KS), I))
        @test ragged(X; history = hist, start, stop) ≈ dense(
            X; history = hist, start, stop
        )
        @test ragged(X[1, :]; start, stop) ≈ dense(X[1, :]; start, stop)
    end
    # More columns than the call reads, and every column empty.
    @test Convolution(TimeVarying([KS; KS]))(X; stop = T) ≈
        Convolution(TimeVarying(pad(KS)))(X)
    @test Convolution(TimeVarying([Float64[] for _ in 1:T]))(X) == zeros(2, T)
end

@testitem "Ragged kernel: Recurrence equals a hand loop and the padded kernel" setup = [Reference, RaggedChecks] begin
    using ComposableRecurrences
    using LinearAlgebra: I, UniformScaling
    CR = ComposableRecurrences
    (; pad, at, KS, R, H, T) = RaggedChecks
    L = maximum(length, KS)
    h = H[:, 1:L]
    own(w) = (t, a, b, i) -> a == b ? w(t, i) : 0.0
    # Secondary, seeded before time 1: step `t` is absolute time `t`.
    sec = Recurrence(TimeVarying(KS))
    @test sec(R; history = h) ≈
        naive_recurrence(
        own((t, i) -> at(KS, i, t)), h, T; gain = (a, t) -> R[a, t]
    )
    # Primary, seeded at times 1 to L: step `t` is absolute time `L + t`, and
    # lag `i` reads the column of the value's own time.
    prim = Recurrence(TimeVarying(KS, CR.Primary()))
    @test prim(R; history = h, start = L + 1) ≈ naive_recurrence(
        own((t, i) -> at(KS, i, L + t - i)), h, T - L; gain = (a, t) -> R[
            a, L + t,
        ]
    )
    for ix in (CR.Secondary(), CR.Primary()), C in ([0.9 0.1; 0.2 0.8], 0.8I)
        seed = (; history = h, start = ix isa CR.Primary ? L + 1 : 1)
        ragged = Recurrence(TimeVarying(KS, ix); coupling = C)
        dense = Recurrence(TimeVarying(pad(KS), ix); coupling = C)
        @test ragged(R; seed...) ≈ dense(R; seed...)
        C isa UniformScaling && @test ragged(
            R[1, :]; history = h[1, :], seed.start
        ) ≈
            dense(R[1, :]; history = h[1, :], seed.start)
        # A resumed call carries on through the same columns.
        y1, st = ragged(R; seed..., stop = 7, record = CR.Resume())
        @test hcat(y1, ragged(R; state = st)) ≈ ragged(R; seed...)
    end
end

@testitem "Ragged kernel: gradients equal the padded kernel's" setup = [ReferenceAD, RaggedChecks] begin
    using ComposableRecurrences, ForwardDiff
    CR = ComposableRecurrences
    (; pad, KS, X, R, H, T) = RaggedChecks
    ns = length.(KS)
    o = cumsum([0; ns])
    cols(v) = [v[(o[c] + 1):o[c + 1]] for c in eachindex(ns)]
    v = reduce(vcat, KS)
    W = [0.5 + 0.1 * k * t for k in 1:2, t in 1:T]
    L = maximum(ns)
    for I in (CR.Secondary(), CR.Primary())
        conv(K) = sum(W .* Convolution(TimeVarying(K, I))(X))
        @test ReferenceAD.gradient(v -> conv(cols(v)), v) ≈
            ReferenceAD.gradient(v -> conv(pad(cols(v))), v)
        start = I isa CR.Primary ? L + 1 : 1
        rec(K) = sum(
            Recurrence(TimeVarying(K, I))(R; history = H[:, 1:L], start)
        )
        @test ReferenceAD.gradient(v -> rec(cols(v)), v) ≈
            ReferenceAD.gradient(v -> rec(pad(cols(v))), v)
    end
end

@testitem "Ragged kernel: storage and validation" setup = [RaggedChecks] begin
    using ComposableRecurrences, ConstructionBase
    CR = ComposableRecurrences
    (; KS, X, T) = RaggedChecks
    # Columns of one concrete type are held as given, without a copy.
    tv = TimeVarying(KS, CR.Primary())
    @test tv isa TimeVarying{CR.Primary, <:CR._Columns}
    @test tv.x.columns === KS
    @test CR._nlags(tv) == 6
    @test CR.param_eltype(tv) == Float64
    @test TimeVarying([[1, 2], [3]]).x.columns == [[1, 2], [3]]
    @test CR._nlags(TimeVarying(Vector{Float64}[])) == 0
    # A rebuild from the fields keeps the indexing and the columns.
    re = ConstructionBase.constructorof(typeof(tv))(tv.x)
    @test re isa TimeVarying{CR.Primary} && re.x.columns === KS
    # Columns may be views into one parameter vector.
    v = reduce(vcat, KS)
    o = cumsum([0; length.(KS)])
    views = [view(v, (o[c] + 1):o[c + 1]) for c in eachindex(KS)]
    @test TimeVarying(views).x isa CR._Columns
    @test Convolution(TimeVarying(views, CR.Primary()))(X) ≈ Convolution(tv)(X)
    shifted = view([0.0, 0.5, 0.3], Base.IdentityUnitRange(2:3))
    @test_throws ArgumentError TimeVarying([shifted])

    # Mixed columns are stacked into one vector of their promoted type.
    st = TimeVarying(Vector{<:Real}[[1, 2], [0.5]])
    @test st.x isa CR._Ragged
    @test eltype(st.x.values) == Float64
    @test st.x.values == [1.0, 2.0, 0.5] && st.x.offsets == [0, 2, 3]
    @test Convolution(st)([1.0, 1.0]) ≈ Convolution(
        TimeVarying([[1.0, 2.0], [0.5]])
    )([1.0, 1.0])
    # The stacked form holds the same columns.
    flat = CR._Ragged(KS)
    @test flat.values == v && flat.offsets == o
    @test CR._maxlen(flat) == CR._maxlen(tv.x) == 6
    @test [CR._colview(flat, c) for c in eachindex(KS)] == KS
    # Without a mirror, neither form has a column to add into.
    @test CR._wcolumn(nothing, tv, 1, 2) === nothing
    @test CR._wcolumn(nothing, TimeVarying(flat), 1, 2) === nothing
    # With one, a column's mirror is the same column of the cotangent: a
    # view into the stacked values, or the held column's own mirror.
    m = (; x = (; values = zeros(length(v)), offsets = nothing))
    CR._wcolumn(m, TimeVarying(flat), 1, 4) .= 1.0
    @test m.x.values == [o[4] < i <= o[5] ? 1.0 : 0.0 for i in eachindex(v)]
    mc = (; x = (; columns = [zeros(length(k)) for k in KS]))
    @test CR._wcolumn(mc, tv, 1, 4) === mc.x.columns[4]
    @test Convolution(TimeVarying(flat, CR.Primary()))(X) ≈ Convolution(tv)(X)
    @test Recurrence(TimeVarying(flat))(X; history = X[:, 1:6]) ≈
        Recurrence(TimeVarying(KS))(X; history = X[:, 1:6])
    @test ConstructionBase.constructorof(typeof(flat))(
        2 .* flat.values, flat.offsets
    ).values ==
        2 .* flat.values
    @test Convolution(TimeVarying([[1, 1], [2]]))([1.0, 1.0]) ≈ [1.0, 2.0]
    @test @inferred(Convolution(TimeVarying(KS))(X)) isa Matrix{Float64}
    @test @inferred(
        Recurrence(TimeVarying(KS))(X; history = X[:, 1:6])
    ) isa Matrix{Float64}

    # Offsets must rise from 0 to the number of values.
    for offsets in ([1, 3], [0, 2], [0, 3, 2, 3], Int[])
        @test_throws ArgumentError CR._Ragged([1.0, 2.0, 3.0], offsets)
    end
    @test_throws "values (3), got" CR._Ragged([1.0, 2.0, 3.0], [0, 2])
    # The columns must cover the call.
    @test_throws DimensionMismatch Convolution(TimeVarying(KS))(hcat(X, X))
    @test_throws "kernel covers 10 times" Recurrence(TimeVarying(KS))(
        1.0; history = [1.0], stop = 11
    )
    # A Primary() kernel has no column before time 1.
    @test_throws ArgumentError Convolution(tv)(X; history = X)
    @test_throws ArgumentError Recurrence(tv)(1.0; history = [1.0], stop = 3)
    # Kernel slots only, and shared by every stratum.
    @test_throws "10 kernel columns of up to 6 entries" PerStratum(
        TimeVarying(KS)
    )
    @test_throws "10 kernel columns of up to 6 entries" PerStratum(
        TimeVarying(flat)
    )
    @test_throws ArgumentError Pairwise(TimeVarying(KS))
    @test_throws ArgumentError CR.Transform(+, TimeVarying(KS))
    @test_throws ArgumentError Recurrence([0.5]; coupling = TimeVarying(KS))
end

@testitem "Ragged kernel: columns of mixed types, one empty, stack as given" setup = [RaggedChecks] begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    (; pad, KS, X) = RaggedChecks
    # Views mixed with vectors make the column type abstract, so the
    # columns stack into one values vector, past the empty one too. This
    # covers the stacking only: an empty copy from a plain array is a no-op
    # either way, so the skip of an empty column is tested under tracing.
    mixed = AbstractVector{Float64}[
        isodd(c) ? view(k, :) : k for (c, k) in enumerate(KS)
    ]
    @test isempty(mixed[2])
    g = CR._ragged(mixed)
    @test g isa CR._Ragged
    @test g.values == reduce(vcat, KS)
    @test g.offsets == [0; cumsum(length.(KS))]
    for I in (CR.Secondary(), CR.Primary())
        @test Convolution(TimeVarying(mixed, I))(X) ≈
            Convolution(TimeVarying(pad(KS), I))(X)
    end
end

@testitem "Ragged PerStratum rows: equal the padded kernel, values and gradients" setup = [ReferenceAD] begin
    using ComposableRecurrences, Test
    rows = [[0.2, 0.5, 0.3], [0.6], [0.1, 0.2, 0.3, 0.4]]
    padded = [0.2 0.5 0.3 0.0; 0.6 0.0 0.0 0.0; 0.1 0.2 0.3 0.4]
    @test PerStratum(rows).x == padded
    @test PerStratum(rows).x isa Matrix{Float64}
    @test PerStratum([[1, 2], [3]]).x == [1 2; 3 0]
    # Rows of one length stack too, and an empty row is all zeros.
    @test PerStratum([[1.0, 2.0], [3.0, 4.0]]).x == [1.0 2.0; 3.0 4.0]
    @test PerStratum([[1.0], Float64[]]).x == reshape([1.0, 0.0], 2, 1)
    # Rows of mixed types promote, and rows are copied, not held.
    mixed = PerStratum([view([0.5, 0.5], 1:2), [1.0f0]])
    @test mixed.x == [0.5 0.5; 1.0 0.0]
    row = [0.2, 0.8]
    held = PerStratum([row, [1.0]])
    row[1] = 9.0
    @test held.x == [0.2 0.8; 1.0 0.0]
    @test_throws "at least one row" PerStratum(Vector{Float64}[])
    # The rows' eltype is checked, so rows of `Any` holding numbers are not
    # taken.
    @test_throws "number eltype" PerStratum([[0.5], ["a"]])
    @test_throws "number eltype" PerStratum([Any[0.5], [1.0]])
    R = [1.1 + 0.1 * k * t for k in 1:3, t in 1:8]
    H = [1.0 + 0.1 * k * l for k in 1:3, l in 1:4]
    X = [1.0 + 0.2 * sin(k + t) for k in 1:3, t in 1:8]
    @test Recurrence(PerStratum(rows))(R; history = H) ==
        Recurrence(PerStratum(padded))(R; history = H)
    @test Convolution(PerStratum(rows))(X) ==
        Convolution(PerStratum(padded))(X)
    # A padded weight multiplies its input, so 0 * Inf gives NaN, as the
    # padded kernel does.
    Xinf = copy(X)
    Xinf[2, 3] = Inf
    y = Convolution(PerStratum(rows))(Xinf)
    @test isequal(y, Convolution(PerStratum(padded))(Xinf))
    @test isnan(y[2, 4])
    # Gradients through the rows equal the padded kernel's.
    o = cumsum([0; length.(rows)])
    split(v) = [v[(o[i] + 1):o[i + 1]] for i in eachindex(rows)]
    pad(v) = permutedims(
        reduce(hcat, [[r; zeros(eltype(v), 4 - length(r))] for r in split(v)])
    )
    v = reduce(vcat, rows)
    rec(K) = sum(Recurrence(K)(R; history = H))
    @test ReferenceAD.gradient(v -> rec(PerStratum(split(v))), v) ≈
        ReferenceAD.gradient(v -> rec(PerStratum(pad(v))), v)
end
