# Kernels computed from coefficients: a `Derived` maps coefficients entry by
# entry and a `Survival` takes each cohort's survival through the lags
# against a hazard.

# == Survival ==

@doc raw"""
The survival of each cohort through each lag of a kernel against a hazard.

Inside a kernel `TimeVarying(s, Primary())`, the weight on lag ``l`` of
cohort ``\tau`` in stratum ``k`` is

```math
s_{k,l}(\tau) = \prod_{j = \max(f, l_0)}^{l} \big(1 - \eta_{k,j}(\tau)\big),
```

where ``\eta_{k,j}(\tau)`` is the hazard at lag ``j``, any argument of a
[`Derived`](@ref) kernel read as there, ``f`` = `from` (0 by default) is the
first lag the hazard acts at and ``l_0`` is the kernel's first lag (0 in
a [`Convolution`](@ref), 1 in a [`Recurrence`](@ref)).
Lags before `from` have survival one.
A hazard below 0 or above 1 makes the survival `NaN` from its lag on.
The share of a cohort that has left by each lag, its cumulative
distribution, is `1 - Survival(hazard)`, and
`kernel_weights(TimeVarying(1 - Survival(hazard), Primary()), n)` returns
it as a table for `n` cohorts.
A hazard that changes with calendar time is `TimeVarying(h)`, read at the
time ``\tau + j`` each lag lands; one that changes with the lag is a vector
of lag weights.

This is the [`Recurrence`](@ref) `Recurrence([1])` with gain ``1 - \eta``
and a history of one, run over each cohort's lags, computed as part of the
kernel: one pass per cohort forward, and one back.

# Arguments
- `hazard`: the hazard, any argument of a `Derived` kernel.

# Keyword Arguments
- `from`: the first lag the hazard acts at, `0` by default.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
# Cohorts confirmed from the step after entry at a hazard `h` per step, and
# still present with probability `S[l + 1]` at lag `l`.
h = [0.1, 0.2, 0.3, 0.4]
S = [1.0, 0.8, 0.5]
confirmed = S * (1 - CR.Survival(TimeVarying(h); from = 1))
CR.kernel_weights(TimeVarying(confirmed, CR.Primary()), 2)

# output

3×2 Matrix{Float64}:
 0.0   0.0
 0.16  0.24
 0.22  0.29
```
"""
struct Survival{H}
    "The hazard."
    hazard::H
    "The first lag the hazard acts at."
    from::Int
    function Survival(::_Checked, hazard::H, from::Integer) where {H}
        _check_coefficient(hazard)
        from >= 0 || throw(
            ArgumentError(
                "from is the first lag the hazard acts at, at least 0; " *
                    "got $from"
            )
        )
        return new{H}(hazard, Int(from))
    end
end
Survival(hazard; from::Integer = 0) = Survival(_Checked(), hazard, from)

@doc raw"""
Return the `Survival` rebuilt from its fields, as `constructorof` gives it.
"""
_survival_flat(hazard, from) = Survival(_Checked(), hazard, from)
ConstructionBase.constructorof(::Type{<:Survival}) = _survival_flat

# == Coefficients ==

# A kernel computed from coefficients, and the kernel it is part of.
const _Computed = Union{Derived, Survival, LagMap}
const _ComputedKernel = TimeVarying{Primary, <:_Computed}
_over_time(::_Computed) = true

# The coefficients a computed kernel reads: numbers, lag weights, values per
# stratum or per time, and other computed weights. An array coefficient's
# entries are real numbers (`_real_entries`).
const _TimeAxis = Union{
    AbstractVector{<:Number}, PerStratum{<:AbstractMatrix{<:Number}},
}
const _ArrayCoefficient = Union{
    AbstractVector{<:Number}, PerStratum{<:AbstractVecOrMat{<:Number}},
    TimeVarying{<:Any, <:Union{_TimeAxis, _Piecewise{<:_TimeAxis}}},
}
const _Coefficient = Union{Real, _ArrayCoefficient, _Computed}
@doc raw"""
Throw an error unless `x` is a coefficient a computed kernel reads, with real
entries and one-based axes for an array.
"""
function _check_coefficient(x::_ArrayCoefficient)
    _real_entries(_array(x)) || _coefficient_error(x)
    _require_one_based(_array(x))
    return nothing
