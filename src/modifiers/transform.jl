@doc raw"""
    Transform(f, θ = nothing; group = 1)
    Transform(clamp, lo, hi)

A modifier that maps each [stratum](@ref PerStratum)'s value through a
function `f`:

```math
v'_i = f(v_i, \theta_{t,i}),
```

where ``v_i`` is stratum ``i``'s value when the modifier is reached,
``v'_i`` its value after and ``\theta_{t,i}`` the
[parameter](@ref ComposableRecurrences.param) `θ` read at stratum ``i`` and
time ``t``.
A tuple or NamedTuple of parameters is read entry by entry, and without `θ`
the map is ``f(v_i)``.
`Transform(+, b)` adds, `Transform(*, γ)` scales and
`Transform(clamp, lo, hi)` bounds; [Order](@ref explanation-modifier-order)
says where each goes.
The next steps read ``v'_i``, so a map of the output alone, such as `exp` of a
random walk on the log scale, is a broadcast over what the call returns.

With `group = n` the map reads and returns the values of ``n`` strata at once,
as a tuple,

```math
(v'_{1,g}, \dots, v'_{n,g}) =
    f\big((v_{1,g}, \dots, v_{n,g}), \theta_{t,g}\big),
```

so that one can be set from another at the same step, such as an observation
drawn from its mean.
With ``G`` groups, value ``i`` of group ``g`` is stratum ``(i - 1) G + g``, and
`PerStratum(θ)` has one value for each group.

The reverse pass takes the map's
[closed-form derivative](@ref extending-map-derivatives) when it has one,
else a local forward-mode derivative of `f`.
Values captured by `f` are not in ``\theta``, so the AD backend
differentiates the [`Recurrence`](@ref) holding such a map.

# Arguments
- `f`: the map, called as `f(v)` or `f(v, θ)`, with `v` a tuple of `n` values
  and a tuple of `n` values returned for `group = n`.
- `θ`: the parameters, or `nothing`.
- `lo`, `hi`: with `clamp`, the lower and upper bounds, each a parameter.

# Keyword Arguments
- `group`: the number of strata the map reads at once.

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
"""
struct Transform{F, P, N}
    "The map, called as `f(v)` or `f(v, θ)`."
    f::F
    "The parameters, or `nothing`."
    θ::P
    function Transform{F, P, N}(f::F, θ::P) where {F, P, N}
        _check_theta(θ)
        return new{F, P, N}(f, θ)
    end
end

function Transform(f, θ = nothing; group::Integer = 1)
    group >= 1 || throw(
        ArgumentError("group is a positive number of strata, got $group")
    )
    return _transform(f, θ, Val(Int(group)))
end
function _transform(f, θ, ::Val{N}) where {N}
    p = _as_params(θ)
    return Transform{typeof(f), typeof(p), N}(f, p)
end
# The bounds are held as `θ = (lo, hi)`, and passed only as `lo, hi`.
function Transform(::typeof(clamp), lo, hi)
    θ = (_check_param(:lo, _as_param(lo)), _check_param(:hi, _as_param(hi)))
    return Transform{typeof(clamp), typeof(θ), 1}(clamp, θ)
end
@noinline function Transform(::typeof(clamp), θ = nothing; kwargs...)
    throw(ArgumentError("pass clamp's bounds as Transform(clamp, lo, hi)"))
end
# `Adapt` constructs it from its fields.
struct _TransformOf{N} end
function (::_TransformOf{N})(f, θ) where {N}
    return Transform{typeof(f), typeof(θ), N}(f, θ)
end
function ConstructionBase.constructorof(
        ::Type{<:Transform{<:Any, <:Any, N}}
    ) where {N}
    return _TransformOf{N}()
end

_check_theta(::Nothing) = nothing
function _check_theta(θ::Union{Tuple, NamedTuple})
    foreach(x -> _check_param(:θ, x), θ)
    return nothing
end
_check_theta(θ) = (_check_param(:θ, θ); nothing)

# == Traits ==

# A pure step, so pointwise; a map that holds floats keeps them out of the
# local derivative's reach, so the rule does not take it (`_step_rule`).
isstateless(::Transform) = true
# The map of one stratum's value, whose derivative is found below; that of a
# group is the derivative of the group's step.
const _PointTransform = Transform{<:Any, <:Any, 1}
blocks(::_PointTransform) = (1, 1)
blocks(::Transform{<:Any, <:Any, N}) where {N} = (N, 0)
# Float arguments shaped as the map's, to ask whether it has a local rule.
_probe(::Nothing) = (0.0,)
_probe(θ::Union{Tuple, NamedTuple}) = (0.0, map(_ -> 0.0, θ))
_probe(θ) = (0.0, 0.0)


