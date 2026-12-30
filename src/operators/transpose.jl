# The transpose of a convolution runs the convolution's bodies with the roles
# of their inputs and outputs swapped.
struct _TransposedConvolution{C <: Convolution} <: AbstractOperator
    c::C
end

@doc raw"""
Return the transpose of the convolution `c`, also written `c'`: a sum that
reads the series forward from each time rather than back from it,

```math
z_{\sigma,i} = \sum_{l=0}^{L-1} k_{i,l}(\sigma)\, x_{\sigma+l,i},
\qquad \sigma = t_0, \dots, t_1,
```

for a [`ComposableRecurrences.Primary`](@ref) or fixed kernel, in the
notation of [`Convolution`](@ref): if `c` without a gain or add input
computes ``y = A u``, the transpose computes ``z = A^\top x``.
A [`ComposableRecurrences.Secondary`](@ref) kernel (the default for a
[`TimeVarying`](@ref) kernel) weights ``x_{\sigma+l,i}`` by
``k_{i,l}(\sigma + l)``, the column of the time it reads.
`c'` is the same operator, and the transpose of the transpose is `c`.

Called as `transpose(c)(x; tail = nothing, start = 1, stop)`, it covers
the absolute times `start:stop`:

  - `x`: the series, length `n` or `S × n`, read at absolute time `t`.
  - `tail`: the series after `t = n`, oldest first (any length `m`, or
    `S × m`); later values are zero.
    A series extended by its last value is `tail = fill(x[end], L - 1)`.
  - `start`: the first time; `1` by default.
  - `stop`: the last time; `n` by default, where a kernel over more times
    than the series and its tail is an error.
    It may pass `n + m`, where the series is zero, so an output that reads
    only those times is zero.

The output has the layout of `x` and length `stop - start + 1`.
A `Primary()` kernel covers times up to `stop`, and any other
`TimeVarying` kernel the last time it reads, `min(stop + L - 1, n + m)`.

It takes the direct method whatever the method of `c`.

With FillArrays loaded, a constant series (`Fill`, `Ones`) of a fixed kernel
takes the cumulative sum of the kernel at the lags it still covers, in a time
that follows the kernel and the series once and not their product; the
constant series follows Jessica Cox's WrenOpt (JuliaBayes/Wren.jl).

# Examples
```jldoctest
using ComposableRecurrences
c = Convolution([0.5, 0.25, 0.25])
c'([1.0, 2.0, 4.0, 8.0])

# output

4-element Vector{Float64}:
 2.0
 4.0
 4.0
 4.0
```
"""
Base.transpose(c::Convolution) = _TransposedConvolution(c)
Base.adjoint(c::Convolution) = transpose(c)
Base.transpose(t::_TransposedConvolution) = t.c
Base.adjoint(t::_TransposedConvolution) = t.c

@inline function _invoke(
        t::_TransposedConvolution, route, x; tail = nothing, start = 1,
        stop = nothing
    )
    return _transposed(t, route, x, tail, start, stop)
end
@inline function _transposed(t, route, x, tail, start, stop)
    x, tail = _number_array(:x, x), _number_array(:tail, tail)
    return adjoint_call(route, x, tail, start, stop)
end

function forward(
        t::_TransposedConvolution, ::Run, x; tail = nothing, start = 1,
        stop = nothing
    )
    x, tail = _number_array(:x, x), _number_array(:tail, tail)
    return _run_forward(t, x, tail, start, stop)
end

# Without a rule, numbers that do not vectorise take the gather body: a fixed
# kernel's transpose is its convolution with the kernel reversed, read `L - 1`
# times later.
function _primal(t::_TransposedConvolution, x, tail, start, stop)
    kernel = t.c.kernel
    Tp, S, n, stop, last = _check_transpose(kernel, x, tail, start, stop)
    kernel isa _FixedKernel && _conv_path(Tp, kernel, x) isa _Gathered ||
        return first(_run_forward(t, x, tail, start, stop))
    L = _nlags(kernel)
    series = _padded(x, tail, stop + L - 1)
    return _convolve_public(
        _Gathered(), Tp, _oldest_first(kernel), series, true, nothing,
        nothing, 0, S, start + L - 1, stop + L - 1
    )
end

# The convolution's reverse body with the series `A` as its output cotangent.
# Its inputs enter only the kernel's cotangent, `nothing` here, so `Z` stands
# in for them; a body that reads its inputs otherwise must not be called so.
function _run_forward(t::_TransposedConvolution, x, tail, start, stop)
    kernel = t.c.kernel
    Tp, S, n, stop, last = _check_transpose(kernel, x, tail, start, stop)
    A = _zeros(x, Tp, max(last - start + 1, 0), S)
    _load_input!(A, x, 1 - start, min(n, last), start)
    tail === nothing ||
        _load_input!(A, tail, n + 1 - start, last - n, start - n)
    o = 1 - clamp(start - _nlags(kernel) + 1, 1, last + 1)
    rows = o + _transposed_rows(kernel, last, stop)
    Z = _zeros(x, Tp, rows, S)
    _transpose_convolve!(Tp, Z, kernel, A, o, start, stop)
    out = _public(Z, (o + start):(o + stop), x)
    return out, (; A, n, o, start, stop, last, rows)
