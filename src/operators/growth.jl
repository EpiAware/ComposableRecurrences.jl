# The growth of a recurrence: the rate and profile over strata of the
# exponential history that its step continues.
#
# A step from the history `h[i, l] = v[i] exp(ρ (l - L))` returns
# `exp(ρ) M(ρ) v`, with `M(ρ)` the gain, coupling and kernel discounted at
# rate `ρ`, so the recurrence's own step gives `M(ρ) v` for every kernel and
# coupling form. `_growth_root` finds the root and returns it with no
# derivative (`_fixed`). One Newton step from the root in the callers' number
# types then carries the implicit-function derivative, as Newton's map has
# zero slope at its root. Each solve is a loop of `_iterate_until`, whose
# step and stopping rule choose with `ifelse` and never branch on a value, so
# the same code runs on numbers whose values are not known when it is traced.

@doc raw"""
Return `(; rate, profile)`: the rate per step ``\rho`` and the profile
``v`` over [strata](@ref PerStratum) of the exponential history that the
step of `r` at time `at` continues under `gain`,

```math
\gamma_i \sum_j K_{ij} \sum_{l=1}^{L} k_{l}\, e^{-\rho l}\, v_j = v_i ,
\qquad \sum_i v_i = 1,
```

in the notation of [`Recurrence`](@ref).
A weight on lag 0 (`same_day`) joins the sum over lags.
For a single series this is the Euler–Lotka equation
``\gamma \sum_l k_l e^{-\rho l} = 1`` and `profile` is `true`.
With a coupling that does not mix strata, `I`, a multiple of it or a
`Diagonal`, and a kernel that does not either, `rate` has one value per stratum
and `profile` is `true`.
On ordinary arrays each of those strata is solved as a series, which is faster;
the idea follows Jessica Cox's WrenOpt (JuliaBayes/Wren.jl).
Strata that mix must all reach each other, directly or through others, and it
is an error when they do not: solve each group that does alone.
The modifiers of `r` are not applied.
An input with no rate gives `NaN`.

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
r = Recurrence([0.2, 0.5, 0.3]; coupling = [0.9 0.1; 0.3 0.7])
(; rate, profile) = CR.growth(r, PerStratum([1.8, 0.9]))
h = CR.exponential_history(10 .* profile, rate, 3)
y = r(PerStratum([1.8, 0.9]); history = h, stop = 2)
grows = y[:, 2] ≈ exp(rate) .* y[:, 1]
round(rate; digits = 4), round.(profile; digits = 3), grows

# output

(0.2507, [0.793, 0.207], true)
```
"""
function growth(r::Recurrence, gain = true; at::Integer = 1)
    lin = _growth_core(r)
    _separate(lin.kernel, lin.coupling, gain) &&
        return _growth_separate(lin, gain, Int(at))
    return _growth(_growth_float(lin, gain), lin, gain, Int(at))
end
const _HostPointwise = Union{UniformScaling, Diagonal{<:Number, <:Vector}}
# Strata that do not mix are separate series, and a series sums its lags
# directly, without the arrays of a history.
@doc raw"""
Return whether a call is for strata on host arrays that do not mix, with one
set of weights or one for each stratum, which `growth` solves one by one.
"""
_separate(::PerStratum{<:Matrix}, ::_HostPointwise, gain) = _host_gain(gain)
function _separate(
        ::Vector{<:Number}, ::UniformScaling, ::PerStratum{<:Vector}
    )
    return true
end
function _separate(::Vector{<:Number}, ::Diagonal{<:Number, <:Vector}, gain)
    return _host_gain(gain)
end
# A vector is over time, so one entry is the gain of one stratum.
function _separate(k::PerStratum{<:Matrix}, ::_HostPointwise, gain::Vector)
    return size(k.x, 1) == 1 && length(gain) == 1
end
_separate(kernel, coupling, gain) = false
_host_gain(::Union{Bool, Number, PerStratum{<:Vector}}) = true
_host_gain(gain) = false
_series_kernel(k::Vector, j) = k
_series_kernel(k::PerStratum, j) = k.x[j, :]
_series_gain(g::Union{Bool, Number}, j) = g
_series_gain(g::PerStratum, j) = g.x[j]
_series_gain(g::Vector, j) = only(g)
_series_coupling(C::UniformScaling, j) = C
_series_coupling(C::Diagonal, j) = UniformScaling(C.diag[j])
@doc raw"""
Return `(; rate, profile)` for strata that do not mix, each solved as a
series.
"""
function _growth_separate(lin, gain, at)
    S = _growth_strata(lin, gain)
    _check_kernel_strata(lin.kernel, S)
    _check_coupling(lin.coupling, S)
    rate = map(1:S) do j
        r = Recurrence(
            _Checked(), _series_kernel(lin.kernel, j),
            _series_coupling(lin.coupling, j), (), Val(nothing)
        )
        g = _series_gain(gain, j)
        return _growth(_growth_float(r, g), r, g, at).rate
    end
    return (; rate, profile = true)
end
# The number type is an argument so a type of traced numbers can add a method.
@doc raw"""
Return the rate and profile of `growth` for the linear recurrence `lin`.
"""
_growth(::Type, lin, gain, at) = _growth_solve(lin, gain, at)
@doc raw"""
Return the rate and profile: the root found with no derivative, then one
Newton step from it.
"""
function _growth_solve(lin, gain, at)
    mixes, stratified = _mixes(lin), _stratified(lin, gain)
    root = _recomputed(_growth_root, mixes, stratified, lin, gain, at)
    return _growth_step(mixes, stratified, lin, gain, at, root)
end

