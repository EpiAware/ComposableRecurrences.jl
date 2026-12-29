# Calls route to the rule primitive `_ad` (the `Mooncake` and `Enzyme` rules
# in the extensions) when the operator uses its adjoint and every float is
# IEEE, otherwise to `_primal`, which the backend differentiates.

# == Operators ==

# An operator implements `forward(op, Run(), args...) -> (y, cache)` and
# `pullback!(grads, op, Run(), cache)`.
@doc raw"""
The supertype of the operators with a forward pass and a hand-written reverse
pass, which the AD backends call instead of differentiating the loop.
An operator `op` implements `forward(op, Run(), args...)`, which returns the
output ``y`` and a cache ``c``, and `pullback!(grads, op, Run(), c)`, which
adds the cotangents of the arguments given the cotangent of the output:

```math
\bar{x} \mathrel{+}= J^{\top} \bar{y}, \qquad J = \frac{\partial y}{\partial x}.
```

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
Recurrence([0.5]) isa CR.AbstractOperator

# output

true
```
"""
abstract type AbstractOperator end

@doc raw"""
An operator wrapper that the AD backend differentiates through its forward
loop, bypassing the operator's rule, the package's own reverse pass.

It is called like the wrapped operator and computes the same output,

```math
f_{\mathrm{NoAdjoint(op)}}(u) = f_{\mathrm{op}}(u),
```

for every input ``u``, so its gradient ``\nabla_u f`` is the same quantity
by a different route: the backend's derivative of the forward loop rather
than the rule's pullback.
Use it to time the rule against plain AD, and to check the two gradients
agree.

It turns off the operator's rules, with two exceptions inside the call;
rules for what is built before the call still apply.
[Which rules are kept](@ref rule-policy) lists them, with their backends
and measured costs.

# Examples
```jldoctest
using ComposableRecurrences
r = Recurrence([0.2, 0.3, 0.5])
y = ComposableRecurrences.NoAdjoint(r)(fill(1.1, 6); history = ones(3))
round.(y; digits = 3)

# output

6-element Vector{Float64}:
 1.1
 1.122
 1.16
 1.23
 1.271
 1.323
```
"""
struct NoAdjoint{O}
    "The wrapped operator."
    op::O
end

# `route` is the operator itself or its `NoAdjoint`; an operator with a
# keyword call adds an `_invoke` method that builds the positional arguments.
@inline function _invoke(
        op::AbstractOperator, route, args::Vararg{Any, N}
    ) where {N}
    return adjoint_call(route, args...)
end
# Inlined, with the keywords passed on whole rather than as `kwargs...`, so
# that a backend that differentiates the call builds no shadow of them.
const _Callable = Union{AbstractOperator, NoAdjoint}
@inline (c::_Callable)(args...) = _invoke(_route_op(c), c, args...)
@inline function Core.kwcall(kw::NamedTuple, c::_Callable, args...)
    names = _call_keywords(_route_op(c))
    _all_known(names, keys(kw)) || _unknown_keyword(names, keys(kw))
    return Core.kwcall(kw, _invoke, _route_op(c), c, args...)
end
# The keywords a call takes, or `nothing` where the call itself checks them.
_call_keywords(op) = nothing
_all_known(::Nothing, given) = true
Base.@assume_effects :foldable function _all_known(names::Tuple, given)
    return all(in(names), given)
end
@noinline function _unknown_keyword(names, given)
    unknown = first(setdiff(given, names))
    throw(
        ArgumentError(
            "a call has no keyword `$unknown`; it takes $(join(names, ", "))"
        )
    )
end
function forward(
        n::NoAdjoint, ::Run, args::Vararg{Any, N}; kwargs...
    ) where {N}
    return forward(n.op, Run(), args...; kwargs...)
end

# The operator of a route, itself or in `NoAdjoint`.
_route_op(op) = op
_route_op(n::NoAdjoint) = n.op
# `op` with the routing of `route`: wrapped in `NoAdjoint` if `route` is.
_reroute(route, op) = op
_reroute(::NoAdjoint, op) = NoAdjoint(op)

# Counts the analytic reverse passes, so tests can prove one ran.
const _PULLBACK_CALLS = Threads.Atomic{Int}(0)
_count_pullback() = (Threads.atomic_add!(_PULLBACK_CALLS, 1); nothing)

# == Whether a part has its own adjoint ==

