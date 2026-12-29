module ComposableRecurrencesReactantExt

using ComposableRecurrences: ComposableRecurrences,
    Depletion,
    Executor,
    Moving,
    Parallel,
    PerStratum, Primary, Recurrence,
    Secondary,
    Serial,
    TimeVarying,
    _BoundRecent,
    _CPUArray,
    _OldestFirstPiecewise,
    _Piecewise,
    _ComputedKernel, _MovingStep, _PointwiseCoupling, _Ragged, _array,
    _lagweight, _nlags, _seg_weights, _steps!, _weight
using LinearAlgebra: Diagonal, Transpose, UniformScaling, diag
using SparseArrays: SparseMatrixCSC, findnz
using Base: Broadcast
using Reactant: Reactant,
    @allowscalar,
    @trace,
    AnyTracedRArray,
    AnyTracedRMatrix,
    AnyTracedRVector, TracedRNumber, materialize_traced_array, unwrapped_eltype

# The precision of a traced number.
function ComposableRecurrences._primal_type(
        ::Type{<:TracedRNumber{T}}
    ) where {T}
    return T
end

# A traced call compiles as one program: the time loop compiles to a
# single loop whose body is the step, so the program does not grow with the
# number of steps. A loop over at least `min_strata` strata runs as the
# `Parallel` executor's kernel on Reactant's KernelAbstractions backend, so
# the program does not grow with the number of strata either; a shorter
# loop is written out, one block a stratum, whose forward pass runs faster
# on the CPU than a kernel launch each step. The threshold is
# `TRACED_MIN_STRATA`. Without KernelAbstractions loaded every strata loop
# is written out. With `kernels_only` a loop that would be written out
# throws instead (see `_kernels_only` below).
struct Traced <: Executor
    min_strata::Int
    kernels_only::Bool
end
function Traced(;
        min_strata::Integer = ComposableRecurrences.TRACED_MIN_STRATA[],
        kernels_only::Bool = false
    )
    return Traced(Int(min_strata), kernels_only)
end

# Reactant compiles a KernelAbstractions kernel through CUDA.jl, on every
# target, so a traced call needs it loaded.
function _require_cuda(ext)
    isnothing(ext) && throw(
        ArgumentError(
            "a traced call runs its loops as KernelAbstractions kernels, " *
                "which Reactant compiles through CUDA.jl, on the CPU too: " *
                "load CUDA.jl with `using CUDA`"
        )
    )
    return nothing
end

# A kernel thread runs its body serially.
ComposableRecurrences._kernel_arg(::Traced) = Serial()

# The loop as the `Parallel` executor's kernel on the backend of the traced
# arrays among `args`. A loop whose arguments cannot be a kernel's, such as
# a user's part holding a traced number or a step from change points, fails
# to launch while tracing and is written out, one block a
# stratum; any other error is the caller's.
@inline function ComposableRecurrences.each!(
        body::F, ex::Traced, n, work, args::Vararg{Any, N}
    ) where {F, N}
    x = n >= ex.min_strata ? _first_traced(args...) : nothing
    backend = x === nothing ? nothing : ComposableRecurrences._traced_backend(x)
    if backend !== nothing
        _require_cuda(Base.get_extension(Reactant, :ReactantCUDAExt))
        try
            ComposableRecurrences.each!(
                body, Parallel(backend), n, work, args...
            )
            @debug "traced loop ran as a kernel" body n
            return nothing
        catch e
            _launch_failure(e) || rethrow()
            @debug "traced loop written out" body n exception = e
        end
    end
    ex.kernels_only && n > 0 && _written_out_gradient(backend)
    for k in 1:n
        @inline body(k, args...)
    end
    return nothing
end

# The errors a kernel launch throws while tracing when its arguments cannot
# be a kernel's: one refused by `Adapt` or not plain data, code a kernel
# cannot hold, or a part of Reactant's kernel lowering that is missing.
function _launch_failure(e)
    return e isa Union{
        ArgumentError, ErrorException, MethodError, UndefVarError,
    } ||
        nameof(typeof(e)) === :InvalidIRError
end
_first_traced() = nothing
_first_traced(x::AnyTracedRArray, args...) = x
_first_traced(x, args...) = _first_traced(args...)

@inline function ComposableRecurrences._each!(
        body::F, ex::Traced, x, n, work, args::Vararg{Any, N}
    ) where {F, N}
    ComposableRecurrences.each!(body, ex, n, work, args...)
    return nothing
end

# Independent strata run as one block, each step one kernel over the
# strata (`_series_step!` below), as a kernel over a whole series has no
# reverse pass. A block of at least `min_strata` strata is a `_KernelStrata`,
# which carries the executor to the step.
@inline function ComposableRecurrences._blocks!(
        body::F, ex::Traced, x, n, work, args::Vararg{Any, N}
    ) where {F, N}
    n == 0 && return nothing
    ks = n >= ex.min_strata ? _KernelStrata(n, ex) : 1:n
    @inline body(ks, args...)
    return nothing
end

# The strata `1:n` of a block that runs each step as one kernel.
struct _KernelStrata <: AbstractUnitRange{Int}
    n::Int
    ex::Traced
end
Base.first(::_KernelStrata) = 1
Base.last(ks::_KernelStrata) = ks.n

# Step `t` of the independent strata `ks` as one kernel over the strata.
function ComposableRecurrences._series_step!(
        t, ks::_KernelStrata, H::AnyTracedRArray, pr, gain, add, coupling,
        kernel, p, q, ms, states, rec, τ0, L, D
    )
    τ = τ0 + t - 1
    ComposableRecurrences.each!(
        ComposableRecurrences._step_body!, ks.ex, length(ks), 0,
        H, pr, gain, add, coupling, kernel, p, q, ms, states, rec, t, τ, L, D
    )
    return nothing
end

# Integers the step closes over, such as the number of lags, stay
# constants of the loop rather than becoming values it carries.
function ComposableRecurrences._steps!(
        body::F, ::Traced, n, args::Vararg{Any, N}
    ) where {F, N}
    @trace track_numbers = false for t in 1:n
        body(t, args...)
    end
    return nothing
end

# A state's history on the rows of a host buffer, read transposed.
const _HostRows = Transpose{
    <:Any, <:SubArray{<:Any, 2, <:Array},
}
# Buffers at a traced eltype are traced arrays, which the loop carries and
# updates in place, rather than arrays of traced numbers.
function ComposableRecurrences._zeros(x, ::Type{T}, dims...) where {
        T <: TracedRNumber,
    }
    return Reactant.Ops.fill(zero(unwrapped_eltype(T)), dims)
end
function ComposableRecurrences._zeros(
        x::_CPUArray, ::Type{T}, dims...
    ) where {T <: TracedRNumber}
    return Reactant.Ops.fill(zero(unwrapped_eltype(T)), dims)
end
function ComposableRecurrences._zeros(
        x::_HostRows, ::Type{T}, dims...
    ) where {T <: TracedRNumber}
    return Reactant.Ops.fill(zero(unwrapped_eltype(T)), dims)
end
# A host array cannot hold traced numbers, so a record that a traced step
# writes is a traced array, zeroed, as the step writes each entry first.
function ComposableRecurrences._unset(
        x::_CPUArray, ::Type{T}, dims...
    ) where {T <: TracedRNumber}
    return ComposableRecurrences._zeros(x, T, dims...)
end
# The core `_buffer` fills a view of `similar`, which is not a traced array.
function ComposableRecurrences._buffer(
        h, ::Type{Tp}, D, T, S
    ) where {Tp <: TracedRNumber}
    return ComposableRecurrences._zeros(h, Tp, D + T, S)
end
function ComposableRecurrences._buffer(
        h::ComposableRecurrences._HostHistory, ::Type{Tp}, D, T, S
    ) where {Tp <: TracedRNumber}
    return ComposableRecurrences._zeros(h, Tp, D + T, S)
end

# A vector history loads into the traced buffer through a block of rows by
# one column: a copy into the column `H[rows, 1]` is not traced. A matrix
# history already loads as a block, `H[rows, :]`, so it keeps the core's
# method.
function ComposableRecurrences._load_history!(
        H::AnyTracedRArray, h::AbstractVector, D
    )
    m = length(h)
    n = min(m, D)
    H[(D - n + 1):D, 1:1] .= reshape(view(h, (m - n + 1):m), n, 1)
    return H
end

# A traced movement matrix's values are not known while tracing, so its
# columns are not checked.
ComposableRecurrences._check_columns(::AnyTracedRArray, leak) = nothing
# A traced share out of range gives NaN, as one that varies over time does.
function ComposableRecurrences._kernel_movement(
        K::AbstractMatrix, ε::AnyTracedRVector
    )
    ComposableRecurrences._check_origins(K, ε)
    moved = ε .* (vec(sum(K; dims = 1)) .- diag(K))
    ok = (ε .>= 0) .& (moved .<= 1 .+ ComposableRecurrences._share_tol.(moved))
    held = ComposableRecurrences._or_nan.(ok, ε)
    return ComposableRecurrences._movement(K, permutedims(held))
end

# A vector of traced masses is a link in a chain of delays, as a vector of
# real masses is.
function ComposableRecurrences._is_masses(
        ::Type{<:AbstractVector{<:TracedRNumber}}
    )
    return true