end
_check_coefficient(x::_Computed) = nothing
_check_coefficient(x::Real) = nothing
_check_coefficient(x) = _coefficient_error(x)
const _COEFFICIENTS = "a number, a vector of lag weights, a PerStratum " *
    "vector or matrix, a TimeVarying vector or PerStratum matrix (with or " *
    "without Primary(), or given by change points), a Derived, a Survival, " *
    "Increments or Normalised"
@doc raw"""
Throw the error that `x` is not a coefficient a computed kernel reads.
"""
@noinline function _coefficient_error(x)
    throw(
        ArgumentError(
            "a computed kernel reads $_COEFFICIENTS; got $(_describe(x))"
        )
    )
end

# Which use it is checked where the `Derived` is used.
struct _DerivedArg end
@noinline function _param_error(::_DerivedArg, x)
    throw(
        ArgumentError(
            "a Derived argument is a kernel coefficient ($_COEFFICIENTS) " *
                "or a modifier parameter (one value, PerStratum, " *
                "TimeVarying, TimeVarying(PerStratum), Derived or Recent); " *
                "got $(_describe(x))"
        )
    )
end
_check_param(n::_DerivedArg, x::TimeVarying{Primary}) = _param_error(n, x)
@doc raw"""
Check `x` as an argument of a `Derived`: a kernel coefficient, or else a
modifier parameter.
"""
function _check_argument(x::_Coefficient)
    x isa _ArrayCoefficient && !_real_entries(_array(x)) &&
        _param_error(_DerivedArg(), x)
    return _check_coefficient(x)
end
_check_argument(x) = (_check_param(_DerivedArg(), x); nothing)

@doc raw"""
Check that every argument of computed kernel `x` is a coefficient it reads.
"""
_check_kernel_args(x) = _check_coefficient(x)
_check_kernel_args(x::Derived) = (map(_check_kernel_args, x.args); nothing)
_check_kernel_args(x::Survival) = _check_kernel_args(x.hazard)
_check_kernel_args(x::LagMap) = _check_kernel_args(x.x)

@doc raw"""
Return the time a coefficient is read at for lag `l` of cohort `τ`: the cohort's
own time, or the time the weight lands.
"""
_time(::TimeVarying{Primary}, τ, l) = τ
_time(::TimeVarying{Secondary}, τ, l) = τ + l

@doc raw"""
Return the number of lags coefficient `x` sets, `0` for none.
"""
_coef_lags(x) = 0
_coef_lags(x::AbstractVector) = length(x)
_coef_lags(x::PerStratum{<:AbstractMatrix}) = size(x.x, 2)
_coef_lags(x::Derived) = _joined(_coef_lags, x.args, "lags")
_coef_lags(x::Survival) = _coef_lags(x.hazard)
_coef_lags(x::LagMap) = _coef_lags(x.x)
@doc raw"""
Return the number of strata coefficient `x` sets, `0` for none.
"""
_coef_strata(x) = 0
_coef_strata(x::PerStratum) = size(x.x, 1)
_coef_strata(x::TimeVarying{<:Any, <:PerStratum}) = size(x.x.x, 1)
_coef_strata(x::_TVPiecewise) = _coef_strata(_values(x))
_coef_strata(x::Derived) = _joined(_coef_strata, x.args, "strata")
_coef_strata(x::Survival) = _coef_strata(x.hazard)
_coef_strata(x::LagMap) = _coef_strata(x.x)
# One tuple entry at a time, so arguments of mixed types infer.
@doc raw"""
Return the count that `f` gives the arguments `args` of a `Derived`, throwing an
error when two nonzero counts of `what` differ.
"""
_joined(f::F, ::Tuple{}, what) where {F} = 0
function _joined(f::F, args::Tuple, what) where {F}
    n, m = f(first(args)), _joined(f, Base.tail(args), what)
    n == 0 || m == 0 || n == m || throw(
        DimensionMismatch("the arguments of a Derived have $n and $m $what")
    )
    return max(n, m)
end

