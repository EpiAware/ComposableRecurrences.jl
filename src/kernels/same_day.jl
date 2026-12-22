# == The weight on lag 0 of a recurrence ==

# A recurrence kernel with a weight on lag 0, held beside the kernel of the
# earlier lags. A call takes the weight into its gain and add input and runs
# the recurrence of the earlier lags alone.
struct _SameDay{K, W}
    kernel::K
    weight::W
end
function ConstructionBase.constructorof(::Type{<:_SameDay})
    return (kernel, weight) -> _SameDay(kernel, weight)
end

_with_same_day(kernel, ::Nothing) = kernel
function _with_same_day(kernel, w)
    return _SameDay(kernel, _check_param(:same_day, _as_param(w)))
end

_nlags(k::_SameDay) = _nlags(k.kernel)
param_eltype(k::_SameDay) = param_eltype((k.kernel, k.weight))
_coef_array(k::_SameDay) = _coef_array(k.kernel)
_check_kernel_shape(k::_SameDay) = _check_kernel_shape(k.kernel)
function _describe(k::_SameDay)
    return string(_describe(k.kernel), " with ", _describe(k.weight), " on lag 0")
end

_check_parts(k::_SameDay, C, ms::Tuple) = _check_parts(k.kernel, C, ms)
function _check_pairwise_coupling(
        ::_SameDay{<:Union{_PairwiseKernel, _Routes}}, coupling
    )
    throw(
        ArgumentError(
            "same_day takes a recurrence whose strata do not mix, so its " *
                "kernel is not Pairwise"
        )
    )
end

# == A call ==

@doc raw"""
Return `x / (1 - c R w)`, or `Inf` when `c R w` is one or more, as each case
then leads to at least one more on its own day, and those to more without end.
A NaN stays NaN.
"""
function _over_same_day(x, R, w, c)
    d = 1 - c * R * w
    ends = !(_primal_value(d) <= 0)
    y = x / ifelse(ends, d, one(d))
    return ifelse(ends, y, oftype(y, Inf))
end
_same_day_gain(R, w, c) = _over_same_day(R, R, w, c)

const _SameDayRecurrence = Recurrence{<:_SameDay}
@doc raw"""
Return the recurrence `r` without its weight on lag 0.
"""
function _earlier_lags(r::_SameDayRecurrence)
    return Recurrence(
        _Checked(), r.kernel.kernel, r.coupling, r.modifiers, _names(r)
    )
end
# The factor of the coupling on each stratum's own pressure, as a parameter.
_own_factor(C::UniformScaling) = C.λ
_own_factor(C::Diagonal) = PerStratum(C.diag)

# A call's gain or add as a parameter: a vector is over time.
_input_param(x) = _as_param(x)
_input_param(x::AbstractVector) = TimeVarying(x)

@inline function _called(
        rec, r::_SameDayRecurrence, route, args, stop, joined, own
    )
    gain, add = args[1], args[2]
    stop = _stop(stop, (:gain => _extent(gain), :add => _extent(add)))
    return _day_called(
        Val(_closed(r)), rec, r, route, args, stop, joined, own
    )
end
# Whether each stratum's own output is all its step's value reads of the
# step, which one division then solves for.
_closed(r::_SameDayRecurrence) = _closed(r.kernel.kernel, r.coupling, r.modifiers)
_closed(kernel, C, ms) = false
_closed(kernel, ::_PointwiseCoupling, ::Tuple{}) = true
_closed(::Union{_PairwiseKernel, _Routes}, ::_PointwiseCoupling, ::Tuple{}) = false

@inline function _day_called(
        ::Val{true}, rec, r, route, (gain, add, h, s0, τ0), stop, joined, own
    )
    R, w, c = _input_param(gain), r.kernel.weight, _own_factor(r.coupling)
    base = _earlier_lags(r)
    args = (
        Derived(_same_day_gain, R, w, c), _day_add(_input_param(add), R, w, c),
        h, s0, τ0,
    )
    out = _routed(rec, base, _reroute(route, base), args, stop, joined, own)
    return _with_day_pressure(_wants(Pressure, rec), r, route, out, args, joined)
end
_day_add(::Nothing, R, w, c) = nothing
_day_add(a, R, w, c) = Derived(_over_same_day, a, R, w, c)

