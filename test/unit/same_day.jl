# The weight on lag 0 of a recurrence, against a loop that solves each step.

@testmodule SameDaySolve begin
    # One series: `y = R (w y + Σ g_l y_{t-l}) + a` solved by a linear solve.
    function solved(R, g, w, h, a = zero(R))
        T, m = length(R), length(h)
        A = zeros(T, T)
        b = float.(a)
        for t in 1:T
            A[t, t] = 1 - R[t] * w[t]
            for l in eachindex(g)
                s = t - l
                s >= 1 && (A[t, s] -= R[t] * g[l])
                s < 1 && m + s >= 1 && (b[t] += R[t] * g[l] * h[m + s])
            end
        end
        return A \ b
    end
    # Strata with weights `G[i, j, l]` from lag 0, by plain passes of each step,
    # with a hazard draw from the populations `N`.
    function passes(R, G, h; N = nothing)
        y = float.(h)
        s = N === nothing ? nothing : copy(N)
        L = size(G, 3) - 1
        for t in axes(R, 2)
            p = sum(G[:, :, l + 1] * y[:, end + 1 - l] for l in 1:L)
            x = zero(p)
            for _ in 1:400
                v = R[:, t] .* (p .+ G[:, :, 1] * x)
                x = s === nothing ? v : s .* (1 .- exp.(-v ./ N))
            end
            s === nothing || (s .-= x)
            y = hcat(y, x)
        end
        return y[:, (size(h, 2) + 1):end]
    end
    weights(f, L) = cat((f(l) for l in 1:L)...; dims = 3)
    const g = [0.2, 0.3, 0.25]
    const h = [1.0, 2.0, 3.0]
    const R = [1.1, 0.9, 1.4, 1.2, 0.8]
    const a = [0.1, 0.0, 0.3, 0.2, 0.0]
    const w = [0.1, 0.2, 0.15, 0.05, 0.3]
end

@testitem "same_day: each step solves for its own output" setup = [SameDaySolve] begin
    using ComposableRecurrences, LinearAlgebra
    using ComposableRecurrences: NoAdjoint, Pressure, Resume, advance!, pressure
    (; solved, g, h, R, a, w) = SameDaySolve
    r = @inferred Recurrence(g; same_day = 0.15)
    y = solved(R, g, fill(0.15, 5), h, a)
    @test (@inferred r(R; history = h, add = a)) ≈ y
    @test NoAdjoint(r)(R; history = h, add = a) ≈ y
    @test r(R; history = h, add = a, include_history = true) ≈ vcat(h, y)
    @test r(1.1; history = h, stop = 4) ≈
        solved(fill(1.1, 4), g, fill(0.15, 4), h)
    # A weight over time, and a run resumed part way.
    rt = Recurrence(g; same_day = TimeVarying(w))
    yt = solved(R, g, w, h, a)
    @test rt(R; history = h, add = a) ≈ yt
    (; state) = rt(R; history = h, add = a, stop = 2, record = Resume())
    @test rt(R; state, add = a) ≈ yt[3:5]
    @test advance!(rt, state, R; add = a, stop = 5).y ≈ yt[3:5]
    # The pressure takes the weight in, so the output over it is the gain.
    out = rt(R; history = h, record = Pressure())
    @test out.y ./ out.pressure ≈ R
    @test pressure(rt, out.y; history = h) ≈ out.pressure
    whole = rt(R; history = h, record = Pressure(), include_history = true)
    @test whole.pressure ≈ vcat(zeros(3), out.pressure)
end

@testitem "same_day: strata with a weight, gain and coupling of their own" setup = [SameDaySolve] begin
    using ComposableRecurrences, LinearAlgebra
    using ComposableRecurrences: Pressure, pressure
    (; solved, g, h, R, w) = SameDaySolve
    RS, H = [R'; 1.1R'], [h'; 2h']
    rows(c, W) = reduce(
        vcat, (
            solved(c[k] .* RS[k, :], g, W[k, :], H[k, :])' for k in 1:2
        )
    )
    G = PerStratum([g'; g'])
    each = Recurrence(G; same_day = PerStratum([0.1, 0.2]), coupling = 2I)
    @test each(RS; history = H) ≈ rows([2, 2], [fill(0.1, 5)'; fill(0.2, 5)'])
    W = [w'; 0.5w']
    r = Recurrence(g; same_day = W, coupling = Diagonal([2.0, 1.5]))
    out = r(RS; history = H, record = Pressure())
    @test out.y ≈ rows([2.0, 1.5], W)
    @test out.y ./ out.pressure ≈ RS
    @test pressure(r, out.y; history = H) ≈ out.pressure
