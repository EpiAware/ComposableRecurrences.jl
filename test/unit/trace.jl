# The trace a call records with `record = Trace()`: each modifier's trace
# against the series it stands for (the state after each step, read by
# resuming one step at a time, or the maths), its shape and its
# gradients, by the rule against ForwardDiff.

@testmodule TraceChecks begin
    using ComposableRecurrences
    const CR = ComposableRecurrences

    # Each modifier's state after each step, read by resuming one step at
    # a time: a matrix of state entries × steps per modifier.
    function states_by_step(r, R; history)
        T = size(R, ndims(R))
        cols = map(_ -> Vector{Vector{Float64}}(), r.modifiers)
        st = nothing
        for t in 1:T
            _, st = st === nothing ? r(R; history, stop = t, record = CR.Resume()) :
                r(R; state = st, stop = t, record = CR.Resume())
            foreach((c, s) -> push!(c, copy(s)), cols, st.states)
        end
        return map(c -> reduce(hcat, c), cols)
    end

    # The value entering the modifiers at each step, `R_t Σ g_l y_{t-l}`,
    # for one series from its outputs and history.
    # A history shorter than the kernel is zero-padded, as the recurrence
    # pads it.
    function pressures(g, R, y, h)
        L = length(g)
        z = vcat(zeros(max(L - length(h), 0)), h, y)
        H = length(z) - length(y)
        return [R[t] * sum(g[l] * z[H + t - l] for l in 1:L) for t in eachindex(R)]
    end
end

@testitem "Trace: a call without a trace is unchanged" setup = [TraceChecks] begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    r = Recurrence([0.3, 0.5, 0.2]; modifiers = (CR.Depletion(100.0),))
    R = fill(2.0, 8)
    y = r(R; history = [5.0])
    out = r(R; history = [5.0], record = CR.Trace())
    @test keys(out) == (:y, :trace)
    y2, tr = out
    @test y2 == y
    @test length(tr) == 1
    @test size(only(tr)) == (3, 8)
    y3, st, tr3 = r(R; history = [5.0], record = (CR.Resume(), CR.Trace()))
    @test y3 == y
    @test tr3 == tr
    @test st.states == r(R; history = [5.0], record = CR.Resume()).state.states
    # The rule's own trace holds every part, the modifiers in a tuple.
    args = CR._run_args(r, R, [5.0], nothing, nothing, 1)
    (y4, tr4), _ = CR._run_forward(CR._WithTrace(r), args..., nothing)
    @test y4 == y
    @test tr4.modifiers == tr
    # The record is read from its type, so each call infers.
    traced(r, R, h) = r(
        R; history = h, record = (ComposableRecurrences.Trace(),)
    )
    untraced(r, R, h) = r(R; history = h, record = ())
    @test @inferred(traced(r, R, [5.0])) == (; y = y2, trace = tr)
    @test @inferred(untraced(r, R, [5.0])) == (; y)
end

@testsnippet InStepTraces begin
    using ComposableRecurrences, ForwardDiff
    using LinearAlgebra: I
    CR = ComposableRecurrences
    S, T, L = 3, 9, 3
    g = [0.3, 0.5, 0.2]
    R = [1.5 + 0.2 * sin(k + t) for k in 1:S, t in 1:(L + T)]
    h = [4.0 + k + l for k in 1:S, l in 1:L]
    N = PerStratum([60.0, 80.0, 100.0])
    K = [0.0 0.2 0.1; 0.1 0.0 0.2; 0.2 0.1 0.0]
    ε = [0.3 + 0.1 * cos(k * t) for k in 1:S, t in 1:(L + T)]
    leaky = CR.Depletion(
        N, CR.Hazard(; weights = (S = 1, V = 0.3)),
        CR.Flow(:S => :V, 2.0; form = CR.Truncate()); pools = (:S, :V)
    )
    # A draw that fills one pool: one value and one state entry per stratum,
    # but stepped by its group kernel, so not on the per-stratum loop.
    beds = CR.Depletion(N, CR.Truncate(; into = :O); pools = (O = 0.0,))
    # Independent strata, coupled strata with pointwise modifiers, a
    # vector step before a pointwise one, a blockwise step, a modifier
    # whose state never changes, and the one-pool fill.
    cases = (
        Recurrence(g; modifiers = (CR.Depletion(N),)),
        Recurrence(g; coupling = K + I, modifiers = (CR.Depletion(N),)),
        Recurrence(
            g; modifiers = (CR.Redistribute(K, ε), CR.Depletion(N))
        ),
        Recurrence(g; modifiers = (leaky,)),
        Recurrence(g; modifiers = (CR.Transform(clamp, 0.0, 9.0), CR.Depletion(N))),
        Recurrence(g; modifiers = (beds,)),
    )
    dual(x) = ForwardDiff.Dual{Nothing}.(x, 0.5 .* x)
    # Floats match the rule's trace exactly. Dual numbers match it to a few
    # rounding errors, as the plain and recorded runs of dual numbers
    # already do: the compiler sums their lags in a different order.
    same(a, b) = a == b
    function same(a::AbstractArray{<:ForwardDiff.Dual}, b)
        return isapprox(ForwardDiff.value.(a), ForwardDiff.value.(b); rtol = 1.0e-13) &&
            isapprox(ForwardDiff.partials.(a, 1), ForwardDiff.partials.(b, 1); rtol = 1.0e-13)
    end
    same(a::Tuple, b::Tuple) = all(map(same, a, b))