@doc raw"""
Return whether a coefficient of type `T` has a strata axis, whose count
`_coef_strata` then gives, from the type alone so the kernel's shape infers.
"""
_stratified_type(::Type) = false
_stratified_type(::Type{<:PerStratum}) = true
_stratified_type(::Type{<:TimeVarying{<:Any, <:PerStratum}}) = true
function _stratified_type(
        ::Type{<:TimeVarying{<:Any, <:_Piecewise{<:PerStratum}}}
    )
    return true
end
_stratified_type(::Type{<:Survival{H}}) where {H} = _stratified_type(H)
_stratified_type(::Type{<:Increments{X}}) where {X} = _stratified_type(X)
_stratified_type(::Type{<:Normalised{X}}) where {X} = _stratified_type(X)
function _stratified_type(::Type{<:Derived{F, A}}) where {F, A}
    return any(_stratified_type, fieldtypes(A))
end
# After its helpers: a generator sees only the methods defined before it.
@doc raw"""
Return whether coefficient `x` has a strata axis, fixed at compile time from its
type.
"""
@generated _stratified(x) = _stratified_type(x)

function _check_kernel_shape(k::_ComputedKernel)
    _check_kernel_args(k.x)
    _coef_lags(k.x) > 0 || throw(
        ArgumentError(
            "a computed kernel takes its lags from an argument with a lag " *
                "axis, such as a vector of lag weights; got none"
        )
    )
    _coef_strata(k.x)
    return nothing
end
function _check_kernel_shape(k::TimeVarying{Secondary, <:_Computed})
    throw(
        ArgumentError(
            "a computed kernel is indexed by cohort: TimeVarying(w, Primary())"
        )
    )
end
_nlags(k::_ComputedKernel) = _coef_lags(k.x)
function _check_kernel_strata(x::_Computed, S)
    n = _coef_strata(x)
    n == 0 || n == S || throw(
        DimensionMismatch("the kernel has $n strata but the input has $S")
    )
    return nothing
end
function _check_kernel_times(k::_ComputedKernel, stop)
    _check_coef_times(k.x, stop, stop)
    return _check_lag_times(k.x, stop, 0)
end

_check_kernel_ends(k::_ComputedKernel, stop) = _check_coef_ends(k.x, stop)

@doc raw"""
Check that no coefficient in `x` indexed by cohort covers a cohort after `stop`.
One indexed by time may, since a total reads the times its lags reach.
"""
_check_coef_ends(x, stop) = nothing
function _check_coef_ends(x::TimeVarying{Primary}, stop)
    return _check_ends(_extent(_array(x)), stop)
end
_check_coef_ends(x::_TVPiecewise{Primary}, stop) = nothing
function _check_coef_ends(x::Derived, stop)
    foreach(a -> _check_coef_ends(a, stop), x.args)
    return nothing
end
_check_coef_ends(x::Survival, stop) = _check_coef_ends(x.hazard, stop)
_check_coef_ends(x::LagMap, stop) = _check_coef_ends(x.x, stop)

@doc raw"""
Check that each time-varying coefficient in `x` covers the cohorts up to `n` and
the times up to `last` that the weights read.
"""
_check_coef_times(x, n, last) = nothing
function _check_coef_times(x::TimeVarying{Primary}, n, last)
    return _check_covers(:kernel, _extent(_array(x)), n)
end
function _check_coef_times(x::TimeVarying{Secondary}, n, last)
    return _check_covers(:kernel, _extent(_array(x)), last)
end
# Change points hold their last value, so they cover every time.
_check_coef_times(x::_TVPiecewise{Primary}, n, last) = nothing
_check_coef_times(x::_TVPiecewise{Secondary}, n, last) = nothing
function _check_coef_times(x::Derived, n, last)
    map(a -> _check_coef_times(a, n, last), x.args)
    return nothing
end
_check_coef_times(x::Survival, n, last) = _check_coef_times(x.hazard, n, last)
_check_coef_times(x::LagMap, n, last) = _check_coef_times(x.x, n, last)
@doc raw"""
Check that the coefficients a total in `x` reads cover every lag of each cohort:
for lags from `o`, the times up to `n + L - 1 + o`.
"""
_check_lag_times(x, n, o) = nothing
function _check_lag_times(x::Derived, n, o)
    foreach(a -> _check_lag_times(a, n, o), x.args)
    return nothing
