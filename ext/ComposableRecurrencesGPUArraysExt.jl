module ComposableRecurrencesGPUArraysExt

using ComposableRecurrences: ComposableRecurrences, Allocate, Derived,
    LagMap, Lags, Moving, Pairwise, Parallel, PerStratum, Pressure, Secondary,
    Serial, Step, Survival, Threaded, TimeVarying, _AllocateImports,
    _DayRoutes, _FixedKernel, _OldestFirstPairwise, _Piecewise, _Ragged,
    _Routes, _SameDay, cotangent
using GPUArrays: AbstractGPUArray, AbstractGPUSparseMatrix,
    AbstractGPUSparseMatrixCSR, AnyGPUArray, csr_type
using KernelAbstractions: get_backend
using LinearAlgebra: Diagonal, mul!
using SparseArrays: SparseMatrixCSC

const CR = ComposableRecurrences

# Device arrays, and views and reshapes of them, run on their own backend
# under the CPU executors: host threads cannot index them.
function CR._resolve(
        ::Union{Serial, Threaded}, x::AnyGPUArray
    )
    return Parallel(get_backend(x))
end
CR._on_gpu(::AnyGPUArray) = true

# The array itself where every time is read, and a copy otherwise. One backend
# frees the array of a view once too often, so the next use of it fails.
@inline function CR._at_times(x::AbstractGPUArray{<:Any, 1}, ts)
    return ts == axes(x, 1) ? x : x[ts]
end
@inline function CR._at_times(x::AbstractGPUArray{<:Any, 2}, ts)
    return ts == axes(x, 2) ? x : x[:, ts]
end

function CR._seed_history(h::Number, like::AnyGPUArray{<:Any, 1})
    return fill!(similar(like, typeof(h), 1), h)
end
function CR._seed_history(h::Number, like::AnyGPUArray{<:Any, 2})
    return fill!(similar(like, typeof(h), 1, 1), h)
end

# Transpose a view of the rows, so they are copied once.
function CR._public(H::AnyGPUArray, rows, h::AbstractMatrix)
    return permutedims(view(H, rows, :))
end

# == pressure on device arrays ==

CR._device_ready(op::CR._Pressure) = CR._device_ready(op.r)
function CR._device_pressure_run(
        ::Type{Tp}, r, y::AnyGPUArray, h, τ0, L, D, S, T, keep::Val
    ) where {Tp}
    coupling = r.coupling
    kernel = CR._kept_kernel(keep, CR._run_kernel(Tp, r.kernel, h, S))
    H = CR._load_history!(CR._buffer(h, Tp, D, T, S), h, D)
    CR._load_outputs!(H, y, D)
    out = CR._zeros(h, Tp, S, T)
    P = keep isa Val{true} ? CR._zeros(h, Tp, S, T) : nothing
    p, q = CR._zeros(h, Tp, S), CR._zeros(h, Tp, S)
    ex = Serial()
    for (ts, g, _) in CR._kernel_runs(kernel, τ0, T), t in CR._run_steps(ts, T)
        τ = τ0 + t - 1
        CR._step_prepare!(ex, p, q, coupling, g, H, t, τ, L, D)
        CR._each!(
            _pressure_out!, ex, H, S, typemax(Int),
            out, P, coupling, g, p, q, H, t, τ, L, D
        )
    end
    keep isa Val{true} || return out, nothing
    return out, (; H, P, kernel, h, τ0, L, D, S, T)
end
function _pressure_out!(k, out, P, coupling, g, p, q, H, t, τ, L, D)
    pk, qk = CR._step_pressure(coupling, g, p, q, H, t, τ, L, D, k)
    @inbounds out[k, t] = qk
    P === nothing || (@inbounds P[k, t] = pk)
    return nothing
