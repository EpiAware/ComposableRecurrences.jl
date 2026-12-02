# The scenario registry on a device backend: every call the AD backends
# differentiate, run forward and through the rule's passes on real device
# arrays against the host, with the expectations the JLArrays unit tests
# hold (`test/registry/tests.jl`). JLArrays run kernels as Julia code on the
# host, so only a device compiler can refuse code they accept.
# Included by `test/cuda/runtests.jl` and `test/opencl/runtests.jl`; not
# part of `Pkg.test`.
using ADFixtures: ADFixtures
const REGISTRY = ADFixtures
using Test
using ComposableRecurrences
include(joinpath(@__DIR__, "..", "registry", "rule.jl"))
include(joinpath(@__DIR__, "..", "registry", "device.jl"))
include(joinpath(@__DIR__, "..", "registry", "tests.jl"))

# Runs every registry call on the device `to`. A call with a sparse matrix
# is left out where the array package has no sparse type to move it to.
# `sparse_only` keeps the calls with a sparse matrix, for a second pass with
# the package's other sparse form.
function device_registry_tests(title, to::ToDevice; sparse_only::Bool = false)
    calls = ADFixtures.calls()
    sparse(c) = "SparseMatrixCSC" in ADFixtures.pieces(c)
    if to.sparse === nothing
        left_out = [c.name for c in calls if sparse(c)]
        @info "No device sparse type: leaving out $(length(left_out)) calls" left_out
        calls = filter(!sparse, calls)
    elseif sparse_only
        calls = filter(sparse, calls)
    end
    return @testset "$title" begin
        for c in calls
            @testset "$(c.name)" test_device(to, c)
        end
    end
end
