# An app that runs the forward path across the public API, built with
# `juliac --trim=safe` as both an executable and a C-callable shared library to
# check that the package compiles without dynamic dispatch.
module TrimApp

using ComposableRecurrences
using ComposableRecurrences: AbstractParameter, Allocate, Batched, Depletion,
    Derived, Direct, Floor, Flow, Gather, Hazard, Increments, Init, NoAdjoint,
    Normalised, Pressure, Primary, Recent, Redistribute, Resume, Secondary,
    Serial, Share, Split, State, Step, Survival, Threaded, ToQueue, ToStratum,
    Trace, Transform, Truncate, _Current, _each!, advance!, blocks,
    contributions, couple, delay_masses, exponential_history, forward!, growth,
    growth_gain, init, islinear, ismodifier, isstateless, kernel_weights,
    nstate, ntrace, param, param_rows, pressure, select, step, trace,
    trace_rows, window_sums
using LinearAlgebra: Diagonal, I
using SparseArrays: sparse

const CR = ComposableRecurrences
const GI = [0.1, 0.3, 0.3, 0.2, 0.1]
const K_SP = sparse([1, 2, 1, 2], [1, 1, 2, 2], [0.92, 0.08, 0.05, 0.95])
const T = 60

# Checksums of an output: its sum and its last value.
checksums(y::AbstractArray) = (Float64(sum(y)), Float64(y[end]))

# == User-defined extension types ==

struct RampParam <: AbstractParameter
    slope::Float64
end
CR.param(x::RampParam, k, t) = 1.0 + x.slope * (t + 0.1 * k)

struct SmoothStep{A}
    alpha::A
end
CR.ismodifier(::SmoothStep) = true
CR.isstateless(::SmoothStep) = false
CR.islinear(::SmoothStep) = false
CR.init(::SmoothStep, θ, h) = h[end]
function CR.step(::SmoothStep, θ, v, s)
    y = θ.alpha * v + (1 - θ.alpha) * s
    return y, y
end
CR.ntrace(::SmoothStep, S) = S
CR.trace_rows(::SmoothStep, S) = (smoothed = S,)
CR.trace(::SmoothStep, θ, v, s, v′, s′) = (s′,)

struct RankOneCouple
    u::Vector{Float64}
    w::Vector{Float64}
end
function CR.couple(c::RankOneCouple, θ, p, t)
    s = sum(c.w[j] * p[j] for j in eachindex(p))
    return [c.u[i] * s for i in eachindex(p)]
end

struct PairMixMod
    mix::Float64
end
CR.ismodifier(::PairMixMod) = true
CR.isstateless(::PairMixMod) = false
CR.blocks(::PairMixMod) = (2, 1)
CR.init(::PairMixMod, θ, h) = (0.5 * (h[1][end] + h[2][end]),)
function CR.step(::PairMixMod, θ, v, s)
    avg = 0.5 * (v[1] + v[2])
    s1 = θ.mix * avg + (1 - θ.mix) * s[1]
    y1 = v[1] + 0.1 * (s1 - avg)
    y2 = v[2] + 0.1 * (s1 - avg)
    return (y1, y2), (s1,)
end
CR.ntrace(::PairMixMod, S) = S ÷ 2
CR.trace(::PairMixMod, θ, v, s, v′, s′) = s′

struct EvenMix{B}
    b::B
end
function CR.forward!(m::EvenMix, ::Step, v, s, t)
    mean = sum(v) / length(v)
    for k in eachindex(v)
        v[k] = (1 - m.b) * v[k] + m.b * mean
    end
    return nothing
end
CR.islinear(::EvenMix) = true

struct CarryWhole{A}
    decay::A
end
CR.nstate(::CarryWhole, S::Integer) = S
CR.param_rows(::CarryWhole, S::Integer) = S
function CR.forward!(::CarryWhole, ::Init, s, history)
    for k in eachindex(s)
        s[k] = history[k, end]
    end
    return nothing
end
function CR.forward!(m::CarryWhole, ::Step, v, s, t)
    for k in eachindex(v, s)
        d = param(m.decay, k, t)
        s[k] = d * s[k] + (1 - d) * v[k]
        v[k] = 0.5 * (v[k] + s[k])
    end
    return nothing
end
CR.ntrace(::CarryWhole, S) = S
function CR.forward!(::CarryWhole, ::Trace, col, v, s, v′, s′, t)
    copyto!(col, s′)
    return nothing
