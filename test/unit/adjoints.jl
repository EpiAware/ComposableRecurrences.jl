# Analytic adjoints called directly, with no AD backend: `pullback!` against
# a ForwardDiff gradient over every float leaf of the operator and its
# arguments. The backend rules in ext/ are tested in test/ad.

@testsnippet AdjointCheck begin
    using ComposableRecurrences: ComposableRecurrences as CR
    using ForwardDiff, LinearAlgebra, Random, SparseArrays
    # The mirrors and the rule's reverse pass against ForwardDiff
    # (`pullback_matches`), shared with the registry checks.
    include(joinpath(@__DIR__, "..", "registry", "rule.jl"))

    # With the kernel held constant (no kernel mirror), the argument
    # cotangents match those of the full pullback.
    function constant_kernel_matches(
            op, args...; rng = Xoshiro(2),
            constant = p -> merge(p, (; kernel = nothing))
        )
        xs = (op, args...)
        y, cache = CR._run_forward(xs...)
        ȳ = randlike(rng, y)
        full = zero_mirror(xs)
        CR._run_pullback!(
            (; piece = first(full), y = ȳ, args = Base.tail(full)), op, cache
        )
        part = zero_mirror(xs)
        piece = constant(first(part))
        _, cache = CR._run_forward(xs...)
        CR._run_pullback!((; piece, y = ȳ, args = Base.tail(part)), op, cache)
        return mirror_vec(Base.tail(part), args) ≈ mirror_vec(
            Base.tail(full), args
        )
    end
    # The positional arguments of `r(gain; history, add, start, stop)`.
    function recargs(gain, add, h; start = 1, states = nothing, stop = nothing)
        return (gain, add, h, states, start, stop)
    end
end

@testsnippet AdjointModifiers begin
    using ComposableRecurrences: ComposableRecurrences as CR
    using ForwardDiff

    # Floored depletion from a per-stratum pool that is also the initial
    # state: a pure step without a pullback, so the rule takes its local
    # derivative. A vector of pools is one per stratum.
    struct PoolDepletion{P}
        pop::P
        PoolDepletion(pop::P) where {P} = new{P}(pop)
        PoolDepletion(pop::AbstractVector) = PoolDepletion(PerStratum(pop))
    end
    CR.init(::PoolDepletion, θ, history) = θ.pop
    function CR.step(::PoolDepletion, θ, v, s)
        v′ = max(s / θ.pop, 1.0e-6) * v
        return v′, s - v′
    end

    # Hazard depletion with a scalar pool and a hand-written step pullback.
    struct Hazard{T}
        N::T
    end
    CR.init(::Hazard, θ, history) = θ.N
    function CR.step(::Hazard, θ, v, s)
        x = v / θ.N
        return -s * expm1(-x), s * exp(-x)
    end
    function CR.step_pullback(::Hazard, θ, v, s, v̄, s̄)
        x = v / θ.N
        e = exp(-x)
        x̄ = s * e * (v̄ - s̄)
        return x̄ / θ.N, -v̄ * expm1(-x) + s̄ * e, (; N = -x̄ * x / θ.N)
    end

    # Vector-level with a scalar parameter, and its pullback.
    struct Scale{A}
        a::A
    end
    function CR.forward!(m::Scale, ::CR.Step, v, s, t)
        v .*= m.a
        s .+= v
        return nothing
    end
    function CR.pullback!(grads, m::Scale, ::CR.Step, v, s, t)
        grads.v .+= grads.s
        CR.add_cotangent!(CR.cotangent(grads.piece, :a), sum(grads.v .* v))
        grads.v .*= m.a
        return nothing
    end

    # Vector-level, mapping each value through a function held in a field.
    # A closure that captures a float hides it from the local derivative.
    struct Mapped{F}
        f::F
    end
    function CR.forward!(m::Mapped, ::CR.Step, v, s, t)
        v .= m.f.(v)
        return nothing
    end
    halved = let c = 0.5
        x -> c * x
    end

    # Pointwise and time-varying: add `b[t]` (absolute time).
    struct Shift{B}
        b::B
        Shift(b::B) where {B} = new{B}(b)
        Shift(b::AbstractVector) = Shift(TimeVarying(b))
    end
    CR.step(::Shift, θ, v, s) = (v + θ.b, s)
    CR.init(::Shift, θ, history) = 0

    # Adds a tenth of each stratum's history total, set once by its `init`.
    struct HistoryTotal end
    CR.init(::HistoryTotal, θ, history) = sum(history)
    CR.step(::HistoryTotal, θ, v, s) = (v + 0.1 * s, s)

    # Pointwise, calling ForwardDiff itself: `v′ = d/dx (a x²) at v`.
    struct Slope{A}
        a::A
    end
    function CR.step(::Slope, θ, v, s)
        return ForwardDiff.derivative(x -> θ.a * x^2, v), s
    end
    CR.init(::Slope, θ, history) = 0

    # A coupling `q = β ⊙ (K p)`, and its pullback.
    struct Mix{M, V}
        K::M
        β::V
    end
    CR.forward!(C::Mix, ::CR.Pressure, q, p, t) = (
        q .= C.β .* (C.K * p); nothing
    )
    function CR.pullback!(grads, C::Mix, ::CR.Pressure, q, p, t)
        w = C.β .* grads.q
        K̄, β̄ = CR.cotangent(grads.piece, :K), CR.cotangent(grads.piece, :β)
        K̄ === nothing || (K̄ .+= w * transpose(p))
        β̄ === nothing || (β̄ .+= grads.q .* (C.K * p))
        grads.p .+= transpose(C.K) * w
        return nothing
    end
end

@testitem "Adjoint: Recurrence, single series" setup = [AdjointCheck] begin
    using ComposableRecurrences
    rng = Xoshiro(3)
    L, T = 4, 9
    r = Recurrence(rand(rng, L))
    R = 0.5 .+ rand(rng, T)
    @test pullback_matches(r, recargs(R, nothing, rand(rng, L))...)
    @test pullback_matches(r, recargs(0.8, randn(rng, T), rand(rng, L))...)
    @test pullback_matches(r, recargs(R, 0.3, rand(rng, L))...)
    # Shorter and longer histories, and a later start.
    @test pullback_matches(r, recargs(R, nothing, rand(rng, 2))...)
    @test pullback_matches(r, recargs(R, nothing, rand(rng, 7))...)
    @test pullback_matches(r, recargs(true, randn(rng, T), rand(rng, L))...)
    @test pullback_matches(r, recargs(R, nothing, rand(rng, L); start = 4)...)
end

@testitem "Adjoint: Recurrence, one stratum as a matrix" setup = [AdjointCheck] begin
    using ComposableRecurrences
    rng = Xoshiro(31)
    L, T = 4, 9
    R, h = 0.5 .+ rand(rng, 1, T), rand(rng, 1, L)
    # The run's one block holds one stratum, with and without a modifier.
    for ms in ((), (CR.Transform(*, 0.9),), (CR.Depletion(40.0),))
        r = Recurrence(rand(rng, L); modifiers = ms)
        @test pullback_matches(r, recargs(R, nothing, h)...)
        @test pullback_matches(r, recargs(0.8, randn(rng, 1, T), h)...)
    end
end

@testitem "Adjoint: Recurrence, single series through pointwise modifiers" setup = [AdjointCheck] begin
    using ComposableRecurrences
    using ComposableRecurrences: ComposableRecurrences as CR
    rng = Xoshiro(8)
    L, T = 3, 9
    # A fixed kernel, one given by change points and one with no lags, whose
    # runs each carry the last value; a gain with and without additions, and
    # later starts.
    kernels = (
        rand(rng, L) ./ 2,
        TimeVarying(
            [1 => rand(rng, L) ./ 2, 4 => rand(rng, L) ./ 2, 7 => rand(rng, 2)]
        ),
        Float64[],
    )
    modifiers = (
        (CR.Transform(clamp, 0.0, 2.0),),
        (CR.Depletion(50.0),),
        (CR.Depletion(50.0), CR.Transform(clamp, 0.0, 2.0)),
    )
    R = 0.8 .+ rand(rng, T)
    ϵ = rand(rng, T)
    # With no lags and no add input every value is 0, on `clamp`'s kink, where
    # the rule and the reference may take different one-sided slopes.
    for g in kernels, ms in modifiers, start in (1, 5, 8),
            add in (g isa Vector && isempty(g) ? (ϵ,) : (nothing, ϵ))
        r = Recurrence(g; modifiers = ms)
        h = 1 .+ rand(rng, L)
        @test pullback_matches(r, recargs(R, add, h; start)...)
    end
end

@testitem "Adjoint: Recurrence, unit lag-1" setup = [AdjointCheck] begin
    using ComposableRecurrences
    rng = Xoshiro(5)
    S, T = 3, 9
    # A random walk or cumulative sum, AR(1) with a coefficient per step
    # (the gain) or one differentiated coefficient (the kernel), and
    # independent strata with a shared or per-stratum coefficient.
    r = Recurrence([1.0])
    @test pullback_matches(r, recargs(1.0, randn(rng, T), [0.2])...)
    @test pullback_matches(r, recargs(true, randn(rng, T), [0.2])...)
    @test pullback_matches(
        r, recargs(0.8 .+ 0.1 .* rand(rng, T), randn(rng, T), [0.3])...
    )
    @test pullback_matches(
        Recurrence([0.7]), recargs(1.0, randn(rng, T), [0.3])...
    )
    @test pullback_matches(
        r, recargs(1.0, randn(rng, S, T), rand(rng, S, 1))...
    )
    @test pullback_matches(
        Recurrence(PerStratum(rand(rng, S, 1))),
        recargs(0.5 .+ rand(rng, S, T), randn(rng, S, T), rand(rng, S, 1))...
    )
end

@testitem "Adjoint: Recurrence couplings and kernels" setup = [AdjointCheck] begin
    using ComposableRecurrences
    rng = Xoshiro(4)
    S, L, T = 3, 3, 8
    g = rand(rng, L)
    h = rand(rng, S, L)
    R = 0.5 .+ rand(rng, S, T)
    ϵ = randn(rng, S, T)
    for C in (
            I, 0.7I, rand(rng, S, S), sparse(
                [0.5 0.0 0.2; 0.1 0.6 0.0; 0.0 0.3 0.9]
            ),
            Diagonal(rand(rng, S)),
        )
        @test pullback_matches(Recurrence(g; coupling = C), recargs(R, ϵ, h)...)
    end
    @test pullback_matches(
        Recurrence(PerStratum(rand(rng, S, L)); coupling = rand(rng, S, S)),
        recargs(R, nothing, h)...
    )
    @test pullback_matches(
        Recurrence(Pairwise(rand(rng, S, S, L) ./ 3)), recargs(R, ϵ, h)...
    )
    @test pullback_matches(
        Recurrence(TimeVarying(Pairwise(rand(rng, S, S, L, T) ./ 3))), recargs(
            R, ϵ, h
        )...
    )
    # A fixed pairwise kernel with a short history and a later start, and
    # held constant.
    pw = Recurrence(Pairwise(rand(rng, S, S, L) ./ 3))
    @test pullback_matches(pw, recargs(R, nothing, h[:, 1:2]; start = 3)...)
    @test constant_kernel_matches(pw, recargs(R, ϵ, h)...)
    # A Diagonal coupling with a vector modifier takes the coupled steps, and
    # a fixed kernel held constant sends back only the window's cotangent.
    D = Diagonal(rand(rng, S))
    move = CR.Redistribute(rand(rng, S, S) ./ 2, [0.3, 0.2, 0.1])
    @test pullback_matches(
        Recurrence(g; coupling = D, modifiers = (move,)), recargs(R, ϵ, h)...
    )
    @test constant_kernel_matches(
        Recurrence(g; coupling = D), recargs(R, ϵ, h)...
    )
end

@testitem "Adjoint: Recurrence time-varying slots at absolute time" setup = [AdjointCheck] begin
    using ComposableRecurrences
    rng = Xoshiro(5)
    S, L, T, start = 2, 3, 7, 3
    h = rand(rng, S, L)
    R = 0.5 .+ rand(rng, S, T)
    r = Recurrence(
        TimeVarying(rand(rng, L, T)); coupling = TimeVarying(rand(rng, S, S, T))
    )
    @test pullback_matches(r, recargs(R, nothing, h; start)...)
    r = Recurrence(TimeVarying(PerStratum(rand(rng, S, L, T))))
    @test pullback_matches(r, recargs(R, nothing, h; start)...)
end