end

@testitem "Trace: a modifier whose trace is its state keeps the default trace" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    # The reverse pass folds such a modifier's trace cotangent into its
    # step's, which holds only while its trace is the default: its state
    # after each step.
    K = [0.0 0.3; 0.2 0.0]
    pieces = (
        CR.Redistribute(K, 0.1),
        CR.Allocate([[1, 2]], 1.0),
    )
    default_fwd = which(
        CR.forward!, Tuple{Any, CR.Trace, Any, Any, Any, Any, Any, Any}
    )
    default_back = which(
        CR.pullback!, Tuple{Any, Any, CR.Trace, Any, Any, Any}
    )
    for m in pieces
        @test CR._trace_is_state(m)
        sig = Tuple{typeof(m), CR.Trace, Any, Any, Any, Any, Any, Any}
        @test which(CR.forward!, sig) === default_fwd
        back = Tuple{Any, typeof(m), CR.Trace, Any, Any, Any}
        @test which(CR.pullback!, back) === default_back
    end
    @test !CR._trace_is_state(CR.Depletion(100.0))
end

@testitem "Trace: a pointwise modifier's host trace step allocates nothing" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    # The step reads its arguments through one-entry views of local slots,
    # which stay off the heap only while every call on them inlines, the
    # three-view `eachindex` included.
    S = 3
    m = CR.Depletion(PerStratum(fill(150.0, S)), CR.Floor())
    @test CR._blocks(m) === nothing && CR._strata_loop(m)
    R = CR._TraceSink(zeros(CR.ntrace(m, S), 4), nothing, nothing, S, true)
    # Through the module's own name, a constant, and measured inside a
    # function, so only the step's allocations are counted.
    step(R, m) = ComposableRecurrences._trace_step!(
        R, m, 2.0, 50.0, 1.5, 49.0, 1, 2, 2
    )
    bytes(R, m) = @allocated step(R, m)
    bytes(R, m)
    @test R.out[:, 2] == [0.0, 49.0, 0.0, 0.0, 1.5, 0.0, 0.0, 0.5, 0.0]
    coverage = Base.JLOptions().code_coverage != 0
    @test bytes(R, m) == 0 skip = coverage
end

@testitem "Trace: a call without records writes the rule's trace in each step" setup = [InStepTraces] begin
    @test CR.blocks(beds) == (1, 1)
    @test !CR._strata_loop(beds)
    # The rule builds the trace from its records after the run; the call
    # without records writes it in each step.
    for r in cases, (Rx, hx) in ((R, h), (dual(R), dual(h)))
        args = CR._run_args(r, Rx, hx, nothing, nothing, L + 1)
        w = CR._WithTrace(r)
        yr, trr = first(CR._run_forward(w, args..., nothing))
        yw, trw = CR._primal(w, args..., nothing)
        @test same(yw, yr)
        @test same(trw.modifiers, trr.modifiers)
        y, tr = r(Rx; history = hx, start = L + 1, record = CR.Trace())
        @test y == yw
        @test tr == CR._kept_traces(Val(nothing), r.modifiers, trw.modifiers)
        @test y == r(Rx; history = hx, start = L + 1)
    end
    # One series.
    r = Recurrence(g; modifiers = (CR.Depletion(70.0),))
    args = CR._run_args(r, R[1, :], h[1, :], nothing, nothing, L + 1)
    yr, trr = first(CR._run_forward(CR._WithTrace(r), args..., nothing))
    y, tr = r(R[1, :]; history = h[1, :], start = L + 1, record = CR.Trace())
    @test y == yr
    @test tr == trr.modifiers
end

