# == Methods: Direct and FFTMethod ==

@doc raw"""
The method a [`Convolution`](@ref) uses to compute its lag sum
```math
\sum_{l=0}^{L-1} k_{i,l}\, x_{t-l,i}.
```
The methods are [`ComposableRecurrences.Direct`](@ref) (the default) and
[`ComposableRecurrences.FFTMethod`](@ref).

# Examples
```jldoctest
using ComposableRecurrences
ComposableRecurrences.Direct() isa ComposableRecurrences.ConvolutionMethod

# output

true
```
"""
abstract type ConvolutionMethod end

@doc raw"""
The lag sum of a [`Convolution`](@ref) taken term by term,
```math
\sum_{l=0}^{L-1} k_{i,l}(t)\, x_{t-l,i},
```
at ``O(T L)`` cost for ``T`` outputs and ``L`` lags.
It is the default method, and takes every kernel and number type.

# Examples
```jldoctest
using ComposableRecurrences
direct = Convolution([0.5, 0.5]; method = ComposableRecurrences.Direct())
direct([1.0, 2.0, 4.0])

# output

3-element Vector{Float64}:
 0.5
 1.5
 3.0
```
"""
struct Direct <: ConvolutionMethod end

@doc raw"""
The lag sum of a [`Convolution`](@ref) through the discrete Fourier
transform of the zero-padded series, by overlap-add,
```math
\sum_{l=0}^{L-1} k_{i,l}\, x_{t-l,i}
= \mathcal{F}^{-1}\!\left[\mathcal{F}(k_i)\, \mathcal{F}(x_i)\right]_t .
```
The ``n = m + t_1`` buffered inputs, ``m`` from the history and the rest up
to the last time ``t_1``, are split into blocks of ``N - L + 1``, each
transformed at size ``N``, the smallest 5-smooth number at least
``\min(n + L - 1, 8L)``.
Lags from ``n`` on reach no input and are dropped first.
A block of the whole series is one transform.
For a series much longer than the kernel the cost is ``O(n \log L)``
rather than ``O(T L)``.
It runs only when asked for with `method = FFTMethod()`.
It is faster than the direct method from about 300 lags and 1000 outputs;
time both on the sizes of a model before choosing it.
The reverse pass uses the same transforms.

It runs once the weak dependency of the
[FFT extension](@ref extension-fftw) is loaded; without it, a call with
this method is refused.
It runs for a fixed kernel (a vector or [`PerStratum`](@ref)) on
`Float32` or `Float64` arrays; a [`TimeVarying`](@ref) kernel, any other
number type (dual numbers, say) and other arrays (device or traced) take
[`ComposableRecurrences.Direct`](@ref).
It does not use the set [`ComposableRecurrences.EXECUTOR`](@ref).

The transform's error in each sum is about the machine epsilon times the
size of the inputs and kernel in its block, not times the sum itself.
So each sum is checked against an estimate ``\epsilon_b`` of that error,
```math
\epsilon_b = \tfrac{1}{2} \log_2(N)\, \epsilon\, \lVert a_b \rVert_2\, \lVert k \rVert_2,
```
summed over the blocks ``a_b`` that reach it, with ``\epsilon`` the machine
epsilon; measured errors stay below about half of it.
The check is on each output after the gain and add input, on each input
cotangent with what it already holds, and on each kernel cotangent, summed
over the strata when they share the kernel.
A value whose estimate exceeds ``10^{-6}`` of it (``10^{-4}`` in `Float32`)
has its sum taken directly instead, and once such sums would cost more than
a quarter of the direct method, the whole pass takes the direct method.
So the outputs and gradients match the direct method to that relative
accuracy, and they cannot come out negative from a positive kernel and
inputs.
A series spanning many orders of magnitude, such as a long exponential
growth, then costs up to both methods together.
A `NaN` or `Inf` input makes every output its block's transform reaches
`NaN`, including earlier ones.

# Examples
```jldoctest; setup = :(using ComposableRecurrences, FFTW)
k = [0.1, 0.4, 0.3, 0.2]
x = collect(1.0:6.0)
fft = Convolution(k; method = ComposableRecurrences.FFTMethod())
fft(x) ≈ Convolution(k)(x)

# output

true
```
"""
struct FFTMethod <: ConvolutionMethod end

# == Convolution: type and construction ==

@doc raw"""
A convolution whose kernel starts at lag 0: each output weights the current
and past inputs, then is scaled by the gain and shifted by the add input,

```math
y_{t,i} = \gamma_{t,i} \sum_{l=0}^{L-1} k_{i,l}(t)\, x_{t-l,i} + a_{t,i},
\qquad t = t_0, \dots, t_1,
```

where ``y_{t,i}`` is the output of [stratum](@ref PerStratum) ``i``
at absolute time ``t``, ``x_{t-l,i}`` its input ``l`` steps earlier,
``k_{i,l}(t)`` = `kernel[l + 1]` the weight on lag ``l``, ``L`` the
kernel length, ``\gamma_{t,i}`` the gain and ``a_{t,i}`` the add input.
``x_\tau`` for ``\tau < 1`` comes from `history` and is zero before it.
Strata do not mix.
In the direct sum a zero weight multiplies its input rather than skipping
it, so ``0 \cdot \infty`` gives `NaN`, as `sum(k .* x)` does, and a
non-finite input reaches every output its lags feed; the transform of
[`ComposableRecurrences.FFTMethod`](@ref) spreads it further.
[`ComposableRecurrences.contributions`](@ref) returns the terms of the sum
over ``l`` before it is taken.

A [`TimeVarying`](@ref) kernel reads its columns as its
[`ComposableRecurrences.Primary`](@ref) or
[`ComposableRecurrences.Secondary`](@ref) indexing sets.
With `lags = 1:length(g)` the weights sit on lags from 1, so that the
convolution of the outputs ``y`` of a [`Recurrence`](@ref) with kernel ``g``
is ``\sum_{l=1}^{L} g_l\, y_{t-l}``.
It is the kernel with zeros on the lags before the first, so its
[`transpose`](@ref Base.transpose(::Convolution)) and its
[`ComposableRecurrences.contributions`](@ref) count lags from 0.

Called as `c(x; gain = 1, add, history = nothing, start = 1, stop)`, the
call covers the absolute times `start:stop`:

  - `x`: the inputs, length `T` or `S × T`, read at absolute time `t`. The
    inputs before `start` come from `x` itself, and the inputs after its
    end are zero.
    A tuple of `S` series, one per stratum and all of length `T`, is read
    as the rows of `S × T`, and the output is then a tuple of `S` series;
    the keywords are as for `S × T`.
  - `gain`: a scalar, a length-`T` vector shared by every stratum, or
    `S × T`, read at time `t`; one when left out.
  - `add`: `nothing`, a scalar, length `T` or `S × T`, read at time `t`.
  - `history`: the inputs before `t = 1`, oldest first (any length `m`, or
    `S × m`, or a number for the one input of a single series before
    `t = 1`, or `PerStratum(x)` of a length-`S` vector for one input of
    each stratum); earlier inputs are zero.
    Not with a `Primary()` kernel, which has no column for them.
  - `start`: the first time; `1` by default.
  - `stop`: the last time; by default the common length of the
    time-indexed inputs (`x`, `gain`, `add`), and a kernel over more times
    than that is then an error.
    It may pass the end of `x`, but `gain` and `add` must cover it.
    Only the outputs that a lag of `x` reaches are summed, so an input
    that is zero from some time on can be passed up to that time, as in
    `c(x[:, 1:(t0 - 1)]; stop = T)`.

  - `at`: the times to return, a vector of absolute times, in the order and
    with the repeats given, in place of `start:stop`.
    The output is the call's output at those times: a vector, or an `S × J`
    matrix for `S × T` inputs.
    For `S × T` inputs it may instead be a vector of `S` vectors of times, one
    for each stratum, and the output is then a vector of `S` vectors.
    Only the outputs asked for are summed when they are few, under a
    sixty-fourth of the last time, and the call is otherwise one run to the
    last time, kept at `at`.
    It is not used with `start` or `stop`.

The output has the layout of `x` and length `stop - start + 1`, or the times
in `at`.

# Arguments
- `kernel`: the kernel, lag 0 first, or a kernel of
  [delays](@ref ComposableRecurrences.delay_masses).

# Keyword Arguments
- `method`: how the lag sum is computed,
  [`ComposableRecurrences.Direct`](@ref) (the default) or
  [`ComposableRecurrences.FFTMethod`](@ref).
- `lags`: for a kernel of delays, the number of lags from lag 0; for an
  array of weights, the range of lags they sit on, such as
  `1:length(g)`, in place of the default `0:(L - 1)`.
- `max_delay`: for a kernel of delays, in place of `lags`, the longest delay
  to keep in the delays' own unit, so that `max_delay = 5` is `lags = 6` at a
  `width` of 1.
  A delay with more than `cutoff` of it past `max_delay` is an error.
  Without `lags` or `max_delay` the delays run for their
  [own length](@ref ComposableRecurrences.delay_lags).
  That length moves with the delays' parameters, so give `max_delay` when they
  are estimated.
- `cutoff`: the share of each delay that may be left out; `1e-3` by default.
- `width`: for a kernel of delays only, the width of a lag in the delays'
  own unit; `1` by default.

# Examples
```jldoctest
using ComposableRecurrences
delay = [0.0, 0.5, 0.3, 0.2]         # P(delay = 0, 1, 2, 3)
# Report 40% of the delayed inputs, on a baseline of 1.
Convolution(delay)(ones(8); history = ones(3), gain = 0.4, add = 1.0)

# output

8-element Vector{Float64}:
 1.4
 1.4
 1.4
 1.4
 1.4
 1.4
 1.4
 1.4
```

The outputs at the times of the observations alone:

```jldoctest
using ComposableRecurrences
delay = Convolution([0.0, 0.5, 0.3, 0.2])
delay(collect(1.0:8.0); history = ones(3), at = [8, 2, 8])

# output

3-element Vector{Float64}:
 6.3
 1.0
 6.3
```
"""
struct Convolution{K, M <: ConvolutionMethod} <: AbstractOperator
    "The kernel, lag 0 first."
    kernel::K
    @inline function Convolution(
            kernel::K; method = Direct(), lags = nothing, width = 1,
            max_delay = nothing, cutoff = nothing
        ) where {K}
        lags = _operator_lags(kernel, lags, max_delay, cutoff, width)
        lags isa AbstractUnitRange &&
            return Convolution(_on_lags(kernel, lags); method)
        lags === nothing ||
            return Convolution(_delay_kernel(kernel, lags, 0, width); method)
        _check_no_step(width)
        _check_no_delays(kernel)
        kernel isa Union{_PairwiseKernel, _Routes} && throw(
            ArgumentError(
                "a Pairwise kernel is for a Recurrence, not a " *
                    "Convolution; " *
                    "got $(_describe(kernel))"
            )
        )
        _is_method(method) || throw(
            ArgumentError(
                "method must be Direct() or FFTMethod(); " *
                    "got $(repr(method))"
            )
        )
        _check_conv_kernel(kernel, method)
        _check_kernel_shape(kernel)
        _check_one_based(kernel)
        return new{K, typeof(method)}(_conv_kernel(_given(kernel)))
    end