end

@testitem "same_day: chains with no end give no finite count" begin
    using ComposableRecurrences
    huge(y) = y > 1.0e150
    for g in ([0.5], [0.5, 0.0], [0.5, 0.2])
        r = Recurrence(g; same_day = 0.25)
        for R in (4.0, 5.0)
            @test huge(r([1.0, R]; history = 1.0)[2])
            @test huge(only(r([R]; history = 0.0, add = [1.0])))
            # With no cases there is nothing to grow from.
            @test r([R, R]; history = 0.0) == [0, 0]
        end
        @test isnan(only(r([NaN]; history = 1.0)))
    end
end

@testitem "same_day: growth takes the weight in" setup = [SameDaySolve] begin
    using ComposableRecurrences
    using ComposableRecurrences: exponential_history, growth, growth_gain
    g = SameDaySolve.g
    r = Recurrence(g; same_day = 0.15)
    ρ = growth(r, 1.3).rate
    @test 1.3 * (0.15 + sum(g .* exp.(-ρ .* (1:3)))) ≈ 1
    @test growth_gain(r, ρ) ≈ 1.3
    # A run seeded at the rate stays at it.
    y = r(fill(1.3, 5); history = exponential_history(1.0, ρ, 3))
    @test log.(y[2:5] ./ y[1:4]) ≈ fill(ρ, 4)
    rs = Recurrence(PerStratum([g'; g']); same_day = PerStratum([0.1, 0.2]))
    R = [0.6, 0.7]
    @test growth_gain(rs, growth(rs, PerStratum(R)).rate) ≈ R
end

@testitem "same_day: a reversed run" setup = [SameDaySolve] begin
    using ComposableRecurrences
    (; g, R, a, w) = SameDaySolve
    r = Recurrence(g; same_day = TimeVarying(w))
    back = Recurrence(g; same_day = TimeVarying(reverse(w)))
    @test reverse(r)(R; add = a) ≈
        reverse(back(reverse(R); add = reverse(a)))
end

@testitem "same_day: strata that mix, and modifiers" setup = [SameDaySolve] begin
    using ComposableRecurrences, LinearAlgebra
    using ComposableRecurrences: Depletion, Pressure, Resume, Trace, Transform
    (; passes, weights, g) = SameDaySolve
    K, w, N = [0.8 0.2; 0.3 0.7], [0.1, 0.2], [50.0, 60.0]
    R = [1.1 0.9 1.4 1.2 0.8 1.0; 1.2 1.1 0.9 1.0 1.3 0.7]
    h = [1.0 2.0 3.0; 2.0 3.0 4.0]
    at(l) = l == 1 ? Diagonal(w) : g[l - 1] * I(2)
    G, G1 = weights(l -> K * at(l), 4), weights(l -> Matrix(at(l)), 4)
    pool = Depletion(PerStratum(N))
    day = (; same_day = PerStratum(w))
    for (C, W) in ((K, G), (I, G1)), (ms, n) in (((), nothing), ((; pool), N))
        r = Recurrence(g; day..., coupling = C, modifiers = ms)
        y = r(R; history = h)
        @test y ≈ passes(R, W, h; N = n)
        out = r(R; history = h, record = (Pressure(), Resume(), Trace()))
        @test out.y ≈ y
        isempty(ms) && @test out.y ./ out.pressure ≈ R
        # The pools traced and carried are those of the outputs.
        isempty(ms) || @test out.trace.pool[1:2, :] ≈ N .- cumsum(y; dims = 2)
        (; state) = r(R; history = h, stop = 2, record = Resume())
        @test r(R; state) ≈ y[:, 3:6]
    end
    # With no pool the output is the largest a run gives once `R w` reaches one,
    # and with one it is what the pool holds.
    endless(ms) = Recurrence([0.8]; same_day = 1.2, modifiers = ms)
    seed = (; history = [1.0], stop = 1)
    @test only(endless(())(1.0; seed...)) > 1.0e150
    @test only(endless((Transform(+, 0.0),))(1.0; seed...)) > 1.0e150
    y = only(endless((Depletion(100.0),))(1.0; seed...))
    @test y ≈ 100 * (1 - exp(-(0.8 + 1.2y) / 100)) && y > 1
    # Imports a modifier adds lead to more on their own step.
    added = Recurrence([0.8]; same_day = 0.2, modifiers = (Transform(+, 2.0),))
    @test only(added(1.5; seed...)) ≈ (1.5 * 0.8 + 2) / (1 - 1.5 * 0.2)
