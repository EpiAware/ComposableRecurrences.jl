# A `Moving` kernel against the sum over lags written by hand and against the
# `Pairwise` kernel it stands for.

@testsnippet MovingCases begin
    using ComposableRecurrences, LinearAlgebra, Random
    const CR = ComposableRecurrences
    using ComposableRecurrences: Moving
    rng = Xoshiro(71)
    S, L, T = 3, 4, 150
    w = rand(rng, S, L) ./ 3
    P = rand(rng, S, S)
    P ./= sum(P; dims = 1)
    K = rand(rng, S, S) ./ 2
    x, h = 0.8 .+ rand(rng, S, T) ./ 3, rand(rng, S, L)
    # The weights of each pair of strata, whose first lag is `first`.
    by_pair(w, first) =
        stack(l -> P^(l - 1 + first) * Diagonal(w[:, l]), axes(w, 2))
    # The sum from lag 0 at time `t`, with `h` before time 1 and zeros beyond.
    function by_hand(B, x, h, t)
        z, m = [h x], size(h, 2)
        ls = [l for l in 0:(size(B, 3) - 1) if 1 <= m + t - l <= size(z, 2)]
        return sum(l -> B[:, :, l + 1] * z[:, m + t - l], ls; init = zeros(S))
    end
end

@testitem "Moving: a Convolution equals the sum by hand" setup = [MovingCases] begin
    c, B = Convolution(Moving(PerStratum(w), P)), by_pair(w, 0)
    none = zeros(S, 0)
    # Longer than a block of times, and shorter than the kernel.
    for n in (2, 64, 65, T)
        z = x[:, 1:n]
        @test c(z) ≈ stack(t -> by_hand(B, z, none, t), 1:n)
        @test c(z; history = h[:, 1:2], stop = n + 5) ≈
            stack(t -> by_hand(B, z, h[:, 1:2], t), 1:(n + 5))
    end
    y = stack(t -> by_hand(B, x, h, t), 1:T)
    @test c(x; history = h, start = 3, stop = 9) ≈ y[:, 3:9]
    @test c(x; history = h, at = [8, 2, 8]) ≈ y[:, [8, 2, 8]]
    @test c(x; history = h, gain = x, add = 0.5) ≈ x .* y .+ 0.5
    shared = Convolution(Moving(w[1, :], P))
    each = PerStratum(repeat(w[1:1, :], S))
    @test shared(x) ≈ Convolution(Moving(each, P))(x)
    @test dot(transpose(c)(y), x) ≈ dot(y, c(x))
    @test (@inferred c(x)) isa Matrix{Float64}
    still = Moving(PerStratum(w), Matrix(1.0I, S, S))
    @test Convolution(still)(x) ≈ Convolution(PerStratum(w))(x)
end

@testitem "Moving: a Recurrence equals the Pairwise kernel of its sum" setup = [MovingCases] begin
    B = by_pair(w, 1)
    D = Diagonal([0.5, 1.0, 2.0])
    R = PerStratum([1.5, 1.2, 0.9])
    for C in (I, 0.5I, K, D), ms in ((), (CR.Depletion(1.0e4),))
        r = Recurrence(Moving(PerStratum(w), P); coupling = C, modifiers = ms)
        mixed = stack(l -> Matrix(C * B[:, :, l]), 1:L)
        pair = Recurrence(Pairwise(mixed); modifiers = ms)
        y = r(x; history = h)
        @test y ≈ pair(x; history = h)
        @test CR.pressure(r, x; history = h) ≈ CR.pressure(pair, x; history = h)
        part = r(x; history = h, stop = 7, record = CR.Resume())
        @test [part.y r(x; state = part.state)] ≈ y
        # The growth rate, and the gain that gives it back.
        a, b = CR.growth(r, R), CR.growth(pair, R)
        @test a.rate ≈ b.rate
        @test a.profile ≈ b.profile
        @test CR.growth_gain(r, 0.1) ≈ CR.growth_gain(pair, 0.1)
    end
    still = Moving(PerStratum(w), Matrix(1.0I, S, S))
    @test Recurrence(still; coupling = K)(x; history = h) ≈
        Recurrence(PerStratum(w); coupling = K)(x; history = h)