end

struct InPlaceCouple
    scale::Float64
end
function CR.forward!(c::InPlaceCouple, ::Pressure, q, p, t)
    total = sum(p)
    for i in eachindex(q, p)
        q[i] = (1 - c.scale) * p[i] + c.scale * total / length(p)
    end
    return nothing
end

# == Scenarios ==

function renewal()
    R = [1.6 - 0.8 * (t > 30) for t in 1:T]
    return checksums(Recurrence(GI)(R; history = fill(5.0, 5)))
end

function convolution()
    x = [10.0 + sin(t / 5) for t in 1:T]
    delay = Convolution([0.0, 0.2, 0.4, 0.3, 0.1]; method = Direct())
    tri = contributions(NoAdjoint(delay), x; gain = 0.4, indexing = Primary())
    y = delay(x; gain = 0.4, history = fill(10.0, 4))
    return (Float64(sum(y) + 0.0 * sum(tri)), Float64(y[end]))
end

function depletion_flows()
    N = 2_000.0
    doses = [t < 15 ? 0.0 : 40.0 for t in 1:T]
    pool = Depletion(
        N, Hazard(; weights = (S = 1, V = 0.3)),
        Flow(:S => :V, TimeVarying(doses); form = Truncate()),
        Flow(:V => :S, 1 / 20); pools = (:S, :V)
    )
    y = Recurrence(GI; modifiers = (pool,))(fill(1.8, T); history = [5.0])
    return checksums(y)
end

function transform_derived()
    N = 5_000.0
    response = Transform(*, Derived(exp, -10.0 / N * Recent(7)))
    r = Recurrence(GI; modifiers = (response, Depletion(N)))
    return checksums(r(fill(1.5, T); history = [5.0]))
end

function coupled()
    pop = [60_000.0, 25_000.0, 10_000.0]
    K = [0.98 0.015 0.005; 0.02 0.97 0.01; 0.01 0.02 0.97]
    seed = [fill(10.0, 1, 5); zeros(2, 5)]
    R = [1.8 - clamp((t - 40) / 6, 0, 1) for _ in 1:3, t in 1:T]
    r = Recurrence(GI; coupling = K, modifiers = (Depletion(PerStratum(pop)),))
    infections = r(R; history = seed)
    reports = Convolution([0.0, 0.3, 0.4, 0.3])(infections; gain = 0.4)
    return checksums(reports)
end

# A loop split into tasks. A trimmed build cannot set `EXECUTOR` with
# `with`, so the loop takes the executor as operators pass it.
function threaded_loop()
    y = zeros(T)
    square!(k, y) = (y[k] = k^2; nothing)
    _each!(square!, _Current(Threaded(; min_work = 0, ntasks = 2)), y, T, T, y)
    return checksums(y)
end

function state_resume_select()
    pop = PerStratum([500.0, 800.0, 600.0])
    r = Recurrence(GI; modifiers = (pool = Depletion(pop),))
    R = fill(1.35, 3, 20)
    seed = [2.0 3.0 4.0 5.0 6.0; 1.0 1.5 2.0 2.5 3.0; 0.5 1.0 1.0 1.5 2.0]
    run1 = r(
        R; history = seed, stop = 8,
        record = (Resume(), Trace(), Pressure())
    )
    flat = vec(run1.state)
    rebuilt = State(run1.state, copy(flat))
    stepped = advance!(r, rebuilt, R; stop = 12, record = Pressure())
    keep = [3, 1]
    rk = Recurrence(GI; modifiers = (pool = Depletion(select(pop, keep)),))
    tail = rk(R[keep, :]; state = select(stepped.state, keep), stop = 20)
    total = sum(run1.y) + sum(run1.pressure) + sum(run1.trace.pool) +
        sum(stepped.y) + sum(stepped.pressure) + sum(tail)
    return (total, tail[end, end])
end