end

@testitem "same_day: a modifier that acts on the solved value" begin
    using ComposableRecurrences, LinearAlgebra
    using ComposableRecurrences: NoAdjoint, Pressure, Resume, Trace, advance!
    CR = ComposableRecurrences

    struct SolvedNoise{E}
        e::E
    end
    CR.isstateless(::SolvedNoise) = true
    CR.aftersolve(::SolvedNoise) = true
    CR.step(::SolvedNoise, θ, v, s) = (v + sqrt(v) * θ.e, nothing)

    # Each step by plain passes with the pool of `N1`, then the noise once, then
    # the pool of `N2`.
    function by_hand(R, g, w, C, h, e, N1, N2)
        y, P = copy(h), zero(R)
        s1, s2 = copy(N1), copy(N2)
        take(v, s, N) = s * -expm1(-v / N)
        for t in axes(R, 2)
            p = C * sum(g[l] * y[:, end + 1 - l] for l in eachindex(g))
            x = zero(p)
            for _ in 1:2000
                x = take.(R[:, t] .* (p .+ C * (w .* x)), s1, N1)
            end
            P[:, t] = p .+ C * (w .* x)
            s1 .-= x
            z = take.(x .+ sqrt.(x) .* e[:, t], s2, N2)
            s2 .-= z
            y = hcat(y, z)
        end
        return y[:, (size(h, 2) + 1):end], P, s1, s2
    end

    S, T = 2, 7
    R = [1 + 0.1 * cos(i * t) for i in 1:S, t in 1:T]
    e = [0.1 * sin(3i + t) for i in 1:S, t in 1:T]
    g, h, w = [0.3, 0.2], [1.0 2.0; 2.0 1.0], [0.3, 0.2]
    # A pool with no end takes nothing from the value.
    pool(N) = all(isfinite, N) ? (CR.Depletion(PerStratum(N)),) : ()
    noise = SolvedNoise(TimeVarying(PerStratum(e)))
    none = fill(Inf, S)
    limit(N) = map(n -> isfinite(n) ? n : 1.0e12, N)
    @testset "coupling $K, pools of $N1 before and $N2 after" for K in (
                I, [0.7 0.3; 0.2 0.8],
            ), N1 in (none, [20.0, 30.0]), N2 in (none, [15.0, 25.0])

        r = Recurrence(
            g; same_day = PerStratum(w), coupling = K,
            modifiers = (pool(N1)..., noise, pool(N2)...)
        )
        C = K isa UniformScaling ? Matrix(1.0I, S, S) : K
        y, P, s1, s2 = by_hand(R, g, w, C, h, e, limit(N1), limit(N2))
        rtol = 1.0e-7
        @test r(R; history = h) ≈ y rtol = rtol
        @test NoAdjoint(r)(R; history = h) ≈ y rtol = rtol
        out = r(R; history = h, record = (Pressure(), Trace(), Resume()))
        @test out.y ≈ y rtol = rtol
        @test out.pressure ≈ P rtol = rtol
        pools = [
            view(s, 1:S) for (m, s) in zip(r.modifiers, out.state.states)
                if m isa CR.Depletion
        ]
        left = [s for (s, N) in ((s1, N1), (s2, N2)) if all(isfinite, N)]
        @test length(pools) == length(left)
        @test all(splat(isapprox), zip(pools, left))
        joined = r(
            R; history = h, record = Pressure(), include_history = true
        )
        @test joined.y ≈ hcat(h, y) rtol = rtol
        @test joined.pressure ≈ hcat(zero(h), P) rtol = rtol
        (; state) = r(R; history = h, stop = 3, record = Resume())
        @test r(R; state) ≈ y[:, 4:end] rtol = rtol
        @test advance!(r, state, R; stop = T).y ≈ y[:, 4:end] rtol = rtol
        # One series, from the first stratum alone.
        K isa UniformScaling || continue
        one_pool(N) = isfinite(N) ? (CR.Depletion(N),) : ()
        series = Recurrence(
            g; same_day = w[1], modifiers = (
                one_pool(N1[1])..., SolvedNoise(TimeVarying(e[1, :])),
                one_pool(N2[1])...,
            )
        )
        out = series(R[1, :]; history = h[1, :], record = Pressure())
        @test out.y ≈ y[1, :] rtol = rtol
        @test out.pressure ≈ P[1, :] rtol = rtol
    end
    # Without a weight on lag 0 the declaration changes nothing.
    struct PlainNoise{E}
        e::E
    end
    CR.isstateless(::PlainNoise) = true
    CR.step(::PlainNoise, θ, v, s) = (v + sqrt(v) * θ.e, nothing)
    plain = PlainNoise(noise.e)
    @test Recurrence(g; modifiers = (noise,))(R; history = h) ==
        Recurrence(g; modifiers = (plain,))(R; history = h)
    @test !(
        Recurrence(g; same_day = 0.3, modifiers = (noise,))(R; history = h) ≈
            Recurrence(g; same_day = 0.3, modifiers = (plain,))(R; history = h)
    )
    r = Recurrence(g; same_day = 0.3, modifiers = (noise,))
    @test (@inferred r(R; history = h)) isa Matrix{Float64}
