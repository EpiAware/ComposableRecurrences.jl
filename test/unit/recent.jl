# `Recent`: a modifier parameter read from the recurrence's own outputs.
# Values against naive loops and against the same run with the source
# replaced by the series it read; gradients through the outputs against
# ForwardDiff.

@testmodule RecentSpill begin
    using ComposableRecurrences
    const CR = ComposableRecurrences
    # A share `ε` of each stratum's value moves to the others through `K`:
    # a vector step whose parameter `ε` may read the outputs.
    struct Spill{K, E}
        K::K
        ε::E
    end
    CR.forward!(::Spill, ::CR.Init, s, history) = (
        fill!(s, zero(eltype(s))); nothing
    )
    CR.pullback!(grads, ::Spill, ::CR.Init, s, history) = nothing
    function CR.forward!(m::Spill, ::CR.Step, v, s, t)
        u = copy(v)
        for p in eachindex(v)
            acc = (1 - CR.param(m.ε, p, t)) * u[p]
            for q in eachindex(u)
                q == p || (acc += CR.param(m.ε, q, t) * m.K[p, q] * u[q])
            end
            v[p] = acc
        end
        return nothing
    end
    # `ū_q = (1 − ε_q) v̄_q + ε_q c_q`, `ε̄_q += u_q (c_q − v̄_q)` and
    # `K̄[p, q] += ε_q u_q v̄_p`, with `c_q = Σ_{p ≠ q} K[p, q] v̄_p`.
    function CR.pullback!(grads, m::Spill, ::CR.Step, v, s, t)
        v̄′ = copy(grads.v)
        ε̄, K̄ = CR.cotangent(grads.piece, :ε), CR.cotangent(grads.piece, :K)
        for q in eachindex(v)
            c = zero(eltype(v̄′))
            for p in eachindex(v)
                p == q && continue
                c += m.K[p, q] * v̄′[p]
                CR.add_cotangent!(K̄, CR.param(m.ε, q, t) * v[q] * v̄′[p], p, q)
            end
            εq = CR.param(m.ε, q, t)
            CR.add_param!(ε̄, m.ε, v[q] * (c - v̄′[q]), q, t)
            grads.v[q] = (1 - εq) * v̄′[q] + εq * c
        end
        return nothing
    end
end

@testitem "Recent: construction, depth and errors" begin
    using ComposableRecurrences
    using ComposableRecurrences: Derived, Recent
    const CR = ComposableRecurrences
    @test Recent(3).w == [true, true, true]
    # `Recent(n)` holds its ones as their count, plain data with no array,
    # and its type does not depend on `n`.
    @test eltype(Recent(3).w) === Bool
    @test isbits(Recent(3).w)
    n = Ref(4)
    @test (@inferred Recent(n[])).w == trues(4)
    @test_throws BoundsError Recent(3).w[4]
    @test Recent([0.5, 0.2]).w == [0.5, 0.2]
    @test CR.depth(Recent(7)) == 7
    @test CR.depth(CR.Transform(*, Derived(exp, -0.1 * Recent(9)))) == 9
    # A nested operator keeps its own buffer.
    inner = Recurrence([0.5]; modifiers = (CR.Transform(+, Recent(12)),))
    @test CR.depth(inner) == 0
    @test CR.depth((inner, Recent(3))) == 3
    @test_throws "n >= 1" Recent(0)
    @test_throws "at least one weight" Recent(Float64[])
    # Weights of any real type are kept as given; others are refused.
    @test Recent([1, 2]).w == [1, 2]
    @test Recent(Float32[0.5]).w isa Vector{Float32}
    @test Recent(view([0.5, 0.2, 0.1], 1:2)).w == [0.5, 0.2]
    @test_throws ArgumentError Recent(["a"])
    @test_throws ArgumentError Recent(Any[0.5])
    @test_throws "weights are real numbers" Recent([1.0 + 2.0im])
    @test_throws MethodError Recent(0.5)
    err = try
        CR.param(Recent(2), 1, 1)
    catch e
        e
    end
    @test err isa ArgumentError
    @test occursin("inside a Recurrence", err.msg)
    @test_throws "does not vary over time" CR.Depletion(
        100.0; pools = (S = Recent(2),)
    )
end

