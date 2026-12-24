# == The pure step ==

@doc raw"""
Return the new value and state `(v′, s′)` of modifier `m` at one stratum
and time, from its parameters `θ`, the value `v` and the state `s`.

A modifier with a `step` method is a pure step: at absolute time ``t``, for
each [stratum](@ref PerStratum) ``i``,

```math
(v'_i, s'_i) = M(\theta_{t,i}, v_i, s_i),
```

where ``v_i`` is the stratum's value when the modifier is reached,
``s_i`` its state after the previous step and ``\theta_{t,i}`` the
modifier's parameters there.
`θ` is a NamedTuple with one entry per field of `m`: a field that is a
[parameter](@ref ComposableRecurrences.param) is read at the stratum and
time, a tuple or NamedTuple of parameters entry by entry, and any other
field is passed as it is.
Read parameters from `θ`, where the derivative is taken: inside the step a
float parameter field of `m` holds no value, and arithmetic on it is an
`ArgumentError`.
Two kinds of modifier are not caught this way.
A float field declared with a concrete type, such as `a::Float64`, reads
as `NaN`, so a misread gives `NaN` output.
A mutable modifier is passed as it is, and a misread there is not caught.
The method takes `θ`, `v` and `s` untyped, allocates nothing and writes
nothing, so the same method runs in the host loops, under
[`ComposableRecurrences.Threaded`](@ref) and inside a device kernel.

`v` and `s` are scalars by default.
With [`ComposableRecurrences.blocks`](@ref) `(nv, ns)` the step acts on one
group of strata: `v` is the tuple of the group's ``n_v`` values, `s` the
tuple of its ``n_s`` state entries, and `θ` is read at the group.
A modifier declared [`ComposableRecurrences.isstateless`](@ref) gets
`s = nothing` and returns `(v′, nothing)`.

The reverse pass differentiates `step` with one forward-mode pass over
`(v, s, θ)`, or calls
[`ComposableRecurrences.step_pullback`](@ref) when the modifier has one.
[Extending the package](@ref extending) introduces the pure step.

# Arguments
- `m`: the modifier.
- `θ`: its parameters at this stratum, or group, and time.
- `v`: the value, or the tuple of a group's values.
- `s`: the state, the tuple of a group's state entries, or `nothing`.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
struct Smooth{A}
    a::A
end
CR.init(::Smooth, θ, history) = last(history)
function CR.step(::Smooth, θ, v, s)
    s′ = θ.a * s + (1 - θ.a) * v
    return s′, s′
end
r = Recurrence([0.5, 0.5]; modifiers = (Smooth(0.5),))
round.(r(1.2; history = ones(2), stop = 4); digits = 4)

# output

4-element Vector{Float64}:
 1.1
 1.18
 1.274
 1.3732
```
"""
function step end

@doc raw"""
Return the starting state of modifier `m` at one stratum, from its
parameters `θ` and the stratum's `history`.

For a modifier with a [`ComposableRecurrences.step`](@ref) method it sets
the state before the first step of the call,

```math
s_{t_0 - 1, i} = I_M(\theta_{t_0,i}, h_i), \qquad
h_i = (y_{t_0 - m, i}, \dots, y_{t_0 - 1, i}),
```

where ``t_0`` is the call's first time, its `start`, ``h_i`` is the whole
history of stratum ``i``, a vector, and ``\theta_{t_0,i}`` the modifier's
parameters read at the stratum and that time.
A blockwise modifier gets the tuple of its group's ``n_v`` histories and
returns the tuple of its ``n_s`` state entries, or one number for all of
them.
A modifier that keeps state has no default: a call is an `ArgumentError`
without this method, and `init(::M, θ, history) = 0` starts the state at
zero.
A modifier that keeps none declares
[`ComposableRecurrences.isstateless`](@ref).
The method takes `θ` and `history` untyped.
The reverse pass differentiates `init` in `θ` and the history with
forward-mode passes.

# Arguments
- `m`: the modifier.
- `θ`: its parameters at this stratum, or group, and the call's first time.
- `history`: the stratum's history, or the tuple of a group's histories.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
struct Carry end
CR.init(::Carry, θ, history) = sum(history)
CR.step(::Carry, θ, v, s) = (v + s, s / 2)
r = Recurrence([1.0]; modifiers = (Carry(),))
r(1.0; history = [1.0, 2.0], stop = 3)

# output

3-element Vector{Float64}:
 5.0
 6.5
 7.25
```
"""
function init end

