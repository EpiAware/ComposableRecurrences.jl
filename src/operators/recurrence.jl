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
``\sum_{j} \sum_{l} k_{ij,l}(t)\, y_{t-l,j}``.
`kernel[l]` weights ``y_{t-l}``, as a generation interval or AR
coefficients are written: a recurrence has no lag 0.
The kernel is a length-`L` vector shared by every stratum, a
[`PerStratum`](@ref) `S × L` matrix, or a [`TimeVarying`](@ref) `L × T` or
`TimeVarying(PerStratum(G))` with `G` `S × L × T`.
A `TimeVarying` kernel with [`ComposableRecurrences.Primary`](@ref)
indexing reads the column of each output's own time, ``k_{i,l}(t - l)`` in
place of ``k_{i,l}(t)``, so each output keeps the kernel of the time it was
produced; its seed must sit at times from 1.
A [`Pairwise`](@ref) `S × S × L` kernel (or `TimeVarying(Pairwise(A))`)
weights every pair of strata and already mixes them, so its coupling is `I`.
A `Pairwise(K₁ => k₁, K₂ => k₂)` kernel sums routes, each a kernel with its
own coupling, so its coupling is `I` too; the keyword constructor folds
routes that have a cheaper equivalent form.
The coupling is `I` (or a scaled `λ * I`), any `S × S` matrix (dense,
sparse, `Diagonal`), a [`TimeVarying`](@ref) `S × S × T` array, or any
struct with `forward!` on [`ComposableRecurrences.Pressure`](@ref).
A bare `S × S × T` array is read as `TimeVarying`: its third axis is time,
not lags.
Modifiers are structs with `forward!` on [`ComposableRecurrences.Step`](@ref)
and, for an initial state, [`ComposableRecurrences.Init`](@ref).

Called as `r(gain = 1; history, state, add, start, stop, record)`,
the call covers the absolute times `start:stop`:

  - `gain`: a scalar, a length-`T` vector shared by every stratum, or
    `S × T`, read at absolute time `t`; one when left out.
    It may instead be a [parameter](@ref ComposableRecurrences.param),
    such as `PerStratum`, `TimeVarying` or a `Derived` of them, read at
    each stratum and absolute time.
    A parameter has no length, so give `stop` unless `add` sets it.
  - `history`: the outputs at times `start - h` to `start - 1`, oldest
    first, length `h` for a single series or `S × h`; zeros when left out.
    A number is the one output before `start` of a single stratum.
    The recursion reads the last ``D`` outputs, with ``D`` at least `L`
    and at least the [`ComposableRecurrences.depth`](@ref) of each part,
    and a shorter history is zero-padded.
    A modifier's `Init` sees all of it.
  - `state`: a [`ComposableRecurrences.State`](@ref) to resume from, in
    place of `history`; `record = (:state,)` returns the next one.
  - `add`: `nothing`, a scalar, length `T` or `S × T`, read at time `t`,
    or a parameter, as for `gain`.
  - `start`: the first time; `1`, or `state.t` when resuming.
    With `start = h + 1` the seed sits at times `1:h`, and the
    time-indexed inputs cover it.
  - `stop`: the last time; by default the common length of the
    time-indexed inputs (`gain`, `add`), required without one.
  - `record`: a tuple of what to return beside the output `y`, which
    makes the call return a named tuple with fields in the order `y`,
    `state`, `trace`:
      - `:state`, the [`ComposableRecurrences.State`](@ref) after the last
        step;
      - `:trace`, with `trace.modifiers` holding each modifier's series
        per step, a [`ComposableRecurrences.ntrace`](@ref) by `T` matrix of
        its [`ComposableRecurrences.Trace`](@ref) records, and
        `trace.pressure` the pressure ``K_t p_t`` each step drew against,
        laid out as `y`, as [`ComposableRecurrences.pressure`](@ref)
        returns it; both differentiable as the output is.
        Named modifiers give `trace.modifiers` as a named tuple keyed by
        their names, and a tuple of modifiers gives a tuple;
      - `:pressure`, or a modifier's name, for that part of the trace alone,
        read as above, as `trace.pressure` or `trace.modifiers.name`;
      - `:force`, for `trace.force`, the value
        ``\gamma_t \odot K_t p_t + a_t`` of each step before the modifiers,
        laid out as `y` and differentiable as it is.
        It is built only when named, so `:trace` alone leaves it empty;
        record `(:trace, :force)` for both.
        The parts not named are not built: they come back empty, so the
        call returns the type a whole trace has, and add no cotangent.
    `record = ()` returns `(; y)`, and without `record` the call returns
    `y`.
    Pass the tuple as a literal, or in a `Val`, as
    `record = Val((:trace,))`, where it reaches the call as a variable or
    the call is compiled from its argument types alone; the return type
    then infers from the argument types.
  - `include_history`: when `true`, `y` is the history followed by the
    run, and each trace has zero columns over the history, so the output
    and the trace share their times; `false` by default.
    The state is unchanged.
    It needs `history`, not `state`.

Every time-indexed array, kernels, couplings and modifier parameters
included, must cover `stop`.
Only a kernel takes `Primary()` indexing; the constructor rejects it in
the coupling or a modifier.
The output is length `stop - start + 1` for a single series or `S` rows of
it; the history sets which, and the number of strata.
The output number type follows the inputs and fields; see
[Output number type](@ref explanation-eltype).
The constructor checks once whether the local step can rebuild every
part it differentiates and stores the result in the field `rebuilds`; see
[Rules and plain AD](@ref adjoint-routing).

# Arguments
- `kernel`: the kernel, lag 1 first, or a kernel of
  [delays](@ref ComposableRecurrences.delay_masses).

# Keyword Arguments
- `coupling`: how the strata's kernel convolutions mix; `I` by default.
- `modifiers`: a tuple of modifiers applied after the core of each step,
  or a named tuple, as `modifiers = (; pool, imports)`, whose names key
  their traces and `record` reads.
- `lags`: for a kernel of delays only, the number of lags from lag 0.
- `step`: for a kernel of delays only, the width of a lag in the delays'
  own unit; `1` by default.

