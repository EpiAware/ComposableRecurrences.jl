# == Modifier traces ==

# A step's trace is read from the records the rule keeps, so a call that
# does not ask for one runs as before.

@doc raw"""
The role of a modifier's trace: what a call with `record = Trace()` records
for it at each step.

At absolute time ``t`` the modifier maps its values and state
``(v_t, s_{t-1})`` to ``(v'_t, s_t)``, and its trace is

```math
r_t = R_M\big(v_t,\ s_{t-1},\ v'_t,\ s_t\big),
```

with ``R_M`` the modifier's own map: by default its state after the step,
``r_t = s_t``, and a modifier whose state never changes, such as
[`ComposableRecurrences.Transform`](@ref), records nothing.
A [`ComposableRecurrences.Depletion`](@ref) with a draw records its pools after
the step, the value it passes on ``y_t`` and the overflow
``d_t + Q_{t-1} - y_t``, what its draws leave of the demand ``d_t`` and
the queue ``Q_{t-1}`` (zero without one), with rows for each pool, then
the values passed on, then the overflows, each over the strata or groups;
without a draw it records the amount each flow moves, a row per flow over
the groups, by name when every flow is named.
[`ComposableRecurrences.Redistribute`](@ref) records its arrivals, its
state.
A pointwise or blockwise modifier records a trace of its own with a
[`ComposableRecurrences.trace`](@ref) method, a pure function of one
stratum's, or one group's, values and state before and after the step.
A whole-step modifier ([`ComposableRecurrences.blocks`](@ref) `nothing`)
records one with `forward!(m, Trace(), r, v, s, v′, s′, t)`, writing the
step's column `r` of [`ComposableRecurrences.ntrace`](@ref) rows.
Its pullback, `pullback!(grads, m, Trace(), v, s, t)`, is given
`grads = (; piece, trace, v, s, v′, s′)`: `trace` holds the cotangent of
`r`, and the pullback adds the cotangents of the step's inputs and outputs
into `v`, `s`, `v′` and `s′` and those of the modifier's parameters into
`piece`.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
r = Recurrence([0.5, 0.5]; modifiers = (CR.Depletion(100.0),))
run = r(1.2; history = ones(2), stop = 2, record = CR.Trace())
round.(only(run.trace); digits = 3)

# output

3×2 Matrix{Float64}:
 98.807  97.516
  1.193   1.291
  0.007   0.024
```
"""
struct Trace end

@doc raw"""
Return the number of rows of a modifier's trace for `S` strata, one column
per step.

For a modifier with ``r`` trace values per stratum, or per group of a
blockwise modifier with ``G`` groups,

```math
n_r = r S \quad \text{or} \quad n_r = r G;
```

the default is the modifier's [`ComposableRecurrences.nstate`](@ref), its
state after each step, or none for a modifier whose state never changes
([`ComposableRecurrences.isstateless`](@ref)).

# Arguments
- `m`: the modifier.
- `S`: the number of strata.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
CR.ntrace(CR.Transform(clamp, 0.0, 1.0), 3), CR.ntrace(CR.Depletion(100.0), 3)

# output

(0, 9)
```
"""
ntrace(m, S) = isstateless(m) ? 0 : nstate(m, S)

@doc raw"""
Return the names of a modifier's trace rows for `S` strata, or `nothing`.

A named tuple of row counts ``n_1, \dots, n_J``, in row order and summing
to [`ComposableRecurrences.ntrace`](@ref) ``n_r``,

```math
\sum_{j=1}^{J} n_j = n_r ,
```

makes a call return the trace as a named tuple of views of its matrix, one
per name; `nothing`, the default, returns one matrix.

# Arguments
- `m`: the modifier.
- `S`: the number of strata.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
P = [0.0 1.0 0.0; 1.0 0.0 0.0; 0.0 0.0 1.0]
m = CR.Allocate(
    [1:2, 3:3], 10.0; imports = (0.2, P), trace_imports = Val(true)
)
CR.trace_rows(m, 3)

# output

(pattern = 3, imports = 3)
```
"""
trace_rows(m, S) = nothing

