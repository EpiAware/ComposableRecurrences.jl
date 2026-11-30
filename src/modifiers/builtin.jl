# == Parameters ==

# `grads.piece` mirrors fields: an array for a float array, a `Ref` for a
# float scalar, a NamedTuple for a wrapper, `nothing` without a cotangent.
# Every built-in modifier reads its parameters through `param`.


@doc raw"""
Return the value ``u_{t,k}`` of the modifier parameter `x` at stratum `k`
and absolute time `t`.

A parameter is one value ``x``, [`PerStratum`](@ref) giving ``x_k``,
[`TimeVarying`](@ref) giving ``x_t``, `TimeVarying(PerStratum(x))` giving
``x_{t,k}``, or a [`Derived`](@ref) parameter computed from these:

```math
u_{t,k} = \begin{cases}
x & \text{one value} \\
x_k & \text{per stratum} \\
x_t & \text{per time} \\
x_{t,k} & \text{per stratum and time} \\
f\big(a_{1,t,k}, \dots, a_{n,t,k}\big) & \text{derived},
\end{cases}
```

A [`Recent`](@ref) reads the recurrence's own recent outputs instead.
A modifier reads every parameter through `param`, and writes its cotangent
through [`ComposableRecurrences.add_param!`](@ref), so it accepts every
parameter form, including forms added later.

# Arguments
- `x`: the parameter.
- `k`: the stratum.
- `t`: the absolute time.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
x = TimeVarying(PerStratum([1.0 2.0; 3.0 4.0]))
CR.param(x, 2, 1), round(CR.param(2 * CR.Derived(sqrt, x), 2, 1); digits = 3)

# output

(3.0, 3.464)
```
"""
function param end

@doc raw"""
Add the cotangent `v` of the parameter `x`, read at stratum `k` and absolute
time `t`, into its mirror `x̄`.

For a scalar loss ``\ell`` and the value ``u_{t,k}`` read by
[`ComposableRecurrences.param`](@ref),

```math
\bar x \mathrel{+}= v\, \frac{\partial u_{t,k}}{\partial x},
\qquad v = \frac{\partial \ell}{\partial u_{t,k}},
```

so `v` lands in the entry `param` read, or, for a [`Derived`](@ref)
parameter, in each of its arguments by the chain rule.
A modifier's [`ComposableRecurrences.pullback!`](@ref) writes every
parameter's cotangent through `add_param!`, with `x̄` from
[`ComposableRecurrences.cotangent`](@ref), so it accepts every parameter
form.
A `nothing` mirror takes nothing for `x` itself, but a [`Recent`](@ref)
parameter still sends its cotangent to the outputs it read, so a pullback
calls `add_param!` for every parameter whatever its mirror.

# Arguments
- `x̄`: the mirror of `x`.
- `x`: the parameter.
- `v`: the cotangent of the value read.
- `k`: the stratum.
- `t`: the absolute time.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
x̄ = (; x = zeros(3))
CR.add_param!(x̄, TimeVarying([1.0, 2.0, 3.0]), 0.5, 1, 2)
x̄.x

# output

3-element Vector{Float64}:
 0.0
 0.5
 0.0
```
"""
function add_param! end

# A matrix has one reading as a parameter, strata × time, so it is wrapped
# here; a vector has two, so `_check_param` rejects it.
# Only the top-level entries of a tuple are wrapped.
_as_param(x) = x
_as_param(x::AbstractMatrix{<:Real}) = TimeVarying(PerStratum(x))
_as_params(θ::Union{Tuple, NamedTuple}) = map(_as_param, θ)
_as_params(θ) = _as_param(θ)

param(x::Real, k, t) = x
param(x::PerStratum, k, t) = x.x[k]
param(x::TimeVarying{<:Any, <:AbstractVector}, k, t) = x.x[t]
param(x::TimeVarying{<:Any, <:PerStratum}, k, t) = x.x.x[k, t]
param(x::AbstractArray, k, t) = _bare_param_error(x)
@noinline function _bare_param_error(x)
    throw(
        ArgumentError(
            "param reads a parameter wrapped as PerStratum(x) with one " *
                "value per stratum, TimeVarying(x) with one per time or " *
                "TimeVarying(PerStratum(x)) strata × time; got a bare " *
                _describe(x)
        )
    )
end
add_param!(x̄, ::Real, v, k, t) = add_cotangent!(x̄, v)
add_param!(x̄, ::PerStratum, v, k, t) = add_cotangent!(x̄, v, k)
function add_param!(x̄, ::TimeVarying{<:Any, <:AbstractVector}, v, k, t)
    return add_cotangent!(x̄, v, t)
end
function add_param!(x̄, ::TimeVarying{<:Any, <:PerStratum}, v, k, t)
    return add_cotangent!(x̄, v, k, t)
end

# Check a parameter's shape at construction.
_check_param(name, x::Real) = x
_check_param(name, x::PerStratum{<:AbstractVector}) = x
_check_param(name, x::TimeVarying{Secondary, <:AbstractVector}) = x
function _check_param(
        name, x::TimeVarying{Secondary, <:PerStratum{<:AbstractMatrix}}
    )
    return x
end
_check_param(name, x::TimeVarying{Primary}) = _primary_error(name, x)
# A bare vector could be one value per stratum or one per time, so the
# error names both.
_check_param(name, x::AbstractVector{<:Real}) = _vector_param_error(name, x)
_check_param(name, x) = _param_error(name, x)
@noinline function _vector_param_error(name, x)
    throw(
        ArgumentError(
            "$name is a vector, which could hold one value per stratum or " *
                "one per time: wrap it as PerStratum($name) or " *
                "TimeVarying($name). $(_param_forms(name)); got " *
                _describe(x)
        )
    )
end
@noinline function _param_error(name, x)
    throw(ArgumentError("$(_param_forms(name)); got $(_describe(x))"))
end
function _param_forms(name)
    return "$name is one value, PerStratum($name) with one per stratum, " *
        "TimeVarying($name) with one per time, " *
        "TimeVarying(PerStratum($name)) strata × time, or " *
        "Derived(f, args...) computed from other parameters, " *
        "Gather(p, rows) read at other rows of a parameter, or " *
        "Recent(w) read from the recurrence's outputs"