end

# A traced array's eltype is a traced number, which is not a `Real`, so the
# generic array method would reduce over its entries' types; the eltype
# is the answer, also for reshapes and views of traced arrays.
function ComposableRecurrences.param_eltype(x::AbstractArray{<:TracedRNumber})
    return eltype(x)
end
# A traced number is not a `Real` either, so the generic method would walk
# its fields; its type is the answer, as for a `Real`.
ComposableRecurrences.param_eltype(x::TracedRNumber) = typeof(x)

# A traced scalar parameter, heterogeneity exponent or softness is one
# value, as a `Real` is. Its value is not known while tracing, so the
# softness's range is not checked.
ComposableRecurrences._check_param(name, x::TracedRNumber) = x
ComposableRecurrences._check_exponent(α::TracedRNumber) = α
ComposableRecurrences._check_softness(::TracedRNumber) = nothing
# Read and made float as a `Real` parameter is, and a parameter when a field
# of a modifier written as a pure step.
ComposableRecurrences.param(x::TracedRNumber, k, t) = x
ComposableRecurrences._isparam_type(::Type{<:TracedRNumber}) = true
ComposableRecurrences._float_param(x::TracedRNumber) = float(x)
# A traced number first is a pool's population, as a `Real` is.
@inline function ComposableRecurrences.Depletion(N::TracedRNumber, pieces...)
    return ComposableRecurrences._depletion(
        ComposableRecurrences._population(N), pieces, nothing
    )
end
@inline function Core.kwcall(
        kw::NamedTuple, ::Type{ComposableRecurrences.Depletion},
        N::TracedRNumber, pieces...
    )
    return ComposableRecurrences._depletion(
        ComposableRecurrences._population(N), pieces,
        ComposableRecurrences._pools_keyword(kw)
    )
end

# Traced `reverse` also reverses its argument in place, so a second call
# with the same kernel (as when resuming from a returned state) would read
# it backwards; reversing a copy leaves the caller's kernel intact.
function ComposableRecurrences._oldest_first(g::AnyTracedRVector)
    return reverse(copy(g))
end
function ComposableRecurrences._oldest_first(g::PerStratum{<:AnyTracedRMatrix})
    return PerStratum(reverse(copy(g.x); dims = 2))
end

# The kernel window `H[t:(t + L - 1), a]` as one slice, whose start may be
# the traced step, and its product with the kernel as one broadcast and
# sum rather than `L` scalar reads.
function _window(H, t, L, a)
    return vec(Reactant.Ops.dynamic_slice(H, [t, a], [L, 1]))
end
function ComposableRecurrences._kdot(
        g::AbstractVector, H::AnyTracedRArray, t, τ, L, a
    )
    return sum(g .* _window(H, t, L, a))
end

# A `Recent` window `Σ_l w_l H[i - l, j]` as one slice of the rows before
# `i`, oldest first, against the weights reversed.
function ComposableRecurrences._recent_window(w, H::AnyTracedRArray, i, j)
    W = length(w)
    return sum(reverse(copy(w)) .* _window(H, i - W, W, j))
end

# Column `τ` of a lags × time kernel at the traced step, read as one
# slice; a kernel that is not traced is a constant of the program.
function ComposableRecurrences._wcolumn(
        g::TimeVarying{<:Any, <:AbstractMatrix}, a, τ::TracedRNumber
    )
    x = _traced(g.x)
    return vec(Reactant.Ops.dynamic_slice(x, [1, τ], [size(x, 1), 1]))
end
_traced(x::AnyTracedRArray) = materialize_traced_array(x)
_traced(x::AbstractArray) = Reactant.Ops.constant(collect(x))

# At a traced step every lag of a `Primary()` or ragged kernel runs, as the
# lags cannot depend on the step. A `Primary()` lag before time 1 reads the
# first column, where it meets a zero in the buffer: a seed sits at times
# from 1 and the buffer is zero before it.
ComposableRecurrences._lags(g::TimeVarying{Primary}, τ::TracedRNumber, L) = 1:L
function ComposableRecurrences._lags(
        g::TimeVarying{Secondary, <:_Ragged}, τ::TracedRNumber, L
    )
    return 1:L
end
function ComposableRecurrences._column(
        ::TimeVarying{Primary}, τ::TracedRNumber, i
    )
    return max(τ - i, 1)
end

# The same for a `Lags` kernel: each of its lags runs at a traced step.
function ComposableRecurrences._reads_lag(
        ::TimeVarying{Primary}, τ::TracedRNumber, l
    )
    return true
end
function ComposableRecurrences._lag_column(
        ::TimeVarying{Primary}, τ::TracedRNumber, l
    )
    return max(τ - l, 1)
end

# A ragged column's weight at a traced step: zero past the column's end,
# read from a valid index either way.
function ComposableRecurrences._weight(
        g::TimeVarying{<:Any, <:_Ragged}, a, b, i, τ::TracedRNumber
    )
    o, v = g.x.offsets, g.x.values
    lo = o[τ]
    w = v[min(lo + i, length(v))]
    return ifelse(i <= o[τ + 1] - lo, w, zero(w))
end
function ComposableRecurrences._kdot(
        g::TimeVarying{Secondary, <:_Ragged}, H::AnyTracedRArray, t,
        τ::TracedRNumber, L, a
    )
    acc = zero(eltype(H))
    for i in 1:L
        acc += _weight(g, a, a, i, τ) * H[t + L - i, a]
    end
    return acc
end

# Traced values between change points stack by concatenation, which the
# compiled program holds as one array.
function ComposableRecurrences._stack(::Type, get, ps, sz, ::AnyTracedRArray)
    cols = map(ps) do p
        w = vec(get(p))
        n = prod(sz) - length(w)
        n == 0 ? w : vcat(
                w, Reactant.Ops.fill(zero(unwrapped_eltype(eltype(w))), (n,))
            )
    end
    return reshape(reduce(hcat, cols), sz..., length(ps))
end

# Traced numbers between change points stack into one traced vector.
function ComposableRecurrences._stack_values(::Type{<:TracedRNumber}, get, ps)
    return Reactant.aos_to_soa([float(get(p)) for p in ps])
end

# A coefficient given by change points at a traced time: its segment is the
# count of the starts at or before that time, a traced number, by which the
# dense values are read.
function ComposableRecurrences._segment_of(
        s::AbstractVector{Int}, t::TracedRNumber
    )
    j = zero(t) + 1
    for i in 2:length(s)
        j += ifelse(s[i] <= t, 1, 0)
    end
    return j
end
function ComposableRecurrences._segment(
        g::_OldestFirstPiecewise, t::TracedRNumber
    )
    return ComposableRecurrences._segment_of(g.starts, t)
end

# A kernel weight from change points at a traced time, read at its linear
# index in the values: an index pair whose last entry is traced does not
# read the entry asked for.
function ComposableRecurrences._weight(
        g::TimeVarying{<:Any, <:_Piecewise}, a, b, i, τ::TracedRNumber
    )
    A = _array(g)
    n = prod(size(A)[1:(end - 1)])
    j = ComposableRecurrences._segment_of(g.x.starts, τ)
    return vec(_traced(A))[_lead_index(g.x.x, a, i) + (j - 1) * n]
end
_lead_index(::AbstractMatrix, a, i) = i
_lead_index(x::PerStratum, a, i) = a + (i - 1) * size(x.x, 1)

# A per-stratum parameter at a traced time, read at its linear index for the
# same reason: inside the traced loop `x[k, t]` reads stratum 1 for every
# `k`. Values given by change points reach here with their segment as `t`.
function ComposableRecurrences.param(
        x::TimeVarying{<:Any, <:PerStratum}, k, t::TracedRNumber
    )
    A = x.x.x
    return vec(_traced(A))[k + (t - 1) * size(A, 1)]
end

# A recurrence kernel from change points at a traced step: each lag's weight
# is chosen from the segment of the time it reads, `τ` or with `Primary()`
# the value's own time, with `ifelse` over the segments, so every lag runs.
# A `Primary()` lag before time 1 reads the first segment, where it meets a
# zero in the buffer.
function ComposableRecurrences._kdot(
        g::_OldestFirstPiecewise{
            Secondary,
        }, H::AnyTracedRArray, t, τ::TracedRNumber, L, a
    )
    return _traced_kdot(g, H, t, L, a, u -> τ)
end
function ComposableRecurrences._kdot(
        g::_OldestFirstPiecewise{
            Primary,
        }, H::AnyTracedRArray, t, τ::TracedRNumber, L, a
    )
    return _traced_kdot(g, H, t, L, a, u -> τ - L - 1 + u)
end
function _traced_kdot(g, H, t, L, a, time)
    acc = zero(eltype(H))
    for u in 1:L
        acc += _traced_weight(g, a, u, time(u)) * H[t + u - 1, a]
    end
    return acc
end
function _traced_weight(g, a, u, σ)
    w = _seg_weights(g, a, 1)[u]
    for j in 2:length(g.starts)
        w = ifelse(g.starts[j] <= σ, _seg_weights(g, a, j)[u], w)
    end
    return w
end

