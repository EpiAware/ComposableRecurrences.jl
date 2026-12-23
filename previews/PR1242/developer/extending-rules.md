# Rules for every type

This page is for a reader whose new type fails a check, or who wants to know what a method may and may not do. These requirements apply to every [`step`](/lib/public#ComposableRecurrences.step), [`init`](/lib/public#ComposableRecurrences.init), [`step_pullback`](/lib/public#ComposableRecurrences.step_pullback) and [`trace`](/lib/public#ComposableRecurrences.trace) method, and to every `forward!` and `pullback!` of a coupling or of a modifier written with [the roles](/developer/extending-steps#extending-roles).

## Untyped arguments

Every argument after the modifier is untyped in `step`, `init`, `step_pullback` and `trace`. The package calls each method on floats, on dual numbers and on device values. It decides from the type of the modifier alone whether a method exists, so a method that types an argument is not seen.

|             Method with a typed argument |                                                            Effect |
| ----------------------------------------:| -----------------------------------------------------------------:|
|                                   `step` |                                    an `ArgumentError` at the call |
|  `init`, for a modifier that keeps state |                                    an `ArgumentError` at the call |
| `trace`, for a modifier that keeps state |              an `ArgumentError` at a call with `record = Trace()` |
|                          `step_pullback` | not called: the forward-mode pass is used, with the same gradient |

A typed `step_pullback` therefore costs speed and not correctness. [`gradient_routes`](/lib/public#ComposableRecurrences.gradient_routes) times the gradient by each route a model can take, and so shows a `step_pullback` that is not used. The `:step` check of [`PieceInterface`](/lib/public#ComposableRecurrences.PieceInterface) fails a typed method of any of the four.

In `forward!` and `pullback!`, `grads` and the arguments after the role are untyped, so that the rule finds the method. A typed `forward!` for `Step()` is an `ArgumentError` at the call. A typed `forward!` for `Init()` or `Trace()` is not called, and the modifier starts from zero or records its state; the `:step` check fails it.

## Number types

Each method is generic in the number type of its arguments. A dual number or a `Float32` can arrive in `v`, `s`, `θ` or a field. A method therefore does not annotate `Float64` or construct `0.0`; it uses `zero(v)`, `oftype` and fields with type parameters.

## Pure steps

A pure step is called at every stratum, or group, and time, in every loop of the package.
- It allocates nothing and writes nothing, and returns the new value and state. The `:step` check asks that its result type is inferred from its arguments.

- It reads its parameters from `θ`, as the gradient is taken in `θ`; a float parameter read from the modifier's fields is an `ArgumentError`. The `:step` check fails a step whose result changes with the modifier's fields when `θ` is held.

- It has no time argument. A field read at each time is a parameter, such as [`TimeVarying`](/lib/public#ComposableRecurrences.TimeVarying), so that it reaches `θ` read at the time.

- `init` reads only its parameters in `θ`, at the call's first time, its `start`, and the stratum's history.

- A step that keeps state has an `init`, and one that keeps none declares [`isstateless`](/lib/public#ComposableRecurrences.isstateless).

## Traced values

Under [Reactant](/extensions/reactant#extension-reactant) a [`step`](/lib/public#ComposableRecurrences.step) runs once, on values that are not yet known, and what it does is recorded as the compiled program. So a step must not choose with `if`, `&&`, `||` or a ternary on `v`, `s` or an entry of `θ`. Write the choice as `ifelse`, `min`, `max` or `clamp`: such a step traces with no method for Reactant and is as fast on every other backend.

## Arguments of a pullback

In `step_pullback`, `v` and `s` are the values `step` was given, so the values before the step. It returns the cotangents of `v` and `s`, and a named tuple of the cotangents of the parameters, named as in `θ`; a parameter it leaves out gets no cotangent. A pure step needs no `step_pullback`, as the rule takes its [local derivative](/explanation/adjoints-and-backends#adjoint-local-step).

In `pullback!`, `v`, `s`, `p` and `history` are the values `forward!` was given, so the values before the step. A pullback reads them and does not write to them.

## Threads

Under [`Threaded`](/lib/public#ComposableRecurrences.Threaded) the steps of different strata can run at once. A pure step writes nothing, so it runs there as it is. A `forward!` or `pullback!` writes only its own arguments, and never to the type's fields. A mirror with an entry that is not a float array or a `Ref` of a number runs the reverse loop on one task; [Executors](/explanation/adjoints-and-backends#executors) says how the others are split.
