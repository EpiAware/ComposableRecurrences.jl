# Element types: the output eltype is promoted from every input, so Float32
# stays Float32 and ForwardDiff Duals flow through each slot.

@testitem "Eltypes: Float32 in, Float32 out" setup = [TestModifiers] begin
    using ComposableRecurrences, LinearAlgebra, SparseArrays
    S, L, T = 3, 4, 6
    g = Float32[0.1, 0.2, 0.3, 0.4]
    h = ones(Float32, S, L)
    R = fill(1.1f0, S, T)
    K = Float32[0.8 0.1 0.1; 0.1 0.8 0.1; 0.1 0.1 0.8]
    for coupling in (I, 0.5f0 * I, K, sparse(K), Diagonal(diag(K)))
        y = Recurrence(g; coupling)(R; history = h)
        @test eltype(y) == Float32
    end
    pop32 = FlooredDepletion(PerStratum(fill(100.0f0, S)))
    r = Recurrence(g; coupling = K, modifiers = (pop32,))
    @test eltype(r(R; history = h)) == Float32
    @test eltype(Recurrence(PerStratum(ones(Float32, S, L)))(R; history = h)) ==
        Float32
    @test eltype(Convolution(g)(R)) == Float32
    @test eltype(Convolution(g)(R[1, :]; history = h[1, :])) == Float32

    # Mixed precision promotes, including a modifier state built from a
    # Float32 parameter with a Float64 history.
    y = Recurrence(g; modifiers = (pop32,))(
        R; history = Float64.(h)
    )
    @test eltype(y) == Float64
    @test eltype(Recurrence(g)(fill(1.1, S, T); history = h)) == Float64
    @test eltype(Recurrence(g; coupling = 0.5 * I)(R; history = h)) == Float64
    @test eltype(Convolution(Float64.(g))(R)) == Float64
end

@testitem "Eltypes: ForwardDiff gradients through every slot" setup = [ReferenceAD, TestModifiers] begin
    using ComposableRecurrences, ForwardDiff, SparseArrays
    S, L, T = 3, 3, 8
    g0 = [0.2, 0.3, 0.5]
    K0 = [0.8 0.1 0.1; 0.2 0.7 0.1; 0.0 0.3 0.7]
    h0 = [1.0 2.0 3.0; 2.0 1.0 1.5; 0.5 1.0 2.0]
    R0 = [1.0 + 0.1 * sin(a + t) for a in 1:S, t in 1:T]
    pop0 = [40.0, 60.0, 50.0]
    W = [cos(a * t) for a in 1:S, t in 1:T]

    # Central differences on a scalar direction, checked against ForwardDiff.
    function check(f, x)
        gr = ReferenceAD.gradient(f, x)
        δ = 1.0e-6
        fd = map(eachindex(x)) do i
            e = zero(x)
            e[i] = δ
            (f(x + e) - f(x - e)) / (2δ)
        end
        return isapprox(vec(gr), fd; rtol = 1.0e-5, atol = 1.0e-7)
    end
    rec(g, K, h, R, pop; kw...) = sum(
        W .* Recurrence(
            g; coupling = K, modifiers = (FlooredDepletion(PerStratum(pop)),)
        )(
            R; history = h, kw...
        )
    )
    @test check(g -> rec(g, K0, h0, R0, pop0), g0)
    @test check(K -> rec(g0, K, h0, R0, pop0), K0)
    @test check(h -> rec(g0, K0, h, R0, pop0), h0)
    @test check(R -> rec(g0, K0, h0, R, pop0), R0)
    @test check(pop -> rec(g0, K0, h0, R0, pop), pop0)
    @test check(ϵ -> rec(g0, K0, h0, R0, pop0; add = ϵ), 0.1 .* R0)
    @test check(
        v -> sum(
            W .* Recurrence(
                g0; coupling = sparse([1, 2, 3, 1], [1, 2, 3, 3], v, S, S)
            )(
                R0; history = h0
            )
        ), [0.9, 1.0, 1.1, 0.2]
    )
    # A scalar modifier field and one in a named tuple.
    @test check(
        θ -> sum(
            W .* Recurrence(g0; modifiers = (LooseScale(θ[1], (; b = θ[2])),))(
                R0; history = h0
            )
        ), [0.9, 0.1]
    )
    @test check(c -> sum(W .* Convolution(c)(R0; history = h0)), g0)
    @test check(x -> sum(W .* Convolution(g0)(x; history = h0)), R0)
    @test check(h -> sum(W .* Convolution(g0)(R0; history = h)), h0)
end