@testitem "Adjoint: Recurrence modifiers" setup = [AdjointCheck, AdjointModifiers] begin
    using ComposableRecurrences
    rng = Xoshiro(6)
    S, L, T = 3, 3, 7
    g = rand(rng, L) ./ 2
    K = rand(rng, S, S) ./ 2
    h = 1 .+ rand(rng, S, L)
    R = 0.5 .+ rand(rng, S, T)
    # Import patterns: dense and sparse, and one that varies over time. The
    # spill kernel has a nonzero diagonal, which the movement leaves out.
    prng = Xoshiro(7)
    P = rand(prng, S, S)
    PT = 0.5 .+ rand(prng, S, S, T)
    Ks = rand(prng, S, S) ./ 2 + 0.3I
    Ms = CR.Redistribute(Ks, [0.3, 0.2, 0.1]).M
    spill = CR.Redistribute(Ms)
    sparse_spill = CR.Redistribute(sparse(Ms))
    for mods in (
            (PoolDepletion([30.0, 40.0, 50.0]),),
            (Hazard(45.0),),
            (Shift(randn(rng, T)), HistoryTotal()),
            (Shift(randn(rng, T)), Hazard(60.0)),
            (Slope(0.3),),
            (CR.Depletion(PerStratum([40.0, 50.0, 60.0])),),
            (CR.Depletion(50.0, CR.Floor(1.5)),),
            (
                CR.Redistribute(K, [0.3, 0.2, 0.1]),
                CR.Transform(+, PerStratum([0.1, 0.2, 0.3])),
            ),
            (CR.Transform(clamp, 0.0, 3.0),),
            (
                CR.Allocate(
                    [[1, 3], [2]], TimeVarying(PerStratum(4 .+ rand(rng, 2, T)))
                ),
            ),
            (CR.Allocate([1:3], 5.0), CR.Transform(+, 0.2)),
            (CR.Allocate([[1, 3], [2]], 4.0; imports = (0.3, P), spill),),
            (
                CR.Allocate(
                    [[1, 3], [2]], 4.0; imports = (0.3, P), spill = sparse_spill
                ),
            ),
            (
                CR.Allocate(
                    [[1, 3], [2]], PerStratum([4.0, 2.0]);
                    imports = (PerStratum([0.2, 0.4]), sparse(P)), spill
                ),
            ),
            (
                CR.Allocate(
                    [[1, 3], [2]], 4.0; imports = (0.3, TimeVarying(PT))
                ),
                CR.Transform(+, 0.2),
            ),
            (
                CR.Depletion(
                    1.5, CR.Flow(:O => 0, 0.3; form = CR.Share()),
                    CR.Truncate(
                        0.1; into = :O, overflow = CR.ToQueue()
                    ); pools = (:O,)
                ),
            ),
            (
                CR.Depletion(
                    CR.Flow(
                        0 => :B, TimeVarying(repeat([1.2, 0.0, 0.0], T));
                        form = CR.Truncate()
                    ),
                    CR.Truncate(; overflow = CR.ToQueue());
                    pools = (B = PerStratum([0.5, 0.0, 1.0]),)
                ),
                CR.Transform(+, 0.2),
            ),
            (
                CR.Depletion(30.0, CR.Truncate()),
                CR.Depletion(
                    CR.Flow(
                        0 => :B, TimeVarying(
                            repeat([1.2, 0.0], T)
                        ); form = CR.Truncate()
                    ),
                    CR.Truncate(); pools = (:B,)
                ),
            ),
        )
        r = Recurrence(g; coupling = K, modifiers = mods)
        @test pullback_matches(r, recargs(R, nothing, h)...)
    end
    # A pool held in a view gets its cotangent.
    pool = view([0.0, 30.0, 40.0, 50.0], 2:4)
    r = Recurrence(g; coupling = K, modifiers = (PoolDepletion(pool),))
    @test pullback_matches(r, recargs(R, nothing, h)...)
    # Resumed from given states.
    r = Recurrence(
        g; coupling = K, modifiers = (PoolDepletion([30.0, 40.0, 50.0]),)
    )
    @test pullback_matches(
        r, recargs(R, nothing, h; states = ([20.0, 25.0, 30.0],))...
    )
    # Beds with the overflow in a second stratum, resumed.
    beds = CR.Depletion(
        2.0, CR.Flow(:O => 0, 0.2; form = CR.Share()),
        CR.Truncate(; into = :O, overflow = CR.ToStratum()); pools = (:O,)
    )
    r = Recurrence(g; coupling = K[1:2, 1:2], modifiers = (beds,))
    @test pullback_matches(
        r, recargs(R[1:2, :], nothing, h[1:2, :]; states = ([1.0],))...
    )
end

@testitem "Adjoint: Allocate imports read the record and batch the same" tags = [:threads] setup = [
    AdjointCheck,
] begin
    using ComposableRecurrences
    using Base.ScopedValues: with
    rng = Xoshiro(21)
    S, L, T = 5, 3, 9
    groups = [1:2, 3:5]
    P = rand(rng, S, S)
    K = rand(rng, S, S) ./ 2 + 0.2I
    M = CR.Redistribute(K, fill(0.2, S)).M
    imports = (PerStratum([0.3, 0.5]), P)
    m = CR.Allocate(
        groups, PerStratum([6.0, 4.0]); imports, spill = CR.Redistribute(M)
    )
    # One step: the pullback given the state after the step, and given a
    # per-pass buffer finished by `_finish_pass!`, matches the one that
    # computes everything again.
    v = 0.5 .+ rand(rng, S)
    s = zeros(2S)
    after = copy(s)
    CR.forward!(m, CR.Step(), copy(v), after, 3)
    v̄0, s̄0 = randn(rng, S), randn(rng, 2S)
    function step_back(extra)
        m̄ = zero_mirror(m)
        grads = (; piece = m̄, v = copy(v̄0), s = copy(s̄0), extra(m̄)...)
        CR.pullback!(grads, m, CR.Step(), v, s, 3)
        b = get(grads, :buffer, nothing)
        b === nothing || CR._finish_pass!(m̄, m, (; V = reshape(v, :, 1)), b, 3)
        return vcat(grads.v, grads.s, mirror_vec(m̄, m))
    end
    plain = step_back(m̄ -> (;))
    @test step_back(m̄ -> (; after, pass = nothing)) ≈ plain rtol = 1.0e-12
    batched = step_back() do m̄
        b = @inferred CR._pass_buffer(v, Float64, m, m̄, S, 1)
        @test b.hb isa Matrix && b.vc isa Matrix
        return (; after, pass = CR._column(b, 1), buffer = b)
    end
    @test batched ≈ plain rtol = 1.0e-12
    # A pattern mirror of the wrong size throws.
    m̄ = zero_mirror(m)
    bad = merge(
        m̄, (; imports = merge(m̄.imports, (; pattern = zeros(S, S + 1))))
    )
    @test_throws DimensionMismatch CR._pass_buffer(v, Float64, m, bad, S, 1)
    # Over a whole pass, threaded blocks give the same cotangents as serial.
    g = rand(rng, L) ./ 2
    h = 1 .+ rand(rng, S, L)
    R = 0.5 .+ rand(rng, S, T)
    for spill in (CR.Redistribute(M), nothing)
        r = Recurrence(
            g; coupling = rand(rng, S, S) ./ 4,
            modifiers = (
                CR.Allocate(groups, 6.0; imports, spill), CR.Transform(+, 0.1),
            )
        )
        xs = (r, recargs(R, nothing, h)...)
        function cotangents()
            y, cache = CR._run_forward(xs...)
            ms = zero_mirror(xs)
            ȳ = randlike(Xoshiro(3), y)
            CR._run_pullback!(
                (; piece = first(ms), y = ȳ, args = Base.tail(ms)), r, cache
            )
            return mirror_vec(ms, xs)
        end
        serial = with(cotangents, CR.EXECUTOR => CR.Serial())
        for ex in (
                CR.Threaded(; min_work = 0, ntasks = 2), CR.Threaded(
                    ; min_work = 0
                ),
            )
            @test with(cotangents, CR.EXECUTOR => ex) == serial
        end
        @test pullback_matches(r, recargs(R, nothing, h)...)
    end
end

@testitem "Adjoint: Recurrence reverse pass in threaded blocks" tags = [:threads] setup = [AdjointCheck, AdjointModifiers] begin
    using ComposableRecurrences
    using Base.ScopedValues: with
    rng = Xoshiro(16)
    S, L, T = 5, 3, 9
    g = rand(rng, L) ./ 2
    K = rand(rng, S, S) ./ 4
    h = 1 .+ rand(rng, S, L)
    R = 0.5 .+ rand(rng, S, T)
    ϵ = randn(rng, S, T)
    mods = (
        CR.Depletion(PerStratum(fill(60.0, S)), CR.Floor()),
        CR.Transform(+, 0.2),
    )
    ops = (
        Recurrence(g; modifiers = mods),
        Recurrence(
            g; coupling = 0.8I, modifiers = (CR.Transform(clamp, 0.0, 4.0),)
        ),
        Recurrence(
            PerStratum(rand(rng, S, L)); coupling = Diagonal(rand(rng, S))
        ),
        Recurrence(
            TimeVarying(rand(rng, L, T)); modifiers = (
                PoolDepletion(fill(40.0, S)),
            )
        ),
        Recurrence(g; coupling = K, modifiers = mods),
        Recurrence(Pairwise(rand(rng, S, S, L) ./ S); modifiers = mods),
        # Allocate shares a total over non-negative values, so they are
        # shifted above zero first.
        Recurrence(
            g; modifiers = (
                CR.Transform(+, 5.0), CR.Allocate([1:2, 3:5], 6.0),
                CR.Transform(+, 0.1),
            )
        ),
    )
    for ex in (
            CR.Threaded(; min_work = 0, ntasks = 2), CR.Threaded(
                ; min_work = 0
            ),
        )
        with(CR.EXECUTOR => ex) do
            for r in ops
                @test pullback_matches(r, recargs(R, ϵ, h)...)
                @test pullback_matches(r, recargs(R[1, :], nothing, h)...)
            end
        end
    end
end

@testitem "Adjoint: threaded reverse pass with outputs read and routes" tags = [:threads] setup = [AdjointCheck] begin
    using ComposableRecurrences
    using ComposableRecurrences: Derived, Recent
    using Base.ScopedValues: with
    rng = Xoshiro(18)
    S, L, T, W = 4, 3, 9, 5
    g = rand(rng, L) ./ 2
    K = rand(rng, S, S) ./ 4
    h = 1 .+ rand(rng, S, W)
    R = 0.5 .+ rand(rng, S, T)
    w = rand(rng, W)
    # Each stratum reads its own outputs, so the strata split; a coupled
    # read mixes the strata, so its reverse pass runs serially.
    own = (
        CR.Transform(+, -0.01 * Recent(w)),
        CR.Transform(clamp, 0.0, 10.0 - Recent(3)),
    )
    across = (CR.Transform(*, Derived(exp, -0.05 * Recent(w; coupling = K))),)
    ops = (
        (Recurrence(g; modifiers = own), true),
        (Recurrence(g; coupling = K, modifiers = own), true),
        (Recurrence(g; modifiers = across), false),
        (Recurrence(Pairwise(K => g, 0.5I => rand(rng, 2))), true),
    )
    ex = CR.Threaded(; min_work = 0, ntasks = 2)
    with(CR.EXECUTOR => ex) do
        for (r, splits) in ops
            n = CR._SPLIT_BLOCKS[]
            @test pullback_matches(r, recargs(R, nothing, h)...)
            @test (CR._SPLIT_BLOCKS[] > n) == splits
        end
    end
end

@testitem "Adjoint: Convolution reverse pass in threaded blocks" tags = [:threads] setup = [AdjointCheck] begin
    using ComposableRecurrences
    using Base.ScopedValues: with
    rng = Xoshiro(17)
    S, D, T = 5, 4, 9
    X = rand(rng, S, T)
    ex = CR.Threaded(; min_work = 0, ntasks = 2)
    with(CR.EXECUTOR => ex) do
        for c in (
                Convolution(rand(rng, D)), Convolution(
                    PerStratum(rand(rng, S, D))
                ),
                Convolution(TimeVarying(rand(rng, D, T))),
            )
            splits = CR._SPLIT_BLOCKS[]
            @test pullback_matches(
                c, X, true, nothing, rand(rng, S, 2), 1, nothing
            )
            @test CR._SPLIT_BLOCKS[] > splits
        end
    end
    # A per-stratum time-varying kernel, in blocks of several strata and of
    # one, with more tasks than strata too.
    for ix in (CR.Secondary(), CR.Primary()), ntasks in (2, 3, 8)
        c = Convolution(TimeVarying(PerStratum(rand(rng, S, D, T)), ix))
        h = ix isa CR.Primary ? nothing : rand(rng, S, 2)
        with(CR.EXECUTOR => CR.Threaded(; min_work = 0, ntasks)) do
            @test pullback_matches(c, X, true, nothing, h, 2, nothing)
        end
    end
end

