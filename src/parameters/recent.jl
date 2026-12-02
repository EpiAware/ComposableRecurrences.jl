@doc raw"""
A modifier parameter read from the recurrence's own recent outputs.

At stratum ``k`` and absolute time ``t``,

```math
u_{t,k} = \sum_{l=1}^{W} w_l\, y_{t-l,k}
\qquad \text{or, with a coupling,} \qquad
u_{t,k} = \sum_{j=1}^{S} K_{kj} \sum_{l=1}^{W} w_l\, y_{t-l,j},
```

where ``y_{t-l,k}`` is the final output of stratum ``k`` at time ``t - l``,
after every modifier, ``w_l`` the weight on lag ``l``, ``W`` the number of
weights and ``K`` the `S × S` coupling, ``K_{kj}`` weighting stratum ``j``
in stratum ``k``.
A coupling of ones reads the total over strata, and a contact matrix the
incidence each stratum sees.
`Recent(n)` with an integer `n` sums the last `n` outputs, ``w_l = 1``.
Outputs before the history are zero.

A `Recent` goes wherever a modifier takes a parameter, alone or inside a
[`Derived`](@ref).
Arithmetic with a `Recent` on either side builds a `Derived`, so
`κ * Recent(7)` and `Derived(exp, -κ * Recent(7))` work.
The [`Recurrence`](@ref) binds it to its outputs once per call and keeps at
least ``W`` past outputs, its [`ComposableRecurrences.depth`](@ref).
Outside a recurrence it has no outputs to read, and
[`ComposableRecurrences.param`](@ref) throws.

The reverse pass sends the cotangent ``\bar u_{t,k}`` of the value read to
the outputs it read, the weights and the coupling,

```math
\bar y_{t-l,j} \mathrel{+}= K_{kj}\, w_l\, \bar u_{t,k}, \qquad
\bar w_l \mathrel{+}= \sum_{j} K_{kj}\, y_{t-l,j}\, \bar u_{t,k}, \qquad
\bar K_{kj} \mathrel{+}= \sum_{l} w_l\, y_{t-l,j}\, \bar u_{t,k},
```

with ``K = I`` without a coupling.
These run inside the recurrence's own reverse pass, so the gradient
follows the feedback through the outputs.

It works only in the modifiers of a [`Recurrence`](@ref), and the
recurrence's rule gives its gradient.

# Arguments
- `w`: the weights, lag 1 first, or an integer `n` for the sum of the last
  `n` outputs.
  The weights are real numbers and keep their element type, so integer,
  `Float32` and traced weights are held as given.

# Keyword Arguments
- `coupling`: `nothing` to read each stratum's own outputs, or an `S × S`
  matrix of real numbers mixing them.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
# Transmission falls as the last week's incidence grows.
β = CR.Derived(exp, -0.05 * CR.Recent(7))
r = Recurrence([0.2, 0.5, 0.3]; modifiers = (CR.Transform(*, β),))
round.(r(fill(2.0, 8); history = ones(3)); digits = 3)

# output

8-element Vector{Float64}:
 1.721
 1.807
 2.196
 2.404
 2.432
 2.505
 2.414
 2.273
```
"""
struct Recent{W <: AbstractVector, C} <: AbstractParameter
    "The weights, lag 1 first."
    w::W
    "The coupling, `nothing` or an `S × S` matrix."
    coupling::C
    function Recent(
            w::W; coupling::C = nothing
        ) where {W <: AbstractVector, C}
        _real_entries(w) || throw(
            ArgumentError(
                "Recent's weights are real numbers; got $(_describe(w))"
            )
        )
        isempty(w) && throw(
            ArgumentError(
                "Recent needs at least one weight; got $(_describe(w))"
            )
        )
        coupling === nothing ||
            coupling isa AbstractMatrix && _real_entries(coupling) || throw(
            ArgumentError(
                "Recent's coupling is nothing or an S × S matrix; got " *
                    _describe(coupling)
            )
        )
        return new{W, C}(w, coupling)
    end