@doc raw"""
Return whether `piece` carries its own rule in `role`: a
[`ComposableRecurrences.pullback!`](@ref) method for that role.

For outputs ``o = f(u, \theta)`` of the role, with inputs ``u`` and
parameters ``\theta``, the adjoint computes the cotangents

```math
\bar u = \Big(\frac{\partial o}{\partial u}\Big)^{\top} \bar o, \qquad
\bar\theta = \Big(\frac{\partial o}{\partial \theta}\Big)^{\top} \bar o
```

directly, where ``\bar o`` is the gradient of a scalar loss with respect to
``o``.

By default it is `true` for a modifier written as a pure
[`ComposableRecurrences.step`](@ref) whose float fields are all
parameters, and when `pullback!` has a method for the type of `piece` and
`role` whose other arguments are untyped, so writing the method is enough.
A modifier that steps every stratum at once, with a `forward!` for
[`ComposableRecurrences.Init`](@ref) needs a `pullback!` for it too.
The lookup is read from the types, so the route costs nothing per call.
A method with a typed `grads` or typed arguments is not found; declare
`uses_adjoint(::T, role) = true` for such a type, which
[`ComposableRecurrences.PieceInterface`](@ref) checks.
A method of `uses_adjoint` also overrides the default, for example when
the adjoint covers only some values of a type.
If it is `true` but no `pullback!` method fits the arguments, the reverse
pass throws a `MethodError`.
An operator uses its adjoint in [`ComposableRecurrences.Run`](@ref) when it
has one.
A [`Recurrence`](@ref) does when every float it holds is a `Float16`,
`Float32` or `Float64` and each component is a pure
[`ComposableRecurrences.step`](@ref) or has a `pullback!`.

# Arguments
- `piece`: the operator, coupling, modifier or depletion form.
- `role`: the role.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
CR.uses_adjoint(Recurrence([0.5, 0.5]), CR.Run())

# output

true
```
"""
uses_adjoint(piece, role) = _has_pullback(piece, role)

# A `pullback!` method with untyped cotangents and arguments fits every call.
# `_hasmethod` folds at compile time, and a new method invalidates it.
_has_pullback(piece, role) = false
function _has_pullback(x, ::Run)
    return _hasmethod(pullback!, Tuple{Any, typeof(x), Run, Any})
end
# A coupling with its own `pullback!`, or a `couple` the rule reverses, by
# its `couple_pullback` or by dual numbers when its fields are parameters.
function _has_pullback(x, ::Pressure)
    return _has_pressure_pullback(x) || (_has_couple(x) && _rule_fields(x))
end
# A pure step the local derivative reaches, or a whole-step modifier with a
# `pullback!` for its step and, when it starts its own state, for that too.
function _has_pullback(x, ::Step)
    _canonical(x) && return _step_rule(x)
    return _has_whole_pullback(x) &&
        (!_has_whole_init(x) || _has_whole_init_pullback(x))
end

# == Routing ==

# The route follows from the types, so it folds. `Vararg{Any, N}` makes the
# routes specialise on the arguments. They are inlined up to `_shadowed`: a
# call that takes the operator stores its arrays, constant beside fitted.
@inline function adjoint_call(op, args::Vararg{Any, N}) where {N}
    return _route(_route_val(op, args...), op, args...)
end
# The hook gets the wrapper, so a backend tells it from the operator's own
# plain call.
@inline function adjoint_call(n::NoAdjoint, args::Vararg{Any, N}) where {N}
    _plain_tape_gate(n, args...) && return _tape_call(n, args...)
    call = _shadowed_call(n.op, args...)
    _hooked(n, args...) &&
        _plain_hook(NoAdjoint(first(call)), Base.tail(call)...)
    return _recorded_once(_primal(call...), call)
end
function _route_val(op, args::Vararg{Any, N}) where {N}
    plain = _plain_tape_gate(op, args...) ? Val(:retape) : Val(:plain)
    _type_adjoint(op) || return plain
    (_gate(op, args...) || _device_gate(op, args...)) && return Val(:rule)
    _tape_gate(op, args...) && return Val(:tape)
    return _dense_gate(op, args...) ? Val(:dense) : plain
end

# The GPUArrays extension says which arrays live on a device
# (`_on_gpu`, `_has_device_leaf`). Each part folds from the types, so the
# route stays a constant.
function _device_gate(op, args::Vararg{Any, N}) where {N}
    return _device_ready(op) && _has_device_leaf((op, args)) &&
        param_eltype((op, args)) <: _IEEEFloat
end
# Whether `x` lives on a GPU, or holds a float array on a GPU; the GPUArrays
# extension says so for its arrays.
_on_gpu(x) = false
_on_gpu_float(x) = _on_gpu(x) && !(eltype(x) <: Integer)
_has_device_leaf(x::AbstractArray) = _on_gpu_float(x)
function _has_device_leaf(
        ::Union{Number, Symbol, Nothing, Function, Type, Module}
    )
    return false
