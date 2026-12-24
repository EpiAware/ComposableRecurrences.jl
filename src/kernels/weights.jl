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

# == The weights, a block of cohorts at a time ==

# Cohort innermost, so a block's survival products run side by side. The
# reverse pass recomputes a block before taking its cotangent back, so no
# weight is stored past its block (`_fill_kernel` says when one keeps all).
const _BLOCK = 32

# `P` is whether the hazard has a strata axis; without one, row 1 serves all.
struct _SurvivalScratch{
        P, C, A <: AbstractArray{<:Any, 3}, V <: AbstractVector,
    }
    hazard::C
    S::A
    H::A
    S̄::A
    acc::V
    function _SurvivalScratch{P}(
            hazard::C, S::A, H::A, S̄::A, acc::V
        ) where {P, C, A, V}
        return new{P, C, A, V}(hazard, S, H, S̄, acc)
    end
end
# An extension may give another array type for its own element types.
@doc raw"""
Return a scratch buffer of element type `T` and size `dims`, its entries written
before they are read.
"""
function _alloc(::Type{T}, dims::Vararg{Int, N}) where {T, N}
    return Array{T}(undef, dims...)
end
@doc raw"""
Return the scratch that the `Survival`s and lag maps in `x` fill for a block of
`B` cohorts and `L` lags, or `nothing` when there are none.
"""
_scratch(x, ::Type, L, B = _BLOCK) = nothing
function _scratch(x::Derived, ::Type{Tp}, L, B = _BLOCK) where {Tp}
    return map(a -> _scratch(a, Tp, L, B), x.args)
end
function _scratch(x::Survival, ::Type{Tp}, L, B = _BLOCK) where {Tp}
    ns = max(_coef_strata(x.hazard), 1)
    return _SurvivalScratch{_stratified(x.hazard)}(
        _scratch(x.hazard, Tp, L, B), _alloc(Tp, B, L, ns),
        _alloc(Tp, B, L, ns), zeros(Tp, 0, 0, 0), zeros(Tp, B)
    )
end
# The forward fill keeps no cotangents.
@doc raw"""
Return scratch `sc` for the reverse pass, with its cotangents allocated and its
values and hazards shared.
"""
_back_scratch(sc) = nothing
_back_scratch(sc::Tuple) = map(_back_scratch, sc)
function _back_scratch(sc::_SurvivalScratch{P}) where {P}
    S̄ = zeros(eltype(sc.S), size(sc.S))
    return _SurvivalScratch{P}(_back_scratch(sc.hazard), sc.S, sc.H, S̄, sc.acc)
end
@doc raw"""
Return the row of scratch `sc` that stratum `k` reads: `1` without a strata
axis, else `k`.
"""
_row(sc::_SurvivalScratch{false}, k) = 1
_row(sc::_SurvivalScratch{true}, k) = k

@doc raw"""
Return the last lag index of cohort `τ` whose weight lands by `last`, for lags
from `o`.
"""
_imax(τ, L, o, last) = clamp(last - τ - o + 1, 0, L)

# Cohort `τ0 + b - 1`'s lag `i - 1 + o` lands at `τ0 + b + i + o - 2`.
@doc raw"""
Return how many of the `nb` cohorts from `τ0`, the first ones, have their weight
on lag index `i` (lags from `o`) land by `last`.
"""
_bmax(τ0, nb, i, o, last) = clamp(last - o - i - τ0 + 2, 0, nb)

@doc raw"""
Fill the scratch `sc` of every `Survival` and lag map in `x` for the `nb`
cohorts from `τ0`, inner ones first.
"""
_block!(x, sc, τ0, nb, o, last) = nothing
function _block!(x::Derived, sc, τ0, nb, o, last)
    _block_args!(x.args, sc, τ0, nb, o, last)
    return nothing
end
@doc raw"""
Fill the scratch of each argument in `args`, with its scratch in `sc`, for the
block.
"""
_block_args!(::Tuple{}, ::Tuple{}, τ0, nb, o, last) = nothing
function _block_args!(args::Tuple, sc::Tuple, τ0, nb, o, last)
    _block!(first(args), first(sc), τ0, nb, o, last)
    return _block_args!(Base.tail(args), Base.tail(sc), τ0, nb, o, last)
