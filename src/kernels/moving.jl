# == A kernel whose values move between strata at each step ==

@doc raw"""
A [`Recurrence`](@ref) or [`Convolution`](@ref) kernel for people who move:
weights on the lags for the stratum a value came from, and a matrix that moves
the values between strata at each step,

```math
p_{t} = \sum_{l} P^{l} \,(w_{l} \odot y_{t-l}),
```

where ``w_{j,l}`` is stratum ``j``'s weight on lag ``l``, ``y_{t-l}`` the
strata's values ``l`` steps earlier and ``P_{ij}`` the share of stratum ``j``
that is in stratum ``i`` a step later.
A value at lag ``l`` has moved ``l`` times.
The lags run from 1 in a `Recurrence`, whose coupling applies to ``p_t`` after
the moves, and from 0 in a `Convolution`, where a value on lag 0 has not moved.

It is the [`Pairwise`](@ref) kernel ``A_{ij,l} = (P^l)_{ij} w_{j,l}``, summed
as ``P(w_1 y_{t-1} + P(w_2 y_{t-2} + \dots))`` with one product by ``P`` for
each lag and no strata × strata × lags array.
For a handful of strata whose weights and moves are fixed, the `Pairwise` array
built once is the faster of the two.
``P`` is the same at every step.
Its columns sum to one where nobody leaves, which is not checked.
The kernel and the inputs are arrays on the host.

# Arguments
- `k`: the weights, a vector of lag weights shared by the strata, a
  [`PerStratum`](@ref) matrix, or delays in either form for an operator built
  with `lags` or `max_delay`.
- `P`: the `S × S` matrix of moves in one step, from column to row.

# Examples
```jldoctest
using ComposableRecurrences
using ComposableRecurrences: Moving
P = [0.9 0.2; 0.1 0.8]
c = Convolution(Moving([0.5, 0.5], P))
c([10.0 0.0 0.0; 0.0 0.0 0.0])

# output

2×3 Matrix{Float64}:
 5.0  4.5  0.0
 0.0  0.5  0.0
```
"""
struct Moving{K, M <: AbstractMatrix}
    "The weights on the lags, by the stratum a value came from."
    weights::K
    "The moves in one step, from column to row."
    moves::M
    function Moving(weights::K, moves::M) where {K, M <: AbstractMatrix}
        _has_delays(K) || weights isa Union{
            AbstractVector{<:Number}, PerStratum{<:AbstractMatrix},
        } || throw(
            ArgumentError(
                "Moving takes a vector of lag weights or PerStratum weights, " *
                    "fixed over time; got $(_describe(weights))"
            )
        )
        size(moves, 1) == size(moves, 2) || throw(
            DimensionMismatch(
                "the moves are a strata × strata matrix, got $(size(moves))"
            )
        )
        return new{K, M}(weights, moves)
    end
end
function Moving(weights, moves)
    throw(
        ArgumentError(
            "the moves of a Moving kernel are one strata × strata matrix, " *
                "fixed over time; got $(_describe(moves))"
        )
    )
end
function _describe(k::Moving)
    S = size(k.moves, 1)
    return string("Moving(", _describe(k.weights), ", ", S, "×", S, " moves)")
end

# Kernels that read every stratum's past values.
const _MixingKernel = Union{_PairwiseKernel, _Routes, Moving}

# == Checks and traits ==

_nlags(k::Moving) = _nlags(k.weights)
_check_kernel_shape(k::Moving) = _check_kernel_shape(k.weights)
function _check_kernel_strata(k::Moving, S)
    size(k.moves, 1) == S || throw(
        DimensionMismatch(
            "the moves are between $(size(k.moves, 1)) strata but the input " *
                "has $S"
        )
    )
    return _check_kernel_strata(k.weights, S)
end
function _check_conv_kernel(k::Moving, method)
    method isa Direct || throw(
        ArgumentError(
            "FFTMethod() has no transform for a Moving kernel: use Direct()"
        )
    )
    return nothing
end
_has_delays(::Type{<:Moving{K}}) where {K} = _has_delays(K)
_kernel_lags(k::Moving, kw) = _kernel_lags(k.weights, kw)
function _masses_kernel(k::Moving, grid, origin)
    return Moving(_masses_kernel(k.weights, grid, origin), k.moves)
end
function _split_day(k::Moving)
    later, w, C = _split_day(k.weights)
    return Moving(later, k.moves), w, C
end

function _check_route_kernel(k::Moving)
    throw(
        ArgumentError(
            "a route's kernel cannot be a Moving kernel, whose " *
                "moves come before the recurrence's one coupling"
        )
    )
end

# == The sums, over several times at once ==

# Entry `[:, j, l]` of `U` is the nested sum from lag index `l` on for the
# output whose lag index `l` reads row `r + j - l` of `X`. Rows before the
# first hold no input.
function _moved!(U, k::Moving, X, r)
    _on_gpu(X) && _moving_device_error()
    S, n, L = size(U)
    fill!(U, zero(eltype(U)))
    for l in L:-1:1
        l == L ||
            _add_product!(view(U, :, :, l), k.moves, view(U, :, :, l + 1))
        for j in max(1, l + 1 - r):n
            @inbounds @simd ivdep for a in 1:S
                U[a, j, l] += _lag_of(k.weights, a, l) * X[r + j - l, a]
            end
        end
    end
    return view(U, :, :, 1)
end
@noinline function _moving_device_error()
    throw(
        ArgumentError(
            "a Moving kernel has no loops for device arrays; give the kernel " *
                "and the inputs as arrays on the host"
        )
    )