end
_has_device_leaf(::Tuple{}) = false
function _has_device_leaf(x::Tuple)
    return _has_device_leaf(first(x)) || _has_device_leaf(Base.tail(x))
end
@generated function _has_device_leaf(x::T) where {T}
    isstructtype(T) || return :(false)
    n = fieldcount(T)
    n == 0 && return :(false)
    expr = :(_has_device_leaf(getfield(x, 1)))
    for i in 2:n
        expr = :($expr || _has_device_leaf(getfield(x, $i)))
    end
    return expr
end
# Whether operator `op`'s reverse pass runs on a device; each operator file
# says so for the operators it can.
_device_ready(op) = false
# A ragged kernel is one flat vector and its column offsets on a device, so
# it takes the device rule as a dense kernel does.
const _DeviceKernel = Union{
    AbstractVector, PerStratum,
    TimeVarying{
        <:Any, <:Union{AbstractMatrix, PerStratum, _Ragged, _Piecewise},
    },
}
_type_adjoint(op) = uses_adjoint(op, Run())
@inline function _route(::Val{:plain}, op, args::Vararg{Any, N}) where {N}
    return _hooked_plain(op, args...)
end
@inline function _route(::Val{:rule}, op, args::Vararg{Any, N}) where {N}
    return _ad(op, args...)
end
@inline function _route(::Val{:tape}, op, args::Vararg{Any, N}) where {N}
    return _tape_call(op, args...)
end
# Plain AD on a tape keeps the choices made where the call was recorded, so the
# call is one node that records its steps again on each reverse pass.
@inline function _route(::Val{:retape}, op, args::Vararg{Any, N}) where {N}
    return _tape_call(NoAdjoint(op), args...)
end
# The rule reads a range or a lazy wrapper as the `Array` of its values. The
# copy is made here, outside the rule, so a backend differentiates it.
@inline function _route(::Val{:dense}, op, args::Vararg{Any, N}) where {N}
    return _ad(_dense(op, args...)...)
end

# An operator with a keyword `forward` adds methods for its positional form.
_run_forward(op, args::Vararg{Any, N}) where {N} = forward(op, Run(), args...)
function _run_forward(n::NoAdjoint, args::Vararg{Any, N}) where {N}
    return _primal(n.op, args...), nothing
end
_run_pullback!(grads, op, cache) = pullback!(grads, op, Run(), cache)

_primal(op, args::Vararg{Any, N}) where {N} = first(_run_forward(op, args...))

# == Leaves for the rule ==

# The `Mooncake` rule passes each leaf to the `Enzyme` rule as its own
# argument, so `Enzyme` never shadows a struct holding an array and an active
# scalar.
struct _ADLeaves{X} end
function (::_ADLeaves{X})(leaves::Vararg{Any, N}) where {X, N}
    return _primal(_rebuild_leaves(X, _shadowed_leaves(leaves))...)
end

# The body `ex` of a generated function that the compiler always inlines.
_inlined(ex) = Expr(:block, Expr(:meta, :inline), ex)

# The array `x`, a call of its own so that a backend can give a constant array
# a shadow. A backend whose static analysis decides what is constant rejects
# a struct that holds a constant array beside a fitted one.
@noinline _shadowed(x) = x
@inline _shadowed_leaf(x) = x
@inline _shadowed_leaf(x::AbstractArray{<:AbstractFloat}) = _shadowed(x)
@generated function _shadowed_leaves(leaves::Tuple)
    n = fieldcount(leaves)
    return _inlined(:(($((:(_shadowed_leaf(leaves[$i])) for i in 1:n)...),)))
end

# The field paths to the leaves of a value of type `T`: floats, arrays, other
# data without float fields, mutable structs and abstractly typed fields.
function _leaf_paths(::Type{T}) where {T}
    _is_leaf(T) && return ((),)
    fieldcount(T) == 0 && return ()
    paths = Tuple[]
    for i in 1:fieldcount(T), p in _leaf_paths(fieldtype(T, i))
        push!(paths, (i, p...))
    end
    return Tuple(paths)
end
function _is_leaf(T)
    # A sparse matrix splits into its fields: the backend's shadow of the
    # whole struct crashes its generated code on Julia 1.12.
    T <: SparseMatrixCSC && return false
    T <: Union{
        Real, AbstractArray, Symbol, AbstractString, Char,
        Type, Module, Ptr,
    } && return true
    return !isconcretetype(T) || ismutabletype(T) ||
        (fieldcount(T) == 0 && !Base.issingletontype(T))
