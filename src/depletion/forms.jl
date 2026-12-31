# == Hazard ==

@doc raw"""
The supertype of the depletion forms with a heterogeneity exponent ``\alpha``:
`Hazard` and `Floor`.
Each form maps the value asked for, ``v``, and the pool, ``s``, to the value
drawn and the pool left,

```math
(v, s) \mapsto (v', s').
```

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
CR.Hazard() isa CR.ExponentForm

# output

true
```
"""
abstract type ExponentForm end

@doc raw"""
The hazard depletion form: the value is drawn from the pool as a hazard, so
the pool never goes negative.

For one stratum at one step,

```math
\lambda = \frac{v}{N} \Big(\frac{s}{N}\Big)^{\alpha - 1}, \qquad
v' = s\,\big(1 - e^{-\lambda}\big), \qquad
s' = s\, e^{-\lambda},
```

where ``v`` is the value asked for, ``s`` the pool before the step, ``N`` the
population, ``\alpha`` the heterogeneity exponent, ``\lambda`` the hazard,
``v'`` the value drawn and ``s'`` the pool after the step.
With `α > 1`, infections slow sooner as the pool shrinks, as when the most
susceptible are infected first.

The default draw of a [`ComposableRecurrences.Depletion`](@ref).
As the form of a [`ComposableRecurrences.Flow`](@ref) it takes no
exponent.

# Arguments
- `α`: the heterogeneity exponent; `nothing`, the default, or `true` for
  an exponent of exactly one that is not a parameter, so the step skips
  the power and its derivative.
  `false` is a fixed exponent of zero.
  In a `Depletion` any other integer takes the population's float type;
  pass a float to differentiate the exponent.

# Keyword Arguments
- `weights`, `into`, `overflow`: make the form a draw in a
  [`ComposableRecurrences.Depletion`](@ref), whose keyword arguments
  define them.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
v′, s′ = CR.step(CR.Hazard(), (; α = nothing, N = 100.0), 2.0, 80.0)
round(v′; digits = 3), round(s′; digits = 3)

# output

(1.584, 78.416)
```
"""
struct Hazard{A, W, I, O} <: ExponentForm
    "The heterogeneity exponent α, or `nothing` for one."
    α::A
    "As a draw, each pool's weight by name, or `nothing`."
    weights::W
    "As a draw, the pool it fills, or `nothing`."
    into::I
    "As a draw, where what it leaves goes."
    overflow::O
    function Hazard{A, W, I, O}(α, weights, into, overflow) where {A, W, I, O}
        return new{A, W, I, O}(α, weights, into, overflow)
    end
end

@inline function step(::Hazard, θ, v, s)
    x = _hazard(v, s, _some_people(θ.N), _alpha_value(θ.α))
    e, em = _exp_neg(x)
    ok = _has_people(θ.N, s)
    return _or_nan(ok, -s * em), _or_nan(ok, s * e)
end

# Kept beside the local derivative for the empty pool: with an exponent
# above one a dual pass multiplies the zero pool by the infinite slope of
# its power, where this product form stays finite.
@inline function step_pullback(m::Hazard, θ, v, s, ȳ, s̄′)
    x = _hazard(v, s, _some_people(θ.N), _alpha_value(θ.α))
    return _hazard_back(θ, v, s, ȳ, s̄′, x, _exp_neg(x)...)
end
# The value drawn is `-s` times the exponential, so its share of the pool
# gives the exponential back. Past a half, `1 - y / s` loses digits.
@inline function step_pullback(m::Hazard, θ, v, s, ȳ, s̄′, y)
    2 * y < s || return step_pullback(m, θ, v, s, ȳ, s̄′)
    x = _hazard(v, s, _some_people(θ.N), _alpha_value(θ.α))
    em = -y / s
    return _hazard_back(θ, v, s, ȳ, s̄′, x, 1 + em, em)
end
@inline function _hazard_back(θ, v, s, ȳ, s̄′, x, e, em)
    α, N = _alpha_value(θ.α), _some_people(θ.N)
    r = s / N
    h = _share_power(r, α)
    x̄ = s * e * (ȳ - s̄′)
    s̄ = -ȳ * em + s̄′ * e
    α == 1 || (s̄ += e * (ȳ - s̄′) * (α - 1) * x)
    ᾱ = _primal_value(r) <= 0 ? zero(x̄ * x) : _times_log(α, r, x̄ * x)
    ok = _has_people(θ.N, s)
    v̄ = _or_nan(ok, x̄ * h * _inv_people(N))
    N̄ = _or_nan(ok, -x̄ * α * x / N)
    return v̄, _or_nan(ok, s̄), (; α = ᾱ, N = N̄)
