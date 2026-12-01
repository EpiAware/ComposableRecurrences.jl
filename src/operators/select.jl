# == select: strata of a state or of a parameter ==

@doc raw"""
    select(state, strata)
    select(parameter, strata)

Return the [`ComposableRecurrences.State`](@ref), or the parameter, whose
stratum ``i`` is stratum `strata[i]` of the one given.

For a state after a call that ended at time ``t_1``, with
``r_i`` = `strata[i]`,

```math
y'_{t,i} = y_{t,r_i}, \qquad s'^{(n)}_{t_1,i} = s^{(n)}_{t_1,r_i},
\qquad i = 1, \dots, S',
```

where ``y_t`` are the last outputs the state holds, ``s^{(n)}_{t_1}`` the
state of the ``n``-th modifier and ``S'`` the length of `strata`.
A stratum may be left out, repeated or moved, so a selection drops strata
that have finished, resamples them or reorders them.
It is a gather along the strata, so a state on a device takes an index
vector on the host or on the device.
The next time is unchanged.

A modifier whose groups hold more than one value
([`ComposableRecurrences.blocks`](@ref) `(nv, ns)` with ``n_v > 1``, such
as a `Depletion` with `overflow = :stratum`) shares its state within each
group, so a selection keeps groups whole: with ``G'`` groups selected,
`strata[(i - 1) * G′ + g]` is value ``i`` of one group for every ``i``, and
any other selection throws an `ArgumentError`.
A modifier with a [`ComposableRecurrences.step`](@ref) method needs no
method of its own.
A modifier whose step reads the whole vectors has its state selected as
blocks of one entry per stratum.

The recurrence the selected state resumes on has the selected strata: its
[`PerStratum`](@ref) parameters are selected alike.
`select(parameter, strata)` does that without a copy, as a
[`ComposableRecurrences.Gather`](@ref) of the parameter at the rows
`strata`; on a `Gather` it selects the rows it reads.

# Arguments
- `state`: a [`ComposableRecurrences.State`](@ref) with strata, or a
  parameter with a row per stratum.
- `strata`: the stratum each selected stratum is read from, a vector of
  indices.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
pop = PerStratum([50.0, 80.0, 60.0])
r = Recurrence([0.5, 0.5]; modifiers = (CR.Depletion(pop),))
R = fill(1.5, 3, 6)
a = r(R; history = ones(3, 2), stop = 3, record = CR.Resume())
keep = [3, 1, 1]
rk = Recurrence([0.5, 0.5]; modifiers = (CR.Depletion(CR.select(pop, keep)),))
y = rk(R[keep, :]; state = CR.select(a.state, keep))
y ≈ r(R; state = a.state)[keep, :]

# output

true
```
"""
function select(state::State, strata::AbstractVector{<:Integer})
    h = state.history
    h isa AbstractMatrix || _no_strata_axis()
    S = size(h, 1)
    _check_selected(strata, S)
    states = _select_states(state.states, state.widths, strata, S)
    return State(h[strata, :], states, state.t, state.widths)
end
@noinline function _no_strata_axis()
    throw(
        ArgumentError(
            "select reads along the strata, and the state of a single " *
                "series has none; run it with a 1 × h history to select from it"
        )
    )
end
function _check_selected(strata, S)
    all(k -> 1 <= k <= S, strata) || throw(
        ArgumentError("select reads strata 1 to $S, got $(extrema(strata))")
    )
    return nothing
end

_select_states(::Tuple{}, ::Tuple{}, strata, S) = ()
function _select_states(states::Tuple, widths::Tuple, strata, S)
    s = _select_state(first(states), first(widths), strata, S)
    return (s, _select_states(Base.tail(states), Base.tail(widths), strata, S)...)
end
# A state holds `n` entries per group, group by group within each entry,
# and a group `nv` strata, so the groups selected are read off the strata.
function _select_state(s::AbstractVector, nv, strata, S)
    G = S ÷ nv
    n, extra = divrem(length(s), max(G, 1))
    extra == 0 || _ragged_state(length(s), S)
    groups = _selected_groups(strata, nv, G)
    n == 1 && return s[groups]
    return s[vec(groups .+ G .* (0:(n - 1))')]
end
_selected_groups(strata, nv, G) = nv == 1 ? strata : _whole_groups(strata, nv, G)
function _whole_groups(strata, nv, G)
    G′, extra = divrem(length(strata), nv)
    extra == 0 || _split_group(nv)
    groups = strata[1:G′]
    all(<=(G), groups) || _split_group(nv)
    for i in 2:nv
        view(strata, ((i - 1) * G′ + 1):(i * G′)) == groups .+ (i - 1) * G ||
            _split_group(nv)
    end
    return groups
end
@noinline function _split_group(nv)
    throw(
        ArgumentError(
            "the selection splits a group: a modifier here holds $nv values " *
                "per group, which share its state, so with G′ groups " *
                "selected strata[(i - 1) * G′ + g] is value i of one group " *
                "for i = 1 to $nv"
        )
    )
end
@noinline function _ragged_state(n, S)
    throw(
        ArgumentError(
            "a modifier's state has $n entries, which is not a whole " *
                "number per stratum or group of $S strata, so select cannot " *
                "read it along the strata"
        )
    )
end

# A parameter with a row per stratum is read at the selected rows, and a
# `Gather` reads the rows selected from those it read.
const _RowParameter = Union{
    PerStratum, TimeVarying{<:Any, <:PerStratum}, Derived,
}
function select(p::_RowParameter, strata::AbstractVector{<:Integer})
    return Gather(p, strata)
end
function select(x::Gather, strata::AbstractVector{<:Integer})
    return Gather(x.p, x.rows[strata])
end