end
function _path_expr(x, p)
    isempty(p) && return x
    return _path_expr(:(getfield($x, $(first(p)))), Base.tail(p))
end
# The leaves of a call `op(args...)` with `N` arguments, `X` their tuple type.
function _leaf_exprs(X, N)
    roots = (:op, (:(args[$i]) for i in 1:N)...)
    return map(p -> _path_expr(roots[first(p)], Base.tail(p)), _leaf_paths(X))
end
# After its helpers: a generator sees only the methods defined before it.
@generated function _ad(op, args::Vararg{Any, N}) where {N}
    X = Tuple{op, args...}
    return _inlined(:(_ADLeaves{$X}()($(_leaf_exprs(X, N)...))))
end

# The value of type `X` with the given leaves, built field by field without
# calling constructors.
@generated function _rebuild_leaves(::Type{X}, leaves::Tuple) where {X}
    k = Ref(0)
    function build(T)
        _is_leaf(T) && return :(leaves[$(k[] += 1)])
        fieldcount(T) == 0 && return T.instance
        parts = (build(fieldtype(T, i)) for i in 1:fieldcount(T))
        T <: Tuple && return :(($(parts...),))
        return Expr(:new, T, parts...)
    end
    return _inlined(build(X))
end
# == Plain AD ==

# The call `op(args...)` as a tuple, with each array a call of its own. The
# hook boxes what it is given, so it takes these too.
@generated function _shadowed_call(op, args::Vararg{Any, N}) where {N}
    X = Tuple{op, args...}
    leaves = map(l -> :(_shadowed_leaf($l)), _leaf_exprs(X, N))
    return _inlined(:(_rebuild_leaves($X, ($(leaves...),))))
end
# A no-op that a backend with a rule replaces in reverse mode, to say why
# the call takes plain AD (`_note_stopped`). Calls holding a number type no
# backend with a rule runs (a dual number, say) skip it, as the call boxes
# its arguments.
# Written with `args...`, not `Vararg{Any, N}`: a reverse-mode backend on
# Julia 1.12 fails to parse the calling convention of its custom rule for the
# specialised method (`CallingConventionMismatchError`).
@noinline _plain_hook(op, args...) = (Base.donotdelete(op, args...); nothing)
@inline function _hooked_plain(op, args::Vararg{Any, N}) where {N}
    call = _shadowed_call(op, args...)
    _hooked(op, args...) && _plain_hook(call...)
    return _recorded_once(_primal(call...), call)
end
# The output `y` of the call `call`, which may have been recorded step by step. A
# tape holds its steps for the values they were recorded at, so a backend that
# records on a tape adds a method that makes a replay at others an error.
@inline _recorded_once(y, call) = y

# == Gate ==

# A generated function evaluates `_ok` once per signature: inference does not
# fold the recursion, and an unfolded gate costs a dynamic dispatch per call
# under `Mooncake`.
const _IEEEFloat = Union{Float16, Float32, Float64}
function _ok(::Type{T}) where {T}
    T <: _IEEEFloat && return true
    T <: Union{Integer, Nothing, Symbol} && return true
    T <: Real && return false
    T <: AbstractArray{<:Integer} && return true
    T <: Array && return _ok(eltype(T))
    T <: SparseMatrixCSC && return _ok(eltype(T))
    T <: Diagonal && return _ok(fieldtype(T, :diag))
    T <: Union{SubArray, Base.ReshapedArray, Transpose, Adjoint} &&
        return _ok(fieldtype(T, :parent))
    T <: AbstractArray && return false
    isconcretetype(T) && isstructtype(T) || return false
    for F in fieldtypes(T)
        _ok(F) || return false
    end
    return true
end
# After its helpers: a generator sees only the methods defined before it.
@generated _gate(xs...) = all(_ok, xs)

# Whether a backend with a rule may run a value of type `T`: it holds no
# real number of a concrete type other than an IEEE float or an integer. A
# real number of abstract type may be either, so it passes.
function _numbers_ok(::Type{T}) where {T}
    T <: Union{_IEEEFloat, Integer} && return true
    T <: Real && return !isconcretetype(T)
    T <: AbstractArray && return _numbers_ok(eltype(T))
    isconcretetype(T) && isstructtype(T) || return true
    return all(_numbers_ok, fieldtypes(T))
end
@generated _hooked(xs...) = all(_numbers_ok, xs)

# == Lazy host arrays ==

