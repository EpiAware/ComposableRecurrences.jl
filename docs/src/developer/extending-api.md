# [Extension API](@id overview-extending)

Every name for a new type; the [easy path](@ref extending) shows them in use.

## [The pure step](@id extending-pure-step)

A modifier that acts on each stratum, or each group of strata, is four pure functions, of which only the first is needed.

| Function | What it returns |
|:--|:--|
| [`step(m, θ, v, s)`](@ref ComposableRecurrences.step) | the new value and state `(v′, s′)` |
| [`init(m, θ, history)`](@ref ComposableRecurrences.init) | the starting state; zero without a method |
| [`step_pullback(m, θ, v, s, v̄′, s̄′)`](@ref ComposableRecurrences.step_pullback) | the cotangents `(v̄, s̄, θ̄)`; the forward-mode pass without a method |
| [`trace(m, θ, v, s, v′, s′)`](@ref ComposableRecurrences.trace) | the values to record, as a tuple; the state after the step without a method |

The parameters `θ` are a named tuple of the modifier's fields, each parameter read at the stratum, or group, and time.
The method `init` gets `θ` read at the call's first time, its `start`, and the stratum's history as a vector.
The value `v` and the state `s` are scalars, tuples for a modifier with [`blocks`](@ref ComposableRecurrences.blocks), and `s` is `nothing` for a modifier declared [`isstateless`](@ref ComposableRecurrences.isstateless).
`θ̄` is a named tuple of the parameters' cotangents, named as in `θ`.
Every argument after the modifier is untyped: a call with a modifier whose `step` types them is an error.
The operator runs these functions in every loop, so the type needs no `forward!`.
A [depletion form](@ref extending-form) is a `step` and an optional `step_pullback`, with the population in `θ.N`.

## [Roles](@id extending-api-roles)

A role is one job of a coupling or of a whole-step modifier, a modifier whose `blocks` is `nothing`, named by a type with no fields.
The type does its work in a [`forward!`](@ref ComposableRecurrences.forward!) method for each role, and may add a [`pullback!`](@ref ComposableRecurrences.pullback!) for each.
[The roles](@ref extending-roles) gives their arguments and the fields of `grads`.

| Role | Job | Page |
|:--|:--|:--|
| [`Step()`](@ref ComposableRecurrences.Step) | a whole-step modifier's step | [The roles](@ref extending-roles) |
| [`Init()`](@ref ComposableRecurrences.Init) | a whole-step modifier's starting state | [The roles](@ref extending-roles) |
| [`Trace()`](@ref ComposableRecurrences.Trace) | a whole-step modifier's record | [The roles](@ref extending-roles) |
| [`Pressure()`](@ref ComposableRecurrences.Pressure) | a coupling's mixing, `forward!(C, Pressure(), q, p, t)`, and `pullback!(grads, C, Pressure(), nothing, p, t)` | [Couplings](@ref extending-coupling) |
| [`Local()`](@ref ComposableRecurrences.Local) | a map's own derivative rule | [Local rules for maps](@ref extending-local-rules) |

`Pressure()` and `Trace()` are also markers a call's `record` takes, for the pressure of each step and the modifiers' records, beside [`Resume()`](@ref ComposableRecurrences.Resume) for the [`State`](@ref ComposableRecurrences.State) to resume from.

## [Names](@id extending-names)

| Name | What it does | Returns |
|:--|:--|:--|
| [`ntrace(m, S)`](@ref ComposableRecurrences.ntrace) | how many rows a modifier's trace has | `Int` |
| [`trace_rows(m, S)`](@ref ComposableRecurrences.trace_rows) | the names of a modifier's trace rows, so a call returns them by name | a named tuple of row counts, or `nothing` |
| [`blocks(m)`](@ref ComposableRecurrences.blocks) | a modifier's groups of strata | a tuple, or `nothing` |
| [`nstate(m, S)`](@ref ComposableRecurrences.nstate) | the number of state entries a modifier keeps for `S` strata | `Int` |
| [`param_rows(m, S)`](@ref ComposableRecurrences.param_rows) | how many rows a whole-step modifier's parameters have, or `nothing` to skip the check | an `Int` or `nothing` |
| [`isstateless(m)`](@ref ComposableRecurrences.isstateless) | whether a modifier leaves its state unchanged, so it records no trace | `Bool` |
| [`islinear(x)`](@ref ComposableRecurrences.islinear) | whether a coupling or whole-step modifier is a matrix, so a call runs that matrix in its place | `Bool` |
| [`param(x, k, t)`](@ref ComposableRecurrences.param) | reads a parameter for stratum `k` at time `t` | a value |
| [`add_param!(x̄, x, v, k, t)`](@ref ComposableRecurrences.add_param!) | adds to a parameter's cotangent | `nothing` |
| [`cotangent(x̄, name)`](@ref ComposableRecurrences.cotangent) | the cotangent of a field | a cotangent, or `nothing` |
| [`add_cotangent!(x̄, v, idx...)`](@ref ComposableRecurrences.add_cotangent!) | adds to a cotangent | `nothing` |
| [`PieceInterface`](@ref ComposableRecurrences.PieceInterface) | the conformance test for a new type, built on the Interfaces.jl package | a test result |

## [Checking your type](@id overview-gradients)

`PieceInterface` takes one `Arguments` per role the type has, each holding the type, the role and the arguments after the role, on whole vectors:

- `(s, history)` for `Init()`;
- `(v, s, t)` for a modifier's `Step()`;
- `(v, s, N)`, with a float `N`, for a depletion form's `Step()`;
- `(q, p, t)` for `Pressure()`;
- `(r, v, s, v′, s′, t)` for `Trace()`, with `r` a vector of `ntrace(m, S)` entries.

A modifier written as a pure step is checked through the same roles: its `Step()` runs `step` at each stratum or group, and its `Init()` runs `init`.
The test also checks that the rule finds any `pullback!` the type has.
The optional checks are `:nstate`, `:stateless`, `:pullback` and `:step`.
The `:nstate` check compares the state length with `nstate`, and the `:stateless` check asks that a modifier declared `isstateless` leaves its state unchanged.
The `:pullback` check compares the pullback the rule takes for `Step()` or `Pressure()` with the ForwardDiff Jacobian of the step on the same inputs.
The `:step` check asks that each `step`, `init`, `step_pullback` and `trace` method takes its arguments after the modifier untyped.
It also asks that the step's result type is inferred and that the step reads its parameters from `θ`, and it compares the `step_pullback` with the forward-mode pass.

[`NoAdjoint(op)`](@ref ComposableRecurrences.NoAdjoint) is the same operator differentiated by automatic differentiation instead of its [rule](@ref adjoints-backends), so its gradient checks the rule's and timing both compares their cost.

The names below are internal helpers.
They help check a new type, but they may change without notice.

| Name | What it does | Returns |
|:--|:--|:--|
| [`ComposableRecurrences.uses_adjoint(m, role)`](@ref ComposableRecurrences.uses_adjoint) | whether the rule calls `m`'s `pullback!` for `role` | `Bool` |
| [`ComposableRecurrences.Run()`](@ref ComposableRecurrences.Run) | the role of an operator's whole call | a type with no fields |
| [`ComposableRecurrences.test_adjoint(backend, op, ComposableRecurrences.Run(), args...)`](@ref ComposableRecurrences.test_adjoint) | runs the rule tester of an automatic differentiation package on an operator's rule | a test result |

For an operator, pass `Run()` as the role to `uses_adjoint`, `PieceInterface` and `test_adjoint`.
`test_adjoint` needs Mooncake, or Enzyme with EnzymeTestUtils, loaded.
