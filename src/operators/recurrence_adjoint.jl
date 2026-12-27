# == The rule: pullback! and the reverse pass ==

# The rule of a `Recurrence`. Each step's core `v = gain ⊙ x + add` has a
# local pullback; the work is sending the pressure's cotangent back through
# the coupling and kernel into the buffer's cotangent `H̄`.

# `grads` is `(; piece, y, args)`, with `args` mirroring
# `(gain, add, history, states, start, stop)`.
function pullback!(grads, r::Recurrence, ::Run, c)
    _check_rule(r)
    ḡain, ādd, h̄, s̄0 = grads.args
    _reverse!(c, grads.y, grads.piece, ḡain, ādd, h̄, s̄0, nothing)
    return nothing
end
# The rule is for a recurrence whose parts all take it. A call routes any
# other to plain AD, so this is reached only by calling the rule directly,
# and says which part has no pullback rather than failing inside a step.
_check_rule(r::Recurrence) = uses_adjoint(r, Run()) || _no_rule(r)
@noinline function _no_rule(r::Recurrence)
    C = r.coupling
    C_why = _primary_adjoint(C) === :none ? (_part_why(C),) : ()
    whys = (
        _no_adjoint_kernel(r.kernel)..., C_why...,
        _no_adjoint(r.modifiers...)...,
    )
    throw(
        ArgumentError(
            "this Recurrence does not take the rule, so it is " *
                "differentiated by plain AD: " * join(unique(whys), "; ")
        )
    )
end
function pullback!(grads, w::_WithState, ::Run, c)
    _check_rule(w.r)
    Ȳ, st̄ = grads.y
    ḡain, ādd, h̄, s̄0 = grads.args
    _reverse!(c, Ȳ, cotangent(grads.piece, :r), ḡain, ādd, h̄, s̄0, st̄)
    return nothing
end
# A zero trace cotangent adds nothing, so the steps skip the traces' and the
# pressure's pullbacks; when both are zero the cache passes on unchanged, as
# rebuilding it costs a runtime `merge` under some AD backends.
function pullback!(grads, w::_WithTrace, ::Run, c)
    ȳ, tr̄ = grads.y
    T̄s = cotangent(tr̄, :modifiers)
    Q̄ = cotangent(tr̄, :pressure)
    inner = (; piece = cotangent(grads.piece, :op), y = ȳ, args = grads.args)
    quiet = _zero_trace(Q̄)
    _zero_trace(T̄s) && quiet && return pullback!(inner, w.op, Run(), c)
    rec = _zero_trace(T̄s) ? c.rec :
        _traced_records(c.rec, T̄s, c.states, c.S)
    pr = quiet ? c.pr : merge(c.pr, (; Q̄ = _strata_rows(Q̄)))
    return pullback!(inner, w.op, Run(), _with_fields(c, (; rec, pr)))
end
# `merge(c, x)` for a named tuple `x` whose names are all in `c`, with the
# names and order of `c`, so its type is inferred from the argument types.
@generated function _with_fields(
        c::NamedTuple{N}, x::NamedTuple{M}
    ) where {N, M}
    issubset(M, N) || throw(
        ArgumentError(
            "the fields $(M) are not all among the fields $(N) of the state"
        )
    )
    vals = map(N) do n
        src = n in M ? :x : :c
        :(getfield($src, $(QuoteNode(n))))
    end
    return :(NamedTuple{$N}(($(vals...),)))
end
# The pressure's cotangent as strata × steps, a row for one series.
_strata_rows(Q̄::AbstractVector) = reshape(Q̄, 1, length(Q̄))
_strata_rows(Q̄::AbstractMatrix) = Q̄
_strata_rows(::Nothing) = nothing
_zero_trace(::Nothing) = true
_zero_trace(T̄s::Tuple) = all(_zero_trace, T̄s)
_zero_trace(T̄::AbstractArray) = iszero(T̄)

# The default executor is passed as the singleton `Serial()`, so the loops
# hold no abstractly typed executor. Parameters that read across strata share
# one window cache per step, so their reverse pass runs serially.
function _reverse!(c, Ȳ, r̄, ḡain, ādd, h̄, s̄0, st̄)
    return _reverse_computed!(_computed(c), c, Ȳ, r̄, ḡain, ādd, h̄, s̄0, st̄)
end
function _reverse_run!(c, Ȳ, r̄, ḡain, ādd, h̄, s̄0, st̄)
    _count_pullback()
    return _reverse_on!(_cache_buffer(c), c, Ȳ, r̄, ḡain, ādd, h̄, s̄0, st̄)
end
# The pass on the buffer `H` as the run read it.
function _reverse_on!(H, c, Ȳ, r̄, ḡain, ādd, h̄, s̄0, st̄)
    (; r, D, S, T, τ0) = c
    H̄ = _seeded(c, H, Ȳ, D)
    # Parameters that read the outputs send their cotangents into `H̄`. The
    # bound modifiers enter the step loop through a function barrier.
    modifiers = _bind(r.modifiers, H, H̄, D - τ0 + 1)
    if _reads_across(modifiers)
        _reverse!(
            Serial(), c, modifiers, H, H̄, Ȳ, r̄, ḡain, ādd, h̄, s̄0, st̄
        )
    else
        _with_executor(
            _reverse!, c, modifiers, H, H̄, Ȳ, r̄, ḡain, ādd, h̄, s̄0, st̄
        )
    end
    return nothing
end

function _reverse!(ex, c, modifiers, H, H̄, Ȳ, r̄, ḡain, ādd, h̄, s̄0, st̄)
    (; r, kernel, gain, h, s0, τ0, L, D, S, T, pr, rec, init) = c
    coupling = r.coupling
    h̄end = cotangent(st̄, :history)
    h̄end === nothing || _seed_history!(H̄, h̄end, T)
    ḡ = cotangent(r̄, :kernel)
    C̄ = cotangent(r̄, :coupling)
    m̄s = _mirrors(cotangent(r̄, :modifiers), modifiers)
    _on_gpu(H) && _keep_mirrors!(modifiers, m̄s)
    s̄s = map(m -> _zeros(H, eltype(H), nstate(m, S)), modifiers)
    _seed_states!(s̄s, cotangent(st̄, :states))
    lanes = _independent(coupling, kernel, modifiers, rec, H) &&
        _runs_lanes(ex, H, kernel, L, S)
    # The sums over all strata add into one column.
    kbuf = _kernel_buffer(ḡ, kernel, H, lanes ? 1 : S, L)
    # Matrix gain and add inputs have a slot per stratum and step, a fixed
    # kernel's goes through `kbuf`, and steps on the calling task
    # (`_steps_back!`) are not copied.
    ādd, ḡain = _input_slots(ādd, c.add), _input_slots(ḡain, gain)
    kslots = _kernel_slots(ḡ, kernel)
    work = S * _kwork(kernel, S, L)
    if _independent(coupling, kernel, modifiers, rec, H)
        m̄v = _all_pointwise(modifiers) ? _step_slots(m̄s, modifiers, H) : m̄s
        acc = (; ādd, ḡain, C̄, ḡ = kslots, m̄s = m̄v)
        U = _nunits(modifiers, S)
        accs = _accumulators(ex, H, U, _work(_RunLoop(), H, T * work), acc)
        if lanes
            _reduce_blocks!(
                _series_back!, accs, U,
                H̄, kbuf, s̄s, rec, pr, gain, coupling, _lanes(kernel, H, S),
                modifiers, H, τ0, L, D, T
            )
        else
            body = _gathers(H, kernel, modifiers) ? _series_gather_back! :
                _series_back!
            _reduce_blocks!(
                body, accs, U,
                H̄, kbuf, s̄s, rec, pr, gain, coupling, kernel, modifiers, H,
                τ0, L, D, T
            )
        end
    else
        m̄v = _all_pointwise(modifiers) ? _step_slots(m̄s, modifiers, H) :
            _Owned(m̄s)
        C̄s = _coupling_slots(C̄, coupling)
        acc = (; ādd, ḡain, C̄ = C̄s, ḡ = kslots, m̄s = m̄v)
        accs = _accumulators(ex, H, S, _work(_StepLoop(), H, work), acc)
        # The per-pass buffers of vector modifiers that ask for one, which
        # their step pullbacks fill a column of and `_finish_pass!` reads.
        bufs = map(
            (m, m̄) -> _pass_buffer(H, eltype(H), m, m̄, S, T), modifiers, m̄s
        )
        _steps_back!(
            accs,
            H̄,
            kbuf,
            s̄s,
            rec,
            bufs,
            pr,
            gain,
            coupling,
            kernel,
            modifiers,
            H, τ0, L, D, S, T
        )
        _tuples_foreach(
            (m, m̄, R, b) -> _finish_pass!(m̄, m, R, b, τ0),
            Tuple(modifiers), Tuple(m̄s), Tuple(rec), Tuple(bufs)
        )
    end
    _reduce!(accs)
    _kernel_finish!(ḡ, kbuf, kernel)
    # An `Init` that reads the outputs adds into the history rows of `H̄`,
    # so the history is scattered after it.
    if s0 === nothing
        _tuples_foreach(
            Tuple(modifiers), Tuple(m̄s), Tuple(s̄s), Tuple(init)
        ) do m, m̄, s̄, s
            _init_back!(
                (; piece = m̄, s = s̄, history = h̄), m, s, h, τ0, coupling
            )
        end
    elseif s̄0 !== nothing
        foreach((a, b) -> a === nothing || (a .+= b), s̄0, s̄s)
    end
    _flush!(modifiers)
    _scatter_history!(h̄, H̄, h, D)
    return nothing