@testitem "Recent: arithmetic builds Derived" begin
    using ComposableRecurrences
    using ComposableRecurrences: Derived, Recent
    x = Recent(3)
    for y in (2.0 * x, x * 2.0, x + 1.0, 1.0 - x, x / 4.0, x^2, -x, x + x)
        @test y isa Derived
    end
    @test (0.5 * Derived(identity, 2.0) + x) isa Derived
    @test (x + Derived(identity, 2.0)) isa Derived
    @test (x * PerStratum([1.0, 2.0])) isa Derived
    @test (TimeVarying([1.0, 2.0]) * x) isa Derived
end

@testitem "Recent: behaviour feedback against a naive loop" begin
    using ComposableRecurrences: Derived, Recent
    using ComposableRecurrences, Random
    const CR = ComposableRecurrences
    rng = Xoshiro(21)
    S, L, T, W = 3, 3, 15, 7
    g = rand(rng, L) ./ 2
    h = rand(rng, S, W + 2)
    R = 1.0 .+ rand(rng, S, T)
    κ = 0.05
    w = rand(rng, W)
    naive = function (src)
        y = hcat(h, zeros(S, T))
        m = size(h, 2)
        for t in 1:T, k in 1:S
            i = m + t
            p = sum(g[l] * y[k, i - l] for l in 1:L)
            u = sum(src[l] * y[k, i - l] for l in eachindex(src))
            y[k, i] = R[k, t] * p * exp(-κ * u)
        end
        return y[:, (m + 1):end]
    end
    for src in (ones(W), w)
        x = src == ones(W) ? Recent(W) : Recent(src)
        β = Derived(exp, -κ * x)
        r = Recurrence(g; modifiers = (CR.Transform(*, β),))
        @test r(R; history = h) ≈ naive(src)
        # A single series.
        @test Recurrence(g; modifiers = (CR.Transform(*, β),))(
            R[1, :]; history = h[1, :]
        ) ≈ vec(naive(src)[1, :])
    end
    # A history shorter than the window reads zeros before it.
    r = Recurrence(
        g; modifiers = (CR.Transform(*, Derived(exp, -κ * Recent(W))),)
    )
    h2 = h[:, (end - 1):end]
    y = hcat(zeros(S, W - 2), h2, zeros(S, T))
    for t in 1:T, k in 1:S
        i = W + t
        p = sum(g[l] * y[k, i - l] for l in 1:L)
        y[k, i] = R[k, t] * p * exp(-κ * sum(y[k, (i - W):(i - 1)]))
    end
    @test r(R; history = h2) ≈ y[:, (W + 1):end]
end

@testitem "Recent: any modifier parameter reads the outputs it would see" setup = [RecentSpill] begin
    using ComposableRecurrences: Derived, Recent
    using ComposableRecurrences, LinearAlgebra, Random
    const CR = ComposableRecurrences
    rng = Xoshiro(22)
    S, L, T, W = 2, 3, 12, 5
    g = rand(rng, L)
    K = [0.8 0.2; 0.3 0.7]
    h = 5 .* rand(rng, S, W)
    R = 1.0 .+ rand(rng, S, T)
    # The source's value at each time, from the outputs `y` of a run.
    function read_back(f, y, w)
        Y = hcat(h, y)
        return [
            f(sum(w[l] * Y[k, W + t - l] for l in eachindex(w))) for k in 1:S,
                t in 1:T
        ]
    end
    cases = (
        # Ring vaccination: removals scale with recent cases.
        (
            u -> CR.Depletion(
                PerStratum([200.0, 300.0]), CR.Hazard(),
                CR.Flow(:S => 0, u; form = CR.Truncate())
            ),
            x -> 0.3 * x, u -> 0.3 * u,
        ),
        (u -> CR.Transform(+, u), x -> -0.05 * x, u -> -0.05 * u),
        (u -> CR.Transform(clamp, 0.0, u), x -> 2.0 + x, u -> 2.0 + u),
        (
            u -> RecentSpill.Spill(K, u), x -> Derived(tanh, 0.01 * x),
            u -> tanh(0.01 * u),
        ),
        # Movement whose intensity reads the outputs.
        (
            u -> CR.Redistribute(K, u), x -> Derived(tanh, 0.01 * x),
            u -> tanh(0.01 * u),
        ),
    )
    for (build, src, f) in cases, C in (I, K)
        w = rand(rng, W)
        r = Recurrence(g; coupling = C, modifiers = (build(src(Recent(w))),))
        y = r(R; history = h)
        u = TimeVarying(PerStratum(read_back(f, y, w)))
        ref = Recurrence(g; coupling = C, modifiers = (build(u),))(
            R; history = h
        )
        @test y ≈ ref
    end
