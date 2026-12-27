# Recurrence values against the naive reference loop, one test item per slot
# shape. Kernels are lag first: `g[i]` weights lag `i`.

@testitem "Recurrence: fixed kernel, single series" setup = [Reference] begin
    using ComposableRecurrences, Random
    rng = Xoshiro(1)
    L, T = 4, 12
    g = rand(rng, L)
    h = rand(rng, L)
    R = 0.5 .+ rand(rng, T)
    w = (t, a, b, i) -> g[i]
    y = Recurrence(g)(R; history = h)
    @test y isa Vector{Float64}
    @test length(y) == T
    @test y ≈ vec(
        naive_recurrence(w, reshape(h, 1, L), T; gain = (a, t) -> R[t])
    )

    ϵ = randn(rng, T)
    y = Recurrence(g)(0.7; history = h, add = ϵ)
    ref = naive_recurrence(
        w, reshape(h, 1, L), T; gain = (a, t) -> 0.7, add = (a, t) -> ϵ[t]
    )
    @test y ≈ vec(ref)

    y = Recurrence(g)(R; history = h, add = 0.3)
    ref = naive_recurrence(
        w, reshape(h, 1, L), T; gain = (a, t) -> R[t], add = (a, t) -> 0.3
    )
    @test y ≈ vec(ref)
end

@testitem "Recurrence: a single series matches the same series among strata" setup = [Reference] begin
    using ComposableRecurrences, Random
    # One stratum carries its last value from step to step and more strata
    # interleave; both agree with the naive loop, for every kernel length,
    # and so with each other.
    rng = Xoshiro(4)
    T = 15
    for L in (1, 2, 5)
        g = rand(rng, L) ./ L
        h = rand(rng, L)
        ϵ = randn(rng, T)
        R = 0.5 .+ rand(rng, T)
        y = Recurrence(g)(R; history = h, add = ϵ)
        Y = Recurrence(g)(R; history = vcat(h', h'), add = vcat(ϵ', ϵ'))
        ref = naive_recurrence(
            (t, a, b, i) -> g[i], reshape(h, 1, L), T;
            gain = (a, t) -> R[t], add = (a, t) -> ϵ[t]
        )
        @test y ≈ vec(ref)
        @test Y[1, :] ≈ y
        @test Y[2, :] == Y[1, :]
    end
end

@testitem "Recurrence: a single series through modifiers matches it among strata" begin
    using ComposableRecurrences, Random
    using ComposableRecurrences: ComposableRecurrences as CR
    # One stratum through pointwise modifiers carries its last value; two
    # strata take the general step. Both give the same series, for fixed,
    # change-point and zero-lag kernels, later starts and an add input.
    rng = Xoshiro(9)
    T = 12
    kernels = (
        rand(rng, 3) ./ 2,
        Float64[],
        TimeVarying([1 => rand(rng, 3) ./ 2, 5 => rand(rng, 2) ./ 2]),
    )
    modifiers = (
        (
            one = (CR.Transform(clamp, 0.0, 2.0),),
            two = (CR.Transform(clamp, 0.0, 2.0),),
        ),
        (
            one = (CR.Depletion(50.0),),
            two = (CR.Depletion(PerStratum(fill(50.0, 2))),),
        ),
    )
    for g in kernels, ms in modifiers, start in (1, 6), with_add in (
                false, true,
            )
        h = 1 .+ rand(rng, 3)
        R = 0.8 .+ rand(rng, T)
        ϵ = rand(rng, T)
        add, add2 = with_add ? (ϵ, vcat(ϵ', ϵ')) : (nothing, nothing)
        y = Recurrence(g; modifiers = ms.one)(R; history = h, add, start)
        Y = Recurrence(g; modifiers = ms.two)(
            R; history = vcat(h', h'), add = add2, start
        )
        @test y ≈ Y[1, :]
        @test signbit.(y) == signbit.(Y[1, :])
    end
end

@testitem "Recurrence: strata with dense coupling" setup = [Reference] begin
    using ComposableRecurrences, Random
    rng = Xoshiro(2)
    S, L, T = 3, 4, 10
    g = rand(rng, L)
    K = rand(rng, S, S)
    h = rand(rng, S, L)
    R = rand(rng, S, T)
    ϵ = rand(rng, S, T)
    y = Recurrence(g; coupling = K)(R; history = h, add = ϵ)
    ref = naive_recurrence(
        (t, a, b, i) -> K[a, b] * g[i], h, T;
        gain = (a, t) -> R[a, t], add = (a, t) -> ϵ[a, t]
    )
    @test size(y) == (S, T)
    @test y ≈ ref

    # A length-T gain is shared by every stratum.
    r = rand(rng, T)
    y = Recurrence(g; coupling = K)(r; history = h)
    ref = naive_recurrence(
        (t, a, b, i) -> K[a, b] * g[i], h, T; gain = (a, t) -> r[t]
    )
    @test y ≈ ref
end

@testitem "Recurrence: identity, scaled identity and no coupling" setup = [Reference] begin
    using ComposableRecurrences, ConstructionBase, LinearAlgebra, Random
    rng = Xoshiro(3)
    S, L, T = 3, 3, 8
    g = rand(rng, L)
    h = rand(rng, S, L)
    R = rand(rng, S, T)
    ref(λ) = naive_recurrence(
        (t, a, b, i) -> (a == b) * λ * g[i], h, T;
        gain = (a, t) -> R[a, t]
    )
    @test Recurrence(g)(R; history = h) ≈ ref(1)
    @test Recurrence(g; coupling = I)(R; history = h) ≈ ref(1)
    @test Recurrence(g; coupling = 0.5I)(R; history = h) ≈ ref(0.5)
    # `I` is stored with an integer scale, on a rebuild too.
    @test Recurrence(g).coupling === UniformScaling(1)
    @test Recurrence(g; coupling = I).coupling === UniformScaling(1)
    r = ConstructionBase.setproperties(
        Recurrence(g; coupling = 0.5I); coupling = I
    )
    @test r.coupling === UniformScaling(1)
    @test Recurrence(g; coupling = 2I).coupling === 2I
end

@testitem "Recurrence: per-stratum kernel with Diagonal coupling" setup = [Reference] begin
    using ComposableRecurrences, LinearAlgebra, Random
    rng = Xoshiro(4)
    S, L, T = 3, 5, 9
    G = rand(rng, S, L)
    d = rand(rng, S)
    h = rand(rng, S, L)
    R = rand(rng, S, T)
    y = Recurrence(PerStratum(G); coupling = Diagonal(d))(R; history = h)
    ref = naive_recurrence(
        (t, a, b, i) -> (a == b) * d[a] * G[b, i], h, T;
        gain = (a, t) -> R[a, t]
    )
    @test y ≈ ref
end

@testitem "Recurrence: time-varying kernels" setup = [Reference] begin
    using ComposableRecurrences, Random
    rng = Xoshiro(5)
    S, L, T = 3, 4, 7
    h = rand(rng, S, L)
    R = rand(rng, S, T)
    K = rand(rng, S, S)

    # Shared across strata: L × T.
    G = rand(rng, L, T)
    y = Recurrence(TimeVarying(G); coupling = K)(R; history = h)
    ref = naive_recurrence(
        (t, a, b, i) -> K[a, b] * G[i, t], h, T;
        gain = (a, t) -> R[a, t]
    )
    @test y ≈ ref

    # Per stratum: S × L × T.
    G3 = rand(rng, S, L, T)
    y = Recurrence(TimeVarying(PerStratum(G3)); coupling = K)(R; history = h)
    ref = naive_recurrence(
        (t, a, b, i) -> K[a, b] * G3[b, i, t], h, T;
        gain = (a, t) -> R[a, t]
    )
    @test y ≈ ref

    # A time-varying kernel is not a call input, so `stop` sets the times.
    y = Recurrence(TimeVarying(G))(1.0; history = h[1, :], stop = T)
    ref = naive_recurrence(
        (t, a, b, i) -> G[i, t], h[1:1, :], T
    )
    @test y ≈ vec(ref)
    @test_throws ArgumentError Recurrence(TimeVarying(G))(
        1.0; history = h[1, :]
    )
end

@testitem "Recurrence: sparse coupling" setup = [Reference] begin
    using ComposableRecurrences, SparseArrays, Random
    rng = Xoshiro(6)
    S, L, T = 4, 3, 9
    K = sparse([1, 2, 2, 3, 4, 4], [1, 1, 2, 3, 2, 4], rand(rng, 6), S, S)
    g = rand(rng, L)
    h = rand(rng, S, L)
    R = rand(rng, S, T)
    y = Recurrence(g; coupling = K)(R; history = h)
    ref = naive_recurrence(
        (t, a, b, i) -> K[a, b] * g[i], h, T; gain = (a, t) -> R[a, t]
    )
    @test y ≈ ref
end

@testitem "Recurrence: time-varying coupling" setup = [Reference] begin
    using ComposableRecurrences, Random
    rng = Xoshiro(7)
    S, L, T = 3, 4, 6
    C = rand(rng, S, S, T)
    g = rand(rng, L)
    h = rand(rng, S, L)
    R = rand(rng, S, T)
    y = Recurrence(g; coupling = TimeVarying(C))(R; history = h)
    ref = naive_recurrence(
        (t, a, b, i) -> C[a, b, t] * g[i], h, T;
        gain = (a, t) -> R[a, t]
    )
    @test y ≈ ref
end

@testitem "Recurrence: pairwise kernel" setup = [Reference] begin
    using ComposableRecurrences, LinearAlgebra, Random
    rng = Xoshiro(8)
    S, L, T = 3, 4, 8
    P = rand(rng, S, S, L)
    h = rand(rng, S, L)
    R = rand(rng, S, T)
    y = Recurrence(Pairwise(P))(R; history = h)
    ref = naive_recurrence(
        (t, a, b, i) -> P[a, b, i], h, T; gain = (a, t) -> R[a, t]
    )
    @test y ≈ ref
    @test Recurrence(Pairwise(P); coupling = I)(R; history = h) ≈ ref
    # Time-varying, with either nesting order.
    P4 = rand(rng, S, S, L, T)
    ref = naive_recurrence(
        (t, a, b, i) -> P4[a, b, i, t], h, T; gain = (a, t) -> R[a, t]
    )
    @test Recurrence(TimeVarying(Pairwise(P4)))(R; history = h) ≈ ref
    @test Recurrence(Pairwise(TimeVarying(P4)))(R; history = h) ≈ ref
    # With a modifier, as any kernel.
    y = Recurrence(
        Pairwise(P); modifiers = (ComposableRecurrences.Transform(+, 0.5),)
    )(
        R; history = h
    )
    @test y ≈ naive_recurrence(
        (t, a, b, i) -> P[a, b, i], h, T; gain = (a, t) -> R[a, t],
        add = (a, t) -> 0.5
    )
