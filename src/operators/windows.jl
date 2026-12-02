@doc raw"""
Sum `x` over consecutive windows along dimension `dims`, the first from
time 1 and each later one from the time after the end before it,

```math
s_v = \sum_{t = e_{v - 1} + 1}^{e_v} x_t, \qquad e_0 = 0,
```

with ``e_v`` = `ends[v]` clamped to `0:n`, ``n`` the length of `x` along
`dims`.
With `mean = true` each sum is over the window's number of days,
``s_v / \max(e_v - e_{v-1}, 1)``, so an empty window gives zero.
A matrix gives its sums in place of dimension `dims`.
It is differentiable in `x`, with a reverse pass that adds each window's
cotangent to its times.
[`ComposableRecurrences.window_spread`](@ref) is its transpose.

# Arguments
- `x`: a vector, or a matrix with time along `dims`.
- `ends`: the last time of each window; one not after the end before it
  gives an empty window, whose sum is zero, and the next window starts
  after it, so a time can fall in more than one window.
- `dims`: the dimension of `x` that is time; the last by default.
- `mean`: whether to divide each sum by its window's number of days.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
daily = [1.0, 2.0, 3.0, 4.0, 5.0, 6.0]
CR.window_sums(daily, [2, 5, 5, 8])

# output

4-element Vector{Float64}:
  3.0
 12.0
  0.0
  6.0
```
"""
function window_sums(
        x::AbstractVecOrMat, ends::AbstractVector{<:Integer};
        dims::Integer = ndims(x), mean::Bool = false
    )
    _check_time_dim(x, dims)
    weight = _window_weight(mean)
    return _WindowSums(ends, size(x, dims), Int(dims), nothing, weight)(x)
end

@doc raw"""
Sum `x` along dimension `dims` over windows given by their first and last
times, which may leave gaps between them or overlap,

```math
s_v = \sum_{t = a_v}^{b_v} x_t,
```

with ``a_v`` = `starts[v]` and ``b_v`` = `stops[v]`, each window cut to the
times `1:n` of `x` along `dims`.
With `mean = true` each sum is over the window's number of days in `1:n`,
so an empty window gives zero; `window_sums(ones(n), starts, stops)` gives
those numbers.
A matrix gives its sums in place of dimension `dims`.
It is differentiable in `x`.
[`ComposableRecurrences.window_spread`](@ref) is its transpose.

# Arguments
- `x`: a vector, or a matrix with time along `dims`.
- `starts`: the first time of each window.
- `stops`: the last time of each window; one before its start gives an
  empty window, whose sum is zero.
- `dims`: the dimension of `x` that is time; the last by default.
- `mean`: whether to divide each sum by its window's number of days.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
daily = [1.0, 2.0, 3.0, 4.0, 5.0, 6.0]
# A gap after the first window, then two windows that share day 5.
sums = CR.window_sums(daily, [1, 4, 5], [2, 5, 7])
means = CR.window_sums(daily, [1, 4, 5], [2, 5, 7]; mean = true)
sums, means

# output

([3.0, 9.0, 11.0], [1.5, 4.5, 5.5])
```
"""
function window_sums(
        x::AbstractVecOrMat, starts::AbstractVector{<:Integer},
        stops::AbstractVector{<:Integer}; dims::Integer = ndims(x),
        mean::Bool = false
    )
    _check_time_dim(x, dims)
    _check_spans(starts, stops)
    weight = _window_weight(mean)
    return _WindowSums(stops, size(x, dims), Int(dims), starts, weight)(x)
end

@doc raw"""
Spread a value of each window over the times of that window, along
dimension `dims`, as the transpose of
[`ComposableRecurrences.window_sums`](@ref),

```math
y_t = \sum_{v \,:\, a_v \le t \le b_v} s_v, \qquad t = 1, \dots, n,
```

with ``a_v`` = `starts[v]` and ``b_v`` = `stops[v]`, each window cut to
`1:n`.
A time in no window gives zero, and one in several windows the sum of
their values.
A matrix gives its times in place of dimension `dims`.
It is differentiable in `s`, with a reverse pass that sums each window's
cotangents.

# Arguments
- `s`: a value for each window: a vector, or a matrix with the windows
  along `dims`.
- `starts`: the first time of each window.
- `stops`: the last time of each window; one before its start gives an
  empty window.
- `n`: the number of times.
- `dims`: the dimension of `s` that holds the windows; the last by default.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
# A value for each of three windows, with a gap after the first and two
# windows that share day 5.
CR.window_spread([1.0, 2.0, 3.0], [1, 4, 5], [2, 5, 7], 7)

# output

7-element Vector{Float64}:
 1.0
 1.0
 0.0
 2.0
 5.0
 3.0
 3.0
```
"""
function window_spread(
        s::AbstractVecOrMat, starts::AbstractVector{<:Integer},
        stops::AbstractVector{<:Integer}, n::Integer;
        dims::Integer = ndims(s)
    )
    _check_time_dim(s, dims)
    _check_spans(starts, stops)
    _check_windows(s, dims, stops)
    return WindowSpread(_WindowSums(stops, Int(n), Int(dims), starts))(s)
