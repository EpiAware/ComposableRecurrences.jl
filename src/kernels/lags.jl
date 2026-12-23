# == Lags: a kernel with weights on a few lags ==

@doc raw"""
    Lags(lags, w)

A kernel with weights on the lags `lags` alone, every other lag weighing
zero.
In a [`Recurrence`](@ref)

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

The weights are a dense kernel whose lag axis holds one weight for each lag
read:

  - a vector shared by every stratum;
  - `PerStratum(W)`, with `W` strata × `n`, or
    [`Gather`](@ref ComposableRecurrences.Gather) of one;
  - `Pairwise(A)`, with `A` strata × strata × `n`;
  - a [`TimeVarying`](@ref) kernel of any of these, read by
    [`ComposableRecurrences.Secondary`](@ref) or
    [`ComposableRecurrences.Primary`](@ref) time.

A wrapper outside builds the same kernel, so `PerStratum(Lags(lags, W))`
is `Lags(lags, PerStratum(W))`.
A `Lags` kernel can be a route of `Pairwise(C => k, ...)`.
It can also be a [`Convolution`](@ref) kernel, whose lags start at 0.
`ComposableRecurrences.FFTMethod()` takes the dense kernel instead, as its
transform costs what the dense kernel's does.
Computed weights, such as `Survival`, are defined over consecutive lags, so
`Lags` does not take them.

With no lags, as `Lags(Int[], Float64[])`, the pressure of every step is zero
and the kernel has depth 0, so the output is the add input, an identity.
A model whose order sets the number of lags then has one type for every order,
order zero included.
[`ComposableRecurrences.growth`](@ref) needs at least one lag.

# Arguments
- `lags`: the lags read, increasing integers, from 1 in a `Recurrence` and
  from 0 in a `Convolution`, or none.
- `w`: their weights, a dense kernel with `length(lags)` lags.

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
    "Their weights, any dense kernel with one lag for each lag read."
    x::W
    "The depth of the window each step reads: the largest lag in a
    `Recurrence`, one more in a `Convolution`, which reads from lag 0."
    depth::Int
    function Lags(::_Checked, lags::L, x::W, depth::Integer) where {L, W}
        return new{L, W}(lags, x, Int(depth))
    end
end
function Lags(lags::AbstractVector{<:Integer}, x)
    depth = _check_lags(lags)
    _check_lag_weights_early(x, length(lags))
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

# A kernel on a few lags whose weights are a `W`.
const _LagsOf{W} = Lags{<:AbstractVector{<:Integer}, <:W}

# The wrappers of a dense kernel wrap the weights, so `PerStratum(Lags(l, W))`
# is `Lags(l, PerStratum(W))`, as the dense kernel's wrappers nest. The
# weights may be part-wrapped, as in `TimeVarying(PerStratum(Lags(l, G)))`,
# so the operator checks them, as it checks a dense kernel.
PerStratum(k::Lags) = _rewrapped(k, PerStratum(k.x))
Pairwise(k::Lags) = _rewrapped(k, Pairwise(k.x))
TimeVarying{I}(k::Lags) where {I} = _rewrapped(k, TimeVarying{I}(k.x))
function Gather(k::Lags, rows::AbstractVector{<:Integer})
    return _rewrapped(k, Gather(k.x, rows))
end
_rewrapped(k::Lags, x) = Lags(_Checked(), k.lags, x, k.depth)

# The checks on the lags, on a host copy; returns the largest lag. A
# `Convolution` reads lag 0, so lags start there; a `Recurrence` checks that
# its own start at 1 (`_check_from_lag_one`).
function _check_lags(lags)
    l = Array(lags)
    isempty(l) && return 0
    first(l) >= 0 || throw(
        ArgumentError("Lags reads lags from 0; got $(first(l))")
    )
    all(i -> l[i] < l[i + 1], 1:(length(l) - 1)) || throw(
        ArgumentError("Lags reads increasing lags, each once; got $(l)")
    )
    return last(l)
end

# The weights: any dense kernel whose lag axis holds one weight for each lag
# read. A bare array of more than one axis is checked once wrapped, as the
# dense kernel's is, so `PerStratum(Lags(l, W))` can wrap it.
function _check_lag_weights_early(x::AbstractArray, n)
    ndims(x) == 1 || return nothing
    return _check_lag_weights(x, n)
end
_check_lag_weights_early(x, n) = _check_lag_weights(x, n)
function _check_lag_weights(x::AbstractVector, n)
    eltype(x) <: Number || _bad_lag_weights(x)
    return _check_lag_count(length(x), n)
end
function _check_lag_weights(
        x::Union{PerStratum, Pairwise, TimeVarying, Gather}, n
    )
    _check_kernel_shape(x)
    return _check_lag_count(_lag_axis(x), n)
end
_check_lag_weights(x::_ComputedKernel, n) = _computed_lags_error(x)
_check_lag_weights(x, n) = _bad_lag_weights(x)
@noinline function _bad_lag_weights(x)
    throw(
        ArgumentError(
            "Lags weights are a dense kernel with one weight for each lag " *
                "read: a vector of numbers, PerStratum, Pairwise, Gather or " *
                "TimeVarying; got $(_describe(x))"
        )
    )
end
# A computed kernel's coefficients are read at the time each lag lands, and
# `Survival` multiplies its hazard over every lag up to the one read, so its
# weights are defined over consecutive lags only.
@noinline function _computed_lags_error(x)
    throw(
        ArgumentError(
            "Lags weights are given, not computed: a computed kernel's " *
                "coefficients are read at the time each lag lands, and " *
                "Survival takes its hazard over every lag up to the one " *
                "read, so they are defined over consecutive lags. Give the " *
                "computed kernel over all its lags, or its weights as " *
                "TimeVarying(G, Primary()); got $(_describe(x))"
        )
    )
end
# The weights' lag axis; a ragged column may stop short of it.
_lag_axis(x) = _nlags(x)
_lag_axis(x::Gather) = _nlags(x.p)
function _check_lag_count(m, n)
    m == n || throw(
        DimensionMismatch("Lags has $n lags and $m weights for each stratum")
    )
    return nothing
end
function _check_lag_weights(x::TimeVarying{<:Any, <:_AnyRagged}, n)
    _check_kernel_shape(x)
    _nlags(x) <= n || throw(
        DimensionMismatch(
            "Lags has $n lags and a column of $(_nlags(x)) weights"
        )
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

_check_kernel_shape(k::Lags) = _check_lag_weights(k.x, length(k.lags))
# A `Recurrence` reads its own past from lag 1.
_check_from_lag_one(k) = nothing
function _check_from_lag_one(k::Lags)
    l = Array(k.lags)
    isempty(l) || first(l) >= 1 || throw(
        ArgumentError(
            "a Recurrence kernel starts at lag 1, so Lags reads lags from " *
                "1; got $(first(l))"
        )
    )
    return nothing
end
_nlags(k::Lags) = k.depth
_check_kernel_strata(k::Lags, S) = _check_kernel_strata(k.x, S)
_check_kernel_times(k::Lags, stop) = _check_kernel_times(k.x, stop)
function _check_primary_seed(k::Lags, history, start)
    return _check_primary_seed(k.x, history, start)
end
_check_pairwise_coupling(k::Lags, C) = _check_pairwise_coupling(k.x, C)
_check_one_based(k::Lags) = _check_one_based(k.x)
_kernel_adjoint(k::Lags) = _kernel_adjoint(k.x)
_no_adjoint_kernel(k::Lags) = _no_adjoint_kernel(k.x)
# Weights that mix strata read every stratum's lags.
_reads_strata(k) = k isa _PairwiseKernel

# The pairwise weights a `Lags` kernel holds; the oldest-first copy of a dense
# pairwise kernel is made only for a kernel outside `Lags`.
const _LagPairwise = Union{Pairwise, TimeVarying{<:Any, <:Pairwise}}
_reads_strata(k::Lags) = _reads_strata(k.x)
_kwork(g::Lags, S, L) = length(g.lags) * (_reads_strata(g) ? S : 1)
_mixes(k::Lags, J::UniformScaling) = _mixes(k.x, J)
_fold_one(C, g::Lags, R, J) = _reads_strata(g) ? (R, J) : (g, C)

# == The forward step ==

# Weights read through a buffer per stratum in the reverse pass: shared or
# per-stratum, fixed in time. Their runs chain.
const _FixedLagWeights = Union{
    AbstractVector, PerStratum, Gather{<:PerStratum},
}
const _FixedLags = _LagsOf{_FixedLagWeights}

# Stratum `a`'s weight on the `j`th lag, `l`, from stratum `b`, at time `τ`.
# A time-varying weight reads column `τ`, or with `Primary()` the column
# `τ - l` of the value it reads.
Base.@propagate_inbounds _lag_weight(x::AbstractVector, a, b, j, l, τ) = x[j]
Base.@propagate_inbounds _lag_weight(x::PerStratum, a, b, j, l, τ) = x.x[a, j]
Base.@propagate_inbounds _lag_weight(x::Pairwise, a, b, j, l, τ) =
    x.x[a, b, j]
Base.@propagate_inbounds function _lag_weight(x::Gather, a, b, j, l, τ)
    return _lag_weight(x.p, x.rows[a], x.rows[b], j, l, τ)
end
Base.@propagate_inbounds function _lag_weight(x::TimeVarying, a, b, j, l, τ)
    return _weight(x, a, b, j, _lag_column(x, τ, l))
end
_lag_column(x, τ, l) = τ
_lag_column(::TimeVarying{Primary}, τ, l) = τ - l
_lag_column(x::Gather, τ, l) = _lag_column(x.p, τ, l)
# With `Primary()` a value before time 1 has no column, so its lag is skipped.
_reads_lag(x, τ, l) = true
_reads_lag(::TimeVarying{Primary}, τ, l) = τ > l
_reads_lag(x::Gather, τ, l) = _reads_lag(x.p, τ, l)
# A fixed kernel's weight for stratum `a`, as a chained run reads it.
Base.@propagate_inbounds _lag_weight(g::_FixedLags, a, j) =
    _lag_weight(g.x, a, a, j, 0, 0)

# The window holds rows `t:(t + L - 1)`, lag `l` at row `t + L - l`, as the
# dense kernels read it; only the given lags are read.
@inline function _kdot(g::Lags, H, t, τ, L, a)
    acc = zero(eltype(H))
    @inbounds for j in eachindex(g.lags)
        l = g.lags[j]
        _reads_lag(g.x, τ, l) || continue
        acc = muladd(_lag_weight(g.x, a, a, j, l, τ), H[t + L - l, a], acc)
    end
    return acc
end
# Weights that mix strata read each sender's lags in turn.
@inline function _kdot(g::_LagsOf{_LagPairwise}, H, t, τ, L, a)
    acc = zero(eltype(H))
    for b in axes(H, 2)
        @inbounds for j in eachindex(g.lags)
            l = g.lags[j]
            _reads_lag(g.x, τ, l) || continue
            acc = muladd(
                _lag_weight(g.x, a, b, j, l, τ), H[t + L - l, b], acc
            )
        end
    end
    return acc
end

# One series with no modifiers runs its steps in one loop, without the
# general step's per-step dispatch: a step that reads only distant lags does
# not wait on the one before, so the loop pipelines. Several strata, as the
# general step runs them, read the kernel itself. As for the dense kernels,
# only hardware floats and dual numbers chain; other number types, such as
# traced ones, take the general step.
_chain(g::_FixedLags, ::Tuple{}, ::Type{<:_IEEEFloat}) = _Chained(g)
_chain(g::_FixedLags, ::Tuple{}, ::Type{<:Dual}) = _Chained(g)
@inline _kdot(c::_Chained{<:Lags}, H, t, τ, L, a) = _kdot(c.g, H, t, τ, L, a)
function _carried_run!(
        c::_Chained{<:Lags}, steps, k, H, pr, gain, add, coupling, τ0, L, D
    )
    # One or two lags, as seasonal models read, keep their lags and weights
    # in registers, and lag 1, when read, its value.
    n = length(c.g.lags)
    n == 0 && return _lags_run!((), steps, k, H, pr, gain, add, coupling, τ0, D)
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
    !isempty(terms) && first(first(terms)) == 1 && return _lag1_run!(
        terms, steps, k, H, pr, gain, add, coupling, τ0, D
    )
    for t in steps
        pk = _terms_dot(terms, H, D + t, k)
        _lags_store!(H, pr, gain, add, coupling, pk, t, τ0 + t - 1, D, k)
    end
    return nothing
end
# With lag 1 first, the last value is carried in a register rather than read
# back from the buffer just after its write, so a step waits on the arithmetic
# alone. The sum is the one `_terms_dot` takes, so the two agree exactly.
function _lag1_run!(terms, steps, k, H, pr, gain, add, coupling, τ0, D)
    row = D + first(steps) - 1
    y = row >= 1 ? @inbounds(H[row, k]) : zero(eltype(H))
    w1, rest = last(first(terms)), Base.tail(terms)
    for t in steps
        pk = _terms_dot(rest, H, D + t, k, muladd(w1, y, zero(eltype(H))))
        y = _lags_store!(H, pr, gain, add, coupling, pk, t, τ0 + t - 1, D, k)
    end
    return nothing
end
# The sum over the lags of row `row`'s window, in the order `_kdot` adds.
@inline function _terms_dot(terms, H, row, k, acc = zero(eltype(H)))
    for (l, w) in terms
        acc = muladd(w, @inbounds(H[row - l, k]), acc)
    end
    return acc
end
@inline function _lags_store!(H, pr, gain, add, coupling, pk, t, τ, D, k)
    xk = _coef(coupling, k) * pk
    _record_pressure!(pr, pk, xk, t, k)
    v = _core(coupling, gain, add, k, τ, pk, xk)
    @inbounds H[D + t, k] = v
    return v
end

# == The reverse step ==

# The weights' cotangent under the kernel's mirror `ḡ`, or `nothing`.
_lags_mirror(ḡ) = cotangent(ḡ, :x)
# The array a fixed kernel's buffer adds into.
_fixed_mirror(x̄, ::AbstractVector) = x̄
_fixed_mirror(x̄, ::PerStratum) = cotangent(x̄, :x)
_fixed_mirror(x̄, ::Gather) = cotangent(cotangent(x̄, :p), :x)

# A weight's cotangent, as `_lag_weight` reads it. Weights fixed in time add
# through the kernel buffer instead.
Base.@propagate_inbounds function _add_lag_weight!(
        x̄, x::AbstractVector, v, a, b, j, l, τ
    )
    return add_cotangent!(x̄, v, j)
end
Base.@propagate_inbounds function _add_lag_weight!(
        x̄, x::PerStratum, v, a, b, j, l, τ
    )
    return add_cotangent!(cotangent(x̄, :x), v, a, j)
end
Base.@propagate_inbounds function _add_lag_weight!(
        x̄, x::Pairwise, v, a, b, j, l, τ
    )
    return add_cotangent!(cotangent(x̄, :x), v, a, b, j)
end
Base.@propagate_inbounds function _add_lag_weight!(
        x̄, x::Gather, v, a, b, j, l, τ
    )
    return _add_lag_weight!(
        cotangent(x̄, :p), x.p, v, x.rows[a], x.rows[b], j, l, τ
    )
end
Base.@propagate_inbounds function _add_lag_weight!(
        x̄, x::TimeVarying, v, a, b, j, l, τ
    )
    return _add_weight!(x̄, x, v, a, b, j, _lag_column(x, τ, l))
end

# One row per stratum for fixed weights, so each stratum writes only its own
# slots, reduced into the weights' cotangent after the loop. Other weights
# add into their mirror, which `_kernel_slots` gives each block a copy of
# where strata share a weight.
_kernel_buffer(ḡ, kernel::Lags, H, S, L) = nothing
function _kernel_buffer(ḡ, kernel::_FixedLags, H, S, L)
    _fixed_mirror(_lags_mirror(ḡ), kernel.x) === nothing && return nothing
    return _zeros(H, eltype(H), S, length(kernel.lags))
end
_kernel_slots(ḡ, kernel::Lags) = _lag_slots(ḡ, kernel.x)
_lag_slots(ḡ, x) = _Owned(ḡ)
_lag_slots(ḡ, x::Union{TimeVarying, Gather}) = ḡ
_lag_slots(ḡ, x::Gather{<:PerStratum}) = _Owned(ḡ)
function _lag_slots(
        ḡ, x::TimeVarying{<:Any, <:Union{PerStratum, Pairwise, _Piecewise}}
    )
    return _lag_slots(ḡ, x, x.x)
end
_lag_slots(ḡ, x, ::Union{PerStratum, Pairwise}) = _Owned(ḡ)
_lag_slots(ḡ, x, p::_Piecewise) = p.x isa PerStratum ? _Owned(ḡ) : ḡ

@inline function _kernel_back_at!(kbuf, ḡ, g::_FixedLags, a, H, H̄, t, τ, L, k)
    @inbounds for j in eachindex(g.lags)
        row = t + L - g.lags[j]
        _add_lag!(kbuf, a * H[row, k], k, j)
        H̄[row, k] = muladd(a, _lag_weight(g, k, j), H̄[row, k])
    end
    return nothing
end
@inline function _kernel_back_at!(kbuf, ḡ, g::Lags, a, H, H̄, t, τ, L, k)
    x̄ = _lags_mirror(ḡ)
    @inbounds for j in eachindex(g.lags)
        l = g.lags[j]
        _reads_lag(g.x, τ, l) || continue
        row = t + L - l
        _add_lag_weight!(x̄, g.x, a * H[row, k], k, k, j, l, τ)
        H̄[row, k] = muladd(a, _lag_weight(g.x, k, k, j, l, τ), H̄[row, k])
    end
    return nothing
end
# Weights that mix strata: every receiver's pullback, on the calling task,
# as each writes every sender's rows.
function _kernel_back!(
        kbuf, ḡ, g::_LagsOf{_LagPairwise}, p̄, H, H̄, t, τ, L
    )
    for b in axes(H, 2)
        _lags_sender_back!(b, kbuf, ḡ, g, p̄, H, H̄, t, τ, L)
    end
    return nothing
end
function _kernels_back!(
        accs, kbuf, kernel::_LagsOf{_LagPairwise}, p̄, H, H̄, t, τ, L
    )
    _kernel_back!(kbuf, _own(first(accs).ḡ), kernel, p̄, H, H̄, t, τ, L)
    return nothing
end
# Sender `b`'s rows and weights, from every receiver; on device arrays one
# sender per kernel index (`_device_pairwise_back!`).
function _lags_sender_back!(b, kbuf, ḡ, g, p̄, H, H̄, t, τ, L)
    x̄ = _lags_mirror(ḡ)
    for a in eachindex(p̄)
        pa = @inbounds p̄[a]
        @inbounds for j in eachindex(g.lags)
            l = g.lags[j]
            _reads_lag(g.x, τ, l) || continue
            row = t + L - l
            _add_lag_weight!(x̄, g.x, pa * H[row, b], a, b, j, l, τ)
            H̄[row, b] = muladd(pa, _lag_weight(g.x, a, b, j, l, τ), H̄[row, b])
        end
    end
    return nothing
end
function _pairwise_sender_back!(
        b, kbuf, ḡ, g::_LagsOf{_LagPairwise}, p̄, H, H̄, t, τ, L
    )
    return _lags_sender_back!(b, kbuf, ḡ, g, p̄, H, H̄, t, τ, L)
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

# Shared weights sum the strata's rows, per-stratum weights take their own and
# gathered ones add each stratum's into the row it reads.
function _kernel_finish!(ḡ, kbuf::AbstractMatrix, g::_FixedLags)
    x̄ = _fixed_mirror(_lags_mirror(ḡ), g.x)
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
function _add_lag_cotangent!(X̄, kbuf, x::Gather)
    _add_rows!(X̄, kbuf, x.rows)
    return nothing
end

# Device arrays take the rule for the weights the dense kernels take it for.
const _DeviceLagWeights = Union{
    AbstractVector, PerStratum, Pairwise,
    TimeVarying{<:Any, <:Union{AbstractMatrix, PerStratum, Pairwise}},
}
function _device_ready(r::Recurrence{<:_LagsOf{_DeviceLagWeights}})
    return _device_coupling(r.coupling) && _device_modifiers(r.modifiers)
end

# == In a Convolution ==

# A convolution reads lag 0 too, so its window is one deeper than the largest
# lag. Weights that mix strata have no meaning there, as for the dense
# kernel, and the transform would convolve the dense kernel of every lag.
function _check_conv_kernel(k::Lags, method)
    _reads_strata(k) && throw(
        ArgumentError(
            "a Pairwise kernel is for a Recurrence, not a Convolution; " *
                "got $(_describe(k))"
        )
    )
    method isa FFTMethod && throw(
        ArgumentError(
            "FFTMethod() transforms the dense kernel of every lag up to the " *
                "largest, so a kernel on a few lags would cost what its " *
                "dense kernel costs: give FFTMethod() the dense kernel, " *
                "with zeros between the lags, or run it by Direct()"
        )
    )
    return nothing
end
_conv_kernel(k::Lags) = _rewrapped_depth(k, _conv_depth(k.lags))
# The lags a convolution spans, from lag 0, read from a host copy.
function _conv_depth(lags)
    l = Array(lags)
    return isempty(l) ? 1 : last(l) + 1
end
_rewrapped_depth(k::Lags, depth) = Lags(_Checked(), k.lags, k.x, depth)
function _check_primary_history(k::Lags, history)
    return _check_primary_history(k.x, history)
end
_is_primary(k::Lags) = _is_primary(k.x)
_last_column(k::Lags) = _last_column(k.x)
_first_lag(k::Lags, t) = _first_lag(k.x, t)
_first_lag(x::Gather, t) = _first_lag(x.p, t)

# Output time `t` reads lag `l` from buffer row `m + t - l`; rows before the
# buffer are zero inputs, and a `Primary()` kernel has no column after its
# last, which a transpose reads past.
@inline _conv_reads(c::Lags, t, l, m) = l < m + t && l >= _first_lag(c, t)
function _convolve_body!(k, Y, c::Lags, X, m, start)
    for j in axes(Y, 1)
        t = start + j - 1
        acc = zero(eltype(Y))
        @inbounds for i in eachindex(c.lags)
            l = c.lags[i]
            _conv_reads(c, t, l, m) || continue
            acc = muladd(_lag_weight(c.x, k, k, i, l, t), X[m + t - l, k], acc)
        end
        @inbounds Y[j, k] = acc
    end
    return nothing
end
function _strata_back!(ks, X̄, c̄, c::Lags, X, Ȳ, m, start)
    x̄ = _lags_mirror(c̄)
    for k in ks, j in axes(Ȳ, 1)
        t = start + j - 1
        @inbounds a = Ȳ[j, k]
        @inbounds for i in eachindex(c.lags)
            l = c.lags[i]
            _conv_reads(c, t, l, m) || continue
            r = m + t - l
            _add_lag_weight!(x̄, c.x, a * X[r, k], k, k, i, l, t)
            X̄[r, k] = muladd(_lag_weight(c.x, k, k, i, l, t), a, X̄[r, k])
        end
    end
    return nothing
end
# Fixed weights add one lag at a time over the outputs it reaches, each pass a
# contiguous multiply-add, as the dense kernel's series loop does. The arrays
# are distinct, or in a transpose the same rows of one (`ivdep`).
function _convolve_body!(k, Y, c::_FixedLags, X, m, start)
    T = size(Y, 1)
    @inbounds for j in 1:T
        Y[j, k] = zero(eltype(Y))
    end
    for i in eachindex(c.lags)
        l, w = @inbounds(c.lags[i]), @inbounds(_lag_weight(c, k, i))
        o = m + start - 1 - l
        @inbounds @simd ivdep for j in max(1, 1 - o):T
            Y[j, k] = muladd(w, X[o + j, k], Y[j, k])
        end
    end
    return nothing
end
function _strata_back!(ks, X̄, c̄, c::_FixedLags, X, Ȳ, m, start)
    x̄ = _lags_mirror(c̄)
    T = size(Ȳ, 1)
    for k in ks, i in eachindex(c.lags)
        l, w = @inbounds(c.lags[i]), @inbounds(_lag_weight(c, k, i))
        o = m + start - 1 - l
        acc = zero(eltype(X̄))
        @inbounds @simd ivdep for j in max(1, 1 - o):T
            a = Ȳ[j, k]
            acc = muladd(a, X[o + j, k], acc)
            X̄[o + j, k] = muladd(w, a, X̄[o + j, k])
        end
        _add_lag_weight!(x̄, c.x, acc, k, k, i, l, start)
    end
    return nothing
end

# Each stratum writes only its own rows of per-stratum weights' cotangent.
_conv_slots(c̄, c::Lags) = _conv_lag_slots(c̄, c.x)
_conv_lag_slots(c̄, x) = c̄
function _conv_lag_slots(
        c̄, x::Union{PerStratum, TimeVarying{<:Any, <:PerStratum}}
    )
    return _Owned(c̄)
end
function _conv_lag_slots(c̄, x::TimeVarying{<:Any, <:_Piecewise})
    return x.x.x isa PerStratum ? _Owned(c̄) : c̄
end

# The terms by lag from 0, zero on the lags not read.
@inline function _lag_index(lags, d)
    @inbounds for i in eachindex(lags)
        lags[i] == d && return i
        lags[i] > d && return 0
    end
    return 0
end
Base.@propagate_inbounds function _lagweight(c::Lags, k, d, t)
    i = _lag_index(c.lags, d)
    # Column 1, which every kernel has, gives the weights' type.
    i == 0 && return zero(_lag_weight(c.x, k, k, firstindex(c.lags), 0, 1))
    return _lag_weight(c.x, k, k, i, d, t)
end
Base.@propagate_inbounds function _add_lagweight!(c̄, c::Lags, v, k, d, t)
    i = _lag_index(c.lags, d)
    i == 0 && return nothing
    return _add_lag_weight!(_lags_mirror(c̄), c.x, v, k, k, i, d, t)
end

# Device arrays take the rule for the weights the dense kernels take it for.
const _DeviceConvLagWeights = Union{
    AbstractVector, PerStratum,
    TimeVarying{<:Any, <:Union{AbstractMatrix, PerStratum}},
}
_device_ready(::Convolution{<:_LagsOf{_DeviceConvLagWeights}, Direct}) = true