end

# Check a parameter against `S` strata.
_check_param_strata(name, x, S) = _check_rows(name, x, S, "strata")

# Check a modifier's per-stratum fields against the call's strata
# (pointwise), groups (blockwise) or declared rows (whole-step).
_check_modifier_params(m, S) = _check_modifier_params(m, blocks(m), S)
# A malformed `blocks` is reported where the state is sized.
_check_modifier_params(m, b, S) = nothing
function _check_modifier_params(m, ::Nothing, S)
    n = param_rows(m, S)
    n === nothing || _check_field_rows(m, n, "rows")
    return nothing
end
function _check_modifier_params(m, b::Tuple{Int, Int}, S)
    nv = first(b)
    # A count that is not a multiple of the group size is reported later.
    rem(S, nv) == 0 || return nothing
    _check_field_rows(m, S ÷ nv, nv == 1 ? "strata" : "groups")
    return nothing
end

# Each field against `n` rows, unrolled so fields with no wrapped parameter
# fold away. Mutable objects are not walked.
@generated function _check_field_rows(m, n, what)
    ismutabletype(m) && return :(nothing)
    calls = (
        :(_check_rows($(QuoteNode(fieldname(m, i))), getfield(m, $i), n, what))
            for i in 1:fieldcount(m)
    )
    return :($(calls...); nothing)
end

# `foreach` unrolls the pairs so each keeps its concrete type: in a `for` loop
# a pair is a `Union`, which an AD backend on Julia 1.11 cannot type.
function _zero_state!(s, params::Pair...)
    foreach(p -> _check_param_strata(first(p), last(p), length(s)), params)
    fill!(s, zero(eltype(s)))
    return nothing
end

# == Hazard ==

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
v, s = [2.0], [80.0]
CR.forward!(CR.Hazard(), CR.Step(), v, s, 100.0)
round.(v; digits = 3), round.(s; digits = 3)

# output