end
function _block!(x::Survival, sc, τ0, nb, o, last)
    _block!(x.hazard, sc.hazard, τ0, nb, o, last)
    (; S, H) = sc
    T = eltype(S)
    for k in axes(S, 3)
        for i in axes(S, 2)
            l = i - 1 + o
            bm = _bmax(τ0, nb, i, o, last)
            bm == 0 && break
            if l < x.from
                @inbounds for b in 1:bm
                    S[b, i, k] = one(T)
                end
            elseif i == 1
                @inbounds for b in 1:bm
                    v = _value(x.hazard, sc.hazard, k, i, τ0 + b - 1, l, b)
                    η = _in_unit(v)
                    H[b, i, k] = η
                    S[b, i, k] = one(T) - η
                end
            else
                @inbounds for b in 1:bm
                    v = _value(x.hazard, sc.hazard, k, i, τ0 + b - 1, l, b)
                    η = _in_unit(v)
                    H[b, i, k] = η
                    S[b, i, k] = S[b, i - 1, k] * (one(T) - η)
                end
            end
        end
    end
    return nothing
end

# The call's checks fix every shape, so reads skip bounds checks.
@doc raw"""
Return the value of coefficient `x` on lag index `i` (lag `l`) of cohort `τ` in
stratum `k`, reading entry `b` of the block's scratch `sc` where it needs.
"""
Base.@propagate_inbounds _value(x::Real, sc, k, i, τ, l, b) = x
Base.@propagate_inbounds _value(x::AbstractVector, sc, k, i, τ, l, b) = x[i]
Base.@propagate_inbounds function _value(
        x::PerStratum{<:AbstractVector}, sc, k, i, τ, l, b
    )
    return x.x[k]
end
Base.@propagate_inbounds function _value(
        x::PerStratum{<:AbstractMatrix}, sc, k, i, τ, l, b
    )
    return x.x[k, i]
end
Base.@propagate_inbounds function _value(
        x::TimeVarying{<:Any, <:AbstractVector}, sc, k, i, τ, l, b
    )
    return x.x[_time(x, τ, l)]
end
Base.@propagate_inbounds function _value(
        x::TimeVarying{<:Any, <:PerStratum{<:AbstractMatrix}}, sc, k, i, τ, l,
        b
    )
    return x.x.x[k, _time(x, τ, l)]
end
@inline function _value(x::Derived, sc, k, i, τ, l, b)
    return x.f(@inbounds(_values_at(x.args, sc, k, i, τ, l, b))...)
end
Base.@propagate_inbounds function _value(x::Survival, sc, k, i, τ, l, b)
    return sc.S[b, i, _row(sc, k)]
end

# One tuple entry at a time, so a tuple of mixed types infers.
@doc raw"""
Return the values of arguments `a` at an entry, each with its scratch in `sc`.
"""
_values_at(::Tuple{}, ::Tuple{}, k, i, τ, l, b) = ()
@inline Base.@propagate_inbounds function _values_at(
        a::Tuple, sc::Tuple, k, i, τ, l, b
    )
    v = _value(first(a), first(sc), k, i, τ, l, b)
    return (v, _values_at(Base.tail(a), Base.tail(sc), k, i, τ, l, b)...)
end

@doc raw"""
Add `v` to the cotangent of a coefficient's value at an entry, through its
mirror `x̄`; a `Survival` adds it to its scratch.
"""
Base.@propagate_inbounds function _add_value!(
        x̄, x::Real, sc, v, k, i, τ, l, b
    )
    return add_cotangent!(x̄, v)
end
Base.@propagate_inbounds function _add_value!(
        x̄, x::AbstractVector, sc, v, k, i, τ, l, b
    )
    return add_cotangent!(x̄, v, i)
end
Base.@propagate_inbounds function _add_value!(
        x̄, x::PerStratum{<:AbstractVector}, sc, v, k, i, τ, l, b
    )
    return add_cotangent!(cotangent(x̄, :x), v, k)
