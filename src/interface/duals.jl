# Local forward-mode derivatives: one dual-number pass over the float leaves
# of a small nested tuple, and the dual-number methods of the primal helpers.

# The dual number of the local derivatives, and its value.
const Dual = ForwardDiff.Dual
const value = ForwardDiff.value

# == The local tag ==

# The tag of the pure step's local derivative and of a map's.
struct _StepTag end
struct _TransformTag end

# The local derivatives seed each input with a partial of its own.
# `ForwardDiff` breaks a tie between values by the partials, so at a tie a
# seeded step would take the branch its seed points into: `x > 0 ? y / x : 0`
# at `x = 0` would read `x` as positive and divide zero by zero, where the
# step does not. Their dual numbers compare by value only, as plain floats
# do, so each local derivative is that of the branch the step takes.
function _check_jacobian end
const _LocalTag = ForwardDiff.Tag{
    <:Union{_StepTag, _TransformTag, typeof(_check_jacobian)},
}
# `iszero` by value too: `ForwardDiff`'s also reads the partials.
Base.iszero(x::Dual{<:_LocalTag}) = iszero(value(x))
for f in (:<, :<=, :isless, :(==), :isequal)
    @eval begin
        function Base.$f(x::Dual{T}, y::Dual{T}) where {T <: _LocalTag}
            return $f(value(x), value(y))
        end
        Base.$f(x::Dual{<:_LocalTag}, y::Dual{<:_LocalTag}) = _compare($f, x, y)
        Base.$f(x::Dual{<:_LocalTag}, y::Dual) = _compare($f, x, y)
        Base.$f(x::Dual, y::Dual{<:_LocalTag}) = _compare($f, x, y)
    end
    # `Base` compares a `Real` with an `AbstractIrrational` by its own
    # method, so that pair has one here too.
    for R in (ForwardDiff.AMBIGUOUS_TYPES..., AbstractIrrational)
        @eval begin
            Base.$f(x::Dual{<:_LocalTag}, y::$R) = $f(value(x), y)
            Base.$f(x::$R, y::Dual{<:_LocalTag}) = $f(x, value(y))
        end
    end
end
# Dual numbers of two tags: the outer one by its value when it is a local
# derivative's, else as `ForwardDiff` compares it with a plain number.
function _compare(f, x::Dual{Tx}, y::Dual{Ty}) where {Tx, Ty}
    if ForwardDiff.:≺(Ty, Tx)
        Tx <: _LocalTag && return f(value(x), y)
        return invoke(f, Tuple{typeof(x), Real}, x, y)
    end
    Ty <: _LocalTag && return f(x, value(y))
    return invoke(f, Tuple{Real, typeof(y)}, x, y)
end

# == Float leaves ==

# The leaves a local derivative seeds: floats and dual numbers. Integers,
# `Bool`s and anything that is not a number pass through as they are.
const _Seeded = Union{AbstractFloat, Dual}

# The seeded leaves of a nested tuple or NamedTuple, in order.
@inline _flat(x::_Seeded) = (x,)
@inline _flat(x) = ()
@inline _flat(::Tuple{}) = ()
@inline _flat(x::Tuple) = (_flat(first(x))..., _flat(Base.tail(x))...)
@inline _flat(x::NamedTuple) = _flat(values(x))

# `x` with its seeded leaves taken in order from `vs`, and the rest of `vs`.
@inline _unflat(x::_Seeded, vs) = (first(vs), Base.tail(vs))
@inline _unflat(x, vs) = (x, vs)
@inline _unflat(::Tuple{}, vs) = ((), vs)
@inline function _unflat(x::Tuple, vs)
    a, r = _unflat(first(x), vs)
    b, r = _unflat(Base.tail(x), r)
    return (a, b...), r
end
@inline function _unflat(x::NamedTuple{K}, vs) where {K}
    y, r = _unflat(values(x), vs)
    return NamedTuple{K}(y), r
end

# The cotangents `gs` shaped as `x`: a seeded leaf takes the next one, any
# other number a `false`, which adds nothing, and anything else `nothing`.
@inline _shaped(x::_Seeded, gs) = (first(gs), Base.tail(gs))
@inline _shaped(x::Real, gs) = (false, gs)
@inline _shaped(x, gs) = (nothing, gs)
@inline _shaped(::Tuple{}, gs) = ((), gs)
@inline function _shaped(x::Tuple, gs)
    a, r = _shaped(first(x), gs)
    b, r = _shaped(Base.tail(x), r)
    return (a, b...), r
end
@inline function _shaped(x::NamedTuple{K}, gs) where {K}
    y, r = _shaped(values(x), gs)
    return NamedTuple{K}(y), r
end

# == One dual pass ==

# The widest pass: more leaves than this take further passes of this width.
const _DUAL_CHUNK = 24

# Partials with a one at `i`, all zero for `i` outside `1:W`.
@inline function _unit(::Type{T}, i, ::Val{W}) where {T, W}
    return ForwardDiff.Partials(ntuple(j -> T(j == i), Val(W)))
end

# `Σ ȳ ∂y/∂x_j` over the leaves of the output `y`, paired with those of its
# cotangent `ȳ`. A leaf that is not a dual number of the pass is constant.
# A partial that is zero adds nothing, whatever its cotangent: the output
# does not depend on that input, as a pullback written by hand would have
# it. The compiler then drops the terms of partials it knows to be zero,
# which it cannot do for a product with a cotangent that may be `NaN`.
@inline function _contract(y::Dual{G}, ȳ, j, ::Type{G}) where {G}
    p = @inbounds ForwardDiff.partials(y, j)
    return ifelse(iszero(p), zero(ȳ * p), ȳ * p)