end
function Recent(n::Integer; coupling = nothing)
    n >= 1 ||
        throw(ArgumentError("Recent(n) needs n >= 1 outputs; got n = $n"))
    return Recent(_Ones(n); coupling)
end
# A number type that is not a `Real` subtype but stands for one, such as a
# traced number, adds a method.
@doc raw"""
Return whether `x` is an array of real numbers.
"""
_real_entries(::AbstractArray{<:Real}) = true
_real_entries(x) = false

# Rebuilt from its fields, which have no positional constructor.
function ConstructionBase.constructorof(::Type{<:Recent})
    return (w, coupling) -> Recent(w; coupling)
end

# The weights of `Recent(n)`, held as their count, so `κ * Recent(n)` holds no
# array beside its scalar, which some reverse-mode AD cannot pass through a
# dynamic call.
struct _Ones <: AbstractVector{Bool}
    n::Int
end
Base.size(w::_Ones) = (w.n,)
Base.IndexStyle(::Type{_Ones}) = IndexLinear()
Base.@propagate_inbounds function Base.getindex(w::_Ones, l::Int)
    @boundscheck checkbounds(w, l)
    return true
end

# A short description for errors: the weights and the coupling's size.
function _describe(x::Recent)
    C = x.coupling === nothing ? "" :
        "; coupling $(join(size(x.coupling), " × "))"
    return "Recent($(length(x.w)) weights$C)"
end

depth(x::Recent) = length(x.w)

# A `Recent` has a value only once a recurrence binds it to its outputs.
param(x::Recent, k, t) = _unbound(x)
add_param!(x̄, x::Recent, v, k, t) = _unbound(x)
@doc raw"""
Throw the error for a `Recent` read outside a recurrence's modifiers.
"""
@noinline function _unbound(x::Recent)
    throw(
        ArgumentError(
            "$(_describe(x)) reads a recurrence's outputs, so it " *
                "has a value only inside a Recurrence's modifiers, held in " *
                "immutable fields of concrete type"
        )
    )
end

_check_constant(name, x::Recent) = _not_constant_error(name, x)

# == _BoundRecent ==

# Row `t + o` of `H` holds time `t`. With a coupling, strata share `S` windows
# that `_refresh!` fills before they read them, cotangents gathering in `z`
# for `_flush!` (a row per stratum on a device); without one these fields are
# `nothing`.
struct _BoundRecent{R <: Recent, B, G, U, I, Z, M, K} <: AbstractParameter
    x::R
    H::B
    H̄::G
    o::Int
    u::U
    row::I
    z::Z
    w̄::M
    "`_InKernel()` once adapted for a device kernel, else `nothing`."
    site::K
    function _BoundRecent(
            x::R, H::B, H̄::G, o, u::U, row::I, z::Z, w̄::M, site::K = nothing
        ) where {R <: Recent, B, G, U, I, Z, M, K}
        return new{R, B, G, U, I, Z, M, K}(x, H, H̄, o, u, row, z, w̄, site)
    end
end
# Marks a value adapted for a device kernel.
struct _InKernel end
# The row of a coupled read's windows as a kernel reads it: the row they
# were filled for before the launch.
struct _RowAt
    i::Int
end
Base.getindex(r::_RowAt) = r.i
function _BoundRecent(x::Recent, H, H̄, o, shared)
    C = x.coupling
    _check_recent_strata(C, size(H, 2))
    u, row, z = _windows(shared, C, x.w, H)
    return _BoundRecent(x, H, H̄, o, u, row, z, _mirror_slot(C, x.w))