end

@testitem "Recent: the state resumes with the deeper past" begin
    using ComposableRecurrences
    using ComposableRecurrences: Derived, Recent
    const CR = ComposableRecurrences
    g = [0.3, 0.4]
    r = Recurrence(
        g; modifiers = (CR.Transform(*, Derived(exp, -0.02 * Recent(6))),)
    )
    R = fill(1.4, 2, 12)
    h = ones(2, 6)
    y = r(R; history = h)
    y1, st = r(R; history = h, stop = 5, record = CR.Resume())
    @test size(st.history) == (2, 6)
    @test hcat(y1, r(R; state = st)) ≈ y
end

@testitem "Recent: reverse pass through the outputs" setup = [AdjointCheck, RecentSpill] begin
    using ComposableRecurrences: Derived, Recent
    using ComposableRecurrences, LinearAlgebra, Random
    rng = Xoshiro(23)
    S, L, T, W = 2, 3, 10, 5
    g = rand(rng, L) ./ 2
    K = [0.8 0.2; 0.3 0.7]
    h = rand(rng, S, W)
    R = 1.0 .+ rand(rng, S, T)
    w = rand(rng, W)
    mods = (
        (CR.Transform(*, Derived(exp, -0.05 * Recent(w))),),
        (CR.Transform(*, Derived(exp, -0.05 * Recent(W))),),
        (
            CR.Depletion(
                PerStratum([50.0, 80.0]), CR.Hazard(),
                CR.Flow(:S => 0, 0.2 * Recent(w); form = CR.Truncate())
            ),
        ),
        (
            CR.Transform(+, -0.01 * Recent(w)),
            CR.Transform(clamp, 0.0, 10.0 - Recent(3)),
        ),
        (RecentSpill.Spill(K, Derived(tanh, 0.1 * Recent(w))),),
        (CR.Redistribute(K, Derived(tanh, 0.1 * Recent(w))),),
    )
    for ms in mods, C in (I, K)
        r = Recurrence(g; coupling = C, modifiers = ms)
        @test CR.uses_adjoint(r, CR.Run())
        @test pullback_matches(r, recargs(R, nothing, h)...)
        @test pullback_matches(CR._WithState(r), recargs(R, nothing, h)...)
    end
end

@testitem "Recent: a pure step reads recent outputs and takes the rule" begin
    using ComposableRecurrences
    using ComposableRecurrences: Derived, Recent
    const CR = ComposableRecurrences
    struct Scale{U}
        u::U
    end
    CR.step(::Scale, θ, v, s) = (v * θ.u, s)
    CR.init(::Scale, θ, history) = 0
    r = Recurrence(
        [0.5, 0.3]; modifiers = (Scale(Derived(exp, -0.1 * Recent(4))),)
    )
    @test CR.uses_adjoint(r, CR.Run())
    r0 = Recurrence([0.5, 0.3]; modifiers = (Scale(1.0),))
    @test CR.uses_adjoint(r0, CR.Run())
    y = r(fill(1.5, 6); history = ones(4))
    @test y ≈ Recurrence(
        [0.5, 0.3]; modifiers = (
            CR.Transform(*, Derived(exp, -0.1 * Recent(4))),
        )
    )(fill(1.5, 6); history = ones(4))
end

@testitem "Depletion: Derived removals are removed" begin
    using ComposableRecurrences
    using ComposableRecurrences: Derived
    const CR = ComposableRecurrences
    removal(u) = CR.Flow(:S => 0, u; form = CR.Truncate())
    r(u) = Recurrence(
        [0.5, 0.4]; modifiers = (CR.Depletion(100.0, CR.Hazard(), removal(u)),)
    )
    R = fill(1.5, 10)
    @test r(Derived(identity, 2.0))(R; history = ones(2)) ≈ r(2.0)(
        R; history = ones(2)
    )
    @test !(r(2.0)(R; history = ones(2)) ≈ r(0.0)(R; history = ones(2)))
    # Every parameter form takes the removal path.
    u = collect(range(0.5, 3.0; length = 10))
    @test r(2.0 * Derived(identity, TimeVarying(u)))(R; history = ones(2)) ≈
        r(TimeVarying(2.0 .* u))(R; history = ones(2))
    h = ones(2, 2)
    R2 = fill(1.5, 2, 10)
    rs(u) = Recurrence(
        [0.5, 0.4];
        modifiers = (
            CR.Depletion(PerStratum([80.0, 120.0]), CR.Hazard(), removal(u)),
        )
    )
    @test rs(Derived(sqrt, PerStratum([4.0, 9.0])))(R2; history = h) ≈
        rs(PerStratum([2.0, 3.0]))(R2; history = h)