function depletion_forms_overflow()
    R = fill(1.5, 20)
    h = fill(4.0, 5)
    y_floor = Recurrence(GI; modifiers = (Depletion(80.0, Floor(1.4)),))(
        R; history = h
    )
    beds_q = Depletion(
        12.0, Flow(:O => 0, 0.35; form = Share()),
        Truncate(; into = :O, overflow = ToQueue());
        pools = (S = 0.0, O = 12.0)
    )
    y_q = Recurrence(GI; modifiers = (beds_q,))(R; history = h)
    beds_s = Depletion(
        10.0, Flow(:O => 0, 0.3; form = Share()),
        Truncate(0.2; into = :O, overflow = ToStratum());
        pools = (S = 0.0, O = 10.0)
    )
    y_s = Recurrence(GI; modifiers = (beds_s,))(
        [1.5; 0.0] .* ones(2, 20); history = [fill(4.0, 1, 5); zeros(1, 5)]
    )
    split_d = Depletion(
        Flow(:u => :c, 0.4; form = Share()),
        Flow((:u, :c) => 0, TimeVarying(fill(1.5, 10)); form = Split());
        pools = (:u, :c)
    )
    y_sp = Recurrence(; modifiers = (split_d,))(
        ; history = reshape([8.0, 4.0], 2, 1), stop = 10
    )
    return (
        sum(y_floor) + sum(y_q) + sum(y_s) + sum(y_sp),
        y_floor[end] + y_q[end] + y_s[end] + y_sp[end, end],
    )
end

function redistribute_allocate()
    P = [0.0 0.25 0.15; 0.3 0.0 0.2; 0.1 0.2 0.0]
    move = Redistribute(P, PerStratum([0.1, 0.15, 0.12]))
    totals = [15.0 + 0.5 * t for _ in 1:2, t in 1:16]
    alloc = Allocate(
        [1:2, 3:3], TimeVarying(PerStratum(totals));
        imports = (0.2, P),
        spill = Redistribute(0.5 .* P, fill(0.1, 3))
    )
    r = Recurrence([0.4, 0.35, 0.25]; modifiers = (move = move, alloc = alloc))
    res = r(
        fill(1.2, 3, 16); add = fill(0.3, 3, 16), history = ones(3, 3),
        record = Trace()
    )
    rows = length(trace_rows(alloc, 3))
    tr_sum = sum(res.trace.alloc.pattern) + sum(res.trace.alloc.imports)
    return (sum(res.y) + tr_sum + rows, res.y[end, end])
end

function couplings_batches()
    R2 = fill(1.15, 2, 12)
    h2 = [1.0 2.0; 0.5 1.5]
    y_diag = Recurrence([0.6, 0.4]; coupling = Diagonal([0.95, 1.05]))(
        R2; history = h2
    )
    y_sp = Recurrence([0.6, 0.4]; coupling = K_SP)(R2; history = h2)
    K_b = [0.9 0.1; 0.2 0.8]
    hb = reshape([1.0, 0.5, 2.0, 1.0, 1.5, 0.8, 2.5, 1.2], 2, 2, 2)
    y_bat = Recurrence([0.6, 0.4]; coupling = Batched(K_b))(
        fill(1.1, 2, 2, 10); history = hb
    )
    pw_arr = [0.4 / (1 + abs(i - j) + l) for i in 1:2, j in 1:2, l in 1:3]
    y_pw = Recurrence(Pairwise(pw_arr))(fill(1.2, 2, 10); history = ones(2, 3))
    routes = Pairwise(
        [0.9 0.1; 0.1 0.9] => [0.5, 0.3, 0.2],
        [0.0 0.2; 0.2 0.0] => [0.2, 0.8]
    )
    y_rt = Recurrence(routes)(fill(1.1, 2, 10); history = ones(2, 3))
    return (
        sum(y_diag) + sum(y_sp) + sum(y_bat) + sum(y_pw) + sum(y_rt),
        y_bat[end] + y_rt[end, end],
    )
end

function shapes_gather_piecewise()
    group_pop = PerStratum([400.0, 900.0])
    rows = [1, 2, 1]
    base_k = PerStratum([[0.5, 0.5], [0.2, 0.5, 0.3]])
    r = Recurrence(
        Gather(base_k, rows);
        modifiers = (Depletion(Gather(group_pop, rows)),)
    )
    gain_cp = TimeVarying([1 => 1.4, 8 => 0.95, 14 => 1.15])
    y1 = r(gain_cp; history = ones(3, 3), stop = 18)
    cols = [[0.6, 0.4], [0.3, 0.4, 0.3], [0.5, 0.5], [0.2, 0.3, 0.5]]
    c_rag = Convolution(TimeVarying(cols, Primary()))
    y2 = c_rag([2.0, 3.0, 4.0, 5.0])
    return (sum(y1) + sum(y2), y1[end, end] + y2[end])