@testitem "Adjoint: a user modifier declared stateless" setup = [AdjointCheck] begin
    using ComposableRecurrences
    struct Scale{A}
        a::A
    end
    CR.step(::Scale, θ, v, s) = (v * θ.a, s)
    CR.init(::Scale, θ, history) = 0
    CR.trace(::Scale, θ, v, s, v′, s′) = (s′,)
    struct StatelessScale{A}
        a::A
    end
    CR.isstateless(::StatelessScale) = true
    CR.step(::StatelessScale, θ, v, s) = (v * θ.a, nothing)
    S, L, T = 3, 2, 4
    h = ones(S, L)
    R = fill(1.2, S, T)
    a = PerStratum([0.5, 0.8, 1.1])
    @test !CR.isstateless(Scale(a))
    @test CR.isstateless(StatelessScale(a))
    @test CR.ntrace(Scale(a), S) == S
    @test CR.ntrace(StatelessScale(a), S) == 0
    plain = Recurrence([0.4, 0.3]; modifiers = (Scale(a),))
    declared = Recurrence([0.4, 0.3]; modifiers = (StatelessScale(a),))
    # A modifier whose state never changes records nothing, so the call
    # leaves it out of the trace.
    out = declared(R; history = h, record = CR.Trace())
    @test out.trace == ()
    @test size(only(plain(R; history = h, record = CR.Trace()).trace)) ==
        (S, T)
    @test out.y == plain(R; history = h)
    # The reverse pass keeps the starting state, not a record per step.
    _, c = CR._run_forward(declared, recargs(R, nothing, h)...)
    @test length(only(c.rec).S) == S
    _, c = CR._run_forward(plain, recargs(R, nothing, h)...)
    @test size(only(c.rec).S) == (S, T)
    @test pullback_matches(declared, recargs(R, nothing, h)...)
end

@testitem "Adjoint: Recurrence cache keeps only what the reverse pass reads" setup = [AdjointCheck] begin
    using ComposableRecurrences
    S, L, T = 3, 2, 5
    h = ones(S, L)
    R = fill(1.2, S, T)
    mods = (
        CR.Transform(+, 0.1), CR.Depletion(50.0), CR.Transform(clamp, 0.0, 9.0),
    )
    for C in (I, rand(S, S))
        r = Recurrence([0.4, 0.3]; coupling = C, modifiers = mods)
        _, c = CR._run_forward(r, recargs(R, nothing, h)...)
        @test size(c.pr.P) == (S, T)
        # A pointwise coupling's pressures follow from the convolutions.
        if C === I
            @test c.pr.X === nothing
        else
            @test size(c.pr.X) == (S, T)
        end
        # A modifier whose state never changes keeps the state it started
        # from rather than a record per step.
        @test c.rec[1].S == zeros(S)
        @test size(c.rec[2].S) == (S, T)
        @test c.rec[3].S == zeros(S)
    end
    @test all(
        CR.isstateless,
        (
            CR.Transform(+, 0.1),
            CR.Transform(clamp, 0.0, 1.0),
            CR.Allocate([1:3], 1.0),
        ),
    )
    @test CR.isstateless(CR.Transform(exp))
    @test !CR.isstateless(CR.Depletion(50.0))
    # A resumed stateless modifier reads the state it was given.
    r = Recurrence([0.4, 0.3]; modifiers = (CR.Transform(+, 0.1),))
    @test pullback_matches(
        r, recargs(R, nothing, h; states = ([0.5, 1.0, 2.0],))...
    )
    # A caller overwriting the history after the call does not change the
    # gradient: the history is copied for the modifiers' `Init` pullbacks,
    # which read it, and otherwise only its shape is read.
    rm = Recurrence([0.4, 0.3]; modifiers = mods)
    ȳ = randn(Xoshiro(3), S, T)
    function history_gradient(op, states, overwrite)
        hc = copy(h)
        xs = (op, recargs(R, nothing, hc; states)...)
        _, c = CR._run_forward(xs...)
        overwrite && (hc .= -7.0)
        ms = zero_mirror(xs)
        CR._run_pullback!(
            (; piece = first(ms), y = ȳ, args = Base.tail(ms)), op, c
        )
        return mirror_vec(ms, xs)
    end
    for (op, states) in (
            (Recurrence([0.4, 0.3]), nothing),
            (rm, nothing),
            (r, ([0.5, 1.0, 2.0],)),
        )
        @test history_gradient(op, states, true) == history_gradient(
            op, states, false
        )
    end
    # Nor does overwriting the kernel, which a single series reads through
    # a view of it.
    function kernel_gradient(overwrite)
        g = [0.4, 0.3]
        xs = (Recurrence(g), recargs(R[1, :], nothing, h[1, :])...)
        _, c = CR._run_forward(xs...)
        overwrite && (g .= -7.0)
        ms = zero_mirror(xs)
        CR._run_pullback!(
            (
                ; piece = first(ms), y = ȳ[1, :], args = Base.tail(ms),
            ), first(xs), c
        )
        return mirror_vec(ms, xs)
    end
    @test kernel_gradient(true) == kernel_gradient(false)
end

@testitem "Adjoint: an integer gain and coefficient record no convolutions" setup = [AdjointCheck] begin
    using ComposableRecurrences
    rng = Xoshiro(11)
    S, L, T = 3, 2, 6
    h = 1 .+ rand(rng, S, L)
    ϵ = rand(rng, S, T)
    # Independent strata and a run whose modifier mixes strata, under `I`
    # and an integer `Diagonal`.
    mixing = (CR.Allocate([1:3], 1.0),)
    for C in (I, Diagonal([1, 2, 3])), ms in ((), mixing)
        r = Recurrence([0.4, 0.3]; coupling = C, modifiers = ms)
        _, c = CR._run_forward(r, recargs(true, ϵ, h)...)
        @test c.pr === nothing
        @test pullback_matches(r, recargs(true, ϵ, h)...)
        # A float gain still records them.
        _, c = CR._run_forward(r, recargs(1.0, ϵ, h)...)
        @test size(c.pr.P) == (S, T)
    end
end

@testitem "Adjoint: a single series' output shadow is rows of the buffer's" setup = [AdjointCheck] begin
    using ComposableRecurrences
    rng = Xoshiro(12)
    r = Recurrence(rand(rng, 3))
    y, c = CR._run_forward(r, recargs(1.0, rand(rng, 5), rand(rng, 3))...)
    # One return type, so a rule's tape infers.
    ȳ, c2 = @inferred CR._shared_shadow(r, y, c)
    @test ȳ == zeros(5)
    @test c2.H̄ == zeros(size(c.H))
    ȳ .= 1:5
    @test c2.H̄[(c.D + 1):end] == 1:5
    @test CR._seeded(c2, c.H, ȳ, c.D) === c2.H̄
    # Any other cotangent is copied into a fresh buffer.
    @test CR._seeded(c2, c.H, copy(ȳ), c.D) !== c2.H̄
    # Operators other than a Recurrence get none.
    @test CR._shared_shadow(nothing, y, c) == (nothing, c)
end

@testitem "Adjoint: a strata output's shadow is columns of a strata × time array" setup = [AdjointCheck] begin
    using ComposableRecurrences
    using LinearAlgebra: transpose
    rng = Xoshiro(13)
    # Three lags run strata × time, four time × strata: both give the shadow
    # one type, and only the first reads it as the buffer's cotangent.
    for (L, major) in ((3, true), (4, false))
        r = Recurrence(rand(rng, L))
        Y, c = CR._run_forward(
            r, recargs(1.0, rand(rng, 2, 5), rand(rng, 2, L))...
        )
        @test c.major == major
        @test size(c.H) == (major ? (2, L + 5) : (L + 5, 2))
        Ȳ, c2 = @inferred CR._shared_shadow(r, Y, c)
        @test Ȳ == zeros(2, 5)
        # Only the shared layout holds the history columns.
        o = major ? L : 0
        @test size(c2.H̄) == (2, o + 5)
        Ȳ .= reshape(1:10, 2, 5)
        @test c2.H̄[:, (o + 1):end] == Ȳ
        H = CR._cache_buffer(c2)
        H̄ = CR._seeded(c2, H, Ȳ, c.D)
        @test (parent(H̄) === c2.H̄) == major
        @test H̄ == CR._seed_rows!(zeros(L + 5, 2), Ȳ, L)
        # Any other cotangent is copied into a fresh buffer.
        H̄2 = CR._seeded(c2, H, copy(Ȳ), c.D)
        @test H̄2 == H̄
        @test parent(H̄2) !== c2.H̄
    end
end

@testitem "Adjoint: the buffer's cotangent starts as the output's" setup = [AdjointCheck] begin
    using ComposableRecurrences
    rng = Xoshiro(9)
    H, Ȳ = rand(rng, 5, 2), rand(rng, 2, 3)
    @test CR._seeded(H, Ȳ, 2) == CR._seed_rows!(zeros(5, 2), Ȳ, 2)
    # A CPU matrix takes its own loop and other arrays the broadcast, so the
    # two must agree: for one stratum, no history and more steps than strata.
    for (S, n, o) in ((2, 3, 2), (1, 4, 2), (3, 5, 0), (2, 1, 1))
        Hs, Ys = rand(rng, o + n, S), rand(rng, S, n)
        @test CR._seeded(Hs, Ys, o) == CR._seeded(Hs, view(Ys, :, :), o)
    end
    H1, ȳ = rand(rng, 5, 1), rand(rng, 3)
    @test CR._seeded(H1, ȳ, 2) == CR._seed_rows!(zeros(5, 1), ȳ, 2)
    @test CR._seeded(H1, view(rand(rng, 4), 2:4), 2)[3:5] isa Vector{Float64}
    @test_throws DimensionMismatch CR._seeded(H, rand(rng, 2, 4), 2)
    @test_throws DimensionMismatch CR._seeded(H1, rand(rng, 2), 2)
end

@testitem "Adjoint: an integer output sends no cotangent" setup = [AdjointCheck] begin
    using ComposableRecurrences
    # Integer parts with a float input take the float type and the full
    # pullback.
    @test pullback_matches(
        Recurrence([1, 1]), recargs(1, randn(Xoshiro(4), 5), [1, 0])...
    )
    # A backend gives an integer output no cotangent, and no part of an
    # integer call has one.
    r = Recurrence([1, 1])
    args = recargs(1, [1, 2, 3], [1, 0])
    none = map(_ -> nothing, args)
    for (op, ȳ) in (
            (r, nothing), (CR._WithState(r), (nothing, nothing)),
        )
        _, cache = CR._run_forward(op, args...)
        @test CR._run_pullback!(
            (; piece = nothing, y = ȳ, args = none), op, cache
        ) ===
            nothing
    end
end

@testitem "Adjoint: a Depletion's group step and draw against ForwardDiff" setup = [
    ReferenceAD,
    AdjointCheck,
] begin
    using ComposableRecurrences
    using LinearAlgebra: dot
    # Each kind's group step and draw, with their pullbacks called
    # directly, against forward mode: flows only, a draw out of one pool or
    # several, and a draw into a pool with each overflow. `v` and `s` are a
    # group's values and state, `t` a step and `g` the group.
    rng = Xoshiro(5)
    t, g = 3, 1
    ward = CR.Depletion(CR.Flow(1 => 2, 0.3); pools = (:A, :B))
    out_of(F) = CR.Depletion(
        5.0, F(; weights = (S = 1, V = 0.4)), CR.Flow(:S => :V, 0.1);
        pools = (:S, :V)
    )
    into(overflow) = CR.Depletion(
        2.0, CR.Flow(:O => 0, 0.2; form = CR.Share()),
        CR.Truncate(; into = :O, overflow); pools = (:O,)
    )
    # The position of a Depletion's draw among its pieces.
    drawn(m) = findfirst(p -> p isa CR._Drawing, m.pieces)
    cases = (
        (ward, (1.5, 0.5), (0.0, 0.0)),
        (CR.Depletion(5.0, CR.Floor()), (1.3,), (4.0,)),
        (out_of(CR.Hazard), (1.3,), (3.0, 1.0)),
        (into(nothing), (1.3,), (0.5,)),
        (into(CR.ToStratum()), (1.3, 0.2), (0.5,)),
        (into(CR.ToQueue()), (1.3,), (0.5, 0.4)),
    )
    for (m, v, s) in cases
        n = CR._npools(m)
        θ = CR._params((m,))
        nv, ns = length(v), length(s)
        out, s′ = CR._block_step(m, v, s, t, g)
        v̄, s̄ = Tuple(randn(rng, length(out))), Tuple(randn(rng, length(s′)))
        function step(z)
            p = only(CR._rebuild((m,), z[(nv + ns + 1):end]))
            o, q = CR._block_step(
                p, Tuple(z[1:nv]), Tuple(z[(nv + 1):(nv + ns)]), t, g
            )
            return dot(collect(v̄), collect(o)) + dot(collect(s̄), collect(q))
        end
        ref = ReferenceAD.gradient(step, [v..., s..., θ...])
        # The step's pullback and the dispatch on the draw it goes through.
        for back in (
                (m̄, grads) -> CR._block_back(grads, m, v, s, t, g),
                (m̄, grads) -> CR._group_pullback(grads, m, v, s, t, g),
            )
            m̄ = zero_mirror(m)
            v̄in, s̄in = back(m̄, (; piece = m̄, v = v̄, s = s̄))
            @test [v̄in..., s̄in..., mirror_vec(m̄, m)...] ≈ ref rtol = 1.0e-10
        end
        CR._draws(m) || continue
        # The draw alone, from the demand `d` and the pools `x`.
        d, x = first(v), Tuple(s[1:n])
        i = drawn(m)
        y, x′ = CR._take(m.pieces[i], d, x, t, g)
        ȳ, x̄′ = randn(rng), Tuple(randn(rng, n))
        function draw(z)
            p = only(CR._rebuild((m,), z[(n + 2):end]))
            a, b = CR._take(p.pieces[i], z[1], Tuple(z[2:(n + 1)]), t, g)
            return ȳ * a + dot(collect(x̄′), collect(b))
        end
        ref = ReferenceAD.gradient(draw, [d, x..., θ...])
        m̄ = zero_mirror(m)
        d̄, x̄ = CR._take_back(m.pieces[i], m̄.pieces[i], d, x, y, ȳ, x̄′, t, g)
        @test [d̄, x̄..., mirror_vec(m̄, m)...] ≈ ref rtol = 1.0e-10
    end
    # The queue's cotangent is the state's last entry; the pools' are the
    # rest.
    @test (
        CR._left_back(CR.ToQueue(), 1.0, nothing, 4.0),
        first(CR._pools_queue(CR.ToQueue(), (2.0, 3.0, 4.0), Val(2))),
    ) == (4.0, (2.0, 3.0))
