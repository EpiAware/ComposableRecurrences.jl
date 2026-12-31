# == Recurrence: type and construction ==

@doc raw"""
A recurrence over strata whose kernel starts at lag 1, stepped from a window
of its own past values.

At absolute time ``t``, each stratum's kernel convolution of its last ``L``
values is mixed by the coupling, scaled by the gain (a multiplier on each
step's value, such as a reproduction number) and shifted by the add input,
then passed through the modifiers ``M_1, \dots, M_m`` in tuple order:

```math
\begin{aligned}
p_{t,i} &= \sum_{l=1}^{L} k_{i,l}(t)\, y_{t-l,i}, \\
v^{(0)}_t &= \gamma_t \odot K_t\, p_t + a_t, \\
\big(v^{(n)}_t,\ s^{(n)}_t\big) &= M_n\big(v^{(n-1)}_t,\ s^{(n)}_{t-1},\ t\big),
\quad n = 1, \dots, m, \\
y_t &= v^{(m)}_t,
\end{aligned}
```

for ``t = t_0, \dots, t_1`` (`start`, `stop`), where

  - ``y_{t,i}`` is the output of [stratum](@ref PerStratum) ``i``
    at time ``t``, one of ``S`` strata; for ``t < t_0`` it is the history;
  - ``k_{i,l}(t)`` is the kernel's weight on lag ``l``, `kernel[l]`, the
    same for every ``i`` and ``t`` unless the kernel is
    [`PerStratum`](@ref) or [`TimeVarying`](@ref);
  - ``p_t`` holds each stratum's kernel convolution and ``K_t`` is the
    ``S \times S`` coupling, ``K_{t,ij}`` weighting stratum ``j`` in
    stratum ``i``;
  - ``\gamma_t`` is the gain and ``a_t`` the add input, and ``\odot`` is the
    element-wise product;
  - ``v^{(0)}_t`` is the value entering the modifiers, ``v^{(n)}_t`` the
    value after the ``n``-th and ``s^{(n)}_t`` that modifier's state after
    step ``t``; with no modifiers ``y_t = v^{(0)}_t``.

A [`Pairwise`](@ref) kernel replaces ``K_t p_t`` with
``\sum_{j} \sum_{l} k_{ij,l}(t)\, y_{t-l,j}``; its docstring gives the
rules for its coupling.
A [`TimeVarying`](@ref) kernel reads its columns as its
[`ComposableRecurrences.Primary`](@ref) or
[`ComposableRecurrences.Secondary`](@ref) indexing sets, and only a kernel
takes `Primary()`.

Called as `r(gain = 1; history, state, add, start, stop, record)`, it covers
the absolute times `start:stop` and returns `stop - start + 1` outputs for a
single series, or `S` rows of them:

  - `gain`: a scalar, a length-`T` vector, `S × T` or a
    [parameter](@ref ComposableRecurrences.param), read at absolute time
    `t`; one when left out.
  - `history`: the outputs before `start`, oldest first, length `h`,
    `S × h`, `PerStratum(x)` for one output per stratum, or `S × B × h`
    for [batches](@ref explanation-batches); zeros stand for any before its
    start, and a call with no history needs an `add` input or a modifier
    ([History and state](@ref explanation-history-state)).
  - `state`: a [`ComposableRecurrences.State`](@ref) to resume from, in
    place of `history`; [`ComposableRecurrences.advance!`](@ref) runs the
    same steps in the state's own buffer.
  - `add`: `nothing`, or an input of the forms `gain` takes.
    A `missing` value in the `gain`, the `history` or `add` is an error.
  - `start`, `stop`: the first and last times; `start` is `1`, or `state.t`
    when resuming, and `stop` the common length of `gain` and `add`,
    required when neither has one or the kernel covers more times.
  - `record`: [`Resume()`](@ref ComposableRecurrences.Resume),
    [`Pressure()`](@ref ComposableRecurrences.Pressure) or
    [`Trace()`](@ref ComposableRecurrences.Trace), alone or in a tuple, for
    a named tuple of `y` and those parts
    ([What a call returns](@ref explanation-returns)).

# Arguments
- `kernel`: the kernel, lag 1 first, or a kernel of
  [delays](@ref ComposableRecurrences.delay_masses).
  Without one, `Recurrence(; coupling, modifiers)` carries each stratum's
  previous value forward, as the kernel `[true]` does: the modifiers and
  the add input then set how the values change.

# Keyword Arguments
- `coupling`: how the strata's kernel convolutions mix: `I` (the
  default) or `λ * I`, an `S × S` matrix, a [`TimeVarying`](@ref)
  `S × S × T` array, or a struct with `forward!` on
  [`ComposableRecurrences.Pressure`](@ref).
- `modifiers`: a modifier, or a tuple of modifiers applied in order after
  the core of each step, or a named tuple, as
  `modifiers = (; pool, imports)`, whose names key their traces; a
  [new modifier](@ref extending) is a struct with a
  [`ComposableRecurrences.step`](@ref), or with `forward!` on
  [`ComposableRecurrences.Step`](@ref) for a step on every stratum.
- `lags`: for a kernel of delays only, the number of lags from lag 0.
  A delay's mass on lag 0 is its `same_day` weight.
- `max_delay`: for a kernel of delays, in place of `lags`, the longest delay
  to keep in the delays' own unit, so that `max_delay = 5` is `lags = 6` at a
  `width` of 1.
  A delay with more than `cutoff` of it past `max_delay` is an error.
  Without `lags` or `max_delay` the delays run for their
  [own length](@ref ComposableRecurrences.delay_lags).
  That length moves with the delays' parameters, so give `max_delay` when they
  are estimated.
- `cutoff`: the share of each delay that may be left out; `1e-3` by default.
- `width`: for a kernel of delays only, the width of a lag in the delays'
  own unit; `1` by default.
- `same_day`: the kernel's weight ``k_{i,0}(t)`` on lag 0, a
  [parameter](@ref ComposableRecurrences.param); `nothing` for none.
  `kernel` still starts at lag 1 and nothing is rescaled, so the two
  together hold all of a delay's masses.
  ``p_{t,i}`` then gains ``k_{i,0}(t)\, y_{t,i}``, and the step solves for
  its own output ([The same step](@ref explanation-same-step)).
  The modifiers act inside that solve, so what one adds to the value leads
  to more within the step, up to the first that declares
  [`ComposableRecurrences.aftersolve`](@ref); it and those after it act once
  on the solved value.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
g = [0.6, 0.3, 0.1]                   # weights on lags 1, 2, 3
K = [0.9 0.1; 0.2 0.8]
R = fill(1.1, 2, 10)
r = Recurrence(g; coupling = K)
y = r(R; history = ones(2, 3))

# The seed followed by the run, with the seed at times 1 to 3: the seed's
# 3 columns, then the run's 10.
h = ones(2, 3)
whole = hcat(h, r(hcat(h, R); history = h, start = 4))

# Resume from the returned state over the same inputs.
fit = r(R; history = ones(2, 3), stop = 5, record = CR.Resume())
size(whole), y ≈ hcat(fit.y, r(R; state = fit.state))

# output

((2, 13), true)
```
"""
struct Recurrence{K, C, M <: Tuple, N} <: AbstractOperator
    "The kernel, lag 1 first."
    kernel::K
    "How the strata's kernel convolutions mix."
    coupling::C
    "The modifiers, applied in order after the core of each step."
    modifiers::M
    @inline function Recurrence(
            kernel::K, coupling::C, modifiers::M, names::Val = Val(nothing)
        ) where {K, C, M <: Tuple}
        _check_kernel_shape(kernel)
        _check_from_lag_one(kernel)
        _check_coupling_shape(coupling)
        _check_pairwise_coupling(kernel, coupling)
        _check_secondary(coupling, modifiers)
        _check_parts(kernel, coupling, modifiers)
        return Recurrence(_Checked(), kernel, coupling, modifiers, names)
    end
    function Recurrence(
            ::_Checked, kernel::K, coupling, modifiers::M,
            ::Val{N} = Val(nothing)
        ) where {K, M <: Tuple, N}
        C = _stored_coupling(coupling)
        return new{K, typeof(C), M, N}(kernel, C, modifiers)
    end
end

# Inlined, so that a loss which builds a recurrence from its constant data
# never returns the operator from a call. Coverage counters stop the
# compiler inlining it by itself, and a reverse AD backend's static activity
# analysis then rejects the constant kernel in the returned operator.
@inline function Recurrence(
        kernel; coupling = I, modifiers = (), lags = nothing, width = 1,
        same_day = nothing, max_delay = nothing, cutoff = nothing
    )
    lags = _operator_lags(kernel, lags, max_delay, cutoff, width)
    lags === nothing || return _delay_recurrence(
        kernel, _as_coupling(coupling), modifiers, lags, width, same_day
    )
    _check_no_step(width)
    _check_no_delays(kernel)
    k, C = _fold(_given(kernel), _as_coupling(coupling))
    ms = _as_modifiers(modifiers)
    return Recurrence(
        _with_same_day(k, same_day), C, Tuple(ms), _modifier_names(ms)
    )
end

# Without a kernel each stratum carries its previous value forward.
Recurrence(; coupling = I, modifiers = ()) = Recurrence(
    [true]; coupling, modifiers
)

function Recurrence(kernel, x; kwargs...)
    throw(
        ArgumentError(
            "a Recurrence is built from its kernel alone by position, and " *
                "then called with the gain, as in " *
                "`Recurrence(kernel; coupling)(gain; history)`"
        )
    )
end

# A coupling is strata × strata, so a bare third axis can only be time.
@inline _as_coupling(C) = _given(C)
@inline _as_coupling(C::AbstractArray{<:Real, 3}) = TimeVarying(_given(C))

# One modifier given alone is a tuple of one; anything else is refused.
@inline _as_modifiers(ms::Union{Tuple, NamedTuple}) = ms
@inline _as_modifiers(m) = ismodifier(m) ? (m,) : _not_modifiers(m)
@noinline function _not_modifiers(m)
    throw(
        ArgumentError(
            "modifiers is a modifier or a tuple or named tuple of them, got " *
                _describe(m)
        )
    )
end

# The modifiers' names, the keys of a named tuple of modifiers; a tuple
# names none.
_modifier_names(modifiers) = Val(nothing)
_modifier_names(::NamedTuple{N}) where {N} = Val(N)
# The modifiers' names as a `Val`, `Val(nothing)` when they have none.
_names(::Recurrence{K, C, M, N}) where {K, C, M, N} = Val(N)

# The identity coupling is stored with an integer scale, so integer and
# `Bool` inputs give an output promoted with `Int`. A device extension stores
# a coupling in the form its kernels take. Route couplings in a `Pairwise`
# kernel are stored as given.
_stored_coupling(J::UniformScaling{Bool}) = UniformScaling(Int(J.λ))
@inline _stored_coupling(C) = C

# Only a kernel takes `Primary()` indexing: the coupling and modifiers are
# walked once here, so the walk at each call checks only that they cover
# `stop`.
function _check_secondary(coupling, modifiers::Tuple)
    _check_times(:coupling, coupling, nothing)
    _check_times(:modifiers, modifiers, nothing)
    _tuple_foreach(_check_not_form, modifiers)
    return nothing
end

# A depletion form's step reads the population as `θ.N`, which only a
# `Depletion` gives it (`_form_theta`), so a bare form among the modifiers
# is refused.
_check_not_form(m) = nothing
@noinline function _check_not_form(form::_BuiltinForm)
    name = nameof(typeof(form))
    throw(
        ArgumentError(
            "$(_describe(form)) is a form for a Depletion or a Flow, not a " *
                "modifier; use Depletion(N, $name(...)) to draw from a pool " *
                "of population N"
        )
    )
end

# A rebuild of a `Recurrence` from its fields checks its parts again and
# keeps the modifiers' names, which its type carries.
struct _RecurrenceFlat{N} end
function (::_RecurrenceFlat{N})(kernel, coupling, modifiers) where {N}
    return Recurrence(kernel, coupling, modifiers, Val(N))
end
function ConstructionBase.constructorof(
        ::Type{<:Recurrence{K, C, M, N}}
    ) where {K, C, M, N}
    return _RecurrenceFlat{N}()
end

# A kernel and coupling with a cheaper equivalent form, such as routes that
# fold into one kernel, are replaced by it.
@inline _fold(kernel, coupling) = (kernel, coupling)

@implements PieceInterface Recurrence [
    Arguments(;
        piece = Recurrence([0.2, 0.3, 0.5]), role = Run(),
        args = ([1.1, 0.9, 1.2, 1.0],), kwargs = (; history = [1.0, 2.0, 3.0])
    ),
    Arguments(;
        piece = Recurrence([0.4, 0.6]; coupling = [0.9 0.1; 0.2 0.8]),
        role = Run(), args = ([1.1 0.9 1.2 1.0; 0.8 1.3 1.1 0.9],),
        kwargs = (; history = [1.0 2.0; 3.0 1.0])
    ),
    Arguments(;
        piece = Recurrence(Pairwise(fill(0.25, 2, 2, 2))), role = Run(),
        args = ([1.1 0.9 1.2; 0.8 1.3 1.1],), kwargs = (; history = ones(2, 2))
    ),
]

# == State ==

@doc raw"""
The state a [`Recurrence`](@ref) call with
`record = ComposableRecurrences.Resume()` returns with its output, passed
back as `state` to resume.

After a call that ended at absolute time ``t_1`` it carries

```math
\big(\, (y_{t_1 - D + 1}, \dots, y_{t_1}),\ \
(s^{(1)}_{t_1}, \dots, s^{(m)}_{t_1}),\ \ t_1 + 1 \,\big),
```

where ``y_t`` is the output at time ``t`` (one entry per stratum),
``D`` the buffer depth and ``s^{(n)}_{t_1}`` the state of the
``n``-th of ``m`` modifiers after the last step.
The buffer depth is the number of kernel weights, or the furthest any
part reads back if that is more.
`history` holds the last ``D`` outputs, `states` each modifier's state and
`t` the time of the next step, ``t_1 + 1``.
`widths` holds each modifier's number of values per group, the strata
[`ComposableRecurrences.select`](@ref) keeps together.
`owned` says whether `history` reads a buffer that
[`ComposableRecurrences.advance!`](@ref) may write in.
A call with `state` continues exactly as one call over both ranges would
([History and state](@ref explanation-history-state)).
[`ComposableRecurrences.advance!`](@ref) steps a state without copying
it, and [`vec(state)`](@ref Base.vec(::ComposableRecurrences.State)) and
`State(like, x; t)` convert it to and from one vector.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
r = Recurrence([0.5, 0.5])
(; state) = r(fill(1.1, 6); history = ones(2), stop = 3, record = CR.Resume())
state.t, round.(r(fill(1.1, 6); state); digits = 3)

# output

(4, [1.317, 1.407, 1.498])
```
"""
struct State{H, M, T, W}
    "The last outputs, as many as the buffer depth, in the history's layout."
    history::H
    "Each modifier's state."
    states::M
    "The time of the next step."
    t::T
    "Each modifier's values per group, the strata `select` keeps together."
    widths::W
    "Whether `history` reads a buffer that `advance!` may write in."
    owned::Bool
    function State(history, states::M, t::T, widths::W, owned) where {M, T, W}
        kept = _kept_rows(history)
        return new{typeof(kept), M, T, W}(kept, states, t, widths, owned)
    end