@testitem "Trace: state with a trace written in each step" setup = [InStepTraces] begin
    for r in cases, (Rx, hx) in ((R, h), (dual(R), dual(h)))
        y, tr = r(Rx; history = hx, start = L + 1, record = CR.Trace())
        @test r(Rx; history = hx, start = L + 1) == y
        ys, st, trs = r(
            Rx; history = hx, start = L + 1, record = (CR.Resume(), CR.Trace())
        )
        @test ys == y
        @test trs == tr
        @test st.states ==
            r(Rx; history = hx, start = L + 1, record = CR.Resume()).state.states
    end
end

@testitem "Trace: a trace written in each step under other executors" tags = [:threads] setup = [InStepTraces] begin
    using Base.ScopedValues: with
    using KernelAbstractions
    for r in cases, (Rx, hx) in ((R, h), (dual(R), dual(h)))
        yp, tr = r(Rx; history = hx, start = L + 1, record = CR.Trace())
        for ex in (
                CR.Threaded(; min_work = 0, ntasks = 3),
                CR.Device(KernelAbstractions.CPU()),
            )
            yt, trt = with(CR.EXECUTOR => ex) do
                r(Rx; history = hx, start = L + 1, record = CR.Trace())
            end
            @test same(yt, yp)
            @test same(trt, tr)
        end
    end
end

@testitem "Trace: a trace written in each step with a short or long history" setup = [InStepTraces] begin
    # A history shorter or longer than the kernel, over strata and for one
    # series.
    for r in cases[[1, 3]], hx in (h[:, 2:3], hcat(h, h)), x in (identity, dual)
        Rx, hx = x(R[:, 1:T]), x(hx)
        y = r(Rx; history = hx)
        yt, tr = r(Rx; history = hx, record = CR.Trace())
        @test yt == y
        @test size(tr[1], 2) == T
        r1 = Recurrence(g; modifiers = (CR.Depletion(70.0),))
        y1 = r1(Rx[1, :]; history = hx[1, :])
        @test first(r1(Rx[1, :]; history = hx[1, :], record = CR.Trace())) == y1
    end
end

@testitem "Trace: a depletion's pool, draw and overflow" setup = [TraceChecks] begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    (; states_by_step, pressures) = TraceChecks
    g, R, h = [0.3, 0.5, 0.2], collect(range(1.5, 3.0; length = 10)), [5.0]
    r = Recurrence(
        g; modifiers = (
            CR.Depletion(60.0, CR.Hazard(), CR.Flow(:S => 0, 1.0; form = CR.Truncate())),
        )
    )
    y, tr = r(R; history = h, record = CR.Trace())
    M = only(tr)
    @test M[1, :] ≈ vec(only(states_by_step(r, R; history = h)))
    @test M[2, :] == y
    @test M[3, :] ≈ pressures(g, R, y, h) .- y
end

@testitem "Trace: a protected Depletion's pools, draw and overflow" setup = [TraceChecks] begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    (; states_by_step, pressures) = TraceChecks
    g, R, h = [0.3, 0.5, 0.2], fill(2.0, 2, 8), [5.0 4.0; 3.0 2.0]
    leaky = CR.Depletion(
        PerStratum([80.0, 120.0]), CR.Hazard(; weights = (S = 1, V = 0.3)),
        CR.Flow(:S => :V, 2.0; form = CR.Truncate()), CR.Flow(:V => :S, 0.1);
        pools = (:S, :V)
    )
    r = Recurrence(g; modifiers = (leaky,))
    y, tr = r(R; history = h, record = CR.Trace())
    M = only(tr)
    # Rows: pool S of each stratum, then pool V, then the value drawn,
    # then the overflow.
    @test size(M) == (8, 8)
    @test M[1:4, :] ≈ only(states_by_step(r, R; history = h))
    @test M[5:6, :] == y
    for k in 1:2
        @test M[6 + k, :] ≈ pressures(g, R[k, :], y[k, :], h[k, :]) .- y[k, :]
    end
end