end

@implements PieceInterface{(:pullback,)} Hazard [
    Arguments(; piece = Hazard(), role = Step(), args = ([2.0], [80.0], 100.0)),
]

# == Floor ==

@doc raw"""
The floored depletion form: the value is scaled by the share of the pool
left, with a floor.

For one stratum at one step,

```math
f = \max\!\Big(\max\big(\tfrac{s}{N}, 0\big)^{\alpha},\ 10^{-6}\Big),
\qquad v' = f\, v, \qquad s' = s - v',
```

where ``v`` is the value asked for, ``s`` the pool before the step, ``N`` the
population, ``\alpha`` the heterogeneity exponent, ``f`` the scaling, ``v'``
the value drawn and ``s'`` the pool after the step.
The pool can go negative, and then the floor applies.
A population of zero draws nothing.

# Arguments
- `α`: the heterogeneity exponent, as for
  [`ComposableRecurrences.Hazard`](@ref).

# Keyword Arguments
- `weights`, `into`, `overflow`: make the form a draw in a
  [`ComposableRecurrences.Depletion`](@ref), whose keyword arguments
  define them.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
CR.step(CR.Floor(), (; α = nothing, N = 100.0), 2.0, 80.0)

# output

(1.6, 78.4)
```
"""
struct Floor{A, W, I, O} <: ExponentForm
    "The heterogeneity exponent α, or `nothing` for one."
    α::A
    "As a draw, each pool's weight by name, or `nothing`."
    weights::W
    "As a draw, the pool it fills, or `nothing`."
    into::I
    "As a draw, where what it leaves goes."
    overflow::O
    function Floor{A, W, I, O}(α, weights, into, overflow) where {A, W, I, O}
        return new{A, W, I, O}(α, weights, into, overflow)
    end
end

const _DEPLETION_FLOOR = 1.0e-6

@inline function step(::Floor, θ, v, s)
    r = s / _some_people(θ.N)
    p = _floor_power(max(r, zero(r)), _alpha_value(θ.α))
    f = max(p, oftype(p, _DEPLETION_FLOOR))
    y = ifelse(_primal_value(θ.N) <= 0, zero(f), f) * v
    return y, s - y
end

@implements PieceInterface{(:pullback,)} Floor [
    Arguments(;
        piece = Floor(1.5), role = Step(), args = ([2.0], [80.0], 100.0)
    ),
]

# == Depletion forms: shared ==

# Where what a draw leaves goes: nowhere (`nothing`, held as `_Drop`), to
# the group's second value (`ToStratum`) or to a queue that joins its value
# at the next step (`ToQueue`).
struct _Drop end

@doc raw"""
    ToStratum()

The `overflow` of a draw in a [`ComposableRecurrences.Depletion`](@ref)
that sends what the draw leaves to a second stratum of its group, which the
step returns beside the first.

For a draw that fills a pool with room ``f_t`` from the value ``d_t``,

```math
y_{1,t} = \min(d_t, f_t), \qquad y_{2,t} = d_t - y_{1,t},
```

where ``y_{1,t}`` is the value of the first stratum and ``y_{2,t}`` that of
the second.

See also [`ComposableRecurrences.ToQueue`](@ref).

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
beds = CR.Depletion(
    2.0, CR.Flow(:O => 0, 0.5; form = CR.Share()),
    CR.Truncate(; into = :O, overflow = CR.ToStratum()); pools = (:O,)
)
r = Recurrence(Float64[]; modifiers = (beds,))
r(; history = zeros(2, 0), add = [3.0 1.0 0.5; 0.0 0.0 0.0])

# output

2×3 Matrix{Float64}:
 2.0  1.0  0.5
 1.0  0.0  0.0
```
"""
struct ToStratum end