([1.584], [78.416])
```
"""
struct Hazard{A, W, I, O}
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

function forward!(form::Hazard, ::Step, v, s, N)
    α = _alpha(form)
    for k in eachindex(v, s)
        x = _hazard(v[k], s[k], N, α)
        e, em = _exp_neg(x)
        v[k], s[k] = -s[k] * em, s[k] * e
    end
    return nothing
end

function pullback!(grads, form::Hazard, ::Step, v, s, N)
    α = _alpha(form)
    ᾱs = cotangent(grads.piece, :α)
    for k in eachindex(v, s)
        ȳ, s̄′ = grads.v[k], grads.s[k]
        r = s[k] / N
        h = _power_m1(r, α)
        x = v[k] / N * h
        e, em = _exp_neg(x)
        x̄ = s[k] * e * (ȳ - s̄′)
        s̄ = -ȳ * em + s̄′ * e
        α == 1 || (s̄ += e * (ȳ - s̄′) * (α - 1) * x)
        ᾱ = _primal_value(r) <= 0 ? zero(x̄ * x) : _times_log(α, r, x̄ * x)
        grads.v[k], grads.s[k] = x̄ * h / N, s̄
        grads.N[k] += -x̄ * α * x / N
        add_cotangent!(ᾱs, ᾱ)
    end
    return nothing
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
v, s = [2.0], [80.0]
CR.forward!(CR.Floor(), CR.Step(), v, s, 100.0)
v, s

# output

([1.6], [78.4])
```
"""
struct Floor{A, W, I, O}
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

function forward!(form::Floor, ::Step, v, s, N)
    α = _alpha(form)
    for k in eachindex(v, s)
        r = s[k] / N
        f = max(_floor_power(max(r, zero(r)), α), oftype(r, _DEPLETION_FLOOR))
        y = f * v[k]
        v[k], s[k] = y, s[k] - y
    end
    return nothing
end

function pullback!(grads, form::Floor, ::Step, v, s, N)
    α = _alpha(form)
    ᾱs = cotangent(grads.piece, :α)
    for k in eachindex(v, s)
        ȳ, s̄′ = grads.v[k], grads.s[k]
        r = s[k] / N
        p = _floor_power(max(r, zero(r)), α)
        fl = oftype(p, _DEPLETION_FLOOR)
        ḡ = ȳ - s̄′
        if p > fl
            f̄ = ḡ * v[k]
            ᾱ = _primal_value(r) <= 0 ? zero(f̄ * p) : _times_log(α, r, f̄ * p)
            grads.v[k], grads.s[k] = ḡ * p, s̄′ + f̄ * α * _power_m1(r, α) / N
            grads.N[k] += -f̄ * α * p / N
            add_cotangent!(ᾱs, ᾱ)
        else
            grads.v[k] = ḡ * fl
        end
    end
    return nothing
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
_overflow(::Nothing) = _Drop()
function _overflow(x::Symbol)
    x === :stratum && return _ToStratum()
    x === :queue && return _Queue()
    return _bad_overflow(x)
end
_overflow(x) = _bad_overflow(x)
@noinline function _bad_overflow(x)
    throw(
        ArgumentError(
            "overflow is nothing, :queue or :stratum, got " * _describe(x)
        )
    )
end
_overflow_name(::_Drop) = nothing
_overflow_name(::_ToStratum) = :stratum
_overflow_name(::_Queue) = :queue

# `true` is the default exponent of one.
const _ExponentForm = Union{Hazard, Floor}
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
_unit_exponent(α) = α
_unit_exponent(α::Bool) = α ? nothing : α
_check_exponent(α::Union{Nothing, Real}) = α
@noinline function _check_exponent(α)
    throw(
        ArgumentError(
            "the heterogeneity exponent is a number or nothing, got " *
                _describe(α)
        )
    )
end

# A built-in form's arguments as a draw, and the form without them, which
# a draw holds; a form of another type is drawn from the first pool alone.
_draw_args(form) = (nothing, nothing, _Drop())
_draw_args(form::_ExponentForm) = (form.weights, form.into, form.overflow)
_bare(form) = form
_bare(form::_ExponentForm) = typeof(form).name.wrapper(form.α)

# Printed as written.
function Base.show(io::IO, form::_ExponentForm)
    show(io, typeof(form).name.wrapper)
    print(io, "(")
    form.α === nothing || print(io, form.α)
    _show_draw_args(io, form)
    print(io, ")")
    return nothing
end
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

# The population: any parameter, read at each step's stratum and time.
_population(N) = _float_param(_check_param(:N, _as_param(N)))

# A form is a type with an in-place Step on one-entry views, for a scalar
# `N` of any real type or of one float type.
function _check_form(form::F) where {F}
    _is_form(F) || throw(
        ArgumentError(
            "$(_describe(form)) is not a draw or a Flow: a draw's form " *
                "implements forward!(form, Step(), v, s, N), writing v and s " *
                "in place, and the population N comes first"
        )
    )
    return nothing
end
_is_form(x) = _is_form(typeof(x))
function _is_form(::Type{F}) where {F}
    return _form_step_for(F, Real) || _form_step_for(F, Float64) ||
        _form_step_for(F, Float32)
end
# A modifier's step takes the same arguments, with the time in place of
# `N`, so the default vector step, which takes any type, is not a form's.
function _form_step_for(::Type{F}, ::Type{T}) where {F, T}
    V = _At{T, Base.RefValue{T}}
    sig = Tuple{F, Step, V, V, T}
    hasmethod(forward!, sig) || return false
    return Base.unwrap_unionall(which(forward!, sig).sig).parameters[2] !== Any
end

# The starting pool is per stratum, not over time.
_check_constant(name, x) = _check_param(name, x)
_check_constant(name, x::TimeVarying) = _not_constant_error(name, x)

_float_param(x::Real) = float(x)
_float_param(x::PerStratum) = PerStratum(float(x.x))
function _float_param(x::TimeVarying{I, <:AbstractArray}) where {I}
    return TimeVarying{I}(float(x.x))
end
function _float_param(x::TimeVarying{I, <:PerStratum}) where {I}
    return TimeVarying{I}(_float_param(x.x))
end

# An integer takes the population's float type, so it has a cotangent and a
# Float32 population stays Float32; a dual population gives its primal type,
# avoiding `log(0) * 0 = NaN`. `nothing` and `false` stay fixed.
_exponent_form(form, N) = form
function _exponent_form(form::F, N) where {F <: _ExponentForm}
    return typeof(form).name.wrapper(_exponent(form.α, N))
end
_exponent(α::Integer, N) = convert(float(_primal_type(param_eltype(N))), α)
_exponent(α::Bool, N) = α
_exponent(α, N) = α

# `true` for `nothing`: an exponent of exactly one that the powers below
# branch on, without a cotangent. A float exponent with an `isone` branch
# would still take its `log` term in reverse, so this fixed form is faster.
_alpha(form) = _alpha_value(form.α)
_alpha_value(::Nothing) = true
_alpha_value(α) = α

# A `Bool` exponent is fixed, so each power is a branch on it with no log term.
_share_power(r, α) = _pool_power(r, α - 1)
_share_power(r, α::Bool) = _power_m1(r, α)
_power_m1(r, α) = r^(α - 1)
_power_m1(r, α::Bool) = α ? one(r) : inv(r)
_floor_power(r, α) = r^α
_floor_power(r, α::Bool) = α ? r : one(r)
_times_log(α, r, c) = c * log(r)
_times_log(::Bool, r, c) = zero(c)
# The hazard's rate, `v / N` scaled by the share power. A `Bool` exponent
# of `true` scales by one, which dual numbers would still multiply out.
@inline _hazard(v, s, N, α) = v / N * _share_power(s / N, α)
@inline _hazard(v, s, N, α::Bool) = α ? v / N : v / N * inv(s / N)

# `expm1` below `1/2` keeps digits `1 - e^{-x}` would lose. A traced number
# would fix the branch when its trace is recorded, or reject it, so takes both.
_exp_neg(x) = (exp(-x), expm1(-x))
_exp_neg(x::AbstractFloat) = _exp_neg_branch(x)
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
_pool_power(r, e) = ifelse(r <= 0, ifelse(iszero(e), one(r), r), r)^e

# == Redistribute ==

@doc raw"""
A modifier that moves a share of each stratum's value to others through a
movement matrix whose columns sum to one, so the total is conserved.

For each [stratum](@ref PerStratum) ``i`` at absolute time ``t``,

```math
\begin{aligned}
s'_i &= \sum_{j \ne i} M_{t,ij}\, v_j, \\
v'_i &= M_{t,ii}\, v_i + s'_i = \sum_j M_{t,ij}\, v_j,
\end{aligned}
```

where ``v_i`` is the value entering the modifier, ``v'_i`` the value it
passes on, ``M_{t,ij}`` = `M[i, j]` the share of origin ``j``'s value that
is realised in destination ``i`` and ``s'_i`` the arrivals, kept as the
state.
The columns of ``M`` sum to one, so summing ``v'_i`` over ``i`` gives
``\sum_i v_i``; this is checked at `Init` to within the square root of the
machine epsilon.
With `leak = true` a column may sum to less than one, for a share lost on
the way.
`M` is an `S × S` matrix, or `TimeVarying` of an `S × S × T` array for
movement that changes over time; its entries are its parameters, and a
gradient with respect to anything they are built from flows through that
construction.

`Redistribute(K, ε)` builds ``M`` from a kernel ``K`` and an origin
intensity ``\varepsilon``: a share ``\varepsilon_q K_{pq}`` of origin ``q``'s
value is realised in ``p \ne q``, and the rest stays,

```math
M = I - \operatorname{diag}(\varepsilon \odot o)
    + K \operatorname{diag}(\varepsilon),
\qquad o_q = \sum_p K_{pq},
```