end

@testitem "Adjoint: Depletion with a population that varies over time" setup = [AdjointCheck] begin
    using ComposableRecurrences
    using ComposableRecurrences: Derived
    rng = Xoshiro(8)
    S, L, T, start = 2, 3, 6, 4
    g = rand(rng, L) ./ 2
    K = rand(rng, S, S) ./ 2
    h = 1 .+ rand(rng, S, L)
    R = 0.5 .+ rand(rng, S, T)
    stop = start + T - 1
    N = 40 .+ 10 .* rand(rng, S, stop)
    births = TimeVarying(PerStratum(-rand(rng, S, stop)))
    for d in (
            CR.Depletion(TimeVarying(PerStratum(N))),
            CR.Depletion(TimeVarying(N[1, :]), CR.Floor(); pools = (S = 30.0,)),
            CR.Depletion(
                TimeVarying(PerStratum(N)), CR.Hazard(),
                CR.Flow(:S => 0, births; form = CR.Truncate())
            ),
            CR.Depletion(
                Derived(+, PerStratum([30.0, 40.0]), TimeVarying(N[1, :]))
            ),
            CR.Depletion(
                TimeVarying(PerStratum(N)), CR.Hazard(
                    ; weights = (S = 1, V = 0.3)
                ),
                CR.Flow(1 => 2, births; form = CR.Truncate());
                pools = (S = nothing, V = 5.0)
            ),
        )
        r = Recurrence(g; coupling = K, modifiers = (d,))
        @test pullback_matches(r, recargs(R, nothing, h; start)...)
    end
end

@testitem "Adjoint: gain and add as parameters" setup = [AdjointCheck] begin
    using ComposableRecurrences
    using ComposableRecurrences: Derived
    S, T = 3, 6
    δ = [0.1 * sin(k + t) for k in 1:S, t in 1:T]
    f = [0.5 + 0.1 * cos(k * t) for k in 1:S, t in 1:T]
    h = ones(S, 2)
    times(d, x) = exp(d) * x
    D = TimeVarying(PerStratum(δ))
    gains = (
        Derived(exp, D), PerStratum([1.1, 0.9, 1.0]),
        TimeVarying(collect(range(1.0, 1.5; length = T))), D,
    )
    adds = (
        nothing,
        Derived(times, D, TimeVarying(PerStratum(f))),
        PerStratum(f[:, 1]),
    )
    ops = (
        Recurrence([0.5, 0.3]),
        Recurrence([0.5, 0.3]; modifiers = (CR.Depletion(50.0),)),
        Recurrence([0.5, 0.3]; coupling = fill(0.3, S, S)),
    )
    # Each operator with each gain, each operator with each add and each
    # gain with each add, in twelve calls: every one compiles afresh, and
    # the three choices do not meet in the reverse pass beyond these pairs.
    for (i, r) in enumerate(ops), (j, gain) in enumerate(gains)
        add = adds[mod1(i + j, length(adds))]
        @test pullback_matches(r, recargs(gain, add, h; stop = T)...)
    end
end

@testitem "Adjoint: a Gather parameter adds into the rows it read" tags = [:threads] setup = [AdjointCheck] begin
    using ComposableRecurrences
    using ComposableRecurrences: Derived, Gather
    using Base.ScopedValues: with
    S, T = 5, 6
    rows = [1, 1, 2, 2, 2]
    P = [1.0 + p + 0.1 * t for p in 1:2, t in 1:T]
    δ = [0.1 * sin(k + t) for k in 1:S, t in 1:T]
    h = ones(S, 2)
    G = Gather(TimeVarying(PerStratum(P)), rows)
    add = Derived(*, TimeVarying(PerStratum(δ)), G)
    ops = (
        Recurrence([0.5, 0.3]),
        Recurrence([0.5, 0.3]; modifiers = (CR.Transform(+, G),)),
        Recurrence([0.5, 0.3]; modifiers = (CR.Allocate([1:2, 3:5], 6.0),)),
    )
    # Strata that share a row add into it; threaded blocks add into copies.
    for ex in (CR.Serial(), CR.Threaded(; min_work = 0, ntasks = 2))
        with(CR.EXECUTOR => ex) do
            for r in ops
                @test pullback_matches(r, recargs(G, add, h; stop = T)...)
            end
        end
    end
end

@testitem "Adjoint: gain and add parameters in threaded blocks" tags = [:threads] setup = [AdjointCheck] begin
    using ComposableRecurrences
    using ComposableRecurrences: Derived
    using Base.ScopedValues: with
    S, T = 5, 7
    δ = [0.1 * sin(k + t) for k in 1:S, t in 1:T]
    h = ones(S, 2)
    # A gain every stratum reads at one time adds into shared entries.
    gains = (
        Derived(exp, TimeVarying(PerStratum(δ))),
        TimeVarying(collect(range(1.0, 1.4; length = T))),
    )
    add = Derived(exp, TimeVarying(PerStratum(δ)))
    ops = (
        Recurrence([0.5, 0.3]),
        Recurrence([0.5, 0.3]; modifiers = (CR.Allocate([1:2, 3:5], 6.0),)),
    )
    for ex in (
            CR.Threaded(; min_work = 0, ntasks = 2), CR.Threaded(
                ; min_work = 0
            ),
        )
        with(CR.EXECUTOR => ex) do
            for r in ops, gain in gains
                @test pullback_matches(r, recargs(gain, add, h; stop = T)...)
            end
        end
    end
end

@testitem "Adjoint: a trace by flow name reads the plain trace's cotangent" setup = [AdjointCheck] begin
    using ComposableRecurrences
    # Named flows give the trace as views into it, so its pullback is the
    # unnamed trace's.
    d = CR.Depletion(
        CR.Flow(:u => :c, 0.5; form = CR.Share(), name = :confirm),
        CR.Flow(:c => 0, 0.25; form = CR.Share(), name = :leave);
        pools = (:u, :c)
    )
    r = Recurrence([0.6, 0.3]; modifiers = (d,))
    R = [1.0 + 0.1 * sin(k + t) for k in 1:4, t in 1:8]
    h = [6.0 6.0; 2.0 2.0; 10.0 10.0; 4.0 4.0]
    @test pullback_matches(CR._WithTrace(r), recargs(R, nothing, h)...)
end

@testitem "Adjoint: Recurrence returning its state" setup = [AdjointCheck, AdjointModifiers] begin
    using ComposableRecurrences
    rng = Xoshiro(7)
    S, L = 2, 3
    r = Recurrence(
        rand(rng, L) ./ 2; coupling = rand(rng, S, S),
        modifiers = (Hazard(50.0),)
    )
    for (T, m) in ((6, 3), (2, 3), (6, 5), (2, 1))
        args = recargs(0.5 .+ rand(rng, S, T), nothing, 1 .+ rand(rng, S, m))
        @test pullback_matches(CR._WithState(r), args...)
    end
end

@testitem "Adjoint: Recurrence with mixed eltypes" setup = [AdjointCheck] begin
    using ComposableRecurrences
    rng = Xoshiro(8)
    S, L, T = 2, 3, 6
    r = Recurrence(Float32.(rand(rng, L)); coupling = Float32.(rand(rng, S, S)))
    @test pullback_matches(
        r, recargs(0.5 .+ rand(rng, S, T), nothing, rand(Float32, S, L))...;
        rtol = 1.0e-5
    )
end

@testitem "Adjoint: Convolution" setup = [AdjointCheck] begin
    using ComposableRecurrences
    rng = Xoshiro(9)
    S, D, T = 2, 4, 7
    g = rand(rng, D)
    x = rand(rng, T)
    X = rand(rng, S, T)
    @test pullback_matches(
        Convolution(g), x, true, nothing, nothing, 1, nothing
    )
    @test pullback_matches(
        Convolution(g), x, true, nothing, rand(rng, 2), 1, nothing
    )
    @test pullback_matches(
        Convolution(g), X, true, nothing, rand(rng, S, 5), 3, nothing
    )
    @test pullback_matches(Convolution(g), X, true, nothing, nothing, 2, 5)
    @test pullback_matches(
        Convolution(PerStratum(rand(rng, S, D))),
        X,
        true,
        nothing,
        nothing,
        1,
        nothing
    )
    # A series that ends before the call's last time, in the layout of the
    # input and through the buffer.
    xs, Xs = rand(rng, 4), rand(rng, S, 4)
    @test pullback_matches(Convolution(g), xs, true, nothing, nothing, 1, T)
    @test pullback_matches(Convolution(g), Xs, true, nothing, nothing, 1, T)
    @test pullback_matches(
        Convolution(g), Xs, rand(rng, S, T), rand(rng, T), nothing, 1, T
    )
    @test pullback_matches(
        Convolution(g), Xs, true, nothing, rand(rng, S, 2), 3, T
    )
    @test pullback_matches(
        Convolution(TimeVarying(rand(rng, D, T))),
        Xs,
        true,
        nothing,
        nothing,
        2,
        T
    )
    for start in (1, 4)
        c = Convolution(TimeVarying(PerStratum(rand(rng, S, D, T))))
        @test pullback_matches(
            c, X, true, nothing, rand(rng, S, 3), start, nothing
        )
        c = Convolution(TimeVarying(rand(rng, D, T), CR.Primary()))
        @test pullback_matches(c, x, true, nothing, nothing, start, nothing)
        c = Convolution(TimeVarying(rand(rng, D, T)))
        @test pullback_matches(
            c, X, true, nothing, rand(rng, S, 2), start, nothing
        )
        @test constant_kernel_matches(
            c, X, true, nothing, rand(rng, S, 2), start, nothing
        )
        c = Convolution(
            TimeVarying(PerStratum(rand(rng, S, D, T)), CR.Primary())
        )
        @test pullback_matches(c, X, true, nothing, nothing, start, nothing)
        c = Convolution(TimeVarying(rand(rng, D, T), CR.Primary()))
        @test constant_kernel_matches(
            c, X, true, nothing, nothing, start, nothing
        )
    end
end

@testitem "Adjoint: Convolution gain and add" setup = [AdjointCheck] begin
    using ComposableRecurrences
    rng = Xoshiro(11)
    S, D, T = 2, 4, 7
    x, X = rand(rng, T), rand(rng, S, T)
    h = rand(rng, S, 3)
    c = Convolution(rand(rng, D))
    @test pullback_matches(c, x, 0.4, nothing, nothing, 1, nothing)
    @test pullback_matches(c, x, rand(rng, T), 0.3, rand(rng, 2), 2, nothing)
    @test pullback_matches(c, X, rand(rng, T), rand(rng, S, T), h, 3, nothing)
    @test pullback_matches(c, X, true, rand(rng, T), nothing, 1, 5)
    @test constant_kernel_matches(c, X, rand(rng, S, T), 0.5, h, 2, nothing)
    c = Convolution(TimeVarying(rand(rng, D, T), CR.Primary()))
    @test pullback_matches(
        c, X, rand(rng, S, T), rand(rng, T), nothing, 3, nothing
    )
end

