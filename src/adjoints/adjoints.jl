# Calls route to the rule primitive `_ad` (the `Mooncake` and `Enzyme` rules
# in the extensions) when the operator uses its adjoint and every float is
# IEEE, otherwise to `_plain`, which the backend differentiates.

# == Operators ==

# An operator implements `forward(op, Run(), args...) -> (y, cache)` and
# `pullback!(grads, op, Run(), cache)`.
abstract type AbstractOperator end

@doc raw"""
An operator wrapper that the AD backend differentiates through its forward
loop, bypassing the operator's rule, the package's own reverse pass.

Called exactly like the wrapped operator, it computes the same output,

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
_invoke(op::AbstractOperator, route, args...) = adjoint_call(route, args...)
# Inlined so that a backend that differentiates the call builds no shadow of
# the keywords.
@inline function (op::AbstractOperator)(args...; kwargs...)
    return _invoke(op, op, args...; kwargs...)
end
@inline function (n::NoAdjoint)(args...; kwargs...)
    return _invoke(n.op, n, args...; kwargs...)
end
function forward(n::NoAdjoint, ::Run, args...; kwargs...)
    return forward(n.op, Run(), args...; kwargs...)
end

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
[`ComposableRecurrences.step`](@ref), and when `pullback!` has a method
for the type of `piece` and `role` whose other arguments are untyped, so
writing the method is enough.
The lookup is read from the types, so the route costs nothing per call.
A method with a typed `grads` or typed arguments is not found, apart from a
[blockwise](@ref ComposableRecurrences.blocks) group step's with
`v::Tuple, s::Tuple`; declare
`uses_adjoint(::T, role) = true` for any other, which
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
# `Core._hasmethod` folds at compile time, and a new method invalidates it.
_has_pullback(piece, role) = false
function _has_pullback(x, ::Run)
    return Core._hasmethod(Tuple{typeof(pullback!), Any, typeof(x), Run, Any})
end
function _has_pullback(x, ::Pressure)
    sig = Tuple{typeof(pullback!), Any, typeof(x), Pressure, Any, Any, Any}
    return Core._hasmethod(sig)
end
# A blockwise group step's or a depletion form's `pullback!` takes four
# arguments after the role, and a group step's may type the first two as
# tuples; a pointwise step's takes three.
function _has_pullback(x, ::Step)
    sig = Tuple{typeof(pullback!), Any, typeof(x), Step, Any, Any, Any, Any}
    tup = Tuple{typeof(pullback!), Any, typeof(x), Step, Tuple, Tuple, Any, Any}
    return Core._hasmethod(sig) || Core._hasmethod(tup) ||
        _has_vector_pullback(x) || _step_rule(x)
end
function _has_vector_pullback(x)
    return Core._hasmethod(Tuple{typeof(pullback!), Any, typeof(x), Step, Any, Any, Any})
end

# == Routing ==

# `_fit` refines the route per call for a `Recurrence` and is the constant
# `:one` otherwise, so the route folds. `Vararg{Any, N}` makes the routes
# specialise on the arguments.
adjoint_call(op, args...) = _route(_route_val(op, args...), op, args...)
# The hook gets the wrapper, so a backend tells it from the operator's own
# plain call.
function adjoint_call(n::NoAdjoint, args::Vararg{Any, N}) where {N}
    _gate(n, args...) && _plain_hook(n, args...)
    return _plain(n.op, args...)
end
function _route_val(op, args...)
    ok = _gate(op, args...) || _device_gate(op, args...)
    return Val(_type_adjoint(op) && ok ? :rule : :plain)
end

# The GPUArrays extension says which arrays live on a device
# (`_on_gpu`). Each part folds from the types, so the route stays a constant.
function _device_gate(op, args...)
    return _device_ready(op) && _any_on_gpu(args...) &&
        param_eltype((op, args)) <: _IEEEFloat
end
_any_on_gpu() = false
_any_on_gpu(x, rest...) = _on_gpu(x) || _any_on_gpu(rest...)
# Whether `x` lives on a GPU; the GPUArrays extension says so for its
# arrays.
_on_gpu(x) = false
# Whether operator `op`'s reverse pass runs on a device; each operator file
# says so for the operators it can.
_device_ready(op) = false
# A ragged kernel is one flat vector and its column offsets on a device, so
# it takes the device rule as a dense kernel does. Change-point kernels are
# excluded: their pullbacks read segments on the host.
const _DeviceKernel = Union{
    AbstractVector, PerStratum,
    TimeVarying{<:Any, <:Union{AbstractMatrix, PerStratum, _Ragged}},
}
_type_adjoint(op) = uses_adjoint(op, Run())
_route(::Val{:plain}, op, args::Vararg{Any, N}) where {N} = _hooked_plain(op, args...)
function _route(::Val{:rule}, op, args::Vararg{Any, N}) where {N}
    _fit(op, args...) === :one && return _ad(op, args...)
    # `:none`: the rule does not fit this call, so it takes plain AD.
    return _hooked_plain(op, args...)
end
_fit(op, args...) = :one

# An operator with a keyword `forward` adds methods for its positional form.
_run_forward(op, args...) = forward(op, Run(), args...)
_run_pullback!(grads, op, cache) = pullback!(grads, op, Run(), cache)

_primal(op, args...) = first(_run_forward(op, args...))

# == Leaves for the rule ==

# The `Mooncake` rule passes each leaf to the `Enzyme` rule as its own
# argument, so `Enzyme` never shadows a struct holding an array and an active
# scalar: on Julia 1.11 it loses the scalar's cotangent there, a silent zero.
struct _ADLeaves{X} end
function (::_ADLeaves{X})(leaves::Vararg{Any, N}) where {X, N}
    return _primal(_rebuild_leaves(X, leaves)...)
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
    T <: Union{
        Base.IEEEFloat, AbstractArray, Integer, Symbol, AbstractString, Char,
        Type, Module, Ptr,
    } && return true
    return !isconcretetype(T) || ismutabletype(T) ||
        (fieldcount(T) == 0 && !Base.issingletontype(T))
end
function _path_expr(x, p)
    isempty(p) && return x
    return _path_expr(:(getfield($x, $(first(p)))), Base.tail(p))
end
# After its helpers: a generator sees only the methods defined before it.
@generated function _ad(op, args::Vararg{Any, N}) where {N}
    X = Tuple{op, args...}
    roots = (:op, (:(args[$i]) for i in 1:N)...)
    leaves = map(p -> _path_expr(roots[first(p)], Base.tail(p)), _leaf_paths(X))
    return :(_ADLeaves{$X}()($(leaves...)))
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
    return build(X)
end
# == Plain AD ==

_plain(op, args...) = _primal(op, args...)
# A no-op that the `Enzyme` extension's rule uses to warn of a gradient it
# can lose on Julia 1.11. The call boxes its arguments, so calls whose floats
# are not all IEEE, which no backend with a rule runs, skip it.
@noinline _plain_hook(op, args...) = (Base.donotdelete(op, args...); nothing)
function _hooked_plain(op, args::Vararg{Any, N}) where {N}
    _gate(op, args...) && _plain_hook(op, args...)
    return _plain(op, args...)
end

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
array of the same shape for a float array, and `nothing` for an integer,
range or function.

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
Base.@propagate_inbounds function add_cotangent!(x̄::NamedTuple{(:x,)}, v, idx...)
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
Test the rule of `piece` in `role` on the primal arguments
`args` with the AD `backend`'s own rule tester.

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

For an operator, `role` is [`ComposableRecurrences.Run`](@ref) and `args`
are its positional arguments.
Methods come from package extensions: `AutoMooncake` with `Mooncake` loaded
(`Mooncake.TestUtils.test_rule`) and `AutoEnzyme` with `EnzymeTestUtils`
loaded (`test_reverse`, with the operator active and constant).

# Arguments
- `backend`: an `AutoMooncake` or `AutoEnzyme` from ADTypes.
- `piece`: the operator.
- `role`: `Run()`.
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

Each is timed through `backend` on host arrays.
The first two are also timed as the rule's own forward and reverse pass,
which is what a backend calls, on host arrays and on each device in
`devices`.
A device compiler's own cost is not part of a time on `JLArray`s, which
run device code on the host.

Before any time is taken, each `step_pullback` is checked with the `step`
component of [`ComposableRecurrences.PieceInterface`](@ref),
[`ComposableRecurrences.test_adjoint`](@ref) runs where `backend` has a
method, and the gradients of the routes are compared at `rtol`.
A failed check throws, so no time is reported for a wrong rule.

The method comes from a package extension: load `ADTypes`,
`DifferentiationInterface` and the backend's package.

# Arguments
- `backend`: an ADTypes backend, such as `AutoMooncake(; config = nothing)`.
- `r`: the recurrence holding the modifiers.
- `x`: its input.

# Keyword arguments
- `history`: the history `r` is called with.
- `devices`: a NamedTuple of functions that move an operator or an array
  to a device, by name, such as `(; JLArray = a -> adapt(JLArray, a))`.
- `seconds`: the time spent on each row; the fastest call is kept.
- `rtol`: the tolerance of the comparison of the routes' gradients.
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