end
State(history, states, t, widths) = State(history, states, t, widths, false)
@inline function Base.getproperty(s::State, name::Symbol)
    name === :history && return _read_rows(getfield(s, :history))
    return getfield(s, name)
end

# == A state's history in the run's buffer ==

# A run on host memory leaves its state's outputs where it wrote them: the
# state's history is the last `D` rows of the run's buffer, time × strata,
# read in the public layout with no copy. A call that resumes from it loads
# each stratum's rows in order.
const _BufferRows{T} = SubArray{
    T, 2, Matrix{T}, Tuple{UnitRange{Int}, Base.OneTo{Int}}, false,
}
const _RowsMatrix{T} = Transpose{T, _BufferRows{T}}
const _RowsVector{T} = SubArray{T, 1, Vector{T}, Tuple{UnitRange{Int}}, true}
const _RowsHistory{T} = Union{_RowsMatrix{T}, _RowsVector{T}}
# A state holds such a history as the buffer and its range of rows, and views
# them when `history` is read. A view carried round a loop from state to state
# crashes a reverse-mode backend, whose store for the loop loses the buffer
# under it.
struct _Rows{B <: Array}
    buffer::B
    from::Int
    to::Int
end
_kept_rows(h) = h
function _kept_rows(h::_RowsVector)
    rows = only(h.indices)
    return _Rows(parent(h), first(rows), last(rows))
end
function _kept_rows(h::_RowsMatrix)
    rows = parent(h).indices[1]
    return _Rows(parent(parent(h)), first(rows), last(rows))
end
_read_rows(h) = h
_read_rows(h::_Rows{<:Vector}) = view(h.buffer, (h.from):(h.to))
function _read_rows(h::_Rows{<:Matrix})
    return transpose(view(h.buffer, (h.from):(h.to), axes(h.buffer, 2)))
end
# The cotangent of the rows `h` from that of their buffer.
_rows_cotangent(h::_Rows, ::Nothing) = nothing
_rows_cotangent(h::_Rows, b̄) = _read_rows(_Rows(b̄, h.from, h.to))
# A history in host memory, by which a call allocates.
const _HostHistory = Union{_CPUArray, _RowsMatrix}

# A state that owns its buffer (`owned`) has the rows after its history to
# itself, so `advance!` writes its steps there.
# Free rows after a moved state's history, so the steps after it run in
# place; more slow every pass, as they sit between the strata's rows.
const _ROOM = 4
# Free rows after a state `select` or `State(like, x)` builds, for one step.
const _STEP_ROOM = 1
_room(h, n) = 0
_room(::_HostHistory, n) = n

# Rows `rows` of buffer `H` as a history in the layout of `h`.
function _window(H::Matrix, rows, h::AbstractMatrix)
    return transpose(view(H, rows, axes(H, 2)))
end
_window(H::Matrix, rows, h::AbstractVector) = view(vec(H), rows)
# The buffer under an own history and the row of its last time.
_buffer_under(h::_RowsMatrix) = (parent(parent(h)), last(parent(h).indices[1]))
function _buffer_under(h::_RowsVector)
    B = parent(h)
    return reshape(B, length(B), 1), last(only(h.indices))
end

@doc raw"""
The marker that asks a [`Recurrence`](@ref) call for the
[`ComposableRecurrences.State`](@ref) to resume from.

A call with `record = Resume()` that ends at time ``t_1`` returns
`(; y, state)`, with

```math
\mathrm{state} = \big(\, (y_{t_1 - D + 1}, \dots, y_{t_1}),\ \
(s^{(1)}_{t_1}, \dots, s^{(m)}_{t_1}),\ \ t_1 + 1 \,\big),
```

the last outputs, each modifier's state and the next time, as for
[`ComposableRecurrences.State`](@ref).
A call with `state` continues from where it ended, as one call over both
ranges would.
It sits in a `record` tuple beside [`ComposableRecurrences.Pressure`](@ref)
and [`ComposableRecurrences.Trace`](@ref).

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
r = Recurrence([0.5, 0.5])
R = fill(1.1, 6)
first_half = r(R; history = ones(2), stop = 3, record = CR.Resume())
rest = r(R; state = first_half.state)
vcat(first_half.y, rest) ≈ r(R; history = ones(2))

# output

true
```
"""
struct Resume end

# A Primary() kernel reads the column of each value's own time, so a seed of
# length `m` needs `start > m`. Checked once per call, so out of line.
_check_primary_seed(kernel, history, start) = nothing
_check_primary_seed(::TimeVarying{Primary}, ::Nothing, start) = nothing
@noinline function _check_primary_seed(::TimeVarying{Primary}, history, start)
    m = _seed_length(history)
    start > m || throw(
        ArgumentError(
            "a Primary() kernel reads the column of each value's own time, " *
                "so a seed of length $m needs start > $m, not start = " *
                "$(repr(start))"
        )
    )
    return nothing
end

# A Pairwise kernel, dense or as routes, already mixes strata, so its coupling
# is `I`.
_check_pairwise_coupling(kernel, coupling) = nothing
function _check_pairwise_coupling(::_PairwiseKernel, coupling)
    return _check_unit_coupling(
        coupling, "a Pairwise kernel already mixes strata, so its coupling"
    )
end

# == Kernel shapes and strata checks ==

# The kernel shapes: a bare array is lags only, strata and time are added
# by wrappers.
_check_kernel_shape(k::AbstractVector) = nothing
_check_kernel_shape(k::PerStratum{<:AbstractMatrix}) = nothing
_check_kernel_shape(k::Pairwise{<:AbstractArray{<:Any, 3}}) = nothing
_check_kernel_shape(k::TimeVarying{<:Any, <:AbstractMatrix}) = nothing
_check_kernel_shape(k::TimeVarying{<:Any, <:_AnyRagged}) = nothing
function _check_kernel_shape(
        k::TimeVarying{<:Any, <:PerStratum{<:AbstractArray{<:Any, 3}}}
    )
    return nothing
end
function _check_kernel_shape(
        k::TimeVarying{<:Any, <:Pairwise{<:AbstractArray{<:Any, 4}}}
    )
    return nothing
end
function _check_kernel_shape(k)
    throw(
        ArgumentError(
            "a kernel is a vector of lag weights, PerStratum, Pairwise or " *
                "TimeVarying, got $(_describe(k))"
        )
    )
end
function _check_kernel_shape(k::Number)
    throw(
        ArgumentError(
            "a kernel is a vector of lag weights or a delay distribution, " *
                "got the number $k. A fixed delay is a vector with a 1 at " *
                "its lag, as `[zeros(5); 1]` is for 5 steps in a " *
                "Convolution; for one that varies pass its distribution " *
                "and `max_delay`"
        )
    )
end
function _check_kernel_shape(k::AbstractArray)
    throw(
        ArgumentError(
            "a kernel array is a vector of lag weights; a matrix could be " *
                "strata × lags, PerStratum(G), or lags × time, " *
                "TimeVarying(G), and a 3-dimensional array strata × lags × " *
                "time, TimeVarying(PerStratum(G)), or strata × strata × " *
                "lags, Pairwise(A), so wrap it as one; got $(_describe(k))"
        )
    )
end
function _check_kernel_shape(k::PerStratum)
    throw(
        ArgumentError(
            "a PerStratum kernel is a strata × lags matrix, got $(_describe(k))"
        )
    )
end
function _check_kernel_shape(k::Pairwise)
    throw(
        ArgumentError(
            "a Pairwise kernel is a strata × strata × lags array, got " *
                _describe(k)
        )
    )
end
function _check_kernel_shape(k::TimeVarying)
    throw(
        ArgumentError(
            "a TimeVarying kernel is lags × time, TimeVarying(PerStratum(G)) " *
                "with G strata × lags × time, or TimeVarying(Pairwise(A)) " *
                "with A strata × strata × lags × time; got $(_describe(k))"
        )
    )
end

_nlags(k::AbstractVector) = length(k)
_nlags(k::Union{PerStratum, Pairwise}) = size(k.x, ndims(k.x))
_nlags(k::TimeVarying) = (A = _array(k); size(A, ndims(A) - 1))
_nlags(k::TimeVarying{<:Any, <:_AnyRagged}) = _maxlen(k.x)

# An operator held inside a modifier keeps its own buffer, so it does not
# deepen this one.
depth(::AbstractOperator) = 0

# The buffer depth: the kernel length, or deeper when a modifier, coupling
# or kernel reads further back (see `depth`).
function _buffer_depth(r::Recurrence, L)
    return max(
        L, _checked_depth(r.kernel), _checked_depth(r.coupling),
        _checked_depth(r.modifiers)
    )
end

# Kernel strata checks against `S` strata.
_check_kernel_strata(k, S) = nothing
_check_kernel_strata(k::TimeVarying, S) = _check_kernel_strata(k.x, S)
_check_kernel_strata(k::PerStratum, S) = _check_nrows(:kernel, k.x, S, "strata")
function _check_kernel_strata(k::Pairwise, S)
    size(k.x)[1:2] == (S, S) || throw(
        DimensionMismatch(
            "kernel is $(size(k.x)), expected ($S, $S, ...)"
        )
    )
    return nothing
end

# == Kernel reads ==

# Fixed kernels are reversed once per call so each step is one `dot` of
# the kernel with a contiguous, oldest-first window.
_oldest_first(g::AbstractVector) = _reverse_dim(g, 1)
_oldest_first(g::PerStratum) = PerStratum(_reverse_dim(g.x, 2))
function _oldest_first(g::Gather{<:PerStratum})
    return Gather(PerStratum(_reverse_dim(g.p.x, 2)), g.rows)
end
function _oldest_first(g::Pairwise)
    return _OldestFirstPairwise(_reverse_dim(permutedims(g.x, (3, 2, 1)), 1))
end
_oldest_first(g) = g

# The kernel as a run reads it, with any work vectors at buffer eltype `Tp`.
_run_kernel(::Type{Tp}, g, h, S) where {Tp} = _oldest_first(g)
# A single series reads a host `Vector` kernel through a reversed view, as
# the kernel is only read. A vector history is one series (`S == 1`) known
# from its type, so the choice is type-stable where a test of `S` is not.
# Strata keep the copy, which their interleaved loop reads faster.
function _run_kernel(::Type{Tp}, g::Vector, ::AbstractVector, S) where {Tp}
    return view(g, lastindex(g):-1:firstindex(g))
end
# The kernel a run that keeps a cache reads: the view borrows the caller's
# kernel, so it is copied before the run, and a caller overwriting the
# kernel after the call cannot change the gradient. Any other run kernel is
# the run's own.
_kept_kernel(::Val{false}, k) = k
_kept_kernel(::Val{true}, k) = k
_kept_kernel(::Val{true}, k::SubArray{<:Any, 1, <:Vector}) = copy(k)

# Kernels that do not mix strata read only `b = a`. The call checks the
# kernel's strata and times, so loops reading weights skip bounds checks.
Base.@propagate_inbounds _weight(
    g::TimeVarying{<:Any, <:AbstractMatrix}, a, b, i, τ
) = g.x[i, τ]
Base.@propagate_inbounds function _weight(
        g::TimeVarying{<:Any, <:PerStratum}, a, b, i, τ
    )
    return g.x.x[a, i, τ]
end
Base.@propagate_inbounds function _weight(
        g::TimeVarying{<:Any, <:Pairwise}, a, b, i, τ
    )
    return g.x.x[a, b, i, τ]
end
# Past a ragged column's end the weight is zero.
Base.@propagate_inbounds function _weight(
        g::TimeVarying{<:Any, <:_AnyRagged}, a, b, i, τ
    )
    w = _colview(g.x, τ)
    return i <= length(w) ? w[i] : zero(eltype(w))
end

# Time-varying kernels that do not mix strata: lags × time, and strata ×
# lags × time.
const _TVMatrix{I} = TimeVarying{I, <:AbstractMatrix}
const _TVPerStratum{I} = TimeVarying{I, <:PerStratum}
# Kernels read column by column: lags × time, or ragged columns, whose
# lengths may differ and which may be strided views.
const _TVColumns{I} = TimeVarying{I, <:Union{AbstractMatrix, _AnyRagged}}

# Column `τ` of a column kernel, and the same view of its mirror `ḡ`, or
# `nothing` without one. A loop over a column stops at its length.
_wcolumn(g::_TVMatrix, a, τ) = view(g.x, :, τ)
_wcolumn(ḡ, ::_TVMatrix, a, τ) = _mirror_view(cotangent(ḡ, :x), :, τ)
_wcolumn(g::TimeVarying{<:Any, <:_AnyRagged}, a, τ) = _colview(g.x, τ)
function _wcolumn(ḡ, g::TimeVarying{<:Any, <:_AnyRagged}, a, τ)
    return _column_mirror(cotangent(ḡ, :x), g.x, τ)
end
_mirror_view(::Nothing, I...) = nothing
_mirror_view(x, I...) = view(x, I...)
_add_at!(::Nothing, v, i) = nothing
Base.@propagate_inbounds _add_at!(x̄, v, i) = (x̄[i] += v; nothing)

# Stratum `k`'s weights, oldest lag first.
_stratum_weights(g::AbstractVector, k) = g
_stratum_weights(g::PerStratum, k) = view(g.x, k, :)
function _stratum_weights(g::Gather{<:PerStratum}, k)
    return @inbounds view(g.p.x, g.rows[k], :)
end
# Weights fixed in time, shared or for each stratum.
const _FixedWeights = Union{AbstractVector, PerStratum, Gather{<:PerStratum}}
# A native loop: at these lengths a BLAS call costs more than the arithmetic.
function _kdot(g::_FixedWeights, H, t, τ, L, a)
    return _window_sum(_stratum_weights(g, a), H, t, L, a)
end
# With no modifiers a step does little else, so the sum is compiled into it,
# and adds the newest lag last: only that addition waits on the step before.
# Numbers other than floats and dual numbers keep their own sum.
struct _Inlined{G}
    g::G
end
_inlined(g, ms, ::Type) = g
function _inlined(
        g::_FixedWeights, ::Tuple{}, ::Type{<:Union{_IEEEFloat, Dual}}
    )
    return _Inlined(g)
end
@inline function _kdot(g::_Inlined, H, t, τ, L, a)
    return _window_dot(_stratum_weights(g.g, a), H, t, L, a)
end
# The window from row `t`, its newest lag added last.
@inline function _window_dot(g, H, t, L, a)
    L >= 1 || return zero(promote_type(eltype(g), eltype(H)))
    older = _older_dot(g, H, t, L, a)
    return @inbounds muladd(g[L], H[t + L - 1, a], older)
end
# One lag has no older ones: the test costs less than an empty loop.
@inline function _older_dot(g, H, t, L, a)
    L > 1 && return _span_dot(g, H, t, 1, L - 1, a)
    return zero(promote_type(eltype(g), eltype(H)))
end
# A carried run's; a number type may keep it behind a call (see the
# dual-number method).
@inline _carried_older(g, H, t, L, a) = _older_dot(g, H, t, L, a)
# A window's convolution in one loop over the lags.
_window_sum(g, H, t, L, a) = _span_dot(g, H, t, 1, L, a)
# Column `τ`'s weights, lag 0 first, against the window ending at row
# `t + L - 1`.
function _kdot(g::_TVColumns{Secondary}, H, t, τ, L, a)
    w = _wcolumn(g, a, τ)
    return _tail_dot(w, H, a, t + L - 1, 0, length(w) - 1)
