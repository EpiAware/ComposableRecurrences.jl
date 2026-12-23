# == The weight on lag 0 of a recurrence ==

# A recurrence kernel with a weight on lag 0, held beside the kernel of the
# earlier lags. A call takes the weight into its gain and add input and runs
# the recurrence of the earlier lags alone.
struct _SameDay{K, W, C}
    kernel::K
    weight::W
    "How the weighted outputs mix, or `nothing` for the recurrence's coupling."
    coupling::C
end
_SameDay(kernel, weight) = _SameDay(kernel, weight, nothing)
function ConstructionBase.constructorof(::Type{<:_SameDay})
    return (kernel, weight, coupling) -> _SameDay(kernel, weight, coupling)
end

_with_same_day(kernel, ::Nothing) = kernel
function _with_same_day(kernel, w)
    return _SameDay(kernel, _check_param(:same_day, _as_param(_given(w))))
end

_nlags(k::_SameDay) = _nlags(k.kernel)
param_eltype(k::_SameDay) = param_eltype((k.kernel, k.weight))
_coef_array(k::_SameDay) = _coef_array(k.kernel)
@inline function _copied(k::_SameDay)
    return _SameDay(_copied(k.kernel), _copied(k.weight), _copied(k.coupling))
end
_check_kernel_shape(k::_SameDay) = _check_kernel_shape(k.kernel)
function _describe(k::_SameDay)
    return string(
        _describe(k.kernel), " with ", _describe(k.weight), " on lag 0"
    )
end

_check_parts(k::_SameDay, C, ms::Tuple) = _check_parts(k.kernel, C, ms)
function _check_pairwise_coupling(k::_SameDay, C)
    k.kernel isa Union{_PairwiseKernel, _Routes} && k.coupling === nothing &&
        _pairwise_weight_error()
    return _check_pairwise_coupling(k.kernel, C)
end
@noinline function _pairwise_weight_error()
    throw(
        ArgumentError(
            "same_day is one weight for each stratum, and a Pairwise kernel " *
                "has one for each pair; give the kernel as delays with `lags`"
        )
    )
end

# == A delay's mass on lag 0 ==

function _delay_recurrence(kernel, C, modifiers, lags, width, same_day)
    same_day === nothing || throw(
        ArgumentError(
            "a kernel of delays has its own weight on lag 0; leave same_day out"
        )
    )
    _check_lags(lags, 1)
    k1, w1, C1 = _split_delay(kernel, _delay_kernel(kernel, lags, 0, width))
    k, C = _fold(k1, C)
    w, C0 = _fold_day(k, w1, C1)
    ms = _as_modifiers(modifiers)
    return Recurrence(
        _SameDay(k, w, C0), C, Tuple(ms), _modifier_names(ms)
    )
end
# A kernel from lag 0 as its kernel from lag 1, its weight on lag 0 and how the
# weighted outputs mix.
_split_day(k::AbstractVector) = k[2:end], k[1], nothing
_split_day(k::PerStratum) = PerStratum(k.x[:, 2:end]), PerStratum(k.x[:, 1]),
    nothing
function _split_day(k::TimeVarying{I, <:AbstractMatrix}) where {I}
    return TimeVarying{I}(k.x[2:end, :]), TimeVarying(k.x[1, :]), nothing
end
function _split_day(k::TimeVarying{I, <:PerStratum}) where {I}
    x = k.x.x
    return TimeVarying{I}(PerStratum(x[:, 2:end, :])),
        TimeVarying(PerStratum(x[:, 1, :])), nothing
end
_split_delay(kernel, k) = _split_day(k)
# The routes of delays have a weight on lag 0 and those of masses none.
function _split_delay(kernel::_Routes, k::_Routes)
    parts = map(kernel.kernels, k.kernels, k.couplings) do g, k0, C
        _has_delays(typeof(g)) || return k0, false, C
        k1, w, C0 = _split_day(k0)
        return k1, w, _after_pairs(C, C0)
    end
    return _Routes(_Checked(), k.couplings, map(first, parts)), true,
        _DayRoutes(map(last, parts), map(x -> x[2], parts))
end
# A route's coupling after the weights of its kernel's pairs, if it has them.
_after_pairs(C, ::Nothing) = C
_after_pairs(C::Union{AbstractMatrix, UniformScaling}, C0::AbstractMatrix) =
    C * C0
@noinline function _after_pairs(C, C0)
    throw(
        ArgumentError(
            "a route with a Pairwise kernel of delays takes a coupling and " *
                "delays that do not vary over time; got $(_describe(C))"
        )
    )