# The run that solves each step gives the outputs. Added back as imports,
# the cases of the step's own outputs make the recurrence of the earlier lags
# give the same outputs with its state and traces.
@inline function _day_called(
        ::Val{false}, rec, r, route, (gain, add, h, s0, τ0), stop, joined, own
    )
    (; kernel, coupling, modifiers) = r
    m = _SolvedStep(
        _input_param(gain), kernel.weight, coupling, modifiers
    )
    solver = Recurrence(_Checked(), kernel.kernel, coupling, (m,), Val(nothing))
    start = s0 === nothing ? nothing : (_one_state(Tuple(s0)),)
    y = _routed(
        nothing, solver, _reroute(route, solver), (gain, add, h, start, τ0),
        stop, rec === nothing && joined
    )
    rec === nothing && return y
    base = _earlier_lags(r)
    q = _day_pressure(r, route, y, Int(τ0))
    args = (gain, _with_day_cases(add, gain, q, Int(τ0)), h, s0, τ0)
    out = _routed(rec, base, _reroute(route, base), args, stop, joined, own)
    return _with_day_pressure(_wants(Pressure, rec), r, route, out, args, joined)
end
_one_state(::Tuple{}) = Bool[]
_one_state(ss::Tuple) = reduce(vcat, map(vec, ss))
# The pressure `q` over the times from `τ0` as an add input, times the gain.
function _with_day_cases(add, gain, q, τ0)
    whole = τ0 == 1 ? q : _pad_front(q, τ0 - 1)
    cases = Derived(*, _input_param(gain), _input_param(whole))
    return add === nothing ? cases : Derived(+, _input_param(add), cases)
end

# == Pressure ==

_with_day_pressure(::Val{false}, r, route, out, args, joined) = out
function _with_day_pressure(
        ::Val{true}, r::_SameDayRecurrence, route, out, args, joined
    )
    (; y, pressure) = out
    τ0 = Int(args[5])
    joined || return (;
        out..., pressure = _add_same_day(r, route, pressure, y, τ0),
    )
    # The pressure is zero over the history in front of the run.
    m = _seed_length(args[3])
    n = size(y, ndims(y))
    run = (m + 1):n
    q = _add_same_day(
        r, route, _time_slice(pressure, run), _time_slice(y, run), τ0
    )
    whole = cat(_time_slice(pressure, 1:m), q; dims = ndims(y))
    return (; out..., pressure = whole)
end

_add_same_day(r, route, q, y, τ0) = q
function _add_same_day(r::_SameDayRecurrence, route, q, y, τ0)
    return q .+ _day_pressure(r, route, y, τ0)
end
# The pressure `C (w y)` of the outputs `y` from time `τ0` on their own step.
function _day_pressure(r, route, y, τ0)
    return _mixed_day(
        r.coupling, route, _day_values(r.kernel.weight, y, τ0, size(y, ndims(y))) .* y, τ0
    )
end
function _mixed_day(C::_PointwiseCoupling, route, x, τ0)
    return _day_values(_own_factor(C), x, τ0, size(x, ndims(x))) .* x
end
# A recurrence with one lag mixes the values one step back, so these are
# given a step early.
function _mixed_day(C, route, x, τ0)
    n = size(x, 2)
    one_lag = Recurrence([true]; coupling = C)
    early = hcat(_time_slice(x, 2:n), _time_slice(x, n:n))
    return _pressure(
        one_lag, _reroute(route, one_lag), early;
        history = _time_slice(x, 1:1), start = τ0
    )
end
@doc raw"""
Return parameter `x` over the `n` times from `τ0`, in the layout of `y`.
"""
_day_values(x::Number, y, τ0, n) = x
_day_values(x::PerStratum, y, τ0, n) = x.x
function _day_values(x::TimeVarying{<:Any, <:AbstractVector}, y, τ0, n)
    v = view(x.x, τ0:(τ0 + n - 1))
    return y isa AbstractVector ? v : transpose(v)
end
function _day_values(x::TimeVarying{<:Any, <:PerStratum}, y, τ0, n)
    return view(x.x.x, :, τ0:(τ0 + n - 1))
end

# == Growth ==

# A step at one time has the gain `R / (1 - c R w)` on its earlier lags, so
# the growth rate is that of the earlier lags at this gain.
function growth(r::_SameDayRecurrence, gain = true; at::Integer = 1)
    R = _values_at(_input_param(gain), at)
    w = _values_at(r.kernel.weight, at)
    c = _values_at(_own_factor(r.coupling), at)
    return growth(_earlier_lags(r), _per_stratum(_same_day_gain.(R, w, c)); at)
end
function growth_gain(r::_SameDayRecurrence, rate; at::Integer = 1)
    G = growth_gain(_earlier_lags(r), rate; at)
    w = _values_at(r.kernel.weight, at)
    c = _values_at(_own_factor(r.coupling), at)
    return G ./ (1 .+ c .* G .* w)
end
_values_at(x::Number, at) = x
_values_at(x::PerStratum, at) = x.x
_values_at(x::TimeVarying{<:Any, <:AbstractVector}, at) = x.x[at]
_values_at(x::TimeVarying{<:Any, <:PerStratum}, at) = x.x.x[:, at]
_per_stratum(x::Number) = x
_per_stratum(x::AbstractVector) = PerStratum(x)

