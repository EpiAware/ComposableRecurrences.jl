# [Traces](@id extending-trace)

A modifier can record a series of its own at each step, building on the smoothing modifier of [Writing new types](@ref extending).

```@setup extending-traces
using ComposableRecurrences
const CR = ComposableRecurrences
struct Smooth{A}
    a::A
end
CR.init(::Smooth, θ, history) = last(history)
function CR.step(::Smooth, θ, v, s)
    s′ = θ.a * s + (1 - θ.a) * v
    return s′, s′
end
```

## [Overview](@id extending-trace-overview)

A call with `record = Trace()` returns `(; y, trace)`, with `trace` holding one matrix per modifier, [`ntrace`](@ref ComposableRecurrences.ntrace) rows by the steps.

| Part | Method | Default |
|---|---|---|
| what is recorded | [`trace(m, θ, v, s, v′, s′)`](@ref ComposableRecurrences.trace) returns a tuple | the state after the step |
| its rows | [`ntrace(m, S)`](@ref ComposableRecurrences.ntrace) | [`nstate(m, S)`](@ref ComposableRecurrences.nstate) |
| their names | [`trace_rows(m, S)`](@ref ComposableRecurrences.trace_rows) | none |

A modifier whose state never changes records nothing, and declares so with `isstateless(::MyModifier) = true` ([`isstateless`](@ref ComposableRecurrences.isstateless)); the call leaves it out of `trace`.

## [A trace of its own](@id extending-trace-own)

The method `trace` is a pure function of one stratum at one step, as `step` is.
Its arguments are the parameters `θ`, the value and state before the step, `v` and `s`, and the value and state after it, `v′` and `s′`.
It returns the values to record as a tuple.

The smoothing modifier records its smoothed value and what it leaves of the value it receives,

```math
r_t = \big(s_t,\ v_t - s_t\big).
```

Two values per stratum give ``2S`` rows: the first value of every stratum, then the second.

```@example extending-traces
CR.ntrace(::Smooth, S) = 2S
CR.trace(::Smooth, θ, v, s, v′, s′) = (s′, v - s′)

r = Recurrence([0.5, 0.5]; modifiers = (Smooth(0.5),))
run = r(2.0; history = [1.0, 2.0], stop = 4, record = CR.Trace())
only(run.trace)
```

A loss may read the trace: the rule differentiates `trace` as it does `step`, with one forward-mode pass.

```@example extending-traces
using DifferentiationInterface, ForwardDiff, Mooncake

function loss(a)
    r = Recurrence([0.5, 0.5]; modifiers = (Smooth(a[1]),))
    run = r(2.0; history = [1.0, 2.0], stop = 4, record = CR.Trace())
    return sum(abs2, only(run.trace))
end
gradient(loss, AutoMooncake(; config = nothing), [0.5]) ≈
    gradient(loss, AutoForwardDiff(), [0.5])
```

A blockwise modifier's `trace` gets the tuples of its group's values and state entries, and `ntrace` counts its values per group.

## [Named rows](@id extending-trace-rows)

A modifier can name its trace's rows with [`trace_rows`](@ref ComposableRecurrences.trace_rows), a named tuple of row counts in row order.
A call then returns its trace as a named tuple of views of its matrix, one per name, so a caller reads the rows by name rather than by position.

```@example extending-traces
CR.trace_rows(::Smooth, S) = (; smoothed = S, left = S)
run = r(2.0; history = [1.0, 2.0], stop = 4, record = CR.Trace())
only(run.trace).left
```

A modifier whose step reads every stratum records its trace through [the roles](@ref extending-roles).