end

@doc raw"""
Spread a value of each consecutive window over its times, along dimension
`dims`, as the transpose of `window_sums(x, ends)`,

```math
y_t = \sum_{v \,:\, e_{v - 1} < t \le e_v} s_v, \qquad e_0 = 0,
```

with ``e_v`` = `ends[v]` clamped to `0:n`.

# Arguments
- `s`: a value for each window: a vector, or a matrix with the windows
  along `dims`.
- `ends`: the last time of each window, as in `window_sums(x, ends)`.
- `n`: the number of times.
- `dims`: the dimension of `s` that holds the windows; the last by default.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
CR.window_spread([1.0, 2.0], [2, 5], 6)

# output

6-element Vector{Float64}:
 1.0
 1.0
 2.0
 2.0
 2.0
 0.0
```
"""
function window_spread(
        s::AbstractVecOrMat, ends::AbstractVector{<:Integer}, n::Integer;
        dims::Integer = ndims(s)
    )
    _check_time_dim(s, dims)
    _check_windows(s, dims, ends)
    return WindowSpread(_WindowSums(ends, Int(n), Int(dims)))(s)
end

@doc raw"""
Throw unless `dims` is a dimension of `x`.

# Arguments
- `x`: the array.
- `dims`: the dimension that holds time or windows.
"""
function _check_time_dim(x, dims)
    1 <= dims <= ndims(x) || throw(
        ArgumentError(
            "dims ($dims) must be a dimension of x, which has $(ndims(x))"
        )
    )
    return nothing
end

@doc raw"""
Throw unless `starts` and `stops` give the same number of windows.

# Arguments
- `starts`, `stops`: the first and last times of each window.
"""
function _check_spans(starts, stops)
    length(starts) == length(stops) || throw(
        ArgumentError(
            "starts and stops give the windows' first and last times, so " *
                "they have the same length; got $(length(starts)) and " *
                "$(length(stops))"
        )
    )
    return nothing
end

@doc raw"""
Throw unless `s` holds one value for each window along `dims`.

# Arguments
- `s`: the values of the windows.
- `dims`: the dimension of `s` that holds the windows.
- `stops`: the last time of each window.
"""
function _check_windows(s, dims, stops)
    size(s, dims) == length(stops) || throw(
        DimensionMismatch(
            "s holds $(size(s, dims)) windows along dims = $dims, and " *
                "there are $(length(stops))"
        )
    )
    return nothing
end

# == _WindowSums ==

# `window_sums` as an operator of its own. It holds the ends as given, and
# the starts when the windows are not consecutive, so a backend that traces
# the call has no loop to trace before the rule.
struct _WindowSums{E <: AbstractVector{<:Integer}, A, W} <: AbstractOperator
    ends::E
    n::Int
    dims::Int
    starts::A
    weight::W
end
_WindowSums(ends, n, dims) = _WindowSums(ends, n, dims, nothing)
function _WindowSums(ends, n, dims, starts)
    return _WindowSums(ends, n, dims, starts, WindowTotal())
end

@doc raw"""
A weight of one on each time of a window, so `window_sums` gives its sum.
"""
struct WindowTotal end

@doc raw"""
A weight of one over its number of days on each time of a window, so
`window_sums` gives its mean.
"""
struct WindowMean end

@doc raw"""
The weight of each window: `WindowMean()` when `mean` is true, else
`WindowTotal()`.

# Arguments
- `mean`: whether each sum is divided by its window's number of days.
"""
_window_weight(mean::Bool) = mean ? WindowMean() : WindowTotal()