end

function _transpose_convolve!(
        ::Type{Tp}, Z, kernel, A, o, start, stop
    ) where {Tp}
    _with_executor(_convolve_back!, Z, nothing, kernel, Z, A, o, start)
    return Z
end

# The convolution's forward body takes the output cotangent back to the
# series; its reverse body gives the kernel's.
function pullback!(grads, t::_TransposedConvolution, ::Run, cache)
    _count_pullback()
    (; A, n, o, start, stop, last, rows) = cache
    x̄, t̄ = grads.args
    kernel = t.c.kernel
    Z̄ = _zeros(A, eltype(A), rows, size(A, 2))
    _load_input!(Z̄, grads.y, o + start - 1, stop - start + 1)
    Ā = zero(A)
    k̄ = cotangent(cotangent(grads.piece, :c), :kernel)
    _with_executor(_transposed_back!, Ā, k̄, kernel, Z̄, A, o, start)
    _add_rows!(x̄, Ā, 1 - start, start, min(n, last))
    _add_rows!(t̄, Ā, n + 1 - start, max(start - n, 1), last - n)
    return nothing
end

# A kernel may take both in one pass.
@doc raw"""
Compute the series' cotangent `Ā` from the convolution's forward body, then
the kernel's `k̄` from its reverse body.
"""
function _transposed_back!(ex, Ā, k̄, kernel, Z̄, A, o, start)
    return _transposed_split!(ex, Ā, k̄, kernel, Z̄, A, o, start)
end
@doc raw"""
Compute the series' cotangent and then the kernel's in two separate passes.
"""
function _transposed_split!(ex, Ā, k̄, kernel, Z̄, A, o, start)
    _convolve!(ex, Ā, kernel, Z̄, o, start)
    k̄ === nothing || _convolve_back!(ex, zero(Z̄), k̄, kernel, Z̄, A, o, start)
    return nothing
end

@doc raw"""
Return the series and tail joined, with zeros after them up to time `N`.
"""
function _padded(x, tail, N)
    E = promote_type(eltype(x), tail === nothing ? Bool : eltype(tail))
    X = x isa AbstractVector ? _zeros(x, E, N) : _zeros(x, E, size(x, 1), N)
    n = _extent(x)
    m = tail === nothing ? 0 : min(_extent(tail), N - n)
    selectdim(X, ndims(X), 1:min(n, N)) .= selectdim(x, ndims(x), 1:min(n, N))
    m > 0 && (
        selectdim(X, ndims(X), (n + 1):(n + m)) .=
            selectdim(tail, ndims(tail), 1:m)
    )
    return X
end

@doc raw"""
Check a transposed call's arguments and return the buffer eltype, the
strata, the series length, the last output time and the last series time
read.
"""
function _check_transpose(kernel, x, tail, start, stop)
    _check_unwrapped(:x, x)
    _check_unwrapped(:tail, tail)
    S = _nstrata(x)
    n = _extent(x)
    m = 0
    if tail !== nothing
        ndims(tail) == ndims(x) && _nstrata(tail) == _nstrata(x) || throw(
            DimensionMismatch(
                "tail is $(summary(tail)) but x is $(summary(x)): tail " *
                    "must have the strata of x"
            )
        )
        Base.require_one_based_indexing(tail)
        m = size(tail, ndims(tail))
    end
    _check_kernel_strata(kernel, S)
    if stop === nothing
        stop = n
        _check_kernel_ends(kernel, n + m)
    end
    _check_window(start, stop)
    # Times past the end of `x` and `tail` read zeros, so outputs that read
    # only those are zero.
    last = min(stop + _nlags(kernel) - 1, n + m)
    _check_transposed_times(kernel, stop, last)
    _check_device(x, (kernel, tail))
    Tp = float(param_eltype((kernel, x, tail)))
    return Tp, S, n, stop, last
end

# A computed kernel's rows are set by its bodies.
@doc raw"""
Return the rows the bodies fill and read for the outputs, past `stop` for
most kernels.
"""
_transposed_rows(kernel, last, stop) = max(last, stop)
# A `Primary()` kernel's column is the time of the output; any other's is
# the time it reads.
@doc raw"""
Check that the kernel has a column for every time a transposed call reads.
"""
function _check_transposed_times(kernel, stop, last)
    return _check_kernel_times(kernel, _is_primary(kernel) ? stop : last)
end

_is_primary(kernel) = kernel isa TimeVarying{Primary}

# Its forward pass and pullback run the convolution's bodies, so it takes
# the rule on a device when the convolution does.
_device_ready(t::_TransposedConvolution) = _device_ready(t.c)