# A modifier's trace as a call returns it: one matrix, or a named tuple of
# views of its rows (`trace_rows`), so naming them copies nothing. A trace
# not built has no rows, so each named part is empty too.
_named_rows(m, x, S) = _named_rows(trace_rows(m, S), x)
_named_rows(::Nothing, x) = x
function _named_rows(rows::NamedTuple{N}, x) where {N}
    stops = accumulate(+, values(rows))
    starts = map((n, b) -> b - n + 1, values(rows), stops)
    return NamedTuple{N}(map((a, b) -> _rows(x, a, b), starts, stops))
end
_rows(x, a, b) = view(x, size(x, 1) == 0 ? (1:0) : (a:b), :)

@doc raw"""
Return the values modifier `m` records at one stratum and step, as a tuple,
from its parameters `θ`, the value and state before the step, `v` and `s`,
and after it, `v′` and `s′`.

For a modifier with a [`ComposableRecurrences.step`](@ref) method it is the
map ``R_M`` of the [trace](@ref ComposableRecurrences.Trace) at stratum
``i`` and absolute time ``t``,

```math
r_{t,i} = R_M\big(\theta_{t,i},\ v_{t,i},\ s_{t-1,i},\ v'_{t,i},\ s_{t,i}\big),
```

a tuple of ``n`` numbers, with
[`ComposableRecurrences.ntrace`](@ref) `(m, S)` declared as ``n S``.
A blockwise modifier gets the tuples of its group's values and state
entries, and `ntrace(m, S)` is ``n`` per group.
Without a method the modifier records its state after the step.
The method takes its arguments after the modifier untyped, allocates
nothing and writes nothing, as `step` does.
The reverse pass differentiates it with one forward-mode pass over
`(v, s, v′, s′, θ)`.

# Arguments
- `m`: the modifier.
- `θ`: its parameters at this stratum, or group, and time.
- `v`, `s`: the value and state before the step.
- `v′`, `s′`: the value and state after it.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
struct Smooth{A}
    a::A
end
CR.init(::Smooth, θ, history) = last(history)
function CR.step(::Smooth, θ, v, s)
    s′ = θ.a * s + (1 - θ.a) * v
    return s′, s′
end
CR.ntrace(::Smooth, S) = 2S
CR.trace(::Smooth, θ, v, s, v′, s′) = (s′, v - s′)
r = Recurrence([0.5, 0.5]; modifiers = (Smooth(0.5),))
run = r(2.0; history = [1.0, 2.0], stop = 3, record = CR.Trace())
only(run.trace)

# output

2×3 Matrix{Float64}:
 2.5  3.5  4.75
 0.5  1.0  1.25
```
"""
function trace end
# The placeholder's, so the method table is not empty (see `_NoModifier`).
trace(::_NoModifier, θ, v, s, v′, s′) = ()

# == The trace of one stratum or group ==

# The values a pointwise modifier records at stratum `k`, or a blockwise one
# at group `k`, as a tuple: its `trace`, or its state after the step. A
# built-in whose parameters are not its fields has its own methods.
Base.@propagate_inbounds function _unit_trace(m, v, s, v′, s′, t, k)
    _has_trace(m) || return _state_trace(s′)
    return @inline trace(m, _theta(m, k, t), v, s, v′, s′)
end
@inline _state_trace(s′::Tuple) = s′
@inline _state_trace(s′) = (s′,)

# The cotangents `(v̄, s̄, v̄′, s̄′)` the trace's cotangent `r̄`, a tuple, adds
# to those of the step's inputs and outputs, with the parameters' added
# into the mirror `m̄`. The step runs again for its outputs.
Base.@propagate_inbounds function _unit_trace_back(m̄, m, r̄, v, s, t, k)
    _has_trace(m) || return _state_trace_back(r̄, v, s)
    θ = _theta(m, k, t)
    v′, s′ = @inline step(m, θ, v, s)
    v̄, s̄, v̄′, s̄′, θ̄ = _trace_grads(m, θ, v, s, v′, s′, r̄, _active(m̄, m))
    _add_theta!(m̄, m, θ̄, k, t)
    return v̄, s̄, v̄′, s̄′
end
# The state's own cotangent is the trace's; a group's is the tuple, and a
# stratum's its one entry.
@inline function _state_trace_back(r̄::Tuple, v, s)
    z = zero(first(r̄))
    return _zeros_like(v, z), _zeros_like(s, z), _zeros_like(v, z),
        _shaped_like(s, r̄)