end

@testitem "Recent: unbound reverse, rebinding and plain fields" begin
    using ComposableRecurrences
    using ComposableRecurrences: Recent
    const CR = ComposableRecurrences
    @test_throws "inside a Recurrence" CR.add_param!(
        nothing, Recent(2), 1.0, 1, 1
    )
    b = CR._bind(Recent(2), zeros(4, 1), nothing, 1)
    @test CR._bind(b, ones(4, 1), nothing, 2).H == ones(4, 1)
    @test !CR._reads_outputs((Float64, Base))
    @test CR._float_param(Recent(2)) isa Recent
    @test CR.depth(CR.Depletion(Recent(3))) == 3
    # A function is a leaf, as for `depth`: a closure's captured values are
    # not bound.
    f = let x = Recent(2)
        v -> v + 0 * length(x.w)
    end
    @test !CR._reads_outputs(f)
    @test CR.depth(f) == 0
end

@testitem "Recent: Init reads at the start; a read before the window is an error" begin
    using ComposableRecurrences
    using ComposableRecurrences: Recent
    using ForwardDiff: Dual
    const CR = ComposableRecurrences
    # Depletion's Init reads N at the call's start, inside the window: its
    # default pool is the population read there, from a later start too.
    N = 100.0 + Recent(3)
    function run(; kw...)
        r = Recurrence([0.5, 0.3]; modifiers = (CR.Depletion(N; kw...),))
        return r(fill(1.2, 8); history = [1.0, 2.0, 3.0, 4.0], start = 5)
    end
    @test run() ≈ run(pools = (S = 109.0,))
    # For strata of floats and of dual numbers with a history deeper than
    # the window.
    NS = PerStratum([100.0, 90.0]) + Recent(3)
    r = Recurrence([0.5, 0.3]; modifiers = (CR.Depletion(NS),))
    pool0 = (S = PerStratum([103.0, 93.0]),)
    r0 = Recurrence([0.5, 0.3]; modifiers = (CR.Depletion(NS; pools = pool0),))
    for x in (identity, v -> Dual{Nothing}.(v, 1.0))
        @test r(x(fill(1.2, 2, 10)); history = x(ones(2, 5)), start = 2) ≈
            r0(x(fill(1.2, 2, 10)); history = x(ones(2, 5)), start = 2)
    end
    # Inside a kernel the message cannot be built, so it is a constant.
    @test_throws ArgumentError(CR._RECENT_BEFORE_WINDOW) CR._before_window(
        CR._InKernel(), nothing, 1
    )
end

@testitem "Recent: an Init that reads the outputs sends its cotangent to the history" setup = [AdjointCheck] begin
    using ComposableRecurrences: Recent
    using ComposableRecurrences, LinearAlgebra, Random
    rng = Xoshiro(24)
    S, L, T = 2, 3, 8
    g = rand(rng, L) ./ 2
    K = [0.8 0.2; 0.3 0.7]
    h = 5 .+ rand(rng, S, 4)
    R = 1.0 .+ rand(rng, S, T)
    mods = (
        (CR.Depletion(100.0 + 10 * Recent(3)),),
        (
            CR.Depletion(
                100.0 + 10 * Recent(3), CR.Hazard(; weights = (S = 1, V = 0.3)),
                CR.Flow(
                    1 => 2, 0.1 * Recent(2); form = CR.Truncate()
                ); pools = (:S, :V)
            ),
        ),
    )
    for ms in mods, C in (I, K)
        r = Recurrence(g; coupling = C, modifiers = ms)
        @test pullback_matches(r, recargs(R, nothing, h)...)
    end
end

