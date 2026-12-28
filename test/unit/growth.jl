@testitem "growth: roots of the Euler–Lotka equation" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    g = [0.2, 0.5, 0.3]
    rate(R, k) = CR.growth(Recurrence(k), R).rate
    @test rate(1.0, g) ≈ 0 atol = 1.0e-14
    @test rate(2.0, [1.0]) ≈ log(2.0)
    @test CR.growth(Recurrence(g), 1.5).profile === true
    @test CR.growth(Recurrence(g)).rate ≈ 0 atol = 1.0e-14
    kernels = (
        [0.2, 0.5, 0.3],
        [0.05, 0.2, 0.3, 0.25, 0.12, 0.08],
        [0.0, 0.1, 0.6, 0.3],
    )
    for R in 0.3:0.3:3, k in kernels
        r = rate(R, k)
        @test abs(
            R * sum(k[l] * exp(-r * l) for l in eachindex(k)) - 1
        ) < 1.0e-10
        @test CR.growth_gain(Recurrence(k), r) ≈ R
    end
    # Every float type converges to its own precision.
    for T in (Float32, Float16, BigFloat), R in 0.3:0.1:3, k in kernels
        r = rate(T(R), T.(k))
        @test r isa T
        res = T(R) * sum(T(k[l]) * exp(-r * l) for l in eachindex(k)) - 1
        @test abs(res) <= 8 * eps(T)
    end
    # Faster spread, faster growth; R below one shrinks.
    @test rate(1.5, g) > rate(1.2, g) > 0
    @test rate(0.8, g) < 0
    # An input with no rate gives NaN, so a sampler rejects the draw.
    for (R, k) in ((0.0, g), (-1.0, g), (Inf, g), (NaN, g), (1.5, zeros(3)))
        @test isnan(rate(R, k))
    end
    @test rate(Inf32, Float32.(g)) isa Float32
    # The modifiers are not applied.
    pool = Recurrence(g; modifiers = (CR.Depletion(100.0),))
    @test CR.growth(pool, 1.5) == CR.growth(Recurrence(g), 1.5)
    @test (@inferred CR.growth(Recurrence(g), 1.5)).rate isa Float64
    @test (@inferred CR.growth_gain(Recurrence(g), 0.1)) isa Float64
    gr(R, g) = ComposableRecurrences.growth(Recurrence(g), R).rate
    alloc(R, g) = (gr(R, g); @allocated gr(R, g))
    @test alloc(1.5, g) == 0 skip = Base.JLOptions().code_coverage != 0
end

@testitem "growth: its derivative is the implicit one" begin
    using ComposableRecurrences
    using ForwardDiff
    CR = ComposableRecurrences
    R, g = 1.6, [0.05, 0.2, 0.3, 0.25, 0.12, 0.08]
    rate(R, k) = CR.growth(Recurrence(k), R).rate
    r = rate(R, g)
    E = [exp(-r * l) for l in eachindex(g)]
    A, B = sum(g .* E), sum(eachindex(g) .* g .* E)
    θ = vcat(R, g)
    ∇ = ForwardDiff.gradient(θ -> rate(θ[1], view(θ, 2:length(θ))), θ)
    @test ∇[1] ≈ A / (R * B)
    @test ∇[2:end] ≈ E ./ B
    # A dual R with a plain kernel takes the same step.
    @test ForwardDiff.derivative(R -> rate(R, g), R) ≈ A / (R * B)
    @test ForwardDiff.derivative(ρ -> CR.growth_gain(Recurrence(g), ρ), r) ≈
        R * B / A
end

@testitem "growth: strata that do not mix have a rate each" begin
    using ComposableRecurrences, ForwardDiff
    CR = ComposableRecurrences
    G = [0.2 0.5 0.3; 0.6 0.3 0.1; 0.1 0.1 0.8]
    R = [1.5, 0.8, 2.2]
    each = [CR.growth(Recurrence(G[i, :]), R[i]).rate for i in 1:3]
    per = Recurrence(PerStratum(G))
    out = @inferred CR.growth(per, PerStratum(R))
    @test out.rate ≈ each
    @test out.profile === true
    # A gain over strata and time is read at `at`, as is a kernel over time.
    Rt = hcat(reverse(R), R)
    @test CR.growth(per, Rt; at = 2).rate ≈ each
    Gt = cat(reverse(G; dims = 1), G; dims = 3)
    over_time = Recurrence(TimeVarying(PerStratum(Gt)))
    @test CR.growth(over_time, Rt; at = 2).rate ≈ each
    # One kernel, a gain per stratum.
    shared = CR.growth(Recurrence(G[1, :]), PerStratum(R)).rate
    @test shared ≈ [CR.growth(Recurrence(G[1, :]), x).rate for x in R]
    @test (@inferred CR.growth_gain(per, each)) ≈ R
    # A stratum with no rate is NaN and the others keep theirs.
    part = CR.growth(per, PerStratum([1.5, 0.0, Inf])).rate
    @test part[1] ≈ each[1]
    @test isnan(part[2]) && isnan(part[3])
    @test (@inferred CR.growth_gain(per, 0.1)) ≈
        [CR.growth_gain(Recurrence(G[i, :]), 0.1) for i in 1:3]
    @test ForwardDiff.derivative(r -> CR.growth_gain(per, r), 0.1) ≈
        [
        ForwardDiff.derivative(
            r -> CR.growth_gain(Recurrence(G[i, :]), r), 0.1
        ) for i in 1:3
    ]
    # The seed grows at each stratum's rate from the first step.
    h = CR.exponential_history([3.0, 5.0, 2.0], out.rate, 3)
    y = per(PerStratum(R); history = h, stop = 2)
    @test y[:, 2] ./ y[:, 1] ≈ exp.(out.rate)
end

