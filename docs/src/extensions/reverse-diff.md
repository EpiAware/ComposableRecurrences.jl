# [ReverseDiff gradients](@id extension-reversediff)

Loading ReverseDiff records a [`Recurrence`](@ref) or [`Convolution`](@ref) call that has tracked values as one node on the tape.
The node runs the call on the values the tracked arrays and numbers hold, and its reverse pass is the operator's own [rule](@ref adjoint-routing).
Without it, ReverseDiff records every step of the loop as tracked operations.

```jldoctest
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

The tracked values may be the gain, the kernel, the history or the added input.
A call that holds a tracked value of another kind, such as a number in a tuple of arrays or a call that returns its state, takes plain AD on tracked values as before.
A compiled tape runs the forward pass again on each gradient and keeps the cache of its reverse pass up to date.