end

@testitem "Recurrence: modifiers thread in tuple order" setup = [Reference, TestModifiers] begin
    using ComposableRecurrences, Random
    rng = Xoshiro(9)
    S, L, T = 2, 3, 6
    g = rand(rng, L)
    h = rand(rng, S, L)
    R = rand(rng, S, T)
    b = rand(rng, T)
    w = (t, a, c, i) -> (a == c) * g[i]
    shift = Shift(TimeVarying(b))
    scale_then_shift = Recurrence(g; modifiers = (Scale(2.0), shift))
    shift_then_scale = Recurrence(g; modifiers = (shift, Scale(2.0)))
    ref1 = naive_recurrence(
        w, h, T; gain = (a, t) -> R[a, t], post! = (v, t) -> (
            v .= 2 .* v .+ b[t]
        )
    )
    ref2 = naive_recurrence(
        w, h, T; gain = (a, t) -> R[a, t],
        post! = (v, t) -> (v .= 2 .* (v .+ b[t]))
    )
    @test scale_then_shift(R; history = h) ≈ ref1
    @test shift_then_scale(R; history = h) ≈ ref2
    @test !(ref1 ≈ ref2)
    # One modifier given alone is a tuple of one.
    alone = Recurrence(g; modifiers = shift)
    shift_alone = Recurrence(g; modifiers = (shift,))
    @test alone.modifiers === (shift,)
    @test alone(R; history = h) == shift_alone(R; history = h)
    N = ComposableRecurrences.Depletion(50.0)
    @test Recurrence(g; modifiers = N).modifiers === (N,)
end

@testitem "Recurrence: modifier state carries across steps" setup = [Reference, TestModifiers] begin
    using ComposableRecurrences, Random
    rng = Xoshiro(10)
    S, L, T = 3, 4, 12
    g = rand(rng, L)
    K = rand(rng, S, S)
    h = 5 .* rand(rng, S, L)
    R = 1.5 .+ rand(rng, S, T)
    pop = [200.0, 300.0, 40.0]
    depletion = FlooredDepletion(PerStratum(pop))
    y = Recurrence(g; coupling = K, modifiers = (depletion,))(
        R; history = h
    )
    susceptible = copy(pop)
    function deplete!(v, t)
        for a in eachindex(v)
            v[a] *= max(susceptible[a] / pop[a], 1.0e-6)
            susceptible[a] -= v[a]
        end
        return v
    end
    ref = naive_recurrence(
        (t, a, b, i) -> K[a, b] * g[i], h, T;
        gain = (a, t) -> R[a, t], post! = deplete!
    )
    @test y ≈ ref
    # The third stratum's pool is nearly used up, so depletion matters.
    @test susceptible[3] < 0.1 * pop[3]
end

@testitem "Recurrence: argument validation" begin
    using ComposableRecurrences, LinearAlgebra
    g = [0.2, 0.3, 0.5]
    # Pairwise is a kernel, and it already mixes strata.
    @test_throws ArgumentError Recurrence(g; coupling = Pairwise(ones(2, 2, 3)))
    @test_throws ArgumentError Recurrence(
        Pairwise(ones(2, 2, 3)); coupling = ones(2, 2)
    )
    @test_throws ArgumentError Recurrence(
        Pairwise(ones(2, 2, 3)); coupling = 0.5I
    )
    @test_throws ArgumentError Recurrence(nothing)
    @test_throws "got nothing" Recurrence(nothing)
    @test_throws [
        "coupling must be I, got", "UniformScaling{Float64}(0.5)",
    ] Recurrence(
        Pairwise(ones(2, 2, 3)); coupling = 0.5I
    )
    @test_throws "not coupling = Pairwise(2×2×3 Array{Float64, 3})" Recurrence(
        g; coupling = Pairwise(ones(2, 2, 3))
    )
    # No time-indexed input: stop is required.
    @test_throws ArgumentError Recurrence(g)(1.0; history = ones(3))
    # Inputs of different lengths need stop, and must cover it.
    @test_throws DimensionMismatch Recurrence(g)(
        ones(5); history = ones(3), add = ones(4)
    )
    @test Recurrence(g)(ones(5); history = ones(3), add = ones(4), stop = 4) ≈
        Recurrence(g)(ones(4); history = ones(3), add = ones(4))
    @test_throws DimensionMismatch Recurrence(g)(
        ones(5); history = ones(3), stop = 6
    )
    @test_throws DimensionMismatch Recurrence(TimeVarying(ones(3, 4)))(
        ones(5); history = ones(3)
    )
    # A bare array keeps its plain meaning: lags only.
    @test_throws ArgumentError Recurrence(ones(2, 3))
    @test_throws ArgumentError Recurrence(TimeVarying(ones(2, 3, 4)))
    @test_throws ArgumentError Recurrence(PerStratum(ones(2, 3, 4)))
    @test_throws "got 2×3 Matrix{Float64}" Recurrence(ones(2, 3))
    @test_throws "got PerStratum(2×3×4 Array{Float64, 3})" Recurrence(
        PerStratum(ones(2, 3, 4))
    )
    # A Primary kernel needs its seed at times from 1; Primary is not a
    # coupling's meaning.
    @test_throws ArgumentError Recurrence(
        TimeVarying(ones(3, 4), ComposableRecurrences.Primary())
    )(ones(4); history = ones(3))
    @test_throws ArgumentError Recurrence(
        g; coupling = TimeVarying(
            ones(2, 2, 4), ComposableRecurrences.Primary()
        )
    )
    @test_throws ArgumentError Recurrence(g; coupling = TimeVarying(ones(2, 4)))
    @test_throws "got TimeVarying(2×4 Matrix{Float64}, Secondary())" Recurrence(
        g; coupling = TimeVarying(ones(2, 4))
    )
    # Nor a user modifier's: the constructor finds it in any field.
    struct Shifted{B}
        b::B
    end
    primary = TimeVarying(ones(4), ComposableRecurrences.Primary())
    @test_throws (
        "modifiers: Primary() indexing is only meaningful for a kernel"
    ) Recurrence(
        g; modifiers = (Shifted((; b = primary)),)
    )
    @test Recurrence(
        g; modifiers = (Shifted(TimeVarying(ones(4))),)
    ) isa Recurrence
    # A call input is data or a parameter; a wrapper that is neither, such
    # as a kernel's matrix over time, is rejected.
    @test Recurrence(g)(TimeVarying(ones(5)); history = ones(3), stop = 5) ≈
        Recurrence(g)(ones(5); history = ones(3))
    @test_throws "got TimeVarying(" Recurrence(g)(
        TimeVarying(ones(2, 5)); history = ones(3), stop = 5
    )
    # A seed or a state, and a resumed call starts where it left off.
    y, state = Recurrence(g)(
        ones(
            5
        ); history = ones(3), stop = 2, record = ComposableRecurrences.Resume()
    )
    @test_throws ArgumentError Recurrence(g)(ones(5); history = ones(3), state)
    @test_throws "not both; got history = 3-element" Recurrence(g)(
        ones(5); history = ones(3), state
    )
    @test_throws "state.t = 3, not start = 4" Recurrence(g)(
        ones(5); state, start = 4
    )
    @test Recurrence(g)(ones(5); state, start = 3) == Recurrence(g)(
        ones(5); state
    )
    @test_throws ArgumentError Recurrence(g)(
        ones(5); history = ones(3), start = 0
    )
    @test_throws DimensionMismatch Recurrence(g; coupling = ones(3, 3))(
        ones(2, 5); history = ones(2, 3)
    )
    @test_throws DimensionMismatch Recurrence(g)(
        ones(3, 5); history = ones(2, 3)
    )
    # A 2-D time-varying coupling is refused even when T equals S.
    @test_throws ArgumentError Recurrence(
        g; coupling = TimeVarying(ones(2, 2))
    )(
        ones(2, 2); history = ones(2, 3)
    )
end

@testitem "Recurrence: resume from the returned state" setup = [TestModifiers] begin
    using ComposableRecurrences, Random
    CR = ComposableRecurrences
    rng = Xoshiro(11)
    S, L, T = 3, 4, 10
    r = Recurrence(
        rand(rng, L); coupling = rand(rng, S, S),
        modifiers = (
            FlooredDepletion(PerStratum([50.0, 80.0, 60.0])), Scale(0.9),
        )
    )
    h = rand(rng, S, L)
    R = 1 .+ rand(rng, S, T)
    ϵ = rand(rng, S, T)
    full = r(R; history = h, add = ϵ)
    y1, state = r(R; history = h, add = ϵ, stop = 4, record = CR.Resume())
    @test state isa ComposableRecurrences.State
    @test y1 ≈ full[:, 1:4]
    @test state.history ≈ full[:, 1:4]
    @test length(state.states) == 2
    @test state.t == 5
    # The resumed call reads the same full-length inputs from `state.t`.
    y2 = r(R; state, add = ϵ)
    @test y2 ≈ full[:, 5:end]

    # Resuming twice matches as well, and a single series keeps its shape.
    y2a, state2 = r(R; state, add = ϵ, stop = 7, record = CR.Resume())
    y2b = r(R; state = state2, add = ϵ)
    @test hcat(y2a, y2b) ≈ full[:, 5:end]

    r1 = Recurrence([0.1, 0.2, 0.3, 0.4])
    h1 = rand(rng, 4)
    full1 = r1(R[1, :]; history = h1)
    y, st = r1(R[1, :]; history = h1, stop = 6, record = CR.Resume())
    @test st.history isa AbstractVector
    @test st.history ≈ full1[3:6]
    @test r1(R[1, :]; state = st) ≈ full1[7:end]
end