end

function Convolution(kernel, x; kwargs...)
    throw(
        ArgumentError(
            "a Convolution is built from its kernel alone by position, and " *
                "then called with the series, as in " *
                "`Convolution(kernel)(x; history)`"
        )
    )
end

# A kernel a Convolution cannot read with `method` throws here, and a kernel
# is stored as the convolution reads it (see `Lags`). A `Gather` kernel is
# for a Recurrence.
_check_conv_kernel(kernel, method) = nothing
@noinline function _check_conv_kernel(kernel::Gather, method)
    throw(
        ArgumentError(
            "a Gather kernel is for a Recurrence, not a Convolution; give " *
                "the rows as the kernel, got $(_describe(kernel))"
        )
    )
end
@inline _conv_kernel(kernel) = kernel

# A kernel of weights on the lags `lags`, as the kernel from lag 0: zeros
# on the lags before the first, so every body, the transpose and the terms
# read it as any other kernel.
function _on_lags(g::AbstractVector{<:Real}, lags)
    _check_lag_range(lags, length(g))
    n = first(lags)
    # Not `vcat`: with a kernel that is a view, a reverse-mode backend does
    # not compile it.
    k = fill!(similar(g, n + length(g)), false)
    copyto!(k, n + 1, g, firstindex(g), length(g))
    return k
end
function _on_lags(g::PerStratum{<:AbstractMatrix}, lags)
    _check_lag_range(lags, size(g.x, 2))
    return PerStratum(_pad_lags(g.x, first(lags), 2))
end
function _on_lags(g::TimeVarying{I, <:AbstractMatrix}, lags) where {I}
    _check_lag_range(lags, size(g.x, 1))
    return TimeVarying{I}(_pad_lags(g.x, first(lags), 1))
end
function _on_lags(
        g::TimeVarying{I, <:PerStratum{<:AbstractArray{<:Any, 3}}}, lags
    ) where {I}
    _check_lag_range(lags, size(g.x.x, 2))
    return TimeVarying{I}(PerStratum(_pad_lags(g.x.x, first(lags), 2)))
end
@noinline function _on_lags(g, lags)
    throw(
        ArgumentError(
            "lags as a range places an array of weights on those lags; " *
                "got $(_describe(g))"
        )
    )
end
function _pad_lags(A::AbstractArray, n, dim)
    front = ntuple(d -> d == dim ? n : size(A, d), ndims(A))
    return cat(fill!(similar(A, front), false), A; dims = dim)
end
function _check_lag_range(lags, n)
    first(lags) >= 0 && length(lags) == n && return nothing
    throw(
        ArgumentError(
            "lags = $lags must start at 0 or later and hold the kernel's " *
                "$n lags"
        )
    )
end

# A method is a singleton `ConvolutionMethod`, so the type carries it.
_is_method(m) = m isa ConvolutionMethod && Base.issingletontype(typeof(m))

# The method is a type parameter rather than a field, so a convolution's
# only field is its kernel and an AD mirror of it holds the kernel alone.
_method(::Convolution{K, M}) where {K, M} = M()

# A rebuild of a `Convolution` from its kernel keeps its method.
struct _ConvolutionFlat{M} end
(::_ConvolutionFlat{M})(kernel) where {M} = Convolution(kernel; method = M())
function ConstructionBase.constructorof(::Type{<:Convolution{K, M}}) where {
        K, M,
    }
    return _ConvolutionFlat{M}()
end

# The convolution loops read the kernel by lag from index 1, so a kernel
# array with offset axes is refused. Ragged columns check their own.
_check_one_based(kernel) = nothing
function _check_one_based(
        kernel::Union{
            AbstractArray, PerStratum,
            TimeVarying{<:Any, <:Union{AbstractArray, PerStratum}},
        }
    )
    A = _array(kernel)
    Base.has_offset_axes(A) && throw(
        ArgumentError(
            "a kernel indexes from 1, got $(_describe(kernel)) with axes " *
                "$(axes(A))"
        )
    )
    return nothing
end

@implements PieceInterface Convolution [
    Arguments(;
        piece = Convolution([0.1, 0.6, 0.3]), role = Run(),
        args = ([1.0, 2.0, 3.0, 4.0],)
    ),
    Arguments(;
        piece = Convolution([0.1, 0.6, 0.3]), role = Run(),
        args = ([1.0 2.0 3.0; 4.0 5.0 6.0],),
        kwargs = (; history = [1.0 1.0; 2.0 2.0])
    ),
]

# == A call: forward, cache and paths ==

# The call builds the positional arguments
# `(x, gain, add, history, start, stop)` and routes them through the native
# rules; `route` is `c` or `NoAdjoint(c)`. The keywords are read in one method
# whatever `x` is, so that they are not packed for a run-time dispatch.
@inline function _invoke(
        c::Convolution, route, x; gain = true, add = nothing, history = nothing,
        start = 1, stop = nothing, at = nothing
    )
    if at !== nothing
        stop === nothing && isequal(start, 1) || throw(
            ArgumentError("at is not used with start or stop")
        )
        return _invoke_at(c, route, x, gain, add, history, at)
    end
    return _convolved(c, route, x, gain, add, history, start, stop)
end
_call_keywords(::Convolution) = (:gain, :add, :history, :start, :stop, :at)
@noinline function _invoke(::Convolution, route, args...; kwargs...)
    throw(
        ArgumentError(
            "a Convolution takes one series by position, got " *
                "$(length(args)): give the rest by name, as in " *
                "c(x; gain, add, history)"
        )
    )
end
@inline function _convolved(c, route, x, gain, add, history, start, stop)
    # A number becomes an array here, before the rules, as they add a
    # history's cotangent into an array in place.
    h = _seed_history(history, x)
    return adjoint_call(route, x, gain, add, h, start, stop)
end

# A call for each time of `at` over that one time, joined along the time axis,
# when `at` is sparse; otherwise one call to the last time, kept at `at`, which
# may repeat or reorder times. The calls are in a loop, not a `map` over a
# closure: a closure stores a constant array beside a fitted one, which the
# default mode of a reverse-mode backend rejects.
@inline function _invoke_at(c, route, x, gain, add, history, at)
    if !_is_sparse(at)
        stop = _last_time(at)
        y = _invoke(c, route, x; gain, add, history, stop)
        return _gather(y, at, 1)
    end
    times = _times(at)
    t = first(times)
    ys = [_invoke(c, route, x; gain, add, history, start = t, stop = t)]
    for t in Iterators.drop(times, 1)
        push!(
            ys, _invoke(c, route, x; gain, add, history, start = t, stop = t)
        )
    end
    return _gather(_join_times(x, ys), _positions(at, times), 1)
end

# A Convolution has no modifiers, so its cache holds no state.
function forward(
        c::Convolution, ::Run, x; gain = true, add = nothing, history = nothing,
        start = 1, stop = nothing
    )
    return _run_forward(c, x, gain, add, _seed_history(history, x), start, stop)
end

# The cache keeps the lag sums `Y` before the gain, which the gain's cotangent
# reads, and the inputs they read.
function _run_forward(c::Convolution, x, gain, add, history, start, stop)
    kernel = c.kernel
    Tp, S, m, stop = _check_conv(kernel, x, gain, add, history, start, stop)
    fft = _fft_path(_method(c), kernel, Tp, x)
    if !fft && _in_layout(Tp, kernel, x, history)
        Y, z, copied, lo, r = _layout_sums(Tp, kernel, x, history, start, stop)
        # Unscaled, the output is `Y` itself: the reverse pass reads `Y`
        # only for a gain's cotangent, so a caller may change the output.
        out = _unscaled(gain, add) ? Y :
            _affine_layout!(similar(Y), Y, gain, add, start)
        cache = _LayoutCache(
            _tape(gain), add, z, Y, false, copied, start, lo, r
        )
        return out, cache
    end
    Y, X, o = if fft
        _fft_buffers(Tp, kernel, x, history, m, S, start, stop, gain, add)
    else
        _conv_buffers(Tp, kernel, x, history, m, S, start, stop)
    end
    out = _finish(Y, x, gain, add, start)
    return out, (; gain = _tape(gain), add, start, stop, X, Y, o, m, fft)
end
function _primal(c::Convolution, x, gain, add, history, start, stop)
    kernel = c.kernel
    Tp, S, m, stop = _check_conv(kernel, x, gain, add, history, start, stop)
    if _fft_path(_method(c), kernel, Tp, x)
        Y = first(
            _fft_buffers(Tp, kernel, x, history, m, S, start, stop, gain, add)
        )
        return _finish_owned(Y, x, gain, add, start)
    end
    if _in_layout(Tp, kernel, x, history)
        Y = first(_layout_sums(Tp, kernel, x, history, start, stop))
        return _unscaled(gain, add) ? Y :
            _affine_layout!(Y, Y, gain, add, start)
    end
    path = _conv_path(Tp, kernel, x)
    return _convolve_public(
        path, Tp, kernel, x, gain, add, history, m, S, start, stop
    )
end

# `_Buffered()`'s per-lag `axpy` vectorises for IEEE floats and suits device
# arrays; `_Gathered()` reads in place, for wide numbers on CPU arrays. Any
# other array type keeps the buffer.
struct _Buffered end
struct _Gathered end
const _FixedKernel = Union{AbstractVector, PerStratum}
const _DenseTimeVarying = TimeVarying{
    <:Any, <:Union{AbstractMatrix, PerStratum{<:AbstractArray{<:Any, 3}}},
}
_conv_path(::Type{Tp}, kernel, x) where {Tp} = _Buffered()
function _conv_path(
        ::Type{Tp}, kernel::Union{_FixedKernel, _DenseTimeVarying}, x::_CPUArray
    ) where {Tp}
    return Tp <: Real && !(Tp <: _IEEEFloat) ? _Gathered() : _Buffered()
end