@doc raw"""
Return the cotangents `(v̄, s̄, θ̄)` of the inputs of
[`ComposableRecurrences.step`](@ref) from the cotangents `v̄′` and `s̄′` of
its outputs.

For the step ``(v', s') = M(\theta, v, s)`` it computes

```math
\bar v = \frac{\partial v'}{\partial v} \bar v' +
    \frac{\partial s'}{\partial v} \bar s', \qquad
\bar s = \frac{\partial v'}{\partial s} \bar v' +
    \frac{\partial s'}{\partial s} \bar s', \qquad
\bar\theta = \Big(\frac{\partial v'}{\partial \theta}\Big)^{\top} \bar v' +
    \Big(\frac{\partial s'}{\partial \theta}\Big)^{\top} \bar s',
```

where ``\bar v'`` and ``\bar s'`` are the gradients of a scalar loss with
respect to the step's outputs.
`θ̄` is a NamedTuple with an entry for each differentiated parameter, named
as in `θ` and shaped as it is there; a parameter it leaves out gets no
cotangent.
The method is optional: without one the reverse pass takes the same
cotangents from one forward-mode pass over `(v, s, θ)`.
Write one only where it is measurably faster, and check it with the `step`
component of [`ComposableRecurrences.PieceInterface`](@ref).
`v`, `s`, `v̄′` and `s̄′` are shaped as in `step`: scalars, tuples for a
blockwise modifier, and `nothing` for the state of a stateless one.
A second method may also take the step's output `v′` as a last argument, to
reuse a costly function that the output holds.
It is called in place of the first where the reverse pass has the output, and
it returns the same cotangents.

# Arguments
- `m`: the modifier.
- `θ`, `v`, `s`: the arguments `step` was given.
- `v̄′`, `s̄′`: the cotangents of the step's outputs.
- `v′`: the first output of `step`, in the optional second method only.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
struct Scale{A}
    a::A
end
CR.isstateless(::Scale) = true
CR.step(::Scale, θ, v, s) = (θ.a * v, nothing)
function CR.step_pullback(::Scale, θ, v, s, v̄′, s̄′)
    return θ.a * v̄′, nothing, (; a = v * v̄′)
end
CR.step_pullback(Scale(2.0), (; a = 2.0), 3.0, nothing, 1.0, nothing)

# output

(2.0, nothing, (a = 3.0,))
```
"""
function step_pullback end

# No modifier is of this type: its methods keep the method tables of `init`
# and of `forward!` and `pullback!` for `Init()` from being empty, which a
# static analysis of the calls to them reads as an error.
struct _NoModifier end
init(::_NoModifier, θ, history) = false
forward!(::_NoModifier, ::Init, s, history) = nothing
pullback!(grads, ::_NoModifier, ::Init, s, history) = nothing

# Whether `m` is a pure step, has an `init`, has its own step pullback and
# has a `trace`: read from the method tables with `_hasmethod`, so each
# folds at compile time and a new method invalidates it. A method counts when
# its
# arguments after the modifier are untyped.
function _canonical(m)
    return _hasmethod(step, Tuple{typeof(m), Any, Any, Any})
end
_has_init(m) = _hasmethod(init, Tuple{typeof(m), Any, Any})
function _has_step_pullback(m)
    sig = Tuple{typeof(m), Any, Any, Any, Any, Any}
    return _hasmethod(step_pullback, sig)
end
# Whether its step pullback has a method that also takes the step's output,
# `step_pullback(m, θ, v, s, v̄′, s̄′, v′)`, so that a costly function the
# output holds is not evaluated again. A method with trailing `args...`
# takes any number of arguments, eight among them, and is not one: it was
# written for the six.
function _has_output_pullback(m)
    sig = Tuple{typeof(m), Any, Any, Any, Any, Any, Any}
    longer = Tuple{typeof(m), Any, Any, Any, Any, Any, Any, Any}
    return _hasmethod(step_pullback, sig) && !_hasmethod(step_pullback, longer)
end
function _has_trace(m)
    sig = Tuple{typeof(m), Any, Any, Any, Any, Any}
    return _hasmethod(trace, sig)
end

# == Parameters at a stratum and time ==

# Whether a field is a parameter, read through `param`; each parameter type
# says so beside its `param`. Any other field reaches the step as it is.
@inline _isparam(x) = _isparam_type(typeof(x))
_isparam_type(::Type) = false
_isparam_type(::Type{<:Real}) = true
_isparam_type(::Type{<:PerStratum{<:AbstractVector}}) = true
_isparam_type(::Type{<:TimeVarying{<:Any, <:AbstractVector}}) = true
_isparam_type(::Type{<:TimeVarying{<:Any, <:PerStratum}}) = true

