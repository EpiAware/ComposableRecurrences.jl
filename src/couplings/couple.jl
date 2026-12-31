# A coupling written as a pure function, `couple(C, θ, p, t)`, beside the
# in-place `forward!` and `pullback!` on `Pressure()`.

@doc raw"""
Return the pressure ``q`` on every stratum from the kernel-weighted past
``p`` of every stratum, for coupling `C` at time `t`.

A type with a `couple` method is a coupling:

```math
q = f_C(\theta_t, p),
```

where ``\theta_t`` holds the coupling's parameters read at time ``t``.
`couple` is a pure function: it returns `q`, a vector or tuple as long as
`p`, and changes neither `p` nor `C`.
The call writes `q` into its buffer, and the gradient rule reverses `couple`
by dual numbers, so the type needs neither
[`ComposableRecurrences.forward!`](@ref) nor
[`ComposableRecurrences.pullback!`](@ref).
A [`ComposableRecurrences.couple_pullback`](@ref) method replaces the dual
pass where it is measured to be faster.

`θ` is a named tuple of the coupling's fields.
Each parameter is read at time `t`: a number stays a number, a
[`TimeVarying`](@ref) of numbers gives its value at `t`, and a
[`PerStratum`](@ref) parameter gives the vector of its values over the
strata, at `t` when it is time-varying too.
Any other field reaches `couple` as it is.
Read the parameters from `θ`, not from `C`: the derivative is taken in `θ`.
A coupling that is linear in `p` and does not change with `t` can declare
[`ComposableRecurrences.islinear`](@ref), and a call then runs the matrix
built from `couple` on the basis vectors.

# Arguments
- `C`: the coupling.
- `θ`: its parameters read at time `t`.
- `p`: the kernel-weighted past of every stratum.
- `t`: the time of the step.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
struct ToFirst{A}
    share::A
end
CR.couple(::ToFirst, θ, p, t) =
    (1 - θ.share) .* p .+ θ.share * sum(p) .* (eachindex(p) .== 1)
r = Recurrence([0.5, 0.5]; coupling = ToFirst(0.2))
round.(r(1.0; history = ones(2, 2), stop = 3); digits = 3)

# output

2×3 Matrix{Float64}:
 1.2  1.28  1.392
 0.8  0.72  0.608
```
"""
function couple end

@doc raw"""
Return the cotangents `(p̄, θ̄)` of the input `p` and the parameters `θ` of
[`ComposableRecurrences.couple`](@ref) from the cotangent `q̄` of its output.

For a scalar loss ``\ell`` and ``q = f_C(\theta_t, p)``,

```math
\bar p = \Big(\frac{\partial q}{\partial p}\Big)^{\top} \bar q,
\qquad
\bar\theta = \Big(\frac{\partial q}{\partial \theta_t}\Big)^{\top} \bar q .
```

It is optional: without it the rule takes these from dual numbers, in
passes over `p` and the parameters, so its cost grows with the number of
strata.
Write one where it is measurably faster, and check it with the `pullback`
component of [`ComposableRecurrences.PieceInterface`](@ref).
`p̄` is shaped as `p`.
`θ̄` is a named tuple of the parameters' cotangents, named as in `θ`: a
number for a number and a vector for a parameter over strata.
A parameter it leaves out has no cotangent.

# Arguments
- `C`: the coupling.
- `θ`, `p`, `t`: the arguments `couple` was given.
- `q̄`: the cotangent of the pressure.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
struct Scaled{A}
    a::A
end
CR.couple(::Scaled, θ, p, t) = θ.a .* p
function CR.couple_pullback(::Scaled, θ, p, t, q̄)
    return θ.a .* q̄, (; a = sum(q̄ .* p))
end
CR.couple_pullback(Scaled(2.0), (; a = 2.0), [1.0, 3.0], 1, [1.0, 1.0])

# output

([2.0, 2.0], (a = 4.0,))
```
"""
function couple_pullback end

# Keeps the method tables of `couple` and `couple_pullback` from being empty,
# which a static analysis of the calls to them reads as an error.
couple(::_NoModifier, θ, p, t) = p
couple_pullback(::_NoModifier, θ, p, t, q̄) = (q̄, (;))

# Whether a coupling has a `couple` method, has its own `couple_pullback`,
# and has its own `pullback!` for `Pressure()`: read from the method tables
# with `_hasmethod`, so each folds at compile time and a new method
# invalidates it.
_has_couple(C) = _hasmethod(couple, Tuple{typeof(C), Any, Any, Any})
function _has_couple_pullback(C)
    return _hasmethod(couple_pullback, Tuple{typeof(C), Any, Any, Any, Any})