# A traced time is a step of the traced loop, which reads `Recent` only at
# its own buffer row: the buffer depth covers the window, so the read needs
# no check, and with a coupling the loop has filled that row's windows just
# before the strata read them.
function ComposableRecurrences._recent_row(b::_BoundRecent, k, t::TracedRNumber)
    return t + b.o
end
ComposableRecurrences._cached(b::_BoundRecent, i::TracedRNumber) = true
ComposableRecurrences._cache_row!(b::_BoundRecent, i::TracedRNumber) = nothing
# The fill itself runs at every traced step: a traced row is never known to
# be the one filled before, so it cannot be skipped as cached.
function ComposableRecurrences._refresh_one!(b::_BoundRecent, i::TracedRNumber)
    return ComposableRecurrences._fill_windows!(b, i)
end

# A trace records a step's column at the traced step as one slice: the
# linear `copyto!` the core uses takes no traced offset.
function ComposableRecurrences._copy_column!(
        R::AnyTracedRMatrix, x, t::TracedRNumber
    )
    R[:, t] = x
    return nothing
end
# A whole-step trace fills a fresh column, then records it at the traced
# step: a view of the column at a traced step is not traced.
function ComposableRecurrences._trace_column!(
        R, m, v, s, τ, t::TracedRNumber, coupling = nothing
    )
    CR = ComposableRecurrences
    col = CR._zeros(R.out, eltype(R.out), size(R.out, 1))
    CR._trace!(col, m, R.v, R.s, v, s, τ, coupling)
    CR._copy_column!(R.out, col, t)
    return nothing
end

# Traced weights or a traced coupling stand for real numbers, and a traced
# number scales a `Recent` or a `Derived` as a real one does.
ComposableRecurrences._real_entries(::AbstractArray{<:TracedRNumber}) = true
# A traced scalar input is one value for every stratum and time, as a real
# one is.
ComposableRecurrences._at(x::TracedRNumber, k, t) = x
for op in (:+, :-, :*, :/, :^),
        P in (:(ComposableRecurrences.Recent), :(ComposableRecurrences.Derived))
    @eval begin
        function Base.$op(a::$P, b::TracedRNumber)
            return ComposableRecurrences.Derived($op, a, b)
        end
        function Base.$op(a::TracedRNumber, b::$P)
            return ComposableRecurrences.Derived($op, a, b)
        end
    end
end

# The soft minimum of `Truncate(κ)` with a traced value picks its arms
# with `ifelse`, as a traced `Bool` has no branch. The arm not taken sees
# the ratio 1, so it makes no NaN that a derivative would carry: both ends
# of the ratio are replaced, as a zero numerator still gives a NaN
# softness gradient once compiled.
const _MaybeTraced = Union{Real, TracedRNumber}
function ComposableRecurrences._soft_min(
        κ::_MaybeTraced, a::TracedRNumber, b::_MaybeTraced
    )
    return _traced_soft_min(κ, a, b)
end
function ComposableRecurrences._soft_min(
        κ::_MaybeTraced, a::Real, b::TracedRNumber
    )
    return _traced_soft_min(κ, a, b)
end
function _traced_soft_min(κ, a, b)
    a, b, κ = promote(a, b, κ)
    takes_a = ComposableRecurrences._takes_first(a, b)
    lo, hi = ifelse(takes_a, a, b), ifelse(takes_a, b, a)
    smooth = (lo > 0) & !isinf(hi)
    r = ifelse(smooth, lo, one(lo)) / ifelse(smooth, hi, one(hi))
    return ifelse(smooth, lo * (1 + r^inv(κ))^(-κ), lo)
end

# The solves of `growth` on traced values. Their loops stop on a traced
# condition, so each is one traced loop; the root is marked as carrying no
# derivative, so reverse mode differentiates only the Newton step after it.
const _TracedValue = Union{TracedRNumber, AnyTracedRArray}
ComposableRecurrences._fixed(x::_TracedValue) = Reactant.ignore_derivatives(x)
function ComposableRecurrences._iterate_until(
        step::F, done::D, x::Tuple{_TracedValue, Vararg}, n::Integer,
        args::Vararg{Any, N}
    ) where {F, D, N}
    x = step(x, args...)
    found = done(x, args...)
    # The loop carries `x`, `found`, the count and the traced values in
    # `args`. The integers in `args`, such as the number of lags, stay
    # constants, so the count is traced by hand.
    i = Reactant.promote_to(TracedRNumber{Int}, 1)
    @trace track_numbers = false while !found & (i < n)
        x = step(x, args...)
        found = done(x, args...)
        i += 1
    end
    return x, found
end
# The Newton step on a traced value chooses with `ifelse`, as a traced
# comparison cannot leave the function early. The arm not taken sees one,
# so its logarithm is defined.
function ComposableRecurrences._newton_step(m::TracedRNumber, d::Number)
    CR = ComposableRecurrences
    ok = CR._solvable(m)
    Δ = CR._log_step(ifelse(ok, m, one(m)), d)
    return ifelse(ok, Δ, oftype(Δ, NaN))
end
# A traced matrix's values are not known while tracing, so it is inverted
# as it is: one that is not finite gives values that are not finite.
ComposableRecurrences._inverse(J::AnyTracedRMatrix, u, Dv) = inv(J)
ComposableRecurrences._nearly_tied(::AnyTracedRMatrix) = false
ComposableRecurrences._inverse_or_zero(J::AnyTracedRMatrix) = inv(J)
# The solves read single entries of traced arrays.
function ComposableRecurrences._growth(
        ::Type{T}, lin, gain, at
    ) where {T <: TracedRNumber}
    return @allowscalar ComposableRecurrences._growth_solve(lin, gain, at)
end
function ComposableRecurrences._growth_gain_at(
        ::Type{T}, mixes, stratified, lin, rate, at
    ) where {T <: TracedRNumber}
    return @allowscalar ComposableRecurrences._growth_gain(
        mixes, stratified, lin, rate, at
    )
end

# The step and convolution loops read and write one entry at a time, so a
# traced run allows scalar indexing. The traced executor runs it: the
# threads and devices of the other executors are the compiled program's
# own concern.
function ComposableRecurrences._run(
        ::Type{Tp}, r, gain, add, h, s0, τ0, L, D, S, T, cache::Val;
        kwargs...
    ) where {Tp <: TracedRNumber}
    ex = _kernels_only(r) ? Traced(; min_strata = 1, kernels_only = true) :
        Traced()
    return @allowscalar ComposableRecurrences._run(
        Tp, ex, r, gain, add, h, s0, τ0, L, D, S, T, cache; kwargs...
    )
end

# Under Reactant's AD, a recurrence with a kernel per stratum and a
# `Depletion` among its modifiers gets a wrong gradient, or one that does
# not compile, when its strata loops are written out one block a stratum;
# run as kernels, they give the right one. Such a call runs every
# strata loop as a kernel, and a loop that cannot run as one throws rather
# than give a wrong gradient. The primal call is right either way, so it
# keeps the usual executor.
function _kernels_only(r)
    return Reactant.Enzyme.within_autodiff() && _per_stratum_depletion(r)
end
_per_stratum_depletion(r) = false
function _per_stratum_depletion(r::Recurrence)
    return r.kernel isa PerStratum && _any_depletion(r.modifiers)
end
_any_depletion(::Tuple{}) = false
function _any_depletion(ms::Tuple)
    return first(ms) isa Depletion || _any_depletion(Base.tail(ms))
end
@noinline function _written_out_gradient(backend)
    why = backend === nothing ?
        "load `KernelAbstractions` and `CUDA` with " *
        "`using KernelAbstractions, CUDA`, so its strata loops run as kernels" :
        "this loop could not run as a kernel"
    throw(
        ArgumentError(
            "Reactant's AD gives a wrong gradient for a Recurrence with a " *
                "kernel per stratum (PerStratum) and a Depletion modifier " *
                "when its strata loops are written out: $why. A kernel " *
                "shared by the strata, or a gradient taken outside " *
                "Reactant, does not need them"
        )
    )
end

# A traced loop with no fixed number of passes has no reverse pass, so a step
# that solves for its own output takes a fixed number.
ComposableRecurrences._solve_passes(::Type{<:TracedRNumber}) = 30, true
ComposableRecurrences._newton_passes(::Type{<:TracedRNumber}) = 12, true
ComposableRecurrences._in_memory(::AnyTracedRVector) = false
# Dual numbers hold no traced numbers, so the slope is that of the line from
# zero to the value. The last change is too small to move the state.
@inline function ComposableRecurrences._sloped_stages(
        ms, x::TracedRNumber, s::Tuple, t, k
    )
    y, s′ = ComposableRecurrences._stratum_stages(ms, x, s, t, k)
    none = x == 0
    slope = ifelse(none, zero(x), y / ifelse(none, one(x), x))
    return (y, slope), map(z -> (z, zero(z)), s′)
end
function ComposableRecurrences._if_small(Δ::TracedRNumber, y)
    return ComposableRecurrences._small_or_nan(Δ, y)
end

function ComposableRecurrences._conv_buffers(
        ::Type{Tp}, kernel, x, history, m, S, start, stop
    ) where {Tp <: TracedRNumber}
    return @allowscalar ComposableRecurrences._conv_buffers(
        Tp, Traced(), kernel, x, history, m, S, start, stop
    )
end

