@doc raw"""
A modifier that maps each stratum's value through a function `f`, with
optional parameters `θ`.

At time ``t``, for each [stratum](@ref PerStratum) ``i``,

```math
v'_i = f(v_i, \theta_{t,i}), \qquad s'_i = s_i,
```

where ``v_i`` is the stratum's value when the modifier is reached (after
the modifiers before it in the tuple), ``v'_i`` its value after, and
``s_i`` the unused state.
``\theta_{t,i}`` is the [parameter](@ref ComposableRecurrences.param)
`θ` read at stratum ``i`` and time ``t``.
A tuple or NamedTuple of these is read entry by entry, so `f` receives a
tuple or NamedTuple of scalars.
Without `θ` the map is ``v'_i = f(v_i)``.

The reverse pass, for output cotangent ``\bar v'_i``, is

```math
\bar v_i = \frac{\partial f}{\partial v}(v_i, \theta_{t,i})\, \bar v'_i,
\qquad
\bar\theta_{t,i} \mathrel{+}=
    \frac{\partial f}{\partial \theta}(v_i, \theta_{t,i})\, \bar v'_i,
```

with the partial derivatives from the map's local rule, a
[`ComposableRecurrences.pullback!`](@ref) method for `f` in the
[`ComposableRecurrences.Local`](@ref) role, when it has one, or else from a
local forward-mode derivative of `f`.
The local rule receives the step's output ``y = f(v, \theta)`` from the
forward pass, so a derivative written in terms of the value need not
recompute it.
Values captured by `f` (a closure, or a callable struct with float fields)
are not in ``\theta``, so the AD backend differentiates the
[`Recurrence`](@ref) holding such a map.

Three maps have their own pullbacks.
`Transform(+, b)` adds ``b_{t,i}`` where it sits in the tuple.
After a [`ComposableRecurrences.Depletion`](@ref), the added values are
neither scaled by nor drawn from the pool.
Alone, `Transform(+, TimeVarying(PerStratum(B)))` gives the values of
passing `B` as `add`.
`Transform(clamp, lo, hi)` bounds each value to
``[\ell_{t,i}, u_{t,i}]``, the parameters `lo` and `hi`, with
``\ell_{t,i} \le u_{t,i}``.
Its pullback sends the cotangent to the active bound, or to ``v_i`` when
neither is.
`Transform(*, γ)` scales each value by ``\gamma_{t,i}``.
First in the modifiers, it scales the `add` values with the kernel's, so
the gain acts on both before an [`ComposableRecurrences.Allocate`](@ref) or
a draw.
A `γ` that is a plain number has no cotangent, so its pullback adds none.

It acts on a [`Recurrence`](@ref) and is a pure
[step](@ref ComposableRecurrences.step), so pointwise.
Its rule takes the map's local rule or the local forward-mode derivative,
or a hand-written pullback for `+`, `clamp` and `*`.

# Arguments
- `f`: the map, called as `f(v)` or `f(v, θ)`.
- `θ`: the parameters, or `nothing`.
- `lo`, `hi`: with `clamp`, the lower and upper bounds, each a parameter.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
# Iterate a probability generating function, q_t = G(q_{t-1}) from q_0 = 0:
# q_t is the probability that a negative binomial branching process has
# died out by generation t.
G(s, θ) = (θ.p / (1 - (1 - θ.p) * s))^θ.r
q = CR.Transform(G, (; r = 0.5, p = 0.4))
y = Recurrence([1.0]; modifiers = (q,))(; history = [0.0], stop = 6)
round.(y; digits = 3)

# output

6-element Vector{Float64}:
 0.632
 0.803
 0.879
 0.92
 0.945
 0.961
```

Each partial derivative of `G` contains `G` itself, so a local rule for it
can read the output:

```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
struct NBPGF end
(::NBPGF)(s, θ) = (θ.p / (1 - (1 - θ.p) * s))^θ.r
function CR.pullback!(grads, ::NBPGF, ::CR.Local, y, s, θ)
    D = 1 - (1 - θ.p) * s
    return y * θ.r * (1 - θ.p) / D,
        (; r = y * log(θ.p / D), p = y * θ.r * (1 - s) / (θ.p * D))
end
q = CR.Transform(NBPGF(), (; r = 0.5, p = 0.4))
y = Recurrence([1.0]; modifiers = (q,))(; history = [0.0], stop = 3)
round.(y; digits = 3)

# output

3-element Vector{Float64}:
 0.632
 0.803
 0.879
```
"""
struct Transform{F, P}
    "The map, called as `f(v)` or `f(v, θ)`."
    f::F
    "The parameters, or `nothing`."
    θ::P
    function Transform{F, P}(f::F, θ::P) where {F, P}
        _check_theta(θ)
        return new{F, P}(f, θ)
    end