Base.@propagate_inbounds function _read_param(x, k, t)
    return _isparam(x) ? param(x, k, t) : x
end
Base.@propagate_inbounds function _read_param(x::Tuple, k, t)
    return _tuple_map(@inline(y -> _read_param(y, k, t)), x)
end
Base.@propagate_inbounds function _read_param(x::NamedTuple{K}, k, t) where {K}
    return NamedTuple{K}(_read_param(values(x), k, t))
end

# The fields of `m` as a NamedTuple, each parameter read at stratum, or
# group, `k` and time `t`.
@generated function _theta(m, k, t)
    names = fieldnames(m)
    vals = map(names) do n
        :(_read_param(getfield(m, $(QuoteNode(n))), k, t))
    end
    return :(Base.@_propagate_inbounds_meta; NamedTuple{$names}(($(vals...),)))
end

# Add the cotangents `θ̄` of the parameters read at `(k, t)` into the mirror
# `m̄` of `m`. `θ̄` names the fields it holds a cotangent for; a name that
# is not a field of `m`, such as a depletion form's `N`, is left to the
# caller.
@generated function _add_theta!(m̄, m, θ̄::NamedTuple{K}, k, t) where {K}
    adds = map(filter(n -> hasfield(m, n), K)) do n
        q = QuoteNode(n)
        :(
            _add_leaf!(
                cotangent(m̄, $q), getfield(m, $q), getfield(θ̄, $q), k, t
            )
        )
    end
    return :(Base.@_propagate_inbounds_meta; $(adds...); nothing)
end
@inline _add_leaf!(x̄, x, g, k, t) = nothing
Base.@propagate_inbounds function _add_leaf!(x̄, x, g::Real, k, t)
    return _add_read!(x̄, x, g, k, t)
end
@inline _add_leaf!(x̄, x, g::Bool, k, t) = nothing
Base.@propagate_inbounds function _add_leaf!(
        x̄, x::Union{Tuple, NamedTuple}, g::Union{Tuple, NamedTuple}, k, t
    )
    ā = _arg_mirrors(x̄, x)
    ā === nothing && return nothing
    _add_leaves!(_by_position(ā), values(x), values(g), k, t)
    return nothing
end
@inline _add_leaves!(ā, ::Tuple{}, ::Tuple{}, k, t) = nothing
Base.@propagate_inbounds function _add_leaves!(ā, xs::Tuple, gs::Tuple, k, t)
    _add_leaf!(_head(ā), first(xs), first(gs), k, t)
    return _add_leaves!(_tail(ā), Base.tail(xs), Base.tail(gs), k, t)
end
# A parameter's cotangent goes through `add_param!`; a field that is not one
# has none.
Base.@propagate_inbounds function _add_read!(x̄, x, g, k, t)
    _isparam(x) && add_param!(x̄, x, g, k, t)
    return nothing
end

# == The modifier a step is given ==

# What a float parameter of a modifier holds inside its `step`, `init`,
# `step_pullback` and `trace`: no value, as the value is in `θ`, where the
# derivative is taken. Arithmetic on it is an error that says so.
struct _InTheta <: Real end
@noinline function _read_from_modifier()
    throw(
        ArgumentError(
            "a float parameter was read from the modifier inside its step; " *
                "read it from θ, as θ.a for a field a: the derivative is " *
                "taken in θ"
        )
    )
end
Base.promote_rule(::Type{_InTheta}, ::Type{<:Real}) = _read_from_modifier()
function Base.promote_rule(
        ::Type{_InTheta}, ::Type{Dual{T, V, N}}
    ) where {T, V, N}
    return _read_from_modifier()
end
Base.AbstractFloat(::_InTheta) = _read_from_modifier()
for f in (:+, :-, :*, :/, :^, :<, :<=)
    @eval Base.$f(::_InTheta, ::_InTheta) = _read_from_modifier()
end
for f in (:+, :-, :zero, :one, :inv, :abs)
    @eval Base.$f(::_InTheta) = _read_from_modifier()
end