end
@doc raw"""
Return the windows `u`, their row and their cotangents `z` of a read with
coupling `C`, or three `nothing`s without one; coupled `Recent(n)` reads
share them per `n`, as unit weights take no cotangent.
"""
_windows(shared, ::Nothing, w, H) = nothing, nothing, nothing
function _windows(shared, C, w, H)
    return _window_cache(C, H), _row_slot(C), _window_cotangents(C, H)
end
function _windows(shared, C::AbstractMatrix, w::_Ones, H)
    _, u, row, z = _find_windows(w.n, shared, H)
    return u, row, z
end
@doc raw"""
Return one call's shared windows: a tuple with a set for each distinct `n`
of the coupled `Recent(n)` reads in `x`, found by `n`.
"""
_shared_windows(x, H) = _distinct_windows(_shared_counts(x), H)
# Unrolled, so each set's search sees the sets before it as a concrete tuple.
@doc raw"""
Return a tuple with a set of windows for each count in `ns`.
"""
@generated function _distinct_windows(ns::NTuple{K, Int}, H) where {K}
    sets = [Symbol(:set, k) for k in 1:K]
    finds = map(1:K) do k
        :($(sets[k]) = _find_windows(ns[$k], ($(sets[1:(k - 1)]...),), H))
    end
    return Expr(:block, finds..., Expr(:tuple, sets...))
end
@doc raw"""
Return the set `(n, u, row, z)` for count `n` from `sets`, or a new one
sized to `H` when none is there.
"""
function _find_windows(n, sets, H)
    for set in sets
        first(set) == n && return set
    end
    return n, _window_cache(true, H), _row_slot(true),
        _window_cotangents(true, H)
end
@doc raw"""
Return a vector to hold each stratum's window of `H`, or `nothing` without
a coupling `C`.
"""
_window_cache(::Nothing, H) = nothing
_window_cache(C, H) = _zeros(H, eltype(H), size(H, 2))
@doc raw"""
Return zeroed cotangents of the windows of `H`: a vector on the host;
strata × strata on a device, where each stratum adds into its own row and
`_flush!` sums the rows.
"""
function _window_cotangents(C, H)
    S = size(H, 2)
    return _on_gpu(H) ? _zeros(H, eltype(H), S, S) : _zeros(H, eltype(H), S)
end
@doc raw"""
Return a slot for the windows' buffer row, starting stale, or `nothing`
without a coupling `C`.
"""
_row_slot(::Nothing) = nothing
_row_slot(C) = Ref(_STALE_ROW)
# The row of windows not yet filled, or already flushed.
const _STALE_ROW = 0
@doc raw"""
Return a slot for the weights' mirror, first seen when a read's cotangent
arrives, or `nothing` without a coupling `C`.
"""
_mirror_slot(::Nothing, w) = nothing
_mirror_slot(C, w) = _weights_slot(w)
# With no slot, the step's flush makes no dynamic call.
@doc raw"""
Return a slot for the mirror of weights `w`, or `nothing` for integer
weights, such as those of `Recent(n)`, which take no cotangent.
"""
_weights_slot(w) = Ref{Any}(nothing)
_weights_slot(::AbstractVector{<:Integer}) = nothing
@doc raw"""
Keep the weights' mirror `w̄` in `slot`, when there is one.
"""
_keep_mirror!(::Nothing, w̄) = nothing
_keep_mirror!(slot, w̄) = (slot[] = w̄; nothing)
@doc raw"""
Return the weights' mirror kept in `slot`, or `nothing`.
"""
_kept_mirror(::Nothing) = nothing
_kept_mirror(slot) = slot[]
@doc raw"""
Check that the coupling `C`, when there is one, is `S × S`.
"""
_check_recent_strata(::Nothing, S) = nothing
function _check_recent_strata(C, S)
    size(C) == (S, S) || throw(
        DimensionMismatch(
            "Recent's coupling is $(join(size(C), " × ")); expected $S × $S"
        )
    )
    return nothing
end