end
const _DevicePressureCache = NamedTuple{
    (:H, :P, :kernel, :h, :τ0, :L, :D, :S, :T), <:Tuple{
        AnyGPUArray, Vararg{Any},
    },
}
function CR.pullback!(
        grads, op::CR._Pressure, ::CR.Run, c::_DevicePressureCache
    )
    CR._count_pullback()
    (; H, P, kernel, h, τ0, L, D, S, T) = c
    coupling = op.r.coupling
    r̄ = cotangent(grads.piece, :r)
    ḡ, C̄ = cotangent(r̄, :kernel), cotangent(r̄, :coupling)
    ȳ, h̄ = grads.args[1], grads.args[2]
    Tp = eltype(H)
    H̄ = CR._zeros(H, Tp, size(H)...)
    kbuf = CR._kernel_buffer(ḡ, kernel, H, S, L)
    pr = (; P)
    p̄, q̄ = CR._zeros(H, Tp, S), CR._zeros(H, Tp, S)
    acc = (
        ; C̄ = CR._coupling_slots(C̄, coupling), ḡ = CR._kernel_slots(
            ḡ, kernel
        ),
    )
    work = CR._work(CR._StepLoop(), H, S * CR._kwork(kernel, S, L))
    accs = CR._accumulators(Serial(), H, S, work, acc)
    for (ts, g, j) in CR._kernel_runs(kernel, τ0, T)
        kb = CR._run_buffer(kbuf, kernel, j)
        for t in CR._run_steps(ts, T)
            τ = τ0 + t - 1
            q̄ .= view(grads.y, :, t)
            CR._step_coupling_back!(accs, p̄, coupling, q̄, pr, t, τ)
            CR._kernels_back!(accs, kb, g, p̄, H, H̄, t + D - L, τ, L)
        end
    end
    CR._reduce!(accs)
    CR._kernel_finish!(ḡ, kbuf, kernel)
    CR._gather_outputs!(ȳ, H̄, D)
    CR._scatter_history!(h̄, H̄, h, D)
    return nothing
end
# Whole-array copies: the scalar loops in src/operators/pressure.jl cannot
# index device arrays.
function CR._load_outputs!(H::AnyGPUArray, y::AbstractVector, D)
    view(H, (D + 1):(D + length(y)), 1) .= y
    return H
end
function CR._load_outputs!(H::AnyGPUArray, y::AbstractMatrix, D)
    view(H, (D + 1):(D + size(y, 2)), :) .= transpose(y)
    return H
end
function CR._gather_outputs!(ȳ::AbstractVector, H̄::AnyGPUArray, D)
    ȳ .+= view(H̄, (D + 1):(D + length(ȳ)), 1)
    return nothing
end
function CR._gather_outputs!(ȳ::AbstractMatrix, H̄::AnyGPUArray, D)
    ȳ .+= transpose(view(H̄, (D + 1):(D + size(ȳ, 2)), :))
    return nothing
end

# A fixed kernel's pullback over every stratum on device arrays, as a
# route's kernel runs it; the host loop cannot index them.
function CR._kernel_back!(
        kbuf, ḡ, g::Union{_FixedKernel, CR.Gather{<:CR.PerStratum}},
        p̄::AnyGPUArray, H, H̄, t, τ, L
    )
    return CR._device_kernel_back!(
        kbuf, ḡ, g, p̄, H, H̄, t, τ, L
    )
end

# A kernel on a few lags: one stratum per kernel index, or for weights that
# mix strata one sender per kernel index.
function CR._kernel_back!(
        kbuf, ḡ, g::CR.Lags, p̄::AnyGPUArray, H, H̄, t, τ, L
    )
    return CR._device_kernel_back!(kbuf, ḡ, g, p̄, H, H̄, t, τ, L)
end
function CR._kernel_back!(
        kbuf, ḡ, g::CR._LagsOf{CR._LagPairwise}, p̄::AnyGPUArray, H, H̄, t,
        τ, L
    )
    return CR._device_pairwise_back!(kbuf, ḡ, g, p̄, H, H̄, t, τ, L)
end

# A pairwise kernel's pullback on device arrays, one sender per kernel
# index.
function CR._kernel_back!(
        kbuf, ḡ, g::_OldestFirstPairwise, p̄::AnyGPUArray, H, H̄, t, τ, L
    )
    return CR._device_pairwise_back!(
        kbuf, ḡ, g, p̄, H, H̄, t, τ, L
    )
end
function CR._kernel_back!(
        kbuf, ḡ, g::TimeVarying{<:Any, <:Pairwise}, p̄::AnyGPUArray, H, H̄, t,
        τ, L
    )
    return CR._device_pairwise_back!(
        kbuf, ḡ, g, p̄, H, H̄, t, τ, L
    )
end
# The oldest-first buffer of a fixed pairwise kernel adds into its
# cotangent as one array operation.
function CR._kernel_finish!(
        ḡ::NamedTuple, kbuf::AnyGPUArray{<:Any, 3}
    )
    L = size(kbuf, 1)
    cotangent(ḡ, :x) .+= permutedims(kbuf[L:-1:1, :, :], (3, 2, 1))
    return nothing
