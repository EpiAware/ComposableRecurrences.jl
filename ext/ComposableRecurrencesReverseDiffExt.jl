# A `ReverseDiff` rule for the operators with a `pullback!`: a call with
# tracked leaves runs on their values and records one node on the tape, whose
# reverse pass is the operator's own `pullback!`. Taping the loop instead
# records several tracked operations for each step.
module ComposableRecurrencesReverseDiffExt

using ComposableRecurrences: ComposableRecurrences, NoAdjoint, State, _is_leaf,
    _leaf_paths, _may_hide, _ok, _pack, _path_expr, _path_type, _primal,
    _rebuild_leaves, _recompute_apply,
    _run_forward, _run_pullback!, _tape_apply
import ComposableRecurrences: _tape_level
using LinearAlgebra: Diagonal
using ReverseDiff: ReverseDiff,
    SpecialInstruction,
    TrackedArray,
    TrackedReal,
    value

# A tracked leaf holds floats in a dense array or as a number, as the rules do.
# Any other array of tracked numbers, such as a view of a tracked array or
# `[x, 50.0]`, is copied to a tracked array as the call is recorded (`_joined`):
# a run on its numbers one by one would keep the side of each choice that was
# taken at the recorded point.
function ComposableRecurrences._tracked_leaf(
        ::Type{<:TrackedArray{<:Base.IEEEFloat, <:Any, <:Any, V}}
    ) where {V}
    return _ok(V)
end
ComposableRecurrences._tracked_leaf(
    ::Type{<:TrackedReal{<:Base.IEEEFloat}}
) = true
ComposableRecurrences._tracked_leaf(
    ::Type{<:AbstractArray{<:TrackedReal{<:Base.IEEEFloat}}}
) = true
ComposableRecurrences._on_tape(::Type{<:TrackedReal}) = true
# A tape may hold numbers of any type, those of another tape among them.
const _AnyTracked = Union{
    TrackedReal, TrackedArray, AbstractArray{<:TrackedReal},
}
_tape_level(::Type{T}) where {T <: _AnyTracked} = _number_level(eltype(T))
_number_level(::Type{<:TrackedReal{V}}) where {V} = _held_tracked(V) ? 2 : 1
# Numbers of several value types may include some of another tape.
_number_level(::Type) = 2
function _held_tracked(::Type{V}) where {V}
    return V <: Union{TrackedReal, TrackedArray} || V isa DataType &&
        any(p -> p isa Type && _held_tracked(p), V.parameters)
end
_joined(x) = x
_joined(x::TrackedArray) = _ok(typeof(value(x))) ? identity.(x) : x
_joined(x::TrackedArray{<:Any, <:Any, <:Any, <:Array}) = x
_joined(x::AbstractArray{<:TrackedReal}) = identity.(convert(Array, x))
_joined(x::Diagonal{<:TrackedReal}) = _joined(x.diag)
# `ReverseDiff` cannot reverse a `cat` along a `Val`.
function ComposableRecurrences._append_times(K::TrackedArray, z)
    return cat(K, z; dims = ndims(K))
end

_val(x) = x
_val(x::TrackedReal) = value(x)
_val(x::TrackedArray) = convert(_host_type(typeof(value(x))), value(x))
# A view or another wrapper of an array is run on as an array.
_host_type(::Type{V}) where {V} = _ok(V) ? Array{eltype(V), ndims(V)} : V
# An array of tracked numbers that a value is recomputed from runs on its
# values, in an array of its own whatever wraps the tracked one.
_val(x::AbstractArray{<:TrackedReal}) = convert(Array, map(value, x))
_val(x::Diagonal{<:TrackedReal}) = Diagonal(_val(x.diag))
function ComposableRecurrences._recompute_leaf(
        ::Type{<:AbstractArray{<:TrackedReal}}
    )
    return true
end