end

# == Which calls take the rule on device arrays ==

_slots(x̄) = x̄
_slots(x̄::AbstractMatrix) = _Owned(x̄)
# A gain or add parameter's slots carry the parameter, so a step adds its
# cotangent through `add_param!` (see `_ParamSlots`).
_input_slots(x̄, x) = _slots(x̄)
_input_slots(::Nothing, x::_ParamInput) = nothing
_input_slots(x̄, x::_ParamInput) = _ParamSlots(_param_slots(x̄, x), x)
# Takes the rule on device arrays (`_device_gate`): a fixed or dense
# time-varying kernel, a pointwise or on-device dense coupling and
# modifiers whose steps run per stratum or per group.
function _device_ready(r::Recurrence{<:_DeviceKernel})
    return _device_coupling(r.coupling) && _device_modifiers(r.modifiers)
end
# A pairwise kernel reverses one sender per kernel index
# (`_device_pairwise_back!`).
function _device_ready(
        r::Recurrence{<:Union{Pairwise, TimeVarying{<:Any, <:Pairwise}}}
    )
    return _device_coupling(r.coupling) && _device_modifiers(r.modifiers)
end
# Names the parts that keep a recurrence from the rule on device arrays.
function _device_whys(r::Recurrence)
    C = r.coupling
    out = String[]
    _device_coupling(C) ||
        push!(out, "the coupling, a $(typeof(C)), has no rule on device arrays")
    foreach(r.modifiers) do m
        _device_modifier(m) ||
            push!(out, "$(nameof(typeof(m))) has no rule on device arrays")
    end
    isempty(out) || return out
    K = nameof(typeof(r.kernel))
    return ["the kernel, a $K, has no rule on device arrays"]
end
_device_whys(w::_WithState) = _device_whys(w.r)
_device_coupling(C) = false
_device_coupling(::Union{UniformScaling, Diagonal}) = true
_device_coupling(C::AbstractMatrix) = _on_gpu(C)
# A coupling over time: see `_device_tv_coupling_back!`.
_device_coupling(C::_TVCoupling) = _on_gpu(C.x)
_device_coupling(C::_PiecewiseCoupling) = _on_gpu(C.x.x)
_device_modifiers(::Tuple{}) = true
function _device_modifiers(ms::Tuple)
    return _device_modifier(first(ms)) && _device_modifiers(Base.tail(ms))
end
# A pure step takes the rule on a device with any parameters, as its step
# and pullback, and those of its `init`, read them inside the kernel. A
# whole-step modifier's `forward!` and `pullback!` would index the device
# arrays from the host, so only the built-in ones below take it.
_device_modifier(m) = _step_rule(m)
_device_modifier(m::Transform) = _strata_loop(m)
# Built-in group steps reverse in blocks, as their forward steps run.
_device_modifier(m::Union{Depletion, Allocate{<:Any, Nothing}}) = true
# With imports its groups reverse in blocks too; its pattern and spill
# reverse as a coupling and a `Redistribute` do.
function _device_modifier(m::Allocate{<:Any, <:_AllocateImports})
    (; pattern, spill) = m.imports
    return _device_coupling(pattern) && _device_spill(spill)
end
_device_spill(::Nothing) = true
_device_spill(r::Redistribute) = _device_modifier(r)
# A whole step on the calling task, whose loops run as kernels. Each origin
# or stratum writes only its own entries of the moves' cotangent, so the
# step reverses without per-block copies; an intensity read from a
# parameter stacks only the cotangents origins share. The kernels index
# every entry, which a dense array holds, as does a reshape or view of one,
# such as of a parameter vector as AD passes it; a `Diagonal`, triangular or
# sparse matrix does not, so any other matrix keeps plain AD.
const _DeviceMovement = TimeVarying{Secondary, <:_Movement}
_device_modifier(m::Redistribute{<:Any, <:AbstractMatrix}) = _dense_moves(m.M)
function _device_modifier(m::Redistribute{<:Any, <:_DeviceMovement})
    return _dense_moves(m.M.x.K) && _device_intensity(m.M.x.E)
end
# An intensity that is not a matrix is a parameter, read through `param` and
# reversed through `add_param!`, such as a `PerStratum`, a `TimeVarying`, a
# `Derived` or a `Recent`. `_param_slots` stacks every cotangent leaf of one
# it does not know to be written per origin, so any parameter is safe.
_device_intensity(E) = true
_device_intensity(E::AbstractMatrix) = _dense_moves(E)
_dense_moves(M) = false
_dense_moves(::DenseArray) = true
_dense_moves(M::Union{Base.ReshapedArray, SubArray}) = _dense_moves(parent(M))

# == Mirrors and their slots per block ==

_kernel_slots(ḡ, kernel) = _Owned(ḡ)
_kernel_slots(ḡ, kernel::TimeVarying) = ḡ
_kernel_slots(ḡ, kernel::TimeVarying{<:Any, <:Pairwise}) = _Owned(ḡ)
# Each stratum writes only its own rows of a per-stratum kernel's cotangent,
# so blocks share it rather than each holding a copy of every stratum's.
_kernel_slots(ḡ, kernel::TimeVarying{<:Any, <:PerStratum}) = _Owned(ḡ)
_kernel_slots(ḡ, kernel::TimeVarying{<:Any, <:_Piecewise{<:PerStratum}}) =
    _Owned(ḡ)
# The pairwise kernels as the reverse pass reads them, fixed ones oldest first.
const _ReversedPairwise = Union{
    _OldestFirstPairwise, TimeVarying{<:Any, <:Pairwise},
}
# A mirror as the calling task writes it.
_own(x̄) = x̄
_own(x̄::_Owned) = x̄.x
# On the host it runs on the calling task, as tasks spawned every step cost
# more than the loop; on device arrays it is one kernel.
_step_accs(accs) = (first(accs), ())
_step_accs(accs::Tuple{Any, _Stacked}) = accs
# A scale every stratum shares is copied once per block for the whole pass;
# a `Diagonal`'s entries are each written by one stratum, and other
# couplings reverse on the calling task.
_coupling_slots(C̄, C) = _Owned(C̄)
_coupling_slots(C̄, C::UniformScaling) = C̄
# A `PerStratum` parameter is written at one stratum or group per entry, so
# blocks share it; any other leaf is copied per block.
_param_slots(m̄, x) = _param_leaves(m̄, x)
_param_slots(m̄, ::Union{PerStratum, TimeVarying{<:Any, <:PerStratum}}) =
    _own_leaf(m̄)
_own_leaf(::Nothing) = nothing
_own_leaf(m̄) = _Owned(m̄)
# Unrolled field by field: a loop, recursion or `map` widens the field types,
# and `map` over more than 32 allocates. A mirror not shaped like its object,
# such as a bound wrapper's, keeps its leaves shared.
_param_leaves(m̄, x) = m̄
@generated function _param_leaves(m̄::Tuple, x::Tuple)
    n = fieldcount(m̄)
    n == fieldcount(x) || return :m̄
    leaves = [:(_param_slots(getfield(m̄, $i), getfield(x, $i))) for i in 1:n]
    return :(($(leaves...),))
end
@generated function _param_leaves(m̄::NamedTuple{K}, x) where {K}
    leaves = map(K) do k
        name = QuoteNode(k)
        hasfield(x, k) || return :(getfield(m̄, $name))
        :(_param_slots(getfield(m̄, $name), getfield(x, $name)))
    end
    return :(NamedTuple{$K}(($(leaves...),)))
