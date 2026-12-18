# C-callable shared library target (`libcomposablerecurrences`), compiled with
# `JuliaC --output-lib ... --compile-ccallable --trim=safe`. Every entrypoint
# reads and writes caller-allocated buffers with concrete C types.
module ComposableRecurrencesCLib

using ComposableRecurrences
using ComposableRecurrences: AbstractParameter, Depletion, Derived, Floor,
    Hazard, Init, NoAdjoint, Pressure, Primary, Resume, Secondary, State, Step,
    Trace, Truncate, contributions, exponential_history, forward!, growth,
    nstate, ntrace, param, step, window_sums
using LinearAlgebra: I, mul!
using SpecialFunctions: loggamma

const CR = ComposableRecurrences

const CR_ABI_VERSION = Int32(2)
const CR_OK = Int32(0)
const CR_ERR_NULL_PTR = Int32(1)
const CR_ERR_INVALID_DIM = Int32(2)
const CR_ERR_INVALID_ARG = Int32(3)
const CR_ERR_RUNTIME = Int32(4)

const CR_PARAM_SCALAR = Int32(0)
const CR_PARAM_PER_STRATUM = Int32(1)
const CR_PARAM_TIME_VARYING = Int32(2)
const CR_PARAM_STRATA_TIME = Int32(3)
const CR_PARAM_PARTICLE_SCALAR = Int32(4)
const CR_PARAM_PARTICLE_STRATA = Int32(5)
const CR_PARAM_PARTICLE_STRATA_TIME = Int32(6)

const CR_KERNEL_FIXED = Int32(0)
const CR_KERNEL_TIME_SECONDARY = Int32(1)
const CR_KERNEL_TIME_PRIMARY = Int32(2)

const CR_COUPLING_IDENTITY = Int32(0)
const CR_COUPLING_DIAGONAL = Int32(1)
const CR_COUPLING_DENSE = Int32(2)
const CR_COUPLING_DENSE_TIME = Int32(3)
const CR_COUPLING_CSC = Int32(4)

const CR_FORM_NONE = Int32(0)
const CR_FORM_HAZARD = Int32(1)
const CR_FORM_FLOOR = Int32(2)
const CR_FORM_TRUNCATE = Int32(3)
const CR_FORM_SHARE = Int32(4)

const CR_MOD_DEPLETION = Int32(0)
const CR_MOD_REDISTRIBUTE = Int32(1)
const CR_MOD_ALLOCATE = Int32(2)
const CR_MOD_SCALE_CLAMP = Int32(3)
const CR_MOD_RECENT_EXP = Int32(4)

# == C ABI structs ==

struct CParamDesc
    kind::Int32
    _pad::Int32
    value::Float64
    data::Ptr{Float64}
end

struct CKernelDesc
    kind::Int32
    n_lags::Int32
    n_times::Int32
    per_stratum::Int32
    data::Ptr{Float64}
end

struct CCouplingDesc
    kind::Int32
    n_times::Int32
    nnz::Int32
    _pad::Int32
    data::Ptr{Float64}
    colptr::Ptr{Int32}
    rowind::Ptr{Int32}
end

struct CFlowDesc
    from_pool::Int32
    to_pool::Int32
    form::Int32
    _pad::Int32
    kappa::Float64
    demand::CParamDesc
end

struct CModifierDesc
    kind::Int32
    n_pools::Int32
    draw_form::Int32
    into_pool::Int32
    queue_overflow::Int32
    n_flows::Int32
    n_groups::Int32
    is_kernel::Int32
    form_param::Float64
    param1::CParamDesc
    param2::CParamDesc
    clamp_lo::Float64
    clamp_hi::Float64
    weights::Ptr{Float64}
    init_pools::Ptr{Float64}
    matrix::Ptr{Float64}
    flows::Ptr{CFlowDesc}
    group_offsets::Ptr{Int32}
    group_strata::Ptr{Int32}
end

const _EMPTY_VEC = Float64[]
const _EMPTY_MAT = zeros(Float64, 0, 0)
const _EMPTY_ARR3 = zeros(Float64, 0, 0, 0)
const _EMPTY_I32 = Int32[]

# == Concrete runtime parameter ==

struct _ParamVal <: AbstractParameter
    kind::Int32
    value::Float64
    vec::Vector{Float64}
    mat::Matrix{Float64}
end
Base.show(io::IO, ::_ParamVal) = print(io, "_ParamVal()")
CR.param_eltype(::_ParamVal) = Float64

@inline function CR.param(p::_ParamVal, k, t)
    p.kind == CR_PARAM_SCALAR && return p.value
    p.kind == CR_PARAM_PER_STRATUM && return @inbounds p.vec[k]
    p.kind == CR_PARAM_TIME_VARYING && return @inbounds p.vec[t]
    return @inbounds p.mat[k, t]
end

const _NULL_PARAM = _ParamVal(Int32(0), 0.0, _EMPTY_VEC, _EMPTY_MAT)

function _build_param(
        d::CParamDesc, rows::Int, min_times::Int; sizes_only::Bool = false
    )::Tuple{Int32, _ParamVal}
    if d.kind == CR_PARAM_SCALAR
        p = _ParamVal(CR_PARAM_SCALAR, d.value, _EMPTY_VEC, _EMPTY_MAT)
        return CR_OK, p
    elseif d.kind == CR_PARAM_PER_STRATUM
        sizes_only && d.data == C_NULL && return CR_OK, _NULL_PARAM
        d.data == C_NULL && return CR_ERR_NULL_PTR, _NULL_PARAM
        v = unsafe_wrap(Array, d.data, rows)
        return CR_OK, _ParamVal(CR_PARAM_PER_STRATUM, 0.0, v, _EMPTY_MAT)
    elseif d.kind == CR_PARAM_TIME_VARYING
        sizes_only && d.data == C_NULL && return CR_OK, _NULL_PARAM
        d.data == C_NULL && return CR_ERR_NULL_PTR, _NULL_PARAM
        v = unsafe_wrap(Array, d.data, min_times)
        return CR_OK, _ParamVal(CR_PARAM_TIME_VARYING, 0.0, v, _EMPTY_MAT)
    elseif d.kind == CR_PARAM_STRATA_TIME
        sizes_only && d.data == C_NULL && return CR_OK, _NULL_PARAM
        d.data == C_NULL && return CR_ERR_NULL_PTR, _NULL_PARAM
        m = unsafe_wrap(Array, d.data, (rows, min_times))
        return CR_OK, _ParamVal(CR_PARAM_STRATA_TIME, 0.0, _EMPTY_VEC, m)
    end
    return CR_ERR_INVALID_ARG, _NULL_PARAM
end

mutable struct _BatchParam <: AbstractParameter
    const kind::Int32
    const value::Float64
    p::Int
    const start_t::Int
    const vec::Vector{Float64}
    const mat::Matrix{Float64}
    const arr3::Array{Float64, 3}
end
Base.show(io::IO, ::_BatchParam) = print(io, "_BatchParam()")
CR.param_eltype(::_BatchParam) = Float64

@inline function CR.param(bp::_BatchParam, k, t)
    bp.kind == CR_PARAM_SCALAR && return bp.value
    bp.kind == CR_PARAM_PER_STRATUM && return @inbounds bp.vec[k]
    bp.kind == CR_PARAM_TIME_VARYING && return @inbounds bp.vec[t]
    bp.kind == CR_PARAM_STRATA_TIME && return @inbounds bp.mat[k, t]
    bp.kind == CR_PARAM_PARTICLE_SCALAR && return @inbounds bp.vec[bp.p]
    bp.kind == CR_PARAM_PARTICLE_STRATA && return @inbounds bp.mat[k, bp.p]
    return @inbounds bp.arr3[k, t - bp.start_t + 1, bp.p]
end

function _null_batch_param(val::Float64 = 0.0, start_t::Int = 1)
    return _BatchParam(
        CR_PARAM_SCALAR, val, 1, start_t, _EMPTY_VEC, _EMPTY_MAT, _EMPTY_ARR3
    )
end

function _build_batch_param(
        d::CParamDesc, S::Int, T::Int, P::Int, start_t::Int, stop_t::Int
    )::Tuple{Int32, _BatchParam}
    if d.kind == CR_PARAM_SCALAR
        return CR_OK, _null_batch_param(d.value, start_t)
    elseif d.kind == CR_PARAM_PER_STRATUM
        d.data == C_NULL && return CR_ERR_NULL_PTR, _null_batch_param()
        v = unsafe_wrap(Array, d.data, S)
        bp = _BatchParam(
            d.kind, 0.0, 1, start_t, v, _EMPTY_MAT, _EMPTY_ARR3
        )
        return CR_OK, bp
    elseif d.kind == CR_PARAM_TIME_VARYING
        d.data == C_NULL && return CR_ERR_NULL_PTR, _null_batch_param()
        v = unsafe_wrap(Array, d.data, stop_t)
        bp = _BatchParam(
            d.kind, 0.0, 1, start_t, v, _EMPTY_MAT, _EMPTY_ARR3
        )
        return CR_OK, bp
    elseif d.kind == CR_PARAM_STRATA_TIME
        d.data == C_NULL && return CR_ERR_NULL_PTR, _null_batch_param()
        m = unsafe_wrap(Array, d.data, (S, stop_t))
        bp = _BatchParam(
            d.kind, 0.0, 1, start_t, _EMPTY_VEC, m, _EMPTY_ARR3
        )
        return CR_OK, bp
    elseif d.kind == CR_PARAM_PARTICLE_SCALAR
        d.data == C_NULL && return CR_ERR_NULL_PTR, _null_batch_param()
        v = unsafe_wrap(Array, d.data, P)
        bp = _BatchParam(
            d.kind, 0.0, 1, start_t, v, _EMPTY_MAT, _EMPTY_ARR3
        )
        return CR_OK, bp
    elseif d.kind == CR_PARAM_PARTICLE_STRATA
        d.data == C_NULL && return CR_ERR_NULL_PTR, _null_batch_param()
        m = unsafe_wrap(Array, d.data, (S, P))
        bp = _BatchParam(
            d.kind, 0.0, 1, start_t, _EMPTY_VEC, m, _EMPTY_ARR3
        )
        return CR_OK, bp
    elseif d.kind == CR_PARAM_PARTICLE_STRATA_TIME
        d.data == C_NULL && return CR_ERR_NULL_PTR, _null_batch_param()
        a = unsafe_wrap(Array, d.data, (S, T, P))
        bp = _BatchParam(
            d.kind, 0.0, 1, start_t, _EMPTY_VEC, _EMPTY_MAT, a
        )
        return CR_OK, bp
    end
    return CR_ERR_INVALID_ARG, _null_batch_param()