@inline function ComposableRecurrences._replayed(
        f::F, x::TrackedReal, y::Real
    ) where {F}
    return ReverseDiff.ForwardOptimize(f)(x, y)
end
@inline function ComposableRecurrences._replayed(
        f::F, x::Real, y::TrackedReal
    ) where {F}
    return ReverseDiff.ForwardOptimize(f)(x, y)
end
@inline function ComposableRecurrences._replayed(
        f::F, x::TrackedReal, y::TrackedReal
    ) where {F}
    return ReverseDiff.ForwardOptimize(f)(x, y)
end

# The scale of the growth sums is read from values with no derivative, and
# a tracked number's value is read in its place.
function ComposableRecurrences._no_scale(ρ::TrackedReal)
    return zero(value(ρ))
end
function ComposableRecurrences._peak_value(x::TrackedReal)
    return ComposableRecurrences._peak_value(value(x))
end

# A tape holds first derivatives, and the steps it records stay as they are when
# it is replayed.
ComposableRecurrences._derivative_steps(::Type{<:TrackedReal}) = 1

# A call recorded number by number, as `NoAdjoint` asks for, repeats a step
# often enough for a replay at another point to settle.
ComposableRecurrences._solve_passes(::Type{<:TrackedReal}) = 30, true
ComposableRecurrences._newton_passes(::Type{<:TrackedReal}) = 4, true
function ComposableRecurrences._if_small(Δ::TrackedReal, y)
    return ComposableRecurrences._replayed(
        ComposableRecurrences._small_or_nan, Δ, y
    )
end

# The type of `T` with each tracked array or number as `leaf` gives it. A type
# that cannot be rebuilt from its parameters stays as it is.
function _with_leaves(leaf, ::Type{T}) where {T}
    L = leaf(T)
    L === nothing || return L
    (T isa DataType && isconcretetype(T) && !isempty(T.parameters)) || return T
    P = try
        T.name.wrapper{
            map(p -> p isa Type ? _with_leaves(leaf, p) : p, T.parameters)...,
        }
    catch
        return T
    end
    return isconcretetype(P) && fieldcount(P) == fieldcount(T) ? P : T
end
# The value a tracked array or number holds, the type the call runs on.
_primal_type(::Type{T}) where {T} = _with_leaves(_value_leaf, T)
function _value_leaf(::Type{T}) where {T}
    T <: TrackedArray && return _host_type(T.parameters[4])
    T <: TrackedReal && return _value_type(T)
    T <: AbstractArray{<:TrackedReal} && _is_leaf(T) &&
        !(T <: Diagonal) &&
        return Array{_value_type(eltype(T)), ndims(T)}
    return nothing
end
# That value tracked on a tape of its own, in the container it came in.
function _fresh_leaf(::Type{T}) where {T}
    if T <: Diagonal{<:TrackedReal}
        D = _fresh_leaf(fieldtype(T, :diag))
        return Diagonal{eltype(D), D}
    end
    V = _value_leaf(T)
    V === nothing && return nothing
    T <: TrackedArray &&
        return TrackedArray{eltype(V), eltype(V), ndims(V), V, V}
    F = TrackedReal{eltype(V), eltype(V), Nothing}
    return V <: AbstractArray ? Array{F, ndims(V)} : F
end
# The parameters are not read by position, since an array that mixes kinds of
# tracked number leaves the last one free.
_value_type(::Type{<:TrackedReal{V}}) where {V} = V
# The call's operator and arguments rebuilt around the leaves' values, or around
# those values tracked again.
function _rebuild_values(::Type{X}, vals::Tuple) where {X}
    return _rebuild(X, _value_leaf, vals)
end
@generated function _rebuild(::Type{X}, ::F, vals::Tuple) where {X, F}
    types = map(p -> _path_type(X, p), _leaf_paths(X))
    leaves = map(eachindex(types)) do i
        types[i] <: Diagonal{<:TrackedReal} ? :(_diagonal(vals[$i])) :
            :(vals[$i])
    end
    return :(_rebuild_leaves($(_with_leaves(F.instance, X)), ($(leaves...),)))