@testitem "Adjoint: contributions" setup = [AdjointCheck] begin
    using ComposableRecurrences
    rng = Xoshiro(12)
    S, D, T = 2, 4, 7
    x, X = rand(rng, T), rand(rng, S, T)
    ks = [rand(rng, n) for n in (2, 0, 4, 1, 3, 4, 2)]
    kernels = (
        rand(rng, D), PerStratum(rand(rng, S, D)), TimeVarying(rand(rng, D, T)),
        TimeVarying(PerStratum(rand(rng, S, D, T))), TimeVarying(ks),
    )
    for k in kernels, start in (1, 3)
        op = CR._Contributions(Convolution(k), CR.Secondary())
        @test pullback_matches(
            op, X, rand(rng, S, T), rand(rng, S, 2), start, nothing
        )
        @test constant_kernel_matches(
            op, X, 0.5, nothing, start, nothing; constant = p -> (
                ; c = (; kernel = nothing),
            )
        )
        k isa PerStratum || k isa TimeVarying && k.x isa PerStratum ||
            @test pullback_matches(op, x, rand(rng, T), nothing, start, 6)
    end
    for k in (
            TimeVarying(rand(rng, D, T), CR.Primary()),
            TimeVarying(ks, CR.Primary()),
        )
        op = CR._Contributions(Convolution(k), CR.Secondary())
        @test pullback_matches(op, X, rand(rng, T), nothing, 2, nothing)
        @test pullback_matches(op, x, 0.7, nothing, 1, nothing)
    end
end

@testitem "Adjoint: ragged time-varying kernels" setup = [AdjointCheck] begin
    using ComposableRecurrences
    rng = Xoshiro(10)
    S, T = 2, 9
    # An empty column, and columns shorter and longer than the window reaches.
    ks = [rand(rng, n) ./ 3 for n in (2, 0, 4, 1, 3, 4, 0, 2, 1)]
    X = rand(rng, S, T)
    R = 0.5 .+ rand(rng, S, T)
    h = rand(rng, S, 4)
    for start in (1, 4)
        c = Convolution(TimeVarying(ks))
        @test pullback_matches(
            c, X, true, nothing, rand(rng, S, 2), start, nothing
        )
        @test constant_kernel_matches(
            c, X, true, nothing, rand(rng, S, 2), start, nothing
        )
        c = Convolution(TimeVarying(ks, CR.Primary()))
        @test pullback_matches(c, X, true, nothing, nothing, start, 7)
        @test constant_kernel_matches(
            c, X, true, nothing, nothing, start, nothing
        )
    end
    r = Recurrence(TimeVarying(ks); coupling = rand(rng, S, S))
    @test pullback_matches(r, recargs(R, nothing, h; start = 2)...)
    r = Recurrence(TimeVarying(ks, CR.Primary()))
    @test pullback_matches(r, recargs(R, randn(rng, S, T), h; start = 5)...)
    @test constant_kernel_matches(r, recargs(R, nothing, h; start = 5)...)
end

@testitem "Adjoint: routing by uses_adjoint" setup = [ReferenceAD, AdjointCheck, AdjointModifiers] begin
    using ComposableRecurrences: Derived
    using ComposableRecurrences, ConstructionBase, ForwardDiff
    g, K = [0.2, 0.3], [0.5 0.1; 0.2 0.4]
    args = recargs(ones(2, 4), nothing, ones(2, 2))
    val(op) = Base.return_types(CR._route_val, typeof.((op, args...)))
    # Built-in parts and pure steps take the rule; the route is decided
    # from the types.
    for (op, route) in (
            (Recurrence(g), :rule), (Recurrence(g; coupling = K), :rule),
            (Recurrence(g; modifiers = (CR.Depletion(50.0),)), :rule),
            (Recurrence(g; modifiers = (Slope(0.3),)), :rule),
            (Recurrence(g; modifiers = (PoolDepletion([30.0, 40.0]),)), :rule),
            (
                Recurrence(
                    g; modifiers = (Slope(0.3), CR.Transform(clamp, 0.0, 9.0))
                ),
                :rule,
            ),
            (
                Recurrence(
                    g; modifiers = (
                        CR.Allocate([1:1, 2:2], PerStratum([1.0, 2.0])),
                    )
                ),
                :rule,
            ),
        )
        @test CR.uses_adjoint(op, CR.Run())
        @test val(op) == [Val{route}]
        @test val(CR._WithState(op)) == [Val{route}]
        @test pullback_matches(op, recargs(ones(2, 4), nothing, ones(2, 2))...)
    end
    # A coupling or a vector-level modifier with `forward!` and no
    # `pullback!`, or a modifier whose floats sit in a closure, sends the
    # whole operator to plain AD.
    struct PlainMix{M}
        K::M
    end
    CR.forward!(C::PlainMix, ::CR.Pressure, q, p, t) = (q .= C.K * p; nothing)
    struct PlainScale{A}
        a::A
    end
    CR.forward!(m::PlainScale, ::CR.Step, v, s, t) = (v .*= m.a; nothing)
    for op in (
            Recurrence(g; coupling = PlainMix(K)),
            Recurrence(g; modifiers = (PlainScale(0.9),)),
            Recurrence(g; modifiers = (Mapped(halved),)),
        )
        @test !CR.uses_adjoint(op, CR.Run())
        @test val(op) == [Val{:plain}]
    end
    for op in (
            Recurrence(g; coupling = Mix(K, [1.0, 1.0])),
            Recurrence(g; modifiers = (Scale(0.9),)),
        )
        @test CR.uses_adjoint(op, CR.Run())
        @test pullback_matches(op, recargs(ones(2, 4), nothing, ones(2, 2))...)
    end
    # The constructor records at debug level the part that sends the operator
    # there.
    note(; kwargs...) = (empty!(CR._PLAIN_NOTED); Recurrence(g; kwargs...))
    @test_logs (
        :debug, r"Mapped has no pullback!",
    ) min_level = Base.CoreLogging.Debug note(modifiers = (Mapped(halved),))
    @test_logs (
        :debug, r"PlainMix has no pullback!",
    ) min_level = Base.CoreLogging.Debug note(coupling = PlainMix(K))
    @test_logs (
        :debug, r"PlainScale has no pullback!",
    ) min_level = Base.CoreLogging.Debug note(
        modifiers = (CR.Transform(clamp, 0.0, 9.0), PlainScale(0.9))
    )
    @test_logs min_level = Base.CoreLogging.Debug note(
        modifiers = (CR.Transform(clamp, 0.0, 9.0),)
    )
    @test_logs min_level = Base.CoreLogging.Debug note(
        modifiers = (PoolDepletion([30.0, 40.0]),)
    )
    # A `Derived` map that holds floats is named as the cause.
    scaled = let c = 2.0
        x -> c * x
    end
    @test_logs (
        :debug, r"Transform has a Derived map that holds floats",
    ) min_level = Base.CoreLogging.Debug note(
        modifiers = (CR.Transform(+, Derived(scaled, 0.5)),)
    )
    @test_logs (
        :debug, r"Depletion has a Derived map that holds floats",
    ) min_level = Base.CoreLogging.Debug note(
        modifiers = (CR.Depletion(Derived(scaled, 25.0)),)
    )
    # A depletion is named by its form when the form has no adjoint.
    struct VecForm
        w::Vector{Float64}
    end
    function CR.step(::VecForm, θ, v, s)
        y = min(v * θ.w[1], s)
        return y, s - y
    end
    @test CR._part_why(CR.Depletion(50.0, VecForm([1.0]))) ==
        "VecForm holds floats in a field that is not a parameter"
    # Roles the rule does not call pass the adjoint check.
    @test CR._adjoint_found(CR.Transform(clamp, 0.0, 1.0), CR.Init())
    # A `pullback!` method opts a modifier in, and declaring `uses_adjoint`
    # overrides it.
    struct Scaled{A}
        a::A
    end
    CR.forward!(m::Scaled, ::CR.Step, v, s, t) = (v .*= m.a; nothing)
    rs = Recurrence(g; modifiers = (Scaled(0.5),))
    @test CR._modifier_adjoint(Scaled(0.5)) === :none
    CR.pullback!(grads, m::Scaled, ::CR.Step, v, s, t) = (
        grads.v .*= m.a; nothing
    )
    @test CR.uses_adjoint(Scaled(0.5), CR.Step())
    # Only the roles an operator's rule calls are derived.
    @test !CR._has_pullback(Scaled(0.5), CR.Init())
    @test CR.uses_adjoint(rs, CR.Run())
    @test val(rs) == [Val{:rule}]
    # Declared without, the step takes plain AD again.
    CR.uses_adjoint(::Scaled, ::CR.Step) = false
    @test CR._modifier_adjoint(Scaled(0.5)) === :none
    # A step's `pullback!` whose value is typed as a vector is not found by
    # the method lookup, so the operator takes plain AD; declaring it opts
    # in.
    struct TypedVec{A}
        a::A
    end
    CR.forward!(m::TypedVec, ::CR.Step, v, s, t) = (v .*= m.a; nothing)
    function CR.pullback!(
            grads, m::TypedVec, ::CR.Step, v::AbstractVector, s, t
        )
        CR.add_cotangent!(CR.cotangent(grads.piece, :a), sum(grads.v .* v))
        grads.v .*= m.a
        return nothing
    end
    @test CR._modifier_adjoint(TypedVec(0.5)) === :none
    CR.uses_adjoint(::TypedVec, ::CR.Step) = true
    @test CR._modifier_adjoint(TypedVec(0.5)) === :pullback
    rv = Recurrence(g; modifiers = (TypedVec(0.5),))
    @test pullback_matches(rv, recargs(ones(2, 4), nothing, ones(2, 2))...)

    # A function stored in a pure step: a plain function or a callable
    # singleton keeps the rule, a closure that captures a float takes plain
    # AD, as the local derivative does not reach its captured value.
    struct MapBy{F, T}
        f::F
        a::T
    end
    CR.step(m::MapBy, θ, v, s) = (θ.a * θ.f(v), s)
    CR.init(::MapBy, θ, history) = 0
    struct Halve end
    (::Halve)(x) = x / 2
    shift(b) = x -> x + b
    count_up(n::Int) = x -> x + n
    for (f, rule) in (
            (sqrt, true), (Halve(), true), (count_up(2), true),
            (shift(0.5), false), (shift([0.5]), false), (
                Base.Fix1(*, 2.0), false,
            ),
        )
        op = Recurrence(g; modifiers = (MapBy(f, 0.9),))
        @test CR._step_rule(MapBy(f, 0.9)) == rule
        @test CR.uses_adjoint(op, CR.Run()) == rule
        @test val(op) == [Val{rule ? :rule : :plain}]
    end
    # Integer ranges and arrays are structure, not parameters, for the gate.
    # A whole-step modifier, as it reads the stratum index.
    struct Pick{I, T}
        idx::I
        a::T
    end
    function CR.forward!(m::Pick, ::CR.Step, v, s, t)
        for k in eachindex(v, s)
            v[k] = k in m.idx ? m.a * v[k] : v[k]
        end
        return nothing
    end
    function CR.pullback!(grads, m::Pick, ::CR.Step, v, s, t)
        for k in eachindex(v, s)
            k in m.idx || continue
            CR.add_cotangent!(CR.cotangent(grads.piece, :a), grads.v[k] * v[k])
            grads.v[k] *= m.a
        end
        return nothing
    end
    for idx in (
            1:2, 1:2:3, Base.OneTo(2), [1, 2], [1:1, 2:2], [[1], [2]], (
                1:1, 2:2,
            ),
        )
        op = Recurrence(g; modifiers = (Pick(idx, 0.5),))
        @test CR._ok(typeof(idx))
        @test val(op) == [Val{:rule}]
    end
    @test pullback_matches(
        Recurrence(g; modifiers = (Pick(2:2, 0.5),)),
        recargs(ones(2, 4), nothing, ones(2, 2))...
    )
    # A pure step needs no rebuild of its type: a keyword-only constructor,
    # a field typed `Float64` and a constructor that transforms its argument
    # all take the rule, as the derivative is taken in the parameters read.
    struct ScaleKw
        a::Float64
        ScaleKw(; a) = new(a)
    end
    struct Doubled{T}
        a::T
        Doubled(a::T) where {T} = new{T}(2a)
    end
    for M in (ScaleKw, Doubled)
        @eval CR.step(::$M, θ, v, s) = (θ.a * v, s)
        @eval CR.init(::$M, θ, history) = 0
    end
    for m in (ScaleKw(; a = 0.5), Doubled(0.5))
        op = @test_logs min_level = Base.CoreLogging.Debug Recurrence(
            g; modifiers = (m,)
        )
        @test CR._modifier_adjoint(m) === :pullback
        @test CR.uses_adjoint(op, CR.Run())
        @test val(op) == [Val{:rule}]
        @inferred Recurrence(g, I, (m,))
    end
    m̄ = (; a = Ref(0.0))
    CR._step_pullback(
        (; piece = m̄, v = 1.0, s = 0.0), Doubled(0.5), 2.0, 0.0, 1, 1
    )
    @test m̄.a[] ≈ 2.0
    # A rebuild through `constructorof` keeps the parts.
    op = Recurrence(g; modifiers = (Doubled(0.5),))
    op = ConstructionBase.setproperties(op; modifiers = (CR.Transform(+, 1.0),))
    @test CR.uses_adjoint(op, CR.Run())
    # A field of abstract type may hold floats out of reach, so plain AD.
    struct Loose
        a::Any
    end
    CR.step(::Loose, θ, v, s) = (θ.a * v, s)
    CR.init(::Loose, θ, history) = 0
    @test CR._modifier_adjoint(Loose(0.5)) === :none

    # A depletion form written as a pure step takes the rule through the
    # local derivative of its step in `(v, s)`, the population and its own
    # float scalars, its exponent among them.
    struct LinearRate{T, A}
        c::T
        α::A
    end
    function CR.step(::LinearRate, θ, v, s)
        y = θ.c * v * max(s, 0)^θ.α / θ.N
        return y, s - y
    end
    f = LinearRate(0.7, 1.2)
    grads = (; piece = (; c = Ref(0.0), α = Ref(0.0)), v = 0.3, s = 0.6)
    got = CR._form_pullback(grads, f, 2.0, 40.0, 50.0)
    ref = ReferenceAD.gradient(collect((2.0, 40.0, 50.0, 1.2, 0.7))) do x
        y, s′ = CR._draw(LinearRate(x[5], x[4]), x[1], x[2], x[3])
        return 0.3 * y + 0.6 * s′
    end
    @test [got..., grads.piece.α[], grads.piece.c[]] ≈ ref
    for op in (
            Recurrence(g; modifiers = (CR.Depletion(50.0, f),)),
            Recurrence(
                g; modifiers = (
                    CR.Depletion(
                        50.0, LinearRate(0.7, 1.0),
                        CR.Flow(:S => 0, 0.5; form = CR.Truncate())
                    ),
                )
            ),
        )
        @test CR.uses_adjoint(op, CR.Run())
        @test val(op) == [Val{:rule}]
        @test pullback_matches(op, recargs(ones(2, 4), nothing, ones(2, 2))...)
    end
    # A form whose floats sit in a field that is not a parameter sends the
    # operator to plain AD.
    empty!(CR._PLAIN_NOTED)
    op = @test_logs (
        :debug, r"VecForm holds floats",
    ) min_level = Base.CoreLogging.Debug Recurrence(
        g; modifiers = (CR.Depletion(50.0, VecForm([0.7])),)
    )
    @test !CR.uses_adjoint(op, CR.Run())

    # Dual numbers and BigFloat take the plain path.
    r = Recurrence(g)
    @test CR._gate(r, ones(4), nothing, ones(2), nothing, 1, nothing)
    @test !CR._gate(
        r, ForwardDiff.Dual(1.0, 1.0), nothing, ones(2), nothing, 1, nothing
    )
    @test !CR._gate(r, big.(ones(4)), nothing, ones(2), nothing, 1, nothing)