so ``M_{qq} = 1 - \varepsilon_q \sum_{p \ne q} K_{pq}`` whatever the
diagonal of ``K``, and every column of ``M`` sums to one.
So the derivative in ``K`` includes that column sum: ``K_{pq}``, for
``p \ne q``, moves ``M_{pq}`` by ``\varepsilon_q`` and ``M_{qq}`` by
``-\varepsilon_q``.
A movement written as ``M_{qq} = 1 - \varepsilon_q``, for a kernel whose
columns are taken to sum to one, has the same values on such kernels but a
gradient in ``K`` that differs by a constant down each column.
The two agree once ``K`` is built so that its columns sum to one, for
example by a softmax over each column.
`ε` is one value or a vector over origins, which gives a matrix, or an
origins × time matrix, which gives an `S × S × T` movement.
`PerStratum(ε)` and `TimeVarying(PerStratum(E))` are read as the vector and
the matrix they hold.
Any other [parameter](@ref ComposableRecurrences.param), such as
`TimeVarying(ε)` or one built with `Derived` or `Recent`, is read at each
step as ``\varepsilon_{t,q}``.
The movement is held as ``K`` and ``\varepsilon`` and read from them, so a
step costs one product with ``K`` and its reverse pass gives the cotangents
of ``K`` and ``\varepsilon`` without storing a matrix per time.

Place it before a [`ComposableRecurrences.Depletion`](@ref) to deplete each
stratum's pool by what it realises; a modifier sees
``\gamma_t \odot q_t + a_t``, the gain times the coupled pressure plus the add
input, so the `add` values move too.
The step is the coupling product ``M_t v``, and its reverse pass the
transposed product, ``\bar v = M_t^\top \bar v'`` and
``\bar M_t \mathrel{+}= \bar v' v^\top``.

# Arguments
- `M`: the movement matrix, `M[p, q]` the share of origin `q` realised in
  destination `p`.
- `K`: in place of `M`, the `S × S` kernel matrix, `K[p, q]` the weight
  from origin `q` to `p`.
- `ε`: with `K`, the origin intensity: one value, a vector over origins, an
  origins × time matrix, `PerStratum` or `TimeVarying(PerStratum)` of
  these, or any other parameter, read at each step.

# Keyword Arguments
- `leak`: `false` (the default), or `true` to allow columns summing to less
  than one.
  It sets the type parameter `L` of `Redistribute{L}`, so pass it as a
  literal, which is folded at compile time.
  For a flag read from a variable, `Redistribute{leak}(M)` names the type
  directly.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
movement = CR.Redistribute([0.0 0.3; 0.2 0.0], 0.1)
r = Recurrence([0.5, 0.5]; modifiers = (movement,))
y = r(fill(1.2, 2, 5); history = [1.0 1.0; 0.0 0.0])
round.(y; digits = 3)

# output

2×5 Matrix{Float64}:
 1.176  1.28  1.445  1.604  1.796
 0.024  0.04  0.067  0.095  0.131
