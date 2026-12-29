# Proof that the ReverseDiff rule fires: a `Recurrence` or `Convolution` call
# with tracked values runs the operator's `pullback!` once, and the same call
# under `NoAdjoint` runs none. The gradients of the rule are checked against
# the ForwardDiff reference by the registry's scenarios.
@testitem "ReverseDiff tape: the rule runs once per call, unless the call is NoAdjoint" tags = [:ad, :reversediff] begin
    using ComposableRecurrences
    using ComposableRecurrences: ComposableRecurrences as CR
    using ADTypes: AutoForwardDiff, AutoReverseDiff
    using DifferentiationInterface: gradient
    import ForwardDiff, ReverseDiff

    h0 = [1.0, 0.5, 0.2]
    x0 = [0.9, 1.1, 1.2, 0.8, 1.0, 1.3]
    k0 = [0.5, 0.3]
    on_gain(w) = θ -> sum(abs2, w(Recurrence(k0))(θ; history = h0))
    on_kernel(w) = θ -> sum(abs2, w(Recurrence(θ))(x0; history = h0))
    on_history(w) = θ -> sum(abs2, w(Recurrence(k0))(x0; history = θ))
    on_delay(w) = θ -> sum(abs2, w(Convolution(θ))(x0))
    cases = (
        (on_gain, x0), (on_kernel, k0), (on_history, h0), (on_delay, k0),
    )
    for (make, θ) in cases, (w, fires) in (
                (identity, true), (CR.NoAdjoint, false),
            )
        f = make(w)
        n0 = CR._PULLBACK_CALLS[]
        @test gradient(f, AutoReverseDiff(), θ) ≈ gradient(
            f, AutoForwardDiff(), θ
        )
        @test (CR._PULLBACK_CALLS[] > n0) == fires
    end
end

@testitem "ReverseDiff tape: growth of a wrapped array of parameters" tags = [:ad, :reversediff] begin
    using ComposableRecurrences, ForwardDiff, ReverseDiff
    using ComposableRecurrences: growth
    using LinearAlgebra: Diagonal
    using SparseArrays: sparse
    g, R = [0.1, 0.3, 0.4, 0.2], PerStratum([1.5, 1.2, 0.9])
    K = [0.8 0.1 0.1; 0.1 0.8 0.1; 0.1 0.1 0.8]
    couplings = (
        Diagonal, d -> Diagonal(view(d, 1:3)), d -> transpose(K .* d),
        d -> [K[i, j] * d[j] for i in 1:3, j in 1:3],
        d -> sparse([1, 2, 3, 1, 2, 3], [1, 2, 3, 2, 3, 1], vcat(d, d)),
    )
    # The gain is a constant, then a parameter as well.
    rate(C, d, R) = sum(growth(Recurrence(g; coupling = C(d)), R).rate)
    x = [1.0, 1.2, 0.5]
    for C in couplings,
            f in (d -> rate(C, d, R), d -> rate(C, d, PerStratum(2d)))

        ∇ = ForwardDiff.gradient(f, x)
        @test ReverseDiff.gradient(f, x) ≈ ∇
        # A compiled tape recorded at another point solves for the root again.
        tape = ReverseDiff.compile(ReverseDiff.GradientTape(f, [0.8, 0.9, 1.3]))
        @test ReverseDiff.gradient!(tape, x) ≈ ∇
    end
end

