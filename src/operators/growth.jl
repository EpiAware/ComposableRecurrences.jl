# The growth of a recurrence: the rate and profile over strata of the
# exponential history that its step continues.
#
# A step from the history `h[i, l] = v[i] exp(ρ (l - L))` returns
# `exp(ρ) M(ρ) v`, with `M(ρ)` the gain, coupling and kernel discounted at
# rate `ρ`, so the recurrence's own step gives `M(ρ) v` for every kernel and
# coupling form. `_growth_root` finds the root as primal values, which
# automatic differentiation does not trace. One Newton step from the root in
# the callers' number types then carries the implicit-function derivative, as
# Newton's map has zero slope at its root.

@doc raw"""
Return the growth of the recurrence `r` under `gain`, as `(; rate, profile)`:
the rate per step ``\rho`` and the profile ``v`` over
[strata](@ref PerStratum), summing to one, of the exponential history that
the step at time `at` continues,

```math
\gamma_i \sum_j K_{ij} \sum_{l=1}^{L} k_{l}\, e^{-\rho l}\, v_j = v_i ,
\qquad \sum_i v_i = 1,
```

in the notation of [`Recurrence`](@ref).
For a single series this is the Euler–Lotka equation and `profile` is
`true`.
With the coupling `I` and a kernel that does not mix strata, `rate` has one
value per stratum and `profile` is `true`.
`ComposableRecurrences.exponential_history(I0 .* profile, rate, L)` is the
seed that `r` continues.

The modifiers of `r` are not applied.
Strata that mix must all reach each other, with a non-negative kernel,
coupling and gain.
A [`TimeVarying`](@ref) gain, kernel or coupling is read as the step at
time `at` reads it, so the result is the growth were that step repeated.
The derivative is exact under every automatic differentiation backend,
without a rule, and the call runs on the host.

# Arguments
- `r`: the recurrence.
- `gain`: as in a call of `r`; one when left out.
  `PerStratum(R)` gives one gain per stratum.

# Keyword Arguments
- `at`: the absolute time of the step; `1` by default.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
g = [0.2, 0.5, 0.3]
(; rate) = CR.growth(Recurrence(g), 1.5)
residual = 1.5 * sum(g[l] * exp(-rate * l) for l in 1:3)
round(rate; digits = 4), round(residual; digits = 8)

# output

(0.1977, 1.0)
```

Two strata that mix, seeded in the shape they grow in:

```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
r = Recurrence([0.2, 0.5, 0.3]; coupling = [0.9 0.1; 0.3 0.7])
(; rate, profile) = CR.growth(r, PerStratum([1.8, 0.9]))
h = CR.exponential_history(10 .* profile, rate, 3)
y = r(PerStratum([1.8, 0.9]); history = h, stop = 2)
round.(profile; digits = 3), y[:, 2] ./ y[:, 1] ≈ fill(exp(rate), 2)

# output

([0.793, 0.207], true)
```
"""
function growth(r::Recurrence, gain = true; at::Integer = 1)
    lin = _growth_core(r)
    mixes, stratified = _mixes(lin), _stratified(lin, gain)
    root = _growth_root(mixes, stratified, lin, gain, Int(at))
    return _growth_step(mixes, stratified, lin, gain, Int(at), root)
end

@doc raw"""
Return the scale ``c`` of the gain at which the recurrence `r` grows at
`rate`, the inverse of [`ComposableRecurrences.growth`](@ref):
`growth(r, c).rate` is `rate`.
For a single series it is ``1 / \sum_l k_l e^{-\rho l}``, and for strata
that mix the reciprocal of the largest eigenvalue of the kernel and coupling
discounted at `rate`.
With the coupling `I` and a kernel that does not mix strata it has one
value per stratum, for one rate or one rate per stratum.
It is differentiable by plain automatic differentiation, and runs on the
host.

# Arguments
- `r`: the recurrence; its modifiers are not applied.
- `rate`: the rate per step, or one per stratum when strata do not mix.

# Keyword Arguments
- `at`: the absolute time of the step; `1` by default.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
r = Recurrence([0.2, 0.5, 0.3])
R = CR.growth_gain(r, 0.1)
round(R; digits = 4), CR.growth(r, R).rate ≈ 0.1

# output

(1.2307, true)
```
"""
function growth_gain(r::Recurrence, rate; at::Integer = 1)
    lin = _growth_core(r)
    stratified = _either(_stratified(lin, true), _stratified_rate(rate))
    return _growth_gain(_mixes(lin), stratified, lin, rate, Int(at))
