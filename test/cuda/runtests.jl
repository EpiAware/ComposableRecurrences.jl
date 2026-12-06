# The forward pass, the rule's passes and the scenario registry on an NVIDIA
# GPU (see `test/device`). Not part of `Pkg.test`, and needs a CUDA GPU.
# From the repository root:
#
#   julia --project=test/cuda -e 'using Pkg; Pkg.instantiate()'
#   julia --project=test/cuda --startup-file=no test/cuda/runtests.jl
using CUDA

CUDA.functional() || error("no functional CUDA GPU")
CUDA.allowscalar(false)

include(joinpath(@__DIR__, "..", "device", "forward.jl"))

# The cases with CUDA's sparse matrix.
const GPUCases = gpu_cases(
    "using JLArrays: JLSparseMatrixCSR" =>
        "using CUDA.CUSPARSE: CuSparseMatrixCSR",
    "JLSparseMatrixCSR(" => "CuSparseMatrixCSR("
)

device_forward_tests("CUDA forward pass", GPUCases, CuArray, CUDABackend())

include(joinpath(@__DIR__, "..", "device", "rules.jl"))
device_rule_tests("CUDA rule passes", CuArray)

# The registry's calls on the GPU (see `test/device/registry.jl`), then the
# calls with a sparse matrix again with it moved in CSC form, which is
# stored as CSR when the recurrence or its routes are built.
include(joinpath(@__DIR__, "..", "device", "registry.jl"))
using CUDA.CUSPARSE: CuSparseMatrixCSC, CuSparseMatrixCSR
device_registry_tests("CUDA registry", ToDevice(CuArray, CuSparseMatrixCSR))
device_registry_tests(
    "CUDA registry, sparse matrices in CSC form",
    ToDevice(CuArray, CuSparseMatrixCSC); sparse_only = true
)

# The particle filtering page's filter, in its own module as it defines its
# model at the top level.
module ParticleFilterGPU
    include(joinpath(@__DIR__, "particle_filter.jl"))
end
