# == A state as one vector ==

# A comment between the docstring and the definition would detach it.
# Behind its own function, as is `State(like, x)`: inlined together into a
# loop, their integer slots share a stack slot with the loop's arrays, which
# an AD backend cannot type.
@doc raw"""
    vec(state::State)

Return the outputs and the modifier states of `state` as one vector.

For a state after a call that ended at time ``t_1``, with ``S`` strata,
``D`` outputs per stratum and ``m`` modifiers,

```math
x = \big(\, y_{t_1 - D + 1, 1}, \dots, y_{t_1, 1},\ \ \dots,\ \
y_{t_1 - D + 1, S}, \dots, y_{t_1, S},\ \
s^{(1)}_{t_1},\ \dots,\ s^{(m)}_{t_1} \,\big),
```

where ``y_{t,i}`` is the output of stratum ``i`` at time ``t`` and
``s^{(n)}_{t_1}`` the state of the ``n``-th modifier.

# Arguments
- `state`: a [`ComposableRecurrences.State`](@ref).

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
r = Recurrence([0.5, 0.5]; modifiers = (CR.Depletion(100.0),))
(; state) = r(1.5; history = [1.0, 2.0], stop = 1, record = CR.Resume())
x = vec(state)
again = CR.State(state, x)
length(state), round.(x; digits = 2), r(1.5; state = again, stop = 3) ≈
    r(1.5; state, stop = 3)

# output

(3, [2.0, 2.22, 97.78], true)
```
"""
@noinline function Base.vec(state::State)
    h = state.history
    T = promote_type(eltype(h), map(eltype, state.states)...)
    x = similar(h, T, length(state))
    n = length(h)
    copyto!(x, 1, _stratum_major(h), 1, n)
    _flatten_states!(x, n, state.states...)
    return x
end
function Base.length(state::State)
    return length(state.history) + sum(length, state.states; init = 0)
end

# A history with each stratum's outputs together, oldest first.
_stratum_major(h::AbstractVector) = h
_stratum_major(h::AbstractMatrix) = permutedims(h)
_stratum_major(h::_RowsMatrix) = parent(h)

_flatten_states!(x, o) = x
function _flatten_states!(x, o, s, rest...)
    copyto!(x, o + 1, s, 1, length(s))
    return _flatten_states!(x, o + length(s), rest...)
end

@doc raw"""
    State(like::State, x::AbstractVector; t = like.t)

Return the [`ComposableRecurrences.State`](@ref) at time `t` with the
outputs and modifier states in `x`, in the shape of `like`.

It is the inverse of
[`vec(state)`](@ref Base.vec(::ComposableRecurrences.State)), with the next
step at time `t`.

# Arguments
- `like`: a state of the recurrence with the strata wanted, such as the
  one a call with `stop = start - 1` returns.
- `x`: a vector of `length(like)` values.

# Keyword Arguments
- `t`: the time of the next step; `like.t` by default.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
r = Recurrence([0.5, 0.5])
like = r(; history = zeros(2), stop = 0, record = CR.Resume()).state
state = CR.State(like, [1.0, 3.0]; t = 5)
state.t, r(1.0; state, stop = 5)

# output

(5, [2.0])
```
"""
@noinline function State(like::State, x::AbstractVector; t = like.t)
    length(x) == length(like) || throw(
        DimensionMismatch(
            "a state of this shape is a vector of $(length(like)) values, " *
                "got $(length(x))"
        )
    )
    h = like.history
    n = length(h)
    history, owned = _unflatten_history(h, x, n)
    states = _unflatten_states(x, n, like.states...)
    return State(history, states, t, like.widths, owned)
end
# The first `n` values of `x` as a history like `h`: in host memory in a
# buffer of the state's own, else a copy in the public layout.
function _unflatten_history(h::AbstractVector, x, n)
    return x[1:n], false
end
function _unflatten_history(h::AbstractMatrix, x, n)
    S, D = size(h)
    return permutedims(reshape(x[1:n], D, S)), false
end
function _unflatten_history(h::_HostHistory, x, n)
    D = size(h, ndims(h))
    X = reshape(view(x, 1:n), D, _history_strata(h))
    return _window(_moved(X, 1:D, axes(X, 2), _STEP_ROOM), 1:D, h), true
end
# The strata of a history from its shape, as `x` holds none with no depth.
_history_strata(h::AbstractVector) = 1
_history_strata(h::AbstractMatrix) = size(h, 1)
_unflatten_states(x, o) = ()
function _unflatten_states(x, o, s, rest...)
    n = length(s)
    return (_part(s, x, o, n), _unflatten_states(x, o + n, rest...)...)
end
# Values `o + 1` to `o + n` of `x` as a vector like `s`.
_part(s, x, o, n) = x[(o + 1):(o + n)]
function _part(s::_CPUArray, x, o, n)
    return copyto!(similar(s, eltype(x), n), 1, x, o + 1, n)
end