function _convolve_public(
        ::_Buffered, ::Type{
            Tp,
        }, kernel, x, gain, add, history, m, S, start, stop
    ) where {Tp}
    Y, _, _ = _conv_buffers(Tp, kernel, x, history, m, S, start, stop)
    return _finish_owned(Y, x, gain, add, start)
end
function _convolve_public(
        ::_Gathered, ::Type{
            Tp,
        }, kernel, x, gain, add, history, m, S, start, stop
    ) where {Tp}
    Base.require_one_based_indexing(x)
    history === nothing || Base.require_one_based_indexing(history)
    T = stop - start + 1
    out = x isa AbstractVector ? similar(x, Tp, T) : similar(x, Tp, S, T)
    work = _work(_RunLoop(), out, length(out) * _nlags(kernel))
    _with_executor() do ex
        _each!(
            _gather_body!, ex, out, S, work, out, kernel, x, history, gain, add,
            m, start
        )
    end
    return out
end

# == Gathering in the layout of the input ==

# The call's checks fix every shape and the caller requires one-based
# indices, so the loops read without bounds checks.
function _gather_body!(k, out, kernel, x, history, gain, add, m, start)
    L = _nlags(kernel)
    e = _extent(x)
    for j in 1:size(out, ndims(out))
        t = start + j - 1
        acc = zero(eltype(out))
        @inbounds for d in max(0, t - e):(min(L, t) - 1)
            acc += _lagweight(kernel, k, d, t) * _at(x, k, t - d)
        end
        acc = _add_history(acc, kernel, history, k, t, L, m)
        @inbounds _set_at!(out, _affine(gain, add, k, t, acc), k, j)
    end
    return nothing
end
_add_history(acc, kernel, ::Nothing, k, t, L, m) = acc
function _add_history(acc, kernel, history, k, t, L, m)
    @inbounds for d in t:(min(L, m + t) - 1)
        acc += _lagweight(kernel, k, d, t) * _at(history, k, m + t - d)
    end
    return acc
end
Base.@propagate_inbounds _set_at!(y::AbstractVector, v, k, j) = (
    y[j] = v; nothing
)
Base.@propagate_inbounds _set_at!(y::AbstractMatrix, v, k, j) = (
    y[k, j] = v; nothing
)

# A fixed kernel over arrays in host memory sums where its input is, with no
# transposed copy. A kernel per stratum has its own weight for each entry, so
# its loops run along the strata. With few strata and many lags those are too
# short to pay for the copy they save. One stratum's own kernel is a shared
# one.
_in_layout(::Type, kernel, x, history) = false
function _in_layout(
        ::Type{<:_IEEEFloat}, ::AbstractVector, ::_CPUArray,
        ::Union{Nothing, _CPUArray}
    )
    return true
end
function _in_layout(
        ::Type{<:_IEEEFloat}, k::PerStratum{<:AbstractMatrix{<:_IEEEFloat}},
        ::_CPUArray, ::Union{Nothing, _CPUArray}
    )
    S, D = size(k.x)
    return S == 1 || D <= 2S
end

# The lag sums `Y` at times `start` to `stop`, with the inputs `z` they read
# from time `lo` on and whether `z` is a copy. Inputs after the end of `x`
# are zero, so only the first `r` outputs can be nonzero.
function _layout_sums(::Type{Tp}, c, x, history, start, stop) where {Tp}
    Y = _zeros_to(x, Tp, stop - start + 1)
    z, copied, lo, r = _summed_inputs(c, x, history, start, stop)
    _with_executor(_sum_times!, Y, c, z, start - lo, r)
    return Y, z, copied, lo, r
end
# `x` itself where it is an array that holds every input read, else a copy of
# those times with the history's in front and zeros behind.
function _summed_inputs(c, x, h, start, stop)
    D, S, e, M = _nlags(c), _nstrata(x), _extent(x), _history_times(h)
    first_read = max(start - D + 1, 1 - M)
    Tz = _input_type(x, h)
    if x isa Array{Tz} && e >= stop && (M == 0 || first_read >= 1)
        return x, false, 1, stop - start + 1
    end
    # For one series, three outputs more, so that the last with an input is in
    # the same four as in the full series.
    last_read = min(stop, e + D - 1 + (S == 1 ? 3 : 0))
    r = max(last_read - start + 1, 0)
    lo = min(first_read, start)
    z = _zeros_to(x, Tz, start - lo + r)
    m = max(1 - lo, 0)
    a, b = max(lo, 1), min(e, last_read)
    m > 0 && h !== nothing && _copy_times!(z, 1, h, M - m + 1, m, S)
    a <= b && _copy_times!(z, a - lo + 1, x, a, b - a + 1, S)
    return z, true, lo, r
end
_history_times(::Nothing) = 0
_history_times(h) = _extent(h)
_input_type(x, ::Nothing) = eltype(x)
_input_type(x, h) = promote_type(eltype(x), eltype(h))
function _copy_times!(z, i, x, j, n, S)
    return copyto!(z, S * (i - 1) + 1, x, S * (j - 1) + 1, S * n)
end
_zeros_to(::AbstractVector, ::Type{Tp}, r) where {Tp} = zeros(Tp, r)
function _zeros_to(x::AbstractMatrix, ::Type{Tp}, r) where {Tp}
    return zeros(Tp, size(x, 1), r)
end

# The first `r` outputs, in blocks of time. `o` times of `z` come before the
# first output, so a later block is the same sum with more of them.
function _sum_times!(ex, Y, c, z, o, r)
    work = _work(_RunLoop(), Y, _nstrata(Y) * r * _nlags(c))
    _blocks!(_sum_layout!, ex, Y, r, work, Y, c, z, o)
    return Y
end
# The entries of times `ts` in an array with `S` strata.
_span_of(ts, S) = (S * (first(ts) - 1) + 1):(S * last(ts))
function _sum_layout!(ts, Y, c::AbstractVector, z, o)
    S = _nstrata(Y)
    _convolve_shifted!(
        view(Y, _span_of(ts, S)), c, z, S, S * (o + first(ts) - 1), length(Y)
    )
    return nothing
end
function _sum_layout!(ts, Y, c::PerStratum, z, o)
    size(c.x, 1) == 1 && return _sum_layout!(ts, Y, vec(c.x), z, o)
    return _convolve_columns!(ts, _strata_rows(Y), c.x, _strata_rows(z), o)
end

# In blocks of four lags, with one pass per lag for the first entries that
# only a block's earlier lags reach. The first `o` entries of `x` come before
# the first of `Y`.
function _convolve_shifted!(Y, c, x, s, o, n = length(Y))
    N = length(Y)
    s == 0 && return Y
    checkbounds(x, 1:(o + N))
    _by_output(s, N, length(c)) &&
        return _gather_series!(Y, c, x, o, _by_output(s, n, length(c)))
    L = min(length(c), (o + N) ÷ s)
    nb = L ÷ 4
    for b in 0:(nb - 1)
        d = 4b
        r = s * d - o
        full = max(r + 3s, 0)
        for q in 0:2
            _shifted_axpy!(Y, c[d + q + 1], x, r + q * s, min(full, N))
        end
        full >= N && return Y
        _axpy4!(
            c[d + 1], c[d + 2], c[d + 3], c[d + 4],
            view(x, (full + 1 - r):(N - r)),
            view(x, (full + 1 - r - s):(N - r - s)),
            view(x, (full + 1 - r - 2s):(N - r - 2s)),
            view(x, (full + 1 - r - 3s):(N - r - 3s)), view(Y, (full + 1):N)
        )
    end
    for d in (4nb):(L - 1)
        _shifted_axpy!(Y, c[d + 1], x, s * d - o, N)
    end
    return Y
end
# One series of up to three kernel lengths costs more in setting up the passes
# over its lags than it gains from them.
_by_output(s, N, L) = s == 1 && N <= 3L
# `Y` may be the first part of a longer series that takes the passes. The lags
# then add up in the order of the passes, so that both give the same bits.
function _gather_series!(Y, c, x, o, any_order)
    L, N, i = length(c), length(Y), 1
    while i <= N
        r = o + i
        # Four outputs a pass where they read every lag, or the same whole
        # blocks of lags.
        if any_order && r >= L
            i = _add_every_lag!(Y, c, x, i, o)
            any_order = false
        elseif i + 3 <= N && (r >= L || r % 4 == 0)
            _add_lags!(Y, c, x, i, r, Val(4))
            i += 4
        else
            _add_lags!(Y, c, x, i, r, Val(1))
            i += 1
        end
    end
    return Y
end
# Outputs from `i` that read every lag, four a pass, and the first output left.
# From the oldest lag, so that the inputs are read in order.
function _add_every_lag!(Y, c, x, i, o)
    L, N = length(c), length(Y)
    while i + 3 <= N
        a₀ = a₁ = a₂ = a₃ = zero(eltype(Y))
        @inbounds @simd for u in 1:L
            w, j = c[L + 1 - u], o + i - L + u
            a₀ += w * x[j]
            a₁ += w * x[j + 1]
            a₂ += w * x[j + 2]
            a₃ += w * x[j + 3]
        end
        @inbounds Y[i], Y[i + 1], Y[i + 2], Y[i + 3] = a₀, a₁, a₂, a₃
        i += 4
    end
    return i
end
# The `W` outputs from `i`, the first of which reads up to entry `r` of `x`:
# the blocks of four lags they share, then what is left of each.
@inline function _add_lags!(Y, c, x, i, r, w::Val)
    a = ntuple(_ -> zero(eltype(Y)), w)
    n = 4 * (min(length(c), r) ÷ 4)
    @inbounds for d in 1:4:n
        a = _add_block(a, c[d], c[d + 1], c[d + 2], c[d + 3], x, r - d, w)
    end
    @inbounds for j in eachindex(a)
        y, u = a[j], r + j
        for d in (n + 1):min(length(c), u - 1)
            y += c[d] * x[u - d]
        end
        Y[i + j - 1] = y
    end
    return nothing
end
@inline function _add_block(a, c₀, c₁, c₂, c₃, x, u, w)
    return ntuple(w) do j
        @inbounds a[j] + (
            c₀ * x[u + j] + c₁ * x[u + j - 1] + c₂ * x[u + j - 2] +
                c₃ * x[u + j - 3]
        )
    end
end
# Entries of `Y` up to `last` take `α` times `x` shifted by `r`, from the
# first that reads an entry of `x`.
@inline function _shifted_axpy!(Y, α, x, r, last)
    i = max(r, 0) + 1
    i > last && return Y
    _axpy!(α, view(x, (i - r):(last - r)), view(Y, i:last))
    return Y
end

