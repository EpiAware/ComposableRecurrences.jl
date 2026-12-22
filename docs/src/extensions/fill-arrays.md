# [FillArrays: a constant series](@id extension-fill-arrays)

Loading FillArrays gives the [transpose of a convolution](@ref Base.transpose(::Convolution)) a faster method for a constant series.
The transpose of a fixed kernel `k` applied to a series of the constant `v` and length ``n`` is

```math
z_\sigma = v \sum_{l=1}^{\min(L,\, n - \sigma + 1)} k_l ,
```

the cumulative sum of the kernel at the lags the series still covers.
The method takes one cumulative sum of the kernel, and the time of the call follows the kernel and the series once, not their product.

```jldoctest
using ComposableRecurrences, FillArrays
c = Convolution([0.5, 0.3, 0.2])
c'(Fill(2.0, 4))

# output

4-element Vector{Float64}:
 2.0
 2.0
 1.6
 1.0
```

A `Fill` or `Ones` series of a kernel that is a vector or one row of lags per stratum takes the method.
A call with a `tail`, or a kernel of another kind, takes the series as an array.
The result is the same as for the array, and its derivative with respect to the kernel is found by the AD backend as for any plain code.

The idea follows Jessica Cox's WrenOpt (JuliaBayes/Wren.jl#458).
