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
A short kernel with many of its lags given is faster as a dense vector, so
use `Lags` where few lags are read out of many.
The buffer still holds the last `maximum(lags)` outputs, which the kernel
keeps as its `depth`.

# Arguments
- `lags`: the lags read, increasing integers from 1, from 0 for a
  `Convolution`, or none.
- `w`: their weights, a vector shared by every stratum, or
  `PerStratum(W)` with `W` strata × `length(lags)`.

A [`Convolution`](@ref) takes it too, reading lags from 0, so `lags` may
start at 0 there and each output reads only the lags given.
A `Recurrence` reads its earlier outputs, so its lags start at 1.
A `TimeVarying` or `Pairwise` kernel and `Pairwise` routes take dense kernels
only.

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
    first(l) >= 0 || throw(
        ArgumentError("Lags reads lags from 0, got $(first(l))")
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

# A recurrence reads its earlier outputs, so its kernel starts at lag 1.
function _check_kernel_shape(k::Lags)
    l = Array(k.lags)
    isempty(l) || first(l) >= 1 || throw(
        ArgumentError(
            "a Recurrence kernel starts at lag 1, so Lags reads lags from 1; " *
                "got $(first(l))"
        )
    )
    return nothing
end
_nlags(k::Lags) = k.depth
_check_kernel_strata(k::Lags, S) = _check_kernel_strata(k.x, S)
_kwork(g::Lags, S, L) = length(g.lags)

# Routes read dense kernels only.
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

# == A convolution on a few lags ==

# The kernel a `Convolution` holds for a `Lags` kernel. A convolution reads
# lags from 0, so its window holds `depth = last(lags) + 1` rows. Each output
# and each cotangent loops over the lags given only.
struct _ConvLags{L <: AbstractVector{<:Integer}, W}
    lags::L
    x::W
    depth::Int
end
function ConstructionBase.constructorof(::Type{<:_ConvLags})
    return (lags, x, depth) -> _ConvLags(lags, x, depth)
end
function Convolution(
        k::Lags; method = Direct(), lags = nothing, width = 1
    )
    lags === nothing || throw(
        ArgumentError("a Lags kernel names its own lags; leave `lags` out")
    )
    _check_no_step(width)
    method isa Direct || throw(
        ArgumentError("a Lags kernel runs by Direct(), got $(repr(method))")
    )
    l = Array(k.lags)
    depth = isempty(l) ? 1 : last(l) + 1
    return Convolution(_ConvLags(k.lags, k.x, depth); method)
end

_nlags(k::_ConvLags) = k.depth
param_eltype(k::_ConvLags) = param_eltype(k.x)
_coef_array(k::_ConvLags) = _coef_array(k.x)
_rows_of(k::_ConvLags) = _rows_of(k.x)
_check_kernel_shape(::_ConvLags) = nothing
_check_one_based(k::_ConvLags) = _check_one_based(k.x)
_check_kernel_strata(k::_ConvLags, S) = _check_kernel_strata(k.x, S)
_kwork(g::_ConvLags, S, L) = length(g.lags)
# Its passes run on a device as a dense kernel's do.
_device_ready(::Convolution{<:_ConvLags, Direct}) = true
function _describe(k::_ConvLags)
    return string(
        "Lags(", _count(length(k.lags), "lag"), ", ", _describe(k.x), ")"
    )
end

Base.@propagate_inbounds function _lag_weight(
        g::_ConvLags{<:Any, <:AbstractVector}, k, i
    )
    return g.x[i]
end
Base.@propagate_inbounds _lag_weight(g::_ConvLags{<:Any, <:PerStratum}, k, i) =
    g.x.x[k, i]

# The weight on lag `d`, zero on the lags not given, for a body that reads a
# kernel lag by lag, as a traced program does. `ifelse` chooses, so a traced
# lag needs no branch.
_weights(x::AbstractVector) = x
_weights(x::PerStratum) = x.x
@inline function _lagweight(c::_ConvLags, k, d, t)
    w = zero(eltype(_weights(c.x)))
    for i in eachindex(c.lags)
        w = ifelse(c.lags[i] == d, _lag_weight(c, k, i), w)
    end
    return w
end

# Output row `j` is time `start + j - 1`, at buffer row `o + j`. One pass per
# lag, which vectorises; a lag that reaches before the first row reads zeros,
# so its pass starts at the first output it reaches.
function _convolve_body!(k, Y, c::_ConvLags, X, m, start)
    y = view(Y, :, k)
    fill!(y, zero(eltype(y)))
    o = m + start - 1
    T = length(y)
    @inbounds for i in eachindex(c.lags)
        l = c.lags[i]
        w = _lag_weight(c, k, i)
        @simd ivdep for j in max(1, l + 1 - o):T
            y[j] += w * X[o + j - l, k]
        end
    end
    return nothing
end

# The reverse of each pass: the input cotangents and the weight's dot product.
function _strata_back!(ks, X̄, c̄, c::_ConvLags, X, Ȳ, m, start)
    C̄ = c̄ === nothing ? nothing : cotangent(c̄, :x)
    o = m + start - 1
    T = size(Ȳ, 1)
    for k in ks, i in eachindex(c.lags)
        @inbounds l = c.lags[i]
        w = @inbounds _lag_weight(c, k, i)
        acc = zero(eltype(X̄))
        @inbounds @simd ivdep for j in max(1, l + 1 - o):T
            a = Ȳ[j, k]
            acc += a * X[o + j - l, k]
            X̄[o + j - l, k] += w * a
        end
        C̄ === nothing || _add_lags_weight!(C̄, c, acc, k, i)
    end
    return nothing
end
_add_lags_weight!(C̄, c::_ConvLags{<:Any, <:AbstractVector}, v, k, i) =
    add_cotangent!(C̄, v, i)
function _add_lags_weight!(C̄, c::_ConvLags{<:Any, <:PerStratum}, v, k, i)
    return add_cotangent!(cotangent(C̄, :x), v, k, i)
end