# == Step ==

@inline _fast_max(v::T, θ::T) where {T <: Base.IEEEFloat} =
    ifelse(isnan(v) | isnan(θ), oftype(v, NaN), ifelse(v > θ, v, θ))
@inline _fast_max(v::Base.IEEEFloat, θ::Integer) = _fast_max(v, oftype(v, θ))
@inline _fast_max(v::Integer, θ::Base.IEEEFloat) = _fast_max(oftype(θ, v), θ)
@inline _fast_max(v, θ) = max(v, θ)

@inline _fast_min(v::T, θ::T) where {T <: Base.IEEEFloat} =
    ifelse(isnan(v) | isnan(θ), oftype(v, NaN), ifelse(v < θ, v, θ))
@inline _fast_min(v::Base.IEEEFloat, θ::Integer) = _fast_min(v, oftype(v, θ))
@inline _fast_min(v::Integer, θ::Base.IEEEFloat) = _fast_min(oftype(θ, v), θ)
@inline _fast_min(v, θ) = min(v, θ)

@inline _fast_clamp(v, lo, hi) = _fast_min(_fast_max(v, lo), hi)

@inline _call(f, v, ::Nothing) = f(v)
@inline _call(::typeof(max), v, ::Nothing) = max(v)
@inline _call(::typeof(min), v, ::Nothing) = min(v)
@inline _call(f, v, θ) = f(v, θ)
@inline _call(::typeof(max), v, θ) = _fast_max(v, θ)
@inline _call(::typeof(min), v, θ) = _fast_min(v, θ)
@inline _call(::typeof(clamp), v, θ::Tuple{Any, Any}) = _fast_clamp(v, θ...)

@inline step(m::_PointTransform, θ, v, s) = (_call(m.f, v, θ.θ), s)
@inline function step(m::Transform{<:Any, <:Any, N}, θ, v, s) where {N}
    y = θ.θ === nothing ? m.f(v) : m.f(v, θ.θ)
    return _check_group(y, Val(N)), s
end
@inline _check_group(y::NTuple{N, Any}, ::Val{N}) where {N} = y
@noinline function _check_group(y, ::Val{N}) where {N}
    throw(
        ArgumentError(
            "the map of a Transform with group = $N returns a tuple of $N " *
                "values, got $(_describe(y))"
        )
    )
end

# == Step pullbacks ==

# The map's partials scale the cotangent: from its local rule, or one
# forward-mode evaluation of the map.
@inline function step_pullback(m::_PointTransform, θ, v, s, v̄, s̄)
    ∂v, ∂θ = _derivative(m.f, v, θ.θ)
    return v̄ * ∂v, s̄, _theta_grads(∂θ, v̄)
end
@inline _theta_grads(::Nothing, v̄) = (;)
@inline _theta_grads(∂θ::Real, v̄) = (; θ = v̄ * ∂θ)
@inline function _theta_grads(∂θ::Union{Tuple, NamedTuple}, v̄)
    return (; θ = map(@inline(d -> v̄ * d), ∂θ))
end

# == Local derivative ==

# `(∂f/∂v, ∂f/∂θ)`: from the map's local rule, or else the local
# forward-mode derivative, one dual per scalar of `(v, θ)`.
@inline _derivative(::typeof(clamp), v, θ) = _forward_derivative(clamp, v, θ)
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
_wants_output(m::_PointTransform) = _has_local(m.f, _probe(m.θ))
# `clamp` takes its bounds as two arguments, and has no local rule.
_wants_output(::Transform{typeof(clamp), <:Any, 1}) = false
# Given the step's output, the local rule is not asked to recompute it.
Base.@propagate_inbounds function _pure_pullback(
        grads::NamedTuple{(:piece, :v, :s, :out)}, m::_PointTransform,
        v, s, t, k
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
    y = _call(f, first(xs), _restructure(θ, Base.tail(xs)))
    ∂ = _transform_partials(y, Val(length(xs)))
    return first(∂), _restructure(θ, Base.tail(∂))
end

_restructure(::Tuple, x) = x
_restructure(::NamedTuple{K}, x) where {K} = NamedTuple{K}(x)

@implements PieceInterface{(:nstate, :pullback, :step)} Transform [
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
        piece = Transform(
            ((a, b), θ) -> (a, θ * a * b), PerStratum([0.5, 2.0]); group = 2
        ),
        role = Step(), args = ([2.0, 3.0, 1.0, 4.0], Float64[], 1)
    ),
    Arguments(;
        piece = Transform(clamp, 0.0, 2.5), role = Step(),
        args = ([2.0, 3.0], [0.0, 0.0], 1)
    ),
]