end
_check_lag_times(x::Survival, n, o) = _check_lag_times(x.hazard, n, o)
_check_lag_times(x::Increments, n, o) = _check_lag_times(x.x, n, o)
function _check_lag_times(x::Normalised, n, o)
    _check_coef_times(x.x, n, n + _coef_lags(x.x) - 1 + o)
    return _check_lag_times(x.x, n, o)
end

# A computed kernel is differentiated by its own reverse pass unless a map
# holds floats of its own.
_kernel_adjoint(k::_ComputedKernel) = _derived_local(k)
function _no_adjoint_kernel(k::_ComputedKernel)
    _derived_local(k) && return ()
    return ("the kernel has a Derived map that holds floats",)
end

@doc raw"""
Return the first array coefficient `x` reads, or `nothing`; on a device, the
weights and the walks' scratch are allocated like it.
"""
_coef_array(x) = nothing
_coef_array(x::AbstractArray) = x
_coef_array(x::Union{PerStratum, TimeVarying}) = _coef_array(x.x)
_coef_array(x::_Piecewise) = _coef_array(x.x)
_coef_array(x::Survival) = _coef_array(x.hazard)
_coef_array(x::LagMap) = _coef_array(x.x)
_coef_array(x::Derived) = _first_known(map(_coef_array, x.args))
@doc raw"""
Return the first entry of tuple `a` that is not `nothing`, or `nothing` when
there is none.
"""
_first_known(::Tuple{}) = nothing
_first_known(a::Tuple{Nothing, Vararg}) = _first_known(Base.tail(a))
_first_known(a::Tuple) = first(a)

# == Change points, made dense for a call ==

# A call's fill reads coefficients given by change points as the dense
# coefficient over the times `1:last` it reads, so the walks run as they do
# on arrays; the reverse pass folds the dense cotangent back onto the
# segments. A coefficient without change points is passed through.
@doc raw"""
Return whether a coefficient of type `T` holds a coefficient given by change
points, from the type.
"""
_pieces_type(::Type) = false
_pieces_type(::Type{<:_TVPiecewise}) = true
_pieces_type(::Type{<:Survival{H}}) where {H} = _pieces_type(H)
_pieces_type(::Type{<:Increments{X}}) where {X} = _pieces_type(X)
_pieces_type(::Type{<:Normalised{X}}) where {X} = _pieces_type(X)
function _pieces_type(::Type{<:Derived{F, A}}) where {F, A}
    return any(_pieces_type, fieldtypes(A))
end
@doc raw"""
Return whether coefficient `x` holds a coefficient given by change points, fixed
at compile time from its type.
"""
@generated _has_pieces(x) = _pieces_type(x)

# The dense coefficient is built again in the reverse pass rather than kept:
# it is one array over the times read, small beside the weights.
@doc raw"""
Return computed kernel `k` with its coefficients given by change points made
dense over the times `1:last`, or `k` when it has none.
"""
function _densified(k::_ComputedKernel, last)
    return _has_pieces(k.x) ? TimeVarying{Primary}(_dense_coef(k.x, last)) : k
end
@doc raw"""
Return coefficient `x` with any change points made dense over the times
`1:last`.
"""
_dense_coef(x, last) = x
# Typed on their parts, so each rebuild infers its arguments.
function _dense_coef(x::Survival{H}, last::Integer) where {H}
    return Survival(_dense_coef(x.hazard::H, last); from = x.from)
end
function _dense_coef(x::Increments{X}, last::Integer) where {X}
    return Increments(_dense_coef(x.x::X, _inner_span(x, last)))
end
function _dense_coef(x::Normalised{X}, last::Integer) where {X}
    return Normalised(_dense_coef(x.x::X, _inner_span(x, last)))
end
@doc raw"""
Return the last time lag map `x` reads the kernel inside at: a total reads every
lag of the last cohort, one step on for a recurrence's offset.
"""
_inner_span(::Increments, last) = last
_inner_span(x::Normalised, last) = last + _coef_lags(x.x) + 1
function _dense_coef(x::Derived{F, A}, last::Integer) where {F, A}
    return Derived(x.f, map(a -> _dense_coef(a, last), x.args::A))
