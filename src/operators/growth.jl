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
With ``M(\rho)`` the matrix on the left, ``\rho`` is the rate at which its
largest eigenvalue is one and ``v`` that eigenvalue's vector.
For a single series it is the root of the Euler–Lotka equation,
``\gamma \sum_l k_l e^{-\rho l} = 1``, and `profile` is `true`.
With the coupling `I` and a kernel that does not mix strata, each stratum
grows at its own rate: `rate` has one value per stratum and `profile` is
`true`.
`ComposableRecurrences.exponential_history(I0 .* profile, rate, L)` is
then a seed that the recurrence continues at that rate and in that shape.

The modifiers of `r` are not applied: the growth is that of its kernel and
coupling.
The coupled case takes a coupling whose strata all reach each other; its
kernel, coupling and gain are non-negative.
A [`TimeVarying`](@ref) gain, kernel or coupling is read as the step at
time `at` reads it, so the result is the growth were that step repeated,
not a rate of the run.

The derivative in the gain, the kernel and the coupling is exact under
every automatic differentiation backend, without a rule.
It runs on the host.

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

([0.785, 0.215], true)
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
`rate`: the reciprocal of the largest eigenvalue of its discounted kernel
and coupling at a gain of one,

```math
c = \frac{1}{\lambda_{\max}\big(M(\rho)\big)},
\qquad M_{ij}(\rho) = K_{ij} \sum_{l=1}^{L} k_{l}\, e^{-\rho l},
```

in the notation of [`ComposableRecurrences.growth`](@ref), whose inverse it
is: `growth(r, c).rate` is `rate`.
For a single series it is ``1 / \sum_l k_l e^{-\rho l}``.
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

(1.2348, true)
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

# The matrix `M(ρ)`, a column per stratum's unit profile.
function _discounted_matrix(lin, gain, at, ρ, L, S)
    T = typeof(ρ)
    M = zeros(T, S, S)
    for j in 1:S
        v = zeros(T, S)
        v[j] = one(T)
        h = exponential_history(v, ρ, L)
        y = lin(gain; history = h, start = at, stop = at)
        M[:, j] .= exp(-ρ) .* vec(y)
    end
    return M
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
    for _ in 1:100_000
        w = M * v .+ v
        s = sum(w)
        p = _primal_value(s)
        p > 0 || isnan(p) || _check_discounted(w)
        w ./= s
        moved = _largest_change(w, v)
        copyto!(v, w)
        moved > tol || break
    end
    return v, sum(M * v)
end
function _largest_change(w, v)
    c = zero(float(_primal_value(first(v))))
    for i in eachindex(w, v)
        c = max(c, abs(_primal_value(w[i]) - _primal_value(v[i])))
    end
    return c
end

# Newton on `log λ(ρ)`, convex and falling in `ρ` for a non-negative
# matrix, with `λ'(ρ) = -uᵀ D v / uᵀ v` and `D v = -M'(ρ) v`.
function _growth_root(::Val{true}, stratified, lin, gain, at)
    L = _nlags(lin.kernel)
    S = _growth_strata(lin, gain)
    ρ = zero(_growth_float(lin, gain))
    for _ in 1:_GROWTH_STEPS
        M = _discounted_matrix(lin, gain, at, ρ, L, S)
        λ, v, u = _dominant(M)
        _check_discounted(λ)
        Dv = _lagged(lin, gain, at, v, ρ, L)
        Δ = log(λ) * λ * _dot(u, v) / _dot(u, Dv)
        ρ += Δ
        _settled(Δ, ρ) || continue
        M = _discounted_matrix(lin, gain, at, ρ, L, S)
        return _primal_value(ρ), map(_primal_value, first(_power(M)))
    end
    return _growth_stalled()
end

# One Newton step on `F(v, ρ) = (M(ρ) v - v, Σ v - 1)` from the root, whose
# Jacobian is `[M - I, M' v; 1ᵀ, 0]`.
function _growth_step(::Val{true}, stratified, lin, gain, at, (ρ0, v))
    L = _nlags(lin.kernel)
    S = length(v)
    ρ = ρ0 * one(_growth_float(lin, gain))
    M = _discounted_matrix(lin, gain, at, ρ, L, S)
    Dv = _lagged(lin, gain, at, v, ρ, L)
    J = zeros(eltype(M), S + 1, S + 1)
    F = zeros(eltype(M), S + 1)
    Mv = M * v
    for i in 1:S
        for j in 1:S
            J[i, j] = M[i, j] - (i == j)
        end
        J[i, S + 1] = -Dv[i]
        J[S + 1, i] = one(eltype(M))
        F[i] = Mv[i] - v[i]
    end
    F[S + 1] = sum(v) - one(eltype(M))
    Δ = _solve!(J, F)
    return (; rate = ρ - Δ[S + 1], profile = v .- view(Δ, 1:S))
end

function _growth_gain(::Val{true}, stratified, lin, rate, at)
    ρ = float(rate) * one(_growth_float(lin))
    S = _growth_strata(lin)
    M = _discounted_matrix(lin, true, at, ρ, _nlags(lin.kernel), S)
    return inv(last(_power(M)))
end

function _dot(a, b)
    s = zero(promote_type(eltype(a), eltype(b)))
    for i in eachindex(a, b)
        s += a[i] * b[i]
    end
    return s
end

# `A \ b` by elimination with row pivoting, overwriting both, in plain
# loops that every backend differentiates.
function _solve!(A::AbstractMatrix, b::AbstractVector)
    n = length(b)
    for k in 1:n
        p = k
        for i in (k + 1):n
            abs(_primal_value(A[i, k])) > abs(_primal_value(A[p, k])) && (p = i)
        end
        if p != k
            for j in 1:n
                A[k, j], A[p, j] = A[p, j], A[k, j]
            end
            b[k], b[p] = b[p], b[k]
        end
        for i in (k + 1):n
            f = A[i, k] / A[k, k]
            for j in k:n
                A[i, j] -= f * A[k, j]
            end
            b[i] -= f * b[k]
        end
    end
    for k in n:-1:1
        s = b[k]
        for j in (k + 1):n
            s -= A[k, j] * b[j]
        end
        b[k] = s / A[k, k]
    end
    return b
end