end
@inline _contract(y, ȳ, j, ::Type{G}) where {G} = false
@inline _contract(::Tuple{}, ȳ, j, ::Type{G}) where {G} = false
@inline function _contract(y::Tuple, ȳ, j, ::Type{G}) where {G}
    return _contract(first(y), first(ȳ), j, G) +
        _contract(Base.tail(y), Base.tail(ȳ), j, G)
end
# Whether a leaf of the output `y` is a dual number of the pass: an output
# without one is constant in every input.
@inline _has_partials(y::Dual{G}, ::Type{G}) where {G} = true
@inline _has_partials(y, ::Type{G}) where {G} = false
@inline function _has_partials(y::Tuple, ::Type{G}) where {G}
    return any(x -> _has_partials(x, G), y)
end

# The cotangent of `x`, shaped as `x`, of the pure function `f` at `x` for
# the cotangent `ȳ` of its output, which is shaped as the output. `x` and
# `f(x)` are nested tuples of scalars; the float leaves of `x` are seeded in
# one pass, or in passes of `_DUAL_CHUNK` when there are more.
@inline function _dual_back(f::F, x, ȳ) where {F}
    xs = promote(_flat(x)...)
    return first(_shaped(x, _dual_grads(f, x, ȳ, xs)))
end
@inline function _dual_grads(
        f::F, x, ȳ, xs::Tuple{T, Vararg{T, M}}
    ) where {F, T, M}
    N = M + 1
    N <= _DUAL_CHUNK && return _dual_pass(f, x, ȳ, xs, Val(N), 0)
    g = _dual_pass(f, x, ȳ, xs, Val(_DUAL_CHUNK), 0)
    for o in _DUAL_CHUNK:_DUAL_CHUNK:(N - 1)
        h = _dual_pass(f, x, ȳ, xs, Val(_DUAL_CHUNK), o)
        g = _from_pass(g, h, o)
    end
    return g
end
# The cotangents `g` with those after leaf `o` taken from the pass `h`.
@inline function _from_pass(g::NTuple{N, Any}, h::NTuple{N, Any}, o) where {N}
    return ntuple(i -> ifelse(i > o, h[i], g[i]), Val(N))
end
# One pass of width `W` that seeds leaves `o + 1` to `o + W`; the cotangents
# of the other leaves come back zero. The tag reaches the closures as a
# static parameter: a closure that captures a type as a value does not infer
# it on Julia 1.11.
@inline function _dual_pass(
        f::F, x, ȳ, xs::Tuple{T, Vararg{T}}, w::Val, o
    ) where {F, T}
    G = typeof(ForwardDiff.Tag(_StepTag(), T))
    return _dual_pass(G, f, x, ȳ, xs, w, o)
end
@inline function _dual_pass(
        ::Type{G}, f::F, x, ȳ, xs::Tuple{T, Vararg{T, M}}, ::Val{W}, o
    ) where {G, F, T, M, W}
    N = Val(M + 1)
    xd = ntuple(i -> Dual{G}(xs[i], _unit(T, i - o, Val(W))), N)
    y = f(first(_unflat(x, xd)))
    z = zero(T) * zero(_cotangent_type(ȳ))
    return ntuple(N) do i
        j = i - o
        (1 <= j <= W) ? z + _contract(y, ȳ, j, G) : z
    end
end
# The number type of a cotangent's leaves.
_cotangent_type(ȳ::Real) = typeof(ȳ)
_cotangent_type(ȳ) = Bool
_cotangent_type(::Tuple{}) = Bool
function _cotangent_type(ȳ::Tuple)
    return promote_type(
        _cotangent_type(first(ȳ)), _cotangent_type(Base.tail(ȳ))
    )
end

# == A map's local derivative ==

# A map's seeds: a `ForwardDiff.Tag` orders this dual against any outer one,
# so the derivative also runs on dual inputs. The tag reaches the seeds as a
# static parameter: a closure that captures a type as a value does not infer
# it on Julia 1.11.
function _transform_seeds(xs::Tuple{T, Vararg{T}}) where {T}
    return _transform_seeds(typeof(ForwardDiff.Tag(_TransformTag(), T)), xs)
end
function _transform_seeds(::Type{G}, xs::Tuple{T, Vararg{T, M}}) where {G, T, M}
    N = Val(M + 1)
    return ntuple(N) do i
        Dual{G}(xs[i], ntuple(j -> T(i == j), N))
    end
end
# The partials of the map's output; an output without the seeds' tag is
# constant in its arguments.
function _transform_partials(
        y::Dual{<:ForwardDiff.Tag{_TransformTag}}, ::Val{N}
    ) where {N}
    return ntuple(i -> ForwardDiff.partials(y, i), Val(N))
end
_transform_partials(y::Real, ::Val{N}) where {N} = ntuple(_ -> zero(y), Val(N))
# Its value.
_transform_value(y::Dual{<:ForwardDiff.Tag{_TransformTag}}) = value(y)
_transform_value(y::Real) = y

# == Dual numbers in the primal helpers ==

# The primal value of a dual number, through any nesting, and its type.
_primal_value(x::Dual) = _primal_value(value(x))
_primal_type(::Type{<:Dual{<:Any, V}}) where {V} = _primal_type(V)

# The Jacobian `PieceInterface`'s pullback check compares with. One tag and
# chunk for every part, so the dual type is compiled once.
function _check_jacobian(f, x::AbstractVector{<:Real})
    tag = ForwardDiff.Tag(_check_jacobian, eltype(x))
    cfg = ForwardDiff.JacobianConfig(nothing, x, ForwardDiff.Chunk{1}(), tag)
    return ForwardDiff.jacobian(f, x, cfg, Val(false))
end
