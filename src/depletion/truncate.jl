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
v, s = [2.0, 2.0], [80.0, 1.5]
CR.forward!(CR.Truncate(), CR.Step(), v, s, 100.0)
v, s

# output

([2.0, 1.5], [78.0, 0.0])
```

```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
v, s = [2.0], [2.0]
CR.forward!(CR.Truncate(0.1), CR.Step(), v, s, 100.0)
round.(v; digits = 3), round.(s; digits = 3)

# output

([1.866], [0.134])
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

# Built-in draw forms, known without a run-time method lookup. `_ExponentForm`
# comes from `modifiers/builtin.jl`, included before this file; `Truncate` is
# defined above, so the union lives here.
const _BuiltinForm = Union{_ExponentForm, Truncate}
_is_form(::Type{<:_BuiltinForm}) = true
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
# `_removal`.
_pool_left(s) = ifelse(_primal_value(s) > 0, s, zero(s))

# A built-in form's draw on vectors of values and pools, for a population
# `N`: its pure step at each entry.
function forward!(form::_BuiltinForm, ::Step, v, s, N)
    for k in eachindex(v, s)
        v[k], s[k] = _draw(form, v[k], s[k], N)
    end
    return nothing
end

# The draw's pullback on the same vectors, with the cotangent of `N` added
# into `grads.N` at each entry.
function pullback!(grads, form::_BuiltinForm, ::Step, v, s, N)
    for k in eachindex(v, s)
        g = (; piece = grads.piece, v = grads.v[k], s = grads.s[k])
        grads.v[k], grads.s[k], N̄ = _form_pullback(g, form, v[k], s[k], N)
        grads.N[k] += N̄
    end
    return nothing
end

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
# minimum is `_removal`: it takes `a` on a tie and returns a NaN.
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
_takes_first(a, b) = _primal_value(a) <= _primal_value(b)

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
function _pullback_matches(f::_BuiltinForm, ::Step, args::Tuple{Any, Any, Any})
    return _form_pullback_matches(f, args)
end
function _pullback_matches(
        f::_BuiltinForm, ::Step, args::Tuple{Any, Any, AbstractFloat}
    )
    return _form_pullback_matches(f, args)
end