@testitem "growth: strata that do not mix are each solved as a series" begin
    using ComposableRecurrences, ForwardDiff
    CR = ComposableRecurrences
    g = [0.2, 0.3, 0.3, 0.1, 0.05, 0.05]
    series = CR.growth(Recurrence(g), 1.5)
    row = reshape(g, 1, :)
    one = Recurrence(PerStratum(row))
    # The rate is the series' in a vector, whatever form the gain takes.
    for gain in (PerStratum([1.5]), [1.5], 1.5)
        out = @inferred CR.growth(one, gain)
        @test out.rate isa Vector{Float64}
        @test out.rate == [series.rate]
        @test out.profile === true
    end
    @test CR.growth(Recurrence(PerStratum(row); coupling = CR.I), 1.5).rate ==
        [series.rate]
    # A gain with no rate is NaN.
    @test isnan(only(CR.growth(one, PerStratum([0.0])).rate))
    # Several strata, with a kernel each or one between them.
    R = [1.5, 0.7, 0.0]
    rates = [CR.growth(Recurrence(g), x).rate for x in R]
    for r in (Recurrence(PerStratum(repeat(row, 3))), Recurrence(g))
        out = @inferred CR.growth(r, PerStratum(R))
        @test isequal(out.rate, rates)
        @test out.profile === true
    end
    scaled = CR.growth(Recurrence(g; coupling = 0.5 * CR.I), PerStratum(R))
    @test scaled.rate[1] == CR.growth(Recurrence(g), 0.75).rate
    @test_throws DimensionMismatch CR.growth(
        Recurrence(PerStratum(repeat(row, 2))), PerStratum(R)
    )
    # The derivative is the series'.
    d(x) = only(CR.growth(one, PerStratum([x])).rate)
    @test ForwardDiff.derivative(d, 1.5) ≈
        ForwardDiff.derivative(x -> CR.growth(Recurrence(g), x).rate, 1.5)
end

# A scaled coupling scales the gain, whichever way the kernel is written.
@testitem "growth: every kernel form reads a scaled coupling" begin
    using ComposableRecurrences
    using ComposableRecurrences: Gather, Lags
    using LinearAlgebra: Diagonal, I
    CR = ComposableRecurrences
    g, R, T = [0.1, 0.3, 0.3, 0.2, 0.1], 1.5, 8
    @testset "$S strata, coupling $c" for S in (1, 3), c in (1, 2, 0.5)
        rate = CR.growth(Recurrence(g), c * R).rate
        rows = repeat(reshape(g, 1, :), S)
        kernels = (
            g, PerStratum(rows), Gather(PerStratum(rows), collect(1:S)),
            TimeVarying(repeat(g, 1, T)),
            TimeVarying(PerStratum(repeat(rows, 1, 1, T))),
            Lags(1:5, g), Lags(1:5, PerStratum(rows)),
        )
        # One stratum can take the coupling as a matrix too.
        couplings = (c * I, Diagonal(fill(c, S)), fill(c, 1, 1))
        S == 1 || (couplings = couplings[1:2])
        @testset "$(nameof(typeof(k))) $i, $(nameof(typeof(C)))" for
            (i, k) in pairs(kernels), C in couplings

            r = Recurrence(k; coupling = C)
            rates = CR.growth(r, PerStratum(fill(R, S))).rate
            @test all(isapprox.(rates, rate; rtol = 1.0e-10))
            # The recurrence started at that rate keeps to it.
            h = CR.exponential_history(ones(S), rate, 5)
            y = r(fill(R, S, 2); history = h, stop = 2)
            @test y[:, 2] ./ y[:, 1] ≈ fill(exp(rate), S)
        end
    end
end

@testitem "growth: a Diagonal coupling gives each stratum its rate" begin
    using ComposableRecurrences, ForwardDiff
    using LinearAlgebra: Diagonal
    CR = ComposableRecurrences
    g, d, R = [0.1, 0.3, 0.3, 0.2, 0.1], [2.0, 1.0, 0.5], [1.5, 0.9, 1.2]
    rates(x) = [CR.growth(Recurrence(g), y).rate for y in x]
    rows = repeat(reshape(g, 1, :), 3)
    for k in (g, PerStratum(rows), TimeVarying(repeat(g, 1, 8)))
        r = Recurrence(k; coupling = Diagonal(d))
        out = @inferred CR.growth(r, PerStratum(R))
        @test out.rate ≈ rates(d .* R)
        @test out.profile === true
        # The coupling alone gives the number of strata.
        @test CR.growth(r, 1.5).rate ≈ rates(1.5 .* d)
        @test CR.growth_gain(r, out.rate) ≈ R
    end
    rate(x) = CR.growth(Recurrence(g), x).rate
    # A matrix of weights over time is one series.
    @test CR.growth(Recurrence(TimeVarying(repeat(g, 1, 8))), 1.5).rate ≈
        rate(1.5)
    by_factor(x) = CR.growth(Recurrence(g; coupling = Diagonal(x)), 1.5).rate
    @test ForwardDiff.jacobian(by_factor, d) ≈
        Diagonal(1.5 .* ForwardDiff.derivative.(rate, 1.5 .* d))
    @test_throws DimensionMismatch CR.growth(
        Recurrence(g; coupling = Diagonal(d)), PerStratum([1.5, 1.5])
    )
end