end

# == The linear core ==

# The kernel and coupling of `r` without its modifiers.
_growth_core(r::Recurrence{<:Any, <:Any, Tuple{}}) = r
function _growth_core(r::Recurrence)
    return Recurrence(r.kernel, r.coupling, (), Val(nothing))
end

# Whether strata mix, read from the types.
_mixes(r::Recurrence) = _mixes(r.kernel, r.coupling)
_mixes(kernel, coupling) = Val(true)
_mixes(kernel, ::UniformScaling) = Val(false)
_mixes(::Union{_PairwiseKernel, _Routes}, ::UniformScaling) = Val(true)

# Whether the gain or kernel has a row per stratum, read from the types.
function _stratified(r::Recurrence, gain)
    return _either(_has_strata(r.kernel), _has_strata(gain))
end
_has_strata(x) = Val(false)
_has_strata(::AbstractMatrix) = Val(true)
_has_strata(::Union{PerStratum, Gather}) = Val(true)
_has_strata(x::TimeVarying) = _has_strata(x.x)
_stratified_rate(rate) = Val(false)
_stratified_rate(::AbstractVector) = Val(true)

# The number of strata, from the first part that has a row per stratum.
function _growth_strata(r::Recurrence, xs...)
    for x in (xs..., r.kernel, r.coupling)
        n = _rows_of(x)
        n === nothing || return n
    end
    throw(
        ArgumentError(
            "growth cannot tell the number of strata from the gain, kernel " *
                "or coupling; pass the gain as PerStratum(R)"
        )
    )
end
_rows_of(x) = nothing
_rows_of(x::AbstractMatrix) = size(x, 1)
_rows_of(x::AbstractArray{<:Any, 3}) = size(x, 1)
_rows_of(x::Union{PerStratum, Pairwise}) = size(x.x, 1)
_rows_of(x::Gather) = length(x.rows)
_rows_of(x::TimeVarying) = _rows_of(x.x)
function _rows_of(R::_Routes)
    for C in R.couplings
        n = _rows_of(C)
        n === nothing || return n
    end
    return nothing
end

# The lag each column of an `L`-step history holds at the step after it.
_history_lags(L) = collect(L:-1:1)

# `M(ρ) v` and `-M'(ρ) v` from two steps at time `at`: one from the history
# `v exp(ρ (l - L))` and one from that history times its lags.
function _discounted(lin, gain, at, v::Real, ρ, L)
    h = exponential_history(v, ρ, L)
    e = exp(-ρ)
    m = e * only(lin(gain; history = h, start = at, stop = at))
    d = e * only(
        lin(gain; history = h .* _history_lags(L), start = at, stop = at)
    )
    return m, d
end
function _discounted(lin, gain, at, v::AbstractVector, ρ, L)
    h = exponential_history(v, ρ, L)
    e = exp.(-ρ)
    m = e .* vec(lin(gain; history = h, start = at, stop = at))
    hl = h .* transpose(_history_lags(L))
    d = e .* vec(lin(gain; history = hl, start = at, stop = at))
    return m, d
end

# One series with a kernel vector and a number as its gain sums its lags
# directly, without a history.
const _PlainRenewal = Recurrence{
    <:AbstractVector{<:Real}, <:UniformScaling, Tuple{},
}
function _discounted(lin::_PlainRenewal, gain::Real, at, v::Real, ρ, L)
    T = promote_type(typeof(ρ), eltype(lin.kernel))
    m = d = zero(T)
    for (l, w) in pairs(lin.kernel)
        e = w * exp(-ρ * l)
        m += e
        d += l * e
    end
    c = lin.coupling.λ * gain * v
    return c * m, c * d
end

function _growth_float(lin, xs...)
    return float(param_eltype((lin.kernel, lin.coupling, xs...)))