end
# A `Diagonal` of tracked numbers is recorded as its diagonal.
_diagonal(::Nothing) = nothing
_diagonal(x::AbstractVector) = Diagonal(x)
_diagonal(x::Diagonal) = x

# The mirror `pullback!` accumulates a leaf's cotangent into, `nothing` for a
# leaf that is not tracked.
_mirror(::Any, v) = nothing
_mirror(::TrackedArray, v) = zero(v)
_mirror(::TrackedReal, v) = Ref(zero(v))
# The cotangent of a leaf from its mirror.
_cotangent(::Any, m) = nothing
_cotangent(::TrackedArray, m) = m
_cotangent(::TrackedReal, m) = m[]

# `map` over the leaves, unrolled so that the result is concretely typed at
# any number of leaves.
@generated function _map_leaves(f, xs::Tuple{Vararg{Any, N}}) where {N}
    return :(($((:(f(xs[$i])) for i in 1:N)...),))
end
@generated function _map_leaves(
        f, xs::Tuple{Vararg{Any, N}}, ys::Tuple
    ) where {N}
    return :(($((:(f(xs[$i], ys[$i])) for i in 1:N)...),))
end

# The mirrors of the operator and its arguments, assembled from the leaves'
# mirrors `ms` along the leaf paths of `X`. An operator or argument whose
# leaves are all untracked mirrors as `nothing`.
@generated function _assemble(::Type{X}, ms::Tuple) where {X}
    k = Ref(0)
    function build(T)
        if _is_leaf(T)
            m = :(ms[$(k[] += 1)])
            return T <: Diagonal{<:TrackedReal} ? :(_diagonal($m)) : m
        end
        T === Nothing && return :nothing
        parts = [build(fieldtype(T, i)) for i in 1:fieldcount(T)]
        T <: Tuple && return :(($(parts...),))
        return :(NamedTuple{$(fieldnames(T))}(($(parts...),)))
    end
    tops = map(fieldtypes(X)) do T
        n = length(_leaf_paths(T))
        none = all(i -> fieldtype(ms, k[] + i) === Nothing, 1:n)
        none ? (k[] += n; :nothing) : build(T)
    end
    return :(($(tops...),))
end

# What a recorded call keeps for its reverse pass and for a recompiled
# forward pass: the call's values, and the output and cache of its last forward
# pass.
mutable struct _Back{X, L <: Tuple}
    y::Any
    cache::Any
    args::Any
    leaves::L
end
# The leaves of a recompiled tape's forward pass: its tracked inputs as they
# are now, and every other leaf as recorded, since a compiled tape may hold
# another form of an array that is not tracked.
_current(::Union{TrackedArray, TrackedReal}, now) = now
_current(recorded, now) = recorded

# Runs the forward pass on the leaves' current values.
function _forward!(back::_Back{X}, leaves) where {X}
    vals = _map_leaves(_val, leaves)
    args = _rebuild_values(X, vals)
    back.y, back.cache = _run_forward(args...)
    back.args = args
    return _flat(back.y)
end

# A node has one output, so the arrays of a call that returns several, a trace
# or a state among them, are recorded end to end in one vector. `_parts` cuts
# such a vector into the arrays of `y`: tracked, they are the call's output, and
# a cotangent is cut into the mirror its reverse pass reads.
_flat(y::AbstractArray{<:Real}) = y
_flat(y) = reduce(vcat, _float_arrays(y))
_float_arrays(y::AbstractArray{<:Real}) = (vec(y),)
_float_arrays(::AbstractArray{<:Integer}) = ()
_float_arrays(y::Union{Tuple, NamedTuple}) = _joined_arrays(values(y)...)
_float_arrays(y::State) = _float_arrays((y.history, y.states))
_float_arrays(_) = ()
_joined_arrays() = ()
_joined_arrays(y, ys...) = (_float_arrays(y)..., _joined_arrays(ys...)...)

