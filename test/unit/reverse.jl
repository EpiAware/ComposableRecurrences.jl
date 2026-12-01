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

@testitem "Reverse: a hand loop over later outputs" setup = [ReversedCases] begin
    using ComposableRecurrences, ForwardDiff
    rng = Xoshiro(41)
    S, L, T = 3, 3, 8
    G, K = rand(rng, L, T), rand(rng, S, S, T)
    gain, add = rand(rng, S, T) .+ 0.5, rand(rng, S, T)
    tail = rand(rng, S, L)
    pool = CR.Depletion(50.0)
    r = Recurrence(TimeVarying(G); coupling = TimeVarying(K), modifiers = (; pool))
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
    f(x) = sum(abs2, reverse(r)(reshape(x, S, T); add, tail, start = 2, stop = 7))
    g(x) = sum(abs2, first(hand(G, K, 50.0, reshape(x, S, T), add, tail, 2, 7)))
    @test ForwardDiff.gradient(f, vec(gain)) ≈ ForwardDiff.gradient(g, vec(gain))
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
    # Each recurrence with the same one on the reversed axis.
    cases = (
        (Recurrence(g), Recurrence(g)),
        (Recurrence(PerStratum(Gs); coupling = [0.8 0.2; 0.1 0.9]),
            Recurrence(PerStratum(Gs); coupling = [0.8 0.2; 0.1 0.9])),
        (Recurrence(TimeVarying(PerStratum(P3))),
            Recurrence(TimeVarying(PerStratum(back(P3))))),
        (Recurrence(TimeVarying(PerStratum(P3), CR.Primary())),
            Recurrence(TimeVarying(PerStratum(back(P3)), CR.Primary()))),
        (Recurrence(g; modifiers = (CR.Transform(*, TimeVarying(PerStratum(N))),)),
            Recurrence(g; modifiers = (CR.Transform(*, TimeVarying(PerStratum(back(N)))),))),
        (Recurrence(g; modifiers = (CR.Redistribute(TimeVarying(M)), CR.Depletion(PerStratum([40.0, 60.0])))),
            Recurrence(g; modifiers = (CR.Redistribute(TimeVarying(back(M))), CR.Depletion(PerStratum([40.0, 60.0]))))),
    )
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
        hand[s] = 1 + sum(g[l] * (s + l <= 4 ? R[s + l] * hand[s + l] : 0.0) for l in 1:2)
    end
    @test Z ≈ hand[1:4]
    @test_throws "Resume()" reverse(r)(R; record = CR.Resume())
    @test_throws "pass stop" reverse(r)(1.5)
    @test_throws "not one array" reverse(Recurrence(TimeVarying([1 => g, 3 => g])))(R)
    @test_throws DimensionMismatch reverse(Recurrence(TimeVarying(ones(2, 3))))(R)
    @test_throws ArgumentError reverse(r)(R; start = 0)
    @test_throws ArgumentError reverse(r)(R; start = 4, stop = 2)
    @test_throws MethodError reverse(r)(R; history = [1.0])
    primary = Recurrence(TimeVarying(ones(2, 4), CR.Primary()))
    @test_throws "takes no tail" reverse(primary)(R; tail = [1.0])
end