@testitem "Trace: each flow's amount against a naive loop" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    # One ward: admissions into pool 1, confirmed into 2 at a hazard rate,
    # ruled out as a share, discharged at a hazard rate, transferred out in
    # counts that bind on the third step.
    c, p, d, a = 0.3, 0.2, 0.1, [1.0, 1.0, 5.0, 1.0, 0.5, 0.0]
    adm = [4.0, 6.0, 2.0, 0.0, 3.0, 1.0]
    ward = CR.Depletion(
        CR.Flow(1 => 2, c), CR.Flow(1 => 0, p; form = CR.Share()),
        CR.Flow(2 => 0, d), CR.Flow(2 => 0, TimeVarying(a); form = CR.Truncate());
        pools = (:A, :B)
    )
    r = Recurrence([1.0]; modifiers = (ward,))
    y, tr = r(; history = zeros(2, 1), add = [adm'; zero(adm')], record = CR.Trace())
    M = only(tr)
    @test size(M) == (4, 6)
    x = zeros(2)
    for t in 1:6
        x[1] += adm[t]
        g1 = (1 - exp(-c)) / c
        g2 = (1 - exp(-d)) / d
        m = [x[1] * c * g1, x[1] * p, x[2] * d * g2]
        x1 = x[1] * (exp(-c) - p)
        x2 = x[2] * exp(-d) + m[1]
        count = min(a[t], max(x2, 0.0))
        @test M[:, t] ≈ [m; count]
        x .= [x1, x2 - count]
        @test y[:, t] ≈ x
    end
end

@testitem "Trace: the flow amounts' pullback against forward mode" setup = [ReferenceAD] begin
    using ComposableRecurrences, ForwardDiff
    CR = ComposableRecurrences
    # Every kind of flow: two hazards out of one pool, a share, a count
    # into a pool, a smooth count out of the system and a count from
    # outside, where the count into a pool binds and where it does not.
    build(θ) = (
        CR.Flow(1 => 2, θ[1]), CR.Flow(1 => 0, θ[2]),
        CR.Flow(2 => 0, θ[3]; form = CR.Share()),
        CR.Flow(2 => 1, θ[4]; form = CR.Truncate()),
        CR.Flow(1 => 0, θ[5]; form = CR.Truncate(θ[6])),
        CR.Flow(0 => 2, θ[7]; form = CR.Truncate()),
    )
    θ = [0.3, 0.2, 0.25, 0.8, 0.5, 0.2, 1.5]
    r̄ = (0.7, -0.4, 1.1, 0.6, -0.9, 0.5)
    for x in ((4.0, 3.0), (4.0, 0.3))
        f(z) = sum(map(*, r̄, CR._amounts(build(z[3:end]), (z[1], z[2]), 1, 1)))
        ref = ReferenceAD.gradient(f, [x..., θ...])
        fs = build(θ)
        f̄s = map(_ -> (; demand = Ref(0.0), form = (; κ = Ref(0.0))), fs)
        x̄ = CR._amounts_pullback(fs, f̄s, r̄, x, 1, 1)
        d̄ = map(f̄ -> f̄.demand[], f̄s)
        @test [x̄..., d̄[1:5]..., f̄s[5].form.κ[], d̄[6]] ≈ ref
    end
end

@testitem "Trace: a Depletion group's trace and pullback on one-entry views" setup = [ReferenceAD] begin
    using ComposableRecurrences, ForwardDiff
    CR = ComposableRecurrences
    # The group methods a caller reaches directly, which the run passes by
    # for the gathered values: a ward of two pools, one group, against the
    # run's own group trace and forward mode.
    build(θ) = CR.Depletion(
        CR.Flow(1 => 2, θ[1]), CR.Flow(1 => 0, θ[2]; form = CR.Share()),
        CR.Flow(2 => 0, θ[3]); pools = (:A, :B)
    )
    θ = [0.3, 0.2, 0.1]
    m = build(θ)
    n = CR.ntrace(m, 2)
    refs(x) = map(Ref, Tuple(x))
    function trace(z)
        r = ntuple(_ -> Ref(zero(eltype(z))), n)
        CR.forward!(
            build(z[9:end]), CR.Trace(), r, refs(z[1:2]), refs(z[3:4]),
            refs(z[5:6]), refs(z[7:8]), 1, 1
        )
        return collect(map(x -> x[], r))
    end
    z = [4.0, 3.0, 0.0, 0.0, 2.6, 4.1, 0.0, 0.0, θ...]
    col = zeros(n)
    CR._group_trace!(m, CR._blocks(m), col, z[1:2], z[3:4], z[5:6], z[7:8], 1, 1, 1)
    @test trace(z) ≈ col
    r̄ = [0.7, -0.4, 1.1][1:n]
    ref = ReferenceAD.gradient(x -> sum(r̄ .* trace(x)), z)
    piece = (;
        pieces = (map(_ -> (; demand = Ref(0.0), form = nothing), only(m.pieces)),),
    )
    grads = (;
        piece, trace = refs(r̄), v = refs(zeros(2)), s = refs(zeros(2)),
        v′ = refs(zeros(2)), s′ = refs(zeros(2)),
    )
    @test CR.pullback!(grads, m, CR.Trace(), refs(z[1:2]), refs(z[3:4]), 1, 1) === nothing
    x̄ = [map(x -> x[], (grads.v..., grads.s..., grads.v′..., grads.s′...))...]
    d̄ = [f̄.demand[] for f̄ in only(piece.pieces)]
    @test [x̄; d̄] ≈ ref
