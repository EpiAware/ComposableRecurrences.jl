# == Roles ==

@doc raw"""
The role of an operator's whole call, `forward(op, Run(), args...; kwargs...)`,
which returns `(y, cache)`; calling the operator lowers to it.

For inputs ``u`` (the call's arguments and the operator's fields) it
computes the output over the call's times ``t = t_0, \dots, t_1``,

```math
y = f_{\mathrm{op}}(u), \qquad y = (y_{t_0}, \dots, y_{t_1}),
```

with ``f_{\mathrm{op}}`` the maths of the operator, a [`Recurrence`](@ref)
or a [`Convolution`](@ref); `cache` holds what the reverse pass needs, such
as the [`ComposableRecurrences.State`](@ref).
It is the role an operator is asked about, as in
`uses_adjoint(op, Run())` and `PieceInterface` with `role = Run()`.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
r = Recurrence([0.5, 0.5])
y, cache = CR.forward(r, CR.Run(), fill(1.1, 4); history = ones(2))
round.(y; digits = 3)

# output

4-element Vector{Float64}:
 1.1
 1.155
 1.24
 1.317
```
"""
struct Run end

@doc raw"""
The role of one step of a whole-step modifier, in
`forward!(m, Step(), v, s, t)` and `pullback!(grads, m, Step(), v, s, t)`.

At absolute time ``t`` the modifier ``M`` maps the values and its state to
new ones,

```math
(v', s') = M(v, s, t), \qquad v, v' \in \mathbb{R}^S,
```

where ``v`` holds one value per [stratum](@ref PerStratum), ``S`` is the
number of strata, ``s`` is the state after the previous step and ``s'`` the
state after this one.
`forward!` overwrites `v` and `s` with ``v'`` and ``s'``.
`pullback!` overwrites the cotangents of ``v'`` and ``s'`` in `grads.v` and
`grads.s` with those of ``v`` and ``s``, and adds those of the modifier's
parameters into `grads.piece`.
A modifier with a [`ComposableRecurrences.step`](@ref) method has no method
for this role.

# Arguments
- `v`: the values, one per stratum.
- `s`: the state, of [`ComposableRecurrences.nstate`](@ref) entries.
- `t`: the absolute time.
- `grads`: `(; piece, v, s)`, for `pullback!`.

Each method takes these arguments untyped and returns `nothing`.
[Steps across strata](@ref extending-roles) shows a modifier written with
this role.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
v, s = [2.0, 3.0], [0.0, 0.0]
CR.forward!(CR.Redistribute([0.9 0.2; 0.1 0.8]), CR.Step(), v, s, 1)
round.(v; digits = 2), round.(s; digits = 2)

# output

([2.4, 2.6], [0.6, 0.2])
```
"""
struct Step end

@doc raw"""
The role of the starting state of a whole-step modifier, in
`forward!(m, Init(), s, history)` and
`pullback!(grads, m, Init(), s, history)`.

It sets the state before the first step of a call that starts at time
``t_0``,

```math
s_{t_0 - 1} = I_M(h), \qquad h = (y_{t_0 - m}, \dots, y_{t_0 - 1}),
```

where ``I_M`` is the modifier's map, ``y`` the output and ``h`` the whole
history, of length ``m``.
`forward!` writes the state into `s`; without a method the state is zero.
`pullback!` reads the cotangent of the state in `grads.s`, adds that of the
history into `grads.history` and those of the modifier's parameters into
`grads.piece`.
A modifier with a [`ComposableRecurrences.step`](@ref) method starts its
state with [`ComposableRecurrences.init`](@ref) and has no method for this
role.

# Arguments
- `s`: the state, of [`ComposableRecurrences.nstate`](@ref) entries.
- `history`: the history, a vector for one stratum or a matrix of strata by
  time.
- `grads`: `(; piece, s, history)`, for `pullback!`.

Each method takes these arguments untyped and returns `nothing`.
[Steps across strata](@ref extending-roles) gives the roles side by side.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
struct Carried end
function CR.forward!(::Carried, ::CR.Init, s, history)
    s .= sum(history)
    return nothing
end
function CR.forward!(::Carried, ::CR.Step, v, s, t)
    v .+= s
    return nothing
end
function CR.pullback!(grads, ::Carried, ::CR.Step, v, s, t)
    grads.s .+= grads.v
    return nothing
end
function CR.pullback!(grads, ::Carried, ::CR.Init, s, history)
    grads.history === nothing || (grads.history .+= sum(grads.s))
    return nothing
end
r = Recurrence([1.0]; modifiers = (Carried(),))
r(1.0; history = [1.0, 2.0], stop = 3)

# output

3-element Vector{Float64}:
  5.0
  8.0
 11.0
```
"""
struct Init end

@doc raw"""
The role of a coupling: `forward!(C, Pressure(), q, p, t)` writes into `q`
the mixing of the per-stratum kernel convolutions `p` at absolute time `t`,
and returns `nothing`.
A coupling with a [`ComposableRecurrences.couple`](@ref) method has this
`forward!` from it.

For the built-in couplings

```math
q_{t,i} = \sum_{j=1}^{S} K_{t,ij}\, p_{t,j},
```

where ``p_{t,j}`` is stratum ``j``'s kernel convolution of its past values,
``q_{t,i}`` the pressure on stratum ``i`` and ``K_{t,ij}`` the weight of
stratum ``j`` in stratum ``i``, with ``S`` [strata](@ref PerStratum).
`λ * I` gives ``K_{t,ij} = \lambda \delta_{ij}``, a matrix `C` gives
``K_{t,ij}`` = `C[i, j]` at every ``t``, and a [`TimeVarying`](@ref)
coupling gives ``K_{t,ij}`` = `C.x[i, j, t]`.
To add a coupling, define a type and add this method; it may compute any
``q_t`` from ``p_t`` and ``t``.
Add a [`ComposableRecurrences.pullback!`](@ref) method for a
[rule](@ref extending-coupling).

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
q = zeros(2)
CR.forward!([0.9 0.1; 0.2 0.8], CR.Pressure(), q, [1.0, 2.0], 1)
q

# output

2-element Vector{Float64}:
 1.1
 1.8
```
"""
struct Pressure end