end
# A per-stratum column is strided, so it is read entry by entry.
function _kdot(g::_TVPerStratum{Secondary}, H, t, τ, L, a)
    acc = zero(eltype(H))
    @inbounds for i in 1:L
        acc += _weight(g, a, a, i, τ) * H[t + L - i, a]
    end
    return acc
end
function _kdot(
        g::Union{_TVColumns{Primary}, _TVPerStratum{Primary}}, H, t, τ, L, a
    )
    acc = zero(eltype(H))
    @inbounds @_float_simd typeof(acc) for i in _lags(g, τ, L)
        acc += _weight(g, a, a, i, _column(g, τ, i)) * H[t + L - i, a]
    end
    return acc
end
function _kdot(g::_OldestFirstPairwise, H, t, τ, L, a)
    acc = zero(eltype(H))
    for b in axes(H, 2)
        acc += _window_sum(view(g.x, :, b, a), H, t, L, b)
    end
    return acc
end
# Lag innermost, so each sender's window is read in order.
function _kdot(g::TimeVarying{<:Any, <:Pairwise}, H, t, τ, L, a)
    acc = zero(eltype(H))
    lags = _lags(g, τ, L)
    for b in axes(H, 2)
        @inbounds @_float_simd typeof(acc) for i in lags
            acc += _weight(g, a, b, i, _column(g, τ, i)) * H[t + L - i, b]
        end
    end
    return acc
end

# With `Primary()` lag `i` reads column `τ - i`, which exists only from time 1.
_column(g, τ, i) = τ
_column(::TimeVarying{Primary}, τ, i) = τ - i
_lags(g, τ, L) = 1:L
_lags(::TimeVarying{Primary}, τ, L) = 1:min(L, τ - 1)
_lags(g::TimeVarying{Secondary, <:_AnyRagged}, τ, L) = 1:length(
    _colview(g.x, τ)
)

# Stratum `k`'s kernel convolution at step `t`, written to `p[k]`.
function _pressure_body!(k, p, g, H, t, τ, L)
    p[k] = _kdot(g, H, t, τ, L, k)
    return nothing
end

function _kernel_pressure!(ex, p, g, H, t, τ, L)
    S = length(p)
    _each!(
        _pressure_body!, ex, H, S, _work(_StepLoop(), H, S * _kwork(g, S, L)),
        p, g, H, t, τ, L
    )
    return p
end

# The inner operations of one stratum's kernel convolution.
_kwork(g, S, L) = L
_kwork(g::_PairwiseKernel, S, L) = S * L

# == The buffer: history, output and layout ==

# Only the history rows that `h` leaves unloaded start at zero: the load
# writes the rest, and each later row is written by its step before any
# step reads it.
function _buffer(h, ::Type{Tp}, D, T, S) where {Tp}
    H = similar(h, Tp, D + T, S)
    fill!(view(H, 1:_unloaded(h, D), :), zero(Tp))
    return H
end
function _buffer(h::_HostHistory, ::Type{Tp}, D, T, S) where {Tp}
    return _cpu_buffer(Tp, D, T, S, _unloaded(h, D))
end
# The first `z` rows of a `D + T` by `S` buffer start at zero.
function _cpu_buffer(::Type{Tp}, D, T, S, z = D) where {Tp}
    H = Matrix{Tp}(undef, D + T, S)
    for k in 1:S, i in 1:z
        H[i, k] = zero(Tp)
    end
    return H
end
# The history rows of a buffer of depth `D` that history `h` does not load.
_unloaded(h, D) = D - min(_seed_length(h), D)

# Load the last `D` values of a public-layout history into the buffer,
# right aligned; a shorter history leaves the earlier rows zero.
function _load_history!(H, h::AbstractVector, D)
    m = length(h)
    n = min(m, D)
    H[(D - n + 1):D, 1] .= view(h, (m - n + 1):m)
    return H
end
function _load_history!(H, h::AbstractMatrix, D)
    m = size(h, 2)
    n = min(m, D)
    H[(D - n + 1):D, :] .= transpose(view(h, :, (m - n + 1):m))
    return H
end

# CPU buffers load by loop: a broadcast copy may alias its source, and
# reverse-mode AD cannot give that branch one activity when the history is
# constant.
function _load_history!(H::Array, h::AbstractVector, D)
    m = length(h)
    n = min(m, D)
    for i in 1:n
        H[D - n + i, 1] = h[m - n + i]
    end
    return H
end
# A block of strata at a time, so the buffer is written in the order it is
# stored and each history column is read in runs: a stratum at a time reads
# every value from its own cache line.
const _LOAD_BLOCK = 64
function _load_history!(H::Array, h::AbstractMatrix, D)
    m = size(h, 2)
    n = min(m, D)
    S = size(H, 2)
    checkbounds(h, 1:S, (m - n + 1):m)
    checkbounds(H, (D - n + 1):D, 1:S)
    for lo in 1:_LOAD_BLOCK:S
        hi = min(lo + _LOAD_BLOCK - 1, S)
        for i in 1:n
            @inbounds @simd for k in lo:hi
                H[D - n + i, k] = h[k, m - n + i]
            end
        end
    end
    return H
end

# An own history is rows of another buffer in the same layout, so each
# stratum's are read and written in order.
function _load_history!(H::Array, h::_RowsMatrix, D)
    B, row = _buffer_under(h)
    n = min(size(h, 2), D)
    size(h, 1) == size(H, 2) && size(H, 1) >= D || throw(
        DimensionMismatch(
            "a history of $(size(h)) into a buffer of $(size(H)) at depth $D"
        )
    )
    _copy_rows!(H, D - n, axes(H, 2), B, row - n, axes(B, 2), n)
    return H
end
# Rows `ob + 1` to `ob + n` of the strata `from` of `B` into rows `oh + 1`
# to `oh + n` of the strata `to` of `H`. A loop, not `copyto!` by stratum:
# the rows are few, and a call for each stratum costs more than they do.
function _copy_rows!(H::Matrix, oh, to, B::AbstractMatrix, ob, from, n)
    checkbounds(H, (oh + 1):(oh + n), to)
    checkbounds(B, (ob + 1):(ob + n), from)
    for (j, k) in zip(to, from)
        @inbounds @simd for i in 1:n
            H[oh + i, j] = B[ob + i, k]
        end
    end
    return H
end

# A buffer held strata × time and read through `transpose`, as a run on
# wide dual numbers holds it, loads a history column by column.
function _load_history!(H::Transpose{<:Any, <:Matrix}, h::AbstractMatrix, D)
    P = parent(H)
    m = size(h, 2)
    n = min(m, D)
    checkbounds(h, axes(P, 1), (m - n + 1):m)
    checkbounds(P, axes(P, 1), (D - n + 1):D)
    for i in 1:n
        @inbounds @simd for k in axes(P, 1)
            P[k, D - n + i] = h[k, m - n + i]
        end
    end
    return H
end

# The buffer rows `rows`, back in the public layout of history `h`.
_public(H, rows, h::AbstractVector) = H[rows, 1]
_public(H, rows, h::AbstractMatrix) = permutedims(H[rows, :])
# A CPU buffer transposes in one pass, with no intermediate copy.
function _public(H::Array, rows::AbstractUnitRange, h::AbstractMatrix)
    # Explicit axes, not `:`: a `Colon` index breaks trimmed builds.
    checkbounds(H, rows, axes(H, 2))
    Y = similar(H, size(H, 2), length(rows))
    o = first(rows) - 1
    @inbounds for j in axes(Y, 2), k in axes(Y, 1)
        Y[k, j] = H[o + j, k]
    end
    return Y
end

# A buffer held strata × time is already in the public layout.
function _public(
        H::Transpose{<:Any, <:Matrix}, rows::AbstractUnitRange,
        h::AbstractMatrix
    )
    P = parent(H)
    checkbounds(P, axes(P, 1), rows)
    S = size(P, 1)
    Y = similar(P, S, length(rows))
    copyto!(Y, 1, P, (first(rows) - 1) * S + 1, length(Y))
    return Y
end

# Nothing writes the buffer after the run, so the output takes over its memory
# where the layouts agree.
_output(H, D, T, h) = _public(H, (D + 1):(D + T), h)
function _output(H::Matrix{Tp}, D, T, h::AbstractVector) where {Tp}
    isbitstype(Tp) || return _public(H, (D + 1):(D + T), h)
    return deleteat!(vec(H), 1:D)
end
# Above this width a strata output is transposed in place, not copied: in
# forward-mode gradients the copy's fresh array per chunk costs more in GC
# than the cycle walk for 72- and 104-byte duals; 8-byte floats lose.
const _INPLACE_BYTES = 64

# Wide numbers are transposed in place so the output takes over the buffer,
# as does one series whose buffer holds its run alone, already in the
# output's layout.
function _output(H::Matrix{Tp}, D, T, h::AbstractMatrix) where {Tp}
    isbitstype(Tp) && (sizeof(Tp) > _INPLACE_BYTES || _one_run(H, D, T)) ||
        return _public(H, (D + 1):(D + T), h)
    S = size(H, 2)
    x = _transpose!(vec(H), D + T, S)
    return reshape(deleteat!(x, 1:(D * S)), S, T)
end

_one_run(H, D, T) = size(H, 2) == 1 && size(H, 1) == D + T

# Cycle-following in-place transpose of the `m × n` matrix in `x[1:(m * n)]`;
# the division by `n` is by multiplication.
function _transpose!(x::Vector, m, n)
    N = m * n
    (m <= 1 || n <= 1) && return x
    seen = falses(N)
    dn = Base.MultiplicativeInverses.SignedMultiplicativeInverse(n)
    @inbounds for i in 1:(N - 2)
        seen[i + 1] && continue
        # Walk the cycle through `i`: each slot takes the entry that belongs
        # there, and the last takes the first slot's.
        j = i
        v = x[j + 1]
        while true
            seen[j + 1] = true
            r = div(j, dn)
            k = r + (j - r * n) * m
            k == i && break
            x[j + 1] = x[k + 1]
            j = k
        end
        x[j + 1] = v
    end
    return x
end

# == A call: history, state, records and routing ==

# Without a history the run starts from zeros, with the strata of a
# strata × time input, or else as many as the modifiers fix.
function _empty_history(gain, add, ms)
    x = _layout_like(gain, add)
    x isa AbstractMatrix && return _empty_history(x)
    return _fixed_history(x, _fixed_strata(ms))
end
# The input whose layout, a vector or strata × time, a history takes.
function _layout_like(gain, add)
    gain isa AbstractMatrix && return gain
    add isa AbstractMatrix && return add
    gain isa AbstractVector && return gain
    return add
end
_empty_history(x::AbstractMatrix) = similar(x, Bool, size(x, 1), 0)
_empty_history(x::AbstractVector) = similar(x, Bool, 0)
_empty_history(x) = zeros(Bool, 0)
_fixed_history(::Nothing) = zeros(Bool, 0)
_fixed_history(::Val{n}) where {n} = zeros(Bool, n, 0)
_fixed_history(x, ::Nothing) = _empty_history(x)
function _fixed_history(x, ::Val{n}) where {n}
    return x isa AbstractArray ? similar(x, Bool, n, 0) : zeros(Bool, n, 0)
end
# The strata of one group of the first modifier whose groups hold more than
# one value, such as a `Depletion` whose flows move between named pools, as
# a `Val`; `nothing` when no modifier fixes them.
_fixed_strata(::Tuple{}) = nothing
function _fixed_strata(ms::Tuple)
    n = _group_values(_blocks(first(ms)))
    return n === nothing ? _fixed_strata(Base.tail(ms)) : n
end
_group_values(::Nothing) = nothing
_group_values(::Val{B}) where {B} = first(B) > 1 ? Val(first(B)) : nothing

# The first time of a call: the step after the history or the state.
_start(::Nothing) = 1
_start(state::State) = state.t

_check_start(start) = nothing
function _check_start(::Nothing)
    throw(
        ArgumentError(
            "start = nothing is not a start time; leave start out for the " *
                "default (1, or state.t when resuming) or pass an integer"
        )
    )
end

# The history, modifier states and first time of a call: seeded from
# `history`, or resumed from `state`.
function _resume(history, ::Nothing, start, gain, add, ms)
    h = history === nothing ? _empty_history(gain, add, ms) :
        _seed_history(history, _layout_like(gain, add))
    return h, nothing, start
end
function _resume(history, state::State, start, gain, add, ms)
    history === nothing || throw(
        ArgumentError(
            "pass history (a seed) or state (to resume), not both; got " *
                "history = $(_describe(history)) and a state at t = $(state.t)"
        )
    )
    start == state.t || throw(
        ArgumentError(
            "a resumed call starts at state.t = $(state.t), not " *
                "start = $(repr(start))"
        )
    )
    return state.history, state.states, state.t
end

# A number seeds one lag of one stratum: a length-one history, with a row
# when the inputs have a row per stratum.
@inline _seed_history(h, like) = _given(_copied_input(:history, h))
_seed_history(h::Number, like) = fill(h, 1)
_seed_history(h::Number, like::AbstractMatrix) = fill(h, 1, 1)
# `PerStratum(x)` seeds strata: a vector is one lag of each stratum. The copy
# is made of the `_shadowed` array, so that a backend sees the caller's own.
@inline function _seed_history(h::PerStratum, like)
    x = _copied_input(:history, _shadowed_leaf(h.x))
    return _strata_history(_given(x))
end
# A copy, as a view of a caller's constant vector would hold constant memory
# where a differentiated history is expected.
@inline _strata_history(x::AbstractVector) = reshape(copy(x), length(x), 1)
@inline _strata_history(x::AbstractMatrix) = x
_strata_history(x) = _bad_strata_history(x)
@noinline function _bad_strata_history(x)
    throw(
        ArgumentError(
            "history = PerStratum(x) takes a vector, one value for each " *
                "stratum, or a strata × lags matrix; got $(_describe(x))"
        )
    )
end
_seed_length(h) = size(h, ndims(h))
_seed_length(::Number) = 1
_seed_length(h::PerStratum) = size(_strata_history(h.x), 2)

# The run's buffer, `D + T` rows by `S` strata, with the history loaded.
function _history_buffer(h, ::Type{Tp}, D, T, S) where {Tp}
    return _load_history!(_buffer(h, Tp, D, T, S), h, D)
end

# The call builds the positional arguments `(gain, add, h, s0, τ0, stop)`
# and routes them through the native rules; `route` is `r` or `NoAdjoint(r)`.
Base.@constprop :aggressive @inline function _invoke(
        r::Recurrence, route, gain = true; history = nothing, state = nothing,
        add = nothing, start = _start(state), stop = nothing, record = nothing,
        own::Bool = false
    )
    S = _batch_strata(history, gain, add)
    S === nothing || return _batched_out(
        _invoke(
            r, route, _flat_batches(gain); history = _flat_batches(history),
            state, add = _flat_batches(add), start, stop, record, own
        ), S
    )
    args = _run_args(r, gain, history, state, add, start)
    return _called(_record(record), r, route, args, stop, own)
end
function _call_keywords(::Recurrence)
    return (:history, :state, :add, :start, :stop, :record)