@testitem "ReverseDiff tape: a weight on lag 0 is solved for again on each replay" tags = [:ad, :reversediff_compiled] begin
    using ComposableRecurrences, ForwardDiff, ReverseDiff
    using ComposableRecurrences: growth, growth_gain
    using LinearAlgebra: Diagonal
    g, h, H = fill(0.1, 7), ones(7), ones(2, 7)
    day(w) = Recurrence(g; same_day = w)
    fs = (
        θ -> sum(day(θ[2])(θ[1]; history = h, stop = 3)),
        θ -> sum(day(0.6)(θ[1]; history = h, stop = 3)),
        θ -> sum(day(θ[2])(2.0; history = h, stop = 3)),
        θ -> sum(day(θ[2])(θ[1]; history = h, stop = 3, add = 0.5 * θ[1])),
        θ -> sum(day(θ[2])([θ[1], 1.2, θ[1]]; history = h)),
        θ -> sum(
            day(PerStratum([θ[2], 0.1]))(θ[1]; history = H, stop = 3)
        ),
        θ -> sum(
            Recurrence(g; same_day = θ[2], coupling = Diagonal([θ[1], 0.5]))(
                1.2; history = H, stop = 3
            )
        ),
        θ -> growth(day(θ[2]), θ[1]).rate,
        θ -> sum(growth(day(θ[2]), PerStratum([θ[1], 1.1])).rate),
        θ -> growth_gain(day(θ[2]), 0.1 * θ[1]),
    )
    # On the first and last points the chains end, on the others they do not.
    points = ([1.1, 0.2], [2.0, 0.6], [2.2, 0.7], [0.9, 0.3])
    for f in fs, recorded in points
        tape = ReverseDiff.compile(ReverseDiff.GradientTape(f, recorded))
        for x in points
            out = ReverseDiff.DiffResults.GradientResult(x)
            ReverseDiff.gradient!(out, tape, x)
            y, ∇ = f(x), ForwardDiff.gradient(f, x)
            @test ReverseDiff.DiffResults.value(out) ≈ y nans = true
            @test ReverseDiff.DiffResults.gradient(out) ≈ ∇ nans = true
        end
    end
end

@testitem "ReverseDiff tape: noise on a solved value is drawn again on each replay" tags = [:ad, :reversediff_compiled] begin
    using ComposableRecurrences, ForwardDiff, LinearAlgebra, ReverseDiff
    CR = ComposableRecurrences
    struct SolvedNoise{E}
        e::E
    end
    CR.isstateless(::SolvedNoise) = true
    CR.aftersolve(::SolvedNoise) = true
    CR.step(::SolvedNoise, θ, v, s) = (v + sqrt(v) * θ.e, nothing)
    g, h, K = [0.3, 0.2], ones(2, 2), [0.7 0.3; 0.2 0.8]
    noise(θ) = SolvedNoise(TimeVarying(θ[4:7]))
    pool(θ) = CR.Depletion(PerStratum([20.0, 30.0] .* θ[3]))
    run(θ, K, ms; kw...) = Recurrence(
        g; same_day = θ[2], coupling = K, modifiers = ms
    )(θ[1]; history = h, stop = 4, kw...)
    fs = (
        θ -> sum(abs2, run(θ, I, (noise(θ),))),
        θ -> sum(abs2, run(θ, K, (noise(θ), pool(θ)))),
        θ -> sum(abs2, run(θ, K, (pool(θ), noise(θ)))),
        θ -> sum(
            abs2,
            run(θ, K, (pool(θ), noise(θ)); record = CR.Pressure()).pressure
        ),
    )
    a = [1.1, 0.2, 1.0, 0.1, -0.2, 0.3, 0.1]
    b = [1.6, 0.5, 0.4, -0.3, 0.2, 0.1, 0.2]
    for f in fs, (recorded, x) in ((a, b), (b, a))
        tape = ReverseDiff.compile(ReverseDiff.GradientTape(f, recorded))
        out = ReverseDiff.DiffResults.GradientResult(x)
        ReverseDiff.gradient!(out, tape, x)
        @test ReverseDiff.DiffResults.value(out) ≈ f(x)
        @test ReverseDiff.DiffResults.gradient(out) ≈
            ForwardDiff.gradient(f, x)
    end
end

