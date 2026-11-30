module ComposableRecurrencesReactantKernelAbstractionsExt

# The KernelAbstractions backend of a traced array, so a traced loop over
# enough strata runs as a kernel; the Reactant extension runs the rest.
using ComposableRecurrences: ComposableRecurrences
using KernelAbstractions: get_backend
using Reactant: AnyTracedRArray

ComposableRecurrences._traced_backend(x::AnyTracedRArray) = get_backend(x)

end