end
@noinline function _invoke(::Recurrence, route, gain, x, args...; kwargs...)
    throw(
        ArgumentError(
            "a Recurrence takes only its gain by position, got " *
                "$(2 + length(args)) inputs: give the rest by name, as in " *
                "r(gain; history, add)"
        )
    )
end
# A recurrence with no weight on lag 0 runs as it is.
_earlier_lags(r) = r
@inline function _called(rec, r, route, args, stop, own)
    return _routed(rec, r, route, args, stop, own)
end
# One call over the flags, so that a rule derived from types alone splits.
# Inlined, as `_run_args` is, so a backend that differentiates the call
# builds no shadow of the argument tuple.
@inline function _routed(rec, r, route, args, stop, own = false)
    stated = _wants(Resume, rec)
    P, Tr = _wants(Pressure, rec), _wants(Trace, rec)
    traced = _either(P, Tr)
    if _scans(traced, stated, r, args)
        y = _scan_call(route, r, args, stop)
        return _recorded(rec, stated, P, Tr, y, r)
    end
    sel = _selection(P, Tr, Val(length(r.modifiers)))
    op = _call_op(traced, stated, _linear_parts(route, r, args[3]), sel, own)
    out = adjoint_call(_reroute(route, op), args..., stop)
    return _recorded(rec, stated, P, Tr, out, r)
end

# Zeros over the first `m` times, then `x`.
function _pad_front(x::Array, m)
    out = similar(x, _with_times(x, m + size(x, ndims(x)))...)
    fill!(selectdim(out, ndims(out), 1:m), zero(eltype(x)))
    _copy_times!(out, x, m)
    return out
end
function _pad_front(x, m)
    z = fill!(similar(x, _with_times(x, m)...), zero(eltype(x)))
    return cat(z, x; dims = ndims(x))
end
# `x` into the times after the first `o` of `out`: one contiguous copy
# between arrays with time last, else entry by entry.
function _copy_times!(out::Array{T, N}, x::Array{T, N}, o) where {T, N}
    size(x)[1:(N - 1)] == size(out)[1:(N - 1)] || throw(
        DimensionMismatch("cannot join $(size(x)) into $(size(out)) along time")
    )
    copyto!(out, o * stride(out, N) + 1, x, 1, length(x))
    return out
end
function _copy_times!(out::AbstractVector, x::AbstractVector, o)
    for (j, v) in enumerate(x)
        out[o + j] = v
    end
    return out
end
function _copy_times!(out::AbstractMatrix, x::AbstractMatrix, o)
    for (j, jx) in enumerate(axes(x, 2)), (k, i) in enumerate(axes(x, 1))
        out[k, o + j] = x[i, jx]
    end
    return out
end

# The markers a call's `record` takes, alone or in a tuple; `nothing`
# without `record`, so that a call without it compiles without its arms.
const _Marker = Union{Resume, Pressure, Trace}
_record(::Nothing) = nothing
_record(m::_Marker) = (m,)
_record(rec::Tuple{Vararg{_Marker}}) = rec
_record(rec) = _bad_record(rec)
@noinline function _bad_record(rec)
    throw(
        ArgumentError(
            "record takes Resume(), Pressure() and Trace(), alone or in a " *
                "tuple; got $(_describe(rec))"
        )
    )
end
# Whether `rec` holds a marker of type `M`, read from the types alone.
_wants(::Type, ::Nothing) = Val(false)
_wants(::Type, ::Tuple{}) = Val(false)
_wants(::Type{M}, ::Tuple{M, Vararg}) where {M} = Val(true)
_wants(::Type{M}, rec::Tuple) where {M} = _wants(M, Base.tail(rec))
_either(::Val{a}, ::Val{b}) where {a, b} = Val(a | b)
# The parts of the trace a call builds: a flag for each of its `m`
# modifiers, set for `Trace()`, and one for the pressure, set for
# `Pressure()`. A part not built is an empty array of the same type.
function _selection(::Val{p}, ::Val{t}, ::Val{m}) where {p, t, m}
    return (; modifiers = ntuple(_ -> t, Val(m)), pressure = p)
end
_all_parts(m::Val) = _selection(Val(true), Val(true), m)

# The operator a call routes: the recurrence, with its state, its trace or
# both in its output.
_call_op(::Val{false}, ::Val{false}, r, sel, own) = r
_call_op(::Val{true}, ::Val{false}, r, sel, own) = _WithTrace(r, sel)
_call_op(::Val{false}, ::Val{true}, r, sel, own) = _WithState(r, own)
function _call_op(::Val{true}, ::Val{true}, r, sel, own)
    return _WithTrace(_WithState(r, own), sel)
end
# Without `record` the call returns `y`; with it, a flat named tuple of `y`
# and the parts it asks for, in the order `y`, `state`, `pressure`, `trace`.
_recorded(::Nothing, stated, P, Tr, out, r) = out
function _recorded(::Tuple, stated, P, Tr, out, r)
    y, state, tr = _split(_either(P, Tr), stated, out)
    return (;
        y, _state_part(stated, state)..., _pressure_part(P, tr)...,
        _trace_part(Tr, tr, y, r)...,
    )
end
_split(::Val{false}, ::Val{false}, y) = (y, nothing, nothing)
_split(::Val{false}, ::Val{true}, (y, state)) = (y, state, nothing)
_split(::Val{true}, ::Val{false}, (y, tr)) = (y, nothing, tr)
_split(::Val{true}, ::Val{true}, ((y, state), tr)) = (y, state, tr)
_state_part(::Val{false}, state) = (;)
_state_part(::Val{true}, state) = (; state)
_pressure_part(::Val{false}, tr) = (;)
_pressure_part(::Val{true}, tr) = (; tr.pressure)
_trace_part(::Val{false}, tr, y, r) = (;)
_trace_part(::Val{true}, tr, y, r) = (; trace = _user_trace(tr, y, r))

# The modifiers' traces as a call returns them: each with its rows named
# (`trace_rows`), keyed by the modifiers' names when they have them, and
# only those of modifiers whose state changes, the ones that record.
function _user_trace(tr, y, r)
    S = _nstrata(y)
    ms = r.modifiers
    idxs = _tuple_indices(ms)
    rows = _tuple_map(i -> _named_rows(ms[i], tr.modifiers[i], S), idxs)
    return _kept_traces(_names(r), ms, rows)
end
@generated function _tuple_indices(xs::Tuple{Vararg{Any, N}}) where {N}
    N isa Int || return :(ntuple(identity, length(xs)))
    return :(($(1:N...),))
end
function _kept_traces(::Val{nothing}, ms::Tuple, xs::Tuple)
    return _pack_tuple(_tuple_map(m -> Val(isstateless(m)), ms), xs)
end
function _kept_traces(names::Val, ms::Tuple, xs::Tuple)
    return _pack_named(names, _tuple_map(m -> Val(isstateless(m)), ms), xs)
end
@generated function _pack_tuple(flags::Tuple, xs::Tuple)
    ft = fieldtypes(flags)
    kept = [:(xs[$i]) for i in eachindex(ft) if ft[i] === Val{false}]
    return :(($(kept...),))
end
@generated function _pack_named(::Val{N}, flags::Tuple, xs::Tuple) where {N}
    ft = fieldtypes(flags)
    idxs = [i for i in eachindex(ft) if ft[i] === Val{false}]
    isempty(idxs) && return :((;))
    names = Tuple(N[i] for i in idxs)
    vals = [:(xs[$i]) for i in idxs]
    return :(NamedTuple{$names}(($(vals...),)))
end

# A gain or add given as a parameter, read at each stratum and absolute
# time with `param` and reversed with `add_param!`, as a modifier's are.
const _ParamInput = Union{PerStratum, TimeVarying, Derived, Gather}
Base.@propagate_inbounds _at(x::_ParamInput, k, t) = param(x, k, t)
_check_input(name, x) = _check_unwrapped(name, x)
_check_input(name, x::_ParamInput) = (_check_param(name, x); nothing)
_check_strata(name, x::_ParamInput, S) = _check_param_strata(name, x, S)
_check_input_times(name, x, stop) = nothing
_check_input_times(name, x::_ParamInput, stop) = _check_times(name, x, stop)

# With no history and no add input a run stays at zero, unless a modifier or a
# coupling of the user's own adds to it. `name` is what the call names its
# history.
_check_started(r::Recurrence, name, history, add) = nothing
function _check_started(
        ::Recurrence{
            <:Any, <:Union{UniformScaling, AbstractMatrix}, Tuple{},
        }, name, ::Nothing, ::Nothing
    )
    throw(
        ArgumentError(
            "without $name or add every output is zero: pass $name, the " *
                "values to start from, or add, an input added at each step"
        )
    )
end
@inline function _run_args(r, gain, history, state, add, start)
    _check_start(start)
    _check_input(:gain, gain)
    _check_given(:gain, gain)
    _check_input(:add, add)
    # The step loop reads them without bounds checks.
    _require_one_based(gain)
    _require_one_based(add)
    state === nothing && _check_started(r, :history, history, add)
    gain, add = _number_array(:gain, gain), _number_array(:add, add)
    h, s0, τ0 = _resume(history, state, start, gain, add, r.modifiers)
    _check_primary_seed(r.kernel, history, start)
    return gain, add, h, s0, τ0
end

function forward(
        r::Recurrence, ::Run, gain = true; history = nothing, state = nothing,
        add = nothing, start = _start(state), stop = nothing
    )
    return _run_forward(
        r, _run_args(r, gain, history, state, add, start)..., stop
    )
end

# == Rule or plain AD: routing ==

# A call that records its state routes through the rules too: a recurrence
# whose output is `(y, state)`.
struct _WithState{R <: Recurrence} <: AbstractOperator
    r::R
    "Whether the run may step on in the buffer of the state it resumes."
    own::Bool
end
_WithState(r) = _WithState(r, false)

# The route is read off the types, so it folds.
uses_adjoint(r::Recurrence, ::Run) = _type_adjoint(r)
uses_adjoint(w::_WithState, ::Run) = uses_adjoint(w.r, Run())
_type_adjoint(r::Recurrence) = _parts_adjoint(r.kernel, r.coupling, r.modifiers)
_type_adjoint(w::_WithState) = _type_adjoint(w.r)
_device_ready(w::_WithState) = _device_ready(w.r)
function _parts_adjoint(kernel, C, ms)
    return _kernel_adjoint(kernel) && _primary_adjoint(C) !== :none &&
        _all_modifiers_adjoint(ms)
end
_all_modifiers_adjoint(::Tuple{}) = true
function _all_modifiers_adjoint(ms::Tuple)
    return _modifier_adjoint(first(ms)) !== :none &&
        _all_modifiers_adjoint(Base.tail(ms))
end

# Routes add their couplings.
_kernel_adjoint(kernel) = true
_no_adjoint_kernel(kernel) = ()

# `:pullback` (a pure step, or its own `pullback!`), `:linear` (declared
# linear) or `:none`, which includes a `Derived` map with float fields.
function _modifier_adjoint(m)
    _linear_step(m) && return :linear
    _derived_local(m) || return :none
    uses_adjoint(m, Step()) && return :pullback
    return :none
end
# A modifier whose step reads and writes the whole step's values at once:
# neither pointwise nor blockwise.
_whole_step(m) = !_strata_loop(m) && _blocks(m) === nothing

# How the rule differentiates the coupling's `Pressure()` step.
function _coupling_adjoint(C)
    return uses_adjoint(C, Pressure()) ? :pullback : :none
end
# A linear coupling is replaced by its matrix per call; routes keep theirs.
_primary_adjoint(C) = _linear_coupling(C) ? :linear : _coupling_adjoint(C)

# Records at debug level why a `Recurrence` whose types keep it from the rule
# takes plain AD. A construction is not a differentiation, so it says nothing
# at the default level: a reverse-mode backend that has a rule says it once,
# when the call is differentiated (`_note_stopped`).
function _check_parts(kernel, C, ms::Tuple)
    _parts_adjoint(kernel, C, ms) || @debug(
        string(
            "Recurrence gradients use plain AD of the whole operator: ",
            join(unique(_parts_whys(kernel, C, ms)), "; ")
        )
    )
    return nothing
end
function _parts_whys(kernel, C, ms::Tuple)
    C_why = _primary_adjoint(C) === :none ? (_part_why(C),) : ()
    return (_no_adjoint_kernel(kernel)..., C_why..., _no_adjoint(ms...)...)
end
_plain_what(::Union{Recurrence, _WithState}) = :Recurrence
_plain_whys(r::Recurrence) = _parts_whys(r.kernel, r.coupling, r.modifiers)
_plain_whys(w::_WithState) = _plain_whys(w.r)
_no_adjoint() = ()
function _no_adjoint(m, ms...)
    rest = _no_adjoint(ms...)
    _modifier_adjoint(m) === :none || return rest
    return (_part_why(m), rest...)
end
# Why the rule cannot use part `m`, naming the leaf that stops it.
function _part_why(m)
    name = nameof(typeof(m))
    _derived_local(m) || return "$name has a Derived map that holds floats"
    (_canonical(m) || _has_couple(m)) &&
        return "$name holds floats in a field that is not a parameter"
    _has_whole_pullback(m) &&
        return "$name has a forward! for Init() and no pullback! for it"
    return "$name has no pullback! the rule can use"
end
_part_why(m::Depletion) = _form_why(_forms(m.pieces)...)
_form_why() = "Depletion has a Derived map that holds floats"
_form_why(f, fs...) = _form_adjoint(f) ? _form_why(fs...) : _part_why(f)

# Whether a type holds a float, or a field of unknown type that may. A
# plain function or a callable singleton has no fields, so holds none.
function _has_float(::Type{T}) where {T}
    T <: Union{
        Integer, Nothing, Symbol, AbstractString, Type, Module,
    } && return false
    T <: Real && return true
    T <: AbstractArray && return _has_float(eltype(T))
    isconcretetype(T) || return true
    for F in fieldtypes(T)
        _has_float(F) && return true
    end
    return false
end

# == Linear parts ==

# A coupling or whole-step modifier declared linear, without a pullback of
# its own for the role: a declared matrix beats the dual pass of a `couple`.
function _linear_coupling(C)
    islinear(C) || return false
    _has_couple(C) && return !_written_coupling_pullback(C)
    return !uses_adjoint(C, Pressure())
end
_linear_step(m) = islinear(m) && _whole_step(m) && !uses_adjoint(m, Step())
_any_linear_step(::Tuple{}) = false
function _any_linear_step(ms::Tuple)
    return _linear_step(first(ms)) || _any_linear_step(Base.tail(ms))
end

# Built outside the rules so the outer AD differentiates the `S` calls of
# `forward!`. A call through `NoAdjoint` runs the parts as they are.
_linear_parts(::NoAdjoint, r::Recurrence, h) = r
function _linear_parts(route, r::Recurrence, h)
    _linear_coupling(r.coupling) || _any_linear_step(r.modifiers) || return r
    S = _nstrata(h)
    C = _as_matrix(Val(_linear_coupling(r.coupling)), r.coupling, S)
    ms = map(m -> _as_step(Val(_linear_step(m)), m, S), r.modifiers)
    return Recurrence(_Checked(), r.kernel, C, ms, _names(r))
