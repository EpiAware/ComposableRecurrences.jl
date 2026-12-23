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
    return _SameDay(kernel, _check_param(:same_day, _as_param(_given(w))))
end

_nlags(k::_SameDay) = _nlags(k.kernel)
param_eltype(k::_SameDay) = param_eltype((k.kernel, k.weight))
_coef_array(k::_SameDay) = _coef_array(k.kernel)
_check_kernel_shape(k::_SameDay) = _check_kernel_shape(k.kernel)
function _describe(k::_SameDay)
    return string(
        _describe(k.kernel), " with ", _describe(k.weight), " on lag 0"
    )
end

# A division for each stratum adds the day's own cases. Strata that mix, or a
# modifier's step, would need a solve over all of them together.
function _check_parts(k::_SameDay, C, ms::Tuple)
    C isa _PointwiseCoupling && isempty(ms) || throw(
        ArgumentError(
            "same_day takes a recurrence whose strata do not mix, with no " *
                "modifiers"
        )
    )
    return _check_parts(k.kernel, C, ms)
end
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

Base.@constprop :aggressive @inline function _call_args(
        r::_SameDayRecurrence, gain, history, state, add, start, stop
    )
    gain, add, h, s0, τ0 = _run_args(
        _earlier_lags(r), gain, history, state, add, start
    )
    stop = _stop(stop, (:gain => _extent(gain), :add => _extent(add)))
    solve = (
        _input_param(_given(gain)), r.kernel.weight, _own_factor(r.coupling),
    )
    return (
            _day_input(_same_day_gain, stop, solve),
            _day_add(_input_param(_given(add)), stop, solve), h, s0, τ0,
        ), stop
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

# == Pressure ==

function _with_day_pressure(
        ::Val{true}, r::_SameDayRecurrence, out, args, joined
    )
    (; y, pressure) = out
    τ0 = Int(args[5])
    joined || return (;
        out..., pressure = _add_same_day(r, pressure, y, τ0),
    )
    # The pressure is zero over the history in front of the run.
    m = _seed_length(args[3])
    n = size(y, ndims(y))
    run = (m + 1):n
    q = _add_same_day(r, _time_slice(pressure, run), _time_slice(y, run), τ0)
    whole = cat(_time_slice(pressure, 1:m), q; dims = ndims(y))
    return (; out..., pressure = whole)
end

# The pressure of the earlier lags `q` with the day's own `c w y` added, for
# outputs `y` from time `τ0`.
_add_same_day(r, q, y, τ0) = q
function _add_same_day(r::_SameDayRecurrence, q, y, τ0)
    w, c = r.kernel.weight, _own_factor(r.coupling)
    n = size(y, ndims(y))
    return q .+ _day_values(c, y, τ0, n) .* _day_values(w, y, τ0, n) .* y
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