end

# The values must be positive for a rate to exist; NaN passes, as in the
# value checks, so a sampler's proposal gives NaN rather than an error.
function _check_discounted(m)
    all(x -> (p = _primal_value(x); p > 0 || isnan(p)), m) && return nothing
    throw(
        ArgumentError(
            "growth needs a positive gain and a kernel with a positive " *
                "sum; the discounted step gave $(map(_primal_value, m))"
        )
    )
end

const _GROWTH_STEPS = 100
const _POWER_STEPS = 100_000
_growth_tol(ρ) = 8 * eps(typeof(float(_primal_value(first(ρ)))))
function _settled(Δ, ρ)
    tol = _growth_tol(ρ)
    return all(zip(Δ, ρ)) do (δ, x)
        scale = max(1, abs(_primal_value(x)))
        return !(abs(_primal_value(δ)) > tol * scale)
    end
end
@noinline function _growth_stalled()
    throw(
        ArgumentError("growth did not converge in $(_GROWTH_STEPS) steps")
    )
end

# == Strata that do not mix ==

# Newton on `log m(ρ)`, convex and falling in `ρ`, so after the first step
# the iterates rise to the root.
function _growth_root(::Val{false}, ::Val{false}, lin, gain, at)
    L = _nlags(lin.kernel)
    v = one(_growth_float(lin, gain))
    ρ = zero(v)
    for _ in 1:_GROWTH_STEPS
        m, d = _discounted(lin, gain, at, v, ρ, L)
        _check_discounted(m)
        Δ = log(m) * m / d
        ρ += Δ
        _settled(Δ, ρ) && return _primal_value(ρ)
    end
    return _growth_stalled()
end
function _growth_root(::Val{false}, ::Val{true}, lin, gain, at)
    L = _nlags(lin.kernel)
    S = _growth_strata(lin, gain)
    v = ones(_growth_float(lin, gain), S)
    ρ = zero(v)
    for _ in 1:_GROWTH_STEPS
        m, d = _discounted(lin, gain, at, v, ρ, L)
        _check_discounted(m)
        Δ = log.(m) .* m ./ d
        ρ = ρ .+ Δ
        _settled(Δ, ρ) && return map(_primal_value, ρ)
    end
    return _growth_stalled()
end

# The Newton step from the root `ρ`, which carries the derivative.
function _growth_step(::Val{false}, ::Val{false}, lin, gain, at, ρ)
    L = _nlags(lin.kernel)
    v = one(_growth_float(lin, gain))
    m, d = _discounted(lin, gain, at, v, ρ, L)
    return (; rate = ρ + log(m) * m / d, profile = true)
end
function _growth_step(::Val{false}, ::Val{true}, lin, gain, at, ρ)
    L = _nlags(lin.kernel)
    v = ones(_growth_float(lin, gain), length(ρ))
    m, d = _discounted(lin, gain, at, v, ρ, L)
    return (; rate = ρ .+ log.(m) .* m ./ d, profile = true)
end

function _growth_gain(::Val{false}, ::Val{false}, lin, rate, at)
    ρ = float(rate) * one(_growth_float(lin))
    m, _ = _discounted(lin, true, at, one(ρ), ρ, _nlags(lin.kernel))
    return inv(m)
end
function _growth_gain(::Val{false}, ::Val{true}, lin, rate, at)
    S = rate isa AbstractVector ? length(rate) : _growth_strata(lin)
    ρ = (zeros(_growth_float(lin), S) .+ rate)
    m, _ = _discounted(lin, true, at, one.(ρ), ρ, _nlags(lin.kernel))
    return inv.(m)
end

# == Strata that mix ==

# The matrix `M(ρ)`, a column per stratum's unit profile. Nothing here or in
# the power iteration writes into an array, as a tracing backend's arrays
# take no writes.
function _discounted_matrix(lin, gain, at, ρ, L::Integer, S::Integer)
    cols = [_discounted_column(lin, gain, at, ρ, L, S, j) for j in 1:S]
    return reduce(hcat, cols)
