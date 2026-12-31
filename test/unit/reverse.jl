# A recurrence run backwards in time, checked against hand loops that read
# the later outputs, against the forward run on reversed inputs, and its
# derivative against the hand loop's.

@testsnippet ReversedCases begin
    using ComposableRecurrences: ComposableRecurrences as CR
    using Random

    # A hand loop over `start:stop`, last time first: strata mix through
    # `K[:, :, s]`, the kernel is `G[:, s]`, and a depletion of pool `N`
    # runs from the last time to the first.
    function hand(G, K, N, gain, add, tail, start, stop)
        S, L = size(gain, 1), size(G, 1)
        E = promote_type(eltype(gain), eltype(add), eltype(tail), eltype(G))
        y = zeros(E, S, stop + L)
        y[:, (stop + 1):(stop + size(tail, 2))] .= tail
        p = zeros(E, S, stop)
        pool = fill(E(N), S)
        for s in stop:-1:start
            conv = [sum(G[l, s] * y[i, s + l] for l in 1:L) for i in 1:S]
            p[:, s] = K[:, :, s] * conv
            v = gain[:, s] .* p[:, s] .+ add[:, s]
            drawn = pool .* (1 .- exp.(-v ./ N))
            pool = pool .- drawn
            y[:, s] = drawn
        end
        return y[:, start:stop], p[:, start:stop]
    end
end

@testitem "Reverse: a hand loop over later outputs" setup = [
    ReversedCases,
] begin
    using ComposableRecurrences, ForwardDiff
    rng = Xoshiro(41)
    S, L, T = 3, 3, 8
    G, K = rand(rng, L, T), rand(rng, S, S, T)
    gain, add = rand(rng, S, T) .+ 0.5, rand(rng, S, T)
    tail = rand(rng, S, L)
    pool = CR.Depletion(50.0)
    r = Recurrence(
        TimeVarying(G); coupling = TimeVarying(K), modifiers = (; pool)
    )
    record = (CR.Pressure(), CR.Trace())
    for (start, stop) in ((1, T), (2, 7), (4, 4), (3, 2))
        out = reverse(r)(gain; add, tail, start, stop, record)
        y, p = hand(G, K, 50.0, gain, add, tail, start, stop)
        @test out.y ≈ y
        @test out.pressure ≈ p
        @test size(out.trace.pool, 2) == stop - start + 1
        @test reverse(r)(gain; add, tail, start, stop) == out.y
        @test reverse(CR.NoAdjoint(r))(gain; add, tail, start, stop) ≈ y
    end
    # The pool falls from the last time to the first.
    out = reverse(r)(gain; add, tail, record)
    @test issorted(out.trace.pool[1, :])
    @test (@inferred reverse(r)(gain; add, tail, record)).y == out.y
    @test (@inferred reverse(r)(gain; add, tail)) == out.y
    run(x) = reverse(r)(reshape(x, S, T); add, tail, start = 2, stop = 7)
    loop(x) = first(hand(G, K, 50.0, reshape(x, S, T), add, tail, 2, 7))
    @test ForwardDiff.gradient(x -> sum(abs2, run(x)), vec(gain)) ≈
        ForwardDiff.gradient(x -> sum(abs2, loop(x)), vec(gain))
end

@testitem "Reverse: the forward run on a reversed time axis" begin
    using ComposableRecurrences, Random
    CR = ComposableRecurrences
    rng = Xoshiro(42)
    S, L, T = 2, 3, 7
    back(x) = reverse(x; dims = ndims(x))
    g, Gs = rand(rng, L), rand(rng, S, L)
    R, A, tail = rand(rng, S, T) .+ 0.5, rand(rng, S, T), rand(rng, S, L)
    N = rand(rng, S, T) .+ 1
    P3 = rand(rng, S, L, T)
    M = rand(rng, S, S, T)
    M ./= sum(M; dims = 1)
    # Recurrences built from arrays over time, so the same builder on the
    # reversed arrays gives each one on the reversed axis.
    function build(P3, N, M)
        scale = CR.Transform(*, TimeVarying(PerStratum(N)))
        move = CR.Redistribute(TimeVarying(M))
        # A movement held as a kernel and an intensity over time.
        spill = CR.Redistribute([0.0 0.3; 0.2 0.0], N ./ 10)
        pool = CR.Depletion(PerStratum([40.0, 60.0]))
        return (
            Recurrence(g),
            Recurrence(PerStratum(Gs); coupling = [0.8 0.2; 0.1 0.9]),
            Recurrence(TimeVarying(PerStratum(P3))),
            Recurrence(TimeVarying(PerStratum(P3), CR.Primary())),
            Recurrence(g; modifiers = (scale,)),
            Recurrence(g; modifiers = (move, pool)),
            Recurrence(g; modifiers = (spill,)),
        )
    end
    cases = zip(build(P3, N, M), build(back(P3), back(N), back(M)))
    for (r, flipped) in cases
        # A `Primary()` kernel has no column for the times of a tail.
        t = r.kernel isa TimeVarying{CR.Primary} ? nothing : tail
        h = t === nothing ? nothing : back(t)
        y = reverse(r)(R; add = A, tail = t)
        @test y ≈ back(flipped(back(R); add = back(A), history = h))
    end
    # A parameter as the gain is read on the reversed axis too, and a
    # single series takes vectors.
    r = Recurrence(g)
    @test reverse(r)(TimeVarying(PerStratum(R)); tail, stop = T) ≈
        reverse(r)(R; tail)
    @test reverse(r)(R[1, :]; tail = tail[1, :]) ≈ reverse(r)(R; tail)[1, :]
    @test reverse(r)(R[1, :]; tail = 2.0) ≈ reverse(r)(R[1, :]; tail = [2.0])
    @test reverse(r)(1.5; add = 1.0, stop = 4) ≈
        back(r(1.5; add = 1.0, stop = 4))