@doc raw"""
    ToQueue()

The `overflow` of a draw in a [`ComposableRecurrences.Depletion`](@ref)
that holds what the draw leaves in a queue, which joins the draw's value at
the next step.

For a draw that fills a pool with room ``f_t`` from the value ``d_t``,

```math
y_t = \min(d_t + Q_{t-1}, f_t), \qquad Q_t = d_t + Q_{t-1} - y_t,
```

where ``Q_t`` is the queue, which the state holds after the pools.
One draw at most has a queue.

See also [`ComposableRecurrences.ToStratum`](@ref).

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
beds = CR.Depletion(
    2.0, CR.Flow(:O => 0, 0.5; form = CR.Share()),
    CR.Truncate(; into = :O, overflow = CR.ToQueue()); pools = (:O,)
)
r = Recurrence(Float64[]; modifiers = (beds,))
r(; history = zeros(1, 0), add = [3.0 1.0 0.5])

# output

1×3 Matrix{Float64}:
 2.0  1.0  1.0
```
"""
struct ToQueue end

_overflow(::Nothing) = _Drop()
_overflow(x::Union{ToStratum, ToQueue}) = x
_overflow(x) = _bad_overflow(x)
@noinline function _bad_overflow(x)
    throw(
        ArgumentError(
            "overflow is nothing, ToStratum() or ToQueue(), got " *
                _describe(x)
        )
    )
end
_overflow_value(::_Drop) = nothing
_overflow_value(o) = o

# `true` is the default exponent of one.
for F in (:Hazard, :Floor)
    @eval @inline function $F(
            α = nothing; weights = nothing, into = nothing, overflow = nothing
        )
        return $F(_unit_exponent(α), weights, into, _overflow(overflow))
    end
    @eval function $F(α::A, weights::W, into::I, overflow::O) where {A, W, I, O}
        return $F{A, W, I, O}(_check_exponent(α), weights, into, overflow)
    end
end
_unit_exponent(α) = α
_unit_exponent(α::Bool) = α ? nothing : α
_check_exponent(α::Union{Nothing, Real}) = α
@noinline function _check_exponent(α)
    throw(
        ArgumentError(
            "the heterogeneity exponent is a number or nothing, got " *
                _describe(α)
        )
    )
end

# A built-in form's arguments as a draw, and the form without them, which
# a draw holds; a form of another type is drawn from the first pool alone.
_draw_args(form) = (nothing, nothing, _Drop())
_draw_args(form::ExponentForm) = (form.weights, form.into, form.overflow)
_bare(form) = form
_bare(form::ExponentForm) = _with_exponent(form, form.α)
# The four-argument constructor keeps a `Bool` exponent as it is, where the
# keyword one picks a type from its value.
function _with_exponent(form::ExponentForm, α)
    return typeof(form).name.wrapper(α, nothing, nothing, _Drop())
end

# Printed as written.
function Base.show(io::IO, form::ExponentForm)
    show(io, typeof(form).name.wrapper)
    print(io, "(")
    form.α === nothing || print(io, form.α)
    _show_draw_args(io, form)
    print(io, ")")
    return nothing
end
function _show_draw_args(io, form)
    w, i, o = _draw_args(form)
    args = filter(
        p -> p.second !== nothing,
        (:weights => w, :into => i, :overflow => _overflow_value(o))
    )
    isempty(args) && return nothing
    print(io, "; ", join(("$(k) = $(repr(v))" for (k, v) in args), ", "))
    return nothing
end

# The population: any parameter, read at each step's stratum and time.
@inline _population(N) = _float_param(_check_param(:N, _as_param(N)))

# A form is a pure step whose parameters hold the population as `θ.N`
# beside its own fields.
function _check_form(form::F) where {F}
    _is_form(F) || throw(
        ArgumentError(
            "$(_describe(form)) is not a draw or a Flow: a draw's form " *
                "implements step(form, θ, v, s), with the population in " *
                "θ.N, and the population N comes first"
        )
    )
    return nothing
end
_is_form(x) = _is_form(typeof(x))
function _is_form(::Type{F}) where {F}
    return _hasmethod(step, Tuple{F, Any, Any, Any})
end

# The starting pool is per stratum, not over time.
_check_constant(name, x) = _check_param(name, x)
_check_constant(name, x::TimeVarying) = _not_constant_error(name, x)