end
# A coupled `Recent`'s mirror: each stratum adds to its own row of the
# coupling's cotangent, and the weights' cotangent is added once per step at
# the flush, so neither is copied per block. An uncoupled read adds its
# weights' cotangent from every stratum, so it is shared.
_param_slots(m̄, b::_BoundRecent) = _recent_slots(m̄, b.x.coupling)
_recent_slots(m̄, ::Nothing) = m̄
_recent_slots(m̄, C) = _owned_leaves(m̄)
_owned_leaves(::Nothing) = nothing
function _owned_leaves(m̄::NamedTuple{K}) where {K}
    return NamedTuple{K}(map(_own_leaf, values(m̄)))
end
# The pointwise modifiers' mirrors as the blocks of a run or a step write
# them: on a device each block's copy holds only the cotangents strata share,
# so a per-stratum parameter's and a coupled read's are shared; the host
# keeps its copies whole.
_step_slots(m̄s, ms, H) = _on_gpu(H) ? _param_slots(m̄s, ms) : m̄s

# The mirror itself, from slots `_param_slots` made.
_unown(x) = x
_unown(x::_Owned) = x.x
@generated function _unown(x::Tuple)
    return :(($((:(_unown(getfield(x, $i))) for i in 1:fieldcount(x))...),))
end
@generated function _unown(x::NamedTuple{K}) where {K}
    leaves = (:(_unown(getfield(x, $i))) for i in 1:length(K))
    return :(NamedTuple{$K}(($(leaves...),)))
end

# == A series and a carried cotangent ==

# Each stratum's step writes only its own slots and the block's accumulator.
function _series_back!(
        ks, acc, H̄, kbuf, s̄s, rec, pr, gain, coupling, kernel, ms, H, τ0, L,
        D, T
    )
    acc = merge(acc, (; m̄s = _unown(acc.m̄s)))
    for (ts, g, j) in Iterators.reverse(_kernel_runs(kernel, τ0, T))
        kb = _run_buffer(kbuf, kernel, j)
        if _one_unit(ms, H) && _carries(g, ms, H)
            _carried_back!(
                g, _run_steps(ts, T), _unit(ms, size(H, 2), first(ks)), acc, kb,
                s̄s, rec, pr, gain, coupling, ms, H, H̄, τ0, L, D
            )
            continue
        end
        for t in reverse(_run_steps(ts, T))
            τ = τ0 + t - 1
            for k in ks
                _unit_back!(
                    _unit(ms, size(H, 2), k), acc, kb, g, s̄s, rec, pr, gain,
                    coupling, ms, H, H̄, t, τ, L, D
                )
            end
            _sums_back!(_lane_column(kb, g), g, H, H̄, t + D - L, L)
        end
    end
    return nothing
end
_lane_column(kb, g) = nothing
_lane_column(kb::AbstractMatrix, ::_Lanes) = view(kb, :, 1)
# A stratum's sum hands its cotangent to the step's `_sums_back!`.
@inline function _kernel_back_at!(
        kbuf, ḡ, g::_Lanes, a, H, H̄, t, τ, L, k
    )
    @inbounds g.p[k] = a
    return nothing
end

# On a device a write misses the cache that a thread's reads share, so a step
# there writes one value: its pressure's cotangent, over the output's, which no
# later step reads. The steps it sends to read it back, as a forward step reads
# the outputs, and the kernel's cotangent is summed once the run is over.
_gathers(H, kernel, ms) = _on_gpu(H) && kernel isa _FixedWeights &&
    _series_values(ms) === nothing
function _series_gather_back!(
        ks, acc, H̄, kbuf, s̄s, rec, pr, gain, coupling, kernel, ms, H, τ0, L,
        D, T
    )
    m̄s = _unown(acc.m̄s)
    for k in ks
        g = _stratum_weights(kernel, k)
        for t in T:-1:1
            τ = τ0 + t - 1
            ȳ = @inbounds(H̄[D + t, k]) + _sent_back(g, H̄, t, D, L, T, k)
            v̄ = _thread_back(
                ms, m̄s, rec, s̄s, ȳ, τ, t, k, @inbounds(H[D + t, k])
            )
            p̄ = _core_back!(acc, v̄, pr, gain, coupling, t, τ, k)
            @inbounds H̄[D + t, k] = p̄
        end
        for t in max(1 - L, 1 - D):0
            @inbounds H̄[D + t, k] += _sent_back(g, H̄, t, D, L, T, k)
        end
        kbuf === nothing || _kernel_sums!(
            _stratum_buffer(kbuf, kernel, k), H, H̄, D, L, T, k
        )
    end
    return nothing
end
# The cotangent of the value at step `t` from the steps after it that read it.
@inline function _sent_back(g, H̄, t, D, L, T, k)
    acc = zero(eltype(H̄))
    for u in max(t + 1, 1):min(T, t + L)
        acc = @inbounds muladd(g[L + 1 + t - u], H̄[D + u, k], acc)
    end
    return acc
end
@inline function _kernel_sums!(kb, H, H̄, D, L, T, k)
    for l in 1:L
        acc = zero(eltype(H̄))
        for t in 1:T
            acc = @inbounds muladd(H̄[D + t, k], H[D + t - L + l - 1, k], acc)
        end
        @inbounds kb[l] += acc
    end
    return nothing
end

# Stratum `k`'s step back: through the modifiers, the core and the kernel.
@inline function _unit_back!(
        k::Integer,
        acc,
        kb,
        g,
        s̄s,
        rec,
        pr,
        gain,
        coupling,
        ms,
        H,
        H̄,
        t,
        τ,
        L,
        D
    )
    v̄k = _thread_back(
        ms, acc.m̄s, rec, s̄s, @inbounds(H̄[D + t, k]), τ, t, k,
        @inbounds(H[D + t, k])
    )
    p̄k = _core_back!(acc, v̄k, pr, gain, coupling, t, τ, k)
    _kernel_back_at!(kb, acc.ḡ, g, p̄k, H, H̄, t + D - L, τ, L, k)
    return nothing
end
# Group `u`'s: its strata go back through the modifiers together, then each
# through the core and the kernel.
@inline function _unit_back!(
        u::_Group{n}, acc, kb, g, s̄s, rec, pr, gain, coupling, ms, H, H̄, t,
        τ, L, D
    ) where {n}
    ks = _strata(u)
    ȳ = _gather_row(H̄, D + t, Val(n), u.G, u.g)
    y = _gather_row(H, D + t, Val(n), u.G, u.g)
    v̄ = _thread_back(ms, acc.m̄s, rec, s̄s, ȳ, τ, t, u, y)
    ntuple(Val(n)) do i
        @inline
        p̄ = _core_back!(acc, v̄[i], pr, gain, coupling, t, τ, ks[i])
        _kernel_back_at!(kb, acc.ḡ, g, p̄, H, H̄, t + D - L, τ, L, ks[i])
        return nothing
    end
    return nothing
end

# One unit's run carries its cotangent, which avoids adding into `H̄` and
# reading it back: each step sends each stratum's last value its pressure's
# times the newest weight.
function _carried_back!(
        g, steps, u, acc, kb, s̄s, rec, pr, gain, coupling, ms, H, H̄, τ0, L, D
    )
    w = _unit_weights(g, u)
    b = _unit_buffers(kb, g, u)
    carry = _unit_row(H̄, 0, u)
    for t in reverse(steps)
        τ = τ0 + t - 1
        h̄ = _unit_row(H̄, D + t, u)
        ȳ = _plus(h̄, carry)
        y = _unit_row(H, D + t, u)
        v̄ = @inbounds _thread_back(ms, acc.m̄s, rec, s̄s, ȳ, τ, t, u, y)
        carry = _carried_value_back!(
            ms, w, b, u, acc, v̄, h̄, carry, pr, gain, coupling, H, H̄, t,
            τ, L, D
        )
    end
    _add_row!(H̄, D + first(steps) - 1, carry, u)
    return nothing
end
@inline _plus(a, b) = a + b
@inline function _plus(
        a::Tuple{Vararg{Any, N}}, b::Tuple{Vararg{Any, N}}
    ) where {N}
    return ntuple(i -> a[i] + b[i], Val(N))
end
# Each stratum of unit `u`'s slice of the kernel buffer.
@inline _unit_buffers(kb, g, k::Integer) = _stratum_buffer(kb, g, k)
@inline function _unit_buffers(kb, g, u::_Group{n}) where {n}
    ks = _strata(u)
    return ntuple(i -> _stratum_buffer(kb, g, ks[i]), Val(n))
end
# Add `x̄` into buffer row `row` of unit `u`; a run from the buffer's first
# row has no row before it.
@inline function _add_row!(H̄, row, x̄, k::Integer)
    row >= 1 && @inbounds(H̄[row, k] += x̄)
    return nothing
