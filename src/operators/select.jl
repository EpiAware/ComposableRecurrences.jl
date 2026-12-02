# == select: strata of a state or of a parameter ==

@doc raw"""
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
A stratum may be left out, repeated or moved.
The strata of a [group](@ref ComposableRecurrences.blocks) that share
state are selected together, or the call throws an `ArgumentError`.
With `each = n` an index names the block of strata ``(b - 1) n + 1`` to
``b n``.
A parameter is returned as a [`ComposableRecurrences.Gather`](@ref) at the
selected rows.
`vcat(state, more...)` joins states at the same time along the strata.

# Arguments
- `state`: a [`ComposableRecurrences.State`](@ref) with strata, or a
  parameter with a row per stratum.
- `strata`: the stratum each selected stratum is read from, a vector of
  indices, or with `each` the block each selected block is read from.

# Keyword Arguments
- `each`: the number of consecutive strata in a block; `1` by default.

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
function select(
        state::State, strata::AbstractVector{<:Integer}; each::Integer = 1
    )
    h = state.history
    h isa AbstractMatrix || _no_strata_axis()
    S = size(h, 1)
    picks = _selected(strata, each, S)
    states = _select_states(state.states, state.widths, picks, S)
    history, owned = _select_history(h, picks)
    return State(history, states, state.t, state.widths, owned)
end
# The selected strata of a history: a gather of its rows, which in host
# memory fills a buffer of the state's own (`_RowsHistory`), as a run does.
_select_history(h, picks) = (h[picks, :], false)
function _select_history(h::_RowsMatrix, picks)
    B, row = _buffer_under(h)
    D = size(h, 2)
    G = _moved(B, (row - D + 1):row, picks, _STEP_ROOM)
    return _window(G, 1:D, h), true
end
# A host history in the public layout, moved to a buffer of its own.
_owned(h) = (h, false)
_owned(h::Matrix) = _select_history(h, axes(h, 1))
function _select_history(h::Matrix, picks)
    D = size(h, 2)
    checkbounds(h, picks, 1:D)
    G = similar(h, D + _STEP_ROOM, length(picks))
    for (j, k) in enumerate(picks), i in 1:D
        @inbounds G[i, j] = h[k, i]
    end
    return _window(G, 1:D, h), true
end
# The strata selected among `S`: the indices `picks`, or the strata of the
# blocks they name, each of `n` consecutive strata. `S` is `nothing` when
# the number of strata is known only at a call.
function _selected(picks, n, S)
    n >= 1 || throw(ArgumentError("each is at least 1, got $n"))
    S === nothing || rem(S, n) == 0 || throw(
        ArgumentError("blocks of each = $n strata do not divide $S strata")
    )
    strata = n == 1 ? picks : vec((picks' .- 1) .* n .+ (1:n))
    _check_selected(strata, S)
    return strata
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
    top = S === nothing ? typemax(Int) : S
    all(k -> 1 <= k <= top, strata) || throw(
        ArgumentError(
            "select reads strata from 1" * (S === nothing ? "" : " to $S") *
                ", got $(extrema(strata))"
        )
    )
    return nothing
end

_select_states(::Tuple{}, ::Tuple{}, strata, S) = ()
function _select_states(states::Tuple, widths::Tuple, strata, S)
    s = _select_state(first(states), first(widths), strata, S)
    rest = _select_states(Base.tail(states), Base.tail(widths), strata, S)
    return (s, rest...)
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
function _selected_groups(strata, nv, G)
    return nv == 1 ? strata : _whole_groups(strata, nv, G)
end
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
function select(
        p::_RowParameter, strata::AbstractVector{<:Integer}; each::Integer = 1
    )
    return Gather(p, _selected(strata, each, _source_rows(p)))
end
function select(
        x::Gather, strata::AbstractVector{<:Integer}; each::Integer = 1
    )
    return Gather(x.p, x.rows[_selected(strata, each, length(x.rows))])
end

# == vcat: states joined along the strata ==

# The strata of a modifier with `nv` values per group sit value by value,
# so the states are joined part by part: `w` parts, the least common
# multiple of the modifiers' values per group, keep every group together.
function Base.vcat(a::State, b::State)
    a.history isa AbstractMatrix && b.history isa AbstractMatrix ||
        _no_strata_axis()
    a.t == b.t && a.widths == b.widths &&
        size(a.history, 2) == size(b.history, 2) || _unlike_states(a, b)
    w = lcm(1, a.widths...)
    Sa, Sb = size(a.history, 1), size(b.history, 1)
    rem(Sa, w) == 0 && rem(Sb, w) == 0 || _unlike_states(a, b)
    D = size(a.history, 2)
    joined = reshape(
        vcat(reshape(a.history, :, w, D), reshape(b.history, :, w, D)),
        Sa + Sb, D
    )
    states = _join_states(a.states, b.states, a.widths, Sa, Sb, w)
    history, owned = _owned(joined)
    return State(history, states, a.t, a.widths, owned)
end
Base.vcat(a::State, b::State, more::State...) = vcat(vcat(a, b), more...)
_join_states(::Tuple{}, ::Tuple{}, ::Tuple{}, Sa, Sb, w) = ()
function _join_states(as::Tuple, bs::Tuple, widths::Tuple, Sa, Sb, w)
    s = _join_state(first(as), first(bs), first(widths), Sa, Sb, w)
    rest = _join_states(
        Base.tail(as), Base.tail(bs), Base.tail(widths), Sa, Sb, w
    )
    return (s, rest...)
end
# Each of the `n` entries per group holds `w ÷ nv` parts of the groups.
function _join_state(a::AbstractVector, b::AbstractVector, nv, Sa, Sb, w)
    Ga = Sa ÷ nv
    Ga == 0 && return vcat(a, b)
    n, extra = divrem(length(a), Ga)
    extra == 0 || _ragged_state(length(a), Sa)
    parts = n * (w ÷ nv)
    parts == 0 && return vcat(a, b)
    return vec(vcat(reshape(a, :, parts), reshape(b, :, parts)))
end
@noinline function _unlike_states(a, b)
    throw(
        ArgumentError(
            "states join along the strata when they are at the same time, " *
                "with the same modifiers and depth; got states at t = " *
                "$(a.t) and t = $(b.t) with histories $(size(a.history)) " *
                "and $(size(b.history))"
        )
    )
end
