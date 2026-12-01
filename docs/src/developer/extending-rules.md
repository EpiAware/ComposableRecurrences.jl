# [Rules for every type](@id extending-rules)

Every [`step`](@ref ComposableRecurrences.step), [`init`](@ref ComposableRecurrences.init), [`step_pullback`](@ref ComposableRecurrences.step_pullback) and [`trace`](@ref ComposableRecurrences.trace) keeps these rules, whichever page of [Writing new types](@ref extending) it follows.
So does every `forward!` and `pullback!` of a coupling or of a modifier written with [the roles](@ref extending-roles).

## [Untyped arguments](@id extending-untyped)

Leave every argument after the modifier untyped in `step`, `init`, `step_pullback` and `trace`.
A call with a modifier whose `step` types them is an error, and the `:step` check of [`PieceInterface`](@ref ComposableRecurrences.PieceInterface) fails a typed method of any of the four.
In `forward!` and `pullback!`, leave `grads` and the arguments after the role untyped, so that the rule finds the method.

## [Number types](@id extending-number-types)

Each method must be generic in the number type of its arguments.
A dual number or a `Float32` can arrive in `v`, `s`, `θ` or a field.
So do not annotate `Float64` or build `0.0`; use `zero(v)`, `oftype` and fields with type parameters.

## [Pure steps](@id extending-pointwise-rules)

A pure step runs at every stratum, or group, and time, in every loop of the package.

- It allocates nothing and writes nothing, and returns the new value and state.
  The `:step` check asks that its result type is inferred from its arguments.
- It reads its parameters from `θ`, not from the modifier's fields, as the gradient is taken in `θ`.
  The `:step` check fails a step whose result changes with the modifier's fields when `θ` is held.
- It has no time argument.
  A field read at each time is a parameter, such as [`TimeVarying`](@ref), so that it reaches `θ` read at the time.
- `init` reads its parameters in `θ` at the call's first time, its `start`, and the stratum's history only.

## [Traced values](@id extending-traced)

Under [Reactant](@ref extension-reactant) a [`step`](@ref ComposableRecurrences.step) runs once, on values that are not yet known, and what it does is recorded as the compiled program.
So a step must not choose with `if`, `&&`, `||` or a ternary on `v`, `s` or an entry of `θ`.
Write the choice as `ifelse`, `min`, `max` or `clamp`: such a step traces with no method for Reactant and is as fast on every other backend.

## [Arguments of a pullback](@id extending-pullback-arguments)

In `step_pullback`, `v` and `s` are the values `step` was given, so the values before the step.
It returns the cotangents of `v` and `s`, and a named tuple of the cotangents of the parameters, named as in `θ`; a parameter it leaves out gets no cotangent.
A pure step needs no `step_pullback`, as the rule takes its [local derivative](@ref adjoint-local-step).

In `pullback!`, `v`, `s`, `p` and `history` are the values `forward!` was given, so the values before the step.
Read them, but do not write to them.

## [Threads](@id extending-threads)

Under [`Threaded`](@ref ComposableRecurrences.Threaded) the steps of different strata can run at once.
A pure step writes nothing, so it runs there as it is.
A `forward!` or `pullback!` writes only its own arguments, and never to the type's fields.
A mirror with an entry that is not a float array or a `Ref` of a number runs the reverse loop on one task; [Executors](@ref executors) says how the others are split.
