# == Gather: a parameter read at another row ==

@doc raw"""
    Gather(p, rows)

A parameter read, for stratum ``k``, from row ``r_k`` of the parameter `p`,
so a value given per group is read by each stratum of its group.

At stratum ``k`` and absolute time ``t``,

```math
u_{t,k} = p_{t, r_k},
```

where ``p_{t,r}`` is `p` read by [`ComposableRecurrences.param`](@ref) at
row ``r``, and ``r_k`` is `rows[k]`.
The reverse pass adds the cotangent ``\bar u`` of each value read into the
row it came from, ``\bar p_{t, r_k} \mathrel{+}= \bar u_{t,k}``, so the
strata that share a row add into the same entry.

`p` is any parameter with a row axis, such as `PerStratum(v)`,
`TimeVarying(PerStratum(P))` or a `Derived` of them, and `rows` is a
vector of integers with one entry per stratum, each a row of `p`.
A `Gather` goes wherever a parameter does: as a modifier parameter, as an
argument of a `Derived`, and as a [`Recurrence`](@ref)'s `gain` or `add`.

# Arguments
- `p`: the parameter read.
- `rows`: the row of `p` each stratum reads.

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

Base.@propagate_inbounds param(x::Gather, k, t) = param(x.p, x.rows[k], t)
function add_param!(x̄, x::Gather, v, k, t)
    return add_param!(cotangent(x̄, :p), x.p, v, @inbounds(x.rows[k]), t)
end
# Strata share the rows they read, so blocks of strata add into copies of
# the mirror rather than the mirror itself.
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
