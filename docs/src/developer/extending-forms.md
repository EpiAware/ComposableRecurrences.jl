# [Depletion forms](@id extending-form)

This page is for a reader whose pool gives up its value by a rule the built-in forms lack.
It assumes [Writing new types](@ref extending).
A depletion form is the function by which a pool of a [`Depletion`](@ref ComposableRecurrences.Depletion) meets the value a step asks of it: it returns the value drawn and the pool after the draw.
[Depletion forms](@ref explanation-depletion-forms) lists the built-in forms.

```@example extending-forms
using ComposableRecurrences
const CR = ComposableRecurrences
```

## [The methods of a form](@id extending-form-overview)

A form is a pure [`step`](@ref ComposableRecurrences.step), with the value asked for as `v` and the pool as `s`.

| Part | Method | Needed |
|---|---|---|
| the draw | `step(form, θ, v, s)` returns the value drawn and the pool after it | yes |
| its derivative | [`step_pullback(form, θ, v, s, v̄′, s̄′)`](@ref ComposableRecurrences.step_pullback) | no |

`θ` holds the form's own fields, such as the exponent of [`Hazard`](@ref ComposableRecurrences.Hazard), and the population the `Depletion` reads for the step as `θ.N`.
A form passed to `Depletion` as its draw takes from the first pool.
The `Depletion` starts the pool and records the trace, so a form has no `init` and no `trace`.

## [A form](@id extending-form-pullback)

The example draws a share of the value asked for, bounded by the pool,

```math
v' = \min(c \, v,\ s), \qquad s' = s - v',
```

where ``v`` is the value asked for, ``s`` the pool before the step and ``c`` the share.
The value drawn is ``v'`` and the pool after the step ``s'``.

```@example extending-forms
struct Capped{C}
    c::C
end
function CR.step(::Capped, θ, v, s)
    y = min(θ.c * v, s)
    return y, s - y
end

d = CR.Depletion(10.0, Capped(0.9))
Recurrence([0.5, 0.5]; modifiers = (d,))(2.0; history = [1.0, 2.0], stop = 8)
```

The draws fall to zero once the pool of 10 is spent.

The gradient with respect to the share and to every input of the recurrence needs no further method.

```@example extending-forms
using DifferentiationInterface, ForwardDiff, Mooncake

loss(c) = sum(
    Recurrence(
        [0.5, 0.5]; modifiers = (CR.Depletion(10.0, Capped(c[1])),)
    )(2.0; history = [1.0, 2.0], stop = 8)
)
gradient(loss, AutoMooncake(; config = nothing), [0.9]) ≈
    gradient(loss, AutoForwardDiff(), [0.9])
```

A `step_pullback` returns the cotangents of `v` and `s` and a named tuple of those of the parameters, with the population's under `N`.
`PieceInterface` checks a form with `role = Step()` and `args = (v, s, N)`, vectors of values and pools and a float `N` in place of a modifier's time.

```@example extending-forms
using Interfaces: Interfaces, Arguments

Interfaces.test(
    CR.PieceInterface{(:pullback, :step)}, Capped,
    [
        Arguments(;
            piece = Capped(0.9), role = CR.Step(),
            args = ([2.0, 9.0], [5.0, 4.0], 10.0)
        ),
    ]
)
```

## [A form at an empty pool](@id extending-form-empty)

Without a `step_pullback`, the derivative of a form is taken with dual numbers, which carry the derivative through each operation of the step.
Take a product of the pool with a power of the pool, such as ``s \, (s / N)^{\alpha - 1}`` with ``1 < \alpha < 2``.
It is zero at an empty pool, ``s = 0``.
The derivative of the power is infinite there, so the dual number multiplies zero by infinity and returns `NaN`.
A branch on the value avoids the power at the empty pool: `s > 0 || return zero(s), s` returns before it is taken.
The built-in [`Hazard`](@ref ComposableRecurrences.Hazard) has a `step_pullback` for the same reason.