# Outputs `ts`, where column `d + 1` of the kernel weights lag `d`, one entry
# per stratum, and `o` columns of `x` come before the first of `Y`.
function _convolve_columns!(ts, Y, C, x, o)
    checkbounds(Y, axes(C, 1), ts)
    checkbounds(x, axes(C, 1), 1:(o + last(ts)))
    for t in ts
        n = min(size(C, 2), o + t)
        nb = n ÷ 4
        for b in 0:(nb - 1)
            d, u = 4b + 1, o + t - 4b
            @inbounds @simd ivdep for k in axes(C, 1)
                Y[k, t] += C[k, d] * x[k, u] + C[k, d + 1] * x[k, u - 1] +
                    C[k, d + 2] * x[k, u - 2] + C[k, d + 3] * x[k, u - 3]
            end
        end
        for d in (4nb):(n - 1)
            @inbounds @simd ivdep for k in axes(C, 1)
                Y[k, t] += C[k, d + 1] * x[k, o + t - d]
            end
        end
    end
    return nothing
end

# == The layout cache and its reverse pass ==

# The gain and add input applied to the lag sums `Y` into `out`, which may
# be `Y`.
function _affine_layout!(out, Y, gain, add, start)
    for j in axes(Y, ndims(Y)), k in 1:_nstrata(Y)
        t = start + j - 1
        @inbounds _set_at!(out, _affine(gain, add, k, t, _at(Y, k, j)), k, j)
    end
    return out
end

# The cache of a convolution in the layout of `x`: the gain and add input, the
# inputs `x` and the lag sums `Y` before the gain. `fft` is `false`, as in a
# buffered cache whose call did not take the transform.
struct _LayoutCache{G, A, X, Y}
    gain::G
    add::A
    x::X
    Y::Y
    fft::Bool
    # Whether `x` is a copy of the caller's inputs, the times of the first
    # output and of the first entry of `x`, and the outputs summed.
    copied::Bool
    start::Int
    lo::Int
    r::Int
end
# A cache that holds `x` with a copy of it, for a backend that lets later code
# overwrite `x` before the reverse pass; any other cache holds no input.
_keep_inputs(cache) = cache
function _keep_inputs(c::_LayoutCache)
    return _LayoutCache(
        c.gain, c.add, copy(c.x), c.Y, c.fft, c.copied, c.start, c.lo, c.r
    )
end

# The reverse pass in the layout of `x`, the transpose of the forward pass.
# Without the gain or add input, `Ȳ` is the output's cotangent itself.
function pullback!(grads, c::Convolution, ::Run, cache::_LayoutCache)
    _count_pullback()
    (; gain, add, x, Y, copied, start, lo, r) = cache
    x̄, ḡ, ā, h̄ = grads.args
    Ȳ = _unscaled(gain, add) ? grads.y :
        _scale_back_layout(ḡ, ā, grads.y, Y, gain, start)
    k̄ = cotangent(grads.piece, :kernel)
    S = _nstrata(x)
    (S == 0 || r == 0) && return nothing
    z̄ = !copied ? x̄ : x̄ === h̄ === nothing ? nothing : zero(x)
    _with_executor(_sum_times_back!, z̄, k̄, c.kernel, x, Ȳ, start - lo, r)
    copied || return nothing
    _add_from!(x̄, z̄, lo, S)
    h̄ === nothing || _add_from!(h̄, z̄, lo + _extent(h̄), S)
    return nothing
end
# Add the cotangent `z̄` of inputs from time `lo` on into that of the times
# from 1 on they were copied from.
_add_from!(::Nothing, z̄, lo, S) = nothing
function _add_from!(x̄, z̄, lo, S)
    a, b = max(lo, 1), min(_extent(x̄), lo + _extent(z̄) - 1)
    a > b && return nothing
    view(x̄, _span_of(a:b, S)) .+= view(z̄, _span_of((a:b) .- (lo - 1), S))
    return nothing
end

# In blocks of the times of `x` that some output reads, from `f` on. A block
# writes the cotangent of its own times alone, and adds the kernel's into a
# copy.
function _sum_times_back!(ex, x̄, c̄, c, x, Ȳ, o, r)
    f = max(o - _nlags(c) + 2, 1)
    n = o + r - f + 1
    work = _work(_RunLoop(), x, _nstrata(x) * r * _nlags(c))
    accs = _accumulators(ex, x, n, work, (; c̄))
    _reduce_blocks!(_sum_block_back!, accs, n, x̄, c, x, Ȳ, o, r, f)
    _reduce!(accs)
    return nothing
end
function _sum_block_back!(is, acc, x̄, c, x, Ȳ, o, r, f)
    _sum_layout_back!(is .+ (f - 1), x̄, acc.c̄, c, x, Ȳ, o, r)
    return nothing
end
function _sum_layout_back!(ts, x̄, c̄, c::AbstractVector, x, Ȳ, o, r)
    S = _nstrata(x)
    js = _span_of(ts, S)
    checkbounds(Ȳ, 1:(S * r))
    _shifted_back!(
        _part(x̄, js), c̄, c, view(x, js), Ȳ, S, S * (o - first(ts) + 1), S * r
    )
    return nothing
end
function _sum_layout_back!(ts, x̄, c̄, c::PerStratum, x, Ȳ, o, r)
    C̄ = cotangent(c̄, :x)
    if size(c.x, 1) == 1
        k̄ = C̄ === nothing ? nothing : vec(C̄)
        return _sum_layout_back!(ts, x̄, k̄, vec(c.x), x, Ȳ, o, r)
    end
    x̄, x, Ȳ = _strata_rows(x̄), _strata_rows(x), _strata_rows(Ȳ)
    return _columns_back!(ts, x̄, C̄, c.x, x, Ȳ, o, r)
end

# The cotangent of the lag sums from the output's `ȳ`, adding the gain's
# and the add input's on the way.
function _scale_back_layout(ḡ, ā, ȳ, Y, gain, start)
    _add_times!(ā, ȳ, true, start)
    _add_times!(ḡ, ȳ, Y, start)
    return _affine_layout!(similar(Y), ȳ, gain, nothing, start)
end
# Add `ȳ .* v` into the cotangent of a gain or add input: entry by entry when
# it has the strata of the output, else as one sum a time for all strata. The
# input may cover times before and after the output's.
_add_times!(::Nothing, ȳ, v, start) = nothing
function _add_times!(
        x̄::AbstractArray{<:Any, N}, ȳ::AbstractArray{<:Any, N}, v, start
    ) where {N}
    ts = start:(start + _extent(ȳ) - 1)
    view(x̄, Base.front(axes(ȳ))..., ts) .+= ȳ .* v
    return nothing
end
function _add_times!(x̄, ȳ, v, start)
    for j in axes(ȳ, ndims(ȳ))
        a = zero(eltype(ȳ))
        @inbounds @simd for k in 1:_nstrata(ȳ)
            a += _at(ȳ, k, j) * _at(v, k, j)
        end
        @inbounds _add_slot!(x̄, a, 1, start + j - 1)
    end
    return nothing
end

# `x̄[j] += c[d + 1] Ȳ[j + s d - o]` and `c̄[d + 1] += Σ_j Ȳ[j + s d - o] x[j]`
# over the entries of `x` and the first `N` of `Ȳ`: four lags a pass over the
# entries they all reach, each read of `Ȳ` serving both, then one pass per lag
# for the rest.
function _shifted_back!(x̄, c̄, c, x, Ȳ, s, o, N)
    n = length(x)
    # A block of a threaded pass may hold only part of the inputs.
    _by_output(s, N, length(c)) && 0 <= o <= n - N &&
        return _convolve_series_back!(x̄, c̄, c, x, view(Ȳ, 1:N), o, 1)
    L = min(length(c), (o + N) ÷ s)
    nb = L ÷ 4
    for b in 0:(nb - 1)
        d = 4b
        r = s * d - o
        J = max(1, 1 - r):min(n, N - r - 3s)
        y = ntuple(q -> view(Ȳ, J .+ (r + (q - 1) * s)), 4)
        a = _back4!(
            _part(x̄, J), view(x, J),
            c[d + 1], c[d + 2], c[d + 3], c[d + 4], y...
        )
        for q in 0:3
            # Entries on either side of `J`, which only some of the block's
            # lags reach.
            rq = r + q * s
            before = max(1, 1 - rq):min(n, first(J) - 1, N - rq)
            after = max(last(J) + 1, 1, 1 - rq):min(n, N - rq)
            t = _lag_back!(x̄, x, c[d + q + 1], Ȳ, rq, before) +
                _lag_back!(x̄, x, c[d + q + 1], Ȳ, rq, after)
            add_cotangent!(c̄, a[q + 1] + t, d + q + 1)
        end
    end
    for d in (4nb):(L - 1)
        r = s * d - o
        t = _lag_back!(x̄, x, c[d + 1], Ȳ, r, max(1, 1 - r):min(n, N - r))
        add_cotangent!(c̄, t, d + 1)
    end
    return nothing
end
_shifted_back!(::Nothing, ::Nothing, c, x, Ȳ, s, o, N) = nothing
@inline function _lag_back!(x̄, x, α, Ȳ, r, js)
    return _back1!(_part(x̄, js), view(x, js), α, view(Ȳ, js .+ r))
end

# The reverse of `_convolve_columns!` for the columns `ts` of `x`.
function _columns_back!(ts, x̄, C̄, C, x, Ȳ, o, r)
    ks = axes(C, 1)
    checkbounds(x, ks, ts)
    checkbounds(Ȳ, ks, 1:r)
    D, f, l = size(C, 2), first(ts), last(ts)
    for t in max(f - o, 1):min(l - o + D - 1, r)
        for d in max(o + t - l, 0):min(D - 1, o + t - f)
            @inbounds @simd ivdep for k in ks
                a = Ȳ[k, t]
                _add_to!(C̄, a * x[k, o + t - d], k, d + 1)
                _add_to!(x̄, a * C[k, d + 1], k, o + t - d)
            end
        end
    end
    return nothing
end
_columns_back!(ts, ::Nothing, ::Nothing, C, x, Ȳ, o, r) = nothing

# One lag's pass, `x̄ .+= α y` and `Σ_j x[j] y[j]`, and four lags' passes
# `x̄ .+= Σ_q α_q y_q` and the four sums `Σ_j x[j] y_q[j]`, as native loops.
# A constant input (`x̄` is `nothing`) takes only the sums.
@inline function _back1!(x̄, x, α, y)
    _same_length(y, x)
    acc = zero(promote_type(eltype(x), eltype(y)))
    @inbounds @simd ivdep for i in eachindex(y)
        yi = y[i]
        acc += x[i] * yi
        _add_to!(x̄, α * yi, i)
    end
    return acc