# Host arrays the rule reads as the `Array` of their values: a range, and a
# wrapper of an `Array` or of one of these. A wrapper of a sparse or device
# array is not one, as the copy would be dense or leave the device.
const _LazyWrapper = Union{
    SubArray, Base.ReshapedArray, Transpose, Adjoint, PermutedDimsArray,
    Symmetric, Hermitian,
}
function _lazy(::Type{T}) where {T}
    T <: AbstractRange && return true
    T <: _LazyWrapper || return false
    P = fieldtype(T, 1)
    return P <: Array || _lazy(P)
end

# The type of `T` with each lazy host array as an `Array`, or `T` when it
# holds none or cannot be rebuilt with them: a mutable struct, or a struct
# whose field types do not follow from its type parameters.
function _dense_type(::Type{T}) where {T}
    (T isa DataType && !_ok(T)) || return T
    if T <: AbstractArray
        _lazy(T) && return Array{eltype(T), ndims(T)}
        T <: Diagonal || return T
        return Diagonal{eltype(T), _dense_type(fieldtype(T, :diag))}
    end
    isconcretetype(T) && isstructtype(T) && !ismutabletype(T) || return T
    isempty(T.parameters) && return T
    D = try
        T.name.wrapper{map(_dense_parameter, T.parameters)...}
    catch
        return T
    end
    same = isconcretetype(D) && fieldcount(D) == fieldcount(T) &&
        all(
        i -> fieldtype(D, i) === _dense_type(fieldtype(T, i)),
        1:fieldcount(T)
    )
    return same ? D : T
end
_dense_parameter(p) = p isa Type ? _dense_type(p) : p
# After its helpers: a generator sees only the methods defined before it.
@generated function _dense_gate(xs...)
    X = Tuple{xs...}
    D = _dense_type(X)
    return D !== X && all(_ok, fieldtypes(D))
end

_dense_leaf(x::AbstractArray) = collect(x)
_dense_leaf(x::Diagonal) = Diagonal(_dense_leaf(x.diag))
_path_type(T, p) = isempty(p) ? T : _path_type(
        fieldtype(T, first(p)), Base.tail(p)
    )
# The operator and arguments with each lazy leaf copied to an `Array`.
@generated function _dense(op, args::Vararg{Any, N}) where {N}
    X = Tuple{op, args...}
    roots = (:op, (:(args[$i]) for i in 1:N)...)
    leaves = map(_leaf_paths(X)) do p
        leaf = _path_expr(roots[first(p)], Base.tail(p))
        L = _path_type(X, p)
        _dense_type(L) === L ? leaf : :(_dense_leaf($leaf))
    end
    return :(_rebuild_leaves($(_dense_type(X)), ($(leaves...),)))
end

# == Tape backends ==

# A backend that records a call as one node on a tape of its own, as
# `ReverseDiff` does, adds methods for the two hooks below. A leaf of type `L`
# is tracked when `_tracked_leaf(L)`, and `_tape_apply(X, leaves...)` records
# the call on the leaves of a value of type `X`, as `_ad` does for the rules.
_tracked_leaf(::Type) = false
function _tape_apply end
# The code that asks hook `f` of each of the types.
_any_type(f, types) = Expr(:||, (:($f($T)) for T in types)..., false)
# Whether a call is recorded: a leaf is tracked and every other leaf is one the
# rules take. The hook is called from the generated code, not by the generator,
# which does not see methods that an extension adds after it. Each is a call on
# one known type, so the branch folds whatever compiler a backend brings.
@generated function _tape_gate(op, args::Vararg{Any, N}) where {N}
    X = Tuple{op, args...}
    leaves = map(p -> _path_type(X, p), _leaf_paths(X))
    others = filter(!_ok, collect(Any, leaves))
    return :(
        $(_any_type(:_tracked_leaf, leaves)) &&
            $(Expr(:&&, true, (:(_tracked_leaf($T)) for T in others)...))
    )
end
# Whether a call without a rule is recorded: a leaf is tracked, on one tape
# alone, and no other may hide a tracked number from the node, as a mutable
# struct may. `_tape_level(L)` is how many tapes a leaf of type `L` is on.
_tape_level(::Type) = 0
@generated function _plain_tape_gate(op, args::Vararg{Any, N}) where {N}
    X = Tuple{op, args...}
    leaves = map(p -> _path_type(X, p), _leaf_paths(X))
    levels = map(T -> :(_tape_level($T)), leaves)
    hides = filter(leaves) do T
        !isconcretetype(T) ||
            ismutabletype(T) && !(T <: Union{AbstractArray, BigFloat})
    end
    return :(
        max(0, $(levels...)) == 1 &&
            $(Expr(:&&, true, (:(_tape_level($T) == 1) for T in hides)...))
    )
