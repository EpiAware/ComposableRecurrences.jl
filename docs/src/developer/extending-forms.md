# [Depletion forms](@id extending-form)

A new depletion form sets how a pool gives up what a step asks for, building on [Writing new types](@ref extending).
[Depletion forms](@ref explanation-depletion-forms) lists the built-in forms.

```@example extending-forms
using ComposableRecurrences
const CR = ComposableRecurrences
```

## [Overview](@id extending-form-overview)

A form is a pure [`step`](@ref ComposableRecurrences.step) with the value asked for as `v` and the pool as `s`.

| Part | Method | Needed |
|---|---|---|
| the draw | `step(form, θ, v, s)` returns the value drawn and the pool after it | yes |
| its derivative | [`step_pullback(form, θ, v, s, v̄′, s̄′)`](@ref ComposableRecurrences.step_pullback) | no |

`θ` holds the form's own fields, such as the exponent of [`Hazard`](@ref ComposableRecurrences.Hazard), and the population the [`Depletion`](@ref ComposableRecurrences.Depletion) reads for the step as `θ.N`.
Passed to `Depletion` as a draw, the form takes from the first pool.

## [A form](@id extending-form-pullback)

This one takes a share of what is asked, up to the pool:

```math
v' = \min(c \, v,\ s), \qquad s' = s - v',
```

where ``v'`` is the value drawn, ``s'`` the pool after the step and ``c`` the share.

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

The gradient in the share and in everything upstream follows with nothing more written.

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

A form takes its derivative from dual numbers, which follow each operation of the step.
A product of the pool with a power of the pool, such as ``s \, (s / N)^{\alpha - 1}`` with ``\alpha`` between one and two, is zero at an empty pool.
Its dual number multiplies zero by the infinite slope of the power there, and gives `NaN`.
Return the value of the empty pool on a branch of its own, as `s > 0 || return zero(s), s`, so the power is not taken there: a branch follows the values, and its result carries no slope.
The built-in [`Hazard`](@ref ComposableRecurrences.Hazard) has a `step_pullback` for the same reason.