@doc raw"""
Return the scale ``c`` of the gain at which the recurrence `r` grows at
`rate`, the inverse of [`ComposableRecurrences.growth`](@ref):

```math
c = \frac{1}{\lambda_{\max}\big(M(\rho)\big)},
\qquad M_{ij}(\rho) = K_{ij} \sum_{l=1}^{L} k_{l}\, e^{-\rho l},
```

which for a single series is ``1 / \sum_l k_l e^{-\rho l}``.
With the coupling `I` and a kernel that does not mix strata it has one
value per stratum.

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
    T = _growth_float(lin, rate)
    return _growth_gain_at(T, _mixes(lin), stratified, lin, rate, Int(at))
end
function _growth_gain_at(::Type, mixes, stratified, lin, rate, at)
    return _growth_gain(mixes, stratified, lin, rate, at)
end

# == The linear core ==

@doc raw"""
Return the recurrence with the kernel and coupling of `r` and no modifiers.
"""
_growth_core(r::Recurrence{<:Any, <:Any, Tuple{}}) = r
function _growth_core(r::Recurrence)
    return Recurrence(r.kernel, r.coupling, (), Val(nothing))
end

@doc raw"""
Return whether strata mix, as a `Val` read from the types.
"""
_mixes(r::Recurrence) = _mixes(r.kernel, r.coupling)
_mixes(kernel, coupling) = Val(true)
_mixes(kernel, ::_PointwiseCoupling) = Val(false)
function _mixes(::Union{_PairwiseKernel, _Routes}, ::_PointwiseCoupling)
    return Val(true)
end

@doc raw"""
Return whether the gain, kernel or coupling has a row per stratum, as a `Val`
read from the types.
"""
function _stratified(r::Recurrence, gain)
    return _either(
        _either(_has_strata(_strata_kernel(r.kernel)), _has_strata(gain)),
        _has_strata(r.coupling)
    )
end
@doc raw"""
Return whether `x` has a row per stratum, as a `Val` read from its type.
"""
_has_strata(x) = Val(false)
_has_strata(::AbstractMatrix) = Val(true)
_has_strata(::Union{PerStratum, Gather}) = Val(true)
_has_strata(x::TimeVarying) = _has_strata(x.x)
# The rows of a time-varying matrix of weights are its lags.
_strata_kernel(k) = k
_strata_kernel(::TimeVarying{<:Any, <:AbstractMatrix}) = nothing
@doc raw"""
Return whether `rate` has one value per stratum, as a `Val`.
"""
_stratified_rate(rate) = Val(false)
_stratified_rate(::AbstractVector) = Val(true)

@doc raw"""
Return the number of strata, from the first of `xs`, the kernel and the
coupling that has a row per stratum.
"""
function _growth_strata(r::Recurrence, xs...)
    # A tuple, not a loop over mixed types, whose reverse pass a
    # backend may fail to compile.
    n = _first_known(
        map(_rows_of, (xs..., _strata_kernel(r.kernel), r.coupling))
    )
    n === nothing || return n
    throw(
        ArgumentError(
            "growth cannot tell the number of strata from the gain, kernel " *
                "or coupling; pass the gain as PerStratum(R)"
        )
    )
end
@doc raw"""
Return the number of strata `x` has rows for, or `nothing` when it has no row
per stratum.
"""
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

# Return the first array backing `x` (extending `_coef_array` to couplings
# and gathers) so growth buffers match the caller's device and host layout.
_array_of(x) = _coef_array(x)
_array_of(x::Pairwise) = _array_of(x.x)
_array_of(x::Gather) = _array_of(x.p)
function _array_of(R::_Routes)
    for C in R.couplings
        a = _array_of(C)
        a === nothing || return a
    end
    return nothing
end
function _growth_exemplar(r::Recurrence, xs...)
    return _first_known(map(_array_of, (xs..., r.kernel, r.coupling)))
end
function _growth_zeros(::Type{T}, like, dims...) where {T}
    return like === nothing ? _zeros(Float64[], T, dims...) : _zeros(
            like, T, dims...
        )
end

@doc raw"""
Return the lag each column of an `L`-step history holds at the step after it.
"""
_history_lags(L) = collect(L:-1:1)

@doc raw"""
Return `M(ρ) v`, `-M'(ρ) v` and a log scale `s` from two steps at time `at`:
one from the history `v exp(ρ (l - L))` and one from that history times its
lags.
The first two are the values times `exp(-s)`.
`s` is zero unless `exp(-ρ l)` could overflow (see `_overflows`).
"""
function _discounted(lin, gain, at, v::Number, ρ, L)
    _scaled(lin, ρ, L) && return _discounted_scaled(lin, gain, at, v, ρ, L)
    h = exponential_history(v, ρ, L)
    e = exp(-ρ)
    m = e * only(lin(gain; history = h, start = at, stop = at))
    d = e * only(
        lin(gain; history = h .* _history_lags(L), start = at, stop = at)
    )
    return m, d, _no_scale(ρ)
end
function _discounted(lin, gain, at, v::AbstractVector, ρ, L)
    _scaled(lin, ρ, L) && return _discounted_scaled(lin, gain, at, v, ρ, L)
    h = exponential_history(v, ρ, L)
    e = exp.(-ρ)
    m = e .* vec(lin(gain; history = h, start = at, stop = at))
    hl = h .* transpose(_like(h, _history_lags(L)))
    d = e .* vec(lin(gain; history = hl, start = at, stop = at))
    return m, d, _no_scale(ρ)
end

# At a very negative rate `exp(-ρ l)` overflows at long lags, and a zero
# weight times it is NaN. The sums are then taken scaled by their largest
# term, `exp(-s)` with `s` its logarithm. Newton works on `log m`, so
# `log m = s + log m'` and `m / d = m' / d'` leave the step as it was. The
# scale is read from values with no derivative, and the sums are not also
# taken unscaled, as a reverse pass through the overflow would be NaN. A
# value that is not known when traced takes the sums as they are.
@doc raw"""
Return whether `exp(-ρ l)` for the lags up to `L` is large enough to
overflow, or to underflow, in a sum, from the value of `ρ` with no
derivative.
"""
function _overflows(ρ::Real, L)
    p = _peak_value(ρ)
    return abs(p) * L > log(floatmax(typeof(p))) / 2
end
_overflows(ρ::AbstractVector{<:Real}, L) = any(r -> _overflows(r, L), ρ)
_overflows(ρ, L) = false
@doc raw"""
Return whether the sums at rate `ρ` are taken scaled: when `exp(-ρ l)` could
overflow, and always on a tape that replays them, where the rate at another
point could need the scale.
"""
_scaled(lin, ρ, L) = _recompute_active(lin.kernel, ρ) || _overflows(ρ, L)
@doc raw"""
Return the log scale of the sums at rate `ρ` from the weights of the kernel
of `lin`, zero where they do not overflow, as a value a tape recomputes.
"""
function _scale_of(lin, ρ, L, at)
    return _fixed(_recomputed(_scale_value, lin.kernel, ρ, L, at))
end
function _scale_value(kernel, ρ, L, at)
    _overflows(ρ, L) || return _no_scale(ρ)
    return _log_scale(kernel, ρ, _no_scale(ρ), at)
end
@doc raw"""
Return the scale of sums taken as they are: zero in the float type of `ρ`,
and `false` for a value that is not known when traced.
"""
_no_scale(ρ::Real) = zero(_primal_value(ρ))
_no_scale(ρ::AbstractVector{<:Real}) = map(_no_scale, ρ)
_no_scale(ρ) = false
@doc raw"""
Return the value of `x` with no derivative, for a number that a tape backend
tracks as well.
"""
_peak_value(x) = _primal_value(x)
@doc raw"""
Return the largest weight at each lag of a kernel, from values with no
derivative, or `nothing` for a kernel read any other way.
`at` picks the time of a time-varying kernel and `j` the stratum, or all
strata when `nothing`.
"""
_lag_peaks(kernel, at, j) = nothing
_lag_peaks(k::AbstractVector{<:Number}, at, j) = map(_peak_value, k)
function _lag_peaks(k::Union{PerStratum, Pairwise}, at, j)
    k.x isa AbstractArray{<:Number} || return nothing
    return _peaks(k.x, ndims(k.x), j)
end
# A gathered kernel has the peaks of the row each stratum reads, so a stratum
# whose weights are many orders below those of the others is scaled by its own.
# With no stratum given the scale is the largest over every row of `p`.
function _lag_peaks(k::Gather, at, j)
    return _lag_peaks(k.p, at, j === nothing ? nothing : k.rows[j])
end
function _lag_peaks(k::Lags, at, j)
    w = _lag_weights(k.x, j)
    w === nothing && return nothing
    peaks = zeros(eltype(w), k.depth)
    for (i, l) in enumerate(k.lags)
        peaks[l] = w[i]
    end
    return peaks
end
_lag_weights(x::AbstractVector{<:Number}, j) = map(_peak_value, x)
function _lag_weights(x::PerStratum{<:AbstractMatrix{<:Number}}, j)
    return _peaks(x.x, 2, j)
end
_lag_weights(x, j) = nothing
function _lag_peaks(k::TimeVarying, at, j)
    A = _weight_array(k.x)
    A === nothing && return nothing
    d = ndims(A)
    d >= 2 || return nothing
    return _peaks(selectdim(A, d, clamp(at, 1, size(A, d))), d - 1, j)
end
function _lag_peaks(R::_Routes, at, j)
    ps = map(k -> _lag_peaks(k, at, j), R.kernels)
    any(isnothing, ps) && return nothing
    L = maximum(length, ps)
    return [maximum(p -> l <= length(p) ? p[l] : zero(p[1]), ps) for l in 1:L]
end
_weight_array(x) = nothing
_weight_array(x::AbstractArray{<:Number}) = x
_weight_array(x::PerStratum{<:AbstractArray{<:Number}}) = x.x
# The largest weight at each lag in dimension `d` of `A`, of stratum `j` in
# dimension one when given.
function _peaks(A, d, j)
    pick = j !== nothing && d > 1 && j <= size(A, 1)
    B = pick ? selectdim(A, 1, j) : A
    e = pick ? d - 1 : d
    values = _peak_value.(B)
    others = Tuple(i for i in 1:ndims(B) if i != e)
    isempty(others) && return values
    # One reduction, not a vector of one maximum a lag, which a traced
    # program takes where a join of that many equal parts is a crash.
    return vec(maximum(values; dims = others))
end
@doc raw"""
Return the logarithm of the largest term of `Σ k_l exp(-ρ l)` from the
weights of a kernel with no derivative, and `s` for a kernel read any other
way, which is not scaled.
A vector `ρ` gives the logarithm for each stratum.
"""
function _log_scale(kernel, ρ::Number, s, at)
    return _scale_from(_lag_peaks(kernel, at, nothing), ρ, s)
end
function _log_scale(kernel, ρ::AbstractVector, s, at)
    # A comprehension, not `map`, which hands a traced program indices it
    # cannot compare.
    return [
        _scale_from(
            _lag_peaks(kernel, at, j), ρ[j], zero(_peak_value(ρ[j]))
        ) for j in eachindex(ρ)
    ]
end
_scale_from(::Nothing, ρ, s) = s
function _scale_from(peaks, ρ, s)
    p = _peak_value(ρ)
    top = oftype(s, -Inf)
    for (l, x) in pairs(peaks)
        lx = log(ifelse(x > 0, x, one(x)))
        top = ifelse(x > 0, max(top, oftype(s, lx - p * l)), top)
    end
    return ifelse(isfinite(top), top, s)
end
@doc raw"""
Return `exp(x)` with `x` held at most at `top`, which `_exp_top` gives, so
that a zero weight times it is zero where `exp(x)` would overflow.
The cut is on the argument, so that a reverse pass never meets an overflow.
A NaN stays NaN.
"""
_capped_exp(x, top) = exp(min(x, top))
@doc raw"""
Return the largest argument of `exp` for sums of `n` terms in the float type
of `s`, that leaves room to weight and add the terms.
"""
function _exp_top(s, n)
    T = _primal_float(s)
    return log(floatmax(T)) - 2 * log(T(n + 1))
end
@doc raw"""
Return the float type of a number or array of numbers, from its value with
no derivative, as a type of traced numbers gives it.
"""
_primal_float(x::Number) = typeof(_peak_value(x))
_primal_float(x::AbstractArray) = _primal_float(first(x))
@doc raw"""
Return the sums of `_discounted` times `exp(-s)` and `s`, from a history
scaled the same way and held below the largest float over the lags.
"""
function _discounted_scaled(lin, gain, at, v::Number, ρ, L)
    s = _scale_of(lin, ρ, L, at)
    h = v .* _capped_exp.(ρ .* _steps_to_last(L) .- s, _exp_top(s, L))
    e = exp(-ρ)
    m = e * only(lin(gain; history = h, start = at, stop = at))
    d = e * only(
        lin(gain; history = h .* _history_lags(L), start = at, stop = at)
    )
    return m, d, s
end

function _discounted_scaled(lin, gain, at, v::AbstractVector, ρ, L)
    s = _scale_of(lin, ρ, L, at)
    ts = transpose(_like(v, _steps_to_last(L)))
    h = v .* _capped_exp.(ρ .* ts .- s, _exp_top(s, L))
    e = exp.(-ρ)
    m = e .* vec(lin(gain; history = h, start = at, stop = at))
    hl = h .* transpose(_like(h, _history_lags(L)))
    d = e .* vec(lin(gain; history = hl, start = at, stop = at))
    return m, d, s
end

# One series with a kernel vector and a number as its gain sums its lags
# directly, without a history.
const _PlainRenewal = Recurrence{
    <:AbstractVector{<:Real}, <:UniformScaling, Tuple{},
}
function _discounted(lin::_PlainRenewal, gain::Real, at, v::Real, ρ, L)
    _scaled(lin, ρ, L) && return _discounted_scaled(lin, gain, at, v, ρ, L)
    m, d = _lag_sums(lin.kernel, ρ, 1)
    c = lin.coupling.λ * gain * v
    return c * m, c * d, _no_scale(ρ)
end
function _discounted_scaled(
        lin::_PlainRenewal, gain::Real, at, v::Real, ρ, L
    )
    s = _scale_of(lin, ρ, L, at)
    m, d = _lag_sums(lin.kernel, ρ, 1, s)
    c = lin.coupling.λ * gain * v
    return c * m, c * d, s
end

@doc raw"""
Return where Newton starts: the first step from zero, which for one series
with a kernel vector is `log(γ Σ g) / l̄` and needs no exponential.
"""
function _growth_start(lin, gain, at, v, L)
    # `zero(v)` of an array tracked on a tape starts a tape of its own.
    return zero.(v)
end
function _growth_start(lin::_PlainRenewal, gain::Real, at, v::Real, L)
    G = M = zero(float(eltype(lin.kernel)))
    for (l, w) in pairs(lin.kernel)
        G += w
        M += l * w
    end
    c = lin.coupling.λ * gain * G
    return _solvable((c, M)) ? oftype(v, log(c) * G / M) : zero(v)
end

@doc raw"""
Return the float type of the parameters of the kernel, coupling and `xs`.
"""
function _growth_float(lin, xs...)
    return float(param_eltype((lin.kernel, lin.coupling, xs...)))
end

# Anything else gives NaN, not an error, so a sampler rejects the draw.
@doc raw"""
Return whether `x`, or every entry of it, is positive and finite, the values
for which a rate exists.
"""
_solvable(x::Number) = (p = _primal_value(x); (p > 0) & isfinite(p))
_solvable(m) = all(_solvable, m)
@doc raw"""
Return a NaN of the float type of the value of `x`, or an array of them.
"""
_nan_like(x::Number) = oftype(float(_primal_value(x)), NaN)
_nan_like(x::AbstractArray) = map(_nan_like, x)

@doc raw"""
Return the value of `x` with no derivative.
"""
_fixed(x::Number) = _primal_value(x)
_fixed(x::AbstractArray) = map(_primal_value, x)

const _GROWTH_STEPS = 100
const _POWER_STEPS = 60

# `x` is a tuple whose types `step` keeps. `step` and `done` are functions
# of their arguments alone, not closures, which reverse-mode AD
# differentiates more slowly.
@doc raw"""
Apply `x ← step(x, args...)` until `done(x, args...)`, at most `n` times, and
return `x` and whether it was done.
"""
function _iterate_until(
        step::F, done::D, x::Tuple, n::Integer, args::Vararg{Any, N}
    ) where {F, D, N}
    for _ in 1:n
        x = step(x, args...)
        done(x, args...) && return x, true
    end
    return x, false
end

# Newton converges quadratically and a Newton step follows the root, so
# the root is found to the square root of the float's precision.
@doc raw"""
Return the tolerance of the root, the square root of the precision of the
float type of `ρ`.
"""
_growth_tol(ρ) = sqrt(eps(float(_primal_type(eltype(ρ)))))
@doc raw"""
Return whether the Newton step `Δ` from `ρ` is within the tolerance, in every
entry for arrays.
"""
function _settled(Δ::Number, ρ::Number)
    a = abs(_primal_value(ρ))
    return !(abs(_primal_value(Δ)) > _growth_tol(ρ) * max(one(a), a))
end
_settled(Δ, ρ) = mapreduce(_settled, &, Δ, ρ)
# A Newton iterate `(ρ, Δ)` has settled.
_settled((ρ, Δ)::Tuple, args...) = _settled(Δ, ρ)

@doc raw"""
Return the Newton step on `log m(ρ)` from `m` and `d = -m'(ρ)`: NaN where `m`
has no logarithm, which ends the solve as a settled step does.
"""
function _newton_step(m::Real, d::Real)
    _solvable(m) || return oftype(m / d, NaN)
    return _log_step(m, d)
end
@doc raw"""
Return the Newton step from the sums `m` and `d` that carry the scale `s`.
"""
_newton_step(m, d, s) = _newton_step(m, d) + s * (m / d)
@doc raw"""
Return the Newton step `log(m) m / d` without checking that `m` has a
logarithm.
"""
_log_step(m, d) = log(m) * m / d
@doc raw"""
Return the Newton iterate `(ρ + Δ, Δ)` from `ρ`, for one series or per
stratum.
"""
function _newton_iterate(ρ::Number, m, d)
    Δ = _newton_step(m, d)
    return ρ + Δ, Δ
end
function _newton_iterate(ρ, m, d)
    Δ = _newton_step.(m, d)
    return ρ .+ Δ, Δ
end
function _newton_iterate(ρ::Number, m, d, s)
    Δ = _newton_step(m, d, s)
    return ρ + Δ, Δ
end
function _newton_iterate(ρ, m, d, s)
    Δ = _newton_step.(m, d, s)
    return ρ .+ Δ, Δ
end

@doc raw"""
Return the root with no derivative, or NaN when the solve did not settle.
"""
_root(ρ::Number, found) = ifelse(found, _fixed(ρ), _nan_like(ρ))
_root(ρ, found) = ifelse.(found, _fixed(ρ), _nan_like(zero(eltype(ρ))))

# == Strata that do not mix ==

@doc raw"""
Return the profile of strata that do not mix: one for a series, one per
stratum.
"""
_unit(::Val{false}, lin, gain) = one(_growth_float(lin, gain))
function _unit(::Val{true}, lin, gain)
    T = _growth_float(lin, gain)
    S = _growth_strata(lin, gain)
    return one.(_growth_zeros(T, _growth_exemplar(lin, gain), S))
end

# Newton on `log m(ρ)`, convex and falling in `ρ`, so after the first step
# the iterates rise to the root.
@doc raw"""
Return the root rate with no derivative, and for strata that mix also its
profile and the inverse Jacobian there.
"""
function _growth_root(::Val{false}, stratified, lin, gain, at)
    L = _nlags(lin.kernel)
    v = _unit(stratified, lin, gain)
    ρ0 = _growth_start(lin, gain, at, v, L)
    (ρ, _), found = _iterate_until(
        _rate_step, _settled, (ρ0, ρ0), _GROWTH_STEPS, lin, gain, at, v, L
    )
    return _root(ρ, found)
end
@doc raw"""
Return the next Newton iterate of the rate from `x`, for strata that do not
mix.
"""
function _rate_step(x, lin, gain, at, v, L)
    m, d, s = _discounted(lin, gain, at, v, first(x), L)
    return _newton_iterate(first(x), m, d, s)
end

# The first step from a root held fixed has the right first derivative and the
# second the right second one, each step adding an order. Nested dual numbers
# show the order, but a backend run twice over plain numbers does not, so there
# are two steps unless the number type needs more.
@doc raw"""
Return the number of steps from a fixed value that give a number of type `T` the
derivatives it carries.
"""
_derivative_steps(::Type{T}) where {T} = max(2, _dual_levels(T))
# Where `exp(-ρ l)` could overflow, its derivative in a rate that carries one
# would, so a first derivative takes the one step it needs.
@doc raw"""
Return the number of steps from the fixed root `ρ` over `L` lags.
"""
function _derivative_steps(::Type{T}, ρ, L) where {T}
    return _dual_levels(T) < 2 && _overflows(ρ, L) ? 1 : _derivative_steps(T)
end
@doc raw"""
Return `(; rate, profile)` after the Newton steps from the root `ρ` that carry
its derivatives.
"""
function _growth_step(::Val{false}, ::Val{false}, lin, gain, at, ρ)
    L = _nlags(lin.kernel)
    T = _growth_float(lin, gain)
    v = one(T)
    rate = ρ * v
    for _ in 1:_derivative_steps(T, ρ, L)
        m, d, s = _discounted(lin, gain, at, v, rate, L)
        rate += (s + log(m)) * m / d
    end
    return (; rate, profile = true)
end
function _growth_step(::Val{false}, ::Val{true}, lin, gain, at, ρ)
    L = _nlags(lin.kernel)
    T = _growth_float(lin, gain)
    v = one.(_growth_zeros(T, ρ, length(ρ)))
    rate = ρ .* v
    for _ in 1:_derivative_steps(T, ρ, L)
        m, d, s = _discounted(lin, gain, at, v, rate, L)
        rate = rate .+ (s .+ log.(m)) .* m ./ d
    end
    return (; rate, profile = true)
end

@doc raw"""
Return `x` times `exp(-s)`, which is `x` when `s` is zero.
"""
_descaled(x, s) = x * exp(-s)
_descaled(x, ::Bool) = x
@doc raw"""
Return the scale of the gain at which `lin` grows at `rate`, as `growth_gain`
does.
"""
function _growth_gain(::Val{false}, ::Val{false}, lin, rate, at)
    ρ = float(rate) * one(_growth_float(lin))
    m, _, s = _discounted(lin, true, at, one(ρ), ρ, _nlags(lin.kernel))
    return _descaled(inv(m), s)
end
function _growth_gain(::Val{false}, ::Val{true}, lin, rate, at)
    S = rate isa AbstractVector ? length(rate) : _growth_strata(lin)
    T = _growth_float(lin, rate)
    ρ = _growth_zeros(T, _growth_exemplar(lin, rate), S) .+ rate
    m, _, s = _discounted(lin, true, at, one.(ρ), ρ, _nlags(lin.kernel))
    return _descaled.(inv.(m), s)
end

# == Strata that mix ==

# Nothing here or in the power iteration writes into an array, as a
# tracing backend's arrays take no writes.
@doc raw"""
Return the matrix `M(ρ)`, a column per stratum's unit profile.
"""
function _discounted_matrix(lin, gain, at, ρ, L::Integer, S::Integer)
    cols = [_discounted_column(lin, gain, at, ρ, L, S, j) for j in 1:S]
    return reduce(hcat, cols)
end
@doc raw"""
Return column `j` of `M(ρ)`, from a step from stratum `j`'s unit profile.
"""
function _discounted_column(lin, gain, at, ρ, L, S, j)
    T = typeof(ρ)
    v = [i == j ? one(T) : zero(T) for i in 1:S]
    h = exponential_history(v, ρ, L)
    return exp(-ρ) .* vec(lin(gain; history = h, start = at, stop = at))
end
@doc raw"""
Return `-M'(ρ) v`, from a step from the exponential history of `v` times its
lags.
"""
function _lagged(lin, gain, at, v, ρ, L)
    h = exponential_history(v, ρ, L) .* transpose(_history_lags(L))
    return exp(-ρ) .* vec(lin(gain; history = h, start = at, stop = at))
end
@doc raw"""
Return `M(ρ) v`, from a step from the exponential history of `v`.
"""
function _applied(lin, gain, at, v, ρ, L)
    h = exponential_history(v, ρ, L)
    return exp(-ρ) .* vec(lin(gain; history = h, start = at, stop = at))
end

# Where `exp(-ρ l)` could overflow, the matrix and its lagged and applied
# products are taken scaled by `exp(-s)`, with `s` read from the weights of
# the kernel. A scale of `nothing` takes them as they are.
@doc raw"""
Return the log scale of the sums for strata that mix at `ρ`, or `nothing`
when `exp(-ρ l)` cannot overflow.
"""
function _mixed_scale(lin, ρ, L, at)
    _scaled(lin, ρ, L) || return nothing
    return _scale_of(lin, ρ, L, at)
end
@doc raw"""
Return `x` as `M(ρ)`, `M(ρ) v` or `-M'(ρ) v` of the true size from the one
scaled by `exp(-s)`.
"""
_unscale(x, ::Nothing) = x
_unscale(x, s) = x .* exp(s)
@doc raw"""
Return the history of `v` over `L` steps at rate `ρ` times `exp(-s)`, held
below the largest float.
"""
function _growth_history(v, ρ, L, ::Nothing)
    return exponential_history(v, ρ, L)
end
function _growth_history(v::AbstractVector, ρ, L, ::Nothing)
    return exponential_history(v, ρ, L)
end
function _growth_history(v::AbstractVector, ρ, L, s)
    ts = transpose(_like(v, _steps_to_last(L)))
    return v .* _capped_exp.(ρ .* ts .- s, _exp_top(s, L))
end
@doc raw"""
Return `M(ρ)` times `exp(-s)`, a column per stratum's unit profile.
"""
function _matrix_at(lin, gain, at, ρ, L, S, ::Nothing)
    return _discounted_matrix(lin, gain, at, ρ, L, S)
end
function _matrix_at(lin, gain, at, ρ, L, S, s)
    n = _growth_strata(lin, gain)
    T = _primal_float(ρ)
    unit(j) = [ifelse(i == j, one(T), zero(T)) for i in 1:n]
    # The columns are added as outer products, not joined, which a traced
    # program takes without a concatenation of equal parts.
    M = _applied_at(lin, gain, at, unit(1), ρ, L, s) .* transpose(unit(1))
    for j in 2:n
        col = _applied_at(lin, gain, at, unit(j), ρ, L, s)
        M = M .+ col .* transpose(unit(j))
    end
    return M
end
@doc raw"""
Return `-M'(ρ) v` times `exp(-s)`.
"""
function _lagged_at(lin, gain, at, v, ρ, L, ::Nothing)
    return _lagged(lin, gain, at, v, ρ, L)
end
function _lagged_at(lin, gain, at, v, ρ, L, s)
    g = _growth_history(v, ρ, L, s)
    h = g .* transpose(_like(g, _history_lags(L)))
    return exp(-ρ) .* vec(lin(gain; history = h, start = at, stop = at))
end
@doc raw"""
Return `M(ρ) v` times `exp(-s)`.
"""
function _applied_at(lin, gain, at, v, ρ, L, ::Nothing)
    return _applied(lin, gain, at, v, ρ, L)
end
function _applied_at(lin, gain, at, v, ρ, L, s)
    h = _growth_history(v, ρ, L, s)
    return exp(-ρ) .* vec(lin(gain; history = h, start = at, stop = at))
end

# An array kernel with a matrix coupling gives `M(ρ)` entry by entry,
# `γ_i K_ij Σ_l k_{j,l} exp(-ρ l)`, without a step of the recurrence.
const _ArrayKernel = Union{
    AbstractVector{<:Real}, PerStratum{<:AbstractMatrix{<:Real}},
}
const _DenseMixed = Recurrence{
    <:_ArrayKernel, <:AbstractMatrix{<:Real}, Tuple{},
}
# One exponential, then a running product over the lags.
@doc raw"""
Return the sum of stratum `j`'s kernel discounted at `ρ`, and the same
weighted by its lags.
"""
function _lag_sums(k::AbstractVector, ρ, j)
    q = exp(-ρ)
    e = one(q)
    w = d = zero(promote_type(typeof(q), eltype(k)))
    for (l, x) in pairs(k)
        e *= q
        w += x * e
        d += l * x * e
    end
    return w, d
end
# The same scaled by `exp(-s)`, a term at a time so that no power overflows.
function _lag_sums(k::AbstractVector, ρ, j, s)
    top = _exp_top(s, length(k))
    w = d = zero(promote_type(typeof(exp(-ρ - s)), eltype(k)))
    for (l, x) in pairs(k)
        e = _capped_exp(-ρ * l - s, top)
        w += x * e
        d += l * x * e
    end
    return w, d
end
function _lag_sums(k::PerStratum, ρ, j)
    q = exp(-ρ)
    e = one(q)
    w = d = zero(promote_type(typeof(q), eltype(k.x)))
    for l in axes(k.x, 2)
        e *= q
        w += k.x[j, l] * e
        d += l * k.x[j, l] * e
    end
    return w, d
end
# The same scaled by `exp(-s)`.
function _lag_sums(k::PerStratum, ρ, j, s)
    top = _exp_top(s, size(k.x, 2))
    w = d = zero(promote_type(typeof(exp(-ρ - s)), eltype(k.x)))
    for l in axes(k.x, 2)
        e = _capped_exp(-ρ * l - s, top)
        w += k.x[j, l] * e
        d += l * k.x[j, l] * e
    end
    return w, d
end
function _matrix_at(lin::_DenseMixed, gain, at, ρ, L, S, ::Nothing)
    return _discounted_matrix(lin, gain, at, ρ, L, S)
end
function _lagged_at(lin::_DenseMixed, gain, at, v, ρ, L, ::Nothing)
    return _lagged(lin, gain, at, v, ρ, L)
end
function _applied_at(lin::_DenseMixed, gain, at, v, ρ, L, ::Nothing)
    return _applied(lin, gain, at, v, ρ, L)
end
function _matrix_at(lin::_DenseMixed, gain, at, ρ, L, S, s)
    K = lin.coupling
    w = [first(_lag_sums(lin.kernel, ρ, j, s)) for j in 1:S]
    a = [_at(gain, i, at) for i in 1:S]
    # As an outer product, which a traced program takes where a matrix of
    # scalars joined entry by entry is a concatenation of equal parts.
    return (a .* K) .* transpose(w)
end
function _lagged_at(lin::_DenseMixed, gain, at, v, ρ, L, s)
    K = lin.coupling
    d = [last(_lag_sums(lin.kernel, ρ, j, s)) * v[j] for j in eachindex(v)]
    return [_at(gain, i, at) * _row_dot(K, i, d) for i in eachindex(v)]
end
function _applied_at(lin::_DenseMixed, gain, at, v, ρ, L, s)
    K = lin.coupling
    w = [first(_lag_sums(lin.kernel, ρ, j, s)) * v[j] for j in eachindex(v)]
    return [_at(gain, i, at) * _row_dot(K, i, w) for i in eachindex(v)]
end
function _discounted_matrix(
        lin::_DenseMixed, gain, at, ρ, L::Integer, S::Integer
    )
    K = lin.coupling
    w = [first(_lag_sums(lin.kernel, ρ, j)) for j in 1:S]
    return [_at(gain, i, at) * K[i, j] * w[j] for i in 1:S, j in 1:S]
end
function _lagged(lin::_DenseMixed, gain, at, v, ρ, L)
    K = lin.coupling
    d = [last(_lag_sums(lin.kernel, ρ, j)) * v[j] for j in eachindex(v)]
    return [_at(gain, i, at) * _row_dot(K, i, d) for i in eachindex(v)]
end
function _applied(lin::_DenseMixed, gain, at, v, ρ, L)
    K = lin.coupling
    w = [first(_lag_sums(lin.kernel, ρ, j)) * v[j] for j in eachindex(v)]
    return [_at(gain, i, at) * _row_dot(K, i, w) for i in eachindex(v)]
end
@doc raw"""
Return the dot product of row `i` of `K` with `x`.
"""
function _row_dot(K, i, x)
    s = zero(promote_type(eltype(K), eltype(x)))
    for j in eachindex(x)
        s += K[i, j] * x[j]
    end
    return s
end

# `M + I` has the same vectors and converges when `M` cycles; squaring it
# doubles the power each step, so close eigenvalues cost a few more
# products. The iterate is `(B, v, u, c)`: a power of `M + I` over the sum of
# its entries, its row sums, its column sums and how far they moved from the
# power before. Rows of equal sums settle at once, before the columns do.
# A matrix with no positive, finite sum gives NaN, as does one whose
# vector does not settle.
@doc raw"""
Return the largest eigenvalue of a non-negative matrix whose strata all reach
each other, with its right and left vectors, each summing to one.
"""
function _dominant(M, tol = _growth_tol(M))
    (_, v, u, _), found = _iterate_until(
        _power_step, _power_settled, _scaled_power(M + I), _POWER_STEPS, tol
    )
    keep = ifelse(found, one(tol), oftype(tol, NaN))
    return keep * sum(M * v), keep .* v, keep .* u ./ sum(u)
end
@doc raw"""
Return the next power iterate, the square of the power in `x` rescaled.
"""
_power_step(x, tol) = _scaled_power(first(x) * first(x), x[2], x[3])
@doc raw"""
Return whether the row and column sums of the power iterate `x` moved by at
most `tol`.
"""
_power_settled(x, tol) = !(last(x) > tol)
@doc raw"""
Return `B` over the sum of its entries, its row and column sums and their
largest change from `v` and `u`, those of a uniform matrix when left out.
"""
function _scaled_power(B)
    e = _uniform(_growth_tol(B), size(B, 1))
    return _scaled_power(B, e, e)
end
@doc raw"""
Return a vector of `S` entries `1 / S` in the type of `tol`.
"""
_uniform(tol, S) = fill(inv(oftype(tol, S)), S)
function _scaled_power(B, v, u)
    s = sum(B)
    P = B ./ ifelse(_solvable(s), s, oftype(s, NaN))
    w = vec(sum(P; dims = 2))
    z = vec(sum(P; dims = 1))
    return P, w, z, max(_largest_change(w, v), _largest_change(z, u))
end
@doc raw"""
Return the largest change between the values of `v` and `w`, with no
derivative.
"""
function _largest_change(w, v)
    c = zero(float(_primal_value(first(v))))
    for i in eachindex(w, v)
        c = max(c, abs(_primal_value(w[i]) - _primal_value(v[i])))
    end
    return c
end

# Strata that do not all reach each other have a growth rate for each group
# that does, and no single profile. `ρ0` gives the number type: the values of
# a traced number are not known, so it adds a method that checks nothing.
@doc raw"""
Throw an `ArgumentError` unless every stratum of `lin` reaches every other.
"""
function _check_reach(ρ0, lin, at, L, S)
    A = _reach_matrix(lin.kernel, lin.coupling, lin, at, L, S)
    from, to = _reached(A), _reached(transpose(A))
    k = findfirst(i -> !(from[i] && to[i]), 1:S)
    k === nothing || _reach_error(k, from[k])
    return nothing
end
@noinline function _reach_error(k, from)
    a, b = from ? (k, 1) : (1, k)
    throw(
        ArgumentError(
            "growth solves strata that all reach each other for one rate; " *
                "stratum $a does not reach stratum $b; solve each group of " *
                "strata that reach each other alone, or take I or a " *
                "Diagonal coupling when strata do not mix"
        )
    )
end
# The coupling alone says who reaches whom where the kernel does not mix.
_reach_matrix(kernel, C::AbstractMatrix, lin, at, L, S) = C
function _reach_matrix(kernel, C, lin, at, L, S)
    return _discounted_matrix(lin, true, at, zero(_growth_float(lin)), L, S)
end
function _reach_matrix(
        ::Union{_PairwiseKernel, _Routes}, C::AbstractMatrix, lin, at, L, S
    )
    return _discounted_matrix(lin, true, at, zero(_growth_float(lin)), L, S)
end
# The strata that stratum 1 reaches through the entries `A[i, j]`, from `j` to
# `i`, that are not zero.
function _reached(A)
    S = size(A, 1)
    seen, queue = falses(S), [1]
    seen[1] = true
    while !isempty(queue)
        j = pop!(queue)
        for i in 1:S
            (seen[i] || _primal_value(A[i, j]) == 0) && continue
            seen[i] = true
            push!(queue, i)
        end
    end
    return seen
end

# Newton on `log λ(ρ)`, convex and falling in `ρ` for a non-negative
# matrix, with `λ'(ρ) = -uᵀ D v / uᵀ v` and `D v = -M'(ρ) v`. It returns the
# root, its profile and the inverse of the Jacobian of
# `F(v, ρ) = (M(ρ) v - v, Σ v - 1)` there, `[M - I, M' v; 1ᵀ, 0]`.
function _growth_root(::Val{true}, stratified, lin, gain, at)
    L = _nlags(lin.kernel)
    S = _growth_strata(lin, gain)
    ρ0 = zero(_growth_float(lin, gain))
    _check_reach(ρ0, lin, at, L, S)
    (ρ, _), found = _iterate_until(
        _eigen_step, _settled, (ρ0, ρ0), _GROWTH_STEPS, lin, gain, at, L, S
    )
    # One Newton step on `F` takes the pair from the square root of the
    # precision to the precision, and the Jacobian is read there.
    ρ0, v0, Jinv = _eigen_jacobian(lin, gain, at, _root(ρ, found), L, S)
    M0 = _primal_matrix(lin, gain, at, ρ0, L, S)
    Δz = _newton_pair(Jinv, M0 * v0 .- v0)
    ρ1, v1 = ρ0 - Δz[S + 1], v0 .- view(Δz, 1:S)
    return ρ1, v1, last(_eigen_jacobian(lin, gain, at, ρ1, L, S, v1))
end

@doc raw"""
Return the next Newton iterate of the rate on `log λ(ρ)` from `x`, for strata
that mix.
"""
function _eigen_step(x, lin, gain, at, L, S)
    s = _mixed_scale(lin, first(x), L, at)
    s === nothing || return _eigen_step_scaled(x, lin, gain, at, L, S, s)
    M = _discounted_matrix(lin, gain, at, first(x), L, S)
    λ, v, u = _dominant(M)
    Dv = _lagged(lin, gain, at, v, first(x), L)
    return _newton_iterate(first(x), λ, dot(u, Dv) / dot(u, v))
end
@doc raw"""
Return the Newton iterate from the matrix scaled by `exp(-s)`, and again by
its largest entry so that adding the identity in the power iteration leaves
the eigenvector as it was.
"""
function _eigen_step_scaled(x, lin, gain, at, L, S, s)
    ρ = first(x)
    M = _matrix_at(lin, gain, at, ρ, L, S, s)
    c = _entry_peak(M)
    λ, v, u = _dominant(M ./ c)
    Dv = _lagged_at(lin, gain, at, v, ρ, L, s) ./ c
    return _newton_iterate(ρ, λ, dot(u, Dv) / dot(u, v), s + log(c))
end
@doc raw"""
Return the largest entry of `M` with no derivative, or one when it has no
positive, finite entry.
"""
function _entry_peak(M)
    c = maximum(_peak_value, M)
    return ifelse((c > 0) & isfinite(c), c, one(c))
end

@doc raw"""
Return `M(ρ)` with no derivative.
"""
function _primal_matrix(lin, gain, at, ρ, L, S)
    s = _mixed_scale(lin, ρ, L, at)
    return _fixed(_unscale(_matrix_at(lin, gain, at, ρ, L, S, s), s))
end
@doc raw"""
Return `ρ`, the profile at `ρ` unless given, and the inverse Jacobian of `F`
there.
"""
function _eigen_jacobian(
        lin, gain, at, ρ, L, S,
        v = _dominant(_primal_matrix(lin, gain, at, ρ, L, S))[2]
    )
    M = _primal_matrix(lin, gain, at, ρ, L, S)
    s = _mixed_scale(lin, ρ, L, at)
    Dv = _fixed(_unscale(_lagged_at(lin, gain, at, v, ρ, L, s), s))
    return ρ, v, _inverse(_bordered(M - I, .-Dv))
end
@doc raw"""
Return the matrix `[A b; 1ᵀ 0]`.
"""
function _bordered(A, b)
    # Filled block by block in an array like `A`, so that it takes the
    # number type of the entries, tracked or not. The last row is a view
    # with two ranges: a traced array cannot take a row written through a
    # view indexed by an integer.
    S = length(b)
    T = promote_type(eltype(A), eltype(b))
    J = similar(A, T, S + 1, S + 1)
    view(J, 1:S, 1:S) .= A
    view(J, 1:S, S + 1) .= b
    view(J, (S + 1):(S + 1), 1:S) .= one(T)
    view(J, (S + 1):(S + 1), (S + 1):(S + 1)) .= zero(T)
    return J
end

# The profile sums to one, so the last entry of `F` is zero and the last
# column of `J⁻¹` is not read.
@doc raw"""
Return the Newton step `J⁻¹ F` on `F = (r, 0)`.
"""
_newton_pair(Jinv, r) = view(Jinv, :, eachindex(r)) * r

@doc raw"""
Return the inverse of `J`, or NaN entries when `J` is not finite, where a
factorisation would throw.
"""
_inverse(J) = all(isfinite, J) ? inv(J) : fill(oftype(first(J), NaN), size(J))
_inverse(J::SparseMatrixCSC) = _inverse(Matrix(J))
# Strata that do not reach each other can share the largest eigenvalue. It has
# no derivative then, so its vectors are left as they are.
@doc raw"""
Return the inverse of `J`, or zeros when it has none.
"""
function _inverse_or_zero(J)
    F = lu(J; check = false)
    return all(isfinite, J) && issuccess(F) ? inv(F) : zero(J)
end
_inverse_or_zero(J::SparseMatrixCSC) = _inverse_or_zero(Matrix(J))

# Newton steps on `F` from the root, with the inverse Jacobian held fixed, so
# each adds one order of derivative.
function _growth_step(::Val{true}, stratified, lin, gain, at, (ρ, v, Jinv))
    S = length(v)
    L = _nlags(lin.kernel)
    T = _growth_float(lin, gain)
    rate, profile = ρ * one(T), v .* one(T)
    for _ in 1:_derivative_steps(T, ρ, L)
        s = _mixed_scale(lin, rate, L, at)
        Mv = _unscale(_applied_at(lin, gain, at, profile, rate, L, s), s)
        Δ = _newton_pair(Jinv, Mv .- profile)
        rate -= Δ[S + 1]
        profile = profile .- view(Δ, 1:S)
    end
    return (; rate, profile)
end

function _growth_gain(
        ::Val{true}, stratified, lin, rate::AbstractVector, at
    )
    throw(
        ArgumentError(
            "strata that mix grow at one rate, so growth_gain takes a " *
                "number; got $(length(rate)) rates"
        )
    )
end
function _growth_gain(::Val{true}, stratified, lin, rate, at)
    ρ = float(rate) * one(_growth_float(lin))
    S = _growth_strata(lin)
    L = _nlags(lin.kernel)
    s = _mixed_scale(lin, ρ, L, at)
    M = _matrix_at(lin, true, at, ρ, L, S, s)
    s === nothing && return inv(_largest_eigenvalue(M))
    # The matrix is scaled by its largest entry as well, to keep the power
    # iteration as it was.
    c = _entry_peak(M)
    return _descaled(inv(_largest_eigenvalue(M ./ c)), s + log(c))
end
# `uᵀ M v / uᵀ v` has an error of the product of those of `u` and `v`. From
# vectors held fixed its first derivative is right, and each Newton step of
# `v` on `F(v, λ) = (M v - λ v, Σ v - 1)`, with the inverse Jacobian held
# fixed, adds an order.
@doc raw"""
Return the largest eigenvalue of `M`, with its derivatives.
"""
function _largest_eigenvalue(M)
    v0, u, λ0, Jinv = _recomputed(_eigen_pair, M)
    S, T = length(v0), eltype(M)
    v, λ = v0 .* one(T), λ0 * one(T)
    for _ in 2:_derivative_steps(T)
        Δ = _newton_pair(Jinv, M * v .- λ .* v)
        v = v .- view(Δ, 1:S)
        λ -= Δ[S + 1]
    end
    return dot(u, M * v) / dot(u, v)
end
@doc raw"""
Return the right and left vectors of the largest eigenvalue of `M`, the
eigenvalue and the inverse Jacobian of `F` there, with no derivative.
"""
function _eigen_pair(M)
    P = _fixed(M)
    λ, v, u = _dominant(P, 8 * _growth_tol(P)^2)
    return v, u, λ, _inverse_or_zero(_bordered(P - λ * I, .-v))
end