# == The role functions ==

@doc raw"""
Run operator `op` over a whole call, returning `(y, cache)`.

This is the [`ComposableRecurrences.Run`](@ref) role: calling the operator
lowers to `forward(op, Run(), args...; kwargs...)`.
For inputs ``u`` it computes

```math
y = f_{\mathrm{op}}(u),
```

with ``f_{\mathrm{op}}`` the operator's own maths, and `cache` holds what
the reverse pass needs.
Couplings and whole-step modifiers write their outputs in place through
[`ComposableRecurrences.forward!`](@ref) instead.

# Arguments
- `op`: the operator.
- `role`: `Run()`.
- `args`: the call's arguments.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
y, cache = CR.forward(Convolution([0.5, 0.5]), CR.Run(), [1.0, 2.0, 3.0])
y

# output

3-element Vector{Float64}:
 0.5
 1.5
 2.5
```
"""
function forward end

@doc raw"""
Run `x` in `role` on primal arguments `args`, writing the outputs in place.

For the role's inputs ``u`` it computes its outputs

```math
o = f_{\mathrm{role}}(u),
```

with ``f_{\mathrm{role}}`` the map of the role:
[`ComposableRecurrences.Step`](@ref) a modifier step
``(v, s) \mapsto (v', s')``,
[`ComposableRecurrences.Init`](@ref) an initial state from the history,
[`ComposableRecurrences.Pressure`](@ref) a coupling ``q_t = K_t p_t`` and
[`ComposableRecurrences.Trace`](@ref) a modifier's record
``r_t = R_M(v_t, s_{t-1}, v'_t, s_t)``.
The outputs are written into the leading array arguments, and the method
returns `nothing`; returning anything else is an error.
To extend the package with a coupling, or with a modifier whose step
reads every stratum at once, define a type and add this method for its
[role](@ref extending-roles):
[`ComposableRecurrences.Step`](@ref) and [`ComposableRecurrences.Init`](@ref)
for a modifier, [`ComposableRecurrences.Pressure`](@ref)
for a coupling and [`ComposableRecurrences.Trace`](@ref) for a modifier's
record.
A modifier that acts on each stratum, or each group of strata, separately
defines [`ComposableRecurrences.step`](@ref) instead, and has no method
here.

# Arguments
- `x`: the coupling or whole-step modifier.
- `role`: `Step()`, `Init()`, `Pressure()` or `Trace()`.
- `args`: the role's arguments.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
struct Shared{T}
    b::T
end
function CR.forward!(m::Shared, ::CR.Step, v, s, t)
    v .+= m.b * sum(v)
    return nothing
end
CR.islinear(::Shared) = true
r = Recurrence([0.5, 0.5]; modifiers = (Shared(1.0),))
r(1.0; history = ones(2), stop = 4)

# output

4-element Vector{Float64}:
 2.0
 3.0
 5.0
 8.0
```
"""
function forward! end

@doc raw"""
Accumulate the reverse pass of [`ComposableRecurrences.forward!`](@ref) for
`x` in `role`.

For `forward!` computing outputs ``o = f(u, \theta)`` from inputs ``u`` and
the object's parameters ``\theta``, given the output cotangent ``\bar o``
(the gradient of a scalar loss with respect to ``o``) it adds

```math
\bar u \mathrel{+}= \Big(\frac{\partial o}{\partial u}\Big)^{\top} \bar o,
\qquad
\bar\theta \mathrel{+}=
\Big(\frac{\partial o}{\partial \theta}\Big)^{\top} \bar o .
```

`grads` is a NamedTuple: `grads.piece` holds ``\bar\theta``, mirroring the
object's parameters (or is `nothing`), and the other fields are named after
the role's arguments.
Output cotangents are read on entry and input cotangents accumulated; a
buffer `forward!` updated in place is overwritten with the cotangent of its
incoming value.
It returns `nothing`.
The [mirror](@ref extending-mirror) `grads.piece` has one entry per field:
a `Ref` for a float scalar, an array of the same shape for a float array
and `nothing` for a field held constant.
An operator's native rule calls a method whose `grads` and arguments after
the role are untyped, as only such a method sets
[`ComposableRecurrences.uses_adjoint`](@ref).
Without one, the whole operator takes plain AD, unless the object is
declared [linear](@ref ComposableRecurrences.islinear).
A modifier written as a pure [`ComposableRecurrences.step`](@ref) needs no
`pullback!`: the rule takes its
[local derivative](@ref adjoint-local-step).

# Arguments
- `grads`: the cotangents, `(; piece, ...)`, with `piece` the mirror of
  `x`'s parameters.
- `x`: the operator, coupling or whole-step modifier.
- `role`: the role.
- `args`: the primal arguments `forward!` was given.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
C = [0.9 0.1; 0.2 0.8]
grads = (; piece = zeros(2, 2), q = [1.0, 0.0], p = zeros(2))
CR.pullback!(grads, C, CR.Pressure(), nothing, [1.0, 2.0], 1)
grads.p, grads.piece

# output

([0.9, 0.1], [1.0 2.0; 0.0 0.0])
```
"""
function pullback! end

@doc raw"""
The role of a map's local derivative at one entry: the partial derivatives
of a [`Derived`](@ref) map or a [`ComposableRecurrences.Transform`](@ref)
map at its arguments, given its value there.

For a map ``y = f(x_1, \dots, x_n)`` of scalars,
`pullback!(grads, f, Local(), y, x...)` returns the partial derivatives
```math
\left(\frac{\partial f}{\partial x_1}, \dots,
\frac{\partial f}{\partial x_n}\right),
```
one per argument and shaped as it is: a `Transform` map `f(v, θ)` with a
tuple or NamedTuple `θ` returns `(∂f/∂v, ∂f/∂θ)`, the second shaped as
`θ`.
`y` is the map's value there, from the forward pass.
`grads` holds no cotangents for this role.
The operators look for the method at the types of the arguments they pass,
so it should accept any `Real` arguments.
Without one the partials come from a local forward-mode derivative.
A composition `f ∘ g` takes the chain rule over the partials of `f` and `g`.
The package's rules for `min` and `max` give the first argument the
cotangent on a tie, so a tie can differ from `ForwardDiff`'s convention,
which also varies between its versions.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
# A logistic hazard of the sum of its arguments, whose derivative reads its
# value.
struct LogisticSum end
(::LogisticSum)(a, b) = inv(1 + exp(-(a + b)))
function CR.pullback!(grads, ::LogisticSum, ::CR.Local, y, a, b)
    d = y * (1 - y)
    return d, d
end
h = CR.Derived(LogisticSum(), [-2.0, -1.0], 0.5)
cdf = TimeVarying(1 - CR.Survival(h), CR.Primary())
round.(CR.kernel_weights(cdf, 1); digits = 3)

# output

2×1 Matrix{Float64}:
 0.182
 0.491
```
"""
struct Local end

