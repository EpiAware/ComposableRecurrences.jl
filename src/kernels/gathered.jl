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
_check_kernel_ends(k::_GatheredKernel, stop) = _check_kernel_ends(k.p, stop)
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
function _pressure_kernel(r::Recurrence{<:_GatheredKernel}, stop)
    return r.kernel isa Gather{<:PerStratum} ? r : _with_rows(r)
end

# The rows the call's kernel was read at, kept in the cache for the reverse
# pass.
struct _GatheredRows{R}
    rows::R
end
function _recur(
        r::Recurrence{<:Gather{<:_TVPerStratum}}, gain, add, h, s0, τ0, stop,
        cache::Val; kwargs...
    )
    Y, H, states, inner, rows = _recur(
        _with_rows(r), gain, add, h, s0, τ0, stop, cache; kwargs...
    )
    return Y, H, states, _with_gathered(inner, r.kernel.rows), rows
end
function _recur(
        r::Recurrence{<:Gather{<:_TVPerStratum}}, gain, add, h, s0, τ0, stop,
        cache::Union{Val{:primal}, Val{:trace}}; kwargs...
    )
    return _recur(_with_rows(r), gain, add, h, s0, τ0, stop, cache; kwargs...)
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

# `Ḡ[rows[k], ...] += K̄[k, ...]` for each stratum `k`.
_add_rows!(::Nothing, K̄, rows) = nothing
function _add_rows!(Ḡ::Array, K̄::Array, rows)
    for j in CartesianIndices(Base.tail(axes(K̄))), k in axes(K̄, 1)
        @inbounds Ḡ[rows[k], j] += K̄[k, j]
    end
    return nothing
end
# Rows repeat, so a thread per entry of `Ḡ` sums the strata of its row,
# found through the strata sorted by row (`order`, from `starts[g]`).
function _add_rows!(Ḡ, K̄, rows)
    G = size(Ḡ, 1)
    order, starts = _row_index(Array(rows), G, Ḡ)
    each!(
        _add_row!, _resolve(Serial(), Ḡ), length(Ḡ), typemax(Int),
        reshape(Ḡ, G, :), reshape(K̄, size(K̄, 1), :), order, starts
    )
    return nothing
end
function _add_row!(e, Ḡ, K̄, order, starts)
    g, j = _entry(e, size(Ḡ, 1))
    acc = zero(eltype(Ḡ))
    @inbounds for o in starts[g]:(starts[g + 1] - 1)
        acc += K̄[order[o], j]
    end
    @inbounds Ḡ[g, j] += acc
    return nothing
end
_entry(e, G) = (rem(e - 1, G) + 1, div(e - 1, G) + 1)
# The strata sorted by row and where each of the `G` rows starts among
# them, on the device of `like`.
function _row_index(rows::Vector, G, like)
    starts = zeros(Int, G + 1)
    starts[1] = 1
    for g in rows
        starts[g + 1] += 1
    end
    cumsum!(starts, starts)
    order = sortperm(rows; alg = Base.Sort.DEFAULT_STABLE)
    return _like(like, order), _like(like, starts)
end