param(b::_BoundRecent, k, t) = _read(b.x.coupling, b, k, _recent_row(b, k, t))
# A read's float type, from the weights, the coupling and the history: the
# weights' mirror is a cotangent slot, not a parameter.
function param_eltype(b::_BoundRecent)
    return promote_type(
        param_eltype(b.x), param_eltype(b.H), param_eltype(b.u)
    )
end

@doc raw"""
Return stratum `j`'s weighted window of `H` ending before row `i`.
"""
function _recent_window(w, H, i, j)
    acc = zero(promote_type(eltype(w), eltype(H)))
    @inbounds for l in eachindex(w)
        acc += w[l] * H[i - l, j]
    end
    return acc
end
@doc raw"""
Return the value of the bound read `b` at stratum `k` and buffer row `i`,
through the coupling `C` when there is one.
"""
_read(::Nothing, b, k, i) = _recent_window(b.x.w, b.H, i, k)
function _read(C, b, k, i)
    acc = zero(promote_type(eltype(C), eltype(b.x.w), eltype(b.H)))
    if _cached(b, i)
        u = b.u
        for j in axes(b.H, 2)
            acc += C[k, j] * u[j]
        end
    else
        # A read outside the step being run, such as from an `Init`.
        for j in axes(b.H, 2)
            acc += C[k, j] * _recent_window(b.x.w, b.H, i, j)
        end
    end
    return acc
end

@doc raw"""
Return the buffer row of time `t`, checked once so the loops over the
window read without bounds checks: a read at a time before the run's window
is an error.
"""
function _recent_row(b::_BoundRecent, k, t)
    i = t + b.o
    W = length(b.x.w)
    i - W >= 1 && i - 1 <= size(b.H, 1) || _before_window(b, t)
    checkbounds(b.H, i - 1, k)
    return i
end
@doc raw"""
Throw the error for a read of `b` at a time `t` before the run's window.
"""
_before_window(b::_BoundRecent, t) = _before_window(b.site, b, t)
@noinline function _before_window(::Nothing, b, t)
    W = length(b.x.w)
    t0 = W + 1 - b.o
    throw(
        ArgumentError(
            "Recent with $W weights was read at time $t, but this call keeps " *
                "outputs only for reads from time $t0 on"
        )
    )
end
# Inside a device kernel the message is a constant, as a kernel cannot
# build one.
@noinline _before_window(::_InKernel, b, t) =
    throw(ArgumentError(_RECENT_BEFORE_WINDOW))
const _RECENT_BEFORE_WINDOW = "Recent was read at a time before the outputs " *
    "this call keeps for its weights"

function add_param!(x̄, b::_BoundRecent, v, k, t)
    i = _recent_row(b, k, t)
    _read_back!(x̄, b.x.coupling, b, v, k, i)
    return nothing
end
@doc raw"""
Add the cotangent `v` of the read of `b` at stratum `k` and buffer row
`i` into the mirrors, through the coupling `C` when there is one.
"""
function _read_back!(x̄, ::Nothing, b, v, k, i)
    return _recent_back!(cotangent(x̄, :w), b.x.w, b.H, b.H̄, v, i, k)
end
_read_back!(x̄, C, b, v, k, i) = _coupled_back!(x̄, C, b.z, b, v, k, i)
@doc raw"""
Add the cotangent `v` of stratum `j`'s window ending before row `i` into
the weights' mirror `w̄` and the buffer's cotangent `H̄`.
"""
function _recent_back!(w̄, w, H, H̄, v, i, j)
    @inbounds for l in eachindex(w)
        add_cotangent!(w̄, v * H[i - l, j], l)
        _add_buffer!(H̄, v * w[l], i - l, j)
    end
    return nothing