end
_as_matrix(::Val{false}, C, S) = C
_as_matrix(::Val{true}, C, S) = _coupling_matrix(C, S)
_as_step(::Val{false}, m, S) = m
_as_step(::Val{true}, m, S) = _LinearStep(_step_matrix(m, S))

# `_WithState` builds the state to resume from; a plain call does not need it.
function _run_forward(
        r::Recurrence, gain, add, h, s0, τ0, stop, cache = Val(:cache)
    )
    Y, _, _, cache = _recur(r, gain, add, h, s0, τ0, stop, cache)
    return Y, cache
end
_primal(r::Recurrence, args...) = first(_recur(r, args..., Val(:primal)))
# The forward run for a backend whose reverse pass finds every array as the
# forward pass left it: the output then shares the cache's buffer where the
# layouts agree, and is not copied out of it. Any other backend copies, as
# later code may overwrite the output before the reverse pass reads it.
_run_forward_restored(op, args...) = _run_forward(op, args...)
function _run_forward_restored(r::Recurrence, gain, add, h, s0, τ0, stop)
    Y, _, _, cache = _recur(
        r, gain, add, h, s0, τ0, stop, Val(:cache); share = Val(true)
    )
    return Y, cache
end

function _run_forward(
        w::_WithState, gain, add, h, s0, τ0, stop, cache = Val(:cache)
    )
    Y, H, states, cache, rows = _recur(
        w.r, gain, add, h, s0, τ0, stop, cache; stated = true
    )
    # The state is the one the plain run returns; its modifier states are
    # copies, as a later `advance!` steps them in place and the cache keeps
    # the run's own.
    return (Y, _state(w.r, Y, H, map(copy, states), h, τ0, rows)), cache
end
function _primal(w::_WithState, gain, add, h, s0, τ0, stop)
    Y, H, states, _, rows = _recur(
        w.r, gain, add, h, s0, τ0, stop, Val(:none); stated = true,
        own = w.own
    )
    return Y, _state(w.r, Y, H, states, h, τ0, rows)
end

# == Resuming: the returned state and its checks ==

# The state after a run whose last `D` outputs are in the rows `rows` of
# its buffer `H`, which are its history. It owns a host buffer: a reverse
# pass reads the run's rows, and `advance!` steps only in rows after them.
function _state(r, Y, H, states, h, τ0, rows)
    history = _state_history(H, rows, h)
    t = τ0 + size(Y, ndims(Y))
    owned = history isa _RowsHistory
    return State(history, states, t, _widths(r.modifiers), owned)
end
# Each modifier's values per group: the strata of a group share its state.
_widths(ms::Tuple) = map(m -> _width(_blocks(m)), ms)
_width(::Nothing) = 1
_width(::Val{B}) where {B} = first(B)
const _SLACK = 8
# A copy in the layout of `h`, or on a host buffer the rows themselves.
_state_history(H, rows, h) = _public(H, rows, h)
function _state_history(H::Matrix, rows, h)
    B, kept = _trimmed(H, rows)
    return _window(B, kept, h)
end
# A buffer held strata × time is in the public layout already.
function _state_history(
        H::Transpose{<:Any, <:Matrix}, rows, h::AbstractMatrix
    )
    P = parent(H)
    D = length(rows)
    size(P, 2) <= 2 * D + _SLACK && return view(P, axes(P, 1), rows)
    return view(P[axes(P, 1), rows], axes(P, 1), 1:D)
end
# On floats only a cached run holds its buffer strata × time
# (`_strata_major`), so its state moves to a time × strata buffer of its
# own and has the type of the plain run's state, which an AD rule returns.
function _state_history(
        H::Transpose{Tp, Matrix{Tp}}, rows, h::AbstractMatrix
    ) where {Tp <: _IEEEFloat}
    return _window(_moved(H, rows, axes(H, 2), 0), 1:length(rows), h)
end
# The buffer of a long run is not kept alive by the state: past twice its
# history and `_SLACK` rows, the last rows move to a buffer of their own.
function _trimmed(H::Matrix, rows)
    D = length(rows)
    size(H, 1) <= 2 * D + _SLACK && return H, rows
    return _moved(H, rows, axes(H, 2), 0), 1:D
end
# Rows `rows` of the strata `strata` of `H` in a new buffer, with `room`
# rows free after them.
function _moved(H::AbstractMatrix, rows, strata, room)
    D = length(rows)
    B = similar(H, D + room, length(strata))
    return _copy_rows!(B, 0, axes(B, 2), H, first(rows) - 1, strata, D)
end
_with_times(Y::AbstractVector, n) = (n,)
_with_times(Y::AbstractMatrix, n) = (size(Y, 1), n)

_tape(x::AbstractArray) = copy(x)
_tape(x) = x

# A resumed call skips `Init`, so it runs the checks `Init` would: each
# modifier's `nstate` entries, and its fields and parts against the strata.
function _check_states(modifiers, s0, S, coupling = nothing)
    ms = Tuple(modifiers)
    at = ntuple(identity, Val(length(ms)))
    _tuples_foreach(
        (m, s, i) -> _check_state(m, s, S, i, coupling), ms, Tuple(s0), at
    )
    return nothing
end
function _check_state(m, s, S, i, coupling = nothing)
    _check_modifier_params(m, S)
    _check_modifier_strata(m, S, coupling)
    n = nstate(m, S)
    length(s) == n || _bad_state(m, s, S, n, i)
    return nothing
end
@noinline function _bad_state(m, s, S, n, i)
    throw(
        ArgumentError(
            "modifier $i ($(nameof(typeof(m)))) has a state of length " *
                "$(length(s)); expected nstate(m, $S) = $n"
        )
    )
end

# == The run: buffer loop and step ==

# Checks the call, then runs the buffer loop at the promoted eltype.
# `stated` is whether the call returns its state, and `own` whether the run
# may step on in the buffer of the state it resumes.
function _recur(
        r::Recurrence, gain, add, h, s0, τ0, stop, cache::Val;
        picks = nothing, share = Val(false), stated = false,
        own = false
    )
    (; L, D, S, T) = _checked_call(r, gain, add, h, s0, τ0, stop)
    Tp = _buffer_eltype(param_eltype((r, gain, add, h, s0)), r.modifiers)
    return _run(
        Tp, r, gain, add, h, s0, τ0, L, D, S, T, cache; picks, share,
        stated, own
    )
end
# The checks of a call against its recurrence, which the buffer run and the
# scan share, and the sizes they settle.
function _checked_call(r::Recurrence, gain, add, h, s0, τ0, stop)
    (; kernel, coupling, modifiers) = r
    L = _nlags(kernel)
    D = _buffer_depth(r, L)
    S = _nstrata(h)
    _check_kernel_strata(kernel, S)
    _check_coupling(coupling, S)
    _check_strata(:gain, gain, S)
    _check_strata(:add, add, S)
    s0 === nothing || length(s0) == length(modifiers) || throw(
        ArgumentError(
            "$(length(s0)) modifier states given for " *
                "$(length(modifiers)) modifiers"
        )
    )
    s0 === nothing || _check_states(modifiers, s0, S, coupling)
    stop = _stop(
        stop, (:gain => _extent(gain), :add => _extent(add)), kernel
    )
    _check_window(τ0, stop)
    _check_kernel_times(kernel, stop)
    # The constructor has rejected `Primary()` indexing in these.
    _check_times(:coupling, coupling, stop)
    _check_times(:modifiers, modifiers, stop)
    _check_input_times(:gain, gain, stop)
    _check_input_times(:add, add, stop)
    _check_device(h, (kernel, coupling, modifiers, gain, add, s0))
    _check_device_moves(h, modifiers)
    return (; L, D, S, T = stop - τ0 + 1, stop)
end

# The buffer eltype from the promoted eltype `E` of every input and part:
# its float type, or with integers alone and no modifier, whose step may
# divide, `E` promoted with `Int`, as Base's sums promote it.
_buffer_eltype(::Type{E}, modifiers) where {E} = float(E)
_buffer_eltype(::Type{E}, ::Tuple{}) where {E <: Integer} = promote_type(E, Int)

# `I` and `Diagonal` scale each stratum's own convolution, so their steps
# skip the pressure vectors.
const _PointwiseCoupling = Union{UniformScaling, Diagonal}
_coef(J::UniformScaling, k) = J.λ
_coef(C::Diagonal, k) = C.diag[k]

# Fill the pressure vectors for step `t`; pointwise couplings need none.
_prepare!(ex, p, q, C::_PointwiseCoupling, kernel, H, t, τ, L) = nothing
function _prepare!(ex, p, q, C, kernel, H, t, τ, L)
    _kernel_pressure!(ex, p, kernel, H, t, τ, L)
    forward!(C, Pressure(), q, p, τ)
    return nothing
end

# Stratum `k`'s kernel convolution and coupled pressure at step `t`.
@inline function _pressure_at(
        C::_PointwiseCoupling, kernel, p, q, H, t, τ, L, k
    )
    pk = _kdot(kernel, H, t, τ, L, k)
    return pk, _coef(C, k) * pk
end
_pressure_at(C, kernel, p, q, H, t, τ, L, k) = (p[k], q[k])

# The same at call step `t`, whose window is the `L` buffer rows before row
# `D + t`; the run and `pressure` both read a step's pressure through these.
@inline function _step_prepare!(ex, p, q, C, kernel, H, t, τ, L, D)
    return _prepare!(ex, p, q, C, kernel, H, t + D - L, τ, L)
end
@inline function _step_pressure(C, kernel, p, q, H, t, τ, L, D, k)
    return _pressure_at(C, kernel, p, q, H, t + D - L, τ, L, k)
end

_all_pointwise(::Tuple{}) = true
_all_pointwise(ms::Tuple) = _strata_loop(first(ms)) && _all_pointwise(
    Base.tail(ms)
)

# Group `g` of `G`: the `n` strata `g, G + g, …` that a blockwise modifier
# with `n` values per group steps together.
struct _Group{n}
    g::Int
    G::Int
end
@inline function _strata(u::_Group{n}) where {n}
    return ntuple(i -> (i - 1) * u.G + u.g, Val(n))
end

# The values per group of the first blockwise modifier, as a `Val`, or
# `nothing` when every modifier steps stratum by stratum.
_series_values(::Tuple{}) = nothing
function _series_values(ms::Tuple)
    b = _blocks(first(ms))
    return b === nothing ? _series_values(Base.tail(ms)) : _values(b)
end
_values(::Val{B}) where {B} = Val(first(B))

# What the series step runs at index `k` of `S` strata: stratum `k`, or
# group `k` of a blockwise modifier.
@inline _unit(ms, S, k) = _unit(_series_values(ms), S, k)
@inline _unit(::Nothing, S, k) = k
@inline _unit(::Val{n}, S, g) where {n} = _Group{n}(g, S ÷ n)
_nunits(ms, S) = _nunits(_series_values(ms), S)
_nunits(::Nothing, S) = S
_nunits(::Val{n}, S) where {n} = S ÷ n

# Modifiers the series step runs unit by unit: pointwise ones stratum by
# stratum, and blockwise ones group by group through their group steps,
# when their groups hold the same number of values. A traced run writes and
# reads its trace on the whole vectors, so it takes the vector step.
function _all_series(ms::Tuple, rec, H)
    return _each_series(ms, rec, H, _series_values(ms))
end
_each_series(::Tuple{}, rec, H, n) = true
function _each_series(ms::Tuple, rec, H, n)
    return _series_ok(first(ms), _first(rec), H, n) &&
        _each_series(Base.tail(ms), _tail(rec), H, n)
end
function _series_ok(m, R, H, n = _values(_blocks(m)))
    _strata_loop(m) && return true
    return _plain_record(R) && _values(_blocks(m)) === n &&
        _group_series(n, H)
end
_values(::Nothing) = nothing
# Whether the series step runs groups of `n` values over the buffer `H`. On
# a host array, one group: with more, the vector step over all of them is as
# fast or faster. On a device, any number: there each step of the vector
# step is several kernel launches, and the series step is one launch for
# the whole run.
_group_series(::Nothing, H) = false
_group_series(::Val{n}, H) where {n} = _on_gpu(H) || _one_group(Val(n), H)
_one_group(::Val{n}, H) where {n} = _host_buffer(H) && size(H, 2) == n
# A buffer in host memory: time × strata, or strata × time read transposed.
_host_buffer(H) = false
_host_buffer(::Array) = true
_host_buffer(::Transpose{<:Any, <:Array}) = true
_plain_record(::Nothing) = true
_plain_record(::NamedTuple{(:V, :S, :A)}) = true
_plain_record(R) = false
_first(::Nothing) = nothing
_first(rec::Tuple) = first(rec)

# `rec` holds records or trace sinks (see `_TraceSink`).
@inline _thread(::Tuple{}, ::Tuple{}, rec, v, τ, t, k) = v
Base.@propagate_inbounds function _thread(
        ms::Tuple, states::Tuple, rec, v, τ, t, k
    )
    m = first(ms)
    v′ = _series_stage!(
        Val(_strata_loop(m)), m, first(states), _first(rec), v, τ, t, k
    )
    return _thread(Base.tail(ms), Base.tail(states), _tail(rec), v′, τ, t, k)
end
Base.@propagate_inbounds function _series_stage!(
        ::Val{true}, m, s, R, v, τ, t, k
    )
    sk = s[k]
    R === nothing || _record!(R, v, sk, t, k)
    v′, s′ = _step(m, v, sk, τ, k)
    s[k] = s′
    R === nothing || _trace_step!(R, m, v, sk, v′, s′, τ, t, k)
    return v′
end
# A blockwise modifier steps a group: its state entries are gathered and
# stepped as the vector step's group body does.
Base.@propagate_inbounds function _series_stage!(
        ::Val{false}, m, s, R, v::Tuple, τ, t, u::_Group
    )
    ns = Val(_state_entries(_blocks(m)))
    su = _gather(s, ns, u.G, u.g)
    R === nothing || _record_group!(R, v, su, t, u)
    v′, s′ = @inline _block_step(m, v, su, τ, u.g)
    _scatter!(s, s′, u.G, u.g)
    return v′
end
# A pointwise modifier steps each stratum of a group.
Base.@propagate_inbounds function _series_stage!(
        ::Val{true}, m, s, R, v::Tuple, τ, t, u::_Group{n}
    ) where {n}
    ks = _strata(u)
    return ntuple(Val(n)) do i
        Base.@_propagate_inbounds_meta
        return _series_stage!(Val(true), m, s, R, v[i], τ, t, ks[i])
    end
end
# One series, as the carried run steps it, is one group of one value.
Base.@propagate_inbounds function _series_stage!(
        ::Val{false}, m, s, R, v, τ, t, k::Integer
    )
    u = _Group{1}(k, 1)
    return only(_series_stage!(Val(false), m, s, R, (v,), τ, t, u))
end
_state_entries(::Val{B}) where {B} = B[2]
function _state_entries(::Nothing)
    throw(ArgumentError("a modifier without blocks has no group state entries"))
end
Base.@propagate_inbounds function _record_group!(R, v, s, t, u::_Group)
    _scatter_column!(R.V, t, v, u.G, u.g)
    _record_group_state!(R.S, s, t, u)
    return nothing
end
Base.@propagate_inbounds function _record_group_state!(
        R::AbstractMatrix, s, t, u::_Group
    )
    _scatter_column!(R, t, s, u.G, u.g)
    return nothing