# A field as a step sees it. `_nan` is for a type that cannot hold
# `_InTheta()`.
@inline _in_theta(x) = x
@inline _in_theta(::Real) = _InTheta()
@inline _in_theta(x::Integer) = x
@inline _in_theta(x::Union{Tuple, NamedTuple}) = map(_in_theta, x)
@inline _nan(x) = x
@inline _nan(x::AbstractFloat) = oftype(x, NaN)
@inline _nan(x::Union{Tuple, NamedTuple}) = map(_nan, x)
_in_theta_type(::Type{T}) where {T} = T
_in_theta_type(::Type{<:Real}) = _InTheta
_in_theta_type(::Type{T}) where {T <: Integer} = T
function _in_theta_type(::Type{T}) where {T <: Tuple}
    return Tuple{map(_in_theta_type, fieldtypes(T))...}
end
function _in_theta_type(::Type{NamedTuple{K, V}}) where {K, V}
    return NamedTuple{K, _in_theta_type(V)}
end

# The type of `M` whose fields are those of `_in_theta`: each such field's
# type is a type parameter of `M`, replaced here. `nothing` when a field is
# declared with a concrete type or a bound `_InTheta` does not meet.
function _in_theta_struct(::Type{M}) where {M}
    new = map(_in_theta_type, fieldtypes(M))
    W = Base.typename(M).wrapper
    body = Base.unwrap_unionall(W)
    params = Any[M.parameters...]
    for (declared, T) in zip(fieldtypes(body), new)
        j = findfirst(v -> v === declared, body.parameters)
        j === nothing || (params[j] = T)
    end
    N = try
        W{params...}
    catch
        return nothing
    end
    return fieldtypes(N) == new ? N : nothing
end

# The modifier its `step`, `init`, `step_pullback` and `trace` are given.
# A mutable modifier is passed as it is. After its helpers: a generator sees
# only the methods defined before it.
@generated function _in_step(m)
    n = fieldcount(m)
    (isstructtype(m) && !ismutabletype(m) && n > 0) || return :m
    N = _in_theta_struct(m)
    f, T = N === nothing ? (:_nan, m) : (:_in_theta, N)
    return Expr(:new, T, (:($f(getfield(m, $i))) for i in 1:n)...)
end

# == The step and its pullback on scalars ==

# A step returns the pair `(v′, s′)`; any other result is said at the call.
@inline _step_pair(m, r::Tuple{Any, Any}) = r
@noinline function _step_pair(m, r)
    throw(
        ArgumentError(
            "step(::$(nameof(typeof(m))), θ, v, s) returned a $(typeof(r)); " *
                "a step returns the new value and state, (v′, s′), with " *
                "nothing as the state of a stateless modifier"
        )
    )
end

# A stateless modifier's step gets no state and keeps the one it is given.
# The choice is a dispatch, so the step is compiled for the modifier's own
# type on either arm.
@inline _pure_step(m, θ, v, s) = _pure_step(Val(isstateless(m)), m, θ, v, s)
@inline function _pure_step(::Val{false}, m, θ, v, s)
    return _step_pair(m, @inline step(_in_step(m), θ, v, s))
end
@inline function _pure_step(::Val{true}, m, θ, v, s)
    v′, _ = _step_pair(m, @inline step(_in_step(m), θ, v, nothing))
    return v′, s
end

# The cotangents `(v̄, s̄, θ̄)` of a pure step: from its `step_pullback`, or
# from one dual pass over `(v, s, θ)`, without `θ` when `active` is false.
@inline function _pure_back(m, θ, v, s, v̄, s̄, active::Val)
    return _pure_back(Val(isstateless(m)), m, θ, v, s, v̄, s̄, active)
end
@inline function _pure_back(::Val{false}, m, θ, v, s, v̄, s̄, active::Val)
    return _pure_grads(m, θ, v, s, v̄, s̄, active)
end
@inline function _pure_back(::Val{true}, m, θ, v, s, v̄, s̄, active::Val)
    v̄0, _, θ̄ = _pure_grads(m, θ, v, nothing, v̄, nothing, active)
    return v̄0, s̄, θ̄
end
@inline function _pure_grads(m, θ, v, s, v̄, s̄, active::Val)
    _has_step_pullback(m) &&
        return @inline step_pullback(_in_step(m), θ, v, s, v̄, s̄)
    return _local_grads(m, θ, v, s, v̄, s̄, active)
end
@inline function _local_grads(m, θ, v, s, v̄, s̄, ::Val{true})
    ms = _in_step(m)
    f = @inline z -> @inline step(ms, z[3], z[1], z[2])
    return _dual_back(f, (v, s, θ), (v̄, s̄))