end
@doc raw"""
Add `v` into entry `(i, k)` of the buffer's cotangent `H̄`, if there is one.
"""
Base.@propagate_inbounds _add_buffer!(H̄, v, i, k) = (H̄[i, k] += v; nothing)
_add_buffer!(::Nothing, v, i, k) = nothing
@doc raw"""
Add the cotangent `v` of a coupled read at stratum `k` and buffer row `i`
into the coupling's mirror and the window cotangents `z`; on the host the
strata share one vector `z`.
"""
function _coupled_back!(x̄, C, z::AbstractVector, b, v, k, i)
    b.row[] == i || (_flush_one!(b); _refresh_one!(b, i))
    C̄ = cotangent(x̄, :coupling)
    u = b.u
    _keep_mirror!(b.w̄, cotangent(x̄, :w))
    for j in axes(b.H, 2)
        _add_entry!(C̄, C, v * u[j], k, j)
        z[j] += v * C[k, j]
    end
    return nothing
end
# On a device each stratum adds into its own row, as strata run at once.
function _coupled_back!(x̄, C, z::AbstractMatrix, b, v, k, i)
    _ensure_row!(b.site, b, i)
    C̄ = cotangent(x̄, :coupling)
    u = b.u
    _keep_mirror!(b.w̄, cotangent(x̄, :w))
    for j in axes(b.H, 2)
        _add_entry!(C̄, C, v * u[j], k, j)
        z[k, j] += v * C[k, j]
    end
    return nothing
end
@doc raw"""
Make the windows of `b` those of buffer row `i`: a read at another row,
which the recurrence does not make, first sends on the cached row's
cotangents, as the host method does; inside a kernel the windows were filled
for the step before the launch.
"""
function _ensure_row!(::Nothing, b, i)
    b.row[] == i || (_flush_one!(b); _refresh_one!(b, i))
    return nothing
end
_ensure_row!(::_InKernel, b, i) = nothing

@doc raw"""
Apply `f` to every bound `Recent` with a coupling inside `x`, as a tuple
found from the type so the loop is unrolled with no dynamic calls.
"""
_each_coupled(f, x) = (foreach(f, _coupled_reads(x)); nothing)

@doc raw"""
Fill the windows of every coupled `Recent` in `x` at buffer row `i`, once
per step and before the strata read them.
"""
_refresh!(x, i) = _each_coupled(b -> _refresh_one!(b, i), x)
@doc raw"""
Fill the windows of `b` at buffer row `i`, unless they are already filled.
"""
function _refresh_one!(b::_BoundRecent, i)
    _cached(b, i) && return nothing
    _fill_windows!(b, i)
    _cache_row!(b, i)
    return nothing
end
@doc raw"""
Write each stratum's window at buffer row `i` into `b.u`: on a device as
one kernel, a thread per stratum.
"""
function _fill_windows!(b::_BoundRecent, i)
    u, w, H = b.u, b.x.w, b.H
    if _on_gpu(H)
        ex = _resolve(Serial(), H)
        each!(_window_body!, ex, size(H, 2), typemax(Int), u, w, H, i)
    else
        for j in axes(H, 2)
            u[j] = _recent_window(w, H, i, j)
        end
    end
    return nothing
end
@doc raw"""
Write stratum `j`'s window at buffer row `i` into `u[j]`.
"""
function _window_body!(j, u, w, H, i)
    @inbounds u[j] = _recent_window(w, H, i, j)
    return nothing
end

@doc raw"""
Return whether the windows of `b` are those of buffer row `i`.
"""
_cached(b::_BoundRecent, i) = b.row[] == i
@doc raw"""
Mark the windows of `b` as those of buffer row `i`, once filled.
"""
_cache_row!(b::_BoundRecent, i) = (b.row[] = i; nothing)

@doc raw"""
Send the cotangents that the reads of a step added into `z` to the buffer
and the weights, then clear them, for every coupled `Recent` in `x`.
"""
_flush!(x) = _each_coupled(_flush_one!, x)
@doc raw"""
Send the window cotangents of `b` to the buffer and the weights, then mark
its windows stale.
"""
function _flush_one!(b::_BoundRecent)
    i = b.row[]
    i == _STALE_ROW && return nothing
    _flush_windows!(b, b.z, i)
    # Stale: a read at this row now takes the uncached path.
    _cache_row!(b, _STALE_ROW)
    return nothing
