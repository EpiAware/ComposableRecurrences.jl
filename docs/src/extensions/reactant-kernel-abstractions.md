# [Reactant kernels with KernelAbstractions](@id extension-reactant-kernel-abstractions)

Loading KernelAbstractions with Reactant gives a traced array a kernel backend.
A traced loop over at least [`TRACED_MIN_STRATA`](@ref ComposableRecurrences.TRACED_MIN_STRATA) strata then runs as one kernel, so the compiled program does not grow with strata.
Without KernelAbstractions such a loop is written out, one block a stratum.
[Compiling with Reactant](@ref extension-reactant) covers the rest of a traced call.
