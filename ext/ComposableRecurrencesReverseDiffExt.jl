module ComposableRecurrencesReverseDiffExt

# The value of a ReverseDiff tracked number, so that what the package holds
# fixed, such as the growth rate's root and Jacobian, is computed on values
# and not recorded on the tape, as for ForwardDiff's dual numbers.
using ComposableRecurrences: ComposableRecurrences
using ReverseDiff: ReverseDiff, TrackedArray, TrackedReal

function ComposableRecurrences._primal_value(x::TrackedReal)
    return ComposableRecurrences._primal_value(ReverseDiff.value(x))
end
function ComposableRecurrences._fixed(x::TrackedArray)
    return map(ComposableRecurrences._primal_value, ReverseDiff.value(x))
end

end