end
@doc raw"""
Send the window cotangents `z` of buffer row `i` to the buffer and the
weights of `b`, then clear them.
"""
function _flush_windows!(b, z::AbstractVector, i)
    _flush_weights!(_kept_mirror(b.w̄), z, b.x.w, b.H, i)
    for j in eachindex(z)
        _recent_back!(nothing, b.x.w, b.H, b.H̄, z[j], i, j)
        z[j] = zero(eltype(z))
    end
    return nothing
end
# On a device a thread per stratum sums its column of the rows into the
# first row, then the weights' cotangent runs a thread per lag and the
# buffer's a thread per stratum, both reading the first row.
function _flush_windows!(b, Z::AbstractMatrix, i)
    w, H, ex = b.x.w, b.H, _resolve(Serial(), b.H)
    S = size(Z, 2)
    each!(_sum_rows!, ex, S, typemax(Int), Z)
    w̄ = _kept_mirror(b.w̄)
    w̄ === nothing ||
        each!(_flush_lag!, ex, length(w), typemax(Int), w̄, Z, H, i)
    b.H̄ === nothing ||
        each!(_flush_stratum!, ex, S, typemax(Int), b.H̄, Z, w, i)
    fill!(view(Z, 1, :), zero(eltype(Z)))
    return nothing
end
@doc raw"""
Sum column `j` of `Z` into its first row, clearing the others.
"""
function _sum_rows!(j, Z)
    acc = zero(eltype(Z))
    @inbounds for k in axes(Z, 1)
        acc += Z[k, j]
        Z[k, j] = zero(eltype(Z))
    end
    @inbounds Z[1, j] = acc
    return nothing
end
@doc raw"""
Add lag `l`'s cotangent from the summed row of `Z` into the weights' mirror.
"""
function _flush_lag!(l, w̄, Z, H, i)
    acc = zero(eltype(Z))
    for j in axes(Z, 2)
        @inbounds acc += Z[1, j] * H[i - l, j]
    end
    add_cotangent!(w̄, acc, l)
    return nothing
end
@doc raw"""
Add stratum `j`'s cotangent from the summed row of `Z` into the buffer's
cotangent `H̄`.
"""
function _flush_stratum!(j, H̄, Z, w, i)
    @inbounds for l in eachindex(w)
        H̄[i - l, j] += Z[1, j] * w[l]
    end
    return nothing
end
# Behind a function barrier, as the mirror's type is known only once a read
# stores it.
@doc raw"""
Add the weights' cotangent, `w̄_l += Σ_j z_j y_{i-l,j}`, into the mirror
`w̄`, when there is one.
"""
_flush_weights!(::Nothing, z, w, H, i) = nothing
function _flush_weights!(w̄, z, w, H, i)
    for j in eachindex(z), l in eachindex(w)
        add_cotangent!(w̄, z[j] * H[i - l, j], l)
    end
    return nothing
end

# == Type walks ==

@doc raw"""
Return whether a value of type `T` holds a value that `leaf` decides, from
the type alone: `leaf(T)` is `true` or `false` for a type it decides and
`nothing` otherwise, in which case the fields are walked.
"""
function _holds_type(leaf, ::Type{T}) where {T}
    r = leaf(T)
    r === nothing || return r
    T <: Union{Number, AbstractArray, Nothing, Symbol, AbstractString} &&
        return false
    # Types, modules and functions are leaves, as for `depth`.
    T <: Union{Type, Module, Function} && return false
    # Mutable objects are not walked, as `depth` does not walk them.
    ismutabletype(T) && return false
    isconcretetype(T) && isstructtype(T) || return false
    return any(F -> _holds_type(leaf, F), fieldtypes(T))