end

function Transform(f, θ = nothing)
    p = _as_params(θ)
    return Transform{typeof(f), typeof(p)}(f, p)
end
# The bounds are held as `θ = (lo, hi)`, and passed only as `lo, hi`.
function Transform(::typeof(clamp), lo, hi)
    θ = (_check_param(:lo, _as_param(lo)), _check_param(:hi, _as_param(hi)))
    return Transform{typeof(clamp), typeof(θ)}(clamp, θ)
end
@noinline function Transform(::typeof(clamp), θ = nothing)
    throw(ArgumentError("pass clamp's bounds as Transform(clamp, lo, hi)"))
end
# `Adapt` constructs it from its fields.
ConstructionBase.constructorof(::Type{<:Transform}) = _transform
_transform(f, θ) = Transform{typeof(f), typeof(θ)}(f, θ)

_check_theta(::Nothing) = nothing
function _check_theta(θ::Union{Tuple, NamedTuple})
    foreach(x -> _check_param(:θ, x), θ)
    return nothing
end
_check_theta(θ) = (_check_param(:θ, θ); nothing)

# The gain of `Transform(*, γ)`: one parameter, not a tuple of them.
const _GainParam = Union{Real, PerStratum, TimeVarying}

# == Traits ==

# A pure step, so pointwise; a map that holds floats keeps them out of the
# local derivative's reach, so the rule does not take it (`_step_rule`).
isstateless(::Transform) = true
# `+` without `b`, `clamp` and `*` have their own step pullbacks.
_own_pullback(::Transform) = false
_own_pullback(::Transform{typeof(+), Nothing}) = true
_own_pullback(::Transform{typeof(clamp), <:Tuple{Any, Any}}) = true
_own_pullback(::Transform{typeof(*), <:_GainParam}) = true
# Float arguments shaped as the map's, to ask whether it has a local rule.
_probe(::Nothing) = (0.0,)
_probe(θ::Union{Tuple, NamedTuple}) = (0.0, map(_ -> 0.0, θ))
_probe(θ) = (0.0, 0.0)

_theta_pairs(::Nothing) = ()
_theta_pairs(θ::Union{Tuple, NamedTuple}) = map(x -> :θ => x, Tuple(θ))
_theta_pairs(θ) = (:θ => θ,)

# == Init and Step ==

function forward!(m::Transform, ::Init, s, history)
    return _zero_state!(s, _theta_pairs(m.θ)...)
end
pullback!(grads, ::Transform, ::Init, s, history) = nothing

_call(f, v, ::Nothing) = f(v)
_call(f, v, θ) = f(v, θ)
_call(::typeof(clamp), v, θ::Tuple{Any, Any}) = clamp(v, θ...)

@inline step(m::Transform, θ, v, s) = (_call(m.f, v, θ.θ), s)

# == Step pullbacks ==

# The map's partials scale the cotangent: from its local rule, or one
# forward-mode evaluation of the map.
@inline function step_pullback(m::Transform, θ, v, s, v̄, s̄)
    ∂v, ∂θ = _derivative(m.f, v, θ.θ)
    return v̄ * ∂v, s̄, _theta_grads(∂θ, v̄)
end
@inline _theta_grads(::Nothing, v̄) = (;)
@inline _theta_grads(∂θ::Real, v̄) = (; θ = v̄ * ∂θ)
@inline function _theta_grads(∂θ::Union{Tuple, NamedTuple}, v̄)
    return (; θ = map(@inline(d -> v̄ * d), ∂θ))
end

# Without `b`, `Transform(+)` is the identity.
@inline function step_pullback(
        ::Transform{typeof(+), Nothing}, θ, v, s, v̄, s̄
    )
    return v̄, s̄, (;)
end