end
function _has_pressure_pullback(C)
    return _hasmethod(pullback!, Tuple{Any, typeof(C), Pressure, Any, Any, Any})
end
# Whether the gradient of a coupling comes from a method the author wrote,
# rather than from the dual pass or a declared matrix.
_written_coupling_pullback(
    C
) = _has_pressure_pullback(C) || _has_couple_pullback(C)

# == The forward pass ==

# The fallback for a coupling without its own `forward!`: its `couple`,
# written into `q`.
function forward!(C, ::Pressure, q, p, t)
    _has_couple(C) || _no_coupling(C)
    q .= couple(_in_step(C), _coupling_theta(C, t, length(p)), p, t)
    return nothing
end

@noinline function _no_coupling(C)
    T = typeof(C)
    name = nameof(T)
    _typed_method(couple, Tuple{T, Any, Any, Any}) && throw(
        ArgumentError(
            "couple(::$name, θ, p, t) types its arguments after the " *
                "coupling; write θ, p and t untyped"
        )
    )
    throw(
        ArgumentError(
            "$(_describe(C)) is not a coupling: a coupling is a matrix, " *
                "or a type with couple(C, θ, p, t) or " *
                "forward!(C, Pressure(), q, p, t)"
        )
    )
end

# == Parameters at a time ==

# The fields of `C` as a NamedTuple, each parameter read at time `t` over
# `S` strata: a number, or a vector for a parameter over strata.
@generated function _coupling_theta(C, t, S)
    names = fieldnames(C)
    vals = map(names) do n
        :(_read_at(getfield(C, $(QuoteNode(n))), t, S))
    end
    return :(NamedTuple{$names}(($(vals...),)))
end

_read_at(x, t, S) = _isparam(x) ? _param_at(x, t, S) : x
_read_at(x::Tuple, t, S) = map(y -> _read_at(y, t, S), x)
_read_at(x::NamedTuple{K}, t, S) where {K} = NamedTuple{K}(
    _read_at(values(x), t, S)
)

# A parameter over strata is read as the vector of its values; any other as
# its one value at `t`.
_param_at(x, t, S) = _by_stratum(x) ? _strata_at(x, t, S) : param(x, 1, t)
_strata_at(x, t, S) = map(k -> param(x, k, t), 1:S)
_strata_at(x::PerStratum{<:AbstractVector}, t, S) = x.x
_strata_at(x::TimeVarying{<:Any, <:PerStratum}, t, S) = view(x.x.x, :, t)

# Whether a parameter varies over strata. A parameter form added later
# counts as one that does, which reads it at every stratum.
_by_stratum(x) = true
_by_stratum(::Real) = false
_by_stratum(::TimeVarying{<:Any, <:AbstractVector}) = false
_by_stratum(x::Derived) = any(_by_stratum, x.args)

# Add the cotangents `θ̄` of the parameters read at `t` into the mirror `C̄`
# of `C`: a number at the first stratum, and a vector stratum by stratum.
@generated function _add_coupling_theta!(C̄, C, θ̄::NamedTuple{K}, t) where {K}
    adds = map(filter(n -> hasfield(C, n), K)) do n
        q = QuoteNode(n)
        :(_add_at!(cotangent(C̄, $q), getfield(C, $q), getfield(θ̄, $q), t))
    end
    return :($(adds...); nothing)
end
_add_at!(x̄, x, g, t) = nothing
_add_at!(x̄, x, g::Bool, t) = nothing
_add_at!(x̄, x, g::Real, t) = _add_read!(x̄, x, g, 1, t)
function _add_at!(x̄, x, g::AbstractVector{<:Real}, t)
    for k in eachindex(g)
        _add_read!(x̄, x, g[k], k, t)
    end
    return nothing
end
function _add_at!(
        x̄, x::Union{Tuple, NamedTuple}, g::Union{Tuple, NamedTuple}, t
    )
    ā = _arg_mirrors(x̄, x)
    ā === nothing && return nothing
    _add_each_at!(_by_position(ā), values(x), values(g), t)
    return nothing
end
_add_each_at!(ā, ::Tuple{}, ::Tuple{}, t) = nothing
function _add_each_at!(ā, xs::Tuple, gs::Tuple, t)
    _add_at!(_head(ā), first(xs), first(gs), t)
    return _add_each_at!(_tail(ā), Base.tail(xs), Base.tail(gs), t)