end

@inline function _write_flat_state!(dest::AbstractVector{Float64}, state::State)
    h = state.history
    n = length(h)
    copyto!(dest, 1, CR._stratum_major(h), 1, n)
    CR._flatten_states!(dest, n, state.states...)
    return nothing
end

# == Concrete runtime coupling ==

struct _CouplingVal
    kind::Int32
    diag::Vector{Float64}
    dense::Matrix{Float64}
    dense_tv::Array{Float64, 3}
    nzval::Vector{Float64}
    colptr::Vector{Int32}
    rowind::Vector{Int32}
end
Base.show(io::IO, ::_CouplingVal) = print(io, "_CouplingVal()")
CR.param_eltype(::_CouplingVal) = Float64

function _identity_coupling()
    return _CouplingVal(
        CR_COUPLING_IDENTITY, _EMPTY_VEC, _EMPTY_MAT, _EMPTY_ARR3,
        _EMPTY_VEC, _EMPTY_I32, _EMPTY_I32
    )
end

function _build_coupling(
        ptr::Ptr{CCouplingDesc}, S::Int, min_times::Int
    )::Tuple{Int32, _CouplingVal}
    ptr == C_NULL && return CR_OK, _identity_coupling()
    d = unsafe_load(ptr)
    if d.kind == CR_COUPLING_IDENTITY
        return CR_OK, _identity_coupling()
    elseif d.kind == CR_COUPLING_DIAGONAL
        d.data == C_NULL && return CR_ERR_NULL_PTR, _identity_coupling()
        v = unsafe_wrap(Array, d.data, S)
        return CR_OK, _CouplingVal(
                CR_COUPLING_DIAGONAL, v, _EMPTY_MAT, _EMPTY_ARR3,
                _EMPTY_VEC, _EMPTY_I32, _EMPTY_I32
            )
    elseif d.kind == CR_COUPLING_DENSE
        d.data == C_NULL && return CR_ERR_NULL_PTR, _identity_coupling()
        m = unsafe_wrap(Array, d.data, (S, S))
        return CR_OK, _CouplingVal(
                CR_COUPLING_DENSE, _EMPTY_VEC, m, _EMPTY_ARR3,
                _EMPTY_VEC, _EMPTY_I32, _EMPTY_I32
            )
    elseif d.kind == CR_COUPLING_DENSE_TIME
        d.data == C_NULL && return CR_ERR_NULL_PTR, _identity_coupling()
        nt = Int(d.n_times)
        nt < min_times && return CR_ERR_INVALID_DIM, _identity_coupling()
        a = unsafe_wrap(Array, d.data, (S, S, nt))
        return CR_OK, _CouplingVal(
                CR_COUPLING_DENSE_TIME, _EMPTY_VEC, _EMPTY_MAT, a,
                _EMPTY_VEC, _EMPTY_I32, _EMPTY_I32
            )
    elseif d.kind == CR_COUPLING_CSC
        nnz = Int(d.nnz)
        nnz < 0 && return CR_ERR_INVALID_DIM, _identity_coupling()
        if nnz > 0 && (d.data == C_NULL || d.rowind == C_NULL)
            return CR_ERR_NULL_PTR, _identity_coupling()
        end
        d.colptr == C_NULL && return CR_ERR_NULL_PTR, _identity_coupling()
        cp = unsafe_wrap(Array, d.colptr, S + 1)
        ri = nnz > 0 ? unsafe_wrap(Array, d.rowind, nnz) : _EMPTY_I32
        nz = nnz > 0 ? unsafe_wrap(Array, d.data, nnz) : _EMPTY_VEC
        (cp[1] != 0 || Int(cp[S + 1]) != nnz) &&
            return CR_ERR_INVALID_ARG, _identity_coupling()
        for j in 1:S
            cp[j] <= cp[j + 1] ||
                return CR_ERR_INVALID_ARG, _identity_coupling()
        end
        for idx in 1:nnz
            r = Int(ri[idx])
            (0 <= r < S) || return CR_ERR_INVALID_ARG, _identity_coupling()
        end
        return CR_OK, _CouplingVal(
                CR_COUPLING_CSC, _EMPTY_VEC, _EMPTY_MAT, _EMPTY_ARR3, nz, cp, ri
            )
    end
    return CR_ERR_INVALID_ARG, _identity_coupling()
end

function CR.forward!(c::_CouplingVal, ::Pressure, q, p, t)
    if c.kind == CR_COUPLING_IDENTITY
        copyto!(q, p)
    elseif c.kind == CR_COUPLING_DIAGONAL
        @inbounds for i in eachindex(q, p)
            q[i] = c.diag[i] * p[i]
        end
    elseif c.kind == CR_COUPLING_DENSE
        mul!(q, c.dense, p)
    elseif c.kind == CR_COUPLING_DENSE_TIME
        mul!(q, @inbounds(view(c.dense_tv, :, :, t)), p)
    else
        fill!(q, 0.0)
        @inbounds for j in eachindex(p)
            pj = p[j]
            lo = Int(c.colptr[j]) + 1
            hi = Int(c.colptr[j + 1])
            for idx in lo:hi
                q[Int(c.rowind[idx]) + 1] += c.nzval[idx] * pj
            end
        end
    end
    return nothing
end

# == Composable runtime modifier pipeline ==

struct _FlowVal
    from_pool::Int
    to_pool::Int
    form::Int32
    kappa::Float64
    demand::_ParamVal
end

struct _StageVal
    kind::Int32
    state_offset::Int
    state_len::Int
    n_pools::Int
    draw_form::Int32
    into_pool::Int
    queue_overflow::Bool
    form_param::Float64
    param1::_ParamVal
    param2::_ParamVal
    clamp_lo::Float64
    clamp_hi::Float64
    weights::Vector{Float64}
    has_init_pools::Bool
    init_pools::Matrix{Float64}
    move_mat::Matrix{Float64}
    is_kernel::Bool
    col_sums::Vector{Float64}
    flows::Vector{_FlowVal}
    n_groups::Int
    group_offsets::Vector{Int32}
    group_strata::Vector{Int32}
    scratch::Vector{Float64}
    first_drawn::Int
    delta::Vector{Float64}
    rates::Vector{Float64}
end

struct _PipelineMod
    stages::Vector{_StageVal}
    total_state::Int
    start_t::Int
    has_recent::Bool
end
Base.show(io::IO, ::_PipelineMod) = print(io, "_PipelineMod()")
CR.param_eltype(::_PipelineMod) = Float64

CR.nstate(p::_PipelineMod, ::Integer) = p.total_state
CR.ntrace(p::_PipelineMod, ::Integer) = p.total_state

@inline function _draw_step(
        form::Int32, fparam::Float64, v::Float64, pool::Float64, N::Float64
    )::Tuple{Float64, Float64}
    return if form == CR_FORM_HAZARD
        if fparam == 1.0
            return step(Hazard(), (; α = nothing, N = N), v, pool)
        else
            return step(Hazard(), (; α = fparam, N = N), v, pool)
        end
    elseif form == CR_FORM_FLOOR
        if fparam == 1.0
            return step(Floor(), (; α = nothing, N = N), v, pool)
        else
            return step(Floor(), (; α = fparam, N = N), v, pool)
        end
    else
        if fparam == 0.0
            return step(Truncate(), (; N = N), v, pool)
        else
            return step(Truncate(fparam), (; κ = fparam, N = N), v, pool)
        end
    end
end

function _apply_flows!(
        pools_s::AbstractMatrix{Float64}, k::Int, flows::Vector{_FlowVal},
        delta::Vector{Float64}, rates::Vector{Float64}, t::Int
    )
    np = size(pools_s, 2)
    fill!(delta, 0.0)
    # Simultaneous hazard and share outflows per source pool, then count flows,
    # matching ComposableRecurrences.Depletion step semantics.
    for src in 1:np
        x = pools_s[k, src]
        h_sum = 0.0
        s_sum = 0.0
        for idx in eachindex(flows)
            f = flows[idx]
            f.from_pool == src || continue
            d = param(f.demand, k, t)
            rates[idx] = d
            if f.form == CR_FORM_HAZARD
                h_sum += d
            elseif f.form == CR_FORM_SHARE
                s_sum += d
            end
        end
        if h_sum > 0.0
            leaving = -x * expm1(-h_sum)
            for idx in eachindex(flows)
                f = flows[idx]
                (f.from_pool == src && f.form == CR_FORM_HAZARD) || continue
                amt = leaving * (rates[idx] / h_sum)
                delta[src] -= amt
                f.to_pool > 0 && (delta[f.to_pool] += amt)
            end
        end
        if s_sum != 0.0
            for idx in eachindex(flows)
                f = flows[idx]
                (f.from_pool == src && f.form == CR_FORM_SHARE) || continue
                amt = x * rates[idx]
                delta[src] -= amt
                f.to_pool > 0 && (delta[f.to_pool] += amt)
            end
        end
    end
    for p in 1:np
        pools_s[k, p] += delta[p]
    end
    for f in flows
        f.form == CR_FORM_TRUNCATE || continue
        d = param(f.demand, k, t)
        if f.from_pool == 0
            amt = max(d, 0.0)
            f.to_pool > 0 && (pools_s[k, f.to_pool] += amt)
        else
            avail = pools_s[k, f.from_pool]
            amt, _ = _draw_step(CR_FORM_TRUNCATE, f.kappa, d, avail, 1.0)
            pools_s[k, f.from_pool] -= amt
            f.to_pool > 0 && (pools_s[k, f.to_pool] += max(amt, 0.0))
        end
    end
    return nothing
end