end
@inline function _add_row!(H̄, row, x̄::Tuple, u::_Group{n}) where {n}
    ks = _strata(u)
    ntuple(i -> _add_row!(H̄, row, x̄[i], ks[i]), Val(n))
    return nothing
end
# Unit `u`'s values' cotangents `v̄` back through the core and the older
# lags, and the cotangent its last values carry to the step before. The gain
# and coefficient scale the newest weight, so a step waits on few products.
@inline function _carried_value_back!(
        ms, w, b, k::Integer, acc, v̄k, h̄k, carry, pr, gain, coupling, H, H̄,
        t, τ, L, D
    )
    p̄ = _core_back!(acc, v̄k, pr, gain, coupling, t, τ, k)
    L >= 1 || return zero(carry)
    _older_back!(b, w, p̄, H, H̄, t + D - L - 1, L, k)
    newest = @inbounds w[L]
    β = @inbounds _at(gain, k, τ) * _coef(coupling, k) * newest
    c = _scaled_carry(ms, β, v̄k, h̄k, carry)
    return oftype(carry, _add_traced(c, pr, coupling, newest, k, t))
end
@inline function _carried_value_back!(
        ms, w::Tuple, b::Tuple, u::_Group{n}, acc, v̄::Tuple, h̄::Tuple,
        carry::Tuple, pr, gain, coupling, H, H̄, t, τ, L, D
    ) where {n}
    ks = _strata(u)
    return ntuple(Val(n)) do i
        @inline
        return _carried_value_back!(
            ms, w[i], b[i], ks[i], acc, v̄[i], h̄[i], carry[i], pr, gain,
            coupling, H, H̄, t, τ, L, D
        )
    end
end
# With no modifiers `v̄` is `h̄ + carry`, so a step waits on one multiply-add.
@inline _scaled_carry(ms, β, v̄, h̄, carry) = β * v̄
@inline _scaled_carry(::Tuple{}, β, v̄, h̄, carry) = muladd(β, carry, β * h̄)
_stratum_buffer(kb::AbstractMatrix, ::AbstractVector, k) = view(kb, :, k)
function _stratum_buffer(
        kb::AbstractMatrix, ::Union{PerStratum, Gather{<:PerStratum}}, k
    )
    return view(kb, k, :)
end
_stratum_buffer(::Nothing, g, k) = nothing

# `y` is the last modifier's output, the buffer's value; each other
# modifier's output is the next one's recorded value.
_thread_back(::Tuple{}, m̄s, rec, s̄s, v̄, τ, t, k, y) = v̄
Base.@propagate_inbounds function _thread_back(
        ms::Tuple, m̄s, rec, s̄s, v̄, τ, t, k, y
    )
    v̄ = _thread_back(
        Base.tail(
            ms
        ), Base.tail(m̄s), Base.tail(rec), Base.tail(s̄s), v̄, τ, t, k,
        y
    )
    m = first(ms)
    return _series_stage_back!(
        Val(_strata_loop(m)), m, first(m̄s), rec, first(s̄s), v̄, τ, t, k, y
    )
end
# `rec` holds this modifier's records first, then those of the modifiers
# after it, which give its output (see `_output_at`).
Base.@propagate_inbounds function _series_stage_back!(
        ::Val{true}, m, m̄, rec, s̄, v̄, τ, t, k, y
    )
    R = first(rec)
    vk, sk = R.V[k, t], _state_at(R.S, k, t)
    v̄, s̄k, a, b = _trace_out(
        R, m, m̄, v̄, s̄[k], vk, sk, τ, t, k, Base.tail(rec), y
    )
    g = _with_output(
        Val(
            _wants_output(m)
        ), (; piece = m̄, v = v̄, s = s̄k), Base.tail(rec), y,
        t, k
    )
    v̄, s̄k = _step_pullback(g, m, vk, sk, τ, k)
    s̄[k] = _trace_in(b, s̄k)
    return _trace_in(a, v̄)
end
# A blockwise modifier's group, as `_group_back!` reverses it; the series
# step takes it only with plain records, so no trace to add.
Base.@propagate_inbounds function _series_stage_back!(
        ::Val{false}, m, m̄, rec, s̄, v̄::Tuple, τ, t, u::_Group{n}, y
    ) where {n}
    R = first(rec)
    ns = Val(_state_entries(_blocks(m)))
    su = _group_state_at(R.S, ns, u, t)
    gg = (; piece = m̄, v = v̄, s = _gather(s̄, ns, u.G, u.g))
    v = _group_value_at(R, Val(n), u, t)
    v̄u, s̄u = @inline _block_back(gg, m, v, su, τ, u.g)
    _scatter!(s̄, s̄u, u.G, u.g)
    return v̄u
end
# A pointwise modifier's pullback at each stratum of a group.
Base.@propagate_inbounds function _series_stage_back!(
        ::Val{true}, m, m̄, rec, s̄, v̄::Tuple, τ, t, u::_Group{n}, y
    ) where {n}
    ks = _strata(u)
    return ntuple(Val(n)) do i
        Base.@_propagate_inbounds_meta
        return _series_stage_back!(
            Val(true), m, m̄, rec, s̄, v̄[i], τ, t, ks[i], y[i]
        )
    end
end
# One series, as the carried run reverses it, is one group of one value.
Base.@propagate_inbounds function _series_stage_back!(
        ::Val{false}, m, m̄, rec, s̄, v̄, τ, t, k::Integer, y
    )
    return only(
        _series_stage_back!(
            Val(false), m, m̄, rec, s̄, (v̄,), τ, t, _Group{1}(k, 1), (y,)
        )
    )
end

# == One step back: values, gain, add and core ==

# Stratum `k`'s output cotangent at step `t` back through the pointwise
# modifiers, then `_gain_add_back!`.
@inline function _value_back!(acc, s̄s, rec, pr, gain, C, ms, H, H̄, t, τ, D, k)
    m̄s = _unown(acc.m̄s)
    v̄k = _thread_back(
        ms, m̄s, rec, s̄s, @inbounds(H̄[D + t, k]), τ, t, k, @inbounds(
            H[D + t, k]
        )
    )
    return _gain_add_back!(acc, v̄k, pr, gain, C, t, τ, k)
end

# The mirrors have their inputs' shapes and the records the call's, so the
# slots skip bounds checks.
@inline function _gain_add_back!(acc, v̄k, pr, gain, C, t, τ, k)
    @inbounds _add_slot!(acc.ādd, v̄k, k, τ)
    γ = @inbounds _gain_back!(
        acc.ḡain, gain, v̄k * _pressure(C, pr, k, t), k, τ
    )
    return γ * v̄k + _traced_pressure(pr, k, t)
end
# The pressure records with the cotangents `Q̄` of the trace's pressure,
# which joins each step's pressure cotangent. A pressure the call did not
# build has an empty cotangent, which adds nothing.
const _TracedPressure = NamedTuple{(:P, :X, :Q̄)}
_traced_pressure(pr, k, t) = false
_traced_pressure(pr::_TracedPressure, k, t) = _trace_slot(pr.Q̄, k, t)
# Add the returned pressure's own cotangent to the cotangent `c` that a step
# carries to a stratum's last value. The pressure is linear in that value, with
# slope the coefficient times the newest weight.
@inline _add_traced(c, pr, C, newest, k, t) = c
@inline function _add_traced(c, pr::_TracedPressure, C, newest, k, t)
    return muladd(_coef(C, k) * newest, _traced_pressure(pr, k, t), c)
end
_trace_slot(::Nothing, k, t) = false
_trace_slot(X̄, k, t) = isempty(X̄) ? zero(eltype(X̄)) : @inbounds X̄[k, t]

# Without records the gain has no cotangent.
@inline function _gain_add_back!(
        acc, v̄k, ::Nothing, gain, C::_PointwiseCoupling, t, τ, k
    )
    @inbounds _add_slot!(acc.ādd, v̄k, k, τ)
    return @inbounds _at(gain, k, τ) * v̄k
end

# As in the forward step, the coefficient joins the gain, so the cotangent
# passed back waits on one product.
@inline function _core_back!(acc, v̄k, pr, gain, C::_PointwiseCoupling, t, τ, k)
    Pk = @inbounds pr.P[k, t]
    @inbounds _add_slot!(acc.ādd, v̄k, k, τ)
    gk = @inbounds _gain_back!(acc.ḡain, gain, v̄k * (_coef(C, k) * Pk), k, τ)
    _coef_back!(acc.C̄, C, gk * v̄k * Pk, k)
    return (gk * _coef(C, k)) * v̄k