end

@testitem "Adjoint: user operators declare their adjoint" setup = [AdjointCheck] begin
    using ComposableRecurrences
    struct Twice <: CR.AbstractOperator end
    CR.forward(::Twice, ::CR.Run, x) = (2 .* x, nothing)
    @test !CR.uses_adjoint(Twice(), CR.Run())
    @test Base.return_types(CR._route_val, (Twice, Vector{Float64})) == [
        Val{:plain},
    ]
    function CR.pullback!(grads, ::Twice, ::CR.Run, cache)
        only(grads.args) .+= 2 .* grads.y
        return nothing
    end
    @test CR.uses_adjoint(Twice(), CR.Run())
    @test Base.return_types(CR._route_val, (Twice, Vector{Float64})) == [
        Val{:rule},
    ]
    @test Twice()(ones(2)) == [2.0, 2.0]
end

@testitem "Adjoint: a declared adjoint without a pullback! throws" setup = [AdjointCheck] begin
    using ComposableRecurrences
    # Declared for a role with no `pullback!` method: the reverse pass
    # throws the `MethodError` of the missing method.
    struct Halved end
    function CR.forward!(::Halved, ::CR.Step, v, s, t)
        v ./= 2
        return nothing
    end
    CR.uses_adjoint(::Halved, ::CR.Step) = true
    args = recargs(ones(2, 4), nothing, ones(2, 2))
    r = Recurrence([0.3, 0.2]; modifiers = (Halved(),))
    @test Base.return_types(CR._route_val, typeof.((r, args...))) == [
        Val{:rule},
    ]
    @test_throws MethodError pullback_matches(r, args...)
    struct Thrice <: CR.AbstractOperator end
    CR.forward(::Thrice, ::CR.Run, x) = (3 .* x, nothing)
    CR.uses_adjoint(::Thrice, ::CR.Run) = true
    grads = (; piece = nothing, y = ones(2), args = (zeros(2),))
    @test_throws MethodError CR._run_pullback!(grads, Thrice(), nothing)
end

@testitem "Adjoint: the plain-AD reason is a debug record at construction only" setup = [AdjointModifiers] begin
    using ComposableRecurrences
    # A modifier without an adjoint: the constructor records the plain path
    # at debug level, and calls log nothing.
    empty!(CR._PLAIN_NOTED)
    r = @test_logs (
        :debug, r"Mapped",
    ) min_level = Base.CoreLogging.Debug Recurrence(
        [0.2, 0.3]; modifiers = (Mapped(halved),)
    )
    @test_logs min_level = Base.CoreLogging.Debug r(ones(4); history = ones(2))
    @test_logs min_level = Base.CoreLogging.Debug r(
        ones(4); history = ones(2), record = CR.Resume()
    )
end

@testitem "Adjoint: cotangent helpers" setup = [AdjointCheck] begin
    using ComposableRecurrences
    @test CR.cotangent(nothing, :a) === nothing
    @test CR.cotangent((; a = [1.0]), :a) == [1.0]
    x̄ = Ref(1.0)
    CR.add_cotangent!(x̄, 2.0, 3)
    @test x̄[] == 3.0
    x̄ = zeros(2, 2)
    CR.add_cotangent!(x̄, 2.0, 1, 2)
    @test x̄[1, 2] == 2.0
    CR.add_cotangent!((; x = x̄), 1.0, 1, 2)
    @test x̄[1, 2] == 3.0
    @test CR.add_cotangent!(nothing, 1.0, 1) === nothing
    # A structured matrix's mirror keeps its structure: only stored entries
    # take a cotangent.
    d̄ = (; diag = zeros(2))
    CR._add_entry!(d̄, Diagonal(ones(2)), 1.5, 2, 2)
    CR._add_entry!(d̄, Diagonal(ones(2)), 1.0, 1, 2)
    @test d̄.diag == [0.0, 1.5]
    K = sparse([1.0 0.0; 0.5 1.0])
    K̄ = (; nzval = zeros(3))
    CR._add_entry!(K̄, K, 2.0, 2, 1)
    CR._add_entry!(K̄, K, 1.0, 1, 2)
    @test K̄.nzval == [0.0, 2.0, 0.0]
end

@testitem "Adjoint: NoAdjoint takes the plain path" begin
    using ComposableRecurrences
    using ComposableRecurrences: NoAdjoint
    CR = ComposableRecurrences
    r = Recurrence([0.2, 0.3])
    n0 = CR._PULLBACK_CALLS[]
    @test NoAdjoint(r)(ones(4); history = ones(2)) == r(
        ones(4); history = ones(2)
    )
    y, st = NoAdjoint(r)(ones(4); history = ones(2), record = CR.Resume())
    y2, st2 = r(ones(4); history = ones(2), record = CR.Resume())
    @test y == y2 && st.history == st2.history && st.t == st2.t
    c = Convolution([0.5, 0.5])
    @test NoAdjoint(c)(ones(3)) == c(ones(3))
    @test CR._PULLBACK_CALLS[] == n0
end

@testitem "Adjoint: buffers follow the input's array type" setup = [AdjointCheck] begin
    using ComposableRecurrences
    # An array type whose `similar` keeps the wrapper, standing in for a
    # device array: every buffer and cotangent must be allocated like it.
    struct Wrapped{T, N} <: AbstractArray{T, N}
        a::Array{T, N}
    end
    Base.size(w::Wrapped) = size(w.a)
    Base.getindex(w::Wrapped, i::Int...) = w.a[i...]
    Base.setindex!(w::Wrapped, v, i::Int...) = (w.a[i...] = v)
    Base.similar(w::Wrapped, ::Type{T}, dims::Dims) where {T} = Wrapped(
        similar(w.a, T, dims)
    )
    unwrap(x::Wrapped) = x.a
    unwrap(x) = x

    rng = Xoshiro(2)
    S, L, T = 2, 3, 5
    r = Recurrence(
        rand(rng, L); coupling = rand(rng, S, S),
        modifiers = (CR.Depletion(40.0),)
    )
    R, h = 0.5 .+ rand(rng, S, T), 1 .+ rand(rng, S, L)
    y, c = CR._run_forward(r, R, nothing, Wrapped(h), nothing, 1, nothing)
    @test c.H isa Wrapped && c.pr.P isa Wrapped && c.pr.X isa Wrapped
    @test only(c.rec).V isa Wrapped
    yref, cref = CR._run_forward(r, R, nothing, h, nothing, 1, nothing)
    @test unwrap(y) ≈ yref
    ȳ = randn(rng, S, T)
    h̄, h̄ref = zeros(S, L), zeros(S, L)
    args(h̄) = (nothing, nothing, h̄, nothing, nothing, nothing)
    CR._run_pullback!((; piece = nothing, y = ȳ, args = args(h̄)), r, c)
    CR._run_pullback!((; piece = nothing, y = ȳ, args = args(h̄ref)), r, cref)
    @test h̄ ≈ h̄ref

    c = Convolution(rand(rng, 3))
    x = rand(rng, S, T)
    y, cache = CR._run_forward(
        c, Wrapped(x), true, nothing, nothing, 1, nothing
    )
    @test cache.X isa Wrapped
    @test unwrap(y) ≈ first(
        CR._run_forward(c, x, true, nothing, nothing, 1, nothing)
    )
end

@testitem "Adjoint: the default Init pullback skips a zero state cotangent" setup = [AdjointCheck] begin
    # A modifier with its own Init whose state never reaches the output: the
    # state cotangent is zero, so the derivative in the history is skipped.
    struct Capped{K}
        κ::K
    end
    # Counts the `init` calls on dual numbers, which only the derivative
    # makes.
    const DUAL_INITS = Ref(0)
    function CR.init(::Capped, θ, history)
        eltype(history) <: ForwardDiff.Dual && (DUAL_INITS[] += 1)
        return sum(history)
    end
    CR.step(::Capped, θ, v, s) = (v * θ.κ / (θ.κ + v), s)
    m, h = Capped(5.0), ones(3, 4)
    init_back(s̄) = (; piece = (; κ = Ref(0.0)), s = s̄, history = zeros(3, 4))
    zero_grads, one_grads = init_back(zeros(3)), init_back(ones(3))
    CR._init_back!(zero_grads, m, zeros(3), h, 1)
    @test DUAL_INITS[] == 0
    @test all(iszero, zero_grads.history)
    # A nonzero one takes the derivative.
    CR._init_back!(one_grads, m, zeros(3), h, 1)
    @test DUAL_INITS[] > 0
    @test one_grads.history ≈ ones(3, 4)
    r = Recurrence([0.3, 0.2, 0.1]; modifiers = (m,))
    @test pullback_matches(r, recargs(ones(3, 5), nothing, h)...)
end

@testitem "Adjoint: coupling pullbacks called directly" setup = [ReferenceAD, AdjointCheck] begin
    # `I` and `Diagonal` couplings have fused paths inside the recurrence
    # rule; their `Pressure` pullbacks are public and checked here.
    rng = Xoshiro(3)
    p, q̄ = randn(rng, 3), randn(rng, 3)
    for (C, m̄, θ) in (
            (2.5I, (; λ = Ref(0.0)), [2.5]),
            (Diagonal([0.5, 1.5, 2.0]), (; diag = zeros(3)), [0.5, 1.5, 2.0]),
        )
        rebuild(θ) = C isa UniformScaling ? θ[1] * I : Diagonal(θ)
        function pressure(θ, p)
            q = zeros(promote_type(eltype(θ), eltype(p)), 3)
            CR.forward!(rebuild(θ), CR.Pressure(), q, p, 1)
            return sum(q̄ .* q)
        end
        p̄ = zeros(3)
        CR.pullback!(
            (; piece = m̄, q = q̄, p = p̄), C, CR.Pressure(), nothing, p, 1
        )
        @test p̄ ≈ ReferenceAD.gradient(x -> pressure(θ, x), p)
        @test mirror_vec(m̄, C isa UniformScaling ? (; λ = 2.5) : C) ≈
            ReferenceAD.gradient(x -> pressure(x, p), θ)
    end