end
_record_group_state!(R::AbstractVector, s, t, u::_Group) = nothing
# The recorded state of group `u` entering step `t`.
Base.@propagate_inbounds function _group_state_at(
        R::AbstractMatrix, n::Val, u::_Group, t
    )
    return _gather_column(R, t, n, u.G, u.g)
end
Base.@propagate_inbounds function _group_state_at(
        R::AbstractVector, n::Val, u::_Group, t
    )
    return _gather(R, n, u.G, u.g)
end
_tail(::Nothing) = nothing
_tail(rec::Tuple) = Base.tail(rec)
Base.@propagate_inbounds function _record!(rec, v, s, t, k)
    rec.V[k, t] = v
    _record_state!(rec.S, s, t, k)
    return nothing
end
# Records write no trace in the step: the rule builds it from them.
@inline _trace_step!(::NamedTuple, m, v, s, v′, s′, τ, t, k) = nothing

# A modifier whose state never changes keeps only its starting state; one
# that asks with `_keeps_after` also keeps its states after each step. Every
# step writes its column of each record, so they start unset.
function _records(h, ::Type{Tp}, m, s, S, T) where {Tp}
    A = _keeps_after(m) ? _unset(h, Tp, length(s), T) : nothing
    return (; V = _unset(h, Tp, S, T), S = _state_record(h, Tp, m, s, T), A)
end
# Whether a vector modifier's pullback reads its state after each step,
# so the forward pass records it (see `_pass_buffer`).
_keeps_after(m) = false
# Whether a modifier's step, pullback or trace reads its incoming state.
# `false` is a promise that none does: `_state_record` then shares the
# starting state, so a step that read it would see the wrong one.
_reads_state(m) = true
function _state_record(h, ::Type{Tp}, m, s, T) where {Tp}
    # `s` is the cache's copy of the starting state, which nothing writes,
    # so sharing it is safe; a stateless modifier's state never changes.
    keep = isstateless(m) || !_reads_state(m)
    return keep ? s : _unset(h, Tp, length(s), T)
end
Base.@propagate_inbounds function _record_state!(R::AbstractMatrix, s, t, k)
    R[k, t] = s
    return nothing
end
_record_state!(R::AbstractVector, s, t, k) = nothing
_record_states!(R::AbstractMatrix, s, t) = _copy_column!(R, s, t)
# By linear offset: `copyto!` into a column view takes a generic path whose
# checks cost more than the short copy.
function _copy_column!(R, x, t)
    copyto!(R, (t - 1) * size(R, 1) + 1, x, firstindex(x), length(x))
    return nothing
end
_record_states!(R::AbstractVector, s, t) = nothing
_record_states!(::Nothing, s, t) = nothing
# Row `r` of `H` into `v`. By index on a CPU matrix: `copyto!` from a row
# view takes a slower generic strided path.
_copy_row!(v, H, r) = (copyto!(v, view(H, r, :)); nothing)
function _copy_row!(v::Vector, H::Matrix, r)
    axes(v, 1) == axes(H, 2) || throw(
        DimensionMismatch(
            "a row of $(size(H, 2)) entries into a vector of $(length(v))"
        )
    )
    checkbounds(H, r, 1)
    @inbounds for k in eachindex(v)
        v[k] = H[r, k]
    end
    return nothing
end
# The recorded state of stratum `k` entering step `t`, and of every stratum.
Base.@propagate_inbounds _state_at(R::AbstractMatrix, k, t) = R[k, t]
Base.@propagate_inbounds _state_at(R::AbstractVector, k, t) = R[k]
_states_at(R::AbstractMatrix, t) = view(R, :, t)
_states_at(R::AbstractVector, t) = R

# Run vector-level modifiers in tuple order, recording their inputs, or
# writing their traces into trace sinks.
function _stages_rec!(
        ::Tuple{}, ::Tuple{}, ::Tuple{}, v, τ, t, coupling = nothing
    )
    return nothing
end
function _stages_rec!(
        ms::Tuple, states::Tuple, rec::Tuple, v, τ, t, coupling = nothing
    )
    _stage_rec!(first(rec), first(ms), v, first(states), τ, t, coupling)
    return _stages_rec!(
        Base.tail(ms), Base.tail(states), Base.tail(rec), v, τ, t, coupling
    )
end
function _stage_rec!(R, m, v, s, τ, t, coupling = nothing)
    _copy_column!(R.V, v, t)
    _record_states!(R.S, s, t)
    _stage!(m, v, s, τ, coupling)
    _record_states!(R.A, s, t)
    return nothing
end

# Each modifier's starting state before the call's first time `τ0`, in a
# vector at the buffer eltype.
function _init_state(::Type{Tp}, m, h, S, τ0, coupling = nothing) where {Tp}
    _check_modifier_params(m, S)
    _check_modifier_strata(m, S, coupling)
    s = _zeros(h, Tp, nstate(m, S))
    _init!(m, s, h, τ0, coupling)
    return s
end

# No step reads another stratum, with the run's records `rec` and buffer `H`.
_independent(coupling, kernel, modifiers, rec, H) = false
function _independent(
        ::_PointwiseCoupling, kernel, modifiers::Tuple, rec, H
    )
    return !_reads_strata(kernel) && _all_series(modifiers, rec, H) &&
        !_reads_across(modifiers)
end

@inline function _value!(
        pr, gain, add, coupling, kernel, p, q, H, t, τ, L, D, k
    )
    pk, xk = _step_pressure(coupling, kernel, p, q, H, t, τ, L, D, k)
    _record_pressure!(pr, pk, xk, t, k)
    return @inbounds _core(coupling, gain, add, k, τ, pk, xk)
end
# A pointwise coupling's coefficient joins the gain, so each step waits on one
# fused multiply-add rather than two products and a sum.
Base.@propagate_inbounds _core(C, gain, add, k, τ, pk, xk) = _affine(
    gain, add, k, τ, xk
)
Base.@propagate_inbounds function _core(
        C::_PointwiseCoupling, gain, add, k, τ, pk, xk
    )
    return muladd(_at(gain, k, τ) * _coef(C, k), pk, _at(add, k, τ))
end
# A pointwise coupling records no `X`, and none at all with an integer gain
# and coefficient, which have no cotangents. Every step writes its column, so
# the records start unset.
function _pressure_records(h, ::Type{Tp}, C, S, T, need) where {Tp}
    C isa _PointwiseCoupling && !need && return nothing
    X = C isa _PointwiseCoupling ? nothing : _unset(h, Tp, S, T)
    return (; P = _unset(h, Tp, S, T), X)
end
@generated _floats(gain, C) = _has_float(gain) || _has_float(C)
# A run without a reverse pass needs no kernel convolutions, only the
# pressures its trace returns, so it keeps `X` whatever the coupling.
struct _TracePressures{X}
    X::X
end
function _trace_pressures(h, ::Type{Tp}, S, T) where {Tp}
    return _TracePressures(_unset(h, Tp, S, T))
end
_record_pressure!(::Nothing, pk, xk, t, k) = nothing
@inline function _record_pressure!(pr::_TracePressures, pk, xk, t, k)
    pr.X[k, t] = xk
    return nothing
end
@inline function _record_pressure!(pr, pk, xk, t, k)
    pr.P[k, t] = pk
    pr.X === nothing || (pr.X[k, t] = xk)
    return nothing
end
# Stratum `k`'s pressure at step `t` from the records.
# The records are sized by the call, so they are read without bounds checks.
_pressure(C, pr, k, t) = @inbounds pr.X[k, t]
_pressure(C::_PointwiseCoupling, pr, k, t) = _coef(C, k) * @inbounds(pr.P[k, t])
# A pointwise coupling records no `X`, so its pressures are rebuilt.
_pressures(C::UniformScaling, pr) = C.λ .* pr.P
_pressures(C::Diagonal, pr) = C.diag .* pr.P
_pressures(C, pr) = copy(pr.X)
_output_layout(q, h::AbstractVector) = vec(q)
_output_layout(q, h) = q

# == Lag sums over all strata ==

# A fixed kernel whose sums at a step are taken for every stratum at once,
# lag by lag, on a buffer held strata × time: each lag is a column, so the
# strata fill the vector lanes. The lags are added in another order than one
# stratum's window adds them, so the last digits differ. `p` holds the sums
# of the step in hand and, in the reverse pass, their cotangents.
struct _Lanes{G <: AbstractVector, V <: AbstractVector}
    g::G
    p::V
end
_lanes(kernel, H, S) = _Lanes(kernel, Vector{eltype(H)}(undef, S))
# The fewest strata whose lag sums run over the strata. With 4 to 30 lags on
# an Apple M-series CPU the value and the gradient are faster from 8, and the
# gradient is slower at 6.
const _LANE_STRATA = 8
_takes_lanes(L, S) = L > _STRATA_MAJOR_LAGS && S >= _LANE_STRATA
@inline _kdot(g::_Lanes, H, t, τ, L, a) = @inbounds g.p[a]
# Fill the sums before a step, and send their cotangents back after one.
@inline _fill_sums!(g, H, r, L) = nothing
@inline _sums_back!(kb, g, H, H̄, r, L) = nothing
function _fill_sums!(l::_Lanes, H::Transpose, r, L)
    P, g, p = parent(H), l.g, l.p
    S = length(p)
    fill!(p, zero(eltype(p)))
    i = 1
    @inbounds while i + 3 <= L
        a, b, c, d = g[i], g[i + 1], g[i + 2], g[i + 3]
        o = r + i - 1
        @simd ivdep for k in 1:S
            p[k] += a * P[k, o] + b * P[k, o + 1] + c * P[k, o + 2] +
                d * P[k, o + 3]
        end
        i += 4
    end
    @inbounds for j in i:L
        a = g[j]
        @simd ivdep for k in 1:S
            p[k] = muladd(a, P[k, r + j - 1], p[k])
        end
    end
    return nothing
end
function _sums_back!(kb, l::_Lanes, H::Transpose, H̄::Transpose, r, L)
    P, P̄, g, p = parent(H), parent(H̄), l.g, l.p
    S = length(p)
    i = 1
    @inbounds while i + 3 <= L
        a, b, c, d = g[i], g[i + 1], g[i + 2], g[i + 3]
        o = r + i - 1
        ā = b̄ = c̄ = d̄ = zero(eltype(P̄))
        @simd ivdep for k in 1:S
            x = p[k]
            if kb !== nothing
                ā += x * P[k, o]
                b̄ += x * P[k, o + 1]
                c̄ += x * P[k, o + 2]
                d̄ += x * P[k, o + 3]
            end
            P̄[k, o] += a * x
            P̄[k, o + 1] += b * x
            P̄[k, o + 2] += c * x
            P̄[k, o + 3] += d * x
        end
        _add_at!(kb, ā, i)
        _add_at!(kb, b̄, i + 1)
        _add_at!(kb, c̄, i + 2)
        _add_at!(kb, d̄, i + 3)
        i += 4
    end
    @inbounds for j in i:L
        a, ā = g[j], zero(eltype(P̄))
        @simd ivdep for k in 1:S
            kb === nothing || (ā += p[k] * P[k, r + j - 1])
            P̄[k, r + j - 1] += a * p[k]
        end
        _add_at!(kb, ā, j)
    end
    return nothing
end

# == Step loops ==

# Time outermost, so the strata overlap their waits on their own last
# values.
function _series_body!(
        ks,
        ex,
        H,
        pr,
        gain,
        add,
        coupling,
        kernel,
        p,
        q,
        ms,
        states,
        rec,
        τ0,
        L,
        D, T
    )
    for (ts, g, _) in _kernel_runs(kernel, τ0, T)
        if _one_unit(ms, H) && _carries(g, ms, H)
            _carried_run!(
                g, _run_steps(ts, T), _unit(ms, size(H, 2), first(ks)), H, pr,
                gain, add, coupling, ms, states, rec, τ0, L, D
            )
        else
            _steps_in!(
                _series_step!, ex, ts, T,
                ks, H, pr, gain, add, coupling,
                _inlined(g, ms, eltype(H)), p, q, ms, states, rec, τ0, L, D
            )
        end
    end
    return nothing
end

# Only a buffer in host memory, as it is read without bounds checks, and a
# fixed or per-stratum kernel.
_carries(g, ms, H) = false
_carries(::_FixedWeights, ms, ::Array) = true
_carries(::_FixedWeights, ms, ::Transpose{<:_IEEEFloat, <:Matrix}) = true
# Whether the buffer `H` holds one unit: one stratum, or on hardware floats
# one group of a blockwise modifier. Other numbers, such as dual numbers,
# step a group through the series step.
function _one_unit(ms, H)
    size(H, 2) == 1 && return true
    return eltype(H) <: _IEEEFloat && _nunits(ms, size(H, 2)) == 1
end

# One unit's run carries its last values in registers, a stratum its value
# and a group each of its strata's, so a step waits on no read of the buffer.
# The run sizes the buffer, the states and the records, so the steps skip
# their bounds checks.
function _carried_run!(
        g, steps, u, H, pr, gain, add, coupling, ms, states, rec, τ0, L, D
    )
    w = _unit_weights(g, u)
    y = _unit_row(H, D + first(steps) - 1, u)
    for t in steps
        τ = τ0 + t - 1
        x = _carried_value(w, u, H, pr, gain, add, coupling, y, t, τ, L, D)
        y = @inbounds _thread(ms, states, rec, x, τ, t, u)
        _store_unit!(H, D + t, y, u)
    end
    return nothing
end

# Each modifier's records for a run of `T` steps.
function _run_records(h, ::Type{Tp}, ms, init, S, T) where {Tp}
    return map((m, s) -> _records(h, Tp, m, s, S, T), ms, init)
end
# A modifier's recorded values entering step `t`, of group `u`.
Base.@propagate_inbounds function _group_value_at(R, n::Val, u::_Group, t)
    return _gather_column(R.V, t, n, u.G, u.g)
end

# Each stratum of unit `u`'s weights, oldest lag first.
@inline _unit_weights(g, k::Integer) = _stratum_weights(g, k)
@inline function _unit_weights(g, u::_Group{n}) where {n}
    ks = _strata(u)
    return ntuple(i -> _stratum_weights(g, ks[i]), Val(n))
end
# Buffer row `row` of unit `u`, zero before the first row, and its write.
@inline function _unit_row(H, row, k::Integer)
    return row >= 1 ? @inbounds(H[row, k]) : zero(eltype(H))
end
@inline function _unit_row(H, row, u::_Group{n}) where {n}
    ks = _strata(u)
    return ntuple(i -> _unit_row(H, row, ks[i]), Val(n))
end
@inline _store_unit!(H, row, y, k::Integer) = (@inbounds H[row, k] = y; nothing)
@inline function _store_unit!(H, row, y::Tuple, u::_Group)
    @inbounds _scatter_row!(H, row, y, u.G, u.g)
    return nothing
end
# Unit `u`'s values at step `t` from its carried last values `y`. The gain
# and coefficient scale the newest weight, so a step waits on one
# multiply-add of `y`, and agrees with the general step to rounding.
@inline function _carried_value(
        w, k::Integer, H, pr, gain, add, coupling, y, t, τ, L, D
    )
    older = _carried_older(w, H, t + D - L, L, k)
    newest = L >= 1 ? @inbounds(w[L]) : zero(eltype(w))
    pk = muladd(newest, y, older)
    _record_pressure!(pr, pk, _coef(coupling, k) * pk, t, k)
    γ = @inbounds _at(gain, k, τ) * _coef(coupling, k)
    return muladd(γ * newest, y, muladd(γ, older, @inbounds(_at(add, k, τ))))