@testitem "growth: strata that do not all reach each other grow as the fastest group" begin
    using ComposableRecurrences, ForwardDiff, SparseArrays
    using ComposableRecurrences: Pairwise
    CR = ComposableRecurrences
    g = [0.5, 0.5]
    block = [0.8 0.2 0.0; 0.2 0.8 0.0; 0.0 0.0 1.0]
    triangle = [0.8 0.0 0.0; 0.1 0.8 0.0; 0.1 0.2 1.0]
    ring = [0.0 0.0 1.0; 1.0 0.0 0.0; 0.0 1.0 0.0]
    kernel(K) = Pairwise(cat(0.5 .* K, 0.5 .* K; dims = 3))
    growth(K, R) = CR.growth(Recurrence(g; coupling = K), PerStratum(R))
    linked(K) = max.(K, 1.0e-12)
    @testset "coupling $K, gains $R" for K in (
                block, triangle, permutedims(triangle),
            ), R in ([1.5, 1.2, 1.1], [1.1, 1.2, 1.6], [0.0, 0.0, 1.2])

        # The limit of weak links between the groups.
        out, near = growth(K, R), growth(linked(K), R)
        @test out.rate ≈ near.rate rtol = 1.0e-6
        @test out.profile ≈ near.profile atol = 1.0e-6
        for r in (
                Recurrence(g; coupling = sparse(K)),
                Recurrence(g; coupling = TimeVarying(cat(ring, K; dims = 3))),
                Recurrence(kernel(K)),
            )
            @test CR.growth(r, PerStratum(R); at = 2).rate ≈ out.rate
        end
        ∇ = ForwardDiff.gradient(x -> growth(K, x).rate, R)
        @test ∇ ≈ ForwardDiff.gradient(x -> growth(linked(K), x).rate, R) atol =
            1.0e-6
        @test all(isfinite, ForwardDiff.gradient(k -> growth(k, R).rate, K))
        @test CR.growth_gain(Recurrence(g; coupling = K), 0.05) ≈
            CR.growth_gain(Recurrence(g; coupling = linked(K)), 0.05)
    end
    # The fastest group is a single series.
    @test growth(block, [1.1, 1.2, 1.6]).rate ≈
        CR.growth(Recurrence(g), 1.6).rate
    @test growth(block, [1.1, 1.2, 1.6]).profile ≈ [0, 0, 1]
    # Groups that grow at the same rate, or nearly, have a finite derivative.
    apart = [1.0 0.0; 0.0 1.0]
    for K in (apart, sparse(apart), [1.0 0.0; 0.5 1.0]), R in 0.2:0.4:5,
            δ in (0.0, 1.0e-12, 1.0e-9, 0.3)

        gains = [R, R + δ]
        out = growth(K, gains)
        @test out.rate ≈ CR.growth(Recurrence(g), R + δ).rate atol = 1.0e-7
        @test all(>=(-1.0e-12), out.profile)
        @test sum(out.profile) ≈ 1
        ∇ = ForwardDiff.gradient(x -> growth(K, x).rate, gains)
        @test sum(∇) ≈
            ForwardDiff.derivative(
            x -> CR.growth(Recurrence(g), x).rate, R + δ
        ) rtol = 1.0e-6
    end
    # Weak links between strata whose rates are equal or nearly so.
    for ϵ in exp10.(-14:2:-2), δ in (0.0, exp10.(-13:-1)...), S in (2, 4)
        K = fill(ϵ, S, S)
        foreach(i -> K[i, i] = 1, 1:S)
        (; profile) = growth(K, 1.3 .+ δ .* (0:(S - 1)))
        @test all(>=(-1.0e-12), profile)
        @test sum(profile) ≈ 1
    end
    # Two strata have their profile in closed form: with equal kernels and
    # links `ϵ` the shares are in the ratio `(δ + √(δ² + 4ϵ²)) / 2ϵ`, for `δ`
    # the difference of the gains, over 1.3 at this size.
    ϵ, δ = 1.0e-10, 1.0e-7
    ratio = (δ / 1.3 + hypot(δ / 1.3, 2ϵ)) / 2ϵ
    @test growth([1 ϵ; ϵ 1], [1.3, 1.3 + δ]).profile ≈
        [1, ratio] ./ (1 + ratio) rtol = 1.0e-6
    # A coupling that underflows to zero.
    far(γ) = [1.0 500.0; 500.0 1.0] .^ (-γ)
    @test growth(far(120.0), [1.2, 1.2]).rate ≈
        growth(far(110.0), [1.2, 1.2]).rate
    mixed = [0.8 0.2; 0.2 0.8]
    @test_throws "takes a number" CR.growth_gain(
        Recurrence(g; coupling = mixed), [0.1, 0.2]
    )
    # A gain that needs the sums scaled, with a sparse coupling.
    huge = PerStratum([1.0e150, 1.0e150])
    @test CR.growth(Recurrence(g; coupling = sparse(mixed)), huge).rate ≈
        CR.growth(Recurrence(g; coupling = mixed), huge).rate
    # Strata may reach each other through others alone.
    @test isfinite(growth(ring, [1.5, 1.2, 1.1]).rate)
    # A stratum with no transmission of its own is still reached.
    @test isfinite(
        CR.growth(
            Recurrence(g; coupling = block .+ 0.1), PerStratum([1.5, 0.0, 1.1])
        ).rate
    )
end

@testitem "growth: strata that mix have one rate and a profile" begin
    using ComposableRecurrences, LinearAlgebra, Random, SparseArrays
    CR = ComposableRecurrences
    rng = Xoshiro(11)
    S, L = 3, 4
    K = [0.9 0.1 0.0; 0.3 0.6 0.1; 0.05 0.15 0.8]
    G = rand(rng, S, L)
    R = [1.8, 0.9, 1.2]
    # The dense matrix the step discounts, and its largest eigenpair.
    weight(ρ, j) = sum(G[j, l] * exp(-ρ * l) for l in 1:L)
    discounted(ρ, R = R) =
        Diagonal(R) * K * Diagonal([weight(ρ, j) for j in 1:S])
    function eigenpair(M)
        E = eigen(M)
        i = argmax(real.(E.values))
        v = real.(E.vectors[:, i])
        return real(E.values[i]), v ./ sum(v)
    end
    r = Recurrence(PerStratum(G); coupling = K)
    out = @inferred CR.growth(r, PerStratum(R))
    λ, v = eigenpair(discounted(out.rate))
    @test λ ≈ 1
    @test out.profile ≈ v
    @test sum(out.profile) ≈ 1
    # The seed in that shape grows at the rate in every stratum.
    h = CR.exponential_history(10 .* out.profile, out.rate, L)
    y = r(PerStratum(R); history = h, stop = 3)
    @test y[:, 2] ./ y[:, 1] ≈ fill(exp(out.rate), S)
    @test y[:, 3] ./ y[:, 2] ≈ fill(exp(out.rate), S)
    # The gain's scale for a rate is the eigenvalue's reciprocal.
    c = @inferred CR.growth_gain(r, 0.05)
    @test c ≈ 1 / first(eigenpair(discounted(0.05, ones(S))))
    @test CR.growth(r, c).rate ≈ 0.05
    # The other forms that mix: a sparse coupling, a pairwise kernel, routes
    # and a coupling that cycles, whose power iteration needs its shift.
    P = [K[i, j] * G[j, l] for i in 1:S, j in 1:S, l in 1:L]
    for op in (
            Recurrence(PerStratum(G); coupling = sparse(K)),
            Recurrence(Pairwise(P)),
            Recurrence(Pairwise(K => PerStratum(G))),
        )
        o = CR.growth(op, PerStratum(R))
        @test o.rate ≈ out.rate
        @test o.profile ≈ out.profile
    end
    cycle = Recurrence([1.0]; coupling = [0.0 2.0; 0.5 0.0])
    @test CR.growth(cycle).rate ≈ 0 atol = 1.0e-12
    @test CR.growth(cycle).profile ≈ [2 / 3, 1 / 3]
    # An input with no rate gives NaN: no gain, an infinite or NaN gain.
    for bad in (zeros(S), fill(Inf, S), fill(NaN, S), [1.5, Inf, 1.2])
        o = @inferred CR.growth(r, PerStratum(bad))
        @test isnan(o.rate)
        @test all(isnan, o.profile)
    end