end
# Without records the gain and the coefficient carry no cotangent.
@inline function _core_back!(
        acc, v̄k, ::Nothing, gain, C::_PointwiseCoupling, t, τ, k
    )
    @inbounds _add_slot!(acc.ādd, v̄k, k, τ)
    return (@inbounds(_at(gain, k, τ)) * _coef(C, k)) * v̄k
end
@inline function _core_back!(
        acc, v̄k, pr::_TracedPressure, gain, C::_PointwiseCoupling, t, τ, k
    )
    Pk = @inbounds pr.P[k, t]
    @inbounds _add_slot!(acc.ādd, v̄k, k, τ)
    gk = @inbounds _gain_back!(acc.ḡain, gain, v̄k * (_coef(C, k) * Pk), k, τ)
    q̄k = gk * v̄k + _traced_pressure(pr, k, t)
    _coef_back!(acc.C̄, C, q̄k * Pk, k)
    return _coef(C, k) * q̄k
end
_coef_back!(C̄, C::UniformScaling, v, k) = add_cotangent!(cotangent(C̄, :λ), v)
_coef_back!(C̄, C::Diagonal, v, k) = @inbounds add_cotangent!(
    cotangent(C̄, :diag), v, k
)

# == Step loops back ==

# Each stratum writes only its own slots for the pointwise modifiers, and for
# the kernel unless it is pairwise, so those loops run in executor blocks.
function _steps_back!(
        accs,
        H̄,
        kbuf,
        s̄s,
        rec,
        bufs,
        pr,
        gain,
        coupling,
        kernel,
        ms,
        H,
        τ0,
        L,
        D, S, T
    )
    acc = first(accs)
    Tp = eltype(H)
    v̄ = _zeros(H, Tp, S)
    p̄ = _zeros(H, Tp, S)
    q̄ = _zeros(H, Tp, S)
    cbufs = _coupling_steps(_own(acc.C̄), coupling, kernel, H, pr)
    for (ts, g, j) in Iterators.reverse(_kernel_runs(kernel, τ0, T))
        kb = _run_buffer(kbuf, kernel, j)
        for t in reverse(_run_steps(ts, T))
            τ = τ0 + t - 1
            _refresh!(ms, D + t)
            if _all_pointwise(ms)
                _reduce_blocks!(
                    _values_back!,
                    accs,
                    S,
                    q̄,
                    s̄s,
                    rec,
                    pr,
                    gain,
                    coupling,
                    ms,
                    H,
                    H̄, t, τ, D
                )
            else
                _copy_row!(v̄, H̄, D + t)
                _stages_back!(
                    ms, _own(acc.m̄s), rec, s̄s, bufs, v̄, τ, t, view(
                        H, D + t, :
                    ), coupling
                )
                _reduce_blocks!(
                    _gain_adds_back!, _step_accs(accs), S,
                    q̄, v̄, pr, gain, coupling, t, τ
                )
            end
            _coupling_kernels_back!(
                accs,
                kb,
                g,
                p̄,
                coupling,
                q̄,
                pr,
                H,
                H̄,
                t,
                τ,
                D,
                L,
                cbufs
            )
            _flush!(ms)
        end
    end
    _coupling_steps_done!(_own(acc.C̄), pr, cbufs)
    return nothing
end

# The coupling's pullback at step `t`, then the kernels'. The GPUArrays
# extension runs both in one kernel per step for a dense coupling on device
# arrays, with the buffers `_coupling_steps` makes once per call and the
# coupling's cotangent added after the loop (`_coupling_steps_done!`).
_coupling_steps(C̄, C, kernel, H, pr) = nothing
_coupling_steps_done!(C̄, pr, ::Nothing) = nothing
@inline function _coupling_kernels_back!(
        accs, kb, g, p̄, C, q̄, pr, H, H̄, t, τ, D, L, ::Nothing
    )
    _step_coupling_back!(accs, p̄, C, q̄, pr, t, τ)
    _kernels_back!(accs, kb, g, p̄, H, H̄, t + D - L, τ, L)
    return nothing
end

function _gain_adds_back!(ks, acc, q̄, v̄, pr, gain, C, t, τ)
    for k in ks
        q̄[k] = _gain_add_back!(acc, @inbounds(v̄[k]), pr, gain, C, t, τ, k)
    end
    return nothing
end

function _values_back!(ks, acc, q̄, s̄s, rec, pr, gain, C, ms, H, H̄, t, τ, D)
    for k in ks
        q̄[k] = _value_back!(acc, s̄s, rec, pr, gain, C, ms, H, H̄, t, τ, D, k)
    end
    return nothing
end

# Pairwise kernels and routes read every stratum's window, so run on one block.
function _kernels_back!(accs, kbuf, kernel, p̄, H, H̄, t, τ, L)
    _reduce_blocks!(
        _kernels_body!, accs, length(p̄), kbuf, kernel, p̄, H, H̄, t, τ, L
    )
    return nothing
end
function _kernels_back!(
        accs, kbuf, kernel::_ReversedPairwise, p̄, H, H̄, t, τ, L
    )
    _kernel_back!(kbuf, _own(first(accs).ḡ), kernel, p̄, H, H̄, t, τ, L)
    return nothing
end
function _kernels_body!(ks, acc, kbuf, kernel, p̄, H, H̄, t, τ, L)
    for k in ks
        _kernel_back_at!(kbuf, acc.ḡ, kernel, p̄[k], H, H̄, t, τ, L, k)
    end
    return nothing
end

# == Seeding the buffer's cotangent ==

# Only an integer output has no cotangent, and then nothing else does. A
# method, not an early return: where `Ȳ` may be `nothing` by type (`Enzyme`
# under runtime activity), that branch slowed the reverse pass by about 8%.
_seeded(H, ::Nothing, D) = _zeros(H, eltype(H), size(H)...)
# A cotangent `Ȳ` that `_shared_shadow` gave the rule already sits in the
# buffer's cotangent, below zero rows.
function _seeded(c::NamedTuple{N}, H, Ȳ, D) where {N}
    :ȳ in N && Ȳ === c.ȳ && _shares(H, Ȳ) && return _read_like(H, c.H̄)
    return _seeded(H, Ȳ, D)
end
# Whether an output's cotangent lies in the buffer's cotangent as the run
# read the buffer: one series, or strata held strata × time.
_shares(H, Ȳ) = false
_shares(::Matrix, ::Vector) = true
_shares(::Transpose{<:Any, <:Matrix}, ::Matrix) = true
# The array `P̄` read in the layout of buffer `H`.
_read_like(H, P̄) = P̄
_read_like(::Transpose, P̄) = transpose(P̄)
function _seeded(H, Ȳ, D)
    H̄ = similar(H)
    fill!(view(H̄, 1:D, :), zero(eltype(H̄)))
    return _set_rows!(H̄, Ȳ, D)
end
# The cotangent of a buffer held strata × time takes the output's in memory
# order.
function _seeded(H::Transpose{<:Any, <:Matrix}, Ȳ::Matrix, D)
    P = parent(H)
    S = size(P, 1)
    size(Ȳ) == (S, size(P, 2) - D) || throw(
        DimensionMismatch(
            "cotangent $(size(Ȳ)) against buffer $(size(H)) after row $D"
        )
    )
    P̄ = similar(P)
    fill!(view(P̄, :, 1:D), zero(eltype(P̄)))
    copyto!(P̄, D * S + 1, Ȳ, 1, length(Ȳ))
    return transpose(P̄)
end
_set_rows!(H̄, x̄::AbstractVector, o) = (
    view(H̄, (o + 1):size(H̄, 1), 1) .= x̄; H̄
)
function _set_rows!(H̄, x̄::AbstractMatrix, o)
    view(H̄, (o + 1):size(H̄, 1), :) .= transpose(x̄)
    return H̄
end
# A CPU buffer is written down its columns: the broadcast above is a plain
# copy, which `Base` hands to the slower blocked transpose. The loop skips
# bounds checks, so it checks the shapes the broadcast would have.
function _set_rows!(H̄::Matrix, x̄::Matrix, o)
    size(H̄) == (o + size(x̄, 2), size(x̄, 1)) || throw(
        DimensionMismatch(
            "cotangent $(size(x̄)) against buffer $(size(H̄)) after row $o"
        )
    )
    @inbounds for k in axes(x̄, 1), j in axes(x̄, 2)
        H̄[o + j, k] = x̄[k, j]
    end
    return H̄
end

