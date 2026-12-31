# A call with its trace: the output of `op` (a `Recurrence` or its
# `_WithState`) and each modifier's trace, built after the run from the
# records the rule keeps, or in each step of a run without records.

# == _WithTrace ==

# `sel` holds the parts of the trace it builds, a flag for each modifier and
# one for the pressure (see `_selection`); a part it does not build is an
# empty array of the same type, so it costs nothing in the cotangent.
struct _WithTrace{O <: AbstractOperator, P} <: AbstractOperator
    op::O
    sel::P
end
# The whole trace, with every part selected.
_WithTrace(op) = _WithTrace(op, _all_parts(Val(_nmodifiers(op))))
_nmodifiers(r::Recurrence) = length(r.modifiers)
_nmodifiers(w::_WithState) = _nmodifiers(w.r)

# Routed as its operator is, on a device too.
uses_adjoint(w::_WithTrace, ::Run) = uses_adjoint(w.op, Run())
_type_adjoint(w::_WithTrace) = _type_adjoint(w.op)
_device_ready(w::_WithTrace) = _device_ready(w.op)
_plain_what(w::_WithTrace) = _plain_what(w.op)
_plain_whys(w::_WithTrace) = _plain_whys(w.op)
_device_whys(w::_WithTrace) = _device_whys(w.op)

function _run_forward(w::_WithTrace, gain, add, h, s0, τ0, stop)
    y, cache = _run_forward(w.op, gain, add, h, s0, τ0, stop, Val(:traced))
    return (y, _traces(_traced_recurrence(w.op), cache, w.sel)), cache
end
# The modifiers are read from the operator, not the cache.
_traced_recurrence(r::Recurrence) = r
_traced_recurrence(w::_WithState) = w.r
# On host arrays a call writes each modifier's trace in its step
# (`_TraceSink`); elsewhere it runs the traced rule's forward pass.
_primal(w::_WithTrace, args::Vararg{Any, N}) where {N} = first(
    _run_forward(w, args...)
)
function _primal(w::_WithTrace, gain, add, h::_HostHistory, s0, τ0, stop)
    Tp = float(param_eltype((_traced_recurrence(w.op), gain, add, h, s0)))
    return _host_trace_primal(Tp, w, gain, add, h, s0, τ0, stop)
end
function _host_trace_primal(::Type, w::_WithTrace, gain, add, h, s0, τ0, stop)
    y, tr = _traced_primal(w.op, gain, add, h, s0, τ0, stop, w.sel.modifiers)
    return y, _selected_trace(tr, w.sel)
end
function _traced_primal(r::Recurrence, gain, add, h, s0, τ0, stop, picks)
    Y, _, _, tr = _recur(r, gain, add, h, s0, τ0, stop, Val(:trace); picks)
    return Y, tr
end
function _traced_primal(w::_WithState, gain, add, h, s0, τ0, stop, picks)
    Y, H, states, tr, rows = _recur(
        w.r, gain, add, h, s0, τ0, stop, Val(:trace); picks,
        stated = true, own = w.own
    )
    return (Y, _state(w.r, Y, H, states, h, τ0, rows)), tr
end

# == Trace sinks ==

# A modifier's trace as the run writes it, with copies `v` and `s` of the
# step's inputs for a step on the whole vectors that is not pointwise.
# `out` starts unset, as each step writes its column. A sink that is not
# `on`, for a trace the call does not record, has no columns and writes
# nothing, so its modifier's trace costs nothing; it keeps the type of one
# that is on.
struct _TraceSink{O, V, W}
    out::O
    v::V
    s::W
    S::Int
    on::Bool
end
# A modifier whose state never changes writes no trace: its trace is zeros.
struct _NoTrace{O}
    out::O
end
function _sinks(
        ::Val, h, ::Type{Tp}, ms, states, S, T, picks = nothing
    ) where {Tp}
    return nothing
end
function _sinks(
        ::Val{:trace}, h, ::Type{Tp}, ms, states, S, T, picks = nothing
    ) where {Tp}
    ons = picks === nothing ? map(_ -> true, ms) : picks
    return map(ms, states, ons) do m, s, on
        n = ntrace(m, S)
        isstateless(m) && return _NoTrace(_zeros(h, Tp, n, T))
        out = _unset(h, Tp, n, on ? T : 0)
        _strata_loop(m) && return _TraceSink(out, nothing, nothing, S, on)
        return _TraceSink(out, _zeros(h, Tp, S), similar(s), S, on)
    end
end
_sink_traces(::Nothing) = nothing
_sink_traces(rec::Tuple) = map(R -> R.out, rec)