_parts(y::AbstractArray{<:Real}, Y) = Y
_parts(y, Y) = first(_cut(y, Y, 1))
_cut(y::AbstractArray{<:Integer}, Y, i) = y, i
function _cut(y::AbstractArray{<:Real}, Y, i)
    n = length(y)
    return reshape(Y[i:(i + n - 1)], size(y)), i + n
end
_cut(y, Y, i) = y, i
_cut(::Tuple{}, Y, i) = (), i
function _cut(y::Tuple, Y, i)
    part, j = _cut(first(y), Y, i)
    parts, k = _cut(Base.tail(y), Y, j)
    return (part, parts...), k
end
function _cut(y::NamedTuple{K}, Y, i) where {K}
    parts, j = _cut(values(y), Y, i)
    return NamedTuple{K}(parts), j
end
function _cut(y::State, Y, i)
    (history, states), j = _cut((y.history, y.states), Y, i)
    Y isa TrackedArray || return (; history, states), j
    return State(history, states, y.t, y.widths), j
end

function (back::_Back{X})(ȳ, leaves) where {X}
    vals = _map_leaves(_val, leaves)
    ms = _map_leaves(_mirror, leaves, vals)
    mirrors = _assemble(X, ms)
    y = _parts(back.y, copy(ȳ))
    grads = (; piece = first(mirrors), y, args = Base.tail(mirrors))
    _run_pullback!(grads, first(back.args), back.cache)
    return _map_leaves(_cotangent, leaves, ms)
end

# A call without a rule records its steps here, on a tape of its own at the
# leaves' current values, so a replay keeps no choice from an earlier point.
function (back::_Back{X})(ȳ, leaves) where {X <: Tuple{NoAdjoint, Vararg}}
    tape = ReverseDiff.InstructionTape()
    fresh = _fresh_leaves(X, _map_leaves(_val, leaves), tape)
    args = _rebuild(X, _fresh_leaf, fresh)
    ys = _float_arrays(_primal(first(args).op, Base.tail(args)...))
    ends = cumsum(map(length, ys))
    foreach(ys, ends) do y, i
        eltype(y) <: TrackedReal || return nothing
        part = view(ȳ, (i - length(y) + 1):i)
        ReverseDiff.increment_deriv!(y, reshape(part, size(y)))
    end
    _finish!(tape)
    ReverseDiff.reverse_pass!(tape)
    return _map_leaves(_fresh_cotangent, leaves, fresh)
end
# Versions that let several tasks record on a tape reverse a finished one only.
@static if isdefined(ReverseDiff, :finish!)
    _finish!(tape) = ReverseDiff.finish!(tape)
else
    _finish!(tape) = nothing
end
@generated function _fresh_leaves(::Type{X}, vals::Tuple, tape) where {X}
    types = map(p -> _path_type(X, p), _leaf_paths(X))
    fresh = (:(_fresh($T, vals[$i], tape)) for (i, T) in pairs(types))
    return :(($(fresh...),))
end
_fresh(::Type, v, tape) = v
_fresh(::Type{<:_AnyTracked}, v, tape) = map(x -> ReverseDiff.track(x, tape), v)
function _fresh(::Type{<:Union{TrackedReal, TrackedArray}}, v, tape)
    return ReverseDiff.track(v, tape)
end
_fresh(::Type{T}, v, tape) where {T <: Diagonal{<:TrackedReal}} =
    _fresh(fieldtype(T, :diag), v, tape)
_fresh_cotangent(::Any, _) = nothing
_fresh_cotangent(::Union{TrackedArray, TrackedReal}, v) = _derivs(v)
_derivs(v) = ReverseDiff.deriv(v)
_derivs(v::Array) = map(ReverseDiff.deriv, v)

