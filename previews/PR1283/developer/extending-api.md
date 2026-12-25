# Extension API

This page is a reference for authors of new types who need the exact form of a method, a role or a check. [Writing new types](/developer/extending#extending) shows them in use.

## The pure step

A modifier that acts on each stratum, or each group of strata, is defined by up to four pure functions.

| Function                                                                                 | Returns                            | Needed                                                            |
|:---------------------------------------------------------------------------------------- |:---------------------------------- |:----------------------------------------------------------------- |
| [`step(m, θ, v, s)`](/lib/public#ComposableRecurrences.step)                             | the new value and state `(v′, s′)` | always                                                            |
| [`init(m, θ, history)`](/lib/public#ComposableRecurrences.init)                          | the state before the first step    | by a modifier that keeps state                                    |
| [`trace(m, θ, v, s, v′, s′)`](/lib/public#ComposableRecurrences.trace)                   | the values to record, as a tuple   | by a modifier that keeps state, at a call with `record = Trace()` |
| [`step_pullback(m, θ, v, s, v̄′, s̄′)`](/lib/public#ComposableRecurrences.step_pullback) | the cotangents `(v̄, s̄, θ̄)`      | never: the forward-mode pass is used without it                   |

A modifier keeps state unless it is declared [`isstateless`](/lib/public#ComposableRecurrences.isstateless) or its [`blocks`](/lib/public#ComposableRecurrences.blocks) has no state entries. A call that needs a missing `init` or `trace` is an `ArgumentError`. [`ismodifier(m)`](/lib/public#ComposableRecurrences.ismodifier) is `true` for a built-in modifier and for any type with a `step`, so code that takes modifiers accepts a new type without listing types.

The parameters `θ` are a named tuple of the modifier's fields, each parameter read at the stratum, or group, and time. The method `init` gets `θ` read at the call's first time, its `start`, and the stratum's history as a vector. The value `v` and the state `s` are scalars, tuples for a modifier with [`blocks`](/lib/public#ComposableRecurrences.blocks), and `s` is `nothing` for a modifier declared [`isstateless`](/lib/public#ComposableRecurrences.isstateless). `θ̄` is a named tuple of the parameters' cotangents, named as in `θ`. Every argument after the modifier is untyped ([Untyped arguments](/developer/extending-rules#extending-untyped)). The operator calls these functions in every loop, so the type needs no `forward!`. A [depletion form](/developer/extending-forms#extending-form) is a `step` and an optional `step_pullback`, with the population in `θ.N`.

## The pure coupling

A coupling that is not a matrix is defined by up to two pure functions.

| Function                                                                               | Returns                           | Needed                                          |
|:-------------------------------------------------------------------------------------- |:--------------------------------- |:----------------------------------------------- |
| [`couple(C, θ, p, t)`](/lib/public#ComposableRecurrences.couple)                       | the pressure `q` on every stratum | always, unless the coupling is written in place |
| [`couple_pullback(C, θ, p, t, q̄)`](/lib/public#ComposableRecurrences.couple_pullback) | the cotangents `(p̄, θ̄)`         | never: dual numbers are used without it         |

The parameters `θ` are a named tuple of the coupling's fields, each parameter read at time `t`, as a vector for one that varies over strata. Every argument after the coupling is untyped. A coupling written in place has a `forward!` and an optional `pullback!` for the role `Pressure()` instead ([Couplings](/developer/extending-couplings#extending-coupling-in-place)).

## Roles

A role is one job of a coupling or of a whole-step modifier, a modifier whose `blocks` is `nothing`, named by a type with no fields. The type does its work in a [`forward!`](/lib/public#ComposableRecurrences.forward!) method for each role, and may add a [`pullback!`](/lib/public#ComposableRecurrences.pullback!) for each. [The roles](/developer/extending-steps#extending-roles) gives their arguments and the fields of `grads`.

| Role                                                       | Job                                                                                                                    | Page                                                                    |
|:---------------------------------------------------------- |:---------------------------------------------------------------------------------------------------------------------- |:----------------------------------------------------------------------- |
| [`Step()`](/lib/public#ComposableRecurrences.Step)         | a whole-step modifier's step                                                                                           | [The roles](/developer/extending-steps#extending-roles)                 |
| [`Init()`](/lib/public#ComposableRecurrences.Init)         | a whole-step modifier's starting state                                                                                 | [The roles](/developer/extending-steps#extending-roles)                 |
| [`Trace()`](/lib/public#ComposableRecurrences.Trace)       | a whole-step modifier's record                                                                                         | [The roles](/developer/extending-steps#extending-roles)                 |
| [`Pressure()`](/lib/public#ComposableRecurrences.Pressure) | a coupling's mixing in place, `forward!(C, Pressure(), q, p, t)`, and `pullback!(grads, C, Pressure(), nothing, p, t)` | [Couplings](/developer/extending-couplings#extending-coupling-in-place) |

`Pressure()` and `Trace()` are also markers a call's `record` takes, for the pressure of each step and the modifiers' records, beside [`Resume()`](/lib/public#ComposableRecurrences.Resume) for the [`State`](/lib/public#ComposableRecurrences.State) to resume from.

## Names

| Name                                                                                | What it does                                                                                   | Returns                                   |
|:----------------------------------------------------------------------------------- |:---------------------------------------------------------------------------------------------- |:----------------------------------------- |
| [`ntrace(m, S)`](/lib/public#ComposableRecurrences.ntrace)                          | how many rows a modifier's trace has                                                           | `Int`                                     |
| [`trace_rows(m, S)`](/lib/public#ComposableRecurrences.trace_rows)                  | the names of a modifier's trace rows, so a call returns them by name                           | a named tuple of row counts, or `nothing` |
| [`blocks(m)`](/lib/public#ComposableRecurrences.blocks)                             | a modifier's groups of strata                                                                  | a tuple, or `nothing`                     |
| [`nstate(m, S)`](/lib/public#ComposableRecurrences.nstate)                          | the number of state entries a modifier keeps for `S` strata                                    | `Int`                                     |
| [`param_rows(m, S)`](/lib/public#ComposableRecurrences.param_rows)                  | how many rows a whole-step modifier's parameters have, or `nothing` to skip the check          | an `Int` or `nothing`                     |
| [`isstateless(m)`](/lib/public#ComposableRecurrences.isstateless)                   | whether a modifier leaves its state unchanged, so it records no trace                          | `Bool`                                    |
| [`aftersolve(m)`](/lib/public#ComposableRecurrences.aftersolve)                     | whether a modifier acts on the solved value of a step with `same_day`, not inside the solve    | `Bool`                                    |
| [`islinear(x)`](/lib/public#ComposableRecurrences.islinear)                         | whether a coupling or whole-step modifier is a matrix, so a call runs that matrix in its place | `Bool`                                    |
| [`param(x, k, t)`](/lib/public#ComposableRecurrences.param)                         | reads a parameter for stratum `k` at time `t`                                                  | a value                                   |
| [`add_param!(x̄, x, v, k, t)`](/lib/public#ComposableRecurrences.add_param!)        | adds to a parameter's cotangent                                                                | `nothing`                                 |
| [`cotangent(x̄, name)`](/lib/public#ComposableRecurrences.cotangent)                | the cotangent of a field                                                                       | a cotangent, or `nothing`                 |
| [`add_cotangent!(x̄, v, idx...)`](/lib/public#ComposableRecurrences.add_cotangent!) | adds to a cotangent                                                                            | `nothing`                                 |
| [`PieceInterface`](/lib/public#ComposableRecurrences.PieceInterface)                | the conformance test for a new type, built on the Interfaces.jl package                        | a test result                             |

## Checking your type

`PieceInterface` takes one `Arguments` per role the type has, each holding the type, the role and the arguments after the role, on whole vectors:
- `(s, history)` for `Init()`;

- `(v, s, t)` for a modifier's `Step()`;

- `(v, s, N)`, with a float `N`, for a depletion form's `Step()`;

- `(q, p, t)` for `Pressure()`;

- `(r, v, s, v′, s′, t)` for `Trace()`, with `r` a vector of `ntrace(m, S)` entries.

A modifier written as a pure step is checked through the same roles: its `Step()` runs `step` at each stratum or group, and its `Init()` runs `init`. The test also checks that the rule finds any `pullback!` the type has. The optional checks are `:nstate`, `:stateless`, `:pullback` and `:step`.

>
> The `:nstate` check compares the state length with `nstate`, and the `:stateless` check asks that a modifier declared `isstateless` leaves its state unchanged. The `:pullback` check compares the pullback the rule takes for `Step()` or `Pressure()` with the ForwardDiff Jacobian of the step on the same inputs. The `:step` check requires that each `step`, `init`, `step_pullback` and `trace` method takes its arguments after the modifier untyped, and each `forward!` for `Init()` and `Trace()` its arguments after the role. It also requires that the step's result type is inferred and that the step reads its parameters from `θ`, and it compares the `step_pullback` with the forward-mode pass.
>

[`NoAdjoint(op)`](/lib/public#ComposableRecurrences.NoAdjoint) is the same operator differentiated by plain automatic differentiation and not by its [rule](/explanation/adjoints-and-backends#adjoints-backends). Its gradient is the reference for the rule's gradient, and the ratio of the two times is the gain from the rule.

The names below check a rule and say which route a call takes.

| Name                                                                                                                 | What it does                                                                                                   | Returns          |
|:-------------------------------------------------------------------------------------------------------------------- |:-------------------------------------------------------------------------------------------------------------- |:---------------- |
| [`ComposableRecurrences.gradient_routes(backend, r, x; history)`](/lib/public#ComposableRecurrences.gradient_routes) | times the gradient by each route a recurrence can take, after checking that the routes agree                   | a vector of rows |
| [`ComposableRecurrences.test_adjoint(backend, op, args...)`](/lib/public#ComposableRecurrences.test_adjoint)         | runs the rule tester of an automatic differentiation package on an operator's rule at its positional arguments | a test result    |

`gradient_routes` needs ADTypes and DifferentiationInterface loaded. `test_adjoint` needs Mooncake, or Enzyme with EnzymeTestUtils, loaded.