# A trace sink keeps no records.
_record!(::Union{_TraceSink, _NoTrace}, v, s, t, k) = nothing
@inline _trace_step!(::_NoTrace, m, v, s, v′, s′, τ, t, k) = nothing
_stage_rec!(::_NoTrace, m, v, s, τ, t, coupling = nothing) = _stage!(
    m, v, s, τ, coupling
)
# Stratum `k`'s trace of a pointwise modifier at step `t`, into its rows of
# the step's column.
@inline function _trace_step!(R::_TraceSink, m, v, s, v′, s′, τ, t, k)
    R.on || return nothing
    r = @inline _unit_trace(m, v, s, v′, s′, τ, k)
    vals = _trace_values(m, r, Val(ntrace(m, 1)))
    _scatter!(view(R.out, :, t), vals, R.S, k)
    return nothing
end
# A pointwise modifier's step runs and writes its trace stratum by stratum,
# as `_thread` does; any other keeps its inputs, then writes its trace.
function _stage_rec!(R::_TraceSink, m, v, s, τ, t, coupling = nothing)
    return _stage_trace!(Val(_strata_loop(m)), R, m, v, s, τ, t, coupling)
end
function _stage_trace!(::Val{true}, R, m, v, s, τ, t, coupling = nothing)
    for k in eachindex(v, s)
        vk, sk = v[k], s[k]
        v′, s′ = _step(m, vk, sk, τ, k)
        v[k], s[k] = v′, s′
        _trace_step!(R, m, vk, sk, v′, s′, τ, t, k)
    end
    return nothing
end
function _stage_trace!(::Val{false}, R, m, v, s, τ, t, coupling = nothing)
    R.on || return _stage!(m, v, s, τ, coupling)
    _copy_trace!(R.v, v)
    _copy_trace!(R.s, s)
    _stage!(m, v, s, τ, coupling)
    _trace_column!(R, m, v, s, τ, t, coupling)
    return nothing
end
# Step `t`'s column of a whole-step trace, from the inputs kept in `R` and
# the outputs `v` and `s`.
function _trace_column!(R, m, v, s, τ, t, coupling = nothing)
    col = view(R.out, :, t)
    fill!(col, zero(eltype(col)))
    _trace!(col, m, R.v, R.s, v, s, τ, coupling)
    return nothing
end

# == Traces from the records ==

# Only the parts a selection names are built; the others are empty.
function _traces(r, c, sel)
    (; rec, D, S, T, τ0) = c
    H = _cache_buffer(c)
    ms = _bind(r.modifiers, H, nothing, D - τ0 + 1)
    modifiers = _traces(
        ms, rec, c.states, sel.modifiers, H, D, S, T, τ0, r.coupling
    )
    pressure = _pressure_trace(sel.pressure, r, c)
    return (; modifiers, pressure)
end
# A pressure not built comes from records with no steps, so it has the type
# of one that is.
function _pressure_trace(keep, r, c)
    pr = keep ? c.pr : map(_no_times, c.pr)
    return _output_layout(_pressures(r.coupling, pr), c.h)
end
# An array like `x` with no columns, or with no rows or columns: the trace
# of a part not built.
_no_times(x::AbstractVector) = similar(x, 0)
_no_times(x::AbstractMatrix) = similar(x, size(x, 1), 0)
_no_times(::Nothing) = nothing
_no_parts(x::AbstractMatrix) = similar(x, 0, 0)
# A step's outputs are the next modifier's inputs, or the buffer's row for the
# last.
function _traces(
        ::Tuple{}, ::Tuple{}, ::Tuple{}, ::Tuple{}, H, D, S, T, τ0, coupling
    )
    return ()
end
function _traces(
        ms::Tuple, rec::Tuple, finals::Tuple, picks::Tuple, H, D, S, T, τ0,
        coupling
    )
    rest = Base.tail(rec)
    out = _trace_of(
        first(picks), first(ms), first(rec), rest, first(finals), H, D, S,
        T, τ0, coupling
    )
    others = _traces(
        Base.tail(ms), rest, Base.tail(finals), Base.tail(picks), H, D, S, T,
        τ0, coupling
    )
    return (out, others...)
end
function _trace_of(keep::Bool, m, R, rest, final, H, D, S, T, τ0, coupling)
    out = _zeros(H, eltype(H), keep ? ntrace(m, S) : 0, keep ? T : 0)
    if keep && !isstateless(m)
        for t in 1:(T - 1)
            _trace_at!(
                out, m, R, rest, _states_at(R.S, t + 1), H, D, t, τ0, coupling
            )
        end
        # The final state on its own, so each call sees one type.
        _trace_at!(out, m, R, rest, final, H, D, T, τ0, coupling)
    end
    return out