# Without a method for `f`, a map has no local rule, and the operators take
# the forward-mode derivative.
pullback!(grads, f, ::Local, y, xs...) = nothing

# Whether `f` has a local rule at arguments of the types of `xs`: decided
# from the inferred type of its `pullback!`, so it folds at compile time,
# also when `f` itself does not infer. A rule counts only when it cannot
# return `nothing`, so an inferred union with the fallback, or a rule whose
# result does not infer, takes the forward-mode derivative instead.
function _has_local(f::F, xs::X) where {F, X <: Tuple}
    Y = Core.Compiler.return_type(f, X)
    return _is_rule(Core.Compiler.return_type(pullback!, _local_sig(F, Y, X)))
end
_is_rule(R) = R !== Union{} && !(Nothing <: R)
# The signature as a constant, so the check folds without building the type
# at run time.
@generated function _local_sig(::Type{F}, ::Type{Y}, ::Type{X}) where {F, Y, X}
    return Tuple{typeof((;)), F, Local, Y, fieldtypes(X)...}
end

# The value of `f` at `xs` and its partial derivatives there: from its local
# rule when it has one, or from one local forward-mode evaluation.
@inline function _value_and_partials(f, xs::Tuple)
    return _value_and_partials(Val(_has_local(f, xs)), f, xs)
end
@inline function _value_and_partials(::Val{true}, f, xs::Tuple)
    y = f(xs...)
    return y, _local_partials(f, y, xs)
end
@inline function _value_and_partials(::Val{false}, f, xs::Tuple)
    return _forward_value_and_derivative(f, xs)
end
# The same with the value the forward pass computes, `f(xs...)` on the plain
# arguments, where a caller reads it: a forward-mode evaluation's value can
# differ from it in the last bits.
@inline function _primal_and_partials(f, xs::Tuple)
    return _primal_and_partials(Val(_has_local(f, xs)), f, xs)
end
@inline function _primal_and_partials(::Val{true}, f, xs::Tuple)
    return _value_and_partials(Val(true), f, xs)
end
@inline function _primal_and_partials(::Val{false}, f, xs::Tuple)
    return f(xs...), last(_forward_value_and_derivative(f, xs))
end
# The partials at `xs`, given the value `y` there.
@inline _local_partials(f, y, xs::Tuple) = pullback!((;), f, Local(), y, xs...)
@inline _partials(f, xs::Tuple) = last(_value_and_partials(f, xs))

# A composition takes the chain rule, each function's partials from its own
# rule or a forward-mode evaluation of it alone.
@inline function pullback!(grads, c::ComposedFunction, ::Local, y, xs::Real...)
    v, ∂v = _value_and_partials(c.inner, xs)
    ∂y = only(_partials_at(Val(_has_local(c.outer, (v,))), c.outer, y, (v,)))
    return map(d -> ∂y * d, ∂v)
end
@inline _partials_at(::Val{true}, f, y, xs) = _local_partials(f, y, xs)
@inline function _partials_at(::Val{false}, f, y, xs)
    return last(_forward_value_and_derivative(f, xs))
end

# The package's own local rules.
pullback!(grads, ::typeof(identity), ::Local, y, a::Real) = (one(a),)
pullback!(grads, ::typeof(+), ::Local, y, a::Real, b::Real) = (one(a), one(b))
pullback!(grads, ::typeof(-), ::Local, y, a::Real, b::Real) = (one(a), -one(b))
pullback!(grads, ::typeof(-), ::Local, y, a::Real) = (-one(a),)
pullback!(grads, ::typeof(*), ::Local, y, a::Real, b::Real) = (b, a)
pullback!(grads, ::typeof(/), ::Local, y, a::Real, b::Real) = (inv(b), -a / b^2)
pullback!(grads, ::typeof(exp), ::Local, y, a::Real) = (y,)
pullback!(grads, ::typeof(log), ::Local, y, a::Real) = (inv(a),)
# The smaller or larger argument takes the cotangent, and the first on a tie,
# as the local forward-mode derivative gives.
function pullback!(grads, ::typeof(min), ::Local, y, a::Real, b::Real)
    return a <= b ? (one(a), zero(b)) : (zero(a), one(b))
end
function pullback!(grads, ::typeof(max), ::Local, y, a::Real, b::Real)
    return a >= b ? (one(a), zero(b)) : (zero(a), one(b))
end

# == Modifier traits ==

@doc raw"""
Return whether modifier `m` acts on each stratum separately: whether its
[`ComposableRecurrences.blocks`](@ref) is `(1, 1)`.

A pointwise modifier's step factorises over the ``S``
[strata](@ref PerStratum): at absolute time ``t``, stratum ``i``'s new
value and state depend only on its own,

```math
(v'_i, s'_i) = M_i(v_i, s_i, t), \qquad i = 1, \dots, S .
```

It follows from `blocks`, which is the trait to define.

# Arguments
- `m`: the modifier.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
CR.ispointwise(CR.Transform(clamp, 0.0, 1.0)), CR.ispointwise(nothing)

# output

(true, false)
```
"""
ispointwise(m) = blocks(m) === (1, 1)