end

@testitem "Moving: a same-day weight has not moved" setup = [MovingCases] begin
    B, w0 = by_pair(w, 1), 0.1
    r = Recurrence(Moving(PerStratum(w), P); coupling = K, same_day = w0)
    z = [h zeros(S, T)]
    for t in 1:T
        p = K * sum(l -> B[:, :, l] * z[:, L + t - l], 1:L)
        z[:, L + t] = (I - w0 .* x[:, t] .* K) \ (x[:, t] .* p)
    end
    @test r(x; history = h) ≈ z[:, (L + 1):end]
    # The step carries the growth it reports.
    R = [1.5, 1.2, 0.9]
    (; rate, profile) = CR.growth(r, PerStratum(R))
    seed = CR.exponential_history(profile, rate, L)
    y = r(PerStratum(R); history = seed, stop = 2)
    @test y[:, 2] ≈ exp(rate) .* y[:, 1]
end

@testitem "Moving: delays by the stratum infected in" setup = [MovingCases] begin
    using Distributions
    ds = [Poisson(1.0), Poisson(2.0), Geometric(0.4)]
    m = stack(d -> pdf.(d, 0:5), ds; dims = 1)
    c = Convolution(Moving(PerStratum(ds), P); lags = 6)
    @test c(x) ≈ Convolution(Moving(PerStratum(m), P))(x)
    r = Recurrence(Moving(PerStratum(ds), P); lags = 6, coupling = 0.5K)
    by_masses = Recurrence(
        Moving(PerStratum(m[:, 2:end]), P); coupling = 0.5K,
        same_day = PerStratum(m[:, 1])
    )
    @test r(x; history = h) ≈ by_masses(x; history = h)
end

@testitem "Moving: forms it does not take" setup = [MovingCases] begin
    k = Moving(PerStratum(w), P)
    @test_throws "fixed over time" Moving(w, P)
    @test_throws "fixed over time" Moving(TimeVarying(w), P)
    @test_throws "fixed over time" Moving([0.5], TimeVarying(P))
    @test_throws DimensionMismatch Moving([0.5], ones(2, 3))
    @test_throws "between 3 strata but the input has 2" Convolution(k)(
        ones(2, 5)
    )
    @test_throws DimensionMismatch Recurrence(k)(
        ones(2, 5); history = ones(2, 4)
    )
    @test_throws "FFTMethod() has no transform" Convolution(
        k; method = CR.FFTMethod()
    )
    @test_throws "one term for each lag" CR.contributions(Convolution(k), x)
    @test_throws "a route's kernel cannot be a Moving" Pairwise(K => k, K => k)
    @test_throws ArgumentError TimeVarying(k)
end

@testitem "JLArrays: a Moving kernel names what it cannot do" setup = [MovingCases] begin
    using JLArrays
    k, h0 = Moving(JLArray(w[1, :]), JLArray(P)), JLArray(h)
    @test_throws "no loops for device arrays" Convolution(k)(JLArray(x))
    @test_throws "no loops for device arrays" Recurrence(k)(
        JLArray(x); history = h0
    )
end

@testitem "Moving: growth reaches the rate of the compartments it stands for" setup = [MovingCases] begin
    # Two infection stages of mean 2 days each, with people who move between
    # strata at rates `Q`, against the largest eigenvalue of the compartments.
    Q, K2 = [-0.15 0.1; 0.15 -0.1], [1.8 0.4; 0.3 1.1]
    M = [Q - 0.5I K2 / 2; Matrix(0.5I, 2, 2) Q - 0.5I]
    exact = maximum(real, eigvals(M))
    gen(x) = 1 - (1 + x / 2) * exp(-x / 2)
    function rate(steps)
        g = [gen((l + 0.5) / steps) - gen((l - 0.5) / steps) for l in 1:60steps]
        r = Recurrence(Moving(g, exp(Q / steps)); coupling = K2)
        return CR.growth(r).rate * steps
    end
    @test rate(16) ≈ exact atol = 1.0e-4
    @test abs(rate(16) - exact) < abs(rate(8) - exact) / 3
end