end
function _dense_coef(x::_TVPiecewise{I}, last) where {I}
    V = _array(x.x)
    n = max(last, 1)
    D = _zeros(V, eltype(V), size(V)[1:(end - 1)]..., n)
    starts = _host_ints(x.x.starts)
    for j in eachindex(starts)
        a, b = _span(starts, j, 1, n)
        a <= b && _copy_segment!(D, a:b, V, j)
    end
    return TimeVarying{I}(x.x.x isa PerStratum ? PerStratum(D) : D)
end
_host_ints(s::Array) = s
_host_ints(s::AbstractVector) = Array(s)
function _copy_segment!(D::AbstractVector, ts, V, j)
    D[ts] .= view(V, j:j)
    return nothing
end
function _copy_segment!(D::AbstractMatrix, ts, V, j)
    D[:, ts] .= view(V, :, j:j)
    return nothing
end
@doc raw"""
Call `f(t, j)` for each time `t` in `1:n` and its segment `j` of change points
`p`.
"""
function _each_segment(f::F, p::_Piecewise, n) where {F}
    starts = _host_ints(p.starts)
    j = 1
    for t in 1:n
        while j < length(starts) && starts[j + 1] <= t
            j += 1
        end
        f(t, j)
    end
    return nothing
end

@doc raw"""
Return the mirror of the dense coefficients from the mirror `x̄` of the kernel's
coefficients: a zero array for each made dense, and the coefficient's own mirror
elsewhere.
"""
function _densified_mirror(x̄, k::_ComputedKernel, last)
    return _has_pieces(k.x) ? _dense_mirror_of(x̄, k.x, last) : x̄
end
@doc raw"""
Return the mirror of coefficient `x` made dense over the times `1:last`, from
its mirror `x̄`.
"""
_dense_mirror_of(x̄, x, last) = x̄
function _dense_mirror_of(x̄, x::Survival, last)
    x̄ === nothing && return nothing
    h̄ = _dense_mirror_of(cotangent(x̄, :hazard), x.hazard, last)
    return (; hazard = h̄)
end
function _dense_mirror_of(x̄, x::LagMap, last)
    x̄ === nothing && return nothing
    return (
        ; x = _dense_mirror_of(cotangent(x̄, :x), x.x, _inner_span(x, last)),
    )
end
function _dense_mirror_of(x̄, x::Derived, last)
    x̄ === nothing && return nothing
    ā = cotangent(x̄, :args)
    ā === nothing && return x̄
    d̄ = map((b, a) -> _dense_mirror_of(b, a, last), Tuple(ā), x.args)
    return (; args = d̄)
end
function _dense_mirror_of(x̄, x::_TVPiecewise, last)
    _values_cotangent(x̄) === nothing && return nothing
    V = _array(x.x)
    D = fill!(
        similar(V, size(V)[1:(end - 1)]..., max(last, 1)), zero(eltype(V))
    )
    return x.x.x isa PerStratum ? (; x = (; x = D)) : (; x = D)
end

@doc raw"""
Sum each dense cotangent in `x̄d` onto the value of its time's segment in the
mirror `x̄`.
"""
function _fold_dense!(x̄, k::_ComputedKernel, x̄d)
    _has_pieces(k.x) && _fold!(x̄, k.x, x̄d)
    return nothing
end
@doc raw"""
Sum the dense cotangents `x̄d` of coefficient `x` onto the mirrors `x̄` of its
values given by change points.
"""
_fold!(x̄, x, x̄d) = nothing
function _fold!(x̄, x::Survival, x̄d)
    x̄ === nothing && return nothing
    return _fold!(cotangent(x̄, :hazard), x.hazard, cotangent(x̄d, :hazard))
end
function _fold!(x̄, x::LagMap, x̄d)
    x̄ === nothing && return nothing
    return _fold!(cotangent(x̄, :x), x.x, cotangent(x̄d, :x))
end
function _fold!(x̄, x::Derived, x̄d)
    x̄ === nothing && return nothing
    ā, d̄ = cotangent(x̄, :args), cotangent(x̄d, :args)
    (ā === nothing || d̄ === nothing) && return nothing
    foreach(_fold!, Tuple(ā), x.args, d̄)
    return nothing
end
function _fold!(x̄, x::_TVPiecewise, x̄d)
    x̄ === nothing && return nothing
    V̄ = _values_cotangent(x̄)
    V̄ === nothing || _fold_values!(V̄, x̄d.x, x.x)
    return nothing