@testitem "Eltypes: built-in modifiers keep Float32" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    g = Float32[0.2, 0.3, 0.5]
    h = ones(Float32, 2, 3)
    R = fill(1.1f0, 2, 5)
    K = Float32[0.0 0.3; 0.2 0.0]
    for m in (
            CR.Depletion(100.0f0),
            CR.Depletion(PerStratum(Float32[100, 50]), CR.Floor()),
            CR.Depletion(100.0f0, CR.Hazard(1.5f0); pools = (S = 97.0f0,)),
            CR.Transform(+, 0.5f0),
            CR.Transform(+, TimeVarying(PerStratum(fill(0.5f0, 2, 5)))),
            CR.Redistribute(K, 0.1f0),
            CR.Redistribute(K, fill(0.1f0, 2, 5)),
            CR.Transform(clamp, 0.0f0, 5.0f0),
            CR.Depletion(
                0.8f0, CR.Flow(:O => 0, 0.1f0; form = CR.Share()),
                CR.Truncate(
                    0.1f0; into = :O, overflow = CR.ToStratum()
                ); pools = (:O,)
            ),
            CR.Depletion(
                CR.Flow(
                    0 => :B, TimeVarying(
                        repeat(Float32[0.8, 0.0], 5)
                    ); form = CR.Truncate()
                ),
                CR.Truncate(; overflow = CR.ToQueue()); pools = (:B,)
            ),
            CR.Depletion(0.8f0, CR.Truncate(; into = :O); pools = (:O,)),
            CR.Depletion(5.0f0, CR.Truncate(0.1f0)),
        )
        @test eltype(Recurrence(g; modifiers = (m,))(R; history = h)) == Float32
    end
    # The movement of a Float32 kernel stays Float32.
    @test eltype(CR.Redistribute(K, 0.1f0).M) == Float32
    @test CR.param_eltype(CR.Redistribute(K, fill(0.1f0, 2, 5)).M) == Float32
    # The constructor infers with a form struct.
    floor_depletion() = ComposableRecurrences.Depletion(
        1.0, ComposableRecurrences.Floor()
    )
    @test (@inferred floor_depletion()) isa CR.Depletion
    beds() = ComposableRecurrences.Depletion(
        1.0, ComposableRecurrences.Flow(
            :O => 0, 0.1; form = ComposableRecurrences.Share()
        ),
        ComposableRecurrences.Truncate(
            ; into = :O, overflow = ComposableRecurrences.ToStratum()
        ); pools = (:O,)
    )
    @test (@inferred beds()) isa CR.Depletion
end

