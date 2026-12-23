# `forward!(C, Pressure(), q, p, t)` mixes the kernel convolutions `p` into
# the pressures `q`; `pullback!` adds `q̄`'s share to `grads.p` and to
# `grads.piece`.

# == Shared ==

# A coupling held as a strata × strata × time array, read at time `t`.
const _TVCoupling = TimeVarying{Secondary, <:AbstractArray{<:Any, 3}}

# A dense or time-varying coupling's rows and columns against the pressures,
# and against the pressures' cotangent `p̄` in a reverse pass.
function _check_pressure(C, q, p, p̄ = p)
    axes(C, 1) == axes(q, 1) && axes(C, 2) == axes(p, 1) == axes(p̄, 1) &&
        return nothing
    n = "$(length(q)) and $(length(p))"
    cot = p̄ === p ? "" : ", their cotangent $(length(p̄))"
    throw(DimensionMismatch("coupling is $(size(C)), pressures are $n$cot"))
end

# The reverse pass of `q = C[:, :, idx...] * p` for any mirror `C̄`.
function _coupling_back!(p̄, C̄, C, q̄, p, idx...)
    for b in axes(C, 2)
        acc = zero(eltype(p̄))
        for a in axes(C, 1)
            acc += C[a, b, idx...] * q̄[a]
            add_cotangent!(C̄, q̄[a] * p[b], a, b, idx...)
        end
        p̄[b] += acc
    end
    return nothing
end

# The same for a dense matrix and a dense or absent mirror, whose sizes the
# caller has checked, so the loop runs without bounds checks and vectorises.
function _dense_coupling_back!(p̄, C̄, C, q̄, p)
    @inbounds for b in axes(C, 2)
        acc = zero(eltype(p̄))
        pb = p[b]
        @simd for a in axes(C, 1)
            acc += C[a, b] * q̄[a]
            C̄ isa AbstractArray && (C̄[a, b] += q̄[a] * pb)
        end
        p̄[b] += acc
    end
    return nothing
end

# A coupling's size against `S` strata.
_check_coupling(C, S) = nothing
function _check_coupling(C::AbstractMatrix, S)
    size(C) == (S, S) || throw(
        DimensionMismatch("coupling is $(size(C)), expected ($S, $S)")
    )
    return nothing
end
function _check_coupling(C::TimeVarying, S)
    size(C.x)[1:2] == (S, S) || throw(
        DimensionMismatch("coupling is $(size(C.x)), expected ($S, $S, ...)")
    )
    return nothing
end

# Which shapes the coupling slot takes. Lags belong to the kernel, so a
# `Pairwise` is not a coupling.
_check_coupling_shape(C) = nothing
_check_coupling_shape(::_TVCoupling) = nothing
function _check_coupling_shape(C::TimeVarying)
    throw(
        ArgumentError(
            "a TimeVarying coupling is a strata × strata × time array with " *
                "Secondary() indexing, got $(_describe(C))"
        )
    )
end
_check_coupling_shape(C::Pairwise) = _kernel_as_coupling_error(C, "Pairwise(A)")

# The matrix of a coupling declared linear (`islinear`) over `S` strata, a
# column per basis vector. The basis vectors are never overwritten, as one
# backend's sparse product reads its input in the reverse pass.
function _coupling_matrix(C, S::Integer)
    T = float(param_eltype(C))
    A = zeros(T, S, S)
    E = Matrix{T}(I, S, S)
    for b in 1:S
        forward!(C, Pressure(), view(A, :, b), view(E, :, b), 1)
    end
    return A
end

# == UniformScaling ==

function forward!(J::UniformScaling, ::Pressure, q, p, t)
    λ = J.λ
    if _on_gpu(q)
        q .= λ .* p
        return nothing
    end
    for a in eachindex(q, p)
        q[a] = λ * p[a]
    end
    return nothing
end

function pullback!(grads, J::UniformScaling, ::Pressure, q, p, t)
    q̄, p̄ = grads.q, grads.p
    λ̄ = cotangent(grads.piece, :λ)
    for a in eachindex(q̄, p)
        p̄[a] += J.λ * q̄[a]
        add_cotangent!(λ̄, q̄[a] * p[a])
    end
    return nothing
end

# `pullback = false` skips the pullback check for an object on the same
# `pullback!` method as another one here; each branch has its own test
# against a local Jacobian.
@implements PieceInterface{(:pullback,)} UniformScaling [
    Arguments(;
        piece = I, role = Pressure(), args = (zeros(2), [1.0, 2.0], 1),
        pullback = false
    ),
    Arguments(;
        piece = 0.5I, role = Pressure(), args = (zeros(2), [1.0, 2.0], 1)
    ),
]

# == Diagonal ==

function forward!(C::Diagonal, ::Pressure, q, p, t)
    d = C.diag
    for a in eachindex(q, p)
        q[a] = d[a] * p[a]
    end
    return nothing