# The reverse pass reads the arrays that are not tracked after the caller may
# have overwritten them, so the tape keeps a copy of its own, of the same type.
_kept(x) = x
_kept(x::Union{TrackedArray, AbstractArray{<:TrackedReal}}) = x
# An array with no memory of its own, such as a range, cannot be overwritten.
_kept(x::AbstractArray) = isbits(x) ? x : Base.unaliascopy(x)
# A node goes on the tape of one of its inputs, so the gradient of an input on
# another tape would be lost with no error.
_leaf_tape(x) = nothing
_leaf_tape(x::Union{TrackedArray, TrackedReal}) = ReverseDiff.tape(x)
_leaf_tape(x::AbstractArray{<:TrackedReal}) =
    isempty(x) ? nothing : ReverseDiff.tape(first(x))
# Unrolled over the leaves, so only the tracked ones cost anything.
@generated function _check_one_tape(leaves::Tuple)
    tapes = [:(_leaf_tape(leaves[$i])) for i in 1:fieldcount(leaves)]
    checks = [:(tape = _same_tape(tape, $t)) for t in tapes]
    return :(tape = nothing; $(checks...); nothing)
end
_same_tape(tape, ::Nothing) = tape
function _same_tape(tape, new)
    new === ReverseDiff.NULL_TAPE && return tape
    tape === nothing || tape === new || _tapes_error()
    return new
end
@noinline function _tapes_error()
    throw(
        ArgumentError(
            "the arrays of a call are on different ReverseDiff tapes, so a " *
                "gradient would be lost; `zero(x)` of a tracked array " *
                "starts a tape of its own, use `zero.(x)`"
        )
    )
end
function ComposableRecurrences._tape_apply(::Type{X}, leaves...) where {X}
    _check_one_tape(leaves)
    kept = _map_leaves(_joined, _map_leaves(_kept, leaves))
    back = _Back{X, typeof(kept)}(nothing, nothing, nothing, kept)
    Y = ReverseDiff.track(_tape_apply, back, kept...)
    return _parts(back.y, Y)
end

# A recompiled tape runs its forward pass again, so the cache for the reverse
# pass is replaced too.
@noinline function ReverseDiff.special_forward_exec!(
        instruction::SpecialInstruction{typeof(_tape_apply)}
    )
    output, input = instruction.output, instruction.input
    ReverseDiff.pull_value!.(input)
    back = instruction.cache[1].back
    now = _map_leaves(_current, back.leaves, Base.tail(input))
    ReverseDiff.value!(output, _forward!(back, now))
    return nothing
end

ReverseDiff.@grad function _tape_apply(back::_Back, leaves...)
    y = _forward!(back, leaves)
    return y, _Pullback(back, leaves)
end

# The pullback ReverseDiff stores: the call's state and its tracked inputs.
struct _Pullback{B, L}
    back::B
    leaves::L
end
(p::_Pullback)(ȳ) = (nothing, p.back(ȳ, p.leaves)...)

# A value a call recomputes on each replay, with no derivative: the node's
# output is the call's values in one vector, and its reverse pass adds
# nothing to any input.
function ComposableRecurrences._recompute_apply(
        ::Type{X}, leaves...
    ) where {X}
    kept = _map_leaves(_kept, leaves)
    template = _recompute_value(X, _map_leaves(_val, kept))
    return ReverseDiff.track(_recompute_node, X, kept...), template
end

function _recompute_node end

function _recompute_value(::Type{X}, vals) where {X}
    args = _rebuild_values(X, vals)
    return first(args)(Base.tail(args)...)
end
_recompute(::Type{X}, vals) where {X} = _pack(_recompute_value(X, vals))

@noinline function ReverseDiff.special_forward_exec!(
        instruction::SpecialInstruction{typeof(_recompute_node)}
    )
    output, input = instruction.output, instruction.input
    ReverseDiff.pull_value!.(input)
    zp = instruction.cache[1]
    now = _map_leaves(_current, zp.leaves, Base.tail(input))
    ReverseDiff.value!(output, _recompute(first(input), _map_leaves(_val, now)))
    return nothing