end
@generated function _tape_call(op, args::Vararg{Any, N}) where {N}
    X = Tuple{op, args...}
    roots = (:op, (:(args[$i]) for i in 1:N)...)
    leaves = map(p -> _path_expr(roots[first(p)], Base.tail(p)), _leaf_paths(X))
    return :(_tape_apply($X, $(leaves...)))
end

# == Values a tape recomputes ==

# A tape records a call at one point. A value found by a search with no
# derivative, as the root of a growth solve is, and the scale of its sums, are
# constants of that recording, so a compiled tape that replays it at another
# point would use those of the first. A backend that records calls on a tape
# adds a method of `_recompute_apply(X, leaves...)` that records the call of
# the function and arguments of type `X` as a node that runs again on each
# replay and has no derivative. It returns the node's flat output and the
# value of the call at the first point, whose shape the output takes.
function _recompute_apply end
# Whether a value recomputed from a leaf of this type changes on a replay: a
# tracked leaf, and any other array of tracked numbers.
_recompute_leaf(::Type{T}) where {T} = _tracked_leaf(T)
@generated function _recomputed(f, args::Vararg{Any, N}) where {N}
    X = Tuple{f, args...}
    roots = (:f, (:(args[$i]) for i in 1:N)...)
    paths = _leaf_paths(X)
    leaves = map(p -> _path_expr(roots[first(p)], Base.tail(p)), paths)
    types = map(p -> _path_type(X, p), paths)
    return quote
        if $(_any_type(:_recompute_leaf, types))
            Y, template = _recompute_apply($X, $(leaves...))
            return _unpack(template, Y, 1)[1]
        end
        return f(args...)
    end
end
# A tape of single numbers keeps the side of a choice it was recorded on. A
# backend that records on a tape adds a method that records `f(x, y)` whole,
# so that a replay chooses again.
@inline _replayed(f::F, x, y) where {F} = f(x, y)
# Whether a call on these arguments would be recorded as a node.
@generated function _recompute_active(args::Vararg{Any, N}) where {N}
    X = Tuple{args...}
    types = map(p -> _path_type(X, p), _leaf_paths(X))
    return _any_type(:_recompute_leaf, types)
end
# The values of a call's result in one vector, and the result rebuilt from
# such a vector along the shape of a template.
_pack(y::Number) = [float(y)]
_pack(y::AbstractArray) = float.(vec(y))
_pack(y::Tuple) = reduce(vcat, map(_pack, y))
_unpack(::Number, Y, i) = (Y[i], i + 1)
function _unpack(t::AbstractArray, Y, i)
    n = length(t)
    return reshape(Y[i:(i + n - 1)], size(t)), i + n
end
function _unpack(t::Tuple, Y, i)
    parts = ()
    for x in t
        part, i = _unpack(x, Y, i)
        parts = (parts..., part)
    end
    return parts, i
end

# == Why a call takes plain AD ==

# Says once per message why gradients take plain AD. Keyed on the message, so
# the same parts with other number types log nothing more.
const _PLAIN_NOTED = Set{String}()
const _PLAIN_SEEN = Base.IdSet{Any}()
const _PLAIN_LOCK = ReentrantLock()
function _note_plain(whys::Union{Tuple, AbstractVector}, what = "Recurrence")
    isempty(whys) && return nothing
    msg = string(
        what, " gradients use plain AD of the whole operator: ",
        join(unique(whys), "; ")
    )
    new = @lock _PLAIN_LOCK _first_time!(_PLAIN_NOTED, msg)
    new && @info msg
    return nothing
end
_first_time!(seen, x) = x in seen ? false : (push!(seen, x); true)

# A backend with a rule calls this from its `_plain_hook` in reverse mode, so
# the reason is logged only when a rule was there to take. One lookup per
# call after the first of a signature, whose type is kept for the session,
# as its compiled methods are.
function _note_stopped(op, args::Vararg{Any, N}) where {N}
    X = Tuple{Core.Typeof(op), map(Core.Typeof, args)...}
    new = @lock _PLAIN_LOCK _first_time!(_PLAIN_SEEN, X)
    new && _note_plain(_stopped_whys(op, args...), _plain_what(op))
    return nothing
end
# The user asked for plain AD.
_note_stopped(::NoAdjoint, args::Vararg{Any, N}) where {N} = nothing

function _stopped_whys(op, args::Vararg{Any, N}) where {N}
    _type_adjoint(op) || return _plain_whys(op)
    _has_device_leaf((op, args)) && !_device_ready(op) && return _device_whys(
        op
    )
    out = String[]
    _stopped!(out, typeof(op), string(_plain_what(op)))
    foreach(
        i -> _stopped!(out, typeof(args[i]), "argument $i"), eachindex(args)
    )
    return out