```
"""
struct Redistribute{L, A}
    "The movement matrix, `M[p, q]` from origin `q` to destination `p`."
    M::A
    function Redistribute{L}(M::A) where {L, A}
        L isa Bool ||
            throw(ArgumentError("leak is true or false, got $(repr(L))"))
        _check_movement_shape(M)
        return new{L, A}(M)
    end
end
# A branch on a literal `leak` names the type parameter in each arm, so the
# call is inferred.
function Redistribute(M; leak::Bool = false)
    return leak ? Redistribute{true}(M) : Redistribute{false}(M)
end
# Julia 1.11 carries the literal `leak` through only with aggressive constant
# propagation.
Base.@constprop :aggressive function Redistribute(K, ε; leak::Bool = false)
    return Redistribute(_kernel_movement(K, ε); leak)
end
function ConstructionBase.constructorof(::Type{<:Redistribute{L}}) where {L}
    return Redistribute{L}
end

function _check_movement_shape(M::AbstractMatrix)
    size(M, 1) == size(M, 2) || throw(
        DimensionMismatch("M is $(size(M)), expected a square matrix")
    )
    return nothing
end
function _check_movement_shape(M::TimeVarying)
    _check_coupling_shape(M)
    size(M.x, 1) == size(M.x, 2) || throw(
        DimensionMismatch("M is $(size(M.x)), expected S × S × T")
    )
    return nothing
end
function _check_movement_shape(M)
    throw(
        ArgumentError(
            "M is an S × S matrix or TimeVarying of an S × S × T array, got " *
                _describe(M)
        )
    )
end

# The docstring of `Redistribute` gives the maths.
function _kernel_movement(K::AbstractMatrix, ε::Union{Real, AbstractVector})
    return _movement(K, _origins(ε))
end
function _kernel_movement(K::AbstractMatrix, ε::AbstractMatrix)
    return TimeVarying(_Movement(K, ε))
end
function _kernel_movement(K::AbstractMatrix, ε::PerStratum{<:AbstractVector})
    return _kernel_movement(K, ε.x)
end
function _kernel_movement(
        K::AbstractMatrix, ε::TimeVarying{<:Any, <:PerStratum{<:AbstractMatrix}}
    )
    return _kernel_movement(K, ε.x.x)
end
function _kernel_movement(K::AbstractMatrix, ε)
    return TimeVarying(_Movement(K, _check_param(:ε, ε)))
end
function _kernel_movement(K, ε)
    throw(
        ArgumentError(
            "Redistribute(K, ε) takes an S × S kernel matrix, got " *
                _describe(K)
        )
    )
end
_origins(ε::Real) = ε
_origins(ε::AbstractVector) = permutedims(ε)
function _movement(K, E)
    size(K, 1) == size(K, 2) || throw(
        DimensionMismatch("K is $(size(K)), expected a square matrix")
    )
    o = sum(K; dims = 1)
    return (axes(K, 1) .== permutedims(axes(K, 2))) .* (1 .- o .* E) .+ K .* E
end
# Returned for one intensity when `Ē` is `nothing`. A row of one entry is
# broadcast over every origin, so it gathers every origin's cotangent.
function _movement_back!(K̄, Ē, M̄, K, E)
    e = zero(eltype(M̄))
    for q in axes(K, 2)
        Eq = _origin_at(E, q)
        d = M̄[q, q]
        o = zero(eltype(K))
        a = zero(eltype(M̄))
        for p in axes(K, 1)
            o += K[p, q]
            a += M̄[p, q] * K[p, q]
            K̄[p, q] += (M̄[p, q] - d) * Eq
        end
        ē = a - d * o
        Ē === nothing ? (e += ē) : (Ē[1, _origin_column(E, q)] += ē)
    end
    return e
end
_origin_at(E::Real, q) = E
_origin_at(E::AbstractMatrix, q) = E[1, _origin_column(E, q)]
_origin_column(E, q) = size(E, 2) == 1 ? 1 : q

# Columns sum to one by construction. A struct, not an array, so the rules
# read its cotangent field by field; its loops beat building the `S × S × T`
# array on the primal and every AD backend (benchmark `materialised` arm).
struct _Movement{KT <: AbstractMatrix, ET}
    K::KT
    E::ET
    function _Movement(K::KT, E::ET) where {KT <: AbstractMatrix, ET}
        _check_movement_sizes(K, E)
        return new{KT, ET}(K, E)
    end
end
# The intensity is an origins × time matrix, or a parameter read at each
# origin and time (its strata are checked where the run's are known).
@noinline function _check_movement_sizes(K, E::AbstractMatrix)
    size(K, 1) == size(K, 2) == size(E, 1) || throw(
        DimensionMismatch(
            "K is $(size(K)) and ε is $(size(E)); expected S × S and S × T"
        )
    )
    return nothing
end
@noinline function _check_movement_sizes(K, E)
    size(K, 1) == size(K, 2) || throw(
        DimensionMismatch("K is $(size(K)), expected a square matrix")
    )
    return nothing
end
_intensity(E::AbstractMatrix, q, t) = E[q, t]
_intensity(E, q, t) = param(E, q, t)
_add_intensity!(Ē, E::AbstractMatrix, x, q, t) = add_cotangent!(Ē, x, q, t)
_add_intensity!(Ē, E, x, q, t) = add_param!(Ē, E, x, q, t)
_check_time(E::AbstractMatrix, t) = checkbounds(E, :, t)
_check_time(E, t) = nothing
_ntimes(E::AbstractMatrix) = size(E, 2)
_ntimes(E) = 1
Base.size(m::_Movement) = (size(m.K, 1), size(m.K, 2), _ntimes(m.E))
Base.size(m::_Movement, d::Integer) = size(m)[d]
Base.ndims(::_Movement) = 3
function _colsum(K, b)
    o = zero(eltype(K))
    for a in axes(K, 1)
        o += K[a, b]
    end
    return o
end
function Base.getindex(m::_Movement, p::Integer, q::Integer, t::Integer)
    e = _intensity(m.E, q, t)
    return (p == q) * (1 - e * _colsum(m.K, q)) + m.K[p, q] * e
end
_over_time(::_Movement) = true
_array(m::_Movement) = m
_extent(m::_Movement{<:AbstractMatrix, <:AbstractMatrix}) = size(m.E, 2)
_extent(m::_Movement) = nothing
# A movement covers the times its intensity does: an origins × time matrix
# its columns, a parameter whatever its own time-varying parts cover.
function _check_leaf(name, x::TimeVarying{Secondary, <:_Movement}, stop)
    E = x.x.E
    E isa AbstractMatrix && return _check_covers(name, size(E, 2), stop)
    return _check_times(name, E, stop)
end
_check_leaf(name, ::TimeVarying{Secondary, <:_Movement}, ::Nothing) = nothing
_check_coupling_shape(::TimeVarying{Secondary, <:_Movement}) = nothing
_check_columns(::_Movement, leak) = nothing
# With one stratum a movement of a kernel and an intensity is the identity
# whatever their values (`1 − ε o + K ε` with `o = K`), so nothing moves and
# neither has a gradient: the step passes the value on with no arrivals.
_stays(M) = false
_stays(M::TimeVarying{<:Any, <:_Movement}) = size(M.x.K, 1) == 1

# The step reads `M_t v = (1 − E_t ∘ o) ∘ v + K (E_t ∘ v)`, with each
# column's sum taken as the column is read.
function forward!(C::TimeVarying{Secondary, <:_Movement}, ::Pressure, q, p, t)
    (; K, E) = C.x
    _check_time(E, t)
    _check_pressure(K, q, p)
    fill!(q, zero(eltype(q)))
    for b in axes(K, 2)
        e = _intensity(E, b, t)
        w = e * p[b]
        o = zero(eltype(K))
        for a in axes(K, 1)
            q[a] += K[a, b] * w
            o += K[a, b]
        end
        q[b] += (1 - e * o) * p[b]
    end
    return nothing
end

# With `c = Kᵀ q̄`: `p̄ += E_t ∘ c + (1 − E_t ∘ o) ∘ q̄` and
# `Ē_t += p ∘ (c − o ∘ q̄)`; `K̄[a, b] += w_b (q̄_a − q̄_b)` with
# `w = E_t ∘ p`, the second term through the column sum.
function pullback!(
        grads, C::TimeVarying{Secondary, <:_Movement}, ::Pressure, q, p, t
    )
    X̄ = cotangent(grads.piece, :x)
    q̄, p̄ = grads.q, grads.p
    (; K, E) = C.x
    K̄, Ē = cotangent(X̄, :K), cotangent(X̄, :E)
    for b in axes(K, 2)
        c = zero(eltype(p̄))
        o = zero(eltype(K))
        e = _intensity(E, b, t)
        w = e * p[b]
        for a in axes(K, 1)
            c += K[a, b] * q̄[a]
            o += K[a, b]
            add_cotangent!(K̄, w * (q̄[a] - q̄[b]), a, b)
        end
        p̄[b] += e * c + (1 - e * o) * q̄[b]
        _add_intensity!(Ē, E, p[b] * (c - o * q̄[b]), b, t)
    end
    return nothing
end

# Entry `(a, b)` at `t` of the mirror of a movement's array: through `K`,
# `E` and, on the diagonal, the column sum of `K`.
_add_movement_entry!(::Nothing, X::_Movement, x, a, b, t) = nothing
function _add_movement_entry!(X̄, X::_Movement, x, a, b, t)
    e = _intensity(X.E, b, t)
    K̄ = cotangent(X̄, :K)
    add_cotangent!(K̄, x * e, a, b)
    Ē = cotangent(X̄, :E)
    _add_intensity!(Ē, X.E, x * (X.K[a, b] - (a == b) * _colsum(X.K, b)), b, t)
    if a == b
        for r in axes(X.K, 1)
            add_cotangent!(K̄, -x * e, r, b)
        end
    end
    return nothing
end

# Redistribute over a movement of a kernel and an intensity in one pass:
# column `b` adds `K[:, b] w_b` to the arrivals, finds its sum, and sets
# `v[b]` to its own share `M_bb v_b`; the arrivals then join.
function forward!(
        m::Redistribute{<:Any, <:TimeVarying{Secondary, <:_Movement}}, ::Step,
        v, s, t
    )
    _stays(m.M) && return (fill!(s, zero(eltype(s))); nothing)
    (; K, E) = m.M.x
    _check_time(E, t)
    _check_pressure(K, s, v)
    # Every movement steps forward as kernels on a device, though only those
    # `_device_modifier` admits reverse there: a call that takes plain AD
    # runs this forward step on the device too, so it must not index from
    # the host.
    _on_gpu(v) && return _device_movement_step!(K, E, v, s, t)
    fill!(s, zero(eltype(s)))
    for b in axes(K, 2)
        e = _intensity(E, b, t)
        w = e * v[b]
        o = zero(eltype(K))
        for a in axes(K, 1)
            s[a] += K[a, b] * w
            o += K[a, b]
        end
        s[b] -= K[b, b] * w
        v[b] = (1 - e * o) * v[b] + K[b, b] * w
    end
    for a in eachindex(v, s)
        v[a] += s[a]
    end
    return nothing
end

# On a device a thread per destination sums its arrivals into `s`, then a
# second kernel updates `v`, as every arrival reads the old `v`.
function _device_movement_step!(K, E::AbstractMatrix, v, s, t)
    S = length(v)
    _each!(_movement_arrivals!, Serial(), v, S, typemax(Int), s, K, E, v, t)
    _each!(_movement_keep!, Serial(), v, S, typemax(Int), v, s, K, E, t)
    return nothing
end
function _movement_arrivals!(a, s, K, E, v, t)
    acc = zero(eltype(s))
    @inbounds for b in axes(K, 2)
        b == a && continue
        acc += K[a, b] * (_intensity(E, b, t) * v[b])
    end
    @inbounds s[a] = acc
    return nothing
end
function _movement_keep!(a, v, s, K, E, t)
    e = _intensity(E, a, t)
    @inbounds v[a] = (1 - e * _colsum(K, a)) * v[a] + K[a, a] * (e * v[a]) +
        s[a]
    return nothing
end
# A parameter intensity can cost a pass over the strata per read, such as
# recent outputs read through a coupling, so a thread per origin reads it
# once per step into `e`, and the arrivals and the update read that.
function _device_movement_step!(K, E, v, s, t)
    S = length(v)
    e = similar(v)
    _each!(_movement_intensity!, Serial(), v, S, typemax(Int), e, E, t)
    _each!(_movement_arrivals!, Serial(), v, S, typemax(Int), s, K, e, v)
    _each!(_movement_keep!, Serial(), v, S, typemax(Int), v, s, K, e)
    return nothing
end
function _movement_intensity!(b, e, E, t)
    @inbounds e[b] = _intensity(E, b, t)
    return nothing
end
function _movement_arrivals!(a, s, K, e::AbstractVector, v)
    acc = zero(eltype(s))
    @inbounds for b in axes(K, 2)
        b == a && continue
        acc += K[a, b] * (e[b] * v[b])
    end
    @inbounds s[a] = acc
    return nothing
end
function _movement_keep!(a, v, s, K, e::AbstractVector)
    @inbounds ea = e[a]
    @inbounds v[a] = (1 - ea * _colsum(K, a)) * v[a] + K[a, a] * (ea * v[a]) +
        s[a]
    return nothing
end

# Its trace is its arrivals, the state after each step (the default).
_trace_is_state(::Redistribute) = true

# The matrix is checked against the strata, and its columns, once, here
# and on a resumed state, not on every step.
function forward!(m::Redistribute, ::Init, s, history)
    _check_modifier_strata(m, length(s))
    fill!(s, zero(eltype(s)))
    return nothing
end
function _check_modifier_strata(m::Redistribute{L}, S) where {L}
    _check_coupling(m.M, S)
    _check_columns(_movement_array(m.M), L)
    _check_intensity_strata(m.M, S)
    return nothing
end
_check_intensity_strata(M, S) = nothing
function _check_intensity_strata(M::TimeVarying{<:Any, <:_Movement}, S)
    E = M.x.E
    E isa AbstractMatrix || _check_param_strata(:ε, E, S)
    return nothing
end
# A step on device arrays reads the moves' entries in kernels, which a
# sparse matrix cannot give. Checked with the other inputs, before a fresh or
# a resumed run.
function _check_device_moves(h, modifiers)
    _on_gpu(h) && foreach(_device_moves, modifiers)
    return nothing
end
_device_moves(x) = nothing
_device_moves(m::Redistribute) = _device_moves(m.M)
function _device_moves(M::TimeVarying{<:Any, <:_Movement})
    _device_moves(M.x.K)
    _device_moves(M.x.E)
    return nothing
end
_device_moves(M::AbstractSparseMatrix) = _device_moves_error(M)
@noinline function _device_moves_error(M)
    throw(
        ArgumentError(
            "Redistribute on device arrays cannot read a sparse matrix, got " *
                "$(_describe(M)); move a dense copy to the device"
        )
    )
end
_movement_array(M::AbstractMatrix) = M
_movement_array(M::TimeVarying) = M.x
function _check_columns(A, leak)
    tol = sqrt(eps(float(_primal_type(eltype(A)))))
    lo, hi = _column_sum_range(A)
    ok = leak ? hi <= 1 + tol : (abs(lo - 1) <= tol && abs(hi - 1) <= tol)
    ok || _columns_error(leak, lo, hi)
    return nothing
end
@noinline function _columns_error(leak, lo, hi)
    hint = leak ? "" : " (or pass leak = true for columns that lose a share)"
    throw(
        ArgumentError(
            "every column of M must sum to " * (leak ? "at most one" : "one") *
                hint * "; the column sums range over $((lo, hi))"
        )
    )
end
# The smallest and largest column sums over every column (and time), but
# for any NaN sum, which passes (see `_meets`): one pass over a host
# array, a reduction elsewhere. Where every sum is NaN the range is one.
_column_sum_range(A) = _range_but_nan(sum(A; dims = 1))
# A `Diagonal`'s column sums are its diagonal, read without indexing it.
_column_sum_range(A::Diagonal) = _range_but_nan(A.diag)
function _column_sum_range(A::Array)
    cs = CartesianIndices(Base.tail(axes(A)))
    T = float(typeof(_colsum(A, first(cs))))
    lo, hi = T(Inf), T(-Inf)
    for c in cs
        o = _colsum(A, c)
        isnan(o) && continue
        lo, hi = min(lo, o), max(hi, o)
    end
    return _nan_free_range(lo, hi)
end
# The closures capture values, not a type, so a device kernel takes them.
function _range_but_nan(s)
    inf = float(eltype(s))(Inf)
    lo = mapreduce(x -> _unless_nan(x, inf), min, s)
    hi = mapreduce(x -> _unless_nan(x, -inf), max, s)
    return _nan_free_range(lo, hi)
end
_unless_nan(x, y) = isnan(x) ? y : oftype(y, x)
_nan_free_range(lo, hi) = lo > hi ? (one(lo), one(hi)) : (lo, hi)
pullback!(grads, ::Redistribute, ::Init, s, history) = nothing

# The product `s = M v`, then each stratum keeps its own share and the
# arrivals are what the others sent.
function forward!(m::Redistribute, ::Step, v, s, t)
    _stays(m.M) && return (fill!(s, zero(eltype(s))); nothing)
    forward!(m.M, Pressure(), s, v, t)
    S = length(eachindex(v, s))
    _each!(_redistribute_body!, Serial(), v, S, S, v, s, m.M, t)
    return nothing
end
function _redistribute_body!(p, v, s, M, t)
    kept = _diag_at(M, p, t) * v[p]
    v[p] = s[p]
    s[p] -= kept
    return nothing
end
_diag_at(M::AbstractMatrix, p, t) = M[p, p]
_diag_at(M::TimeVarying, p, t) = M.x[p, p, t]

# With `q̄ = v̄′ + s̄′`: `v̄ = Mᵀ q̄ − diag(M) ∘ s̄′` and
# `M̄ = q̄ vᵀ − diag(s̄′ ∘ v)`, the coupling's transposed product.
function pullback!(grads, m::Redistribute, ::Step, v, s, t)
    M = m.M
    v̄, s̄ = grads.v, grads.s
    _stays(M) && return (fill!(s̄, zero(eltype(s̄))); nothing)
    M̄ = cotangent(grads.piece, :M)
    # Only the moves `_device_modifier` admits reverse on a device.
    _on_gpu(v) && _device_modifier(m) &&
        return _device_redistribute_back!(M̄, M, v̄, s̄, v, t)
    for p in eachindex(v, v̄, s̄)
        s̄p = s̄[p]
        s̄[p] = v̄[p] + s̄p
        v̄[p] = -_diag_at(M, p, t) * s̄p
        _add_diag!(M̄, M, -s̄p * v[p], p, t)
    end
    pullback!((; piece = M̄, q = s̄, p = v̄), M, Pressure(), s̄, v, t)
    fill!(s̄, zero(eltype(s̄)))
    return nothing
end
# On a device a thread per stratum takes the diagonal's share, then the
# coupling's products run as on a device coupling.
function _device_redistribute_back!(M̄, M, v̄, s̄, v, t)
    _each!(
        _redistribute_back_body!, Serial(), v, length(v), typemax(Int),
        M̄, M, v̄, s̄, v, t
    )
    pullback!((; piece = M̄, q = s̄, p = v̄), M, Pressure(), s̄, v, t)
    fill!(s̄, zero(eltype(s̄)))
    return nothing
end
function _redistribute_back_body!(p, M̄, M, v̄, s̄, v, t)
    @inbounds s̄p = s̄[p]
    @inbounds s̄[p] = v̄[p] + s̄p
    @inbounds v̄[p] = -_diag_at(M, p, t) * s̄p
    _add_diag!(M̄, M, -s̄p * v[p], p, t)
    return nothing
end
_add_diag!(M̄, M::AbstractMatrix, x, p, t) = _add_entry!(M̄, M, x, p, p)
function _add_diag!(M̄, M::TimeVarying, x, p, t)
    return add_cotangent!(cotangent(M̄, :x), x, p, p, t)
end
function _add_diag!(M̄, M::TimeVarying{<:Any, <:_Movement}, x, p, t)
    return _add_movement_entry!(cotangent(M̄, :x), M.x, x, p, p, t)
end

# The same over a movement, fused with its `Pressure` pullback so no entry
# of `M` is rebuilt from its column sum. It must agree with the general
# pullback above through `_add_movement_entry!` and that `Pressure` pullback.
function pullback!(
        grads, m::Redistribute{<:Any, <:TimeVarying{Secondary, <:_Movement}},
        ::Step, v, s, t
    )
    v̄, s̄ = grads.v, grads.s
    _stays(m.M) && return (fill!(s̄, zero(eltype(s̄))); nothing)
    (; K, E) = m.M.x
    X̄ = cotangent(cotangent(grads.piece, :M), :x)
    K̄, Ē = cotangent(X̄, :K), cotangent(X̄, :E)
    _on_gpu(v) && _device_modifier(m) &&
        return _device_movement_back!(K̄, Ē, K, E, v̄, s̄, v, t)
    # `v̄` holds `s̄′` until its column is done, which reads it for the
    # diagonal.
    for p in eachindex(v, v̄, s̄)
        d = s̄[p]
        s̄[p] = v̄[p] + d
        v̄[p] = d
    end
    for b in axes(K, 2)
        e = _intensity(E, b, t)
        w = e * v[b]
        d = v̄[b]
        c = zero(eltype(v̄))
        o = zero(eltype(K))
        # The diagonal is read only when the state's cotangent asks for it.
        if iszero(d)
            for a in axes(K, 1)
                c += K[a, b] * s̄[a]
                o += K[a, b]
                add_cotangent!(K̄, w * (s̄[a] - s̄[b]), a, b)
            end
            v̄[b] = e * c + (1 - e * o) * s̄[b]
            ē = v[b] * (c - o * s̄[b])
        else
            xe = -d * v[b] * e
            for a in axes(K, 1)
                c += K[a, b] * s̄[a]
                o += K[a, b]
                add_cotangent!(K̄, w * (s̄[a] - s̄[b]) - xe, a, b)
            end
            add_cotangent!(K̄, xe, b, b)
            diag = -(1 - e * o + K[b, b] * e) * d
            v̄[b] = diag + e * c + (1 - e * o) * s̄[b]
            ē = v[b] * (c - o * s̄[b]) - d * v[b] * (K[b, b] - o)
        end
        _add_intensity!(Ē, E, ē, b, t)
    end
    fill!(s̄, zero(eltype(s̄)))
    return nothing
end

# Per origin `b`, one thread writes column `b` of `K̄`, `Ē[b, t]` and
# `v̄[b]`. Every thread reads `s̄`, so the swap runs first as its own kernel.
# The body is the host loop's second branch: with `d` zero it gives the
# first branch, so the device needs no `iszero(d)` check.
function _device_movement_back!(K̄, Ē, K, E, v̄, s̄, v, t)
    S = length(v)
    _each!(_movement_swap!, Serial(), v, S, typemax(Int), v̄, s̄)
    _movement_back_origins!(K̄, Ē, K, E, v̄, s̄, v, t, S)
    fill!(s̄, zero(eltype(s̄)))
    return nothing
end
function _movement_back_origins!(K̄, Ē, K, E::AbstractMatrix, v̄, s̄, v, t, S)
    _each!(
        _movement_back_body!, Serial(), v, S, typemax(Int),
        K̄, Ē, K, E, v̄, s̄, v, t
    )
    return nothing
end
# An intensity read from a parameter, such as a `Derived` of recent
# outputs, may add every origin's share into a cotangent they all share,
# such as a scale's. Blocks of origins add into stacked copies of those,
# while each origin still writes only its own column of the kernel's.
function _movement_back_origins!(K̄, Ē, K, E, v̄, s̄, v, t, S)
    slots = (; K̄ = _Owned(K̄), Ē = _param_slots(Ē, E))
    accs = _accumulators(Serial(), v, S, S, slots)
    _reduce_blocks!(_movement_back_blocks!, accs, S, K, E, v̄, s̄, v, t)
    _reduce!(accs)
    return nothing
end
function _movement_back_blocks!(bs, acc, K, E, v̄, s̄, v, t)
    (; K̄, Ē) = _unown(acc)
    for b in bs
        _movement_back_body!(b, K̄, Ē, K, E, v̄, s̄, v, t)
    end
    return nothing
end
function _movement_swap!(p, v̄, s̄)
    @inbounds d = s̄[p]
    @inbounds s̄[p] = v̄[p] + d
    @inbounds v̄[p] = d
    return nothing
end
function _movement_back_body!(b, K̄, Ē, K, E, v̄, s̄, v, t)
    e = _intensity(E, b, t)
    @inbounds w, d = e * v[b], v̄[b]
    c = zero(eltype(v̄))
    o = zero(eltype(K))
    xe = -d * w
    @inbounds for a in axes(K, 1)
        c += K[a, b] * s̄[a]
        o += K[a, b]
        add_cotangent!(K̄, w * (s̄[a] - s̄[b]) - xe, a, b)
    end
    add_cotangent!(K̄, xe, b, b)
    @inbounds diag = -(1 - e * o + K[b, b] * e) * d
    @inbounds v̄[b] = diag + e * c + (1 - e * o) * s̄[b]
    @inbounds ē = v[b] * (c - o * s̄[b]) - d * v[b] * (K[b, b] - o)
    _add_intensity!(Ē, E, ē, b, t)
    return nothing
end

@implements PieceInterface{(:nstate, :pullback)} Redistribute [
    Arguments(;
        piece = Redistribute([0.98 0.06; 0.02 0.94]),
        role = Step(), args = ([2.0, 3.0], [0.0, 0.0], 1)
    ),
]

# == Linear steps ==

# The step keeps no state, so its state stays at the default zeros.
function _step_matrix(m, S::Integer)
    nstate(m, S) == S || throw(
        ArgumentError(
            "$(_describe(m)) is declared linear, so it keeps no state of its " *
                "own and nstate is left at its default, S = $S; got " *
                "$(nstate(m, S))"
        )
    )
    T = float(param_eltype(m))
    A = zeros(T, S, S)::AbstractMatrix
    s = zeros(T, S)
    for b in 1:S
        A[b, b] = one(T)
        forward!(m, Step(), view(A, :, b), s, 1)
    end
    return A
end

# The step `v′ = A v` of a whole-step modifier declared linear, run in its
# place. The state, zero, holds `A v` during the step.
struct _LinearStep{M <: AbstractMatrix}
    A::M
end
function forward!(m::_LinearStep, ::Step, v, s, t)
    forward!(m.A, Pressure(), s, v, t)
    copyto!(v, s)
    fill!(s, zero(eltype(s)))
    return nothing
end
# `v̄ = Aᵀ v̄′` and `Ā += v̄′ vᵀ`; the state after the step is zero whatever
# came before, so its cotangent goes nowhere.
function pullback!(grads, m::_LinearStep, ::Step, v, s, t)
    v̄, s̄ = grads.v, grads.s
    copyto!(s̄, v̄)
    fill!(v̄, zero(eltype(v̄)))
    piece = cotangent(grads.piece, :A)
    pullback!((; piece, q = s̄, p = v̄), m.A, Pressure(), nothing, v, t)
    fill!(s̄, zero(eltype(s̄)))
    return nothing
end

@implements PieceInterface{(:nstate, :pullback)} _LinearStep [
    Arguments(;
        piece = _LinearStep([0.9 0.3; 0.2 1.1]),
        role = Step(), args = ([2.0, 3.0], [0.0, 0.0], 1)
    ),
]
