# == Gather: a parameter read at another row ==

@doc raw"""
    Gather(p, rows)

A parameter read, for stratum ``k``, from row ``r_k`` = `rows[k]` of the
parameter `p`, so strata share the rows they read:

```math
u_{t,k} = p_{t, r_k},
```

with ``p_{t,r}`` read by [`ComposableRecurrences.param`](@ref).
It is the way to share a parameter across strata.
With strata that cross two factors, such as age groups and locations, or
particles and strata, a parameter that differs over one factor is stored
once per level of it, and `rows` says which level each stratum has.
Strata that share a row add their cotangents into it, so every AD backend
differentiates the stored array and not a copy with a row per stratum.

`p` is a parameter with a row axis, such as `PerStratum(v)`,
`TimeVarying(PerStratum(P))` or a `Derived` of them; rows past the end of a
`Derived` are found when read.
The `Gather` is the outer wrapper: time varies inside it, as in
`Gather(TimeVarying(PerStratum(P)), rows)`.
A `Gather` is a modifier parameter, an argument of a `Derived`, a
[`Recurrence`](@ref)'s `gain` or `add`, a `Depletion`'s population, or a
`Recurrence`'s kernel, as a `Gather` of `PerStratum(G)` or of
`TimeVarying(PerStratum(G))`.
A kernel is read into a row per stratum once per call.

[`ComposableRecurrences.select`](@ref) of a `Gather` selects the rows it
reads, `Gather(p, rows[strata])`, without copying `p`.

# Arguments
- `p`: the parameter read.
- `rows`: the row of `p` each stratum reads, a vector of indices.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
force = TimeVarying(PerStratum([1.0 2.0; 10.0 20.0]))  # groups × time
x = CR.Gather(force, [1, 1, 2])
[CR.param(x, k, t) for k in 1:3, t in 1:2]

# output

3×2 Matrix{Float64}:
  1.0   2.0
  1.0   2.0
 10.0  20.0
```
"""
struct Gather{P, R <: AbstractVector{<:Integer}}
    "The parameter read."
    p::P
    "The row of `p` each stratum reads."
    rows::R
end

# == Reads and cotangents ==

_isparam_type(::Type{<:Gather}) = true
Base.@propagate_inbounds param(x::Gather, k, t) = param(x.p, x.rows[k], t)
function add_param!(x̄, x::Gather, v, k, t)
    return add_param!(cotangent(x̄, :p), x.p, v, @inbounds(x.rows[k]), t)
end
# Strata share the rows they read, so the mirror is not `_Owned`: each block
# of strata adds into its own copy.
_param_slots(m̄, ::Gather) = m̄

# == Checks ==

function _check_param(name, x::Gather)
    _check_param(name, x.p)
    _check_gather_rows(name, x)
    return x
end
function _check_param_strata(name, x::Gather, S)
    return _check_nrows(name, x.rows, S, "strata")
end
_check_rows(name, x::Gather, n, what) = _check_nrows(name, x.rows, n, what)
_check_constant(name, x::Gather) = (_check_constant(name, x.p); x)
_float_param(x::Gather) = Gather(_float_param(x.p), x.rows)
function _describe(x::Gather)
    return string("Gather(", _describe(x.p), ", ", length(x.rows), " rows)")
end

# Each row read is a row of `p`, where `p` says how many it has.
function _check_gather_rows(name, x::Gather)
    n = _source_rows(x.p)
    ok = all(r -> 1 <= r && (n === nothing || r <= n), x.rows)
    ok || _gather_rows_error(name, x.rows, n)
    return nothing
end
_source_rows(p) = nothing
_source_rows(p::PerStratum) = size(p.x, 1)
_source_rows(p::TimeVarying) = _source_rows(p.x)
@noinline function _gather_rows_error(name, rows, n)
    throw(
        ArgumentError(
            "$name reads rows $(extrema(rows)) of a parameter with " *
                (n === nothing ? "rows from 1" : "$n rows")
        )
    )
end