end

@testitem "Reverse: a modifier of your own is rebuilt from its fields" begin
    using ComposableRecurrences, Random
    const CR = ComposableRecurrences
    rng = Xoshiro(43)
    # A pure step with a parameter over time and a plain field.
    struct Scaled{U, B}
        u::U
        b::B
    end
    CR.step(::Scaled, θ, v, s) = (v * θ.u + θ.b, s)
    CR.init(::Scaled, θ, history) = 0
    CR.trace(::Scaled, θ, v, s, v′, s′) = (s′,)
    S, T = 2, 6
    back(x) = reverse(x; dims = ndims(x))
    g, U = [0.5, 0.3], rand(rng, S, T) .+ 0.5
    R, tail = rand(rng, S, T) .+ 0.5, rand(rng, S, 2)
    build(U) = Recurrence(
        g; modifiers = (Scaled(TimeVarying(PerStratum(U)), 0.1),)
    )
    @test (@inferred reverse(build(U))(R; tail)) ≈
        back(build(back(U))(back(R); history = back(tail)))
    record = (CR.Pressure(), CR.Trace())
    @test (@inferred reverse(build(U))(R; tail, record)).y ≈
        reverse(build(U))(R; tail)
end

@testitem "Reverse: spellings and checks" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    g = [0.6, 0.4]
    r = Recurrence(g)
    @test reverse(reverse(r)) === r
    @test sprint(show, reverse(r)) == "reverse(" * sprint(show, r) * ")"
    R = [2.0, 1.0, 0.5, 1.0]
    # Expected eventual descendants: Z_s = 1 + Σ_l g_l R_{s+l} Z_{s+l}.
    W = reverse(r)(R; add = R)
    Z = 1 .+ Convolution(vcat(0, g))'(W)
    hand = zeros(6)
    for s in 4:-1:1
        later(l) = s + l <= 4 ? R[s + l] * hand[s + l] : 0.0
        hand[s] = 1 + sum(g[l] * later(l) for l in 1:2)
    end
    @test Z ≈ hand[1:4]
    @test_throws "Resume()" reverse(r)(R; record = CR.Resume())
    @test_throws "without tail or add" reverse(r)(R)
    @test_throws "pass stop" reverse(r)(1.5)
    points = Recurrence(TimeVarying([1 => g, 3 => g]))
    @test_throws "not one array" reverse(points)(R)
    computed = TimeVarying(1 - CR.Survival([0.2, 0.3]), CR.Primary())
    @test_throws "not one array" reverse(Recurrence(computed))(R)
    short = Recurrence(TimeVarying(ones(2, 3)))
    @test_throws DimensionMismatch reverse(short)(R)
    @test_throws ArgumentError reverse(r)(R; start = 0)
    @test_throws ArgumentError reverse(r)(R; start = 4, stop = 2)
    @test_throws MethodError reverse(r)(R; history = [1.0])
    primary = Recurrence(TimeVarying(ones(2, 4), CR.Primary()))
    @test_throws "takes no tail" reverse(primary)(R; tail = [1.0])
end

@testitem "Reverse: descendants are the derivative of the total infections" begin
    using ComposableRecurrences
    using ForwardDiff: ForwardDiff
    g, K = [0.5, 0.3, 0.2], [0.9 0.2; 0.1 0.8]
    S, T = 2, 12
    e = [1 + 0.1 * sin(t + s) for s in 1:S, t in 1:T]
    # Each infection's expected descendants, itself included.
    W = reverse(Recurrence(g; coupling = transpose(K)))(e; add = e)
    descendants = 1 .+ Convolution(g; lags = 1:3)'(K' * W)
    r = Recurrence(g; coupling = K)
    total(a) = sum(r(e; history = ones(S, 3), add = reshape(a, S, T)))
    @test reshape(ForwardDiff.gradient(total, zeros(S * T)), S, T) ≈ descendants
end