@doc raw"""
Return whether `m` can go in the `modifiers` of a [`Recurrence`](@ref).

It is `true` for the built-in modifiers, for a type with a
[`ComposableRecurrences.step`](@ref) method and for a whole-step type with a
[`ComposableRecurrences.forward!`](@ref) method for
[`ComposableRecurrences.Step`](@ref),

```math
\operatorname{ismodifier}(m) =
    \big[\, m \text{ has a step } (v, s) \mapsto (v', s') \,\big],
```

and `false` for anything else, such as a depletion form, which is a draw
inside a [`ComposableRecurrences.Depletion`](@ref).
It follows from the type of `m`, so it costs nothing per call, and a caller
can accept a user's own modifier without listing types.

# Arguments
- `m`: any object.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
struct Halve end
CR.isstateless(::Halve) = true
CR.step(::Halve, θ, v, s) = (v / 2, s)
CR.ismodifier(Halve()), CR.ismodifier(CR.Depletion(9.0)), CR.ismodifier(0.5)

# output

(true, true, false)
```
"""
ismodifier(m) = _canonical(m) || _has_whole_step(m)

@doc raw"""
Return the group shape of modifier `m`: `(nv, ns)`, its values and state
entries per group, or `nothing` when its step reads the whole vectors.

A modifier with `(nv, ns)` holds ``n_v`` pools of ``G`` groups each in its
values and ``n_s`` in its state, pool by pool: with ``S = n_v G`` strata,
value ``(i - 1) G + g`` is pool ``i`` of group ``g`` and state entry
``(j - 1) G + g`` is state pool ``j`` of group ``g``.
Its step factorises over groups: at absolute time ``t``, group ``g``'s new
values and state depend only on its own,

```math
\big(v'_{1:n_v,\,g},\ s'_{1:n_s,\,g}\big) =
M_g\big(v_{1:n_v,\,g},\ s_{1:n_s,\,g},\ t\big),
\qquad g = 1, \dots, G .
```

`(1, 1)` is a pointwise modifier ([`ComposableRecurrences.ispointwise`](@ref)),
whose groups are the strata, and the default for a modifier with a
[`ComposableRecurrences.step`](@ref) method, which gets each stratum's value
and state as scalars.
Any other shape is blockwise: the modifier's `step` gets the tuple of group
`g`'s ``n_v`` values and the tuple of its ``n_s`` state entries, and returns
the new tuples.
The group step reads parameters at group `g`, so a [`PerStratum`](@ref)
parameter has ``G`` entries.
`blocks` should follow from the type of `m`, not from the value of a field,
so the loops are compiled for its shape; a shape read from a field is known
only at run time.
[`ComposableRecurrences.ispointwise`](@ref) and
[`ComposableRecurrences.nstate`](@ref) follow from it.
The default is `(1, 1)` for a modifier with a `step` method and `nothing`
for any other.
Groups of different sizes, such as the patches of
[`ComposableRecurrences.Allocate`](@ref), are a value of the modifier, so
its `blocks` is `nothing`.

# Arguments
- `m`: the modifier.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
weights = (S = 1, V = 0.3)
leaky = CR.Depletion(100.0, CR.Hazard(; weights); pools = (:S, :V))
CR.blocks(leaky), CR.blocks(CR.Transform(clamp, 0.0, 1.0)), CR.blocks(nothing)

# output

((1, 2), (1, 1), nothing)
```
"""
blocks(m) = _canonical(m) ? (1, 1) : nothing

@doc raw"""
Return whether a modifier with [`ComposableRecurrences.blocks`](@ref) `(1, 1)`
receives and returns 1-tuples `(v,)` and `(s,)` in
[`ComposableRecurrences.init`](@ref), [`ComposableRecurrences.step`](@ref),
[`ComposableRecurrences.step_pullback`](@ref) and
[`ComposableRecurrences.trace`](@ref), instead of scalars.

The default is `false`.
Declare `ComposableRecurrences.tuple_blocks(::MyModifier) = true` for a
modifier type with several group shapes, so that one set of methods serves
them all.

# Arguments
- `m`: the modifier.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
CR.tuple_blocks(CR.Transform(clamp, 0.0, 1.0))

# output

false
```
"""
tuple_blocks(m) = false

@doc raw"""
Return the number of state entries modifier `m` keeps for `S`
[strata](@ref PerStratum), from its [`ComposableRecurrences.blocks`](@ref).

The recurrence allocates each modifier's state ``s`` with

```math
|s| = n(m, S), \qquad
n(m, S) = \begin{cases} n_s S / n_v & \text{for blocks } (n_v, n_s), \\
S & \text{otherwise}, \end{cases}
```

passes it to the modifier's [`ComposableRecurrences.Init`](@ref) and
[`ComposableRecurrences.Step`](@ref), and checks a resumed state against it.
A pointwise modifier keeps one entry per stratum, and a `Depletion` with two
pools keeps the first pool then the second, ``n(m, S) = 2S``.
Of the built-ins with `blocks` `nothing`, an
[`ComposableRecurrences.Allocate`](@ref) with imports keeps its import
pattern as well.

# Arguments
- `m`: the modifier.
- `S`: the number of strata.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
weights = (S = 1, V = 0.3)
leaky = CR.Depletion(100.0, CR.Hazard(; weights); pools = (:S, :V))
CR.nstate(CR.Transform(clamp, 0.0, 1.0), 3), CR.nstate(leaky, 3)

# output

(3, 6)
```
"""
nstate(m, S) = _blocks_nstate(_blocks(m), S)

@doc raw"""
Return how many rows each top-level parameter field of a whole-step modifier
`m` has in a call over `S` strata, or `nothing` to skip the check.

A row is one entry of a [`PerStratum`](@ref) or one row of a
`TimeVarying(PerStratum(x))`.
Before its [`ComposableRecurrences.Init`](@ref), each call checks

```math
\operatorname{rows}(x_f) = r(m, S) \quad \text{for each such field } f,
```

where ``x_f`` is the field and ``r(m, S)`` this count, and throws a
`DimensionMismatch` that names a field that fails.
Pointwise and blockwise modifiers ignore it: their rows follow from
[`ComposableRecurrences.blocks`](@ref).

# Arguments
- `m`: the modifier, with `blocks(m) === nothing`.
- `S`: the number of strata in the call.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
struct Mix{A}
    a::A
end
function CR.forward!(m::Mix, ::CR.Step, v, s, t)
    v .*= CR.param.(Ref(m.a), eachindex(v), t)
    return nothing
end
function CR.pullback!(grads, m::Mix, ::CR.Step, v, s, t)
    ā = CR.cotangent(grads.piece, :a)
    for k in eachindex(v)
        CR.add_param!(ā, m.a, grads.v[k] * v[k], k, t)
        grads.v[k] *= CR.param(m.a, k, t)
    end
    return nothing
end
CR.param_rows(::Mix, S) = S
r = Recurrence([0.5]; modifiers = (Mix(PerStratum([1.0, 2.0])),))
r(ones(3, 2); history = ones(3, 1))

# output

ERROR: DimensionMismatch: a has 2 rows, expected 3
```
"""
param_rows(m, S) = nothing
_blocks_nstate(::Nothing, S) = S
_blocks_nstate(::Val{B}, S) where {B} = B[2] * _ngroups(Val(B), S)