# An integer takes the population's float type, so it has a cotangent and a
# Float32 population stays Float32; a dual population gives its primal type,
# avoiding `log(0) * 0 = NaN`. `nothing` and `false` stay fixed.
_exponent_form(form, N) = form
function _exponent_form(form::ExponentForm, N)
    return _with_exponent(form, _exponent(form.α, N))
end
_exponent(α::Integer, N) = convert(float(_primal_type(param_eltype(N))), α)
_exponent(α::Bool, N) = α
_exponent(α, N) = α

# `true` for `nothing`: an exponent of exactly one that the powers below
# branch on, without a cotangent. A float exponent with an `isone` branch
# would still take its `log` term in reverse, so this fixed form is faster.
_alpha_value(::Nothing) = true
_alpha_value(α) = α

# A `Bool` exponent is fixed, so each power is a branch on it with no log term.
_share_power(r, α) = _pool_power(r, α - 1)
_share_power(r, α::Bool) = α ? one(r) : _pool_power(r, -1)
_floor_power(r, α) = _pool_power(r, α)
_floor_power(r, α::Bool) = α ? r : one(r)
_times_log(α, r, c) = c * log(r)
_times_log(::Bool, r, c) = zero(c)

# The pool of a population of zero is empty, so any other divisor gives the
# share left, zero, where `0 / 0` is NaN.
_some_people(N) = ifelse(_primal_value(N) <= 0, one(N), N)
# A step waits on `v` and not on the population, so `v * inv(N)` keeps the
# division out of the wait. The inverse of a subnormal population is held at
# the largest float, where `0 * Inf` is NaN.
@inline function _inv_people(N)
    i = inv(N)
    return min(i, oftype(i, floatmax(_primal_float(i))))
end
# A pool left in a population of zero, or a negative population, has no
# hazard, so the draw is NaN; the result is replaced, not the divisor, so
# the step's arithmetic is the same.
@inline function _has_people(N, s)
    n, z = _primal_value(N), _primal_value(s)
    return (n > 0) | (iszero(n) & (z <= 0))
end
# The hazard's rate, `v / N` scaled by the share power. An exponent of `true`
# scales by one, which dual numbers would still multiply out. The rate is held
# where `exp(-x)` is already zero, so a large one has finite derivatives.
@inline function _hazard(v, s, N, α)
    α === true && return v * _inv_people(N)
    x = v / N * _share_power(s / N, α)
    return min(x, oftype(x, -2 * log(floatmin(_primal_float(x)))))
end

# `expm1` below `1/2` keeps digits `1 - e^{-x}` would lose. A traced number
# would fix the branch when its trace is recorded, or reject it, so takes both.
_exp_neg(x) = (exp(-x), expm1(-x))
_exp_neg(x::AbstractFloat) = _exp_neg_branch(x)
function _exp_neg_branch(x)
    if x < 0.5
        em = expm1(-x)
        return 1 + em, em
    end
    e = exp(-x)
    return e, e - 1
end

# `r^e` for the share `r` of the pool left. An empty pool takes the limit of
# the power with no derivative, as those of `0^e` are not finite, and an
# infinite limit is held at the largest float, so a value of zero draws
# nothing, where `0 * Inf` is NaN. The `max` changes no value: a compiler of
# traced code may move the power into both arms of the `ifelse`, and with it
# still never differentiates `0^e`.
@inline function _pool_power(r, e)
    F, a = _primal_float(r), _primal_value(e)
    empty = _primal_value(r) < floatmin(F)
    p = ifelse(empty, one(r), max(r, floatmin(F)))^e
    limit = ifelse(a < 0, floatmax(F), ifelse(a > 0, zero(F), one(F) + a))
    return ifelse(empty, oftype(p, limit), p)
end

# == Truncate: the exact and the smooth minimum ==