end

@testitem "Trace: the default is the state after the step" setup = [TraceChecks] begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    (; states_by_step) = TraceChecks
    # Redistribute keeps its arrivals as its state, so its trace is what
    # each stratum receives at each step.
    K = [0.0 0.3 0.1; 0.2 0.0 0.4; 0.1 0.2 0.0]
    r = Recurrence(
        [0.4, 0.6]; modifiers = (
            CR.Redistribute(K, 0.2),
            CR.Depletion(PerStratum([50.0, 60.0, 70.0])),
        )
    )
    R, h = fill(1.8, 3, 6), [1.0 2.0; 2.0 1.0; 0.5 0.5]
    y, tr = r(R; history = h, record = CR.Trace())
    M1, M2 = tr
    S1, S2 = states_by_step(r, R; history = h)
    @test M1 ≈ S1
    @test M2[1:3, :] ≈ S2
    @test CR.ntrace(CR.Redistribute(K, 0.2), 3) == 3
    # A modifier whose state never changes records nothing, so the call
    # leaves it out of the trace.
    for m in (CR.Transform(+, 0.1), CR.Transform(clamp, 0.0, 5.0), CR.Allocate([1:3], 5.0))
        @test CR.ntrace(m, 3) == 0
        s = Recurrence([0.4, 0.6]; modifiers = (m, CR.Depletion(60.0)))
        _, tm = s(R; history = h, record = CR.Trace())
        @test size(only(tm)) == (9, 6)
        n = Recurrence([0.4, 0.6]; modifiers = (; m, pool = CR.Depletion(60.0)))
        @test keys(n(R; history = h, record = CR.Trace()).trace) == (:pool,)
    end
end