end

@testitem "same_day: noise on the solved value, worked by hand" begin
    using ComposableRecurrences, LinearAlgebra
    CR = ComposableRecurrences
    # A number added to the solved value, which it keeps as its trace.
    struct Added{E}
        e::E
    end
    CR.init(::Added, θ, history) = 0
    CR.aftersolve(::Added) = true
    CR.step(::Added, θ, v, s) = (v + θ.e, s)
    CR.trace(::Added, θ, v, s, v′, s′) = (v,)
    # Known draws in place of the value.
    struct Known{X}
        x::X
    end
    CR.init(::Known, θ, history) = 0
    CR.aftersolve(::Known) = true
    CR.step(::Known, θ, v, s) = (θ.x, s)
    CR.trace(::Known, θ, v, s, v′, s′) = (v,)

    K = [0.75 0.25; 0.25 0.75]
    h, H = [4.0], [4.0; 8.0;;]
    e, E = [2.0, 0.0, -4.0], [1.0 0.0 -3.0; -2.0 0.0 2.0]
    pool, pools = CR.Depletion(100.0), CR.Depletion(PerStratum([100.0, 100.0]))
    over(x::Vector) = TimeVarying(x)
    over(x::Matrix) = TimeVarying(PerStratum(x))
    cases = (
        (true, h, e, (), [8.0, 20.0, 40.0], [10.0, 20.0, 36.0]),
        (
            true, h, e, (pool,), [8.0, 19.03251639, 31.36342385],
            [9.5162582, 15.68171192, 17.906841],
        ),
        (
            K, H, E, (),
            [
                10.66666667 23.11111111 46.07407407
                13.33333333 22.88888889 45.92592593
            ],
            [
                11.66666667 23.11111111 43.07407407
                11.33333333 22.88888889 47.92592593
            ],
        ),
        (
            K, H, E, (pools,),
            [
                10.66666667 21.82556435 34.84158124
                13.33333333 21.62748289 34.78554089
            ],
            [
                11.0118229 17.44881079 19.50876337
                10.71470072 17.36475027 22.13590343
            ],
        ),
    )
    @testset "case $i" for (i, (C, h, e, after, v, y)) in enumerate(cases)
        coupling = C === true ? I : C
        solve(ms) = Recurrence([0.5]; same_day = 0.25, coupling, modifiers = ms)
        call(r) = r(2.0; history = h, stop = 3, record = CR.Trace())
        for noise in (Added(over(e)), Known(over(v .+ e)))
            out = call(solve((noise, after...)))
            @test out.y ≈ y rtol = 1.0e-7
            @test vec(first(out.trace)) ≈ vec(v) rtol = 1.0e-7
        end
    end
    # A day at a time, with the drawn value put into the state's history.
    function by_day(h, e)
        r = Recurrence([0.5]; same_day = 0.25)
        (; y, state) = r(2.0; history = h, stop = 1, record = CR.Resume())
        x = [only(y) + e[1]]
        for t in 2:3
            state.history[end] = x[end]
            (; y, state) = CR.advance!(r, state, 2.0)
            push!(x, only(y) + e[t])
        end
        return x
    end
    @test by_day(h, e) ≈ [10.0, 20.0, 36.0]
    # Imports before the noise lead to more on their own day.
    imports = CR.Transform(+, 1.0)
    r = Recurrence(
        [0.5]; same_day = 0.25, modifiers = (imports, Added(over(e)))
    )
    @test r(2.0; history = h, stop = 1) ≈ [(4.0 + 1.0) / (1 - 0.5) + 2.0]