end

function pullback!(grads, C::Diagonal, ::Pressure, q, p, t)
    q̄, p̄ = grads.q, grads.p
    d̄ = cotangent(grads.piece, :diag)
    for a in eachindex(q̄, p)
        p̄[a] += C.diag[a] * q̄[a]
        add_cotangent!(d̄, q̄[a] * p[a], a)
    end
    return nothing
end

# == SparseMatrixCSC ==

function forward!(C::SparseMatrixCSC, ::Pressure, q, p, t)
    fill!(q, zero(eltype(q)))
    rows = rowvals(C)
    vals = nonzeros(C)
    for b in axes(C, 2)
        pb = p[b]
        for idx in nzrange(C, b)
            q[rows[idx]] += vals[idx] * pb
        end
    end
    return nothing
end

# The cotangent keeps the sparsity pattern: it is indexed by stored entry.
function pullback!(grads, C::SparseMatrixCSC, ::Pressure, q, p, t)
    q̄, p̄ = grads.q, grads.p
    rows = rowvals(C)
    vals = nonzeros(C)
    nz̄ = cotangent(grads.piece, :nzval)
    for b in axes(C, 2)
        acc = zero(eltype(p̄))
        for idx in nzrange(C, b)
            acc += vals[idx] * q̄[rows[idx]]
            add_cotangent!(nz̄, q̄[rows[idx]] * p[b], idx)
        end
        p̄[b] += acc
    end
    return nothing
end

# == AbstractMatrix ==

function forward!(C::AbstractMatrix, ::Pressure, q, p, t)
    _check_pressure(C, q, p)
    _mix!(q, C, p)
    return nothing
end

# Floats: column by column, the order a column-major matrix is stored in.
# A loop blocked by columns costs more under plain reverse-mode AD.
_mix!(q::AbstractVector{<:AbstractFloat}, C, p) = _mix_floats!(q, C, p)
# A whole run of 200 steps with a dense coupling took 0.8 times as long with
# the loop as with BLAS at 32 strata, and as long at 64.
const _BLAS_MIX = 64
_blas_mix(C) = size(C, 1) >= _BLAS_MIX
function _mix!(
        q::StridedVector{T}, C::StridedMatrix{T}, p::StridedVector{T}
    ) where {T <: Union{Float32, Float64}}
    size(C, 1) >= 8 || return _mix_floats!(q, C, p)
    _mix_many!(q, C, p)
    return nothing
end
# Four columns at a time, so `q` is read and written a quarter as often. A
# function of its own, as a longer one above slows a few strata.
@noinline function _mix_many!(q, C, p)
    _blas_mix(C) && return (mul!(q, C, p); nothing)
    S = size(C, 2)
    fill!(q, zero(eltype(q)))
    @inbounds for b in 1:4:(S - 3)
        p1, p2, p3, p4 = p[b], p[b + 1], p[b + 2], p[b + 3]
        @simd ivdep for a in axes(C, 1)
            q[a] += C[a, b] * p1 + C[a, b + 1] * p2 + C[a, b + 2] * p3 +
                C[a, b + 3] * p4
        end
    end
    @inbounds for b in (S - S % 4 + 1):S
        pb = p[b]
        @simd ivdep for a in axes(C, 1)
            q[a] += C[a, b] * pb
        end
    end
    return nothing
end
# The first column assigns and the rest accumulate, so `q` is not zeroed first:
# a library fill costs more than the loop at a few strata.
function _mix_floats!(q, C, p)
    bs = axes(C, 2)
    isempty(bs) && return (fill!(q, zero(eltype(q))); nothing)
    b1 = first(bs)
    @inbounds begin
        p1 = p[b1]
        for a in axes(C, 1)
            q[a] = C[a, b1] * p1
        end
        for b in bs
            b == b1 && continue
            pb = p[b]
            for a in axes(C, 1)
                q[a] += C[a, b] * pb
            end
        end
    end
    return nothing
end

# Other numbers, such as dual numbers: four rows per pass, summed in locals
# and stored once, so a wide number is not loaded and stored per column.
function _mix!(q, C, p)
    a, last_a = first(axes(C, 1)), last(axes(C, 1))
    @inbounds while a + 3 <= last_a
        q1 = q2 = q3 = q4 = zero(eltype(q))
        for b in axes(C, 2)
            pb = p[b]
            q1 = muladd(C[a, b], pb, q1)
            q2 = muladd(C[a + 1, b], pb, q2)
            q3 = muladd(C[a + 2, b], pb, q3)
            q4 = muladd(C[a + 3, b], pb, q4)
        end
        q[a], q[a + 1], q[a + 2], q[a + 3] = q1, q2, q3, q4
        a += 4
    end
    @inbounds for r in a:last_a
        qr = zero(eltype(q))
        for b in axes(C, 2)
            qr = muladd(C[r, b], p[b], qr)
        end
        q[r] = qr
    end
    return nothing