end
@inline function _local_grads(m, θ, v, s, v̄, s̄, ::Val{false})
    ms = _in_step(m)
    f = @inline z -> @inline step(ms, θ, z[1], z[2])
    v̄0, s̄0 = _dual_back(f, (v, s), (v̄, s̄))
    return v̄0, s̄0, (;)
end

# Whether a step's parameters take a cotangent: with a mirror, or when one
# reads the recurrence's outputs, whose cotangent goes to the buffer.
@inline _active(m̄, m) = Val(true)
@inline _active(::Nothing, m) = Val(_reads_outputs(m))

# A pure step's pullback at stratum, or group, `k`: the cotangents of its
# inputs, with those of its parameters added into the mirror.
Base.@propagate_inbounds function _pure_pullback(grads, m, v, s, t, k)
    θ = _theta(m, k, t)
    v̄, s̄, θ̄ = _pure_back_from(
        m, θ, v, s, grads, _active(grads.piece, m)
    )
    _add_theta!(grads.piece, m, θ̄, k, t)
    return v̄, s̄
end

# The pullback from the step's output where the operator gives it
# (`_wants_output`) and the step has a method that reads it.
@inline function _pure_back_from(m, θ, v, s, grads, active::Val)
    return _pure_back(m, θ, v, s, grads.v, grads.s, active)
end
@inline function _pure_back_from(
        m, θ, v, s, grads::NamedTuple{(:piece, :v, :s, :out)}, active::Val
    )
    _has_output_pullback(m) ||
        return _pure_back(m, θ, v, s, grads.v, grads.s, active)
    s′ = isstateless(m) ? nothing : s
    s̄′ = isstateless(m) ? nothing : grads.s
    v̄, s̄, θ̄ = @inline step_pullback(
        _in_step(m), θ, v, s′, grads.v, s̄′, grads.out
    )
    return v̄, isstateless(m) ? grads.s : s̄, θ̄
end

# == The starting state ==

# Stratum `k`'s history as a vector: a single series is its own.
struct _Row{T, A <: AbstractMatrix{T}} <: AbstractVector{T}
    h::A
    k::Int
end
@inline Base.size(r::_Row) = (size(r.h, 2),)
Base.@propagate_inbounds Base.getindex(r::_Row, i::Int) = r.h[r.k, i]
@inline _history_row(h::AbstractVector, k) = h
@inline _history_row(h::AbstractMatrix, k) = _Row(h, Int(k))
@generated function _history_rows(h, ::Val{n}, G::Int, g) where {n}
    return Expr(:tuple, (:(_history_row(h, $(i - 1) * G + g)) for i in 1:n)...)
end
@generated function _history_rows(h, ::Val{n}, L::_BatchedLayout, k) where {n}
    rows = Expr(
        :tuple, (:(_history_row(h, base + $(i - 1) * L.Gb)) for i in 1:n)...
    )
    return quote
        Base.@_propagate_inbounds_meta
        b = (k - 1) ÷ L.Gb
        g = k - b * L.Gb
        base = b * L.Sb + g
        $rows
    end
end

# A pure step's states from its `init`, per stratum or per group, with its
# parameters read at the call's first time `t0`; a number starts every
# entry of a group's state.
function _init_states!(::Nothing, m, s, history, t0, coupling = nothing)
    n = length(s)
    _each!(_init_body!, Serial(), s, n, n, s, m, history, t0)
    return nothing
end
function _init_body!(k, s, m, history, t0)
    θ = @inbounds _theta(m, k, t0)
    @inbounds s[k] = init(_in_step(m), θ, _history_row(history, k))
    return nothing
end
function _init_states!(
        ::Val{B}, m, s, history, t0, coupling = nothing
    ) where {B}
    nv, ns = B
    ns == 0 && return nothing
    G = length(s) ÷ ns
    layout = _group_layout(Val(B), nv * G, coupling)
    _each!(
        _init_group_body!, Serial(), s, G, G, s, m, history, Val(B), G, layout,
        t0
    )
    return nothing
end
function _init_group_body!(g, s, m, history, ::Val{B}, G, layout, t0) where {B}
    nv, ns = B
    rows = _history_rows(history, Val(nv), layout, g)
    x = init(_in_step(m), _theta(m, g, t0), rows)
    _scatter!(s, _init_entries(x, Val(ns)), G, g)
    return nothing
end
_init_entries(x::Tuple, ::Val{n}) where {n} = x::NTuple{n, Any}
_init_entries(x::Real, ::Val{n}) where {n} = ntuple(_ -> x, Val(n))