# == A step that solves for its own output ==

# Strata that mix, and modifiers, make the step's own output an equation over
# every stratum. This whole-step modifier takes the core `v` of the earlier
# lags and returns the fixed point `y` of `y = M(v + R C (w y))`, with `M` the
# modifiers' steps from the state before the step. Each pass adds the cases
# one more generation later within the step.
struct _SolvedStep{G, W, C, M <: Tuple}
    gain::G
    weight::W
    coupling::C
    modifiers::M
end
function ConstructionBase.constructorof(::Type{<:_SolvedStep})
    return (gain, weight, coupling, ms) -> _SolvedStep(
        gain, weight, coupling, ms
    )
end
nstate(m::_SolvedStep, S) = sum(p -> nstate(p, S), m.modifiers; init = 0)
isstateless(m::_SolvedStep) = all(isstateless, m.modifiers)
_wants_output(::_SolvedStep) = true
function uses_adjoint(m::_SolvedStep, ::Step)
    return _primary_adjoint(m.coupling) !== :none &&
        _all_modifiers_adjoint(m.modifiers)
end
function _check_modifier_params(m::_SolvedStep, S)
    foreach(p -> _check_modifier_params(p, S), m.modifiers)
    return nothing
end
function _check_modifier_strata(m::_SolvedStep, S, coupling = nothing)
    foreach(p -> _check_modifier_strata(p, S, coupling), m.modifiers)
    return nothing
end

# Each modifier's entries of the state `s`, over `S` strata, as views.
_parts_state(ms::Tuple, s, S) = _parts_state(ms, s, S, 0)
_parts_state(::Tuple{}, s, S, o) = ()
function _parts_state(ms::Tuple, s, S, o)
    n = nstate(first(ms), S)
    return (
        view(s, (o + 1):(o + n)), _parts_state(Base.tail(ms), s, S, o + n)...,
    )
end

function _init!(m::_SolvedStep, s, history, t0, coupling = nothing)
    ss = _parts_state(m.modifiers, s, _nstrata(history))
    _tuples_foreach(
        (p, x) -> _init!(p, x, history, t0, coupling), m.modifiers, ss
    )
    return nothing
end
function _init_back!(
        grads, m::_SolvedStep, s, history, t0, coupling = nothing
    )
    S = _nstrata(history)
    ss, s̄s = _parts_state(m.modifiers, s, S), _parts_state(m.modifiers, grads.s, S)
    m̄s = _part_mirrors(grads.piece, m.modifiers)
    _tuples_foreach(m.modifiers, ss, s̄s, m̄s) do p, x, x̄, p̄
        return _init_back!(
            merge(grads, (; piece = p̄, s = x̄)), p, x, history, t0, coupling
        )
    end
    return nothing
end
_part_mirrors(m̄, ms::Tuple) = _mirrors_of(cotangent(m̄, :modifiers), ms)
_mirrors_of(::Nothing, ms::Tuple) = map(_ -> nothing, ms)
_mirrors_of(x̄::Tuple, ms::Tuple) = x̄

# `R C (w y)` of outputs `y` into `q`, with `p` for `w y`.
function _own_pressure!(q, p, m::_SolvedStep, y, t)
    @inbounds for k in eachindex(p, y)
        p[k] = param(m.weight, k, t) * y[k]
    end
    _mix!(q, m.coupling, p, t)
    @inbounds for k in eachindex(q)
        q[k] *= param(m.gain, k, t)
    end
    return nothing
end
function _mix!(q, C::_PointwiseCoupling, p, t)
    @inbounds for k in eachindex(q, p)
        q[k] = _coef(C, k) * p[k]
    end
    return nothing
end
_mix!(q, C, p, t) = (forward!(C, Pressure(), q, p, t); nothing)

const _SOLVE_PASSES = 1000
_solve_tol(::Type{T}) where {T} = 64 * eps(float(_primal_type(T)))
# Whether `y′` and `y` agree to the tolerance, in every stratum.
function _settled(y′, y, tol)
    Δ = top = zero(_primal_value(first(y)))
    for k in eachindex(y′, y)
        a, b = _primal_value(y′[k]), _primal_value(y[k])
        Δ, top = max(Δ, abs(a - b)), max(top, abs(a))
    end
    return !(Δ > tol * top)
end

function forward!(m::_SolvedStep, ::Step, v, s, t)
    S = length(v)
    b, s0, y = copy(v), copy(s), zero(v)
    p, q = similar(v), similar(v)
    ss = _parts_state(m.modifiers, s, S)
    _stages!(m.modifiers, ss, v, t)
    tol = _solve_tol(eltype(v))
    for _ in 1:_SOLVE_PASSES
        _settled(v, y, tol) && return nothing
        copyto!(y, v)
        copyto!(s, s0)
        _own_pressure!(q, p, m, y, t)
        v .= b .+ q
        _stages!(m.modifiers, ss, v, t)
    end
    fill!(v, oftype(first(v), Inf))
    return nothing