@testitem "ReverseDiff tape: arguments on two tapes are an error" tags = [:ad, :reversediff, :reversediff_compiled] begin
    using ComposableRecurrences, ReverseDiff
    CR = ComposableRecurrences
    x = [20.0, 21.0, 22.0]
    pool = Recurrence(; modifiers = (CR.Depletion(5000.0, CR.Hazard()),))
    run(gain, x) = sum(pool(gain; history = [1.0], add = TimeVarying(x)))
    delayed(gain, x) = sum(Convolution([0.5, 0.5])(x; gain))
    seen(h, y) = sum(CR.pressure(Recurrence([0.5, 0.3]), y; history = h[1:2]))
    # `zero` of a tracked array starts a tape of its own.
    for f in (run, delayed, seen)
        @test_throws "different ReverseDiff tapes" ReverseDiff.gradient(
            x -> f(zero(x), x), x
        )
        @test ReverseDiff.gradient(x -> f(zero.(x), x), x) ≈
            ReverseDiff.gradient(x -> f(zeros(3), x), x)
    end
end

@testitem "ReverseDiff tape: constants overwritten after the call" tags = [:ad, :reversediff, :reversediff_compiled] begin
    using ComposableRecurrences, ForwardDiff, ReverseDiff
    using ComposableRecurrences: Depletion, Pairwise, Transform, growth
    using LinearAlgebra: Diagonal
    using SparseArrays: SparseMatrixCSC, nonzeros, sparse
    x = [1.0, 2.0, 3.0, 4.0, 5.0, 6.0] ./ 2
    X, h, K = [x'; 2x'], ones(2, 3), [0.8 0.2; 0.3 0.7]
    entries(c) = c
    entries(c::Diagonal) = c.diag
    entries(c::SparseMatrixCSC) = nonzeros(c)
    # The loss gives the call a copy of `c` and overwrites it once it returns.
    function overwritten(call, c)
        return function (k)
            own = copy(c)
            y = call(k, own)
            fill!(entries(own), 7.0)
            return sum(abs2, y)
        end
    end
    run(r, R = 1.2; kw...) = r(R; history = h, kw...)
    losses = (
        overwritten((k, b) -> Convolution(k)(b), x),
        overwritten((k, C) -> run(Recurrence(k; coupling = C); stop = 5), K),
        overwritten(
            (k, C) -> run(Recurrence(k; coupling = C); stop = 5),
            Diagonal([0.8, 0.9])
        ),
        overwritten(
            (k, C) -> run(Recurrence(k; coupling = C); stop = 5), sparse(K)
        ),
        overwritten(
            (k, C) -> run(Recurrence(k; coupling = transpose(C)); stop = 5), K
        ),
        overwritten((k, R) -> run(Recurrence(k), view(R, 1:2, 2:5)), X),
        overwritten((k, a) -> run(Recurrence(k); add = a), X),
        overwritten((k, H) -> Recurrence(k)(1.2; history = H, stop = 5), h),
        overwritten(
            (k, G) -> run(
                Recurrence(PerStratum(G)), PerStratum(k[1:2]); stop = 5
            ), [0.5 0.3 0.1; 0.2 0.2 0.2]
        ),
        overwritten(
            (k, P) -> run(
                Recurrence(Pairwise(P)), PerStratum(k[1:2]); stop = 5
            ),
            fill(0.2, 2, 2, 3)
        ),
        overwritten([50.0, 60.0]) do k, N
            r = Recurrence(k; modifiers = (Depletion(PerStratum(N)),))
            return run(r; stop = 5)
        end,
        overwritten(x) do k, a
            r = Recurrence(k; modifiers = (Transform(*, TimeVarying(a)),))
            return run(r; stop = 6)
        end,
        overwritten(K) do k, C
            return [growth(Recurrence(k; coupling = C), 1.3).rate]
        end,
    )
    k = [0.5, 0.3, 0.2]
    for f in losses
        ∇ = ForwardDiff.gradient(f, k)
        @test ReverseDiff.gradient(f, k) ≈ ∇
        # The replay is after the first run has overwritten its copy.
        tape = ReverseDiff.compile(ReverseDiff.GradientTape(f, [0.4, 0.4, 0.1]))
        @test ReverseDiff.gradient!(tape, k) ≈ ∇
    end