end
@doc raw"""
Add each time's dense cotangent in `D̄` to the cotangent `V̄` of its segment's
value in change points `p`.
"""
function _fold_values!(V̄, D̄::AbstractVector, p)
    n = length(D̄)
    if _on_gpu(D̄)
        starts = _host_ints(p.starts)
        for j in eachindex(starts)
            a, b = _span(starts, j, 1, n)
            a > b && continue
            view(V̄, j:j) .+= sum(view(D̄, a:b))
        end
        return nothing
    end
    _each_segment((t, j) -> add_cotangent!(V̄, D̄[t], j), p, n)
    return nothing
end
function _fold_values!(V̄, D̄::NamedTuple, p)
    M, W = D̄.x, cotangent(V̄, :x)
    W === nothing && return nothing
    n = size(M, 2)
    if _on_gpu(M)
        starts = _host_ints(p.starts)
        for j in eachindex(starts)
            a, b = _span(starts, j, 1, n)
            a > b && continue
            view(W, :, j:j) .+= sum(view(M, :, a:b); dims = 2)
        end
        return nothing
    end
    _each_segment(p, n) do t, j
        for k in axes(M, 1)
            add_cotangent!(W, M[k, t], k, j)
        end
    end
    return nothing
end

# == The weights' values and cotangents ==

# An extension may give another array type for its own element types.
@doc raw"""
Return a scratch buffer of element type `T` and size `dims`, its entries written
before they are read.
"""
function _alloc(::Type{T}, dims::Vararg{Int, N}) where {T, N}
    return Array{T}(undef, dims...)
end
@doc raw"""
Return the last lag index of cohort `τ` whose weight lands by `last`, for lags
from `o`.
"""
_imax(τ, L, o, last) = clamp(last - τ - o + 1, 0, L)

# The call's checks fix every shape, so reads skip bounds checks.
@doc raw"""
Return the value of coefficient `x` on lag index `i` (lag `l`) of cohort `τ` in
stratum `k`, reading the walk's scratch `sc` where it needs.
"""
Base.@propagate_inbounds _value(x::Real, sc, k, i, τ, l) = x
Base.@propagate_inbounds _value(x::AbstractVector, sc, k, i, τ, l) = x[i]
Base.@propagate_inbounds function _value(
        x::PerStratum{<:AbstractVector}, sc, k, i, τ, l
    )
    return x.x[k]
end
Base.@propagate_inbounds function _value(
        x::PerStratum{<:AbstractMatrix}, sc, k, i, τ, l
    )
    return x.x[k, i]
end
Base.@propagate_inbounds function _value(
        x::TimeVarying{<:Any, <:AbstractVector}, sc, k, i, τ, l
    )
    return x.x[_time(x, τ, l)]
end
Base.@propagate_inbounds function _value(
        x::TimeVarying{<:Any, <:PerStratum{<:AbstractMatrix}}, sc, k, i, τ, l
    )
    return x.x.x[k, _time(x, τ, l)]
end
@inline function _value(x::Derived, sc, k, i, τ, l)
    return x.f(@inbounds(_values_at(x.args, sc, k, i, τ, l))...)
end

# One tuple entry at a time, so a tuple of mixed types infers.
@doc raw"""
Return the values of arguments `a` at an entry, each with its scratch in `sc`.
"""
_values_at(::Tuple{}, ::Tuple{}, k, i, τ, l) = ()
@inline Base.@propagate_inbounds function _values_at(
        a::Tuple, sc::Tuple, k, i, τ, l
    )
    v = _value(first(a), first(sc), k, i, τ, l)
    return (v, _values_at(Base.tail(a), Base.tail(sc), k, i, τ, l)...)
end

@doc raw"""
Add `v` to the cotangent of a coefficient's value at an entry, through its
mirror `x̄`; a `Survival` adds it to its scratch.
"""
Base.@propagate_inbounds function _add_value!(
        x̄, x::Real, sc, v, k, i, τ, l
    )
    return add_cotangent!(x̄, v)
end
Base.@propagate_inbounds function _add_value!(
        x̄, x::AbstractVector, sc, v, k, i, τ, l
    )
    return add_cotangent!(x̄, v, i)