@testitem "Trace: user traces written in place, for each kind of step" setup = [AdjointCheck] begin
    using ComposableRecurrences
    # Pointwise: the smoothed value and what it leaves of the value, as
    # a tuple of series over the strata.
    struct Smoothing{A}
        a::A
    end
    function CR.step(::Smoothing, θ, v, s)
        s′ = θ.a * s + (1 - θ.a) * v
        return s′, s′
    end
    CR.ntrace(::Smoothing, S) = 2S
    function CR.forward!(m::Smoothing, ::CR.Trace, r, v, s, v′, s′, t)
        smoothed, left = r
        for k in eachindex(v)
            smoothed[k], left[k] = s′[k], v[k] - s′[k]
        end
        return nothing
    end
    function CR.pullback!(grads, m::Smoothing, ::CR.Trace, v, s, t)
        s̄′, r̄ = grads.trace
        for k in eachindex(v)
            grads.v[k] += r̄[k]
            grads.s′[k] += s̄′[k] - r̄[k]
        end
        return nothing
    end
    # Blockwise: two values and two state entries per group; its trace is
    # the group's total after the step.
    struct Pairs{A}
        a::A
    end
    CR.blocks(::Pairs) = (2, 2)
    function CR.forward!(m::Pairs, ::CR.Step, v::Tuple, s::Tuple, t, g)
        v1, v2, s1, s2 = v[1][], v[2][], s[1][], s[2][]
        v[1][], v[2][] = v1 * m.a, v2 + s1
        s[1][], s[2][] = s1 + v1, s2 + v2
        return nothing
    end
    function CR.pullback!(grads, m::Pairs, ::CR.Step, v::Tuple, s::Tuple, t, g)
        v̄1, v̄2 = grads.v[1][], grads.v[2][]
        s̄1, s̄2 = grads.s[1][], grads.s[2][]
        CR.add_cotangent!(CR.cotangent(grads.piece, :a), v̄1 * v[1][])
        grads.v[1][], grads.v[2][] = v̄1 * m.a + s̄1, v̄2 + s̄2
        grads.s[1][], grads.s[2][] = v̄2 + s̄1, s̄2
        return nothing
    end
    CR.ntrace(::Pairs, S) = S ÷ 2
    function CR.forward!(m::Pairs, ::CR.Trace, r::Tuple, v::Tuple, s::Tuple, v′::Tuple, s′::Tuple, t, g)
        only(r)[] = v′[1][] + v′[2][]
        return nothing
    end
    function CR.pullback!(grads, m::Pairs, ::CR.Trace, v::Tuple, s::Tuple, t, g)
        r̄ = only(grads.trace)[]
        grads.v′[1][] += r̄
        grads.v′[2][] += r̄
        return nothing
    end
    # Whole step: each value mixed with the mean, its trace the mean.
    struct Mean{B}
        b::B
    end
    function CR.forward!(m::Mean, ::CR.Step, v, s, t)
        μ = sum(v) / length(v)
        v .= (1 - m.b) .* v .+ m.b * μ
        return nothing
    end
    function CR.pullback!(grads, m::Mean, ::CR.Step, v, s, t)
        v̄ = grads.v
        μ, μ̄ = sum(v) / length(v), sum(v̄) / length(v)
        CR.add_cotangent!(CR.cotangent(grads.piece, :b), sum(v̄ .* (μ .- v)))
        v̄ .= (1 - m.b) .* v̄ .+ m.b * μ̄
        fill!(grads.s, zero(eltype(grads.s)))
        return nothing
    end
    CR.ntrace(::Mean, S) = 1
    function CR.forward!(m::Mean, ::CR.Trace, r, v, s, v′, s′, t)
        r[1] = sum(v) / length(v)
        return nothing
    end
    function CR.pullback!(grads, m::Mean, ::CR.Trace, v, s, t)
        grads.v .+= grads.trace[1] / length(v)
        return nothing
    end
    g, h = [0.5, 0.3], [1.0 2.0; 2.0 1.0; 1.5 0.5; 0.5 1.5]
    R = [1.0 + 0.1 * sin(k + t) for k in 1:4, t in 1:6]
    # The trace rows against the step run by hand.
    # The trace rows: the smoothed value is the output, and the two rows
    # sum to the value the step received.
    y, tr = Recurrence(g; modifiers = (Smoothing(0.6),))(R; history = h, record = CR.Trace())
    M = only(tr)
    @test size(M) == (8, 6)
    @test M[1:4, :] ≈ y
    _, trm = Recurrence(g; modifiers = (Mean(0.3),))(R; history = h, record = CR.Trace())
    @test size(only(trm)) == (1, 6)
    _, trp = Recurrence(g; modifiers = (Pairs(0.8),))(R; history = h, record = CR.Trace())
    @test size(only(trp)) == (2, 6)
    # The pullback through each trace against ForwardDiff, over every float
    # leaf of the call.
    for mods in (
            (Smoothing(0.6), CR.Depletion(PerStratum(fill(80.0, 4)))),
            (Pairs(0.8),),
            (Mean(0.3), CR.Transform(clamp, 0.0, 9.0)),
        )
        r = Recurrence(g; modifiers = mods)
        @test pullback_matches(CR._WithTrace(r), recargs(R, nothing, h)...)
    end
    # A trace that returns its values rather than writing them is an error.
    struct Returns end
    CR.blocks(::Returns) = (1, 1)
    CR.forward!(::Returns, ::CR.Step, v, s, t) = nothing
    CR.nstate(::Returns, S) = S
    CR.forward!(::Returns, ::CR.Trace, r, v, s, v′, s′, t) = (s′,)
    r = Recurrence(g; modifiers = (Returns(),))
    @test_throws r"returned a Tuple" r(R; history = h, record = CR.Trace())
end

@testitem "Trace: the pressure each step draws against, against pressure" setup = [InStepTraces] begin
    # The recorded pressure against `pressure` on the outputs, from the run
    # with records (the rule's forward pass) and the run without.
    dense = Recurrence(g; coupling = K + I)
    for r in (cases..., dense), (Rx, hx) in ((R, h), (dual(R), dual(h)))
        y, qr = r(Rx; history = hx, start = L + 1, record = CR.Pressure())
        q = CR.pressure(r, y; history = hx, start = L + 1)
        @test same(qr, q)
        args = CR._run_args(r, Rx, hx, nothing, nothing, L + 1)
        _, trr = first(CR._run_forward(CR._WithTrace(r), args..., nothing))
        @test same(trr.pressure, q)
        rec = (CR.Resume(), CR.Pressure(), CR.Trace())
        ys, _, qs = r(Rx; history = hx, start = L + 1, record = rec)
        @test same(qs, q)
    end
    r = Recurrence(g; modifiers = (CR.Depletion(70.0),))
    y, q = r(R[1, :]; history = h[1, :], start = L + 1, record = CR.Pressure())
    @test q isa Vector
    @test q ≈ CR.pressure(r, y; history = h[1, :], start = L + 1)
    # Without modifiers or an add input the gain is the output over the
    # pressure.
    y, q = Recurrence(g; coupling = K + I)(R; history = h, record = CR.Pressure())
    @test y ./ q ≈ R
