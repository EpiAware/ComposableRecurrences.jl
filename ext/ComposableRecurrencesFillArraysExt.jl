# The transpose of a fixed-kernel convolution applied to a constant series,
# which takes the cumulative sum of the kernel. The idea follows Jessica Cox's
# WrenOpt (JuliaBayes/Wren.jl).
module ComposableRecurrencesFillArraysExt

using ComposableRecurrences: ComposableRecurrences, PerStratum,
    _TransposedConvolution, _check_transpose, _nlags
using FillArrays: AbstractFill, getindex_value

# A constant series `v` of length `n` has the transpose
#
#   z_σ = v ∑_{l=1}^{min(L, n - σ + 1)} k_l,
#
# the cumulative sum of the kernel at the lag the series still covers, so a
# constant input needs one cumulative sum and no sum for each time.
# A call with a tail, or a kernel that is not fixed, takes the series as an
# array.
function ComposableRecurrences._invoke(
        t::_TransposedConvolution, route, x::AbstractFill;
        tail = nothing, start = 1, stop = nothing
    )
    kernel = t.c.kernel
    kernel isa Union{AbstractVector{<:Number}, PerStratum{<:AbstractMatrix}} &&
        tail === nothing || return ComposableRecurrences._invoke(
        t, route, collect(x); tail, start, stop
    )
    _, _, n, stop, _ = _check_transpose(kernel, x, nothing, start, stop)
    v = getindex_value(x)
    return _constant_transpose(kernel, v, size(x), n, start, stop)
end

function _constant_transpose(kernel, v, dims, n, start, stop)
    L = _nlags(kernel)
    C = _cumulative(kernel)
    reach(σ) = clamp(n - σ + 1, 0, L)
    z(i, σ) = _at(C, v, i, reach(σ))
    length(dims) == 1 && return [z(1, σ) for σ in start:stop]
    return [z(i, σ) for i in 1:dims[1], σ in start:stop]
end
_cumulative(k::AbstractVector) = cumsum(k)
_cumulative(k::PerStratum) = cumsum(k.x; dims = 2)
# Zero lags are zero, and a shared kernel serves every stratum.
_at(C::AbstractVector, v, i, m) = m == 0 ? zero(v * first(C)) : v * C[m]
_at(C::AbstractMatrix, v, i, m) = m == 0 ? zero(v * first(C)) : v * C[i, m]

end