end

# With `y` known the step is `M(x, s)` at `x = v + R C (w y)`. The cotangent of
# `y` is the fixed point of `ȳ′ = ȳ + (R C w)ᵀ x̄`, with `x̄` the modifiers' from
# `ȳ′`, and the parameters take theirs once it has settled.
function pullback!(grads, m::_SolvedStep, ::Step, v, s, t)
    S = length(v)
    ms, y = m.modifiers, grads.out
    v̄, s̄ = grads.v, grads.s
    p, q = similar(v̄), similar(v̄)
    _own_pressure!(q, p, m, y, t)
    x = v .+ q
    rec = _stage_inputs(ms, _parts_state(ms, copy(s), S), copy(x), t)
    ȳ, s̄0 = copy(v̄), copy(s̄)
    total, last = copy(v̄), similar(v̄)
    none = _mirrors_of(nothing, ms)
    q̄, p̄ = similar(v̄), similar(v̄)
    tol = _solve_tol(eltype(v̄))
    for _ in 1:_SOLVE_PASSES
        copyto!(v̄, total)
        copyto!(s̄, s̄0)
        _inputs_back!(ms, none, rec, _parts_state(ms, s̄, S), v̄, t, y)
        _own_pressure_back!(p̄, q̄, nothing, m, v̄, p, y, t)
        copyto!(last, total)
        @inbounds for k in eachindex(total)
            total[k] = ȳ[k] + param(m.weight, k, t) * p̄[k]
        end
        _settled(total, last, tol) && break
    end
    copyto!(v̄, total)
    copyto!(s̄, s̄0)
    m̄s = _part_mirrors(grads.piece, ms)
    _inputs_back!(ms, m̄s, rec, _parts_state(ms, s̄, S), v̄, t, y)
    _own_pressure_back!(p̄, q̄, grads.piece, m, v̄, p, y, t)
    return nothing
end
# The inputs `(v, s)` of each modifier.
_stage_inputs(::Tuple{}, ::Tuple{}, v, t) = ()
function _stage_inputs(ms::Tuple, ss::Tuple, v, t)
    m, s = first(ms), first(ss)
    here = (; v = copy(v), s = copy(s))
    _stage!(m, v, s, t)
    return (here, _stage_inputs(Base.tail(ms), Base.tail(ss), v, t)...)
end
_inputs_back!(::Tuple{}, m̄s, rec, s̄s, v̄, t, y) = nothing
function _inputs_back!(ms::Tuple, m̄s, rec, s̄s, v̄, t, y)
    rest = Base.tail(rec)
    _inputs_back!(
        Base.tail(ms), Base.tail(m̄s), rest, Base.tail(s̄s), v̄, t, y
    )
    m, (; v, s) = first(ms), first(rec)
    out = isempty(rest) ? y : first(rest).v
    g = (; piece = first(m̄s), v = v̄, s = first(s̄s), out)
    _vector_pullback!(g, m, v, s, t)
    return nothing
end
# The cotangent `x̄` of `R C p` into `p̄`, adding into the mirror `m̄`.
function _own_pressure_back!(p̄, q̄, m̄, m::_SolvedStep, x̄, p, y, t)
    ḡ, w̄, C̄ = cotangent(m̄, :gain), cotangent(m̄, :weight), cotangent(m̄, :coupling)
    @inbounds for k in eachindex(q̄)
        q̄[k] = param(m.gain, k, t) * x̄[k]
    end
    if m̄ !== nothing && ḡ !== nothing
        q = similar(q̄)
        _mix!(q, m.coupling, p, t)
        @inbounds for k in eachindex(q)
            add_param!(ḡ, m.gain, q[k] * x̄[k], k, t)
        end
    end
    _mix_back!(p̄, C̄, m.coupling, q̄, p, t)
    @inbounds for k in eachindex(p̄)
        w̄ === nothing || add_param!(w̄, m.weight, y[k] * p̄[k], k, t)
    end
    return nothing
end
function _mix_back!(p̄, C̄, C::_PointwiseCoupling, q̄, p, t)
    @inbounds for k in eachindex(p̄)
        _coef_back!(C̄, C, q̄[k] * p[k], k)
        p̄[k] = _coef(C, k) * q̄[k]
    end
    return nothing
end
function _mix_back!(p̄, C̄, C, q̄, p, t)
    fill!(p̄, zero(eltype(p̄)))
    _pressure_back!(p̄, C̄, C, q̄, p, t)
    return nothing
end