end

@testitem "Trace: the pressure of a run of one series or one stratum" begin
    # Runs of one stratum carry their last value from step to step, with or
    # without pointwise modifiers; their traces hold the same pressure as
    # `pressure` on the outputs.
    using ComposableRecurrences
    using LinearAlgebra: Diagonal
    const CR = ComposableRecurrences
    g = [0.05, 0.2, 0.3, 0.25, 0.12, 0.08]
    T = 20
    R = [1.6 - 0.04 * t for t in 1:T]
    seed = fill(10.0, 6)
    runs = (
        Recurrence(g),
        Recurrence(g; coupling = Diagonal([0.9])),
        Recurrence(PerStratum(reshape(g, 1, :))),
        Recurrence(g; modifiers = (CR.Transform(*, 0.8),)),
    )
    for r in runs, (Rx, hx) in ((R, seed), (reshape(R, 1, :), reshape(seed, 1, :)))
        r isa Recurrence{<:PerStratum} && Rx isa Vector && continue
        y, q = r(Rx; history = hx, record = CR.Pressure())
        @test q ≈ CR.pressure(r, y; history = hx)
    end
    # Without modifiers the gain is the output over the pressure.
    y, q = Recurrence(g)(R; history = seed, record = CR.Pressure())
    @test y ./ q ≈ R
end

@testitem "Trace: gradients through the pressure, the rule against ForwardDiff" setup = [ReferenceAD, AdjointCheck] begin
    using ComposableRecurrences
    S, T = 2, 8
    W = reshape(range(0.2, 1.8; length = S * T), S, T)
    h = [5.0 4.0 3.0; 3.0 2.0 1.0]
    R = [1.4 + 0.2 * sin(k + t) for k in 1:S, t in 1:T]
    # A pointwise and a dense coupling, each with a modifier; the loss reads
    # the output and the pressure, and the effective reproduction number.
    # A scalar, a diagonal and a dense coupling, and one series, whose
    # pressure is a vector.
    function coupling_of(θ, coupling)
        coupling === :dense && return [θ[4] 0.2; 0.1 θ[4]]
        coupling === :diagonal && return CR.Diagonal([θ[4], 0.8])
        return θ[4] * CR.I
    end
    function recurrence(θ, coupling)
        mods = (CR.Depletion(PerStratum(θ[5:6])),)
        coupling === :series && return Recurrence(θ[1:3]; modifiers = (CR.Depletion(θ[5]),))
        return Recurrence(θ[1:3]; coupling = coupling_of(θ, coupling), modifiers = mods)
    end
    inputs(θ, coupling) = coupling === :series ? (R[1, :] .* θ[7], h[1, :]) : (R .* θ[7], h)
    function run(θ, coupling)
        x, hx = inputs(θ, coupling)
        y, q = recurrence(θ, coupling)(x; history = hx, record = CR.Pressure())
        return y, q
    end
    # The same pressures from `pressure` on the same recurrence's outputs.
    function second_pass(θ, coupling)
        r = recurrence(θ, coupling)
        x, hx = inputs(θ, coupling)
        y = r(x; history = hx)
        return y, CR.pressure(r, y; history = hx)
    end
    # A loss on the output and the pressure, and one on the pressure alone,
    # whose only cotangent is the pressure's.
    weights(q) = q isa AbstractVector ? W[1, :] : W
    both(y, q) = sum(weights(q) .* q) + sum(y ./ q) + sum(y)
    alone(y, q) = sum(weights(q) .* q)
    θ = [0.3, 0.5, 0.2, 0.9, 80.0, 120.0, 1.1]
    for coupling in (:pointwise, :diagonal, :dense, :series)
        for l in (both, alone)
            f = θ -> l(run(θ, coupling)...)
            ∇ = ReferenceAD.gradient(θ -> l(second_pass(θ, coupling)...), θ)
            @test ReferenceAD.gradient(f, θ) ≈ ∇
        end
        # The pullback through the output and the pressure against ForwardDiff.
        x, hx = inputs(θ, coupling)
        r = CR._WithTrace(recurrence(θ, coupling))
        @test pullback_matches(r, recargs(x, nothing, hx)...)
    end
end