function CR.forward!(p::_PipelineMod, ::Init, s, history)
    fill!(s, 0.0)
    S = history isa AbstractMatrix ? size(history, 1) : 1
    for st in p.stages
        if st.kind == CR_MOD_DEPLETION
            np = st.n_pools
            pools_s = reshape(
                view(s, (st.state_offset + 1):(st.state_offset + S * np)), S, np
            )
            if st.has_init_pools
                copyto!(pools_s, st.init_pools)
            elseif st.draw_form != CR_FORM_NONE && st.into_pool == 0
                for k in 1:S
                    pools_s[k, st.first_drawn] = param(st.param1, k, p.start_t)
                end
            end
        elseif st.kind == CR_MOD_RECENT_EXP
            W = st.n_groups
            win = reshape(
                view(s, (st.state_offset + 1):(st.state_offset + S * W)), S, W
            )
            is_mat = history isa AbstractMatrix
            hlen = is_mat ? size(history, 2) : length(history)
            for l in 1:min(W, hlen)
                col = hlen - l + 1
                for k in 1:S
                    val = is_mat ? history[k, col] : history[col]
                    win[k, l] = val
                end
            end
        end
    end
    return nothing
end

function CR.forward!(p::_PipelineMod, ::Step, v, s, t)
    S = length(v)
    for st in p.stages
        if st.kind == CR_MOD_DEPLETION
            np = st.n_pools
            pools_s = reshape(
                view(s, (st.state_offset + 1):(st.state_offset + S * np)), S, np
            )
            q_off = st.state_offset + S * np
            delta = st.delta
            rates = st.rates
            # If filling an occupancy pool, flows (discharges) run before draw,
            # otherwise draw runs before flows, matching common Depletion usage.
            if st.into_pool > 0 && !isempty(st.flows)
                for k in 1:S
                    _apply_flows!(pools_s, k, st.flows, delta, rates, t)
                end
            end
            if st.draw_form != CR_FORM_NONE
                for k in 1:S
                    N_k = param(st.param1, k, t)
                    demand_k = v[k]
                    if st.queue_overflow
                        demand_k += s[q_off + k]
                    end
                    if st.into_pool > 0
                        room = N_k - pools_s[k, st.into_pool]
                        drawn, _ = _draw_step(
                            st.draw_form, st.form_param, demand_k, room, N_k
                        )
                        pools_s[k, st.into_pool] += drawn
                        v[k] = drawn
                        if st.queue_overflow
                            s[q_off + k] = max(demand_k - drawn, 0.0)
                        end
                    else
                        P = 0.0
                        for j in 1:np
                            P += st.weights[j] * pools_s[k, j]
                        end
                        drawn, _ = _draw_step(
                            st.draw_form, st.form_param, demand_k, P, N_k
                        )
                        if P > 0.0
                            for j in 1:np
                                wj = st.weights[j]
                                wj == 0.0 && continue
                                share = wj * pools_s[k, j] / P
                                pools_s[k, j] -= drawn * share
                            end
                        else
                            pools_s[k, st.first_drawn] -= drawn
                        end
                        v[k] = drawn
                        if st.queue_overflow
                            s[q_off + k] = max(demand_k - drawn, 0.0)
                        end
                    end
                end
            end
            if st.into_pool == 0 && !isempty(st.flows)
                for k in 1:S
                    _apply_flows!(pools_s, k, st.flows, delta, rates, t)
                end
            end
        elseif st.kind == CR_MOD_REDISTRIBUTE
            arr = view(s, (st.state_offset + 1):(st.state_offset + S))
            copyto!(st.scratch, v)
            fill!(arr, 0.0)
            if !st.is_kernel
                M = st.move_mat
                @inbounds for j in 1:S
                    vj = st.scratch[j]
                    for i in 1:S
                        i == j && continue
                        arr[i] += M[i, j] * vj
                    end
                end
                @inbounds for i in 1:S
                    v[i] = M[i, i] * st.scratch[i] + arr[i]
                end
            else
                K = st.move_mat
                @inbounds for j in 1:S
                    eps_j = param(st.param1, j, t)
                    vj = st.scratch[j]
                    for i in 1:S
                        i == j && continue
                        arr[i] += eps_j * K[i, j] * vj
                    end
                    stay = 1.0 - eps_j * (st.col_sums[j] - K[j, j])
                    v[j] = stay * vj
                end
                @inbounds for i in 1:S
                    v[i] += arr[i]
                end
            end
        elseif st.kind == CR_MOD_ALLOCATE
            eps_val = eps(Float64)
            @inbounds for g in 1:st.n_groups
                lo = Int(st.group_offsets[g]) + 1
                hi = Int(st.group_offsets[g + 1])
                lo > hi && continue
                tot = param(st.param1, g, t)
                grp_sum = 0.0
                for idx in lo:hi
                    grp_sum += v[Int(st.group_strata[idx]) + 1]
                end
                denom = max(grp_sum, eps_val)
                scale = tot / denom
                for idx in lo:hi
                    si = Int(st.group_strata[idx]) + 1
                    v[si] *= scale
                end
            end
        elseif st.kind == CR_MOD_SCALE_CLAMP
            cap = st.form_param
            @inbounds for k in 1:S
                sc = param(st.param1, k, t)
                sh = param(st.param2, k, t)
                val = sc * v[k] + sh
                if cap > 0.0
                    val = cap * val / (cap + val)
                end
                v[k] = clamp(val, st.clamp_lo, st.clamp_hi)
            end
        elseif st.kind == CR_MOD_RECENT_EXP
            W = st.n_groups
            win = reshape(
                view(s, (st.state_offset + 1):(st.state_offset + S * W)), S, W
            )
            @inbounds for k in 1:S
                acc = 0.0
                for l in 1:W
                    acc += st.weights[l] * win[k, l]
                end
                coeff = param(st.param1, k, t)
                v[k] *= exp(coeff * acc)
            end
        end
    end
    if p.has_recent
        for st in p.stages
            st.kind == CR_MOD_RECENT_EXP || continue
            W = st.n_groups
            win = reshape(
                view(s, (st.state_offset + 1):(st.state_offset + S * W)), S, W
            )
            @inbounds for k in 1:S
                for l in W:-1:2
                    win[k, l] = win[k, l - 1]
                end
                win[k, 1] = v[k]
            end
        end
    end
    return nothing
end

function CR.forward!(::_PipelineMod, ::Trace, col, v, s, v′, s′, t)
    copyto!(col, s′)
    return nothing
end

function _empty_pipe(start_t::Int = 1)
    return _PipelineMod(_StageVal[], 0, start_t, false)
end

function _valid_draw_param(df::Int32, fp::Float64)::Bool
    isnan(fp) && return false
    df == CR_FORM_NONE && return true
    df == CR_FORM_TRUNCATE && return 0.0 <= fp < 1.0
    (df == CR_FORM_HAZARD || df == CR_FORM_FLOOR) && return fp > 0.0
    return false
end

