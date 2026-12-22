# == Lags: a kernel with weights on a few lags ==

@doc raw"""
    Lags(lags, w)

A [`Recurrence`](@ref) kernel with weights on the lags `lags` alone, every
other lag weighing zero:

```math
p_{t,i} = \sum_{j=1}^{n} w_{i,j}\, y_{t-l_j,i},
```

with ``l_j`` = `lags[j]`, ``w_{i,j}`` the weight on that lag for stratum
``i`` and ``n`` the number of lags given.
It is the dense kernel `k` with `k[lags] = w` and zeros elsewhere, but each
step reads only the ``n`` lags given, so a seasonal model that reads lag
`s`, or lags `[1, s]`, costs the same per step whatever `s` is.
The buffer still holds the last `maximum(lags)` outputs, which the kernel
keeps as its `depth`.

# Arguments
- `lags`: the lags read, positive and increasing integers, or none.
- `w`: their weights, a vector shared by every stratum, or
  `PerStratum(W)` with `W` strata × `length(lags)`.

A `Convolution`, a `TimeVarying` or `Pairwise` kernel and `Pairwise`
routes take dense kernels only.

With no lags, as `Lags(Int[], Float64[])`, the pressure of every step is zero
and the kernel has depth 0, so the output is the add input, an identity.
A model whose order sets the number of lags then has one type for every order,
order zero included.
[`ComposableRecurrences.growth`](@ref) needs at least one lag.

# Examples
```jldoctest
using ComposableRecurrences
using ComposableRecurrences: Lags
R, h = fill(1.1, 8), ones(4)
sparse = Recurrence(Lags([1, 4], [0.3, 0.6]))(R; history = h)
dense = Recurrence([0.3, 0.0, 0.0, 0.6])(R; history = h)
sparse ≈ dense

# output

true
```
"""
struct Lags{L <: AbstractVector{<:Integer}, W}
    "The lags read, increasing."
    lags::L
    "Their weights: a vector, or `PerStratum` of a strata × lags matrix."
    x::W
    "The largest lag, the depth of the window each step reads."
    depth::Int
    function Lags(::_Checked, lags::L, x::W, depth::Integer) where {L, W}
        return new{L, W}(lags, x, Int(depth))
    end
end
function Lags(lags::AbstractVector{<:Integer}, x)
    depth = _check_lags_kernel(lags, x)
    return Lags(_Checked(), lags, x, depth)
end
function Lags(lags, x)
    throw(
        ArgumentError(
            "Lags takes a vector of integer lags, got $(_describe(lags))"
        )
    )
end
# A rebuild from the fields, such as an adapt to a device, skips the checks,
# which would read the lags on the host.
function ConstructionBase.constructorof(::Type{<:Lags})
    return (lags, x, depth) -> Lags(_Checked(), lags, x, depth)
end

# The checks, on a host copy of the lags; returns the largest lag.
function _check_lags_kernel(lags, x)
    l = Array(lags)
    if isempty(l)
        _check_lag_weights(x, 0)
        return 0
    end
    first(l) >= 1 || throw(
        ArgumentError(
            "a Recurrence kernel starts at lag 1, so Lags reads lags from 1; " *
                "got $(first(l))"
        )
    )
    all(i -> l[i] < l[i + 1], 1:(length(l) - 1)) || throw(
        ArgumentError("Lags reads increasing lags, each once; got $(l)")
    )
    _check_lag_weights(x, length(l))
    return last(l)
end
function _check_lag_weights(x::AbstractVector{<:Number}, n)
    return _check_lag_count(length(x), n)
end
function _check_lag_weights(x::PerStratum{<:AbstractMatrix{<:Number}}, n)
    return _check_lag_count(size(x.x, 2), n)
end
function _check_lag_weights(x, n)
    throw(
        ArgumentError(
            "Lags weights are a vector or PerStratum(W) with W strata × " *
                "lags, got $(_describe(x))"
        )
    )
end
function _check_lag_count(m, n)
    m == n || throw(
        DimensionMismatch("Lags has $n lags and $m weights for each stratum")
    )
    return nothing
end

function _describe(k::Lags)
    return string(
        "Lags(", _count(length(k.lags), "lag"), " up to ", k.depth,
        ", ", _describe(k.x), ")"
    )
end
param_eltype(k::Lags) = param_eltype(k.x)
_coef_array(k::Lags) = _coef_array(k.x)
_rows_of(k::Lags) = _rows_of(k.x)

# == Kernel checks ==

_check_kernel_shape(::Lags) = nothing
_nlags(k::Lags) = k.depth
_check_kernel_strata(k::Lags, S) = _check_kernel_strata(k.x, S)
_kwork(g::Lags, S, L) = length(g.lags)

# A convolution and routes read dense kernels only.
function _check_conv_kernel(k::Lags)
    throw(
        ArgumentError(
            "a Convolution kernel is dense; Lags is a Recurrence kernel, so " *
                "give the Convolution the dense kernel with zeros between " *
                "the lags"
        )
    )
end
function _check_route_kernel(::Lags)
    throw(
        ArgumentError(
            "a Pairwise route's kernel is dense; Lags is a kernel of its own"
        )
    )
end

# == The forward step ==

# Stratum `a`'s weight on its `j`th lag.
Base.@propagate_inbounds _lag_weight(g::Lags{<:Any, <:AbstractVector}, a, j) =
    g.x[j]
Base.@propagate_inbounds _lag_weight(g::Lags{<:Any, <:PerStratum}, a, j) =
    g.x.x[a, j]