end

# == The pullback ==

# The cotangent of `p` into `grads.p`, and those of the parameters into the
# mirror `grads.piece`, from that of `q` in `grads.q`: the coupling's own
# `pullback!`, or the pullback of its `couple`.
function _coupling_back!(grads, C, p, t)
    _has_pressure_pullback(C) &&
        return pullback!(grads, C, Pressure(), nothing, p, t)
    θ = _coupling_theta(C, t, length(p))
    p̄, θ̄ = _couple_back(C, θ, p, t, grads.q)
    _add_into!(grads.p, p̄)
    _add_coupling_theta!(grads.piece, C, θ̄, t)
    return nothing
end
function _couple_back(C, θ, p, t, q̄)
    _has_couple_pullback(C) &&
        return couple_pullback(_in_step(C), θ, p, t, q̄)
    return _couple_dual_back(C, θ, p, t, q̄)
end

# `p̄ .+= x`, with `x` on the host when `p̄` is a device array.
_add_into!(p̄, x) = (p̄ .+= x; nothing)
function _add_into!(p̄::AbstractArray, x::Array)
    p̄ isa Array && return (p̄ .+= x; nothing)
    p̄ .+= copyto!(similar(p̄), x)
    return nothing
end

# The pullback of `couple` from dual numbers: the gradient of `q̄ ⋅ q` in `p`
# and the float leaves of `θ`, laid out flat. It runs on the host.
function _couple_dual_back(C, θ, p, t, q̄)
    ph, q̄h = collect(p), collect(q̄)
    S = length(ph)
    θh = _host(θ)
    z = [ph; _flat_floats(θh)]
    Cs = _in_step(C)
    loss = function (z)
        q = couple(Cs, _unflat(θh, z, S)[1], view(z, 1:S), t)
        return sum(i -> q̄h[i] * q[i], eachindex(q̄h))
    end
    g = ForwardDiff.gradient(loss, z)
    return g[1:S], _unflat_cotangents(θh, g, S)[1]
end

_host(x::AbstractArray) = collect(x)
_host(x::Union{Tuple, NamedTuple}) = map(_host, x)
_host(x) = x

# The float leaves of `θ`, a number or a float array, in order.
_flat_floats(x) = _push_floats!(Float64[], x)
_push_floats!(z, x) = z
_push_floats!(z, x::AbstractFloat) = push!(z, x)
_push_floats!(z, x::AbstractArray{<:AbstractFloat}) = append!(z, vec(x))
function _push_floats!(z, x::Union{Tuple, NamedTuple})
    foreach(y -> _push_floats!(z, y), values(x))
    return z
end

# `θ` with its float leaves read from `z` after entry `o`, and the entry
# after the last one read.
_unflat(x, z, o) = (x, o)
_unflat(x::AbstractFloat, z, o) = (z[o + 1], o + 1)
function _unflat(x::AbstractArray{<:AbstractFloat}, z, o)
    n = length(x)
    return reshape(view(z, (o + 1):(o + n)), size(x)), o + n
end
function _unflat(x::Tuple, z, o)
    isempty(x) && return (x, o)
    y, o = _unflat(first(x), z, o)
    ys, o = _unflat(Base.tail(x), z, o)
    return (y, ys...), o
end
function _unflat(x::NamedTuple{K}, z, o) where {K}
    ys, o = _unflat(values(x), z, o)
    return NamedTuple{K}(ys), o
end

# The cotangents of `θ` from the gradient `g`, shaped as `θ`; a leaf that
# holds no float has none (`false`).
_unflat_cotangents(x, g, o) = (false, o)
function _unflat_cotangents(
        x::Union{AbstractFloat, AbstractArray{<:AbstractFloat}}, g, o
    )
    y, o = _unflat(x, g, o)
    return (y isa AbstractArray ? collect(y) : y), o
end
function _unflat_cotangents(x::Tuple, g, o)
    isempty(x) && return (x, o)
    y, o = _unflat_cotangents(first(x), g, o)
    ys, o = _unflat_cotangents(Base.tail(x), g, o)
    return (y, ys...), o
end
function _unflat_cotangents(x::NamedTuple{K}, g, o) where {K}
    ys, o = _unflat_cotangents(values(x), g, o)
    return NamedTuple{K}(ys), o
end