end
# How the outputs of a step mix over routes, `Σ_r C_r (w_r y)`.
struct _DayRoutes{C <: Tuple, W <: Tuple}
    couplings::C
    weights::W
end
# Routes that fold into one kernel have one weight on lag 0.
_fold_day(k, w, C0) = w, C0
_fold_day(::_Routes, w, R::_DayRoutes{<:Tuple{Any}}) = w, R
_fold_day(k, w, R::_DayRoutes{<:Tuple{Any}}) = only(R.weights), nothing
function _fold_day(
        k::AbstractVector, w,
        R::_DayRoutes{<:Tuple{Any, Any, Vararg{Any}}}
    )
    return mapreduce((C, x) -> C.λ * x, +, R.couplings, R.weights), nothing
end
function ConstructionBase.constructorof(::Type{<:_DayRoutes})
    return (couplings, weights) -> _DayRoutes(couplings, weights)
end
# The weight on lag 0 of each pair is a coupling of its own.
_split_day(k::Pairwise) = Pairwise(k.x[:, :, 2:end]), true, k.x[:, :, 1]
function _split_day(k::TimeVarying{I, <:Pairwise}) where {I}
    x = k.x.x
    return TimeVarying{I}(Pairwise(x[:, :, 2:end, :])), true,
        TimeVarying(x[:, :, 1, :])
end

# == A call ==

@doc raw"""
Return `x / (1 - c R w)`, or the square root of the largest float when `c R w`
is one or more, as each case then leads to at least one more on its own day,
without end.
A zero stays zero and a NaN stays NaN.
"""
_over_same_day(x, R, w, c) = _replayed(_solve_day, x, c * R * w)
function _solve_day(x, p)
    d = 1 - p
    ends = !(_primal_value(d) <= 0)
    y = x / ifelse(ends, d, one(d))
    # Infinity would be NaN where a loop multiplies it by a pressure of zero,
    # and so would the product of two gains that a one-lag run takes at once.
    top = ifelse(_primal_value(x) == 0, zero(y), _largest(y))
    return ifelse(ends, y, top)
end
_largest(y) = oftype(y, sqrt(floatmax(_primal_float(y))))
_same_day_gain(R, w, c) = _over_same_day(R, R, w, c)

const _SameDayRecurrence = Recurrence{<:_SameDay}
@doc raw"""
Return the recurrence `r` without its weight on lag 0.
"""
@inline function _earlier_lags(r::_SameDayRecurrence)
    return Recurrence(
        _Checked(), r.kernel.kernel, r.coupling, r.modifiers, _names(r)
    )
end
# The factor of the coupling on each stratum's own pressure, as a parameter.
@inline _own_factor(C::UniformScaling) = C.λ
@inline _own_factor(C::Diagonal) = PerStratum(C.diag)

# A call's gain or add as a parameter: a vector is over time, and a matrix is
# strata × time, of traced numbers as well.
@inline _input_param(x) = x
@inline _input_param(x::AbstractVector) = TimeVarying(x)
@inline _input_param(x::AbstractMatrix) = TimeVarying(PerStratum(x))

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
_closed(r::_SameDayRecurrence) = _closed(
    r.kernel.kernel, _day_coupling(r), r.modifiers
)
# How the outputs weighted on lag 0 mix.
_day_coupling(r) = _day_coupling(r.kernel.coupling, r.coupling)
_day_coupling(::Nothing, C) = C
_day_coupling(C0, C) = C0
_closed(kernel, C, ms) = false
_closed(kernel, ::_PointwiseCoupling, ::Tuple{}) = true
function _closed(
        ::Union{_PairwiseKernel, _Routes}, ::_PointwiseCoupling, ::Tuple{}
    )
    return false
end

@inline function _day_called(
        ::Val{true}, rec, r, route, (gain, add, h, s0, τ0), stop, joined, own
    )
    solve = (
        _input_param(_given(gain)), r.kernel.weight,
        _own_factor(_day_coupling(r)),
    )
    base = _earlier_lags(r)
    args = (
        _day_input(_same_day_gain, stop, solve),
        _day_add(_input_param(_given(add)), stop, solve), h, s0, τ0,
    )
    out = _routed(rec, base, _reroute(route, base), args, stop, joined, own)
    return _with_day_pressure(
        _wants(Pressure, rec), r, route, out, args, joined
    )