end

@testitem "growth: the derivative of the rate and the profile" begin
    using ComposableRecurrences, ForwardDiff, LinearAlgebra, Random
    CR = ComposableRecurrences
    rng = Xoshiro(12)
    S, L = 3, 4
    K = [0.9 0.1 0.0; 0.3 0.6 0.1; 0.05 0.15 0.8]
    θ = vcat([1.8, 0.9, 1.2], vec(rand(rng, S, L)), vec(K))
    function parts(θ)
        G = reshape(θ[(S + 1):(S + S * L)], S, L)
        return θ[1:S], G, reshape(θ[(end - S * S + 1):end], S, S)
    end
    function pair(θ)
        R, G, K = parts(θ)
        o = CR.growth(Recurrence(PerStratum(G); coupling = K), PerStratum(R))
        return vcat(o.rate, o.profile)
    end
    # The implicit derivative of `F(v, ρ) = (M(ρ) v - v, Σ v - 1)` from its
    # dense Jacobians, with `M` differentiated in `θ` at the pair held fixed.
    z = pair(θ)
    function residual(z, θ)
        R, G, K = parts(θ)
        ρ, v = z[1], z[2:end]
        w = [sum(G[j, l] * exp(-ρ * l) for l in 1:L) for j in 1:S]
        return vcat(R .* (K * (w .* v)) .- v, sum(v) - 1)
    end
    Fz = ForwardDiff.jacobian(z -> residual(z, θ), z)
    Fθ = ForwardDiff.jacobian(θ -> residual(z, θ), θ)
    @test ForwardDiff.jacobian(pair, θ) ≈ -(Fz \ Fθ)
end

@testitem "growth: a solve stops when done or at its limit" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    shrink = (x, a) -> (first(x) / a,)
    small = (x, a) -> first(x) < 1
    x, found = @inferred CR._iterate_until(shrink, small, (8.0,), 10, 2)
    @test x == (0.5,)
    @test found
    x, found = @inferred CR._iterate_until(shrink, small, (8.0,), 2, 2)
    @test x == (2.0,)
    @test !found
    # A Newton step with no logarithm to take is NaN, and counts as settled.
    @test isnan(@inferred CR._newton_step(-1.0, 2.0))
    ρ, Δ = @inferred CR._newton_iterate(
        [0.5, 0.5], [1.0, 0.0], [2.0, 2.0], 0.0
    )
    @test ρ[1] == 0.5 && Δ[1] == 0
    @test isnan(ρ[2]) && isnan(Δ[2])
    half = exp(1.0) / 2
    @test CR._newton_iterate(0.5, exp(1.0), 2.0, 0.0) == (0.5 + half, half)
    @test CR._settled((1.0, NaN))
    @test !CR._settled((1.0, 0.1))
    @test CR._settled(([1.0, 2.0], [0.0, NaN]))
end

@testitem "Growth: the array behind a pairwise or gathered kernel gives the buffers' layout" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    P = [0.1 0.2; 0.3 0.4; 0.5 0.6]
    @test CR._array_of(Pairwise(P)) isa AbstractArray
    @test CR._array_of(CR.Gather(PerStratum(P), [1, 2])) isa AbstractArray
    @test CR._array_of(nothing) === nothing
    routes = Pairwise(
        [0.5 0.1; 0.1 0.5] => [0.2, 0.3], [0.1 0.0; 0.0 0.1] => [0.1, 0.2]
    )
    @test CR._array_of(routes) == [0.5 0.1; 0.1 0.5]
end

@testitem "growth: very small reproduction numbers with a long kernel" begin
    using ComposableRecurrences, ForwardDiff
    CR = ComposableRecurrences
    # Euler–Lotka in logs, as the sum itself overflows: `log(R Σ k_l e^{-ρ l})`.
    function residual(R, k, ρ)
        t = [log(x) - ρ * l for (l, x) in enumerate(k) if x > 0]
        top = maximum(t)
        return log(R) + top + log(sum(exp.(t .- top)))
    end
    spike = vcat(1.0, zeros(40))
    tail = vcat(1.0, fill(1.0e-20, 40))
    pair = vcat(0.5, 0.5, zeros(197))
    pair_root(R) = -log((sqrt(1 + 8 / R) - 1) / 2)
    cases = (
        (spike, 1.0e-10, log(1.0e-10)),
        (tail, 1.0e-10, nothing),
        (pair, 1.0e-6, pair_root(1.0e-6)),
        (vcat(0.5, 0.5, zeros(10)), 1.0e-6, pair_root(1.0e-6)),
    )
    for (k, R, root) in cases
        # A gain of one value and a gain over time take the same sums.
        for gain in (R, [R])
            ρ = CR.growth(Recurrence(k), gain).rate
            root === nothing || @test ρ ≈ root
            @test abs(residual(R, k, ρ)) < 1.0e-8
        end
        @test CR.growth_gain(Recurrence(k), CR.growth(Recurrence(k), R).rate) ≈
            R rtol = 1.0e-8
    end
    # The growth gain is finite at a very negative rate.
    @test CR.growth_gain(Recurrence(pair), pair_root(1.0e-6)) ≈ 1.0e-6
    # A rate that is not solvable is still NaN.
    @test isnan(CR.growth(Recurrence(zeros(41)), 1.0e-10).rate)
    @test isnan(CR.growth(Recurrence(spike), 0.0).rate)
    # Other float types.
    @test CR.growth(Recurrence(Float32.(pair)), 1.0f-6).rate isa Float32
    @test CR.growth(Recurrence(Float32.(pair)), 1.0f-6).rate ≈
        Float32(pair_root(1.0e-6)) rtol = 1.0f-4
end

@testitem "growth: its derivative at a very small reproduction number" begin
    using ComposableRecurrences, ForwardDiff
    CR = ComposableRecurrences
    pair(g) = vcat(g, zeros(197))
    g = [0.5, 0.5]
    R = 1.0e-6
    rate(R, k) = CR.growth(Recurrence(k), R).rate
    r = rate(R, pair(g))
    # With weights `k_1 = k_2 = 1/2` the implicit derivatives are
    # `∂ρ/∂R = A / (R B)` and `∂ρ/∂k_l = e^{-ρ l} / B`.
    E = exp.(-r .* (1:2))
    A, B = sum(g .* E), sum((1:2) .* g .* E)
    θ = vcat(R, g)
    ∇ = ForwardDiff.gradient(θ -> rate(θ[1], pair(θ[2:3])), θ)
    @test ∇[1] ≈ A / (R * B)
    @test ∇[2:3] ≈ E ./ B
    # A gain over time takes the same derivative.
    @test ForwardDiff.derivative(
        R -> CR.growth(Recurrence(pair(g)), [R]).rate, R
    ) ≈ A / (R * B)
    # And so does the growth gain.
    @test ForwardDiff.derivative(
        ρ -> CR.growth_gain(Recurrence(pair(g)), ρ), r
    ) ≈ R * B / A