@testitem "Recurrence: a resumed state has nstate entries per modifier" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    d = CR.Depletion(
        100.0, CR.Hazard(; weights = (S = 1, V = 0.3)),
        CR.Flow(1 => 2, 1.0; form = CR.Truncate()); pools = (:S, :V)
    )
    @test CR.nstate(CR.Transform(clamp, 0.0, 10.0), 2) == 2
    @test CR.nstate(d, 2) == 4
    r = Recurrence([0.5, 0.5]; modifiers = (CR.Transform(clamp, 0.0, 10.0), d))
    R, h = fill(1.1, 2, 6), ones(2, 2)
    y, state = r(R; history = h, stop = 3, record = CR.Resume())
    @test length.(state.states) == (2, 4)
    @test r(R; state) ≈ r(R; history = h)[:, 4:end]
    # A state of the wrong length names the modifier and both lengths.
    bad = CR.State(
        state.history, (state.states[1], state.states[2][1:2]), state.t,
        state.widths
    )
    err = try
        r(R; state = bad)
    catch e
        e
    end
    @test err isa ArgumentError
    @test occursin("modifier 2 (Depletion)", err.msg)
    @test occursin("length 2", err.msg)
    @test occursin("nstate(m, 2) = 4", err.msg)
    bad = CR.State(
        state.history, (state.states[1][1:1], state.states[2]), state.t,
        state.widths
    )
    @test_throws ArgumentError r(R; state = bad)
end

@testitem "Recurrence: a resumed call checks its modifiers' parameters against the strata, as a fresh call does" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    # A resumed call rejects a parameter with the wrong number of strata, as
    # a fresh call does, and names the field.
    struct Scale{T}
        b::T
    end
    CR.step(::Scale, θ, v, s) = (v * θ.b, s)
    CR.init(::Scale, θ, history) = 0
    R, h = fill(1.1, 2, 6), ones(2, 2)
    for (good, bad, name) in (
            (
                Scale(PerStratum([1.0, 0.9])),
                Scale(PerStratum([1.0, 0.9, 0.8])), "b",
            ),
            (
                CR.Transform(*, PerStratum([1.0, 0.9])),
                CR.Transform(*, PerStratum([1.0, 0.9, 0.8])), "θ",
            ),
        )
        _, state = Recurrence([0.5, 0.5]; modifiers = (good,))(
            R; history = h, stop = 3, record = CR.Resume()
        )
        @test_throws "$name has 3 strata, expected 2" Recurrence(
            [0.5, 0.5]; modifiers = (bad,)
        )(R; state)
        @test_throws "$name has 3 strata, expected 2" Recurrence(
            [0.5, 0.5]; modifiers = (bad,)
        )(R; history = h)
    end
end

@testitem "Recurrence: gain and add as parameters" begin
    using ComposableRecurrences
    using ComposableRecurrences: Derived
    S, T = 3, 10
    δ = [0.1 * sin(k + t) for k in 1:S, t in 1:T]
    f = [0.5 + 0.1 * cos(k * t) for k in 1:S, t in 1:T]
    h = ones(S, 2)
    times(d, x) = exp(d) * x
    D = TimeVarying(PerStratum(δ))
    for ms in ((), (ComposableRecurrences.Depletion(100.0),))
        r = Recurrence([0.5, 0.3]; modifiers = ms)
        y = r(exp.(δ); history = h, add = exp.(δ) .* f)
        # Each parameter is read at the stratum and absolute time.
        add = Derived(times, D, TimeVarying(PerStratum(f)))
        @test r(Derived(exp, D); history = h, add, stop = T) ≈ y
        @test r(
            TimeVarying(PerStratum(exp.(δ))); history = h, add = exp.(δ) .* f
        ) ≈ y
        # An array add sets the length.
        @test r(Derived(exp, D); history = h, add = exp.(δ) .* f) ≈ y
        @test r(PerStratum([1.1, 0.9, 1.0]); history = h, stop = T) ≈
            r(repeat([1.1, 0.9, 1.0], 1, T); history = h)
        # From a later start, as an array is.
        @test r(Derived(exp, D); history = h, start = 4, stop = T) ≈
            r(exp.(δ); history = h, start = 4)
    end
    r = Recurrence([0.5, 0.3])
    # A parameter has no length, so a call without an array needs stop.
    @test_throws "stop is required" r(Derived(exp, D); history = h)
    @test_throws DimensionMismatch r(
        PerStratum([1.0, 2.0]); history = h, stop = T
    )
    @test_throws DimensionMismatch r(
        TimeVarying(PerStratum(δ)); history = h, stop = T + 1
    )
    @test_throws ArgumentError r(TimeVarying(δ); history = h, stop = T)
end

@testitem "Recurrence: absolute time and start" setup = [Reference, TestModifiers] begin
    using ComposableRecurrences, Random
    rng = Xoshiro(12)
    L, T = 4, 12
    G = rand(rng, L, T)
    b = rand(rng, T)
    h = rand(rng, L)
    R = 1 .+ rand(rng, T)
    r = Recurrence(TimeVarying(G); modifiers = (Shift(TimeVarying(b)),))
    full = r(R; history = h)
    ref = naive_recurrence(
        (t, a, c, i) -> G[i, t], reshape(h, 1, L), T;
        gain = (a, t) -> R[t], post! = (v, t) -> (v .+= b[t])
    )
    @test full ≈ vec(ref)

    # A resumed call continues at the state's next time.
    y1, state = r(
        R; history = h, stop = 5, record = ComposableRecurrences.Resume()
    )
    @test state.t == 6
    @test r(R; state) ≈ full[6:end]

    # An explicit start reads the gain and time-varying slots from that
    # time, with the history holding the outputs just before it.
    @test r(R; history = [h; full][6:9], start = 6) ≈ full[6:end]
    @test r(R; history = [h; full][6:9], start = 6, stop = 8) ≈ full[6:8]

    # The output covers start:stop.
    y = Recurrence(TimeVarying(G))(; history = h, start = 9, stop = T)
    @test length(y) == T - 8
    @test isempty(
        Recurrence(TimeVarying(G))(; history = h, start = 9, stop = 8)
    )

    # Without a history the run starts from zeros, with the strata of the
    # input.
    @test Recurrence([0.5])(; add = ones(3)) ≈ [1.0, 1.5, 1.75]
    @test Recurrence([0.5])(ones(2, 3); add = ones(2, 3)) ≈
        Recurrence([0.5])(ones(2, 3); history = zeros(2, 1), add = ones(2, 3))
end

@testitem "Recurrence: history longer than the kernel" setup = [Reference, TestModifiers] begin
    using ComposableRecurrences, Random
    rng = Xoshiro(13)
    S, L, T = 2, 3, 7
    g = rand(rng, L)
    h = rand(rng, S, L + 4)
    R = rand(rng, S, T)
    r = Recurrence(g)
    @test r(R; history = h) ≈ r(R; history = h[:, 5:end])

    # Init sees the whole history.
    y = Recurrence(g; modifiers = (HistoryTotal(),))(R; history = h)
    total = vec(sum(h; dims = 2))
    ref = naive_recurrence(
        (t, a, c, i) -> (a == c) * g[i], h[:, 5:end], T;
        gain = (a, t) -> R[a, t], post! = (v, t) -> (v .+= total)
    )
    @test y ≈ ref
end

@testitem "Recurrence: gain defaults to one" begin
    using ComposableRecurrences, Random
    rng = Xoshiro(14)
    g = rand(rng, 3)
    h = rand(rng, 3)
    ϵ = randn(rng, 10)
    @test Recurrence(g)(; history = h, add = ϵ) ≈
        Recurrence(g)(1.0; history = h, add = ϵ)
end

@testitem "Recurrence: a start from nothing is an error" begin
    using ComposableRecurrences
    using LinearAlgebra: Diagonal
    using ComposableRecurrences: NoAdjoint, Resume, Transform
    g, R = [0.6, 0.4], fill(1.2, 4)
    r = Recurrence(g)
    @test_throws "without history or add" r(R)
    @test_throws "without history or add" r(1.2; stop = 4)
    @test_throws "without history or add" NoAdjoint(r)(R)
    @test_throws "without history or add" Recurrence([0.9])(R)
    for coupling in ([0.9 0.1; 0.2 0.8], Diagonal([0.5, 0.6]))
        @test_throws ArgumentError Recurrence(g; coupling)(ones(2, 4))
    end
    # A history of zeros, an add input, a state and a modifier are each a
    # start.
    @test iszero(r(R; history = zeros(2)))
    @test r(R; add = ones(4))[1] == 1
    @test Recurrence(g; modifiers = Transform(+, 1.0))(R)[1] == 1
    (; state) = r(R; history = ones(2), stop = 2, record = Resume())
    @test r(R; state) ≈ r(R; history = ones(2))[3:4]
end

@testitem "Recurrence: history shorter than the kernel is zero-padded" setup = [Reference] begin
    using ComposableRecurrences, Random
    rng = Xoshiro(15)
    L, T = 5, 8
    g = rand(rng, L)
    R = 1 .+ rand(rng, T)
    h = rand(rng, 2)
    r = Recurrence(g)
    @test r(R; history = h) ≈ r(R; history = [zeros(L - 2); h])
    y = r(R; history = Float64[], add = 1.0)
    @test y ≈ r(R; history = zeros(L), add = 1.0)
    H = rand(rng, 3, 2)
    @test Recurrence(g)(ones(3, T); history = H) ≈
        Recurrence(g)(ones(3, T); history = [zeros(3, L - 2) H])
end

