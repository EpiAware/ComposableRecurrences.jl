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

@doc raw"""
Return `x`, wrapping a real matrix, read as strata × time, as
`TimeVarying(PerStratum(x))`; a vector, which has two readings, is left for
`_check_param` to reject.
"""
_as_param(x) = x
_as_param(x::AbstractMatrix{<:Real}) = TimeVarying(PerStratum(x))
@doc raw"""
Apply `_as_param` to each top-level entry of a tuple or named tuple `θ`,
or to `θ` itself.
"""
_as_params(θ::Union{Tuple, NamedTuple}) = map(_as_param, θ)
_as_params(θ) = _as_param(θ)

param(x::Real, k, t) = x
param(x::PerStratum, k, t) = x.x[k]
param(x::TimeVarying{<:Any, <:AbstractVector}, k, t) = x.x[t]
param(x::TimeVarying{<:Any, <:PerStratum}, k, t) = x.x.x[k, t]
param(x::AbstractArray, k, t) = _bare_param_error(x)
@doc raw"""
Throw the error for a bare array `x` read by `param`.
"""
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

@doc raw"""
Check the shape of parameter `x` at construction and return it; `name`
names it in errors.
"""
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
@doc raw"""
Throw the error for a bare vector `x` given as parameter `name`, naming
both of its readings.
"""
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
@doc raw"""
Throw the error for a value `x` of parameter `name` in no accepted form.
"""
@noinline function _param_error(name, x)
    throw(ArgumentError("$(_param_forms(name)); got $(_describe(x))"))
end
@doc raw"""
Return the sentence listing the forms that parameter `name` can take.
"""
function _param_forms(name)
    return "$name is one value, PerStratum($name) with one per stratum, " *
        "TimeVarying($name) with one per time, " *
        "TimeVarying(PerStratum($name)) strata × time, or " *
        "Derived(f, args...) computed from other parameters, " *
        "Gather(p, rows) read at other rows of a parameter, or " *
        "Recent(w) read from the recurrence's outputs"
end

@doc raw"""
Check parameter `x` against `S` strata.
"""
_check_param_strata(name, x, S) = _check_rows(name, x, S, "strata")

@doc raw"""
Check the per-stratum fields of modifier `m` against the call's `S` strata
(pointwise), its groups (blockwise) or its declared rows (whole-step).
"""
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

# Unrolled so fields with no wrapped parameter fold away.
@doc raw"""
Check each field of modifier `m` against `n` rows, called `what` in errors;
a mutable `m` is not walked.
"""
@generated function _check_field_rows(m, n, what)
    ismutabletype(m) && return :(nothing)
    calls = (
        :(_check_rows($(QuoteNode(fieldname(m, i))), getfield(m, $i), n, what))
            for i in 1:fieldcount(m)
    )
    return :($(calls...); nothing)
end

@doc raw"""
Return parameter `x` with its values converted to floats.
"""
_float_param(x::Real) = float(x)
_float_param(x::PerStratum) = PerStratum(float(x.x))
function _float_param(x::TimeVarying{I, <:AbstractArray}) where {I}
    return TimeVarying{I}(float(x.x))
end
function _float_param(x::TimeVarying{I, <:PerStratum}) where {I}
    return TimeVarying{I}(_float_param(x.x))
end

# == The parameter supertype ==

@doc raw"""
The supertype of a value read at each stratum ``k`` and absolute time ``t``,

```math
u_{t,k} = \mathrm{param}(x, k, t),
```

wherever a modifier, a [`Recurrence`](@ref)'s `gain` or `add`, or a
[`Derived`](@ref) takes a parameter.

A subtype implements [`ComposableRecurrences.param`](@ref)`(x, k, t)`, and
[`ComposableRecurrences.add_param!`](@ref)`(x̄, x, v, k, t)` to take a
cotangent.
Arithmetic with one on either side builds a `Derived`.
`PerStratum` and `TimeVarying` are parameters by their contents instead.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
struct Ramp <: CR.AbstractParameter
    slope::Float64
end
CR.param(x::Ramp, k, t) = x.slope * t
round.(CR.param.(Ref(2 * Ramp(0.1)), 1, 1:3); digits = 2)

# output

3-element Vector{Float64}:
 0.2
 0.4
 0.6
```
"""
abstract type AbstractParameter end

_isparam_type(::Type{<:AbstractParameter}) = true
_check_param(name, x::AbstractParameter) = x
_float_param(x::AbstractParameter) = x