end
# A trace written in the run's steps, with the parts a selection does not
# name dropped.
function _selected_trace(tr, sel)
    modifiers = map(tr.modifiers, sel.modifiers) do x, keep
        keep ? x : _no_parts(x)
    end
    pressure = sel.pressure ? tr.pressure : _no_times(tr.pressure)
    return (; modifiers, pressure)
end

function _trace_at!(
        out, m, R, rest, s′, H, D, t, τ0, coupling = nothing
    )
    v, s = view(R.V, :, t), _states_at(R.S, t)
    v′ = _outputs_at(rest, H, D, t)
    _trace!(view(out, :, t), m, v, s, v′, s′, τ0 + t - 1, coupling)
    return nothing
end
_outputs_at(::Tuple{}, H, D, t) = view(H, D + t, :)
_outputs_at(rec::Tuple, H, D, t) = view(first(rec).V, :, t)

# == Reverse pass ==

# A modifier's records with its trace cotangent `T̄` and the buffers for the
# cotangents its trace sends to the step's inputs. `F` is the state after
# the last step, which no later step records. `live` is false for an
# all-zero `T̄`, as a loss that reads another modifier's trace gives.
const _TracedRecord = NamedTuple{(:V, :S, :A, :T̄, :V̄, :S̄, :F, :live)}
_traced_records(rec, ::Nothing, finals, S) = rec
function _traced_records(rec, T̄s::Tuple, finals, S)
    return map((R, T̄, F) -> _traced_record(R, T̄, F, S), rec, T̄s, finals)
end
_traced_record(R, ::Nothing, F, S) = R
function _traced_record(R, T̄, F, S)
    return (;
        R..., T̄, V̄ = _zeros(R.V, eltype(R.V), S),
        S̄ = zero(_states_at(R.S, 1)), F, live = !iszero(T̄),
    )
end
# The state after step `t`: the next step's recorded state, or the final
# one. A step's value after it is the next modifier's record (`_output_at`).
Base.@propagate_inbounds function _state_after(R, k, t)
    return t < size(R.V, 2) ? _state_at(R.S, k, t + 1) : R.F[k]
end

# `_trace_out` adds the trace's share of the step's output cotangents and
# returns its share of the inputs', which `_trace_in` adds after the pullback.
# `rest` and `y` give the step's value after it; only a traced record reads
# them.
function _trace_out(R, m, m̄, v̄, s̄, v, s, τ, t, k, rest, y)
    return v̄, s̄, nothing, nothing
end
function _trace_out(R::_TracedRecord, m, args...)
    return _trace_out(Val(isstateless(m)), R, m, args...)
end
# A modifier whose state never changes has no trace, so no cotangent.
function _trace_out(::Val{true}, R, m, m̄, v̄, s̄, v, s, τ, t, k, rest, y)
    return v̄, s̄, nothing, nothing
end
# At stratum `k`, from its entries of the trace's cotangent.
@inline function _trace_out(
        ::Val{false}, R, m, m̄, v̄, s̄, v, s, τ, t, k, rest, y
    )
    z = zero(v̄)
    R.live || return v̄ + z, s̄ + z, z, z
    S = length(R.V̄)
    r̄ = _gather(view(R.T̄, :, t), Val(ntrace(m, 1)), S, k)
    v′, s′ = _output_at(rest, y, t, k), _state_after(R, k, t)
    a, b, c, d = @inline _unit_trace_back(m̄, m, r̄, v, s, v′, s′, τ, k)
    return v̄ + c, s̄ + d, z + a, z + b
end
_trace_in(::Nothing, x̄) = x̄
_trace_in(a, x̄) = x̄ + a

# The same for a vector-level step, with the inputs' share in the record's
# buffers. A trace that is the state after the step (`_trace_is_state`) is
# added into `s̄` alone.
_trace_out!(R, m, m̄, v̄, s̄, v, s, τ, t, rest, y, coupling = nothing) = nothing
_trace_is_state(m) = _whole_step(m) && !_has_whole_trace(m)
function _trace_out!(
        R::_TracedRecord, m, m̄, v̄, s̄, v, s, τ, t, rest, y, coupling = nothing
    )
    (isstateless(m) || !R.live) && return nothing
    _trace_is_state(m) && return _add_trace_column!(s̄, R.T̄, t)
    r̄, v′ = view(R.T̄, :, t), _output_at(rest, y, t, :)
    # The final state on its own, so each call sees one type.
    if t < size(R.V, 2)
        s′ = _states_at(R.S, t + 1)
        _trace_back!(R, m, m̄, v̄, s̄, r̄, v, s, v′, s′, τ, nothing, coupling)
    else
        _trace_back!(R, m, m̄, v̄, s̄, r̄, v, s, v′, R.F, τ, nothing, coupling)
    end
    return nothing