# The window holds rows `t:(t + L - 1)`, lag `i` at row `t + L - i`, as the
# dense kernels read it; only the given lags are read.
@inline function _kdot(g::Lags, H, t, τ, L, a)
    acc = zero(eltype(H))
    @inbounds for j in eachindex(g.lags)
        acc = muladd(_lag_weight(g, a, j), H[t + L - g.lags[j], a], acc)
    end
    return acc
end

# One series with no modifiers runs its steps in one loop, without the
# general step's per-step dispatch: a step that reads only distant lags does
# not wait on the one before, so the loop pipelines. Several strata, as the
# general step runs them, read the kernel itself.
_chain(g::Lags, ::Tuple{}, ::Type) = _Chained(g)
@inline _kdot(c::_Chained{<:Lags}, H, t, τ, L, a) = _kdot(c.g, H, t, τ, L, a)
function _carried_run!(
        c::_Chained{<:Lags}, steps, k, H, pr, gain, add, coupling, τ0, L, D
    )
    # One or two lags, as seasonal models read, keep their lags and weights
    # in registers.
    n = length(c.g.lags)
    n == 1 && return _lags_run!(
        _lag_terms(c.g, k, Val(1)), steps, k, H, pr, gain, add, coupling, τ0, D
    )
    n == 2 && return _lags_run!(
        _lag_terms(c.g, k, Val(2)), steps, k, H, pr, gain, add, coupling, τ0, D
    )
    for t in steps
        τ = τ0 + t - 1
        pk = _kdot(c.g, H, t + D - L, τ, L, k)
        _lags_store!(H, pr, gain, add, coupling, pk, t, τ, D, k)
    end
    return nothing
end
# Stratum `k`'s `(lag, weight)` pairs, for a kernel of `n` lags.
@inline function _lag_terms(g::Lags, k, ::Val{n}) where {n}
    return ntuple(j -> @inbounds((g.lags[j], _lag_weight(g, k, j))), Val(n))
end
function _lags_run!(terms, steps, k, H, pr, gain, add, coupling, τ0, D)
    for t in steps
        pk = _terms_dot(terms, H, D + t, k)
        _lags_store!(H, pr, gain, add, coupling, pk, t, τ0 + t - 1, D, k)
    end
    return nothing
end
# The sum over the lags of row `row`'s window, in the order `_kdot` adds.
@inline function _terms_dot(terms, H, row, k)
    acc = zero(eltype(H))
    for (l, w) in terms
        acc = muladd(w, @inbounds(H[row - l, k]), acc)
    end
    return acc
end
@inline function _lags_store!(H, pr, gain, add, coupling, pk, t, τ, D, k)
    xk = _coef(coupling, k) * pk
    _record_pressure!(pr, pk, xk, t, k)
    @inbounds H[D + t, k] = _core(coupling, gain, add, k, τ, pk, xk)
    return nothing
end

# == The reverse step ==

# The weights' cotangent, under the kernel's mirror, or `nothing`.
_lags_mirror(ḡ, ::Lags{<:Any, <:AbstractVector}) = cotangent(ḡ, :x)
function _lags_mirror(ḡ, ::Lags{<:Any, <:PerStratum})
    return cotangent(cotangent(ḡ, :x), :x)
end

# One row per stratum, so each stratum writes only its own slots, reduced
# into the weights' cotangent after the loop.
function _kernel_buffer(ḡ, kernel::Lags, H, S, L)
    _lags_mirror(ḡ, kernel) === nothing && return nothing
    return _zeros(H, eltype(H), S, length(kernel.lags))
end
@inline function _kernel_back_at!(kbuf, ḡ, g::Lags, a, H, H̄, t, τ, L, k)
    @inbounds for j in eachindex(g.lags)
        row = t + L - g.lags[j]
        _add_lag!(kbuf, a * H[row, k], k, j)
        H̄[row, k] = muladd(a, _lag_weight(g, k, j), H̄[row, k])
    end
    return nothing
end
# The chained run's steps back, as the general step's for one series.
function _carried_back!(
        c::_Chained{<:Lags}, steps, k, acc, kb, pr, gain, coupling, H, H̄, τ0,
        L, D
    )
    for t in reverse(steps)
        τ = τ0 + t - 1
        v̄k = @inbounds H̄[D + t, k]
        p̄k = _core_back!(acc, v̄k, pr, gain, coupling, t, τ, k)
        _kernel_back_at!(kb, acc.ḡ, c.g, p̄k, H, H̄, t + D - L, τ, L, k)
    end
    return nothing
end
_add_lag!(::Nothing, v, k, j) = nothing
Base.@propagate_inbounds _add_lag!(kbuf, v, k, j) = (kbuf[k, j] += v; nothing)

# Shared weights sum the strata's rows; per-stratum weights take their own.
function _kernel_finish!(ḡ, kbuf::AbstractMatrix, g::Lags)
    x̄ = _lags_mirror(ḡ, g)
    x̄ === nothing && return nothing
    _add_lag_cotangent!(x̄, kbuf, g.x)
    return nothing
end
function _add_lag_cotangent!(x̄, kbuf, ::AbstractVector)
    if _on_gpu(kbuf)
        x̄ .+= vec(sum(kbuf; dims = 1))
        return nothing
    end
    for j in axes(kbuf, 2), k in axes(kbuf, 1)
        @inbounds x̄[j] += kbuf[k, j]
    end
    return nothing
end
function _add_lag_cotangent!(X̄, kbuf, ::PerStratum)
    X̄ .+= kbuf
    return nothing
end

# Device arrays take the rule, as the dense kernels do.
function _device_ready(r::Recurrence{<:Lags})
    return _device_coupling(r.coupling) && _device_modifiers(r.modifiers)
end