end
Base.@propagate_inbounds function _add_value!(
        x̄, x::PerStratum{<:AbstractMatrix}, sc, v, k, i, τ, l, b
    )
    return add_cotangent!(cotangent(x̄, :x), v, k, i)
end
Base.@propagate_inbounds function _add_value!(
        x̄, x::TimeVarying{<:Any, <:AbstractVector}, sc, v, k, i, τ, l, b
    )
    return add_cotangent!(cotangent(x̄, :x), v, _time(x, τ, l))
end
Base.@propagate_inbounds function _add_value!(
        x̄, x::TimeVarying{<:Any, <:PerStratum{<:AbstractMatrix}}, sc, v, k,
        i, τ, l, b
    )
    x̄x = cotangent(cotangent(x̄, :x), :x)
    return add_cotangent!(x̄x, v, k, _time(x, τ, l))
end
_add_value!(::Nothing, x::Derived, sc, v, k, i, τ, l, b) = nothing
_add_value!(::Nothing, x::Survival, sc, v, k, i, τ, l, b) = nothing
@inline Base.@propagate_inbounds function _add_value!(
        x̄, x::Survival, sc, v, k, i, τ, l, b
    )
    sc.S̄[b, i, _row(sc, k)] += v
    return nothing
end
# Unrolled over the arguments, so each reads its own mirror and scratch
# with a constant index.
@inline Base.@propagate_inbounds function _add_value!(
        x̄, x::Derived, sc, v, k, i, τ, l, b
    )
    _arg_mirrors(cotangent(x̄, :args), x.args) === nothing && return nothing
    ∂ = _partials(x.f, @inbounds _values_at(x.args, sc, k, i, τ, l, b))
    return _add_value_partials!(x̄, x, sc, v, ∂, k, i, τ, l, b)