# A traced convolution is a loop over output times, each step one kernel
# over the strata whose outputs are one sum over the `D` lags. The input
# buffer gains `D - 1` zero rows on top, so every lag of every output reads
# inside it, as reverse mode needs a fixed trip count: a lag before the
# first input reads a zero, as it would outside the buffer.
function ComposableRecurrences._convolve!(ex::Traced, Y, c, X, m, start)
    D = _nlags(c)
    z = zero(unwrapped_eltype(eltype(X)))
    Xp = vcat(Reactant.Ops.fill(z, (D - 1, size(X, 2))), X)
    _steps!(_conv_step!, ex, size(Y, 1), ex, Y, c, Xp, m + D - 1, start, D)
    return Y
end

# The nested sums of a `Moving` kernel, as whole-array products lag by lag:
# over all the times of a convolution, below rows of zeros as above, and at
# one step of a recurrence.
function ComposableRecurrences._convolve!(ex::Traced, Y, k::Moving, X, m, start)
    L = _nlags(k)
    T, S = size(Y)
    z = zero(unwrapped_eltype(eltype(X)))
    Xp = vcat(Reactant.Ops.fill(z, (L - 1, S)), X)
    Z = zero(Y)
    for l in L:-1:1
        o = m + start - 1 + L - l
        l == L || (Z = Z * transpose(k.moves))
        Z = Z .+ transpose(_weights_at(k.weights, l)) .* Xp[(o + 1):(o + T), :]
    end
    Y .= Z
    return Y
end
function ComposableRecurrences._kernel_pressure!(
        ex, p, g::_MovingStep{<:Moving, <:AnyTracedRArray}, H, t, τ, L
    )
    z = zero(p)
    for l in L:-1:1
        z = g.k.moves * (z .+ _weights_at(g.k.weights, l) .* H[t + L - l, :])
    end
    p .= z
    return p
end
_weights_at(w::AbstractVector, l) = w[l:l]
_weights_at(w::PerStratum, l) = w.x[:, l]

# A computed kernel is filled as a dense `Primary()` kernel, as on any
# executor without its own loops; this method settles which of this
# executor's method and the computed kernel's a traced call takes.
function ComposableRecurrences._convolve!(
        ex::Traced, Y, c::_ComputedKernel, X, m, start
    )
    return ComposableRecurrences._convolve_dense!(ex, Y, c, X, m, start)
end

# A traced number is a coefficient of a computed kernel, as a `Real` is.
ComposableRecurrences._check_coefficient(::TracedRNumber) = nothing

# Arithmetic between a traced number or vector and a `Derived` or a
# `Survival` lowers to `Derived`, as the package's operands do; a
# `PerStratum` or `TimeVarying` is an operand whatever it holds.
const _TracedOperand = Union{TracedRNumber, AnyTracedRVector}
for op in (:+, :-, :*, :/, :^)
    @eval begin
        function Base.$op(
                a::_TracedOperand,
                b::Union{
                    ComposableRecurrences.Derived,
                    ComposableRecurrences.Survival,
                }
            )
            return ComposableRecurrences.Derived($op, a, b)
        end
        function Base.$op(
                a::Union{
                    ComposableRecurrences.Derived,
                    ComposableRecurrences.Survival,
                },
                b::_TracedOperand
            )
            return ComposableRecurrences.Derived($op, a, b)
        end
    end
end

# A survival's scratch buffers at a traced eltype are traced arrays, as
# `zeros` gives, not Julia arrays of traced numbers.
function ComposableRecurrences._alloc(
        ::Type{Tp}, dims::Vararg{Int, N}
    ) where {Tp <: TracedRNumber, N}
    return zeros(Tp, dims...)
end

# A step of independent strata with no modifiers, and no records or trace,
# runs on every stratum at once: one slice of the `L × S` window, one
# product with the kernel summed over the lags, and one write of the
# buffer row. The program then holds one step whatever the number of
# strata, as it holds one whatever the number of steps.
function ComposableRecurrences._series_step!(
        t, ks::AbstractUnitRange, H::AnyTracedRArray, pr::Nothing, gain, add,
        coupling::_PointwiseCoupling, kernel::Union{AbstractVector, PerStratum},
        p, q, ms::Tuple{}, states::Tuple{}, rec::Nothing, τ0, L, D
    )
    τ = τ0 + t - 1
    pk = _strata_kdot(kernel, H, t + D - L, L, ks)
    H[D + t, ks] = _strata_at(gain, τ, ks) .* _coefs(coupling, ks) .* pk .+
        _strata_at(add, τ, ks)
    return nothing
end

# The same step from a block that would otherwise run as one kernel: the
# array operations above run faster.
function ComposableRecurrences._series_step!(
        t, ks::_KernelStrata, H::AnyTracedRArray, pr::Nothing, gain, add,
        coupling::_PointwiseCoupling, kernel::Union{AbstractVector, PerStratum},
        p, q, ms::Tuple{}, states::Tuple{}, rec::Nothing, τ0, L, D
    )
    return ComposableRecurrences._series_step!(
        t, 1:length(ks), H, pr, gain, add, coupling, kernel, p, q, ms, states,
        rec, τ0, L, D
    )
end

# The kernel convolutions of strata `ks` over the window from row `t`.
function _strata_kdot(g, H, t, L, ks)
    L == 0 && return Reactant.Ops.fill(
        zero(unwrapped_eltype(eltype(H))), (length(ks),)
    )
    W = Reactant.Ops.dynamic_slice(H, [t, first(ks)], [L, length(ks)])
    return vec(sum(_lag_weights(g, ks) .* W; dims = 1))
end
_lag_weights(g::AbstractVector, ks) = _traced(g)
_lag_weights(g::PerStratum, ks) = permutedims(_traced(g.x)[ks, :])

# A parameter of the step at time `τ` for strata `ks`, as `_at` reads it
# for one stratum.
_strata_at(x::Number, τ, ks) = x
_strata_at(::Nothing, τ, ks) = false
_strata_at(x::AbstractVector, τ, ks) = _traced(x)[τ]
function _strata_at(x::AbstractMatrix, τ, ks)
    return vec(
        Reactant.Ops.dynamic_slice(_traced(x), [first(ks), τ], [length(ks), 1])
    )
end
# A parameter gain or add read for the strata `ks` at step `τ`.
const _ParamInput = Union{
    PerStratum, TimeVarying, ComposableRecurrences.Derived,
    ComposableRecurrences.Gather,
}
_strata_at(x::_ParamInput, τ, ks) = _rows_at(x, τ, ks)
# The same at any rows, as a `Gather` reads its source.
_rows_at(x::Number, τ, rows) = x
_rows_at(x::AbstractVector, τ, rows) = _traced(x)[τ]
_rows_at(x::AbstractMatrix, τ, rows::AbstractUnitRange) = _strata_at(x, τ, rows)
function _rows_at(x::AbstractMatrix, τ, rows)
    n = size(x, 1)
    return vec(Reactant.Ops.dynamic_slice(_traced(x), [1, τ], [n, 1]))[rows]
end
_rows_at(x::PerStratum, τ, rows) = _traced(x.x)[rows]
_rows_at(x::TimeVarying{<:Any, <:AbstractVector}, τ, rows) = _rows_at(
    x.x, τ, rows
)
_rows_at(x::TimeVarying{<:Any, <:PerStratum}, τ, rows) = _rows_at(
    x.x.x, τ, rows
)
# Values given by change points are read at the segment of the step.
function _rows_at(x::TimeVarying{<:Any, <:_Piecewise}, τ, rows)
    CR = ComposableRecurrences
    return _rows_at(CR._values(x), CR._segment(x.x, τ), rows)
end
function _rows_at(x::ComposableRecurrences.Derived, τ, rows)
    return x.f.(map(a -> _rows_at(a, τ, rows), x.args)...)
end
_rows_at(x::ComposableRecurrences.Gather, τ, rows) = _rows_at(
    x.p, τ, x.rows[rows]
)
_coefs(C::UniformScaling, ks) = C.λ
_coefs(C::Diagonal, ks) = _traced(C.diag)[ks]


# Output `j` of every stratum, as one kernel over the strata when the
# weights are fixed. A time-varying kernel's weights are looked up in loops
# with no fixed trip count once raised, which have no reverse pass, so its
# strata are written out.
function _conv_step!(j, ex, Y, c, X, m, start, D)
    ComposableRecurrences.each!(
        _conv_output!, ex, size(Y, 2), 0, j, Y, c, X, m, start, D
    )
    return nothing
end
function _conv_step!(j, ex, Y, c::TimeVarying, X, m, start, D)
    for k in axes(Y, 2)
        _conv_output!(k, j, Y, c, X, m, start, D)
    end
    return nothing
end
function _conv_output!(k, j, Y, c, X, m, start, D)
    t = start + j - 1
    acc = zero(eltype(Y))
    for d in 0:(D - 1)
        acc += _conv_weight(c, k, d, t) * X[m + t - d, k]
    end
    Y[j, k] = acc
    return nothing
end

# The weight on lag `d` of output time `t`. A `Primary()` kernel reads the
# column of the input's own time `t - d`; one before time 1 has no column,
# so it reads the first, which meets a zero input.
_conv_weight(c, k, d, t) = _lagweight(c, k, d, t)
function _conv_weight(c::TimeVarying{Primary}, k, d, t)
    return _weight(c, k, k, d + 1, max(t - d, 1))