end

@testitem "growth: strata that mix, and other kernels, at a very small reproduction number" begin
    using ComposableRecurrences, ForwardDiff, LinearAlgebra
    CR = ComposableRecurrences
    tail = 197
    g = [0.5, 0.5]
    pair_root(R) = -log((sqrt(1 + 8 / R) - 1) / 2)
    R = 1.0e-6
    root = pair_root(R)
    # Rows that sum to one have the largest eigenvalue one, so strata that
    # mix take the rate of one series with the same kernel.
    K = [0.7 0.3; 0.4 0.6]
    long = vcat(g, zeros(tail))
    plain = Recurrence(long; coupling = K)
    out = CR.growth(plain, PerStratum([R, R]))
    @test out.rate ≈ root
    @test sum(out.profile) ≈ 1
    @test CR.growth_gain(plain, root) ≈ R rtol = 1.0e-8
    # A kernel for each stratum, through the entries of the matrix.
    each = Recurrence(
        PerStratum(hcat(vcat(g', g'), zeros(2, tail))); coupling = K
    )
    @test CR.growth(each, PerStratum([R, R])).rate ≈ root
    @test CR.growth_gain(each, root) ≈ R rtol = 1.0e-8
    # A kernel over time takes a step of the recurrence for the matrix.
    G = hcat(vcat(g', g'), zeros(2, tail))
    varying = Recurrence(
        TimeVarying(PerStratum(cat(G, 0.9 .* G; dims = 3))); coupling = K
    )
    @test CR.growth(varying, PerStratum([R, R])).rate ≈ root
    @test CR.growth_gain(varying, root) ≈ R rtol = 1.0e-8
    # Strata that do not mix with a kernel over time, read at its time.
    over = Recurrence(TimeVarying(PerStratum(cat(G, 0.9 .* G; dims = 3))))
    @test CR.growth(over, PerStratum([R, R])).rate ≈ [root, root]
    @test CR.growth(over, PerStratum([R, R]); at = 2).rate ≈
        fill(pair_root(0.9 * R), 2)
    @test CR.growth_gain(over, [root, root]) ≈ [R, R] rtol = 1.0e-8
    # Strata that do not mix, with a kernel each.
    strata = Recurrence(PerStratum(hcat(vcat(g', g'), zeros(2, tail))))
    rates = CR.growth(strata, PerStratum([R, R])).rate
    @test rates ≈ [root, root]
    @test CR.growth_gain(strata, rates) ≈ [R, R] rtol = 1.0e-8
    # Strata that do not mix, with one kernel and a gain each.
    shared = CR.growth(Recurrence(long), PerStratum([R, 1.0e-3])).rate
    @test shared ≈ [root, pair_root(1.0e-3)]
    # Derivatives are the implicit ones, as for a series.
    E = exp.(-root .* (1:2))
    A, B = sum(g .* E), sum((1:2) .* g .* E)
    dR = ForwardDiff.derivative(
        x -> CR.growth(plain, PerStratum([x, x])).rate, R
    )
    @test dR ≈ A / (R * B)
    @test ForwardDiff.derivative(
        x -> CR.growth(varying, PerStratum([x, x])).rate, R
    ) ≈ A / (R * B)
    @test ForwardDiff.derivative(
        x -> CR.growth(over, PerStratum([x, x])).rate[1], R
    ) ≈ A / (R * B)
    @test ForwardDiff.derivative(ρ -> CR.growth_gain(plain, ρ), root) ≈
        R * B / A
    # A rate that is not solvable is still NaN.
    dead = Recurrence(zeros(41); coupling = K)
    @test isnan(CR.growth(dead, PerStratum([R, R])).rate)
end

@testitem "growth: the scale of the sums is type stable, and Lags is scaled" begin
    using ComposableRecurrences, Test
    CR = ComposableRecurrences
    tail = 197
    g = [0.5, 0.5]
    pair_root(R) = -log((sqrt(1 + 8 / R) - 1) / 2)
    strata = Recurrence(PerStratum(hcat(vcat(g', g'), zeros(2, tail))))
    L = CR._nlags(strata.kernel)
    v = ones(2)
    for ρ in ([0.1, 0.2], [-1.0, -2.0])
        m, d, s = @inferred CR._discounted(strata, true, 1, v, ρ, L)
        @test s isa Vector{Float64}
        @test length(s) == 2
    end
    m, d, s = CR._discounted(strata, true, 1, v, [0.1, 0.2], L)
    @test all(iszero, s)
    # A kernel that reads a few lags is scaled as the vector kernel is.
    R = 1.0e-6
    lags = CR.Lags([1, 2, tail + 2], [0.5, 0.5, 0.0])
    @test CR.growth(Recurrence(lags), R).rate ≈ pair_root(R)
    @test CR.growth_gain(Recurrence(lags), pair_root(R)) ≈ R rtol = 1.0e-8
    each = CR.Lags(
        [1, 2, tail + 2],
        PerStratum([0.5 0.5 0.0; 0.5 0.5 0.0])
    )
    @test CR.growth(Recurrence(each), PerStratum([R, R])).rate ≈
        [pair_root(R), pair_root(R)]
end

@testitem "growth: a gathered stratum far below the others is scaled by its own weights" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    tail = 197
    R = 1.0e-6
    W = [0.5 0.5 zeros(1, tail); 1.0e-300 1.0e-300 zeros(1, tail)]
    gathered = Recurrence(CR.Gather(PerStratum(W), [2, 1]))
    rate = CR.growth(gathered, PerStratum([R, R])).rate
    each = [
        CR.growth(Recurrence(PerStratum(W[i:i, :])), PerStratum([R])).rate[1]
            for i in (2, 1)
    ]
    @test all(isfinite, rate)
    @test rate ≈ each
end