# Examples
```jldoctest
using ComposableRecurrences
g = [0.6, 0.3, 0.1]                   # weights on lags 1, 2, 3
K = [0.9 0.1; 0.2 0.8]
R = fill(1.1, 2, 10)
r = Recurrence(g; coupling = K)
y = r(R; history = ones(2, 3))

# The seed followed by the run, with the seed at times 1 to 3: the seed's
# 3 columns, then the run's 10.
h = ones(2, 3)
whole = r(hcat(h, R); history = h, start = 4, include_history = true)

# Resume from the returned state over the same inputs.
fit = r(R; history = ones(2, 3), stop = 5, record = (:state,))
size(whole), y ≈ hcat(fit.y, r(R; state = fit.state))

# output

((2, 13), true)
```
"""
struct Recurrence{K, C, M <: Tuple, B, N} <: AbstractOperator
    "The kernel, lag 1 first."
    kernel::K
    "How the strata's kernel convolutions mix."
    coupling::C
    "The modifiers, applied in order after the core of each step."
    modifiers::M
    "Whether the local step rebuilds the parts that use it."
    rebuilds::B
    function Recurrence(
            kernel::K, coupling::C, modifiers::M, names::Val = Val(nothing)
        ) where {K, C, M <: Tuple}
        _check_kernel_shape(kernel)
        _check_coupling_shape(coupling)
        _check_pairwise_coupling(kernel, coupling)
        _check_secondary(coupling, modifiers)
        return Recurrence(
            _Checked(), kernel, coupling, modifiers,
            _check_parts(kernel, coupling, modifiers), names
        )
    end
    function Recurrence(
            ::_Checked, kernel::K, coupling, modifiers::M, rebuilds::B,
            ::Val{N} = Val(nothing)
        ) where {K, M <: Tuple, B, N}
        C = _stored_coupling(coupling)
        return new{K, typeof(C), M, B, N}(kernel, C, modifiers, rebuilds)
    end
end

function Recurrence(
        kernel; coupling = I, modifiers = (), lags = nothing, step = 1
    )
    lags === nothing || return Recurrence(
        _delay_kernel(kernel, lags, 1, step); coupling, modifiers
    )
    _check_no_step(step)
    _check_no_delays(kernel)
    k, C = _fold(kernel, _as_coupling(coupling))
    return Recurrence(k, C, Tuple(modifiers), _modifier_names(modifiers))
end

# A coupling is strata × strata, so a bare third axis can only be time.
_as_coupling(C) = C
_as_coupling(C::AbstractArray{<:Real, 3}) = TimeVarying(C)

# The modifiers' names, the keys of a named tuple of modifiers; a tuple
# names none. A name cannot be one that `record` reads for another part.
_modifier_names(modifiers) = Val(nothing)
function _modifier_names(modifiers::NamedTuple{N}) where {N}
    foreach(_check_modifier_name, N)
    return Val(N)
end
function _check_modifier_name(name::Symbol)
    name in _RECORD_PARTS || return nothing
    throw(
        ArgumentError(
            "a modifier cannot be named $(repr(name)), which record reads " *
                "as $(join(map(repr, _RECORD_PARTS), ", ", " or "))"
        )
    )
end
# The names `record` reads for the parts of a call other than modifiers.
const _RECORD_PARTS = (:state, :trace, :pressure, :force)
# The modifiers' names as a `Val`, `Val(nothing)` when they have none.
_names(::Recurrence{K, C, M, B, N}) where {K, C, M, B, N} = Val(N)

# The identity coupling is stored with an integer scale: reverse AD on Julia
# 1.11 loses a scalar field's gradient beside a field wrapping a `Bool` in
# uninferred code. Route couplings in a `Pairwise` kernel are stored as given.
_stored_coupling(J::UniformScaling{Bool}) = UniformScaling(Int(J.λ))
_stored_coupling(C) = C

# Only a kernel takes `Primary()` indexing: the coupling and modifiers are
# walked once here, so the walk at each call checks only that they cover
# `stop`.
function _check_secondary(coupling, modifiers::Tuple)
    _check_times(:coupling, coupling, nothing)
    _check_times(:modifiers, modifiers, nothing)
    _tuple_foreach(_check_not_form, modifiers)
    return nothing
end

# A depletion form's step reads a population where a modifier's reads the
# time, and it has no `Init`, so a bare form among the modifiers would run
# silently wrong.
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
function (::_RecurrenceFlat{N})(kernel, coupling, modifiers, rebuilds) where {N}
    return Recurrence(kernel, coupling, modifiers, Val(N))
end
function ConstructionBase.constructorof(
        ::Type{<:Recurrence{K, C, M, B, N}}
    ) where {K, C, M, B, N}
    return _RecurrenceFlat{N}()
end

# A kernel and coupling with a cheaper equivalent form, such as routes that
# fold into one kernel, are replaced by it.
_fold(kernel, coupling) = (kernel, coupling)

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
The state a [`Recurrence`](@ref) call with `record = (:state,)` returns
with its output, passed back as `state` to resume.

After a call that ended at absolute time ``t_1`` it carries

```math
\big(\, (y_{t_1 - L + 1}, \dots, y_{t_1}),\ \
(s^{(1)}_{t_1}, \dots, s^{(m)}_{t_1}),\ \ t_1 + 1 \,\big),
```

where ``y_t`` is the output at time ``t`` (one entry per stratum),
``L`` the number of kernel weights and ``s^{(n)}_{t_1}`` the state of the
``n``-th of ``m`` modifiers after the last step.
`history` holds the last ``L`` outputs, `states` each modifier's state and
`t` the time of the next step, ``t_1 + 1``.
A call with `state` continues exactly as one call over both ranges would.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
r = Recurrence([0.5, 0.5])
(; state) = r(fill(1.1, 6); history = ones(2), stop = 3, record = (:state,))
state.t, round.(r(fill(1.1, 6); state); digits = 3)

# output

(4, [1.317, 1.407, 1.498])
```
"""
struct State{H, M, T}
    "The last outputs, as many as the buffer depth, in the history's layout."
    history::H
    "Each modifier's state."
    states::M
    "The time of the next step."
    t::T
end