function _build_pipeline(
        n_mods::Int, mods_ptr::Ptr{CModifierDesc}, S::Int, min_times::Int,
        start_t::Int = 1; sizes_only::Bool = false
    )::Tuple{Int32, _PipelineMod}
    n_mods == 0 && return CR_OK, _empty_pipe(start_t)
    n_mods < 0 && return CR_ERR_INVALID_DIM, _empty_pipe(start_t)
    mods_ptr == C_NULL && return CR_ERR_NULL_PTR, _empty_pipe(start_t)
    stages = Vector{_StageVal}(undef, n_mods)
    offset = 0
    has_recent = false
    dummy_p = _ParamVal(CR_PARAM_SCALAR, 0.0, _EMPTY_VEC, _EMPTY_MAT)
    for idx in 1:n_mods
        m = unsafe_load(mods_ptr, idx)
        if m.kind == CR_MOD_DEPLETION
            np = Int(m.n_pools)
            np < 1 && return CR_ERR_INVALID_DIM, _empty_pipe(start_t)
            df = m.draw_form
            (df < CR_FORM_NONE || df > CR_FORM_TRUNCATE) &&
                return CR_ERR_INVALID_ARG, _empty_pipe(start_t)
            _valid_draw_param(df, m.form_param) ||
                return CR_ERR_INVALID_ARG, _empty_pipe(start_t)
            into = Int(m.into_pool)
            (into < 0 || into > np) &&
                return CR_ERR_INVALID_ARG, _empty_pipe(start_t)
            if into > 0
                (df == CR_FORM_HAZARD || df == CR_FORM_FLOOR) &&
                    return CR_ERR_INVALID_ARG, _empty_pipe(start_t)
                m.weights != C_NULL &&
                    return CR_ERR_INVALID_ARG, _empty_pipe(start_t)
            end
            rc, p1 = _build_param(m.param1, S, min_times; sizes_only)
            rc != CR_OK && return rc, _empty_pipe(start_t)
            ws = zeros(Float64, np)
            first_drawn = 1
            if !sizes_only && m.weights != C_NULL
                copyto!(ws, unsafe_wrap(Array, m.weights, np))
                for j in 1:np
                    (isnan(ws[j]) || ws[j] < 0.0) &&
                        return CR_ERR_INVALID_ARG, _empty_pipe(start_t)
                end
                if into == 0 && df != CR_FORM_NONE
                    found = false
                    for j in 1:np
                        if ws[j] > 0.0
                            first_drawn = j
                            found = true
                            break
                        end
                    end
                    found || return CR_ERR_INVALID_ARG, _empty_pipe(start_t)
                end
            elseif into == 0
                ws[1] = 1.0
            end
            has_ip = !sizes_only && m.init_pools != C_NULL
            ip = has_ip ? unsafe_wrap(Array, m.init_pools, (S, np)) : _EMPTY_MAT
            nf = Int(m.n_flows)
            nf < 0 && return CR_ERR_INVALID_DIM, _empty_pipe(start_t)
            (!sizes_only && nf > 0 && m.flows == C_NULL) &&
                return CR_ERR_NULL_PTR, _empty_pipe(start_t)
            nf_alloc = sizes_only && m.flows == C_NULL ? 0 : nf
            fls = Vector{_FlowVal}(undef, nf_alloc)
            if !(sizes_only && m.flows == C_NULL)
                for fi in 1:nf
                    fd = unsafe_load(m.flows, fi)
                    fp, tp = Int(fd.from_pool), Int(fd.to_pool)
                    (fp < 0 || fp > np || tp < 0 || tp > np || fp == tp) &&
                        return CR_ERR_INVALID_ARG, _empty_pipe(start_t)
                    (
                        fd.form != CR_FORM_HAZARD && fd.form != CR_FORM_SHARE &&
                            fd.form != CR_FORM_TRUNCATE
                    ) &&
                        return CR_ERR_INVALID_ARG, _empty_pipe(start_t)
                    (fp == 0 && fd.form != CR_FORM_TRUNCATE) &&
                        return CR_ERR_INVALID_ARG, _empty_pipe(start_t)
                    if fd.form == CR_FORM_TRUNCATE
                        (isnan(fd.kappa) || !(0.0 <= fd.kappa < 1.0)) &&
                            return CR_ERR_INVALID_ARG, _empty_pipe(start_t)
                    end
                    rcf, dem = _build_param(fd.demand, S, min_times; sizes_only)
                    rcf != CR_OK && return rcf, _empty_pipe(start_t)
                    fls[fi] = _FlowVal(fp, tp, fd.form, fd.kappa, dem)
                end
            end
            q_flag = m.queue_overflow != 0
            slen = S * np + (q_flag ? S : 0)
            delta_buf = sizes_only ? _EMPTY_VEC : zeros(Float64, np)
            rates_buf = sizes_only ? _EMPTY_VEC : zeros(Float64, length(fls))
            stages[idx] = _StageVal(
                CR_MOD_DEPLETION, offset, slen, np, df, into, q_flag,
                m.form_param, p1, dummy_p, -Inf, Inf, ws, has_ip, ip,
                _EMPTY_MAT, false, _EMPTY_VEC, fls, 0, _EMPTY_I32, _EMPTY_I32,
                _EMPTY_VEC, first_drawn, delta_buf, rates_buf
            )
            offset += slen
        elseif m.kind == CR_MOD_REDISTRIBUTE
            (!sizes_only && m.matrix == C_NULL) &&
                return CR_ERR_NULL_PTR, _empty_pipe(start_t)
            mat = (!sizes_only && m.matrix != C_NULL) ?
                unsafe_wrap(Array, m.matrix, (S, S)) : _EMPTY_MAT
            isk = m.is_kernel != 0
            p1 = dummy_p
            csums = _EMPTY_VEC
            if isk
                rc, p1 = _build_param(m.param1, S, min_times; sizes_only)
                rc != CR_OK && return rc, _empty_pipe(start_t)
                if !sizes_only
                    csums = [sum(view(mat, :, j)) for j in 1:S]
                end
            end
            scr = sizes_only ? _EMPTY_VEC : zeros(Float64, S)
            stages[idx] = _StageVal(
                CR_MOD_REDISTRIBUTE, offset, S, 0, Int32(0), 0, false, 0.0,
                p1, dummy_p, -Inf, Inf, _EMPTY_VEC, false, _EMPTY_MAT, mat,
                isk, csums, _FlowVal[], 0, _EMPTY_I32, _EMPTY_I32, scr, 1,
                _EMPTY_VEC, _EMPTY_VEC
            )
            offset += S
        elseif m.kind == CR_MOD_ALLOCATE
            ng = Int(m.n_groups)
            ng < 1 && return CR_ERR_INVALID_DIM, _empty_pipe(start_t)
            goff = _EMPTY_I32
            gstr = _EMPTY_I32
            if !sizes_only
                (m.group_offsets == C_NULL || m.group_strata == C_NULL) &&
                    return CR_ERR_NULL_PTR, _empty_pipe(start_t)
                goff = unsafe_wrap(Array, m.group_offsets, ng + 1)
                ntot = Int(goff[ng + 1])
                (goff[1] != 0 || ntot < 0 || ntot > S) &&
                    return CR_ERR_INVALID_ARG, _empty_pipe(start_t)
                for g in 1:ng
                    (0 <= goff[g] <= goff[g + 1]) ||
                        return CR_ERR_INVALID_ARG, _empty_pipe(start_t)
                end
                gstr = ntot > 0 ?
                    unsafe_wrap(Array, m.group_strata, ntot) : _EMPTY_I32
                for si in 1:ntot
                    (0 <= gstr[si] < S) ||
                        return CR_ERR_INVALID_ARG, _empty_pipe(start_t)
                end
            end
            rc, p1 = _build_param(m.param1, ng, min_times; sizes_only)
            rc != CR_OK && return rc, _empty_pipe(start_t)
            stages[idx] = _StageVal(
                CR_MOD_ALLOCATE, offset, 0, 0, Int32(0), 0, false, 0.0,
                p1, dummy_p, -Inf, Inf, _EMPTY_VEC, false, _EMPTY_MAT,
                _EMPTY_MAT, false, _EMPTY_VEC, _FlowVal[], ng, goff, gstr,
                _EMPTY_VEC, 1, _EMPTY_VEC, _EMPTY_VEC
            )
        elseif m.kind == CR_MOD_SCALE_CLAMP
            (
                isnan(m.form_param) || m.form_param < 0.0 ||
                    isnan(m.clamp_lo) || isnan(m.clamp_hi) ||
                    m.clamp_lo > m.clamp_hi
            ) && return CR_ERR_INVALID_ARG, _empty_pipe(start_t)
            rc1, p1 = _build_param(m.param1, S, min_times; sizes_only)
            rc1 != CR_OK && return rc1, _empty_pipe(start_t)
            rc2, p2 = _build_param(m.param2, S, min_times; sizes_only)
            rc2 != CR_OK && return rc2, _empty_pipe(start_t)
            stages[idx] = _StageVal(
                CR_MOD_SCALE_CLAMP, offset, 0, 0, Int32(0), 0, false,
                m.form_param, p1, p2, m.clamp_lo, m.clamp_hi, _EMPTY_VEC,
                false, _EMPTY_MAT, _EMPTY_MAT, false, _EMPTY_VEC, _FlowVal[],
                0, _EMPTY_I32, _EMPTY_I32, _EMPTY_VEC, 1, _EMPTY_VEC, _EMPTY_VEC
            )
        elseif m.kind == CR_MOD_RECENT_EXP
            W = Int(m.n_groups)
            W < 1 && return CR_ERR_INVALID_DIM, _empty_pipe(start_t)
            ws = sizes_only ? _EMPTY_VEC : ones(Float64, W)
            if !sizes_only && m.weights != C_NULL
                copyto!(ws, unsafe_wrap(Array, m.weights, W))
            end
            rc, p1 = _build_param(m.param1, S, min_times; sizes_only)
            rc != CR_OK && return rc, _empty_pipe(start_t)
            slen = S * W
            has_recent = true
            stages[idx] = _StageVal(
                CR_MOD_RECENT_EXP, offset, slen, 0, Int32(0), 0, false, 0.0,
                p1, dummy_p, -Inf, Inf, ws, false, _EMPTY_MAT, _EMPTY_MAT,
                false, _EMPTY_VEC, _FlowVal[], W, _EMPTY_I32, _EMPTY_I32,
                _EMPTY_VEC, 1, _EMPTY_VEC, _EMPTY_VEC
            )
            offset += slen
        else
            return CR_ERR_INVALID_ARG, _empty_pipe(start_t)
        end
    end
    return CR_OK, _PipelineMod(stages, offset, start_t, has_recent)
end

# == Execution helpers ==

function _exec_pipeline(
        kernel, coupling::_CouplingVal, pipe::_PipelineMod,
        gain_p::_ParamVal, has_add::Bool, add_p::_ParamVal,
        history_ptr::Ptr{Float64}, n_history::Int,
        state_in_ptr::Ptr{Float64}, start_t::Int, S::Int, T::Int,
        out::Matrix{Float64}, state_out_ptr::Ptr{Float64},
        pressure_out_ptr::Ptr{Float64}, trace_out_ptr::Ptr{Float64}
    )::Int32
    r = NoAdjoint(Recurrence(kernel; coupling, modifiers = (pipe = pipe,)))
    stop_t = start_t + T - 1
    gain_arg = Derived(identity, gain_p)
    add_arg = Derived(identity, add_p)

    if state_in_ptr != C_NULL
        dummy_h = zeros(Float64, S, 0)
        tmpl = r(
            1.0; history = dummy_h, start = start_t,
            stop = start_t - 1, record = Resume()
        )
        slen = length(tmpl.state)
        st0 = State(
            tmpl.state, unsafe_wrap(Array, state_in_ptr, slen); t = start_t
        )
        if has_add
            res = r(
                gain_arg; state = st0, add = add_arg, stop = stop_t,
                record = (Resume(), Pressure(), Trace())
            )
        else
            res = r(
                gain_arg; state = st0, stop = stop_t,
                record = (Resume(), Pressure(), Trace())
            )
        end
    else
        h_mat = history_ptr == C_NULL ?
            zeros(Float64, S, 0) :
            unsafe_wrap(Array, history_ptr, (S, n_history))
        if has_add
            res = r(
                gain_arg; history = h_mat, add = add_arg, start = start_t,
                stop = stop_t, record = (Resume(), Pressure(), Trace())
            )
        else
            res = r(
                gain_arg; history = h_mat, start = start_t,
                stop = stop_t, record = (Resume(), Pressure(), Trace())
            )
        end
    end

    copyto!(out, res.y)
    if state_out_ptr != C_NULL
        _write_flat_state!(
            unsafe_wrap(Array, state_out_ptr, length(res.state)), res.state
        )
    end
    if pressure_out_ptr != C_NULL
        copyto!(unsafe_wrap(Array, pressure_out_ptr, (S, T)), res.pressure)
    end
    if trace_out_ptr != C_NULL && pipe.total_state > 0 && !isempty(pipe.stages)
        copyto!(
            unsafe_wrap(Array, trace_out_ptr, (pipe.total_state, T)),
            res.trace.pipe
        )
    end
    return CR_OK
end