@testitem "growth: every kernel form is scaled at a very small reproduction number" begin
    using ComposableRecurrences, ForwardDiff, LinearAlgebra
    CR = ComposableRecurrences
    # Euler–Lotka in logs, as the sum itself overflows.
    function residual(R, k, ρ)
        t = [log(x) - ρ * l for (l, x) in enumerate(k) if x > 0]
        top = maximum(t)
        return log(R) + top + log(sum(exp.(t .- top)))
    end
    # The largest term is at the last lag, where `exp(-ρ l)` overflows: a
    # scale of zero would hold it at the largest float and lose the root.
    k = vcat(0.5, 0.5, zeros(196), 1.0e-300)
    L = length(k)
    R = 1.0e-6
    ρ = CR.growth(Recurrence(k), R).rate
    @test abs(residual(R, k, ρ)) < 1.0e-10
    @test CR._overflows(ρ, L)
    K = [0.7 0.3; 0.4 0.6]
    primary = CR.Primary()
    # Each form with the time at which its step reads `k`.
    series = (
        ("computed", TimeVarying(CR.Derived(identity, k), primary), L + 1),
        (
            "computed by cohort",
            TimeVarying(CR.Derived(*, k, 1.0), primary), L + 1,
        ),
        ("change points", TimeVarying([1 => k, 3 => 0.5 .* k]), 1),
        ("change points, later", TimeVarying([1 => 0.5 .* k, 3 => k]), 3),
        ("columns", TimeVarying([k, 0.5 .* k]), 1),
        ("stacked columns", TimeVarying{CR.Secondary}(CR._Ragged([k, k])), 2),
        ("over time", TimeVarying(hcat(k, 0.5 .* k)), 1),
        ("over time, later", TimeVarying(hcat(0.5 .* k, k)), 2),
        ("by cohort", TimeVarying(repeat(k, 1, L + 1), primary), L + 1),
        ("lags", CR.Lags([1, 2, L], [0.5, 0.5, 1.0e-300]), 1),
        (
            "change points by cohort",
            TimeVarying([1 => k, 3 => k], primary), L + 1,
        ),
        # The first cohort has every lag and the rest the first two, which
        # at `L + 1` read `k` again.
        (
            "columns by cohort",
            TimeVarying(vcat([k], [k[1:2] for _ in 1:L]), primary), L + 1,
        ),
    )
    @testset "$name" for (name, kernel, at) in series
        r = Recurrence(kernel)
        rate = CR.growth(r, R; at).rate
        @test rate isa Float64
        @test rate ≈ ρ rtol = 1.0e-10
        # A gain over time is read at `at`.
        @test CR.growth(r, fill(R, at); at).rate ≈ ρ rtol = 1.0e-10
        @test CR.growth_gain(r, rate; at) ≈ R rtol = 1.0e-8
        # The derivative is the implicit one, `∂ρ/∂R = A / (R B)`, with `A`
        # and `B` the sums of `k_l e^{-ρ l}` and `l k_l e^{-ρ l}` scaled.
        E = [
            x > 0 ? exp(log(x) - rate * l - (-rate * L)) : 0.0
                for (l, x) in enumerate(k)
        ]
        A, B = sum(E), sum((1:L) .* E)
        @test ForwardDiff.derivative(x -> CR.growth(r, x; at).rate, R) ≈
            A / (R * B) rtol = 1.0e-8
    end
    # Strata, with a kernel each or a pairwise kernel, mixing or not.
    G = vcat(k', k')
    strata = (
        (
            "per stratum over time",
            TimeVarying(PerStratum(cat(G, G; dims = 3))), I,
        ),
        (
            "per stratum, change points",
            TimeVarying([1 => PerStratum(G), 3 => PerStratum(0.5 .* G)]), I,
        ),
        (
            "per stratum, computed",
            TimeVarying(CR.Derived(identity, PerStratum(G)), primary), I,
        ),
        (
            "per stratum over time, mixing",
            TimeVarying(PerStratum(cat(G, G; dims = 3))), K,
        ),
        (
            "per stratum, change points, mixing",
            TimeVarying([1 => PerStratum(G), 3 => PerStratum(0.5 .* G)]), K,
        ),
        (
            "pairwise over time", TimeVarying(
                Pairwise(reshape(vec(K) * transpose(vcat(k, k)), 2, 2, L, 2))
            ), I,
        ),
        (
            "pairwise by cohort", TimeVarying(
                Pairwise(
                    reshape(
                        vec(K) * transpose(repeat(k, L + 1)), 2, 2, L, L + 1
                    )
                ),
                primary,
            ), I,
        ),
    )
    @testset "$name" for (name, kernel, coupling) in strata
        r = Recurrence(kernel; coupling)
        at = kernel isa TimeVarying{CR.Primary} ? L + 1 : 1
        out = CR.growth(r, PerStratum([R, R]); at)
        @test all(≈(ρ; rtol = 1.0e-10), out.rate)
        @test sum(out.profile) ≈ 1
        gain = CR.growth_gain(r, out.rate; at)
        @test all(≈(R; rtol = 1.0e-8), gain)
    end
end

@testitem "growth: a kernel over time for one series reads its time" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    g = [0.2, 0.5, 0.3]
    # An `L × T` matrix is one series over time, not `L` strata.
    r = Recurrence(TimeVarying(hcat(g, 2 .* g, 4 .* g)))
    for (at, c) in ((1, 1), (2, 2), (3, 4))
        out = CR.growth(r, 1.5; at)
        @test out.rate isa Float64
        @test out.profile === true
        @test out.rate ≈ CR.growth(Recurrence(c .* g), 1.5).rate
        @test CR.growth_gain(r, out.rate; at) ≈ 1.5
    end
    # Its steps grow at the rate of the time they are read at.
    rate = CR.growth(r, 1.5; at = 3).rate
    h = CR.exponential_history(1.0, rate, 3)
    y = Recurrence(TimeVarying(hcat(g, g, 4 .* g, 4 .* g)))(
        1.5; history = h, start = 3, stop = 4
    )
    @test y[2] ≈ exp(rate) * y[1]
    # With a gain per stratum the strata share it.
    out = CR.growth(r, PerStratum([1.5, 3.0]); at = 2)
    @test out.rate ≈ [
        CR.growth(Recurrence(2 .* g), 1.5).rate,
        CR.growth(Recurrence(2 .* g), 3.0).rate,
    ]
    # Change points of lag vectors are one series too.
    pw = Recurrence(TimeVarying([1 => g, 2 => 2 .* g]))
    @test CR.growth(pw, 1.5; at = 2).rate ≈
        CR.growth(Recurrence(2 .* g), 1.5).rate
    @test CR.growth_gain(pw, 0.1) ≈ CR.growth_gain(Recurrence(g), 0.1)