end

@testitem "same_day: any number of strata and any size of pool" setup = [SameDaySolve] begin
    using ComposableRecurrences
    using ComposableRecurrences: Depletion, Truncate
    using LinearAlgebra
    (; passes, weights, g) = SameDaySolve
    # Few strata are solved by elimination and more by repeated passes.
    for S in (1, 2, 5, 8, 9), share in (0.1, 0.4), n in (nothing, 20.0, 1.0e5)
        K = [(1 + (i == j) + 0.1i) / (S + 2) for i in 1:S, j in 1:S]
        R = [0.8 + 0.1 * mod(i + t, 6) for i in 1:S, t in 1:12]
        h = [1.0 + 0.5 * mod(i * l, 3) for i in 1:S, l in 1:3]
        N = n === nothing ? nothing : fill(n, S)
        ms = n === nothing ? () : (Depletion(n),)
        r = Recurrence(g; same_day = share, coupling = K, modifiers = ms)
        W = weights(l -> K * (l == 1 ? share : g[l - 1]), 4)
        @test r(R; history = h) ≈ passes(R, W, h; N) rtol = 1.0e-7
    end
    # A pool drawn in full until it is empty has a kink in its draw.
    for C in (true, [0.8 0.2; 0.3 0.7]), n in (6.0, 13.0, 40.0)
        S = C === true ? 1 : 2
        R, h = fill(1.3, S, 8), ones(S, 3)
        coupling = C === true ? 1.0I(1) : C
        r = Recurrence(
            g; same_day = 0.3, coupling, modifiers = (Depletion(n, Truncate()),)
        )
        y = r(R; history = h)
        z, left = hcat(h, y), fill(n, S)
        for t in 1:8
            x = sum(g[l] * z[:, 3 + t - l] for l in 1:3) + 0.3 * y[:, t]
            @test y[:, t] ≈ min.(1.3 * coupling * x, left)
            left .-= y[:, t]
        end
    end
end

@testitem "same_day: a run seeded at its growth rate stays at it" begin
    using ComposableRecurrences
    using ComposableRecurrences: exponential_history, growth
    R, C = PerStratum([1.3, 0.9]), [0.7 0.3; 0.2 0.8]
    for same_day in (0.2, PerStratum([0.1, 0.2]))
        r = Recurrence([0.4, 0.3]; same_day, coupling = C)
        (; rate, profile) = growth(r, R)
        h = exponential_history(10 .* profile, rate, 2)
        y = r(R; history = h, stop = 4)
        @test y ≈ exp(rate) .* [h[:, 2] y[:, 1:3]]
    end
end

@testitem "same_day: a daily renewal follows a continuous-time model" begin
    using CensoredDistributions, ComposableRecurrences, Distributions
    using ComposableRecurrences: Depletion, Hazard, delay_masses
    # New infections a day in an SIR model with all its first cases at time 0.
    R, mean, N, first, T = 2.0, 4.0, 1000.0, 5.0, 60
    function sir(; n = 2000)
        S, I = N - first, first
        return map(1:T) do _
            S0 = S
            for _ in 1:n
                rate(S, I) = R / mean * S * I / N
                # The midpoint method.
                a = rate(S, I)
                b = rate(S - a / 2n, I + (a - I / mean) / 2n)
                S, I = S - b / n, I + (b - (I + (a - I / mean) / 2n) / mean) / n
            end
            S0 - S
        end
    end
    y, d = sir(), Exponential(mean)
    masses = delay_masses(d, T)
    pool = Depletion(N, Hazard(); pools = (S = N - first,))
    run(; same_day, kwargs...) = Recurrence(
        masses[2:end]; same_day, modifiers = (pool,)
    )(R; kwargs...)
    gap(z) = maximum(abs, z .- y) / maximum(y)
    caused = R .* first .* diff(cdf.(d, 0:T))
    w0 = masses[1]
    @test gap(run(; same_day = w0, add = caused)) < 0.015
    @test gap(run(; same_day = w0, history = [first], stop = T)) < 0.04
    @test gap(run(; same_day = nothing, history = [first], stop = T)) > 0.5
