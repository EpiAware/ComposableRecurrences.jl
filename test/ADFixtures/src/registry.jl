# The scenario registry: the scenarios, the calls they make and the lists
# that say how each backend takes them. It needs no AD package, so the unit
# tests include it on its own to run checks across the scenarios; the
# `ADFixtures` module includes it and adds the AD layer (`ad_layer.jl`).

# Loaded so the scenarios that ask for `FFTMethod()` can take the transform.
import FFTW
using ComposableRecurrences
using ComposableRecurrences: Derived, Recent, FFTMethod
using ComposableRecurrences: ComposableRecurrences, NoAdjoint
using Distributions: NegativeBinomial, Poisson
using LinearAlgebra: Diagonal, I, mul!
using FillArrays: Fill
using SparseArrays: SparseMatrixCSC, sparse

# The benchmark history loads these fixtures with the last few tagged
# releases (see `supports`). Releases before `forward!` call `forward` for
# every role, with a pointwise modifier's step on stratum `k`'s scalars
# returning `(v′, s′)`, so each user type here defines that method there.
const IN_PLACE = isdefined(ComposableRecurrences, :forward!)
# Whether a pointwise or blockwise modifier is written as a pure step,
# `step(m, θ, v, s)`, which the rule differentiates locally.
const PURE_STEP = isdefined(ComposableRecurrences, :step_pullback)
# Whether such a modifier records its own trace as a pure function,
# `trace(m, θ, v, s, v′, s′)`, rather than with `forward!` on views.
const PURE_TRACE = isdefined(ComposableRecurrences, :trace)

# A `Depletion` with a form and a starting pool, spelled as the loaded release
# takes it: as a draw and flows since `Depletion` took its pieces, with the
# exponent held by the form and removals a count out of the pool after the
# draw, and as a positional form with `pool0` before.
const PIECE_DEPLETION =
    :α in fieldnames(Base.unwrap_unionall(ComposableRecurrences.Hazard))
# Inlined, as Enzyme refuses a constant array in a struct that a function
# returns unless the function is inlined, which code coverage can stop.
@inline function depletion(
        N; form = ComposableRecurrences.Hazard(), pool0 = nothing, kw...
    )
    PIECE_DEPLETION || return ComposableRecurrences.Depletion(
        N, form; pool0, kw...
    )
    return _piece_depletion(N, form, pool0; kw...)
end
@inline function _piece_depletion(
        N, form, pool0; heterogeneity = nothing, removals = nothing
    )
    return ComposableRecurrences.Depletion(
        N, _with_exponent(form, heterogeneity), _removals(removals)...;
        pools = (S = pool0,)
    )
end
_with_exponent(form, α) = _exponent_of(form, α)
_with_exponent(form, ::Nothing) = form
_exponent_of(::ComposableRecurrences.Hazard, α) = ComposableRecurrences.Hazard(
    α
)
_exponent_of(::ComposableRecurrences.Floor, α) = ComposableRecurrences.Floor(α)
_removals(::Nothing) = ()
function _removals(r)
    CR = ComposableRecurrences
    return (CR.Flow(:S => 0, r; form = CR.Truncate()),)
end

# A `forward!` method that writes in place on every release, an `Init` or a
# `Pressure`: as written, or on a release before `forward!` as `forward`.
macro in_place(def)
    return esc(IN_PLACE ? def : _as_forward(def))
end
_as_forward(x) = x
_as_forward(x::QuoteNode) = x.value === :forward! ? QuoteNode(:forward) : x
_as_forward(x::Expr) = Expr(x.head, map(_as_forward, x.args)...)

# A pointwise modifier, declared as the loaded release takes it: `blocks`
# `(1, 1)` where `ispointwise` follows from `blocks`, and `ispointwise`
# before. The probe asks the release itself; a release without `blocks`
# takes `ispointwise`.
struct _BlocksProbe end
const POINTWISE_BLOCKS = isdefined(ComposableRecurrences, :blocks) && begin
    @eval ComposableRecurrences.blocks(::_BlocksProbe) = (1, 1)
    Base.invokelatest(ComposableRecurrences.ispointwise, _BlocksProbe())
end
macro pointwise(T)
    POINTWISE_BLOCKS && return :(
        $ComposableRecurrences.blocks(::$(esc(T))) = (1, 1)
    )
    return :($ComposableRecurrences.ispointwise(::$(esc(T))) = true)
end

# An added value and a clamp, as the loaded release spells them:
# `Transform(+, b)` and `Transform(clamp, lo, hi)`, and `Add` and `Clamp`
# before.
const ADD_MODIFIER = isdefined(ComposableRecurrences, :Add)
const CLAMP_MODIFIER = isdefined(ComposableRecurrences, :Clamp)
function added(b)
    ADD_MODIFIER && return ComposableRecurrences.Add(b)
    return ComposableRecurrences.Transform(+, b)
end
function clamped(lo, hi)
    CLAMP_MODIFIER && return ComposableRecurrences.Clamp(lo, hi)
    return ComposableRecurrences.Transform(clamp, lo, hi)
end

# A call that also returns its state, its trace or only its pressure, as
# the loaded release spells it: markers in `record` on the call, names in
# `record` before them, `state = true` or `trace = true` before that, and
# `with_state` before that. The trace comes back as `(y, tr)` with the
# modifiers' traces in `tr.modifiers` and the pressure in `tr.pressure`,
# on every release. They are inlined, as a call that takes an operator with
# constant arrays beside fitted ones needs runtime activity from Enzyme.
const MARKER_RECORD = isdefined(ComposableRecurrences, :Resume)
const RECORD_KEYWORD = isdefined(ComposableRecurrences, :_recorded)
const STATE_KEYWORD = !isdefined(ComposableRecurrences, :with_state)
# The names a release before the markers reads in `record`.
const _STATE_NAMES = (:state,)
const _TRACE_NAMES = (:trace,)
const _PRESSURE_NAMES = (:pressure,)
@inline function returning_state(op, args...; kwargs...)
    if MARKER_RECORD
        return op(args...; kwargs..., record = ComposableRecurrences.Resume())
    end
    RECORD_KEYWORD && return op(args...; kwargs..., record = _STATE_NAMES)
    STATE_KEYWORD && return op(args...; kwargs..., state = true)
    return ComposableRecurrences.with_state(op, args...; kwargs...)
end
@inline function returning_trace(op, args...; kwargs...)
    if MARKER_RECORD
        rec = (ComposableRecurrences.Pressure(), ComposableRecurrences.Trace())
        out = op(args...; kwargs..., record = rec)
        return out.y, (; modifiers = out.trace, out.pressure)
    end
    RECORD_KEYWORD && return op(args...; kwargs..., record = _TRACE_NAMES)
    return op(args...; kwargs..., trace = true)
end
# Pressure-only call; older releases return the whole trace.
const NAMED_RECORDS = isdefined(ComposableRecurrences, :_RECORD_PARTS)
@inline function returning_pressure(op, args...; kwargs...)
    if MARKER_RECORD
        rec = ComposableRecurrences.Pressure()
        out = op(args...; kwargs..., record = rec)
        return out.y, (; out.pressure)
    end
    NAMED_RECORDS && return op(args...; kwargs..., record = _PRESSURE_NAMES)
    return returning_trace(op, args...; kwargs...)
end
# The output of a call resumed from a state, which some releases before
# `record` returned with the next state.
function resumed(op, args...; kwargs...)
    out = op(args...; kwargs...)
    return out isa Tuple ? first(out) : out
end

@doc raw"""
CTIDM's floored susceptible depletion as a pointwise modifier: the value is
scaled by `max(s / pop, 1e-6)` and removed from the pool `s`, which starts at
`pop`. With the pure step `pop` is a parameter, such as `PerStratum(pops)`;
otherwise it is a vector over the strata.
"""
struct FlooredDepletion{P}
    pop::P
end
@pointwise FlooredDepletion
if PURE_STEP
    ComposableRecurrences.init(::FlooredDepletion, θ, history) = θ.pop
    function ComposableRecurrences.step(::FlooredDepletion, θ, v, s)
        v′ = max(s / θ.pop, 1.0e-6) * v
        return v′, s - v′
    end
else
    @in_place function ComposableRecurrences.forward!(
            m::FlooredDepletion, ::ComposableRecurrences.Init, s, history
        )
        s .= m.pop
        return nothing
    end
end
if PURE_STEP
elseif IN_PLACE
    function ComposableRecurrences.forward!(
            m::FlooredDepletion, ::ComposableRecurrences.Step, v, s, t
        )
        for k in eachindex(v, s)
            v′ = max(s[k] / m.pop[k], 1.0e-6) * v[k]
            v[k], s[k] = v′, s[k] - v′
        end
        return nothing
    end
else
    function ComposableRecurrences.forward(
            m::FlooredDepletion, ::ComposableRecurrences.Step, v, s, t, k
        )
        v′ = max(s / m.pop[k], 1.0e-6) * v
        return v′, s - v′
    end
end

@doc raw"""
Floored depletion from one scalar pool size `N` shared by every stratum, so
the scalar field is differentiated.
"""
struct ScalarDepletion{T}
    N::T
end
if PURE_STEP
    ComposableRecurrences.init(::ScalarDepletion, θ, history) = θ.N
    function ComposableRecurrences.step(::ScalarDepletion, θ, v, s)
        v′ = max(s / θ.N, 1.0e-6) * v
        return v′, s - v′
    end
else
    @in_place function ComposableRecurrences.forward!(
            m::ScalarDepletion, ::ComposableRecurrences.Init, s, history
        )
        fill!(s, m.N)
        return nothing
    end
end
@pointwise ScalarDepletion
if PURE_STEP
elseif IN_PLACE
    function ComposableRecurrences.forward!(
            m::ScalarDepletion, ::ComposableRecurrences.Step, v, s, t
        )
        for k in eachindex(v, s)
            v′ = max(s[k] / m.N, 1.0e-6) * v[k]
            v[k], s[k] = v′, s[k] - v′
        end
        return nothing
    end
else
    function ComposableRecurrences.forward(
            m::ScalarDepletion, ::ComposableRecurrences.Step, v, s, t, k
        )
        v′ = max(s / m.N, 1.0e-6) * v
        return v′, s - v′
    end
end

# Consecutive blocks of `θ` with the given shapes, as reshaped views. The
# block ends are a tuple computed before the blocks are built, so the blocks
# are inferred: a closure that captured and advanced an offset would box it,
# and Enzyme cannot differentiate every scenario built from uninferred
# blocks. It is not inlined, so the block ranges are not folded into
# constants that Enzyme cannot type when a scenario is called dynamically.
@noinline function _unpack(θ, shapes::Vararg{Tuple, N}) where {N}
    lens = map(prod, shapes)
    return map(shapes, cumsum(lens), lens) do sh, stop, n
        reshape(view(θ, (stop - n + 1):stop), sh...)
    end
end

# The arrays `xs` flattened into one parameter vector.
_flat(xs...) = reduce(vcat, map(vec, xs))

const S, L, T = 3, 4, 12
const W1 = [sin(t) for t in 1:T]
const WS = [cos(a * t) for a in 1:S, t in 1:T]
# The weights of traces with several rows per stratum. They are stacked here, as
# on Julia 1.12 Enzyme's default mode refuses a `vcat` of a constant global
# inside a loss.
const WS_X2, WS_X3, WS_X4 = [WS; WS], [WS; WS; WS], [WS; WS; WS; WS]
const G0 = exp.(-0.4 .* (1:L)) ./ sum(exp.(-0.4 .* (1:L)))
const K0 = [0.8 0.1 0.1; 0.2 0.7 0.1; 0.0 0.3 0.7]
const KS = sparse([0.8 0.2 0.0; 0.0 0.7 0.3; 0.1 0.0 0.9])
const POP = [60.0, 90.0, 70.0]
const LOGR = [0.1 * sin(a + t) for a in 1:S, t in 1:T]

# Each scenario takes `w`, which wraps the operator: `identity` runs the
# analytic adjoint and `NoAdjoint` plain AD of the same call.
function _renewal(w, θ)
    g, logh, logR = _unpack(θ, (L,), (L,), (T,))
    y = w(Recurrence(g))(exp.(logR); history = exp.(logh))
    return sum(W1 .* log.(y))
end

# The renewal with its gain given as a parameter, read in the step loop, on
# the buffer run and on the one-lag scan.
function _renewal_param_gain(w, θ)
    g, logh, logR = _unpack(θ, (L,), (L,), (T,))
    gain = Derived(exp, TimeVarying(logR))
    y = w(Recurrence(g))(gain; history = exp.(logh), stop = T)
    return sum(W1 .* log.(y))
end
function _scan_param_gain(w, θ)
    logh, logR = _unpack(θ, (1,), (T,))
    gain = Derived(exp, TimeVarying(logR))
    y = w(Recurrence([0.9]))(gain; history = exp.(logh), stop = T)
    return sum(W1 .* log.(y))
end

# A kernel with a weight on lag 0: of one series with imports, and of strata
# with a weight that varies by stratum and time.
function _same_day(w, θ)
    g, w0, logh, logR, loga = _unpack(θ, (L,), (1,), (L,), (T,), (T,))
    y = w(Recurrence(g; same_day = only(w0)))(
        exp.(logR); history = exp.(logh), add = exp.(loga)
    )
    return sum(W1 .* log.(y))
end
function _same_day_strata(w, θ)
    G, W, logh, logR = _unpack(θ, (S, L), (S, T), (S, L), (S, T))
    r = Recurrence(
        PerStratum(G); same_day = TimeVarying(PerStratum(W)), coupling = 0.9I
    )
    (; y, pressure) = w(r)(
        exp.(logR); history = exp.(logh),
        record = ComposableRecurrences.Pressure()
    )
    return sum(WS .* log.(y)) + sum(abs2, pressure)
end
# The same with imports that are not differentiated.
function _same_day_imports(w, θ)
    g, w0, logh, logR = _unpack(θ, (L,), (1,), (L,), (T,))
    y = w(Recurrence(g; same_day = only(w0)))(
        exp.(logR); history = exp.(logh), add = IMPORTS[1, :]
    )
    return sum(W1 .* log.(y))
end
function _same_day_strata_imports(w, θ)
    g, w0, logh, logR = _unpack(θ, (L,), (S,), (S, L), (S, T))
    y = w(Recurrence(g; same_day = PerStratum(w0)))(
        exp.(logR); history = exp.(logh), add = IMPORTS
    )
    return sum(log.(y))
end
const IMPORTS = [0.5 + 0.1 * k + 0.05 * t for k in 1:S, t in 1:T]

# A weight on lag 0 with a pool for each stratum, with and without a coupling,
# and from the delay of each pair and of each route.
function _same_day_pool(w, θ)
    g, w0, logR, logN = _unpack(θ, (L,), (S,), (S, T), (S,))
    pool = ComposableRecurrences.Depletion(PerStratum(exp.(logN)))
    r = Recurrence(g; same_day = PerStratum(w0), modifiers = (pool,))
    y = w(r)(exp.(logR); history = ones(S, L))
    return sum(WS .* log.(y))
end
function _same_day_mixed(w, θ)
    g, w0, logR, logN, K = _unpack(θ, (L,), (S,), (S, T), (S,), (S, S))
    pool = ComposableRecurrences.Depletion(PerStratum(exp.(logN)))
    r = Recurrence(
        g; same_day = PerStratum(w0), coupling = K, modifiers = (; pool)
    )
    out = w(r)(
        exp.(logR); history = ones(S, L), record = (
            ComposableRecurrences.Pressure(), ComposableRecurrences.Trace(),
        )
    )
    return sum(WS .* log.(out.y)) + sum(out.trace.pool) / 100 +
        sum(abs2, out.pressure)
end
# Noise on the solved value of each step: of one series, and of strata that mix
# between a pool the step solves with and one that takes the noisy value.
struct SolvedNoise{E}
    e::E
end
if isdefined(ComposableRecurrences, :aftersolve)
    ComposableRecurrences.isstateless(::SolvedNoise) = true
    ComposableRecurrences.aftersolve(::SolvedNoise) = true
    function ComposableRecurrences.step(::SolvedNoise, θ, v, s)
        return v + sqrt(v) * θ.e / 10, nothing
    end
end
function _solved_noise(w, θ)
    g, w0, logR, e = _unpack(θ, (L,), (1,), (T,), (T,))
    r = Recurrence(
        g; same_day = only(w0), modifiers = (SolvedNoise(TimeVarying(e)),)
    )
    out = w(r)(
        exp.(logR); history = ones(L), record = ComposableRecurrences.Pressure()
    )
    return sum(W1 .* out.y) + sum(abs2, out.pressure)
end
function _solved_noise_pools(w, θ)
    g, w0, logR, e, logN, K = _unpack(
        θ, (L,), (S,), (S, T), (S, T), (S,), (S, S)
    )
    N = exp.(logN)
    pool(N) = ComposableRecurrences.Depletion(PerStratum(N))
    noise = SolvedNoise(TimeVarying(PerStratum(e)))
    r = Recurrence(
        g; same_day = PerStratum(w0), coupling = K,
        modifiers = (; before = pool(N), noise, after = pool(2 .* N))
    )
    out = w(r)(
        exp.(logR); history = ones(S, L), record = (
            ComposableRecurrences.Pressure(), ComposableRecurrences.Trace(),
        )
    )
    return sum(WS .* out.y) + sum(abs2, out.pressure) +
        sum(out.trace.before) / 100 + sum(out.trace.after) / 100
end
function _same_day_pairs(w, θ)
    logμ, logR = _unpack(θ, (S, S), (S, T))
    r = Recurrence(Pairwise(Poisson.(exp.(logμ))); lags = L + 1)
    y = w(r)(exp.(logR); history = ones(S, L))
    return sum(WS .* log.(y))
end
function _same_day_routes(w, θ)
    logμ, logR, K = _unpack(θ, (2,), (S, T), (S, S))
    d, e = Poisson(exp(logμ[1])), Poisson(exp(logμ[2]))
    r = Recurrence(Pairwise(K => d, 0.1I => e); lags = L + 1)
    y = w(r)(exp.(logR); history = ones(S, L))
    return sum(WS .* log.(y))
end
# A user's coupling on a route: a share of each stratum's own pressure, and a
# tenth of all. With delays this long a step settles in a few passes, so plain
# AD of the passes is as exact as the checks ask.
struct SharedTenth{A}
    a::A
end
if isdefined(ComposableRecurrences, :couple)
    function ComposableRecurrences.couple(::SharedTenth, θ, p, t)
        return θ.a .* p .+ sum(p) ./ 10
    end
end
function _same_day_user_route(w, θ)
    logR, logN, K, a = _unpack(θ, (S, T), (S,), (S, S), (1,))
    r = Recurrence(
        Pairwise(K => Poisson(3.0), SharedTenth(only(a)) => Poisson(4.0));
        lags = L + 1,
        modifiers = (ComposableRecurrences.Depletion(PerStratum(exp.(logN))),)
    )
    out = w(r)(
        exp.(logR); history = ones(S, L),
        record = ComposableRecurrences.Pressure()
    )
    return sum(WS .* log.(out.y)) + sum(abs2, out.pressure)
end

# The one-lag scan, and a delay, each seeded by a number.
function _scan_number_history(w, θ)
    logh, logR = _unpack(θ, (1,), (T,))
    y = w(Recurrence([0.9]))(exp.(logR); history = exp(only(logh)))
    return sum(W1 .* log.(y))
end
function _delay_number_history(w, θ)
    g, w0, ϵ = _unpack(θ, (2,), (1,), (T,))
    return sum(W1 .* w(Convolution(g))(ϵ; history = only(w0)))
end

# One value before time 1 for each stratum, as `PerStratum` of a vector:
# coupled strata of a recurrence, and a delay.
function _strata_history(w, θ)
    logh, logR = _unpack(θ, (S,), (S, T))
    r = Recurrence([0.9]; coupling = K0)
    y = w(r)(exp.(logR); history = PerStratum(exp.(logh)))
    return sum(WS .* log.(y))
end
function _delay_strata_history(w, θ)
    g, w0, ϵ = _unpack(θ, (2,), (S,), (S, T))
    return sum(WS .* w(Convolution(g))(ϵ; history = PerStratum(w0)))
end

# Strata with a gain per stratum and an add read from a per-group force,
# itself a `Derived`, by each stratum of its group, as parameters, with no
# modifiers, so the traced step of Reactant reads them too.
const GATHER_ROWS = [1, 1, 2]
function _param_gather(w, θ)
    g, logh, logσ, logf = _unpack(θ, (L,), (S, L), (S,), (2, T))
    σ = PerStratum(logσ)
    force = Derived(exp, TimeVarying(PerStratum(logf)))
    f = ComposableRecurrences.Gather(force, GATHER_ROWS)
    add = Derived(_gain_times, σ, f)
    y = w(Recurrence(g))(
        Derived(exp, σ); history = exp.(logh), add, stop = T
    )
    return sum(WS .* log.(y))
end

function _renewal_strata(w, θ)
    g, K, logh, logR = _unpack(θ, (L,), (S, S), (S, L), (S, T))
    dep = depletion(PerStratum(POP); form = ComposableRecurrences.Floor())
    r = Recurrence(g; coupling = K, modifiers = (dep,))
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

# A differentiated heterogeneity exponent: the built-in forms' default
# exponent is fixed, so these keep the float exponent's power and log on
# every backend.
function _heterogeneity(w, θ, form)
    α, logh, logR = _unpack(θ, (1,), (S, L), (S, T))
    dep = depletion(PerStratum(POP); form = form, heterogeneity = only(α))
    r = Recurrence(G0; coupling = K0, modifiers = (dep,))
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end
_heterogeneity_hazard(w, θ) = _heterogeneity(
    w, θ, ComposableRecurrences.Hazard()
)
_heterogeneity_floor(w, θ) = _heterogeneity(w, θ, ComposableRecurrences.Floor())

# An operator whose modifier type is chosen at run time: the branch reads a
# value the compiler cannot fold, so the operator is a `Union` of two
# recurrences, one with a `Hazard` depletion and one with a `Floor` one. The
# `Union` is what is under test: the run takes the `Hazard` branch, and the
# `Floor` branch's gradients are those of the floored depletion scenario.
# Each branch builds its own operator: a `Union`-typed modifier put in a
# tuple for the constructor, or passed to a function, fails Enzyme reverse's
# compiler.
const FLOOR_CHOSEN = Ref(false)
function _chosen_at_run_time(w, θ)
    logh, logR = _unpack(θ, (S, L), (S, T))
    N = sum(POP)
    r = if FLOOR_CHOSEN[]
        Recurrence(
            G0; coupling = K0,
            modifiers = (depletion(N; form = ComposableRecurrences.Floor()),)
        )
    else
        Recurrence(G0; coupling = K0, modifiers = (depletion(N),))
    end
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

# A scalar modifier field, a Float32 kernel and Float64 history.
const G0F = Float32.(G0)
function _scalar_field_mixed(w, θ)
    N, logR = θ[1], _unpack(view(θ, 2:length(θ)), (S, T))[1]
    r = Recurrence(G0F; coupling = K0, modifiers = (ScalarDepletion(N),))
    y = w(r)(exp.(logR); history = fill(5.0, S, L))
    return sum(WS .* log.(y))
end

@doc raw"""
Smoothing of the value, with a saturation a flag switches on and an integer
scale: fields that are not floats beside fields that are.
"""
struct MixedFields{A, K}
    a::A
    flag::Bool
    n::Int
    κ::K
end
if PURE_STEP
    ComposableRecurrences.init(::MixedFields, θ, history) = last(history)
    function ComposableRecurrences.step(m::MixedFields, θ, v, s)
        s′ = θ.a * s + (1 - θ.a) * v
        y = m.flag ? s′ * θ.κ / (θ.κ + s′) : s′
        return m.n * y, s′
    end
end
@pointwise MixedFields
function _mixed_fields(w, θ)
    a, κ, logR = θ[1], θ[2], _unpack(view(θ, 3:length(θ)), (S, T))[1]
    m = MixedFields(a, true, 2, κ)
    r = Recurrence(G0; coupling = K0, modifiers = (m,))
    y = w(r)(exp.(logR); history = fill(5.0, S, L))
    return sum(WS .* log.(y))
end