end

@testitem "growth: a kernel by cohort is read once it has every lag" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    g = [0.2, 0.5, 0.3]
    computed = Recurrence(TimeVarying(CR.Derived(identity, g), CR.Primary()))
    cohort = Recurrence(TimeVarying(repeat(g, 1, 6), CR.Primary()))
    for r in (computed, cohort)
        @test_throws "take at > 3" CR.growth(r, 1.5)
        @test_throws "take at > 3" CR.growth(r, 1.5; at = 3)
        @test_throws "take at > 3" CR.growth_gain(r, 0.1)
        @test CR.growth(r, 1.5; at = 4).rate ≈
            CR.growth(Recurrence(g), 1.5).rate
        @test CR.growth_gain(r, 0.1; at = 4) ≈
            CR.growth_gain(Recurrence(g), 0.1)
    end
    # Lag `l` is read from the cohort at `at - l`.
    W = [1.0 2.0 3.0 4.0; 1.0 2.0 3.0 4.0]
    r = Recurrence(TimeVarying(W, CR.Primary()))
    @test CR.growth(r, 1.0; at = 4).rate ≈
        CR.growth(Recurrence([3.0, 2.0]), 1.0).rate
end

@testitem "growth: the scale is the logarithm of the sums" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    # Terms at the first and the last lag, whose scales are 700 apart.
    for w in (1.0e-300, 1.0e-20, 0.0), ρ in (-23.0, -3.5, 4.0)
        k = vcat(0.5, 0.5, zeros(196), w)
        t = [log(big(x)) - ρ * l for (l, x) in enumerate(k) if x > 0]
        s = Float64(log(sum(exp, t)))
        scale(kernel, ρ, n) = CR._log_scale(
            CR._growth_core(Recurrence(kernel), 1), ρ, 1, n
        )
        @test scale(k, ρ, nothing) ≈ s
        # The largest of strata that share a rate, and one for each stratum.
        G = PerStratum(vcat(k', 0.5 .* k'))
        @test scale(G, ρ, 2) ≈ s
        @test scale(G, [ρ, ρ], 2) ≈ [s, s - log(2)]
    end
    core = CR._growth_core(Recurrence(zeros(9)), 1)
    @test CR._log_scale(core, -99.0, 1, nothing) == 0
end

@testitem "growth: derivatives at very fast and very slow rates" begin
    using ComposableRecurrences, ForwardDiff
    CR = ComposableRecurrences
    # Two lags give a quadratic in `exp(-ρ)`. The lag of weight zero
    # makes the slowest rate take the scaled sums.
    function exact(x)
        R = exp(x[3])
        return log(R * (x[1] + sqrt(x[1]^2 + 4 * x[2] / R)) / 2)
    end
    rate(x) = CR.growth(Recurrence([x[1], x[2], 0.0]), exp(x[3])).rate
    for logR in (-300.0, -30.0, -1.0, 0.0, 1.0, 30.0, 300.0)
        x = [0.6, 0.4, logR]
        @test rate(x) ≈ exact(x) atol = 1.0e-12
        @test ForwardDiff.gradient(rate, x) ≈ ForwardDiff.gradient(exact, x)
        @test ForwardDiff.hessian(rate, x) ≈ ForwardDiff.hessian(exact, x)
    end
end

@testitem "growth: second derivatives of the rate and of the gain" begin
    using ComposableRecurrences, ForwardDiff
    using ComposableRecurrences: growth, growth_gain
    using LinearAlgebra: I
    g = [0.5, 0.3, 0.2]
    # The rate and gain again in `BigFloat`: the eigenvalue from the powers of
    # `M + I`, and the root by bisection.
    function eigenvalue(M)
        B = M + I
        for _ in 1:12
            B = B * B
            B ./= sum(B)
        end
        v = vec(sum(B; dims = 2))
        return sum(M * v) / sum(v)
    end
    discount(g, ρ) = sum(g[l] * exp(-ρ * l) for l in 1:3)
    function root(f)
        a, b = big(-3.0), big(3.0)
        for _ in 1:220
            m = (a + b) / 2
            f(m) > 0 ? (a = m) : (b = m)
        end
        return a
    end
    function differences(f, x)
        h, n, X = big(1.0e-15), length(x), big.(x)
        e(i) = [j == i ? h : big(0.0) for j in 1:n]
        d(i, j) = f(X + e(i) + e(j)) - f(X + e(i) - e(j)) -
            f(X - e(i) + e(j)) + f(X - e(i) - e(j))
        return [Float64(d(i, j) / (4 * h^2)) for i in 1:n, j in 1:n]
    end
    same(f, exact, x) = @test ForwardDiff.hessian(f, x) ≈
        differences(exact, x) atol = 1.0e-10
    # One series, growing, still and shrinking.
    series(x) = root(ρ -> x[4] * discount(x, ρ) - 1)
    for R in (1.4, 1.0, 1.0 + 1.0e-9, 0.6)
        same(x -> growth(Recurrence(x[1:3]), x[4]).rate, series, [g; R])
    end
    # Strata that do not mix, each as a series and together.
    each(x) = series(x[1:4]) + series([x[1:3]; x[5]])
    rows(x) = repeat(reshape(x[1:3], 1, 3), 2)
    for kernel in (
            rows, x -> TimeVarying(PerStratum(repeat(rows(x), 1, 1, 2))),
        )
        k(x) = kernel(x) isa Matrix ? PerStratum(kernel(x)) : kernel(x)
        same(
            x -> sum(growth(Recurrence(k(x)), PerStratum(x[4:5])).rate),
            each, [g; 1.4; 1.0]
        )
    end
    # Strata that mix: rows of equal sums, columns of equal sums and neither.
    for K in (
            [0.8 0.2; 0.3 0.7], [0.8 0.3; 0.2 0.7], [0.9 0.2; 0.1 0.4],
            [0.6 0.3 0.1; 0.2 0.5 0.3; 0.25 0.25 0.5],
        )
        S = size(K, 1)
        coupling(x) = reshape(x[1:(S * S)], S, S)
        same(
            x -> growth_gain(Recurrence(g; coupling = coupling(x)), x[end]),
            x -> 1 / (eigenvalue(coupling(x)) * discount(g, x[end])),
            [vec(K); 0.1]
        )
        rate(x) = growth(
            Recurrence(g; coupling = coupling(x)),
            PerStratum(x[(S * S + 1):end])
        ).rate
        exact(x) = root(
            ρ -> eigenvalue(x[(S * S + 1):end] .* coupling(x)) *
                discount(g, ρ) - 1
        )
        for R in (1.3, 1.0)
            same(rate, exact, [vec(K); fill(R, S)])
        end
    end
    # A coupling whose strata share the largest eigenvalue keeps its value.
    @test growth_gain(Recurrence(g; coupling = [1.0 0.0; 0.0 1.0]), 0.1) ≈
        growth_gain(Recurrence(g), 0.1)