end

# A dense coupling over at least `TRACED_MIN_STRATA` strata mixes a traced
# step's pressures as one broadcast and sum, rather than one multiply-add
# per pair of strata written out. Its gradient runs as fast as a matrix
# product's or faster; the product's took about 15% longer at 256 strata
# on the CPU.
function ComposableRecurrences._mix!(q::AnyTracedRVector, C, p)
    length(q) < Traced().min_strata && return invoke(
        ComposableRecurrences._mix!, Tuple{Any, Any, Any}, q, C, p
    )
    q .= vec(sum(_traced(C) .* reshape(p, 1, :); dims = 2))
    return nothing
end

# == Traced input loading, contributions, transpose, windows, pressure, etc. ==

function ComposableRecurrences._load_input!(
        X::AnyTracedRArray, x::AbstractVector, m, stop, lo = 1
    )
    f = max(lo, 1)
    stop = min(stop, ComposableRecurrences._extent(x))
    n = stop - f + 1
    n > 0 && (X[(m + f):(m + stop), 1:1] .= reshape(view(x, f:stop), n, 1))
    return X
end
function ComposableRecurrences._load_input!(
        X::AnyTracedRArray, x::AbstractMatrix, m, stop, lo = 1
    )
    f = max(lo, 1)
    stop = min(stop, ComposableRecurrences._extent(x))
    n = stop - f + 1
    n > 0 && (X[(m + f):(m + stop), :] .= transpose(view(x, :, f:stop)))
    return X
end

function ComposableRecurrences._table_inputs(K::AnyTracedRMatrix)
    return Reactant.Ops.fill(true, (size(K, 2),))
end
function ComposableRecurrences._table_inputs(K::AnyTracedRArray{<:Any, 3})
    return Reactant.Ops.fill(true, (size(K, 1), size(K, 3)))
end

function ComposableRecurrences._contributions_buffers(
        ::Type{Tp}, kernel, x, gain, history, m, S, start, stop, ix
    ) where {Tp <: TracedRNumber}
    return @allowscalar ComposableRecurrences._contributions_buffers(
        Tp, Traced(), kernel, x, gain, history, m, S, start, stop, ix
    )
end

function ComposableRecurrences._contribute!(
        ex::Traced, C, kernel, X, gain, m, start, T, ::Secondary
    )
    L = _nlags(kernel)
    (T <= 0 || L <= 0 || size(X, 2) <= 0) && return C
    z = zero(unwrapped_eltype(eltype(X)))
    Xp = vcat(Reactant.Ops.fill(z, (L - 1, size(X, 2))), X)
    _steps!(
        _contrib_sec_step!, ex, T, C, kernel, Xp, gain, m + L - 1, start, L
    )
    return C
end

function _contrib_sec_step!(
        j, C::AbstractMatrix, kernel, Xp, gain, mp, start, L
    )
    CR = ComposableRecurrences
    t = start + j - 1
    g = CR._at(gain, 1, t)
    vals = [
        g * _conv_weight(kernel, 1, d, t) * Xp[mp + t - d, 1] for d in 0:(L - 1)
    ]
    C[:, j] = Reactant.aos_to_soa(vals)
    return nothing
end
function _contrib_sec_step!(
        j, C::AbstractArray{<:Any, 3}, kernel, Xp, gain, mp, start, L
    )
    CR = ComposableRecurrences
    t = start + j - 1
    S = size(C, 1)
    vals = [
        CR._at(gain, k, t) * _conv_weight(kernel, k, d, t) * Xp[mp + t - d, k]
            for k in 1:S, d in 0:(L - 1)
    ]
    C[:, :, j] = reshape(Reactant.aos_to_soa(vec(vals)), S, L)
    return nothing
end

function ComposableRecurrences._contribute!(
        ex::Traced, C, kernel, X, gain, m, start, T, ::Primary
    )
    L = _nlags(kernel)
    n = size(C, ndims(C))
    (n <= 0 || L <= 0 || size(X, 2) <= 0) && return C
    stop = start + T - 1
    _steps!(
        _contrib_pri_step!, ex, n, C, kernel, X, gain, m, start, stop, L
    )
    return C
end

function _contrib_pri_step!(
        col, C::AbstractMatrix, kernel, X, gain, m, start, stop, L
    )
    CR = ComposableRecurrences
    s = start + col - 1
    xs = X[m + s, 1]
    vals = Vector{eltype(C)}(undef, L)
    for d in 0:(L - 1)
        t = s + d
        ts = min(t, stop)
        v = CR._at(gain, 1, ts) * _conv_weight(kernel, 1, d, ts) * xs
        vals[d + 1] = ifelse(t <= stop, v, zero(v))
    end
    C[:, col] = Reactant.aos_to_soa(vals)
    return nothing
end
function _contrib_pri_step!(
        col, C::AbstractArray{<:Any, 3}, kernel, X, gain, m, start, stop, L
    )
    CR = ComposableRecurrences
    s = start + col - 1
    S = size(C, 1)
    vals = [
        begin
            t = s + d
            ts = min(t, stop)
            v = CR._at(gain, k, ts) * _conv_weight(kernel, k, d, ts) *
                X[m + s, k]
            ifelse(t <= stop, v, zero(v))
        end
            for k in 1:S, d in 0:(L - 1)
    ]
    C[:, :, col] = reshape(Reactant.aos_to_soa(vec(vals)), S, L)
    return nothing
end

# == Computed kernel fill & kernel_weights on traced coefficients ==

function ComposableRecurrences._host_fill_kernel(
        ::Type{Tp}, x, ns, L, n, o, last, keep
    ) where {Tp <: TracedRNumber}
    return _traced_fill_kernel(Tp, x, ns, L, n, o, last), nothing
end
function _traced_fill_kernel(::Type{Tp}, x, ns, L, n, o, last) where {Tp}
    CR = ComposableRecurrences
    strat = CR._stratified(x)
    z = zero(unwrapped_eltype(Tp))
    K = strat ? Reactant.Ops.fill(z, (ns, L, n)) : Reactant.Ops.fill(z, (L, n))
    n <= 0 && return K
    @allowscalar _steps!(
        _traced_fill_cohort!, Traced(), n, K, x, Tp, ns, L, o, last
    )
    return K
end

function _traced_fill_cohort!(
        τ, K::AbstractMatrix, x, ::Type{Tp}, ns, L, o, last
    ) where {Tp}
    w = _traced_coef_vec(x, 1, τ, L, o, last, Tp)
    masked = [
        ifelse(τ + (i - 1 + o) <= last, w[i], zero(Tp)) for i in 1:L
    ]
    K[:, τ] = Reactant.aos_to_soa(masked)
    return nothing
end
function _traced_fill_cohort!(
        τ, K::AbstractArray{<:Any, 3}, x, ::Type{Tp}, ns, L, o, last
    ) where {Tp}
    ws = [_traced_coef_vec(x, k, τ, L, o, last, Tp) for k in 1:ns]
    vals = [
        ifelse(τ + (i - 1 + o) <= last, ws[k][i], zero(Tp))
            for k in 1:ns, i in 1:L
    ]
    K[:, :, τ] = reshape(Reactant.aos_to_soa(vec(vals)), ns, L)
    return nothing
end

function _traced_coef_vec(x::Number, k, τ, L, o, last, ::Type{Tp}) where {Tp}
    v = zero(Tp) + x
    return [v for _ in 1:L]
end
function _traced_coef_vec(
        x::AbstractVector, k, τ, L, o, last, ::Type{Tp}
    ) where {Tp}
    A = _traced(x)
    return [zero(Tp) + A[i] for i in 1:L]
end
function _traced_coef_vec(
        x::PerStratum{<:AbstractVector}, k, τ, L, o, last, ::Type{Tp}
    ) where {Tp}
    v = zero(Tp) + _traced(x.x)[k]
    return [v for _ in 1:L]
end
function _traced_coef_vec(
        x::PerStratum{<:AbstractMatrix}, k, τ, L, o, last, ::Type{Tp}
    ) where {Tp}
    A = _traced(x.x)
    S = size(A, 1)
    return [zero(Tp) + vec(A)[k + (i - 1) * S] for i in 1:L]
end
function _traced_coef_vec(
        x::TimeVarying{Primary, <:AbstractVector}, k, τ, L, o, last, ::Type{Tp}
    ) where {Tp}
    A = _traced(x.x)
    v = zero(Tp) + A[min(τ, length(A))]
    return [v for _ in 1:L]
end
function _traced_coef_vec(
        x::TimeVarying{Secondary, <:AbstractVector}, k, τ, L, o, last,
        ::Type{Tp}
    ) where {Tp}
    A = _traced(x.x)
    nA = length(A)
    return [zero(Tp) + A[min(τ + i - 1 + o, nA)] for i in 1:L]
end
function _traced_coef_vec(
        x::TimeVarying{Primary, <:PerStratum{<:AbstractMatrix}}, k, τ, L, o,
        last, ::Type{Tp}
    ) where {Tp}
    A = _traced(x.x.x)
    S, nT = size(A)
    v = zero(Tp) + vec(A)[k + (min(τ, nT) - 1) * S]
    return [v for _ in 1:L]
