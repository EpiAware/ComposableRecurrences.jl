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

The tracked values may be the gain, the kernel, the history or the added input. A call that returns several arrays, such as its state or its trace, is one node too. A compiled tape runs the forward pass again on each gradient and keeps the cache of its reverse pass up to date. A call takes plain AD when its coupling, or a modifier on the whole step, is written with `forward!` and has no `pullback!`. A compiled tape of such a call keeps the branches that code took where the tape was recorded, so its gradient can be wrong at other values. Write the [`pullback!`](/lib/public#ComposableRecurrences.pullback!), or use a tape that is not compiled. A value that a call finds by a search with no derivative, such as the root of a [`growth`](/lib/public#ComposableRecurrences.growth) solve, is recomputed on each replay and adds nothing to the reverse pass. The derivative stays on the Newton step that follows the root.