@doc raw"""
Return whether `forward!` of coupling or modifier `x` is linear in its input
and does not read the time.

For a coupling this is `forward!(C, Pressure(), q, p, t)` linear in `p`;
for a whole-step modifier ([`ComposableRecurrences.blocks`](@ref) `nothing`,
neither pointwise nor blockwise) with no state of its own, it is
`forward!(m, Step(), v, s, t)` linear in `v`.
Either is then a matrix ``A`` with

```math
q = A p \quad \text{or} \quad v' = A v,
```

for every ``t``.
A [`Recurrence`](@ref) call builds ``A`` once, from `forward!` on the
``S`` basis vectors, and runs the built-in dense coupling, or a dense step,
in its place, so the gradient takes the built-in's `pullback!` and the
outer AD differentiates the ``S`` calls of `forward!`.
A `forward!` written as a matrix product, such as `mul!(q, C.K, p)`, then
gives a gradient close to the built-in's; one written as scalar loops is
differentiated loop by loop, so a `pullback!` of its own is still faster.
A type with its own `pullback!` for the role keeps it, as does a call
through [`ComposableRecurrences.NoAdjoint`](@ref).
Declare it from the type, `ComposableRecurrences.islinear(::MyType) = true`,
so the route folds.
[`ComposableRecurrences.PieceInterface`](@ref) checks the declaration.
The default is `false`.

# Arguments
- `x`: the coupling or modifier.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
struct Mix{M}
    K::M
end
function CR.forward!(C::Mix, ::CR.Pressure, q, p, t)
    q .= C.K * p
    return nothing
end
CR.islinear(::Mix) = true
r = Recurrence([0.5, 0.3]; coupling = Mix([0.9 0.1; 0.2 0.8]))
y = r(fill(1.1, 2, 4); history = ones(2, 2))
y ≈ Recurrence([0.5, 0.3]; coupling = [0.9 0.1; 0.2 0.8])(
    fill(1.1, 2, 4); history = ones(2, 2)
)

# output

true
```
"""
islinear(x) = false

@doc raw"""
Return whether modifier `m` leaves its state unchanged in its
[`ComposableRecurrences.Step`](@ref).

A stateless modifier's state after every step is the state it started
with,

```math
s_t = s_0, \qquad t = 1, \dots, T,
```

where ``s_t`` is the state after the step at time ``t`` and ``T`` the
number of steps.
Its [trace](@ref ComposableRecurrences.Trace) then has no rows, and the
reverse pass reads ``s_0`` in place of a record of the state per step.
The default is `false`; a modifier declares it for its type, and the
optional `stateless` component of
[`ComposableRecurrences.PieceInterface`](@ref) checks the declaration.

# Arguments
- `m`: the modifier.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
CR.isstateless(CR.Transform(clamp, 0.0, 1.0)), CR.isstateless(CR.Depletion(9.0))

# output

(true, false)
```
"""
isstateless(m) = false

@doc raw"""
Return whether modifier `m` acts on the solved value of a step with
`same_day`.

Such a step solves for its own output ``x``, with the modifiers before `m`,
``M``, inside the solve.
`m` and every modifier after it, ``M'``, then act once on the value it finds,

```math
x_t = M\big(\gamma_t \odot K_t (p_t + w_0 \odot x_t) + a_t\big), \qquad
y_t = M'(x_t),
```

and later steps read ``y_t``.
The default is `false`, where a modifier acts inside the solve.
Noise around a day's expected cases declares it for its type, so that the
noise is not spread wider by the cases it leads to on the same day.
Without `same_day` it changes nothing.

# Arguments
- `m`: the modifier.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
struct Noise{E}
    e::E
end
CR.isstateless(::Noise) = true
CR.step(::Noise, θ, v, s) = (v + θ.e, nothing)
CR.aftersolve(::Noise) = true
r = Recurrence([0.5]; same_day = 0.5, modifiers = (Noise(0.1),))
r(1.0; history = [1.0], stop = 1)     # 0.5 / (1 - 0.5) + 0.1

# output

1-element Vector{Float64}:
 1.1
```
"""
aftersolve(m) = false

@doc raw"""
Return the number of past outputs `x` reads from a recurrence's buffer,
before the current step.

A [`Recurrence`](@ref) keeps

```math
D = \max\big(L,\ d(\text{kernel}),\ d(\text{coupling}),\
    d(M_1), \dots, d(M_m)\big)
```

past outputs per stratum, where ``L`` is the kernel length, ``d`` is
`depth` and ``M_1, \dots, M_m`` are the modifiers.
The kernel reads the last ``L`` of them; the deeper rows are kept for
objects that read further back than the kernel.
A [`ComposableRecurrences.State`](@ref) holds the last ``D`` outputs, so a
resumed call reads the same past.
The default recurses by value through the fields of immutable structs,
tuples and named tuples and takes the largest.
Numbers, arrays, functions, mutable objects and operators (which keep
their own buffers) read nothing, ``d = 0``, so an object held inside an
array or a mutable struct is not counted.
Add a method for a type that reads the buffer.

# Arguments
- `x`: any object, such as a modifier, coupling or kernel.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
struct Window
    w::Int
end
CR.depth(x::Window) = x.w
x = (Window(5), (; a = Window(9), b = 1.0))
CR.depth(x), CR.depth(CR.Transform(clamp, 0.0, 1.0))

# output

(9, 0)
```
"""
depth(x) = _fields_depth(x)
depth(::Union{Number, AbstractArray, Nothing, Symbol, AbstractString}) = 0
depth(::Union{Type, Module, Function}) = 0

