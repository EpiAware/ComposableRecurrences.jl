# The forward pass and the rules compiled as OpenCL device code (see
# `test/device/forward.jl`), on pocl's CPU device, so it runs without a GPU.
# Not part of `Pkg.test`. From the repository root:
#
#   julia --project=test/opencl -e 'using Pkg; Pkg.instantiate()'
#   julia --project=test/opencl --startup-file=no test/opencl/runtests.jl
using OpenCL, pocl_jll
using KernelAbstractions: KernelAbstractions
using SparseArrays: sparse

# pocl, even where another OpenCL platform such as a GPU driver is present.
let i = findfirst(p -> occursin("Portable", p.name), cl.platforms())
    i === nothing && error("no pocl OpenCL platform")
    cl.platform!(cl.platforms()[i])
end
@info "OpenCL device" cl.device().name
OpenCL.allowscalar(false)

include(joinpath(@__DIR__, "..", "device", "forward.jl"))

# OpenCL.jl has no sparse matrix type, so the sparse case is skipped.
const GPUCases = gpu_cases("using JLArrays: JLSparseMatrixCSR" => "")
const SKIP = Dict(
    "Recurrence, sparse coupling" => "OpenCL.jl has no sparse matrix type"
)

device_forward_tests(
    "OpenCL forward pass", GPUCases, CLArray, OpenCLBackend(); skip = SKIP
)

include(joinpath(@__DIR__, "..", "device", "rules.jl"))
device_rule_tests("OpenCL rule passes", CLArray)

# Host arrays on the CPU backend. This environment resolves a version whose
# CPU backend compiles kernels as device code, which refuses some host code.
@testset "CPU backend on host arrays" begin
    ex = CR.Parallel(KernelAbstractions.CPU())
    host(f, x) = with(() -> f(x), CR.EXECUTOR => ex)
    for (name, f) in GPUCases.CASES
        @testset "$name" begin
            haskey(SKIP, name) && continue
            @test host(f, identity) ≈ f(identity)
        end
    end
    @testset "sparse coupling" begin
        r = CR.Recurrence([0.5, 0.3]; coupling = sparse([0.9 0.1; 0.2 0.8]))
        f(R) = r(R; history = ones(2, 2))
        @test host(f, fill(1.2, 2, 5)) ≈ f(fill(1.2, 2, 5))
    end
end
