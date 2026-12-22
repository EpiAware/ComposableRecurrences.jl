# [Mooncake with ReverseDiff](@id extension-mooncake-reverse-diff)

Mooncake and ReverseDiff can be loaded together, and Mooncake then differentiates calls that also have a route for ReverseDiff's tape.
The extension `ComposableRecurrencesMooncakeReverseDiffExt` is loaded when both are available alongside ComposableRecurrences.

Mooncake's `tangent_type` does not end on ReverseDiff's `TapeNode`, whose field `prev` can hold another `TapeNode`.
A call's route that records on a tape returns a tracked array, and the compiler does not always fold that route away from the code Mooncake differentiates, as under code coverage.
The tracked type then reaches `tangent_type` and the rule build fails with a `StackOverflowError`.

The extension gives `TapeNode` no tangent.
A tape node is never differentiated, so no gradient changes.