@doc raw"""
The weight of each time of window `v`: `true` for a total, and
``1 / \max(h_v - l_v, 1)`` for a mean, as a `T`.

# Arguments
- `w`: the weight, `WindowTotal()` or `WindowMean()`.
- `T`: the type of the sums.
- `lo`, `hi`: the time before each window and its last time.
- `v`: the window.
"""
Base.@propagate_inbounds _window_scale(::WindowTotal, T, lo, hi, v) = true
Base.@propagate_inbounds function _window_scale(::WindowMean, T, lo, hi, v)
    return inv(T(max(hi[v] - lo[v], 1)))
end

@doc raw"""
The type of the sums of values of type `T` under the weight `w`.

# Arguments
- `w`: the weight, `WindowTotal()` or `WindowMean()`.
- `T`: the type of the values.
"""
_window_eltype(::WindowTotal, ::Type{T}) where {T} = T
_window_eltype(::WindowMean, ::Type{T}) where {T} = float(T)
uses_adjoint(::_WindowSums, ::Run) = true
function _run_forward(op::_WindowSums, x)
    w = _windows(op)
    return _window_sums(op, w, x), w
end

# Window `v` covers times `lo[v] + 1` to `hi[v]`, empty when
# `hi[v] <= lo[v]`.
function _windows(op::_WindowSums)
    hi = Vector{Int}(undef, length(op.ends))
    lo = similar(hi)
    prev = 0
    for (v, e) in enumerate(op.ends)
        hi[v] = clamp(Int(e), 0, op.n)
        lo[v] = clamp(_window_before(op.starts, v, prev), 0, op.n)
        prev = hi[v]
    end
    return (; lo, hi)
end
# The time before window `v`: before its start when given, else the end of
# the window before it, so consecutive windows start after that end.
_window_before(::Nothing, v, prev) = prev
_window_before(starts, v, prev) = Int(starts[v]) - 1

function _window_sums(op::_WindowSums, (; lo, hi), x::AbstractVector)
    _on_gpu(x) && return _device_window_sums(op, lo, hi, x)
    T = _window_eltype(op.weight, eltype(x))
    out = _zeros(x, T, length(hi))
    @inbounds for v in eachindex(hi)
        acc = zero(T)
        for t in (lo[v] + 1):hi[v]
            acc += x[t]
        end
        out[v] = acc * _window_scale(op.weight, T, lo, hi, v)
    end
    return out
end
function _window_sums(op::_WindowSums, (; lo, hi), x::AbstractMatrix)
    _on_gpu(x) && return _device_window_sums(op, lo, hi, x)
    T = _window_eltype(op.weight, eltype(x))
    if op.dims == 1
        out = _zeros(x, T, length(hi), size(x, 2))
        @inbounds for k in axes(x, 2), v in eachindex(hi)
            acc = zero(T)
            for t in (lo[v] + 1):hi[v]
                acc += x[t, k]
            end
            out[v, k] = acc * _window_scale(op.weight, T, lo, hi, v)
        end
        return out
    end
    out = _zeros(x, T, size(x, 1), length(hi))
    @inbounds for v in eachindex(hi)
        c = _window_scale(op.weight, T, lo, hi, v)
        for t in (lo[v] + 1):hi[v], p in axes(x, 1)
            out[p, v] += c * x[p, t]
        end
    end
    return out
end

# Each time in a window takes that window's cotangent.
function pullback!(grads, op::_WindowSums, ::Run, w)
    _count_pullback()
    x̄ = grads.args[1]
    x̄ === nothing && return nothing
    _window_sums_back!(x̄, op, w, grads.y)
    return nothing
end
function _window_sums_back!(
        x̄::AbstractVector, op::_WindowSums, (; lo, hi), ȳ
    )
    _on_gpu(x̄) && return _device_window_sums_back!(x̄, op, lo, hi, ȳ)
    T = eltype(x̄)
    @inbounds for v in eachindex(hi)
        ȳv = ȳ[v] * _window_scale(op.weight, T, lo, hi, v)
        for t in (lo[v] + 1):hi[v]
            x̄[t] += ȳv
        end
    end
    return x̄
end
function _window_sums_back!(
        x̄::AbstractMatrix, op::_WindowSums, (; lo, hi), ȳ
    )
    _on_gpu(x̄) && return _device_window_sums_back!(x̄, op, lo, hi, ȳ)
    T = eltype(x̄)
    if op.dims == 1
        @inbounds for k in axes(x̄, 2), v in eachindex(hi)
            ȳv = ȳ[v, k] * _window_scale(op.weight, T, lo, hi, v)
            for t in (lo[v] + 1):hi[v]
                x̄[t, k] += ȳv
            end
        end
    else
        @inbounds for v in eachindex(hi)
            c = _window_scale(op.weight, T, lo, hi, v)
            for t in (lo[v] + 1):hi[v], p in axes(x̄, 1)
                x̄[p, t] += c * ȳ[p, v]
            end
        end
    end
    return x̄