@testitem "Recurrence: a strata output of wide numbers is the buffer transposed in place" begin
    using ComposableRecurrences, ForwardDiff
    CR = ComposableRecurrences
    for (D, T, S) in (
            (0, 4, 3), (2, 0, 3), (2, 5, 1), (1, 1, 1), (3, 7, 4), (20, 9, 6),
        )
        H = reshape(collect(1.0:((D + T) * S)), D + T, S)
        want = permutedims(H[(D + 1):end, :])
        # Plain floats and narrow duals are copied out and the buffer is
        # kept, except for one series, whose buffer is already the output's
        # layout, so the output takes it over.
        for Hn in (copy(H), ForwardDiff.Dual.(H, 2 .* H))
            Hc = copy(Hn)
            y = CR._output(Hn, D, T, zeros(S, 1))
            @test y isa Matrix{eltype(Hn)}
            @test ForwardDiff.value.(y) == want
            S > 1 && @test Hn == Hc
        end
        # Dual numbers with twelve partials are transposed in place.
        Hw = map(x -> ForwardDiff.Dual(x, ntuple(k -> k * x, 12)...), H)
        @test sizeof(eltype(Hw)) > 64
        yw = CR._output(Hw, D, T, zeros(S, 1))
        @test yw isa Matrix{eltype(Hw)}
        @test ForwardDiff.value.(yw) == want
        @test all(k -> ForwardDiff.partials.(yw, k) == k .* want, 1:12)
        # An element type that is not plain bits is copied out.
        @test CR._output(big.(H), D, T, zeros(S, 1)) == want
    end
    r = Recurrence([0.6, 0.3])
    h = [1.0 2.0; 3.0 4.0; 5.0 6.0]
    # A gradient in chunks of twelve takes the in-place output, and one
    # partial at a time the copy; both give the same gradient.
    f(θ) = sum(abs2, r(reshape(θ, 3, 6); history = h))
    θ = collect(range(0.5, 1.5; length = 18))
    one_at_a_time = ForwardDiff.GradientConfig(f, θ, ForwardDiff.Chunk{1}())
    @test ForwardDiff.gradient(f, θ) ≈ ForwardDiff.gradient(f, θ, one_at_a_time)
    # The state a wide run returns, with fewer steps than the buffer is deep
    # and a history shorter than it, matches a run on plain floats, and a run
    # resumed from it continues the same.
    rd = Recurrence([0.1, 0.2, 0.3, 0.2, 0.1])
    hs = [1.0 2.0; 3.0 4.0; 5.0 6.0]
    R = [1.0 + 0.1 * (k + t) for k in 1:3, t in 1:7]
    Rw = map(x -> ForwardDiff.Dual(x, ntuple(k -> k * x, 12)...), R)
    _, st = rd(R[:, 1:2]; history = hs, record = CR.Resume())
    _, stw = rd(Rw[:, 1:2]; history = hs, record = CR.Resume())
    @test ForwardDiff.value.(stw.history) == st.history
    # A resumed call reads its inputs by absolute time.
    @test rd(R; state = st, start = 3) ≈
        ForwardDiff.value.(rd(Rw; state = stw, start = 3))
    @test rd(R; history = hs) ≈
        hcat(rd(R[:, 1:2]; history = hs), rd(R; state = st, start = 3))
    # A gradient through a state from four steps, still fewer than the
    # buffer is deep, in chunks of twelve and one at a time.
    function g(θ)
        x = hcat(reshape(θ, 3, 4) .* R[:, 1:4], R[:, 5:7])
        _, s = rd(x; history = hs, stop = 4, record = CR.Resume())
        return sum(rd(x; state = s, start = 5))
    end
    θs = collect(range(0.5, 1.5; length = 12))
    one_by_one = ForwardDiff.GradientConfig(g, θs, ForwardDiff.Chunk{1}())
    @test ForwardDiff.gradient(g, θs) ≈ ForwardDiff.gradient(g, θs, one_by_one)
end

@testitem "start = nothing names the default to use" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    r = Recurrence([0.5, 0.5])
    _, st = r(ones(6); history = ones(2), stop = 3, record = CR.Resume())
    for call in (
            () -> r(ones(6); history = ones(2), start = nothing),
            () -> r(ones(6); state = st, start = nothing),
            () -> r(
                ones(6); history = ones(2),
                start = nothing,
                record = CR.Resume()
            ),
            () -> CR.forward(r, CR.Run(), ones(6); start = nothing),
        )
        @test_throws ArgumentError call()
        @test_throws "leave start out" call()
    end
end

@testitem "exponential_history" setup = [ReferenceAD] begin
    using ComposableRecurrences, ForwardDiff
    CR = ComposableRecurrences
    @test CR.exponential_history(5.0, 0.1, 3) ≈ 5.0 .* exp.(0.1 .* [-2, -1, 0])
    @test CR.exponential_history(2, 0.0, 1) == [2.0]
    # One row per stratum, with a shared or a per-stratum rate.
    I0, r = [1.0, 4.0], [0.1, -0.2]
    H = CR.exponential_history(I0, r, 4)
    @test size(H) == (2, 4)
    @test H[2, :] ≈ CR.exponential_history(4.0, -0.2, 4)
    @test CR.exponential_history(I0, 0.1, 4)[1, :] ≈ CR.exponential_history(
        1.0, 0.1, 4
    )
    @test_throws "not L = 0" CR.exponential_history(1.0, 0.1, 0)
    # A constant gain `R` that solves `1 = R * sum(g[l] * exp(-rate * l))`,
    # computed here by hand, keeps the run on the seed's growth path.
    g = [0.2, 0.5, 0.3]
    rate = 0.15
    R = 1 / sum(g[l] * exp(-rate * l) for l in 1:3)
    y = Recurrence(g)(
        fill(R, 6); history = CR.exponential_history(5.0, rate, 3)
    )
    @test y ≈ 5.0 .* exp.(rate .* (1:6))
    @test ReferenceAD.derivative(
        r -> sum(CR.exponential_history(5.0, r, 3)), 0.1
    ) ≈
        sum(5.0 .* [-2, -1, 0] .* exp.(0.1 .* [-2, -1, 0]))
    @inferred CR.exponential_history(5.0, 0.1, 3)
    @inferred CR.exponential_history(I0, r, 3)
end

@testitem "Recurrence: history loads the same into any buffer" begin
    import ComposableRecurrences as CR
    using Random
    rng = Xoshiro(16)
    L, S = 4, 3
    # Histories shorter and longer than the buffer's `L` rows.
    for m in (2, 6)
        h = rand(rng, m)
        H = rand(rng, S, m)
        for (buf, src) in ((zeros(L + 2, 1), h), (zeros(L + 2, S), H))
            # `Array` buffers load by loop; a view takes the broadcast fallback.
            alt = view(zeros(size(buf)), :, :)
            @test !(alt isa Array)
            @test CR._load_history!(alt, src, L) == CR._load_history!(
                buf, src, L
            )
        end
    end
end

@testitem "Error messages describe wrapped values by size and type" begin
    using ComposableRecurrences
    const CR = ComposableRecurrences
    @test CR._describe(0.5) == "0.5"
    @test CR._describe(0:1) == "0:1"
    @test CR._describe(ones(2, 3)) == summary(ones(2, 3))
    @test CR._describe(PerStratum(ones(2, 3))) ==
        "PerStratum($(summary(ones(2, 3))))"
    @test CR._describe(Pairwise(ones(2, 2, 3))) ==
        "Pairwise($(summary(ones(2, 2, 3))))"
    @test CR._describe(TimeVarying(ones(2, 4))) ==
        "TimeVarying($(summary(ones(2, 4))), Secondary())"
    @test CR._describe(TimeVarying(ones(2, 4), CR.Primary())) ==
        "TimeVarying($(summary(ones(2, 4))), Primary())"
    @test_throws (
        "only meaningful for a kernel; got TimeVarying("
    ) CR._check_times(
        :x, TimeVarying(ones(2, 4), CR.Primary()), 4
    )
end

@testitem "Coupling pressure: shapes are checked before the unchecked loop" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    q, p = zeros(2), [1.0, 2.0]
    CR.forward!([1.0 2.0; 3.0 4.0], CR.Pressure(), q, p, 1)
    @test q == [5.0, 11.0]
    @test_throws DimensionMismatch CR.forward!(
        ones(2, 3), CR.Pressure(), q, p, 1
    )
    @test_throws DimensionMismatch CR.forward!(
        ones(3, 2), CR.Pressure(), q, p, 1
    )
    C = TimeVarying(
        cat([1.0 0.0; 0.0 1.0], [0.0 1.0; 1.0 0.0]; dims = 3), CR.Secondary()
    )
    CR.forward!(C, CR.Pressure(), q, p, 2)
    @test q == [2.0, 1.0]
    @test_throws BoundsError CR.forward!(C, CR.Pressure(), q, p, 3)
    @test_throws DimensionMismatch CR.forward!(C, CR.Pressure(), zeros(3), p, 1)
    # Pressures held in views that index by Cartesian index.
    qv, pv = view(zeros(3, 3), [1, 2], 1), view(
            [1.0 0.0; 2.0 0.0; 9.0 0.0], [1, 2], 1
        )
    CR.forward!([1.0 2.0; 3.0 4.0], CR.Pressure(), qv, pv, 1)
    @test qv == [5.0, 11.0]
end

@testitem "Coupling pressure: floats and dual numbers match the product" begin
    using ComposableRecurrences, ForwardDiff, Random
    CR = ComposableRecurrences
    rng = Xoshiro(11)
    # Sizes on both sides of the four-wide blocks, plus a non-square block.
    for (m, n) in ((1, 1), (3, 3), (4, 4), (5, 5), (9, 9), (12, 12), (6, 11))
        C, p = rand(rng, m, n), rand(rng, n)
        q = fill(NaN, m)
        CR.forward!(C, CR.Pressure(), q, p, 1)
        @test q ≈ C * p
        pd = [ForwardDiff.Dual(p[b], rand(rng, 3)...) for b in 1:n]
        qd = similar(pd, m)
        CR.forward!(C, CR.Pressure(), qd, pd, 1)
        @test ForwardDiff.value.(qd) ≈ C * p
        for i in 1:3
            @test ForwardDiff.partials.(qd, i) ≈ C * ForwardDiff.partials.(
                pd, i
            )
        end
        Ci, pi_ = rand(rng, 0:3, m, n), rand(rng, 0:3, n)
        qi = zeros(Int, m)
        CR.forward!(Ci, CR.Pressure(), qi, pi_, 1)
        @test qi == Ci * pi_
    end
end

@testitem "Coupling pressure: BLAS's product from _BLAS_MIX strata" begin
    using ComposableRecurrences, Random
    CR = ComposableRecurrences
    rng = Xoshiro(12)
    N = CR._BLAS_MIX
    # Just below the threshold the loop runs, from it BLAS; both give the
    # product, with the pressures a view of a longer buffer as in a step.
    for S in (N - 1, N, 2N)
        C, p = rand(rng, S, S), rand(rng, S)
        @test CR._blas_mix(C) == (S >= N)
        buf = fill(NaN, 2S)
        q = view(buf, (S + 1):(2S))
        CR.forward!(C, CR.Pressure(), q, p, 1)
        @test q ≈ C * p
        # Float32 too, and a mixed element type keeps to the loop.
        C32, p32 = Float32.(C), Float32.(p)
        q32 = zeros(Float32, S)
        CR.forward!(C32, CR.Pressure(), q32, p32, 1)
        @test q32 ≈ C32 * p32
        qm = zeros(S)
        CR.forward!(C32, CR.Pressure(), qm, p, 1)
        @test qm ≈ C32 * p
    end