function _exec_particles(
        kernel, coupling::_CouplingVal, pipe::_PipelineMod,
        gain_bp::_BatchParam, has_add::Bool, add_bp::_BatchParam,
        history_ptr::Ptr{Float64}, n_history::Int, hist_per_particle::Bool,
        state_in_ptr::Ptr{Float64}, start_t::Int, S::Int, T::Int, P::Int,
        out::Array{Float64, 3}, state_out_ptr::Ptr{Float64},
        pressure_out_ptr::Ptr{Float64}, trace_out_ptr::Ptr{Float64}
    )::Int32
    r = NoAdjoint(Recurrence(kernel; coupling, modifiers = (pipe = pipe,)))
    stop_t = start_t + T - 1
    gain_arg = Derived(identity, gain_bp)
    add_arg = Derived(identity, add_bp)
    dummy_h = zeros(Float64, S, 0)
    tmpl = r(
        1.0; history = dummy_h, start = start_t,
        stop = start_t - 1, record = Resume()
    )
    slen = length(tmpl.state)
    want_state = state_out_ptr != C_NULL
    want_press = pressure_out_ptr != C_NULL
    want_trace = trace_out_ptr != C_NULL &&
        pipe.total_state > 0 && !isempty(pipe.stages)

    state_in_mat = state_in_ptr != C_NULL ?
        unsafe_wrap(Array, state_in_ptr, (slen, P)) : _EMPTY_MAT
    state_out_mat = want_state ?
        unsafe_wrap(Array, state_out_ptr, (slen, P)) : _EMPTY_MAT
    press_out = want_press ?
        unsafe_wrap(Array, pressure_out_ptr, (S, T, P)) : _EMPTY_ARR3
    tr_out = want_trace ?
        unsafe_wrap(Array, trace_out_ptr, (pipe.total_state, T, P)) :
        _EMPTY_ARR3
    use_hist = state_in_ptr == C_NULL && history_ptr != C_NULL
    h_arr3 = if !use_hist
        zeros(Float64, S, 0, 1)
    elseif hist_per_particle
        unsafe_wrap(Array, history_ptr, (S, n_history, P))
    else
        unsafe_wrap(Array, history_ptr, (S, n_history, 1))
    end

    for p in 1:P
        gain_bp.p = p
        add_bp.p = p
        if state_in_ptr != C_NULL
            st0 = State(tmpl.state, view(state_in_mat, :, p); t = start_t)
            if want_trace
                res_t = has_add ?
                    r(
                        gain_arg; state = st0, add = add_arg, stop = stop_t,
                        record = (Resume(), Pressure(), Trace())
                    ) :
                    r(
                        gain_arg; state = st0, stop = stop_t,
                        record = (Resume(), Pressure(), Trace())
                    )
                copyto!(view(out, :, :, p), res_t.y)
                want_state &&
                    _write_flat_state!(view(state_out_mat, :, p), res_t.state)
                want_press && copyto!(view(press_out, :, :, p), res_t.pressure)
                copyto!(view(tr_out, :, :, p), res_t.trace.pipe)
            elseif want_press
                res_n = has_add ?
                    r(
                        gain_arg; state = st0, add = add_arg, stop = stop_t,
                        record = (Resume(), Pressure())
                    ) :
                    r(
                        gain_arg; state = st0, stop = stop_t,
                        record = (Resume(), Pressure())
                    )
                copyto!(view(out, :, :, p), res_n.y)
                want_state &&
                    _write_flat_state!(view(state_out_mat, :, p), res_n.state)
                copyto!(view(press_out, :, :, p), res_n.pressure)
            else
                res_s = has_add ?
                    r(
                        gain_arg; state = st0, add = add_arg, stop = stop_t,
                        record = Resume()
                    ) :
                    r(
                        gain_arg; state = st0, stop = stop_t,
                        record = Resume()
                    )
                copyto!(view(out, :, :, p), res_s.y)
                want_state &&
                    _write_flat_state!(view(state_out_mat, :, p), res_s.state)
            end
        else
            h_p = view(h_arr3, :, :, (use_hist && hist_per_particle) ? p : 1)
            if want_trace
                res_ht = has_add ?
                    r(
                        gain_arg; history = h_p, add = add_arg,
                        start = start_t, stop = stop_t,
                        record = (Resume(), Pressure(), Trace())
                    ) :
                    r(
                        gain_arg; history = h_p, start = start_t,
                        stop = stop_t, record = (Resume(), Pressure(), Trace())
                    )
                copyto!(view(out, :, :, p), res_ht.y)
                want_state &&
                    _write_flat_state!(view(state_out_mat, :, p), res_ht.state)
                want_press && copyto!(view(press_out, :, :, p), res_ht.pressure)
                copyto!(view(tr_out, :, :, p), res_ht.trace.pipe)
            elseif want_press
                res_hn = has_add ?
                    r(
                        gain_arg; history = h_p, add = add_arg,
                        start = start_t, stop = stop_t,
                        record = (Resume(), Pressure())
                    ) :
                    r(
                        gain_arg; history = h_p, start = start_t,
                        stop = stop_t, record = (Resume(), Pressure())
                    )
                copyto!(view(out, :, :, p), res_hn.y)
                want_state &&
                    _write_flat_state!(view(state_out_mat, :, p), res_hn.state)
                copyto!(view(press_out, :, :, p), res_hn.pressure)
            else
                res_hs = has_add ?
                    r(
                        gain_arg; history = h_p, add = add_arg,
                        start = start_t, stop = stop_t, record = Resume()
                    ) :
                    r(
                        gain_arg; history = h_p, start = start_t,
                        stop = stop_t, record = Resume()
                    )
                copyto!(view(out, :, :, p), res_hs.y)
                want_state &&
                    _write_flat_state!(view(state_out_mat, :, p), res_hs.state)
            end
        end
    end
    return CR_OK
end

# == Exported @ccallable C API ==

Base.@ccallable function cr_abi_version()::Int32
    return CR_ABI_VERSION
end

Base.@ccallable function cr_recurrence_sizes(
        state_len_out::Ptr{Int32},
        trace_rows_out::Ptr{Int32},
        kernel_ptr::Ptr{CKernelDesc},
        n_modifiers::Int32,
        modifiers_ptr::Ptr{CModifierDesc},
        n_strata::Int32
    )::Int32
    (
        state_len_out == C_NULL || trace_rows_out == C_NULL ||
            kernel_ptr == C_NULL
    ) && return CR_ERR_NULL_PTR
    S = Int(n_strata)
    S < 1 && return CR_ERR_INVALID_DIM
    try
        kd = unsafe_load(kernel_ptr)
        (kd.kind < CR_KERNEL_FIXED || kd.kind > CR_KERNEL_TIME_PRIMARY) &&
            return CR_ERR_INVALID_ARG
        L = Int(kd.n_lags)
        L < 1 && return CR_ERR_INVALID_DIM
        rc, pipe = _build_pipeline(
            Int(n_modifiers), modifiers_ptr, S, 1, 1; sizes_only = true
        )
        rc != CR_OK && return rc
        tot_state = S * L + pipe.total_state
        tot_state > Int(typemax(Int32)) && return CR_ERR_INVALID_DIM
        unsafe_store!(state_len_out, Int32(tot_state))
        unsafe_store!(trace_rows_out, Int32(pipe.total_state))
        return CR_OK
    catch
        return CR_ERR_RUNTIME
    end
end

Base.@ccallable function cr_recurrence_run(
        out_ptr::Ptr{Float64},
        state_out_ptr::Ptr{Float64},
        pressure_out_ptr::Ptr{Float64},
        trace_out_ptr::Ptr{Float64},
        kernel_ptr::Ptr{CKernelDesc},
        coupling_ptr::Ptr{CCouplingDesc},
        n_modifiers::Int32,
        modifiers_ptr::Ptr{CModifierDesc},
        gain_ptr::Ptr{CParamDesc},
        add_ptr::Ptr{CParamDesc},
        history_ptr::Ptr{Float64},
        n_history::Int32,
        state_in_ptr::Ptr{Float64},
        start_time::Int32,
        n_strata::Int32,
        n_times::Int32
    )::Int32
    (out_ptr == C_NULL || kernel_ptr == C_NULL) && return CR_ERR_NULL_PTR
    S, T, start_t = Int(n_strata), Int(n_times), Int(start_time)
    nh = Int(n_history)
    (S < 1 || T < 1 || start_t < 1 || nh < 0) && return CR_ERR_INVALID_DIM
    (history_ptr != C_NULL && nh < 1) && return CR_ERR_INVALID_DIM
    (history_ptr == C_NULL && nh != 0) && return CR_ERR_INVALID_DIM
    (state_in_ptr != C_NULL && history_ptr != C_NULL) &&
        return CR_ERR_INVALID_ARG
    stop_t = start_t + T - 1

    try
        kd = unsafe_load(kernel_ptr)
        L = Int(kd.n_lags)
        L < 1 && return CR_ERR_INVALID_DIM
        kd.data == C_NULL && return CR_ERR_NULL_PTR
        (
            kd.kind == CR_KERNEL_TIME_PRIMARY && state_in_ptr == C_NULL &&
                nh > 0 && start_t <= nh
        ) &&
            return CR_ERR_INVALID_ARG

        rc_c, coup = _build_coupling(coupling_ptr, S, stop_t)
        rc_c != CR_OK && return rc_c
        rc_p, pipe = _build_pipeline(
            Int(n_modifiers), modifiers_ptr, S, stop_t, start_t
        )
        rc_p != CR_OK && return rc_p

        if gain_ptr == C_NULL
            gain_p = _ParamVal(CR_PARAM_SCALAR, 1.0, _EMPTY_VEC, _EMPTY_MAT)
        else
            rc_g, gain_p = _build_param(unsafe_load(gain_ptr), S, stop_t)
            rc_g != CR_OK && return rc_g
        end

        has_add = add_ptr != C_NULL
        if has_add
            rc_a, add_p = _build_param(unsafe_load(add_ptr), S, stop_t)
            rc_a != CR_OK && return rc_a
        else
            add_p = _ParamVal(CR_PARAM_SCALAR, 0.0, _EMPTY_VEC, _EMPTY_MAT)
        end

        out = unsafe_wrap(Array, out_ptr, (S, T))
        ps = kd.per_stratum != 0

        if kd.kind == CR_KERNEL_FIXED
            if !ps
                k = unsafe_wrap(Array, kd.data, L)
                return _exec_pipeline(
                    k, coup, pipe, gain_p, has_add, add_p, history_ptr, nh,
                    state_in_ptr, start_t, S, T, out, state_out_ptr,
                    pressure_out_ptr, trace_out_ptr
                )
            else
                k = PerStratum(unsafe_wrap(Array, kd.data, (S, L)))
                return _exec_pipeline(
                    k, coup, pipe, gain_p, has_add, add_p, history_ptr, nh,
                    state_in_ptr, start_t, S, T, out, state_out_ptr,
                    pressure_out_ptr, trace_out_ptr
                )
            end
        elseif kd.kind == CR_KERNEL_TIME_SECONDARY
            nt = Int(kd.n_times)
            nt < stop_t && return CR_ERR_INVALID_DIM
            if !ps
                raw_k = unsafe_wrap(Array, kd.data, (L, nt))
                k = TimeVarying(raw_k, Secondary())
                return _exec_pipeline(
                    k, coup, pipe, gain_p, has_add, add_p, history_ptr, nh,
                    state_in_ptr, start_t, S, T, out, state_out_ptr,
                    pressure_out_ptr, trace_out_ptr
                )
            else
                k = TimeVarying(
                    PerStratum(unsafe_wrap(Array, kd.data, (S, L, nt))),
                    Secondary()
                )
                return _exec_pipeline(
                    k, coup, pipe, gain_p, has_add, add_p, history_ptr, nh,
                    state_in_ptr, start_t, S, T, out, state_out_ptr,
                    pressure_out_ptr, trace_out_ptr
                )
            end
        elseif kd.kind == CR_KERNEL_TIME_PRIMARY
            nt = Int(kd.n_times)
            nt < stop_t && return CR_ERR_INVALID_DIM
            if !ps
                k = TimeVarying(unsafe_wrap(Array, kd.data, (L, nt)), Primary())
                return _exec_pipeline(
                    k, coup, pipe, gain_p, has_add, add_p, history_ptr, nh,
                    state_in_ptr, start_t, S, T, out, state_out_ptr,
                    pressure_out_ptr, trace_out_ptr
                )
            else
                k = TimeVarying(
                    PerStratum(unsafe_wrap(Array, kd.data, (S, L, nt))),
                    Primary()
                )
                return _exec_pipeline(
                    k, coup, pipe, gain_p, has_add, add_p, history_ptr, nh,
                    state_in_ptr, start_t, S, T, out, state_out_ptr,
                    pressure_out_ptr, trace_out_ptr
                )
            end
        end
        return CR_ERR_INVALID_ARG
    catch
        return CR_ERR_RUNTIME
    end