end
@inline function _back4!(x̄, x, α₀, α₁, α₂, α₃, y₀, y₁, y₂, y₃)
    _same_length(x, y₀, y₁, y₂, y₃)
    a₀ = a₁ = a₂ = a₃ = zero(promote_type(eltype(x), eltype(y₀)))
    @inbounds @simd ivdep for i in eachindex(x)
        xi = x[i]
        u₀, u₁, u₂, u₃ = y₀[i], y₁[i], y₂[i], y₃[i]
        a₀ += xi * u₀
        a₁ += xi * u₁
        a₂ += xi * u₂
        a₃ += xi * u₃
        _add_to!(x̄, α₀ * u₀ + α₁ * u₁ + α₂ * u₂ + α₃ * u₃, i)
    end
    return (a₀, a₁, a₂, a₃)
end
Base.@propagate_inbounds _add_to!(x̄, v, i) = (x̄[i] += v; nothing)
Base.@propagate_inbounds _add_to!(x̄, v, k, j) = (x̄[k, j] += v; nothing)
_add_to!(::Nothing, v, idx...) = nothing
_part(::Nothing, r) = nothing
_part(x̄, r) = view(x̄, r)

# == The transform ==

# The input buffer and the lag sums by the transform, checked on the output
# they give with the gain and add input.
function _fft_buffers(
        ::Type{Tp}, kernel, x, history, m, S, start, stop, gain, add
    ) where {Tp}
    X, o = _input_buffer(Tp, kernel, x, history, m, S, start, stop)
    Y = _zeros(x, Tp, stop - start + 1, S)
    _fft_convolve!(Y, kernel, X, o, start, gain, add)
    return Y, X, o
end

# Never for `Direct()`. Without the FFT extension `FFTMethod()` is refused.
_fft_path(::Direct, kernel, ::Type, x) = false
_fft_path(::FFTMethod, kernel, ::Type, x) = _no_fftw()
function _no_fftw()
    throw(
        ArgumentError(
            "FFTMethod() needs the FFTW package: load it with `using FFTW`"
        )
    )
end

# The transform's forward and reverse passes over `Float32` or `Float64`
# buffers, added by the FFTW extension. `_fft_convolve_terms!` adds the sum
# of several lag sums `((kernel, X), ...)`, checked as one.
_fft_convolve!(Y, kernel, X, m, start, gain = true, add = nothing) = _no_fftw()
_fft_convolve_terms!(Y, terms, m, start) = _no_fftw()
_fft_convolve_back!(X̄, k̄, kernel, X, Ȳ, m, start) = _no_fftw()

# Traced code reaches `_fft_path` with the same arrays as primal code, so
# dispatch cannot tell them apart; AD extensions replace this with `false`.
# Inference must not see the constant, or it folds the branch away.
_untraced() = Base.inferencebarrier(true)::Bool

# == Checks, buffers and the output ==

# The checks a convolution call shares with `contributions`; returns the
# buffer eltype, the strata, the history length and the last time.
function _check_conv(kernel, x, gain, add, history, start, stop)
    _check_unwrapped(:x, x)
    _check_unwrapped(:gain, gain)
    _check_unwrapped(:add, add)
    x isa AbstractArray || throw(
        ArgumentError(
            "a Convolution reads a series, a vector over time or a strata × " *
                "time matrix, got $(_describe(x))"
        )
    )
    _check_given(:gain, gain)
    _require_one_based(gain)
    _require_one_based(add)
    S = _nstrata(x)
    m = history === nothing ? 0 : size(history, ndims(history))
    _check_input_history(history, x)
    _check_primary_history(kernel, history)
    _check_kernel_strata(kernel, S)
    _check_strata(:gain, gain, S)
    _check_strata(:add, add, S)
    last = stop === nothing ? _extent(x) : stop
    _check_by_time(:gain, gain, start, last)
    _check_by_time(:add, add, start, last)
    # An explicit `stop` may pass the end of `x`, whose later inputs are
    # zero; the gain and add input must still cover it.
    stop = stop === nothing ?
        _stop(
            stop,
            (:x => _extent(x), :gain => _extent(gain), :add => _extent(add)),
            kernel
        ) : _stop(stop, (:gain => _extent(gain), :add => _extent(add)))
    _check_window(start, stop)
    _check_kernel_times(kernel, stop)
    _check_device(x, (kernel, history, gain, add))
    Tp = float(param_eltype((kernel, x, history, gain, add)))
    return Tp, S, m, stop
end

# A gain or add input as long as the output of a call from a later `start` was
# meant for the outputs, but it is read by time from 1.
_check_by_time(name, x, start, last) = nothing
function _check_by_time(name, x::AbstractArray, start, last)
    n = _extent(x)
    start > 1 && n == last - start + 1 || return nothing
    by_hand = name === :gain ? "gain .* c(x; start = $start)" :
        "c(x; start = $start) .+ add"
    throw(
        DimensionMismatch(
            "$name covers $n times, as many as the output, and the call runs " *
                "to $last: its values are read by time from 1, so pad the " *
                "first $(start - 1), or apply it to the output, `$by_hand`"
        )
    )
end

# Allocates and fills the input buffer and convolves it into the output
# buffer at eltype `Tp` with the set executor; an extension adds methods for
# its own number types.
function _conv_buffers(
        ::Type{Tp}, kernel, x, history, m, S, start, stop
    ) where {Tp}
    return _with_executor() do ex
        _conv_buffers(Tp, ex, kernel, x, history, m, S, start, stop)
    end
end

function _conv_buffers(
        ::Type{Tp}, ex, kernel, x, history, m, S, start, stop
    ) where {Tp}
    X, o = _input_buffer(Tp, kernel, x, history, m, S, start, stop)
    Y = _zeros(x, Tp, stop - start + 1, S)
    _convolve!(ex, Y, kernel, X, o, start)
    return Y, X, o
end

# Row `o + t` holds time `t`. A late `start` leaves the earlier inputs out
# rather than copying them.
function _input_buffer(
        ::Type{Tp}, kernel, x, history, m, S, start, stop
    ) where {Tp}
    lo = clamp(start - _nlags(kernel) + 1, 1 - m, stop + 1)
    o = 1 - lo
    X = _zeros(x, Tp, o + stop, S)
    n = max(o, 0)
    history === nothing || _load_history!(X, history, n)
    _load_input!(X, x, o, stop, lo)
    return X, o
end

# The output in the layout of `x`: the lag sums `Y` scaled by the gain and
# shifted by the add input in the one pass that copies them out. With
# neither it is the copy alone.
_unscaled(gain::Bool, ::Nothing) = gain
_unscaled(gain, add) = false
function _finish(Y, x, gain, add, start)
    _unscaled(gain, add) && return _public(Y, axes(Y, 1), x)
    return _scaled_public(Y, x, gain, add, start)
end
# The same for a `Y` no one reads afterwards, so not the reverse pass's
# cached one: a vector output is `Y`'s one column, scaled in place.
_finish_owned(Y, x, gain, add, start) = _finish(Y, x, gain, add, start)
function _finish_owned(Y::Matrix, x::AbstractVector, gain, add, start)
    out = vec(Y)
    _unscaled(gain, add) && return out
    return _affine_column!(out, Y, gain, add, start)
end
function _scaled_public(Y::Array, x::AbstractVector, gain, add, start)
    return _affine_column!(similar(Y, size(Y, 1)), Y, gain, add, start)
end
# Column 1 of `Y` scaled and shifted into `out`, which may share its memory.
function _affine_column!(out, Y, gain, add, start)
    @inbounds for j in axes(Y, 1)
        out[j] = _affine(gain, add, 1, start + j - 1, Y[j, 1])
    end
    return out
end
function _scaled_public(Y::Array, x::AbstractMatrix, gain, add, start)
    out = similar(Y, size(Y, 2), size(Y, 1))
    @inbounds for j in axes(Y, 1), k in axes(Y, 2)
        t = start + j - 1
        out[k, j] = _affine(gain, add, k, t, Y[j, k])
    end
    return out
end
# Other arrays (device or traced) broadcast over the public copy.
function _scaled_public(Y, x, gain, add, start)
    out = _public(Y, axes(Y, 1), x)
    times = start:(start + size(Y, 1) - 1)
    out .= _tslice(gain, x, times) .* out .+ _tslice(add, x, times)
    return out
end
_tslice(g::Number, x, times) = g
_tslice(::Nothing, x, times) = false
_tslice(g::AbstractVector, ::AbstractVector, times) = view(g, times)
_tslice(g::AbstractVector, ::AbstractMatrix, times) = transpose(view(g, times))
_tslice(g::AbstractMatrix, ::AbstractVector, times) = view(g, 1, times)
_tslice(g::AbstractMatrix, ::AbstractMatrix, times) = view(g, :, times)

_check_input_history(::Nothing, x) = nothing
function _check_input_history(h, x)
    ndims(h) == ndims(x) && _nstrata(h) == _nstrata(x) || throw(
        DimensionMismatch(
            "history is $(summary(h)) but x is $(summary(x)): history " *
                "must have the strata of x"
        )
    )
    return nothing
end

_check_primary_history(kernel, history) = nothing
_check_primary_history(::TimeVarying{Primary}, ::Nothing) = nothing
function _check_primary_history(::TimeVarying{Primary}, history)
    throw(
        ArgumentError(
            "a Primary() kernel has no column for an input before t = 1: " *
                "pass those inputs inside x, not as history " *
                "($(_describe(history)))"
        )
    )
end

# Load the inputs at times `lo` to `stop` into buffer rows `m + lo` on; the
# rows past the end of `x` keep the buffer's zeros.
function _load_input!(X, x::AbstractVector, m, stop, lo = 1)
    f = max(lo, 1)
    stop = min(stop, _extent(x))
    X[(m + f):(m + stop), 1] .= view(x, f:stop)
    return X
end
function _load_input!(X, x::AbstractMatrix, m, stop, lo = 1)
    f = max(lo, 1)
    stop = min(stop, _extent(x))
    X[(m + f):(m + stop), :] .= transpose(view(x, :, f:stop))
    return X
end

# CPU buffers load by loop: a broadcast copy may alias its source, and
# reverse-mode AD cannot give that branch one activity when the input is
# constant. Bounds are checked once, so the loops skip bounds checks.
function _load_input!(X::Array, x::AbstractVector, m, stop, lo = 1)
    f = max(lo, 1)
    stop = min(stop, _extent(x))
    f > stop && return X
    checkbounds(X, (m + f):(m + stop), 1)
    checkbounds(x, f:stop)
    @inbounds for t in f:stop
        X[m + t, 1] = x[t]
    end
    return X