end
@inline function _carried_value(
        w::Tuple, u::_Group{n}, H, pr, gain, add, coupling, y::Tuple, t, τ, L,
        D
    ) where {n}
    ks = _strata(u)
    return ntuple(Val(n)) do i
        @inline
        return _carried_value(
            w[i], ks[i], H, pr, gain, add, coupling, y[i], t, τ, L, D
        )
    end
end

# Each run is `(steps, kernel, j)`: `nothing` steps means every step, and `j`
# indexes the reverse pass's kernel buffer.
_kernel_runs(kernel, τ0, T) = ((nothing, kernel, 1),)
_run_steps(::Nothing, T) = 1:T
_run_steps(ts::AbstractUnitRange, T) = ts
_run_buffer(kbuf, kernel, j) = kbuf

# `_steps!` over the steps `ts` of a call of `T` steps.
@inline function _steps_in!(
        body::F, ex, ::Nothing, T, args::Vararg{Any, N}
    ) where {F, N}
    return _steps!(body, ex, T, args...)
end
@inline function _steps_in!(
        body::F, ex, ts::AbstractUnitRange, T, args::Vararg{Any, N}
    ) where {F, N}
    return _steps!(_From(body, first(ts) - 1), ex, length(ts), args...)
end
# A step body called at step `t + o`.
struct _From{F}
    f::F
    o::Int
end
@inline (b::_From)(t, args::Vararg{Any, N}) where {N} = b.f(t + b.o, args...)

# Step `t` of the independent strata `ks`.
@inline function _series_step!(
        t,
        ks,
        H,
        pr,
        gain,
        add,
        coupling,
        kernel,
        p,
        q,
        ms,
        states,
        rec,
        τ0,
        L,
        D
    )
    τ = τ0 + t - 1
    _fill_sums!(kernel, H, t + D - L, L)
    for k in ks
        _step_body!(
            _unit(ms, size(H, 2), k), H, pr, gain, add, coupling, kernel, p, q,
            ms, states, rec, t, τ, L, D
        )
    end
    return nothing
end

# Stratum `k` at step `t`, through pointwise modifiers to the buffer.
@inline function _step_body!(
        k, H, pr, gain, add, coupling, kernel, p, q, ms, states, rec, t, τ, L, D
    )
    x = _value!(pr, gain, add, coupling, kernel, p, q, H, t, τ, L, D, k)
    H[D + t, k] = _thread(ms, states, rec, x, τ, t, k)
    return nothing
end
# Group `u` at step `t`: each of its strata's values, through the modifiers
# together, to the buffer.
@inline function _step_body!(
        u::_Group{n}, H, pr, gain, add, coupling, kernel, p, q, ms, states, rec,
        t, τ, L, D
    ) where {n}
    ks = _strata(u)
    x = ntuple(Val(n)) do i
        @inline
        return _value!(
            pr, gain, add, coupling, kernel, p, q, H, t, τ, L, D, ks[i]
        )
    end
    y = _thread(ms, states, rec, x, τ, t, u)
    _scatter_row!(H, D + t, y, u.G, u.g)
    return nothing
end

# Stratum `k` at step `t`, collected for the modifiers' vector Step.
function _value_body!(
        k, v, pr, gain, add, coupling, kernel, p, q, H, t, τ, L, D
    )
    v[k] = _value!(pr, gain, add, coupling, kernel, p, q, H, t, τ, L, D, k)
    return nothing
end

# Stratum `k`'s value after the modifiers' vector Step, into buffer row `row`.
function _store_body!(k, H, v, row)
    H[row, k] = v[k]
    return nothing
end

# Step `t` of strata that read one another: the pressures, then each
# stratum's value, through the modifiers to the buffer.
@inline function _coupled_step!(
        t, ex, across, H, v, pr, gain, add, coupling, kernel, p, q, modifiers,
        states, rec, τ0, L, D, S, work
    )
    τ = τ0 + t - 1
    across && _refresh!(modifiers, D + t)
    _step_prepare!(ex, p, q, coupling, kernel, H, t, τ, L, D)
    if _all_pointwise(modifiers)
        _each!(
            _step_body!, ex, H, S, work,
            H, pr, gain, add, coupling, kernel, p, q, modifiers, states, rec, t,
            τ, L, D
        )
    else
        _each!(
            _value_body!, ex, H, S, work,
            v, pr, gain, add, coupling, kernel, p, q, H, t, τ, L, D
        )
        if rec === nothing
            _stages!(modifiers, states, v, τ, coupling)
        else
            _stages_rec!(modifiers, states, rec, v, τ, t, coupling)
        end
        _each!(_store_body!, Serial(), H, S, S, H, v, D + t)
    end
    return nothing
end

_sink_trace(::Nothing, ::Nothing, h) = nothing
function _sink_trace(rec, pr, h)
    return (; modifiers = _sink_traces(rec), pressure = _output_layout(pr.X, h))
end

# Whether a cache flag keeps what the reverse pass reads: the reverse cache
# and a traced run do.
_keeps(::Val) = false
_keeps(::Val{:cache}) = true
_keeps(::Val{:traced}) = true

# `cache`: `Val(:cache)` the reverse cache, `Val(:traced)` plus pressures,
# `Val(:trace)` traces only, `Val(:primal)` the output of a plain call (which
# may run strata-major), `Val(:none)` nothing. Row `D + t` holds time
# `τ0 + t - 1`; a threaded run splits independent strata once per call.
function _run(
        ::Type{Tp}, r, gain, add, h, s0, τ0, L, D, S, T, cache::Val;
        picks = nothing, share = Val(false), stated = false, own = false
    ) where {Tp}
    return _with_executor() do ex
        _run(
            Tp, ex, r, gain, add, h, s0, τ0, L, D, S, T, cache; picks,
            share, stated, own
        )
    end
end

# == Strata-major runs ==

# A plain call returns only the output. Independent strata may run
# strata-major (`_strata_major`); AD never does (see `_untraced`).
function _run(
        ::Type{Tp}, ex, r, gain, add, h, s0, τ0, L, D, S, T, ::Val{:primal};
        picks = nothing, share = Val(false), stated = false, own = false
    ) where {Tp}
    if _strata_major(Tp, ex, r, gain, add, h, s0, L, S) && _untraced()
        return (_strata_major_run(Tp, r, gain, add, h, τ0, L, D, S, T),)
    end
    y, = _run(Tp, ex, r, gain, add, h, s0, τ0, L, D, S, T, Val(:none))
    return (y,)
end

# The most lags the strata-major run takes with fewer than `_LANE_STRATA`
# strata. Past them the time-major buffer, which reads each stratum's window
# contiguously, is the faster layout.
const _STRATA_MAJOR_LAGS = 3

# The recurrences the strata-major run takes: a fixed kernel and a pointwise
# coupling, with no modifiers, or with modifiers the series step runs that
# read no outputs.
const _StrataMajorCoupling = Union{
    UniformScaling, Diagonal{<:Real, <:Vector},
}
const _StrataMajorOp = Recurrence{<:Vector{<:Real}, <:_StrataMajorCoupling}
function _strata_major(::Type{Tp}, ex, r, gain, add, h, s0, L, S) where {Tp}
    # One stratum runs as a chained run, which rounds differently.
    return Tp <: _IEEEFloat && ex isa Serial && r isa _StrataMajorOp &&
        _on_host(gain) && _on_host(add) && h isa AbstractMatrix &&
        _on_host(h) && s0 === nothing && S >= 2 && L >= 1 &&
        (L <= _STRATA_MAJOR_LAGS || _takes_lanes(L, S)) &&
        _strata_major_steps(Tp, r, S)
end
_strata_major_steps(::Type, r::Recurrence{<:Any, <:Any, Tuple{}}, S) = true
function _strata_major_steps(::Type{Tp}, r, S) where {Tp}
    _reads_outputs(r.modifiers) && return false
    # The series step's choice, on a buffer of this layout with no rows.
    H = transpose(Matrix{Tp}(undef, S, 0))
    return _independent(r.coupling, r.kernel, r.modifiers, nothing, H)
end

# Whether `x` is nothing, a number or an array of numbers in host memory: an
# `Array`, or a view or reshape of one, with axes from 1, which the
# strata-major run indexes element by element without bounds checks.
function _on_host(x)
    (x === nothing || x isa Real) && return true
    return x isa AbstractVecOrMat{<:Real} && _host_array(typeof(x)) &&
        !Base.has_offset_axes(x)
end
_host_array(::Type{A}) where {A} = A <: Array
_host_array(::Type{<:SubArray{T, N, P}}) where {T, N, P} = _host_array(P)
function _host_array(::Type{<:Base.ReshapedArray{T, N, P}}) where {T, N, P}
    return _host_array(P)
end

# Each step is the general step's arithmetic, so the two runs agree exactly,
# and the output takes over the buffer with no transpose or copy.
function _strata_major_run(
        ::Type{Tp}, r, gain, add, h, τ0, L, D, S, T
    ) where {Tp}
    Hs = _strata_major_buffer(Tp, h, D, T, S)
    _strata_major_steps!(Hs, r, r.modifiers, gain, add, h, τ0, L, D, S, T)
    return reshape(deleteat!(vec(Hs), 1:(D * S)), S, T)
end
# The buffer as strata × time: the last `D` columns of the history, right
# aligned after zeros, then the run's `T` columns, unset.
function _strata_major_buffer(::Type{Tp}, h, D, T, S) where {Tp}
    return _load_strata_major!(Matrix{Tp}(undef, S, D + T), h, D)
end
function _load_strata_major!(Hs::Matrix{Tp}, h, D) where {Tp}
    S = size(Hs, 1)
    m = size(h, 2)
    n = min(m, D)
    @inbounds for j in 1:(D - n), k in 1:S
        Hs[k, j] = zero(Tp)
    end
    @inbounds for i in 1:n, k in 1:S
        Hs[k, D - n + i] = h[k, m - n + i]
    end
    return Hs
end
function _strata_major_steps!(Hs, r, ::Tuple{}, gain, add, h, τ0, L, D, S, T)
    _takes_lanes(L, S) && return _strata_major_lanes!(
        Hs, r, (), gain, add, h, τ0, L, D, S, T
    )
    g = _oldest_first(r.kernel)
    C = r.coupling
    Ht = transpose(Hs)
    for t in 1:T
        τ = τ0 + t - 1
        @inbounds for k in 1:S
            pk = _window_dot(g, Ht, t + D - L, L, k)
            Hs[k, D + t] = _core(C, gain, add, k, τ, pk, nothing)
        end
    end
    return nothing
end
# With modifiers, the series step on the buffer read as time × strata.
function _strata_major_steps!(Hs, r, ms::Tuple, gain, add, h, τ0, L, D, S, T)
    _takes_lanes(L, S) && return _strata_major_lanes!(
        Hs, r, ms, gain, add, h, τ0, L, D, S, T
    )
    kernel = _run_kernel(eltype(Hs), r.kernel, h, S)
    return _strata_major_series!(
        Hs, r, kernel, ms, gain, add, h, τ0, L, D, S, T
    )
end
function _strata_major_lanes!(Hs, r, ms, gain, add, h, τ0, L, D, S, T)
    Tp = eltype(Hs)
    kernel = _lanes(_run_kernel(Tp, r.kernel, h, S), Hs, S)
    return _strata_major_series!(
        Hs, r, kernel, ms, gain, add, h, τ0, L, D, S, T
    )
end
function _strata_major_series!(
        Hs, r, kernel, ms, gain, add, h, τ0, L, D, S, T
    )
    Tp = eltype(Hs)
    H = transpose(Hs)
    states = map(m -> _init_state(Tp, m, h, S, τ0, r.coupling), ms)
    _series_body!(
        1:_nunits(ms, S), Serial(), H, nothing, gain, add, r.coupling, kernel,
        nothing, nothing, ms, states, nothing, τ0, L, D, T
    )
    return nothing
end

# A run that keeps the reverse cache holds its buffer strata × time where
# the plain call does (`_strata_major`), read through `transpose`: its
# output and the cotangent it is seeded with are then copied in memory
# order. The cache holds the array and the layout, so it has one type.
# With `share` the output is the buffer's own memory after the history.
function _run(
        ::Type{Tp}, ex, r, gain, add, h, s0, τ0, L, D, S, T, cache::Val{C};
        picks = nothing, share = Val(false), stated = false, own = false
    ) where {Tp, C}
    keep = _keeps(Val(C))
    if C === :cache && _strata_major(Tp, ex, r, gain, add, h, s0, L, S)
        P, Y = _major_buffers(Tp, h, D, T, S, share)
        return _run_on(
            transpose(P), D, Y, false, ex, r, gain, add, h, s0, τ0, L, D, S,
            T, cache, picks, stated
        )
    end
    if keep
        H, Y = _minor_buffers(h, Tp, D, T, S, share)
        return _run_on(
            H, D, Y, false, ex, r, gain, add, h, s0, τ0, L, D, S, T, cache,
            picks, stated
        )
    end
    # The reverse pass keeps a buffer of the run's rows alone, so only a run
    # that keeps no cache steps on in its state's buffer.
    room = own ? _room(h, _ROOM) : 0
    H, o = _run_buffer(own, h, Tp, D, T, S, room)
    return _run_on(
        H, o, nothing, own, ex, r, gain, add, h, s0, τ0, L, D, S, T, cache,
        picks, stated
    )
end
# A strata × time buffer with the history loaded and, with `share`, the
# output as its columns after the history, on the same memory.
function _major_buffers(::Type{Tp}, h, D, T, S, ::Val{false}) where {Tp}
    return _strata_major_buffer(Tp, h, D, T, S), nothing
end
function _major_buffers(::Type{Tp}, h, D, T, S, ::Val{true}) where {Tp}
    m = Memory{Tp}(undef, S * (D + T))
    P = _load_strata_major!(Base.wrap(Array, m, (S, D + T)), h, D)
    return P, _memory_tail(m, D * S, (S, T))
end
# The time × strata buffer with the history loaded and, with `share` for
# one series on a host array, the output as its rows after the history.
# Any other buffer is copied out, so this method ignores `share`.
function _minor_buffers(h, ::Type{Tp}, D, T, S, share) where {Tp}
    return _history_buffer(h, Tp, D, T, S), nothing
end
const _HostSeries = Union{
    Vector, SubArray{<:Any, 1, <:Array},
    Base.ReshapedArray{<:Any, 1, <:Array},
}
function _minor_buffers(
        h::_HostSeries, ::Type{Tp}, D, T, S, ::Val{true}
    ) where {Tp <: _IEEEFloat}
    m = Memory{Tp}(undef, D + T)
    H = Base.wrap(Array, m, (D + T, 1))
    fill!(view(H, 1:D, 1), zero(Tp))
    return _load_history!(H, h, D), _memory_tail(m, D, (T,))
end
# An array of size `dims` on the entries of `m` after its first `o`. An
# empty one has no entry to start at, so it is its own.
function _memory_tail(m::Memory{Tp}, o, dims::Dims{N}) where {Tp, N}
    prod(dims) == 0 && return Array{Tp, N}(undef, dims)
    return Base.wrap(Array, memoryref(m, o + 1), dims)