end

Base.@ccallable function cr_recurrence_step_particles(
        out_ptr::Ptr{Float64},
        state_out_ptr::Ptr{Float64},
        pressure_out_ptr::Ptr{Float64},
        trace_out_ptr::Ptr{Float64},
        kernel_ptr::Ptr{CKernelDesc},
        coupling_ptr::Ptr{CCouplingDesc},
        n_modifiers::Int32,
        modifiers_ptr::Ptr{CModifierDesc},
        gain_ptr::Ptr{CParamDesc},
        add_ptr::Ptr{CParamDesc},
        history_ptr::Ptr{Float64},
        n_history::Int32,
        history_per_particle::Int32,
        state_in_ptr::Ptr{Float64},
        start_time::Int32,
        n_strata::Int32,
        n_times::Int32,
        n_particles::Int32
    )::Int32
    (out_ptr == C_NULL || kernel_ptr == C_NULL) && return CR_ERR_NULL_PTR
    S, T = Int(n_strata), Int(n_times)
    start_t, P = Int(start_time), Int(n_particles)
    nh = Int(n_history)
    (S < 1 || T < 1 || start_t < 1 || P < 1 || nh < 0) &&
        return CR_ERR_INVALID_DIM
    (history_ptr != C_NULL && nh < 1) && return CR_ERR_INVALID_DIM
    (history_ptr == C_NULL && nh != 0) && return CR_ERR_INVALID_DIM
    (state_in_ptr != C_NULL && history_ptr != C_NULL) &&
        return CR_ERR_INVALID_ARG
    (!_fits_int32(S, T, P) || !_fits_int32(S, nh, P)) &&
        return CR_ERR_INVALID_DIM
    stop_t = start_t + T - 1

    try
        kd = unsafe_load(kernel_ptr)
        L = Int(kd.n_lags)
        L < 1 && return CR_ERR_INVALID_DIM
        kd.data == C_NULL && return CR_ERR_NULL_PTR
        (
            kd.kind == CR_KERNEL_TIME_PRIMARY && state_in_ptr == C_NULL &&
                nh > 0 && start_t <= nh
        ) &&
            return CR_ERR_INVALID_ARG

        rc_c, coup = _build_coupling(coupling_ptr, S, stop_t)
        rc_c != CR_OK && return rc_c
        rc_p, pipe = _build_pipeline(
            Int(n_modifiers), modifiers_ptr, S, stop_t, start_t
        )
        rc_p != CR_OK && return rc_p

        if gain_ptr == C_NULL
            gain_bp = _null_batch_param(1.0, start_t)
        else
            rc_g, gain_bp = _build_batch_param(
                unsafe_load(gain_ptr), S, T, P, start_t, stop_t
            )
            rc_g != CR_OK && return rc_g
        end

        has_add = add_ptr != C_NULL
        if has_add
            rc_a, add_bp = _build_batch_param(
                unsafe_load(add_ptr), S, T, P, start_t, stop_t
            )
            rc_a != CR_OK && return rc_a
        else
            add_bp = _null_batch_param(0.0, start_t)
        end

        out = unsafe_wrap(Array, out_ptr, (S, T, P))
        ps = kd.per_stratum != 0
        hpp = history_ptr != C_NULL && history_per_particle != 0

        if kd.kind == CR_KERNEL_FIXED
            if !ps
                k = unsafe_wrap(Array, kd.data, L)
                return _exec_particles(
                    k, coup, pipe, gain_bp, has_add, add_bp, history_ptr, nh,
                    hpp, state_in_ptr, start_t, S, T, P, out, state_out_ptr,
                    pressure_out_ptr, trace_out_ptr
                )
            else
                k = PerStratum(unsafe_wrap(Array, kd.data, (S, L)))
                return _exec_particles(
                    k, coup, pipe, gain_bp, has_add, add_bp, history_ptr, nh,
                    hpp, state_in_ptr, start_t, S, T, P, out, state_out_ptr,
                    pressure_out_ptr, trace_out_ptr
                )
            end
        elseif kd.kind == CR_KERNEL_TIME_SECONDARY
            nt = Int(kd.n_times)
            nt < stop_t && return CR_ERR_INVALID_DIM
            if !ps
                raw_k = unsafe_wrap(Array, kd.data, (L, nt))
                k = TimeVarying(raw_k, Secondary())
                return _exec_particles(
                    k, coup, pipe, gain_bp, has_add, add_bp, history_ptr, nh,
                    hpp, state_in_ptr, start_t, S, T, P, out, state_out_ptr,
                    pressure_out_ptr, trace_out_ptr
                )
            else
                k = TimeVarying(
                    PerStratum(unsafe_wrap(Array, kd.data, (S, L, nt))),
                    Secondary()
                )
                return _exec_particles(
                    k, coup, pipe, gain_bp, has_add, add_bp, history_ptr, nh,
                    hpp, state_in_ptr, start_t, S, T, P, out, state_out_ptr,
                    pressure_out_ptr, trace_out_ptr
                )
            end
        elseif kd.kind == CR_KERNEL_TIME_PRIMARY
            nt = Int(kd.n_times)
            nt < stop_t && return CR_ERR_INVALID_DIM
            if !ps
                k = TimeVarying(unsafe_wrap(Array, kd.data, (L, nt)), Primary())
                return _exec_particles(
                    k, coup, pipe, gain_bp, has_add, add_bp, history_ptr, nh,
                    hpp, state_in_ptr, start_t, S, T, P, out, state_out_ptr,
                    pressure_out_ptr, trace_out_ptr
                )
            else
                k = TimeVarying(
                    PerStratum(unsafe_wrap(Array, kd.data, (S, L, nt))),
                    Primary()
                )
                return _exec_particles(
                    k, coup, pipe, gain_bp, has_add, add_bp, history_ptr, nh,
                    hpp, state_in_ptr, start_t, S, T, P, out, state_out_ptr,
                    pressure_out_ptr, trace_out_ptr
                )
            end
        end
        return CR_ERR_INVALID_ARG
    catch
        return CR_ERR_RUNTIME
    end
end

Base.@ccallable function cr_recurrence_simple(
        out_ptr::Ptr{Float64},
        gi_ptr::Ptr{Float64},
        n_lags::Int32,
        coupling_dense::Ptr{Float64},
        r_ptr::Ptr{Float64},
        add_ptr::Ptr{Float64},
        history_ptr::Ptr{Float64},
        n_history::Int32,
        n_strata::Int32,
        n_times::Int32
    )::Int32
    (out_ptr == C_NULL || gi_ptr == C_NULL || r_ptr == C_NULL) &&
        return CR_ERR_NULL_PTR
    S, T, L, H = Int(n_strata), Int(n_times), Int(n_lags), Int(n_history)
    (S < 1 || T < 1 || L < 1 || H < 0) && return CR_ERR_INVALID_DIM
    (history_ptr != C_NULL && H < 1) && return CR_ERR_INVALID_DIM
    (history_ptr == C_NULL && H != 0) && return CR_ERR_INVALID_DIM

    try
        out = unsafe_wrap(Array, out_ptr, (S, T))
        gi = unsafe_wrap(Array, gi_ptr, L)
        R = unsafe_wrap(Array, r_ptr, (S, T))
        h = history_ptr == C_NULL ?
            zeros(Float64, S, L) : unsafe_wrap(Array, history_ptr, (S, H))
        if coupling_dense == C_NULL
            r = Recurrence(gi)
            y = add_ptr == C_NULL ?
                r(R; history = h) :
                r(R; add = unsafe_wrap(Array, add_ptr, (S, T)), history = h)
        else
            K = unsafe_wrap(Array, coupling_dense, (S, S))
            r = Recurrence(gi; coupling = K)
            y = add_ptr == C_NULL ?
                r(R; history = h) :
                r(R; add = unsafe_wrap(Array, add_ptr, (S, T)), history = h)
        end
        copyto!(out, y)
        return CR_OK
    catch
        return CR_ERR_RUNTIME
    end
end