end
# `C += A * B`, in a loop where it is too small to pay for a BLAS call, as one
# time of a few strata is.
function _add_product!(C, A, B)
    length(A) * size(B, 2) > 128 && return mul!(C, A, B, true, true)
    for b in axes(B, 2), k in axes(A, 2)
        v = @inbounds B[k, b]
        @inbounds @simd ivdep for a in axes(A, 1)
            C[a, b] = muladd(A[a, k], v, C[a, b])
        end
    end
    return C
end
Base.@propagate_inbounds _lag_of(w::AbstractVector, a, l) = w[l]
Base.@propagate_inbounds _lag_of(w::PerStratum, a, l) = w.x[a, l]
_add_lag_of!(::Nothing, v, a, l) = nothing
_add_lag_of!(w̄::AbstractVector, v, a, l) = (w̄[l] += v; nothing)
_add_lag_of!(w̄::NamedTuple, v, a, l) = _add_lag_of!(w̄.x, v, a, l)
_add_lag_of!(w̄::AbstractMatrix, v, a, l) = (w̄[a, l] += v; nothing)

# The reverse of `_moved!`, from the cotangent of its value in `Ū[:, :, 1]`
# and the sums it left in `U`.
function _moved_back!(k̄, X̄, Ū, U, k::Moving, X, r)
    w̄, P̄ = cotangent(k̄, :weights), cotangent(k̄, :moves)
    S, n, L = size(U)
    fill!(view(Ū, :, :, 2:L), zero(eltype(Ū)))
    for l in 1:L
        ū = view(Ū, :, :, l)
        for a in 1:S
            w, acc = @inbounds(_lag_of(k.weights, a, l)), zero(eltype(ū))
            @inbounds @simd ivdep for j in max(1, l + 1 - r):n
                acc = muladd(ū[a, j], X[r + j - l, a], acc)
                X̄[r + j - l, a] = muladd(ū[a, j], w, X̄[r + j - l, a])
            end
            _add_lag_of!(w̄, acc, a, l)
        end
        l == L && break
        _add_product!(view(Ū, :, :, l + 1), transpose(k.moves), ū)
        P̄ === nothing ||
            _add_product!(P̄, ū, transpose(view(U, :, :, l + 1)))
    end
    return nothing
end

# == In a `Recurrence`: one time, moved once more ==

# The kernel with the sums of one step and their cotangents.
struct _MovingStep{K <: Moving, A <: AbstractArray}
    k::K
    U::A
    Ū::A
end
function _run_kernel(::Type{Tp}, k::Moving, h, S) where {Tp}
    U = _zeros(h, Tp, S, 1, _nlags(k))
    return _MovingStep(k, U, zero(U))
end
_kwork(g::_MovingStep, S, L) = S * S * L
_independent(::_PointwiseCoupling, ::_MovingStep, ::Tuple, rec, H) = false
function _kernel_pressure!(ex, p, g::_MovingStep, H, t, τ, L)
    u = _moved!(g.U, g.k, H, t + L - 1)
    fill!(p, zero(eltype(p)))
    return _add_product!(p, g.k.moves, vec(u))
end
function _prepare!(
        ex, p, q, C::_PointwiseCoupling, g::_MovingStep, H, t, τ, L
    )
    _kernel_pressure!(ex, p, g, H, t, τ, L)
    return nothing
end
function _pressure_at(
        C::_PointwiseCoupling, g::_MovingStep, p, q, H, t, τ, L, a
    )
    return p[a], _coef(C, a) * p[a]
end
# The sums are found again at each step, which keeps none of them.
function _kernel_back!(kbuf, ḡ, g::_MovingStep, p̄, H, H̄, t, τ, L)
    r = t + L - 1
    u = _moved!(g.U, g.k, H, r)
    ū = fill!(view(g.Ū, :, :, 1), zero(eltype(g.Ū)))
    P̄ = cotangent(ḡ, :moves)
    P̄ === nothing || _add_product!(P̄, p̄, transpose(u))
    _add_product!(vec(ū), transpose(g.k.moves), p̄)
    _moved_back!(ḡ, H̄, g.Ū, g.U, g.k, H, r)
    return nothing
end
function _kernels_back!(accs, kbuf, g::_MovingStep, p̄, H, H̄, t, τ, L)
    return _kernel_back!(kbuf, _own(first(accs).ḡ), g, p̄, H, H̄, t, τ, L)
end

# == In a `Convolution`: many times at once ==

# The times run in blocks, which bounds the sums the reverse pass holds.
const _MOVING_BLOCK = 64
function _moving_blocks(Y, k)
    T, S = size(Y)
    n = min(T, _MOVING_BLOCK)
    return (j:min(j + n - 1, T) for j in 1:max(n, 1):T),
        _zeros(Y, eltype(Y), S, n, _nlags(k))
end
function _convolve!(ex, Y, k::Moving, X, m, start)
    blocks, U = _moving_blocks(Y, k)
    for js in blocks
        u = _moved!(
            view(U, :, eachindex(js), :), k, X, m + start + first(js) - 1
        )
        copyto!(view(Y, js, :), transpose(u))
    end
    return Y
end
function _convolve_back!(ex, X̄, k̄, k::Moving, X, Ȳ, m, start)
    blocks, U = _moving_blocks(Ȳ, k)
    Ū = zero(U)
    for js in blocks
        Uj, Ūj = view(U, :, eachindex(js), :), view(Ū, :, eachindex(js), :)
        r = m + start + first(js) - 1
        _moved!(Uj, k, X, r)
        copyto!(view(Ūj, :, :, 1), transpose(view(Ȳ, js, :)))
        _moved_back!(k̄, X̄, Ūj, Uj, k, X, r)
    end
    return nothing
end
