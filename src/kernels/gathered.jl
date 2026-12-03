# == A kernel shared by strata: a `Gather` of a per-stratum kernel ==

# A call reads the rows into a kernel with a row per stratum, runs with it
# and adds its cotangent back into the rows read, so the strata that share
# a row share its cotangent.
const _RowsKernel = Union{
    PerStratum{<:AbstractMatrix},
    TimeVarying{<:Any, <:PerStratum{<:AbstractArray{<:Any, 3}}},
}
const _GatheredKernel = Gather{<:_RowsKernel}

_check_kernel_shape(k::_GatheredKernel) = _check_gather_rows(:kernel, k)
function _check_kernel_shape(k::Gather)
    throw(
        ArgumentError(
            "a Gather kernel reads the rows of a PerStratum(G) or a " *
                "TimeVarying(PerStratum(G)) kernel, got $(_describe(k))"
        )
    )
end
_nlags(k::_GatheredKernel) = _nlags(k.p)
function _check_kernel_strata(k::_GatheredKernel, S)
    return _check_nrows(:kernel, k.rows, S, "strata")
end
_check_kernel_times(k::_GatheredKernel, stop) = _check_kernel_times(k.p, stop)
function _check_primary_seed(k::_GatheredKernel, history, start)
    return _check_primary_seed(k.p, history, start)
end

# The kernel with a row per stratum.
_rows_kernel(k::Gather{<:PerStratum}) = PerStratum(k.p.x[k.rows, :])
function _rows_kernel(k::Gather{<:TimeVarying{I}}) where {I}
    return TimeVarying{I}(PerStratum(k.p.x.x[k.rows, :, :]))
end
function _with_rows(r::Recurrence{<:_GatheredKernel})
    kernel = _rows_kernel(r.kernel)
    return Recurrence(_Checked(), kernel, r.coupling, r.modifiers, _names(r))
end

function _device_ready(r::Recurrence{<:_GatheredKernel})
    return _device_coupling(r.coupling) && _device_modifiers(r.modifiers)
end
_pressure_kernel(r::Recurrence{<:_GatheredKernel}, stop) = _with_rows(r)

# The rows the call's kernel was read at, kept in the cache for the reverse
# pass.
struct _GatheredRows{R}
    rows::R
end
function _recur(
        r::Recurrence{<:_GatheredKernel}, gain, add, h, s0, τ0, stop,
        cache::Val; picks = nothing, share = Val(false)
    )
    Y, H, states, inner = _recur(
        _with_rows(r), gain, add, h, s0, τ0, stop, cache; picks, share
    )
    return Y, H, states, _with_gathered(inner, r.kernel.rows)
end
function _recur(
        r::Recurrence{<:_GatheredKernel}, gain, add, h, s0, τ0, stop,
        cache::Union{Val{:primal}, Val{:trace}}; picks = nothing
    )
    return _recur(_with_rows(r), gain, add, h, s0, τ0, stop, cache; picks)
end
_with_gathered(::Nothing, rows) = nothing
function _with_gathered(cache, rows)
    return merge(cache, (; computed = _GatheredRows(rows)))
end

# The reverse pass with the cotangent of the kernel read, then its rows
# added into the rows of the shared kernel.
function _reverse_computed!(
        comp::_GatheredRows, c, Ȳ, r̄, args::Vararg{Any, N}
    ) where {N}
    Ḡ = _rows_cotangent(cotangent(cotangent(r̄, :kernel), :p))
    K̄ = _weights_cotangent(Ḡ, _array(c.r.kernel))
    r̄k = r̄ === nothing ? nothing : merge(r̄, (; kernel = _rows_mirror(K̄)))
    _reverse_run!(c, Ȳ, r̄k, args...)
    _add_rows!(Ḡ, K̄, comp.rows)
    return nothing
end
# The array of a per-stratum kernel's mirror, under its wrappers.
_rows_cotangent(::Nothing) = nothing
_rows_cotangent(x̄::AbstractArray) = x̄
_rows_cotangent(x̄) = _rows_cotangent(cotangent(x̄, :x))
_rows_mirror(::Nothing) = nothing
_rows_mirror(K̄::AbstractMatrix) = (; x = K̄)
_rows_mirror(K̄::AbstractArray{<:Any, 3}) = (; x = (; x = K̄))

# `Ḡ[rows[k], ...] += K̄[k, ...]` for each stratum `k`. Rows repeat, so on
# a device the sum is taken on the host and added in one broadcast.
_add_rows!(::Nothing, K̄, rows) = nothing
function _add_rows!(Ḡ::Array, K̄::Array, rows)
    for j in CartesianIndices(Base.tail(axes(K̄))), k in axes(K̄, 1)
        @inbounds Ḡ[rows[k], j] += K̄[k, j]
    end
    return nothing
end
function _add_rows!(Ḡ, K̄, rows)
    sums = zeros(eltype(Ḡ), size(Ḡ))
    _add_rows!(sums, Array(K̄), Array(rows))
    Ḡ .+= copyto!(similar(Ḡ), sums)
    return nothing
end