function _run_single_depletion(
        out::Matrix{Float64}, final_pool_ptr::Ptr{Float64}, gi::Vector{Float64},
        coupling_dense::Ptr{Float64}, mod, R::Matrix{Float64},
        add_ptr::Ptr{Float64}, h::Matrix{Float64}, S::Int, T::Int
    )::Int32
    if coupling_dense == C_NULL
        r = Recurrence(gi; modifiers = (mod,))
        res = add_ptr == C_NULL ?
            r(R; history = h, record = Resume()) :
            r(
                R; add = unsafe_wrap(Array, add_ptr, (S, T)), history = h,
                record = Resume()
            )
    else
        K = unsafe_wrap(Array, coupling_dense, (S, S))
        r = Recurrence(gi; coupling = K, modifiers = (mod,))
        res = add_ptr == C_NULL ?
            r(R; history = h, record = Resume()) :
            r(
                R; add = unsafe_wrap(Array, add_ptr, (S, T)), history = h,
                record = Resume()
            )
    end
    copyto!(out, res.y)
    if final_pool_ptr != C_NULL
        flat = vec(res.state)
        pools_end = view(flat, (length(flat) - S + 1):length(flat))
        copyto!(unsafe_wrap(Array, final_pool_ptr, S), pools_end)
    end
    return CR_OK
end

Base.@ccallable function cr_recurrence_depletion(
        out_ptr::Ptr{Float64},
        final_pool_ptr::Ptr{Float64},
        gi_ptr::Ptr{Float64},
        n_lags::Int32,
        coupling_dense::Ptr{Float64},
        pop_ptr::Ptr{Float64},
        pop_per_stratum::Int32,
        draw_form::Int32,
        form_param::Float64,
        r_ptr::Ptr{Float64},
        add_ptr::Ptr{Float64},
        history_ptr::Ptr{Float64},
        n_history::Int32,
        n_strata::Int32,
        n_times::Int32
    )::Int32
    (
        out_ptr == C_NULL || gi_ptr == C_NULL || pop_ptr == C_NULL ||
            r_ptr == C_NULL
    ) && return CR_ERR_NULL_PTR
    S, T, L, H = Int(n_strata), Int(n_times), Int(n_lags), Int(n_history)
    (S < 1 || T < 1 || L < 1 || H < 0) && return CR_ERR_INVALID_DIM
    (history_ptr != C_NULL && H < 1) && return CR_ERR_INVALID_DIM
    (history_ptr == C_NULL && H != 0) && return CR_ERR_INVALID_DIM
    (
        draw_form != CR_FORM_HAZARD && draw_form != CR_FORM_FLOOR &&
            draw_form != CR_FORM_TRUNCATE
    ) && return CR_ERR_INVALID_ARG
    _valid_draw_param(draw_form, form_param) || return CR_ERR_INVALID_ARG

    try
        out = unsafe_wrap(Array, out_ptr, (S, T))
        gi = unsafe_wrap(Array, gi_ptr, L)
        R = unsafe_wrap(Array, r_ptr, (S, T))
        h = history_ptr == C_NULL ?
            zeros(Float64, S, L) : unsafe_wrap(Array, history_ptr, (S, H))
        pop_vec = pop_per_stratum == 0 ?
            fill(unsafe_load(pop_ptr), S) :
            unsafe_wrap(Array, pop_ptr, S)
        for pk in pop_vec
            (isfinite(pk) && pk >= 0.0) || return CR_ERR_INVALID_ARG
        end
        pop_ps = PerStratum(pop_vec)

        if draw_form == CR_FORM_HAZARD
            if form_param == 1.0
                return _run_single_depletion(
                    out, final_pool_ptr, gi, coupling_dense,
                    Depletion(pop_ps, Hazard()), R, add_ptr, h, S, T
                )
            else
                return _run_single_depletion(
                    out, final_pool_ptr, gi, coupling_dense,
                    Depletion(pop_ps, Hazard(form_param)), R, add_ptr, h, S, T
                )
            end
        elseif draw_form == CR_FORM_FLOOR
            if form_param == 1.0
                return _run_single_depletion(
                    out, final_pool_ptr, gi, coupling_dense,
                    Depletion(pop_ps, Floor()), R, add_ptr, h, S, T
                )
            else
                return _run_single_depletion(
                    out, final_pool_ptr, gi, coupling_dense,
                    Depletion(pop_ps, Floor(form_param)), R, add_ptr, h, S, T
                )
            end
        elseif draw_form == CR_FORM_TRUNCATE
            if form_param == 0.0
                return _run_single_depletion(
                    out, final_pool_ptr, gi, coupling_dense,
                    Depletion(pop_ps, Truncate()), R, add_ptr, h, S, T
                )
            else
                return _run_single_depletion(
                    out, final_pool_ptr, gi, coupling_dense,
                    Depletion(pop_ps, Truncate(form_param)), R, add_ptr, h, S, T
                )
            end
        end
        return CR_ERR_INVALID_ARG
    catch
        return CR_ERR_RUNTIME
    end
end

function _exec_conv(
        out::Matrix{Float64}, kernel, X::Matrix{Float64}, gain_arg,
        hist_ptr::Ptr{Float64}, H::Int, start_t::Int, stop_t::Int,
        S::Int, tr::Bool
    )::Int32
    c = Convolution(kernel)
    if !tr
        if hist_ptr == C_NULL
            y = c(X; gain = gain_arg, start = start_t, stop = stop_t)
        else
            h_mat = unsafe_wrap(Array, hist_ptr, (S, H))
            y = c(
                X; gain = gain_arg, history = h_mat, start = start_t,
                stop = stop_t
            )
        end
    else
        if hist_ptr == C_NULL
            y = c'(X; start = start_t, stop = stop_t)
        else
            t_mat = unsafe_wrap(Array, hist_ptr, (S, H))
            y = c'(X; tail = t_mat, start = start_t, stop = stop_t)
        end
    end
    copyto!(out, y)
    return CR_OK
end

function _dispatch_conv_kernel(
        kd::CKernelDesc, L::Int, ps::Bool, out::Matrix{Float64},
        X::Matrix{Float64}, g_val, history_ptr::Ptr{Float64}, H::Int,
        start_t::Int, stop_t::Int, S::Int, tr::Bool
    )::Int32
    if kd.kind == CR_KERNEL_FIXED
        if !ps
            k = unsafe_wrap(Array, kd.data, L)
            return _exec_conv(
                out, k, X, g_val, history_ptr, H, start_t, stop_t, S, tr
            )
        else
            k = PerStratum(unsafe_wrap(Array, kd.data, (S, L)))
            return _exec_conv(
                out, k, X, g_val, history_ptr, H, start_t, stop_t, S, tr
            )
        end
    elseif kd.kind == CR_KERNEL_TIME_SECONDARY
        nt = Int(kd.n_times)
        req_t = (tr && history_ptr != C_NULL) ?
            min(stop_t + L - 1, stop_t + H) : stop_t
        nt < req_t && return CR_ERR_INVALID_DIM
        if !ps
            k = TimeVarying(unsafe_wrap(Array, kd.data, (L, nt)), Secondary())
            return _exec_conv(
                out, k, X, g_val, history_ptr, H, start_t, stop_t, S, tr
            )
        else
            k = TimeVarying(
                PerStratum(unsafe_wrap(Array, kd.data, (S, L, nt))),
                Secondary()
            )
            return _exec_conv(
                out, k, X, g_val, history_ptr, H, start_t, stop_t, S, tr
            )
        end
    elseif kd.kind == CR_KERNEL_TIME_PRIMARY
        nt = Int(kd.n_times)
        nt < stop_t && return CR_ERR_INVALID_DIM
        if !ps
            k = TimeVarying(unsafe_wrap(Array, kd.data, (L, nt)), Primary())
            return _exec_conv(
                out, k, X, g_val, history_ptr, H, start_t, stop_t, S, tr
            )
        else
            k = TimeVarying(
                PerStratum(unsafe_wrap(Array, kd.data, (S, L, nt))),
                Primary()
            )
            return _exec_conv(
                out, k, X, g_val, history_ptr, H, start_t, stop_t, S, tr
            )
        end
    end
    return CR_ERR_INVALID_ARG
end

Base.@ccallable function cr_convolve(
        out_ptr::Ptr{Float64},
        input_ptr::Ptr{Float64},
        kernel_ptr::Ptr{CKernelDesc},
        gain_ptr::Ptr{CParamDesc},
        history_ptr::Ptr{Float64},
        n_history::Int32,
        start_time::Int32,
        n_strata::Int32,
        n_times::Int32,
        transpose_flag::Int32
    )::Int32
    (out_ptr == C_NULL || input_ptr == C_NULL || kernel_ptr == C_NULL) &&
        return CR_ERR_NULL_PTR
    S, T = Int(n_strata), Int(n_times)
    start_t, H = Int(start_time), Int(n_history)
    (S < 1 || T < 1 || start_t < 1 || H < 0) && return CR_ERR_INVALID_DIM
    (history_ptr != C_NULL && H < 1) && return CR_ERR_INVALID_DIM
    (history_ptr == C_NULL && H != 0) && return CR_ERR_INVALID_DIM
    stop_t = start_t + T - 1

    try
        kd = unsafe_load(kernel_ptr)
        L = Int(kd.n_lags)
        L < 1 && return CR_ERR_INVALID_DIM
        kd.data == C_NULL && return CR_ERR_NULL_PTR
        tr = transpose_flag != 0
        (!tr && kd.kind == CR_KERNEL_TIME_PRIMARY && history_ptr != C_NULL) &&
            return CR_ERR_INVALID_ARG

        out = unsafe_wrap(Array, out_ptr, (S, T))
        X = unsafe_wrap(Array, input_ptr, (S, stop_t))
        ps = kd.per_stratum != 0

        if gain_ptr == C_NULL || tr
            return _dispatch_conv_kernel(
                kd, L, ps, out, X, true, history_ptr, H, start_t, stop_t, S, tr
            )
        else
            gd = unsafe_load(gain_ptr)
            rc_g, gp = _build_param(gd, S, stop_t)
            rc_g != CR_OK && return rc_g
            gain_mat = [
                t < start_t ? 0.0 : param(gp, k, t) for k in 1:S, t in 1:stop_t
            ]
            return _dispatch_conv_kernel(
                kd, L, ps, out, X, gain_mat, history_ptr, H, start_t, stop_t,
                S, tr
            )
        end
    catch
        return CR_ERR_RUNTIME
    end
end