# The largest depth over the fields of `x`, unrolled so a concrete type
# infers. Each field is checked, so the maximum cannot hide a bad one; mutable
# objects are not walked, so a cycle or undefined field cannot stop a call.
@generated function _fields_depth(x)
    ismutabletype(x) && return 0
    calls = (
        :(isdefined(x, $i) ? _checked_depth(getfield(x, $i)) : 0)
            for i in 1:fieldcount(x)
    )
    return :(max(0, $(calls...)))
end

function _checked_depth(x)
    d = depth(x)
    d isa Integer && d >= 0 || throw(
        ArgumentError(
            "depth($(nameof(typeof(x)))) must be a non-negative integer; " *
                "got $(repr(d))"
        )
    )
    return Int(d)::Int
end

# == Step shapes ==

# `Val((nv, ns))` runs a group kernel per group, `nothing` a step per stratum
# or on the whole vectors; fixed by the type so it folds. A one-pool
# `Depletion` without a step of its own runs a pointwise shape on its kernel.
_blocks(m) = _static_blocks(blocks(m), tuple_blocks(m))
_static_blocks(::Nothing, ::Bool) = nothing
_static_blocks(b::Tuple, tb::Bool) = _group_shape(Val(b), Val(tb))
@noinline function _static_blocks(b, ::Bool)
    throw(
        ArgumentError(
            "blocks(m) is nothing or a tuple (nv, ns), got $(repr(b))"
        )
    )
end
@noinline function _static_blocks(b, tb)
    throw(
        ArgumentError(
            "tuple_blocks(m) must be a Bool, got $(repr(tb))"
        )
    )
end
_group_shape(::Val{(1, 1)}, ::Val{false}) = nothing
_group_shape(::Val{(1, 1)}, ::Val{true}) = Val((1, 1))
_group_shape(b::Val, ::Val) = b

# An execution choice, not `ispointwise`: a `Depletion` filling one pool is
# pointwise but runs a group kernel.
_strata_loop(m) = blocks(m) === (1, 1) && _blocks(m) === nothing

# The number of groups of a blockwise modifier over `S` strata, and the
# stratum layout (`Int` when unbatched, `_BatchedLayout` under `Batched`).
_batch_size(C) = nothing
struct _BatchedLayout
    G::Int
    Gb::Int
    Sb::Int
end
_ngroups_of(G::Int) = G
_ngroups_of(L::_BatchedLayout) = L.G
function _ngroups(::Val{B}, S) where {B}
    nv = _check_blocks(Val(B))
    rem(S, nv) == 0 || _strata_mismatch(nv, S)
    return S ÷ nv
end
function _group_layout(::Val{B}, S, coupling = nothing) where {B}
    nv = _check_blocks(Val(B))
    Sb = _batch_size(coupling)
    Sb === nothing && return _ngroups(Val(B), S)
    rem(Sb, nv) == 0 || _batch_strata_mismatch(nv, Sb)
    rem(S, Sb) == 0 || _strata_mismatch(Sb, S)
    Gb = Sb ÷ nv
    G = (S ÷ Sb) * Gb
    return _BatchedLayout(G, Gb, Sb)
end
@noinline function _strata_mismatch(nv, S)
    throw(
        DimensionMismatch(
            "a blockwise modifier with $nv value compartments needs a " *
                "multiple of $nv strata, got $S"
        )
    )
end
@noinline function _batch_strata_mismatch(nv, Sb)
    throw(
        DimensionMismatch(
            "a blockwise modifier with $nv value compartments needs a " *
                "multiple of $nv strata per batch, got $Sb"
        )
    )
end

# The value compartments of a group shape, after checking the shape.
function _check_blocks(::Val{B}) where {B}
    B isa Tuple{Int, Int} && B[1] >= 1 && B[2] >= 0 || throw(
        ArgumentError(
            "blocks(m) is (nv, ns) with integers nv >= 1 and ns >= 0, " *
                "got $(repr(B))"
        )
    )
    return B[1]
end

# == Method lookups ==

# Whether `f` has a method for arguments of the types `T`: the routes read
# this, so each must fold to a constant from the types, including inside a
# device kernel's compiler, and a method defined later must invalidate it.
# The signature is built when the method is generated, from types alone, and
# the lookup is the builtin `Core._hasmethod`, whose result the compiler
# folds and records a backedge for. The public `hasmethod(f, T)` builds the
# signature at run time, which a device kernel's compiler does not fold.
@generated function _hasmethod(f, ::Type{T}) where {T <: Tuple}
    sig = Tuple{f, fieldtypes(T)...}
    return :(Core._hasmethod($sig))
end

# == Steps by scope ==

# A modifier's shape checks against `S` strata, run once per call before its
# starting state and on a resumed state.
function _check_modifier_strata(m, S, coupling = nothing)
    B = _blocks(m)
    B === nothing || _group_layout(B, S, coupling)
    return nothing
end

# Whether a whole-step modifier has `forward!` and `pullback!` methods for a
# role, read from the method tables, so each folds at compile time and a new
# method invalidates it. A method counts when its arguments after the role
# are untyped.
function _has_whole_step(m)
    sig = Tuple{typeof(m), Step, Any, Any, Any}
    return _hasmethod(forward!, sig)
end
function _has_whole_pullback(m)
    sig = Tuple{Any, typeof(m), Step, Any, Any, Any}
    return _hasmethod(pullback!, sig)
end
function _has_whole_init(m)
    return _hasmethod(forward!, Tuple{typeof(m), Init, Any, Any})
end
function _has_whole_init_pullback(m)
    sig = Tuple{Any, typeof(m), Init, Any, Any}
    return _hasmethod(pullback!, sig)
end

