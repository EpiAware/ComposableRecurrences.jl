# A recurrence run backwards in time: the inputs, every `TimeVarying` array
# of the operator and the outputs are read on a reversed time axis, and the
# recurrence itself runs the call, so its steps, rules and device path are
# the ones a forward run takes.
struct _Reversed{R <: Union{Recurrence, NoAdjoint{<:Recurrence}}}
    r::R
end

@doc raw"""
Return the recurrence `r` run backwards in time: each output is computed
from the outputs after it,

```math
y_{s,i} = m\Big(\gamma_{s,i} \sum_j K_{ij}(s) \sum_{l=1}^{L} k_{l}\,
    y_{s+l,j} + a_{s,i}\Big),
\qquad s = t_1, t_1 - 1, \dots, t_0,
```

in the notation of [`Recurrence`](@ref), with ``m`` its modifiers.
It is `r` on the time axis ``\tau = t_1 + 1 - s``, so the kernel, the
coupling, the modifiers and their states are those of `r`, and a modifier
that carries a state carries it from later times to earlier ones.
`reverse(reverse(r))` is `r`.

A sum that reads a given series forward is the
[transpose of a convolution](@ref Base.transpose(::Convolution)).
The reversed recurrence is for a series that reads its own later values,
such as the expected number of eventual descendants ``Z_s`` of one
infection at time ``s``,
``Z_s = 1 + \sum_l g_l R_{s+l} Z_{s+l}``: with ``W_s = R_s Z_s`` it is
``W_s = R_s \sum_l g_l W_{s+l} + R_s``.

Called as `reverse(r)(gain = 1; tail, add, start = 1, stop, record)`, it
covers the absolute times `start:stop` and returns them in time order:

  - `gain`, `add`: as in a call of `r`, read at absolute time `s`.
  - `tail`: the outputs at times `stop + 1` to `stop + h`, in time order,
    length `h` or `S × h`; zeros when left out.
    It is the terminal condition, as `history` is the initial one.
    Not with a `Primary()` kernel, which has no column for those times.
  - `start`, `stop`: the first and last times.
    `stop` defaults to the length of `gain` or `add`.
  - `record`: [`ComposableRecurrences.Pressure()`](@ref
    ComposableRecurrences.Pressure) and
    [`ComposableRecurrences.Trace()`](@ref ComposableRecurrences.Trace), as
    in a call of `r`, with their columns in time order.

Every time-indexed array is read at the times `start:stop`: a
[`TimeVarying`](@ref) array at its columns `start:stop`, whatever its
indexing.
A `TimeVarying` given by change points or by one vector per time, or a
kernel computed from coefficients, has no single array to reverse and is an
`ArgumentError`, as is
[`ComposableRecurrences.Resume()`](@ref ComposableRecurrences.Resume): a
state resumes a run towards later times only.

The call is differentiable as a call of `r` is, and runs on a device when
`r` does.

# Examples
```jldoctest
using ComposableRecurrences
g = [0.6, 0.4]
R = [2.0, 1.0, 0.5, 1.0]
W = reverse(Recurrence(g))(R; add = R)
Z = 1 .+ Convolution(vcat(0, g))'(W)

# output

4-element Vector{Float64}:
 2.448
 1.88
 1.6
 1.0
```
"""
Base.reverse(r::Recurrence) = _Reversed(r)
Base.reverse(r::NoAdjoint{<:Recurrence}) = _Reversed(r)
Base.reverse(v::_Reversed) = v.r

function Base.show(io::IO, v::_Reversed)
    print(io, "reverse(")
    show(io, v.r)
    print(io, ")")
    return nothing
end

@inline function (v::_Reversed)(
        gain = true; tail = nothing, add = nothing, start::Integer = 1,
        stop::Union{Nothing, Integer} = nothing, record = nothing
    )
    _check_reversed_record(_wants(Resume, _record(record)))
    stop = _reversed_stop(stop, gain, add)
    start >= 1 || throw(ArgumentError("start ($start) must be at least 1"))
    stop >= start - 1 ||
        throw(ArgumentError("stop ($stop) is before start ($start)"))
    _check_reversed_tail(_route_op(v.r).kernel, tail)
    w = start:stop
    out = _flip(v.r, w)(
        _flip_input(gain, w); history = _flip_tail(tail),
        add = _flip_input(add, w), stop = length(w), record
    )
    return _in_time_order(out)
end

_check_reversed_record(::Val{false}) = nothing
@noinline function _check_reversed_record(::Val{true})
    throw(
        ArgumentError(
            "a reversed recurrence takes record = Pressure() and Trace(); " *
                "a state from Resume() resumes towards later times only"
        )
    )