end

@testitem "Adjoint: dense coupling pullback with every mirror" setup = [AdjointCheck] begin
    # A dense matrix takes its fast loop for a matrix mirror, a wrapped one
    # or none, and the generic loop for any other mirror; all agree.
    rng = Xoshiro(4)
    C, p, q̄ = randn(rng, 3, 3), randn(rng, 3), randn(rng, 3)
    p̄ref = transpose(C) * q̄
    C̄ref = q̄ * transpose(p)
    for (m̄, read) in (
            (zeros(3, 3), identity), ((; x = zeros(3, 3)), m -> m.x),
            (view(zeros(3, 3), :, :), identity), (nothing, nothing),
        )
        p̄ = zeros(3)
        CR.pullback!(
            (; piece = m̄, q = q̄, p = p̄), C, CR.Pressure(), nothing, p, 1
        )
        @test p̄ ≈ p̄ref
        read === nothing || @test read(m̄) ≈ C̄ref
    end
    # Mismatched sizes are an error, not a read past the end.
    @test_throws DimensionMismatch CR.pullback!(
        (
            ; piece = zeros(2, 2), q = q̄, p = zeros(3),
        ), C, CR.Pressure(), nothing, p, 1
    )
    @test_throws DimensionMismatch CR.pullback!(
        (
            ; piece = nothing, q = q̄, p = zeros(2),
        ), C, CR.Pressure(), nothing, p, 1
    )
    @test_throws "their cotangent 2" CR.pullback!(
        (
            ; piece = nothing, q = q̄, p = zeros(2),
        ), C, CR.Pressure(), nothing, p, 1
    )
    @test_throws "pressures are 3 and 2" CR.forward!(
        C, CR.Pressure(), zeros(3), zeros(2), 1
    )
end

@testitem "Adjoint: time-varying dense coupling pullback with every mirror" setup = [AdjointCheck] begin
    # A dense 3-array read at time `t` takes its fast loop for a 3-array
    # mirror, a wrapped one or none, and the generic loop for any other
    # mirror; all agree with the slice's transposed product.
    rng = Xoshiro(5)
    X, p, q̄ = randn(rng, 3, 3, 4), randn(rng, 3), randn(rng, 3)
    C, t = TimeVarying(X), 2
    p̄ref = transpose(X[:, :, t]) * q̄
    X̄ref = q̄ * transpose(p)
    for (m̄, read) in (
            ((; x = zeros(3, 3, 4)), m -> m.x),
            ((; x = (; x = zeros(3, 3, 4))), m -> m.x.x),
            ((; x = view(zeros(3, 3, 4), :, :, :)), m -> m.x),
            ((; x = nothing), nothing), (nothing, nothing),
        )
        p̄ = zeros(3)
        CR.pullback!(
            (; piece = m̄, q = q̄, p = p̄), C, CR.Pressure(), nothing, p, t
        )
        @test p̄ ≈ p̄ref
        read === nothing || @test read(m̄)[:, :, t] ≈ X̄ref
        read === nothing || @test iszero(read(m̄)[:, :, 1])
    end
    # Mismatched sizes are an error, not a read past the end.
    @test_throws DimensionMismatch CR.pullback!(
        (
            ; piece = (; x = zeros(2, 2, 4)), q = q̄, p = zeros(3),
        ), C, CR.Pressure(),
        nothing, p, t
    )
    @test_throws DimensionMismatch CR.pullback!(
        (
            ; piece = nothing, q = q̄, p = zeros(2),
        ), C, CR.Pressure(), nothing, p, t
    )
    @test_throws "their cotangent 2" CR.pullback!(
        (
            ; piece = nothing, q = q̄, p = zeros(2),
        ), C, CR.Pressure(), nothing, p, t
    )
    @test_throws BoundsError CR.pullback!(
        (
            ; piece = nothing, q = q̄, p = zeros(3),
        ), C, CR.Pressure(), nothing, p, 5
    )
end

@testitem "Adjoint: coupling pullback on a matrix view and a time-varying view" setup = [AdjointCheck] begin
    # A coupling that is not a dense `Array` takes the generic loop; its
    # cotangents match the transposed products.
    rng = Xoshiro(6)
    A, X = randn(rng, 3, 3), randn(rng, 3, 3, 4)
    p, q̄, t = randn(rng, 3), randn(rng, 3), 2
    for (C, M, m̄, read) in (
            (view(A, :, :), A, zeros(3, 3), identity),
            (
                TimeVarying(view(X, :, :, :)),
                X[:, :, t],
                (; x = zeros(3, 3, 4)),
                m -> m.x[:, :, t],
            ),
        )
        p̄ = zeros(3)
        CR.pullback!(
            (; piece = m̄, q = q̄, p = p̄), C, CR.Pressure(), nothing, p, t
        )
        @test p̄ ≈ transpose(M) * q̄
        @test read(m̄) ≈ q̄ * transpose(p)
    end
end

@testitem "Adjoint: the local step's dual numbers compare by value" begin
    using ComposableRecurrences
    using ForwardDiff: ForwardDiff, Dual, Partials, Tag
    const CR = ComposableRecurrences
    # A seeded zero is zero to the local step, whatever its partials. Each
    # check here fails where a tie is broken by the partials.
    D = Dual{typeof(Tag(CR._StepTag(), Float64)), Float64, 2}
    z = zero(D)
    x, x⁻ = D(0.0, Partials((1.0, 0.0))), D(0.0, Partials((-1.0, 0.0)))
    y = D(0.0, Partials((0.0, 1.0)))
    @test !(x > z)
    @test !(x > 0)
    @test !(0.0 < x)
    @test !(x⁻ < z)
    @test x⁻ >= z
    @test x <= 0.0
    @test x == z
    @test x == 0
    @test x == y
    @test !(y < x)
    @test isequal(x, 0.0)
    @test iszero(x)
    @test !isless(z, x)
    # `clamp` takes `Base`'s branch, the value itself, at either bound.
    @test ForwardDiff.partials(clamp(x⁻, z, one(D))) == Partials((-1.0, 0.0))
    u = D(1.0, Partials((1.0, 0.0)))
    @test ForwardDiff.partials(clamp(u, z, one(D))) == Partials((1.0, 0.0))
    # Against a dual number of another tag a local one reads as its value,
    # and the other compares as `ForwardDiff` compares it with a float; these
    # guard the mixed-tag methods rather than the tie.
    O = Dual{typeof(Tag(sin, Float64))}
    for o in (O(0.0, 1.0), O(0.0, -1.0), O(1.0, 0.0))
        @test (x < o) == (0.0 < o)
        @test (o < x) == (o < 0.0)
        @test (x <= o) == (0.0 <= o)
        @test (o == x) == (o == 0.0)
    end
end

@testitem "Adjoint: the starting state sees an Init method defined later" begin
    using ComposableRecurrences
    const CR = ComposableRecurrences
    # The method lookup folds per world age, so an `Init` method defined
    # after the first starting state is found by the next.
    struct LateInit end
    CR.forward!(::LateInit, ::CR.Step, v, s, t) = nothing
    s, h = fill(2.0, 2), ones(2, 3)
    CR._init!(LateInit(), s, h, 1)
    @test s == zeros(2)
    @eval function CR.forward!(::LateInit, ::CR.Init, s, history)
        s .= 1
        return nothing
    end
    Base.invokelatest(CR._init!, LateInit(), s, h, 1)
    @test s == ones(2)
end

@testitem "Adjoint: local derivatives take the step's branch at a tie" setup = [
    ReferenceAD,
    AdjointCheck,
] begin
    using ComposableRecurrences
    # Pure steps without a pullback that divide by a value guarded at zero.
    # At a tie the step takes the guard, and a local derivative that read its
    # seeded zero as positive would divide zero by zero. The reference is
    # ForwardDiff's Jacobian just below the tie, where its dual numbers take
    # the guard as the floats do.
    or_one(x) = x > 0 ? x : one(x)
    δ = 1.0e-10
    # Pointwise: the value damped by a share of its stratum's past total,
    # kept as the state, with the share a scalar, per stratum or by time.
    struct Damp{A}
        a::A
    end
    function CR.step(::Damp, θ, v, s)
        v′ = v * (1 - θ.a * s / or_one(s + v))
        return v′, s + v′
    end
    CR.init(::Damp, θ, history) = 0
    shares = (0.4, PerStratum([0.4, 0.6]), TimeVarying([0.4, 0.5, 0.6]))
    for m in map(Damp, shares)
        @test CR.ispointwise(m)
        a = CR.param(m.a, 2, 3)
        J = ReferenceAD.jacobian([-δ, 0.0, a]) do x
            collect(CR.step(m, (; a = x[3]), x[1], x[2]))
        end
        m̄ = zero_mirror(m)
        got = CR._step_pullback(
            (; piece = m̄, v = 0.3, s = 0.7), m, 0.0, 0.0, 3, 2
        )
        @test all(isfinite, got)
        @test collect(got) ≈ transpose(J)[1:2, :] * [0.3, 0.7] atol = 1.0e-8
    end
    # A group: a share `b` of three values moved to them by their part of
    # the total.
    struct Mix{B}
        b::B
    end
    CR.blocks(::Mix) = (3, 0)
    CR.isstateless(::Mix) = true
    function CR.step(::Mix, θ, v, s)
        tot = or_one(sum(v))
        return map(w -> (1 - θ.b) * w + θ.b * w^2 / tot, v), nothing
    end
    m = Mix(0.3)
    J = ReferenceAD.jacobian([fill(-δ, 3); 0.3]) do x
        collect(first(CR.step(m, (; b = x[4]), Tuple(x[1:3]), nothing)))
    end
    v̄ = (0.3, -0.2, 0.5)
    ref = transpose(J) * collect(v̄)
    m̄ = zero_mirror(m)
    got, _ = CR._block_back(
        (; piece = m̄, v = v̄, s = ()), m, (0.0, 0.0, 0.0), (), 1, 1
    )
    @test all(isfinite, got)
    @test collect(got) ≈ ref[1:3] atol = 1.0e-8
    @test m̄.b[] ≈ ref[4] atol = 1.0e-8
    # A `Transform` without a local rule, through its own local
    # derivative, and a guard written with `iszero`.
    f(v, a) = v > 0 ? a * v^2 / v : 2 * a * v
    @test collect(CR._forward_derivative(f, 0.0, 0.4)) == [0.8, 0.0]
    g(v, a) = iszero(v) ? 2 * a * v : a * v^2 / v
    @test collect(CR._forward_derivative(g, 0.0, 0.4)) == [0.8, 0.0]
    # The Jacobian a piece's pullback is checked against.
    @test CR._check_jacobian(z -> [f(z[1], z[2])], [0.0, 0.4]) == [0.8 0.0]
end

@testitem "Recurrence: a Pairwise kernel must be strata × strata × lags" begin
    using ComposableRecurrences
    @test_throws ArgumentError Recurrence(Pairwise(ones(2, 2)))
end