end

function pullback!(grads, C::AbstractMatrix, ::Pressure, q, p, t)
    p̄, C̄, q̄ = grads.p, grads.piece, grads.q
    if _on_gpu(C)
        _device_coupling_back!(p̄, C̄, C, q̄, p)
    else
        _coupling_back!(p̄, C̄, C, q̄, p)
    end
    return nothing
end
# On a device the two sums of `_coupling_back!` are products, one kernel
# each, since its loops index the arrays one entry at a time.
function _device_coupling_back!(p̄, C̄, C, q̄, p)
    _check_pressure(C, q̄, p)
    mul!(p̄, transpose(C), q̄, true, true)
    _add_outer!(_array_mirror(C̄), q̄, p)
    return nothing
end
_add_outer!(::Union{Nothing, NamedTuple{()}}, q̄, p) = nothing
_add_outer!(C̄::AbstractMatrix, q̄, p) = mul!(C̄, q̄, transpose(p), true, true)

function pullback!(grads, C::Matrix, ::Pressure, q, p, t)
    q̄, p̄ = grads.q, grads.p
    C̄ = _array_mirror(grads.piece)
    C̄ isa _DenseMirror || return _coupling_back!(p̄, C̄, C, q̄, p)
    _check_dense(C̄, C)
    _check_pressure(C, q̄, p, p̄)
    _dense_coupling_back!(p̄, C̄, C, q̄, p)
    return nothing
end

@implements PieceInterface{(:pullback,)} AbstractMatrix [
    Arguments(;
        piece = [0.9 0.1; 0.2 0.8], role = Pressure(),
        args = (zeros(2), [1.0, 2.0], 1)
    ),
    Arguments(;
        piece = Diagonal([0.5, 2.0]), role = Pressure(),
        args = (zeros(2), [1.0, 2.0], 1)
    ),
]

# == TimeVarying ==

function forward!(C::_TVCoupling, ::Pressure, q, p, t)
    X = C.x
    checkbounds(X, axes(X, 1), axes(X, 2), t)
    _check_pressure(X, q, p)
    fill!(q, zero(eltype(q)))
    @inbounds for b in axes(X, 2)
        pb = p[b]
        for a in axes(X, 1)
            q[a] += X[a, b, t] * pb
        end
    end
    return nothing
end

function pullback!(grads, C::_TVCoupling, ::Pressure, q, p, t)
    _coupling_back!(grads.p, cotangent(grads.piece, :x), C.x, grads.q, p, t)
    return nothing
end

function pullback!(
        grads, C::TimeVarying{Secondary, <:Array{<:Any, 3}}, ::Pressure, q, p, t
    )
    q̄, p̄ = grads.q, grads.p
    X = C.x
    X̄ = _array_mirror(cotangent(grads.piece, :x))
    X̄ isa Union{Array{<:Any, 3}, Nothing, NamedTuple{()}} ||
        return _coupling_back!(p̄, X̄, X, q̄, p, t)
    X̄ isa Array && size(X̄) != size(X) && throw(
        DimensionMismatch("mirror is $(size(X̄)), coupling is $(size(X))")
    )
    checkbounds(X, axes(X, 1), axes(X, 2), t)
    _check_pressure(X, q̄, p, p̄)
    X̄t = X̄ isa Array ? view(X̄, :, :, t) : X̄
    _dense_coupling_back!(p̄, X̄t, view(X, :, :, t), q̄, p)
    return nothing
end

# On a device, step `t`'s slice reverses as a dense coupling does, as two
# products.
function _device_tv_coupling_back!(grads, C, p, t)
    X = C.x
    X̄ = _array_mirror(cotangent(grads.piece, :x))
    X̄ isa AbstractArray && size(X̄) != size(X) && throw(
        DimensionMismatch("mirror is $(size(X̄)), coupling is $(size(X))")
    )
    checkbounds(X, axes(X, 1), axes(X, 2), t)
    X̄t = X̄ isa AbstractArray ? view(X̄, :, :, t) : X̄
    _device_coupling_back!(grads.p, X̄t, view(X, :, :, t), grads.q, p)
    return nothing
end

@implements PieceInterface{(:pullback,)} TimeVarying [
    Arguments(;
        piece = TimeVarying(reshape(collect(1.0:8.0), 2, 2, 2)),
        role = Pressure(), args = (zeros(2), [1.0, 2.0], 2)
    ),
    Arguments(;
        piece = TimeVarying([1 => [1.0 3.0; 2.0 4.0], 2 => [5.0 7.0; 6.0 8.0]]),
        role = Pressure(), args = (zeros(2), [1.0, 2.0], 5)
    ),
]
