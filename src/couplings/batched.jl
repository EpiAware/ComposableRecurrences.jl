# == Batched: one coupling within each batch of strata ==

@doc raw"""
    Batched(K)

A coupling that mixes each batch of strata by the same ``S \times S``
matrix `K`, for ``B`` independent copies of an ``S``-stratum model run as
``B S`` strata.

Stratum ``(b - 1) S + i`` is stratum ``i`` of batch ``b``, and the pressure
on it is

```math
q_{(b-1)S + i} = \sum_{j=1}^{S} K_{ij}\, p_{(b-1)S + j},
\qquad b = 1, \dots, B,
```

where ``p`` holds each stratum's kernel convolution.
This is the coupling ``I_B \otimes K``, computed as one matrix product on
the convolutions reshaped to ``S \times B``, on host and device arrays.
The batches are particles, scenarios, posterior draws or replicate
simulations: the number of batches is read from the strata of the call.
A parameter that differs by batch, by stratum or by neither is stored once
with [`ComposableRecurrences.Gather`](@ref), and
[`ComposableRecurrences.select`](@ref) of whole batches resamples them.
A call whose `history` is ``S \times h \times B`` runs the batches as
strata and returns ``S \times T \times B``.

# Arguments
- `K`: the ``S \times S`` matrix, ``K_{ij}`` weighting stratum ``j`` in
  stratum ``i`` of the same batch.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
K = [0.9 0.1; 0.2 0.8]
h = ones(2, 2, 3) .* reshape([1.0, 2.0, 3.0], 1, 1, 3)  # S × h × B
y = Recurrence([0.5, 0.5]; coupling = CR.Batched(K))(1.2; history = h, stop = 4)
each = Recurrence([0.5, 0.5]; coupling = K)
size(y), y[:, :, 3] ≈ each(1.2; history = h[:, :, 3], stop = 4)

# output

((2, 4, 3), true)
```
"""
struct Batched{M <: AbstractMatrix}
    "The matrix that mixes the strata of each batch."
    K::M
    function Batched(K::M) where {M <: AbstractMatrix}
        size(K, 1) == size(K, 2) || throw(
            DimensionMismatch("a Batched coupling is square, got $(size(K))")
        )
        return new{M}(K)
    end
end
ConstructionBase.constructorof(::Type{<:Batched}) = Batched

function _check_coupling(C::Batched, S)
    n = size(C.K, 1)
    n > 0 && rem(S, n) == 0 || throw(
        DimensionMismatch(
            "a Batched coupling of $n strata needs a multiple of $n " *
                "strata, got $S"
        )
    )
    return nothing
end
_device_coupling(C::Batched) = _on_gpu(C.K)
_describe(C::Batched) = string("Batched(", _describe(C.K), ")")

# The strata as a column per batch.
function _by_batch(C::Batched, x)
    S = size(C.K, 1)
    return reshape(x, S, length(x) ÷ S)
end

function forward!(C::Batched, ::Pressure, q, p, t)
    mul!(_by_batch(C, q), C.K, _by_batch(C, p))
    return nothing
end

# `p̄ += Kᵀ q̄` and `K̄ += q̄ pᵀ`, each over the batches at once.
function pullback!(grads, C::Batched, ::Pressure, q, p, t)
    Q̄ = _by_batch(C, grads.q)
    mul!(_by_batch(C, grads.p), transpose(C.K), Q̄, true, true)
    K̄ = _array_mirror(cotangent(grads.piece, :K))
    _add_outer!(K̄, Q̄, _by_batch(C, p))
    return nothing
end

@implements PieceInterface{(:pullback,)} Batched [
    Arguments(;
        piece = Batched([0.9 0.1; 0.2 0.8]), role = Pressure(),
        args = (zeros(4), [1.0, 2.0, 3.0, 4.0], 1)
    ),
]

# == A history with a batch axis ==

# An `S × h × B` history runs as `B S` strata, batch by batch, and the
# output and pressure come back `S × T × B`. Gain and add inputs with a
# batch axis are laid out alike.
const _BatchArray = AbstractArray{<:Any, 3}
_flat_batches(x) = x
function _flat_batches(x::_BatchArray)
    S, n, B = size(x)
    return reshape(permutedims(x, (1, 3, 2)), S * B, n)
end
function _unflat_batches(y::AbstractMatrix, S)
    B, T = size(y, 1) ÷ S, size(y, 2)
    return permutedims(reshape(y, S, B, T), (1, 3, 2))
end
_batched_out(y::AbstractMatrix, S) = _unflat_batches(y, S)
function _batched_out(out::NamedTuple, S)
    return merge(out, _batched_parts(out, S))
end
function _batched_parts(out::NamedTuple{K}, S) where {K}
    y = (; y = _unflat_batches(out.y, S))
    :pressure in K || return y
    return (; y..., pressure = _unflat_batches(out.pressure, S))
end