end
Base.@propagate_inbounds function _add_value!(
        x̄, x::PerStratum{<:AbstractVector}, sc, v, k, i, τ, l
    )
    return add_cotangent!(cotangent(x̄, :x), v, k)
end
Base.@propagate_inbounds function _add_value!(
        x̄, x::PerStratum{<:AbstractMatrix}, sc, v, k, i, τ, l
    )
    return add_cotangent!(cotangent(x̄, :x), v, k, i)
end
Base.@propagate_inbounds function _add_value!(
        x̄, x::TimeVarying{<:Any, <:AbstractVector}, sc, v, k, i, τ, l
    )
    return add_cotangent!(cotangent(x̄, :x), v, _time(x, τ, l))
end
Base.@propagate_inbounds function _add_value!(
        x̄, x::TimeVarying{<:Any, <:PerStratum{<:AbstractMatrix}}, sc, v, k,
        i, τ, l
    )
    x̄x = cotangent(cotangent(x̄, :x), :x)
    return add_cotangent!(x̄x, v, k, _time(x, τ, l))
end
_add_value!(::Nothing, x::Derived, sc, v, k, i, τ, l) = nothing
# Unrolled over the arguments, so each reads its own mirror and scratch
# with a constant index.
@inline Base.@propagate_inbounds function _add_value!(
        x̄, x::Derived, sc, v, k, i, τ, l
    )
    _arg_mirrors(cotangent(x̄, :args), x.args) === nothing && return nothing
    ∂ = _partials(x.f, @inbounds _values_at(x.args, sc, k, i, τ, l))
    return _add_value_partials!(x̄, x, sc, v, ∂, k, i, τ, l)
end
@doc raw"""
Add `v` times each partial in `∂` of a `Derived` map at an entry to the
cotangent of its argument, through the mirror `x̄`.
"""
@generated function _add_value_partials!(
        x̄, x::Derived{F, A}, sc, v, ∂, k, i, τ, l
    ) where {F, A}
    calls = (
        :(
            @inbounds _add_value!(
                ā[$j], x.args[$j], sc[$j], v * ∂[$j], k, i, τ, l
            )
        ) for j in 1:fieldcount(A)
    )
    return quote
        $(Expr(:meta, :inline))
        ā = _arg_mirrors(cotangent(x̄, :args), x.args)
        ā === nothing && return nothing
        $(calls...)
        return nothing
    end
end

# == Masses from a hazard ==

# The increments of `c - S`, with `S` the survival of hazard `h`, are
# `h_l S_{l-1}`, with `c - 1` more at the first lag. As differences they
# would lose the digits of a small hazard beside a survival near one.
const _HazardMass = Increments{
    <:Derived{typeof(-), <:Tuple{Number, Survival}},
}
@doc raw"""
Return the survival that the masses `x` are of.
"""
_survival_of(x::_HazardMass) = x.x.args[2]
@doc raw"""
Return the mass at lag index `i` from the hazard `η` there and the survival
`prev` before it.
"""
@inline function _hazard_mass(x::_HazardMass, η, prev, i)
    # Through `-η`, which the survival's step also reads: dual numbers then
    # vectorise.
    c = first(x.x.args)
    return ifelse(i == 1, c - one(c), zero(c)) - (-η * prev)
end
@doc raw"""
Return the mirrors of the number and of the survival in the masses' mirror `x̄`,
each `nothing` when absent.
"""
@inline function _mass_mirrors(x̄, x::_HazardMass)
    ā = _arg_mirrors(cotangent(cotangent(x̄, :x), :args), x.x.args)
    return _first_mirror(ā), _first_mirror(_tail_mirrors(ā))
end

@doc raw"""
Throw the error that a kernel with a lag map fills only on the host.
"""
@noinline function _device_lag_map_error()
    throw(
        ArgumentError(
            "a kernel with Increments or Normalised fills on the host; " *
                "pass its coefficients as host arrays"
        )
    )
end

# == The weights as an array ==