end
@inline _zeros_like(x::Tuple, z) = map(_ -> z, x)
@inline _zeros_like(x, z) = z
@inline _shaped_like(s::Tuple, r̄) = r̄
@inline _shaped_like(s, r̄) = only(r̄)
@inline function _trace_grads(m, θ, v, s, v′, s′, r̄, ::Val{true})
    f = @inline z -> @inline trace(m, z[5], z[1], z[2], z[3], z[4])
    return _dual_back(f, (v, s, v′, s′, θ), r̄)
end
@inline function _trace_grads(m, θ, v, s, v′, s′, r̄, ::Val{false})
    f = @inline z -> @inline trace(m, θ, z[1], z[2], z[3], z[4])
    v̄, s̄, v̄′, s̄′ = _dual_back(f, (v, s, v′, s′), r̄)
    return v̄, s̄, v̄′, s̄′, (;)
end

# The values a unit records, checked against the `n` its `ntrace` declares.
@inline _trace_values(m, r::NTuple{n, Any}, ::Val{n}) where {n} = r
@noinline function _trace_values(m, r, ::Val{n}) where {n}
    throw(
        ArgumentError(
            "the trace of $(nameof(typeof(m))) is $(_describe(r)); " *
                "ntrace declares a tuple of $n values per stratum or group"
        )
    )
end

# == The trace of a step ==

# A whole-step modifier's own trace, read from the method tables as its
# step is (`_has_whole_step`).
function _has_whole_trace(m)
    sig = Tuple{
        typeof(forward!), typeof(m), Trace, Any, Any, Any, Any, Any, Any,
    }
    return Core._hasmethod(sig)
end

# A modifier's trace at one step into its column `col`: per stratum, per
# group, or a whole-step modifier's own `forward!`, which defaults to its
# state after the step. A modifier whose state never changes records nothing.
function _trace!(col, m, v, s, v′, s′, t)
    isstateless(m) && return nothing
    _whole_step(m) && return _whole_trace!(col, m, v, s, v′, s′, t)
    B = _blocks(m)
    G = _trace_groups(B, length(v))
    _each!(_trace_body!, Serial(), v, G, G, col, m, v, s, v′, s′, t, B, G)
    return nothing
end
function _whole_trace!(col, m, v, s, v′, s′, t)
    _has_whole_trace(m) || return _copy_trace!(col, s′)
    _written(m, forward!(m, Trace(), col, v, s, v′, s′, t))
    return nothing
end
function _copy_trace!(r::AbstractVector, s′)
    length(r) == length(s′) || throw(
        DimensionMismatch("trace has $(length(r)) entries, state $(length(s′))")
    )
    copyto!(r, s′)
    return nothing
end
# A trace's cotangent added into that of the state it copies.
function _add_trace!(s̄′, r̄::AbstractVector)
    _on_gpu(s̄′) && return (s̄′ .+= r̄; nothing)
    for k in eachindex(s̄′, r̄)
        s̄′[k] += r̄[k]
    end
    return nothing
end
_trace_groups(::Nothing, S) = S
_trace_groups(::Val{B}, S) where {B} = _ngroups(Val(B), S)
_trace_shape(::Nothing) = (1, 1)
_trace_shape(::Val{B}) where {B} = B
# Stratum or group `g`'s trace, written into its own rows of the column:
# value `j` in row `(j - 1) * G + g`.
function _trace_body!(g, col, m, v, s, v′, s′, t, B, G)
    nv, ns = _trace_shape(B)
    r = @inline _unit_trace(
        m, _unit_of(B, v, Val(nv), G, g), _unit_of(B, s, Val(ns), G, g),
        _unit_of(B, v′, Val(nv), G, g), _unit_of(B, s′, Val(ns), G, g), t, g
    )
    _scatter!(col, _trace_values(m, r, Val(ntrace(m, nv))), G, g)
    return nothing
end
# Stratum `g`'s entry of `x`, or group `g`'s entries as a tuple.
Base.@propagate_inbounds _unit_of(::Nothing, x, n, G, g) = x[g]
Base.@propagate_inbounds _unit_of(::Val, x, n, G, g) = _gather(x, n, G, g)
