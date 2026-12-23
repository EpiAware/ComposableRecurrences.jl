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

# Whole arrays are read at once, as a traced or device kernel cannot be read
# an entry at a time.
function _constant_transpose(kernel, v, dims, n, start, stop)
    # The sums start from no lags, so `m` lags are read at `m + 1`.
    m = clamp.(n + 1 .- (start:stop), 0, _nlags(kernel)) .+ 1
    return _over_strata(v .* _sums_from_zero(kernel, m), dims)
end
# `zero` of an array tracked on a tape starts a tape of its own, which loses the
# gradient of whatever it is joined to.
function _sums_from_zero(k::AbstractVector, m)
    return cumsum(vcat(false .* k[1:1], k))[m]
end
function _sums_from_zero(k::PerStratum, m)
    return cumsum(hcat(false .* k.x[:, 1:1], k.x); dims = 2)[:, m]
end
# A shared kernel serves every stratum.
_over_strata(z::AbstractVector, dims::NTuple{1, Int}) = z
function _over_strata(z::AbstractVector, dims)
    return repeat(reshape(z, 1, :), dims[1])
end
_over_strata(z::AbstractMatrix, dims) = z

end