end
@inline _day_add(::Nothing, stop, solve) = nothing
@inline function _day_add(a, stop, solve)
    return _day_input(_over_same_day, stop, (a, solve...))
end
# The input `f.(xs...)` of a run to time `stop`. It is worked out before the
# run, so an array that is a constant is not held beside one that is
# differentiated. A form of parameter other than an array is read as it runs.
@inline function _day_input(f::F, stop, xs) where {F}
    strata = _any_strata(xs...)
    vals = map(x -> _day_columns(strata, x, stop), xs)
    return _day_input(f, strata, vals, xs)
end
@inline function _day_input(
        f::F, strata, vals::Tuple{Vararg{Union{Number, AbstractArray}}}, xs
    ) where {F}
    return _as_input(strata, f.(vals...))
end
@inline _day_input(f::F, strata, vals, xs) where {F} = Derived(f, xs...)
_any_strata(x) = _has_strata(x)
_any_strata(x, xs...) = _either(_has_strata(x), _any_strata(xs...))
# Parameter `x` up to time `stop`, for a broadcast over time, or over strata
# × time where one of the parameters has a row for each stratum.
@inline _day_columns(strata, x, stop) = nothing
@inline _day_columns(strata, x::Number, stop) = x
@inline _day_columns(strata, x::PerStratum{<:AbstractVector}, stop) = x.x
@inline function _day_columns(
        strata, x::TimeVarying{<:Any, <:AbstractVector}, stop
    )
    v = view(x.x, 1:stop)
    return strata === Val(true) ? transpose(v) : v
end
@inline function _day_columns(strata, x::TimeVarying{<:Any, <:PerStratum}, stop)
    X = x.x.x
    return X isa AbstractMatrix ? view(X, :, 1:stop) : nothing
end
_as_input(strata, x) = x
_as_input(::Val{true}, x::AbstractVector) = PerStratum(x)