end

# == On a device ==

# On a device each sum is one index of a kernel, and in the reverse pass each
# time is one index that adds the cotangents of the windows it falls in, so
# no index writes where another does. A vector is a matrix of one column.
_device_ready(::_WindowSums) = true
_device_ints(like, v) = copyto!(similar(like, Int, length(v)), v)
function _device_window_sums(op::_WindowSums, lo, hi, x)
    V = length(hi)
    dims = op.dims == 1 ? (V, size(x, 2)) : (size(x, 1), V)
    T = _window_eltype(op.weight, eltype(x))
    out = similar(x, T, x isa AbstractVector ? (V,) : dims)
    lo, hi = _device_ints(x, lo), _device_ints(x, hi)
    each!(
        _window_sum_at!, _resolve(Serial(), x), length(out), typemax(Int),
        out, x, lo, hi, op.dims == 1, first(dims), op.weight
    )
    return out
end
function _window_sum_at!(i, out, x, lo, hi, along, m, weight)
    a, b = _split_index(i, m)
    v = along ? a : b
    acc = zero(eltype(out))
    @inbounds if along
        for t in (lo[a] + 1):hi[a]
            acc += x[t, b]
        end
    else
        for t in (lo[b] + 1):hi[b]
            acc += x[a, t]
        end
    end
    @inbounds out[i] = acc * _window_scale(weight, eltype(out), lo, hi, v)
    return nothing
end
function _device_window_sums_back!(x̄, op::_WindowSums, lo, hi, ȳ)
    lo, hi = _device_ints(x̄, lo), _device_ints(x̄, hi)
    each!(
        _window_sums_back_at!, _resolve(Serial(), x̄), length(x̄),
        typemax(Int), x̄, ȳ, lo, hi, op.dims == 1, size(x̄, 1), op.weight
    )
    return x̄
end
function _window_sums_back_at!(j, x̄, ȳ, lo, hi, along, m, weight)
    a, b = _split_index(j, m)
    t = along ? a : b
    T = eltype(x̄)
    acc = zero(T)
    @inbounds for v in eachindex(hi)
        if lo[v] < t <= hi[v]
            c = _window_scale(weight, T, lo, hi, v)
            acc += c * (along ? ȳ[v, b] : ȳ[a, v])
        end
    end
    @inbounds x̄[j] += acc
    return nothing
end
# Row and column of linear index `i` in a matrix of `m` rows.
_split_index(i, m) = (rem(i - 1, m) + 1, div(i - 1, m) + 1)

# == WindowSpread ==

@doc raw"""
`window_spread` as an operator of its own: the transpose of the window
sums `sums`, whose forward pass is their reverse pass into zeros and whose
reverse pass is their forward pass.

# Fields
- `sums`: the window sums it is the transpose of.
"""
struct WindowSpread{S <: _WindowSums} <: AbstractOperator
    sums::S
end
uses_adjoint(::WindowSpread, ::Run) = true
_device_ready(::WindowSpread) = true

@doc raw"""
The times of each window's value `s` spread over its window, with the
windows for the reverse pass.

# Arguments
- `op`: the spread.
- `s`: the value of each window.
"""
function _run_forward(op::WindowSpread, s)
    w = _windows(op.sums)
    y = _zeros(s, eltype(s), _spread_size(op.sums, s)...)
    return _window_sums_back!(y, op.sums, w, s), w
end

@doc raw"""
The size of the spread of `s`: `s` with its windows replaced by the `n`
times of `op`.

# Arguments
- `op`: the window sums.
- `s`: the value of each window.
"""
_spread_size(op::_WindowSums, s::AbstractVector) = (op.n,)
function _spread_size(op::_WindowSums, s::AbstractMatrix)
    return op.dims == 1 ? (op.n, size(s, 2)) : (size(s, 1), op.n)
end

@doc raw"""
Add to each window's cotangent the sum of the cotangents of its times.

# Arguments
- `grads`: the cotangents of the output and of the window values.
- `op`: the spread.
- `w`: the windows from the forward pass.
"""
function pullback!(grads, op::WindowSpread, ::Run, w)
    _count_pullback()
    s̄ = grads.args[1]
    s̄ === nothing && return nothing
    s̄ .+= _window_sums(op.sums, w, grads.y)
    return nothing
end