@testitem "Eltypes: integer inputs keep an integer output promoted with Int" begin
    using ComposableRecurrences, Test
    CR = ComposableRecurrences
    # A running total of integers is Base's `cumsum`, type and values.
    x = [1, 2, 3, 4]
    total(x) = Recurrence([true])(true; history = [0], add = x)
    @test (@inferred total(x)) == cumsum(x)
    @test eltype(total(x)) == eltype(cumsum(x)) == Int
    # `Bool` and narrow integers promote with `Int`, as Base's sums do.
    @test eltype(
        Recurrence([true])(true; history = [false], add = [true])
    ) == Int
    @test eltype(
        Recurrence([true])(true; history = Int8[0], add = Int8[1])
    ) == Int
    @test Recurrence(
        [true]
    )(true; history = Int8[0], add = Int8[100, 100]) == [100, 200]
    # Unsigned integers promote with `Int` too, where `cumsum` keeps `UInt`.
    @test eltype(
        Recurrence(UInt8[1])(UInt8(1); history = UInt8[0], add = UInt8[1])
    ) ==
        Int
    @test Recurrence([1, 2])(2; history = [1, 1], stop = 3) == [6, 16, 56]
    # Strata through an integer coupling, joined, traced and resumed.
    y = Recurrence([1]; coupling = [1 0; 1 1])(
        1; history = ones(Int, 2, 1), stop = 2
    )
    @test y == [1 1; 2 3]
    r = Recurrence([true])
    @test eltype(vcat([0], r(true; history = [0], add = x))) == Int
    @test eltype(
        first(r(true; history = [0], add = x, record = CR.Trace()))
    ) == Int
    y, st = r(true; history = [0], add = x, stop = 2, record = CR.Resume())
    @test eltype(y) == eltype(st.history) == Int
    @test r(true; add = x, state = st) == cumsum(x)[3:4]
    # A float anywhere, a rational, or a modifier, whose step may divide,
    # gives the float type.
    @test eltype(r(true; history = [0.0], add = x)) == Float64
    @test eltype(r(0.5f0; history = [0], add = x)) == Float32
    @test eltype(Recurrence([1 // 2])(1; history = [1], stop = 2)) == Float64
    d = Recurrence([1]; modifiers = (CR.Depletion(100),))
    @test eltype(d(1; history = [1], stop = 2)) == Float64
end

@testitem "Eltypes: kernel sums of dual numbers add the lags in order" begin
    using ComposableRecurrences, ForwardDiff
    using ComposableRecurrences: _window_sum, _lag_dot
    # `@simd` reorders these sums, and slows them, so they take the plain loop.
    D = ForwardDiff.Dual{Nothing, Float64, 12}
    dual(i, a) = D(
        sin(i + 3a), ForwardDiff.Partials(ntuple(j -> cos(i * j + a), 12))
    )
    H = [dual(i, a) for i in 1:40, a in 1:2]
    g = [exp(-0.3i) for i in 1:20]
    ordered(f, r) = foldl((acc, i) -> acc + f(i), r; init = zero(D))
    @test _window_sum(g, H, 5, 20, 2) === ordered(i -> g[i] * H[4 + i, 2], 1:20)
    @test _lag_dot(g, H, 2, 30) === ordered(d -> g[d + 1] * H[30 - d, 2], 0:19)
end

@testitem "Eltypes: a window of dual numbers adds the newest lag last" begin
    using ComposableRecurrences, ForwardDiff
    CR = ComposableRecurrences
    using ComposableRecurrences: _window_dot
    D = ForwardDiff.Dual{Nothing, Float64, 12}
    dual(i, a) = D(
        sin(i + 3a), ForwardDiff.Partials(ntuple(j -> cos(i * j + a), 12))
    )
    H = [dual(i, a) for i in 1:40, a in 1:2]
    g = [exp(-0.3i) for i in 1:20]
    older = foldl((acc, i) -> acc + g[i] * H[4 + i, 2], 1:19; init = zero(D))
    @test _window_dot(g, H, 5, 20, 2) === muladd(g[20], H[24, 2], older)
    # A step with no modifiers takes the same sum, and other numbers their own.
    @test CR._inlined(g, (), D) isa CR._Inlined
    @test CR._kdot(CR._inlined(g, (), D), H, 5, 5, 20, 2) ===
        muladd(g[20], H[24, 2], older)
    @test CR._inlined(g, (CR.Transform(clamp, 0.0, 1.0),), D) === g
    @test CR._inlined(g, (), BigFloat) === g
    @test CR._carried_older(g, H, 5, 20, 2) === older
end

@testitem "Eltypes: inputs whose element type allows missing" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    maybe(A) = Array{Union{Missing, eltype(A)}}(A)
    g = [0.2, 0.5, 0.3]
    x, h = collect(1.0:6.0), [3.0, 1.0, 2.0]
    X, H = [i + 0.1t for i in 1:2, t in 1:6], [1.0 2.0 3.0; 3.0 4.0 5.0]
    c, r = Convolution(g), Recurrence(g)
    for (x, h) in ((x, h), (X, H))
        @test @inferred(c(maybe(x))) == c(x)
        y = @inferred c(maybe(x); history = maybe(h))
        @test y == c(x; history = h)
        @test y isa Array{Float64}
        @test CR.forward(c, CR.Run(), maybe(x); history = maybe(h))[1] == y
        @test r(x; history = maybe(h)) == r(x; history = h)
        @test CR.pressure(r, x; history = maybe(h)) ==
            CR.pressure(r, x; history = h)
    end
    @test c(X; history = PerStratum(maybe(H))) == c(X; history = H)
    @test c((maybe(x), 2x)) == c((x, 2x))
    @test c((maybe(x), 2x); history = maybe(H)) == c((x, 2x); history = H)
    w = 1 ./ x
    @test c(x; gain = maybe(w), add = maybe(x)) == c(x; gain = w, add = x)
    @test r(maybe(w); history = h, add = maybe(x)) ==
        r(w; history = h, add = x)
    @test CR.pressure(r, maybe(x); history = h) ==
        CR.pressure(r, x; history = h)
    @test CR.contributions(c, maybe(x); gain = maybe(w)) ==
        CR.contributions(c, x; gain = w)
    @test transpose(c)(maybe(x); tail = maybe(h)) == transpose(c)(x; tail = h)
    @test eltype(c(maybe(Float32.(x)))) == Float64
    @test eltype(Convolution(Float32.(g))(maybe(Float32.(x)))) == Float32
    # An abstract element type.
    y = c(Vector{Real}(x); history = Vector{Any}(h))
    @test y == c(x; history = h)
    @test y isa Vector{Float64}
    # A view of a column, and a union of two number types.
    @test c(view(maybe(X), 1, :)) == c(X[1, :])
    @test c(Union{Int, Float64}[1, 2.0, 3]) == c([1.0, 2.0, 3.0])

    gap = "history[2] is missing, not a number"
    @test_throws "x[2] is missing, not a number" c([1.0, missing, 3.0])
    @test_throws gap c(x; history = [1.0, missing, 2.0])
    @test_throws gap r(x; history = [1.0, missing, 2.0])
    holed = [1.0, missing, 3.0, 4.0, 5.0, 6.0]
    @test_throws "x[2] is missing" c((x, holed))
    @test_throws "gain[2] is missing" c(x; gain = holed)
    @test_throws "add[2] is missing" c(x; add = holed)
    @test_throws "gain[2] is missing" r(holed; history = h)
    @test_throws "add[2] is missing" r(x; history = h, add = holed)
    @test_throws "y[2] is missing" CR.pressure(r, holed; history = h)
    @test_throws "x[2] is missing" CR.contributions(c, holed)
    @test_throws "x[2] is missing" transpose(c)(holed)
    @test_throws "tail[2] is missing" transpose(c)(x; tail = holed)
    @test_throws "x[2] is nothing" c(Any[1.0, nothing])
    HM = [1.0 missing 2.0; 3.0 4.0 5.0]
    @test_throws "history[1, 2] is missing" c(X; history = HM)
    @test_throws "history[1, 2] is missing" r(X; history = PerStratum(HM))
    @test_throws "x[1] is nothing" c(Union{Nothing, Float64}[nothing, 1.0])
end