@doc raw"""
Return the weights of `kernel` for `n` cohorts, lags from `o` and times up to
`last`, with the scratch its reverse pass reads.
"""
function _fill_kernel(
        kernel::_ComputedKernel, o, n, last, keep::Val = Val(true)
    )
    x = _densified(kernel, last).x
    n = max(n, 0)
    _check_coef_times(x, n, last)
    _check_lag_times(x, n, o)
    Tp = float(param_eltype(x))
    L = _coef_lags(x)
    ns = max(_coef_strata(x), 1)
    like = _coef_array(x)
    like === nothing || _check_device(like, x)
    _on_gpu(like) && _lag_mapped(x) && _device_lag_map_error()
    _on_gpu(like) && return _device_fill(x, like, Tp, ns, L, n, o, last)
    return _host_fill_kernel(Tp, x, ns, L, n, o, last, keep)
end

function _host_fill_kernel(::Type{Tp}, x, ns, L, n, o, last, keep) where {Tp}
    K = _weights_array(Val(_stratified(x)), Tp, ns, L, n)
    return _walk_fill!(K, x, o, last, keep)
end
@doc raw"""
Return a zero array of weights on `L` lags of `n` cohorts, with `ns` strata
first when the first argument is `Val(true)`.
"""
function _weights_array(::Val{false}, ::Type{Tp}, ns, L, n) where {Tp}
    return zeros(Tp, L, n)
end
function _weights_array(::Val{true}, ::Type{Tp}, ns, L, n) where {Tp}
    return zeros(Tp, ns, L, n)
end

const _Arithmetic = Union{typeof(+), typeof(-), typeof(*), typeof(/)}
@doc raw"""
Return whether a coefficient of type `T` has a map other than `+`, `-`, `*` and
`/`, from the type.
"""
_keeps_fill_type(::Type) = false
function _keeps_fill_type(::Type{<:Derived{F, A}}) where {F, A}
    return !(F <: _Arithmetic) || any(_keeps_fill_type, fieldtypes(A))
end
_keeps_fill_type(::Type{<:Survival{H}}) where {H} = _keeps_fill_type(H)
_keeps_fill_type(::Type{<:LagMap}) = false
# Its walk keeps one cohort's values at a time, so no walk of it is kept.
@doc raw"""
Return whether a coefficient of type `T` holds a lag map, from the type.
"""
_lag_mapped_type(::Type) = false
_lag_mapped_type(::Type{<:LagMap}) = true
_lag_mapped_type(::Type{<:Survival{H}}) where {H} = _lag_mapped_type(H)
function _lag_mapped_type(::Type{<:Derived{F, A}}) where {F, A}
    return any(_lag_mapped_type, fieldtypes(A))
end
@doc raw"""
Return whether coefficient `x` holds a lag map, fixed at compile time from its
type.
"""
@generated _lag_mapped(x) = _lag_mapped_type(x)
@doc raw"""
Return whether the fill of coefficient `x` is kept for the reverse pass, a
costly map without a lag map, fixed at compile time from its type.
"""
@generated _keeps_fill(x) = _keeps_fill_type(x) && !_lag_mapped_type(x)

@doc raw"""
Return the dense kernel of weights array `K`.
"""
_dense_kernel(K::AbstractMatrix) = TimeVarying{Primary}(K)
_dense_kernel(K::AbstractArray{<:Any, 3}) = TimeVarying{Primary}(PerStratum(K))
@doc raw"""
Return the mirror of a dense kernel from the cotangent `K̄` of its weights
array.
"""
_dense_mirror(::Nothing) = nothing
_dense_mirror(K̄::AbstractMatrix) = (; x = K̄)
_dense_mirror(K̄::AbstractArray{<:Any, 3}) = (; x = (; x = K̄))

@doc raw"""
Return the cotangent of the weights `K` to fill, or `nothing` when the kernel's
mirror `x̄` is absent.
"""
_weights_cotangent(::Nothing, K) = nothing
_weights_cotangent(x̄, K) = zero(K)

# == Arithmetic ==

# Arithmetic with a `Survival` or a lag map on either side lowers to
# `Derived`, for the four operations a kernel has closed-form partials for;
# the other side is any parameter, operand or computed kernel.
for op in (:+, :-, :*, :/), K in (:Survival, :LagMap)
    @eval begin
        function Base.$op(
                a::$K, b::Union{_Operand, _Computed, AbstractParameter}
            )
            return Derived($op, a, b)
        end
        function Base.$op(a::Union{_Operand, AbstractParameter}, b::$K)
            return Derived($op, a, b)
        end
    end
end
