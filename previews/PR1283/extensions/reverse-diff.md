# ReverseDiff gradients

Loading ReverseDiff records a [`Recurrence`](/lib/public#ComposableRecurrences.Recurrence) or [`Convolution`](/lib/public#ComposableRecurrences.Convolution) call that has tracked values as one node on the tape. The node runs the call on the values the tracked arrays and numbers hold, and its reverse pass is the operator's own [rule](/explanation/adjoints-and-backends#adjoint-routing). Without it, ReverseDiff records every step of the loop as tracked operations.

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

The tracked values may be the gain, the kernel, the history or the added input. A call that holds a tracked value of another kind, such as an array of tracked numbers, or that returns its state, takes plain AD on tracked values. A compiled tape runs the forward pass again on each gradient and keeps the cache of its reverse pass up to date. A value that a call finds by a search with no derivative, such as the root of a [`growth`](/lib/public#ComposableRecurrences.growth) solve, is recomputed on each replay and adds nothing to the reverse pass. The derivative stays on the Newton step that follows the root.