# A modifier's starting state before the first step, at absolute time `t0`:
# a pure step's `init`, or a whole-step modifier's `forward!` for `Init()`
# and zero without one.
function _init!(m, s, history, t0, coupling = nothing)
    _canonical(m) && return _pure_init!(m, s, history, t0, coupling)
    _has_whole_init(m) || return _zero!(s)
    _written(m, forward!(m, Init(), s, history))
    return nothing
end
function _pure_init!(m, s, history, t0, coupling = nothing)
    _keeps_state(m) || return _zero!(s)
    _has_init(m) || _no_method(m, :init)
    return _init_states!(_blocks(m), m, s, history, t0, coupling)
end
function _zero!(s)
    fill!(s, zero(eltype(s)))
    return nothing
end
# Whether a pure step keeps a state, which its `init` starts.
_keeps_state(m) = _canonical(m) && !isstateless(m) && _has_entries(_blocks(m))
_has_entries(::Nothing) = true
_has_entries(::Val{B}) where {B} = B[2] > 0

# A step that keeps state has no default `init` or `trace`: a method the
# call cannot see, a typed one among them, is an error. Each entry gives
# the arguments after the modifier and the method that restores the default.
const _STATE_METHODS = (
    init = ("θ, history", "0 starts the state at zero"),
    trace = ("θ, v, s, v′, s′", "(s′,) records the state after the step"),
)
@noinline function _no_method(m, f::Symbol)
    name = nameof(typeof(m))
    args, default = _STATE_METHODS[f]
    call = "$f(::$name, $args)"
    throw(
        ArgumentError(
            "$name keeps state and has no $call: write it with $args " *
                "untyped ($call = $default), or declare " *
                "isstateless(::$name) = true if the step keeps no state"
        )
    )
end

# A pointwise modifier's step on stratum `k`, as new scalars: its pure
# `step` on its parameters read there. A built-in whose parameters are not
# its fields has its own method.
Base.@propagate_inbounds function _step(m, v, s, t, k)
    _canonical(m) || _no_step(m)
    return _pure_step(m, _theta(m, k, t), v, s)
end
# Its pullback: the cotangents of the step's inputs from those of its
# outputs, `grads.v` and `grads.s`.
Base.@propagate_inbounds function _step_pullback(grads, m, v, s, t, k)
    _canonical(m) || _no_step(m)
    return _pure_pullback(grads, m, v, s, t, k)
end

# A step writes its outputs in place and returns `nothing`; a returned
# value is an error.
@inline _written(m, ::Nothing) = nothing
@noinline function _written(m, x)
    throw(
        ArgumentError(
            "the step of $(nameof(typeof(m))) returned a $(typeof(x)); " *
                "forward! and pullback! write their outputs in place and " *
                "return nothing"
        )
    )
end

# A modifier without a step the operator can call. A method that types its
# arguments after the modifier or the role does not count, so that is said.
@noinline function _no_step(m)
    T = typeof(m)
    name = nameof(T)
    _typed_method(step, Tuple{T, Any, Any, Any}) && throw(
        ArgumentError(
            "step(::$name, θ, v, s) types its arguments after the " *
                "modifier; write θ, v and s untyped"
        )
    )
    _typed_method(forward!, Tuple{T, Step, Any, Any, Any}) && throw(
        ArgumentError(
            "forward!(::$name, ::Step, v, s, t) types its arguments after " *
                "the role; write v, s and t untyped"
        )
    )
    blocks(m) === nothing || throw(
        ArgumentError(
            "$name has blocks $(blocks(m)) and no step(m, θ, v, s)"
        )
    )
    throw(
        ArgumentError(
            "$name has neither step(m, θ, v, s) nor " *
                "forward!(m, Step(), v, s, t)"
        )
    )
end
# Whether `f` has a method that could apply to the call signature `sig`
# and none that applies to all of it.
_typed_method(f, sig) = !hasmethod(f, sig) && !isempty(methods(f, sig))

# The group `g` entries of `x`, compartment by compartment, as a tuple, and
# their write-back. Generated as straight-line indexing, which AD backends
# differentiate more cheaply than a closure or a recursion over the tuple.
@generated function _gather(x, ::Val{n}, G::Int, g) where {n}
    vals = Expr(:tuple, (:(x[$(i - 1) * G + g]) for i in 1:n)...)
    return :(Base.@_propagate_inbounds_meta; $vals)
end
@generated function _gather(x, ::Val{n}, L::_BatchedLayout, k) where {n}
    vals = Expr(:tuple, (:(x[base + $(i - 1) * L.Gb]) for i in 1:n)...)
    return quote
        Base.@_propagate_inbounds_meta
        b = (k - 1) ÷ L.Gb
        g = k - b * L.Gb
        base = b * L.Sb + g
        $vals
    end
end
@generated function _scatter!(x, xs::Tuple, G::Int, g)
    body = (:(x[$(i - 1) * G + g] = xs[$i]) for i in 1:fieldcount(xs))
    return Expr(
        :block, :(Base.@_propagate_inbounds_meta), body..., :(return x)
    )
end
@generated function _scatter!(x, xs::Tuple, L::_BatchedLayout, k)
    body = (
        :(x[base + $(i - 1) * L.Gb] = xs[$i]) for i in 1:fieldcount(xs)
    )
    return Expr(
        :block,
        :(Base.@_propagate_inbounds_meta),
        :(b = (k - 1) ÷ L.Gb),
        :(g = k - b * L.Gb),
        :(base = b * L.Sb + g),
        body...,
        :(return x),
    )
end
# The same along column `t` of a strata × time matrix, and along row `r` of
# a time × strata one, indexed in place: a view would not reach a device
# kernel's arrays on every backend.
@generated function _gather_column(x, t, ::Val{n}, G, g) where {n}
    vals = Expr(:tuple, (:(x[$(i - 1) * G + g, t]) for i in 1:n)...)
    return :(Base.@_propagate_inbounds_meta; $vals)
end
@generated function _scatter_column!(x, t, xs::Tuple, G, g)
    body = (:(x[$(i - 1) * G + g, t] = xs[$i]) for i in 1:fieldcount(xs))
    return Expr(
        :block, :(Base.@_propagate_inbounds_meta), body..., :(return x)
    )