end
# The operator each reason names, and why its types keep it from the rule;
# each operator file says so for its operators.
_plain_what(op) = nameof(typeof(op))
_plain_whys(op) = ("$(_plain_what(op)) has no pullback! for Run()",)
_device_whys(op) = ("$(_plain_what(op)) has no rule on device arrays",)

# The parts of a value of type `T` the gate stops at, each as its field path
# and why.
function _stopped!(out, ::Type{T}, label) where {T}
    # A lazy array the rule would copy is not what stops the call.
    _ok(_dense_type(T)) && return out
    if !(isconcretetype(T) && isstructtype(T)) || T <: Union{
            Real, AbstractArray,
        }
        return push!(out, "$label is $(_stopped_why(T))")
    end
    for (name, F) in zip(fieldnames(T), fieldtypes(T))
        _stopped!(out, F, "$label.$name")
    end
    return out
end
function _stopped_why(::Type{T}) where {T}
    isconcretetype(T) || return "of type $T, which is not concrete"
    T <: AbstractArray || return "a $T, not an IEEE float"
    return "a $T, which the rule does not take: pass an Array"
end

# == Mirrors ==

@doc raw"""
Return the cotangent of field `name` in the mirror `x̄` of a struct, or
`nothing` when `x̄` is `nothing` or has no such field.

For a struct with fields ``\theta_1, \dots, \theta_n`` and a scalar loss
``\ell``, the mirror holds

```math
\bar\theta_j = \frac{\partial \ell}{\partial \theta_j},
\qquad j = 1, \dots, n,
```

and this returns ``\bar\theta_j`` for the field named `name`.

A mirror holds a struct's cotangents for a
[`ComposableRecurrences.pullback!`](@ref), one
[entry](@ref extending-mirror) per field: a `Ref` for a float scalar, an
array of the same shape for a float array or range, and `nothing` for an
integer, integer range or function.

# Arguments
- `x̄`: the mirror, a NamedTuple of field mirrors or `nothing`.
- `name`: the field.

# Examples
```jldoctest
using ComposableRecurrences
ComposableRecurrences.cotangent((; K = zeros(2)), :K)

# output

2-element Vector{Float64}:
 0.0
 0.0
```
"""
cotangent(::Nothing, name::Symbol) = nothing
cotangent(x̄::NamedTuple, name::Symbol) = get(x̄, name, nothing)
cotangent(x̄, name::Symbol) = getfield(x̄, name)

@doc raw"""
Add `v` to the mirror `x̄` at index `idx`,

```math
\bar x_{\mathrm{idx}} \leftarrow \bar x_{\mathrm{idx}} + v,
```

so the cotangents from every use of a parameter sum.
This is `x̄[idx...] += v` for an array, `x̄[] += v` for a `Ref` (the index
is ignored), the same into the array of a wrapper's `(; x)` mirror, and
nothing for `nothing` or the empty mirror `(;)` of an object with no fields.

# Arguments
- `x̄`: the mirror: an array, a `Ref`, `(; x)`, `(;)` or `nothing`.
- `v`: the cotangent to add.
- `idx`: the index into an array mirror.

# Examples
```jldoctest
using ComposableRecurrences
x̄ = zeros(2)
ComposableRecurrences.add_cotangent!(x̄, 1.5, 2)
x̄

# output

2-element Vector{Float64}:
 0.0
 1.5
```
"""
add_cotangent!(::Union{Nothing, NamedTuple{()}}, v, idx...) = nothing
add_cotangent!(x̄::Base.RefValue, v, idx...) = (x̄[] += v; nothing)
Base.@propagate_inbounds function add_cotangent!(x̄::AbstractArray, v, idx...)
    x̄[idx...] += v
    return nothing
end
Base.@propagate_inbounds function add_cotangent!(
        x̄::NamedTuple{(:x,)}, v, idx...
    )
    return add_cotangent!(x̄.x, v, idx...)
end

# Add `v` to entry `(p, q)` of the mirror `K̄` of matrix `K`. A sparse or
# `Diagonal` matrix keeps its structure: an entry outside it gets nothing.
_add_entry!(K̄, K, v, p, q) = add_cotangent!(K̄, v, p, q)
function _add_entry!(K̄, K::SparseMatrixCSC, v, p, q)
    nz̄ = cotangent(K̄, :nzval)
    nz̄ === nothing && return nothing
    rows = rowvals(K)
    for idx in nzrange(K, q)
        rows[idx] == p && (nz̄[idx] += v; break)
    end
    return nothing