end

ReverseDiff.@grad function _recompute_node(X::Type, leaves...)
    return _recompute(X, _map_leaves(_val, leaves)), _NoPullback(leaves)
end

struct _NoPullback{L}
    leaves::L
end
_zero_cotangent(x::TrackedArray) = zero(value(x))
_zero_cotangent(x::TrackedReal) = zero(value(x))
_zero_cotangent(_) = nothing
function (p::_NoPullback)(ȳ)
    return (nothing, _map_leaves(_zero_cotangent, p.leaves)...)
end

# A call recorded step by step leaves a mark on its tape that stops a replay. On
# the outer of two tapes the mark holds the values of the call's inputs, as a
# Jacobian replays its own tape once, at the same values, which is right.
@generated function ComposableRecurrences._recorded_once(
        y::Union{AbstractArray{<:TrackedReal}, Tuple, NamedTuple, State}, call
    )
    _held_tracked(y) || return :(y)
    paths = _leaf_paths(call)
    any(
        p -> _tape_level(_path_type(call, p)) == 0 &&
            _may_hide(_path_type(call, p)), paths
    ) && return :(_mark(y, nothing); y)
    xs = (:(_outer($(_path_expr(:call, p)))) for p in paths)
    return :(_mark(y, ($(xs...),)); y)
end
_mark(_, xs) = nothing
_mark(y::Union{Tuple, NamedTuple}, xs) = foreach(v -> _mark(v, xs), values(y))
_mark(y::State, xs) = _mark((y.history, y.states), xs)
function _mark(y::AbstractArray{<:TrackedReal}, xs)
    nested = _tape_level(typeof(y)) == 2
    nested && _mark(map(value, y), xs)
    i = findfirst(ReverseDiff.hastape, y)
    i === nothing || ReverseDiff.record!(
        ReverseDiff.tape(y[i]), SpecialInstruction, _mark,
        nested && xs !== nothing ? missing : xs, nothing,
        deepcopy(_outer_values(xs))
    )
    return nothing
end
# An input as the outer of two tapes holds it, and its values there.
_outer(x) = _tape_level(typeof(x)) == 2 ? _values(x) : x
_values(x) = x
_values(x::Union{TrackedReal, TrackedArray}) = value(x)
_values(x::AbstractArray{<:TrackedReal}) = map(value, x)
_outer_values(::Nothing) = nothing
_outer_values(xs) = map(_values, xs)
@noinline ReverseDiff.special_reverse_exec!(
    ::SpecialInstruction{typeof(_mark)}
) = nothing
@noinline function ReverseDiff.special_forward_exec!(
        mark::SpecialInstruction{typeof(_mark)}
    )
    xs = mark.input
    xs === nothing && _hidden_replay_error()
    if xs !== missing
        foreach(ReverseDiff.pull_value!, xs)
        isequal(_outer_values(xs), mark.cache) && return nothing
    end
    return _hessian_replay_error()
end
@noinline function _hidden_replay_error()
    throw(
        ArgumentError(
            "a ReverseDiff tape that holds this call cannot be replayed, as " *
                "it has no rule and holds a mutable struct or a field of " *
                "abstract type; take a new `ReverseDiff.gradient`"
        )
    )
end
@noinline function _hessian_replay_error()
    throw(
        ArgumentError(
            "a ReverseDiff `HessianTape` that holds this call cannot be " *
                "replayed at other values, as it keeps the choices made " *
                "where it was recorded, such as whether a pool ran out; " *
                "take a new `ReverseDiff.hessian(f, x)`, or " *
                "`ForwardDiff.jacobian(x -> ReverseDiff.gradient(f, x), x)`"
        )
    )
end

end