end

@doc raw"""
Return `true` for a `Recent` or bound `Recent` type `T`, and `nothing` to
walk any other type's fields.
"""
_outputs_leaf(::Type{T}) where {T} = T <: Union{Recent, _BoundRecent} || nothing
# After its helpers: a generator sees only the methods defined before it.
@doc raw"""
Return whether `x` holds a `Recent`, so a value without one is left as it
is.
"""
@generated _reads_outputs(x) = _holds_type(_outputs_leaf, x)

@doc raw"""
Return, for a `Recent` type `T`, whether it has a coupling, and `nothing`
to walk any other type's fields.
"""
function _across_leaf(::Type{T}) where {T}
    T <: Recent || return nothing
    return _has_coupling(T)
end
@doc raw"""
Return whether the `Recent` type `R` has a coupling.
"""
_has_coupling(::Type{R}) where {R <: Recent} =
    !(fieldtype(R, :coupling) <: Nothing)
# After its helpers: a generator sees only the methods defined before it.
@doc raw"""
Return whether `x` holds a `Recent` with a coupling, which reads other
strata's outputs, so the strata cannot run on their own.
"""
@generated _reads_across(x) = _holds_type(_across_leaf, x)

@doc raw"""
Return the field paths from `ex`, a value of type `T`, to each bound
`Recent` with a coupling inside it, walking only the fields `_holds_type`
walks.
"""
function _coupled_paths(::Type{T}, ex) where {T}
    T <: Recent && return Any[]
    _holds_type(_across_leaf, T) || return Any[]
    paths = Any[]
    for (i, F) in enumerate(fieldtypes(T))
        append!(paths, _coupled_paths(F, :(getfield($ex, $i))))
    end
    return paths
end
function _coupled_paths(::Type{<:_BoundRecent{R}}, ex) where {R}
    return _has_coupling(R) ? Any[ex] : Any[]
end
# After its helpers: a generator sees only the methods defined before it.
@doc raw"""
Return the bound `Recent`s with a coupling inside `x`, as a tuple.
"""
@generated _coupled_reads(x) = Expr(:tuple, _coupled_paths(x, :x)...)

# On a device a read's kernel cannot keep the weights' mirror for the
# flush, so it is kept from the modifiers' mirrors `x̄` before the reverse
# pass.
@doc raw"""
Return the expressions that keep each coupled read's weights' mirror from
the mirror `m`, walked along the paths `_coupled_paths` takes, by field
name, or by index through a tuple.
"""
function _mirror_paths(::Type{T}, ex, m) where {T}
    T <: Recent && return Any[]
    _holds_type(_across_leaf, T) || return Any[]
    paths = Any[]
    for (i, F) in enumerate(fieldtypes(T))
        mi = T <: Tuple ? :(_mirror_entry($m, $i)) :
            :(cotangent($m, $(QuoteNode(fieldname(T, i)))))
        append!(paths, _mirror_paths(F, :(getfield($ex, $i)), mi))
    end
    return paths
end
function _mirror_paths(::Type{<:_BoundRecent{R}}, ex, m) where {R}
    _has_coupling(R) || return Any[]
    return Any[:(_keep_mirror!(getfield($ex, :w̄), cotangent($m, :w)))]
end
@doc raw"""
Return entry `i` of a tuple mirror `x̄`, or `nothing` for any other mirror.
"""
_mirror_entry(x̄::Tuple, i) = x̄[i]
_mirror_entry(x̄, i) = nothing
# After its helpers: a generator sees only the methods defined before it.
@doc raw"""
Keep the weights' mirror of each coupled read in `x` from the modifiers'
mirrors `x̄`.
"""
@generated function _keep_mirrors!(x, x̄)
    return Expr(:block, _mirror_paths(x, :x, :x̄)..., nothing)
end