end

@testitem "same_day: a delay for each pair or route" setup = [SameDaySolve] begin
    using ComposableRecurrences, Distributions, LinearAlgebra
    using ComposableRecurrences: Depletion, Pressure, delay_masses, growth,
        growth_gain
    (; passes, weights) = SameDaySolve
    d, d2, N = Poisson(2.0), Poisson(3.0), [60.0, 70.0]
    m, m2 = delay_masses(d, 5), delay_masses(d2, 5)
    R, h = [0.6 0.5 0.7 0.6; 0.7 0.6 0.5 0.6], ones(2, 4)
    C1, C2 = [0.9 0.1; 0.1 0.9], [0.0 0.4; 0.4 0.0]
    late = [0.0, 0.5, 0.3, 0.0, 0.0]
    for (kernel, W) in (
                Pairwise([d d2; d2 d]) => weights(
                    l -> [m[l] m2[l]; m2[l] m[l]], 5
                ),
                Pairwise(C1 => d, C2 => d2) => weights(
                    l -> m[l] * C1 + m2[l] * C2, 5
                ),
                Pairwise(I => d, 0.3I => d2) => weights(
                    l -> (m[l] + 0.3 * m2[l]) * I(2), 5
                ),
                # A route of masses starts at lag 1.
                Pairwise(C1 => late[2:3], C2 => d2) => weights(
                    l -> late[l] * C1 + m2[l] * C2, 5
                ),
            ), n in (nothing, N)

        ms = n === nothing ? () : (Depletion(PerStratum(N)),)
        r = Recurrence(kernel; lags = 5, modifiers = ms)
        y = r(R; history = h)
        @test y ≈ passes(R, W, h; N = n)
        out = r(R; history = h, record = Pressure())
        n === nothing && @test out.y ./ out.pressure ≈ R
        # The rate and profile solve the sum over every lag.
        (; rate, profile) = growth(r, PerStratum([1.2, 1.1]))
        rate isa Number || continue
        M = Diagonal([1.2, 1.1]) *
            sum(W[:, :, l] .* exp(-rate * (l - 1)) for l in 1:5)
        @test M * profile ≈ profile
        @test growth_gain(r, growth(r, 1.2).rate) ≈ 1.2
    end
end

@testitem "same_day: a user's coupling on a route against its matrix" begin
    using ComposableRecurrences, Distributions, LinearAlgebra
    using ComposableRecurrences: ComposableRecurrences as CR
    using ComposableRecurrences: Depletion, Pressure, growth, growth_gain

    # Each stratum's own pressure and a tenth of the total, written both ways.
    struct Shared{A}
        a::A
    end
    CR.couple(::Shared, θ, p, t) = θ.a .* p .+ sum(p) ./ 10
    struct SharedInPlace{A}
        a::A
    end
    function CR.forward!(C::SharedInPlace, ::Pressure, q, p, t)
        q .= C.a .* p .+ sum(p) ./ 10
        return nothing
    end

    K, a = [0.6 0.2; 0.1 0.5], [0.5, 0.7]
    dense = Diagonal(a) .+ 0.1
    R, h = [1.1 1.0 0.9 1.2; 0.8 1.0 1.1 1.0], [2.0 2.0; 3.0 3.0]
    d, e = Poisson(1.5), Poisson(2.5)
    masses = [0.3, 0.2]
    pool = Depletion(PerStratum([80.0, 90.0]))
    for C in (Shared(a), SharedInPlace(a)), ms in ((), (pool,))
        for routes in (C -> (K => d, C => e), C -> (K => masses, C => e))
            r, by = map((C, dense)) do C
                Recurrence(Pairwise(routes(C)...); lags = 6, modifiers = ms)
            end
            out = r(R; history = h, record = Pressure())
            ref = by(R; history = h, record = Pressure())
            @test r(R; history = h) ≈ ref.y
            @test out.y ≈ ref.y
            @test out.pressure ≈ ref.pressure
            for gain in (1.0, PerStratum([0.9, 1.1]))
                x, y = growth(r, gain), growth(by, gain)
                @test x.rate ≈ y.rate
                @test x.profile ≈ y.profile
            end
            @test growth_gain(r, 0.1) ≈ growth_gain(by, 0.1)
        end
        # One kernel, whose number of strata only the gain gives.
        gain = PerStratum([0.9, 1.1])
        r, by = map((C, dense)) do C
            Recurrence(d; lags = 6, coupling = C, modifiers = ms)
        end
        @test r(R; history = h) ≈ by(R; history = h)
        @test growth(r, gain).rate ≈ growth(by, gain).rate
    end