end

# An `Allocate` with imports on a device reverses each group as one kernel
# index, as the host loop cannot index device arrays; the host method holds
# no device code.
function CR.pullback!(
        grads, m::Allocate{<:Any, <:_AllocateImports}, ::Step,
        v::AnyGPUArray, s, t
    )
    return CR._device_imports_pullback!(grads, m, v, s, t)
end

# A coupling over time on the device: see `_device_tv_coupling_back!`.
function CR.pullback!(
        grads, C::TimeVarying{Secondary, <:AnyGPUArray{<:Any, 3}}, ::Pressure,
        q, p, t
    )
    return CR._device_tv_coupling_back!(grads, C, p, t)
end

# Device arrays reverse by indexing with a reversed range, one gather,
# where `reverse` would index each entry from the host.
function CR._reverse_dim(x::AnyGPUArray, d)
    return x[
        ntuple(i -> i == d ? (size(x, i):-1:1) : Colon(), Val(ndims(x)))...,
    ]
end

# A call on device inputs reads its kernel, coupling, modifiers, other
# inputs and states inside kernels, so a float array among them must live on
# the device too, and so must an integer array of weights. Integer arrays of
# indices, such as `Allocate`'s groups, are copied where a loop needs them.
function CR._check_device(::AnyGPUArray, parts)
    _host_weight(parts) && throw(
        ArgumentError(
            "the inputs live on a device but a kernel, coupling, modifier " *
                "parameter, gain, add input or state is a host array; move " *
                "every array a call reads to the device of the inputs; " *
                "`adapt` moves those of a type of your own once it has an " *
                "`Adapt.adapt_structure` method"
        )
    )
    return nothing
end

# The opposite mix: host `Array` inputs with a float array on a device among
# the kernel, coupling, modifiers and other inputs. Whether a part holds one
# is read from its type, so the check costs nothing at run time. A device
# array behind a field of abstract type is not seen.
function CR._check_device(::Array, parts)
    _device_leaf(parts) && throw(
        ArgumentError(
            "the inputs are host arrays but a kernel, coupling, modifier " *
                "parameter, gain, add input or state lives on a device; " *
                "move the inputs to that device"
        )
    )
    return nothing
end
# `seen` holds the types being walked, so a type that holds itself ends.
_device_type(::Type{<:AbstractGPUArray{<:Integer}}, seen = ()) = false
_device_type(::Type{<:AbstractGPUArray}, seen = ()) = true
function _device_type(::Type{T}, seen = ()) where {T}
    isconcretetype(T) && isstructtype(T) && !(T in seen) || return false
    return any(F -> _device_type(F, (seen..., T)), fieldtypes(T))
end
# After its helper: a generator sees only the methods defined before it.
@generated _device_leaf(parts) = _device_type(parts)

const _HoldsWeights = Union{
    PerStratum, Pairwise, TimeVarying, _Ragged, _Piecewise, Lags, Moving,
    _Routes, _SameDay, _DayRoutes, Derived, Survival, LagMap,
}
_host_leaf(::Array) = true
_host_leaf(::Array{<:Integer}) = false
_host_leaf(::AbstractGPUArray) = false
_host_leaf(::Union{Number, Symbol, Nothing, Function, Type, Module}) = false
_host_leaf(x::Tuple) = any(_host_leaf, x)
function _host_leaf(x::T) where {T}
    isstructtype(T) || return false
    return any(i -> _host_leaf(getfield(x, i)), 1:fieldcount(T))
end
_host_leaf(x::_HoldsWeights) = _host_weight(x)

# Whether a coefficient holds a host array, of any numbers. An array of
# integers is one of weights here, except for the offsets of a ragged kernel,
# the starts of change points and the lags of `Lags`.
_host_weight(x) = _host_leaf(x)
_host_weight(::Array) = true
_host_weight(x::Tuple) = any(_host_weight, x)
function _host_weight(x::Union{AbstractArray, _HoldsWeights})
    x isa AnyGPUArray && return false
    return any(i -> _host_weight(getfield(x, i)), 1:fieldcount(typeof(x)))
end
_host_weight(x::_Ragged) = _host_weight(x.values)
_host_weight(x::Union{_Piecewise, Lags}) = _host_weight(x.x)