# Add the public-layout cotangent `x̄` (length n, or S × n) into buffer rows
# `o + 1` to `o + n`.
function _seed_rows!(H̄, x̄::AbstractVector, o)
    view(H̄, (o + 1):(o + length(x̄)), 1) .+= x̄
    return H̄
end
function _seed_rows!(H̄, x̄::AbstractMatrix, o)
    view(H̄, (o + 1):(o + size(x̄, 2)), :) .+= transpose(x̄)
    return H̄
end

# The cotangent of a returned state's history. On a host buffer the history
# is a window on the run's buffer, which is then the returned value, so its
# whole cotangent adds into `H̄`, aligned at the last row: the buffer is the
# run's own, or its last rows moved to one of their own.
_seed_history!(H̄, h̄, T) = _seed_rows!(H̄, h̄, T)
function _seed_history!(H̄, h̄::Transpose{<:Any, <:SubArray{<:Any, 2}}, T)
    return _seed_buffer!(H̄, parent(parent(h̄)))
end
_seed_history!(H̄, h̄::SubArray{<:Any, 1}, T) = _seed_buffer!(H̄, parent(h̄))
function _seed_buffer!(H̄, B̄::AbstractMatrix)
    n = size(H̄, 1)
    view(H̄, (n - size(B̄, 1) + 1):n, :) .+= B̄
    return H̄
end
function _seed_buffer!(H̄, B̄::AbstractVector)
    n = size(H̄, 1)
    view(H̄, (n - length(B̄) + 1):n, 1) .+= B̄
    return H̄
end

_seed_states!(s̄s, ::Nothing) = s̄s
function _seed_states!(s̄s, s̄end)
    foreach((a, b) -> b === nothing || (a .+= b), s̄s, s̄end)
    return s̄s
end

# == Mirrors, stages and local passes ==

# One mirror per modifier.
_mirrors(::Nothing, ms) = map(_ -> nothing, ms)
_mirrors(m̄s, ms) = m̄s

# A gain or add slot's cotangent at stratum `k`, step `t`.
_add_slot!(::Nothing, v, k, t) = nothing
_add_slot!(x̄::Base.RefValue, v, k, t) = (x̄[] += v; nothing)
_add_slot!(x̄::_Slot, v, k, t) = (x̄[] += v; nothing)
Base.@propagate_inbounds _add_slot!(x̄::AbstractVector, v, k, t) = (
    x̄[t] += v; nothing
)
Base.@propagate_inbounds _add_slot!(x̄::AbstractMatrix, v, k, t) = (
    x̄[k, t] += v; nothing
)
Base.@propagate_inbounds _add_slot!(x̄::_Owned, v, k, t) = _add_slot!(
    x̄.x, v, k, t
)
function _add_slot!(x̄::_ParamSlots, v, k, t)
    return add_param!(_unown(x̄.slots), x̄.x, v, k, t)
end
# Add `v` into the gain's slot and return the gain at `k, t`. A parameter
# gain is read once for both, so a `Derived` map runs once.
Base.@propagate_inbounds function _gain_back!(ḡ, gain, v, k, t)
    _add_slot!(ḡ, v, k, t)
    return _at(gain, k, t)
end
function _gain_back!(ḡ::_ParamSlots, gain, v, k, t)
    m = _unown(ḡ.slots)
    γ, ∂ = _param_partials(m, gain, k, t)
    _add_param_partials!(m, gain, v, ∂, k, t)
    return γ
end

# `grads.after` and `grads.pass` go to a modifier that asks (`_pass_buffer`).
function _stages_back!(
        ::Tuple{}, m̄s, rec, s̄s, bufs, v̄, τ, t, y, coupling = nothing
    )
    return nothing
end
function _stages_back!(
        ms::Tuple, m̄s, rec, s̄s, bufs, v̄, τ, t, y, coupling = nothing
    )
    _stages_back!(
        Base.tail(ms), Base.tail(m̄s), Base.tail(rec), Base.tail(s̄s),
        Base.tail(bufs), v̄, τ, t, y, coupling
    )
    R, m, m̄, s̄ = first(rec), first(ms), first(m̄s), first(s̄s)
    v, s = view(R.V, :, t), _states_at(R.S, t)
    _trace_out!(R, m, m̄, v̄, s̄, v, s, τ, t, Base.tail(rec), y, coupling)
    g = _with_output(
        Val(_wants_output(m)), _step_grads(m̄, v̄, s̄, R.A, first(bufs), t),
        Base.tail(rec), y, t, :
    )
    _vector_pullback!(g, m, v, s, τ, coupling)
    _trace_in!(R, m, v̄, s̄)
    return nothing
end
# A modifier that reads its output (`_wants_output`) gets it in `grads.out`:
# at stratum `k`, or the column for `k = :`.
_with_output(::Val{false}, g, rest, y, t, k) = g
_with_output(::Val{true}, g, rest, y, t, k) = merge(
    g, (; out = _output_at(rest, y, t, k))
)
_output_at(::Tuple{}, y, t, k) = y
_output_at(rest::Tuple{Any, Vararg}, y, t, k) = @inbounds first(rest).V[k, t]
_output_at(rest::Tuple{Any, Vararg}, y, t, ::Colon) = view(first(rest).V, :, t)
_step_grads(m̄, v̄, s̄, ::Nothing, ::Nothing, t) = (
    ; piece = m̄, v = v̄, s = s̄,
)
function _step_grads(m̄, v̄, s̄, A, b, t)
    return (
        ; piece = m̄,
        v = v̄,
        s = s̄,
        after = _column(A, t),
        pass = _column(b, t),
    )
end
_column(::Nothing, t) = nothing
_column(A::AbstractMatrix, t) = view(A, :, t)
_column(b::NamedTuple, t) = map(B -> _column(B, t), b)
_column(x::AbstractVector, t) = x

# `grads` carries `after` (`_keeps_after`) and `pass` only when a modifier
# asks; without them its per-step pullback must give the same cotangents. A
# blockwise modifier split into groups gets neither, so needs its own.
_pass_buffer(H, ::Type, m, m̄, S, T) = nothing
_finish_pass!(m̄, m, R, ::Nothing, τ0) = nothing

# == Coupling pullback ==

# The coupling's pullback at step `t`: overwrite `p̄` with the cotangent of
# the kernel convolutions and add the coupling's own cotangent into `C̄`.
function _coupling_back!(p̄, C̄, C::_PointwiseCoupling, q̄, pr, t, τ)
    _couplings_back!(eachindex(p̄), C̄, p̄, C, q̄, pr, t)
    return p̄
end
function _couplings_back!(ks, C̄, p̄, C, q̄, pr, t)
    for k in ks
        @inbounds p̄[k] = _coupling_back_at(C̄, C, q̄[k], pr, t, k)
    end
    return nothing
end
# The same within a reverse pass: a pointwise coupling runs per stratum in
# the pass's blocks (`accs`), one kernel on device arrays.
function _step_coupling_back!(
        accs, p̄, C::_PointwiseCoupling, q̄, pr, t, τ
    )
    n = length(p̄)
    blocks = _step_accs(accs)
    _reduce_blocks!(_step_couplings_back!, blocks, n, p̄, C, q̄, pr, t)
    return p̄
end
function _step_coupling_back!(accs, p̄, C, q̄, pr, t, τ)
    C̄ = _own(first(accs).C̄)
    return _coupling_back!(p̄, C̄, C, q̄, pr, t, τ)
end
function _step_couplings_back!(ks, acc, p̄, C, q̄, pr, t)
    return _couplings_back!(ks, _own(acc.C̄), p̄, C, q̄, pr, t)
end
function _coupling_back!(p̄, C̄, C, q̄, pr, t, τ)
    fill!(p̄, zero(eltype(p̄)))
    _pressure_back!(p̄, C̄, C, q̄, view(pr.P, :, t), τ)
    return p̄
end

function _coupling_back_at(C̄, C::UniformScaling, q̄k, pr, t, k)
    add_cotangent!(cotangent(C̄, :λ), q̄k * @inbounds(pr.P[k, t]))
    return C.λ * q̄k
end
_coupling_back_at(C̄, C::UniformScaling, q̄k, ::Nothing, t, k) = C.λ * q̄k
_coupling_back_at(
    C̄, C::Diagonal, q̄k, ::Nothing, t, k
) = @inbounds C.diag[k] * q̄k
function _coupling_back_at(C̄, C::Diagonal, q̄k, pr, t, k)
    @inbounds add_cotangent!(cotangent(C̄, :diag), q̄k * pr.P[k, t], k)
    return @inbounds C.diag[k] * q̄k
end

# == Kernel pullback ==