# `y = γ v`.
@inline function step_pullback(
        ::Transform{typeof(*), <:_GainParam}, θ, v, s, v̄, s̄
    )
    return v̄ * θ.θ, s̄, (; θ = v̄ * v)
end

# `Transform(clamp, lo, hi)` matches `clamp`'s branches: above `hi`, then
# below `lo`, else `v`.
@inline function step_pullback(
        ::Transform{typeof(clamp), <:Tuple{Any, Any}}, θ, v, s, v̄, s̄
    )
    lo, hi = θ.θ
    z = zero(v̄)
    v > hi && return z, s̄, (; θ = (z, v̄))
    v < lo && return z, s̄, (; θ = (v̄, z))
    return v̄, s̄, (; θ = (z, z))
end

# == Local derivative ==

# `(∂f/∂v, ∂f/∂θ)`: from the map's local rule, or else the local
# forward-mode derivative, one dual per scalar of `(v, θ)`.
@inline function _derivative(f, v, θ)
    xs = _map_args(v, θ)
    _has_local(f, xs) || return _forward_derivative(f, v, θ)
    return _rule_derivative(f, _call(f, v, θ), xs, θ)
end
@inline function _rule_derivative(f, y, xs, θ)
    ∂ = _local_partials(f, y, xs)
    return θ === nothing ? (only(∂), nothing) : ∂
end
_map_args(v, ::Nothing) = (v,)
_map_args(v, θ) = (v, θ)
# Whether a modifier's step pullback reads its output, `grads.out`: a
# `Transform` whose map has a local rule.
_wants_output(m) = false
_wants_output(m::Transform) = !_own_pullback(m) && _has_local(m.f, _probe(m.θ))
# Given the step's output, the local rule is not asked to recompute it.
Base.@propagate_inbounds function _pure_pullback(
        grads::NamedTuple{(:piece, :v, :s, :out)}, m::Transform, v, s, t, k
    )
    θ = _theta(m, k, t)
    ∂v, ∂θ = _rule_derivative(m.f, grads.out, _map_args(v, θ.θ), θ.θ)
    _add_theta!(grads.piece, m, _theta_grads(∂θ, grads.v), k, t)
    return grads.v * ∂v, grads.s
end

# The value of `f(xs...)` with its partial derivatives in each of its
# scalar arguments, from one evaluation.
function _forward_value_and_derivative(f, xs::Tuple{Real, Vararg{Real}})
    y = f(_transform_seeds(promote(xs...))...)
    return _transform_value(y), _transform_partials(y, Val(length(xs)))
end
function _forward_derivative(f, xs::Tuple{Real, Vararg{Real}})
    return last(_forward_value_and_derivative(f, xs))
end
function _forward_derivative(f, v::Real, ::Nothing)
    return only(_forward_derivative(f, (v,))), nothing
end
_forward_derivative(f, v::Real, θ::Real) = _forward_derivative(f, (v, θ))
function _forward_derivative(f, v::Real, θ::Union{Tuple, NamedTuple})
    xs = _transform_seeds(promote(v, values(θ)...))
    y = f(first(xs), _restructure(θ, Base.tail(xs)))
    ∂ = _transform_partials(y, Val(length(xs)))
    return first(∂), _restructure(θ, Base.tail(∂))
end

_restructure(::Tuple, x) = x
_restructure(::NamedTuple{K}, x) where {K} = NamedTuple{K}(x)

@implements PieceInterface{(:pointwise, :nstate, :pullback)} Transform [
    Arguments(;
        piece = Transform(
            (v, θ) -> θ.a * v + θ.b, (; a = PerStratum([0.5, 2.0]), b = 0.1)
        ),
        role = Step(), args = ([2.0, 3.0], [0.0, 0.0], 1)
    ),
    Arguments(;
        piece = Transform(log1p), role = Init(), args = (zeros(2), ones(2, 3))
    ),
    Arguments(;
        piece = Transform(+, TimeVarying(PerStratum([0.5 1.0; 0.2 0.1]))),
        role = Step(), args = ([2.0, 3.0], [0.0, 0.0], 2)
    ),
    Arguments(;
        piece = Transform(+, 0.5), role = Init(), args = (zeros(2), ones(2, 3))
    ),
    Arguments(;
        piece = Transform(clamp, 0.0, 2.5), role = Step(),
        args = ([2.0, 3.0], [0.0, 0.0], 1)
    ),
]
