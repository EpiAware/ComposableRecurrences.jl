# == advance!: a state stepped where it is ==

@doc raw"""
Advance `state` in place to time `stop` and return `(; y, state)`, the
outputs and the state after the last step.

From a state at time ``t_0`` = `state.t` the call runs the steps
``t_0, \dots, t_1`` with ``t_1`` = `stop`, and returns

```math
y = (y_{t_0}, \dots, y_{t_1}), \qquad
\mathrm{state}' = \big(\, (y_{t_1 - D + 1}, \dots, y_{t_1}),\ \
(s^{(1)}_{t_1}, \dots, s^{(m)}_{t_1}),\ \ t_1 + 1 \,\big),
```

the values of `r(gain; state, add, stop, record = Resume())`, where ``D``
is the number of outputs a state holds and ``s^{(n)}_{t_1}`` the state of
the ``n``-th modifier.
That call copies the state's outputs into a new buffer and builds a new
state from it.
`advance!` writes the new outputs after the old ones in the buffer `state`
already has, and steps each modifier's state where it is, so it copies
neither.
The `state` passed is used up: its arrays now belong to the state
returned, so resume from that one and do not use `state` again.
A state whose buffer is full, or that was built from arrays of the
caller's, is moved to a new buffer first, so the result is the same.

# Arguments
- `r`: the [`Recurrence`](@ref).
- `state`: the [`ComposableRecurrences.State`](@ref) to advance.
- `gain`: as in a call of `r`, read at absolute time.

# Keyword Arguments
- `add`: as in a call of `r`, read at absolute time.
- `stop`: the last time to run; `state.t` by default, which is one step.
- `record`: [`ComposableRecurrences.Pressure`](@ref),
  [`ComposableRecurrences.Trace`](@ref) or both, returned beside `y` and
  `state` as a call of `r` returns them.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
r = Recurrence([0.5, 0.5])
R = fill(1.1, 6)
function steps(r, state, R, n)
    return map(1:n) do t
        (; y, state) = CR.advance!(r, state, R)
        only(y)
    end
end
(; state) = r(R; history = ones(2), stop = 0, record = CR.Resume())
steps(r, state, R, 6) ≈ r(R; history = ones(2))

# output

true
```
"""
function advance!(
        r::Recurrence, state::State, gain = true; add = nothing,
        stop = state.t, record = nothing
    )
    return _invoke(
        r, r, gain; state, add, stop, record = _and_state(record),
        own = state.owned
    )
end
_and_state(::Nothing) = Resume()
_and_state(m::_Marker) = (Resume(), m)
_and_state(rec::Tuple) = (Resume(), rec...)
_and_state(rec) = _bad_record(rec)