end
function _traced_coef_vec(
        x::TimeVarying{Secondary, <:PerStratum{<:AbstractMatrix}}, k, τ, L, o,
        last, ::Type{Tp}
    ) where {Tp}
    A = _traced(x.x.x)
    S, nT = size(A)
    return [
        zero(Tp) + vec(A)[k + (min(τ + i - 1 + o, nT) - 1) * S] for i in 1:L
    ]
end
function _traced_coef_vec(
        x::TimeVarying{Primary, <:AbstractMatrix}, k, τ, L, o, last, ::Type{Tp}
    ) where {Tp}
    A = _traced(x.x)
    nL, nT = size(A)
    col = min(τ, nT)
    return [zero(Tp) + vec(A)[i + (col - 1) * nL] for i in 1:L]
end
function _traced_coef_vec(
        x::TimeVarying{Primary, <:AbstractArray{<:Number, 3}}, k, τ, L, o,
        last, ::Type{Tp}
    ) where {Tp}
    A = _traced(x.x)
    S, nL, nT = size(A)
    col = min(τ, nT)
    base = (col - 1) * S * nL
    return [zero(Tp) + vec(A)[k + (i - 1) * S + base] for i in 1:L]
end
function _traced_coef_vec(
        x::ComposableRecurrences.Derived, k, τ, L, o, last, ::Type{Tp}
    ) where {Tp}
    vecs = map(a -> _traced_coef_vec(a, k, τ, L, o, last, Tp), x.args)
    return [zero(Tp) + x.f(map(v -> v[i], vecs)...) for i in 1:L]
end
function _traced_coef_vec(
        x::ComposableRecurrences.Survival, k, τ, L, o, last, ::Type{Tp}
    ) where {Tp}
    hs = _traced_coef_vec(x.hazard, k, τ, L, o, last, Tp)
    out = Vector{Tp}(undef, L)
    s = one(Tp)
    for i in 1:L
        l = i - 1 + o
        if l >= x.from
            s = s * (one(Tp) - ComposableRecurrences._in_unit(hs[i]))
        end
        out[i] = s
    end
    return out
end
function _traced_coef_vec(
        x::ComposableRecurrences.Increments, k, τ, L, o, last, ::Type{Tp}
    ) where {Tp}
    u = _traced_coef_vec(x.x, k, τ, L, o, last, Tp)
    return [i == 1 ? u[1] : u[i] - u[i - 1] for i in 1:L]
end
function _traced_coef_vec(
        x::ComposableRecurrences._HazardMass, k, τ, L, o, last, ::Type{Tp}
    ) where {Tp}
    s = ComposableRecurrences._survival_of(x)
    hs = _traced_coef_vec(s.hazard, k, τ, L, o, last, Tp)
    S = _traced_coef_vec(s, k, τ, L, o, last, Tp)
    # A comprehension, not `map`, which hands a traced program indices it
    # cannot compare.
    return [
        ComposableRecurrences._hazard_mass(
            x, i - 1 + o < s.from ? zero(Tp) :
                ComposableRecurrences._in_unit(hs[i]),
            i == 1 ? one(Tp) : S[i - 1], i
        ) for i in 1:L
    ]
end
function _traced_coef_vec(
        x::ComposableRecurrences.Normalised, k, τ, L, o, last, ::Type{Tp}
    ) where {Tp}
    u = _traced_coef_vec(x.x, k, τ, L, o, τ + L + o, Tp)
    tot = sum(u)
    fl = zero(Tp) + sqrt(floatmin(unwrapped_eltype(Tp)))
    denom = max(tot, fl)
    return [u[i] / denom for i in 1:L]
end

# == window_sums on traced arrays ==

function ComposableRecurrences._window_sums(
        op::ComposableRecurrences._WindowSums, (; lo, hi), x::AnyTracedRVector
    )
    CR = ComposableRecurrences
    n = length(hi)
    n == 0 && return CR._zeros(x, eltype(x), 0)
    parts = Vector{Any}(undef, n)
    for v in 1:n
        parts[v] = lo[v] < hi[v] ? sum(x[(lo[v] + 1):hi[v]]; dims = 1) :
            CR._zeros(x, eltype(x), 1)
    end
    return reduce(vcat, parts)
end
function ComposableRecurrences._window_sums(
        op::ComposableRecurrences._WindowSums, (; lo, hi), x::AnyTracedRMatrix
    )
    CR = ComposableRecurrences
    n = length(hi)
    if op.dims == 1
        S = size(x, 2)
        n == 0 && return CR._zeros(x, eltype(x), 0, S)
        parts = Vector{Any}(undef, n)
        for v in 1:n
            parts[v] = lo[v] < hi[v] ? sum(x[(lo[v] + 1):hi[v], :]; dims = 1) :
                CR._zeros(x, eltype(x), 1, S)
        end
        return reduce(vcat, parts)
    end
    S = size(x, 1)
    n == 0 && return CR._zeros(x, eltype(x), S, 0)
    parts = Vector{Any}(undef, n)
    for v in 1:n
        parts[v] = lo[v] < hi[v] ? sum(x[:, (lo[v] + 1):hi[v]]; dims = 2) :
            CR._zeros(x, eltype(x), S, 1)
    end
    return reduce(hcat, parts)
end

# == pressure on traced arrays ==

function ComposableRecurrences._load_outputs!(
        H::AnyTracedRArray, y::AbstractVector, D
    )
    n = length(y)
    n > 0 && (H[(D + 1):(D + n), 1:1] .= reshape(y, n, 1))
    return H
end
function ComposableRecurrences._load_outputs!(
        H::AnyTracedRArray, y::AbstractMatrix, D
    )
    T = size(y, 2)
    T > 0 && (H[(D + 1):(D + T), :] .= permutedims(y))
    return H
end

function ComposableRecurrences._pressure_run(
        ::Type{Tp}, r, y, h, τ0, L, D, S, T, keep::Val
    ) where {Tp <: TracedRNumber}
    CR = ComposableRecurrences
    return @allowscalar begin
        coupling = r.coupling
        kernel = CR._kept_kernel(keep, CR._run_kernel(Tp, r.kernel, h, S))
        H = CR._load_history!(CR._buffer(h, Tp, D, T, S), h, D)
        CR._load_outputs!(H, y, D)
        out = CR._zeros(h, Tp, S, T)
        P = keep isa Val{true} ? CR._zeros(h, Tp, S, T) : nothing
        p = CR._zeros(h, Tp, S)
        q = CR._zeros(h, Tp, S)
        for (ts, g, _) in CR._kernel_runs(kernel, τ0, T)
            CR._steps_in!(
                _traced_pressure_step!, Traced(), ts, T, out, P, coupling, g,
                p, q, H, τ0, L, D, S
            )
        end
        keep isa Val{true} ? (out, (; H, P, kernel, h, τ0, L, D, S, T)) :
            (out, nothing)
    end
end

function _traced_pressure_step!(
        t, out, P, coupling, g, p, q, H, τ0, L, D, S
    )
    CR = ComposableRecurrences
    τ = τ0 + t - 1
    CR._step_prepare!(Serial(), p, q, coupling, g, H, t, τ, L, D)
    pairs = [
        CR._step_pressure(coupling, g, p, q, H, t, τ, L, D, k) for k in 1:S
    ]
    out[:, t] = Reactant.aos_to_soa([last(pr) for pr in pairs])
    if P !== nothing
        P[:, t] = Reactant.aos_to_soa([first(pr) for pr in pairs])
    end
    return nothing
end
# Strata that do not mix, with a fixed kernel, take the step at once, as a
# recurrence's do. A stratum alone also needs this: Reactant crashes on a
# loop that joins the strata when there is one.
function _traced_pressure_step!(
        t, out, P, coupling::_PointwiseCoupling,
        g::Union{AbstractVector, PerStratum}, p, q, H, τ0, L, D, S
    )
    pk = _strata_kdot(g, H, t + D - L, L, 1:S)
    out[:, t] = _coefs(coupling, 1:S) .* pk
    P === nothing || (P[:, t] = pk)
    return nothing
end

# == Transposed convolution on traced arrays ==

function ComposableRecurrences._transpose_convolve!(
        ::Type{Tp}, Z, kernel, A, o, start, stop
    ) where {Tp <: TracedRNumber}
    return @allowscalar _traced_transpose_convolve!(
        Tp, Z, kernel, A, o, start, stop
    )
end

function _traced_transpose_convolve!(
        ::Type{Tp}, Z, kernel::_ComputedKernel, A, o, start,
        stop = size(Z, 1) - o
    ) where {Tp}
    CR = ComposableRecurrences
    last = start + size(A, 1) - 1
    K, _ = CR._fill_kernel(kernel, 0, stop, last, Val(false))
    return _traced_transpose_convolve!(
        Tp, Z, CR._dense_kernel(K), A, o, start, stop
    )
end