end

# An array of tracked numbers that is not a tracked `Array`: a view, a wrapper,
# or an array built an entry at a time.
@testitem "ReverseDiff tape: arrays of tracked numbers are recorded whole" tags = [:ad, :reversediff, :reversediff_compiled] begin
    using ComposableRecurrences, ForwardDiff, ReverseDiff
    using ComposableRecurrences: Depletion, Truncate
    using LinearAlgebra: Diagonal, I, Symmetric
    square(θ) = reshape(view(θ, 4:7), 2, 2)
    # The pool runs out at some of the points and not at others.
    function loss(θ; g = [0.4, 0.3], K = I, N = 50.0, h = ones(2, 2))
        pool = Depletion(PerStratum([4.0, 5.0]), Truncate())
        r = Recurrence(g; coupling = K, modifiers = (pool, Depletion(N)))
        R = exp.(reshape(view(θ, 8:15), 2, 4))
        return sum(abs2, r(R; history = h))
    end
    forms = (
        view_kernel = θ -> loss(θ; g = view(θ, 1:2)),
        built_kernel = θ -> loss(θ; g = [θ[1], 0.3]),
        view_coupling = θ -> loss(θ; K = square(θ)),
        transposed = θ -> loss(θ; K = transpose(square(θ))),
        symmetric = θ -> loss(θ; K = Symmetric(square(θ))),
        built_diagonal = θ -> loss(θ; K = Diagonal([θ[4], 0.5])),
        view_diagonal = θ -> loss(θ; K = Diagonal(view(θ, 4:5))),
        built_population = θ -> loss(θ; N = PerStratum([30 * θ[3] + 5, 50.0])),
        built_history = θ -> loss(θ; h = [θ[1] 1.0; 2.0 θ[2]]),
        convolution = θ -> sum(
            abs2, Convolution([θ[1], 0.2, θ[2]])(view(θ, 3:9))
        ),
    )
    x = [
        0.4, 0.3, 0.2, 0.7, 0.4, 0.3, 0.6, 0.1, 0.2, 0.0, 0.1, 0.3, 0.1, 0.2,
        0.1,
    ]
    points = (x, 1.5 .* x, 0.5 .* x, 3 .* x)
    @testset "$name" for (name, f) in pairs(forms)
        # One node for the call, not some for each step.
        @test length(ReverseDiff.GradientTape(f, x).tape) < 30
        # Recorded at each end of the range and replayed at every point.
        tapes = map((x, last(points))) do θ
            return ReverseDiff.compile(ReverseDiff.GradientTape(f, θ))
        end
        for θ in points
            ∇ = ForwardDiff.gradient(f, θ)
            @test ReverseDiff.gradient(f, θ) ≈ ∇
            @test all(t -> ReverseDiff.gradient!(t, θ) ≈ ∇, tapes)
        end
    end
end

@testitem "ReverseDiff tape: a kernel that mixes kinds of tracked number" tags = [:ad, :reversediff, :reversediff_compiled] begin
    using ComposableRecurrences, ForwardDiff, ReverseDiff
    using ReverseDiff: TrackedReal

    # An entry of the input and a computed number differ in the last type
    # parameter, so an array of both leaves it free.
    entry(k, i, j) = i == 1 ? exp(k[1, j]) / 10 : k[i, j]
    entries(k) = [entry(k, i, j) for i in axes(k, 1), j in axes(k, 2)]
    function mixed(k)
        K = TrackedReal{Float64, Float64}[
            entry(k, i, j) for i in axes(k, 1), j in axes(k, 2)
        ]
        @test !isconcretetype(eltype(K))
        return K
    end
    x = [1.0, 2.0, 1.5, 3.0, 2.5, 4.0]
    K0 = [0.05 * i + 0.01 * j for i in 1:3, j in 1:6]
    convolve(K) = sum(abs2, Convolution(TimeVarying(K))(x))
    recur(K) = sum(abs2, Recurrence(TimeVarying(K))(x; history = ones(3)))
    for op in (convolve, recur)
        ref = ForwardDiff.gradient(op ∘ entries, K0)
        @test ReverseDiff.gradient(op ∘ mixed, K0) ≈ ref
        tape = ReverseDiff.GradientTape(op ∘ mixed, 2 .* K0)
        @test ReverseDiff.gradient!(ReverseDiff.compile(tape), K0) ≈ ref
    end
