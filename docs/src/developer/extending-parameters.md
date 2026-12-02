# [Parameters and gradients](@id extending-parameters)

A parameter is a field of a modifier or coupling that a step reads through [`param`](@ref ComposableRecurrences.param): a number, a [`PerStratum`](@ref), a [`TimeVarying`](@ref) or a derived form.
The gradient with respect to a parameter is accumulated in the mirror of the type that holds it, and a map can declare its own derivative.

```@example extending-parameters
using ComposableRecurrences
const CR = ComposableRecurrences
```

## [The gradient mirror](@id extending-mirror)

The mirror of a type is the object that holds the cotangents of its fields, with one entry per field.
A `pullback!` receives it as `grads.piece`.
The entry depends on the type of the field:

| Field | Mirror entry |
|---|---|
| float scalar | `Ref`, add with `x̄[] += g` |
| float array | an array of the same shape |
| [`PerStratum`](@ref), [`TimeVarying`](@ref) or another struct | a NamedTuple of its own fields' mirrors, such as `(; x = zeros(S))` |
| integer, range, `nothing`, function | `nothing` |
| struct with no fields | `(;)` |

The whole mirror, or any entry, is `nothing` when the backend holds it constant.

A pure [`step`](@ref ComposableRecurrences.step) never sees the mirror.
The package reads each parameter into `θ`, and adds the cotangents in `θ̄` into the mirror with [`add_param!`](@ref ComposableRecurrences.add_param!): those a [`step_pullback`](@ref ComposableRecurrences.step_pullback) returns, or those of the forward-mode pass without one.
A whole-step modifier's [`pullback!`](@ref ComposableRecurrences.pullback!) gets the mirror as `grads.piece` and adds into it itself.

## [A per-stratum parameter](@id extending-param)

The example adds ``b_k`` to the value of stratum ``k``,

```math
v'_{t,k} = v_{t,k} + b_k.
```

where ``v_{t,k}`` is the value of stratum ``k`` at time ``t``.
It keeps no state, so it declares [`isstateless`](@ref ComposableRecurrences.isstateless) and receives `nothing` as `s`.
Its `step_pullback` returns the cotangent of `b` under the name `b`, as in `θ`.

```@example extending-parameters
struct Shift{B}
    b::B
end
CR.isstateless(::Shift) = true
CR.step(::Shift, θ, v, s) = (v + θ.b, s)
CR.step_pullback(::Shift, θ, v, s, v̄′, s̄′) = (v̄′, s̄′, (; b = v̄′))

CR.step_pullback(Shift(0.1), (; b = 0.1), 2.0, nothing, 1.5, nothing)
```

`b` may be one value or any other parameter form, and `step` reads it the same way.
For a [`PerStratum`](@ref) `b` the mirror entry is `(; x)`, and the package adds the cotangent at stratum `k` into `x[k]`.

```@example extending-parameters
using DifferentiationInterface, ForwardDiff, Mooncake

loss(b) = sum(
    Recurrence([0.5, 0.5]; modifiers = (Shift(PerStratum(b)),))(
        fill(1.0, 2, 4); history = ones(2, 2)
    )
)
gradient(loss, AutoMooncake(; config = nothing), [0.1, 0.2]) ≈
    gradient(loss, AutoForwardDiff(), [0.1, 0.2])
```

A pure step reads each parameter at its own stratum, or group, and time, and `init` reads it at the call's first time, its `start`.
A call checks the `PerStratum` parameters of a pointwise or blockwise modifier against the number of strata, or of groups.

## [A parameter of your own](@id extending-own-param)

A parameter of your own is a subtype of [`AbstractParameter`](@ref ComposableRecurrences.AbstractParameter) with a method of [`param`](@ref ComposableRecurrences.param) and, for its gradient, of [`add_param!`](@ref ComposableRecurrences.add_param!).
It then goes wherever a modifier takes a parameter, and arithmetic with it builds a [`Derived`](@ref ComposableRecurrences.Derived).
The example interpolates a value linearly between values at knot times,

```math
u_t = (1 - w_t)\, a_i + w_t\, a_{i+1}, \qquad
w_t = \frac{t - \tau_i}{\tau_{i+1} - \tau_i},
```

where ``a_i`` is the value at knot time ``\tau_i`` and ``\tau_i \le t \le \tau_{i+1}``.

```@example extending-parameters
struct Knots{V} <: CR.AbstractParameter
    times::Vector{Int}
    values::V
end
function knot_weight(x::Knots, t)
    i = clamp(searchsortedlast(x.times, t), 1, length(x.times) - 1)
    return i, clamp((t - x.times[i]) / (x.times[i + 1] - x.times[i]), 0, 1)
end
function CR.param(x::Knots, k, t)
    i, w = knot_weight(x, t)
    return (1 - w) * x.values[i] + w * x.values[i + 1]
end
function CR.add_param!(x̄, x::Knots, v, k, t)
    i, w = knot_weight(x, t)
    CR.add_cotangent!(CR.cotangent(x̄, :values), (1 - w) * v, i)
    CR.add_cotangent!(CR.cotangent(x̄, :values), w * v, i + 1)
    return nothing
end

scaled(a) = CR.Transform(*, 0.9 * Knots([1, 4, 8], a))
simulate(a) = Recurrence([0.5, 0.3]; modifiers = (scaled(a),))(
    fill(1.2, 8); history = ones(2)
)
a = [0.9, 1.3, 0.7]
gradient(a -> sum(simulate(a)), AutoMooncake(; config = nothing), a)
```