end

@testitem "Recurrence: forward(r, Run(), R) and record infer" begin
    using ComposableRecurrences, Test
    CR = ComposableRecurrences
    # The two entry points beside `r(R)`, from an add input or a history, for
    # one series, coupled strata and a modifier with state.
    cases = (
        (Recurrence([0.5, 0.5]), fill(1.1, 6), ones(2)),
        (
            Recurrence([0.4, 0.6]; coupling = [0.9 0.1; 0.2 0.8]),
            fill(1.1, 2, 6),
            ones(2, 2),
        ),
        (
            Recurrence([0.4, 0.6]; modifiers = (CR.Depletion(100.0),)),
            fill(1.1, 6),
            ones(2),
        ),
    )
    stated(r, R; kw...) = r(R; kw..., record = ComposableRecurrences.Resume())
    for (r, R, h) in cases
        @test (@inferred CR.forward(r, CR.Run(), R; add = 1.0)) isa Tuple
        @test (@inferred CR.forward(r, CR.Run(), R; history = h)) isa Tuple
        @test (@inferred stated(r, R; add = 1.0)) isa NamedTuple{(:y, :state)}
        @test (@inferred stated(r, R; history = h)) isa NamedTuple{(:y, :state)}
        @test r(R; history = h, record = ()) == (; y = r(R; history = h))
    end
end

@testitem "Recurrence: record returns its fields in a fixed order, inferred" begin
    using ComposableRecurrences, Test
    CR = ComposableRecurrences
    function closures(r, h, record)
        fit = θ -> r(θ; history = h, record)
        loss = θ -> sum(r(θ; history = h, record).y)
        return fit, loss
    end
    r = Recurrence([0.5, 0.3]; modifiers = (CR.Depletion(50.0),))
    R, h = fill(1.2, 6), [1.0, 2.0]
    y = r(R; history = h)
    for (record, names) in (
            () => (:y,), CR.Resume() => (:y, :state), CR.Trace() => (
                :y, :trace,
            ),
            (CR.Resume(), CR.Trace()) => (:y, :state, :trace),
            (CR.Trace(), CR.Resume()) => (:y, :state, :trace),
            (CR.Trace(), CR.Pressure()) => (:y, :pressure, :trace),
        )
        # The markers as an argument, and in a closure over the operator and
        # the history, as a gradient call builds it.
        call = (r, R, h) -> r(R; history = h, record)
        fit, loss = closures(r, h, record)
        out = @inferred call(r, R, h)
        @test propertynames(out) == names
        @test out.y == y
        @test typeof(@inferred fit(R)) == typeof(out)
        @test (@inferred loss(R)) == sum(y)
    end
    both = r(R; history = h, record = (CR.Trace(), CR.Resume()))
    @test both.state.t == 7
    @test both.trace == r(R; history = h, record = CR.Trace()).trace
    # A resumed call returns the output, and the next state when asked.
    st = r(R; history = h, stop = 3, record = CR.Resume()).state
    @test r(R; state = st) == y[4:end]
    next = r(R; state = st, record = CR.Resume())
    @test next.y == y[4:end] && next.state.t == 7
    @test_throws "record takes Resume(), Pressure() and Trace()" r(
        R; history = h, record = :state
    )
    @test_throws ArgumentError r(R; history = h, record = (CR.Trace(), 1))
end

@testitem "Recurrence: a record infers from the argument types alone" begin
    using ComposableRecurrences, Test
    CR = ComposableRecurrences
    r = Recurrence([0.5, 0.3]; modifiers = (CR.Depletion(50.0),))
    R, h = fill(1.2, 6), [1.0, 2.0]
    # The record reaches the call as an argument of a caller that is not
    # inlined, so no constant reaches the call.
    @noinline deep(r, R, h, record) = r(R; history = h, record)
    for markers in (
            (), (CR.Resume(),), (CR.Trace(),), (CR.Pressure(),),
            (CR.Resume(), CR.Trace()), (CR.Trace(), CR.Pressure(), CR.Resume()),
        )
        out = @inferred deep(r, R, h, markers)
        @test propertynames(out) ==
            propertynames(r(R; history = h, record = markers))
        @test out.y == r(R; history = h)
        haskey(out, :state) && @test out.state.t == 7
    end
    @test @inferred(deep(r, R, h, CR.Trace())).trace ==
        deep(r, R, h, (CR.Trace(),)).trace
    @test_throws ArgumentError deep(r, R, h, Val(:state))
end

@testitem "Recurrence: a record call compiled from types alone dispatches statically" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    # Generic calls to the package left in code compiled from types alone.
    function dynamic_calls(T, depth = 0)
        found = Any[]
        depth > 3 && return found
        for (ci, _) in Base.code_typed_by_type(T)
            for st in ci.code
                if Meta.isexpr(st, :call)
                    f = st.args[1]
                    f = f isa GlobalRef ? getglobal(f.mod, f.name) : f
                    f isa Function && parentmodule(f) === CR && push!(found, st)
                elseif Meta.isexpr(st, :invoke)
                    mi = st.args[1]
                    mi = mi isa Core.CodeInstance ? mi.def : mi
                    mi.def.module === CR &&
                        append!(found, dynamic_calls(mi.specTypes, depth + 1))
                end
            end
        end
        return found
    end
    r = Recurrence([0.5, 0.3]; modifiers = (CR.Depletion(50.0),))
    for rec in (
            Tuple{CR.Trace}, Tuple{CR.Resume, CR.Trace},
            Tuple{CR.Pressure, CR.Trace, CR.Resume}, CR.Pressure,
        )
        kw = NamedTuple{(:history, :record), Tuple{Vector{Float64}, rec}}
        T = Tuple{
            typeof(Core.kwcall), kw, typeof(CR._invoke), typeof(r), typeof(r),
            Vector{Float64},
        }
        @test isempty(dynamic_calls(T))
    end
end

@testitem "Recurrence: no step reads a buffer row before it is written" begin
    using ComposableRecurrences: Derived
    using ComposableRecurrences, Random
    CR = ComposableRecurrences
    # A history whose `similar` is filled with NaN: the run's buffer zeroes
    # only the history rows that the history does not load, so a row read
    # before its step writes it shows as NaN in the output.
    struct Poison{T, N} <: AbstractArray{T, N}
        x::Array{T, N}
    end
    Base.size(p::Poison) = size(p.x)
    Base.getindex(p::Poison, i::Int...) = p.x[i...]
    Base.similar(::Poison, ::Type{T}, dims::Dims) where {T} = fill(T(NaN), dims)
    H = CR._buffer(Poison(ones(3, 1)), Float64, 2, 4, 3)
    @test all(iszero, H[1:1, :]) && all(isnan, H[2:end, :])
    H = CR._history_buffer(Poison(ones(3, 1)), Float64, 2, 4, 3)
    @test H[1:2, :] == [zeros(1, 3); ones(1, 3)] && all(isnan, H[3:end, :])

    rng = Xoshiro(2)
    S, L, T = 3, 4, 10
    g = rand(rng, L) ./ 2
    h = rand(rng, S, 7)
    R = 0.5 .+ rand(rng, S, T)
    G = rand(rng, S, L, T) ./ 3
    P = rand(rng, S, S, L) ./ 6
    K = [0.8 0.1 0.1; 0.2 0.7 0.1; 0.0 0.3 0.7]
    pool = CR.Depletion(PerStratum(fill(50.0, S)))
    removals = CR.Depletion(
        PerStratum(fill(50.0, S)), CR.Hazard(),
        CR.Flow(:S => 0, 0.1 * CR.Recent(7); form = CR.Truncate())
    )
    feedback = CR.Transform(*, Derived(exp, -0.02 * CR.Recent(6; coupling = K)))
    cases = (
        (Recurrence(g), (;)),
        (Recurrence(g; coupling = K), (;)),
        (Recurrence(Pairwise(P)), (;)),
        (
            Recurrence(TimeVarying(PerStratum(G), CR.Primary()); coupling = K),
            (; start = 8),
        ),
        (Recurrence(g; coupling = K, modifiers = (pool,)), (;)),
        (Recurrence(g; coupling = K, modifiers = (removals,)), (;)),
        (Recurrence(g; modifiers = (feedback,)), (;)),
    )
    for (r, kw) in cases
        y = r(R; history = h, kw...)
        @test r(R; history = Poison(h), kw...) ≈ y
    end
    # A recorded run's records start unset too, as every step writes its
    # column of each: with a vector modifier as well.
    move = CR.Redistribute(K ./ 2, 0.1)
    unset(x) = x isa AbstractArray && any(isnan, x)
    for (r, kw) in (cases..., (Recurrence(g; modifiers = (move, pool)), (;)))
        start = get(kw, :start, 1)
        _, c = CR._run_forward(
            r, R, nothing, Poison(h), nothing, start, nothing
        )
        @test !any(unset, values(c.pr))
        @test !any(R -> any(unset, values(R)), c.rec)
    end
    # One series, which takes over the buffer for its output.
    r = Recurrence(g)
    @test r(R[1, :]; history = Poison(h[1, :])) ≈ r(R[1, :]; history = h[1, :])
    # A resumed call loads its history from the state.
    r = Recurrence(g; coupling = K, modifiers = (pool,))
    _, st = r(R; history = Poison(h), stop = 5, record = CR.Resume())
    st = CR.State(Poison(Matrix(st.history)), st.states, st.t, st.widths)
    @test r(R; state = st) ≈ r(R; history = h)[:, 6:end]
end

@testitem "Recurrence: a zero sum is +0.0 for every run form" begin
    using ComposableRecurrences
    # The convolution's sum starts from `+0.0` for a series, for strata and
    # through a modifier alike.
    r = Recurrence([1.0])
    @test !any(signbit, r(1.0; history = [-0.0], add = [-0.0, -0.0]))
    @test !any(
        signbit, r(1.0; history = fill(-0.0, 2, 1), add = fill(-0.0, 2, 2))
    )
    m = Recurrence(
        [1.0]; modifiers = (ComposableRecurrences.Transform(*, 1.0),)
    )
    @test !any(signbit, m(1.0; history = [-0.0], add = [-0.0, -0.0]))
