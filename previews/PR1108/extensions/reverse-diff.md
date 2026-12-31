# ReverseDiff gradients

Loading ReverseDiff records an operator's call that has tracked values as one node on the tape. This covers [`Recurrence`](/lib/public#ComposableRecurrences.Recurrence), [`Convolution`](/lib/public#ComposableRecurrences.Convolution) and the functions built on them, such as [`pressure`](/lib/public#ComposableRecurrences.pressure). The node runs the call on the values the tracked arrays and numbers hold, and its reverse pass is the operator's own [rule](/explanation/adjoints-and-backends#adjoint-routing). Without it, ReverseDiff records every step of the loop as tracked operations.

```julia
using ComposableRecurrences, ReverseDiff
r = Recurrence([0.5, 0.3])
loss(R) = sum(r(R; history = [1.0, 1.0]))
round.(ReverseDiff.gradient(loss, fill(1.1, 4)); digits = 3)

# output

4-element Vector{Float64}:
 2.17
 1.615
 1.04
 0.613
```

The tracked values may be the gain, the kernel, the history or the added input. A call that returns several arrays, such as its state or its trace, is one node too. A compiled tape runs the forward pass again on each gradient and keeps the cache of its reverse pass up to date. A call takes plain AD when it is wrapped in [`NoAdjoint`](/lib/public#ComposableRecurrences.NoAdjoint), or when its coupling, or a modifier on the whole step, is written with `forward!` and has no `pullback!`. It is one node too, whose reverse pass records the steps of the loop at the current values, so a replayed tape is right at any values and takes as long as a new one. Writing the [`pullback!`](/lib/public#ComposableRecurrences.pullback!) makes the replay faster. The exception is a modifier or coupling of your own that is a mutable struct or has a field of abstract type. Its steps are recorded on the tape itself, and replaying that tape is an error.

Replaying a `HessianTape` at other values is an error too, for every model. It would keep the choices made where it was recorded, such as whether a pool ran out, and give a wrong Hessian where a new value changes one. Take a new `ReverseDiff.hessian(f, x)`, or dual numbers over a gradient with `ForwardDiff.jacobian(x -> ReverseDiff.gradient(f, x), x)`.

A value that a call finds by a search with no derivative, such as the root of a [`growth`](/lib/public#ComposableRecurrences.growth) solve, is recomputed on each replay and adds nothing to the reverse pass. The derivative stays on the Newton step that follows the root.