# A buffer for the kernel cotangent in the oldest-first order the forward
# pass reads a reversed fixed kernel in, or `nothing`.
_kernel_buffer(ḡ, kernel, H, S, L) = nothing
# One column per stratum, reduced after the loop, so each stratum writes only
# its own slots.
function _kernel_buffer(ḡ::AbstractVector, kernel::AbstractVector, H, S, L)
    return _zeros(H, eltype(H), L, S)
end
function _kernel_buffer(ḡ, kernel::PerStratum, H, S, L)
    return cotangent(ḡ, :x) === nothing ? nothing : _zeros(H, eltype(H), S, L)
end
function _kernel_buffer(ḡ, kernel::Gather{<:PerStratum}, H, S, L)
    x̄ = cotangent(cotangent(ḡ, :p), :x)
    return x̄ === nothing ? nothing : _zeros(H, eltype(H), S, L)
end
function _kernel_buffer(ḡ, kernel::_OldestFirstPairwise, H, S, L)
    return cotangent(ḡ, :x) === nothing ? nothing : _zeros(
            H, eltype(H), L, S, S
        )
end

# A pairwise kernel's strata read every stratum's window, so it runs over all.
@inline function _kernel_back_at!(
        kbuf, ḡ, g::AbstractVector, a, H, H̄, t, τ, L, k
    )
    kb = kbuf === nothing ? nothing : view(kbuf, :, k)
    _window_back!(kb, g, a, H, H̄, t, L, k)
    return nothing
end
@inline function _kernel_back_at!(kbuf, ḡ, g::PerStratum, a, H, H̄, t, τ, L, k)
    kb = kbuf === nothing ? nothing : view(kbuf, k, :)
    _window_back!(kb, view(g.x, k, :), a, H, H̄, t, L, k)
    return nothing
end
@inline function _kernel_back_at!(
        kbuf, ḡ, g::Gather{<:PerStratum}, a, H, H̄, t, τ, L, k
    )
    kb = kbuf === nothing ? nothing : view(kbuf, k, :)
    _window_back!(kb, @inbounds(view(g.p.x, g.rows[k], :)), a, H, H̄, t, L, k)
    return nothing
end
# Every stratum's pullback, as a route's kernel runs it.
function _kernel_back!(kbuf, ḡ, g, p̄, H, H̄, t, τ, L)
    for k in eachindex(p̄)
        _kernel_back_at!(kbuf, ḡ, g, p̄[k], H, H̄, t, τ, L, k)
    end
    return nothing
end
# One stratum per kernel index; a fixed kernel's stratum writes only its own
# column of the buffer, of `H̄` and of `kbuf`.
function _device_kernel_back!(kbuf, ḡ, g, p̄, H, H̄, t, τ, L)
    S = length(p̄)
    _each!(
        _route_kernel_back!, Serial(), p̄, S, typemax(Int),
        kbuf, ḡ, g, p̄, H, H̄, t, τ, L
    )
    return nothing
end
function _route_kernel_back!(k, kbuf, ḡ, g, p̄, H, H̄, t, τ, L)
    @inbounds _kernel_back_at!(kbuf, ḡ, g, p̄[k], H, H̄, t, τ, L, k)
    return nothing
end
function _kernel_back!(kbuf, ḡ, g::_OldestFirstPairwise, p̄, H, H̄, t, τ, L)
    for a in eachindex(p̄), b in axes(H, 2)
        kb = kbuf === nothing ? nothing : view(kbuf, :, b, a)
        _window_back!(kb, view(g.x, :, b, a), p̄[a], H, H̄, t, L, b)
    end
    return nothing
end
# One sender per kernel index: each writes only its own `H̄` column and
# kernel pairs, so the strata add in host order.
function _device_pairwise_back!(kbuf, ḡ, g, p̄, H, H̄, t, τ, L)
    _each!(
        _pairwise_sender_back!, Serial(), p̄, size(H, 2), typemax(Int),
        kbuf, ḡ, g, p̄, H, H̄, t, τ, L
    )
    return nothing
end
function _pairwise_sender_back!(
        b, kbuf, ḡ, g::_OldestFirstPairwise, p̄, H, H̄, t, τ, L
    )
    for a in eachindex(p̄)
        kb = kbuf === nothing ? nothing : view(kbuf, :, b, a)
        @inbounds _window_back!(kb, view(g.x, :, b, a), p̄[a], H, H̄, t, L, b)
    end
    return nothing
end
function _pairwise_sender_back!(
        b, kbuf, ḡ, g::TimeVarying{<:Any, <:Pairwise}, p̄, H, H̄, t, τ, L
    )
    for a in eachindex(p̄)
        @inbounds _tv_back!(ḡ, g, p̄[a], H, H̄, t, τ, L, a, b:b)
    end
    return nothing
end
# The arrays are distinct, so the updates are independent (`ivdep`). The
# newest lag's row is the next step's cotangent, so it is updated first, as
# the forward pass adds it last.
@inline function _window_back!(kbuf, g, a, H, H̄, t, L, k)
    L >= 1 || return nothing
    @inbounds H̄[t + L - 1, k] = muladd(a, g[L], H̄[t + L - 1, k])
    _older_back!(kbuf, g, a, H, H̄, t - 1, L, k)
    return nothing
end
# The rest of `_window_back!` for the window after row `o`: the kernel's
# cotangent, and the older lags' rows of `H̄`.
@inline function _older_back!(kbuf, g, a, H, H̄, o, L, k)
    @inbounds kbuf[L] = muladd(a, H[o + L, k], kbuf[L])
    L > 1 && _span_back!(kbuf, g, a, H, H̄, o + 1, 1, L - 1, k)
    return nothing
end
@inline function _older_back!(::Nothing, g, a, H, H̄, o, L, k)
    L > 1 && _span_back!(nothing, g, a, H, H̄, o + 1, 1, L - 1, k)
    return nothing
end
# Lag `i` reads column `τ`, or `τ - i` for a `Primary()` kernel, whose lags
# before time 1 have no column. Lag runs innermost, so each sender's window is
# read in order.
function _kernel_back!(
        kbuf, ḡ, g::TimeVarying{<:Any, <:Pairwise}, p̄, H, H̄, t, τ, L
    )
    for a in eachindex(p̄)
        @inbounds _tv_back!(ḡ, g, p̄[a], H, H̄, t, τ, L, a, axes(H, 2))
    end
    return nothing
end
function _kernel_back_at!(kbuf, ḡ, g::TimeVarying, a, H, H̄, t, τ, L, k)
    _tv_back!(ḡ, g, a, H, H̄, t, τ, L, k, k:k)
    return nothing
end
function _tv_back!(ḡ, g, pa, H, H̄, t, τ, L, a, senders)
    for b in senders, i in _lags(g, τ, L)
        j = t + L - i
        c = _column(g, τ, i)
        @inbounds _add_weight!(ḡ, g, pa * H[j, b], a, b, i, c)
        @inbounds H̄[j, b] += pa * _weight(g, a, b, i, c)
    end
    return nothing
end

# A weight's cotangent, as `_weight` reads it.
Base.@propagate_inbounds function _add_weight!(
        ḡ, g::TimeVarying{<:Any, <:AbstractMatrix}, v, a, b, i, τ
    )
    return add_cotangent!(cotangent(ḡ, :x), v, i, τ)
end
Base.@propagate_inbounds function _add_weight!(
        ḡ, g::TimeVarying{<:Any, <:PerStratum}, v, a, b, i, τ
    )
    return add_cotangent!(cotangent(cotangent(ḡ, :x), :x), v, a, i, τ)
end
Base.@propagate_inbounds function _add_weight!(
        ḡ, g::TimeVarying{<:Any, <:Pairwise}, v, a, b, i, τ
    )
    return add_cotangent!(cotangent(cotangent(ḡ, :x), :x), v, a, b, i, τ)
end
Base.@propagate_inbounds function _add_weight!(
        ḡ, g::TimeVarying{<:Any, <:_AnyRagged}, v, a, b, i, τ
    )
    i <= length(_colview(g.x, τ)) || return nothing
    return add_cotangent!(_column_mirror(cotangent(ḡ, :x), g.x, τ), v, i)
end

# Add the oldest-first buffer into the lag-first kernel cotangent.
_kernel_finish!(ḡ, kbuf, ::Any) = _kernel_finish!(ḡ, kbuf)
_kernel_finish!(ḡ, ::Nothing) = nothing
function _kernel_finish!(
        ḡ::NamedTuple, kbuf::AbstractMatrix, g::Gather{<:PerStratum}
    )
    Ḡ = cotangent(cotangent(ḡ, :p), :x)
    Ḡ === nothing && return nothing
    L = size(kbuf, 2)
    if _on_gpu(kbuf)
        _add_rows!(Ḡ, view(kbuf, :, L:-1:1), g.rows)
        return nothing
    end
    rows = g.rows
    for i in 1:L, k in axes(kbuf, 1)
        @inbounds Ḡ[rows[k], i] += kbuf[k, L + 1 - i]
    end
    return nothing