end
@doc raw"""
Add `v` times each partial in `∂` of a `Derived` map at an entry to the
cotangent of its argument, through the mirror `x̄`.
"""
@generated function _add_value_partials!(
        x̄, x::Derived{F, A}, sc, v, ∂, k, i, τ, l, b
    ) where {F, A}
    calls = (
        :(
            @inbounds _add_value!(
                ā[$j], x.args[$j], sc[$j], v * ∂[$j], k, i, τ, l, b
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


# `η̄_i = -s_{i-1} a_i`, with `a` the survival's cotangent carried back
# along the lags.
@doc raw"""
Take the cotangents in scratch `sc` of the block's values back to the mirror
`x̄` of coefficient `x`, clearing them for the next block.
"""
_block_back!(x̄, x, sc, τ0, nb, o, last) = nothing
function _block_back!(x̄, x::Derived, sc, τ0, nb, o, last)
    ā = _arg_mirrors(cotangent(x̄, :args), x.args)
    ā === nothing && return nothing
    _block_back_args!(ā, x.args, sc, τ0, nb, o, last)
    return nothing
end
@doc raw"""
Take each argument's cotangents in its scratch in `sc` back to its mirror in
`ā`, for the block.
"""
_block_back_args!(::Tuple{}, ::Tuple{}, ::Tuple{}, τ0, nb, o, last) = nothing
function _block_back_args!(ā::Tuple, args::Tuple, sc::Tuple, τ0, nb, o, last)
    _block_back!(first(ā), first(args), first(sc), τ0, nb, o, last)
    rest = (Base.tail(ā), Base.tail(args), Base.tail(sc))
    return _block_back_args!(rest..., τ0, nb, o, last)
end
_block_back!(::Nothing, x::Survival, sc, τ0, nb, o, last) = nothing
function _block_back!(x̄, x::Survival, sc, τ0, nb, o, last)
    h̄ = cotangent(x̄, :hazard)
    (; S, H, S̄, acc) = sc
    T = eltype(S)
    for k in axes(S, 3)
        fill!(acc, zero(T))
        for i in reverse(axes(S, 2))
            l = i - 1 + o
            bm = _bmax(τ0, nb, i, o, last)
            bm == 0 && continue
            @inbounds for b in 1:bm
                acc[b] += S̄[b, i, k]
                S̄[b, i, k] = zero(T)
            end
            l >= x.from || continue
            @inbounds for b in 1:bm
                prev = i == 1 ? one(T) : S[b, i - 1, k]
                v = -prev * acc[b]
                _add_value!(h̄, x.hazard, sc.hazard, v, k, i, τ0 + b - 1, l, b)
                acc[b] *= one(T) - H[b, i, k]
            end
        end
    end
    _block_back!(h̄, x.hazard, sc.hazard, τ0, nb, o, last)
    return nothing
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
    w = η * prev
    return i == 1 ? w + (first(x.x.args) - one(w)) : w
end
@doc raw"""
Return the mirrors of the number and of the survival in the masses' mirror `x̄`,
each `nothing` when absent.
"""
@inline function _mass_mirrors(x̄, x::_HazardMass)
    ā = _arg_mirrors(cotangent(cotangent(x̄, :x), :args), x.x.args)
    return _first_mirror(ā), _first_mirror(_tail_mirrors(ā))
end

# == Lag maps, a block of cohorts at a time ==

# `U` holds the values of the kernel inside, `W` the map's and `W̄` their
# cotangents in the reverse pass; `P` is whether they have a strata axis.
struct _LagScratch{P, C, A <: AbstractArray{<:Any, 3}}
    inner::C
    U::A
    W::A
    W̄::A
    function _LagScratch{P}(inner::C, U::A, W::A, W̄::A) where {P, C, A}
        return new{P, C, A}(inner, U, W, W̄)
    end
end
function _scratch(x::LagMap, ::Type{Tp}, L, B = _BLOCK) where {Tp}
    ns = max(_coef_strata(x.x), 1)
    return _LagScratch{_stratified(x.x)}(
        _scratch(x.x, Tp, L, B), _alloc(Tp, B, L, ns), _alloc(Tp, B, L, ns),
        zeros(Tp, 0, 0, 0)
    )
end
function _back_scratch(sc::_LagScratch{P}) where {P}
    W̄ = zeros(eltype(sc.W), size(sc.W))
    return _LagScratch{P}(_back_scratch(sc.inner), sc.U, sc.W, W̄)
end
_row(sc::_LagScratch{false}, k) = 1
_row(sc::_LagScratch{true}, k) = k

@doc raw"""
Return the last time lag map `x` reads the kernel inside at for the `nb` cohorts
from `τ0`.
"""
_inner_last(::Increments, τ0, nb, L, o, last) = last
_inner_last(::Normalised, τ0, nb, L, o, last) = τ0 + nb + L + o
@doc raw"""
Return how many lags of cohort `τ` lag map `x` reads: those whose weights land
by `last`, or every lag for a total.
"""
_map_lags(::Increments, τ, L, o, last) = _imax(τ, L, o, last)
_map_lags(::Normalised, τ, L, o, last) = L

function _block!(x::LagMap, sc, τ0, nb, o, last)
    (; U, W) = sc
    L = size(U, 2)
    _block!(x.x, sc.inner, τ0, nb, o, _inner_last(x, τ0, nb, L, o, last))
    for k in axes(U, 3), b in 1:nb
        τ = τ0 + b - 1
        n = _map_lags(x, τ, L, o, last)
        @inbounds for i in 1:n
            U[b, i, k] = _value(x.x, sc.inner, k, i, τ, i - 1 + o, b)
        end
        _lag_map!(view(W, b, :, k), x, view(U, b, :, k), n)
    end
    return nothing
end
function _block!(x::_HazardMass, sc, τ0, nb, o, last)
    _block!(x.x, sc.inner, τ0, nb, o, last)
    from, (; S, H) = _survival_of(x).from, sc.inner[2]
    W = sc.W
    T = eltype(W)
    for k in axes(W, 3), i in axes(W, 2)
        @inbounds for b in 1:_bmax(τ0, nb, i, o, last)
            η = i - 1 + o < from ? zero(T) : H[b, i, k]
            prev = i == 1 ? one(T) : S[b, i - 1, k]
            W[b, i, k] = _hazard_mass(x, η, prev, i)
        end
    end
    return nothing
end
Base.@propagate_inbounds function _value(
        x::LagMap, sc::_LagScratch, k, i, τ, l, b
    )
    return sc.W[b, i, _row(sc, k)]
end
_add_value!(::Nothing, x::LagMap, sc::_LagScratch, v, k, i, τ, l, b) = nothing
Base.@propagate_inbounds function _add_value!(
        x̄, x::LagMap, sc::_LagScratch, v, k, i, τ, l, b
    )
    sc.W̄[b, i, _row(sc, k)] += v
    return nothing
end
# Each cohort's weight cotangents back through the map to the kernel inside,
# cleared for the next block.
_block_back!(::Nothing, x::LagMap, sc, τ0, nb, o, last) = nothing
function _block_back!(x̄, x::LagMap, sc, τ0, nb, o, last)
    x̄x = cotangent(x̄, :x)
    (; U, W̄) = sc
    L = size(U, 2)
    T = eltype(U)
    for k in axes(U, 3), b in 1:nb
        τ = τ0 + b - 1
        n = _map_lags(x, τ, L, o, last)
        w̄ = view(W̄, b, :, k)
        _lag_map_back!(w̄, x, w̄, view(U, b, :, k), n)
        @inbounds for i in 1:n
            v = w̄[i]
            w̄[i] = zero(T)
            iszero(v) ||
                _add_value!(x̄x, x.x, sc.inner, v, k, i, τ, i - 1 + o, b)
        end
    end
    full = _inner_last(x, τ0, nb, L, o, last)
    _block_back!(x̄x, x.x, sc.inner, τ0, nb, o, full)
    return nothing
end
# The mass `h_i S_{i-1}` sends its cotangent to the hazard and to the survival
# before, whose own pass back carries the rest.
_block_back!(::Nothing, x::_HazardMass, sc, τ0, nb, o, last) = nothing
function _block_back!(x̄, x::_HazardMass, sc, τ0, nb, o, last)
    c̄, s̄ = _mass_mirrors(x̄, x)
    s, ssc, W̄ = _survival_of(x), sc.inner[2], sc.W̄
    T = eltype(W̄)
    for k in axes(W̄, 3), i in axes(W̄, 2)
        l = i - 1 + o
        @inbounds for b in 1:_bmax(τ0, nb, i, o, last)
            w̄ = W̄[b, i, k]
            W̄[b, i, k] = zero(T)
            c̄ === nothing || i > 1 || add_cotangent!(c̄, w̄)
            (s̄ === nothing || l < s.from) && continue
            prev = i == 1 ? one(T) : ssc.S[b, i - 1, k]
            _add_value!(
                cotangent(s̄, :hazard), s.hazard, ssc.hazard, prev * w̄, k, i,
                τ0 + b - 1, l, b
            )
            i == 1 || (ssc.S̄[b, i - 1, k] += w̄ * ssc.H[b, i, k])
        end
    end
    _block_back!(cotangent(x̄, :x), x.x, sc.inner, τ0, nb, o, last)
    return nothing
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

@doc raw"""
Fill the block's weights into `W` (cohorts × lags × strata) and return `W`.
"""
function _fill_block!(W, x, sc, τ0, nb, o, last)
    _block!(x, sc, τ0, nb, o, last)
    for k in _strata_axis(W)
        for i in _lag_axis(W)
            bm = _bmax(τ0, nb, i, o, last)
            bm == 0 && break
            @inbounds for b in 1:bm
                W[b, i, k] = _value(x, sc, k, i, τ0 + b - 1, i - 1 + o, b)
            end
        end
    end
    return W
end
@doc raw"""
Take the block's weight cotangents `W̄` back to the mirror `x̄` of coefficient
`x`.
"""
function _back_block!(x̄, x, sc, W̄, τ0, nb, o, last)
    # Each cohort's lags in turn, so no two adds in a row hit one lag's
    # cotangent.
    for k in _strata_axis(W̄), b in 1:nb
        @inbounds for i in 1:_imax(τ0 + b - 1, length(_lag_axis(W̄)), o, last)
            v = W̄[b, i, k]
            iszero(v) ||
                _add_value!(x̄, x, sc, v, k, i, τ0 + b - 1, i - 1 + o, b)
        end
    end
    _block_back!(x̄, x, sc, τ0, nb, o, last)
    return nothing
end

# Arithmetic maps fill in blocks the reverse pass recomputes; costlier maps
# fill one block of every cohort, kept for it.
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
    B = _block_size(x, n, keep)
    sc = _scratch(x, Tp, L, B)
    K = _weights_array(Val(_stratified(x)), Tp, ns, L, n)
    for τ0 in 1:B:n
        nb = min(B, n - τ0 + 1)
        _fill_block!(_KernelBlock(K, τ0), x, sc, τ0, nb, o, last)
    end
    return K, sc
end
@doc raw"""
Return the cohorts per block: all `n` when `keep` is true and `x` keeps its
fill, else `_BLOCK`.
"""
function _block_size(x, n, ::Val{keep}) where {keep}
    return keep && _keeps_fill(x) ? max(n, 1) : _BLOCK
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

# Entry `[b, i, k]` is stratum `k`'s weight on lag `i` of cohort `τ0 + b - 1`,
# so a block is filled, or its cotangent read, in place.
struct _KernelBlock{A <: AbstractArray}
    K::A
    τ0::Int
end
@doc raw"""
Return the lag axis of a block of weights `W`.
"""
_lag_axis(W::AbstractArray{<:Any, 3}) = axes(W, 2)
@doc raw"""
Return the strata axis of a block of weights `W`.
"""
_strata_axis(W::AbstractArray{<:Any, 3}) = axes(W, 3)
_lag_axis(W::_KernelBlock{<:AbstractMatrix}) = axes(W.K, 1)
_strata_axis(W::_KernelBlock{<:AbstractMatrix}) = Base.OneTo(1)
_lag_axis(W::_KernelBlock{<:AbstractArray{<:Any, 3}}) = axes(W.K, 2)
_strata_axis(W::_KernelBlock{<:AbstractArray{<:Any, 3}}) = axes(W.K, 1)
Base.@propagate_inbounds function Base.getindex(
        W::_KernelBlock{<:AbstractMatrix}, b, i, k
    )
    return W.K[i, W.τ0 + b - 1]
end
Base.@propagate_inbounds function Base.getindex(
        W::_KernelBlock{<:AbstractArray{<:Any, 3}}, b, i, k
    )
    return W.K[k, i, W.τ0 + b - 1]
end
Base.@propagate_inbounds function Base.setindex!(
        W::_KernelBlock{<:AbstractMatrix}, v, b, i, k
    )
    return W.K[i, W.τ0 + b - 1] = v
end
Base.@propagate_inbounds function Base.setindex!(
        W::_KernelBlock{<:AbstractArray{<:Any, 3}}, v, b, i, k
    )
    return W.K[k, i, W.τ0 + b - 1] = v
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
# Its walk keeps one cohort's values at a time, so no walk or block of
# it is kept.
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

# Blocks are recomputed unless `_fill_kernel` kept every cohort's scratch.
@doc raw"""
Take the cotangent `K̄` of the weights of `kernel` back to the mirror `x̄` of
its coefficients.
"""
_weights_back!(::Nothing, kernel::_ComputedKernel, K̄, o, last, sc) = nothing
function _weights_back!(x̄, kernel::_ComputedKernel, K̄, o, last, sc)
    x̄d = _densified_mirror(x̄, kernel, last)
    _dense_weights_back!(x̄d, _densified(kernel, last).x, K̄, o, last, sc)
    _fold_dense!(x̄, kernel, x̄d)
    return nothing
end
@doc raw"""
Take the cotangent `K̄` of the weights back to the mirror `x̄` of coefficients
`x` with change points made dense, with the forward scratch `sc`.
"""
function _dense_weights_back!(x̄, x, K̄, o, last, sc)
    _on_gpu(K̄) && return _device_weights_back!(x̄, x, K̄, o, last)
    n = size(K̄, ndims(K̄))
    B = _block_size(x, n, Val(true))
    sc = _back_scratch(sc)
    for τ0 in 1:B:n
        nb = min(B, n - τ0 + 1)
        B < n && _block!(x, sc, τ0, nb, o, last)
        _back_block!(x̄, x, sc, _KernelBlock(K̄, τ0), τ0, nb, o, last)
    end
    return nothing
end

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