@testitem "Recent: binding infers" begin
    using ComposableRecurrences
    using ComposableRecurrences: Derived, Recent
    const CR = ComposableRecurrences
    H = zeros(10, 2)
    mods = (
        CR.Transform(*, Derived(exp, -0.05 * Recent(7))),
        CR.Depletion(
            PerStratum([1.0, 2.0]), CR.Hazard(),
            CR.Flow(:S => 0, 0.2 * Recent(3); form = CR.Truncate())
        ),
        CR.Transform((v, θ) -> v * θ.a, (; a = Recent(2))),
    )
    @test @inferred(CR._bind(mods, H, nothing, 1)) isa Tuple
    @test @inferred(CR._bind(mods, H, H, 1)) isa Tuple
    @test_throws "per group" CR.Allocate([[1], [2]], Recent(2))
    # A coupled source's cotangent slot holds no parameter, so a bound
    # modifier's float type still infers for the slots a step writes into.
    C = fill(0.5, 2, 2)
    m = CR.Transform(*, Derived(exp, -0.05 * Recent(7; coupling = C)))
    b = only(CR._bind((m,), H, H, 1))
    @test @inferred(CR.param_eltype(b)) === Float64
end

@testitem "Recent: a coupling against a naive loop" tags = [:threads] begin
    using ComposableRecurrences: Derived, Recent
    using ComposableRecurrences, LinearAlgebra, Random, SparseArrays
    const CR = ComposableRecurrences
    rng = Xoshiro(31)
    S, L, T, W = 3, 3, 12, 5
    g = rand(rng, L) ./ 2
    h = rand(rng, S, W)
    R = 1.0 .+ rand(rng, S, T)
    w = rand(rng, W)
    κ = 0.04
    naive = function (C)
        y = hcat(h, zeros(S, T))
        for t in 1:T, k in 1:S
            i = W + t
            p = sum(g[l] * y[k, i - l] for l in 1:L)
            u = sum(C[k, j] * w[l] * y[j, i - l] for j in 1:S, l in 1:W)
            y[k, i] = R[k, t] * p * exp(-κ * u)
        end
        return y[:, (W + 1):end]
    end
    for C in (
            rand(rng, S, S),
            ones(S, S),
            sparse([1.0 0.0 0.5; 0.0 1.0 0.0; 0.2 0.0 1.0]),
        )
        r = Recurrence(
            g; modifiers = (
                CR.Transform(*, Derived(exp, -κ * Recent(w; coupling = C))),
            )
        )
        @test r(R; history = h) ≈ naive(C)
        # Threaded, the strata no longer run on their own.
        @test CR._reads_across(r.modifiers)
        @test !CR._independent(I, g, r.modifiers, nothing, zeros(2, S))
        # Split into one task per stratum, so a stratum run on its own
        # would read the others' outputs before they are written.
        y = Base.ScopedValues.with(
            CR.EXECUTOR => CR.Threaded(; min_work = 0, ntasks = S)
        ) do
            r(R; history = h)
        end
        @test y ≈ naive(C)
    end
    @test !CR._reads_across((CR.Transform(*, Derived(exp, Recent(3))),))
    # The identity coupling reads each stratum's own outputs.
    rI = Recurrence(
        g; modifiers = (
            CR.Transform(
                *, Derived(exp, -κ * Recent(w; coupling = Matrix(1.0I, S, S)))
            ),
        )
    )
    r0 = Recurrence(
        g; modifiers = (CR.Transform(*, Derived(exp, -κ * Recent(w))),)
    )
    @test rI(R; history = h) ≈ r0(R; history = h)
end

@testitem "Recent: coupling errors name the value" begin
    using ComposableRecurrences
    using ComposableRecurrences: Recent
    const CR = ComposableRecurrences
    @test_throws "S × S matrix" Recent(3; coupling = 2.0)
    @test_throws "S × S matrix" Recent(3; coupling = fill("a", 2, 2))
    @test_throws "S × S matrix" Recent(3; coupling = ones(ComplexF64, 2, 2))
    @test Recent(3; coupling = ones(Int, 2, 2)).coupling == ones(2, 2)
    @test_throws MethodError Recent(3, ones(2, 2))
    # Errors describe a Recent by its sizes, not its contents.
    @test_throws "Recent(2 weights; coupling 40 × 40)" CR.Depletion(
        100.0; pools = (S = Recent(2; coupling = ones(40, 40)),)
    )
    r = Recurrence(
        [0.5]; modifiers = (CR.Transform(+, Recent(2; coupling = ones(3, 3))),)
    )
    @test_throws "expected 2 × 2" r(ones(2, 4); history = ones(2, 2))
end