end
# Host arrays add in loops, which allocate nothing, whatever their wrapper;
# device arrays add in one array operation each, which runs where they live.
function _kernel_finish!(ḡ::AbstractVector, kbuf::AbstractMatrix)
    L = size(kbuf, 1)
    _on_gpu(kbuf) &&
        return (ḡ .+= vec(sum(view(kbuf, L:-1:1, :); dims = 2)); nothing)
    for k in axes(kbuf, 2), i in 1:L
        ḡ[i] += kbuf[L + 1 - i, k]
    end
    return nothing
end
function _kernel_finish!(ḡ::NamedTuple, kbuf::AbstractMatrix)
    Ḡ = cotangent(ḡ, :x)
    L = size(kbuf, 2)
    _on_gpu(kbuf) && return (Ḡ .+= view(kbuf, :, L:-1:1); nothing)
    for i in 1:L, k in axes(kbuf, 1)
        Ḡ[k, i] += kbuf[k, L + 1 - i]
    end
    return nothing
end
function _kernel_finish!(ḡ::NamedTuple, kbuf::Array{<:Any, 3})
    Ḡ = cotangent(ḡ, :x)
    L = size(kbuf, 1)
    for i in 1:L, b in axes(kbuf, 2), a in axes(kbuf, 3)
        Ḡ[a, b, i] += kbuf[L + 1 - i, b, a]
    end
    return nothing
end

# == History and shared cotangents ==

# The buffer's first `D` rows back into the last `D` history columns; the
# zero-padded rows of a short history have no cotangent.
_scatter_history!(::Nothing, H̄, h, D) = nothing
function _scatter_history!(h̄::AbstractVector, H̄, h, D)
    m = length(h)
    n = min(m, D)
    view(h̄, (m - n + 1):m) .+= view(H̄, (D - n + 1):D, 1)
    return nothing
end
function _scatter_history!(h̄::AbstractMatrix, H̄, h, D)
    m = size(h, 2)
    n = min(m, D)
    view(h̄, :, (m - n + 1):m) .+= transpose(view(H̄, (D - n + 1):D, :))
    return nothing
end

# `nothing` where the rule makes its own. A single series' output cotangent
# can be rows of the buffer's cotangent, which `_seeded` then need not fill.
_shared_shadow(op, y, c) = (nothing, c)
_shared_shadow(op::Recurrence, y, c) = _shared_shadow(y, c, c.H, c.D)
_shared_shadow(y, c, H, D) = (nothing, c)
function _shared_shadow(y::Vector{E}, c, H::Matrix{E}, D) where {
        E <: _IEEEFloat,
    }
    m = Memory{E}(undef, length(H))
    fill!(m, zero(E))
    H̄ = Base.wrap(Array, m, size(H))
    ȳ = _memory_tail(m, D, (length(y),))
    return ȳ, merge(c, (; H̄, ȳ))
end
# A strata output's cotangent is the columns after the history of a
# strata × time array, which a run that read its buffer in that layout takes
# as the buffer's cotangent. Any other run copies it out (`_seeded`), so its
# array has no history columns.
function _shared_shadow(
        y::Matrix{E}, c, H::Matrix{E}, D
    ) where {E <: _IEEEFloat}
    S, T = size(y)
    o = c.major ? D : 0
    m = Memory{E}(undef, S * (o + T))
    fill!(m, zero(E))
    H̄ = Base.wrap(Array, m, (S, o + T))
    ȳ = _memory_tail(m, o * S, (S, T))
    return ȳ, merge(c, (; H̄, ȳ))
end

# == The one-lag scan's reverse pass ==

# With `u_t` the cotangent of `y_t`, `u_t = ȳ_t + d_{t+1} u_{t+1}`; it is the
# add input's, `e_t = u_t y_{t-1}` is the step coefficient's, and `d_1 u_1`
# the seed's. The kernel and the coupling scale share `Σ_t γ_t e_t`.
function pullback!(grads, op::_Scan, ::Run, cache)
    _count_pullback()
    (; y, gain, h, τ0, o) = cache
    ḡain, ādd, h̄ = grads.args
    k̄ = cotangent(grads.piece, :kernel)
    λ̄ = cotangent(cotangent(grads.piece, :coupling), :λ)
    λ, g = op.coupling.λ, only(op.kernel)
    Tp = eltype(y)
    S = _nstrata(h)
    c̄ = ḡ = ā = zero(Tp)
    for k in 1:S
        sums = _scan_back!(
            _array_slots(ḡain), _array_slots(ādd), grads.y, y, λ * g, gain,
            _scan_seed(h, Tp, k), τ0, k, S, o
        )
        c̄, ḡ, ā = c̄ + sums.c̄, ḡ + sums.ḡ, ā + sums.ā
        _scan_seed_back!(h̄, sums.v̄, k)
    end
    # A joined history's times pass their cotangents straight back.
    _offset(o) > 0 && h̄ !== nothing && _add_times!(h̄, grads.y)
    k̄ === nothing || (k̄[1] += λ * c̄)
    λ̄ === nothing || (λ̄[] += g * c̄)
    ḡain isa Base.RefValue && (ḡain[] += ḡ)
    ādd isa Base.RefValue && (ādd[] += ā)
    return nothing
end

# Stratum `k`'s reverse scan, two steps at a time as the forward one, so the
# carry `w = d_t u_t` has one multiply-add per two steps on its chain. It
# adds into the array cotangents of the gain and add input (or skips
# `nothing`), and returns the sums a scalar of each takes, `Σ_t γ_t e_t` and
# the seed's cotangent.
function _scan_back!(ḡain, ādd, ȳ, y, c, gain, v, τ0, k, S, o′)
    o = _offset(o′)
    Tp = eltype(y)
    n = length(y) ÷ S - o
    c̄ = ḡ = ā = w = zero(Tp)
    j = n
    @inbounds while j > 1
        t = τ0 + j - 1
        γ₁, γ₂ = _at(gain, k, t - 1), _at(gain, k, t)
        d₁, d₂ = c * γ₁, c * γ₂
        ȳ₁, ȳ₂ = ȳ[(o + j - 2) * S + k], ȳ[(o + j - 1) * S + k]
        u₂ = w + ȳ₂
        u₁ = muladd(d₂, u₂, ȳ₁)
        e₂ = u₂ * y[(o + j - 2) * S + k]
        e₁ = u₁ * (j == 2 ? v : y[(o + j - 3) * S + k])
        _add_slot!(ādd, u₂, k, t)
        _add_slot!(ādd, u₁, k, t - 1)
        _add_slot!(ḡain, c * e₂, k, t)
        _add_slot!(ḡain, c * e₁, k, t - 1)
        # Each sum takes one add per pair, so its chain is no longer than
        # the carry's.
        c̄ += muladd(γ₂, e₂, γ₁ * e₁)
        ḡ += e₁ + e₂
        ā += u₁ + u₂
        w = muladd(d₁ * d₂, w, muladd(d₁, ȳ₁, d₁ * d₂ * ȳ₂))
        j -= 2
    end
    @inbounds if j == 1
        γ = _at(gain, k, τ0)
        u = w + ȳ[o * S + k]
        e = u * v
        _add_slot!(ādd, u, k, τ0)
        _add_slot!(ḡain, c * e, k, τ0)
        c̄ += γ * e
        ḡ += e
        ā += u
        w = c * γ * u
    end
    return (; c̄, ḡ = c * ḡ, ā, v̄ = w)
end
# A scalar's cotangent takes the returned sum, not a slot per step.
_array_slots(x̄::Base.RefValue) = nothing
_array_slots(x̄) = _slots(x̄)
# The first times of `ȳ`, a joined history's, added into `h̄`.
function _add_times!(h̄, ȳ)
    for i in 1:length(h̄)
        h̄[i] += ȳ[i]
    end
    return h̄
end
_scan_seed_back!(::Nothing, u, k) = nothing
function _scan_seed_back!(h̄::AbstractVector, u, k)
    isempty(h̄) || (h̄[end] += u)
    return nothing
end
function _scan_seed_back!(h̄::AbstractMatrix, u, k)
    size(h̄, 2) == 0 || (h̄[k, end] += u)
    return nothing
end