end

@testitem "Recurrence: wide dual numbers over strata run strata-major" tags = [:threads] begin
    using ComposableRecurrences, ForwardDiff, LinearAlgebra
    CR = ComposableRecurrences
    # Dual numbers wider than 64 bytes take the strata × time buffer; narrower
    # ones, one series and nested dual numbers keep time × strata.
    D12 = ForwardDiff.Dual{Nothing, Float64, 12}
    @test CR._buffer(ones(3, 2), D12, 2, 5, 3) isa Transpose{D12, Matrix{D12}}
    @test CR._buffer(ones(2), D12, 2, 5, 1) isa Matrix{D12}
    D2, F12 = ForwardDiff.Dual{Nothing, Float64, 2}, ForwardDiff.Dual{
            Nothing, Float32, 12,
        }
    N12 = ForwardDiff.Dual{Int, D12, 1}
    for Tn in (D2, F12, N12)
        @test CR._buffer(ones(3, 2), Tn, 2, 5, 3) isa Matrix{Tn}
    end
    # A run on twelve partials against one run per partial.
    seeds(x, j) = map(v -> ForwardDiff.Dual{Nothing}(v, j / (1 + v)), x)
    wide(x) = map(
        v -> ForwardDiff.Dual{Nothing}(v, ntuple(j -> j / (1 + v), 12)...), x
    )
    R, h = [1.0 + 0.1 * sin(k + t) for k in 1:3, t in 1:8], [
            1.0 + 0.2 * k * t for k in 1:3, t in 1:2
        ]
    MIX3 = [0.8 0.1 0.1; 0.2 0.7 0.1; 0.0 0.3 0.7]
    runs = (
        Recurrence([0.4, 0.6]; coupling = MIX3),
        Recurrence(PerStratum([0.5 0.5; 0.3 0.7; 0.6 0.4])),
        Recurrence([0.4, 0.6]; modifiers = (CR.Depletion(50.0),)),
    )
    threaded = CR.Threaded(; min_work = 0, ntasks = 2)
    for r in runs, ex in (CR.Serial(), threaded)
        Base.ScopedValues.with(CR.EXECUTOR => ex) do
            # A call with no record, from a full and a short history.
            for hk in (h, h[:, 2:2])
                y = r(wide(R); history = wide(hk))
                @test ForwardDiff.value.(y) ≈ r(R; history = hk)
                for j in (1, 12)
                    one = r(seeds(R, j); history = seeds(hk, j))
                    @test ForwardDiff.partials.(y, j) ≈ ForwardDiff.partials.(
                        one, 1
                    )
                end
            end
            out = r(wide(R); history = wide(h), record = CR.Resume())
            @test size(out.y) == size(R)
            @test ForwardDiff.value.(out.y) ≈ r(R; history = h)
            for j in 1:12
                one = r(
                    seeds(R, j); history = seeds(h, j), record = CR.Resume()
                )
                @test ForwardDiff.partials.(out.y, j) ≈ ForwardDiff.partials.(
                    one.y, 1
                )
                @test ForwardDiff.partials.(out.state.history, j) ≈
                    ForwardDiff.partials.(one.state.history, 1)
            end
        end
    end
end

@testitem "Recurrence: a run on wide dual numbers resumes from its buffer's columns" begin
    using ComposableRecurrences, ForwardDiff
    CR = ComposableRecurrences
    wide(x) = map(
        v -> ForwardDiff.Dual{Nothing}(v, ntuple(j -> j / (1 + v), 12)...), x
    )
    R = [1.0 + 0.1 * sin(k + t) for k in 1:3, t in 1:8]
    h = [1.0 + 0.2 * k * t for k in 1:3, t in 1:2]
    MIX3 = [0.8 0.1 0.1; 0.2 0.7 0.1; 0.0 0.3 0.7]
    runs = (
        Recurrence([0.4, 0.6]; coupling = MIX3),
        Recurrence([0.4, 0.6]; modifiers = (CR.Depletion(50.0),)),
    )
    for r in runs, stop in (1, 3, 7)
        whole = r(wide(R); history = wide(h))
        a = r(wide(R); history = wide(h), stop, record = CR.Resume())
        # The buffer is strata × time, so the state's history is columns of
        # it, with no copy, and the state does not keep a long buffer.
        @test a.state.history isa SubArray
        @test size(parent(a.state.history), 2) <= 2 * 2 + CR._SLACK
        joined = hcat(a.y, r(wide(R); state = a.state))
        @test ForwardDiff.value.(joined) ≈ ForwardDiff.value.(whole)
        dual(x) = ForwardDiff.partials.(x, 12)
        @test dual(joined) ≈ dual(whole)
        picked = CR.select(a.state, [3, 1])
        @test ForwardDiff.value.(picked.history) ==
            ForwardDiff.value.(a.state.history)[[3, 1], :]
    end
end

@testitem "Recurrence: wide strata outputs from either wide path match the copy" begin
    using ComposableRecurrences, ForwardDiff, LinearAlgebra
    CR = ComposableRecurrences
    r = Recurrence(
        [0.6, 0.3]; coupling = [0.9 0.1 0.0; 0.1 0.8 0.1; 0.0 0.2 0.8]
    )
    h = [1.0 2.0; 3.0 4.0; 5.0 6.0]
    f(θ) = sum(abs2, r(reshape(θ, 3, 6); history = h))
    θ = collect(range(0.5, 1.5; length = 18))
    # A gradient in chunks of nine runs on dual numbers of floats of 80
    # bytes, which take the strata × time buffer; a Hessian runs on nested
    # dual numbers, which take the in-place transpose. One partial at a time
    # each is copied out.
    D9 = ForwardDiff.Dual{Nothing, Float64, 9}
    N9 = ForwardDiff.Dual{Int, D9, 9}
    @test sizeof(D9) > CR._INPLACE_BYTES && sizeof(N9) > CR._INPLACE_BYTES
    @test CR._buffer(h, D9, 2, 6, 3) isa Transpose{D9, Matrix{D9}}
    @test CR._buffer(h, N9, 2, 6, 3) isa Matrix{N9}
    one = ForwardDiff.Chunk{1}()
    nine = ForwardDiff.Chunk{9}()
    @test ForwardDiff.gradient(f, θ, ForwardDiff.GradientConfig(f, θ, nine)) ≈
        ForwardDiff.gradient(f, θ, ForwardDiff.GradientConfig(f, θ, one))
    @test ForwardDiff.hessian(f, θ, ForwardDiff.HessianConfig(f, θ, nine)) ≈
        ForwardDiff.hessian(f, θ, ForwardDiff.HessianConfig(f, θ, one))
end

@testitem "Recurrence: a plain call of independent strata runs strata-major and equals the general run" begin
    using ComposableRecurrences, ForwardDiff, JLArrays, LinearAlgebra
    CR = ComposableRecurrences
    general(r, args...) = first(CR._recur(r, args..., Val(:none)))
    v(Tp, n, s) = Tp[0.2 + 0.5 * abs(sin(3.1 * i + s)) for i in 1:n]
    m(Tp, a, b, s) = reshape(v(Tp, a * b, s), a, b)
    # Arrays as given, or as reshaped views of a flat vector, as a caller
    # that unpacks one parameter vector passes them.
    viewed(x) = x
    viewed(x::AbstractArray) = reshape(view(vec(copy(x)), :), size(x)...)
    for Tp in (Float64, Float32), L in 1:3, S in (2, 5), T in (0, 1, 6),
            n in (1, L, L + 2), gk in 1:4, ak in 1:3, ck in 1:3,
            wrap in (identity, viewed)
        g = v(Tp, L, 1)
        C = (I, Tp(0.9) * I, Diagonal(v(Tp, S, 2)))[ck]
        r = Recurrence(g; coupling = C)
        h = wrap(m(Tp, S, n, 3) .- Tp(0.4))
        gain = wrap((true, Tp(0.8), v(Tp, T, 4), m(Tp, S, T, 5))[gk])
        add = wrap((nothing, v(Tp, T, 6) .- Tp(0.3), m(Tp, S, T, 7))[ak])
        args = (CR._run_args(r, gain, h, nothing, add, 1)..., T)
        @test CR._strata_major(Tp, CR.Serial(), r, gain, add, h, nothing, L, S)
        want = general(r, args...)
        got = CR._primal(r, args...)
        @test got == want
        @test typeof(got) == typeof(want)
    end
    # One series, kernels longer than three lags, dual numbers and matrix
    # couplings take the general run.
    h = [1.0 2.0; 3.0 4.0]
    @test !CR._strata_major(
        Float64, CR.Serial(), Recurrence([0.5]), true, nothing, h[1:1, :],
        nothing, 1, 1
    )
    r4 = Recurrence([0.1, 0.2, 0.3, 0.2])
    @test !CR._strata_major(
        Float64, CR.Serial(), r4, true, nothing, h, nothing, 4, 2
    )
    Dl = ForwardDiff.Dual{Nothing, Float64, 1}
    @test !CR._strata_major(
        Dl, CR.Serial(), Recurrence([0.5]), true, nothing, h, nothing, 1, 2
    )
    # A device array is not indexed element by element.
    @test !CR._strata_major(
        Float64, CR.Serial(), Recurrence([0.5]), true, nothing, JLArray(h),
        nothing, 1, 2
    )
    # A view with offset axes takes the general run, which checks its bounds.
    ho = view([1.0 2 3; 4 5 6], :, Base.IdentityUnitRange(2:3))
    @test Base.has_offset_axes(ho)
    @test !CR._strata_major(
        Float64, CR.Serial(), Recurrence([0.5, 0.2]), 0.9, nothing, ho,
        nothing, 2, 2
    )
    @test_throws BoundsError Recurrence([0.5, 0.2])(0.9; history = ho, stop = 4)
    rc = Recurrence([0.5]; coupling = [0.9 0.1; 0.2 0.8])
    @test !CR._strata_major(
        Float64, CR.Serial(), rc, true, nothing, h, nothing, 1, 2
    )
    # A call on dual numbers matches the plain values of the run.
    r = Recurrence([0.6, 0.3])
    A = [0.1 * (k + t) for k in 1:3, t in 1:7]
    hs = [1.0 2.0; 3.0 4.0; 5.0 6.0]
    yd = r(; history = hs, add = ForwardDiff.Dual.(A, 1.0))
    @test ForwardDiff.value.(yd) == r(; history = hs, add = A)
    # The strata-major run allocates less than the general run, which also
    # allocates a time-major buffer and a transposed output.
    r1 = Recurrence([0.7])
    lvl = reshape(collect(range(-1.0, 1.0; length = 11)), :, 1)
    Z = [0.01 * sin(k + 2t) for k in 1:11, t in 1:31]
    args = (CR._run_args(r1, true, lvl, nothing, Z, 1)..., 31)
    r1(; history = lvl, add = Z)
    general(r1, args...)
    @test @allocated(r1(; history = lvl, add = Z)) <
        @allocated(general(r1, args...))
    @test @allocated(CR._primal(r1, args...)) <= sizeof(Float64) * 11 * 32 + 512