# The longest column of a ragged kernel whose offsets live on a device, as
# one reduction there.
function CR._maxlen(g::_Ragged{<:AbstractVector, <:AnyGPUArray})
    n = length(g.offsets)
    n <= 1 && return 0
    o = g.offsets
    return mapreduce(-, max, view(o, 2:n), view(o, 1:(n - 1)); init = 0)
end

# Host index arrays a loop reads, copied to the device of `v`.
function CR._like(v::AnyGPUArray, x::Array)
    return copyto!(similar(v, eltype(x), size(x)), x)
end
# Columns on a device stack there.
function CR._like(ks::AbstractVector{<:AnyGPUArray}, x::Array)
    return isempty(ks) ? x : CR._like(first(ks), x)
end

# A dense coupling's step and the kernels' reverse in one kernel per step,
# where they took a launch each. The coupling is transposed once per call,
# so neighbouring strata read neighbouring entries, and its cotangent is one
# product after the loop, `Q̄ Pᵀ`.
struct _FusedSteps{A, Q}
    Cᵀ::A
    Q̄::Q
end
function CR._coupling_steps(
        C̄, C::AnyGPUArray{<:Number, 2}, kernel, H::AnyGPUArray, pr
    )
    C̄m = CR._array_mirror(C̄)
    Q̄ = C̄m isa AbstractMatrix ? fill!(similar(pr.P), false) : nothing
    return _FusedSteps(permutedims(C), Q̄)
end
function CR._coupling_steps_done!(C̄, pr, f::_FusedSteps)
    f.Q̄ === nothing && return nothing
    mul!(CR._array_mirror(C̄), f.Q̄, transpose(pr.P), true, true)
    return nothing
end
function CR._coupling_kernels_back!(
        accs, kb, g, p̄, C, q̄, pr, H, H̄, t, τ, D, L, f::_FusedSteps
    )
    CR._reduce_blocks!(
        _fused_back!, accs, length(p̄), kb, g, p̄, f.Cᵀ, f.Q̄, q̄, H, H̄, t,
        t + D - L, τ, L
    )
    return nothing
end
function _fused_back!(ks, acc, kb, g, p̄, Cᵀ, Q̄, q̄, H, H̄, t, j, τ, L)
    for k in ks
        s = zero(eltype(p̄))
        for i in axes(Cᵀ, 2)
            s += @inbounds Cᵀ[k, i] * q̄[i]
        end
        @inbounds p̄[k] = s
        Q̄ === nothing || @inbounds(Q̄[k, t] = q̄[k])
        CR._kernel_back_at!(kb, acc.ḡ, g, s, H, H̄, j, τ, L, k)
    end
    return nothing
end

# Couplings on a device mix the strata with one `mul!` (or broadcast) per
# step. The coupling must live on the device of the pressures.
function CR.forward!(
        C::AbstractMatrix, ::Pressure, q::AnyGPUArray, p, t
    )
    mul!(q, C, p)
    return nothing
end
function CR.forward!(
        C::Diagonal, ::Pressure, q::AnyGPUArray, p, t
    )
    q .= C.diag .* p
    return nothing
end
function CR.forward!(
        C::TimeVarying{Secondary, <:AbstractArray{<:Any, 3}}, ::Pressure,
        q::AnyGPUArray, p, t
    )
    mul!(q, view(C.x, :, :, t), p)
    return nothing
end
function CR.forward!(
        C::SparseMatrixCSC, ::Pressure, q::AnyGPUArray, p, t
    )
    throw(
        ArgumentError(
            "a SparseMatrixCSC coupling lives on the host; move it to the " *
                "device of the inputs, as a device sparse matrix"
        )
    )
end

# A device CSR coupling gives each stratum its own row, so the rows run as
# one loop with no shared writes. Another device sparse form is converted
# to CSR when the recurrence is built, through the array package's own
# conversion, and a form with no such conversion is refused.
CR._stored_coupling(C::AbstractGPUSparseMatrixCSR) = C
function CR._stored_coupling(C::AbstractGPUSparseMatrix)
    T = typeof(C)
    hasmethod(csr_type, Tuple{Type{T}}) || throw(
        ArgumentError(
            "a device sparse coupling of type $(nameof(T)) has no " *
                "conversion to CSR form; convert it to the device's CSR " *
                "sparse matrix before building the recurrence"
        )
    )
    return csr_type(T)(C)
