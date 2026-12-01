# [Steps across strata](@id extending-steps)

A modifier whose step mixes strata is still a pure [`step`](@ref ComposableRecurrences.step) when it mixes a fixed number of them, building on [Writing new types](@ref extending).

```@example extending-steps
using ComposableRecurrences
const CR = ComposableRecurrences
```

## [Overview](@id extending-steps-overview)

The trait [`blocks`](@ref ComposableRecurrences.blocks) sets the scope of a step.

| `blocks(m)` | scope | written as |
|---|---|---|
| `(1, 1)`, the default with a `step` method | one stratum | `step(m, θ, v, s)` on scalars |
| `(nv, ns)` | one group of `nv` values and `ns` state entries | `step(m, θ, v, s)` on tuples |
| `nothing`, the default without one | every stratum at once | [the roles](@ref extending-roles), the advanced route |

The first two take everything from the one method: every loop, threads, device arrays, the trace and the gradient.
[`nstate`](@ref ComposableRecurrences.nstate) is read from `blocks`.

## [A step on groups](@id extending-blockwise)

A blockwise step acts on one group at a time.
With `blocks` `(nv, ns)` and ``G`` groups, value ``(i - 1) G + g`` is value ``i`` of group ``g``, and the state is laid out the same way.
The step gets the group's values and state entries as tuples and returns the new tuples.
A parameter is read at the group, so a [`PerStratum`](@ref) holds one entry per group.

This one keeps a running total and a step count per stratum, and adds their mean to the value:

```math
a_t = a_{t-1} + v_t, \qquad n_t = n_{t-1} + 1, \qquad
v'_t = v_t + w \, \frac{a_t}{n_t},
```

where ``v_t`` is the value at step ``t``, ``v'_t`` the value passed on and ``w`` a weight.
``a_t`` is the running total and ``n_t`` the step count, the stratum's two state entries, so its `blocks` is `(1, 2)`.

```@example extending-steps
struct AddMean{W}
    w::W
end
CR.blocks(::AddMean) = (1, 2)
function CR.step(::AddMean, θ, v, s)
    total, n = s[1] + v[1], s[2] + 1
    return (v[1] + θ.w * total / n,), (total, n)
end

r = Recurrence([0.5, 0.5]; modifiers = (AddMean(PerStratum([0.5, 1.0])),))
r(fill(1.0, 2, 4); history = [1.0 2.0; 3.0 1.0])
```

Its [`init`](@ref ComposableRecurrences.init) would get the tuple of the group's histories and return the tuple of its state entries, or one number for all of them.
The gradient needs nothing more: the rule differentiates the group step with one forward-mode pass, one group at a time.

```@example extending-steps
using DifferentiationInterface, ForwardDiff, Mooncake

loss(w) = sum(
    Recurrence([0.5, 0.5]; modifiers = (AddMean(PerStratum(w)),))(
        fill(1.0, 2, 4); history = [1.0 2.0; 3.0 1.0]
    )
)
gradient(loss, AutoMooncake(; config = nothing), [0.5, 1.0]) ≈
    gradient(loss, AutoForwardDiff(), [0.5, 1.0])
```

## [The roles, for a step on every stratum](@id extending-roles)

A step that reads every stratum at once, such as one that takes a mean over strata or calls a library on the whole vector, has no pure form yet.
It is written with the roles API instead: a [`forward!`](@ref ComposableRecurrences.forward!) method that updates whole vectors in place, and an optional [`pullback!`](@ref ComposableRecurrences.pullback!).
Couplings use the same two functions ([Couplings](@ref extending-coupling)).
This is the advanced route.
Such a modifier runs on host arrays only, and makes the strata wait for each other at every step, so [`Threaded`](@ref ComposableRecurrences.Threaded) gains less.
It takes the rule only with a `pullback!` or when declared [linear](@ref ComposableRecurrences.islinear).
Without either, the whole operator takes plain AD.

The role is the second argument of `forward!` and the third of `pullback!`.
Every argument after the role is untyped, and each method returns `nothing`.

| Role | `forward!` | `pullback!` | `grads` |
|---|---|---|---|
| [`Step()`](@ref ComposableRecurrences.Step) | `forward!(m, Step(), v, s, t)` updates `v` and `s` | `pullback!(grads, m, Step(), v, s, t)` | `(; piece, v, s)`: `v` and `s` hold the cotangents of the new values and state; overwrite them with those of the old |
| [`Init()`](@ref ComposableRecurrences.Init) | `forward!(m, Init(), s, history)` writes `s`; zero without it | `pullback!(grads, m, Init(), s, history)` | `(; piece, s, history)`: read `s`, add into `history` |
| [`Trace()`](@ref ComposableRecurrences.Trace) | `forward!(m, Trace(), r, v, s, v′, s′, t)` writes the column `r`; the state without it | `pullback!(grads, m, Trace(), v, s, t)` | `(; piece, trace, v, s, v′, s′)`: read `trace`, add into the others |

`grads.piece` is the [mirror](@ref extending-mirror) of the modifier's parameters.
A modifier with a `forward!` for `Init()` needs its `pullback!` too to take the rule.
It declares how many rows its `PerStratum` parameters have with [`param_rows(m, S)`](@ref ComposableRecurrences.param_rows), so each call checks them.

This modifier pulls each value towards the mean over strata by a share ``a``:

```math
v'_k = (1 - a) \, v_k + a \, \mu, \qquad \mu = \frac{1}{S} \sum_{j=1}^{S} v_j,
```

where ``S`` is the number of strata.
Its pullback overwrites `grads.v` with the cotangent of the incoming values.
The state passes through unchanged, so `grads.s` already holds its cotangent.

```@example extending-steps
struct ToMean{A}
    a::A
end
function CR.forward!(m::ToMean, ::CR.Step, v, s, t)
    μ = sum(v) / length(v)
    for k in eachindex(v)
        v[k] = (1 - m.a) * v[k] + m.a * μ
    end
    return nothing
end
function CR.pullback!(grads, m::ToMean, ::CR.Step, v, s, t)
    v̄ = grads.v
    μ, μ̄ = sum(v) / length(v), sum(v̄) / length(v̄)
    ā = sum(k -> v̄[k] * (μ - v[k]), eachindex(v))
    for k in eachindex(v̄)
        v̄[k] = (1 - m.a) * v̄[k] + m.a * μ̄
    end
    CR.add_cotangent!(CR.cotangent(grads.piece, :a), ā)
    return nothing
end

r = Recurrence([0.5, 0.5]; modifiers = (ToMean(0.5),))
r(1.0; history = [1.0 2.0; 3.0 1.0], stop = 3)
```

The `:pullback` check of [`PieceInterface`](@ref ComposableRecurrences.PieceInterface) compares the `pullback!` with the ForwardDiff Jacobian of `forward!`.