end

@testitem "Recurrence: a single series reads a host kernel oldest first without copying it" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    g = [0.5, 0.3, 0.2]
    k = CR._run_kernel(Float64, g, [1.0, 2.0], 1)
    @test k == [0.2, 0.3, 0.5]
    @test parent(k) === g
    # Strata keep the reversed copy, which their interleaved loop reads.
    ks = CR._run_kernel(Float64, g, ones(2, 2), 2)
    @test ks == [0.2, 0.3, 0.5]
    @test ks isa Vector{Float64}
    # A kernel that is not a host `Vector` keeps the copy too.
    kv = CR._run_kernel(Float64, view(g, :), [1.0, 2.0], 1)
    @test kv == [0.2, 0.3, 0.5]
    @test kv isa Vector{Float64}
    # Through the view and through the copy the run gives the same series,
    # and the view saves the copy's allocation.
    gain = [1.1 + 0.1 * sin(t) for t in 1:12]
    r = Recurrence(g)
    rc = Recurrence(view(g, :))
    @test r(gain; history = [1.0, 2.0]) == rc(gain; history = [1.0, 2.0])
    r(gain; history = [1.0, 2.0])
    rc(gain; history = [1.0, 2.0])
    @test @allocated(r(gain; history = [1.0, 2.0])) <
        @allocated(rc(gain; history = [1.0, 2.0]))
    # A one-lag kernel, as a vector or a view, runs as a scan, which reads
    # the kernel without a copy either way.
    r = Recurrence([0.7])
    rc = Recurrence(view([0.7], :))
    @test r(gain; history = [1.0, 2.0]) == rc(gain; history = [1.0, 2.0])
    r(gain; history = [1.0, 2.0])
    rc(gain; history = [1.0, 2.0])
    @test @allocated(r(gain; history = [1.0, 2.0])) <=
        @allocated(rc(gain; history = [1.0, 2.0]))
    @test @allocated(rc(gain; history = [1.0, 2.0])) <=
        @allocated(r(gain; history = [1.0, 2.0]))
end