function _traced_transpose_convolve!(
        ::Type{Tp}, Z, kernel, A, o, start, stop = size(Z, 1) - o
    ) where {Tp}
    D = _nlags(kernel)
    S = size(Z, 2)
    n_out = stop - start + 1
    (n_out <= 0 || D <= 0 || S <= 0) && return Z
    z = zero(unwrapped_eltype(eltype(A)))
    pad = max(n_out + D - 1 - size(A, 1), 0)
    Ap = pad > 0 ? vcat(A, Reactant.Ops.fill(z, (pad, S))) : A
    max_col = _max_tv_col(kernel, max(start + size(A, 1) - 1, stop))
    _steps!(
        _traced_transpose_step!, Traced(), n_out, Z, kernel, Ap, o, start, D,
        max_col
    )
    return Z
end

# The transposed sums of a `Moving` kernel, as whole-array products lag by lag:
# each lag's values are moved back once for each step of that lag, and take the
# weights of the stratum they come back to.
function _traced_transpose_convolve!(
        ::Type{Tp}, Z, k::Moving, A, o, start, stop = size(Z, 1) - o
    ) where {Tp}
    L, S, n = _nlags(k), size(Z, 2), stop - start + 1
    (n <= 0 || L <= 0 || S <= 0) && return Z
    z = zero(unwrapped_eltype(eltype(A)))
    B = vcat(A, Reactant.Ops.fill(z, (max(n + L - 1 - size(A, 1), 0), S)))
    Y = transpose(_weights_at(k.weights, 1)) .* B[1:n, :]
    for l in 2:L
        B = B * k.moves
        Y = Y .+ transpose(_weights_at(k.weights, l)) .* B[l:(l + n - 1), :]
    end
    Z[(o + start):(o + stop), :] = Y
    return Z
end

_max_tv_col(kernel, fallback) = fallback
function _max_tv_col(kernel::TimeVarying{<:Any, <:_Ragged}, fallback)
    return ComposableRecurrences._ncols(kernel.x)
end
function _max_tv_col(kernel::TimeVarying{<:Any, <:_Piecewise}, fallback)
    return fallback
end
function _max_tv_col(kernel::TimeVarying, fallback)
    A = _array(kernel)
    return size(A, ndims(A))
end

function _traced_transpose_step!(
        j, Z, kernel, Ap, o, start, D, max_col
    )
    σ = start + j - 1
    S = size(Z, 2)
    vals = Vector{eltype(Z)}(undef, S)
    for k in 1:S
        acc = zero(eltype(Z))
        for d in 0:(D - 1)
            w = _transposed_lag_weight(kernel, k, d, σ, max_col)
            acc += w * Ap[j + d, k]
        end
        vals[k] = acc
    end
    Z[o + σ, :] = Reactant.aos_to_soa(vals)
    return nothing
end

function _transposed_lag_weight(kernel, k, d, σ, max_col)
    return _lagweight(kernel, k, d, min(σ + d, max_col))
end
function _transposed_lag_weight(
        kernel::TimeVarying{Primary}, k, d, σ, max_col
    )
    return _weight(kernel, k, k, d + 1, min(σ, max_col))
end

# == Trace(), State, delay_masses, and _Ragged on traced inputs ==

function ComposableRecurrences._host_trace_primal(
        ::Type{<:TracedRNumber}, w::ComposableRecurrences._WithTrace,
        gain, add, h, s0, τ0, stop
    )
    return first(
        ComposableRecurrences._run_forward(w, gain, add, h, s0, τ0, stop)
    )
end

function ComposableRecurrences._trace_of(
        keep::Bool, m, R, rest, final, H::AnyTracedRArray, D, S, T, τ0,
        coupling = nothing
    )
    CR = ComposableRecurrences
    return @allowscalar begin
        out = CR._zeros(H, eltype(H), keep ? CR.ntrace(m, S) : 0, keep ? T : 0)
        if keep && !CR.isstateless(m)
            for t in 1:(T - 1)
                CR._trace_at!(
                    out, m, R, rest, CR._states_at(R.S, t + 1), H, D, t, τ0,
                    coupling
                )
            end
            CR._trace_at!(out, m, R, rest, final, H, D, T, τ0, coupling)
        end
        out
    end
end

function Base.vec(state::ComposableRecurrences.State{<:AnyTracedRArray})
    CR = ComposableRecurrences
    return vcat(vec(CR._stratum_major(state.history)), state.states...)
end
function ComposableRecurrences._unflatten_history(
        h::ComposableRecurrences._HostHistory, x::AnyTracedRVector, n
    )
    h isa AbstractVector && return x[1:n], false
    S, D = size(h)
    return permutedims(reshape(x[1:n], D, S)), false
end
function ComposableRecurrences._part(
        ::ComposableRecurrences._CPUArray, x::AnyTracedRVector, o, n
    )
    return x[(o + 1):(o + n)]
end

function ComposableRecurrences._cut(a::AnyTracedRVector, lags)
    n = length(a)
    lags <= n && return a[1:lags]
    z = zero(unwrapped_eltype(eltype(a)))
    return vcat(a, Reactant.Ops.fill(z, (lags - n,)))
end

function _traced_convolve_masses(a, b, lags)
    return @allowscalar begin
        Tp = promote_type(eltype(a), eltype(b))
        na, nb = length(a), length(b)
        i0, j0 = firstindex(a), firstindex(b)
        vals = Vector{Tp}(undef, lags)
        for l in 0:(lags - 1)
            s = zero(Tp)
            for m in max(0, l - nb + 1):min(l, na - 1)
                s += (zero(Tp) + a[i0 + m]) * (zero(Tp) + b[j0 + l - m])
            end
            vals[l + 1] = s
        end
        Reactant.aos_to_soa(vals)
    end
end
function ComposableRecurrences._convolve_masses(
        a::AnyTracedRVector, b::AbstractVector, lags
    )
    return _traced_convolve_masses(a, b, lags)
end
function ComposableRecurrences._convolve_masses(
        a::AbstractVector, b::AnyTracedRVector, lags
    )
    return _traced_convolve_masses(a, b, lags)
end
function ComposableRecurrences._convolve_masses(
        a::AnyTracedRVector, b::AnyTracedRVector, lags
    )
    return _traced_convolve_masses(a, b, lags)
end

function ComposableRecurrences._Ragged(
        ks::AbstractVector{<:AbstractVector{<:TracedRNumber}}
    )
    Base.require_one_based_indexing(ks)
    offsets = Vector{Int}(undef, length(ks) + 1)
    offsets[1] = 0
    parts = AbstractVector[]
    for (τ, k) in enumerate(ks)
        offsets[τ + 1] = offsets[τ] + length(k)
        isempty(k) || push!(parts, _traced(k))
    end
    T = unwrapped_eltype(ComposableRecurrences._column_eltype(ks))
    values = isempty(parts) ? Reactant.Ops.fill(zero(T), (0,)) :
        reduce(vcat, parts)
    return ComposableRecurrences._Ragged(values, offsets)
end

# == Reactant.to_rarray and tracing of structs with host integer index vectors
# ==

Base.@nospecializeinfer function Reactant.traced_type_inner(
        @nospecialize(T::Type{<:_Piecewise}),
        seen,
        @nospecialize(mode::Reactant.TraceMode),
        @nospecialize(track_numbers::Type),
        @nospecialize(ndevices),
        @nospecialize(runtime),
    )
    if T isa UnionAll
        return UnionAll(
            T.var,
            Reactant.traced_type_inner(
                T.body, seen, mode, track_numbers, ndevices, runtime
            ),
        )
    end
    Base.isabstracttype(T) && return T
    X, P = T.parameters[1], T.parameters[2]
    X2 = Reactant.traced_type_inner(
        X, seen, mode, track_numbers, ndevices, runtime
    )
    return X2 === X ? T : _Piecewise{X2, P}
end

Base.@nospecializeinfer function Reactant.make_tracer(
        seen,
        @nospecialize(prev::_Piecewise),
        @nospecialize(path),
        mode;
        @nospecialize(sharding = Reactant.Sharding.NoSharding()),
        kwargs...,
    )
    CR = ComposableRecurrences
    if mode == Reactant.TracedToTypes
        push!(path, Core.Typeof(prev))
        Reactant.make_tracer(seen, prev.x, path, mode; kwargs...)
        push!(path, copy(prev.starts))
        return nothing
    end
    if mode != Reactant.NoStopTracedTrack && haskey(seen, prev)
        return seen[prev]
    end
    x2 = Reactant.make_tracer(
        seen, prev.x, Reactant.append_path(path, 1), mode;
        sharding = Base.getproperty(sharding, 1), kwargs...,
    )
    if x2 === prev.x
        seen[prev] = prev
        return prev
    end
    y = CR._Piecewise(CR._Flat(), x2, prev.starts)
    seen[prev] = y
    return y
end

Base.@nospecializeinfer function Reactant.traced_type_inner(
        @nospecialize(T::Type{<:_Ragged}),
        seen,
        @nospecialize(mode::Reactant.TraceMode),
        @nospecialize(track_numbers::Type),
        @nospecialize(ndevices),
        @nospecialize(runtime),
    )
    if T isa UnionAll
        return UnionAll(
            T.var,
            Reactant.traced_type_inner(
                T.body, seen, mode, track_numbers, ndevices, runtime
            ),
        )
    end
    Base.isabstracttype(T) && return T
    V, O = T.parameters[1], T.parameters[2]
    V2 = Reactant.traced_type_inner(
        V, seen, mode, track_numbers, ndevices, runtime
    )
    return V2 === V ? T : _Ragged{V2, O}
