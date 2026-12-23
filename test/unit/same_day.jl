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

@testitem "same_day: what it does not take is an error" begin
    using ComposableRecurrences
    using ComposableRecurrences: Depletion
    @test_throws "strata do not mix" Recurrence(
        [0.5]; same_day = 0.1, coupling = ones(2, 2)
    )
    @test_throws "strata do not mix" Recurrence(
        Pairwise(ones(2, 2, 1)); same_day = 0.1
    )
    @test_throws "no modifiers" Recurrence(
        [0.5]; same_day = 0.1, modifiers = (Depletion(100.0),)
    )
    @test_throws "same_day is a vector" Recurrence([0.5]; same_day = [0.1])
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