end

function computed_kernels_delays()
    haz = TimeVarying([0.6 + 0.02 * t for t in 1:14])
    lag_h = [0.15, 0.2, 0.25, 0.3]
    s_weights = [1.0, 0.85, 0.65, 0.4]
    pmf = Normalised(Increments(1 - Survival(Derived(*, lag_h, haz))))
    k_pri = TimeVarying(pmf, Primary())
    k_from = TimeVarying(s_weights * (1 - Survival(haz; from = 1)), Primary())
    W = kernel_weights(k_pri, 10)
    k_sec = TimeVarying(kernel_weights(k_from, 10), Secondary())
    dm = delay_masses([0.1, 0.4, 0.3, 0.2], 4)
    x = [5.0 + 0.5 * t for t in 1:10]
    y1 = Convolution(k_pri)(x)
    y2 = Convolution(k_sec)(x; stop = 10)
    ktv_c = TimeVarying(
        [
            i == j ? 0.9 - 0.01 * t : 0.1 + 0.01 * t
                for i in 1:2, j in 1:2, t in 1:10
        ]
    )
    dep_named = Depletion(
        500.0, Hazard(; weights = (S = 1, V = 0.25)),
        Flow(:S => :V, 5.0; name = :vax); pools = (:S, :V)
    )
    flow_only = Depletion(
        Flow(:E => :I, 0.05; name = :move); pools = (:E, :I)
    )
    r_ck = Recurrence(
        k_pri; coupling = ktv_c,
        modifiers = (dep = dep_named, flow = flow_only)
    )
    res_ck = r_ck(
        fill(1.2, 2, 10); add = fill(1.0, 2, 10),
        history = zeros(2, 0), record = Trace()
    )
    total = sum(W) + sum(dm) + sum(y1) + sum(y2) + sum(res_ck.y) +
        sum(res_ck.trace.dep) + sum(res_ck.trace.flow.move)
    return (total, y1[end] + y2[end] + res_ck.y[end, end])
end

function operators_views_windows()
    r = Recurrence([0.5, 0.3, 0.2]; coupling = [0.9 0.1; 0.15 0.85])
    R = [1.2 - 0.02 * t for _ in 1:2, t in 1:15]
    h = [1.0 1.5 2.0; 0.5 1.0 1.5]
    y_plain = NoAdjoint(r)(R; history = h)
    p = pressure(r, y_plain; history = h)
    y_rev = reverse(r)(R; tail = h)
    c = Convolution(PerStratum([0.2 0.5 0.3; 0.4 0.4 0.2]))
    t1, t2 = c((y_plain[1, :], y_plain[2, :]))
    y_tr = c'(y_plain)
    c_tv = Convolution(
        TimeVarying([0.2 + 0.01 * t for _ in 1:3, t in 1:15], Primary())
    )
    y_tr_tv = c_tv'(y_plain[1, :])
    w1 = window_sums(y_plain, [5, 10, 15])
    w2 = window_sums(y_plain, [1, 4, 9], [5, 10, 15])
    ct1 = contributions(Convolution([0.3, 0.5, 0.2]), y_plain[1, :])
    table = reshape(collect(1.0:18.0), 3, 6)
    ct2 = contributions(table; stop = 5)
    total = sum(y_plain) + sum(p) + sum(y_rev) + sum(t1) + sum(t2) +
        sum(y_tr) + sum(y_tr_tv) + sum(w1) + sum(w2) + sum(ct1) + sum(ct2)
    return (total, w2[end, end] + y_rev[end, end])
end

function growth_steady()
    r = Recurrence([0.2, 0.5, 0.3]; coupling = [0.9 0.1; 0.25 0.75])
    g = growth(r, PerStratum([1.6, 1.1]))
    back = growth_gain(r, g.rate)
    h = exponential_history(10.0 .* g.profile, g.rate, 3)
    y = r(PerStratum([1.6, 1.1]); history = h, stop = 4)
    return (g.rate + back + sum(y), y[end, end])
end