function _exec_contrib(
        out::Array{Float64, 3}, kernel, X::Matrix{Float64}, gain_arg,
        hist_ptr::Ptr{Float64}, H::Int, start_t::Int, stop_t::Int,
        S::Int, pri::Bool
    )::Int32
    c = Convolution(kernel)
    if !pri
        if hist_ptr == C_NULL
            y = contributions(
                c, X; gain = gain_arg, start = start_t, stop = stop_t,
                indexing = Secondary()
            )
        else
            h_mat = unsafe_wrap(Array, hist_ptr, (S, H))
            y = contributions(
                c, X; gain = gain_arg, history = h_mat, start = start_t,
                stop = stop_t, indexing = Secondary()
            )
        end
    else
        if hist_ptr == C_NULL
            y = contributions(
                c, X; gain = gain_arg, start = start_t, stop = stop_t,
                indexing = Primary()
            )
        else
            h_mat = unsafe_wrap(Array, hist_ptr, (S, H))
            y = contributions(
                c, X; gain = gain_arg, history = h_mat, start = start_t,
                stop = stop_t, indexing = Primary()
            )
        end
    end
    copyto!(out, y)
    return CR_OK
end

function _dispatch_contrib_kernel(
        kd::CKernelDesc, L::Int, ps::Bool, out::Array{Float64, 3},
        X::Matrix{Float64}, g_val, history_ptr::Ptr{Float64}, H::Int,
        start_t::Int, stop_t::Int, S::Int, pri::Bool
    )::Int32
    if kd.kind == CR_KERNEL_FIXED
        if !ps
            k = unsafe_wrap(Array, kd.data, L)
            return _exec_contrib(
                out, k, X, g_val, history_ptr, H, start_t, stop_t, S, pri
            )
        else
            k = PerStratum(unsafe_wrap(Array, kd.data, (S, L)))
            return _exec_contrib(
                out, k, X, g_val, history_ptr, H, start_t, stop_t, S, pri
            )
        end
    elseif kd.kind == CR_KERNEL_TIME_SECONDARY
        nt = Int(kd.n_times)
        nt < stop_t && return CR_ERR_INVALID_DIM
        if !ps
            raw_k = unsafe_wrap(Array, kd.data, (L, nt))
            k = TimeVarying(raw_k, Secondary())
            return _exec_contrib(
                out, k, X, g_val, history_ptr, H, start_t, stop_t, S, pri
            )
        else
            k = TimeVarying(
                PerStratum(unsafe_wrap(Array, kd.data, (S, L, nt))),
                Secondary()
            )
            return _exec_contrib(
                out, k, X, g_val, history_ptr, H, start_t, stop_t, S, pri
            )
        end
    elseif kd.kind == CR_KERNEL_TIME_PRIMARY
        nt = Int(kd.n_times)
        nt < stop_t && return CR_ERR_INVALID_DIM
        if !ps
            k = TimeVarying(unsafe_wrap(Array, kd.data, (L, nt)), Primary())
            return _exec_contrib(
                out, k, X, g_val, history_ptr, H, start_t, stop_t, S, pri
            )
        else
            k = TimeVarying(
                PerStratum(unsafe_wrap(Array, kd.data, (S, L, nt))),
                Primary()
            )
            return _exec_contrib(
                out, k, X, g_val, history_ptr, H, start_t, stop_t, S, pri
            )
        end
    end
    return CR_ERR_INVALID_ARG
end

Base.@ccallable function cr_contributions(
        out_ptr::Ptr{Float64},
        input_ptr::Ptr{Float64},
        n_input_times::Int32,
        kernel_ptr::Ptr{CKernelDesc},
        gain_ptr::Ptr{CParamDesc},
        history_ptr::Ptr{Float64},
        n_history::Int32,
        start_time::Int32,
        stop_time::Int32,
        n_strata::Int32,
        primary_indexing::Int32
    )::Int32
    (out_ptr == C_NULL || input_ptr == C_NULL || kernel_ptr == C_NULL) &&
        return CR_ERR_NULL_PTR
    S, n_in, H = Int(n_strata), Int(n_input_times), Int(n_history)
    start_t, stop_t = Int(start_time), Int(stop_time)
    (S < 1 || n_in < 1 || start_t < 1 || stop_t < start_t || H < 0) &&
        return CR_ERR_INVALID_DIM
    (history_ptr != C_NULL && H < 1) && return CR_ERR_INVALID_DIM
    (history_ptr == C_NULL && H != 0) && return CR_ERR_INVALID_DIM
    pri = primary_indexing != 0
    (pri && n_in < start_t) && return CR_ERR_INVALID_DIM
    n_cols = pri ? (min(stop_t, n_in) - start_t + 1) : (stop_t - start_t + 1)

    try
        kd = unsafe_load(kernel_ptr)
        L = Int(kd.n_lags)
        L < 1 && return CR_ERR_INVALID_DIM
        kd.data == C_NULL && return CR_ERR_NULL_PTR
        (kd.kind == CR_KERNEL_TIME_PRIMARY && history_ptr != C_NULL) &&
            return CR_ERR_INVALID_ARG

        out = unsafe_wrap(Array, out_ptr, (S, L, n_cols))
        X = unsafe_wrap(Array, input_ptr, (S, n_in))
        ps = kd.per_stratum != 0

        if gain_ptr == C_NULL
            return _dispatch_contrib_kernel(
                kd, L, ps, out, X, true, history_ptr, H, start_t, stop_t,
                S, pri
            )
        else
            gd = unsafe_load(gain_ptr)
            rc_g, gp = _build_param(gd, S, stop_t)
            rc_g != CR_OK && return rc_g
            if gp.kind == CR_PARAM_SCALAR
                return _dispatch_contrib_kernel(
                    kd, L, ps, out, X, gp.value, history_ptr, H, start_t,
                    stop_t, S, pri
                )
            end
            gain_mat = [
                t < start_t ? 0.0 : param(gp, k, t) for k in 1:S, t in 1:stop_t
            ]
            return _dispatch_contrib_kernel(
                kd, L, ps, out, X, gain_mat, history_ptr, H, start_t, stop_t,
                S, pri
            )
        end
    catch
        return CR_ERR_RUNTIME
    end
end

Base.@ccallable function cr_table_contributions(
        out_ptr::Ptr{Float64},
        table_ptr::Ptr{Float64},
        n_lags::Int32,
        n_input_times::Int32,
        start_time::Int32,
        stop_time::Int32,
        n_strata::Int32
    )::Int32
    (out_ptr == C_NULL || table_ptr == C_NULL) && return CR_ERR_NULL_PTR
    S, L, n_in = Int(n_strata), Int(n_lags), Int(n_input_times)
    start_t, stop_t = Int(start_time), Int(stop_time)
    (
        S < 1 || L < 1 || n_in < 1 || start_t < 1 || stop_t < start_t ||
            n_in < start_t
    ) && return CR_ERR_INVALID_DIM
    n_cols = min(stop_t, n_in) - start_t + 1

    try
        out = unsafe_wrap(Array, out_ptr, (S, L, n_cols))
        K = unsafe_wrap(Array, table_ptr, (S, L, n_in))
        y = contributions(K; start = start_t, stop = stop_t)
        copyto!(out, y)
        return CR_OK
    catch
        return CR_ERR_RUNTIME
    end
end

Base.@ccallable function cr_window_sums(
        out_ptr::Ptr{Float64},
        input_ptr::Ptr{Float64},
        firsts_ptr::Ptr{Int32},
        ends_ptr::Ptr{Int32},
        n_windows::Int32,
        n_strata::Int32,
        n_times::Int32
    )::Int32
    (out_ptr == C_NULL || input_ptr == C_NULL || ends_ptr == C_NULL) &&
        return CR_ERR_NULL_PTR
    W, S, T = Int(n_windows), Int(n_strata), Int(n_times)
    (W < 1 || S < 1 || T < 1) && return CR_ERR_INVALID_DIM

    try
        out = unsafe_wrap(Array, out_ptr, (S, W))
        X = unsafe_wrap(Array, input_ptr, (S, T))
        ends = unsafe_wrap(Array, ends_ptr, W)
        if firsts_ptr == C_NULL
            y = window_sums(X, ends; dims = 2)
        else
            firsts = unsafe_wrap(Array, firsts_ptr, W)
            y = window_sums(X, firsts, ends; dims = 2)
        end
        copyto!(out, y)
        return CR_OK
    catch
        return CR_ERR_RUNTIME
    end
end

Base.@ccallable function cr_growth(
        rate_out::Ptr{Float64},
        profile_out::Ptr{Float64},
        history_out::Ptr{Float64},
        gi_ptr::Ptr{Float64},
        n_lags::Int32,
        coupling_dense::Ptr{Float64},
        gain_ptr::Ptr{Float64},
        seed_scale::Float64,
        n_history::Int32,
        n_strata::Int32
    )::Int32
    (rate_out == C_NULL || gi_ptr == C_NULL || gain_ptr == C_NULL) &&
        return CR_ERR_NULL_PTR
    L, S, H = Int(n_lags), Int(n_strata), Int(n_history)
    (L < 1 || S < 1 || H < 0 || (history_out != C_NULL && H < 1)) &&
        return CR_ERR_INVALID_DIM

    try
        gi = unsafe_wrap(Array, gi_ptr, L)
        gains = unsafe_wrap(Array, gain_ptr, S)
        if coupling_dense == C_NULL
            r = Recurrence(gi)
            g = growth(r, PerStratum(gains))
            copyto!(unsafe_wrap(Array, rate_out, S), g.rate)
            if history_out != C_NULL
                hout = unsafe_wrap(Array, history_out, (S, H))
                for k in 1:S
                    row_h = exponential_history(seed_scale, g.rate[k], H)
                    copyto!(view(hout, k, :), row_h)
                end
            end
        else
            K = unsafe_wrap(Array, coupling_dense, (S, S))
            r = Recurrence(gi; coupling = K)
            g = growth(r, PerStratum(gains))
            unsafe_store!(rate_out, g.rate)
            if profile_out != C_NULL
                copyto!(unsafe_wrap(Array, profile_out, S), g.profile)
            end
            if history_out != C_NULL
                h = exponential_history(seed_scale .* g.profile, g.rate, H)
                copyto!(unsafe_wrap(Array, history_out, (S, H)), h)
            end
        end
        return CR_OK
    catch
        return CR_ERR_RUNTIME
    end
end

include("smc.jl")

end