@doc raw"""
The truncated depletion form: the value is drawn in full while the pool
holds it, and the pool is drawn down to zero otherwise.

For one stratum at one step, with ``c = \max(s, 0)``,

```math
v' = \min(v, c), \qquad s' = s - v',
```

where ``v`` is the value asked for, ``s`` the pool before the step, ``v'``
the value drawn and ``s'`` the pool after the step.
The population is not read.
The minimum has a kink at ``v = c`` and the floor one at ``s = 0``; the
derivative takes the active branch.
On a tie it takes the value asked for, or the pool when both are zero.
A NaN pool gives a NaN draw.

`Truncate(κ)` replaces the minimum by a smooth one of softness ``\kappa``:

```math
v' = \Big(v^{-1/\kappa} + c^{-1/\kappa}\Big)^{-\kappa},
```

with ``v \ge 0`` and ``v' = 0`` when ``v`` or ``c`` is zero.
Then ``0 \le v' \le \min(v, c)``, with ``v' = 2^{-\kappa} v`` at
``v = c``, and ``v'`` tends to the minimum as ``\kappa \to 0`` or as ``v``
and ``c`` part.
A non-positive value is drawn as it is, and the floor at ``s = 0`` keeps
its kink.
``\kappa = 0`` is the exact minimum; `Truncate()` is that form with no
softness to differentiate.

# Arguments
- `κ`: the softness, with ``0 \le \kappa < 1``; omitted for the exact
  minimum.

# Keyword Arguments
- `weights`, `into`, `overflow`: make the form a draw in a
  [`ComposableRecurrences.Depletion`](@ref), whose keyword arguments
  define them.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
CR.step(CR.Truncate(), (; N = 100.0), 2.0, 1.5)

# output

(1.5, 0.0)
```
"""
struct Truncate{K, W, I, O}
    "The softness κ, or `nothing` for the exact minimum."
    κ::K
    "As a draw, each pool's weight by name, or `nothing`."
    weights::W
    "As a draw, the pool it fills, or `nothing`."
    into::I
    "As a draw, where what it leaves goes."
    overflow::O
    function Truncate(
            κ::K, weights::W, into::I, overflow::O
        ) where {K, W, I, O}
        _check_softness(κ)
        return new{K, W, I, O}(κ, weights, into, overflow)
    end
end
function Truncate(
        κ = nothing; weights = nothing, into = nothing, overflow = nothing
    )
    return Truncate(κ, weights, into, _overflow(overflow))
end

_check_softness(::Nothing) = nothing
function _check_softness(κ::Real)
    0 <= κ < 1 || throw(ArgumentError("the softness κ is in [0, 1), got $κ"))
    return nothing
end
@noinline function _check_softness(κ)
    msg = "the softness κ is a number or nothing, got $(_describe(κ))"
    throw(ArgumentError(msg))
end

# An extension's `_check_softness` may accept a traced softness that is not a
# `Real` subtype.
const _HardTruncate = Truncate{Nothing}
const _SoftTruncate = Truncate{<:Number}

# Built-in draw forms, known without a run-time method lookup. `ExponentForm`
# and `Truncate` are defined above, so the union lives here.
const _BuiltinForm = Union{ExponentForm, Truncate}
_is_form(::Type{<:_BuiltinForm}) = true
# A form is a draw inside a `Depletion`, not a modifier.
ismodifier(::_BuiltinForm) = false
_draw_args(form::Truncate) = (form.weights, form.into, form.overflow)
_bare(form::Truncate) = Truncate(form.κ)

# Printed as written.
function Base.show(io::IO, form::Truncate)
    show(io, Truncate)
    print(io, "(")
    form.κ === nothing || print(io, form.κ)
    _show_draw_args(io, form)
    print(io, ")")
    return nothing
end

@inline function step(::_HardTruncate, θ, v, s)
    vk, sk = promote(v, s)
    y = _removal(vk, sk)
    return y, sk - y
end

# The softness goes to the smooth minimum in its own type: promoted with the
# value and pool to a dual number first, the step took about 20% longer in
# forward mode.
@inline function step(::_SoftTruncate, θ, v, s)
    vk, sk = promote(v, s)
    T = promote_type(typeof(vk), typeof(θ.κ))
    y = convert(T, _soft_min(θ.κ, vk, _pool_left(sk)))
    return y, sk - y
end

# What the pool holds, `max(s, 0)`, on the arm of the primal value, as in
# `_removal`; a NaN pool stays NaN.
_pool_left(s) = ifelse(_primal_value(s) <= 0, zero(s), s)

# The cotangents of `v` and `s`; neither form reads `N`, and the softness
# takes its own.
@inline function step_pullback(::_HardTruncate, θ, v, s, v̄′, s̄′)
    v̄, s̄ = _removal_pullback(v, s, v̄′ - s̄′)
    return v̄, s̄′ + s̄, (;)