end
function _load_input!(X::Array, x::AbstractMatrix, m, stop, lo = 1)
    f = max(lo, 1)
    stop = min(stop, _extent(x))
    f > stop && return X
    # Explicit axes, not `:`: a `Colon` index breaks trimmed builds.
    checkbounds(X, (m + f):(m + stop), axes(X, 2))
    checkbounds(x, axes(X, 2), f:stop)
    @inbounds for t in f:stop, k in axes(X, 2)
        X[m + t, k] = x[k, t]
    end
    return X
end

# == Series loops ==

# The kernel `c` against stratum `k`'s window ending at buffer row `r`: lag
# `d` reads row `r - d`, and lags past the first row read zeros.
@inline _lag_dot(c, X, k, r) = _tail_dot(c, X, k, r, 0, min(length(c), r) - 1)

# Native loops: at these lengths they are faster than BLAS calls. Under plain
# `Mooncake` AD the extension swaps in BLAS `axpy!`, differentiated by one rule.
@inline function _axpy!(α, x, y)
    _same_length(y, x)
    @inbounds @simd ivdep for i in eachindex(y)
        y[i] += α * x[i]
    end
    return y
end
@inline function _axpy4!(α₀, α₁, α₂, α₃, x₀, x₁, x₂, x₃, y)
    _same_length(y, x₀, x₁, x₂, x₃)
    @inbounds @simd ivdep for i in eachindex(y)
        y[i] += α₀ * x₀[i] + α₁ * x₁[i] + α₂ * x₂[i] + α₃ * x₃[i]
    end
    return y
end

# The message is a constant: a device kernel cannot format the axes into a
# string. The throw sits behind a call, so the check stays branch-light.
@inline _same_length(y, x) = axes(x) == axes(y) || _axpy_mismatch()
@inline function _same_length(y, x₀, x₁, x₂, x₃)
    a = axes(y)
    return (axes(x₀) == a) & (axes(x₁) == a) & (axes(x₂) == a) &
        (axes(x₃) == a) || _axpy_mismatch()
end
@noinline _axpy_mismatch() =
    throw(DimensionMismatch("axpy vectors have different axes"))

# == Strata loops on blocks and devices ==

# A shared kernel gathers one output per index, as any fixed or column kernel
# does on a device: outputs are independent, and neighbouring indices read
# neighbouring rows.
function _convolve!(ex, Y, c, X, m, start)
    S = size(Y, 2)
    work = _work(_ConvLoop(), Y, length(Y) * _nlags(c))
    if c isa AbstractVector || (_gathers(c) && _launches(ex, Y, work))
        _each!(_convolve_output!, ex, Y, length(Y), work, Y, c, X, m, start)
    else
        _each!(_convolve_body!, ex, Y, S, work, Y, c, X, m, start)
    end
    return Y
end

# A fixed or dense time-varying kernel convolves and pulls back on a device,
# so a call on device arrays takes the rule (see `_device_gate`).
const _DeviceReadyConvolution = Convolution{
    <:_DeviceKernel, Direct,
}
_device_ready(::_DeviceReadyConvolution) = true
# Names what keeps a convolution from the rule on device arrays. A device
# call runs the direct method whatever was asked, so `FFTMethod()` there
# takes plain AD and says so.
function _device_whys(c::Convolution{K, M}) where {K, M}
    out = String[]
    M === Direct || push!(
        out,
        "the method, $(nameof(M))(), has no rule on device arrays: " *
            "pass Direct(), the method a device call runs"
    )
    _device_ready(Convolution(c.kernel)) ||
        push!(out, "the kernel, a $(nameof(K)), has no rule on device arrays")
    return out
end

# Whether each output of kernel `c` is one dot of its weights with the
# window it reads, so an output can run on its own.
_gathers(c) = false
_gathers(::Union{AbstractVector, PerStratum, _TVColumns{Secondary}}) = true

# Output `i` of `Y`, in column-major order: row `j` of stratum `k`.
function _convolve_output!(i, Y, c, X, m, start)
    j, k = mod1(i, size(Y, 1)), cld(i, size(Y, 1))
    t = start + j - 1
    @inbounds Y[j, k] = _lag_dot(_output_weights(c, k, t), X, k, m + t)
    return nothing
end
_output_weights(c::AbstractVector, k, t) = c
_output_weights(c::PerStratum, k, t) = view(c.x, k, :)
_output_weights(c::_TVColumns{Secondary}, k, t) = _wcolumn(c, k, t)
# With a kernel over time, strata run inside time: they share a column of
# weights, or read neighbouring ones. Device arrays keep one stratum per index.
function _convolve!(
        ex::Union{Serial, _Current}, Y::Array,
        c::Union{_TVColumns, _TVPerStratum}, X, m, start
    )
    S = size(Y, 2)
    if _by_stratum(1:S, c)
        for k in 1:S
            _convolve_body!(k, Y, c, X, m, start)
        end
        return Y
    end
    work = _work(_ConvLoop(), Y, length(Y) * _nlags(c))
    n = _nblocks(ex, S, work)
    _each!(_convolve_block!, ex, Y, n, work, n, Y, c, X, m, start)
    return Y
end
# One stratum, or a few with a short kernel, run faster one at a time: with an
# index in place of a range, the loop over strata compiles away.
_by_stratum(ks, c) = length(ks) == 1 || length(ks) * _nlags(c) <= 6
function _convolve_block!(b, n, Y, c, X, m, start)
    _strata_forward!(_chunk(b, size(Y, 2), n), Y, c, X, m, start)
    return nothing
end

function _convolve_body!(k, Y, c::PerStratum, X, m, start)
    _convolve_shifted!(
        view(Y, axes(Y, 1), k), view(c.x, k, axes(c.x, 2)),
        view(X, axes(X, 1), k), 1, m + start - 1
    )
    return nothing
end

function _convolve_body!(
        k, Y, c::Union{_TVColumns, _TVPerStratum}, X, m, start
    )
    _strata_forward!(k, Y, c, X, m, start)
    return nothing
end

# A column kernel in Secondary indexing: output time `t` reads its own
# column as a vector, which vectorises when it is contiguous.
function _strata_forward!(ks, Y, c::_TVColumns{Secondary}, X, m, start)
    for j in axes(Y, 1), k in ks
        t = start + j - 1
        @inbounds Y[j, k] = _lag_dot(_wcolumn(c, k, t), X, k, m + t)
    end
    return nothing
end
# A column kernel in Primary indexing: the input at time `σ`, buffer row
# `m + σ`, spreads forward through its own column. There is no history, so
# `σ` starts at 1, and an input after the last column spreads nowhere.
function _strata_forward!(ks, Y, c::_TVColumns{Primary}, X, m, start)
    D = _nlags(c)
    stop = start + size(Y, 1) - 1
    for σ in max(1, start - D + 1):min(stop, _last_column(c)), k in ks
        w = _wcolumn(c, k, σ)
        @inbounds x = X[m + σ, k]
        o = σ - start + 1
        @inbounds @simd ivdep for d in max(0, start - σ):min(
                length(w) - 1, stop - σ
            )
            Y[o + d, k] += w[d + 1] * x
        end
    end
    return nothing
end
# The last input time a `Primary()` kernel has a column for, and the first
# lag at output time `t` whose input has one: guards for the transpose,
# which runs these bodies past the kernel's last column.
_last_column(c::TimeVarying) = _extent(_array(c))
_last_column(c::TimeVarying{<:Any, <:_AnyRagged}) = _ncols(c.x)
_last_column(::TimeVarying{<:Any, <:_Piecewise}) = typemax(Int)
_first_lag(c, t) = 0
_first_lag(c::TimeVarying{Primary}, t) = max(0, t - _last_column(c))

# The column bodies above measured faster for column kernels, this for
# per-stratum ones. Time runs outermost, so the strata read neighbouring
# weights in turn.
function _strata_forward!(ks, Y, c::_TVPerStratum, X, m, start)
    L = _nlags(c)
    for j in axes(Y, 1), k in ks
        t = start + j - 1
        acc = zero(eltype(Y))
        @inbounds for d in _first_lag(c, t):(min(L, m + t) - 1)
            acc += _lagweight(c, k, d, t) * X[m + t - d, k]
        end
        @inbounds Y[j, k] = acc
    end
    return nothing
end

# == Reverse pass ==

# `grads.args` mirror `(x, gain, add, history, start, stop)`.
function pullback!(grads, c::Convolution, ::Run, cache)
    _count_pullback()
    (; gain, add, start, X, Y, o, m, stop) = cache
    x̄, ḡ, ā, h̄ = grads.args
    T = stop - start + 1
    Ȳ = _zeros(X, eltype(X), T, size(X, 2))
    if _unscaled(gain, add)
        _load_input!(Ȳ, grads.y, 0, T)
    else
        _scale_back!(Ȳ, ḡ, ā, grads.y, Y, gain, start)
    end
    X̄ = zero(X)
    k̄ = cotangent(grads.piece, :kernel)
    if cache.fft
        _fft_convolve_back!(X̄, k̄, c.kernel, X, Ȳ, o, start)
    else
        _with_executor(_convolve_back!, X̄, k̄, c.kernel, X, Ȳ, o, start)
    end
    _add_window!(x̄, h̄, X̄, o, m, stop)
    return nothing
end

# On device arrays a shared gain or add cotangent is copied per block and
# summed by `_reduce!`; on the CPU this is one serial pass.
function _scale_back!(Ȳ, ḡ, ā, ȳ, Y, gain, start)
    S = size(Ȳ, 2)
    accs = _accumulators(Serial(), Ȳ, S, S, (; ḡ = _slots(ḡ), ā = _slots(ā)))
    _reduce_blocks!(_scale_back_body!, accs, S, Ȳ, ȳ, Y, gain, start)
    _reduce!(accs)
    return nothing
end
function _scale_back_body!(ks, acc, Ȳ, ȳ, Y, gain, start)
    for j in axes(Ȳ, 1), k in ks
        t = start + j - 1
        @inbounds a = _at(ȳ, k, j)
        @inbounds _add_slot!(acc.ā, a, k, t)
        @inbounds _add_slot!(acc.ḡ, a * Y[j, k], k, t)
        @inbounds Ȳ[j, k] = _at(gain, k, t) * a
    end
    return nothing
end