@testitem "Trace: the pressure of a run with an integer gain and coefficient" setup = [AdjointCheck] begin
    # Such a run records no convolutions for the reverse pass, but its trace
    # returns its pressures, so a traced run records them all the same.
    using ComposableRecurrences
    using LinearAlgebra: Diagonal, I
    S, T = 2, 8
    h = [5.0 4.0 3.0; 3.0 2.0 1.0]
    for C in (I, Diagonal([1, 2]))
        r = Recurrence([0.3, 0.5, 0.2]; coupling = C)
        ϵ = fill(0.5, S, T)
        args = CR._run_args(r, true, h, nothing, ϵ, 1)
        (y, tr), c = CR._run_forward(CR._WithTrace(r), args..., nothing)
        @test c.pr !== nothing
        @test tr.pressure ≈ CR.pressure(r, y; history = h)
        # The pullback through the output and the pressure against ForwardDiff.
        @test pullback_matches(CR._WithTrace(r), recargs(true, ϵ, h)...)
    end
end

@testitem "Trace: a step's trace must match the state's length" begin
    using ComposableRecurrences, JLArrays
    CR = ComposableRecurrences
    JLArrays.allowscalar(false)
    for A in (Array, JLArray)
        @test_throws DimensionMismatch CR._copy_trace!(A(zeros(3)), A(ones(2)))
        # A step's trace arrives as a tuple of its records.
        @test_throws DimensionMismatch CR._copy_trace!((A(zeros(3)),), A(ones(2)))
        r = A(zeros(2))
        CR._copy_trace!(r, A([1.0, 2.0]))
        @test Array(r) == [1.0, 2.0]
    end
end

@testitem "Recurrence: named modifiers key the trace" begin
    using ComposableRecurrences, Test
    CR = ComposableRecurrences
    pool = CR.Depletion(PerStratum([50.0, 60.0]))
    leak = CR.Redistribute([0.0 0.1; 0.2 0.0], 0.1)
    imports = CR.Transform(+, TimeVarying(PerStratum(fill(0.1, 2, 6))))
    K = [0.9 0.1; 0.2 0.8]
    R, h = fill(1.1, 2, 6), ones(2, 2)
    named = Recurrence(
        [0.6, 0.3]; coupling = K, modifiers = (; pool, imports, leak)
    )
    plain = Recurrence([0.6, 0.3]; coupling = K, modifiers = (pool, imports, leak))
    full = named(R; history = h, record = CR.Trace())
    ref = plain(R; history = h, record = CR.Trace())
    # A tuple of modifiers keeps a tuple of traces and names key them; a
    # modifier whose state never changes records nothing and is left out.
    @test ref.trace isa Tuple
    @test length(ref.trace) == 2
    @test keys(full.trace) == (:pool, :leak)
    @test full.trace.pool == ref.trace[1]
    @test full.trace.leak == ref.trace[2]
    @test full.y == ref.y
    # Plain AD of the loop gives the same trace.
    plain_ad = CR.NoAdjoint(named)(R; history = h, record = CR.Trace())
    @test plain_ad == full
    # A modifier may take any name, those of the call's fields included.
    for name in (:y, :pressure, :state, :trace)
        r = Recurrence([0.5]; modifiers = NamedTuple{(name,)}((pool,)))
        out = r(R; history = h, record = CR.Trace())
        @test keys(out.trace) == (name,)
    end
    # A rebuild from the fields keeps the names.
    rebuilt = CR.ConstructionBase.constructorof(typeof(named))(
        named.kernel, named.coupling, named.modifiers
    )
    @test typeof(rebuilt) == typeof(named)
end

@testitem "Recurrence: named modifiers through a computed kernel and a linear coupling" begin
    using ComposableRecurrences, Test
    CR = ComposableRecurrences
    # A coupling declared linear, which the call rebuilds as a matrix.
    struct LinearMix{M}
        K::M
    end
    function CR.forward!(C::LinearMix, ::CR.Pressure, q, p, t)
        q .= C.K * p
        return nothing
    end
    CR.islinear(::LinearMix) = true
    T = 6
    pool = CR.Depletion(PerStratum([50.0, 60.0]))
    K = [0.9 0.1; 0.2 0.8]
    hazard = TimeVarying(fill(0.1, T))
    survival = [0.5, 0.3, 0.2] * CR.Survival(hazard; from = 1)
    computed = TimeVarying(survival, CR.Primary())
    R, h = fill(1.1, 2, T), ones(2, 1)
    for (kernel, coupling) in ((computed, K), ([0.6, 0.3], LinearMix(K)))
        named = Recurrence(kernel; coupling, modifiers = (; pool))
        plain = Recurrence(kernel; coupling, modifiers = (pool,))
        out = named(R; history = h, start = 2, record = CR.Trace())
        ref = plain(R; history = h, start = 2, record = CR.Trace())
        @test keys(out.trace) == (:pool,)
        @test out.trace.pool == ref.trace[1]
    end
end