end
CR._route_coupling(C::AbstractGPUSparseMatrix) = CR._stored_coupling(C)
function CR.forward!(
        C::AbstractGPUSparseMatrixCSR, ::Pressure, q::AnyGPUArray, p, t
    )
    n = length(q)
    CR._each!(
        _csr_row_body!, Serial(), q, n, n + length(C.nzVal),
        q, C.rowPtr, C.colVal, C.nzVal, p
    )
    return nothing
end

function _csr_row_body!(a, q, rowptr, colval, nzval, p)
    acc = zero(eltype(q))
    for i in rowptr[a]:(rowptr[a + 1] - 1)
        acc += nzval[i] * p[colval[i]]
    end
    q[a] = acc
    return nothing
end

# A CSR coupling's reverse runs over a CSR copy of its transpose, so each
# stratum's sum is one row with no shared writes. Its cotangent is added
# after the loop from the recorded `q̄`.
CR._device_coupling(::AbstractGPUSparseMatrixCSR) = true
function CR._zero_mirror(C::AbstractGPUSparseMatrixCSR{<:AbstractFloat})
    return (; nzVal = zero(C.nzVal))
end
struct _SparseSteps{I, V, Q}
    tptr::I
    tcol::I
    tnz::V
    rows::I
    cols::I
    Q̄::Q
end
function CR._coupling_steps(
        C̄, C::AbstractGPUSparseMatrixCSR, kernel, H::AnyGPUArray, pr
    )
    tptr, tcol, perm, rows = _csr_transpose(
        Array(C.rowPtr), Array(C.colVal), size(C)
    )
    dev(x) = copyto!(similar(C.colVal, length(x)), x)
    Q̄ = CR.cotangent(C̄, :nzVal) === nothing ? nothing :
        fill!(similar(pr.P), false)
    return _SparseSteps(
        dev(tptr), dev(tcol), C.nzVal[dev(perm)], dev(rows), C.colVal, Q̄
    )
end
@doc raw"""
    _csr_transpose(rowptr, colval, (n, m))

Return the row pointers and columns of the transpose of an `n × m` CSR
matrix, the entry of the matrix each of the transpose's entries reads, and
the row of each of the matrix's entries.
"""
function _csr_transpose(rowptr, colval, (n, m))
    tptr = ones(Int, m + 1)
    for c in colval
        tptr[c + 1] += 1
    end
    tptr = cumsum(tptr) .- (0:m)
    next, tcol = tptr[1:m], similar(colval)
    perm, rows = similar(colval), similar(colval)
    for a in 1:n, e in rowptr[a]:(rowptr[a + 1] - 1)
        c = colval[e]
        f = next[c]
        tcol[f], perm[f], rows[e] = a, e, a
        next[c] = f + 1
    end
    return tptr, tcol, perm, rows
end
function CR._coupling_steps_done!(C̄, pr, f::_SparseSteps)
    f.Q̄ === nothing && return nothing
    C̄nz, n = CR.cotangent(C̄, :nzVal), length(f.rows)
    CR._each!(
        _sparse_entry_back!, Serial(), C̄nz, n, n * size(f.Q̄, 2),
        C̄nz, f.rows, f.cols, f.Q̄, pr.P
    )
    return nothing
end
function _sparse_entry_back!(e, C̄nz, rows, cols, Q̄, P)
    a, b = rows[e], cols[e]
    acc = zero(eltype(C̄nz))
    for t in axes(Q̄, 2)
        acc += Q̄[a, t] * P[b, t]
    end
    C̄nz[e] += acc
    return nothing
end
function CR._coupling_kernels_back!(
        accs, kb, g, p̄, C, q̄, pr, H, H̄, t, τ, D, L, f::_SparseSteps
    )
    CR._reduce_blocks!(
        _sparse_back!, accs, length(p̄), kb, g, p̄, f.tptr, f.tcol, f.tnz, f.Q̄,
        q̄, H, H̄, t, t + D - L, τ, L
    )
    return nothing
end
function _sparse_back!(
        ks, acc, kb, g, p̄, tptr, tcol, tnz, Q̄, q̄, H, H̄, t, j, τ, L
    )
    for k in ks
        s = zero(eltype(p̄))
        for e in tptr[k]:(tptr[k + 1] - 1)
            s += @inbounds tnz[e] * q̄[tcol[e]]
        end
        @inbounds p̄[k] = s
        Q̄ === nothing || @inbounds(Q̄[k, t] = q̄[k])
        CR._kernel_back_at!(kb, acc.ḡ, g, s, H, H̄, j, τ, L, k)
    end
    return nothing
end

end