# The cotangent of an input buffer with row offset `o` into those of `x`
# and of a history of length `m`: the buffer holds the last `max(o, 0)`
# times of the history and `x` from time `max(1 - o, 1)` on.
function _add_window!(x̄, h̄, X̄, o, m, stop)
    n = max(o, 0)
    _add_rows!(x̄, X̄, o, max(1 - o, 1), _within(x̄, stop))
    _add_rows!(h̄, X̄, n - m, m - n + 1, m)
    return nothing
end

# The last time of `stop` that the input of cotangent `x̄` has.
_within(::Nothing, stop) = stop
_within(x̄, stop) = min(stop, _extent(x̄))

# Add buffer rows `o + f` to `o + n` into entries `f` to `n` of the
# public-layout cotangent `x̄`.
_add_rows!(::Nothing, X̄, o, f, n) = nothing
function _add_rows!(x̄::AbstractVector, X̄, o, f, n)
    view(x̄, f:n) .+= view(X̄, (o + f):(o + n), 1)
    return nothing
end
function _add_rows!(x̄::AbstractMatrix, X̄, o, f, n)
    view(x̄, :, f:n) .+= transpose(view(X̄, (o + f):(o + n), :))
    return nothing
end

# The strata run in blocks of the executor `ex`; each block adds the kernel
# cotangent into its own accumulator.
function _convolve_back!(ex, X̄, c̄, c, X, Ȳ, m, start)
    S = size(Ȳ, 2)
    work = _work(_ConvLoop(), X̄, length(Ȳ) * _nlags(c))
    accs = _accumulators(ex, X̄, S, work, (; c̄ = _conv_slots(c̄, c)))
    _reduce_blocks!(_convolve_back_body!, accs, S, X̄, c, X, Ȳ, m, start)
    _reduce!(accs)
    return nothing
end
function _convolve_back_body!(ks, acc, X̄, c, X, Ȳ, m, start)
    if _by_stratum(ks, c)
        for k in ks
            _strata_back!(k, X̄, _own(acc.c̄), c, X, Ȳ, m, start)
        end
    else
        _strata_back!(ks, X̄, _own(acc.c̄), c, X, Ȳ, m, start)
    end
    return nothing
end
# Each stratum writes only its own rows of a per-stratum kernel's
# cotangent, fixed (S × L) or time-varying (S × L × T), so blocks share it
# rather than each holding a copy of every stratum's.
_conv_slots(c̄, c) = c̄
function _conv_slots(
        c̄,
        c::Union{
            PerStratum,
            TimeVarying{<:Any, <:PerStratum},
            TimeVarying{<:Any, <:_Piecewise{<:PerStratum}},
        }
    )
    return _Owned(c̄)
end

# One fused pass per lag: the kernel cotangent's dot product and the input
# cotangent's update together, the reverse of `_convolve_shifted!`.
function _convolve_series_back!(X̄k, c̄, c, Xk, ȳ, m, start)
    T = length(ȳ)
    for d in 0:(length(c) - 1)
        j0 = max(1, d + 2 - m - start)
        j0 > T && break
        o = m + start - 1 - d
        cd = c[d + 1]
        acc = zero(promote_type(eltype(ȳ), eltype(Xk)))
        @inbounds @simd ivdep for j in j0:T
            a = ȳ[j]
            acc += a * Xk[o + j]
            X̄k === nothing || (X̄k[o + j] += cd * a)
        end
        add_cotangent!(c̄, acc, d + 1)
    end
    return nothing
end

function _strata_back!(ks, X̄, c̄, c::AbstractVector, X, Ȳ, m, start)
    for k in ks
        _convolve_series_back!(
            view(X̄, :, k), c̄, c, view(X, :, k), view(Ȳ, :, k), m, start
        )
    end
    return nothing
end

function _strata_back!(ks, X̄, c̄, c::PerStratum, X, Ȳ, m, start)
    C̄ = cotangent(c̄, :x)
    for k in ks
        _convolve_series_back!(
            view(X̄, :, k), C̄ === nothing ? nothing : view(C̄, k, :),
            view(c.x, k, :), view(X, :, k), view(Ȳ, :, k), m, start
        )
    end
    return nothing
end

# A column kernel's cotangent is added through the column mirror
# `_wcolumn(c̄, c, k, τ)`, `nothing` when the kernel is constant. The
# mirror, the inputs and their cotangent are distinct arrays (`ivdep`).
function _strata_back!(ks, X̄, c̄, c::_TVColumns{Secondary}, X, Ȳ, m, start)
    for j in axes(Ȳ, 1), k in ks
        t = start + j - 1
        w = _wcolumn(c, k, t)
        w̄ = _wcolumn(c̄, c, k, t)
        @inbounds a = Ȳ[j, k]
        _tail_back!(w̄, X̄, w, X, a, k, m + t, 0, min(length(w), m + t) - 1)
    end
    return nothing
end

function _strata_back!(ks, X̄, c̄, c::_TVColumns{Primary}, X, Ȳ, m, start)
    D = _nlags(c)
    stop = start + size(Ȳ, 1) - 1
    for σ in max(1, start - D + 1):min(stop, _last_column(c)), k in ks
        w = _wcolumn(c, k, σ)
        w̄ = _wcolumn(c̄, c, k, σ)
        o = σ - start + 1
        @inbounds x = X[m + σ, k]
        acc = zero(eltype(X̄))
        @inbounds @simd ivdep for d in max(0, start - σ):min(
                length(w) - 1, stop - σ
            )
            ȳ = Ȳ[o + d, k]
            _add_at!(w̄, ȳ * x, d + 1)
            acc += w[d + 1] * ȳ
        end
        @inbounds X̄[m + σ, k] += acc
    end
    return nothing
end

# Time runs outermost, as in the forward pass.
function _strata_back!(ks, X̄, c̄, c::_TVPerStratum, X, Ȳ, m, start)
    L = _nlags(c)
    for j in axes(Ȳ, 1), k in ks
        _lag_back!(X̄, c̄, c, X, Ȳ, m, start, L, j, k)
    end
    return nothing
end
@inline function _lag_back!(X̄, c̄, c, X, Ȳ, m, start, L, j, k)
    t = start + j - 1
    @inbounds a = Ȳ[j, k]
    @inbounds for d in _first_lag(c, t):(min(L, m + t) - 1)
        r = m + t - d
        _add_lagweight!(c̄, c, a * X[r, k], k, d, t)
        X̄[r, k] += _lagweight(c, k, d, t) * a
    end
    return nothing
end

# == contributions ==

@doc raw"""
Return the terms of a [`Convolution`](@ref) before its sum over lags,

```math
c_{t,i,l} = \gamma_{t,i}\, k_{i,l}(t)\, x_{t-l,i},
\qquad l = 0, \dots, L - 1, \quad t = t_0, \dots, t_1,
```

in the notation of [`Convolution`](@ref), so that
``\sum_l c_{t,i,l} + a_{t,i} = y_{t,i}``.
The output is `L × T` for a single series and `S × L × T` for `S` strata,
lag 0 first, with a column per output time ``t``.

With `indexing = Primary()` a column holds the terms of one input time
``s``,

```math
d_{s,i,l} = c_{s+l,i,l},
\qquad s = t_0, \dots, \min(t_1, n),
```

with ``n`` the length of `x`, and a term whose output time ``s + l`` is
after `stop` is zero.
`stop = n + L - 1` gives every term of the inputs from `start`.

A kernel computed from coefficients needs them only up to `stop`, which
is the length of `x` when left out; terms that land later are zero.

# Arguments
- `c`: the convolution, or its [`ComposableRecurrences.NoAdjoint`](@ref).
- `x`: the inputs, as in a call of `c`.

# Keyword Arguments
- `gain`, `history`, `start`, `stop`: as in a call of `c`.
- `indexing`: the time a column belongs to,
  [`ComposableRecurrences.Secondary()`](@ref ComposableRecurrences.Secondary)
  (the default) for the output's or
  [`ComposableRecurrences.Primary()`](@ref ComposableRecurrences.Primary)
  for the input's.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
c = Convolution([0.5, 0.3, 0.2])
x = [1.0, 2.0, 4.0, 8.0]
by_output = CR.contributions(c, x)
by_input = CR.contributions(c, x; indexing = CR.Primary())
vec(sum(by_output; dims = 1)) ≈ c(x), by_output[:, 4], by_input[:, 4]

# output

(true, [4.0, 1.2, 0.4], [4.0, 0.0, 0.0])
```
"""
@inline function contributions(
        c::Union{Convolution, NoAdjoint{<:Convolution}}, x; gain = true,
        history = nothing, start = 1, stop = nothing,
        indexing::Union{Primary, Secondary} = Secondary()
    )
    return _contributions(
        _route_op(c), c, x; gain, history, start, stop, indexing
    )
end

@doc raw"""
Return the entries of a table held by input time,

```math
d_{s,i,l} = K_{i,l,s} \, [s + l \le \text{stop}],
\qquad s = t_0, \dots, \min(t_1, n).
```

It keeps the terms reported by `stop`, so an observed table is cut as
`contributions(c, x; indexing = Primary(), stop)` cuts the expected one.
It is that call for `c = Convolution(TimeVarying(K, Primary()))` and `x`
all ones, and is differentiable in `K`.

# Arguments
- `K`: the table, `L × n` or `S × L × n` for `S` strata, lag 0 first.

# Keyword Arguments
- `start`: the first input time kept, `1` by default.
- `stop`: the last time a term may be reported, `n` by default.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
K = [1.0 2.0 3.0 4.0; 5.0 6.0 7.0 8.0]
CR.contributions(K; stop = 3)

# output

2×3 Matrix{Float64}:
 1.0  2.0  3.0
 5.0  6.0  0.0
```
"""
function contributions(
        K::AbstractArray{<:Number}; start::Integer = 1, stop = nothing
    )
    return _table_contributions(identity, K; start, stop)
end

@doc raw"""
The entries of the table `K` held by input time, as
[`contributions`](@ref ComposableRecurrences.contributions)`(K; start, stop)`
gives them, from the convolution `wrap(c)`.
`wrap = identity` takes the rule of `c`, and `wrap = NoAdjoint` takes plain
AD of the same convolution.

# Arguments
- `wrap`: applied to the convolution of the table, `identity` or
  [`ComposableRecurrences.NoAdjoint`](@ref).
- `K`: the table, `L × n` or `S × L × n` for `S` strata, lag 0 first.

# Keyword Arguments
- `start`: the first input time kept.
- `stop`: the last time a term may be reported, or `nothing` for `n`.
"""
function _table_contributions(wrap, K; start::Integer = 1, stop = nothing)
    x = _table_inputs(K)
    covered = _table_covers(K, stop)
    c = wrap(Convolution(TimeVarying(_table_kernel(covered), Primary())))
    return contributions(c, x; indexing = Primary(), start, stop)