@testitem "Recurrence: a one-lag scan against the buffer run" begin
    using ComposableRecurrences, LinearAlgebra
    CR = ComposableRecurrences
    # A second lag of zero keeps the buffer run with the same values.
    buffer(k, C) = Recurrence([k, 0.0]; coupling = C)
    T = 9
    γ = collect(range(0.8, 1.2; length = T))
    G = reshape(collect(1.0:27.0), 3, T) ./ 20
    inputs = (
        (1.0, collect(0.1:0.1:0.9), [0.3]),
        (γ, sin.(1:T), [0.1, 0.3]),
        (0.9, nothing, [0.5]),
        (true, cos.(1:T), [0.2]),
        (1.1, sin.(1:T), Float64[]),
        (G, cos.((1:3) .+ (1:T)'), [0.1 0.2; 0.3 0.4; 0.5 0.6]),
        (γ, 0.2, reshape([0.4, -0.2], 2, 1)),
        (1.0, sin.((1:2) .* (1:T)'), zeros(2, 0)),
    )
    for (k, C) in ((1.0, I), (0.7, I), (0.7, 2.0I)), (g, a, h) in inputs
        r = Recurrence([k]; coupling = C)
        y = r(g; history = h, add = a, stop = T)
        ref = buffer(k, C)(g; history = h, add = a, stop = T)
        @test y ≈ ref
        @test typeof(y) == typeof(ref)
        @test CR.NoAdjoint(r)(g; history = h, add = a, stop = T) ≈ ref
    end
    # A later start reads the inputs at absolute time, and a resumed call
    # continues the scan.
    r = Recurrence([0.8])
    a = sin.(1:T)
    @test r(γ; history = [0.4], add = a, start = 4) ≈
        buffer(0.8, I)(γ; history = [0.4], add = a, start = 4)
    fit = r(γ; history = [0.4], add = a, stop = 5, record = CR.Resume())
    @test vcat(fit.y, r(γ; state = fit.state, add = a)) ≈
        r(γ; history = [0.4], add = a)
    # A view history, as a sampled vector reaches it.
    θ = [0.1, 0.2, 0.3]
    @test r(1.0; history = view(θ, 2:2), add = a) ≈
        r(1.0; history = [0.2], add = a)
    # The return type infers.
    @test (@inferred r(1.0; history = [0.1], add = a)) isa Vector{Float64}
    y = @inferred r(1.0; history = ones(2, 1), add = ones(2, T))
    @test y isa Matrix{Float64}
    # One stratum, as a vector or a one-row matrix, takes the scan; several
    # strata take the buffer run.
    scans(h) = CR._scans(Val(false), Val(false), r, (1.0, nothing, h, nothing))
    @test scans([0.1])
    @test scans(ones(1, 1))
    @test !scans(ones(2, 1))
end

@testitem "Recurrence: the one-lag scan's errors match the buffer run's" begin
    using ComposableRecurrences
    error_type(f) = try
        f()
        nothing
    catch e
        typeof(e)
    end
    calls = (
        r -> r(1.0; history = [0.1]),
        r -> r(ones(3, 5); history = ones(2, 1)),
        r -> r(1.0; history = [0.1], add = ones(4), stop = 6),
        r -> r(1.0; history = [0.1], add = ones(4), start = 0),
    )
    for call in calls
        E = error_type(() -> call(Recurrence([1.0, 0.0])))
        @test E !== nothing
        @test error_type(() -> call(Recurrence([1.0]))) === E
    end
    # A kernel with no lags is not a scan: it takes the buffer run, which
    # returns zeros.
    @test Recurrence(Float64[])(1.0; history = [0.1], stop = 3) == zeros(3)
end

@testitem "Recurrence: the one-lag scan's pullback against a Jacobian" begin
    using ComposableRecurrences, ForwardDiff, LinearAlgebra
    CR = ComposableRecurrences
    T = 7
    w = cos.(1:(3 * T))
    # Kernel, coupling scale, gain, seed and add input, through the rule's
    # pullback against ForwardDiff of the buffer run, with and without the
    # history joined in front.
    function args(θ, S)
        k, λ, n = θ[1], θ[2], S * T
        g, h, a = θ[3:(2 + n)], θ[(3 + n):(2 + n + S)], θ[(3 + n + S):end]
        S == 1 && return k, λ, g, h, a
        return k, λ, reshape(g, S, T), reshape(h, S, 1), reshape(a, S, T)
    end
    for S in (1, 2), joined in (false, true)
        n = S * T
        θ = vcat(0.8, 1.2, 1 .+ 0.1 .* sin.(1:n), 0.3 .* (1:S), cos.(1:n))
        loss(y) = sum(w[1:length(y)] .* vec(y))
        function ref(θ)
            k, λ, g, h, a = args(θ, S)
            r = CR.NoAdjoint(Recurrence([k, 0.0]; coupling = λ * I))
            return loss(r(g; history = h, add = a, include_history = joined))
        end
        k, λ, g, h, a = args(θ, S)
        op = CR._Scan([k], λ * I)
        o = joined ? size(h, ndims(h)) : 0
        y, cache = CR._run_forward(op, g, a, h, 1, T, o)
        @test size(y, ndims(y)) == T + o
        ȳ = reshape(w[1:length(y)], size(y))
        grads = (;
            y = ȳ, piece = (; kernel = [0.0], coupling = (; λ = Ref(0.0))),
            args = (zero(g), zero(a), zero(h), nothing, nothing, nothing),
        )
        CR.pullback!(grads, op, CR.Run(), cache)
        J = ForwardDiff.gradient(ref, θ)
        @test grads.piece.kernel[1] ≈ J[1]
        @test grads.piece.coupling.λ[] ≈ J[2]
        @test vec(grads.args[1]) ≈ J[3:(2 + n)]
        @test vec(grads.args[3]) ≈ J[(3 + n):(2 + n + S)]
        @test vec(grads.args[2]) ≈ J[(3 + n + S):end]
    end
    # A scalar gain and add input take the sums of their slots.
    op = CR._Scan([0.9], 1.0I)
    h = [0.4]
    y, cache = CR._run_forward(op, 1.1, 0.3, h, 1, T, 0)
    grads = (;
        y = ones(T), piece = (; kernel = nothing, coupling = nothing),
        args = (Ref(0.0), Ref(0.0), zero(h), nothing, nothing, nothing),
    )
    CR.pullback!(grads, op, CR.Run(), cache)
    r = CR.NoAdjoint(Recurrence([0.9, 0.0]))
    f(x) = sum(r(x[1]; history = x[2:2], add = x[3], stop = T))
    J = ForwardDiff.gradient(f, [1.1, 0.4, 0.3])
    @test grads.args[1][] ≈ J[1]
    @test grads.args[3][1] ≈ J[2]
    @test grads.args[2][] ≈ J[3]
end

@testitem "Recurrence: include_history joins the history to the output" begin
    using ComposableRecurrences, LinearAlgebra
    CR = ComposableRecurrences
    T = 8
    R = [1.0 + 0.1 * sin(t) for t in 1:T]
    RS = [1.0 + 0.1 * sin(k + t) for k in 1:2, t in 1:T]
    pool = CR.Depletion(50.0)
    # The buffer run and the scan, a series and strata, a view history.
    θ = [0.4, 0.2, 0.3, 0.1]
    cases = (
        (Recurrence([0.6, 0.3]), R, [0.2, 0.4]),
        (Recurrence([0.6, 0.3]; modifiers = (pool,)), R, view(θ, 1:2)),
        (Recurrence([0.9]), R, [0.5]),
        (Recurrence([0.9]), R, view(θ, 2:4)),
        (Recurrence([0.6, 0.3]), RS, [0.2 0.4; 0.1 0.3]),
        (Recurrence([0.9]), RS, reshape(view(θ, 1:4), 2, 2)),
        (Recurrence([0.9]), R, Float64[]),
    )
    for (r, gain, h) in cases
        y = r(gain; history = h)
        yh = r(gain; history = h, include_history = true)
        @test yh == cat(h, y; dims = ndims(y))
        @test typeof(yh) == typeof(y)
        @test CR.NoAdjoint(r)(gain; history = h, include_history = true) ≈ yh
        # It infers, as the flag does not change the return type.
        @test (@inferred r(gain; history = h, include_history = true)) isa
            typeof(y)
    end
    # A traced and stated call: the pressure and the trace take zero
    # columns over the history, and the state is unchanged.
    r = Recurrence([0.6, 0.3]; modifiers = (pool,))
    h = [0.2, 0.4]
    rec = (CR.Resume(), CR.Pressure(), CR.Trace())
    out = r(R; history = h, record = rec)
    j = r(R; history = h, record = rec, include_history = true)
    @test j.y == vcat(h, out.y)
    @test j.state.history == out.state.history
    @test j.state.t == out.state.t
    for (a, b) in zip(j.trace, out.trace)
        @test a == hcat(zeros(size(b, 1), 2), b)
    end
    @test j.pressure == vcat(zeros(2), out.pressure)
    # The pressure alone takes zeros over the history too.
    jp = r(R; history = h, record = CR.Pressure(), include_history = true)
    @test jp.pressure == j.pressure
    # No times joins to an empty output, and a history whose strata differ
    # from the output's is refused.
    empty = Recurrence([0.9])(
        ones(2, 0); history = zeros(2, 0), include_history = true, stop = 0
    )
    @test size(empty) == (2, 0)
    @test_throws DimensionMismatch CR._join_history(ones(3, 2), ones(2, 4))
    # A later start joins the history as given, and no history joins
    # nothing.
    @test r(R; history = h, start = 3, include_history = true) ==
        vcat(h, r(R; history = h, start = 3))
    for q in (r, Recurrence([0.9]))
        @test q(R; add = 1.0, include_history = true) == q(R; add = 1.0)
    end
    # A resumed call has no seed to join.
    @test_throws ArgumentError r(R; state = out.state, include_history = true)
    # A stated call without a trace joins the history to `y` alone.
    s = r(R; history = h, record = CR.Resume(), include_history = true)
    @test s.y == vcat(h, out.y)
    @test s.state.history == out.state.history
    # Arrays other than `Array`, such as tracked or traced ones, are joined
    # and padded with `cat`.
    v = view([3.0, 4.0, 5.0], 2:3)
    @test CR._join_history([1.0, 2.0], v) == [1.0, 2.0, 4.0, 5.0]
    M = view([1.0 2.0; 3.0 4.0], :, 1:2)
    @test CR._join_history(zeros(2, 1), M) == [0.0 1.0 2.0; 0.0 3.0 4.0]
    @test CR._pad_front(v, 2) == [0.0, 0.0, 4.0, 5.0]
    @test CR._pad_front(M, 1) == [0.0 1.0 2.0; 0.0 3.0 4.0]
end

@testitem "Recurrence: a reverse row copies by index or by view alike" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    H = reshape(collect(1.0:12.0), 4, 3)
    v = zeros(3)
    CR._copy_row!(v, H, 2)
    @test v == H[2, :]
    w = zeros(3)
    CR._copy_row!(w, view(H, :, :), 3)
    @test w == H[3, :]
    @test_throws DimensionMismatch CR._copy_row!(zeros(2), H, 1)
    @test_throws BoundsError CR._copy_row!(zeros(3), H, 5)
end

@testitem "Recurrence: a one-lag kernel, a gain and a convolution give one series" begin
    using ComposableRecurrences
    x = abs.(sin.(1:30))
    keep = 0.85
    kept = Recurrence([keep])(; history = [0.0], add = x)
    @test kept ≈ Convolution(keep .^ (0:29))(x)
    # A weight that varies over time, as the kernel or as the gain.
    φ = collect(range(0.95, 0.5; length = 30))
    by_kernel = Recurrence(TimeVarying(reshape(φ, 1, :)))(;
        history = [0.0], add = x
    )
    @test by_kernel ≈ Recurrence([1.0])(φ; history = [0.0], add = x)
end

@testitem "Recurrence: lags summed over all strata match the definition" setup = [Reference] begin
    using ComposableRecurrences, LinearAlgebra
    CR = ComposableRecurrences
    S0 = CR._LANE_STRATA
    # Every remainder of the sums' four lags at a time, about the fewest
    # strata, with histories shorter and longer than the kernel.
    for Tp in (Float64, Float32), L in 4:9, S in (S0 - 1, S0, S0 + 1),
            n in (L - 2, L, L + 3), ck in 1:3
        T = 6
        g = Tp[0.1 + abs(sin(i)) / L for i in 1:L]
        h = Tp[cos(k + 3i) for k in 1:S, i in 1:n]
        R = Tp[1 + 0.3 * sin(k * t) for k in 1:S, t in 1:T]
        A = Tp[0.1 * cos(k + t) for k in 1:S, t in 1:T]
        d = ck == 1 ? ones(Tp, S) : ck == 2 ? fill(Tp(0.9), S) :
            Tp[0.8 + 0.1 * sin(k) for k in 1:S]
        C = (I, Tp(0.9) * I, Diagonal(d))[ck]
        r = Recurrence(g; coupling = C)
        @test CR._strata_major(Tp, CR.Serial(), r, R, A, h, nothing, L, S) ==
            (S >= S0)
        # Values before the history are zero.
        full = zeros(Tp, S, L)
        m = min(n, L)
        full[:, (L - m + 1):L] .= h[:, (n - m + 1):n]
        want = naive_recurrence(
            (t, a, b, i) -> a == b ? d[a] * g[i] : zero(Tp), full, T;
            gain = (a, t) -> R[a, t], add = (a, t) -> A[a, t]
        )
        got = r(R; history = h, add = A)
        @test eltype(got) === Tp
        @test got ≈ want rtol = 50 * eps(Tp)
    end
end

@testitem "Recurrence: the rule for lags summed over all strata matches ForwardDiff" setup = [AdjointCheck, AdjointModifiers] begin
    rng = Xoshiro(4)
    S0 = CR._LANE_STRATA
    for L in 4:8, S in (S0, S0 + 1), n in (L - 2, L + 1), ck in 1:2, mk in 1:4
        T = 5
        C = (0.9 * I, Diagonal(0.8 .+ 0.2 .* rand(rng, S)))[ck]
        N = PerStratum(50.0 .+ 10.0 .* rand(rng, S))
        # None, a written pullback, one that reads a scalar pool, and a
        # local derivative.
        ms = (
            (), (CR.Depletion(N),), (Hazard(40.0),), (PoolDepletion(N),),
        )[mk]
        r = Recurrence(rand(rng, L) ./ L; coupling = C, modifiers = ms)
        R, h = 0.8 .+ 0.4 .* rand(rng, S, T), 1.0 .+ rand(rng, S, n)
        @test CR._strata_major(
            Float64, CR.Serial(), r, R, nothing, h, nothing, L, S
        )
        args = recargs(R, nothing, h)
        @test pullback_matches(r, args...)
        # The pressure's own cotangent joins each step's. The last two
        # modifiers have no trace.
        mk <= 2 && @test pullback_matches(CR._WithTrace(r), args...)
        @test constant_kernel_matches(r, args...)
    end
end

@testitem "Recurrence: a run in two parts matches one with lags summed over all strata" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    # The two runs may add the lags in a different order, so they agree to
    # rounding and not exactly.
    L, S, T = 7, CR._LANE_STRATA, 12
    r = Recurrence([0.3 / i for i in 1:L])
    R = [1 + 0.3 * sin(k * t) for k in 1:S, t in 1:T]
    h = [2 + sin(k + 3i) for k in 1:S, i in 1:L]
    y = r(R; history = h)
    y1 = r(R; history = h, stop = 5)
    y2 = r(R; history = hcat(h, y1), start = 6, stop = T)
    @test hcat(y1, y2) ≈ y rtol = 1.0e-13
end

@testitem "Recurrence: one group of linked pools takes the lags summed over all strata" setup = [AdjointCheck] begin
    rng = Xoshiro(3)
    T = 9
    # One group that spans every stratum runs as a series. With more groups
    # the vector step runs, which does not sum the lags this way.
    for S in (CR._LANE_STRATA, CR._LANE_STRATA + 1), L in (4, 7), groups in 1:2
        flows = CR.Depletion(
            (CR.Flow(i => mod1(i + 1, S), 0.05 + 0.02i) for i in 1:S)...;
            pools = ntuple(i -> Symbol(:P, i), S)
        )
        n = S * groups
        r = Recurrence(
            rand(rng, L) ./ L; coupling = 0.9I, modifiers = (flows,)
        )
        R, h = 0.8 .+ 0.4 .* rand(rng, n, T), 1 .+ rand(rng, n, L)
        @test CR._strata_major(
            Float64, CR.Serial(), r, R, nothing, h, nothing, L, n
        ) == (groups == 1)
        # Dual numbers take the other loop, so their values check this one's.
        args = recargs(R, nothing, h)
        dual = r(ForwardDiff.Dual.(R, 1.0); history = h)
        @test r(R; history = h) ≈ ForwardDiff.value.(dual) rtol = 1.0e-13
        @test pullback_matches(r, args...)
        @test pullback_matches(CR._WithTrace(r), args...)
    end
end

@testitem "Recurrence and Convolution: a stop before the start says where inputs begin" begin
    using ComposableRecurrences
    late = "stop (14) is before start (61); inputs are read from time 1"
    x = ones(14)
    @test_throws late Recurrence([0.5])(x; history = [1.0], start = 61)
    @test_throws late Convolution([0.5])(x; start = 61)
end