function user_extensions()
    m1 = SmoothStep(0.65)
    m2 = CarryWhole(PerStratum([0.4, 0.5]))
    m3 = PairMixMod(0.5)
    m4 = EvenMix(0.2)
    c1 = RankOneCouple([0.8, 0.4], [0.6, 0.4])
    c2 = InPlaceCouple(0.2)
    mods = (
        smooth = m1, pair = m3, carry = m2, mix = m4,
        ramp = Transform(*, RampParam(0.02)),
    )
    r1 = Recurrence([0.5, 0.5]; coupling = c1, modifiers = mods)
    res1 = r1(fill(1.1, 2, 12); history = [1.0 2.0; 0.5 1.5], record = Trace())
    r2 = Recurrence([0.6, 0.4]; coupling = c2)
    y2 = r2(fill(1.05, 2, 12); history = [1.0 1.0; 2.0 2.0])
    flags = Int(ismodifier(m1)) + Int(!isstateless(m1)) + Int(!islinear(m1)) +
        Int(islinear(m4)) + Int(blocks(m3) == (2, 1)) +
        Int(Serial() isa CR.Executor)
    total = sum(res1.y) + sum(res1.trace.smooth.smoothed) +
        sum(res1.trace.pair) + sum(res1.trace.carry) + sum(y2) + flags
    return (total, res1.y[end, end] + y2[end, end])
end

# Expected checksums, from the untrimmed run.
const EXPECTED = (
    renewal = (14312.180421651366, 75.49579395833648),
    convolution = (240.80891874123293, 3.663378885777023),
    depletion_flows = (1145.1167080354787, 0.003893786272316724),
    transform_derived = (958.5901518870926, 16.12111590713957),
    coupled = (26271.092770674793, 0.04407131537196616),
    threaded_loop = (73810.0, 3600.0),
    state_resume_select = (15358.910416414545, 8.655316206578991),
    depletion_forms_overflow = (269.827798369269, 5.7877074507556525),
    redistribute_allocate = (998.6934329304806, 23.000000000000004),
    couplings_batches = (311.75015536225544, 9.535976203223656),
    shapes_gather_piecewise = (164.129040929285, 6.741173549575491),
    computed_kernels_delays = (10155.642626500603, 25.326166836169875),
    operators_views_windows = (587.2756620601178, 16.89276714119771),
    growth_steady = (69.17036937153823, 6.390766395882188),
    user_extensions = (120.21682946057365, 2.837710582905201),
)

# A relative 1e-8 allows for BLAS and fused multiply-adds that differ in the
# last bits across CPUs and Julia versions, and still catches a real change.
function check(name::String, got::NTuple{2, Float64}, want::NTuple{2, Float64})
    ok = all(isapprox.(got, want; rtol = 1.0e-8))
    println(
        Core.stdout, ok ? "ok   " : "FAIL ", name, " ", got[1], " ", got[2]
    )
    return ok
end

function (@main)(args::Vector{String})::Cint
    ok = check("renewal", renewal(), EXPECTED.renewal)
    ok &= check("convolution", convolution(), EXPECTED.convolution)
    ok &= check("depletion_flows", depletion_flows(), EXPECTED.depletion_flows)
    ok &= check(
        "transform_derived", transform_derived(), EXPECTED.transform_derived
    )
    ok &= check("coupled", coupled(), EXPECTED.coupled)
    ok &= check("threaded_loop", threaded_loop(), EXPECTED.threaded_loop)
    ok &= check(
        "state_resume_select", state_resume_select(),
        EXPECTED.state_resume_select
    )
    ok &= check(
        "depletion_forms_overflow", depletion_forms_overflow(),
        EXPECTED.depletion_forms_overflow
    )
    ok &= check(
        "redistribute_allocate", redistribute_allocate(),
        EXPECTED.redistribute_allocate
    )
    ok &= check(
        "couplings_batches", couplings_batches(), EXPECTED.couplings_batches
    )
    ok &= check(
        "shapes_gather_piecewise", shapes_gather_piecewise(),
        EXPECTED.shapes_gather_piecewise
    )
    ok &= check(
        "computed_kernels_delays", computed_kernels_delays(),
        EXPECTED.computed_kernels_delays
    )
    ok &= check(
        "operators_views_windows", operators_views_windows(),
        EXPECTED.operators_views_windows
    )
    ok &= check("growth_steady", growth_steady(), EXPECTED.growth_steady)
    ok &= check("user_extensions", user_extensions(), EXPECTED.user_extensions)
    return ok ? 0 : 1
end

end