end
@generated function _gather_row(x, r, ::Val{n}, G, g) where {n}
    vals = Expr(:tuple, (:(x[r, $(i - 1) * G + g]) for i in 1:n)...)
    return :(Base.@_propagate_inbounds_meta; $vals)
end
@generated function _scatter_row!(x, r, xs::Tuple, G, g)
    body = (:(x[r, $(i - 1) * G + g] = xs[$i]) for i in 1:fieldcount(xs))
    return Expr(
        :block, :(Base.@_propagate_inbounds_meta), body..., :(return x)
    )
end

# A blockwise modifier's step on group `g`, on the tuples of its values and
# state entries, and its pullback. A built-in whose parameters are not its
# fields has its own methods.
Base.@propagate_inbounds function _block_step(m, v::Tuple, s::Tuple, t, g)
    _canonical(m) || _no_step(m)
    return _pure_step(m, _theta(m, g, t), v, s)
end
Base.@propagate_inbounds function _block_back(
        grads, m, v::Tuple, s::Tuple, t, g
    )
    _canonical(m) || _no_step(m)
    return _pure_pullback(grads, m, v, s, t, g)
end

# A modifier's step on the whole vectors: per stratum, per group, or a
# whole-step modifier's own `forward!`. The strata and group loops run where
# the executor puts them, on a device too. The group step and its pullback
# are inlined at their calls: across a call boundary, plain reverse AD of
# the returned tuples was markedly slower, and the rule's reverse pass
# slightly slower.
_stage!(m, v, s, t, coupling = nothing) = _stage!(
    Val(_strata_loop(m)), m, v, s, t, coupling
)
function _stage!(::Val{true}, m, v, s, t, coupling = nothing)
    n = length(eachindex(v, s))
    _each!(_pointwise_body!, Serial(), v, n, n, v, s, m, t)
    return nothing
end
_stage!(::Val{false}, m, v, s, t, coupling = nothing) = _vector_step!(
    _blocks(m), m, v, s, t, coupling
)
function _pointwise_body!(k, v, s, m, t)
    v[k], s[k] = _step(m, v[k], s[k], t, k)
    return nothing
end
function _vector_step!(::Val{B}, m, v, s, t, coupling = nothing) where {B}
    layout = _group_layout(Val(B), length(v), coupling)
    G = _ngroups_of(layout)
    _each!(_group_body!, Serial(), v, G, G, v, s, m, t, Val(B), G, layout)
    return nothing
end
function _group_body!(g, v, s, m, t, ::Val{B}, G, layout) where {B}
    nv, ns = B
    vg, sg = _gather(v, Val(nv), layout, g), _gather(s, Val(ns), G, g)
    v′, s′ = @inline _block_step(m, vg, sg, t, g)
    _scatter!(v, v′, layout, g)
    _scatter!(s, s′, G, g)
    return nothing
end
function _vector_step!(::Nothing, m, v, s, t, coupling = nothing)
    _has_whole_step(m) || _no_step(m)
    _written(m, forward!(m, Step(), v, s, t))
    return nothing
end

# The step's pullback on the whole vectors, by the same scopes. Strata or
# groups that share a parameter add into stacked copies of its cotangent,
# which `_reduce!` sums.
function _vector_pullback!(grads, m, v, s, t, coupling = nothing)
    _strata_loop(m) && return _strata_pullback!(grads, m, v, s, t)
    return _split_pullback!(_blocks(m), grads, m, v, s, t, coupling)
end
function _split_pullback!(::Nothing, grads, m, v, s, t, coupling = nothing)
    _written(m, pullback!(grads, m, Step(), v, s, t))
    return nothing
end
function _split_pullback!(
        ::Val{B}, grads, m, v, s, t, coupling = nothing
    ) where {B}
    layout = _group_layout(Val(B), length(v), coupling)
    G = _ngroups_of(layout)
    accs = _accumulators(Serial(), v, G, G, _param_slots(grads.piece, m))
    _reduce_blocks!(
        _group_back!, accs, G, grads.v, grads.s, m, v, s, t, Val(B), G, layout
    )
    _reduce!(accs)
    return nothing
end
function _group_back!(
        gs, acc, v̄, s̄, m, v, s, t, ::Val{B}, G, layout
    ) where {B}
    nv, ns = B
    m̄ = _unown(acc)
    for g in gs
        gl = (;
            piece = m̄, v = _gather(v̄, Val(nv), layout, g),
            s = _gather(s̄, Val(ns), G, g),
        )
        vg, sg = _gather(v, Val(nv), layout, g), _gather(s, Val(ns), G, g)
        v̄g, s̄g = @inline _block_back(gl, m, vg, sg, t, g)
        _scatter!(v̄, v̄g, layout, g)
        _scatter!(s̄, s̄g, G, g)
    end
    return nothing
end
function _strata_pullback!(grads, m, v, s, t)
    v̄, s̄ = grads.v, grads.s
    n = length(eachindex(v, s, v̄, s̄))
    accs = _accumulators(Serial(), v, n, n, _param_slots(grads.piece, m))
    out = get(grads, :out, nothing)
    _reduce_blocks!(_strata_steps_back!, accs, n, v̄, s̄, m, v, s, t, out)
    _reduce!(accs)
    return nothing
end
function _strata_steps_back!(ks, acc, v̄, s̄, m, v, s, t, out)
    m̄ = _unown(acc)
    for k in ks
        g = _with_step_output((; piece = m̄, v = v̄[k], s = s̄[k]), out, k)
        @inbounds v̄[k], s̄[k] = _step_pullback(g, m, v[k], s[k], t, k)
    end
    return nothing
end
# The step's output at stratum `k`, for a pullback that reads it.
@inline _with_step_output(g, ::Nothing, k) = g
Base.@propagate_inbounds function _with_step_output(g, out, k)
    return merge(g, (; out = out[k]))
end

# == Modifier stages ==

# Run the modifiers in tuple order on the step's values, in place.
_stages!(::Tuple{}, ::Tuple{}, v, t, coupling = nothing) = nothing
function _stages!(ms::Tuple, states::Tuple, v, t, coupling = nothing)
    _stage!(first(ms), v, first(states), t, coupling)
    return _stages!(Base.tail(ms), Base.tail(states), v, t, coupling)
end