end

_route_op(r::Recurrence) = r
_route_op(n::NoAdjoint) = n.op

# A `Primary()` kernel reads the column of each value's own time, and has
# none for the times of a tail.
_check_reversed_tail(kernel, tail) = nothing
_check_reversed_tail(::TimeVarying{Primary}, ::Nothing) = nothing
@noinline function _check_reversed_tail(::TimeVarying{Primary}, tail)
    throw(
        ArgumentError(
            "a Primary() kernel reads the column of each value's own time " *
                "and has none for the times after stop, so a reversed " *
                "recurrence with one takes no tail"
        )
    )
end

# The last time of a call without `stop`: the length of `gain` or `add`.
_reversed_stop(stop::Integer, gain, add) = Int(stop)
function _reversed_stop(::Nothing, gain, add)
    n = _time_length(gain)
    n === nothing && (n = _time_length(add))
    n === nothing && throw(
        ArgumentError(
            "pass stop: neither gain nor add is an array over time"
        )
    )
    return n
end
_time_length(x) = nothing
_time_length(x::AbstractVecOrMat) = size(x, ndims(x))

# == The reversed time axis ==

# The columns `w` of an array over time, last first. Indexing by a reversed
# range copies on a device as on the host, where `reverse` reads a device
# array one entry at a time.
function _flip_array(A::AbstractArray, w)
    last(w) <= size(A, ndims(A)) || throw(
        DimensionMismatch(
            "an array over time covers $(size(A, ndims(A))) times, fewer " *
                "than stop = $(last(w))"
        )
    )
    return _time_slice(A, last(w):-1:first(w))
end
_flip_array(A::AbstractArray) = _flip_array(A, axes(A, ndims(A)))
_time_slice(A::AbstractVector, w) = A[w]
_time_slice(A::AbstractMatrix, w) = A[:, w]
_time_slice(A::AbstractArray{<:Any, 3}, w) = A[:, :, w]
_time_slice(A::AbstractArray{<:Any, 4}, w) = A[:, :, :, w]

# A call's `gain` or `add`: an array is over time, and anything else is a
# parameter, read as the operator's are.
_flip_input(x::AbstractVecOrMat, w) = _flip_array(x, w)
_flip_input(x, w) = _flip(x, w)

# The outputs after `stop`, nearest last, as the history of the run.
_flip_tail(tail::Union{Nothing, Number}) = tail
_flip_tail(tail::AbstractVecOrMat) = _flip_array(tail)

# `x` with every `TimeVarying` array it holds read on the reversed axis.
# Arrays outside a `TimeVarying` are not over time and are kept.
const _TimeFixed = Union{
    Number, AbstractArray, AbstractString, Symbol, Function, Type, Nothing,
    UniformScaling, Val,
}
_flip(x::_TimeFixed, w) = x
_flip(x::Tuple, w) = map(y -> _flip(y, w), x)
_flip(x::NamedTuple{K}, w) where {K} = NamedTuple{K}(_flip(Tuple(x), w))
function _flip(x::TimeVarying{I, <:AbstractArray}, w) where {I}
    return TimeVarying{I}(_flip_array(x.x, w))
end
function _flip(x::TimeVarying{I, <:PerStratum}, w) where {I}
    return TimeVarying{I}(PerStratum(_flip_array(x.x.x, w)))
end
function _flip(x::TimeVarying{I, <:Pairwise}, w) where {I}
    return TimeVarying{I}(Pairwise(_flip_array(x.x.x, w)))
end
# A movement held as a kernel and an intensity over time.
function _flip(x::TimeVarying{I, <:_Movement}, w) where {I}
    return TimeVarying{I}(_Movement(x.x.K, _flip_input(x.x.E, w)))
end
@noinline function _flip(x::TimeVarying, w)
    throw(
        ArgumentError(
            "a reversed recurrence reads each TimeVarying array on a " *
                "reversed time axis, and $(_describe(x)) is not one array " *
                "over time; pass its dense array"
        )
    )
end
function _flip(x::T, w) where {T}
    isstructtype(T) && fieldcount(T) > 0 || return x
    fs = map(f -> _flip(f, w), Tuple(ConstructionBase.getfields(x)))
    return constructorof(T)(fs...)
end

# == The outputs in time order ==

_in_time_order(y::AbstractArray) = _flip_array(y)
_in_time_order(x::Tuple) = map(_in_time_order, x)
function _in_time_order(x::NamedTuple{K}) where {K}
    return NamedTuple{K}(map(_in_time_order, Tuple(x)))
end