end

@doc raw"""
The table `K` with zero columns after its last input time up to `stop`,
so its kernel covers the call's times.

# Arguments
- `K`: an `L × n` or `S × L × n` table.
- `stop`: the last time of the call, or `nothing` for `n`.
"""
function _table_covers(K, stop)
    n = size(K, ndims(K))
    return stop === nothing || stop <= n ? K : _cover_times(K, stop)
end

@doc raw"""
The kernel weights of the table `K`: `K` itself, or `PerStratum(K)` for one
table per stratum.

# Arguments
- `K`: an `L × n` or `S × L × n` table.
"""
_table_kernel(K::AbstractMatrix) = K
_table_kernel(K::AbstractArray{<:Any, 3}) = PerStratum(K)

@doc raw"""
Inputs of one for each input time of the table `K`, one series per stratum.

# Arguments
- `K`: an `L × n` or `S × L × n` table.
"""
_table_inputs(K::AbstractMatrix) = fill!(similar(K, Bool, size(K, 2)), true)
function _table_inputs(K::AbstractArray{<:Any, 3})
    return fill!(similar(K, Bool, size(K, 1), size(K, 3)), true)
end

@inline function _contributions(
        c::Convolution, route, x; gain = true, history = nothing, start = 1,
        stop = nothing, indexing::Union{Primary, Secondary} = Secondary()
    )
    c.kernel isa Moving && throw(
        ArgumentError(
            "contributions has one term for each lag of a stratum's own " *
                "series, and a Moving kernel reads every stratum's"
        )
    )
    op = _reroute(route, _Contributions(c, indexing))
    return adjoint_call(op, x, gain, _seed_history(history, x), start, stop)
end

# `contributions` routes through the rules as an operator of its own, with
# positional arguments `(x, gain, history, start, stop)`. `I` is the time a
# column belongs to: the output's (`Secondary`) or the input's (`Primary`).
struct _Contributions{C <: Convolution, I <: Union{Primary, Secondary}} <:
    AbstractOperator
    c::C
    indexing::I
end
_device_ready(op::_Contributions) = _device_ready(Convolution(op.c.kernel))
_device_whys(op::_Contributions) = _device_whys(Convolution(op.c.kernel))

# The column of output row `j`'s term at lag `d` among `n` columns, or 0 for
# a term the layout does not hold: by input time it is `d` columns back.
_term_column(::Secondary, j, d, n) = j
_term_column(::Primary, j, d, n) = ifelse(d < j <= n + d, j - d, 0)
# By input time the columns stop with the inputs.
_term_columns(::Secondary, x, start, stop) = stop - start + 1
function _term_columns(::Primary, x, start, stop)
    return max(min(stop, _extent(x)) - start + 1, 0)
end

function _run_forward(op::_Contributions, x, gain, history, start, stop)
    kernel = op.c.kernel
    Tp, S, m, stop = _check_conv(kernel, x, gain, nothing, history, start, stop)
    C, X, o = _contributions_buffers(
        Tp, kernel, x, gain, history, m, S, start, stop, op.indexing
    )
    return C, (; gain = _tape(gain), start, stop, X, o, m)
end

function _contributions_buffers(
        ::Type{Tp}, kernel, x, gain, history, m, S, start, stop, ix
    ) where {Tp}
    return _with_executor() do ex
        _contributions_buffers(
            Tp, ex, kernel, x, gain, history, m, S, start, stop, ix
        )
    end
end

function _contributions_buffers(
        ::Type{Tp}, ex, kernel, x, gain, history, m, S, start, stop, ix
    ) where {Tp}
    X, o = _input_buffer(Tp, kernel, x, history, m, S, start, stop)
    T = stop - start + 1
    n = _term_columns(ix, x, start, stop)
    L = _nlags(kernel)
    C = x isa AbstractVector ? _zeros(x, Tp, L, n) : _zeros(x, Tp, S, L, n)
    _contribute!(ex, C, kernel, X, gain, o, start, T, ix)
    return C, X, o
end

# On a device each entry of `C` runs as its own index; on the CPU each
# stratum is one index of the executor loop.
function _contribute!(ex, C, kernel, X, gain, m, start, T, ix)
    if _on_gpu(C)
        length(C) == 0 && return C
        _each!(
            _contribute_cell!, ex, C, length(C), typemax(Int),
            C, kernel, X, gain, m, start, T, ix
        )
        return C
    end
    work = _work(_ConvLoop(), C, length(C))
    _each!(
        _contributions_body!, ex, C, size(X, 2), work, C, kernel, X, gain, m,
        start, T, ix
    )
    return C
end

function _contribute_cell!(idx, C, kernel, X, gain, m, start, T, ix::Secondary)
    S = size(X, 2)
    L = size(C, ndims(C) - 1)
    k, rem = C isa AbstractMatrix ? (1, idx - 1) :
        (mod1(idx, S), (idx - 1) ÷ S)
    d = rem % L
    j = rem ÷ L + 1
    t = start + j - 1
    if d < m + t && d >= _first_lag(kernel, t)
        @inbounds C[idx] = _at(gain, k, t) * _lagweight(kernel, k, d, t) *
            X[m + t - d, k]
    end
    return nothing
end

function _contribute_cell!(idx, C, kernel, X, gain, m, start, T, ix::Primary)
    S = size(X, 2)
    L = size(C, ndims(C) - 1)
    k, rem = C isa AbstractMatrix ? (1, idx - 1) :
        (mod1(idx, S), (idx - 1) ÷ S)
    d = rem % L
    col = rem ÷ L + 1
    j = col + d
    if j <= T
        t = start + j - 1
        if d < m + t && d >= _first_lag(kernel, t)
            @inbounds C[idx] = _at(gain, k, t) * _lagweight(kernel, k, d, t) *
                X[m + t - d, k]
        end
    end
    return nothing
end

# Stratum `k`'s terms over `T` output times: lag `d` at output row `j` reads
# buffer row `m + t - d`, and rows before the buffer are zero inputs.
function _contributions_body!(k, C, kernel, X, gain, m, start, T, ix)
    L = size(C, ndims(C) - 1)
    n = size(C, ndims(C))
    for j in 1:T
        t = start + j - 1
        g = _at(gain, k, t)
        @inbounds for d in 0:(min(L, m + t) - 1)
            col = _term_column(ix, j, d, n)
            col == 0 && continue
            v = g * _lagweight(kernel, k, d, t) * X[m + t - d, k]
            _setcell!(C, v, k, d + 1, col)
        end
    end
    return nothing
end

Base.@propagate_inbounds _setcell!(C::AbstractMatrix, v, k, i, j) = (
    C[i, j] = v; nothing
)
Base.@propagate_inbounds _setcell!(C::AbstractArray{<:Any, 3}, v, k, i, j) = (
    C[k, i, j] = v; nothing
)
Base.@propagate_inbounds _cell(C::AbstractMatrix, k, i, j) = C[i, j]
Base.@propagate_inbounds _cell(C::AbstractArray{<:Any, 3}, k, i, j) = C[k, i, j]

# Stratum `k`'s weight on lag `d` at output time `t`, and its cotangent: a
# `Primary()` kernel reads the column of the input's time `t - d`.
Base.@propagate_inbounds _lagweight(c::AbstractVector, k, d, t) = c[d + 1]
Base.@propagate_inbounds _lagweight(c::PerStratum, k, d, t) = c.x[k, d + 1]
Base.@propagate_inbounds function _lagweight(c::TimeVarying, k, d, t)
    return _weight(c, k, k, d + 1, _lagcolumn(c, t, d))
end
_lagcolumn(c, t, d) = t
_lagcolumn(::TimeVarying{Primary}, t, d) = t - d
_add_lagweight!(c̄, c::AbstractVector, v, k, d, t) = add_cotangent!(
    c̄, v, d + 1
)
function _add_lagweight!(c̄, c::PerStratum, v, k, d, t)
    return add_cotangent!(cotangent(c̄, :x), v, k, d + 1)
end
Base.@propagate_inbounds function _add_lagweight!(
        c̄, c::TimeVarying, v, k, d, t
    )
    return _add_weight!(c̄, c, v, k, k, d + 1, _lagcolumn(c, t, d))
end

# Each term's cotangent goes to its weight, its input and the gain.
function pullback!(grads, op::_Contributions, ::Run, cache)
    _count_pullback()
    (; gain, start, stop, X, o, m) = cache
    x̄, ḡ, h̄ = grads.args
    kernel = op.c.kernel
    k̄ = cotangent(cotangent(grads.piece, :c), :kernel)
    C̄ = grads.y
    X̄ = zero(X)
    _with_executor(
        _contributions_back!, X̄, k̄, ḡ, kernel, X, C̄, gain, o, start, stop,
        op.indexing
    )
    _add_window!(x̄, h̄, X̄, o, m, stop)
    return nothing
end

function _contributions_back!(
        ex, X̄, k̄, ḡ, kernel, X, C̄, gain, o, start, stop, ix
    )
    S = size(X, 2)
    T = stop - start + 1
    L = _nlags(kernel)
    work = _work(_ConvLoop(), X̄, S * max(T, 1) * max(L, 1))
    slots = (; k̄ = _conv_slots(k̄, kernel), ḡ = _slots(ḡ))
    accs = _accumulators(ex, X̄, S, work, slots)
    _reduce_blocks!(
        _contributions_back_body!, accs, S, X̄, kernel, X, C̄, gain, o, start,
        stop, ix
    )
    _reduce!(accs)
    return nothing
end

function _contributions_back_body!(
        ks, acc, X̄, kernel, X, C̄, gain, o, start, stop, ix
    )
    L = _nlags(kernel)
    n = size(C̄, ndims(C̄))
    k̄ = _own(acc.k̄)
    ḡ = _own(acc.ḡ)
    for k in ks, j in 1:(stop - start + 1)
        t = start + j - 1
        g = _at(gain, k, t)
        acc_g = zero(eltype(X̄))
        for d in _first_lag(kernel, t):(min(L, o + t) - 1)
            r = o + t - d
            col = _term_column(ix, j, d, n)
            col == 0 && continue
            @inbounds a = _cell(C̄, k, d + 1, col)
            @inbounds w = _lagweight(kernel, k, d, t)
            @inbounds x = X[r, k]
            acc_g += a * w * x
            @inbounds _add_lagweight!(k̄, kernel, g * a * x, k, d, t)
            @inbounds X̄[r, k] += g * w * a
        end
        _add_slot!(ḡ, acc_g, k, t)
    end
    return nothing
end