end
# The run on buffer `H`, whose row `o` holds the time before the first
# step. `out` is the output where it shares the buffer's memory, and
# `taken` whether the run steps the caller's modifier states in place.
function _run_on(
        H::AbstractMatrix{Tp}, o, out, taken, ex, r, gain, add, h, s0, τ0, L,
        D, S, T, ::Val{C}, picks, stated
    ) where {Tp, C}
    keep = _keeps(Val(C))
    coupling = r.coupling
    kernel = _kept_kernel(Val(keep), _run_kernel(Tp, r.kernel, h, S))
    # Parameters that read the outputs are bound to this call's buffer.
    modifiers = _bind(r.modifiers, H, nothing, o - τ0 + 1)
    states = if s0 === nothing
        map(m -> _init_state(Tp, m, h, S, τ0, coupling), modifiers)
    else
        map(s -> _run_state(taken, Tp, s), s0)
    end
    init = keep ? map(copy, states) : nothing
    pr = if keep
        # A traced run returns its pressures, so it records them whatever
        # the gain.
        need = C === :traced || _floats(gain, coupling)
        _pressure_records(h, Tp, coupling, S, T, need)
    else
        C === :trace ? _trace_pressures(h, Tp, S, T) : nothing
    end
    rec = keep ? _run_records(h, Tp, modifiers, init, S, T) :
        _sinks(Val(C), h, Tp, modifiers, states, S, T, picks)
    work = S * _kwork(kernel, S, L)
    if _independent(coupling, kernel, modifiers, rec, H)
        # A stratum on its own reads only its kernel convolution, so the run
        # needs no pressure vectors.
        U, w = _nunits(modifiers, S), _work(_RunLoop(), H, T * work)
        # Two plain calls, as passing the loop through a helper that picks the
        # kernel slowed the run with few strata by 5 to 9%.
        if _runs_lanes(ex, H, kernel, L, S)
            _blocks!(
                _series_body!, ex, H, U, w,
                ex, H, pr, gain, add, coupling, _lanes(kernel, H, S), nothing,
                nothing, modifiers, states, rec, τ0, L, o, T
            )
        else
            _blocks!(
                _series_body!, ex, H, U, w,
                ex, H, pr, gain, add, coupling, kernel, nothing, nothing,
                modifiers, states, rec, τ0, L, o, T
            )
        end
    else
        # The pressure vectors and the step's values for the modifiers.
        p = _zeros(h, Tp, S)
        q = _zeros(h, Tp, S)
        v = _zeros(h, Tp, S)
        # Parameters that read across strata fill their windows once per
        # step; the check is made once, outside the loop.
        across = _reads_across(modifiers)
        for (ts, g, _) in _kernel_runs(kernel, τ0, T)
            _steps_in!(
                _coupled_step!, ex, ts, T,
                ex, across, H, v, pr, gain, add, coupling, g, p, q, modifiers,
                states, rec, τ0, L, o, S, _work(_StepLoop(), H, work)
            )
        end
    end
    # The cache and a returned state keep the buffer, so their run's output
    # copies its rows rather than taking them over, unless it shares them
    # (`out`).
    Y = if out !== nothing
        out
    elseif keep || stated
        _public(H, (o + 1):(o + T), h)
    else
        _output(H, o, T, h)
    end
    # The cache holds copies of the inputs whose values the reverse pass
    # reads, so a caller overwriting them after the call cannot change the
    # gradient.
    cache = keep ?
        (;
            r, kernel, gain = _tape(gain), add, h = _tape(h), s0, τ0, L, D, S,
            T, H = _buffer_array(H), major = _is_major(H), pr, rec, init,
            states,
        ) : _sink_trace(rec, pr, h)
    return Y, H, states, cache, (o + T - D + 1):(o + T)
end
# Whether a serial run on buffer `H` sums its lags over all strata at once.
_runs_lanes(ex, H, kernel, L, S) = false
function _runs_lanes(
        ::Serial, H::Transpose{Tp, Matrix{Tp}}, ::Vector{Tp}, L, S
    ) where {Tp <: _IEEEFloat}
    return _takes_lanes(L, S)
end
# The array a buffer is held in, and whether it is read strata × time.
_buffer_array(H) = H
_buffer_array(H::Transpose{<:Any, <:Matrix}) = parent(H)
_is_major(H) = false
_is_major(::Transpose{<:Any, <:Matrix}) = true
# The buffer of cache `c` as its run read it.
_cache_buffer(c) = c.major ? transpose(c.H) : c.H

# The buffer of a run of `T` steps and the row `o` of the time before its
# first. A new buffer holds the history in its first `D` rows, so `o = D`,
# and `room` rows free after the run. A run that takes its state's own
# buffer steps on in it where that has `T` rows free.
function _run_buffer(taken, h, ::Type{Tp}, D, T, S, room) where {Tp}
    return _history_buffer(h, Tp, D, T + room, S), D
end
function _run_buffer(
        taken, h::_RowsHistory{Tp}, ::Type{Tp}, D, T, S, room
    ) where {Tp}
    if taken && size(h, ndims(h)) == D
        B, row = _buffer_under(h)
        row + T <= size(B, 1) && return B, row
    end
    return _history_buffer(h, Tp, D, T + room, S), D
end
# A modifier's state for the run: a copy at the buffer eltype, so the
# caller's is untouched, or the state itself when the run takes it.
_run_state(taken, ::Type{Tp}, s) where {Tp} = _state_vector(Tp, s)
function _run_state(taken, ::Type{Tp}, s::Vector{Tp}) where {Tp}
    return taken ? s : _state_vector(Tp, s)
end

# == exponential_history ==

@doc raw"""
Return a geometric history of `L` steps that grows by a factor ``e^{r}``
each step and ends at `I0`, to seed a [`Recurrence`](@ref).

For one series, and for stratum ``i`` of ``S``, it is

```math
h_l = I_0\, e^{r (l - L)}
\qquad \text{and} \qquad
h_{i,l} = I_{0,i}\, e^{r_i (l - L)},
\qquad l = 1, \dots, L,
```

oldest first, so ``h_L = I_0``.

`exponential_history(I0, recurrence, gain)` takes the rate and the number of
steps from the recurrence, so that the run it seeds carries on growing at the
rate its first gain implies (see [`ComposableRecurrences.growth`](@ref)).
There `I0` may be a number for strata that mix: it is the total at the last
step, which the strata share as they do in that growth.

# Arguments
- `I0`: the value at the last step; a vector gives one per stratum.
- `r`: the rate per step; with a vector `I0`, a scalar or one per
  stratum.
  [`ComposableRecurrences.growth`](@ref) gives it, and the profile over
  strata to scale `I0` by, from a recurrence and its gain.
- `L`: the number of steps, at least 1, usually the kernel length.
- `recurrence`: the [`Recurrence`](@ref) to seed.
- `gain`: as in a call of the recurrence, read at its first step; one when left
  out.
  Where the gain changes after that step, the run leaves the seed's rate then.

# Keyword Arguments
- `n`: with a recurrence, the number of steps, `nlags(recurrence)` by default.
  Give more where a delay on the same series has more lags than the kernel.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
g = [0.2, 0.5, 0.3]
h = CR.exponential_history(5.0, 0.1, length(g))
round.(vcat(h, Recurrence(g)(fill(1.2, 6); history = h)); digits = 3)

# output

9-element Vector{Float64}:
 4.094
 4.524
 5.0
 5.388
 5.922
 6.454
 7.042
 7.694
 8.395
```

Seeded at the rate of its own gain, with enough days for a delay of five lags,
the run continues the seed:

```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
r = Recurrence([0.2, 0.5, 0.3])
R = fill(1.2, 4)
h = CR.exponential_history(5.0, r, R; n = 5)
y = r(R; history = h)
round.(vcat(h, y)[2:end] ./ vcat(h, y)[1:(end - 1)]; digits = 3)

# output

8-element Vector{Float64}:
 1.092
 1.092
 1.092
 1.092
 1.092
 1.092
 1.092
 1.092
```
"""
function exponential_history(I0::Number, r::Number, L::Integer)
    return I0 .* exp.(r .* _steps_to_last(L))
end
function exponential_history(
        I0::AbstractVector, r::Union{Number, AbstractVector}, L::Integer
    )
    ts = _like(I0, _steps_to_last(L))
    return I0 .* exp.(r .* transpose(ts))
end
# Inlined, as `growth` is: reverse mode can refuse a call that takes an
# operator holding a constant array beside a fitted one.
@inline function exponential_history(
        I0, r::Recurrence, gain = true; n = nlags(r)
    )
    (; rate, profile) = growth(r, gain)
    return exponential_history(_last_values(I0, rate, profile), rate, n)
end
# The values at the last step: one total is shared by the profile of strata
# that mix, and strata that do not mix each need their own.
_last_values(I0, rate, profile) = I0
_last_values(I0::Number, rate::Number, profile::AbstractVector) = I0 .* profile
function _last_values(I0::Number, rate::AbstractVector, profile)
    throw(
        ArgumentError(
            "strata that do not mix each grow on their own, so I0 is a " *
                "vector of $(length(rate)) values, got $I0"
        )
    )
end

# The times of an `L`-step history counted back from its last, `1 - L` to 0.
function _steps_to_last(L)
    L >= 1 || throw(ArgumentError("a history needs L >= 1 steps, not L = $L"))
    return collect((1 - L):0)
end

# == A one-lag recurrence as a scan ==

# A recurrence with one fixed lag, a pointwise scalar coupling and no
# modifiers is a first-order linear scan of each stratum,
#
#     y_t = c_t y_{t-1} + a_t,    c_t = λ k γ_t,
#
# so it runs with the running value in a register rather than read back from
# a buffer. Random walks, cumulative sums from a seed and AR(1) series all
# take it. Its reverse pass is the same scan run backwards.
struct _Scan{K, C} <: AbstractOperator
    kernel::K
    coupling::C
end
uses_adjoint(::_Scan, ::Run) = true

# Whether a call runs as a scan: read from the types, apart from the one
# lag and one stratum, so a call that cannot take it folds the check away.
# Recorded calls and device arrays take the buffer run. So do several
# strata: each stratum's scan strides the output by the number of strata,
# where the buffer run steps every stratum at each time.
_scans(traced, stated, r, args) = false
function _scans(
        ::Val{false}, ::Val{false},
        r::Recurrence{<:AbstractVector{<:Real}, <:UniformScaling, Tuple{}}, args
    )
    gain, add, h, s0 = args
    return length(r.kernel) == 1 && _one_stratum(h) &&
        s0 isa Union{Nothing, Tuple{}} &&
        _on_host(r.kernel) && _on_host(gain) && _on_host(add) && _on_host(h)
end

_one_stratum(h::AbstractVector) = true
_one_stratum(h::AbstractMatrix) = size(h, 1) == 1
_one_stratum(h) = false

# The call through the scan, with the same checks and output as the buffer
# run.
@inline function _scan_call(route, r, (gain, add, h, s0, τ0), stop)
    (; stop) = _checked_call(r, gain, add, h, s0, τ0, stop)
    k, C = r.kernel, r.coupling
    return _scan_route(route, k, C, gain, add, h, τ0, stop)
end
# One reverse-mode extension makes `_scan_rule` a rule primitive, the
# operator's pullback; the other puts its rule on each stratum's `_scan!`.
# Elsewhere the scan takes its coefficient as a scalar, so no shadow of the
# operator is built. Under `NoAdjoint` the backend differentiates the bare
# loop, without the rule on `_scan!`.
function _scan_route(::NoAdjoint, kernel, C, args::Vararg{Any, N}) where {N}
    return _scan(_scan_coef(kernel, C), args..., _scan_steps!)
end
@inline function _scan_route(route, kernel, C, args::Vararg{Any, N}) where {N}
    _gate(kernel, C, args...) && return _scan_rule(kernel, C, args...)
    return _scan(_scan_coef(kernel, C), args...)
end
function _scan_rule(kernel, C, args::Vararg{Any, N}) where {N}
    return _scan(_scan_coef(kernel, C), args...)
end

function _run_forward(op::_Scan, gain, add, h, τ0, stop)
    y = _scan(_scan_coef(op), gain, add, h, τ0, stop)
    return y, (; y = copy(y), gain = _tape(gain), h, τ0)
end
function _primal(op::_Scan, args::Vararg{Any, N}) where {N}
    return _scan(_scan_coef(op), args...)
end

function _scan_eltype(c, gain, add, h)
    return _buffer_eltype(param_eltype((c, gain, add, h)), ())
end
_scan_coef(op::_Scan) = _scan_coef(op.kernel, op.coupling)
_scan_coef(kernel, C) = C.λ * only(kernel)
# The last history value of stratum `k`, or zero for an empty history. It
# is added to `+0.0`, as the buffer run's sum starts there, so a seed of
# `-0.0` gives `+0.0` as that run does.
function _scan_seed(h::AbstractVector, ::Type{Tp}, k) where {Tp}
    return isempty(h) ? zero(Tp) : zero(Tp) + Tp(h[end])
end
function _scan_seed(h::AbstractMatrix, ::Type{Tp}, k) where {Tp}
    return size(h, 2) == 0 ? zero(Tp) : zero(Tp) + Tp(h[k, end])
end

function _scan(c, gain, add, h::AbstractVector, τ0, stop, step! = _scan!)
    Tp = _scan_eltype(c, gain, add, h)
    y = Vector{Tp}(undef, stop - τ0 + 1)
    step!(y, c, gain, add, _scan_seed(h, Tp, 1), τ0, 1, 1)
    return y
end
function _scan(c, gain, add, h::AbstractMatrix, τ0, stop, step! = _scan!)
    Tp = _scan_eltype(c, gain, add, h)
    S = size(h, 1)
    y = Matrix{Tp}(undef, S, stop - τ0 + 1)
    for k in 1:S
        step!(y, c, gain, add, _scan_seed(h, Tp, k), τ0, k, S)
    end
    return y
end

# Stratum `k` of `y` from seed `v`, its entry at step `j` in linear position
# `(j - 1) S + k`. Two steps at a time, as
# `y_{t+1} = d_{t+1} d_t y_{t-1} + (d_{t+1} a_t + a_{t+1})` with
# `d_t = c γ_t`, so the chain from one value to the next has one
# multiply-add per two steps and the rest runs beside it. A backend
# extension's rule is on `_scan!`; `_scan_steps!` is the loop itself.
function _scan!(y, c, gain, add, v, τ0, k, S)
    return _scan_steps!(y, c, gain, add, v, τ0, k, S)
end
function _scan_steps!(y, c, gain, add, v, τ0, k, S)
    n = length(y) ÷ S
    j = 1
    @inbounds while j < n
        t = τ0 + j - 1
        d₁, d₂ = c * _at(gain, k, t), c * _at(gain, k, t + 1)
        a₁ = _at(add, k, t)
        y[(j - 1) * S + k] = muladd(d₁, v, a₁)
        v = muladd(d₂ * d₁, v, muladd(d₂, a₁, _at(add, k, t + 1)))
        y[j * S + k] = v
        j += 2
    end
    @inbounds if j == n
        t = τ0 + j - 1
        y[(j - 1) * S + k] =
            muladd(c * _at(gain, k, t), v, _at(add, k, t))
    end
    return nothing
end