end

@testitem "growth: a negative weight gives NaN" begin
    using ComposableRecurrences
    using LinearAlgebra: I
    CR = ComposableRecurrences
    mixing = [0.5 0.5; 0.3 0.7]
    k = [0.6, -0.1, 0.5]
    # A weight below zero from rounding leaves the rate, at any gain.
    small = [0.6, -1.0e-17, 0.5]
    for c in (1.0e-100, 1.5, 1.0e30), coupling in (1.0I, mixing)
        rate(k) = CR.growth(Recurrence(k; coupling), c).rate
        @test rate(small) ≈ rate(max.(small, 0.0))
        @test isnan(rate(k))
    end
    for kernel in (
            CR.Lags([1, 2, 3], k), TimeVarying(repeat(k, 1, 4)),
            TimeVarying([k, k, k, k]),
            TimeVarying(CR.Derived(identity, k), CR.Primary()),
            Pairwise(mixing .* reshape(k, 1, 1, 3)),
            Pairwise(mixing => [0.5, 0.3], 1.0I => k),
        )
        @test all(isnan, CR.growth(Recurrence(kernel), 1.2; at = 4).rate)
    end
    # A stratum solved as a series of its own gives NaN alone.
    W = PerStratum([0.6 -0.1 0.5; 0.2 0.5 0.3])
    @test isnan.(CR.growth(Recurrence(W), 1.2).rate) == [true, false]
    @test @inferred(CR.growth(Recurrence(Float32.(k)), 1.2f0)).rate isa Float32
end

@testitem "growth: strata that share one kernel grow as one series" begin
    using ComposableRecurrences
    using LinearAlgebra: Diagonal
    CR = ComposableRecurrences
    k = [0.1, 0.3, 0.4, 0.2]
    # The same kernel for each stratum takes the general solve.
    function agrees(K, R; kw...)
        shared = CR.growth(Recurrence(k; coupling = K, kw...), PerStratum(R))
        each = CR.growth(
            Recurrence(PerStratum(repeat(k', length(R))); coupling = K, kw...),
            PerStratum(R)
        )
        return isapprox(shared.rate, each.rate; nans = true) &&
            isapprox(shared.profile, each.profile; nans = true)
    end
    apart = [0.8 0.2 0 0; 0.3 0.7 0 0; 0 0 0.9 0.1; 0 0 0.2 0.8]
    cases = (
        ([0.9 0.4; 0.01 0.7], [1.3, 2.0]),
        # Stratum 2 infects no one, then no one infects it.
        ([0.8 0.0 0.1; 0.1 0.0 0.1; 0.1 0.0 0.8], [1.5, 1.2, 0.9]),
        ([0.8 0.1; 0.0 0.9], [1.5, 1.2]),
        # Two groups that do not mix, one faster, then growing alike.
        (apart, [1.5, 1.2, 0.9, 0.7]),
        ([0.8 0.2 0 0; 0.2 0.8 0 0; 0 0 0.8 0.2; 0 0 0.2 0.8], fill(1.4, 4)),
        ([0.99 0.01; 0.01 0.99], [1.3, 1.25]),
        # Strata that only infect each other.
        ([0.0 1.0; 1.0 0.0], [2.0, 0.6]),
        ([0.8 0.2; 0.3 0.7], [1.0e-12, 2.0e-12]),
        ([0.8 0.2; 0.3 0.7], [1.0e8, 2.0e8]),
        # No loop of infection, so nothing grows.
        ([0.0 1.0; 0.0 0.0], [1.0, 1.0]), (zeros(2, 2), [1.0, 1.0]),
    )
    for (K, R) in cases
        @test agrees(K, R)
    end
    no_loop = Recurrence(k; coupling = [0.0 1.0; 0.0 0.0])
    @test isnan(CR.growth(no_loop, 1.0).rate)
    for same_day in (0.1, PerStratum([0.1, 0.2]))
        @test agrees([0.9 0.1; 0.2 0.8], [1.3, 1.1]; same_day)
    end
    # Strata under a `Diagonal` do not mix, and keep a rate each.
    D = Recurrence(k; coupling = Diagonal([1.0, 0.5]))
    @test length(CR._growth_solve(D, PerStratum([1.3, 1.1]), 1).rate) == 2
    # The gain may change over time, and its value at `at` is read.
    r = Recurrence(k; coupling = [0.9 0.1; 0.2 0.8])
    R = [1.3 1.6; 1.1 0.7]
    @test CR.growth(r, R; at = 2).rate == CR.growth(r, PerStratum(R[:, 2])).rate
    @test (@inferred CR.growth(r, PerStratum(R[:, 1]))).rate > 0
    single = Recurrence(Float32.(k); coupling = Float32[0.9 0.1; 0.2 0.8])
    @test CR.growth(single, PerStratum(Float32[1.3, 1.1])).rate isa Float32
end

@testitem "growth_gain: a coupling many orders of magnitude from one" begin
    using ComposableRecurrences, ForwardDiff, ReverseDiff
    CR = ComposableRecurrences
    K = [0.8 0.1 0.1; 0.2 0.7 0.1; 0.1 0.2 0.7]
    function gain(θ)
        coupling = exp(θ[1]) .* K .* exp.(reshape(θ[2:10], 3, 3))
        return CR.growth_gain(Recurrence([0.2, 0.5, 0.3]; coupling), 0.1)
    end
    # The gain is inverse to the size of the coupling.
    θ(x) = [x; 0.1 .* (1:9)]
    one_gain = gain(θ(0.0))
    tape = ReverseDiff.compile(ReverseDiff.GradientTape(gain, zeros(10)))
    for x in (-14.0, -40.0, -150.0, 50.0)
        @test gain(θ(x)) ≈ one_gain * exp(-x)
        ∇ = ForwardDiff.gradient(gain, θ(x))
        @test ∇[1] ≈ -gain(θ(x))
        @test ReverseDiff.gradient!(tape, θ(x)) ≈ ∇
    end
end