end

Base.@nospecializeinfer function Reactant.make_tracer(
        seen,
        @nospecialize(prev::_Ragged),
        @nospecialize(path),
        mode;
        @nospecialize(sharding = Reactant.Sharding.NoSharding()),
        kwargs...,
    )
    CR = ComposableRecurrences
    if mode == Reactant.TracedToTypes
        push!(path, Core.Typeof(prev))
        Reactant.make_tracer(seen, prev.values, path, mode; kwargs...)
        push!(path, copy(prev.offsets))
        return nothing
    end
    if mode != Reactant.NoStopTracedTrack && haskey(seen, prev)
        return seen[prev]
    end
    v2 = Reactant.make_tracer(
        seen, prev.values, Reactant.append_path(path, 1), mode;
        sharding = Base.getproperty(sharding, 1), kwargs...,
    )
    if v2 === prev.values
        seen[prev] = prev
        return prev
    end
    y = CR._Ragged(CR._Flat(), v2, prev.offsets)
    seen[prev] = y
    return y
end

Base.@nospecializeinfer function Reactant.traced_type_inner(
        @nospecialize(T::Type{<:ComposableRecurrences.Gather}),
        seen,
        @nospecialize(mode::Reactant.TraceMode),
        @nospecialize(track_numbers::Type),
        @nospecialize(ndevices),
        @nospecialize(runtime),
    )
    if T isa UnionAll
        return UnionAll(
            T.var,
            Reactant.traced_type_inner(
                T.body, seen, mode, track_numbers, ndevices, runtime
            ),
        )
    end
    Base.isabstracttype(T) && return T
    P, R = T.parameters[1], T.parameters[2]
    P2 = Reactant.traced_type_inner(
        P, seen, mode, track_numbers, ndevices, runtime
    )
    return P2 === P ? T : ComposableRecurrences.Gather{P2, R}
end

Base.@nospecializeinfer function Reactant.make_tracer(
        seen,
        @nospecialize(prev::ComposableRecurrences.Gather),
        @nospecialize(path),
        mode;
        @nospecialize(sharding = Reactant.Sharding.NoSharding()),
        kwargs...,
    )
    CR = ComposableRecurrences
    if mode == Reactant.TracedToTypes
        push!(path, Core.Typeof(prev))
        Reactant.make_tracer(seen, prev.p, path, mode; kwargs...)
        push!(path, collect(prev.rows))
        return nothing
    end
    if mode != Reactant.NoStopTracedTrack && haskey(seen, prev)
        return seen[prev]
    end
    p2 = Reactant.make_tracer(
        seen, prev.p, Reactant.append_path(path, 1), mode;
        sharding = Base.getproperty(sharding, 1), kwargs...,
    )
    if p2 === prev.p
        seen[prev] = prev
        return prev
    end
    y = CR.Gather(p2, prev.rows)
    seen[prev] = y
    return y
end

Base.@nospecializeinfer function Reactant.traced_type_inner(
        @nospecialize(T::Type{<:ComposableRecurrences.Allocate}),
        seen,
        @nospecialize(mode::Reactant.TraceMode),
        @nospecialize(track_numbers::Type),
        @nospecialize(ndevices),
        @nospecialize(runtime),
    )
    if T isa UnionAll
        return UnionAll(
            T.var,
            Reactant.traced_type_inner(
                T.body, seen, mode, track_numbers, ndevices, runtime
            ),
        )
    end
    Base.isabstracttype(T) && return T
    Tot, Imp = T.parameters[1], T.parameters[2]
    Tot2 = Reactant.traced_type_inner(
        Tot, seen, mode, track_numbers, ndevices, runtime
    )
    Imp2 = Reactant.traced_type_inner(
        Imp, seen, mode, track_numbers, ndevices, runtime
    )
    return (Tot2 === Tot && Imp2 === Imp) ? T :
        ComposableRecurrences.Allocate{Tot2, Imp2}
end

Base.@nospecializeinfer function Reactant.make_tracer(
        seen,
        @nospecialize(prev::ComposableRecurrences.Allocate),
        @nospecialize(path),
        mode;
        @nospecialize(sharding = Reactant.Sharding.NoSharding()),
        kwargs...,
    )
    CR = ComposableRecurrences
    if mode == Reactant.TracedToTypes
        push!(path, Core.Typeof(prev))
        push!(path, copy(prev.strata))
        push!(path, copy(prev.offsets))
        Reactant.make_tracer(seen, prev.total, path, mode; kwargs...)
        Reactant.make_tracer(seen, prev.imports, path, mode; kwargs...)
        return nothing
    end
    if mode != Reactant.NoStopTracedTrack && haskey(seen, prev)
        return seen[prev]
    end
    t2 = Reactant.make_tracer(
        seen, prev.total, Reactant.append_path(path, 3), mode;
        sharding = Base.getproperty(sharding, 3), kwargs...,
    )
    i2 = Reactant.make_tracer(
        seen, prev.imports, Reactant.append_path(path, 4), mode;
        sharding = Base.getproperty(sharding, 4), kwargs...,
    )
    if t2 === prev.total && i2 === prev.imports
        seen[prev] = prev
        return prev
    end
    y = CR._allocate_flat(prev.strata, prev.offsets, t2, i2)
    seen[prev] = y
    return y
end

Base.@nospecializeinfer function Reactant.traced_type_inner(
        @nospecialize(T::Type{<:ComposableRecurrences._WindowSums}),
        seen,
        @nospecialize(mode::Reactant.TraceMode),
        @nospecialize(track_numbers::Type),
        @nospecialize(ndevices),
        @nospecialize(runtime),
    )
    return T
end

Base.@nospecializeinfer function Reactant.make_tracer(
        seen,
        @nospecialize(prev::ComposableRecurrences._WindowSums),
        @nospecialize(path),
        mode;
        kwargs...,
    )
    if mode == Reactant.TracedToTypes
        push!(path, Core.Typeof(prev))
        push!(path, collect(prev.ends))
        push!(path, prev.n)
        push!(path, prev.dims)
        push!(path, prev.starts === nothing ? nothing : collect(prev.starts))
        return nothing
    end
    return prev
end

# The sums of a growth solve are scaled by the largest term of their weights
# whenever the rate is traced, as it is not known whether `exp(-ρ l)`
# overflows. The scale is zero where it does not, so the sums are the same.
ComposableRecurrences._overflows(::TracedRNumber, L) = true
ComposableRecurrences._overflows(::AnyTracedRArray, L) = true
ComposableRecurrences._no_scale(ρ::TracedRNumber) = zero(ρ)
ComposableRecurrences._no_scale(ρ::AnyTracedRArray) = zero(ρ)
ComposableRecurrences._primal_float(::TracedRNumber{T}) where {T} = T
ComposableRecurrences._primal_float(::AnyTracedRArray{T}) where {T} = T

# A sparse matrix holds its nonzeros as a `Vector`, which a traced array is
# not, so a coupling built from traced nonzeros holds them as a vector of
# traced numbers, as the traced loops read it.
Reactant.@reactant_overlay @noinline function SparseMatrixCSC(
        m::Integer, n::Integer, colptr::Vector{<:Integer},
        rowval::Vector{<:Integer}, nzval::Reactant.TracedRArray{<:Any, 1}
    )
    return SparseMatrixCSC(
        m, n, colptr, rowval, @allowscalar([nzval[i] for i in eachindex(nzval)])
    )
end

# Change points written as `Pair.(starts, values)` over traced values: the
# broadcast of a `Pair` makes a vector of pairs, which is the form a
# change-point kernel reads when its values are written one by one.
Reactant.@reactant_overlay @noinline function Broadcast.copy(
        bc::Broadcast.Broadcasted{
            <:Reactant.TracedRArrayOverrides.AbstractReactantArrayStyle{1},
            <:Any, Type{Pair},
        }
    )
    starts, values = map(_materialised, bc.args)
    return @allowscalar [Pair(starts[i], values[i]) for i in eachindex(starts)]
end
_materialised(x::Broadcast.Broadcasted) = Broadcast.materialize(x)
_materialised(x) = x

# A segment of change points is written over its times as one value, or one
# column, repeated: a traced array takes the gathered entries, not the
# broadcast of a one-entry array that the host path assigns.
function ComposableRecurrences._copy_segment!(
        D::AnyTracedRVector, ts, V::AnyTracedRVector, j
    )
    D[ts] = V[fill(j, length(ts))]
    return nothing
end
function ComposableRecurrences._copy_segment!(
        D::AnyTracedRMatrix, ts, V::AnyTracedRMatrix, j
    )
    D[:, ts] = V[:, fill(j, length(ts))]
    return nothing
end

# A sparse matrix of traced numbers is read as a dense traced matrix by a
# product with it; Reactant's own way indexes it into another sparse matrix
# and so never ends.
function Reactant.TracedUtils.materialize_traced_array(
        x::SparseMatrixCSC{<:TracedRNumber}
    )
    T = unwrapped_eltype(eltype(x))
    D = Reactant.Ops.fill(zero(T), size(x))
    rows, cols, vals = findnz(x)
    @allowscalar for k in eachindex(vals)
        D[rows[k], cols[k]] = vals[k]
    end
    return D
end

end
