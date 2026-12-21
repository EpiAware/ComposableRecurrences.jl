# Mooncake's `tangent_type` recurses without end on ReverseDiff's `TapeNode`,
# whose field `prev` is a `Union{Nothing, TapeNode}`.
# An operator's call holds a route that records on a ReverseDiff tape; when
# the compiler does not fold that route away, its type reaches Mooncake.
# A tape node is never differentiated, so it has no tangent.
# The upstream draft is `upstream/mooncake-reversediff-tapenode.md` in the
# agent reports repository.
module ComposableRecurrencesMooncakeReverseDiffExt

using Mooncake: Mooncake, NoTangent
using ReverseDiff: ReverseDiff

Mooncake.tangent_type(::Type{ReverseDiff.TapeNode}) = NoTangent

end