# A scalar modifier field next to a modifier with an array field, under the
# default coupling: the operator holds both floats and arrays.
function _array_and_scalar_fields(w, θ)
    b = θ[1]
    logh = reshape(view(θ, 2:(1 + S * L)), S, L)
    logR = reshape(view(θ, (2 + S * L):(1 + S * L + S * T)), S, T)
    mods = (
        depletion(PerStratum(POP); form = ComposableRecurrences.Floor()),
        added(b),
    )
    y = w(Recurrence(G0; modifiers = mods))(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

# The strata split into two groups, each rescaled to a total per group and
# day.
const GROUPS = [1:2, 3:3]
function _allocate(w, θ)
    g, logh, logR, logtot = _unpack(θ, (L,), (S, L), (S, T), (2, T))
    split = ComposableRecurrences.Allocate(
        GROUPS, TimeVarying(PerStratum(exp.(logtot)))
    )
    y = w(Recurrence(g; modifiers = (split,)))(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

# The grouped totals with the gain and add given as parameters, read in the
# step loop: the gain is `exp` of the log growth, and the add the gain times
# a pre-grid force, so neither is built by broadcasting.
_gain_times(d, f) = exp(d) * f
function _param_inputs(w, θ)
    g, logh, logR, force, logtot = _unpack(
        θ, (L,), (S, L), (S, T), (S, T), (2, T)
    )
    split = ComposableRecurrences.Allocate(
        GROUPS, TimeVarying(PerStratum(exp.(logtot)))
    )
    D = TimeVarying(PerStratum(logR))
    add = Derived(_gain_times, D, TimeVarying(PerStratum(force)))
    y = w(Recurrence(g; modifiers = (split,)))(
        Derived(exp, D); history = exp.(logh), add, stop = T
    )
    return sum(WS .* log.(y))
end

# The same with the log growth given days by strata and read through its
# transpose, so the parameters wrap a `Transpose`.
function _param_transposed(w, θ)
    g, logh, logRt, force = _unpack(θ, (L,), (S, L), (T, S), (S, T))
    D = TimeVarying(PerStratum(transpose(logRt)))
    add = Derived(_gain_times, D, TimeVarying(PerStratum(force)))
    y = w(Recurrence(g))(Derived(exp, D); history = exp.(logh), add, stop = T)
    return sum(WS .* log.(y))
end

# A `Redistribute` of a fixed movement matrix whose columns sum to 0.9,
# with `leak = true`. Enzyme's rule tester perturbs the operator's matrix
# itself by finite differences, which a matrix whose columns must sum to
# one would refuse at `Init`; columns below one leave it room. The
# fixtures keep every entry further from zero than that step, as an entry
# pushed below zero is refused too.
@inline _leaky(M) = ComposableRecurrences.Redistribute(0.9 .* M; leak = true)

# The grouped totals with imports: a share of each group's total lands in
# the pattern the other group sends, read before the first group's strata
# spill into each other. The spill kernel is differentiated too.
function _allocate_imports(w, θ)
    g, logh, logR, logtot, φ, P, K, ε = _unpack(
        θ, (L,), (S, L), (S, T), (2, T), (2, T), (S, S), (S, S), (S,)
    )
    split = ComposableRecurrences.Allocate(
        GROUPS, TimeVarying(PerStratum(exp.(logtot)));
        imports = (TimeVarying(PerStratum(φ)), P),
        spill = _leaky(ComposableRecurrences.Redistribute(K, ε).M)
    )
    y = w(Recurrence(g; modifiers = (split,)))(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

# The same groups with an empty group between them and one after them: their
# totals and fractions are in `θ` but unused, so their gradients are zero.
const GROUPS_EMPTY = [1:2, 3:2, 3:3, 4:3]
function _allocate_empty(w, θ)
    g, logh, logR, logtot = _unpack(θ, (L,), (S, L), (S, T), (4, T))
    split = ComposableRecurrences.Allocate(
        GROUPS_EMPTY, TimeVarying(PerStratum(exp.(logtot)))
    )
    y = w(Recurrence(g; modifiers = (split,)))(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end
function _allocate_empty_imports(w, θ)
    g, logh, logR, logtot, φ, P, K, ε = _unpack(
        θ, (L,), (S, L), (S, T), (4, T), (4, T), (S, S), (S, S), (S,)
    )
    split = ComposableRecurrences.Allocate(
        GROUPS_EMPTY, TimeVarying(PerStratum(exp.(logtot)));
        imports = (TimeVarying(PerStratum(φ)), P),
        spill = _leaky(ComposableRecurrences.Redistribute(K, ε).M)
    )
    y = w(Recurrence(g; modifiers = (split,)))(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

# Dense matrices held as `Matrix`, as `collect` gives them, so the dense
# pullbacks of the coupling, `Redistribute` and the import pattern run.
function _dense_matrices(w, θ)
    g, C, logh, logR, logtot, P, K, ε = _unpack(
        θ, (L,), (S, S), (S, L), (S, T), (2, T), (S, S), (S, S), (S,)
    )
    split = ComposableRecurrences.Allocate(
        GROUPS, TimeVarying(PerStratum(exp.(logtot)));
        imports = (0.2, collect(P)),
        spill = _leaky(ComposableRecurrences.Redistribute(collect(K), ε).M)
    )
    mods = (
        _leaky(ComposableRecurrences.Redistribute(collect(K), 0.3).M),
        split,
    )
    r = Recurrence(g; coupling = collect(C), modifiers = mods)
    return sum(WS .* log.(w(r)(exp.(logR); history = exp.(logh))))
end

# Movement between strata from a kernel and an intensity per origin and
# time, both reshaped from θ, before a depletion.
_movement_time_varying(w, θ) = _movement_with(w, θ; leak = Val(false))

# The same through the public `Redistribute(K, ε; leak = true)`, with a
# kernel whose columns sum to less than one, so part of what moves leaves.
_movement_leak(w, θ) = _movement_with(w, θ; leak = Val(true))

# The movement's loss, with `leak` a type parameter (see `Redistribute`).
function _movement_with(w, θ; leak::Val{LEAK}) where {LEAK}
    g, K, ε, logh, logR = _unpack(θ, (L,), (S, S), (S, T), (S, L), (S, T))
    mods = (
        ComposableRecurrences.Redistribute(K, ε; leak = LEAK),
        ComposableRecurrences.Depletion(PerStratum(POP)),
    )
    y = w(Recurrence(g; modifiers = mods))(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

# Movement whose intensity reads the recent outputs: each origin sends
# more as its own incidence rises, through a kernel and a scale in `θ`.
function _movement_recent(w, θ)
    K, κ, logh, logR = _unpack(θ, (S, S), (1,), (S, L), (S, T))
    ε = Derived(x -> 0.2 * tanh(x), κ[1] * ComposableRecurrences.Recent(3))
    mods = (
        ComposableRecurrences.Redistribute(K, ε),
        ComposableRecurrences.Depletion(PerStratum(POP)),
    )
    y = w(Recurrence(G0; modifiers = mods))(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

# Imports by a pattern that varies over time, one fraction and no spill.
function _allocate_imports_time_varying(w, θ)
    g, logh, logR, φ, P = _unpack(θ, (L,), (S, L), (S, T), (1,), (S, S, T))
    split = ComposableRecurrences.Allocate(
        GROUPS, PerStratum([6.0, 3.0]); imports = (φ[1], TimeVarying(P))
    )
    y = w(Recurrence(g; modifiers = (split,)))(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

function _sparse(w, θ)
    v, logh, R = _unpack(θ, (length(KS.nzval),), (S, L), (S, T))
    K = SparseMatrixCSC(S, S, KS.colptr, KS.rowval, collect(v))
    y = w(Recurrence(G0; coupling = K))(R; history = exp.(logh))
    return sum(WS .* y)
end

function _diagonal(w, θ)
    d, G, logh, R = _unpack(θ, (S,), (S, L), (S, L), (S, T))
    r = Recurrence(PerStratum(G); coupling = Diagonal(d))
    return sum(WS .* w(r)(R; history = exp.(logh)))
end

# A kernel with weights on a few lags, shared and per stratum: each step
# reads only the lags given.
function _sparse_lags(w, θ)
    g, logh, logR = _unpack(θ, (2,), (L,), (T,))
    r = Recurrence(ComposableRecurrences.Lags([1, L], g))
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(W1 .* log.(y))
end
# No lags: an identity kernel of depth 0, so the add input runs through the
# depletion of a pool whose population is a parameter.
function _no_lags(w, θ)
    loga, logN = _unpack(θ, (T,), (1,))
    kernel = ComposableRecurrences.Lags(Int[], Float64[])
    pool = ComposableRecurrences.Depletion(exp(only(logN)))
    r = Recurrence(kernel; modifiers = (pool,))
    y = w(r)(1.0; add = exp.(loga))
    return sum(W1 .* log.(y))
end
# A convolution with weights on a few lags, shared with a history and per
# stratum without one: each output reads only the lags given.
function _conv_lags(w, θ)
    g, G, X, logh = _unpack(θ, (3,), (S, 3), (S, T), (S, L))
    shared = Convolution(ComposableRecurrences.Lags([0, 2, 5], g))
    each = Convolution(ComposableRecurrences.Lags([1, 3, 6], PerStratum(G)))
    a = w(shared)(X; history = exp.(logh))
    return sum(WS .* a) + sum(WS .* w(each)(X))
end
function _sparse_lags_strata(w, θ)
    G, logh, R = _unpack(θ, (S, 2), (S, L), (S, T))
    kernel = ComposableRecurrences.Lags([2, L], PerStratum(G))
    r = Recurrence(kernel; coupling = K0)
    return sum(WS .* w(r)(R; history = exp.(logh)))
end

# Weights on a few lags in each other form: per time with a coupling,
# per time read at the value's own time, pairwise per time, as routes, and
# in a convolution from lag 0 with its transpose.
function _sparse_lags_time(w, θ)
    G, logh, logR = _unpack(θ, (2, T), (S, L), (S, T))
    kernel = ComposableRecurrences.Lags([1, L], TimeVarying(G))
    r = Recurrence(kernel; coupling = K0)
    return sum(WS .* log.(w(r)(exp.(logR); history = exp.(logh))))
end
function _sparse_lags_primary(w, θ)
    G, logh, logR = _unpack(θ, (S, 2, T), (S, L), (S, T))
    G = TimeVarying(PerStratum(G), ComposableRecurrences.Primary())
    kernel = ComposableRecurrences.Lags([1, L], G)
    y = w(Recurrence(kernel))(
        exp.(logR); history = exp.(logh), start = L + 1
    )
    return sum(WS[:, (L + 1):end] .* log.(y))
end
function _sparse_lags_pairwise(w, θ)
    P, logh, R = _unpack(θ, (S, S, 2, T), (S, L), (S, T))
    kernel = ComposableRecurrences.Lags([2, L], TimeVarying(Pairwise(P)))
    return sum(WS .* w(Recurrence(kernel))(R; history = exp.(logh)))
end
const K1 = [0.6 0.0 0.0; 0.0 0.6 0.0; 0.0 0.0 0.6]
function _sparse_lags_routes(w, θ)
    g, G, logh, R = _unpack(θ, (2,), (S, 1), (S, L), (S, T))
    Lags = ComposableRecurrences.Lags
    kernel = Pairwise(K0 => Lags([1, L], g), K1 => Lags([2], PerStratum(G)))
    return sum(WS .* w(Recurrence(kernel))(R; history = exp.(logh)))
end
function _sparse_lags_conv(w, θ)
    g, X, H = _unpack(θ, (3,), (S, T), (S, L))
    c = Convolution(ComposableRecurrences.Lags([0, 2, L], g))
    y = w(c)(X; history = H)
    z = w(transpose(c))(X; tail = repeat(X[:, end], 1, L))
    return sum(WS .* y) + sum(WS .* z)
end

function _pairwise(w, θ)
    P, logh, R = _unpack(θ, (S, S, L), (S, L), (S, T))
    r = Recurrence(Pairwise(P))
    return sum(WS .* w(r)(R; history = exp.(logh)))
end

function _time_varying(w, θ)
    G, C, logh, ϵ = _unpack(θ, (L, T), (S, S, T), (S, L), (S, T))
    r = Recurrence(TimeVarying(G); coupling = TimeVarying(C))
    return sum(WS .* w(r)(0.9; history = exp.(logh), add = ϵ))
end

# The returned state feeds the loss, so its cotangent reaches the history
# and the depletion pool.
function _with_state(w, θ)
    g, logh, logR = _unpack(θ, (L,), (S, L), (S, T))
    dep = ComposableRecurrences.Depletion(PerStratum(POP))
    r = Recurrence(g; coupling = K0, modifiers = (dep,))
    y, st = returning_state(w(r), exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y)) + sum(st.history) + 0.01 * sum(only(st.states))
end

# Each infector keeps the kernel of its own infection time (`Primary()`),
# per stratum, seeded at times 1 to L.
function _primary(w, θ)
    G, logh, logR = _unpack(θ, (S, L, T), (S, L), (S, T))
    kernel = TimeVarying(PerStratum(G), ComposableRecurrences.Primary())
    r = Recurrence(kernel; coupling = K0)
    y = w(r)(exp.(logR); history = exp.(logh), start = L + 1)
    return sum(WS[:, (L + 1):end] .* log.(y))
end

# Seeded on a growth path from per-stratum levels and one rate, with the
# seed joined before the run.
const WSL = [cos(a * t) for a in 1:S, t in 1:(L + T)]
function _growth_seed(w, θ)
    logI0, r, logR = _unpack(θ, (S,), (1,), (S, T))
    h = ComposableRecurrences.exponential_history(exp.(logI0), only(r), L)
    y = cat(
        h, w(Recurrence(G0; coupling = K0))(exp.(logR); history = h); dims = 2
    )
    return sum(WSL .* log.(y))
end

# Seeded with a total at the growth rate of the first gain, with a delay that
# reads further back than the kernel.
function _growth_rate_seed(w, θ)
    g, logI0, logR, d = _unpack(θ, (L,), (1,), (S, T), (L + 2,))
    r, R = Recurrence(g; coupling = K0), exp.(logR)
    h = ComposableRecurrences.exponential_history(
        exp(only(logI0)), r, R; n = L + 2
    )
    y = w(r)(R; history = h)
    x = w(Convolution(d))(y; history = h)
    return sum(WS .* log.(y)) + sum(WS .* log.(x))
end

# A history read straight from the parameters is a view, as a probabilistic
# model hands it over: a random walk (a unit lag-1 kernel) with its seed
# joined in front, and strata whose history is a reshaped view, joined too.
# The unit lag-1 pullbacks are checked against ForwardDiff in the unit tests.
# The join is `cat` with `dims`, as ReverseDiff cannot `hcat` its tracked
# arrays and Enzyme cannot `vcat` a view and an array.
function _joined_view(w, θ)
    z0, H, ϵ, E = _unpack(θ, (1,), (S, 2), (T,), (S, T))
    y = cat(z0, w(Recurrence([1.0]))(1.0; history = z0, add = ϵ); dims = 1)
    Y = cat(
        H, w(Recurrence([0.5, 0.2]))(ones(S, T); history = H, add = E); dims = 2
    )
    return sum(abs2, y) + sum(W1 .* y[2:end]) + sum(WS .* Y[:, 3:end])
end

# The state returned after the seed and the run, with the seed joined in
# front.
function _with_state_joined(w, θ)
    logh, logR = _unpack(θ, (S, L), (S, T))
    r = Recurrence(G0; coupling = K0)
    h = exp.(logh)
    y, st = returning_state(w(r), exp.(logR); history = h, start = L + 1)
    y = cat(h, y; dims = 2)
    return sum(WS .* log.(y)) + sum(st.history)
end

function _delay(w, θ)
    g, w0, ϵ = _unpack(θ, (L + 1,), (L,), (T,))
    return sum(W1 .* w(Convolution(g))(ϵ; history = w0))
end

function _delay_varying(w, θ)
    G, X = _unpack(θ, (S, L, T), (S, T))
    kernel = TimeVarying(PerStratum(G), ComposableRecurrences.Primary())
    return sum(WS .* w(Convolution(kernel))(X))
end

function _delay_varying_secondary(w, θ)
    G, X, H = _unpack(θ, (L, T), (S, T), (S, 2))
    return sum(
        WS[:, 4:end] .* w(Convolution(TimeVarying(G)))(
            X; history = H, start = 4
        )
    )
end

# A reported delay: a fraction of each stratum's delayed inputs on a
# shared baseline (`conv_gain`).
function _conv_gain(w, θ)
    g, logρ, A, X, H = _unpack(θ, (L,), (S, T), (T,), (S, T), (S, 2))
    y = w(Convolution(g))(X; gain = exp.(logρ), add = A, history = H)
    return sum(WS .* y)
end

# A series that ends before the outputs (`short_conv`): the inputs after its
# end are zero, so only the outputs its lags reach are summed.
const T_SHORT = T ÷ 2
function _short_conv(w, θ)
    g, X = _unpack(θ, (L,), (S, T_SHORT))
    return sum(WS .* w(Convolution(g))(X; stop = T))
end
# The same with a gain, an add input, a history and a later start, which
# load into a buffer.
function _short_conv_buffered(w, θ)
    g, logρ, A, X, H = _unpack(θ, (L,), (S, T), (T,), (S, T_SHORT), (S, 2))
    y = w(Convolution(g))(
        X; gain = exp.(logρ), add = A, history = H, start = 2, stop = T
    )
    return sum(WS[:, 2:end] .* y)
end

# A reporting triangle (`triangle`): each input's delay pmf, of its own time,
# spread over the lags, scaled by one ascertainment.
const WT = [cos(a + d * t) for a in 1:S, d in 1:L, t in 1:T]
function _triangle(w, θ)
    G, X, ρ = _unpack(θ, (L, T), (S, T), (1,))
    kernel = TimeVarying(G, ComposableRecurrences.Primary())
    Y = ComposableRecurrences.contributions(
        w(Convolution(kernel)), X; gain = ρ[1]
    )
    return sum(WT .* Y)
end

# The same terms by input time, each input's delay pmf scaled by its own
# value, up to twice the lags past the last input.
const WTI = [cos(a + d * t) for a in 1:S, d in 1:L, t in 1:(T - 2)]
function _triangle_by_input(w, θ)
    G, X, logρ = _unpack(θ, (L, T), (S, T - 2), (S, T))
    primary = ComposableRecurrences.Primary()
    Y = ComposableRecurrences.contributions(
        w(Convolution(TimeVarying(G, primary))), X;
        gain = exp.(logρ), stop = T, indexing = primary
    )
    return sum(WTI .* Y)
end

# An observed table cut at a report day (`table_cut`), for strata and for
# one series. The table's method takes no operator, so `w` wraps the
# convolution it builds; with `w = identity` this is `contributions(K; stop)`.
# Each call passes `w` itself: a closure that captured the `NoAdjoint` type
# would hold it as a `UnionAll` field, which Julia 1.13 does not infer through.
function _table_cut(w, θ)
    K = exp.(reshape(θ, S, L, T))
    cut = ComposableRecurrences._table_contributions
    Y = cut(w, K; stop = T - 2)
    Y1 = cut(w, K[1, :, :]; stop = T - 2)
    return sum(WTI .* Y) + sum(WTI[1, :, :] .* Y1)
end

# A recurrence run backwards in time (`reverse`) from its outputs after the
# last time: strata that mix through a coupling over time, a depletion and
# an add input, and the pressure it records.
function _reversed_strata(w, θ)
    g, K, logt, logR, A = _unpack(θ, (L,), (S, S, T), (S, L), (S, T), (S, T))
    dep = depletion(PerStratum(POP))
    r = Recurrence(g; coupling = TimeVarying(K), modifiers = (dep,))
    out = reverse(w(r))(
        exp.(logR); add = A, tail = exp.(logt), start = 2,
        record = ComposableRecurrences.Pressure()
    )
    return sum(WS[:, 2:end] .* log.(out.y)) + sum(WS[:, 2:end] .* out.pressure)
end
# The expected eventual descendants of one input at each time: a reversed
# recurrence, then the transpose of a convolution of its outputs.
function _descendants(w, θ)
    g, logR = _unpack(θ, (L,), (T,))
    R = exp.(logR)
    W = reverse(w(Recurrence(g)))(R; add = R)
    Z = 1 .+ w(transpose(Convolution(vcat(0, g))))(W)
    return sum(W1 .* Z)
end

# A sum that reads forward from each time (`transpose`): each column is a
# cohort's delay pmf, over a series extended past its end by its last value.
function _forward_sum(w, θ)
    G, X = _unpack(θ, (L, T), (S, T))
    c = Convolution(TimeVarying(G, ComposableRecurrences.Primary()))
    y = w(transpose(c))(X; tail = repeat(X[:, end], 1, L - 1), start = 2)
    return sum(WS[:, 2:end] .* y)
end

# The transpose of a fixed-kernel convolution applied to a constant series,
# over a window, for a kernel per stratum and a shared one. A constant series
# takes the cumulative sum of the kernel; the level is a parameter.
function _transpose_constant(w, θ)
    G, g, v = _unpack(θ, (S, L), (L,), (1,))
    each = w(transpose(Convolution(PerStratum(exp.(G)))))
    shared = w(transpose(Convolution(exp.(g))))
    x = Fill(only(v), S, T)
    y = each(x; start = 2, stop = T - 1)
    z = shared(x)
    return sum(WS[:, 2:(end - 1)] .* y) + sum(WS .* z)
end

# The delay mass from a table of its cumulative distribution, its
# increments over their total, read forward from each onset with the series
# held at its last value, and the same per stratum without the total.
function _anchor_table(w, θ)
    F, X = _unpack(θ, (L, T), (S, T))
    primary = ComposableRecurrences.Primary()
    pmf = ComposableRecurrences.Normalised(
        ComposableRecurrences.Increments(TimeVarying(F, primary))
    )
    c = Convolution(TimeVarying(pmf, primary))
    y = w(transpose(c))(X; tail = repeat(X[:, end], 1, L - 1), start = 2)
    return sum(WS[:, 2:end] .* y)
end
function _increments_table(w, θ)
    F, X = _unpack(θ, (S, L, T), (S, T))
    primary = ComposableRecurrences.Primary()
    inc = ComposableRecurrences.Increments(TimeVarying(F, primary))
    y = w(Convolution(TimeVarying(inc, primary)))(X)
    return sum(WS .* y)
end
const CDF0 = [0.1 * l + 0.02 * sin(t + l) for l in 1:L, t in 1:T]

# Kernels as vectors of columns of different lengths, cut from the flat
# values `v`: column `τ` has `ns[τ]` entries.
function _columns(v, ns)
    o = cumsum([0; ns])
    return [v[(o[τ] + 1):o[τ + 1]] for τ in eachindex(ns)]
end

# A delay pmf per input time truncated at the horizon: column `τ` holds
# delays 0 to `min(L, T - τ)`.
const NS_HORIZON = [min(L + 1, T - τ + 1) for τ in 1:T]
function _delay_ragged(w, θ)
    v, X = _unpack(θ, (sum(NS_HORIZON),), (S, T))
    kernel = TimeVarying(
        _columns(v, NS_HORIZON), ComposableRecurrences.Primary()
    )
    return sum(WS .* w(Convolution(kernel))(X))
end

# The same columns as views into the parameters, read by output time with
# a history: a kernel held as the caller's columns, without a copy.
function _delay_ragged_views(w, θ)
    v, X, H = _unpack(θ, (sum(NS_HORIZON),), (S, T), (S, 2))
    o = cumsum([0; NS_HORIZON])
    kernel = TimeVarying([view(v, (o[τ] + 1):o[τ + 1]) for τ in 1:T])
    return sum(WS .* w(Convolution(kernel))(X; history = H))
end

# Each infector keeps the kernel of its own infection time, of a length
# that varies with that time; times with an empty column do not transmit.
const NS_CYCLE = [mod(τ, L + 1) for τ in 1:T]
function _primary_ragged(w, θ)
    v, logh, logR = _unpack(θ, (sum(NS_CYCLE),), (S, L), (S, T))
    kernel = TimeVarying(_columns(v, NS_CYCLE), ComposableRecurrences.Primary())
    y = w(Recurrence(kernel; coupling = K0))(
        exp.(logR); history = exp.(logh), start = L + 1
    )
    return sum(WS[:, (L + 1):end] .* y)
end

# A pool of susceptibles `S` and protected `V`, drawn from at weight `σ` on
# `V`, with the doses moving `S` into `V` and any further `flows`. Inlined,
# as Enzyme's default mode refuses a call that returns it.
@inline function _leaky(N, doses, σ, flows...)
    CR = ComposableRecurrences
    return CR.Depletion(
        N, CR.Hazard(; weights = (S = 1, V = σ)),
        CR.Flow(:S => :V, doses; form = CR.Truncate()), flows...; pools = (
            :S, :V,
        )
    )
end

# Leaky vaccination: removals move susceptibles into a protected pool drawn
# from at relative susceptibility σ. The doses stay below the pools, away
# from the removal cap.
function _vaccination(w, θ)
    logh, logR, doses, σ = _unpack(θ, (S, L), (S, T), (S, T), (1,))
    d = _leaky(PerStratum(POP), TimeVarying(PerStratum(doses)), only(σ))
    r = Recurrence(G0; coupling = K0, modifiers = (d,))
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

# Herd turnover: the population varies over time and births enter the pool
# as negative removals. The default pool is the population at time 1.
function _turnover(w, θ)
    logh, logR, logN, births = _unpack(
        θ, (S, L), (S, T), (S, L + T), (S, L + T)
    )
    CR = ComposableRecurrences
    d = CR.Depletion(
        TimeVarying(PerStratum(exp.(logN))), CR.Hazard(),
        CR.Flow(:S => 0, TimeVarying(PerStratum(-births)); form = CR.Truncate())
    )
    r = Recurrence(G0; coupling = K0, modifiers = (d,))
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

# Waning protection: leaky vaccination into a protected pool that wanes
# back to the susceptible pool at a rate per stratum and time. The doses
# and the rate are `Derived` from their logs, so the scenario also covers
# derived removals and a derived flow rate.
function _waning(w, θ)
    logh, logR, logd, σ, logω = _unpack(θ, (S, L), (S, T), (S, T), (1,), (S, T))
    CR = ComposableRecurrences
    d = _leaky(
        PerStratum(POP), Derived(exp, TimeVarying(PerStratum(logd))), only(σ),
        CR.Flow(:V => :S, Derived(exp, TimeVarying(PerStratum(logω))))
    )
    r = Recurrence(G0; coupling = K0, modifiers = (d,))
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

# A ring of four pools with twelve flows, each with its own scalar rate, so
# the operator and its arguments have more than 32 leaves: past the length
# at which `map` over a tuple no longer infers.
const NFLOWS = 12
const RING = (:A, :B, :C, :D)
const RING0 = (
    PerStratum(POP .- 30), PerStratum(fill(10.0, S)), PerStratum(fill(10.0, S)),
    PerStratum(fill(10.0, S)),
)
_ring_flow(ρ, i) = ComposableRecurrences.Flow(
    RING[mod1(i, 4)] => RING[mod1(i + 1, 4)], exp(ρ[i])
)
function _many_flows(w, θ)
    logh, logR, logρ = _unpack(θ, (S, L), (S, T), (NFLOWS,))
    fs = ntuple(i -> _ring_flow(logρ, i), Val(NFLOWS))
    d = ComposableRecurrences.Depletion(
        PerStratum(POP), ComposableRecurrences.Hazard(), fs...;
        pools = NamedTuple{RING}(RING0)
    )
    r = Recurrence(G0; coupling = K0, modifiers = (d,))
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

# Two draws on one pool with a share leaving it between them: the hazard
# draw at a differentiated exponent passes its value on to a floored draw.
# The parameters are offsets from `TWOD0`, so the scenario starts at zero.
const TWOD0 = _flat([1.2, 0.05], fill(log(5.0), L), 0.3 .+ LOGR[1, :])
function _two_draws(w, θ)
    x = TWOD0 .+ θ
    logh, logR = _unpack(view(x, 3:length(x)), (L,), (T,))
    CR = ComposableRecurrences
    d = CR.Depletion(
        60.0, CR.Hazard(
            x[1]
        ), CR.Flow(:S => 0, x[2]; form = CR.Share()), CR.Floor();
        pools = (S = 50.0,)
    )
    y = w(Recurrence(G0; modifiers = (d,)))(exp.(logR); history = exp.(logh))
    return sum(W1 .* log.(y))
end

# Wards in each stratum: suspected patients (compartment 1) are confirmed
# at a rate or ruled out as a share; confirmed patients (compartment 2) are
# discharged at a rate and transferred out in counts. Admissions enter both.
# The parameters are offsets from `WARD0`, so the scenario starts at zero:
# compiled ReverseDiff tapes keep the branches taken where they are
# recorded, which the harness does at zero parameters.
const WARD0 = _flat(
    [10 .+ 2 .* sin.(LOGR); 1 .+ cos.(LOGR)], [0.3, 0.4, 0.5],
    0.2 .+ 0.05 .* sin.(1:T), [0.1], 0.5 .+ 0.2 .* abs.(LOGR),
)
function _ward(w, θ)
    adm, confirm, ruleout, discharge, transfer = _unpack(
        WARD0 .+ θ, (2S, T), (S,), (T,), (1,), (S, T)
    )
    ward = _ward(confirm, ruleout, only(discharge), transfer)
    r = Recurrence([1.0]; modifiers = (ward,))
    y = w(r)(; history = zeros(2S, 1), add = adm, stop = T)
    return sum(WS_X2 .* y)
end

# The same ward from its parameters as given, so they are zero, where every
# admission and rate is zero, at the point the harness records a compiled
# ReverseDiff tape.
_ward_given(w, θ) = _ward(w, θ .- WARD0)

# Unconfirmed (pool 1) and confirmed (pool 2) patients: confirmed as a
# share, absconding as a share, admitted in counts, and discharged in counts
# split between the pools by the patients at the start of each step, which
# the unconfirmed patients cannot always cover. The parameters are offsets
# from `SPLIT0`, so the scenario starts at zero, as the ward's does.
const SPLIT0 = _flat(
    0.3 .+ 0.1 .* sin.(1:T), [0.02], 4 .+ 2 .* abs.(sin.(1:T)),
    3 .+ 3 .* abs.(cos.(1:T)),
)
function _split_discharges(w, θ)
    h, κ, adm, dis = _unpack(SPLIT0 .+ θ, (T,), (1,), (T,), (T,))
    CR = ComposableRecurrences
    d = CR.Depletion(
        CR.Flow(:u => :c, TimeVarying(h); form = CR.Share()),
        CR.Flow(:u => 0, only(κ); form = CR.Share()),
        CR.Flow(0 => :u, TimeVarying(adm); form = CR.Truncate()),
        CR.Flow((:u, :c) => 0, TimeVarying(dis); form = CR.Split());
        pools = (:u, :c)
    )
    y = w(Recurrence([true]; modifiers = (d,)))(
        ; history = [5.0; 2.0;;], stop = T
    )
    return sum(W1' .* y)
end

# A negative binomial probability generating function iterated per
# stratum, mixed by the coupling, with per-stratum dispersion and
# probability.
_pgf(q, θ) = (θ.p / (1 - (1 - θ.p) * q))^θ.r
function _transform(w, θ)
    r, p = _unpack(θ, (S,), (S,))
    m = ComposableRecurrences.Transform(
        _pgf, (; r = PerStratum(r), p = PerStratum(p))
    )
    q = w(Recurrence([1.0]; coupling = K0, modifiers = (m,)))(
        ; history = zeros(S, 1), stop = T
    )
    return sum(WS .* q)
end

# A pool emptied after the first step with a differentiated heterogeneity.
# At `α = 1` the pool power is `0^0`, whose exponent tangent is `log(0)`
# unless the power avoids it.
# A removal larger than the pool takes what remains, so the pool is exactly
# empty from the second step on.
# A pool that starts empty would not do: rule testers perturb the starting
# pool itself, and a negative share has no real power.
# Imports added after the depletion keep the value drawn positive, so a
# perturbed `α < 1` gives an infinite hazard on the empty pool, not
# `0 * Inf`.
# The parameters are offsets from `α = 1`, a starting pool of 50 and a
# removal of 1000, so compiled ReverseDiff tapes, recorded at zero, take the
# branches of the scenario point.
function _empty_pool(w, θ)
    d = depletion(
        100.0; heterogeneity = 1 + θ[
            1,
        ], pool0 = 50 + θ[2], removals = 1000 + θ[3]
    )
    mods = (d, added(1.0))
    y = w(Recurrence(G0; modifiers = mods))(
        fill(2.0, T); history = fill(5.0, L)
    )
    return sum(W1 .* y)
end

# A modifier parameter derived from a time-varying parameter and a scalar:
# imports scaled by κ, and a per-stratum, time-varying multiplier.
function _derived(w, θ)
    logh, logR, logι, κ, a = _unpack(θ, (S, L), (S, T), (T,), (1,), (S, T))
    imports = only(κ) * Derived(exp, TimeVarying(logι))
    scale = Derived(
        (x, c) -> c / (1 + x^2), TimeVarying(PerStratum(a)), only(κ)
    )
    mods = (
        added(imports),
        ComposableRecurrences.Transform(*, scale),
    )
    y = w(Recurrence(G0; coupling = K0, modifiers = mods))(
        exp.(logR); history = exp.(logh)
    )
    return sum(WS .* log.(y))
end

# Imports moved between strata, imports added and the values capped per
# stratum: the cap binds on strata 1 and 2 throughout and never on stratum
# 3, with a margin that keeps finite differences off the kink.
# The parameters are offsets from `CRA0`, so the scenario starts at zero.
# Compiled ReverseDiff tapes keep the branches taken where they were
# recorded, and the harness records them at zero parameters: there the cap
# would bind on every stratum.
const HI = [2.8, 3.2, 100.0]
const CRA0 = _flat(
    [0.0 0.2 0.2; 0.2 0.0 0.3; 0.2 0.2 0.0], [0.4, 0.3, 0.3],
    0.2 .+ 0.1 .* abs.(WS), HI, fill(log(5.0), S, L), LOGR,
)
function _clamp_redistribute_add(w, θ)
    K, ε, B, hi, logh, logR = _unpack(
        CRA0 .+ θ, (S, S), (S,), (S, T), (S,), (S, L), (S, T)
    )
    mods = (
        _leaky(ComposableRecurrences.Redistribute(K, ε).M),
        added(TimeVarying(PerStratum(B))),
        clamped(0.0, PerStratum(hi)),
    )
    y = w(Recurrence(G0; coupling = K0, modifiers = mods))(
        exp.(logR); history = exp.(logh)
    )
    return sum(WS .* log.(y))
end

# The capacity scenarios' parameters are offsets from a base vector, so they
# start at zero, as `TRUNC0` below. Scalars are indexed from the sum: built
# from `only` of a view, a capacity pool makes Enzyme reverse fail with an
# `EnzymeNoShadowError` in the `Recurrence` constructor.
const GCAP = [0.5, 1.0, 1.0] .* G0'

# A bed cap on stratum 1 with its overflow in stratum 2, smoothed so finite
# differences see no kink; admitted cases transmit less. A share of the beds
# empties before each step's admissions fill them.
const CAPS0 = _flat(
    fill(log(5.0), 2, L), 0.5 .+ LOGR[1:2, :], [log(12.0)], [0.2], [0.1]
)
function _capacity_beds(w, θ)
    x = CAPS0 .+ θ
    logh, logR = _unpack(x, (2, L), (2, T))
    n = length(x)
    beds = _beds(exp(x[n - 2]), x[n - 1], x[n])
    r = Recurrence(PerStratum(GCAP[1:2, :]); modifiers = (beds,))
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS[1:2, :] .* log.(y))
end

# A bed cap on admissions with a stay that is not geometric: the beds held
# by earlier admissions are a weighted sum of the recurrence's own outputs,
# read by `Recent`, and occupancy is the convolution of the admissions with
# the survival. The parameters are the log beds and the log scale of a
# gamma stay of shape 2; the cap binds on some steps and not on others.
const BEDCAP0 = [log(40.0), log(3.0)]
const DEMAND = [30 * exp(-((t - 5) / 2.5)^2) for t in 1:T]
_stay(scale) = [
    (1 + (k + 1) / scale) * exp(-(k + 1) / scale) for k in 0:(T - 1)
]
function _bed_cap_any_stay(w, θ)
    x = BEDCAP0 .+ θ
    beds, S = exp(x[1]), _stay(exp(x[2]))
    CR = ComposableRecurrences
    cap = CR.Transform(min, (beds - CR.Recent(S[2:end])) / S[1])
    r = Recurrence([zero(eltype(x))]; modifiers = (cap,))
    y = w(r)(; history = [zero(eltype(x))], add = DEMAND)
    return sum(W1 .* w(Convolution(S))(y))
end

# The capacity pools are built behind a call: inline in the losses, whose
# unpacking does not infer, Enzyme rejects them when the code is compiled
# for coverage.
function _beds(C, δ, κ)
    CR = ComposableRecurrences
    return CR.Depletion(
        C, CR.Flow(:O => 0, δ; form = CR.Share()),
        CR.Truncate(κ; into = :O, overflow = CR.ToStratum()); pools = (:O,)
    )
end
function _budget(init, grants)
    CR = ComposableRecurrences
    return CR.Depletion(
        CR.Flow(0 => :B, TimeVarying(PerStratum(grants)); form = CR.Truncate()),
        CR.Truncate(; overflow = CR.ToQueue()); pools = (B = PerStratum(init),)
    )
end

# A weekly budget per stratum, carried over, with unserved demand queued for
# the next step: the grants are a flow into each allowance at each week's
# start.
const CAPB0 = _flat(
    fill(log(5.0), S, L), 0.5 .+ LOGR,
    [log(9.0 + p + 0.5 * sin(t)) for p in 1:S, t in 1:(L + T)], [1.0, 2.0, 0.5],
)
# A grant at each week's start, and a small one at every other step: a
# grant of exactly zero is the kink of a count from outside, where finite
# differences disagree with any derivative.
const WEEKS = [
    t > L && rem(t - L - 1, 4) == 0 ? 1.0 : 0.01 for p in 1:S, t in 1:(L + T)
]
function _capacity_budget(w, θ)
    logh, logR, logb, init = _unpack(
        CAPB0 .+ θ, (S, L), (S, T), (S, L + T), (S,)
    )
    CR = ComposableRecurrences
    grants = WEEKS .* exp.(logb)
    r = Recurrence(
        PerStratum(GCAP); modifiers = (_budget(collect(init), grants),)
    )
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* y)
end

# A pool that runs low, drawn with the smooth truncation, then a bed cap per
# stratum whose overflow is dropped: the pool, softness and beds are
# parameters.
const CAPD0 = _flat(
    fill(log(5.0), S, L), 0.5 .+ LOGR,
    [log(500.0), 0.15, log(8.0), log(20.0), log(6.0)]
)
function _capacity_drop(w, θ)
    x = CAPD0 .+ θ
    logh, logR = _unpack(x, (S, L), (S, T))
    n = length(x)
    CR = ComposableRecurrences
    pool = depletion(exp(x[n - 4]); form = CR.Truncate(x[n - 3]))
    beds = CR.Depletion(
        PerStratum(exp.(x[(n - 2):n])), CR.Flow(
            :O => 0, 0.3; form = CR.Share()
        ),
        CR.Truncate(0.2; into = :O); pools = (:O,)
    )
    r = Recurrence(PerStratum(GCAP); modifiers = (pool, beds))
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

# Depletion that draws up to a small pool per stratum, so the pools run out
# within the run: exact, and smooth with its softness differentiated. The
# parameters are offsets from `TRUNC0`, so the scenarios start at zero:
# compiled ReverseDiff tapes keep the branches taken where they are
# recorded, which the harness does at zero parameters.
const TRUNC0 = _flat(
    fill(log(5.0), S, L), 0.5 .+ LOGR, log.([40.0, 60.0, 300.0]), [0.1]
)
function _truncate(w, θ)
    x = TRUNC0[1:length(θ)] .+ θ
    logh, logR, logpool = _unpack(x, (S, L), (S, T), (S,))
    d = depletion(
        PerStratum(exp.(logpool)); form = ComposableRecurrences.Truncate()
    )
    y = w(Recurrence(G0; coupling = K0, modifiers = (d,)))(
        exp.(logR); history = exp.(logh)
    )
    return sum(WS .* y)
end
function _soft_truncate(w, θ)
    x = TRUNC0 .+ θ
    logh, logR, logpool = _unpack(x, (S, L), (S, T), (S,))
    form = ComposableRecurrences.Truncate(x[length(x)])
    d = depletion(PerStratum(exp.(logpool)); form = form)
    y = w(Recurrence(G0; coupling = K0, modifiers = (d,)))(
        exp.(logR); history = exp.(logh)
    )
    return sum(WS .* y)
end

# Every float in single precision: the kernel, coupling, history and gain.
const K0F, WSF = Float32.(K0), Float32.(WS)
function _float32(w, θ)
    g, logh, logR = _unpack(θ, (L,), (S, L), (S, T))
    y = w(Recurrence(g; coupling = K0F))(exp.(logR); history = exp.(logh))
    return sum(WSF .* log.(y))
end

# Vaccination into a protected pool, every float in single precision and the
# protected pool starting from its default.
const POPF = Float32.(POP)
function _protected_float32(w, θ)
    logh, logR, doses, σ = _unpack(θ, (S, L), (S, T), (S, T), (1,))
    d = _leaky(PerStratum(POPF), TimeVarying(PerStratum(doses)), only(σ))
    r = Recurrence(G0F; coupling = K0F, modifiers = (d,))
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WSF .* log.(y))
end

# A fixed kernel per stratum, with history.
function _conv_per_stratum(w, θ)
    G, X, H = _unpack(θ, (S, L + 1), (S, T), (S, L))
    return sum(WS .* w(Convolution(PerStratum(G)))(X; history = H))
end

# People who move between strata: the weights, the moves, the coupling and
# the inputs fitted.
function _moving(w, θ)
    G, P, C, logh, R = _unpack(θ, (S, L), (S, S), (S, S), (S, L), (S, T))
    r = Recurrence(
        ComposableRecurrences.Moving(PerStratum(G), P); coupling = C
    )
    return sum(WS .* w(r)(R; history = exp.(logh)))
end
function _conv_moving(w, θ)
    g, P, X, H, a = _unpack(θ, (L,), (S, S), (S, T), (S, 2), (T,))
    c = Convolution(ComposableRecurrences.Moving(g, P))
    y = w(c)(X; history = H, gain = a)
    return sum(WS .* y) + sum(WS .* w(transpose(c))(X))
end

# Coefficients given by change points: the generation interval shortens
# from day 6 and again from day 10, mixed by a coupling.
function _piecewise_kernel(w, θ)
    g1, g2, g3, logh, logR = _unpack(θ, (L,), (L,), (L - 1,), (S, L), (S, T))
    kernel = TimeVarying([1 => g1, 6 => g2, 10 => g3])
    y = w(Recurrence(kernel; coupling = K0))(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

# Each infector keeps the kernel of its infection time, per stratum, from
# change points; seeded at times 1 to L.
function _piecewise_primary(w, θ)
    G1, G2, logh, logR = _unpack(θ, (S, L), (S, L), (S, L), (S, T))
    kernel = TimeVarying(
        [
            1 => PerStratum(G1), 7 => PerStratum(G2),
        ], ComposableRecurrences.Primary()
    )
    r = w(Recurrence(kernel; coupling = K0))
    y = r(exp.(logR); history = exp.(logh), start = L + 1)
    return sum(WS[:, (L + 1):end] .* log.(y))
end

# A delay that lengthens from day 5, read by output time with a history.
function _piecewise_delay(w, θ)
    g1, g2, X, H = _unpack(θ, (L,), (L + 1,), (S, T), (S, 2))
    kernel = TimeVarying([1 => g1, 5 => g2])
    return sum(
        WS[:, 3:end] .* w(Convolution(kernel))(X; history = H, start = 3)
    )
end

# A delay per input time that changes on days 4 and 9.
function _piecewise_delay_primary(w, θ)
    g1, g2, g3, X = _unpack(θ, (L,), (L,), (L,), (S, T))
    kernel = TimeVarying(
        [1 => g1, 4 => g2, 9 => g3], ComposableRecurrences.Primary()
    )
    return sum(WS .* w(Convolution(kernel))(X))
end

# A travel cut from day 7: the coupling changes once.
function _piecewise_coupling(w, θ)
    C1, C2, logh, logR = _unpack(θ, (S, S), (S, S), (S, L), (S, T))
    r = Recurrence(G0; coupling = TimeVarying([1 => C1, 7 => C2]))
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

# Importations that step down on day 8, one number shared by every stratum,
# and a per-stratum one that steps up on day 5.
function _piecewise_parameter(w, θ)
    a, b1, b2, logh, logR = _unpack(θ, (2,), (S,), (S,), (S, L), (S, T))
    mods = (
        added(TimeVarying([1 => a[1], 8 => a[2]])),
        ComposableRecurrences.Transform(
            +, TimeVarying([1 => PerStratum(b1), 5 => PerStratum(b2)])
        ),
    )
    r = Recurrence(G0; coupling = K0, modifiers = mods)
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

# A long delay on a long series, with history, by the transform: it runs
# under a native rule. Its `NoAdjoint` twin takes the method a traced call
# gets, which depends on the backend.
const LA, TA = 300, 1000
const WA = [cos(0.1 * t) for t in 1:TA]
function _conv_fft(w, θ)
    g, x, h = _unpack(θ, (LA,), (TA,), (5,))
    return sum(WA .* w(Convolution(g; method = FFTMethod()))(x; history = h))
end

# The same delay on a series spanning 22 orders of magnitude, under a log:
# the transform takes directly the sums it cannot give to a relative 1e-10.
# The parameters are logs, so that a finite difference steps each value by a
# share of itself.
const XW = 10.0 .^ range(-22, 0; length = TA)
function _conv_fft_wide(w, θ)
    logg, logx = _unpack(θ, (LA,), (TA,))
    c = Convolution(exp.(logg); method = FFTMethod())
    return sum(WA .* log.(w(c)(exp.(logx))))
end

# The same delay on an epidemic curve: a few early outputs are taken
# directly, one by one, and the rest by the transform.
const XE = [10 * exp(0.01 * t) * (1 + 0.2 * sin(t / 7)) for t in 1:TA]
function _conv_fft_epidemic(w, θ)
    g, x = _unpack(θ, (LA,), (TA,))
    return sum(WA .* w(Convolution(g; method = FFTMethod()))(x))
end

# Two routes: a dense coupling with a short kernel, and a sparse coupling
# with a longer one.
function _routes(w, θ)
    K, g1, v, g2, logh, logR = _unpack(
        θ, (S, S), (L - 1,), (length(KS.nzval),), (L,), (S, L), (S, T)
    )
    Ks = SparseMatrixCSC(S, S, KS.colptr, KS.rowval, collect(v))
    r = Recurrence(Pairwise(K => g1, Ks => g2))
    return sum(WS .* log.(w(r)(exp.(logR); history = exp.(logh))))
end

# Routes on scaled identities, which fold into one summed kernel.
function _routes_folded(w, θ)
    λ, g1, g2, logh, logR = _unpack(θ, (2,), (L - 1,), (L,), (S, L), (S, T))
    r = Recurrence(Pairwise(λ[1] * I => g1, λ[2] * I => g2))
    return sum(WS .* log.(w(r)(exp.(logR); history = exp.(logh))))
end

# A pointwise modifier that passes the value through and asks for a buffer
# `w` steps deep, deeper than the kernel. Releases before `depth` have no
# such buffer, so the method is defined only where they do.
struct DeepBuffer
    w::Int
end
@pointwise DeepBuffer
if PURE_STEP
    ComposableRecurrences.step(::DeepBuffer, θ, v, s) = (v, s)
    ComposableRecurrences.init(::DeepBuffer, θ, history) = 0
elseif IN_PLACE
    function ComposableRecurrences.forward!(
            ::DeepBuffer, ::ComposableRecurrences.Step, v, s, t
        )
        return nothing
    end
else
    function ComposableRecurrences.forward(
            ::DeepBuffer, ::ComposableRecurrences.Step, v, s, t, k
        )
        return v, s
    end
end
if isdefined(ComposableRecurrences, :depth)
    ComposableRecurrences.depth(m::DeepBuffer) = m.w
end

# A coupled renewal whose buffer is twice the kernel length, seeded from a
# history as long as the buffer.
function _deep_buffer(w, θ)
    g, K, logh, logR = _unpack(θ, (L,), (S, S), (S, 2L), (S, T))
    r = Recurrence(g; coupling = K, modifiers = (DeepBuffer(2L),))
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

# Transmission scaled down by recent incidence: the gain multiplier reads
# the last `L + 2` outputs through weights that are themselves parameters.
function _recent_feedback(w, θ)
    g, κ, wts, logh, logR = _unpack(θ, (L,), (1,), (L + 2,), (S, L + 2), (S, T))
    β = Derived(exp, -κ[1] * ComposableRecurrences.Recent(wts))
    r = Recurrence(
        g; coupling = K0, modifiers = (ComposableRecurrences.Transform(*, β),)
    )
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

# Ring vaccination: removals from the susceptible pool scale with the sum of
# the last week's cases. The scale is read from `θ` directly: Enzyme reverse
# finds no shadow for a scalar read from a reshaped view of `θ` and passed
# through the `Depletion` constructor. The population is a constant of its
# own, as Enzyme's default mode refuses a broadcast over a constant global.
const POP_REMOVALS = 10 .* POP
function _recent_removals(w, θ)
    logh, logR = _unpack(view(θ, 2:length(θ)), (S, 7), (S, T))
    CR = ComposableRecurrences
    dep = CR.Depletion(
        PerStratum(POP_REMOVALS), CR.Hazard(),
        CR.Flow(:S => 0, θ[1] * CR.Recent(7); form = CR.Truncate())
    )
    r = Recurrence(G0; coupling = K0, modifiers = (dep,))
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

# Each stratum responds to the recent incidence it sees through a contact
# matrix that is itself a parameter.
function _recent_coupled(w, θ)
    C, logh, logR = _unpack(θ, (S, S), (S, 6), (S, T))
    β = Derived(exp, -0.02 * ComposableRecurrences.Recent(6; coupling = C))
    r = Recurrence(G0; modifiers = (ComposableRecurrences.Transform(*, β),))
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

# Dense and sparse routes in a buffer twice the longest route kernel.
function _routes_deep(w, θ)
    K, g1, v, g2, logh, logR = _unpack(
        θ, (S, S), (L - 1,), (length(KS.nzval),), (L,), (S, 2L), (S, T)
    )
    Ks = SparseMatrixCSC(S, S, KS.colptr, KS.rowval, collect(v))
    r = Recurrence(Pairwise(K => g1, Ks => g2); modifiers = (DeepBuffer(2L),))
    return sum(WS .* log.(w(r)(exp.(logR); history = exp.(logh))))
end

# The traces, read by a loss downstream of the output. BVD's importation is
# the arrivals `Redistribute` keeps as its state, read with the patches'
# infections, as BVD's joint model reads them.
function _trace_importation(w, θ)
    logh, logR, ε = _unpack(θ, (S, L), (S, T), (S,))
    return _importation_loss(w, logh, logR, ε)
end

# The importation's trace through a sparse coupling, so the coupling's
# product is differentiated with the trace as well as the output.
function _trace_sparse(w, θ)
    v, logh, logR, ε = _unpack(θ, (length(KS.nzval),), (S, L), (S, T), (S,))
    K = SparseMatrixCSC(S, S, KS.colptr, KS.rowval, collect(v))
    return _importation_loss(w, logh, logR, ε; coupling = K)
end

# The importation's loss, read from its output and trace.
function _importation_loss(w, logh, logR, ε; kw...)
    CR = ComposableRecurrences
    # The intensity per origin and step keeps the movement a kernel and
    # an intensity, whose columns sum to one under any perturbation.
    mods = (
        CR.Redistribute(K0, ε .* ones(1, T)),
        CR.Depletion(PerStratum(POP)),
    )
    y, tr = returning_trace(
        w(Recurrence(G0; modifiers = mods, kw...)), exp.(logR);
        history = exp.(logh)
    )
    return sum(WS .* log.(y)) + sum(WS .* first(tr.modifiers))
end

# A protected `Depletion`'s trace: its protected pool, the value drawn and the
# overflow, one row each per stratum after the susceptible pools.
function _trace_pool(w, θ)
    logh, logR, doses, σ = _unpack(θ, (S, L), (S, T), (S, T), (1,))
    d = _leaky(PerStratum(POP), TimeVarying(PerStratum(doses)), only(σ))
    r = Recurrence(G0; coupling = K0, modifiers = (d,))
    y, tr = returning_trace(w(r), exp.(logR); history = exp.(logh))
    M = only(tr.modifiers)
    return sum(WS .* log.(y)) + sum(WS .* M[(S + 1):(2S), :]) +
        sum(WS .* M[(3S + 1):(4S), :])
end

# Pointwise traces: a depletion's pool, drawn value and overflow, and a
# user modifier's own trace: a pure `trace`, or written in place with its
# own pullback.
"A pointwise smoothing at rate `a`, whose trace is its smoothed value and " *
    "what it leaves of the value."
struct TracedSmooth{A}
    a::A
end
# Whether a user modifier records a trace of its own.
const MODIFIER_TRACES = PURE_TRACE ||
    isdefined(ComposableRecurrences, :_trace_series)
if PURE_TRACE
    function ComposableRecurrences.step(::TracedSmooth, θ, v, s)
        s′ = θ.a * s + (1 - θ.a) * v
        return s′, s′
    end
    ComposableRecurrences.init(::TracedSmooth, θ, history) = 0
    ComposableRecurrences.ntrace(::TracedSmooth, S) = 2S
    function ComposableRecurrences.trace(::TracedSmooth, θ, v, s, v′, s′)
        return s′, v - s′
    end
elseif MODIFIER_TRACES
    @pointwise TracedSmooth
    if PURE_STEP
        function ComposableRecurrences.step(::TracedSmooth, θ, v, s)
            s′ = θ.a * s + (1 - θ.a) * v
            return s′, s′
        end
    else
        function ComposableRecurrences.forward!(
                m::TracedSmooth, ::ComposableRecurrences.Step, v, s, t
            )
            for k in eachindex(v, s)
                s[k] = m.a * s[k] + (1 - m.a) * v[k]
                v[k] = s[k]
            end
            return nothing
        end
    end
    ComposableRecurrences.ntrace(::TracedSmooth, S) = 2S
    function ComposableRecurrences.forward!(
            m::TracedSmooth, ::ComposableRecurrences.Trace, r, v, s, v′, s′, t
        )
        smoothed, left = r
        for k in eachindex(v)
            smoothed[k], left[k] = s′[k], v[k] - s′[k]
        end
        return nothing
    end
    function ComposableRecurrences.pullback!(
            grads, m::TracedSmooth, ::ComposableRecurrences.Trace, v, s, t
        )
        s̄′, r̄ = grads.trace
        for k in eachindex(v)
            grads.v[k] += r̄[k]
            grads.s′[k] += s̄′[k] - r̄[k]
        end
        return nothing
    end
end
function _trace_pointwise(w, θ)
    logh, logR, a = _unpack(θ, (S, L), (S, T), (1,))
    mods = (
        TracedSmooth(only(a)), ComposableRecurrences.Depletion(PerStratum(POP)),
    )
    r = Recurrence(G0; coupling = K0, modifiers = mods)
    y, tr = returning_trace(w(r), exp.(logR); history = exp.(logh))
    T1, T2 = tr.modifiers
    return sum(WS .* log.(y)) + sum(WS_X2 .* T1) + sum(WS_X3 .* T2)
end

# User modifiers' traces on every kind of step. The groups pair the
# strata, so these scenarios have four.
const CR = ComposableRecurrences
const S4 = 4
const WS4 = [cos(0.7 * a * t) for a in 1:S4, t in 1:T]
const WS4_X3 = [WS4; WS4; WS4]
const LOGR4 = [0.1 * sin(a + t) for a in 1:S4, t in 1:T]
const POP4 = [60.0, 90.0, 70.0, 80.0]
const USER_TRACES = MODIFIER_TRACES &&
    isdefined(ComposableRecurrences, :blocks)

"A pointwise decay at rate `a`, whose state gathers what passes it."
struct GatherDecay{A}
    a::A
end
"Two values and two state entries per group, the first value scaled by `a`."
struct GatherPairs{A}
    a::A
end
"`GatherPairs` whose trace is the group's total after the step."
struct TracedPairs{A}
    a::A
end
"Each value mixed with the mean at weight `b`; its trace is the mean."
struct TracedMean{B}
    b::B
end
if PURE_TRACE
    # Each step has its own `step_pullback`; the traces' pullbacks are the
    # package's.
    function CR.step(::GatherDecay, θ, v, s)
        return v, θ.a * s + v
    end
    CR.init(::GatherDecay, θ, history) = 0
    function CR.step_pullback(::GatherDecay, θ, v, s, v̄′, s̄′)
        return v̄′ + s̄′, θ.a * s̄′, (; a = s̄′ * s)
    end
    for P in (GatherPairs, TracedPairs)
        @eval begin
            CR.blocks(::$P) = (2, 2)
            function CR.step(::$P, θ, v, s)
                return (v[1] * θ.a, v[2] + s[1]), (s[1] + v[1], s[2] + v[2])
            end
            CR.init(::$P, θ, history) = 0
            function CR.step_pullback(::$P, θ, v, s, v̄′, s̄′)
                v̄ = (v̄′[1] * θ.a + s̄′[1], v̄′[2] + s̄′[2])
                s̄ = (v̄′[2] + s̄′[1], s̄′[2])
                return v̄, s̄, (; a = v̄′[1] * v[1])
            end
        end
    end
    # The state after the step, as a trace.
    CR.trace(::GatherDecay, θ, v, s, v′, s′) = (s′,)
    CR.trace(::GatherPairs, θ, v, s, v′, s′) = s′
    CR.ntrace(::TracedPairs, S) = S ÷ 2
    CR.trace(::TracedPairs, θ, v, s, v′, s′) = (v′[1] + v′[2],)
end
if USER_TRACES && !PURE_TRACE
    CR.blocks(::GatherDecay) = (1, 1)
    CR.uses_adjoint(::GatherDecay, ::CR.Step) = true
    CR.forward!(::GatherDecay, ::CR.Init, s, history) = (fill!(s, 0); nothing)
    CR.pullback!(grads, ::GatherDecay, ::CR.Init, s, history) = nothing
    function CR.forward!(m::GatherDecay, ::CR.Step, v, s, t)
        for k in eachindex(v, s)
            s[k] = m.a * s[k] + v[k]
        end
        return nothing
    end
    function CR.pullback!(grads, m::GatherDecay, ::CR.Step, v, s, t)
        v̄, s̄ = grads.v, grads.s
        for k in eachindex(v, s)
            CR.add_cotangent!(CR.cotangent(grads.piece, :a), s̄[k] * s[k])
            v̄[k], s̄[k] = v̄[k] + s̄[k], m.a * s̄[k]
        end
        return nothing
    end
    for P in (GatherPairs, TracedPairs)
        @eval begin
            CR.blocks(::$P) = (2, 2)
            function CR.forward!(m::$P, ::CR.Step, v::Tuple, s::Tuple, t, g)
                v1, v2, s1, s2 = v[1][], v[2][], s[1][], s[2][]
                v[1][], v[2][] = v1 * m.a, v2 + s1
                s[1][], s[2][] = s1 + v1, s2 + v2
                return nothing
            end
            function CR.pullback!(
                    grads, m::$P, ::CR.Step, v::Tuple, s::Tuple, t, g
                )
                v̄1, v̄2 = grads.v[1][], grads.v[2][]
                s̄1, s̄2 = grads.s[1][], grads.s[2][]
                CR.add_cotangent!(CR.cotangent(grads.piece, :a), v̄1 * v[1][])
                grads.v[1][], grads.v[2][] = v̄1 * m.a + s̄1, v̄2 + s̄2
                grads.s[1][], grads.s[2][] = v̄2 + s̄1, s̄2
                return nothing
            end
        end
    end
    CR.ntrace(::TracedPairs, S) = S ÷ 2
    function CR.forward!(
            m::TracedPairs, ::CR.Trace, r::Tuple, v::Tuple, s::Tuple,
            v′::Tuple, s′::Tuple, t, g
        )
        only(r)[] = v′[1][] + v′[2][]
        return nothing
    end
    function CR.pullback!(
            grads, m::TracedPairs, ::CR.Trace, v::Tuple, s::Tuple, t, g
        )
        r̄ = only(grads.trace)[]
        grads.v′[1][] += r̄
        grads.v′[2][] += r̄
        return nothing
    end
end
if USER_TRACES
    function CR.forward!(m::TracedMean, ::CR.Step, v, s, t)
        μ = sum(v) / length(v)
        v .= (1 - m.b) .* v .+ m.b * μ
        return nothing
    end
    function CR.pullback!(grads, m::TracedMean, ::CR.Step, v, s, t)
        v̄ = grads.v
        μ, μ̄ = sum(v) / length(v), sum(v̄) / length(v)
        CR.add_cotangent!(CR.cotangent(grads.piece, :b), sum(v̄ .* (μ .- v)))
        v̄ .= (1 - m.b) .* v̄ .+ m.b * μ̄
        fill!(grads.s, zero(eltype(grads.s)))
        return nothing
    end
    CR.ntrace(::TracedMean, S) = 1
    function CR.forward!(m::TracedMean, ::CR.Trace, r, v, s, v′, s′, t)
        r[1] = sum(v) / length(v)
        return nothing
    end
    function CR.pullback!(grads, m::TracedMean, ::CR.Trace, v, s, t)
        grads.v .+= grads.trace[1] / length(v)
        return nothing
    end
end

# A blockwise user modifier with a per-stratum parameter, without and with
# a hand-written `pullback!`: the registry checks the one without against
# ForwardDiff, and the benchmark matrix times the two.
@doc raw"""
The value plus `a` times the mean of the values so far, one value and two
state entries (their sum and count) per group, with `forward!` only.
"""
struct AddMean{A}
    a::A
end
"`AddMean` with a hand-written `pullback!`."
struct AddMeanHand{A}
    a::A
end
if PURE_STEP
    # With `total = s₁ + v` and `n = s₂ + 1` before the step, it gives
    # `v′ = v + a total / n`, `s₁′ = total` and `s₂′ = n`.
    for M in (AddMean, AddMeanHand)
        @eval begin
            CR.blocks(::$M) = (1, 2)
            function CR.step(::$M, θ, v, s)
                total, n = s[1] + v[1], s[2] + 1
                return (v[1] + θ.a * total / n,), (total, n)
            end
            CR.init(::$M, θ, history) = 0
        end
    end
    function CR.step_pullback(::AddMeanHand, θ, v, s, v̄, s̄)
        total, n = s[1] + v[1], s[2] + 1
        total̄ = s̄[1] + v̄[1] * θ.a / n
        return (v̄[1] + total̄,), (total̄, s̄[2] - v̄[1] * θ.a * total / n^2),
            (; a = v̄[1] * total / n)
    end
elseif IN_PLACE && isdefined(ComposableRecurrences, :blocks)
    for M in (AddMean, AddMeanHand)
        @eval begin
            CR.blocks(::$M) = (1, 2)
            function CR.forward!(m::$M, ::CR.Step, v::Tuple, s::Tuple, t, g)
                total, n = s[1][] + v[1][], s[2][] + 1
                s[1][], s[2][] = total, n
                v[1][] = v[1][] + CR.param(m.a, g, t) * total / n
                return nothing
            end
        end
    end
    # With `total = s₁ + v` and `n = s₂ + 1` before the step, it gives
    # `v′ = v + a total / n`, `s₁′ = total` and `s₂′ = n`.
    function CR.pullback!(
            grads, m::AddMeanHand, ::CR.Step, v::Tuple, s::Tuple, t, g
        )
        a = CR.param(m.a, g, t)
        total, n = s[1][] + v[1][], s[2][] + 1
        v̄′, s̄₁′, s̄₂′ = grads.v[1][], grads.s[1][], grads.s[2][]
        total̄ = s̄₁′ + v̄′ * a / n
        CR.add_param!(CR.cotangent(grads.piece, :a), m.a, v̄′ * total / n, g, t)
        grads.v[1][] = v̄′ + total̄
        grads.s[1][] = total̄
        grads.s[2][] = s̄₂′ - v̄′ * a * total / n^2
        return nothing
    end
end

"A user's copy of the hazard depletion of a pool that starts at `pool`."
struct HazardCopy{T, P}
    N::T
    pool::P
end
if PURE_TRACE
    # The step, its starting pool, its pullback and the built-in's trace:
    # the pool, the value drawn and what the draw leaves.
    CR.init(::HazardCopy, θ, history) = θ.pool
    function CR.step(::HazardCopy, θ, v, s)
        em = expm1(-v / θ.N)
        return -s * em, s * (em + 1)
    end
    function CR.step_pullback(::HazardCopy, θ, v, s, v̄′, s̄′)
        x = v / θ.N
        em = expm1(-x)
        x̄ = s * (em + 1) * (v̄′ - s̄′)
        s̄ = s̄′ * (em + 1) - v̄′ * em
        return x̄ / θ.N, s̄, (; N = -x̄ * x / θ.N)
    end
    CR.ntrace(::HazardCopy, S) = 3S
    CR.trace(::HazardCopy, θ, v, s, v′, s′) = (s′, v′, v - v′)
end

# A user's copy of the hazard depletion, with its pullback and its trace,
# and the populations as parameters: what the built-in gives, through the
# public route alone. The pool is positive at every `θ`, zero included,
# where a backend may prepare: the population is the pool plus the seed.
function _hazard_copy(w, θ)
    logh, logR, logpool = _unpack(θ, (S4, L), (S4, T), (S4,))
    seed, pool = exp.(logh), exp.(logpool)
    N = pool .+ vec(sum(seed; dims = 2))
    m = HazardCopy(PerStratum(N), PerStratum(pool))
    r = Recurrence(G0; modifiers = (m,))
    y, tr = returning_trace(w(r), exp.(logR); history = seed)
    return sum(WS4 .* log.(y)) + sum(WS4_X3 .* only(tr.modifiers))
end

# The state traces of a pointwise and a grouped user modifier, before a
# depletion.
function _trace_user_default(w, θ)
    logh, logR, a = _unpack(θ, (S4, L), (S4, T), (2,))
    mods = (
        GatherDecay(a[1]), GatherPairs(a[2]), CR.Depletion(PerStratum(POP4)),
    )
    r = Recurrence(G0; modifiers = mods)
    y, tr = returning_trace(w(r), exp.(logR); history = exp.(logh))
    T1, T2, T3 = tr.modifiers
    return sum(WS4 .* log.(y)) + sum(WS4 .* log.(T1)) + sum(WS4 .* T2) +
        sum(WS4_X3 .* T3)
end

# Traces a grouped and a whole-step user modifier write themselves.
function _trace_user_written(w, θ)
    logh, logR, a = _unpack(θ, (S4, L), (S4, T), (2,))
    r = Recurrence(G0; modifiers = (TracedPairs(a[1]), TracedMean(a[2])))
    y, tr = returning_trace(w(r), exp.(logR); history = exp.(logh))
    T1, T2 = tr.modifiers
    return sum(WS4 .* log.(y)) + sum(WS4[1:2, :] .* T1) + sum(W1' .* T2)
end

# The ward's flows, each flow's amount per stratum and step.
function _trace_ward(w, θ)
    adm, confirm, ruleout, discharge, transfer = _unpack(
        WARD0 .+ θ, (2S, T), (S,), (T,), (1,), (S, T)
    )
    ward = _ward(confirm, ruleout, only(discharge), transfer)
    r = Recurrence([1.0]; modifiers = (ward,))
    y, tr = returning_trace(w(r); history = zeros(2S, 1), add = adm, stop = T)
    return sum(WS_X2 .* y) + sum(WS_X4 .* only(tr.modifiers))
end

# The ward, built behind a call as the capacity pools are.
function _ward(confirm, ruleout, discharge, transfer)
    CR = ComposableRecurrences
    return CR.Depletion(
        CR.Flow(:suspected => :confirmed, PerStratum(confirm)),
        CR.Flow(:suspected => 0, TimeVarying(ruleout); form = CR.Share()),
        CR.Flow(:confirmed => 0, discharge),
        CR.Flow(
            :confirmed => 0, TimeVarying(
                PerStratum(transfer)
            ); form = CR.Truncate()
        ); pools = (:suspected, :confirmed)
    )
end

# A weekly budget with a queue: the allowance, the doses given and what
# joins the queue.
function _trace_budget(w, θ)
    logh, logR, logb, init = _unpack(
        CAPB0 .+ θ, (S, L), (S, T), (S, L + T), (S,)
    )
    CR = ComposableRecurrences
    grants = WEEKS .* exp.(logb)
    doses = CR.Depletion(
        CR.Flow(0 => :B, TimeVarying(PerStratum(grants)); form = CR.Truncate()),
        CR.Truncate(; overflow = CR.ToQueue()); pools = (
            B = PerStratum(collect(init)),
        )
    )
    r = Recurrence(PerStratum(GCAP); modifiers = (doses,))
    y, tr = returning_trace(w(r), exp.(logR); history = exp.(logh))
    return sum(WS .* y) + sum(WS_X3 .* only(tr.modifiers))
end

# The effective reproduction number of a depleted run: its outputs over
# the pressure each step drew against.
function _effective_reproduction(w, θ)
    logh, logR = _unpack(θ, (S, L), (S, T))
    h = exp.(logh)
    d = ComposableRecurrences.Depletion(PerStratum(POP))
    r = Recurrence(G0; coupling = K0, modifiers = (d,))
    y = w(r)(exp.(logR); history = h)
    return sum(WS .* y ./ ComposableRecurrences.pressure(w(r), y; history = h))
end

# The same from the pressures the run's trace records, so with no second
# pass.
function _effective_reproduction_trace(w, θ)
    logh, logR = _unpack(θ, (S, L), (S, T))
    d = ComposableRecurrences.Depletion(PerStratum(POP))
    r = Recurrence(G0; coupling = K0, modifiers = (d,))
    y, tr = returning_trace(w(r), exp.(logR); history = exp.(logh))
    return sum(WS .* y ./ tr.pressure) + sum(WS .* log.(tr.pressure))
end

# The pressures the trace records under a scalar and a diagonal coupling,
# for one series with and without a modifier, and for a run with no input and
# an integer coefficient, which records no convolutions for the reverse pass
# but its pressures.
function _pressure_trace_shapes(w, θ)
    g, logh, logR, κ, ϵ = _unpack(θ, (L,), (S, L), (S, T), (1,), (S, T))
    h, x = exp.(logh), exp.(logR)
    d = CR.Depletion(PerStratum(POP))
    scalar = Recurrence(g; coupling = only(κ) * I, modifiers = (d,))
    y1, tr1 = returning_trace(w(scalar), x; history = h)
    diagonal = Recurrence(
        g; coupling = Diagonal(only(κ) .* [1.0, 0.8, 1.2]), modifiers = (d,)
    )
    y2, tr2 = returning_trace(w(diagonal), x; history = h)
    series = Recurrence(g; modifiers = (CR.Depletion(POP[1]),))
    y3, tr3 = returning_trace(w(series), x[1, :]; history = h[1, :])
    integer = Recurrence(g; coupling = Diagonal([1, 2, 1]))
    y4, tr4 = returning_trace(w(integer); history = h, add = ϵ)
    plain = Recurrence(g)
    y5, tr5 = returning_trace(w(plain), x[1, :]; history = h[1, :])
    return sum(WS .* log.(tr1.pressure)) + sum(WS .* log.(y1)) +
        sum(WS .* log.(tr2.pressure)) + sum(WS .* log.(y2)) +
        sum(W1 .* log.(tr3.pressure)) + sum(W1 .* log.(y3)) +
        sum(WS .* tr4.pressure) + sum(WS .* y4) +
        sum(W1 .* log.(tr5.pressure)) + sum(W1 .* log.(y5))
end

# The pressure and a named modifier's trace, read by name from one call
# that records both, with a modifier that records nothing between them.
function _named_record(w, θ)
    logh, logR, ι = _unpack(θ, (S, L), (S, T), (S, T))
    mods = (;
        pool = CR.Depletion(PerStratum(POP)),
        imports = CR.Transform(+, TimeVarying(PerStratum(exp.(ι)))),
        spread = CR.Redistribute(K0, 0.2),
    )
    r = Recurrence(G0; modifiers = mods)
    rec = (CR.Pressure(), CR.Trace())
    run = w(r)(exp.(logR); history = exp.(logh), record = rec)
    return sum(WS .* log.(run.pressure)) + sum(WS .* log.(run.y)) +
        sum(WS_X3 .* run.trace.pool) + sum(WS .* run.trace.spread)
end

# The relative tolerance of the rule testers in `test_adjoint`. They compare
# the rule with finite differences taken in the arguments' precision. In
# single precision these differ from the rule by up to about 5e-4 relative
# (on a Float32 history with Float64 gains), so an entry with Float32 values
# carries `FLOAT32_RTOL`.
const RULE_RTOL = 1.0e-8
const FLOAT32_RTOL = 1.0e-3
const _F32 = (; single = true)

# The relative tolerance, entry by entry, of each backend's gradient
# against the ForwardDiff reference: `FLOAT32_GRADIENT_RTOL` for a scenario
# whose parameters are `Float32`. A scenario with `Float64` parameters and
# `Float32` values elsewhere still has a gradient in double precision.
const GRADIENT_RTOL = 1.0e-8
const FLOAT32_GRADIENT_RTOL = 1.0e-4

@doc raw"""
Whether `entry` has single-precision values, in which the rule testers take
their differences: its optional fourth element.
"""
single_precision(entry) = length(entry) > 3 && entry[4].single

@doc raw"""
    rule_rtol(entry)

The tolerance `test_adjoint` gives the rule testers on the operator of
`entry`: `FLOAT32_RTOL` where it has single-precision values, else
`RULE_RTOL`.
"""
rule_rtol(entry) = single_precision(entry) ? FLOAT32_RTOL : RULE_RTOL

@doc raw"""
    gradient_rtol(precision)

The tolerance of the gradient checks on the scenarios of `precision`
(`:double` or `:single`; see `scenarios`).
"""
gradient_rtol(precision::Symbol) =
    precision === :single ? FLOAT32_GRADIENT_RTOL : GRADIENT_RTOL

# `(name, loss, θ0)`, with an optional fourth element `_F32` for a scenario
# with single-precision values; every scenario also runs as its `NoAdjoint`
# twin. test/ad/adjoints.jl checks that every scenario's rule fires, and
# runs the operators of the scenarios in its `ADJOINT_SCENARIOS` through
# `test_adjoint`.
const _SCENARIOS = [
    ("Recurrence renewal", _renewal, () -> _flat(G0, zeros(L), LOGR[1, :])),
    (
        "Recurrence renewal with its gain as a parameter", _renewal_param_gain,
        () -> _flat(G0, zeros(L), LOGR[1, :]),
    ),
    (
        "Recurrence one-lag scan with its gain as a parameter",
        _scan_param_gain,
        () -> _flat([0.0], LOGR[1, :]),
    ),
    (
        "Recurrence one-lag scan with a number as its history",
        _scan_number_history, () -> _flat([0.0], LOGR[1, :]),
    ),
    (
        "Convolution with a number as its history", _delay_number_history,
        () -> _flat([0.4, 0.6], [1.5], W1),
    ),
    (
        "Recurrence with a value for each stratum as its history",
        _strata_history, () -> _flat(zeros(S), LOGR),
    ),
    (
        "Convolution with a value for each stratum as its history",
        _delay_strata_history, () -> _flat([0.4, 0.6], [1.5, 0.5, 1.0], WS),
    ),
    (
        "Recurrence gain per stratum and add read per group (Gather)",
        _param_gather,
        () -> _flat(
            G0, fill(log(5.0), S, L), [0.1, -0.1, 0.05],
            [log(0.5 + 0.1 * p) + 0.05 * sin(t) for p in 1:2, t in 1:T]
        ),
    ),
    (
        "Recurrence strata, coupling and depletion", _renewal_strata,
        () -> _flat(G0, K0, fill(log(5.0), S, L), LOGR),
    ),
    (
        "Recurrence depletion with a differentiated heterogeneity",
        _heterogeneity_hazard, () -> _flat([1.3], fill(log(5.0), S, L), LOGR),
    ),
    (
        "Recurrence floored depletion with a differentiated heterogeneity",
        _heterogeneity_floor, () -> _flat([1.3], fill(log(5.0), S, L), LOGR),
    ),
    (
        "Recurrence modifier chosen at run time", _chosen_at_run_time,
        () -> _flat(fill(log(5.0), S, L), LOGR),
    ),
    (
        "Recurrence modifier with Bool and Int fields beside floats",
        _mixed_fields, () -> _flat([0.4, 30.0], 0.3 .+ LOGR),
    ),
    (
        "Recurrence scalar modifier field, mixed eltypes", _scalar_field_mixed,
        () -> _flat([80.0], 0.3 .+ LOGR), _F32,
    ),
    (
        "Recurrence array-field and scalar-field modifiers",
        _array_and_scalar_fields,
        () -> _flat([0.5], fill(log(5.0), S, L), 0.3 .+ LOGR),
    ),
    (
        "Recurrence vaccination into a protected pool", _vaccination,
        () -> _flat(zeros(S, L), 0.3 .+ LOGR, 1 .+ 0.5 .* abs.(LOGR), [0.3]),
    ),
    (
        "Recurrence waning protection (Depletion flows)", _waning,
        () -> _flat(
            zeros(S, L), 0.3 .+ LOGR, log.(1 .+ 0.5 .* abs.(LOGR)), [0.3],
            log.(0.05 .+ 0.02 .* abs.(LOGR)),
        ),
    ),
    (
        "Recurrence pool with twelve flows (over 32 leaves)", _many_flows,
        () -> _flat(zeros(S, L), 0.3 .+ LOGR, log.(0.02 .+ 0.01 .* (1:NFLOWS))),
    ),
    (
        "Recurrence two draws on one pool with a flow between", _two_draws,
        () -> zeros(length(TWOD0)),
    ),
    (
        "Recurrence ward with competing flows (Depletion without a draw)",
        _ward,
        () -> zero(WARD0),
    ),
    (
        "Recurrence ward with competing flows, from the parameters as given",
        _ward_given, () -> copy(WARD0),
    ),
    (
        "Recurrence discharges split between two pools (Split flow)",
        _split_discharges, () -> zero(SPLIT0),
    ),
    (
        "Recurrence protected pool in Float32", _protected_float32,
        () -> Float32.(
            _flat(zeros(S, L), 0.3 .+ LOGR, 1 .+ 0.5 .* abs.(LOGR), [0.5])
        ),
        _F32,
    ),
    (
        "Recurrence grouped totals (Allocate)", _allocate,
        () -> _flat(
            G0, fill(log(5.0), S, L), LOGR, [
                log(8.0 + p + t) for p in 1:2, t in 1:T
            ]
        ),
    ),
    (
        "Recurrence gain and add as parameters (Allocate)", _param_inputs,
        () -> _flat(
            G0, fill(log(5.0), S, L), LOGR,
            [0.5 + 0.1 * cos(a * t) for a in 1:S, t in 1:T],
            [log(8.0 + p + t) for p in 1:2, t in 1:T]
        ),
    ),
    (
        "Recurrence gain and add as parameters over a transpose",
        _param_transposed,
        () -> _flat(
            G0, fill(log(5.0), S, L), permutedims(LOGR),
            [0.5 + 0.1 * cos(a * t) for a in 1:S, t in 1:T]
        ),
    ),
    (
        "Recurrence grouped totals with imports and a spill (Allocate)",
        _allocate_imports,
        () -> _flat(
            G0, fill(log(5.0), S, L), LOGR,
            [log(8.0 + p + t) for p in 1:2, t in 1:T],
            [0.1 + 0.05 * p + 0.01 * t for p in 1:2, t in 1:T],
            [0.0 0.0 0.6; 0.0 0.0 0.4; 0.3 0.7 0.0],
            [0.0 0.5 0.3; 0.6 0.0 0.4; 0.4 0.5 0.0], [0.3, 0.25, 0.35],
        ),
    ),
    (
        "Recurrence grouped totals with empty groups (Allocate)",
        _allocate_empty,
        () -> _flat(
            G0, fill(log(5.0), S, L), LOGR,
            [log(8.0 + p + t) for p in 1:4, t in 1:T],
        ),
    ),
    (
        "Recurrence with a weight on lag 0", _same_day,
        () -> _flat(G0, [0.1], zeros(L), LOGR[1, :], W1),
    ),
    (
        "Recurrence with a weight on lag 0 and constant imports",
        _same_day_imports,
        () -> _flat(G0, [0.1], zeros(L), LOGR[1, :]),
    ),
    (
        "Recurrence with a weight on lag 0 for each stratum and constant " *
            "imports",
        _same_day_strata_imports,
        () -> _flat(G0, [0.1, 0.2, 0.05], zeros(S, L), LOGR),
    ),
    (
        "Recurrence with a weight on lag 0 by stratum and time",
        _same_day_strata,
        () -> _flat(
            repeat(G0', S), [0.1 + 0.01 * (k + t) for k in 1:S, t in 1:T],
            zeros(S, L), LOGR
        ),
    ),
    (
        "Recurrence with a weight on lag 0 and a pool", _same_day_pool,
        () -> _flat(G0, [0.05, 0.1, 0.2], LOGR, log.(POP)),
    ),
    (
        "Recurrence with a weight on lag 0, a coupling and a pool",
        _same_day_mixed,
        () -> _flat(G0, [0.05, 0.1, 0.2], LOGR, log.(POP), K0),
    ),
    (
        "Recurrence noise on the solved value of a step", _solved_noise,
        () -> _flat(G0, [0.1], LOGR[1, :], sin.(1:T)),
    ),
    (
        "Recurrence noise on a solved value between two pools",
        _solved_noise_pools,
        () -> _flat(
            G0, [0.05, 0.1, 0.2], LOGR, [sin(i + 2t) for i in 1:S, t in 1:T],
            log.(POP), K0
        ),
    ),
    (
        "Recurrence delays of each pair with their lag 0", _same_day_pairs,
        () -> _flat([0.8 + 0.05 * (i - j) for i in 1:S, j in 1:S], LOGR .- 1.2),
    ),
    (
        "Recurrence delays of each route with their lag 0", _same_day_routes,
        () -> _flat([0.8, 1.0], LOGR, K0),
    ),
    (
        "Recurrence delays of routes with a user's coupling and their lag 0",
        _same_day_user_route,
        () -> _flat(LOGR, log.(POP), K0, [0.3]),
    ),
    (
        "Recurrence grouped totals with empty groups and imports (Allocate)",
        _allocate_empty_imports,
        () -> _flat(
            G0, fill(log(5.0), S, L), LOGR,
            [log(8.0 + p + t) for p in 1:4, t in 1:T],
            [0.1 + 0.05 * p + 0.01 * t for p in 1:4, t in 1:T],
            [0.0 0.0 0.6; 0.0 0.0 0.4; 0.3 0.7 0.0],
            [0.0 0.5 0.3; 0.6 0.0 0.4; 0.4 0.5 0.0], [0.3, 0.25, 0.35],
        ),
    ),
    (
        "Recurrence Redistribute of a time-varying movement",
        _movement_time_varying,
        () -> _flat(
            G0, [0.1 0.5 0.2; 0.6 0.1 0.3; 0.4 0.5 0.1],
            [0.1 + 0.01 * k + 0.005 * t for k in 1:S, t in 1:T],
            fill(log(5.0), S, L), LOGR,
        ),
    ),
    (
        "Recurrence Redistribute with a leak", _movement_leak,
        () -> _flat(
            G0, [0.1 0.4 0.2; 0.5 0.1 0.3; 0.3 0.4 0.1],
            [0.1 + 0.01 * k + 0.005 * t for k in 1:S, t in 1:T],
            fill(log(5.0), S, L), LOGR,
        ),
    ),
    (
        "Recurrence Redistribute of a movement read from recent outputs",
        _movement_recent,
        () -> _flat(
            [0.1 0.5 0.2; 0.6 0.1 0.3; 0.4 0.5 0.1], [0.05],
            fill(log(5.0), S, L), LOGR,
        ),
    ),
    (
        "Recurrence dense coupling, Redistribute and imports as Matrix",
        _dense_matrices,
        () -> _flat(
            G0, K0, fill(log(5.0), S, L), LOGR,
            [log(8.0 + p + t) for p in 1:2, t in 1:T],
            [0.0 0.0 0.6; 0.0 0.0 0.4; 0.3 0.7 0.0],
            [0.0 0.5 0.3; 0.6 0.0 0.4; 0.4 0.5 0.0], [0.3, 0.25, 0.35],
        ),
    ),
    (
        "Recurrence grouped totals with time-varying imports (Allocate)",
        _allocate_imports_time_varying,
        () -> _flat(
            G0, fill(log(5.0), S, L), LOGR, [0.2],
            repeat([0.0 0.0 0.6; 0.0 0.0 0.4; 0.3 0.7 0.0], 1, 1, T) .+
                0.01 .* reshape(1:(S * S * T), S, S, T),
        ),
    ),
    (
        "Recurrence sparse coupling", _sparse,
        () -> _flat(KS.nzval, zeros(S, L), 1 .+ LOGR),
    ),
    (
        "Recurrence per-stratum kernel, Diagonal coupling", _diagonal,
        () -> _flat([0.9, 1.0, 1.1], repeat(G0', S), zeros(S, L), 1 .+ LOGR),
    ),
    (
        "Recurrence with no lags, an add input and a depletion (Lags)",
        _no_lags,
        () -> _flat(zeros(T), [log(50.0)]),
    ),
    (
        "Convolution on a few lags (Lags)", _conv_lags,
        () -> _flat(
            [0.5, 0.3, 0.2], fill(0.3, S, 3), 1 .+ LOGR, zeros(S, L)
        ),
    ),
    (
        "Recurrence kernel on a few lags (Lags)", _sparse_lags,
        () -> _flat([0.6, 0.3], zeros(L), LOGR[1, :]),
    ),
    (
        "Recurrence per-stratum kernel on a few lags with a coupling (Lags)",
        _sparse_lags_strata,
        () -> _flat([0.5 0.3; 0.4 0.4; 0.6 0.2], zeros(S, L), 1 .+ LOGR),
    ),
    (
        "Recurrence time-varying kernel on a few lags with a coupling (Lags)",
        _sparse_lags_time,
        () -> _flat(fill(0.4, 2, T), zeros(S, L), LOGR),
    ),
    (
        "Recurrence Primary kernel on a few lags per stratum (Lags)",
        _sparse_lags_primary,
        () -> _flat(fill(0.3, S, 2, T), zeros(S, L), LOGR),
    ),
    (
        "Recurrence time-varying pairwise kernel on a few lags (Lags)",
        _sparse_lags_pairwise,
        () -> _flat(fill(0.1, S, S, 2, T), zeros(S, L), 1 .+ LOGR),
    ),
    (
        "Recurrence routes on a few lags (Lags)", _sparse_lags_routes,
        () -> _flat([0.4, 0.2], fill(0.3, S, 1), zeros(S, L), 1 .+ LOGR),
    ),
    (
        "Convolution kernel on a few lags and its transpose (Lags)",
        _sparse_lags_conv,
        () -> _flat([0.5, 0.3, 0.2], 1 .+ LOGR, ones(S, L)),
    ),
    (
        "Recurrence pairwise kernel", _pairwise,
        () -> _flat(fill(0.1, S, S, L), zeros(S, L), 1 .+ LOGR),
    ),
    (
        "Recurrence time-varying kernel and coupling", _time_varying,
        () -> _flat(repeat(G0, 1, T), repeat(K0, 1, 1, T), zeros(S, L), LOGR),
    ),
    (
        "Recurrence Primary time-varying kernel", _primary,
        () -> _flat(
            [G0[i] * (1 - 0.3 * (c > T ÷ 2)) for a in 1:S, i in 1:L, c in 1:T],
            fill(log(5.0), S, L), LOGR,
        ),
    ),
    (
        "Recurrence returning its state", _with_state,
        () -> _flat(G0, fill(log(5.0), S, L), LOGR),
    ),
    (
        "Recurrence seeded on a growth path", _growth_seed,
        () -> _flat(log.([5.0, 2.0, 1.0]), [0.1], LOGR),
    ),
    (
        "Recurrence seeded at the growth rate of its gain", _growth_rate_seed,
        () -> _flat(G0, [log(8.0)], LOGR, G0, [0.1, 0.05]),
    ),
    (
        "Recurrence random walk and strata prepending a view history",
        _joined_view,
        () -> _flat([0.2], fill(0.2, S, 2), 0.1 .* LOGR[1, :], 0.1 .* LOGR),
    ),
    (
        "Recurrence returning its state after its seed", _with_state_joined,
        () -> _flat(fill(log(5.0), S, L), LOGR),
    ),
    (
        "Convolution delay with history", _delay,
        () -> _flat([0.0; G0], ones(L), 1 .+ LOGR[1, :]),
    ),
    (
        "Convolution time-varying kernel", _delay_varying,
        () -> _flat(fill(0.25, S, L, T), 1 .+ LOGR),
    ),
    (
        "Convolution time-varying kernel indexed by output",
        _delay_varying_secondary,
        () -> _flat(fill(0.25, L, T), 1 .+ LOGR, ones(S, 2)),
    ),
    (
        "Convolution ragged kernel truncated at the horizon", _delay_ragged,
        () -> _flat(
            [
                0.2 + 0.1 * sin(τ + i) for τ in 1:T for i in 1:NS_HORIZON[τ]
            ], 1 .+ LOGR
        ),
    ),
    (
        "Convolution ragged kernel of views into the parameters",
        _delay_ragged_views,
        () -> _flat(
            [
                0.2 + 0.1 * sin(τ + i) for τ in 1:T for i in 1:NS_HORIZON[τ]
            ], 1 .+ LOGR,
            ones(S, 2),
        ),
    ),
    (
        "Convolution with gain and add", _conv_gain,
        () -> _flat(G0, LOGR, W1, 1 .+ LOGR, ones(S, 2)),
    ),
    (
        "Convolution of a series that ends before the outputs", _short_conv,
        () -> _flat(G0, 1 .+ LOGR[:, 1:T_SHORT]),
    ),
    (
        "Convolution of a short series with gain, add and history",
        _short_conv_buffered,
        () -> _flat(G0, LOGR, W1, 1 .+ LOGR[:, 1:T_SHORT], ones(S, 2)),
    ),
    (
        "Convolution lag contributions", _triangle,
        () -> _flat(fill(0.25, L, T), 1 .+ LOGR, [0.4]),
    ),
    (
        "Convolution lag contributions by input time", _triangle_by_input,
        () -> _flat(fill(0.25, L, T), 1 .+ LOGR[:, 1:(T - 2)], LOGR),
    ),
    (
        "Convolution lag contributions of a table cut at a report day",
        _table_cut, () -> vec(repeat(reshape(LOGR, S, 1, T), 1, L, 1)),
    ),
    (
        "Recurrence reversed in time, with a coupling over time and depletion",
        _reversed_strata,
        () -> _flat(
            G0, repeat(K0, 1, 1, T), fill(log(5.0), S, L), LOGR, 1 .+ LOGR
        ),
    ),
    (
        "Recurrence reversed in time, then a transposed convolution",
        _descendants, () -> _flat(G0, LOGR[1, :]),
    ),
    (
        "Convolution transpose of a Primary kernel with a tail", _forward_sum,
        () -> _flat(fill(0.25, L, T), 1 .+ LOGR),
    ),
    (
        "Convolution transpose of a constant series", _transpose_constant,
        () -> _flat(fill(log(0.3), S, L), fill(log(0.3), L), [1.3]),
    ),
    (
        "Convolution transpose of normalised increments of a table",
        _anchor_table, () -> _flat(CDF0, 1 .+ LOGR),
    ),
    (
        "Convolution increments of a table per stratum", _increments_table,
        () -> _flat(repeat(reshape(CDF0, 1, L, T), S), 1 .+ LOGR),
    ),
    (
        "Recurrence ragged Primary kernel", _primary_ragged,
        () -> _flat(
            [G0[i] * (1 + 0.1 * cos(τ)) for τ in 1:T for i in 1:NS_CYCLE[τ]],
            fill(log(5.0), S, L), LOGR,
        ),
    ),
    (
        "Recurrence Transform with per-stratum parameters", _transform,
        () -> _flat([0.5, 0.6, 0.7], [0.2, 0.3, 0.4]),
    ),
    (
        "Recurrence population varying over time with births", _turnover,
        () -> _flat(
            fill(log(5.0), S, L), LOGR,
            [log(POP[k] + 2t) for k in 1:S, t in 1:(L + T)],
            [1.0 + 0.5 * sin(k + t) for k in 1:S, t in 1:(L + T)],
        ),
    ),
    (
        "Recurrence empty pool with a differentiated heterogeneity",
        _empty_pool,
        () -> zeros(3),
    ),
    (
        "Recurrence Derived modifier parameters", _derived,
        () -> _flat(zeros(S, L), LOGR, W1 .- 1, [0.8], 0.5 .* WS),
    ),
    (
        "Recurrence Redistribute, Transform(+) and Transform(clamp)",
        _clamp_redistribute_add,
        () -> zero(CRA0),
    ),
    (
        "Recurrence capacity, beds with overflow", _capacity_beds,
        () -> zero(CAPS0),
    ),
    (
        "Recurrence bed cap with a stay that is not geometric",
        _bed_cap_any_stay, () -> zero(BEDCAP0),
    ),
    (
        "Recurrence capacity, weekly budget with a queue", _capacity_budget,
        () -> zero(CAPB0),
    ),
    (
        "Recurrence trace of the importation (Redistribute)",
        _trace_importation,
        () -> _flat(fill(log(5.0), S, L), 0.3 .+ LOGR, [0.1, 0.2, 0.05]),
    ),
    (
        "Recurrence trace through a sparse coupling", _trace_sparse,
        () -> _flat(
            KS.nzval, fill(log(5.0), S, L), 0.3 .+ LOGR, [0.1, 0.2, 0.05]
        ),
    ),
    (
        "Recurrence trace of a protected pool", _trace_pool,
        () -> _flat(zeros(S, L), 0.3 .+ LOGR, 1 .+ 0.5 .* abs.(LOGR), [0.3]),
    ),
    (
        "Recurrence trace of pointwise modifiers", _trace_pointwise,
        () -> _flat(zeros(S, L), 0.3 .+ LOGR, [0.6]),
    ),
    (
        "Recurrence default traces of user modifiers", _trace_user_default,
        () -> _flat(zeros(S4, L), 0.3 .+ LOGR4, [0.6, 0.8]),
    ),
    (
        "Recurrence user copy of the hazard depletion", _hazard_copy,
        () -> _flat(zeros(S4, L), 0.3 .+ LOGR4, log.(POP4)),
    ),
    (
        "Recurrence user traces on groups and over the whole step",
        _trace_user_written, () -> _flat(
            zeros(S4, L), 0.3 .+ LOGR4, [0.8, 0.3]
        ),
    ),
    (
        "Recurrence trace of a ward's flows", _trace_ward,
        () -> zero(WARD0),
    ),
    (
        "Recurrence trace of a weekly budget with a queue", _trace_budget,
        () -> zero(CAPB0),
    ),
    (
        "Recurrence effective reproduction number from its pressure",
        _effective_reproduction, () -> _flat(fill(log(5.0), S, L), 0.3 .+ LOGR),
    ),
    (
        "Recurrence effective reproduction number from its trace",
        _effective_reproduction_trace,
        () -> _flat(fill(log(5.0), S, L), 0.3 .+ LOGR),
    ),
    (
        "Recurrence pressure from its trace, by coupling and with no input",
        _pressure_trace_shapes,
        () -> _flat(G0, zeros(S, L), 0.3 .+ LOGR, [0.9], fill(0.5, S, T)),
    ),
    (
        "Recurrence pressure and a named trace read from one record",
        _named_record,
        () -> _flat(zeros(S, L), 0.3 .+ LOGR, fill(-2.0, S, T)),
    ),
    (
        "Recurrence capacity, dropped overflow after a truncated draw",
        _capacity_drop, () -> zero(CAPD0),
    ),
    (
        "Recurrence depletion with truncated draws", _truncate,
        () -> zeros(length(TRUNC0) - 1),
    ),
    (
        "Recurrence depletion with smoothly truncated draws", _soft_truncate,
        () -> zero(TRUNC0),
    ),
    (
        "Recurrence in Float32", _float32,
        () -> Float32.(_flat(G0, fill(log(5.0), S, L), LOGR)), _F32,
    ),
    (
        "Recurrence routes folded on scaled identities", _routes_folded,
        () -> _flat([0.7, 0.4], G0[1:(L - 1)], G0, zeros(S, L), LOGR),
    ),
    (
        "Recurrence routes, dense and sparse", _routes,
        () -> _flat(K0, G0[1:(L - 1)], 0.5 .* KS.nzval, G0, zeros(S, L), LOGR),
    ),
    (
        "Recurrence routes in a buffer deeper than the kernels", _routes_deep,
        () -> _flat(
            K0, G0[1:(L - 1)], 0.5 .* KS.nzval, G0, fill(log(5.0), S, 2L), LOGR
        ),
    ),
    (
        "Recurrence with a buffer deeper than the kernel", _deep_buffer,
        () -> _flat(G0, K0, fill(log(5.0), S, 2L), LOGR),
    ),
    (
        "Recurrence feedback from recent outputs", _recent_feedback,
        () -> _flat(
            G0,
            [0.05],
            exp.(-0.3 .* (1:(L + 2))),
            fill(log(5.0), S, L + 2),
            LOGR
        ),
    ),
    (
        "Recurrence removals from recent outputs", _recent_removals,
        () -> _flat([0.1], fill(log(5.0), S, 7), LOGR),
    ),
    (
        "Recurrence feedback from recent outputs across strata",
        _recent_coupled,
        () -> _flat(K0, fill(log(5.0), S, 6), LOGR),
    ),
    (
        "Convolution per-stratum kernel with history", _conv_per_stratum,
        () -> _flat(
            repeat([0.0; G0]', S) .* [0.9, 1.0, 1.1], 1 .+ LOGR, ones(S, L)
        ),
    ),
    (
        "Recurrence kernel with strata that move (Moving)", _moving,
        () -> _flat(
            repeat(G0', S), [i == j ? 0.8 : 0.1 for i in 1:S, j in 1:S], K0,
            zeros(S, L), 1 .+ LOGR
        ),
    ),
    (
        "Convolution kernel with strata that move (Moving)", _conv_moving,
        () -> _flat(
            G0, [i == j ? 0.8 : 0.1 for i in 1:S, j in 1:S], 1 .+ LOGR,
            ones(S, 2), 1 .+ LOGR[1, :]
        ),
    ),
    (
        "Recurrence kernel from change points", _piecewise_kernel,
        () -> _flat(G0, 0.8 .* G0, G0[1:(L - 1)], fill(log(5.0), S, L), LOGR),
    ),
    (
        "Recurrence Primary per-stratum kernel from change points",
        _piecewise_primary,
        () -> _flat(
            repeat(G0', S), 0.7 .* repeat(G0', S) .* [0.9, 1.0, 1.1],
            fill(log(5.0), S, L), LOGR,
        ),
    ),
    (
        "Convolution kernel from change points with history", _piecewise_delay,
        () -> _flat(G0, [0.0; G0], 1 .+ LOGR, ones(S, 2)),
    ),
    (
        "Convolution Primary kernel from change points",
        _piecewise_delay_primary,
        () -> _flat(G0, 0.5 .* G0, reverse(G0), 1 .+ LOGR),
    ),
    (
        "Recurrence coupling from change points", _piecewise_coupling,
        () -> _flat(K0, 0.6 .* K0, zeros(S, L), LOGR),
    ),
    (
        "Recurrence parameters from change points", _piecewise_parameter,
        () -> _flat(
            [0.3, 0.1], [0.1, 0.2, 0.3], [0.4, 0.2, 0.1], zeros(S, L), LOGR
        ),
    ),
    (
        "Convolution long kernel by the transform", _conv_fft,
        () -> _flat(
            [exp(-0.05 * l) / 20 for l in 1:LA], [
                1.0 + 0.5 * sin(t) for t in 1:TA
            ],
            ones(5),
        ),
    ),
    (
        "Convolution wide-range series by the transform", _conv_fft_wide,
        () -> _flat([-0.05 * l - log(20) for l in 1:LA], log.(XW)),
    ),
    (
        "Convolution epidemic curve by the transform", _conv_fft_epidemic,
        () -> _flat([exp(-0.05 * l) / 20 for l in 1:LA], XE),
    ),
]

# Delays given as distributions: the gradient reaches each distribution's
# parameters through its masses on lags `0:L`.
function _delay_distribution(w, θ)
    logλ, w0, ϵ = _unpack(θ, (1,), (L,), (T,))
    c = Convolution(Poisson(exp(only(logλ))); lags = L + 1)
    return sum(W1 .* w(c)(ϵ; history = w0))
end

# The same delay on lags two units wide: each lag sums two whole units.
function _delay_distribution_step(w, θ)
    logλ, w0, ϵ = _unpack(θ, (1,), (L,), (T,))
    c = Convolution(Poisson(exp(only(logλ))); lags = L + 1, width = 2)
    return sum(W1 .* w(c)(ϵ; history = w0))
end

# A chain of two delays given as masses: the kernel is their full linear
# convolution, built with the operator, so the gradient reaches both.
function _chained_delay(w, θ)
    a, b, ϵ = _unpack(θ, (3,), (L,), (T,))
    c = Convolution((a, b); lags = L + 2)
    return sum(W1 .* w(c)(ϵ))
end

function _generation_distribution(w, θ)
    logr, logitp, logh, logR = _unpack(θ, (1,), (1,), (S, L), (S, T))
    p = 1 / (1 + exp(-only(logitp)))
    ds = [NegativeBinomial(a * exp(only(logr)), p) for a in (1.0, 1.5, 2.0)]
    r = Recurrence(PerStratum(ds); lags = L + 1, coupling = K0)
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

# A delay for each pair of strata, as a `Pairwise` kernel of distributions:
# the gradient reaches each one's parameters through its masses.
function _pairwise_generation_distribution(w, θ)
    logr, logitp, logh, logR = _unpack(θ, (1,), (1,), (S, L), (S, T))
    p = 1 / (1 + exp(-only(logitp)))
    ds = [
        NegativeBinomial((1 + (a + b) / 4) * exp(only(logr)), p)
            for a in 1:S, b in 1:S
    ]
    r = Recurrence(Pairwise(ds); lags = L + 1)
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

push!(
    _SCENARIOS,
    (
        "Convolution Poisson delay distribution", _delay_distribution,
        () -> _flat([log(1.5)], ones(L), 1 .+ LOGR[1, :]),
    ),
    (
        "Convolution Poisson delay distribution on a step of two units",
        _delay_distribution_step,
        () -> _flat([log(1.5)], ones(L), 1 .+ LOGR[1, :]),
    ),
    (
        "Convolution chain of two delays as masses", _chained_delay,
        () -> _flat([0.5, 0.3, 0.2], G0, 1 .+ LOGR[1, :]),
    ),
    (
        "Recurrence negative binomial generation interval per stratum",
        _generation_distribution,
        () -> _flat([log(3.0)], [0.2], fill(log(5.0), S, L), LOGR),
    ),
    (
        "Recurrence negative binomial generation interval per pair of strata",
        _pairwise_generation_distribution,
        () -> _flat([log(3.0)], [0.2], fill(log(5.0), S, L), LOGR),
    ),
)

# One input series per stratum, passed as a tuple, with a kernel per
# stratum; the output is a tuple of series.
function _series_per_stratum(w, θ)
    g, X = _unpack(θ, (S, L), (S, T))
    ys = w(Convolution(PerStratum(g)))(ntuple(k -> X[k, :], Val(S)))
    # The terms are written out: each index is a constant, which Reactant can
    # index by, and Enzyme's compiler crashes on a closure called for each.
    return sum(view(WS, 1, :) .* ys[1]) + sum(view(WS, 2, :) .* ys[2]) +
        sum(view(WS, 3, :) .* ys[3])
end
push!(
    _SCENARIOS,
    (
        "Convolution of one series per stratum as a tuple",
        _series_per_stratum,
        () -> _flat(repeat(G0', S) .* (0.8 .+ 0.1 .* (1:S)), 1 .+ LOGR),
    ),
)

# Kernels computed from their coefficients: a cohort's weight on each lag
# from a hazard over calendar time and a profile over the lags. One small
# scenario for each operator's rule; the unit tests check each pullback.
const CR_P = ComposableRecurrences.Primary()
# Read when called, so the fixtures load on releases without it.
_Survival(args...; kwargs...) = ComposableRecurrences.Survival(
    args...; kwargs...
)
# The operator behind `kernel_weights`, so a scenario can wrap it.
_KernelWeights(kernel) = ComposableRecurrences._KernelWeights(kernel)
_logistic(x) = inv(1 + exp(-x))
_reported_hazard(a, g) = _logistic(a + g)

# Present with probability `p`, and confirmed against the calendar hazard
# `logistic(z)` from the day after entry.
function _computed_confirmed(w, θ)
    p, z, X = _unpack(θ, (L,), (T,), (S, T))
    confirmed = p * (1 - _Survival(TimeVarying(_logistic.(z)); from = 1))
    return sum(WS .* w(Convolution(TimeVarying(confirmed, CR_P)))(X))
end

# The probability each cohort is reported by each delay, against a hazard of
# the delay and the calendar time, as an array.
function _computed_table(w, θ)
    a, g = _unpack(θ, (L,), (T + L - 1,))
    η = Derived(_reported_hazard, a, TimeVarying(g))
    reported = TimeVarying(1 - _Survival(η), CR_P)
    K = w(_KernelWeights(reported))(T)
    return sum(WT[1, :, :] .* K)
end

# The terms of that hazard's delay mass by input time, up to the last time:
# the hazard of the calendar time is given up to it and no further.
function _computed_terms(w, θ)
    a, g, X = _unpack(θ, (L,), (T,), (S, T - 2))
    η = Derived(_reported_hazard, a, TimeVarying(g))
    pmf = ComposableRecurrences.Increments(1 - _Survival(η))
    c = w(Convolution(TimeVarying(pmf, CR_P)))
    Y = ComposableRecurrences.contributions(c, X; stop = T, indexing = CR_P)
    return sum(WTI .* Y)
end

# A generation interval that a cohort's survival shortens, in a recurrence.
function _computed_recurrence(w, θ)
    g, z, logh, logR = _unpack(θ, (L,), (T,), (S, L), (S, T))
    surv = _Survival(TimeVarying(_logistic.(z)))
    r = Recurrence(TimeVarying(g * surv, CR_P); coupling = K0)
    y = w(r)(exp.(logR); history = exp.(logh), start = L + 1)
    return sum(WS[:, (L + 1):end] .* log.(y))
end

# The same hazard read a day late and held past the grid, given by a change
# point at every time; and a recurrence's survival against a hazard that
# changes on days 4 and 9.
function _computed_held(w, θ)
    p, z, X = _unpack(θ, (L,), (T,), (S, T))
    h = _logistic.(vcat(z[1], z))
    held = TimeVarying(Pair.([1; 2:(T + 1)], h))
    confirmed = p * (1 - _Survival(held; from = 1))
    return sum(WS .* w(Convolution(TimeVarying(confirmed, CR_P)))(X))
end
function _computed_segments(w, θ)
    g, z, logh, logR = _unpack(θ, (L,), (3,), (S, L), (S, T))
    surv = _Survival(TimeVarying(Pair.([1, 4, 9], _logistic.(z))))
    r = Recurrence(TimeVarying(g * surv, CR_P); coupling = K0)
    y = w(r)(exp.(logR); history = exp.(logh), start = L + 1)
    return sum(WS[:, (L + 1):end] .* log.(y))
end

push!(
    _SCENARIOS,
    (
        "Convolution kernel from a held hazard given by change points",
        _computed_held,
        () -> _flat(reverse(G0), -1 .+ 0.3 .* W1, 1 .+ LOGR),
    ),
    (
        "Recurrence kernel shortened by a survival on change points",
        _computed_segments,
        () -> _flat(G0, [-2.0, -1.5, -2.5], fill(log(5.0), S, L), LOGR),
    ),
    (
        "Convolution kernel from a hazard and a survival", _computed_confirmed,
        () -> _flat(reverse(G0), -1 .+ 0.3 .* W1, 1 .+ LOGR),
    ),
    (
        "Kernel weights of a survival against a delay and calendar hazard",
        _computed_table,
        () -> _flat(-1 .+ 0.2 .* (1:L), 0.3 .* sin.(1:(T + L - 1))),
    ),
    (
        "Convolution lag contributions of a kernel from a calendar hazard",
        _computed_terms,
        () -> _flat(
            -1 .+ 0.2 .* (1:L), 0.3 .* sin.(1:T), 1 .+ LOGR[:, 1:(T - 2)]
        ),
    ),
    (
        "Recurrence kernel shortened by a survival", _computed_recurrence,
        () -> _flat(G0, -2 .+ 0.3 .* W1, fill(log(5.0), S, L), LOGR),
    ),
)

# Sums over windows of each series: along the rows of strata × time, and
# down the columns of time × strata, with an empty window and an end past
# the series. Through the operator behind `window_sums`, so a scenario can
# wrap it.
_WindowSums(ends, n, dims) = ComposableRecurrences._WindowSums(ends, n, dims)
const WINDOW_ENDS = [2, 5, 5, 9, T + 2]
const WWR = [cos(a + 0.5 * v) for a in 1:S, v in eachindex(WINDOW_ENDS)]
function _window_sums(w, θ)
    X = exp.(reshape(θ, S, T))
    rows = w(_WindowSums(WINDOW_ENDS, T, 2))(X)
    down = w(_WindowSums(WINDOW_ENDS, T, 1))(permutedims(X))
    return sum(WWR .* rows) + sum(permutedims(WWR) .* down .^ 2)
end

push!(
    _SCENARIOS,
    (
        "Window sums of each series, either way round", _window_sums,
        () -> vec(LOGR),
    ),
)

# The outputs of a convolution and of a recurrence at chosen times. The
# series is long and the times few, so the convolution takes one call for each
# time; the shorter series take one call to the last time, and the strata each
# their own times.
const T_AT = 200
const AT_SPARSE = [199, 7, 100, 7]
const AT_DENSE = [5, 1, 12, 5]
const AT_STRATA = [[2, 9], [1, 5, 12], [7]]
const AT_SPARSE_STRATA = [[190, 3], [199, 100, 100]]
const W_AT = [cos(0.7 * j) for j in 1:4]
const WS_AT = [cos(0.4 * s + 0.9 * j) for s in 1:S, j in 1:4]
function _conv_at_sparse(w, θ)
    g, logρ, logx, h = _unpack(θ, (L,), (1,), (T_AT,), (2,))
    y = w(Convolution(g))(
        exp.(logx); gain = exp(only(logρ)), history = h, at = AT_SPARSE
    )
    return sum(W_AT .* y)
end
function _conv_at_dense(w, θ)
    g, logX, H = _unpack(θ, (L,), (S, T), (S, 2))
    y = w(Convolution(g))(exp.(logX); history = H, at = AT_DENSE)
    return sum(WS_AT .* y)
end
function _conv_at_strata(w, θ)
    g, logX = _unpack(θ, (L,), (S, T))
    ys = w(Convolution(g))(exp.(logX); at = AT_STRATA)
    return sum(sum(W_AT[1:length(y)] .* y) for y in ys)
end
function _conv_at_sparse_strata(w, θ)
    g, logX = _unpack(θ, (L,), (2, T_AT))
    ys = w(Convolution(g))(exp.(logX); at = AT_SPARSE_STRATA)
    return sum(sum(W_AT[1:length(y)] .* y) for y in ys)
end
function _recurrence_at(w, θ)
    g, logh, logR = _unpack(θ, (L,), (L,), (T,))
    y = w(Recurrence(g))(exp.(logR); history = exp.(logh), at = AT_DENSE)
    return sum(W_AT .* y)
end

for (name, f, x0) in (
        (
            "Convolution at a few times of a long series", _conv_at_sparse,
            () -> _flat(G0, [0.1], 0.1 .* sin.(1:T_AT), [0.2, 0.3]),
        ),
        (
            "Convolution at shared times of each series", _conv_at_dense,
            () -> _flat(G0, LOGR, [0.1 0.2 0.3; 0.0 0.1 0.2]'),
        ),
        (
            "Convolution at times of each stratum", _conv_at_strata,
            () -> _flat(G0, LOGR),
        ),
        (
            "Convolution at a few times of each stratum of long series",
            _conv_at_sparse_strata,
            () -> _flat(G0, 0.1 .* sin.((1:2) .+ (1:T_AT)')),
        ),
        (
            "Recurrence at chosen times", _recurrence_at,
            () -> _flat(G0, log.(fill(5.0, L)), LOGR[1, :]),
        ),
    )
    push!(_SCENARIOS, (name, f, x0))
end

# The windows of a constant series, which only a factor that is a parameter
# multiplies: forward mode must treat the sums as constant.
const WINDOW_SERIES = collect(1.0:T)
function _window_sums_constant(w, θ)
    y = w(_WindowSums(WINDOW_ENDS, T, 1))(WINDOW_SERIES)
    return sum(y .* exp.(θ) .^ 2)
end

push!(
    _SCENARIOS,
    (
        "Window sums of a constant series times a parameter",
        _window_sums_constant, () -> 0.1 .* collect(1.0:length(WINDOW_ENDS)),
    ),
)

# A scenario that takes no operator to wrap: it builds its recurrence inside
# and calls a method that runs it with no routing choice, such as `growth`.
# Its function takes the parameters alone, and it has no `NoAdjoint` twin, as
# the twin would run the same call.
struct OperatorFree{F} <: Function
    f::F
end
(o::OperatorFree)(w, θ) = o.f(θ)

# The variance of incidence from the renewal's mean and an offspring variance
# `exp(logv)`, with the kernel and the reproduction numbers as parameters.
# It is plain code: every backend differentiates the loop of the covariance
# recurrence, so the operator has no rule to wrap.
function _incidence_variance(θ)
    logg, logR, logv = _unpack(θ, (2,), (5,), (1,))
    r = Recurrence(0.4 .* exp.(logg) ./ (1 + sum(exp.(logg))))
    moments = ComposableRecurrences.second_moment(r, exp(only(logv)))
    m = moments(exp.(logR); history = [1.0, 0.5])
    return sum(m.variance) + sum(m.mean)
end

push!(
    _SCENARIOS,
    (
        "Incidence variance from an offspring variance",
        OperatorFree(_incidence_variance),
        () -> _flat([0.0, -0.4], [0.1, -0.1, 0.2, 0.0, 0.1], [0.3]),
    ),
)

# The growth rate of a renewal from its reproduction number and generation
# interval. It is a solve with no rule: every backend takes plain AD through
# one Newton step from the root, which carries the implicit derivative. The
# interval is `exp` of its slice of `θ`, so it keeps a positive sum at any
# input, the zeros a backend is prepared at included.
function _growth_rate(θ)
    logR, logg = _unpack(θ, (1,), (L,))
    r = Recurrence(exp.(logg))
    return ComposableRecurrences.growth(r, exp(only(logR))).rate^2
end
# One stratum with the coupling `I`, with a kernel of its own and with one
# that strata share: `growth` solves it as a series and returns the rate in a
# vector of one.
function _growth_one_stratum(θ)
    logR, logg = _unpack(θ, (1,), (L,))
    r = Recurrence(PerStratum(reshape(exp.(logg), 1, L)))
    R = PerStratum(exp.(logR))
    own = only(ComposableRecurrences.growth(r, R).rate)
    shared = only(ComposableRecurrences.growth(Recurrence(exp.(logg)), R).rate)
    return own^2 + sin(shared)
end
const WG = [0.7, -0.4, 1.1]
# The rate of each of the strata that do not mix, with a factor each on the
# weights they share and on weights of their own.
function _growth_factors(θ)
    logR, logg, logG, logd = _unpack(θ, (S,), (L,), (S, L), (S,))
    D, R = Diagonal(exp.(logd)), PerStratum(exp.(logR))
    shared = Recurrence(exp.(logg); coupling = D)
    own = Recurrence(PerStratum(exp.(logG)); coupling = D)
    growth = ComposableRecurrences.growth
    return sum(WG .* growth(shared, R).rate) + sum(growth(own, R).rate .^ 2)
end

# The rate of strata with weights of their own under a gain that is a number,
# and the gain that gives them a rate.
function _growth_one_gain(θ)
    logR, logG, ρ = _unpack(θ, (1,), (S, L), (1,))
    r = Recurrence(PerStratum(exp.(logG)))
    out = ComposableRecurrences.growth(r, exp(only(logR)))
    return sum(WG .* out.rate) +
        sum(ComposableRecurrences.growth_gain(r, only(ρ)) .^ 2)
end

# The same for strata that mix: the rate and the profile over strata, from
# a Newton step on both. The coupling is `K0` scaled entry by entry by the
# exponential of its parameters, so that it mixes the strata at the zero
# vector too.
function _growth_strata(θ)
    logR, logG, logK = _unpack(θ, (S,), (S, L), (S, S))
    r = Recurrence(PerStratum(exp.(logG)); coupling = K0 .* exp.(logK))
    out = ComposableRecurrences.growth(r, PerStratum(exp.(logR)))
    return out.rate^2 + sum(WG .* out.profile)
end

# The same at a very small reproduction number with a kernel of two weights
# and a long tail of zeros. The root is near -7 and `exp(7 l)` overflows
# from lag 102, so the sums are scaled by their largest term.
const TAIL = 197
function _growth_small(θ)
    logR, logg = _unpack(θ, (1,), (2,))
    r = Recurrence(vcat(exp.(logg), zeros(TAIL)))
    return ComposableRecurrences.growth(r, exp(only(logR))).rate^2
end

# The same for strata that mix, with the kernel of each stratum a long tail
# of zeros after two weights: through the entries of the matrix when the
# kernel is an array, and through a step of the recurrence when it is not.
# The reproduction number of each stratum is about `1.0e-6`.
const _SMALL_R = log(1.0e-6)
# A matrix of two weights a stratum padded by a tail of zeros, as a product so
# that every backend takes it, and the same kernel over two times.
const _PAD = [1.0 0.0 zeros(1, TAIL); 0.0 1.0 zeros(1, TAIL)]
_padded(G) = G * _PAD
function _over_time(G)
    return reshape(vcat(vec(G), 0.9 .* vec(G)), size(G, 1), size(G, 2), 2)
end
function _small_coupling(logK)
    return K0 .* exp.(logK)
end
function _growth_small_mixed(θ)
    logR, logg, logK = _unpack(θ, (S,), (2,), (S, S))
    r = Recurrence(
        vcat(exp.(logg), zeros(TAIL)); coupling = _small_coupling(logK)
    )
    out = ComposableRecurrences.growth(r, PerStratum(exp.(logR)))
    return out.rate^2 + sum(WG .* out.profile)
end
function _growth_small_mixed_strata(θ)
    logR, logG, logK = _unpack(θ, (S,), (S, 2), (S, S))
    r = Recurrence(
        PerStratum(_padded(exp.(logG)));
        coupling = _small_coupling(logK)
    )
    out = ComposableRecurrences.growth(r, PerStratum(exp.(logR)))
    return out.rate^2 + sum(WG .* out.profile)
end
function _growth_small_mixed_varying(θ)
    logR, logG, logK = _unpack(θ, (S,), (S, 2), (S, S))
    G = _padded(exp.(logG))
    r = Recurrence(
        TimeVarying(PerStratum(_over_time(G)));
        coupling = _small_coupling(logK)
    )
    out = ComposableRecurrences.growth(r, PerStratum(exp.(logR)))
    return out.rate^2 + sum(WG .* out.profile)
end

# Strata that do not mix, each with a rate of its own.
function _growth_small_each(θ)
    logR, logG = _unpack(θ, (S,), (S, 2))
    r = Recurrence(PerStratum(_padded(exp.(logG))))
    rate = ComposableRecurrences.growth(r, PerStratum(exp.(logR))).rate
    return sum(WG .* rate .^ 2)
end
function _growth_small_each_varying(θ)
    logR, logG = _unpack(θ, (S,), (S, 2))
    G = _padded(exp.(logG))
    r = Recurrence(TimeVarying(PerStratum(_over_time(G))))
    rate = ComposableRecurrences.growth(r, PerStratum(exp.(logR))).rate
    return sum(WG .* rate .^ 2)
end

# The same for each other form of kernel, with a weight at the last lag so
# small that its term is the largest only once `exp(-ρ l)` overflows: the
# sums are then scaled by the weights the step reads, or the rate is lost.
# The rate is near -3.5, and the growth gain is taken at -3.5 as well.
_tailed(logg, logt) = vcat(exp.(logg), zeros(TAIL - 1), exp.(logt))
const _TAILED = TAIL + 2
const _SMALL_RATE = -3.5
function _growth_of(r, R, at)
    CR = ComposableRecurrences
    return CR.growth(r, R; at).rate^2 + log(CR.growth_gain(r, _SMALL_RATE; at))
end
function _growth_small_computed(θ)
    logR, logg, logt = _unpack(θ, (1,), (2,), (1,))
    primary = ComposableRecurrences.Primary()
    k = TimeVarying(Derived(identity, _tailed(logg, logt)), primary)
    return _growth_of(Recurrence(k), exp(only(logR)), _TAILED + 1)
end
function _growth_small_change_points(θ)
    logR, logg, logt = _unpack(θ, (1,), (2,), (1,))
    k = _tailed(logg, logt)
    r = Recurrence(TimeVarying([1 => 2 .* k, 3 => k]))
    return _growth_of(r, exp(only(logR)), 3)
end
function _growth_small_over_time(θ)
    logR, logg, logt = _unpack(θ, (1,), (2,), (1,))
    k = _tailed(logg, logt)
    # Joined as columns: a traced vector times a host matrix is joined entry
    # by entry under Reactant.
    r = Recurrence(TimeVarying(hcat(2 .* k, k)))
    return _growth_of(r, exp(only(logR)), 2)
end
# Read by cohort, from the change point or column of each lag's cohort.
function _growth_small_cohort_change_points(θ)
    logR, logg, logt = _unpack(θ, (1,), (2,), (1,))
    k = _tailed(logg, logt)
    r = Recurrence(
        TimeVarying(
            [1 => 2 .* k, 3 => k], ComposableRecurrences.Primary()
        )
    )
    return _growth_of(r, exp(only(logR)), _TAILED + 1)
end
# The first cohort has every lag, and the rest the first two, so lag `l`
# is read from a column of its own length.
function _growth_small_cohort_columns(θ)
    logR, logg, logt = _unpack(θ, (1,), (2,), (1,))
    k = _tailed(logg, logt)
    cols = vcat([k], [k[1:2] for _ in 1:_TAILED])
    r = Recurrence(TimeVarying(cols, ComposableRecurrences.Primary()))
    return _growth_of(r, exp(only(logR)), _TAILED + 1)
end
function _growth_small_columns(θ)
    logR, logg, logt = _unpack(θ, (1,), (2,), (1,))
    k = _tailed(logg, logt)
    r = Recurrence(TimeVarying([2 .* k, k]))
    return _growth_of(r, exp(only(logR)), 2)
end
function _growth_small_pairwise(θ)
    logR, logg, logt, logK = _unpack(θ, (S,), (2,), (1,), (S, S))
    k = _tailed(logg, logt)
    W = vec(_small_coupling(logK)) * transpose(vcat(k, 0.9 .* k))
    r = Recurrence(TimeVarying(Pairwise(reshape(W, S, S, _TAILED, 2))))
    out = ComposableRecurrences.growth(r, PerStratum(exp.(logR)))
    return out.rate^2 + sum(WG .* out.profile)
end

# A kernel built an entry at a time, whose array holds an AD backend's numbers.
function _growth_entries(θ)
    g = [0.3 * exp(θ[1]), 0.5 * exp(θ[2]), 0.2 * exp(θ[3])]
    return ComposableRecurrences.growth(Recurrence(g), exp(θ[4])).rate
end

push!(
    _SCENARIOS,
    (
        "Growth rate from a kernel built an entry at a time",
        OperatorFree(_growth_entries), () -> [0.1, 0.0, -0.1, 0.3],
    ),
    (
        "Growth rate from a reproduction number",
        OperatorFree(_growth_rate),
        () -> _flat([log(1.6)], log.(G0)),
    ),
    (
        "Growth rate of one stratum", OperatorFree(_growth_one_stratum),
        () -> _flat([log(1.6)], log.(G0)),
    ),
    (
        "Growth rate of strata with a kernel each and one gain",
        OperatorFree(_growth_one_gain),
        () -> _flat([log(1.6)], repeat(log.(G0)', S), [0.1]),
    ),
    (
        "Growth rate of strata with a factor each",
        OperatorFree(_growth_factors),
        () -> _flat(
            [log(1.6), log(0.9), log(1.2)], log.(G0), repeat(log.(G0)', S),
            [0.2, 0.0, -0.3]
        ),
    ),
    (
        "Growth rate and profile of strata that mix",
        OperatorFree(_growth_strata),
        () -> _flat(
            [log(1.6), log(0.9), log(1.2)], repeat(log.(G0)', S), zeros(S, S)
        ),
    ),
    (
        "Growth rate at a very small reproduction number",
        OperatorFree(_growth_small),
        () -> _flat([log(1.0e-6)], [log(0.5), log(0.5)]),
    ),
    (
        "Growth rate of strata that mix at a very small reproduction number",
        OperatorFree(_growth_small_mixed),
        () -> _flat(fill(_SMALL_R, S), [log(0.5), log(0.5)], zeros(S, S)),
    ),
    (
        "Growth rate of strata that mix with a kernel each at a very small " *
            "reproduction number",
        OperatorFree(_growth_small_mixed_strata),
        () -> _flat(fill(_SMALL_R, S), fill(log(0.5), S, 2), zeros(S, S)),
    ),
    (
        "Growth rate of strata that mix with a kernel over time at a very " *
            "small reproduction number",
        OperatorFree(_growth_small_mixed_varying),
        () -> _flat(fill(_SMALL_R, S), fill(log(0.5), S, 2), zeros(S, S)),
    ),
    (
        "Growth rate of each stratum at a very small reproduction number",
        OperatorFree(_growth_small_each),
        () -> _flat(fill(_SMALL_R, S), fill(log(0.5), S, 2)),
    ),
    (
        "Growth rate of each stratum with a kernel over time at a very " *
            "small reproduction number",
        OperatorFree(_growth_small_each_varying),
        () -> _flat(fill(_SMALL_R, S), fill(log(0.5), S, 2)),
    ),
    (
        "Growth rate of a computed kernel at a very small reproduction " *
            "number",
        OperatorFree(_growth_small_computed), () -> _small_tailed(),
    ),
    (
        "Growth rate of a kernel given by change points at a very small " *
            "reproduction number",
        OperatorFree(_growth_small_change_points), () -> _small_tailed(),
    ),
    (
        "Growth rate of one series with a kernel over time at a very small " *
            "reproduction number",
        OperatorFree(_growth_small_over_time), () -> _small_tailed(),
    ),
    (
        "Growth rate of one series with kernel columns at a very small " *
            "reproduction number",
        OperatorFree(_growth_small_columns), () -> _small_tailed(),
    ),
    (
        "Growth rate of a kernel by cohort given by change points at a very " *
            "small reproduction number",
        OperatorFree(_growth_small_cohort_change_points), () -> _small_tailed(),
    ),
    (
        "Growth rate of a kernel by cohort given by columns at a very small " *
            "reproduction number",
        OperatorFree(_growth_small_cohort_columns), () -> _small_tailed(),
    ),
    (
        "Growth rate of strata that mix with a pairwise kernel over time at " *
            "a very small reproduction number",
        OperatorFree(_growth_small_pairwise),
        () -> _flat(
            fill(_SMALL_R, S), [log(0.5), log(0.5)], [log(1.0e-300)],
            zeros(S, S)
        ),
    ),
)
_small_tailed() = _flat([_SMALL_R], [log(0.5), log(0.5)], [log(1.0e-300)])

# The scenarios of the growth rate of each other form of kernel.
const GROWTH_FORMS = [
    "Growth rate of a computed kernel at a very small reproduction number",
    "Growth rate of a kernel given by change points at a very small " *
        "reproduction number",
    "Growth rate of one series with a kernel over time at a very small " *
        "reproduction number",
    "Growth rate of one series with kernel columns at a very small " *
        "reproduction number",
    "Growth rate of strata that mix with a pairwise kernel over time at " *
        "a very small reproduction number",
    "Growth rate of a kernel by cohort given by change points at a very " *
        "small reproduction number",
    "Growth rate of a kernel by cohort given by columns at a very small " *
        "reproduction number",
]

# The same over windows given by their first and last times: a gap, two
# that overlap, one that starts before the series, an empty one and one
# past the series.
const SPAN_STARTS = [1, 4, 6, 0, 9, 11]
const SPAN_STOPS = [2, 7, 9, 3, 8, T + 2]
const WWS = [sin(a + 0.3 * v) for a in 1:S, v in eachindex(SPAN_STARTS)]
function _window_spans(w, θ)
    X = exp.(reshape(θ, S, T))
    op(dims) = ComposableRecurrences._WindowSums(
        SPAN_STOPS, T, dims, SPAN_STARTS
    )
    rows = w(op(2))(X)
    down = w(op(1))(permutedims(X))
    return sum(WWS .* rows) + sum(permutedims(WWS) .* down .^ 2)
end

push!(
    _SCENARIOS,
    (
        "Window sums over gapped and overlapping windows", _window_spans,
        () -> vec(LOGR),
    ),
)

@doc raw"""
    supports(features...)

Whether the loaded ComposableRecurrences has every feature in `features`: a
name it defines, or a key of `_PROBES` whose probe passes.

The benchmark history workflow runs this registry, as on `main`, against the
last few tagged releases.
A scenario that needs a feature newer than the oldest of those lists it in
`_REQUIRES`, and is left out where the loaded version lacks it.
"""
supports(features::Symbol...) = all(_supports, features)
# Names of the local derivative before the pure step, which scenarios of
# that time still list: the pure step covers what each stood for.
const _BEFORE_PURE_STEP = (
    :_local_pressure!, :_read_pullback, :_block_local_back, :_reads_fewer,
    :_StepDuals, :_local_pullback, :_scalar_pullback, :_value_pullback,
    :_jacobian_pullback, :_local_step!, :_step_duals, :_local_form_pullback,
    :_init_jacobian, :_check_rebuild, :_rebuild_scalar, :_param_tuple,
    :_EntryParam, :_check_now, :_init_strata_back!,
)
function _supports(feature::Symbol)
    PURE_STEP && feature in _BEFORE_PURE_STEP && return true
    haskey(_PROBES, feature) && return _PROBES[feature]()
    return isdefined(ComposableRecurrences, feature)
end

# Features that came without a name of their own, found by trying them.
# `Primary` predates its use in a Recurrence, which older releases reject
# at construction.
function _accepts(build)
    try
        build()
    catch
        return false
    end
    return true
end
const _PROBES = Dict{Symbol, Function}(
    # `window_sums` over windows given by their first and last times.
    :window_spans => () -> _accepts(
        () -> ComposableRecurrences.window_sums([1.0, 2.0], [1], [2])
    ),
    # A `Recurrence` kernel with a weight on lag 0.
    :same_day => () -> _accepts(() -> Recurrence([0.5]; same_day = 0.1)),
    # The same with a coupling and modifiers.
    :same_day_parts => () -> _accepts(
        () -> Recurrence([0.5]; same_day = 0.1, coupling = ones(2, 2))
    ),
    :primary_recurrence => () -> _accepts(
        () -> Recurrence(
            TimeVarying(ones(1, 2), ComposableRecurrences.Primary())
        )
    ),
    :removals => () -> _accepts(
        () -> ComposableRecurrences.Depletion(
            1.0, ComposableRecurrences.Hazard(),
            ComposableRecurrences.Flow(
                :S => 0, 1.0; form = ComposableRecurrences.Truncate()
            )
        )
    ),
    # A `Depletion` whose draw fills a pool up to a capacity.
    :pool_fill => () -> _accepts(
        () -> ComposableRecurrences.Depletion(
            1.0, ComposableRecurrences.Truncate(; into = :O); pools = (:O,)
        )
    ),
    # A `Depletion` built from its pieces, two draws among them.
    :depletion_pieces => () -> _accepts(
        () -> ComposableRecurrences.Depletion(
            1.0, ComposableRecurrences.Hazard(), ComposableRecurrences.Floor()
        )
    ),
    # A history of one value for each stratum, `PerStratum(x)`.
    :strata_history => () -> _accepts(
        () -> Recurrence([0.5])(
            ones(2, 2); history = PerStratum([1.0, 2.0])
        )
    ),
    # An `Allocate` group with no strata.
    :allocate_empty_group => () -> _accepts(
        () -> ComposableRecurrences.Allocate([1:1, 2:1], PerStratum([1.0, 1.0]))
    ),
    # A `Depletion` holding its pools' names and starting values together.
    :depletion_pools => () -> _accepts(
        () -> ComposableRecurrences.Depletion(1.0; pools = (S = 1.0,))
    ),
    # A chain of delays as one delay.
    :chained_delays => () -> _accepts(
        () -> Convolution(([1.0], [1.0]); lags = 1)
    ),
    # A `Convolution` of a `Lags` kernel.
    :conv_lags => () -> _accepts(
        () -> Convolution(ComposableRecurrences.Lags([0, 1], [1.0, 1.0]))
    ),
    # A `Lags` kernel with no lags.
    :empty_lags => () -> _accepts(
        () -> ComposableRecurrences.Lags(Int[], Float64[])
    ),
    # Local derivatives whose dual numbers compare by value.
    :local_ties => function ()
        isdefined(ComposableRecurrences, :_LocalTag) && return true
        ext = Base.get_extension(
            ComposableRecurrences, :ComposableRecurrencesForwardDiffExt
        )
        return ext !== nothing && isdefined(ext, :_LocalTag)
    end,
    # A call resumed from a returned state.
    :resume_state => () -> _accepts(
        function ()
            r = Recurrence([0.5])
            _, st = returning_state(r, ones(2); history = [1.0], stop = 1)
            return resumed(r, ones(2); state = st)
        end
    ),
    # A number as the history of one lag of one stratum.
    :number_history => () -> _accepts(
        () -> Recurrence([0.5])(ones(2); history = 1.0)
    ),
    # The terms of a kernel computed from coefficients.
    :computed_terms => () -> _accepts(
        () -> ComposableRecurrences.contributions(
            Convolution(
                TimeVarying(
                    1 - ComposableRecurrences.Survival([0.5, 0.5]),
                    ComposableRecurrences.Primary()
                )
            ), ones(2)
        )
    ),
    # The entries of a table cut at a report day.
    :table_terms => () -> _accepts(
        () -> ComposableRecurrences.contributions(ones(1, 2); stop = 1)
    ),
    # A lag map over a kernel's weights held as a table.
    :table_lag_map => () -> _accepts(
        () -> ComposableRecurrences.Increments(
            TimeVarying(ones(2, 2), ComposableRecurrences.Primary())
        )
    ),
    # A user modifier's own trace, as a pure `trace` or written in place.
    :modifier_traces => () -> MODIFIER_TRACES,
    :pure_trace => () -> PURE_TRACE,
    # Delays on lags of a width other than one unit.
    :delay_width => () -> _accepts(
        () -> Convolution(Poisson(1.0); lags = 2, width = 2)
    ),
)

# The features each scenario needs beyond the first release, by scenario
# name. A scenario not listed needs none. Add an entry with each scenario
# that uses a new feature, named by a public or internal name that came
# with it, e.g. `"..." => (:Transform,)`.
const _REQUIRES = Dict{String, Tuple{Vararg{Symbol}}}(
    "Incidence variance from an offspring variance" => (:second_moment,),
    "Growth rate from a reproduction number" => (:growth,),
    "Growth rate from a kernel built an entry at a time" => (:growth,),
    "Growth rate of one stratum" => (:growth,),
    "Growth rate of strata with a factor each" => (:_series_coupling,),
    "Growth rate of strata with a kernel each and one gain" =>
        (:_series_coupling,),
    "Growth rate and profile of strata that mix" => (:growth,),
    "Growth rate at a very small reproduction number" => (:_overflows,),
    "Growth rate of strata that mix at a very small reproduction number" =>
        (:_scaled_sums,),
    "Growth rate of strata that mix with a kernel each at a very small " *
        "reproduction number" => (:_scaled_sums,),
    "Growth rate of strata that mix with a kernel over time at a very " *
        "small reproduction number" => (:_scaled_sums,),
    "Growth rate of each stratum at a very small reproduction number" =>
        (:_scaled_sums,),
    "Growth rate of each stratum with a kernel over time at a very small " *
        "reproduction number" => (:_scaled_sums,),
    (name => (:_scale_step,) for name in GROWTH_FORMS)...,
    "Convolution lag contributions by input time" => (:_term_column,),
    "Recurrence reversed in time, with a coupling over time and depletion" =>
        (:_Reversed,),
    "Recurrence reversed in time, then a transposed convolution" =>
        (:_Reversed,),
    "Recurrence grouped totals (Allocate)" => (:Allocate,),
    "Recurrence gain and add as parameters (Allocate)" => (:_ParamInput,),
    "Recurrence gain and add as parameters over a transpose" => (:_ParamInput,),
    "Recurrence renewal with its gain as a parameter" => (:_ParamInput,),
    "Recurrence one-lag scan with its gain as a parameter" => (:_ParamInput,),
    "Recurrence one-lag scan with a number as its history" =>
        (:number_history,),
    "Convolution with a number as its history" => (:number_history,),
    "Convolution transpose of normalised increments of a table" =>
        (:table_lag_map,),
    "Convolution increments of a table per stratum" => (:table_lag_map,),
    "Recurrence gain per stratum and add read per group (Gather)" => (:Gather,),
    "Recurrence with a weight on lag 0" => (:same_day,),
    "Recurrence with a weight on lag 0 and constant imports" => (:same_day,),
    "Recurrence with a weight on lag 0 for each stratum and constant imports" =>
        (:same_day,),
    "Recurrence with a weight on lag 0 by stratum and time" => (:same_day,),
    "Recurrence with a weight on lag 0 and a pool" => (:same_day_parts,),
    "Recurrence with a weight on lag 0, a coupling and a pool" =>
        (:same_day_parts,),
    "Recurrence noise on the solved value of a step" => (:aftersolve,),
    "Recurrence noise on a solved value between two pools" => (:aftersolve,),
    "Recurrence delays of each pair with their lag 0" => (:same_day_parts,),
    "Recurrence delays of each route with their lag 0" => (:same_day_parts,),
    "Recurrence delays of routes with a user's coupling and their lag 0" =>
        (:same_day_parts,),
    "Recurrence kernel with strata that move (Moving)" => (:Moving,),
    "Convolution kernel with strata that move (Moving)" => (:Moving,),
    "Recurrence kernel on a few lags (Lags)" => (:Lags,),
    "Convolution on a few lags (Lags)" => (:Lags, :conv_lags),
    "Recurrence with no lags, an add input and a depletion (Lags)" =>
        (:Lags, :empty_lags),
    "Recurrence per-stratum kernel on a few lags with a coupling (Lags)" =>
        (:Lags,),
    "Recurrence time-varying kernel on a few lags with a coupling (Lags)" =>
        (:Lags,),
    "Recurrence Primary kernel on a few lags per stratum (Lags)" => (:Lags,),
    "Recurrence time-varying pairwise kernel on a few lags (Lags)" =>
        (:Lags,),
    "Recurrence routes on a few lags (Lags)" => (:Lags,),
    "Convolution kernel on a few lags and its transpose (Lags)" => (:Lags,),
    "Recurrence with a value for each stratum as its history" =>
        (:strata_history,),
    "Convolution with a value for each stratum as its history" =>
        (:strata_history,),
    "Recurrence grouped totals with imports and a spill (Allocate)" =>
        (:_AllocateImports,),
    "Recurrence grouped totals with time-varying imports (Allocate)" =>
        (:_AllocateImports,),
    "Recurrence grouped totals with empty groups (Allocate)" =>
        (:Allocate, :allocate_empty_group),
    "Recurrence grouped totals with empty groups and imports (Allocate)" =>
        (:_AllocateImports, :allocate_empty_group),
    "Recurrence dense coupling, Redistribute and imports as Matrix" =>
        (:_AllocateImports,),
    "Recurrence Redistribute of a time-varying movement" => (
        :_kernel_movement,
    ),
    "Recurrence Redistribute with a leak" => (:_kernel_movement,),
    "Recurrence Redistribute, Transform(+) and Transform(clamp)" => (
        :_kernel_movement,
    ),
    # A movement read from a parameter at each step came with `_intensity`.
    "Recurrence Redistribute of a movement read from recent outputs" =>
        (:_kernel_movement, :_intensity, :Recent),
    "Recurrence capacity, beds with overflow" => (:pool_fill,),
    "Recurrence capacity, weekly budget with a queue" => (:pool_fill,),
    "Recurrence trace of the importation (Redistribute)" => (:Trace,),
    "Recurrence trace through a sparse coupling" => (:Trace,),
    "Recurrence trace of a protected pool" => (:Trace, :depletion_pools),
    # A user modifier's own trace.
    "Recurrence trace of pointwise modifiers" => (:modifier_traces,),
    # User modifiers' traces on groups and over the whole step, with their
    # own pullbacks, as `blocks` declares the groups.
    "Recurrence default traces of user modifiers" =>
        (:modifier_traces, :blocks, :depletion_pools),
    "Recurrence user traces on groups and over the whole step" =>
        (:modifier_traces, :blocks),
    # A user's step with its own `trace`, a pure function.
    "Recurrence user copy of the hazard depletion" => (:pure_trace,),
    "Recurrence trace of a ward's flows" => (:Trace, :depletion_pools),
    "Recurrence trace of a weekly budget with a queue" => (:Trace, :pool_fill),
    "Recurrence capacity, dropped overflow after a truncated draw" => (
        :pool_fill,
    ),
    "Recurrence depletion with truncated draws" => (:Truncate,),
    "Recurrence depletion with smoothly truncated draws" => (:_SoftTruncate,),
    "Recurrence vaccination into a protected pool" => (:depletion_pools,),
    "Recurrence ward with competing flows (Depletion without a draw)" => (
        :depletion_pools,
    ),
    "Recurrence ward with competing flows, from the parameters as given" =>
        (:depletion_pools,),
    "Recurrence waning protection (Depletion flows)" => (:depletion_pools,),
    "Recurrence discharges split between two pools (Split flow)" => (:Split,),
    "Recurrence protected pool in Float32" => (:depletion_pools,),
    "Recurrence pool with twelve flows (over 32 leaves)" => (:depletion_pools,),
    "Recurrence two draws on one pool with a flow between" => (
        :depletion_pieces,
    ),
    "Recurrence empty pool with a differentiated heterogeneity" => (:removals,),
    "Recurrence Transform with per-stratum parameters" => (:Transform,),
    "Recurrence Derived modifier parameters" => (:Derived,),
    "Recurrence routes, dense and sparse" => (:_Routes,),
    "Recurrence routes folded on scaled identities" => (:_Routes,),
    "Recurrence with a buffer deeper than the kernel" => (:depth,),
    "Recurrence feedback from recent outputs" => (:Recent,),
    "Recurrence bed cap with a stay that is not geometric" => (
        :Recent, :Transform,
    ),
    "Recurrence removals from recent outputs" => (:Recent,),
    "Recurrence routes in a buffer deeper than the kernels" => (
        :_Routes, :depth,
    ),
    # The coupling on `Recent` came after `Recent`.
    "Recurrence feedback from recent outputs across strata" => (
        :Recent, :_reads_across,
    ),
    # A population that varies over time came with `_population`.
    "Recurrence population varying over time with births" => (:_population,),
    "Recurrence Primary time-varying kernel" => (:primary_recurrence,),
    # Kernels as vectors of columns came with `_Ragged`.
    "Convolution ragged kernel truncated at the horizon" => (:_Ragged,),
    "Recurrence ragged Primary kernel" => (:_Ragged,),
    # Columns held as given came after the stacked form.
    "Convolution ragged kernel of views into the parameters" => (:_Columns,),
    # Gain and add on a convolution came with `contributions`.
    "Convolution with gain and add" => (:contributions,),
    "Convolution lag contributions" => (:contributions,),
    # Its twin wraps the table's convolution through `_table_contributions`.
    "Convolution lag contributions of a table cut at a report day" =>
        (:table_terms, :_table_contributions),
    # A series shorter than the call came with `_summed_inputs`.
    "Convolution of a series that ends before the outputs" => (
        :_summed_inputs,
    ),
    "Convolution of a short series with gain, add and history" =>
        (:_summed_inputs,),
    "Convolution long kernel by the transform" => (:FFTMethod,),
    "Convolution wide-range series by the transform" => (:FFTMethod,),
    "Convolution epidemic curve by the transform" => (:FFTMethod,),
    "Recurrence seeded on a growth path" => (:exponential_history,),
    "Recurrence seeded at the growth rate of its gain" => (:_last_values,),
    # Coefficients from change points came with `_Piecewise`.
    "Recurrence kernel from change points" => (:_Piecewise,),
    "Recurrence Primary per-stratum kernel from change points" => (
        :_Piecewise,
    ),
    "Convolution kernel from change points with history" => (:_Piecewise,),
    "Convolution Primary kernel from change points" => (:_Piecewise,),
    "Recurrence coupling from change points" => (:_Piecewise,),
    "Recurrence parameters from change points" => (:_Piecewise,),
    "Convolution kernel from a hazard and a survival" => (:Survival,),
    # Change points in a computed kernel came with `_densified`.
    "Convolution kernel from a held hazard given by change points" =>
        (:Survival, :_densified),
    "Recurrence kernel shortened by a survival on change points" =>
        (:Survival, :_densified),
    # One series per stratum came with `_StackRows`.
    "Convolution of one series per stratum as a tuple" => (:_StackRows,),
    "Kernel weights of a survival against a delay and calendar hazard" =>
        (:Survival, :_KernelWeights),
    "Convolution lag contributions of a kernel from a calendar hazard" =>
        (:Survival, :computed_terms),
    "Recurrence kernel shortened by a survival" => (:Survival,),
    "Convolution at a few times of a long series" => (:_SPARSE,),
    "Convolution at shared times of each series" => (:_SPARSE,),
    "Convolution at times of each stratum" => (:_SPARSE,),
    "Convolution at a few times of each stratum of long series" => (:_SPARSE,),
    "Recurrence at chosen times" => (:_at_run,),
    "Window sums of each series, either way round" => (:window_sums,),
    "Window sums of a constant series times a parameter" => (:window_sums,),
    "Window sums over gapped and overlapping windows" => (:window_spans,),
)

# A `NoAdjoint` twin compares the analytic adjoint with plain AD of the same
# call. Releases before the adjoint (`uses_adjoint`) have no rule to compare,
# and some calls fail under their `NoAdjoint`, so the twins are left out.
const _TWIN_REQUIRES = (:uses_adjoint,)

# A user coupling and a user modifier with array parameters, neither with a
# `pullback!`: the rule differentiates each step locally.
"A share `a` of every other stratum's pressure goes to the first."
struct ShareFirst{A}
    a::A
end
@in_place function ComposableRecurrences.forward!(
        C::ShareFirst, ::ComposableRecurrences.Pressure, q, p, t
    )
    tot = sum(view(p, 2:length(p)))
    q[1] = p[1] + C.a * tot
    for k in 2:length(p)
        q[k] = (1 - C.a) * p[k]
    end
    return nothing
end

@doc raw"""
A pool per stratum that starts at `N` and caps each value at what is left
of it, without a `pullback!` for its `Init` or its step.
"""
struct Pool{N}
    N::N
end
@pointwise Pool
if PURE_STEP
    ComposableRecurrences.init(::Pool, θ, history) = θ.N
    function ComposableRecurrences.step(::Pool, θ, v, s)
        x = min(v, s)
        return x, s - x
    end
elseif IN_PLACE
    function ComposableRecurrences.forward!(
            m::Pool, ::ComposableRecurrences.Init, s, history
        )
        for k in eachindex(s)
            s[k] = ComposableRecurrences.param(m.N, k, 1)
        end
        return nothing
    end
    function ComposableRecurrences.forward!(
            m::Pool, ::ComposableRecurrences.Step, v, s, t
        )
        for k in eachindex(v, s)
            x = min(v[k], s[k])
            v[k], s[k] = x, s[k] - x
        end
        return nothing
    end
end

"Saturation at a per-stratum `κ`, scaled by a time-varying `β`."
struct StrataCap{K, B}
    κ::K
    β::B
end
@pointwise StrataCap
if PURE_STEP
    function ComposableRecurrences.step(::StrataCap, θ, v, s)
        return θ.β * v * θ.κ / (θ.κ + v), s
    end
    ComposableRecurrences.init(::StrataCap, θ, history) = 0
elseif IN_PLACE
    function ComposableRecurrences.forward!(
            m::StrataCap, ::ComposableRecurrences.Step, v, s, t
        )
        for k in eachindex(v, s)
            κ = ComposableRecurrences.param(m.κ, k, t)
            v[k] = ComposableRecurrences.param(m.β, k, t) * v[k] * κ / (
                κ + v[k]
            )
        end
        return nothing
    end
else
    function ComposableRecurrences.forward(
            m::StrataCap, ::ComposableRecurrences.Step, v, s, t, k
        )
        κ = ComposableRecurrences.param(m.κ, k, t)
        return ComposableRecurrences.param(m.β, k, t) * v * κ / (κ + v), s
    end
end

function _user_coupling(w, θ)
    logh, logR, a = _unpack(θ, (S, L), (S, T), (1,))
    r = Recurrence(G0; coupling = ShareFirst(only(a)))
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

function _strata_modifier(w, θ)
    logh, logR, logκ, β = _unpack(θ, (S, L), (S, T), (S,), (T,))
    m = StrataCap(PerStratum(exp.(logκ)), TimeVarying(β))
    r = Recurrence(G0; coupling = K0, modifiers = (m,))
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

# A pointwise modifier with its own `Init` and no `pullback!`: the `Init`
# derivative is taken stratum by stratum. A stratum whose pool runs out
# gives zeros, so the loss takes `log1p`.
function _pool_init(w, θ)
    logh, logR, logN = _unpack(θ, (S, L), (S, T), (S,))
    r = Recurrence(
        G0; coupling = K0, modifiers = (Pool(PerStratum(exp.(logN))),)
    )
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log1p.(y))
end

# A blockwise modifier without a `pullback!`, with a per-stratum parameter
# read through `param` at its group: the local derivative seeds one group's
# value, state and parameter entry at a time.
function _block_modifier(w, θ)
    logh, logR, a = _unpack(θ, (S, L), (S, T), (S,))
    r = Recurrence(G0; coupling = K0, modifiers = (AddMean(PerStratum(a)),))
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

# The same coupling across 30 strata: its local derivative takes two passes
# of dual numbers, a rule on Mooncake and plain AD on Enzyme.
const SW = 30
const WSW = [cos(0.3 * a + 0.1 * t) for a in 1:SW, t in 1:T]
function _user_coupling_wide(w, θ)
    logh, logR, a = _unpack(θ, (SW, L), (SW, T), (1,))
    r = Recurrence(G0; coupling = ShareFirst(only(a)))
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WSW .* log.(y))
end

# A modifier that indexes a vector field by time and a coupling that holds
# a matrix, neither with a `pullback!`: the local derivative seeds the
# entries a step reads, or every entry of the coupling's arrays.
@doc raw"""
A scale `a[t]` on the new value, read by time: a `TimeVarying` parameter
with the pure step, a vector indexed by the step otherwise.
"""
struct ByTime{A}
    a::A
end
@pointwise ByTime
if PURE_STEP
    ComposableRecurrences.step(::ByTime, θ, v, s) = (θ.a * v, s)
    ComposableRecurrences.init(::ByTime, θ, history) = 0
elseif IN_PLACE
    function ComposableRecurrences.forward!(
            m::ByTime, ::ComposableRecurrences.Step, v, s, t
        )
        for k in eachindex(v, s)
            v[k] = m.a[t] * v[k]
        end
        return nothing
    end
else
    function ComposableRecurrences.forward(
            m::ByTime, ::ComposableRecurrences.Step, v, s, t, k
        )
        return m.a[t] * v, s
    end
end

"Pressure `K * p`, scaled by `β` per stratum."
struct MatrixMix{M, B}
    K::M
    β::B
end
@in_place function ComposableRecurrences.forward!(
        C::MatrixMix, ::ComposableRecurrences.Pressure, q, p, t
    )
    q .= C.β .* (C.K * p)
    return nothing
end

function _modifier_by_time(w, θ)
    logh, logR, a = _unpack(θ, (S, L), (S, T), (T,))
    m = ByTime(PURE_STEP ? TimeVarying(a) : a)
    r = Recurrence(G0; coupling = K0, modifiers = (m,))
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

# A coupling and a modifier without a pullback, in an operator built before
# the local step's check could run (as before `ForwardDiff` loads): the
# call checks its parts on their primal values, inside the backend's trace.
function _unchecked_parts(w, θ)
    logh, logR, a, logκ, β = _unpack(θ, (S, L), (S, T), (1,), (S,), (T,))
    m = StrataCap(PerStratum(exp.(logκ)), TimeVarying(β))
    r0 = Recurrence(G0; coupling = ShareFirst(only(a)), modifiers = (m,))
    r = PURE_STEP ? r0 : Recurrence(
            ComposableRecurrences._Checked(),
            r0.kernel,
            r0.coupling,
            r0.modifiers,
            nothing
        )
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

# Whole-step modifiers without a pullback: the local derivative seeds the
# step's values, its state and its parameters.
"A share `b` of the values mixed evenly over the strata, and the mixed " *
    "values' decaying total, at rate `a`, kept as the state."
struct ZoneMix{B, A}
    b::B
    a::A
end
@in_place function ComposableRecurrences.forward!(
        m::ZoneMix, ::ComposableRecurrences.Step, v, s, t
    )
    mean = sum(v) / length(v)
    for k in eachindex(v, s)
        v[k] = (1 - m.b) * v[k] + m.b * mean
        s[k] = m.a * s[k] + v[k]
    end
    return nothing
end
"A per-stratum scale held as a vector, applied to every stratum at once."
struct StrataScale{A}
    a::A
end
@in_place function ComposableRecurrences.forward!(
        m::StrataScale, ::ComposableRecurrences.Step, v, s, t
    )
    v .*= m.a
    return nothing
end

@doc raw"""
The values rescaled so that they sum to `total[t]`, with `total` held as a
vector over time and indexed by the step.
"""
struct Renorm{A}
    total::A
end
@in_place function ComposableRecurrences.forward!(
        m::Renorm, ::ComposableRecurrences.Step, v, s, t
    )
    v .*= m.total[t] / sum(v)
    return nothing
end

function _whole_step_scalars(w, θ)
    logh, logR, p = _unpack(θ, (S, L), (S, T), (2,))
    r = Recurrence(G0; coupling = K0, modifiers = (ZoneMix(p[1], p[2]),))
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end
function _whole_step_array(w, θ)
    logh, logR, a = _unpack(θ, (S, L), (S, T), (S,))
    r = Recurrence(G0; modifiers = (StrataScale(a), ZoneMix(0.2, 0.5)))
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

# A whole-step modifier without a `pullback!` that reads one entry of a
# vector over time each step: the local derivative seeds that entry rather
# than all of them.
function _whole_step_reads(w, θ)
    logh, logR, logtot = _unpack(θ, (S, L), (S, T), (T,))
    r = Recurrence(G0; coupling = K0, modifiers = (Renorm(exp.(logtot)),))
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

# The coupling as one of two routes, the other a dense matrix with its
# own pullback: the rule differentiates the route coupling locally.
function _user_coupling_routes(w, θ)
    logh, logR, a, K, g = _unpack(θ, (S, L), (S, T), (1,), (S, S), (2,))
    r = Recurrence(Pairwise(ShareFirst(only(a)) => G0, K => g))
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

function _user_coupling_matrix(w, θ)
    logh, logR, K, β = _unpack(θ, (S, L), (S, T), (S, S), (S,))
    r = Recurrence(G0; coupling = MatrixMix(K, β))
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

# The same modifier with its scale from change points: the local derivative
# reads one entry of it per step.
function _strata_modifier_piecewise(w, θ)
    logh, logR, logκ, β = _unpack(θ, (S, L), (S, T), (S,), (2,))
    m = StrataCap(PerStratum(exp.(logκ)), TimeVarying([1 => β[1], 6 => β[2]]))
    r = Recurrence(G0; coupling = K0, modifiers = (m,))
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

# A whole-step modifier without a pullback that branches where a value is
# zero, run from an empty history, so the first step's values sit at the
# tie. The local derivative must take the branch the step takes: the other
# divides zero by zero.
# Without `_reads_fewer` its 61 parameters send the call to plain AD
# (`backend_plain_scenarios`); the five-step balance below keeps the local
# step at the tie there too.
"A bed occupancy balance over four pools, each field typed."
struct OccupancyBalance{A, B, D, R, O, K, H}
    A_bvd::A
    A_bg::B
    deaths::D
    recover::R
    ruleout::O
    κ::K
    conf_hazard::H
end
@in_place function ComposableRecurrences.forward!(
        m::OccupancyBalance, ::ComposableRecurrences.Step, v, s, t
    )
    z = zero(eltype(v))
    ε = eps(eltype(v))
    Obvd, Obg, Oconf, Osusp = v
    bvd_out = m.deaths[t] + m.recover[t]
    ab = m.κ * Osusp
    unconf = max(Obvd - Oconf, z)
    denom = max(Osusp, ε)
    Obvd_t = max(Obvd + m.A_bvd[t] - bvd_out - ab * (unconf / denom), z)
    Obg_t = max(Obg + m.A_bg[t] - m.ruleout[t] - ab * (Obg / denom), z)
    share = Obvd > z ? Oconf / Obvd : z
    x_conf = Oconf + m.conf_hazard[t] * unconf - bvd_out * share
    Oconf_t = clamp(x_conf, z, Obvd_t)
    v .= (Obvd_t, Obg_t, Oconf_t, max(Obvd_t + Obg_t - Oconf_t, z))
    return nothing
end
const TO = 10
const A_BVD = [3.0, 4.0, 5.0, 2.0, 1.0, 0.0, 2.0, 3.0, 1.0, 0.0]
const A_BG = [1.0, 2.0, 2.0, 1.0, 1.0, 1.0, 0.0, 1.0, 2.0, 1.0]
const DEATHS = fill(0.3, TO)
const RECOVER = [0.2, 0.4, 0.6, 0.8, 1.0, 1.2, 1.0, 0.8, 0.6, 0.4]
const RULEOUT = fill(0.8, TO)
const CONF_HAZARD = [0.2, 0.3, 0.4, 0.5, 0.5, 0.5, 0.4, 0.4, 0.3, 0.3]
const WO = collect(range(0.5, 2.0; length = TO))
# The parameters are offsets from `OCC0`, so the scenario starts at zero:
# compiled ReverseDiff tapes keep the branches taken where they are
# recorded, which the harness does at zero parameters. Its first step's
# values tie where the balance branches, so it stays out of the rule
# testers' list: finite differences there step onto either branch.
const OCC0 = _flat(A_BVD, [0.1], CONF_HAZARD)
function _occupancy(w, θ)
    A_bvd, κ, conf_hazard = _unpack(OCC0 .+ θ, (TO,), (1,), (TO,))
    m = OccupancyBalance(
        A_bvd, A_BG, DEATHS, RECOVER, RULEOUT, only(κ), conf_hazard
    )
    r = Recurrence([1.0]; modifiers = (m,))
    Y = w(r)(; history = zeros(4, 1), stop = TO)
    return sum(WO .* (view(Y, 1, :) .+ view(Y, 2, :) .+ view(Y, 3, :)))
end

# The same balance over its first five steps: without `_reads_fewer`, its
# local derivative seeds every array entry, 39 inputs, within two passes of
# dual numbers, so on Mooncake the call takes the rule and the local step
# meets the tie end to end.
const TS = 5
const OCC0_SHORT = _flat(A_BVD[1:TS], [0.1], CONF_HAZARD[1:TS])
const A_BG_SHORT, DEATHS_SHORT, RECOVER_SHORT, RULEOUT_SHORT, WO_SHORT =
    A_BG[1:TS], DEATHS[1:TS], RECOVER[1:TS], RULEOUT[1:TS], WO[1:TS]
function _occupancy_short(w, θ)
    A_bvd, κ, conf_hazard = _unpack(OCC0_SHORT .+ θ, (TS,), (1,), (TS,))
    m = OccupancyBalance(
        A_bvd, A_BG_SHORT, DEATHS_SHORT, RECOVER_SHORT, RULEOUT_SHORT,
        only(κ), conf_hazard
    )
    r = Recurrence([1.0]; modifiers = (m,))
    Y = w(r)(; history = zeros(4, 1), stop = TS)
    return sum(WO_SHORT .* (view(Y, 1, :) .+ view(Y, 2, :) .+ view(Y, 3, :)))
end

push!(
    _SCENARIOS,
    (
        "Recurrence user coupling without a pullback", _user_coupling,
        () -> _flat(zeros(S, L), LOGR, [0.3]),
    ),
    (
        "Recurrence per-stratum modifier without a pullback", _strata_modifier,
        () -> _flat(
            zeros(S, L), LOGR, [log(2.0), log(3.0), log(4.0)], 1 .+ 0.2 .* W1
        ),
    ),
    (
        "Recurrence pointwise modifier with an Init without a pullback",
        _pool_init,
        () -> _flat(zeros(S, L), LOGR, [log(4.0), log(6.0), log(9.0)]),
    ),
    (
        "Recurrence blockwise modifier without a pullback", _block_modifier,
        () -> _flat(zeros(S, L), LOGR, [0.05, 0.1, 0.2]),
    ),
    (
        "Recurrence user coupling across 30 strata", _user_coupling_wide,
        () -> _flat(
            zeros(SW, L), [0.1 * sin(a + t) for a in 1:SW, t in 1:T], [0.3]
        ),
    ),
    (
        "Recurrence modifier without a pullback, parameter from change points",
        _strata_modifier_piecewise,
        () -> _flat(
            zeros(S, L), LOGR, [log(2.0), log(3.0), log(4.0)], [1.2, 0.8]
        ),
    ),
    (
        "Recurrence modifier with a vector field read by time",
        _modifier_by_time,
        () -> _flat(zeros(S, L), LOGR, 1 .+ 0.2 .* W1),
    ),
    (
        "Recurrence routes with a user coupling without a pullback",
        _user_coupling_routes,
        () -> _flat(zeros(S, L), LOGR, [0.3], 0.5 .* K0, [0.2, 0.1]),
    ),
    (
        "Recurrence user coupling holding a matrix", _user_coupling_matrix,
        () -> _flat(zeros(S, L), LOGR, K0, [0.9, 1.0, 1.1]),
    ),
    (
        "Recurrence whole-step modifier without a pullback",
        _whole_step_scalars,
        () -> _flat(zeros(S, L), LOGR, [0.3, 0.5]),
    ),
    (
        "Recurrence whole-step modifier holding a vector", _whole_step_array,
        () -> _flat(zeros(S, L), LOGR, [0.9, 1.0, 1.1]),
    ),
    (
        "Recurrence whole-step modifier reading a vector by time",
        _whole_step_reads,
        () -> _flat(zeros(S, L), LOGR, [log(3.0) + 0.1 * sin(t) for t in 1:T]),
    ),
    (
        "Recurrence checked at the call", _unchecked_parts,
        () -> _flat(
            zeros(S, L),
            LOGR,
            [0.3],
            [log(2.0), log(3.0), log(4.0)],
            1 .+ 0.2 .* W1
        ),
    ),
    (
        "Recurrence whole-step modifier branching at a tie (occupancy)",
        _occupancy, () -> zero(OCC0),
    ),
    (
        "Recurrence whole-step modifier branching at a tie over five steps " *
            "(occupancy)",
        _occupancy_short, () -> zero(OCC0_SHORT),
    ),
)
# User couplings and a whole-step modifier declared linear, none with a
# `pullback!`: each call runs the matrix `forward!` gives on the basis
# vectors, and the outer AD differentiates those calls.
"Pressure `K * p`, written entry by entry."
struct DenseLinear{M}
    K::M
end
@in_place function ComposableRecurrences.forward!(
        C::DenseLinear, ::ComposableRecurrences.Pressure, q, p, t
    )
    for a in eachindex(q)
        acc = zero(eltype(q))
        for b in eachindex(p)
            acc += C.K[a, b] * p[b]
        end
        q[a] = acc
    end
    return nothing
end
"Pressure `p + u (w ⋅ p)`."
struct RankOneLinear{U}
    u::U
    w::U
end
@in_place function ComposableRecurrences.forward!(
        C::RankOneLinear, ::ComposableRecurrences.Pressure, q, p, t
    )
    c = sum(C.w .* p)
    q .= p .+ C.u .* c
    return nothing
end
"Pressure `K * p` for a sparse `K`."
struct SparseLinear{M}
    K::M
end
@in_place function ComposableRecurrences.forward!(
        C::SparseLinear, ::ComposableRecurrences.Pressure, q, p, t
    )
    mul!(q, C.K, p)
    return nothing
end
"A share `b` of the values mixed evenly over the strata."
struct EvenMix{B}
    b::B
end
@in_place function ComposableRecurrences.forward!(
        m::EvenMix, ::ComposableRecurrences.Step, v, s, t
    )
    mean = sum(v) / length(v)
    for k in eachindex(v)
        v[k] = (1 - m.b) * v[k] + m.b * mean
    end
    return nothing
end
if isdefined(ComposableRecurrences, :islinear)
    const _LinearTypes = Union{
        DenseLinear, RankOneLinear, SparseLinear, EvenMix,
    }
    ComposableRecurrences.islinear(::_LinearTypes) = true
end

function _linear_dense(w, θ)
    logh, logR, K = _unpack(θ, (S, L), (S, T), (S, S))
    r = Recurrence(G0; coupling = DenseLinear(K))
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end
function _linear_rank_one(w, θ)
    logh, logR, u, v = _unpack(θ, (S, L), (S, T), (S,), (S,))
    r = Recurrence(G0; coupling = RankOneLinear(u, v))
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end
# The sparsity of `K0` with a second entry in each column.
const SPARSE_LINEAR = sparse(
    [1, 2, 3, 2, 3, 1], [1, 2, 3, 1, 2, 3], ones(6), S, S
)
function _linear_sparse(w, θ)
    logh, logR, nz = _unpack(θ, (S, L), (S, T), (6,))
    K = SparseMatrixCSC(
        S, S, SPARSE_LINEAR.colptr, SPARSE_LINEAR.rowval, collect(nz)
    )
    r = Recurrence(G0; coupling = SparseLinear(K))
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end
function _linear_step(w, θ)
    logh, logR, b = _unpack(θ, (S, L), (S, T), (1,))
    r = Recurrence(G0; coupling = K0, modifiers = (EvenMix(only(b)),))
    y = w(r)(exp.(logR); history = exp.(logh))
    return sum(WS .* log.(y))
end

push!(
    _SCENARIOS,
    (
        "Recurrence user coupling declared linear", _linear_dense,
        () -> _flat(zeros(S, L), LOGR, K0),
    ),
    (
        "Recurrence rank-one user coupling declared linear", _linear_rank_one,
        () -> _flat(zeros(S, L), LOGR, [0.1, 0.2, 0.05], [0.3, 0.1, 0.2]),
    ),
    (
        "Recurrence sparse user coupling declared linear", _linear_sparse,
        () -> _flat(zeros(S, L), LOGR, [0.8, 0.15, 0.85, 0.1, 0.9, 0.05]),
    ),
    (
        "Recurrence whole-step modifier declared linear", _linear_step,
        () -> _flat(zeros(S, L), LOGR, [0.3]),
    ),
)
for name in (
        "Recurrence user coupling declared linear",
        "Recurrence rank-one user coupling declared linear",
        "Recurrence sparse user coupling declared linear",
        "Recurrence whole-step modifier declared linear",
    )
    _REQUIRES[name] = (:islinear,)
end

# The local derivatives of a coupling and of array parameters read one
# entry per step came together.
_REQUIRES["Recurrence user coupling without a pullback"] = (:_local_pressure!,)
_REQUIRES["Recurrence user coupling across 30 strata"] = (:_local_pressure!,)
_REQUIRES["Recurrence modifier with Bool and Int fields beside floats"] =
    (:step_pullback,)
_REQUIRES["Recurrence pointwise modifier with an Init without a pullback"] =
    (:_init_strata_back!,)
_REQUIRES["Recurrence per-stratum modifier without a pullback"] = (
    :_EntryParam,
)
_REQUIRES["Recurrence blockwise modifier without a pullback"] = (
    :_block_local_back,
)
# Routes whose couplings have no pullback take the rule wherever routes exist.
_REQUIRES["Recurrence routes with a user coupling without a pullback"] =
    (:_Routes,)
let name = (
        "Recurrence modifier without a pullback, parameter from change points"
    )
    _REQUIRES[name] = (:_Piecewise,)
end
# The local derivatives of a modifier's float-array reads and of a
# coupling's arrays came together.
_REQUIRES["Recurrence modifier with a vector field read by time"] = (
    :_read_pullback,
)
_REQUIRES["Recurrence user coupling holding a matrix"] = (:_read_pullback,)
# An operator built before the local step's check could run came with
# `ForwardDiff` as an extension.
_REQUIRES["Recurrence checked at the call"] = (:_check_now,)
# The local derivative of a whole-step modifier.
_REQUIRES["Recurrence whole-step modifier without a pullback"] = (:_StepDuals,)
_REQUIRES["Recurrence whole-step modifier holding a vector"] = (:_StepDuals,)
_REQUIRES["Recurrence whole-step modifier reading a vector by time"] = (
    :_reads_fewer,
)
# The local derivatives took the step's branch at a tie later.
_REQUIRES["Recurrence whole-step modifier branching at a tie (occupancy)"] =
    (:_StepDuals, :local_ties)
_REQUIRES[
    "Recurrence whole-step modifier branching at a tie over five steps " *
        "(occupancy)",
] =
    (:_StepDuals, :local_ties)
_REQUIRES["Convolution Poisson delay distribution"] = (:delay_masses,)
# The pressure recomputed from given outputs.
# Its twin needs `pressure` to take a `NoAdjoint`, which came with `_Pressure`.
_REQUIRES["Recurrence effective reproduction number from its pressure"] = (
    :pressure, :_Pressure,
)
_REQUIRES["Recurrence effective reproduction number from its trace"] = (
    :_TracedPressure,
)
_REQUIRES["Recurrence pressure from its trace, by coupling and with no input"] =
    (:_TracedPressure,)
_REQUIRES["Recurrence pressure and a named trace read from one record"] =
    (:Resume,)
_REQUIRES["Recurrence negative binomial generation interval per stratum"] = (
    :delay_masses,
)
_REQUIRES[
    "Recurrence negative binomial generation interval per pair of strata",
] = (:delay_masses,)
_REQUIRES["Convolution chain of two delays as masses"] = (:chained_delays,)
_REQUIRES["Convolution Poisson delay distribution on a step of two units"] =
    (:delay_masses, :delay_width)

_REQUIRES["Convolution transpose of a Primary kernel with a tail"] =
    (:_TransposedConvolution,)
_REQUIRES["Convolution transpose of a constant series"] =
    (:_TransposedConvolution,)

_requires(name) = get(_REQUIRES, name, ())

@doc raw"""
    unsupported_scenarios()

The scenario names left out because the loaded ComposableRecurrences lacks a
feature they need. Empty on the current version.
"""
function unsupported_scenarios()
    return [
        prefix * name
            for (prefix, extra) in (("", ()), ("NoAdjoint ", _TWIN_REQUIRES))
            for (name, _, _) in _SCENARIOS
            if !supports(_requires(name)..., extra...)
    ]
end

@doc raw"""
    Dynamic(f)

`f` reached through one dynamic call, so that Enzyme compiles a scenario
once for every operator a test runs.
For the tests only: a benchmark times `f` itself (see `direct_call`).
"""
struct Dynamic{F} <: Function
    f::F
end
(d::Dynamic)(θ) = Base.inferencebarrier(d.f)(θ)

@doc raw"""
    has_barrier(f)

Whether `f` is a `Dynamic` call, or holds one in a function, tuple or
named tuple it holds.
"""
has_barrier(::Dynamic) = true
function has_barrier(f::Function)
    return any(i -> has_barrier(getfield(f, i)), 1:nfields(f))
end
has_barrier(t::Union{Tuple, NamedTuple}) = any(has_barrier, t)
has_barrier(_) = false

@doc raw"""
    direct_call(f)

`f`, for a benchmark to time, or an `ArgumentError` if `has_barrier(f)`:
the dynamic call's run-time lookup, a microsecond or more, would be timed
with it.
"""
function direct_call(f)
    has_barrier(f) && throw(
        ArgumentError(
            "a benchmarked function is reached through a dynamic call: " *
                "take it from `scenarios()` without `dynamic = true`"
        )
    )
    return f
end

const _TWINS = Tuple{String, Any, Any, Bool}[
    (
        prefix * entry[1], Base.Fix1(entry[2], wrap), entry[3],
        eltype(entry[3]()) == Float32,
    )
        for (prefix, wrap, extra) in (
            ("", identity, ()), ("NoAdjoint ", NoAdjoint, _TWIN_REQUIRES),
        )
        for entry in _SCENARIOS
        if supports(_requires(entry[1])..., extra...) &&
        !(prefix == "NoAdjoint " && entry[2] isa OperatorFree)
]

@doc raw"""
    twinless_scenarios()

The names of the scenarios that have no `NoAdjoint` twin, because their
function takes only the parameters and so has no operator to wrap.
"""
twinless_scenarios() = Set(e[1] for e in _SCENARIOS if e[2] isa OperatorFree)

# Each scenario runs once through its call, and a twin once more through
# `NoAdjoint`. Only a reverse-mode backend with its own rule tells the two
# apart: under ForwardDiff and ReverseDiff the dual or tracked fields fail
# `_gate`, and the forward modes have no rule, so both take the same plain
# path there and the twin repeats its scenario.
const _CATEGORIES = (:marginal, :rules)

const _PRECISIONS = (:all, :double, :single)

@doc raw"""
    take_slice(xs, slice)

Every `n`th entry of `xs` from the `k`th, for `slice = (k, n)`; all of `xs`
for `nothing`.
"""
take_slice(xs, ::Nothing) = xs
function take_slice(xs, slice::Tuple{Int, Int})
    k, n = slice
    1 <= k <= n || throw(
        ArgumentError("slice $k of $n: choose a slice from 1 to $n")
    )
    return xs[k:n:end]
end

@doc raw"""
    ad_shard(env = ENV)

The part `(k, n)` of a backend's job that this process runs, from the
`AD_SHARD=k/n` the AD workflow sets on a job split in `n`; `nothing` when
the job is not split. The kit splits only the registry scenarios, so the
package's own items take their part with `take_slice(xs, ad_shard())`.
"""
function ad_shard(env = ENV)
    raw = strip(get(env, "AD_SHARD", ""))
    isempty(raw) && return nothing
    m = match(r"^(\d+)\s*/\s*(\d+)$", raw)
    m === nothing &&
        throw(ArgumentError("AD_SHARD must look like \"k/n\", got \"$raw\""))
    k, n = parse(Int, m[1]), parse(Int, m[2])
    return n == 1 ? nothing : (k, n)
end

# The slices of the reverse-mode gradient items and of the `test_adjoint`
# items, one `@testitem` per slice and backend (see `slice_items`).
const REVERSE_SLICES = 4
const ADJOINT_SLICES = 2

@doc raw"""
    slice_items(file, call)

The slices each backend's items in the test file `file` (in `test/ad`) run,
read from the calls `call("<backend>", ..., k)` in it, as a `Dict` from the
backend's name to its sorted slice numbers.
"""
function slice_items(file, call)
    src = read(joinpath(dirname(@__DIR__), "..", "ad", file), String)
    pattern = Regex(call * raw"""\("([^"]+)"[^\n]*?(\d+)\)\s*$""", "m")
    out = Dict{String, Vector{Int}}()
    for m in eachmatch(pattern, src)
        push!(get!(out, m[1], Int[]), parse(Int, m[2]))
    end
    return Dict(k => sort(v) for (k, v) in out)
end

"Scenario names broken on every backend."
broken_scenario_names() = Dict{String, String}()

@doc raw"""
Per-backend broken scenarios (`Dict{String, Dict{String, String}}`): the
scenarios expected to fail on a backend, by backend name, each with its cause.

`Reactant` lists the scenarios that do not run under Reactant, forward or
reverse, `Reactant forward` those whose traced call does not compile while
its gradient does, and `Reactant reverse` those whose traced call is right
while its gradient is not; `test/reactant/` reads all three.
"""
function backend_broken_scenarios()
    return Dict(
        "Reactant" => _by_name(REACTANT_BROKEN),
        "Reactant forward" => _by_name(REACTANT_BROKEN_FORWARD),
        "Reactant reverse" => _by_name(REACTANT_BROKEN_REVERSE),
    )
end
# The scenarios of a table from cause to names, each with its cause.
function _by_name(causes)
    return Dict{String, String}(
        name => cause for (cause, names) in causes for name in names
    )
end
# Whether this process runs with code coverage, read at each call: a
# precompiled constant would hold the flag of the process that compiled it.
_coverage() = Base.JLOptions().code_coverage != 0

# The scenarios that do not compile under Reactant, forward and reverse, by
# cause (see test/reactant/RESULTS.md). Each fails before any code of the
# package runs, in the scenario's own code, or with the package's own error.
# `test/reactant/` runs the scenarios without their twins, so only the
# scenario names are listed.
const REACTANT_BROKEN = Dict(
    # The modifier is a user's, written with `if` on its values, which a
    # traced comparison cannot drive; written with `ifelse` it traces.
    "a user modifier branches with `if` on a traced value" => [
        "Recurrence whole-step modifier branching at a tie (occupancy)",
        "Recurrence whole-step modifier branching at a tie over five steps " *
            "(occupancy)",
    ],
    # A distribution's constructor takes only real parameters.
    "Distributions from traced parameters" => [
        "Convolution Poisson delay distribution",
        "Convolution Poisson delay distribution on a step of two units",
        "Recurrence negative binomial generation interval per stratum",
        "Recurrence negative binomial generation interval per pair of strata",
        "Recurrence delays of each pair with their lag 0",
        "Recurrence delays of each route with their lag 0",
    ],
)

# The scenarios whose traced call does not compile under Reactant while its
# gradient compiles and is right, by cause.
const REACTANT_BROKEN_FORWARD = Dict{String, Vector{String}}()

# The scenarios whose traced call compiles and is right under Reactant while
# its gradient does not compile, by cause. The capacity scenarios, a kernel
# per stratum with a depletion, take the right gradient by running their
# strata loops as kernels under Reactant's AD.
const REACTANT_BROKEN_REVERSE = Dict(
    # Reactant's optimisation passes turn the gradient's program into one
    # that does not verify: a product of arrays of two shapes.
    "an optimisation pass gives an invalid program for the gradient" => [
        "Recurrence with a value for each stratum as its history",
    ],
)

@doc raw"""
Per-backend skipped scenario names (`Dict{String, Set{String}}`): the
scenarios too unstable to run at all on a backend, by backend name.
"""
backend_skip_scenarios() = Dict{String, Set{String}}()

@doc raw"""
    exclusion_reason(name, backend)

Why the benchmark suite leaves scenario `name` out on the backend named
`backend`, or `nothing` when it times the pair.
"""
function exclusion_reason(name, backend)
    haskey(broken_scenario_names(), name) && return "broken in the registry"
    haskey(get(backend_broken_scenarios(), backend, Dict()), name) &&
        return "broken on this backend in the registry"
    name in get(backend_skip_scenarios(), backend, Set{String}()) &&
        return "skipped on this backend in the registry"
    name in get(direct_compile_failures(), backend, Set{String}()) &&
        return "this backend does not compile its direct call"
    name in get(benchmark_crashes(), backend, Set{String}()) &&
        return "this backend crashes when the gradient is repeated"
    return nothing
end

@doc raw"""
    direct_compile_failures()

Per-backend scenario names the benchmarks cannot time, because Enzyme
does not compile the scenario's function called directly.
On the tuple of series and its twin it stops Julia with a segmentation
fault inside LLVM, which no `try` catches; on the bed capacity twin its
compilation does not finish within three quarters of an hour.
Reached through one dynamic call, as the tests reach them, the three
compile, so the tests run them.
"""
function direct_compile_failures()
    tuple = "Convolution of one series per stratum as a tuple"
    return Dict(
        "Enzyme reverse" => Set(
            [
                tuple, "NoAdjoint " * tuple,
                "NoAdjoint Recurrence capacity, beds with overflow",
            ]
        ),
    )
end

@doc raw"""
    benchmark_crashes()

Per-backend scenario names the benchmarks cannot time, because the
backend's gradient, repeated many times, crashes Julia.
One gradient is right, so the tests still run them.
Enzyme's batched forward mode can leave a new array without a valid header
while it allocates its tangents, so a garbage collection during a later
gradient stops Julia with a segmentation fault, which no `try` catches
(EnzymeAD/Enzyme.jl#3698, #1054).
Any scenario that copies a view of its parameters can hit it; these are the
ones that crashed the Enzyme forward cell of the grid, with their twins.
"""
function benchmark_crashes()
    names = [
        "Convolution ragged kernel of views into the parameters",
        "Recurrence modifier with Bool and Int fields beside floats",
    ]
    return Dict("Enzyme forward" => Set([names; "NoAdjoint " .* names]))
end

@doc raw"""
Per-backend scenario names whose call takes plain AD by design, so the
analytic reverse pass does not run: a coupling's local derivative in two
passes of dual numbers is a rule on Mooncake only, and one in more than two
passes is plain AD on every backend.
The occupancy balance's whole-step modifier reads one entry of each of its
six arrays a step, so with `_reads_fewer` it seeds 15 inputs, one pass,
and takes the rule on both backends.
Without it, it seeds its four values, its four states and its 61
parameters, more than two passes; over five steps it seeds 39, within two.
"""
function backend_plain_scenarios()
    coupling = "Recurrence user coupling across 30 strata"
    # Neither runs an operator's reverse pass: a growth rate from the sums over
    # its kernel, and a constant series' transpose from sums of the kernel.
    direct = [
        "Growth rate from a reproduction number",
        "Growth rate from a kernel built an entry at a time",
        "Growth rate of one stratum",
        "Growth rate of strata with a factor each",
        "Convolution transpose of a constant series",
        "Growth rate at a very small reproduction number",
        "Growth rate of strata that mix at a very small reproduction number",
        "Growth rate of strata that mix with a kernel each at a very small " *
            "reproduction number",
        "Growth rate of each stratum at a very small reproduction number",
    ]
    mixed = "Growth rate and profile of strata that mix"
    variance = "Incidence variance from an offspring variance"
    # With the pure step, a coupling or a modifier written with `forward!`
    # and no `pullback!` takes plain AD on every backend.
    if PURE_STEP
        plain = Set(
            [
                direct..., mixed, variance, coupling,
                "Recurrence user coupling without a pullback",
                "Recurrence checked at the call",
                "Recurrence routes with a user coupling without a pullback",
                "Recurrence user coupling holding a matrix",
                "Recurrence whole-step modifier without a pullback",
                "Recurrence whole-step modifier holding a vector",
                "Recurrence whole-step modifier reading a vector by time",
                "Recurrence whole-step modifier branching at a tie (occupancy)",
                "Recurrence whole-step modifier branching at a tie over five " *
                    "steps (occupancy)",
            ]
        )
        return Dict(
            "Enzyme reverse" => plain, "Mooncake reverse" => copy(plain)
        )
    end
    supports(:_reads_fewer) && return Dict(
        "Enzyme reverse" => Set([coupling, direct..., mixed, variance]),
        "Mooncake reverse" => Set([direct..., mixed, variance]),
    )
    occupancy = "Recurrence whole-step modifier branching at a tie (occupancy)"
    short = (
        "Recurrence whole-step modifier branching at a tie over five steps " *
            "(occupancy)"
    )
    return Dict(
        "Enzyme reverse" =>
            Set(
            [coupling, occupancy, short, direct..., mixed, variance]
        ),
        "Mooncake reverse" =>
            Set([occupancy, direct..., mixed, variance]),
    )
end

# The scenarios as operator calls, for checks that run across the registry.
include("calls.jl")
