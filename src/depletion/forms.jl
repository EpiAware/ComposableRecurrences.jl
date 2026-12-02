# == Hazard ==

@doc raw"""
The supertype of the depletion forms with a heterogeneity exponent ``\alpha``:
`Hazard` and `Floor`.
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
    x = _hazard(v, s, θ.N, _alpha_value(θ.α))
    e, em = _exp_neg(x)
    return -s * em, s * e
end

# Kept beside the local derivative for the empty pool: with an exponent
# above one a dual pass multiplies the zero pool by the infinite slope of
# its power, where this product form stays finite.
@inline function step_pullback(::Hazard, θ, v, s, ȳ, s̄′)
    α, N = _alpha_value(θ.α), θ.N
    r = s / N
    h = _power_m1(r, α)
    x = v / N * h
    e, em = _exp_neg(x)
    x̄ = s * e * (ȳ - s̄′)
    s̄ = -ȳ * em + s̄′ * e
    α == 1 || (s̄ += e * (ȳ - s̄′) * (α - 1) * x)
    ᾱ = _primal_value(r) <= 0 ? zero(x̄ * x) : _times_log(α, r, x̄ * x)
    return x̄ * h / N, s̄, (; α = ᾱ, N = -x̄ * α * x / N)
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
    r = s / θ.N
    p = _floor_power(max(r, zero(r)), _alpha_value(θ.α))
    y = max(p, oftype(r, _DEPLETION_FLOOR)) * v
    return y, s - y
end

@implements PieceInterface{(:pullback,)} Floor [
    Arguments(;
        piece = Floor(1.5), role = Step(), args = ([2.0], [80.0], 100.0)
    ),
]

# == Depletion forms: shared ==

# Where what a draw leaves goes: nowhere, to the group's second value or
# to a queue that joins its value at the next step.
struct _Drop end
struct _ToStratum end
struct _Queue end
@doc raw"""
The overflow marker for an `overflow` keyword argument: `nothing`, `:stratum` or
`:queue`.
"""
_overflow(::Nothing) = _Drop()
function _overflow(x::Symbol)
    x === :stratum && return _ToStratum()
    x === :queue && return _Queue()
    return _bad_overflow(x)
end
_overflow(x) = _bad_overflow(x)
@doc raw"""
Throw an `ArgumentError` for an `overflow` that is not `nothing`, `:queue` or
`:stratum`.
"""
@noinline function _bad_overflow(x)
    throw(
        ArgumentError(
            "overflow is nothing, :queue or :stratum, got " * _describe(x)
        )
    )
end
@doc raw"""
The `overflow` keyword argument an overflow marker stands for.
"""
_overflow_name(::_Drop) = nothing
_overflow_name(::_ToStratum) = :stratum
_overflow_name(::_Queue) = :queue

# `true` is the default exponent of one.
for F in (:Hazard, :Floor)
    @eval function $F(
            α = nothing; weights = nothing, into = nothing, overflow = nothing
        )
        return $F(_unit_exponent(α), weights, into, _overflow(overflow))
    end
    @eval function $F(α::A, weights::W, into::I, overflow::O) where {A, W, I, O}
        return $F{A, W, I, O}(_check_exponent(α), weights, into, overflow)
    end
end
@doc raw"""
The exponent as a form holds it, with `true` taken as `nothing`, the default
exponent of one.
"""
_unit_exponent(α) = α
_unit_exponent(α::Bool) = α ? nothing : α
@doc raw"""
Return the exponent `α` if it is a number or `nothing`, and throw an
`ArgumentError` otherwise.
"""
_check_exponent(α::Union{Nothing, Real}) = α
@noinline function _check_exponent(α)
    throw(
        ArgumentError(
            "the heterogeneity exponent is a number or nothing, got " *
                _describe(α)
        )
    )
end

@doc raw"""
A form's `weights`, `into` and `overflow` as a draw, with none for a form of
another type, which is drawn from the first pool alone.
"""
_draw_args(form) = (nothing, nothing, _Drop())
_draw_args(form::ExponentForm) = (form.weights, form.into, form.overflow)
@doc raw"""
The form without its draw arguments, as a draw holds it.
"""
_bare(form) = form
_bare(form::ExponentForm) = typeof(form).name.wrapper(form.α)

# Printed as written.
function Base.show(io::IO, form::ExponentForm)
    show(io, typeof(form).name.wrapper)
    print(io, "(")
    form.α === nothing || print(io, form.α)
    _show_draw_args(io, form)
    print(io, ")")
    return nothing
end
@doc raw"""
Print the draw arguments a form sets, as keyword arguments.
"""
function _show_draw_args(io, form)
    w, i, o = _draw_args(form)
    args = filter(
        p -> p.second !== nothing,
        (:weights => w, :into => i, :overflow => _overflow_name(o))
    )
    isempty(args) && return nothing
    print(io, "; ", join(("$(k) = $(repr(v))" for (k, v) in args), ", "))
    return nothing
end

@doc raw"""
The population `N` as a float parameter, read at each step's stratum and time.
"""
_population(N) = _float_param(_check_param(:N, _as_param(N)))

@doc raw"""
Throw an `ArgumentError` unless `form` is a pure step whose parameters hold the
population as `θ.N` beside its own fields.
"""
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
@doc raw"""
Whether `x`, or the type `F`, has a `step(form, θ, v, s)` method.
"""
_is_form(x) = _is_form(typeof(x))
function _is_form(::Type{F}) where {F}
    return Core._hasmethod(Tuple{typeof(step), F, Any, Any, Any})
end

@doc raw"""
Check the parameter `x` named `name`, which is per stratum, not over time, and
return it.
"""
_check_constant(name, x) = _check_param(name, x)
_check_constant(name, x::TimeVarying) = _not_constant_error(name, x)

@doc raw"""
The form with its exponent as `_exponent` gives it for the population `N`; a
form of another type is returned as it is.
"""
_exponent_form(form, N) = form
function _exponent_form(form::F, N) where {F <: ExponentForm}
    return typeof(form).name.wrapper(_exponent(form.α, N))
end
# The primal type of a dual population avoids `log(0) * 0 = NaN`.
@doc raw"""
The exponent `α` for the population `N`: an integer takes the population's float
type, or for a dual population its primal type, so it has a cotangent, and
`nothing` and `false` stay fixed.
"""
_exponent(α::Integer, N) = convert(float(_primal_type(param_eltype(N))), α)
_exponent(α::Bool, N) = α
_exponent(α, N) = α

# A float exponent with an `isone` branch would still take its `log` term in
# reverse, so this fixed form is faster.
@doc raw"""
The exponent the powers branch on: `true` for `nothing`, an exponent of exactly
one without a cotangent, and `α` otherwise.
"""
_alpha_value(::Nothing) = true
_alpha_value(α) = α

# A `Bool` exponent is fixed, so each power is a branch on it with no log term.
@doc raw"""
The power `r^(α - 1)` of the pool's share `r`, by `_pool_power` for a non-`Bool`
exponent.
"""
_share_power(r, α) = _pool_power(r, α - 1)
_share_power(r, α::Bool) = _power_m1(r, α)
@doc raw"""
The power `r^(α - 1)` of the share `r`.
"""
_power_m1(r, α) = r^(α - 1)
_power_m1(r, α::Bool) = α ? one(r) : inv(r)
@doc raw"""
The power `r^α` of the share `r`, the floored form's scaling.
"""
_floor_power(r, α) = r^α
_floor_power(r, α::Bool) = α ? r : one(r)
@doc raw"""
The exponent's cotangent term `c * log(r)`, zero for a `Bool` exponent.
"""
_times_log(α, r, c) = c * log(r)
_times_log(::Bool, r, c) = zero(c)
# A `Bool` exponent of `true` scales by one, which dual numbers would still
# multiply out.
@doc raw"""
The hazard's rate, `v / N` scaled by the share power.
"""
@inline _hazard(v, s, N, α) = v / N * _share_power(s / N, α)
@inline _hazard(v, s, N, α::Bool) = α ? v / N : v / N * inv(s / N)

# `expm1` below `1/2` keeps digits `1 - e^{-x}` would lose. A traced number
# would fix the branch when its trace is recorded, or reject it, so takes both.
@doc raw"""
The pair `(e^{-x}, e^{-x} - 1)`.
"""
_exp_neg(x) = (exp(-x), expm1(-x))
_exp_neg(x::AbstractFloat) = _exp_neg_branch(x)
@doc raw"""
The pair `(e^{-x}, e^{-x} - 1)` for a float `x`, from `expm1` below `1/2` and
from `exp` otherwise.
"""
function _exp_neg_branch(x)
    if x < 0.5
        em = expm1(-x)
        return 1 + em, em
    end
    e = exp(-x)
    return e, e - 1
end

# At an empty pool the exponent's tangent is `log(0) * ė`; the pullback zeroes
# its cotangent there, and so does the power. With `e = 0` an empty share is
# swapped for one, which leaves the value unchanged; a NaN share is kept.
@doc raw"""
The power `r^e` of the share `r`, which keeps the exponent's cotangent zero at
an empty pool.
"""
_pool_power(r, e) = ifelse(r <= 0, ifelse(iszero(e), one(r), r), r)^e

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
derivative takes the active branch, and the value asked for on a tie.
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

@doc raw"""
Throw an `ArgumentError` unless the softness `κ` is `nothing` or a number in
`[0, 1)`.
"""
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

@doc raw"""
What the pool holds, `max(s, 0)`, on the arm of the primal value, as in
`_removal`.
"""
_pool_left(s) = ifelse(_primal_value(s) > 0, s, zero(s))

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

@doc raw"""
What a count `a` moves out of a pool holding `s` under a `Truncate` form.
"""
_moved(::_HardTruncate, a, s) = _removal(a, s)
_moved(form::_SoftTruncate, a, s) = _soft_min(form.κ, a, _pool_left(s))
@doc raw"""
The cotangents `(ā, s̄, κ̄)` of `_moved` from that of the move, `m̄`; `κ̄` is
the softness's.
"""
function _moved_back(::_HardTruncate, a, s, m̄)
    ā, s̄ = _removal_pullback(a, s, m̄)
    return ā, s̄, zero(m̄)
end
function _moved_back(form::_SoftTruncate, a, s, m̄)
    ā, c̄, κ̄ = _soft_min_back(form.κ, a, _pool_left(s), m̄)
    return ā, ifelse(s > 0, c̄, zero(c̄)), κ̄
end

# The exact minimum is `_removal`: it takes `a` on a tie and returns a NaN.
@doc raw"""
The smooth minimum of `a` and `b` with softness `κ`, `m g(m / M)` with `m` the
smaller, `M` the larger and `g(r) = (1 + r^(1/κ))^(-κ)`, or the exact minimum
for `nothing`.
"""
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
@doc raw"""
Whether the minimum of `a` and `b` is `a`, by primal value, as on a tie.
"""
_takes_first(a, b) = _primal_value(a) <= _primal_value(b)

@doc raw"""
The cotangents of `a`, `b` and `κ` from that of `_soft_min`'s result, `ȳ`.
"""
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
    κ̄ = ȳ * lo * g * (q * log(r) / κ - log1p(rp))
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