@testitem "Adjoint: a call with its trace against ForwardDiff" setup = [AdjointCheck] begin
    using ComposableRecurrences
    # The trace's cotangent through the records, for a pure step's trace, a
    # built-in's and a whole-step modifier's default, with
    # `record = CR.Resume()` too.
    # A pointwise modifier whose state decays and gathers what passes it.
    struct Decay{A}
        a::A
    end
    CR.step(::Decay, θ, v, s) = (v, θ.a * s + v)
    CR.init(::Decay, θ, history) = 0
    CR.trace(::Decay, θ, v, s, v′, s′) = (s′,)
    function CR.step_pullback(::Decay, θ, v, s, v̄, s̄)
        return v̄ + s̄, θ.a * s̄, (; a = s̄ * s)
    end
    # Two values and two state entries per group.
    struct Keep{A}
        a::A
    end
    CR.blocks(::Keep) = (2, 2)
    function CR.step(::Keep, θ, v, s)
        return (v[1] * θ.a, v[2] + s[1]), (s[1] + v[1], s[2] + v[2])
    end
    CR.init(::Keep, θ, history) = 0
    CR.trace(::Keep, θ, v, s, v′, s′) = s′
    function CR.step_pullback(::Keep, θ, v, s, v̄, s̄)
        v̄1, v̄2 = v̄
        s̄1, s̄2 = s̄
        v̄0, s̄0 = (v̄1 * θ.a + s̄1, v̄2 + s̄2), (v̄2 + s̄1, s̄2)
        return v̄0, s̄0, (; a = v̄1 * v[1])
    end
    g, R, h = [
            0.5, 0.3,
        ], [1.0 + 0.1 * sin(k + t) for k in 1:4, t in 1:6], ones(4, 2)
    K = [0.0 0.2 0.1 0.0; 0.1 0.0 0.0 0.2; 0.2 0.1 0.0 0.1; 0.0 0.1 0.2 0.0]
    leaky = CR.Depletion(
        PerStratum([80.0, 120.0, 90.0, 100.0]), CR.Hazard(
            ; weights = (S = 1, V = 0.3)
        ),
        CR.Flow(:S => :V, 2.0; form = CR.Truncate()), CR.Flow(:V => :S, 0.1);
        pools = (:S, :V)
    )
    cases = (
        Recurrence(
            g; modifiers = (
                Decay(0.6), CR.Transform(+, 0.1), CR.Depletion(80.0),
            )
        ),
        Recurrence(g; modifiers = (Keep(0.8), leaky)),
        Recurrence(
            g; modifiers = (
                CR.Redistribute(K, fill(0.2, 4, 6)),
                CR.Depletion(PerStratum([60.0, 70.0, 80.0, 90.0])),
            )
        ),
    )
    for r in cases, op in (CR._WithTrace(r), CR._WithTrace(CR._WithState(r)))
        @test pullback_matches(op, recargs(R, nothing, h)...)
    end
    # A trace without a cotangent, whole or for one modifier, leaves the
    # pullback of the call without it.
    r = first(cases)
    args = recargs(R, nothing, h)
    y, cache = CR._run_forward(r, args...)
    ȳ = randn(Xoshiro(3), size(y))
    plain = zero_mirror((r, args...))
    CR._run_pullback!(
        (; piece = first(plain), y = ȳ, args = Base.tail(plain)), r, cache
    )
    w = CR._WithTrace(r)
    (_, tr), _ = CR._run_forward(w, args...)
    for tr̄ in (
            nothing, (
                ; modifiers = (nothing, nothing, zero(last(tr.modifiers))),
            ),
        )
        ms = zero_mirror((w, args...))
        _, cache = CR._run_forward(w, args...)
        grads = (; piece = first(ms), y = (ȳ, tr̄), args = Base.tail(ms))
        CR._run_pullback!(grads, w, cache)
        @test mirror_vec(ms, (w, args...)) ≈ mirror_vec(plain, (r, args...))
    end
    # A ward without a draw: each flow's amount, with every form.
    ward = CR.Depletion(
        CR.Flow(1 => 2, 0.3), CR.Flow(1 => 0, 0.2; form = CR.Share()),
        CR.Flow(2 => 0, 1.5; form = CR.Truncate(0.2)),
        CR.Flow(2 => 1, 0.4; form = CR.Truncate()),
        CR.Flow(0 => 2, 0.6; form = CR.Truncate()); pools = (:A, :B)
    )
    r = Recurrence([1.0]; modifiers = (ward,))
    adm = [4.0 6.0 2.0 0.0 3.0 1.0; 0.0 0.0 0.0 0.0 0.0 0.0]
    for op in (CR._WithTrace(r), CR._WithTrace(CR._WithState(r)))
        @test pullback_matches(op, recargs(true, adm, zeros(2, 1); stop = 6)...)
    end
end

@testitem "Adjoint: Recurrence window pullbacks against a naive loop" begin
    using ComposableRecurrences, LinearAlgebra, Random
    CR = ComposableRecurrences
    rng = Xoshiro(3)
    L, S, t, a = 4, 2, 3, 0.7
    H = rand(rng, L + 6, S)
    g = rand(rng, L)
    G = rand(rng, S, L)
    for k in 1:S
        # The window's and the kernel's cotangents, one lag at a time.
        H̄0, kbuf0 = rand(rng, size(H)...), rand(rng, L)
        H̄, kbuf = copy(H̄0), copy(kbuf0)
        CR._window_back!(kbuf, g, a, H, H̄, t, L, k)
        @test kbuf ≈ kbuf0 .+ a .* H[t:(t + L - 1), k]
        @test H̄[t:(t + L - 1), k] ≈ H̄0[t:(t + L - 1), k] .+ a .* g
        H̄ = copy(H̄0)
        CR._window_back!(nothing, g, a, H, H̄, t, L, k)
        @test H̄[t:(t + L - 1), k] ≈ H̄0[t:(t + L - 1), k] .+ a .* g
        # An empty kernel leaves both untouched.
        H̄ = copy(H̄0)
        CR._window_back!(kbuf, g, a, H, H̄, t, 0, k)
        @test H̄ == H̄0
        # A shared kernel's cotangent has a column per stratum, a
        # per-stratum kernel's a row.
        H̄, Kb = copy(H̄0), zeros(L, S)
        CR._kernel_back_at!(Kb, nothing, g, a, H, H̄, t, t, L, k)
        @test Kb[:, k] ≈ a .* H[t:(t + L - 1), k]
        @test H̄[t:(t + L - 1), k] ≈ H̄0[t:(t + L - 1), k] .+ a .* g
        H̄, Kb = copy(H̄0), zeros(S, L)
        CR._kernel_back_at!(Kb, nothing, PerStratum(G), a, H, H̄, t, t, L, k)
        @test Kb[k, :] ≈ a .* H[t:(t + L - 1), k]
        @test H̄[t:(t + L - 1), k] ≈ H̄0[t:(t + L - 1), k] .+ a .* G[k, :]
    end
    # A kernel cotangent held as a view adds in place, as a `Vector` does.
    ḡ, kb = view(zeros(L + 1), 2:(L + 1)), rand(rng, L, S)
    CR._kernel_finish!(ḡ, kb)
    @test ḡ ≈ [sum(kb[L + 1 - i, :]) for i in 1:L]
    coverage = Base.JLOptions().code_coverage != 0
    @test (@allocated CR._kernel_finish!(ḡ, kb)) == 0 skip = coverage
end

@testitem "Recurrence: the run buffer zeroes only the history rows its history does not load" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    # A generic array allocates by `similar`, a CPU array directly. A
    # history of one value leaves the first of two history rows to zero.
    for h in (1:1, [1.0])
        H = CR._buffer(h, Float64, 2, 3, 1)
        @test size(H) == (5, 1)
        @test all(iszero, H[1:1, :])
        @test CR._load_history!(H, h, 2)[1:2, 1] == [0.0, 1.0]
    end
    # With no history every history row starts at zero.
    for h in (1:0, Float64[], zeros(2, 0))
        H = CR._buffer(h, Float64, 2, 3, size(h, 1) == 2 ? 2 : 1)
        @test all(iszero, H[1:2, :])
    end
end

@testitem "Adjoint: lazy host arrays reach the rule as arrays" setup = [AdjointCheck] begin
    using ComposableRecurrences, ForwardDiff, LinearAlgebra, SparseArrays
    V, M = Vector{Float64}, Matrix{Float64}
    span = typeof(range(0.1, 0.3; length = 3))
    # A range or a wrapper of an array becomes the `Array` of its values;
    # a struct follows its type parameters.
    for (T, D) in (
            (span, V), (typeof(LinRange(0.1, 0.3, 3)), V),
            (typeof(reshape(range(0.0, 1.0; length = 4), 2, 2)), M),
            (typeof(PermutedDimsArray(ones(2, 3), (2, 1))), M),
            (typeof(Symmetric(ones(2, 2))), M), (
                typeof(Hermitian(ones(2, 2))), M,
            ),
            (typeof(view(range(0.0, 1.0; length = 4), 2:3)), V),
            (Diagonal{Float64, span}, Diagonal{Float64, V}),
            (PerStratum{span}, PerStratum{V}), (
                Tuple{span, Int}, Tuple{V, Int},
            ),
        )
        @test CR._dense_type(T) === D
    end
    # Unchanged: what the gate takes as it is, sparse storage and an abstract
    # type.
    D1 = ForwardDiff.Dual{Nothing, Float64, 1}
    for T in (
            V, typeof(view(ones(4), 2:3)), typeof(
                Symmetric(sparse(ones(2, 2)))
            ),
            BitVector, AbstractVector,
        )
        @test CR._dense_type(T) === T
    end
    # A struct that fixes its field's type cannot hold the array.
    struct FixedSpan
        x::typeof(range(0.1, 0.3; length = 3))
    end
    @test CR._dense_type(FixedSpan) === FixedSpan
    g, R, h = [0.5, 0.3, 0.2], fill(1.1, 2, 6), ones(2, 3)
    depletion(N) = CR.Depletion(PerStratum(N))
    dense = Recurrence(
        g; coupling = [0.9 0.1; 0.1 0.9], modifiers = (depletion([80.0, 90.0]),)
    )
    lazy = Recurrence(
        range(0.5, 0.2; length = 3);
        coupling = Symmetric([0.9 0.1; 0.3 0.9]),
        modifiers = (depletion(80.0:10.0:90.0),)
    )
    args = recargs(PermutedDimsArray(permutedims(R), (2, 1)), nothing, h)
    @test (@inferred CR._route_val(lazy, args...)) === Val(:dense)
    @test (@inferred CR._route_val(dense, recargs(R, nothing, h)...)) === Val(
        :rule
    )
    op, rest... = @inferred CR._dense(lazy, args...)
    @test op.kernel isa V && op.coupling isa M && first(rest) isa M
    @test only(op.modifiers) isa typeof(only(dense.modifiers))
    @test CR._gate(op, rest...)
    @test CR.adjoint_call(lazy, args...) == CR.adjoint_call(op, rest...)
    # Dual numbers in a range stay plain, with no copy.
    dual = Recurrence(range(D1(0.5), D1(0.2); length = 3))
    @test CR._route_val(dual, recargs(R, nothing, h)...) === Val(:plain)
    @test !CR._hooked(dual, recargs(R, nothing, h)...)
end

@testitem "Adjoint: a call the gate stops names what stopped it" setup = [AdjointCheck] begin
    using ComposableRecurrences, ForwardDiff, LinearAlgebra, SparseArrays
    struct Wrapped{T} <: AbstractVector{T}
        x::Vector{T}
    end
    Base.size(v::Wrapped) = size(v.x)
    Base.getindex(v::Wrapped, i::Int) = v.x[i]
    g, R, h = [0.5, 0.3, 0.2], fill(1.1, 2, 6), ones(2, 3)
    args = recargs(R, nothing, h)
    # Building it says nothing at the default level.
    @test_logs min_level = Base.CoreLogging.Info Recurrence(Wrapped(g))
    r = Recurrence(Wrapped(g))
    @test CR._route_val(r, args...) === Val(:plain)
    @test CR._hooked(r, args...)
    @test only(CR._stopped_whys(r, args...)) ==
        "Recurrence.kernel is a $(Wrapped{Float64}), which the rule does not " *
        "take: pass an Array"
    # Once per signature, and once per message.
    empty!(CR._PLAIN_NOTED)
    empty!(CR._PLAIN_SEEN)
    @test_logs (
        :info, r"plain AD of the whole operator: Recurrence.kernel",
    ) CR._note_stopped(r, args...)
    @test_logs CR._note_stopped(r, args...)
    @test_logs CR._note_stopped(CR.NoAdjoint(r), args...)
    # An argument is named by its position, a nested field by its path.
    lazy = recargs(Wrapped(fill(1.1, 6)), nothing, ones(3))
    @test occursin(
        "argument 1 is a", only(CR._stopped_whys(Recurrence(g), lazy...))
    )
    sparse_c = Recurrence(g; coupling = Symmetric(sparse([0.9 0.1; 0.1 0.9])))
    @test occursin(
        r"Recurrence\.coupling is a .*Symmetric",
        only(CR._stopped_whys(sparse_c, args...))
    )
    nested = Recurrence(
        g; modifiers = (CR.Depletion(PerStratum(Wrapped([80.0, 90.0]))),)
    )
    @test occursin(
        r"Recurrence\.modifiers\.1\..*is a ",
        only(CR._stopped_whys(nested, args...))
    )
    # A range beside it, which the rule would copy, is not named.
    both = Recurrence(range(0.5, 0.2; length = 3); coupling = sparse_c.coupling)
    @test CR._route_val(both, args...) === Val(:plain)
    @test occursin("coupling", only(CR._stopped_whys(both, args...)))
    # A field of abstract type is named as such.
    struct Loose
        x::AbstractVector{Float64}
    end
    out = CR._stopped!(String[], Loose, "Loose")
    @test only(
        out
    ) == "Loose.x is of type AbstractVector{Float64}, which is not concrete"
    # A recurrence without a rule gives its construction-time reasons, and
    # nothing is logged for a number type no rule runs.
    struct Scaled
        a::Float64
    end
    CR.forward!(m::Scaled, ::CR.Step, v, s, t) = (v .*= m.a; nothing)
    plain = Recurrence(g; modifiers = (Scaled(0.9),))
    @test CR._stopped_whys(plain, args...) == CR._plain_whys(plain)
    @test !CR._hooked(Recurrence(g), recargs(big.(R), nothing, h)...)
end