end
@inline function step_pullback(::_SoftTruncate, θ, v, s, v̄′, s̄′)
    ȳ = v̄′ - s̄′
    v̄, c̄, κ̄ = _soft_min_back(θ.κ, v, _pool_left(s), ȳ)
    return v̄, s̄′ + ifelse(s > 0, c̄, zero(ȳ)), (; κ = κ̄)
end

# What a count `a` moves out of a pool holding `s`, and the
# cotangents `(ā, s̄, κ̄)` from that of the move; `κ̄` is the softness's.
_moved(::_HardTruncate, a, s) = _removal(a, s)
_moved(form::_SoftTruncate, a, s) = _soft_min(form.κ, a, _pool_left(s))
function _moved_back(::_HardTruncate, a, s, m̄)
    ā, s̄ = _removal_pullback(a, s, m̄)
    return ā, s̄, zero(m̄)
end
function _moved_back(form::_SoftTruncate, a, s, m̄)
    ā, c̄, κ̄ = _soft_min_back(form.κ, a, _pool_left(s), m̄)
    return ā, ifelse(s > 0, c̄, zero(c̄)), κ̄
end

# Smooth minimum `m g(m / M)` with `g(r) = (1 + r^(1/κ))^(-κ)`. The exact
# minimum is `_removal`, which also returns a NaN.
_soft_min(::Nothing, a, b) = _removal(a, b)
function _soft_min(κ, a, b)
    iszero(_primal_value(κ)) && return _soft_min(nothing, a, b)
    a, b, κ = promote(a, b, κ)
    lo, hi = _takes_first(a, b) ? (a, b) : (b, a)
    _primal_value(lo) > 0 || return lo
    isinf(_primal_value(hi)) && return lo
    r = lo / hi
    return lo * (1 + r^inv(κ))^(-κ)
end
# `a` on a tie, but `b` when both are zero, as in `_takes_pool`.
function _takes_first(a, b)
    a, b = _primal_value(a), _primal_value(b)
    return (a < b) | ((a == b) & (a != 0))
end

# Its pullback: the cotangents of `a`, `b` and `κ` from that of the result.
function _soft_min_back(::Nothing, a, b, ȳ)
    ā, b̄ = _removal_pullback(a, b, ȳ)
    return ā, b̄, zero(ȳ)
end
function _soft_min_back(κ, a, b, ȳ)
    iszero(_primal_value(κ)) && return _soft_min_back(nothing, a, b, ȳ)
    z = zero(ȳ)
    first = _takes_first(a, b)
    lo, hi = first ? (a, b) : (b, a)
    lo > 0 && !isinf(hi) || return first ? (ȳ, z, z) : (z, ȳ, z)
    r = lo / hi
    rp = r^inv(κ)
    g = (1 + rp)^(-κ)
    q = rp / (1 + rp)
    l̄o = ȳ * g * (1 - q)
    h̄i = ȳ * g * q * r
    # At `r = 0` the slope's `q log(r)` tends to zero.
    qlogr = r > 0 ? q * log(r) : zero(r)
    κ̄ = ȳ * lo * g * (qlogr / κ - log1p(rp))
    return first ? (l̄o, h̄i, κ̄) : (h̄i, l̄o, κ̄)
end

@implements PieceInterface{(:pullback,)} Truncate [
    Arguments(;
        piece = Truncate(), role = Step(), args = ([2.0], [1.5], 100.0)
    ),
    # An integer `N`, as a count of a population gives it.
    Arguments(; piece = Truncate(), role = Step(), args = ([2.0], [1.5], 100)),
    Arguments(;
        piece = Truncate(0.1), role = Step(), args = ([2.0], [1.5], 100.0)
    ),
    Arguments(;
        piece = Truncate(0.0), role = Step(), args = ([2.0], [1.5], 100.0)
    ),
]

# The interface check of a built-in depletion form's draw takes any real `N`.
_draws_from(::_BuiltinForm, x) = true
function _pullback_matches(f::_BuiltinForm, ::Step, args::Tuple{Any, Any, Any})
    return _form_pullback_matches(f, args)
end
function _pullback_matches(
        f::_BuiltinForm, ::Step, args::Tuple{Any, Any, AbstractFloat}
    )
    return _form_pullback_matches(f, args)
end