end
function _discounted_column(lin, gain, at, ρ, L, S, j)
    T = typeof(ρ)
    v = [i == j ? one(T) : zero(T) for i in 1:S]
    h = exponential_history(v, ρ, L)
    return exp(-ρ) .* vec(lin(gain; history = h, start = at, stop = at))
end
function _lagged(lin, gain, at, v, ρ, L)
    h = exponential_history(v, ρ, L) .* transpose(_history_lags(L))
    return exp(-ρ) .* vec(lin(gain; history = h, start = at, stop = at))
end

# The largest eigenvalue of a non-negative matrix whose strata all reach
# each other, with its right and left vectors, each summing to one. The
# iteration is on `M + I`, which has the same vectors and converges when
# `M` cycles.
function _dominant(M)
    v, λ = _power(M)
    u, _ = _power(transpose(M))
    return λ, v, u
end
function _power(M)
    S = size(M, 1)
    v = fill(one(eltype(M)) / S, S)
    tol = _growth_tol(v)
    for _ in 1:_POWER_STEPS
        w = M * v .+ v
        s = sum(w)
        p = _primal_value(s)
        p > 0 || isnan(p) || _check_discounted(w)
        w = w ./ s
        moved = _largest_change(w, v)
        v = w
        moved > tol || return v, sum(M * v)
    end
    return _power_stalled()
end
@noinline function _power_stalled()
    throw(
        ArgumentError(
            "growth found no profile in $(_POWER_STEPS) steps: its strata " *
                "must all reach each other"
        )
    )
end
function _largest_change(w, v)
    c = zero(float(_primal_value(first(v))))
    for i in eachindex(w, v)
        c = max(c, abs(_primal_value(w[i]) - _primal_value(v[i])))
    end
    return c
end

# Newton on `log λ(ρ)`, convex and falling in `ρ` for a non-negative
# matrix, with `λ'(ρ) = -uᵀ D v / uᵀ v` and `D v = -M'(ρ) v`. It returns the
# root, its profile and the inverse of the Jacobian of
# `F(v, ρ) = (M(ρ) v - v, Σ v - 1)` there, `[M - I, M' v; 1ᵀ, 0]`.
function _growth_root(::Val{true}, stratified, lin, gain, at)
    L = _nlags(lin.kernel)
    S = _growth_strata(lin, gain)
    ρ = zero(_growth_float(lin, gain))
    for _ in 1:_GROWTH_STEPS
        M = _discounted_matrix(lin, gain, at, ρ, L, S)
        λ, v, u = _dominant(M)
        _check_discounted(λ)
        Dv = _lagged(lin, gain, at, v, ρ, L)
        Δ = log(λ) * λ * dot(u, v) / dot(u, Dv)
        ρ += Δ
        _settled(Δ, ρ) || continue
        M = map(_primal_value, _discounted_matrix(lin, gain, at, ρ, L, S))
        v = first(_power(M))
        Dv = map(_primal_value, _lagged(lin, gain, at, v, ρ, L))
        J = [M - I -Dv; ones(eltype(M), 1, S) 0]
        return _primal_value(ρ), v, _inverse(J)
    end
    return _growth_stalled()
end

# NaN passes, as in the value checks, where a factorisation would throw.
_inverse(J) = all(isfinite, J) ? inv(J) : fill(oftype(first(J), NaN), size(J))

# One Newton step on `F` from the root, with the root and the inverse
# Jacobian held fixed, so only `M(ρ) v` is in the callers' number types.
function _growth_step(::Val{true}, stratified, lin, gain, at, (ρ, v, Jinv))
    S = length(v)
    h = exponential_history(v, ρ, _nlags(lin.kernel))
    Mv = exp(-ρ) .* vec(lin(gain; history = h, start = at, stop = at))
    Δ = Jinv * vcat(Mv .- v, zero(eltype(Mv)))
    return (; rate = ρ - Δ[S + 1], profile = v .- view(Δ, 1:S))
end

function _growth_gain(::Val{true}, stratified, lin, rate, at)
    ρ = float(rate) * one(_growth_float(lin))
    S = _growth_strata(lin)
    M = _discounted_matrix(lin, true, at, ρ, _nlags(lin.kernel), S)
    return inv(last(_power(M)))
end