# The run that solves each step gives the outputs. Added back as imports,
# the cases of the step's own outputs make the recurrence of the earlier lags
# give the same outputs with its state and traces.
@inline function _day_called(
        ::Val{false}, rec, r, route, (gain, add, h, s0, τ0), stop, joined, own
    )
    (; kernel, coupling, modifiers) = r
    m = _solved(
        kernel.kernel, kernel.weight, _input_param(gain), _day_coupling(r),
        modifiers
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
    return _with_day_pressure(
        _wants(Pressure, rec), r, route, out, args, joined
    )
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
    w = _day_values(r.kernel.weight, y, τ0, size(y, ndims(y)))
    return _mixed_day(_day_coupling(r), route, w .* y, τ0)
end
function _mixed_day(R::_DayRoutes, route, x, τ0)
    n = size(x, 2)
    return mapreduce(+, R.couplings, R.weights) do C, w
        return _mixed_day(C, route, _day_values(w, x, τ0, n) .* x, τ0)
    end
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

# The earlier lags alone grow at the same rate with the gain and coupling
# `(I - R C w)⁻¹ R C`, which is `R c / (1 - R c w)` where strata do not mix.
@inline function growth(r::_SameDayRecurrence, gain = true; at::Integer = 1)
    lin = _growth_core(r, gain)
    C = _day_coupling(lin)
    return _day_growth(
        Val(_closed(lin)), lin, C, _values_at(_input_param(gain), at), at
    )
end
@inline function _day_growth(::Val{true}, r, C, R, at)
    w, c = _values_at(r.kernel.weight, at), _values_at(_own_factor(C), at)
    return growth(_earlier_lags(r), _per_stratum(_same_day_gain.(R, w, c)); at)
end
@inline function _day_growth(::Val{false}, r, C, R, at)
    A = I - R .* _day_matrix(r, C, at)
    k = _folded(r.kernel.kernel, A, R, r.coupling, at)
    return growth(k; at)
end
# `C w` at time `at`.
function _day_matrix(r, C, at)
    K = _matrix_of(C, at)
    w = _values_at(r.kernel.weight, at)
    return K .* transpose(w .* one.(view(K, :, 1)))
end
function _day_matrix(r, R::_DayRoutes, at)
    S = _growth_strata(_earlier_lags(r))
    return mapreduce(+, R.couplings, R.weights) do C, w
        return _matrix_of(C, at, S) .*
            transpose(_values_at(w, at) .* ones(Bool, S))
    end
end
_matrix_of(C, at, S) = _matrix_of(C, at)
_matrix_of(C::UniformScaling, at, S) = Matrix(C, S, S)
_matrix_of(C::AbstractMatrix, at) = C
_matrix_of(C::TimeVarying, at) = C.x[:, :, at]
@inline function _folded(kernel, A, R, C, at)
    return Recurrence(kernel; coupling = A \ (R .* _matrix_of(C, at)))
end
@inline function _folded(kernel::Pairwise, A, R, C, at)
    S, _, L = size(kernel.x)
    x = A \ (R .* reshape(kernel.x, S, S * L))
    return Recurrence(Pairwise(reshape(x, S, S, L)))
end

@inline function growth_gain(r::_SameDayRecurrence, rate; at::Integer = 1)
    lin = _growth_core(r, rate)
    return _day_growth_gain(Val(_closed(lin)), lin, rate, at)
end
@inline function _folded(R::_Routes, A, γ, C, at)
    S = size(A, 1)
    Cs = map(K -> A \ (γ .* _matrix_of(K, at, S)), R.couplings)
    return Recurrence(_Routes(_Checked(), Cs, R.kernels))
end

@inline function _day_growth_gain(::Val{true}, r, rate, at)
    G = growth_gain(_earlier_lags(r), rate; at)
    w = _values_at(r.kernel.weight, at)
    c = _values_at(_own_factor(_day_coupling(r)), at)
    return G ./ (1 .+ c .* G .* w)
end
@inline function _day_growth_gain(::Val{false}, r, rate, at)
    lin = _earlier_lags(r)
    ρ = float(rate) * one(_growth_float(r))
    S, L = _growth_strata(lin), _nlags(lin.kernel)
    s = _mixed_scale(lin, ρ, L, at, S)
    M = _unscale(_matrix_at(lin, true, at, ρ, L, S, s), s) .+
        _day_matrix(r, _day_coupling(r), at)
    return inv(_largest_eigenvalue(M))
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
# The same where strata neither mix nor share a group: each solves for its own
# value, from its `NS` state entries.
struct _SolvedStratum{NS, G, W, C, M <: Tuple}
    gain::G
    weight::W
    coupling::C
    modifiers::M
    function _SolvedStratum{NS}(
            gain::G, weight::W, coupling::C, modifiers::M
        ) where {NS, G, W, C, M}
        return new{NS, G, W, C, M}(gain, weight, coupling, modifiers)
    end
end
const _Solved = Union{_SolvedStep, _SolvedStratum}
function ConstructionBase.constructorof(::Type{<:_SolvedStep})
    return (gain, weight, coupling, ms) -> _SolvedStep(
        gain, weight, coupling, ms
    )
end
function ConstructionBase.constructorof(
        ::Type{<:_SolvedStratum{NS}}
    ) where {NS}
    return _SolvedStratum{NS}
end
_solved(kernel, w, gain, C, ms) = _SolvedStep(gain, w, C, ms)
function _solved(kernel, w, gain, C::_PointwiseCoupling, ms)
    kernel isa Union{_PairwiseKernel, _Routes} &&
        return _SolvedStep(gain, w, C, ms)
    return _solved_by(_stratum_states(ms), gain, w, C, ms)
end
_solved_by(::Nothing, gain, w, C, ms) = _SolvedStep(gain, w, C, ms)
function _solved_by(::Val{NS}, gain, w, C, ms) where {NS}
    return _SolvedStratum{NS}(gain, w, C, ms)
end
# The state entries of a stratum over all the modifiers, or `nothing` when one
# steps more than a stratum at a time.
_stratum_states(::Tuple{}) = Val(0)
function _stratum_states(ms::Tuple)
    return _add_states(_own_states(first(ms)), _stratum_states(Base.tail(ms)))
end
_add_states(a, b) = nothing
_add_states(::Val{a}, ::Val{b}) where {a, b} = Val(a + b)
_own_states(m) = _strata_loop(m) ? Val(1) : _own_states(_blocks(m), m)
_own_states(::Nothing, m) = nothing
_own_states(::Val{B}, m) where {B} = first(B) == 1 ? Val(B[2]) : nothing
nstate(m::_Solved, S) = sum(p -> nstate(p, S), m.modifiers; init = 0)
isstateless(m::_Solved) = all(isstateless, m.modifiers)
_wants_output(::_Solved) = true
function uses_adjoint(m::_Solved, ::Step)
    return _mix_adjoint(m.coupling) && _all_modifiers_adjoint(m.modifiers)
end
_mix_adjoint(C) = _primary_adjoint(C) !== :none
_mix_adjoint(R::_DayRoutes) = all(_mix_adjoint, R.couplings)
function _device_modifier(m::_Solved)
    return _device_coupling(m.coupling) && _device_modifiers(m.modifiers)
end
function _check_modifier_params(m::_Solved, S)
    foreach(p -> _check_modifier_params(p, S), m.modifiers)
    return nothing
end
function _check_modifier_strata(m::_Solved, S, coupling = nothing)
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

function _init!(m::_Solved, s, history, t0, coupling = nothing)
    ss = _parts_state(m.modifiers, s, _nstrata(history))
    _tuples_foreach(
        (p, x) -> _init!(p, x, history, t0, coupling), m.modifiers, ss
    )
    return nothing
end
function _init_back!(
        grads, m::_Solved, s, history, t0, coupling = nothing
    )
    S = _nstrata(history)
    ss = _parts_state(m.modifiers, s, S)
    s̄s = _parts_state(m.modifiers, grads.s, S)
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
    _scale_by!(p, m.weight, y, t)
    _mix!(q, m.coupling, p, t)
    _scale_by!(q, m.gain, q, t)
    return nothing
end
# `y` times the parameter `x` at time `t` into `p`.
function _scale_by!(p, x, y, t)
    n = length(p)
    _each!(_scale_body!, Serial(), p, n, n, p, x, y, t)
    return nothing
end
function _scale_body!(k, p, x, y, t)
    @inbounds p[k] = param(x, k, t) * y[k]
    return nothing
end
_mix!(q, C, p, t) = (forward!(C, Pressure(), q, p, t); nothing)
_mix!(q, C::_PointwiseCoupling, p, t) = _scale_by!(q, _own_factor(C), p, t)

# The most passes a solve at eltype `T` takes, and whether it takes them all, as
# where the values are not known when traced. A tape of single numbers replays
# the passes it was recorded with at any point, so it takes them all too.
_solve_passes(::Type) = 1000, false
_solve_tol(::Type{T}) where {T} = 64 * eps(float(_primal_type(T)))

# Overwrite `y` with the fixed point of `pass!(g, y, args...)`, which writes
# the value after `y` into `g`, and return whether it settled. Each new value
# is drawn along the line through the last two (Anderson's method with one
# past value), which about halves the passes and is the secant method for one
# stratum. A new value below zero where the pass gave none is not taken: with
# `R w` above one the only fixed point is negative, and the passes then grow
# without end.
function _solve_fixed!(pass!::F, y, args::Vararg{Any, N}) where {F, N}
    g = similar(y)
    pass!(g, y, args...)
    passes, every = _solve_passes(eltype(g))
    every && return _take_passes!(pass!, y, g, passes, args...)
    r = g .- y
    last = (copy(g), zero(y))
    for _ in 1:passes
        if _fixed_found(r, g)
            copyto!(y, g)
            return true
        end
        _next_value!(y, g, r, last...)
        foreach(copyto!, last, (g, r))
        pass!(g, y, args...)
        r .= g .- y
    end
    return false
end
function _take_passes!(
        pass!::F, y, g, passes, args::Vararg{Any, N}
    ) where {F, N}
    for _ in 1:passes
        copyto!(y, g)
        pass!(g, y, args...)
    end
    y .= _if_settled.(g, y)
    return true
end
# The value `g` of the last pass, given `y` of the one before. A traced solve
# gives NaN where the two differ.
_if_settled(g, y) = g
function _next_value!(y, g, r, g0, r0)
    θ = _mixing(r, r0)
    y .= g .- θ .* (g .- g0)
    below = _reduce((a, b) -> a < 0 <= b, |, y, g)
    below && copyto!(y, g)
    return nothing
end
# The weight on the last value that makes the change over a pass smallest.
function _mixing(r::AbstractArray{<:_IEEEFloat}, r0)
    a = _reduce((x, x0) -> x * (x - x0), +, r, r0)
    b = _reduce((x, x0) -> abs2(x - x0), +, r, r0)
    θ = a / b
    return isfinite(θ) ? θ : zero(θ)
end
# The derivatives an AD number type carries settle only as the passes add up,
# and the values settle first, so it takes plain passes.
_mixing(r, r0) = zero(_primal_type(eltype(r)))
# Whether the pass changed no value by more than rounding, or gave a NaN.
function _fixed_found(r, g)
    change = _reduce(_size, max, r)
    return !(change > _solve_tol(eltype(g)) * _reduce(_size, max, g))
end
_size(x) = abs(x)
# `mapreduce`, as a loop in host memory, where it allocates over two arrays.
function _reduce(f::F, op::O, xs::Vararg{AbstractVector, N}) where {F, O, N}
    _on_gpu(first(xs)) && return mapreduce(f, op, xs...)
    acc = f(map(first, xs)...)
    for k in 2:length(first(xs))
        acc = op(acc, f(map(x -> @inbounds(x[k]), xs)...))
    end
    return acc
end

# One pass of the step: the values `g` after the cases of `y` on their own
# step join `b`, from the state `s0` into `ss`, views of `s`.
function _step_pass!(g, y, m::_SolvedStep, b, s, s0, ss, p, q, t)
    isempty(s) || copyto!(s, s0)
    _own_pressure!(q, p, m, y, t)
    g .= b .+ q
    _stages!(m.modifiers, ss, g, t)
    return nothing
end
function forward!(m::_SolvedStep, ::Step, v, s, t)
    b, s0, p, q = copy(v), copy(s), similar(v), similar(v)
    ss = _parts_state(m.modifiers, s, length(v))
    fill!(v, zero(eltype(v)))
    settled = _solve_fixed!(_step_pass!, v, m, b, s, s0, ss, p, q, t)
    settled || fill!(v, _largest(first(v)))
    return nothing
end

# With `y` known the step is `M(x, s)` at `x = v + R C (w y)`. The cotangent of
# `y` is the fixed point of `ȳ′ = ȳ + (R C w)ᵀ x̄`, with `x̄` the cotangent the
# modifiers give `x` from `ȳ′`. The parameters take theirs once it has settled.
function pullback!(grads, m::_SolvedStep, ::Step, v, s, t)
    S = length(v)
    ms, y, v̄, s̄ = m.modifiers, grads.out, grads.v, grads.s
    p, q, p̄, q̄ = similar(v̄), similar(v̄), similar(v̄), similar(v̄)
    _own_pressure!(q, p, m, y, t)
    x = v .+ q
    rec = _stage_inputs(ms, _parts_state(ms, copy(s), S), x, t)
    ȳ, s̄0, s̄s = copy(v̄), copy(s̄), _parts_state(ms, s̄, S)
    _solve_fixed!(
        _step_pass_back!, v̄, m, ȳ, s̄, s̄0, s̄s, rec, p, p̄, q̄, x, y, t
    )
    isempty(s̄) || copyto!(s̄, s̄0)
    _inputs_back!(ms, _part_mirrors(grads.piece, ms), rec, s̄s, v̄, t, y)
    _own_pressure_back!(p̄, q̄, grads.piece, m, v̄, p, y, t)
    return nothing
end
function _step_pass_back!(
        g, total, m::_SolvedStep, ȳ, s̄, s̄0, s̄s, rec, p, p̄, q̄, x̄, y, t
    )
    isempty(s̄) || copyto!(s̄, s̄0)
    copyto!(x̄, total)
    none = _mirrors_of(nothing, m.modifiers)
    _inputs_back!(m.modifiers, none, rec, s̄s, x̄, t, y)
    _own_pressure_back!(p̄, q̄, nothing, m, x̄, p, y, t)
    _scale_by!(g, m.weight, p̄, t)
    g .+= ȳ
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
    _scale_by!(q̄, m.gain, x̄, t)
    if m̄ !== nothing
        q = similar(q̄)
        _mix!(q, m.coupling, p, t)
        _param_back!(cotangent(m̄, :gain), m.gain, q, x̄, t)
    end
    _mix_back!(p̄, cotangent(m̄, :coupling), m.coupling, q̄, p, t)
    m̄ === nothing || _param_back!(cotangent(m̄, :weight), m.weight, y, p̄, t)
    return nothing
end
# Add the cotangent `a[k] b[k]` of the parameter `x` at each stratum.
_param_back!(::Nothing, x, a, b, t) = nothing
function _param_back!(x̄, x, a, b, t)
    n = length(a)
    accs = _accumulators(Serial(), a, n, n, _param_slots(x̄, x))
    _reduce_blocks!(_params_body!, accs, n, x, a, b, t)
    _reduce!(accs)
    return nothing
end
function _params_body!(ks, acc, x, a, b, t)
    x̄ = _unown(acc)
    for k in ks
        @inbounds add_param!(x̄, x, a[k] * b[k], k, t)
    end
    return nothing
end
function _mix_back!(p̄, C̄, C::_PointwiseCoupling, q̄, p, t)
    _param_back!(_own_mirror(C̄, C), _own_factor(C), q̄, p, t)
    _scale_by!(p̄, _own_factor(C), q̄, t)
    return nothing
end
function _mix!(q, R::_DayRoutes, p, t)
    x, z = similar(p), similar(q)
    fill!(q, zero(eltype(q)))
    _tuples_foreach(R.couplings, R.weights) do C, w
        _scale_by!(x, w, p, t)
        _mix!(z, C, x, t)
        q .+= z
        return nothing
    end
    return nothing
end
function _mix_back!(p̄, C̄, R::_DayRoutes, q̄, p, t)
    x, x̄ = similar(p), similar(p̄)
    fill!(p̄, zero(eltype(p̄)))
    C̄s = _mirrors_of(cotangent(C̄, :couplings), R.couplings)
    w̄s = _mirrors_of(cotangent(C̄, :weights), R.weights)
    _tuples_foreach(R.couplings, R.weights, C̄s, w̄s) do C, w, C̄r, w̄
        _scale_by!(x, w, p, t)
        _mix_back!(x̄, C̄r, C, q̄, x, t)
        _param_back!(w̄, w, p, x̄, t)
        _scale_by!(x̄, w, x̄, t)
        p̄ .+= x̄
        return nothing
    end
    return nothing
end
_own_mirror(C̄, C::UniformScaling) = cotangent(C̄, :λ)
_own_mirror(C̄, C::Diagonal) = cotangent(C̄, :diag)
function _mix_back!(p̄, C̄, C, q̄, p, t)
    fill!(p̄, zero(eltype(p̄)))
    _pressure_back!(p̄, C̄, C, q̄, p, t)
    return nothing
end

# == One stratum's step ==

blocks(::_SolvedStratum{NS}) where {NS} = (1, NS)
# How many of the state entries `s` the first of the modifiers takes.
_split_states(m, s::Tuple) = _split_states(_own_states(m), s)
function _split_states(::Val{n}, s::Tuple) where {n}
    N = length(s)
    return ntuple(i -> s[i], Val(n)), ntuple(i -> s[n + i], Val(N - n))
end
# The modifiers' steps on one stratum's value and state.
@inline _stratum_stages(::Tuple{}, v, s::Tuple{}, t, k) = v, ()
@inline function _stratum_stages(ms::Tuple, v, s::Tuple, t, k)
    m = first(ms)
    here, rest = _split_states(m, s)
    v′, here′ = _stratum_stage(Val(_strata_loop(m)), m, v, here, t, k)
    y, rest′ = _stratum_stages(Base.tail(ms), v′, rest, t, k)
    return y, (here′..., rest′...)
end
@inline function _stratum_stage(::Val{true}, m, v, s, t, k)
    v′, s′ = _step(m, v, only(s), t, k)
    return v′, (s′,)
end
@inline function _stratum_stage(::Val{false}, m, v, s, t, k)
    v′, s′ = _block_step(m, (v,), s, t, k)
    return only(v′), s′
end
@inline function _stratum_back(
        ::Tuple{}, m̄s, v, s::Tuple{}, v̄, s̄::Tuple{}, t, k
    )
    return v̄, ()
end
@inline function _stratum_back(ms::Tuple, m̄s, v, s::Tuple, v̄, s̄::Tuple, t, k)
    m, loop = first(ms), Val(_strata_loop(first(ms)))
    here, rest = _split_states(m, s)
    herē, rest̄ = _split_states(m, s̄)
    v′, _ = _stratum_stage(loop, m, v, here, t, k)
    v̄′, rest̄ = _stratum_back(
        Base.tail(ms), Base.tail(m̄s), v′, rest, v̄, rest̄, t, k
    )
    v̄, herē = _stratum_stage_back(
        loop, m, first(m̄s), v, here, v̄′, herē, v′, t, k
    )
    return v̄, (herē..., rest̄...)
end
@inline function _stratum_stage_back(::Val{true}, m, m̄, v, s, v̄, s̄, y, t, k)
    out = _wants_output(m) ? (y,) : nothing
    g = _with_step_output((; piece = m̄, v = v̄, s = only(s̄)), out, 1)
    v̄′, s̄′ = _step_pullback(g, m, v, only(s), t, k)
    return v̄′, (s̄′,)
end
@inline function _stratum_stage_back(::Val{false}, m, m̄, v, s, v̄, s̄, y, t, k)
    v̄′, s̄′ = _block_back((; piece = m̄, v = (v̄,), s = s̄), m, (v,), s, t, k)
    return only(v̄′), s̄′
end

# `R c w` at stratum `k`.
_day_factor(m::_SolvedStratum, k, t) = param(m.gain, k, t) *
    param(_own_factor(m.coupling), k, t) * param(m.weight, k, t)

# The fixed point by the secant method, from the value without the modifiers.
@inline function _solve_stratum(m::_SolvedStratum, v, s::Tuple, t, k)
    d = _day_factor(m, k, t)
    pass(y) = first(_stratum_stages(m.modifiers, v + d * y, s, t, k))
    passes, every = _solve_passes(typeof(d * v))
    every && return _take_passes(pass, v, passes)
    y0 = d < 1 ? v / (1 - d) : zero(v)
    y = pass(y0)
    r0 = y - y0
    for _ in 1:passes
        g = pass(y)
        r = g - y
        done = !(_size(r) > _secant_tol(typeof(g)) * _size(g))
        θ = _secant(r, r0)
        y, y0, r0 = _above_zero(g - θ * (g - (y0 + r0)), g), y, r
        done && return y
    end
    return _largest(v)
end
@inline function _take_passes(pass::F, y, passes) where {F}
    for _ in 1:(passes - 1)
        y = pass(y)
    end
    return _if_settled(pass(y), y)
end
function _secant(r::_IEEEFloat, r0)
    θ = r / (r - r0)
    return isfinite(θ) ? θ : zero(θ)
end
_secant(r, r0) = zero(_primal_type(typeof(r)))
# The error of a secant value is about the product of the last two changes.
_secant_tol(::Type{T}) where {T <: _IEEEFloat} = sqrt(eps(T))
_secant_tol(::Type{T}) where {T} = _solve_tol(T)
_above_zero(y, g) = y < 0 <= g ? g : y

function _solved_step(m, v, s::Tuple, t, k)
    y = _solve_stratum(m, v, s, t, k)
    last(_solve_passes(typeof(y))) ||
        _primal_value(y) < _primal_value(_largest(y)) ||
        return y, map(x -> oftype(x, NaN), s)
    return _stratum_stages(m.modifiers, v + _day_factor(m, k, t) * y, s, t, k)
end
# The step is linear in the cotangents, so that of its value, `ȳ + d v̄(ȳ)`,
# comes from two passes.
function _solved_back(grads, m, v, s::Tuple, ȳ, s̄::Tuple, y, t, k)
    ms, m̄ = m.modifiers, grads.piece
    R, w, d = param(m.gain, k, t), param(m.weight, k, t), _day_factor(m, k, t)
    x, none = v + d * y, _mirrors_of(nothing, ms)
    a = first(_stratum_back(ms, none, x, s, one(ȳ), map(zero, s̄), t, k))
    b = first(_stratum_back(ms, none, x, s, zero(ȳ), s̄, t, k))
    total = (ȳ + d * b) / (1 - d * a)
    v̄, s̄′ = _stratum_back(ms, _part_mirrors(m̄, ms), x, s, total, s̄, t, k)
    if m̄ !== nothing
        c = param(_own_factor(m.coupling), k, t)
        _add_param_of!(cotangent(m̄, :gain), m.gain, c * w * y * v̄, k, t)
        _add_param_of!(cotangent(m̄, :weight), m.weight, R * c * y * v̄, k, t)
        _coef_back!(cotangent(m̄, :coupling), m.coupling, R * w * y * v̄, k)
    end
    return v̄, s̄′
end
_add_param_of!(::Nothing, x, v, k, t) = nothing
_add_param_of!(x̄, x, v, k, t) = add_param!(x̄, x, v, k, t)

function _step(m::_SolvedStratum, v, s, t, k)
    y, s′ = _solved_step(m, v, (s,), t, k)
    return y, only(s′)
end
function _step_pullback(grads, m::_SolvedStratum, v, s, t, k)
    v̄, s̄ = _solved_back(
        grads, m, v, (s,), grads.v, (grads.s,), grads.out, t, k
    )
    return v̄, only(s̄)
end
function _block_step(m::_SolvedStratum, v::Tuple, s::Tuple, t, g)
    y, s′ = _solved_step(m, only(v), s, t, g)
    return (y,), s′
end
function _block_back(grads, m::_SolvedStratum, v::Tuple, s::Tuple, t, g)
    y = _solve_stratum(m, only(v), s, t, g)
    v̄, s̄ = _solved_back(grads, m, only(v), s, only(grads.v), grads.s, y, t, g)
    return (v̄,), s̄
end