@testitem "Recent: reverse pass through a coupling" setup = [AdjointCheck] begin
    using ComposableRecurrences: Derived, Recent
    using ComposableRecurrences, LinearAlgebra, Random, SparseArrays
    rng = Xoshiro(32)
    S, L, T, W = 3, 3, 9, 4
    g = rand(rng, L) ./ 2
    h = rand(rng, S, W)
    R = 1.0 .+ rand(rng, S, T)
    w = rand(rng, W)
    for C in (rand(rng, S, S), sparse([1.0 0.0 0.5; 0.0 1.0 0.0; 0.2 0.0 1.0]))
        mods = (
            (CR.Transform(*, Derived(exp, -0.05 * Recent(w; coupling = C))),),
            (
                CR.Depletion(
                    PerStratum([50.0, 80.0, 60.0]), CR.Hazard(),
                    CR.Flow(
                        :S => 0,
                        0.1 * Recent(W; coupling = C); form = CR.Truncate()
                    )
                ),
            ),
            # Init reads the population at the call's first time, the first
            # step's row.
            (CR.Depletion(100.0 + 5 * Recent(W; coupling = C)),),
        )
        for ms in mods
            r = Recurrence(g; modifiers = ms)
            @test pullback_matches(r, recargs(R, nothing, h)...)
            @test pullback_matches(CR._WithState(r), recargs(R, nothing, h)...)
        end
    end
end

@testitem "Recent: coupled Recent(n) reads share their windows" setup = [AdjointCheck] begin
    using ComposableRecurrences: Derived, Recent
    using ComposableRecurrences, Random
    rng = Xoshiro(33)
    S, L, T, W = 3, 3, 9, 2
    g = rand(rng, L) ./ 2
    h = rand(rng, S, W)
    R = 1.0 .+ rand(rng, S, T)
    C1, C2 = rand(rng, S, S), rand(rng, S, S)
    f(a, b, c, d) = exp(-0.05 * a - 0.02 * b + 0.01 * c - 0.01 * d)
    # Two reads of the last two outputs through different couplings, a third
    # with another window and a fourth with float weights, which keeps its own.
    last2(C) = Recent(W; coupling = C)
    β = Derived(
        f, last2(C1), last2(C2), Recent(3; coupling = C1),
        Recent([1.0, 1.0]; coupling = C2),
    )
    ms = (CR.Transform(*, β),)
    H = rand(rng, T + 3, S)
    reads = only(CR._bind(ms, H, nothing, 1)).θ.args
    @test reads[1].u === reads[2].u
    @test reads[3].u !== reads[1].u
    @test reads[4].u !== reads[1].u
    # The shared windows read what separate ones would.
    own = Derived(
        f, Recent([1.0, 1.0]; coupling = C1), Recent([1.0, 1.0]; coupling = C2),
        Recent([1.0, 1.0, 1.0]; coupling = C1), Recent(
            [1.0, 1.0]; coupling = C2
        ),
    )
    r = Recurrence(g; modifiers = ms)
    @test r(R; history = h) ≈ Recurrence(
        g; modifiers = (CR.Transform(*, own),)
    )(R; history = h)
    @test pullback_matches(r, recargs(R, nothing, h)...)
    @test pullback_matches(CR._WithState(r), recargs(R, nothing, h)...)
    flows = (
        CR.Depletion(
            PerStratum([50.0, 80.0, 60.0]), CR.Hazard(),
            CR.Flow(:S => 0, 0.1 * last2(C1); form = CR.Truncate()),
            CR.Flow(:S => 0, 0.05 * last2(C2); form = CR.Truncate()),
        ),
    )
    @test pullback_matches(
        Recurrence(g; modifiers = flows), recargs(R, nothing, h)...
    )
    # Init reads the shared windows at the first step's row, before any step
    # fills them, and a flow reads them again at each step.
    init = (
        CR.Depletion(
            100.0 + 5 * last2(C1), CR.Hazard(),
            CR.Flow(:S => 0, 0.1 * last2(C2); form = CR.Truncate()),
        ),
    )
    init_own = (
        CR.Depletion(
            100.0 + 5 * Recent([1.0, 1.0]; coupling = C1), CR.Hazard(),
            CR.Flow(
                :S => 0,
                0.1 * Recent([1.0, 1.0]; coupling = C2); form = CR.Truncate()
            ),
        ),
    )
    r = Recurrence(g; modifiers = init)
    @test r(R; history = h) ≈ Recurrence(g; modifiers = init_own)(
        R; history = h
    )
    @test pullback_matches(r, recargs(R, nothing, h)...)