# A Primary() kernel reads the column of each value's own time, so a seed of
# length `m` needs `start > m`. Checked once per call, so out of line.
_check_primary_seed(kernel, history, start) = nothing
_check_primary_seed(::TimeVarying{Primary}, ::Nothing, start) = nothing
@noinline function _check_primary_seed(::TimeVarying{Primary}, history, start)
    m = _seed_length(history)
    start > m || throw(
        ArgumentError(
            "a Primary() kernel reads the column of each value's own time, " *
                "so a seed of length $m needs start > $m, not start = $(repr(start))"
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
Base.@propagate_inbounds _weight(g::TimeVarying{<:Any, <:AbstractMatrix}, a, b, i, τ) = g.x[i, τ]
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

# A native loop: at these lengths a BLAS call costs more than the arithmetic.
_kdot(g::AbstractVector, H, t, τ, L, a) = _window_sum(g, H, t, L, a)
_kdot(g::PerStratum, H, t, τ, L, a) = _window_sum(view(g.x, a, :), H, t, L, a)
# A run of independent strata with no modifiers. One stratum carries its last
# value in a register; more interleave. Other number types keep one
# out-of-line loop, where the split gains nothing and costs `Enzyme` more.
struct _Chained{G}
    g::G
end
_chain(g, ms, ::Type) = g
function _chain(g::Union{AbstractVector, PerStratum}, ::Tuple{}, ::Type{<:_IEEEFloat})
    return _Chained(g)
end
# Stratum `k`'s weights, oldest lag first.
_stratum_weights(g::AbstractVector, k) = g
_stratum_weights(g::PerStratum, k) = view(g.x, k, :)
# Both sums start from `+0.0`, so they agree on signed zeros with the
# general step.
@inline function _kdot(c::_Chained, H, t, τ, L, a)
    return _window_dot(_stratum_weights(c.g, a), H, t, L, a)
end
# The window from row `t`, its newest lag added last; that lag is read from
# the buffer, or is `y` when a run carries its last value.
@inline _window_dot(g, H, t, L, a) = _window_dot(g, H, t, L, a, H)
@inline function _window_dot(g, H, t, L, a, y)
    L >= 1 || return zero(promote_type(eltype(g), eltype(H)))
    acc = _span_dot(g, H, t, 1, L - 1, a)
    return @inbounds muladd(g[L], _newest(y, t + L - 1, a), acc)
end
@inline _newest(H::AbstractMatrix, r, a) = @inbounds H[r, a]
@inline _newest(y, r, a) = y
# The gain, coefficient and `newest` scale `y` together, so a step waits on
# one fused multiply-add; this rounds differently from the interleaved step,
# so the two agree to round-off.
@inline function _chained_step!(
        w, newest, H, pr, gain, add, C, y, t, τ, L, D, k
    )
    # Its own loop rather than `_span_dot`: with the shared body, plain
    # reverse-mode AD of a renewal took about a tenth longer.
    o = t + D - L - 1
    older = zero(promote_type(eltype(w), eltype(H)))
    if L > 1
        @inbounds @_float_simd typeof(older) for i in 1:(L - 1)
            older += w[i] * H[o + i, k]
        end
    end
    pk = muladd(newest, y, older)
    _record_pressure!(pr, pk, _coef(C, k) * pk, t, k)
    γ = @inbounds _at(gain, k, τ) * _coef(C, k)
    v = muladd(γ * newest, y, muladd(γ, older, @inbounds(_at(add, k, τ))))
    @inbounds H[D + t, k] = v
    return v
end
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
function _kdot(g::Union{_TVColumns{Primary}, _TVPerStratum{Primary}}, H, t, τ, L, a)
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
_lags(g::TimeVarying{Secondary, <:_AnyRagged}, τ, L) = 1:length(_colview(g.x, τ))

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

# Only the `D` history rows start at zero; each later row is written by its
# step before any step reads it.
function _buffer(h, ::Type{Tp}, D, T, S) where {Tp}
    H = similar(h, Tp, D + T, S)
    fill!(view(H, 1:D, :), zero(Tp))
    return H
end
_buffer(::_CPUArray, ::Type{Tp}, D, T, S) where {Tp} = _cpu_buffer(Tp, D, T, S)
function _cpu_buffer(::Type{Tp}, D, T, S) where {Tp}
    H = Matrix{Tp}(undef, D + T, S)
    for k in 1:S, i in 1:D
        H[i, k] = zero(Tp)
    end
    return H
end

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
function _load_history!(H::Array, h::AbstractMatrix, D)
    m = size(h, 2)
    n = min(m, D)
    for i in 1:n, k in axes(H, 2)
        H[D - n + i, k] = h[k, m - n + i]
    end
    return H
end

# The buffer rows `rows`, back in the public layout of history `h`.
_public(H, rows, h::AbstractVector) = H[rows, 1]
_public(H, rows, h::AbstractMatrix) = permutedims(H[rows, :])
# A CPU buffer transposes in one pass, with no intermediate copy.
function _public(H::Array, rows::AbstractUnitRange, h::AbstractMatrix)
    # Explicit axes, not `:`: a `Colon` index breaks trimmed builds (#527).
    checkbounds(H, rows, axes(H, 2))
    Y = similar(H, size(H, 2), length(rows))
    o = first(rows) - 1
    @inbounds for j in axes(Y, 2), k in axes(Y, 1)
        Y[k, j] = H[o + j, k]
    end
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

# Wide numbers are transposed in place so the output takes over the buffer.
function _output(H::Matrix{Tp}, D, T, h::AbstractMatrix) where {Tp}
    (isbitstype(Tp) && sizeof(Tp) > _INPLACE_BYTES) ||
        return _public(H, (D + 1):(D + T), h)
    S = size(H, 2)
    x = _transpose!(vec(H), D + T, S)
    return reshape(deleteat!(x, 1:(D * S)), S, T)
end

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
# strata × time input.
_empty_history(gain, add) = _empty_history(_layout_like(gain, add))
# The input whose layout, a vector or strata × time, a history takes.
_layout_like(gain, add) = gain isa AbstractMatrix ? gain : add
_empty_history(x::AbstractMatrix) = similar(x, Bool, size(x, 1), 0)
_empty_history(x) = zeros(Bool, 0)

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
function _resume(history, ::Nothing, start, gain, add)
    h = history === nothing ? _empty_history(gain, add) :
        _seed_history(history, _layout_like(gain, add))
    return h, nothing, start
end
function _resume(history, state::State, start, gain, add)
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
_seed_history(h, like) = h
_seed_history(h::Number, like) = fill(h, 1)
_seed_history(h::Number, like::AbstractMatrix) = fill(h, 1, 1)
_seed_length(h) = size(h, ndims(h))
_seed_length(::Number) = 1

# The run's buffer, `D + T` rows by `S` strata, with the history loaded.
function _history_buffer(h, ::Type{Tp}, D, T, S) where {Tp}
    return _load_history!(_buffer(h, Tp, D, T, S), h, D)
end

# The call builds the positional arguments `(gain, add, h, s0, τ0, stop)`
# and routes them through the native rules; `route` is `r` or `NoAdjoint(r)`.
Base.@constprop :aggressive @inline function _invoke(
        r::Recurrence, route, gain = true; history = nothing, state = nothing,
        add = nothing, start = _start(state), stop = nothing, record = nothing,
        include_history::Bool = false
    )
    include_history && _check_joinable(state)
    args = _run_args(r, gain, history, state, add, start)
    names = _names(r)
    rec = _record(record, names)
    traced, stated = _tracing(rec, names), _recording(rec, Val(:state))
    sel = _selection(rec, names, Val(length(r.modifiers)))
    return _routed(
        traced, stated, rec, r, route, args, stop, sel, include_history
    )
end
# One call over both flags, so that a rule derived from types alone splits.
# Inlined, as `_run_args` is, so a backend that differentiates the call
# builds no shadow of the argument tuple. With `joined` the history is
# joined in front of the output, which the scan writes there itself.
@inline function _routed(traced, stated, rec, r, route, args, stop, sel, joined)
    if _scans(traced, stated, r, args)
        y = _scan_call(route, r, args, stop, joined)
        return _recorded(rec, traced, stated, y, r)
    end
    op = _call_op(traced, stated, _linear_parts(route, r, args[3]), sel)
    out = adjoint_call(_reroute(route, op), args..., stop)
    joined || return _recorded(rec, traced, stated, out, r)
    y = _joined(traced, stated, out, args[3])
    return _recorded(rec, traced, stated, y, r)
end

# == The history in front of the output ==

# A resumed call starts from a state, so it has no seed to join.
_check_joinable(::Nothing) = nothing
@noinline function _check_joinable(state)
    throw(
        ArgumentError(
            "include_history joins the seed passed as history, and a call " *
                "resumed from a state has none; join state.history yourself"
        )
    )
end

# The output with the history `h` in front, and each trace with zero columns
# over the history, so the trace and the output share their times.
_joined(::Val{false}, ::Val{false}, y, h) = _join_history(h, y)
_joined(::Val{false}, ::Val{true}, (y, state), h) = (_join_history(h, y), state)
function _joined(::Val{true}, ::Val{false}, (y, trace), h)
    return _join_history(h, y), _pad_trace(trace, h)
end
function _joined(::Val{true}, ::Val{true}, ((y, state), trace), h)
    return (_join_history(h, y), state), _pad_trace(trace, h)
end
# A part the call did not build stays empty.
function _pad_trace(trace, h)
    m = size(h, ndims(h))
    modifiers = map(x -> _pad_part(x, m), trace.modifiers)
    pressure, force = _pad_part(trace.pressure, m), _pad_part(trace.force, m)
    return (; modifiers, pressure, force)
end
_pad_part(x, m) = size(x, ndims(x)) == 0 ? x : _pad_front(x, m)

# `x` followed by `y` along time, the last axis. A host output is filled
# by a loop, which every backend differentiates, a view `x` included;
# other arrays are joined with `cat`.
_join_history(x, y) = cat(x, y; dims = ndims(y))
function _join_history(x::AbstractVecOrMat, y::Array)
    m = size(x, ndims(x))
    out = similar(y, _with_times(y, m + size(y, ndims(y)))...)
    _copy_times!(out, x, 0)
    _copy_times!(out, y, m)
    return out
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

# What a call records beside `y`, checked once: `nothing` unless `record`
# is given, so that a call without it compiles without its arms. Besides
# `:state` and `:trace` it may name parts of the trace alone: `:pressure`,
# `:force`, or a modifier by its name.
_record(::Nothing, names) = nothing
Base.@constprop :aggressive function _record(
        record::Tuple{Vararg{Symbol}}, names
    )
    foreach(name -> _check_record(name, names), record)
    allunique(record) || _duplicate_record(record)
    return record
end
function _record(rec::Val{R}, names) where {R}
    R isa Tuple{Vararg{Symbol}} || _bad_record(rec)
    _record(R, names)
    return rec
end
@noinline function _duplicate_record(record)
    throw(ArgumentError("record names each part once, got $(record)"))
end
_record(record, names) = _bad_record(record)
@noinline function _bad_record(record)
    throw(
        ArgumentError(
            "record is a tuple of the names to return beside y, such as " *
                "(:state,), (:trace,), (:pressure,) or (:state, :trace), or " *
                "such a tuple in a Val; got $(_describe(record))"
        )
    )
end
function _check_record(name::Symbol, ::Val{N}) where {N}
    name in _RECORD_PARTS && return true
    N !== nothing && name in N && return true
    return _record_error(name, N)
end
@noinline function _record_error(name, N)
    name === :pressures && throw(
        ArgumentError(
            "the pressures are a part of the trace: record = (:pressure,) " *
                "and read trace.pressure"
        )
    )
    known = N === nothing ? "" : ", or a modifier's name, $(join(N, ", "))"
    throw(
        ArgumentError(
            "record names :state, :trace, :pressure or :force$(known); " *
                "got " *
                "$(repr(name)). Name the modifiers, as " *
                "modifiers = (; name = m), to record one modifier's trace"
        )
    )
end
# The name is a `Val` so that a record in a `Val` answers from the types
# alone.
_recording(::Nothing, ::Val) = Val(false)
# A branch, not `Val(name in rec)`, so that it infers as a two-way union.
Base.@constprop :aggressive function _recording(rec::Tuple, ::Val{name}) where {name}
    return name in rec ? Val(true) : Val(false)
end
_recording(::Val{R}, ::Val{name}) where {R, name} = Val(name in R)
# Whether a call records any part of its trace.
_tracing(::Nothing, names) = Val(false)
Base.@constprop :aggressive function _tracing(rec::Tuple, names)
    return _traces_any(rec, names) ? Val(true) : Val(false)
end
function _traces_any(rec::Tuple, ::Val{N}) where {N}
    (:trace in rec || :pressure in rec || :force in rec) && return true
    N === nothing && return false
    return any(n -> n in rec, N)
end
# The parts of the trace a call builds: a flag for each of its `m`
# modifiers and one for the pressure, all set for `:trace`, and one for the
# force, set only when it is named. They are values, so a call returns the
# same type whichever parts it builds.
_selection(::Nothing, names, m) = _all_parts(m)
_selection(::Val{R}, names, m) where {R} = _selection(R, names, m)
function _selection(rec::Tuple, ::Val{N}, ::Val{m}) where {N, m}
    force = :force in rec
    :trace in rec && return (; _all_parts(Val(m))..., force)
    mods = N === nothing ? ntuple(_ -> false, Val(m)) : map(n -> n in rec, N)
    return (; modifiers = mods, pressure = :pressure in rec, force)
end
function _all_parts(::Val{m}) where {m}
    modifiers = ntuple(_ -> true, Val(m))
    return (; modifiers, pressure = true, force = false)
end
# Generated after its helper, so a record in a `Val` answers from the types
# alone.
@generated function _tracing(::Val{R}, names::Val) where {R}
    return :(Val{$(_traces_any(R, names()))}())
end

# The operator a call routes: the recurrence, with its state, its trace or
# both in its output.
_call_op(::Val{false}, ::Val{false}, r, sel) = r
_call_op(::Val{true}, ::Val{false}, r, sel) = _WithTrace(r, sel)
_call_op(::Val{false}, ::Val{true}, r, sel) = _WithState(r)
_call_op(::Val{true}, ::Val{true}, r, sel) = _WithTrace(_WithState(r), sel)
# Without `record` the call returns `y`; with it, a named tuple of `y` and
# what it names, in the order `y`, `state`, `trace`.
_recorded(::Nothing, traced, stated, y, r) = y
function _recorded(::Union{Tuple, Val}, ::Val{false}, ::Val{false}, y, r)
    return (; y)
end
function _recorded(
        ::Union{Tuple, Val}, ::Val{false}, ::Val{true}, (y, state), r
    )
    return (; y, state)
end
function _recorded(
        ::Union{Tuple, Val}, ::Val{true}, ::Val{false}, (y, trace), r
    )
    return (; y, trace = _user_trace(trace, y, r))
end
function _recorded(
        ::Union{Tuple, Val}, ::Val{true}, ::Val{true}, ((y, state), trace), r
    )
    return (; y, state, trace = _user_trace(trace, y, r))
end

# The trace as a call returns it: each modifier's trace with its rows named
# (`trace_rows`), and the modifiers keyed by their names when they have
# them. A part the call did not build is empty.
function _user_trace(trace, y, r)
    S = _nstrata(y)
    rows = map((m, x) -> _named_rows(m, x, S), r.modifiers, trace.modifiers)
    return (;
        modifiers = _named(rows, _names(r)), trace.pressure, trace.force,
    )
end
_named(modifiers, ::Val{nothing}) = modifiers
_named(modifiers, ::Val{N}) where {N} = NamedTuple{N}(modifiers)

# A gain or add given as a parameter, read at each stratum and absolute
# time with `param` and reversed with `add_param!`, as a modifier's are.
const _ParamInput = Union{PerStratum, TimeVarying, Derived, Gather}
Base.@propagate_inbounds _at(x::_ParamInput, k, t) = param(x, k, t)
_check_input(name, x) = _check_unwrapped(name, x)
_check_input(name, x::_ParamInput) = (_check_param(name, x); nothing)
_check_strata(name, x::_ParamInput, S) = _check_param_strata(name, x, S)
_check_input_times(name, x, stop) = nothing
_check_input_times(name, x::_ParamInput, stop) = _check_times(name, x, stop)

@inline function _run_args(r, gain, history, state, add, start)
    _check_start(start)
    _check_input(:gain, gain)
    _check_input(:add, add)
    # The step loop reads them without bounds checks.
    _require_one_based(gain)
    _require_one_based(add)
    h, s0, τ0 = _resume(history, state, start, gain, add)
    _check_primary_seed(r.kernel, history, start)
    return gain, add, h, s0, τ0
end

Base.@constprop :aggressive function forward(
        r::Recurrence, ::Run, gain = true; history = nothing, state = nothing,
        add = nothing, start = _start(state), stop = nothing, record = nothing
    )
    op = _trace_op(_forward_record(_record(record, _names(r))), r)
    return _run_forward(op, _run_args(r, gain, history, state, add, start)..., stop)
end
# `forward` returns no state, so `:trace` is the one name it records. It is
# the operator's own entry point, so its trace is the rule's: every part,
# with the modifiers' traces in a tuple; only a call names them or picks
# parts.
_forward_record(rec) = _forward_record(rec, _recording(rec, Val(:state)))
function _forward_record(rec, ::Val{false})
    _only_trace(rec)
    return _recording(rec, Val(:trace))
end
_forward_record(rec, ::Val{true}) = _forward_record_error(rec)
_only_trace(::Nothing) = nothing
_only_trace(::Val{R}) where {R} = _only_trace(R)
function _only_trace(rec::Tuple)
    all(==(:trace), rec) || _forward_record_error(rec)
    return nothing
end
@noinline function _forward_record_error(rec)
    throw(
        ArgumentError(
            "forward(r, Run(); record) records :trace only, got $(repr(rec))"
        )
    )
end
_trace_op(::Val{false}, r) = r
_trace_op(::Val{true}, r) = _WithTrace(r)

# == Rule or plain AD: routing and the local step ==

# A call that records its state routes through the rules too: a recurrence
# whose output is `(y, state)`.
struct _WithState{R <: Recurrence} <: AbstractOperator
    r::R
end

# The route is read off the types so it folds; `rebuilds` records whether the
# local step can rebuild each part (read per call by `_fit`).
function uses_adjoint(r::Recurrence, ::Run)
    return _type_adjoint(r) && r.rebuilds !== false
end
uses_adjoint(w::_WithState, ::Run) = uses_adjoint(w.r, Run())
_type_adjoint(r::Recurrence) = _parts_adjoint(r.kernel, r.coupling, r.modifiers)
_type_adjoint(w::_WithState) = _type_adjoint(w.r)
function _parts_adjoint(kernel, C, ms)
    return _kernel_adjoint(kernel) && _primary_adjoint(C) !== :none &&
        _all_modifiers_adjoint(ms)
end
_all_modifiers_adjoint(::Tuple{}) = true
function _all_modifiers_adjoint(ms::Tuple)
    return _modifier_adjoint(first(ms)) !== :none &&
        _all_modifiers_adjoint(Base.tail(ms))
end

# Routes add their couplings, which the local step rebuilds and fits.
_kernel_adjoint(kernel) = true
_no_adjoint_kernel(kernel) = ()
_kernel_couplings(kernel) = ()

# `:pullback` (its own `pullback!`), `:local` (a local derivative, when its
# float parameters can be rebuilt with dual numbers), `:linear` (declared
# linear) or `:none`, which includes a `Derived` map with float fields.
function _modifier_adjoint(m)
    _linear_step(m) && return :linear
    _derived_local(m) || return :none
    uses_adjoint(m, Step()) && return :pullback
    _local_step_kind(m) && _array_params(m) && !_reads_outputs(m) && return :local
    _block_local(m) && return :local
    return :none
end
_local_step_kind(m) = _strata_loop(m) || _whole_step(m)
# A depletion with pools is blockwise but its forms get unresolved
# parameters, so a rebuild with one entry for a `PerStratum` would break a
# form that indexes it; one whose forms lack a pullback takes plain AD.
function _block_local(m)
    return !_strata_loop(m) && _blocks(m) !== nothing && _local_params(m) &&
        !_reads_outputs(m)
end
_block_local(::Depletion) = false
# A modifier whose step reads and writes the whole step's values at once:
# neither pointwise nor blockwise.
_whole_step(m) = !_strata_loop(m) && _blocks(m) === nothing
# A whole-step modifier the rule differentiates with its local derivative.
_whole_local(m) = _whole_step(m) && _modifier_adjoint(m) === :local

# How the rule differentiates the coupling's `Pressure()` step: as for a
# modifier, with `:local` when its float parameters are all scalars.
function _coupling_adjoint(C)
    uses_adjoint(C, Pressure()) && return :pullback
    _derived_local(C) && _array_params(C) && return :local
    return :none
end
# A linear coupling is replaced by its matrix per call; routes keep theirs.
_primary_adjoint(C) = _linear_coupling(C) ? :linear : _coupling_adjoint(C)

# `Val(true)` when the types send no part to the local step, so the route
# folds; else whether each rebuilt part gives its scalars back, or `nothing`
# when a part needs the dual-number extension and it is not loaded, so `_fit`
# checks at call time.
function _check_parts(kernel, C, ms::Tuple)
    _duals_loaded(nothing) || isempty(_dual_whys(kernel, C, ms)) || return nothing
    if !_parts_adjoint(kernel, C, ms)
        C_why = _primary_adjoint(C) === :none ? (_part_why(C),) : ()
        _note_plain((_no_adjoint_kernel(kernel)..., C_why..., _no_adjoint(ms...)...))
        return Val(true)
    end
    parts = _primary_parts(C, _kernel_couplings(kernel)...)
    return _check_rebuilds((parts..., _local_parts(ms...)...))
end
_check_rebuilds(::Tuple{}) = Val(true)
function _check_rebuilds(parts::Tuple)
    oks = map(_check_rebuild, parts)
    any(isnothing, oks) && return nothing
    failed = _failed(parts, oks)
    isempty(failed) && return true
    _note_plain(map(_rebuild_why, failed))
    return false
end
_failed(::Tuple{}, ::Tuple{}) = ()
function _failed(ps::Tuple, oks::Tuple)
    rest = _failed(Base.tail(ps), Base.tail(oks))
    return first(oks) ? rest : (first(ps), rest...)
end
_rebuild_why(p::_FormPart) = _rebuild_why(p.form)
function _rebuild_why(p)
    name = nameof(typeof(p))
    _reads_too_many(p) &&
        return "$name reads more than $_READ_CAP entries of its arrays in a step"
    return "$name cannot be rebuilt from its own parameters"
end
# The couplings, modifiers and depletion forms the local step rebuilds.
function _local_part(C)
    return _coupling_adjoint(C) === :local && _holds_floats(C) ? (C,) : ()
end
_coupling_parts() = ()
_coupling_parts(C, Cs...) = (_local_part(C)..., _coupling_parts(Cs...)...)
function _primary_parts(C, Cs...)
    _linear_coupling(C) && return _coupling_parts(Cs...)
    return _coupling_parts(C, Cs...)
end
_local_parts() = ()
_local_parts(m, ms...) = (_local_modifier(m)..., _local_parts(ms...)...)
function _local_modifier(m)
    return _modifier_adjoint(m) === :local && _holds_floats(m) ? (m,) : ()
end
_local_modifier(m::Depletion) = _rebuilt_forms(_forms(m.pieces)...)
_rebuilt_forms() = ()
function _rebuilt_forms(f, fs...)
    return (_rebuilt_form(f) ? (_FormPart(f),) : ())..., _rebuilt_forms(fs...)...
end
function _rebuilt_form(f)
    return !uses_adjoint(f, Step()) && _scalar_params(f) && _param_tuple(f) !== ()
end

# Keyed on the message, so the same parts with other number types, dual
# numbers included, log nothing more.
const _PLAIN_NOTED = Set{String}()
const _PLAIN_LOCK = ReentrantLock()
function _note_plain(whys::Union{Tuple, AbstractVector}, what = "Recurrence")
    msg = string(
        what, " gradients use plain AD of the whole operator: ",
        join(unique(whys), "; ")
    )
    new = @lock _PLAIN_LOCK (msg in _PLAIN_NOTED ? false : (push!(_PLAIN_NOTED, msg); true))
    new || return nothing
    @info msg
    return nothing
end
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
    return "$name has no pullback! the rule can use"
end
_part_why(m::Depletion) = _form_why(_forms(m.pieces)...)
_form_why() = "Depletion has a Derived map that holds floats"
_form_why(f, fs...) = _form_adjoint(f) ? _form_why(fs...) : _part_why(f)

# A part the local step cannot rebuild sends every call to plain AD.
function _fit(r::Recurrence, gain, add, h, args...)
    r.rebuilds === false && return :none
    return _parts_fit(r, h, _last_time(gain, add, args...))
end
# Built before the dual-number extension loaded: check parts at call time.
# Without the extension the call takes the rule, whose reverse pass says to
# load it.
function _fit(r::Recurrence{<:Any, <:Any, <:Tuple, Nothing}, gain, add, h, args...)
    _check_now(r) || return :none
    return _parts_fit(r, h, _last_time(gain, add, args...))
end
# The call's last time, as the run takes it: `stop` when given, else the
# inputs' extent in time, else 2.
_last_time(gain, add, s0 = nothing, τ0 = 1, stop = nothing, args...) =
    something(stop, _extent(gain), _extent(add), 2)
function _parts_fit(r, h, tlast = 2)
    couplings = _couplings_fit(h, r.coupling, _kernel_couplings(r.kernel)...)
    return _worse(couplings, _steps_fit(r.modifiers, _nstrata(h), tlast))
end
# A whole-step modifier's local derivative seeds the step's values, its
# state and its parameters, and takes the same routes as a coupling's.
function _steps_fit(ms::Tuple, S, tlast = 2)
    return reduce(_worse, map(m -> _step_fit(m, S, tlast), ms); init = :one)
end
function _step_fit(m, S, tlast = 2)
    _whole_local(m) || return :one
    return _local_fit(S + nstate(m, S) + _step_inputs(m, S, tlast))
end
# For a modifier that reads fewer entries than its arrays hold, seed the most
# a step reads at times 1, 2 and `tlast`; else every entry. A step that reads
# more as the run goes on routes on its last step; past the cap, plain AD.
function _step_inputs(m, S, tlast = 2)
    _reads_step(m) || return _ninputs(m)
    q = length(_param_tuple(m))
    return q + min(_probe_step_reads(m, S, tlast), _nparams(m) - q)
end
# Seed only read entries when one step reads fewer than the arrays hold, the
# same number at times 1 and 2; otherwise seed all, through views.
function _reads_fewer(m, S)
    _reads_step(m) || return false
    return _probe_step_reads(m, S) < _nparams(m) - length(_param_tuple(m))
end
# Past two passes of dual numbers the benchmarks in the developer testing page
# find plain AD cheaper.
function _local_fit(n)
    n <= _LOCAL_PRESSURE && return :one
    return n <= _LOCAL_PRESSURE_WIDE ? :wide : :none
end
# The route that holds for both of two parts.
function _worse(a::Symbol, b::Symbol)
    (a === :none || b === :none) && return :none
    return a === :wide || b === :wide ? :wide : :one
end
# The construction check of `r`'s parts, run on its primal values when it
# is called; the backend extensions do not differentiate it. Without the
# dual-number extension, parts that take a local derivative send the call to
# plain AD, which needs no dual numbers. It logs nothing here, as a primal
# call runs it too; a reverse pass says why (`_note_missing_duals`).
function _check_now(r::Recurrence)
    _duals_loaded(nothing) || isempty(_dual_whys(r.kernel, r.coupling, r.modifiers)) ||
        return false
    parts = (
        _primary_parts(r.coupling, _kernel_couplings(r.kernel)...)...,
        _local_parts(r.modifiers...)...,
    )
    return _check_rebuilds(parts) !== false
end
_fit(w::_WithState, args...) = _fit(w.r, args...)
# A kernel of at least `_WIDE_RULE_LAGS` lags per stratum, for which a wide
# call takes the rule where a backend's reverse pass allows it
# (`_wide_rule`). On a 5 by 5 user coupling the rule measured 0.51-0.65 of
# plain AD's time at 10 to 12 lags per stratum and level at 8. With 4 or
# fewer it was slower on most wide calls (1.03-1.64), though a whole-step
# modifier measured 0.85 at 3.
const _WIDE_RULE_LAGS = 10
function _long_kernel(r::Recurrence, gain, add, h, args...)
    return _nlags(r.kernel) >= _WIDE_RULE_LAGS * _nstrata(h)
end
_long_kernel(w::_WithState, args...) = _long_kernel(w.r, args...)
# The parts of `r` whose reverse pass takes a local derivative, each with why
# it needs the dual-number extension.
function _dual_whys(kernel, C, ms)
    Cp = _primary_adjoint(C) === :local || _derived_duals(C) ? (C,) : ()
    Ck = filter(K -> _coupling_adjoint(K) === :local, _kernel_couplings(kernel))
    k = _derived_duals(kernel) ? (kernel,) : ()
    whys = String[map(_dual_why, (k..., Cp..., Ck...))...]
    # A modifier's own-init check reads the method table at run time, so the
    # reasons are collected into a vector rather than a filtered tuple.
    foreach(ms) do m
        if _needs_duals(m)
            push!(whys, _dual_why(m))
        elseif _init_needs_duals(m)
            push!(whys, _init_dual_why(m))
        end
    end
    return whys
end
function _needs_duals(m)
    return _modifier_adjoint(m) === :local || _local_modifier(m) !== () ||
        _derived_duals(m)
end
function _init_dual_why(m)
    return "$(nameof(typeof(m))) sets its own initial state without a " *
        "`pullback!` for `Init`, and its local derivative needs " *
        "`ForwardDiff`; add `using ForwardDiff` for the faster rule"
end
# Called by the reverse-mode rules of `_plain_hook`, so only a reverse pass
# through plain AD logs, once, which parts need the dual-number extension.
# A `NoAdjoint` call opted out of the rule, so it says nothing.
function _note_missing_duals(op)
    _duals_loaded(nothing) || !_derived_duals(op) ||
        _note_plain((_dual_why(op),), _operator_name(op))
    return nothing
end
_operator_name(op) = string(nameof(typeof(op)))
_note_missing_duals(w::_WithState) = _note_missing_duals(w.r)
function _note_missing_duals(r::Recurrence)
    _duals_loaded(nothing) && return nothing
    whys = _dual_whys(r.kernel, r.coupling, r.modifiers)
    isempty(whys) || _note_plain(whys)
    return nothing
end
# A held `Derived` map is named first; otherwise each part says why it takes
# a local derivative.
_dual_why(p) = _derived_duals(p) ? _derived_why(p) : _local_why(p)
function _local_why(p)
    return "$(nameof(typeof(p))) has no `pullback!`, and its local " *
        "derivative needs `ForwardDiff`; add `using ForwardDiff` for the " *
        "faster rule"
end
function _local_why(::Depletion)
    return "a Depletion form without a `pullback!` takes a local derivative, " *
        "which needs `ForwardDiff`; add `using ForwardDiff` for the faster rule"
end
function _derived_why(p)
    return "$(nameof(typeof(p))) holds a Derived map whose partials are " *
        "taken with dual numbers, which needs `ForwardDiff`; add " *
        "`using ForwardDiff` for the faster rule"
end
function _coupling_fit(C, h)
    _coupling_adjoint(C) === :local || return :one
    return _local_fit(_nstrata(h) + _ninputs(C))
end
# The route that covers every coupling's fit: plain AD over the wider route
# over one pass.
_couplings_fit(h, C) = _coupling_fit(C, h)
_couplings_fit(h, C, Cs...) = _worse(_coupling_fit(C, h), _couplings_fit(h, Cs...))
# The parameters a coupling's local step seeds: its float scalars, folded
# from the type, or every scalar and array entry.
_ninputs(C) = _scalar_params(C) ? length(_param_tuple(C)) : _nparams(C)

# Parameter forms a step reads one entry of through `param`, at stratum `k`
# and time `t`: the local derivative seeds only that entry, as a scalar.
const _EntryParam = Union{
    PerStratum{<:AbstractVector{<:AbstractFloat}},
    TimeVarying{<:Any, <:AbstractVector{<:AbstractFloat}},
    TimeVarying{<:Any, <:PerStratum{<:AbstractMatrix{<:AbstractFloat}}},
    TimeVarying{<:Any, <:_Piecewise{<:AbstractVector{<:AbstractFloat}}},
    TimeVarying{<:Any, <:_Piecewise{<:PerStratum{<:AbstractMatrix{<:AbstractFloat}}}},
}

# A closure's captured floats are beyond the local derivative's reach.
# Evaluated once per type by a generated function so the route folds.
function _has_array_params(::Type{T}, entries::Bool) where {T}
    entries && T <: _EntryParam && return false
    T <: AbstractArray && return eltype(T) <: AbstractFloat || !isconcretetype(eltype(T))
    T <: Function && return _has_float(T)
    T <: Union{Real, Nothing, Symbol, AbstractString} && return false
    isconcretetype(T) || return true
    for F in fieldtypes(T)
        _has_array_params(F, entries) && return true
    end
    return false
end

# Whether a type holds a float, or a field of unknown type that may. A
# plain function or a callable singleton has no fields, so holds none.
function _has_float(::Type{T}) where {T}
    T <: Union{Integer, Nothing, Symbol, AbstractString, Type, Module} && return false
    T <: Real && return true
    T <: AbstractArray && return _has_float(eltype(T))
    isconcretetype(T) || return true
    for F in fieldtypes(T)
        _has_float(F) && return true
    end
    return false
end
# Arrays of numbers are allowed: the local step seeds float entries, and
# integers, ranges and index vectors are not parameters.
function _has_opaque_params(::Type{T}) where {T}
    if T <: AbstractArray
        E = eltype(T)
        isconcretetype(E) || return true
        return !(E <: Real) && _has_float(E)
    end
    T <: Function && return _has_float(T)
    T <: Union{Real, Nothing, Symbol, AbstractString} && return false
    isconcretetype(T) || return true
    for F in fieldtypes(T)
        _has_opaque_params(F) && return true
    end
    return false
end
# After its helpers: a generator sees only the methods defined before it.
@generated _scalar_params(m) = !_has_array_params(m, false)
@generated _local_params(m) = !_has_array_params(m, true)
# A `Diagonal` or sparse matrix: a step may read its fields, not its entries.
function _has_structured_floats(::Type{T}) where {T}
    T <: _EntryParam && return false
    T <: AbstractArray && return eltype(T) <: AbstractFloat && !(T <: StridedArray)
    T <: Union{Real, Nothing, Symbol, AbstractString, Function} && return false
    isconcretetype(T) || return false
    return any(_has_structured_floats, fieldtypes(T))
end
# Whether the local step can seed every float of a part: its scalars and
# the entries of its strided float arrays.
@generated function _array_params(m)
    return !_has_opaque_params(m) && !_has_structured_floats(m)
end
# Whether a type holds a parameter read through `param` (`_EntryParam`).
function _has_entries(::Type{T}) where {T}
    T <: _EntryParam && return true
    T <: Union{AbstractArray, Real, Nothing, Symbol, AbstractString, Function} &&
        return false
    isconcretetype(T) || return false
    return any(_has_entries, fieldtypes(T))
end
# The step wraps each array so that the entries it reads are dual numbers, and
# adds their cotangents to those entries.
@generated function _reads_step(m)
    return _has_array_params(m, false) && !_has_opaque_params(m) &&
        !_has_structured_floats(m) && !_has_entries(m)
end

# == Linear parts ==

# A coupling or whole-step modifier declared linear, without a `pullback!`
# of its own for the role.
_linear_coupling(C) = islinear(C) && !uses_adjoint(C, Pressure())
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
    return Recurrence(_Checked(), r.kernel, C, ms, r.rebuilds, _names(r))
end
_as_matrix(::Val{false}, C, S) = C
_as_matrix(::Val{true}, C, S) = _coupling_matrix(C, S)
_as_step(::Val{false}, m, S) = m
_as_step(::Val{true}, m, S) = _LinearStep(_step_matrix(m, S))

# `_WithState` builds the state to resume from; a plain call does not need it.
function _run_forward(r::Recurrence, gain, add, h, s0, τ0, stop, cache = Val(true))
    Y, _, _, cache = _recur(r, gain, add, h, s0, τ0, stop, cache)
    return Y, cache
end
_primal(r::Recurrence, args...) = first(_recur(r, args..., Val(:primal)))

function _run_forward(w::_WithState, gain, add, h, s0, τ0, stop, cache = Val(true))
    Y, H, states, cache = _recur(w.r, gain, add, h, s0, τ0, stop, cache)
    return (Y, _state(Y, H, states, h, τ0)), cache
end
function _primal(w::_WithState, gain, add, h, s0, τ0, stop)
    Y, H, states = _recur(w.r, gain, add, h, s0, τ0, stop, Val(false))
    return Y, _state(Y, H, states, h, τ0)
end

# == Resuming: the returned state and its checks ==

# Read from `Y` and `h` rather than the buffer, which a strata output may have
# taken over (`_output`).
function _state(Y, H, states, h, τ0)
    T = size(Y, ndims(Y))
    D = size(H, 1) - T
    return State(_state_history(Y, h, eltype(H), D, T), states, τ0 + T)
end
function _state_history(Y, h, ::Type{Tp}, D, T) where {Tp}
    T >= D && return copy(selectdim(Y, ndims(Y), (T - D + 1):T))
    # The buffer's history rows after the first `T`, as `_load_history!`
    # loads them: the last of `h`, right aligned, zero before.
    out = fill!(similar(Y, Tp, _with_times(Y, D)...), zero(Tp))
    m = size(h, ndims(h))
    n = min(m, D - T)
    selectdim(out, ndims(out), (D - T - n + 1):(D - T)) .=
        selectdim(h, ndims(h), (m - n + 1):m)
    selectdim(out, ndims(out), (D - T + 1):D) .= Y
    return out
end
_with_times(Y::AbstractVector, n) = (n,)
_with_times(Y::AbstractMatrix, n) = (size(Y, 1), n)

_tape(x::AbstractArray) = copy(x)
_tape(x) = x

# A resumed call skips `Init`, so it runs the checks `Init` would: each
# modifier's `nstate` entries, and its fields and parts against the strata.
_check_states(modifiers, s0, S) = foreach(eachindex(modifiers), modifiers, s0) do i, m, s
    _check_modifier_params(m, S)
    _check_modifier_strata(m, S)
    n = nstate(m, S)
    length(s) == n || throw(
        ArgumentError(
            "modifier $i ($(nameof(typeof(m)))) has a state of length " *
                "$(length(s)); expected nstate(m, $S) = $n"
        )
    )
end

# == The run: buffer loop and step ==

# Checks the call, then runs the buffer loop at the promoted eltype.
function _recur(
        r::Recurrence, gain, add, h, s0, τ0, stop, cache::Val; picks = nothing
    )
    (; L, D, S, T) = _checked_call(r, gain, add, h, s0, τ0, stop)
    Tp = _buffer_eltype(param_eltype((r, gain, add, h, s0)), r.modifiers)
    return _run(Tp, r, gain, add, h, s0, τ0, L, D, S, T, cache; picks)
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
    s0 === nothing || _check_states(modifiers, s0, S)
    stop = _stop(stop, (:gain => _extent(gain), :add => _extent(add)))
    τ0 >= 1 || throw(ArgumentError("start ($τ0) must be at least 1"))
    stop >= τ0 - 1 || throw(
        ArgumentError("stop ($stop) is before start ($τ0)")
    )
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
@inline function _pressure_at(C::_PointwiseCoupling, kernel, p, q, H, t, τ, L, k)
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
_all_pointwise(ms::Tuple) = _strata_loop(first(ms)) && _all_pointwise(Base.tail(ms))

# Modifiers the series step runs stratum by stratum: pointwise ones, and a
# blockwise one whose groups are single strata (`_group_series`). The latter
# only on host arrays and with no trace written or read per stratum, as its
# trace and device steps run on the whole vectors, and for one stratum: with
# more, the vector step over all of them is as fast or faster.
_all_series(::Tuple{}, rec, H) = true
function _all_series(ms::Tuple, rec, H)
    return _series_ok(first(ms), _first(rec), H) &&
        _all_series(Base.tail(ms), _tail(rec), H)
end
function _series_ok(m, R, H)
    return _strata_loop(m) ||
        (_group_series(m) && _plain_record(R) && !_on_gpu(H) && size(H, 2) == 1)
end
# A blockwise modifier with one value per group that the series step may run
# through its group step; a modifier type opts in, as its group step and
# pullback must be the whole of its step.
_group_series(m) = false
_one_value(::Val{B}) where {B} = B[1] == 1
_one_value(::Nothing) = false
_plain_record(::Nothing) = true
_plain_record(::NamedTuple{(:V, :S, :A)}) = true
_plain_record(R) = false
_first(::Nothing) = nothing
_first(rec::Tuple) = first(rec)

# `rec` holds records or trace sinks (see `_TraceSink`).
@inline _thread(::Tuple{}, ::Tuple{}, rec, v, τ, t, k) = v
@inline function _thread(ms::Tuple, states::Tuple, rec, v, τ, t, k)
    m = first(ms)
    v′ = _series_stage!(
        Val(_strata_loop(m)), m, first(states), _first(rec), v, τ, t, k
    )
    return _thread(Base.tail(ms), Base.tail(states), _tail(rec), v′, τ, t, k)
end
@inline function _series_stage!(::Val{true}, m, s, R, v, τ, t, k)
    sk = s[k]
    R === nothing || _record!(R, v, sk, t, k)
    v′, s′ = _step(m, v, sk, τ, k)
    s[k] = s′
    R === nothing || _trace_step!(R, m, v, sk, v′, s′, τ, t, k)
    return v′
end
# Group `k` of a modifier with one value per group is stratum `k`, so its
# state entries are gathered and stepped as the vector step's group body does.
@inline function _series_stage!(::Val{false}, m, s, R, v, τ, t, k)
    ns, G = _group_entries(m, s)
    sk = _gather(s, Val(ns), G, k)
    R === nothing || _record_group!(R, v, sk, t, k, G)
    (v′,), s′ = @inline _block_step(m, (v,), sk, τ, k)
    _scatter!(s, s′, G, k)
    return v′
end
# The state entries per group and the number of groups.
function _group_entries(m, s)
    ns = _state_entries(_blocks(m))
    return ns, length(s) ÷ ns
end
_state_entries(::Val{B}) where {B} = B[2]
function _state_entries(::Nothing)
    throw(ArgumentError("a modifier without blocks has no group state entries"))
end
function _record_group!(R, v, s, t, k, G)
    R.V[k, t] = v
    _record_group_state!(R.S, s, t, k, G)
    return nothing
end
function _record_group_state!(R::AbstractMatrix, s, t, k, G)
    _scatter!(view(R, :, t), s, G, k)
    return nothing
end
_record_group_state!(R::AbstractVector, s, t, k, G) = nothing
# Group `k`'s recorded state entering step `t`.
_group_state_at(R::AbstractMatrix, n, G, k, t) = _gather(view(R, :, t), n, G, k)
_group_state_at(R::AbstractVector, n, G, k, t) = _gather(R, n, G, k)
_tail(::Nothing) = nothing
_tail(rec::Tuple) = Base.tail(rec)
function _record!(rec, v, s, t, k)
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
_record_state!(R::AbstractMatrix, s, t, k) = (R[k, t] = s; nothing)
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
_state_at(R::AbstractMatrix, k, t) = R[k, t]
_state_at(R::AbstractVector, k, t) = R[k]
_states_at(R::AbstractMatrix, t) = view(R, :, t)
_states_at(R::AbstractVector, t) = R

# Run vector-level modifiers in tuple order, recording their inputs, or
# writing their traces into trace sinks.
_stages_rec!(::Tuple{}, ::Tuple{}, ::Tuple{}, v, τ, t) = nothing
function _stages_rec!(ms::Tuple, states::Tuple, rec::Tuple, v, τ, t)
    _stage_rec!(first(rec), first(ms), v, first(states), τ, t)
    return _stages_rec!(Base.tail(ms), Base.tail(states), Base.tail(rec), v, τ, t)
end
function _stage_rec!(R, m, v, s, τ, t)
    _copy_column!(R.V, v, t)
    _record_states!(R.S, s, t)
    _stage!(m, v, s, τ)
    _record_states!(R.A, s, t)
    return nothing
end

# Each modifier's initial state, written by its Init into a vector at the
# buffer eltype.
function _init_state(::Type{Tp}, m, h, S) where {Tp}
    _check_modifier_params(m, S)
    s = _zeros(h, Tp, nstate(m, S))
    forward!(m, Init(), s, h)
    return s
end

# No step reads another stratum, with the run's records `rec` and buffer `H`.
_independent(coupling, kernel, modifiers, rec, H) = false
function _independent(
        ::_PointwiseCoupling, kernel, modifiers::Tuple, rec, H
    )
    return !(kernel isa _PairwiseKernel) && _all_series(modifiers, rec, H) &&
        !_reads_across(modifiers)
end

@inline function _value!(pr, gain, add, coupling, kernel, p, q, H, t, τ, L, D, k)
    pk, xk = _step_pressure(coupling, kernel, p, q, H, t, τ, L, D, k)
    _record_pressure!(pr, pk, xk, t, k)
    return @inbounds _core(coupling, gain, add, k, τ, pk, xk)
end
# A pointwise coupling's coefficient joins the gain, so each step waits on one
# fused multiply-add rather than two products and a sum.
Base.@propagate_inbounds _core(C, gain, add, k, τ, pk, xk) = _affine(gain, add, k, τ, xk)
Base.@propagate_inbounds function _core(C::_PointwiseCoupling, gain, add, k, τ, pk, xk)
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

# == Step loops ==

# Time outermost: interleaving strata overlaps their waits on their own last
# values; stratum outermost measured slower despite contiguous columns.
function _series_body!(
        ks, ex, H, pr, gain, add, coupling, kernel, p, q, ms, states, rec, τ0, L,
        D, T
    )
    for (ts, g, _) in _kernel_runs(kernel, τ0, T)
        c = _chain(g, ms, eltype(H))
        if c isa _Chained && size(H, 2) == 1
            _carried_run!(
                c, _run_steps(ts, T), first(ks), H, pr, gain, add, coupling,
                τ0, L, D
            )
        elseif size(H, 2) == 1 && _carries(g, H)
            _carried_run!(
                g, _run_steps(ts, T), first(ks), H, pr, gain, add, coupling,
                ms, states, rec, τ0, L, D
            )
        else
            _steps_in!(
                _series_step!, ex, ts, T,
                ks, H, pr, gain, add, coupling, c, p, q, ms,
                states, rec, τ0, L, D
            )
        end
    end
    return nothing
end

# A threaded block of one stratum among several still interleaves, so it
# rounds as the serial run does. The row before the run is the history's, or
# none for a run with no lags.
function _carried_run!(c, steps, k, H, pr, gain, add, coupling, τ0, L, D)
    row = D + first(steps) - 1
    y = row >= 1 ? @inbounds(H[row, k]) : zero(eltype(H))
    w = _stratum_weights(c.g, k)
    newest = L >= 1 ? @inbounds(w[L]) : zero(eltype(w))
    for t in steps
        y = _chained_step!(
            w, newest, H, pr, gain, add, coupling, y, t, τ0 + t - 1, L, D, k
        )
    end
    return nothing
end

# Only a host `Array`, as the buffer is read without bounds checks, and a fixed
# or per-stratum kernel.
_carries(g, H) = false
_carries(::Union{AbstractVector, PerStratum}, ::Array) = true
function _carried_run!(
        g, steps, k, H, pr, gain, add, coupling, ms, states, rec, τ0, L, D
    )
    row = D + first(steps) - 1
    y = row >= 1 ? @inbounds(H[row, k]) : zero(eltype(H))
    w = _stratum_weights(g, k)
    for t in steps
        τ = τ0 + t - 1
        pk = _window_dot(w, H, t + D - L, L, k, y)
        xk = _coef(coupling, k) * pk
        _record_pressure!(pr, pk, xk, t, k)
        x = @inbounds _core(coupling, gain, add, k, τ, pk, xk)
        y = _thread(ms, states, rec, x, τ, t, k)
        @inbounds H[D + t, k] = y
    end
    return nothing
end

# Each run is `(steps, kernel, j)`: `nothing` steps means every step, and `j`
# indexes the reverse pass's kernel buffer.
_kernel_runs(kernel, τ0, T) = ((nothing, kernel, 1),)
_run_steps(::Nothing, T) = 1:T
_run_steps(ts::AbstractUnitRange, T) = ts
_run_buffer(kbuf, kernel, j) = kbuf

# `_steps!` over the steps `ts` of a call of `T` steps.
@inline function _steps_in!(body::F, ex, ::Nothing, T, args::Vararg{Any, N}) where {F, N}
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
        t, ks, H, pr, gain, add, coupling, kernel, p, q, ms, states, rec, τ0, L, D
    )
    τ = τ0 + t - 1
    for k in ks
        _step_body!(
            k, H, pr, gain, add, coupling, kernel, p, q, ms, states, rec, t, τ,
            L, D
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

# Stratum `k` at step `t`, collected for the modifiers' vector Step.
function _value_body!(k, v, pr, gain, add, coupling, kernel, p, q, H, t, τ, L, D)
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
            _stages!(modifiers, states, v, τ)
        else
            _stages_rec!(modifiers, states, rec, v, τ, t)
        end
        _each!(_store_body!, Serial(), H, S, S, H, v, D + t)
    end
    return nothing
end

_sink_trace(::Nothing, ::Nothing, h) = nothing
function _sink_trace(rec, pr, h)
    return (; modifiers = _sink_traces(rec), pressure = _output_layout(pr.X, h))
end

# `cache`: `Val(true)` the reverse cache, `Val(:traced)` plus pressures,
# `Val(:trace)` traces only, `Val(false)` nothing. Row `D + t` holds time
# `τ0 + t - 1`; a threaded run splits independent strata once per call.
function _run(
        ::Type{Tp}, r, gain, add, h, s0, τ0, L, D, S, T, cache::Val;
        picks = nothing
    ) where {Tp}
    return _with_executor() do ex
        _run(Tp, ex, r, gain, add, h, s0, τ0, L, D, S, T, cache; picks)
    end
end

# == Strata-major runs ==

# A plain call returns only the output. Independent strata may run
# strata-major (`_strata_major`); AD never does (see `_untraced`).
function _run(
        ::Type{Tp}, ex, r, gain, add, h, s0, τ0, L, D, S, T, ::Val{:primal};
        picks = nothing
    ) where {Tp}
    if _strata_major(Tp, ex, r, gain, add, h, s0, L, S) && _untraced()
        return (_strata_major_run(Tp, r, gain, add, h, τ0, L, D, S, T),)
    end
    y, = _run(Tp, ex, r, gain, add, h, s0, τ0, L, D, S, T, Val(false))
    return (y,)
end

# The most lags the strata-major run takes. Past them the time-major buffer,
# which reads each stratum's window contiguously, is the faster layout.
const _STRATA_MAJOR_LAGS = 3

# The recurrences the strata-major run takes: a fixed kernel, a pointwise
# coupling and no modifiers.
const _StrataMajorCoupling = Union{
    UniformScaling, Diagonal{<:Real, <:Vector},
}
const _StrataMajorOp = Recurrence{
    <:Vector{<:Real}, <:_StrataMajorCoupling, Tuple{},
}
function _strata_major(::Type{Tp}, ex, r, gain, add, h, s0, L, S) where {Tp}
    # One stratum runs as a chained run, which rounds differently.
    return Tp <: _IEEEFloat && ex isa Serial && r isa _StrataMajorOp &&
        _on_host(gain) && _on_host(add) && h isa AbstractMatrix &&
        _on_host(h) && s0 === nothing && S >= 2 &&
        1 <= L <= _STRATA_MAJOR_LAGS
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
    g = _oldest_first(r.kernel)
    C = r.coupling
    Hs = Matrix{Tp}(undef, S, D + T)
    m = size(h, 2)
    n = min(m, D)
    @inbounds for j in 1:(D - n), k in 1:S
        Hs[k, j] = zero(Tp)
    end
    @inbounds for i in 1:n, k in 1:S
        Hs[k, D - n + i] = h[k, m - n + i]
    end
    Ht = transpose(Hs)
    for t in 1:T
        τ = τ0 + t - 1
        @inbounds for k in 1:S
            pk = _window_dot(g, Ht, t + D - L, L, k)
            Hs[k, D + t] = _core(C, gain, add, k, τ, pk, nothing)
        end
    end
    return reshape(deleteat!(vec(Hs), 1:(D * S)), S, T)
end

function _run(
        ::Type{Tp}, ex, r, gain, add, h, s0, τ0, L, D, S, T, ::Val{C};
        picks = nothing
    ) where {Tp, C}
    keep = C === true || C === :traced
    coupling = r.coupling
    kernel = _kept_kernel(Val(keep), _run_kernel(Tp, r.kernel, h, S))
    H = _history_buffer(h, Tp, D, T, S)
    # Parameters that read the outputs are bound to this call's buffer.
    modifiers = _bind(r.modifiers, H, nothing, D - τ0 + 1)
    states = if s0 === nothing
        map(m -> _init_state(Tp, m, h, S), modifiers)
    else
        map(s -> _state_vector(Tp, s), s0)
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
    rec = keep ? map((m, s) -> _records(h, Tp, m, s, S, T), modifiers, init) :
        _sinks(Val(C), h, Tp, modifiers, states, S, T, picks)
    work = S * _kwork(kernel, S, L)
    if _independent(coupling, kernel, modifiers, rec, H)
        # A stratum on its own reads only its kernel convolution, so the run
        # needs no pressure vectors.
        _blocks!(
            _series_body!, ex, H, S, _work(_RunLoop(), H, T * work),
            ex, H, pr, gain, add, coupling, kernel, nothing, nothing, modifiers,
            states, rec, τ0, L, D, T
        )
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
                states, rec, τ0, L, D, S, _work(_StepLoop(), H, work)
            )
        end
    end
    # The cache keeps the buffer, so a recorded run's output copies the rows
    # after the history rather than taking them over.
    Y = keep ? _public(H, (D + 1):(D + T), h) : _output(H, D, T, h)
    # The cache holds copies of the inputs whose values the reverse pass
    # reads, so a caller overwriting them after the call cannot change the
    # gradient.
    cache = keep ?
        (;
            r, kernel, gain = _tape(gain), add, h = _tape(h), s0, τ0, L, D, S,
            T, H, pr, rec, init, states,
        ) : _sink_trace(rec, pr, h)
    return Y, H, states, cache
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

# Arguments
- `I0`: the value at the last step; a vector gives one per stratum.
- `r`: the rate per step; with a vector `I0`, a scalar or one per
  stratum.
  [`ComposableRecurrences.growth_rate`](@ref) gives it from a
  reproduction number and generation interval.
- `L`: the number of steps, at least 1, usually the kernel length.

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
"""
exponential_history(I0::Real, r::Real, L::Integer) = I0 .* exp.(r .* _steps_to_last(L))
function exponential_history(I0::AbstractVector, r, L::Integer)
    return I0 .* exp.(r .* transpose(_steps_to_last(L)))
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
# run. With `joined` the history fills the output's first `o` times.
@inline function _scan_call(route, r, (gain, add, h, s0, τ0), stop, joined)
    (; stop) = _checked_call(r, gain, add, h, s0, τ0, stop)
    k, C = r.kernel, r.coupling
    o = size(h, ndims(h))
    joined && return _scan_route(route, k, C, gain, add, h, τ0, stop, o)
    return _scan_route(route, k, C, gain, add, h, τ0, stop, nothing)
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

function _run_forward(op::_Scan, gain, add, h, τ0, stop, o)
    y = _scan(_scan_coef(op), gain, add, h, τ0, stop, o)
    return y, (; y = copy(y), gain = _tape(gain), h, τ0, o)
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

# The scan's output, with the history in its first `o` times when the call
# joins it (`o` is then the history's length). Without a join `o` is
# `nothing`, a zero known from the type, so the default call compiles as if
# the offset were not there.
_offset(::Nothing) = 0
_offset(o::Integer) = o
function _scan(c, gain, add, h::AbstractVector, τ0, stop, o′, step! = _scan!)
    o = _offset(o′)
    Tp = _scan_eltype(c, gain, add, h)
    y = Vector{Tp}(undef, o + stop - τ0 + 1)
    o > 0 && _copy_times!(y, h, 0)
    step!(y, c, gain, add, _scan_seed(h, Tp, 1), τ0, 1, 1, o′)
    return y
end
function _scan(c, gain, add, h::AbstractMatrix, τ0, stop, o′, step! = _scan!)
    o = _offset(o′)
    Tp = _scan_eltype(c, gain, add, h)
    S = size(h, 1)
    y = Matrix{Tp}(undef, S, o + stop - τ0 + 1)
    o > 0 && _copy_times!(y, h, 0)
    for k in 1:S
        step!(y, c, gain, add, _scan_seed(h, Tp, k), τ0, k, S, o′)
    end
    return y
end

# Stratum `k` of `y` from seed `v`, its entry at step `j` in linear position
# `(j - 1) S + k`. Two steps at a time, as
# `y_{t+1} = d_{t+1} d_t y_{t-1} + (d_{t+1} a_t + a_{t+1})` with
# `d_t = c γ_t`, so the chain from one value to the next has one
# multiply-add per two steps and the rest runs beside it. A backend
# extension's rule is on `_scan!`; `_scan_steps!` is the loop itself.
# Step `j` is at linear position `(o + j - 1) S + k`, after the `o` times
# of a joined history.
function _scan!(y, c, gain, add, v, τ0, k, S, o)
    return _scan_steps!(y, c, gain, add, v, τ0, k, S, o)
end
function _scan_steps!(y, c, gain, add, v, τ0, k, S, o′)
    o = _offset(o′)
    n = length(y) ÷ S - o
    j = 1
    @inbounds while j < n
        t = τ0 + j - 1
        d₁, d₂ = c * _at(gain, k, t), c * _at(gain, k, t + 1)
        a₁ = _at(add, k, t)
        y[(o + j - 1) * S + k] = muladd(d₁, v, a₁)
        v = muladd(d₂ * d₁, v, muladd(d₂, a₁, _at(add, k, t + 1)))
        y[(o + j) * S + k] = v
        j += 2
    end
    @inbounds if j == n
        t = τ0 + j - 1
        y[(o + j - 1) * S + k] =
            muladd(c * _at(gain, k, t), v, _at(add, k, t))
    end
    return nothing
end