end

@testitem "ReverseDiff tape: the transpose of a kernel on a constant series" tags = [:ad, :reversediff, :reversediff_compiled] begin
    using ComposableRecurrences, FillArrays, ForwardDiff, ReverseDiff
    W = [cos(k + 2t) for k in 1:2, t in 1:9]
    series(p) = sum(W[1, :] .* (Convolution(p)'(Fill(1.5, 9))))
    shared(p) = sum(W .* (Convolution(p)'(Fill(1.5, 2, 9))))
    own(p) = sum(
        W .* (Convolution(PerStratum(reshape(p, 2, 3)))'(Fill(1.5, 2, 9)))
    )
    p = [0.4, 0.1, 0.3, 0.2, 0.05, 0.15]
    @testset "$f" for f in (series, shared, own)
        @test ReverseDiff.gradient(f, p) ≈ ForwardDiff.gradient(f, p)
        # Recorded at one point and replayed at the other, each way round.
        for (at, to) in ((p, -20 .* p), (-20 .* p, p))
            tape = ReverseDiff.compile(ReverseDiff.GradientTape(f, at))
            @test ReverseDiff.gradient!(tape, to) ≈ ForwardDiff.gradient(f, to)
        end
    end
end

@testitem "ReverseDiff tape: each operator is one node and replays" tags = [:ad, :reversediff, :reversediff_compiled] begin
    using ComposableRecurrences, ForwardDiff, ReverseDiff
    using ComposableRecurrences: Primary, Survival, contributions,
        kernel_weights, pressure, window_sums
    CR = ComposableRecurrences
    X = [1.5 + sin(k + t) for k in 1:2, t in 1:9]
    h = [1.0 + 0.1k * l for k in 1:2, l in 1:2]
    # The weights of the sum are constants, so it adds few nodes of its own.
    total(y) = sum(cos.(eachindex(vec(y))) .* vec(y))
    pushed(r, y = X, h = h) = total(pressure(r, y; history = h))
    hazard(p) = TimeVarying(Survival(p[1:3] ./ 2), Primary())
    # The doses empty the first pool at another step at each point below.
    pool(p) = (
        pool = CR.Depletion(
            PerStratum(20 .* p[5:6]), CR.Hazard(; weights = (S = 1, V = 0.5)),
            CR.Flow(:S => :V, 10 * p[7]; form = CR.Truncate());
            pools = (:S, :V)
        ),
    )
    infected(p; kw...) = Recurrence(p[1:2]; modifiers = pool(p))(
        p[3] .* X; history = h, kw...
    )
    parts(out) = total(out.y) + total(out.trace.pool) +
        total(out.pressure) + total(out.state.history)
    forms = (
        scan = p -> total(Recurrence([1.0])(0.9; add = p[1] .* X[1, :])),
        transposed = p -> total(Convolution(p[1:3])'(X)),
        windows = p -> total(window_sums(p[1] .* X, 3:3:9)),
        contributed = p -> total(contributions(Convolution(p[1:3]), X[1, :])),
        past_inputs = p -> total(
            contributions(Convolution(hazard(p)), X[:, 1:7]; stop = 9)
        ),
        weights = p -> total(kernel_weights(hazard(p), 9)),
        stacked = p -> total(
            CR.adjoint_call(CR._StackRows(), (p[1] .* X[1, :], p[2] .* X[2, :]))
        ),
        one = p -> pushed(Recurrence(p[1:2]), X[1, :]', h[1, :]'),
        shared = p -> pushed(Recurrence(p[1:2])),
        own = p -> pushed(Recurrence(PerStratum(reshape(p[1:4], 2, 2)))),
        pairwise = p -> pushed(Recurrence(Pairwise(reshape(p, 2, 2, 2)))),
        coupled = p -> pushed(
            Recurrence(p[1:2]; coupling = reshape(p[3:6], 2, 2))
        ),
        over_time = p -> pushed(
            Recurrence(TimeVarying([1 => p[1:2], 5 => p[3:4]]))
        ),
        outputs = p -> pushed(Recurrence(p[1:2]), p[3] .* X, p[4] .* h),
        rows = p -> total(
            CR.adjoint_call(CR._SplitRows{2}(), p[1] .* X)[2]
        ),
        state = p -> total(infected(p; record = CR.Resume()).state.states[1]),
        history = p -> total(infected(p; record = CR.Resume()).state.history),
        trace = p -> total(infected(p; record = CR.Trace()).trace.pool),
        all_parts = p -> parts(
            infected(p; record = (CR.Trace(), CR.Pressure(), CR.Resume()))
        ),
        resumed = p -> total(
            Recurrence(p[1:2]; modifiers = pool(p))(
                p[4] .* X; infected(p; record = CR.Resume()).state
            )
        ),
    )
    x = [0.4, 0.1, 0.3, 0.2, 0.05, 0.15, 0.25, 0.35]
    @testset "$name" for (name, f) in pairs(forms)
        # One node for the call, not some for each step.
        @test length(ReverseDiff.GradientTape(f, x).tape) < 30
        # Recorded at one point and replayed at the other, each way round.
        for (at, to) in ((x, 2 .* reverse(x)), (2 .* reverse(x), x))
            ∇ = ForwardDiff.gradient(f, to)
            tape = ReverseDiff.compile(ReverseDiff.GradientTape(f, at))
            @test ReverseDiff.gradient(f, to) ≈ ∇
            @test ReverseDiff.gradient!(tape, to) ≈ ∇
        end
    end
end

# With no rule the steps are recorded again at each replay's own values, so the
# choices they make there hold: here whether a pool still covers its draw, at a
# point recorded on either side.
@testitem "ReverseDiff tape: a call with no rule replays at any values" tags = [:ad, :reversediff, :reversediff_compiled] begin
    using ComposableRecurrences, ForwardDiff, ReverseDiff
    using LinearAlgebra: Diagonal
    using SparseArrays: sparse
    using ComposableRecurrences: Depletion, NoAdjoint, Trace, Truncate
    CR = ComposableRecurrences
    # A whole-step modifier with no `pullback!` that caps the strata's total.
    struct CapTotal{T}
        cap::T
    end
    function CR.forward!(m::CapTotal, ::CR.Step, v, s, t)
        total = sum(v)
        total > m.cap && (v .*= m.cap / total)
        return nothing
    end
    # The same cap in a mutable struct, which may hide a tracked number.
    mutable struct MutableCap{T}
        cap::T
    end
    function CR.forward!(m::MutableCap, ::CR.Step, v, s, t)
        return CR.forward!(CapTotal(m.cap), CR.Step(), v, s, t)
    end
    K = [0.8 0.3; 0.2 0.7]
    drawn(θ) = NoAdjoint(
        Recurrence([1.0]; modifiers = Depletion(θ[1], Truncate()))
    )
    pool(θ) = sum(drawn(θ)(fill(2.0, 6); history = θ[2:2]))
    function traced(θ)
        y, tr = drawn(θ)(fill(2.0, 6); history = θ[2:2], record = Trace())
        return sum(abs2, y) + sum(tr[1])
    end
    capped(M) = θ -> sum(
        abs2, Recurrence([1.0]; coupling = K, modifiers = M(θ[1]))(
            fill(2.0, 2, 6); history = reshape(θ[2:3], 2, 1)
        )
    )
    convolved(θ) = sum(abs2, NoAdjoint(Convolution(θ[1:2]))(θ[3:9]))
    # Couplings that hold tracked numbers in containers of their own.
    coupled(C) = θ -> sum(
        abs2, NoAdjoint(Recurrence(θ[4:5]; coupling = C(θ)))(
            fill(1.1, 3, 6); history = ones(3, 2)
        )
    )
    scattered(θ) = sparse([1, 2, 3, 1], [1, 2, 3, 3], θ[1:4], 3, 3)
    scaled(θ) = Diagonal([θ[1], 2 * θ[2], θ[3]])
    cases = (
        (pool, [1000.0, 1.0], [10.0, 1.0]),
        (traced, [1000.0, 1.0], [10.0, 1.0]),
        (capped(CapTotal), [1.0e4, 1.0, 0.5], [9.0, 1.0, 0.5]),
        (convolved, zeros(9), collect(1.0:9.0)),
        (coupled(scattered), fill(0.3, 5), collect(0.2:0.1:0.6)),
        (coupled(θ -> Diagonal(θ[1:3])), fill(0.3, 5), collect(0.2:0.1:0.6)),
        (coupled(scaled), fill(0.3, 5), collect(0.2:0.1:0.6)),
    )
    for (f, a, b) in cases, (at, x) in ((a, b), (b, a))
        ref = ForwardDiff.gradient(f, x)
        tape = ReverseDiff.GradientTape(f, at)
        @test ReverseDiff.gradient!(similar(x), tape, x) ≈ ref
        @test ReverseDiff.gradient!(
            similar(x), ReverseDiff.compile(tape), x
        ) ≈ ref
        single = ReverseDiff.gradient(y -> f(y), Float32.(x))
        @test single isa Vector{Float32}
        @test single ≈ ref rtol = 1.0e-4
    end
    # A second derivative, by dual numbers over the tape.
    x = [10.0, 1.0]
    @test ForwardDiff.jacobian(y -> ReverseDiff.gradient(traced, y), x) ≈
        ForwardDiff.hessian(traced, x)
    θ = [9.0, 1.0, 0.5]
    @test ReverseDiff.gradient(capped(MutableCap), θ) ≈
        ForwardDiff.gradient(capped(MutableCap), θ)
    held = ReverseDiff.GradientTape(capped(MutableCap), θ)
    for tape in (held, ReverseDiff.compile(held))
        @test_throws "cannot be replayed" ReverseDiff.gradient!(
            zeros(3), tape, θ
        )
    end
    # Numbers of other types: extended precision, and the dual numbers of a
    # second derivative, whose tape is recorded once and replayed.
    wide = ReverseDiff.compile(ReverseDiff.GradientTape(pool, big.([1.0e3, 1])))
    @test ReverseDiff.gradient!(big.(zeros(2)), wide, big.(x)) ≈
        ForwardDiff.gradient(pool, x)
    dual(x) = ForwardDiff.Dual{Nothing}.(x, (1.0, 0.0), (0.0, 1.0))
    ample = dual([1.0e3, 1])
    twice = ReverseDiff.compile(ReverseDiff.GradientTape(pool, ample))
    ∇ = ReverseDiff.gradient!(dual(zeros(2)), twice, dual(x))
    @test stack(ForwardDiff.partials.(∇)) ≈ ForwardDiff.hessian(pool, x)
    # A tape of tapes is right when new, and says so when it cannot be replayed.
    @test ReverseDiff.hessian(traced, x) ≈ ForwardDiff.hessian(traced, x)
    nested = ReverseDiff.HessianTape(traced, [1.0e3, 1.0])
    @test_throws "take a new `ReverseDiff.hessian" ReverseDiff.hessian!(
        zeros(2, 2), nested, x
    )
end