end

@testitem "Recent: binding, rebinding and mirrors" begin
    using ComposableRecurrences
    using ComposableRecurrences: Recent
    const CR = ComposableRecurrences
    H, H2, H̄ = rand(10, 2), rand(10, 2), zeros(10, 2)
    # Binding a bound source moves it to the new buffer.
    b = CR._bind(CR._bind(Recent(2), H, nothing, 3), H2, H̄, 3)
    @test b.H === H2
    @test b.H̄ === H̄
    @test CR.param(b, 1, 4) ≈ H2[6, 1] + H2[5, 1]
    # Without a mirror, arguments that read the outputs still get one
    # `nothing` mirror each, so their cotangents reach the buffer.
    @test CR._arg_mirrors(nothing, (1.0, Recent(2))) === (nothing, nothing)
    @test CR._arg_mirrors(nothing, (1.0, 2.0)) === nothing
    θ = (; a = 1.0, b = CR._bind(Recent(2), H, H̄, 3))
    @test CR._arg_mirrors(nothing, θ) === (nothing, nothing)
end

@testitem "Recent: a coupled read back at a row other than the cached one" begin
    using ComposableRecurrences: Recent
    using ComposableRecurrences, Random
    const CR = ComposableRecurrences
    rng = Xoshiro(41)
    S, W, n = 3, 2, 8
    H, w, C = rand(rng, n, S), rand(rng, W), rand(rng, S, S)
    # Reads at the cached row `i = 5` and, without a refresh, at row 7.
    reads = ((1.5, 2, 5), (-0.7, 3, 7), (0.4, 1, 5))
    H̄e, w̄e, C̄e = zeros(n, S), zeros(W), zeros(S, S)
    for (v, k, i) in reads, j in 1:S, l in 1:W
        H̄e[i - l, j] += v * C[k, j] * w[l]
        w̄e[l] += v * C[k, j] * H[i - l, j]
        C̄e[k, j] += v * w[l] * H[i - l, j]
    end
    H̄, x̄ = zeros(n, S), (; w = zeros(W), coupling = zeros(S, S))
    b = CR._bind(Recent(w; coupling = C), H, H̄, 0)
    CR._refresh!((b,), 5)
    for (v, k, i) in reads
        CR.add_param!(x̄, b, v, k, i)
    end
    CR._flush!((b,))
    @test H̄ ≈ H̄e
    @test x̄.w ≈ w̄e
    @test x̄.coupling ≈ C̄e
end

@testitem "Recent: a coupled read allocates nothing per step" begin
    using ComposableRecurrences
    using ComposableRecurrences: Derived, Recent
    const CR = ComposableRecurrences
    # An integer coupling keeps the run's float type.
    βi = Derived(exp, -0.1f0 * Recent(2; coupling = [0 1; 1 0]))
    ri = Recurrence(Float32[0.3, 0.2]; modifiers = (CR.Transform(*, βi),))
    @test eltype(ri(ones(Float32, 2, 5); history = ones(Float32, 2, 2))) ==
        Float32
    C = [0.0 1.0; 0.5 0.0]
    β = Derived(exp, -0.1 * Recent(2; coupling = C))
    ms = (CR.Transform(*, β), CR.Transform(*, 0.9 + 0.01 * β))
    H, H̄ = rand(8, 2), zeros(8, 2)
    # The step's window fill and flush find the coupled reads from the type.
    b = CR._bind(ms, H, H̄, 0)
    @test length(@inferred(CR._coupled_reads(b))) == 2
    CR._refresh!(b, 5)
    CR._flush!(b)
    coverage = Base.JLOptions().code_coverage != 0
    @test @allocated(CR._refresh!(b, 5)) == 0 skip = coverage
    @test @allocated(CR._flush!(b)) == 0 skip = coverage
    # A run grows with its steps by what an uncoupled read's run grows by.
    function growth(m)
        r = Recurrence([0.3, 0.2]; modifiers = (CR.Transform(*, m),))
        f = T -> r(ones(2, T); history = ones(2, 2))
        f(10)
        f(110)
        return @allocated(f(110)) - @allocated(f(10))
    end
    @test growth(Derived(exp, -0.1 * Recent(2; coupling = C))) ==
        growth(Derived(exp, -0.1 * Recent(2)))
end