@doc raw"""
Return, for a `Recent` type `T`, whether it is a coupled `Recent(n)`,
whose windows reads with the same `n` share, and `nothing` to walk any other
type's fields.
"""
_shared_leaf(::Type{T}) where {T} = T <: Recent ? _shares_windows(T) : nothing
@doc raw"""
Return whether the `Recent` type `R` is a coupled `Recent(n)`.
"""
function _shares_windows(::Type{R}) where {R <: Recent}
    return fieldtype(R, :w) <: _Ones &&
        fieldtype(R, :coupling) <: AbstractMatrix
end
@doc raw"""
Return the field paths from `ex`, a value of type `T`, to the `n` of each
coupled `Recent(n)` inside it, bound or not.
"""
function _shared_paths(::Type{R}, ex) where {R <: Recent}
    return _shares_windows(R) ? Any[:(getfield($ex, :w).n)] : Any[]
end
function _shared_paths(::Type{T}, ex) where {T}
    _holds_type(_shared_leaf, T) || return Any[]
    paths = Any[]
    for (i, F) in enumerate(fieldtypes(T))
        append!(paths, _shared_paths(F, :(getfield($ex, $i))))
    end
    return paths
end
# After its helpers: a generator sees only the methods defined before it.
@doc raw"""
Return the `n` of each coupled `Recent(n)` inside `x`, as a tuple.
"""
@generated _shared_counts(x) = Expr(:tuple, _shared_paths(x, :x)...)

# == Binding ==

@doc raw"""
Bind every `Recent` inside `x` to the buffer `H` (and its cotangent `H̄`),
rebuilding only the values that hold one, with one set of shared windows
for the call (`_shared_windows`).
"""
_bind(x, H, H̄, o) = _bind(Val(_reads_outputs(x)), x, H, H̄, o)
_bind(::Val{false}, x, H, H̄, o) = x
_bind(::Val{true}, x, H, H̄, o) = _bound(x, H, H̄, o, _shared_windows(x, H))
@doc raw"""
Return `x` with every `Recent` inside it bound to the buffer `H`, using
the shared windows `s`.
"""
_bound(x, H, H̄, o, s) = _bound(Val(_reads_outputs(x)), x, H, H̄, o, s)
_bound(::Val{false}, x, H, H̄, o, s) = x
_bound(::Val{true}, x::Recent, H, H̄, o, s) = _BoundRecent(x, H, H̄, o, s)
function _bound(::Val{true}, x::_BoundRecent, H, H̄, o, s)
    return _BoundRecent(x.x, H, H̄, o, s)
end
function _bound(::Val{true}, x::Tuple, H, H̄, o, s)
    return map(y -> _bound(y, H, H̄, o, s), x)
end
function _bound(::Val{true}, x::NamedTuple{K}, H, H̄, o, s) where {K}
    return NamedTuple{K}(_bound(Tuple(x), H, H̄, o, s))
end
function _bound(::Val{true}, x::Derived, H, H̄, o, s)
    return Derived(x.f, _bound(x.args, H, H̄, o, s))
end
function _bound(::Val{true}, x, H, H̄, o, s)
    fs = map(f -> _bound(f, H, H̄, o, s), Tuple(ConstructionBase.getfields(x)))
    return constructorof(typeof(x))(fs...)
end

@doc raw"""
Return the mirrors `ā` of a parameter's arguments, or without one a
`nothing` mirror for each argument when any reads the outputs, as their
cotangent must still reach the buffer.
"""
_arg_mirrors(ā, args) = ā
_arg_mirrors(::Nothing, args) = _no_mirrors(Val(_reads_outputs(args)), args)
@doc raw"""
Return a `nothing` mirror for each argument in `args` when any reads the
outputs, and `nothing` otherwise.
"""
_no_mirrors(::Val{false}, args) = nothing
_no_mirrors(::Val{true}, args) = map(_ -> nothing, Tuple(args))