end
function _add_entry!(K̄, K::Diagonal, v, p, q)
    p == q && add_cotangent!(cotangent(K̄, :diag), v, p)
    return nothing
end

# A dense matrix's mirror that its pullback's loop can index without bounds
# checks once `_check_dense` has passed.
const _DenseMirror = Union{Matrix, Nothing, NamedTuple{()}}
function _check_dense(C̄, C)
    C̄ isa Matrix && size(C̄) != size(C) && throw(
        DimensionMismatch("mirror is $(size(C̄)), matrix is $(size(C))")
    )
    return nothing
end
_array_mirror(C̄) = C̄
_array_mirror(C̄::NamedTuple{(:x,)}) = C̄.x

# == Testing ==

@doc raw"""
Test the rule of the operator `op` on its positional arguments `args`
with the AD `backend`'s own rule tester.

The tester checks the pullback against finite differences of the forward
map ``o = f(u)``: for random directions ``\dot u`` and cotangents
``\bar o``,

```math
\big\langle \bar o,\ J \dot u \big\rangle =
\big\langle J^{\top} \bar o,\ \dot u \big\rangle,
\qquad J = \frac{\partial o}{\partial u},
```

with ``J \dot u`` from finite differences and ``J^{\top} \bar o`` from the
pullback.

Methods come from package extensions: `AutoMooncake` with `Mooncake` loaded
(`Mooncake.TestUtils.test_rule`) and `AutoEnzyme` with `EnzymeTestUtils`
loaded (`test_reverse`, with the operator active and constant).

# Arguments
- `backend`: an `AutoMooncake` or `AutoEnzyme` from ADTypes.
- `op`: the operator.
- `args`: the positional arguments.

# Examples
```julia
using ComposableRecurrences
methods(ComposableRecurrences.test_adjoint)
```
"""
function test_adjoint end

@doc raw"""
Time the gradient of the recurrence `r` by each route its pure steps can
take, after checking that the routes agree.

The gradient is of a weighted sum of the recurrence's output,

```math
\ell = \langle w, y \rangle, \qquad y = r(x; h),
```

in the recurrence's parameters, its input ``x`` and its history ``h``,
where ``w`` holds fixed weights of the shape of ``y``.
The routes are

- `step_pullback`: the rule with each
  [`ComposableRecurrences.step_pullback`](@ref) as written, when a modifier
  of `r` has one;
- `local derivative`: the rule with every pure
  [`ComposableRecurrences.step`](@ref) differentiated by one forward-mode
  pass, any `step_pullback` hidden;
- `plain AD`: `backend` on the whole of
  [`ComposableRecurrences.NoAdjoint`](@ref)`(r)`, without the rule.

Each route is timed through `backend` on host arrays.
The first two are also timed as the rule's forward and reverse pass alone,
on host arrays and on each device.

Before any time is taken, each `step_pullback` must pass the `step`
component of [`ComposableRecurrences.PieceInterface`](@ref) at the first
outputs and the starting state.
The rule must pass [`ComposableRecurrences.test_adjoint`](@ref) where
`backend` has a method, and the gradients of the routes must agree at
`rtol`; a failed check throws.

The method is defined when `ADTypes` and `DifferentiationInterface` are
loaded.

# Arguments
- `backend`: the AD backend, an `ADTypes` type.
- `r`: the recurrence.
- `x`: its input.

# Keyword arguments
- `history`: the history of the call.
- `devices`: a NamedTuple of functions, each moving an operator or an
  array to a device, named as the rows are labelled.
- `seconds`: the time spent on each row, whose fastest call is reported.
- `rtol`: the relative tolerance of the gradient comparison, by default
  the square root of the machine epsilon of the number type of `x`:
  `1.5e-8` for `Float64` and `3.5e-4` for `Float32`.
- `io`: where the table is printed, or `nothing`.

# Returns
A vector of rows `(; route, array, via, time_ns, allocs, bytes)`, where
`via` is the backend or `"rule passes"`.

# Examples
```julia
using ComposableRecurrences, ADTypes, DifferentiationInterface, Mooncake
CR = ComposableRecurrences
struct Scale{A}
    a::A
end
CR.isstateless(::Scale) = true
CR.step(::Scale, θ, v, s) = (θ.a * v, nothing)
function CR.step_pullback(::Scale, θ, v, s, v̄′, s̄′)
    return θ.a * v̄′, nothing, (; a = v * v̄′)
end
r = Recurrence(fill(0.1, 10); modifiers = (Scale(0.9),))
CR.gradient_routes(
    AutoMooncake(; config = nothing), r, fill(1.1, 100); history = ones(10)
)
```
"""
function gradient_routes end