end
# An `Allocate` with imports records its state, then the imports. While a
# step's imports have no cotangent its trace folds into the state's
# cotangent, as a state trace does, and its buffers stay zero for
# `_trace_in!`.
function _trace_out!(
        R::_TracedRecord, m::_TracedImports, m̄, v̄, s̄, v, s, τ, t, rest, y,
        coupling = nothing
    )
    R.live || return nothing
    n, col = length(s̄), view(R.T̄, :, t)
    if iszero(view(col, (n + 1):length(col)))
        s̄ .+= view(col, 1:n)
        R.V̄ .= zero(eltype(R.V̄))
        R.S̄ .= zero(eltype(R.S̄))
        return nothing
    end
    _trace_back!(
        R, m, m̄, v̄, s̄, col, v, s, nothing, nothing, τ, _column(R.A, t),
        coupling
    )
    return nothing
end
_trace_in!(R, m, v̄, s̄) = nothing
function _trace_in!(R::_TracedRecord, m, v̄, s̄)
    (_trace_is_state(m) || !R.live) && return nothing
    v̄ .+= R.V̄
    s̄ .+= R.S̄
    return nothing
end
# Column `t` of a trace's cotangent, added into the cotangent of the state
# after the step.
function _add_trace_column!(s̄, T̄, t)
    n = length(s̄)
    length(T̄) == n * size(T̄, ndims(T̄)) ||
        throw(DimensionMismatch("a trace column is not the state's length"))
    o = (t - 1) * n
    checkbounds(T̄, (o + 1):(o + n))
    _on_gpu(s̄) && return (s̄ .+= view(vec(T̄), (o + 1):(o + n)); nothing)
    @inbounds for k in 1:n
        s̄[k] += T̄[o + k]
    end
    return nothing
end

# The trace's pullback at one step: a whole-step modifier's own `pullback!`,
# or each stratum's or group's, which writes only its own entries of the
# cotangents. Those that share a parameter add into stacked copies of its
# cotangent, as their step pullbacks do. `after` is the state after the step
# where the run kept it (`_keeps_after`), so a whole-step pullback need not
# compute it again. `v′` and `s′` are the step's outputs from the records,
# which a stratum's or group's pullback reads.
function _trace_back!(
        R, m, m̄, v̄, s̄, r̄, v, s, v′, s′, τ, after = nothing,
        coupling = nothing
    )
    R.V̄ .= zero(eltype(R.V̄))
    R.S̄ .= zero(eltype(R.S̄))
    if _whole_step(m)
        grads = (;
            piece = m̄, trace = r̄, v = R.V̄, s = R.S̄, v′ = v̄, s′ = s̄, after,
        )
        _written(m, pullback!(grads, m, Trace(), v, s, τ))
        return nothing
    end
    B = _blocks(m)
    layout = _trace_layout(B, length(v), coupling)
    G = _ngroups_of(layout)
    accs = _accumulators(Serial(), v, G, G, _param_slots(m̄, m))
    R̄ = (; V̄ = R.V̄, S̄ = R.S̄)
    _reduce_blocks!(
        _trace_back_blocks!, accs, G, R̄, v̄, s̄, r̄, v, s, v′, s′, τ, m, B, G,
        layout
    )
    _reduce!(accs)
    return nothing
end
function _trace_back_blocks!(
        gs, acc, R̄, v̄, s̄, r̄, v, s, v′, s′, τ, m, B, G, layout
    )
    m̄ = _unown(acc)
    nv, ns = _trace_shape(B)
    V, Σ = Val(nv), Val(ns)
    for g in gs
        r̄g = _gather(r̄, Val(ntrace(m, nv)), G, g)
        a, b, c, d = @inline _unit_trace_back(
            m̄, m, r̄g, _unit_of(B, v, V, layout, g), _unit_of(B, s, Σ, G, g),
            _unit_of(B, v′, V, layout, g), _unit_of(B, s′, Σ, G, g), τ, g
        )
        _add_unit!(B, R̄.V̄, a, V, layout, g)
        _add_unit!(B, R̄.S̄, b, Σ, G, g)
        _add_unit!(B, v̄, c, V, layout, g)
        _add_unit!(B, s̄, d, Σ, G, g)
    end
    return nothing
end
# Add a stratum's cotangent, or a group's tuple of them, into its entries.
Base.@propagate_inbounds function _add_unit!(::Nothing, x, a, n, G, g)
    x[g] += a
    return nothing
end
Base.@propagate_inbounds function _add_unit!(::Val, x, a::Tuple, n, G, g)
    _scatter!(x, map(+, _gather(x, n, G, g), a), G, g)
    return nothing
end
