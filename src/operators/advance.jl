# == advance!: a state stepped where it is ==

@doc raw"""
Run `r` from `state` to `stop` in the buffer `state` holds and return
`(; y, state)`, the values of `r(gain; state, add, stop, record =
Resume())`; the `state` passed is used up.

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
(; state) = r(R; history = ones(2), stop = 3, record = CR.Resume())
rest = CR.advance!(r, state, R; stop = 6)
rest.y ≈ r(R; history = ones(2))[4:6]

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