## [In a whole-step pullback](@id extending-param-whole-step)

A whole-step modifier, written with [the roles](@ref extending-roles), reads a parameter with [`param`](@ref ComposableRecurrences.param) and adds its cotangent with `add_param!`, which accept every parameter form, including [`Derived`](@ref ComposableRecurrences.Derived), [`Gather`](@ref ComposableRecurrences.Gather) and [`Recent`](@ref ComposableRecurrences.Recent).
Read a mirror entry with [`cotangent`](@ref ComposableRecurrences.cotangent), which returns `nothing` for a field the backend holds constant, and add to a field that is not a parameter with [`add_cotangent!`](@ref ComposableRecurrences.add_cotangent!), which skips `nothing`.
Call `add_param!` for every parameter, even with a `nothing` mirror, as a `Recent` parameter still sends its cotangent to the outputs it read.

The example adds to each stratum a share ``b_k`` of the total over strata,

```math
v'_{t,k} = v_{t,k} + b_k \sum_{j=1}^{S} v_{t,j},
```

where ``S`` is the number of strata.
Its pullback adds ``\bar v'_k \sum_j v_j`` to the cotangent of ``b_k``, and ``\sum_k b_k \bar v'_k`` to the cotangent of every value.

```@example extending-parameters
struct AddShare{B}
    b::B
end
CR.param_rows(::AddShare, S) = S
function CR.forward!(m::AddShare, ::CR.Step, v, s, t)
    total = sum(v)
    for k in eachindex(v)
        v[k] += CR.param(m.b, k, t) * total
    end
    return nothing
end
function CR.pullback!(grads, m::AddShare, ::CR.Step, v, s, t)
    v̄, b̄ = grads.v, CR.cotangent(grads.piece, :b)
    total = sum(v)
    c = sum(k -> CR.param(m.b, k, t) * v̄[k], eachindex(v̄))
    for k in eachindex(v̄)
        CR.add_param!(b̄, m.b, v̄[k] * total, k, t)
        v̄[k] += c
    end
    return nothing
end

m = AddShare(PerStratum([0.1, 0.2]))
grads = (; piece = (; b = (; x = zeros(2))), v = [1.5, 0.5], s = zeros(2))
CR.pullback!(grads, m, CR.Step(), [2.0, 1.0], zeros(2), 1)
grads.piece.b.x
```

## [Local rules for maps](@id extending-local-rules)

The map of a [`Derived`](@ref ComposableRecurrences.Derived) parameter or a [`Transform`](@ref ComposableRecurrences.Transform) is differentiated one entry at a time.
Without a rule of its own, each entry takes a local forward-mode derivative, which evaluates the map on dual numbers.
A map whose derivative has a closed form declares it with a [`pullback!`](@ref ComposableRecurrences.pullback!) method in the [`Local`](@ref ComposableRecurrences.Local) role.
It receives the map's value at the entry, as the forward pass computed it, before the map's arguments, and returns the partial derivatives, one per argument.

The map is a callable struct or a named function, so that the method is defined for a type the author owns.
A reporting-delay hazard on the logit scale, ``h = \operatorname{logistic}(a + \gamma)``, has ``\partial h / \partial a = \partial h / \partial \gamma = h (1 - h)``:

```@example extending-parameters
struct LogisticSum end
(::LogisticSum)(a, γ) = inv(1 + exp(-(a + γ)))
function CR.pullback!(grads, ::LogisticSum, ::CR.Local, y, a, γ)
    d = y * (1 - y)
    return d, d
end

hazard = CR.Derived(LogisticSum(), [-2.0, -1.5, -1.0], TimeVarying(zeros(6)))
delay = TimeVarying(CR.Increments(1 - CR.Survival(hazard)), CR.Primary())
round.(CR.kernel_weights(delay, 2); digits = 3)
```

The operators find the method from the types at compile time, so a map without one adds no cost per call.
`identity`, `+`, `-`, `*`, `/`, `exp`, `log`, `min` and `max` have rules already, and [LogExpFunctions](@ref extension-log-exp-functions) adds `logistic`, `log1pexp` and `logit`.
A `Transform` map `f(v, θ)` returns `(∂f/∂v, ∂f/∂θ)`, the second shaped as `θ`.
A map with float fields of its own keeps taking plain AD, as the rule gives no gradient for those fields; pass them in `θ`.
