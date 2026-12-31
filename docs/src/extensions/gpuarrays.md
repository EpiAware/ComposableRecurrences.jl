# [Running on GPU arrays](@id extension-gpuarrays)

Loading a GPU array package, with KernelAbstractions, runs operator calls on its arrays as kernels on the device.
Every GPU array package loads GPUArrays, so `using CUDA, KernelAbstractions` is enough.
Put every array the call reads on the device, e.g. with `Adapt.adapt(CuArray, r)`, and the call runs there under the default executor.
Convert floats with [`convert_floats(Float32, r)`](@ref ComposableRecurrences.convert_floats) to run in `Float32`.
A sparse coupling must be a device sparse matrix, best in CSR form, one stratum's row per kernel index.
JLArrays stands in for a GPU here; CUDA, AMDGPU, OpenCL and Metal arrays run forward passes the same way.
Reverse-mode automatic differentiation on GPU arrays (via Enzyme or Mooncake) is supported on CUDA (`CuArray`).
On CUDA Enzyme stops with an error for a loss such as `sum(abs2, y)`; multiply by an array instead, as in `sum(w .* y)`.
It stops too for a single series whose weight on lag 0 is a plain number, where Mooncake works.
A `view` of an array in the loss makes the next gradient fail, so index it, as in `X[:, 1:20]`.
Enzyme's reverse mode also works on Metal (`MtlArray`, from Metal 1.13) with `Float32` arrays.
There it cannot differentiate a broadcast, such as a loss `sum(w .* y)`, so give Enzyme the cotangent of the output in place of a loss.
OpenCL supports forward execution and forward-mode dual numbers.
Compiled reverse-mode differentiation on CPU or CUDA via traced arrays is available through [Reactant](@ref extension-reactant).

::: details Sparse couplings on a device

A CSC or other device sparse coupling is converted to CSR when the recurrence is built, through the array package's own conversion.
A form the array package cannot convert is an `ArgumentError` that names its type.
Adapting a built recurrence moves its coupling by the array package's own rules, without this conversion, so a host sparse coupling may arrive as CSC or dense.
To take the CSR kernel, build the recurrence with its coupling already on the device.
A device CSR coupling takes the package's rule, as a dense one does; a coupling that adapting leaves in another sparse form takes plain AD.

:::

```jldoctest gpu
using ComposableRecurrences, JLArrays, KernelAbstractions
r = Recurrence(JLArray([0.5, 0.3]); coupling = JLArray([0.9 0.1; 0.2 0.8]))
R, h = JLArray([1.2, 0.9] .* ones(2, 4)), JLArray(ones(2, 2))
y = r(R; history = h)
round.(Array(y); digits = 3)

# output

2×4 Matrix{Float64}:
 0.96  0.922  0.872  0.822
 0.72  0.616  0.512  0.445
```

The output is copied back to the host with `Array` to print it.

Take forward-mode derivatives with dual numbers built on the device.
The gradient of the total over the two kernel weights:

```jldoctest gpu
using ForwardDiff: Dual, partials
g = JLArray([Dual(0.5, 1.0, 0.0), Dual(0.3, 0.0, 1.0)])
rg = Recurrence(g; coupling = JLArray([0.9 0.1; 0.2 0.8]))
round.(Tuple(partials(sum(rg(R; history = h)))); digits = 3)

# output

(13.736, 14.662)
```

What runs on a device, and which rules cover it, is in [GPU arrays](@ref gpu-arrays).