end

@testitem "same_day: the parts of a kernel rebuild the recurrence" begin
    using ComposableRecurrences, Distributions
    using ComposableRecurrences: Depletion, Lags, Primary, delay_masses,
        kernel_parts, pressure
    coupling, modifiers = [0.9 0.1; 0.3 0.7], (; pool = Depletion(50.0))
    R, h = [1.1 0.9 1.4; 0.8 1.2 1.0], ones(2, 2)
    W = [0.5 0.3; 0.4 0.2]
    kernels = (
        [0.5, 0.3], Lags([1, 2], [0.5, 0.3]), PerStratum(W),
        TimeVarying(repeat([0.5, 0.3], 1, 3)),
        TimeVarying(PerStratum(repeat(W, 1, 1, 3)), Primary()),
    )
    weights = (
        nothing, 0.1, PerStratum([0.1, 0.2]), TimeVarying([0.1, 0.2, 0.3]),
    )
    for kernel in kernels, same_day in weights
        r = Recurrence(kernel; same_day, coupling, modifiers)
        parts = @inferred kernel_parts(r)
        @test parts.same_day === same_day || parts.same_day == same_day
        rebuilt = Recurrence(parts.kernel; parts.same_day, coupling, modifiers)
        @test typeof(rebuilt) === typeof(r)
        kernel isa TimeVarying{Primary} && continue
        @test rebuilt(R; history = h) == r(R; history = h)
    end
    # A delay gives its masses.
    d = Poisson(2.0)
    masses = delay_masses(d, 4)
    parts = kernel_parts(Recurrence(d; lags = 4))
    @test parts.kernel ≈ masses[2:end] && parts.same_day ≈ masses[1]
    # Pairs have one weight each only on the earlier lags.
    pairs = Pairwise(ones(2, 2, 1))
    parts = kernel_parts(Recurrence(pairs))
    @test parts == (; kernel = pairs, same_day = nothing)
    for k in (Pairwise([d d; d d]), Pairwise(coupling => d, coupling' => d))
        @test_throws "each pair of strata" kernel_parts(Recurrence(k; lags = 3))
    end
end

@testitem "same_day: what it does not take is an error" begin
    using ComposableRecurrences, Distributions
    @test_throws "one for each pair" Recurrence(
        Pairwise(ones(2, 2, 1)); same_day = 0.1
    )
    @test_throws "same_day is a vector" Recurrence([0.5]; same_day = [0.1])
    d = Pairwise(fill(Poisson(2.0), 2, 2))
    @test_throws "do not vary over time" Recurrence(
        Pairwise(TimeVarying(ones(2, 2, 3)) => d); lags = 3
    )
end

@testitem "JLArrays: a weight on lag 0 matches the CPU" begin
    using ComposableRecurrences
    using Adapt, GPUArrays, JLArrays, KernelAbstractions
    import ComposableRecurrences as CR
    S, T = 3, 12
    R = [1.0 + 0.1i + 0.01t for i in 1:S, t in 1:T]
    h = [1.0 + 0.1i + 0.05l for i in 1:S, l in 1:3]
    a = fill(0.2, S, T)
    W = [0.1 + 0.05i + 0.01t for i in 1:S, t in 1:T]
    for w in (0.2, PerStratum(W[:, 1]), TimeVarying(PerStratum(W)))
        r = Recurrence([0.3, 0.2, 0.1]; same_day = w)
        x = r(R; history = h, add = a, record = CR.Pressure())
        y = adapt(JLArray, r)(
            jl(R); history = jl(h), add = jl(a), record = CR.Pressure()
        )
        @test y.y isa JLArray && Array(y.y) ≈ x.y
        @test y.pressure isa JLArray && Array(y.pressure) ≈ x.pressure
    end
end
