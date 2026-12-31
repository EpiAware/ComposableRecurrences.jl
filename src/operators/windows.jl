@doc raw"""
Sum `x` over consecutive windows along dimension `dims`, the first from
time 1 and each later one from the time after the end before it,

```math
s_v = \sum_{t = e_{v - 1} + 1}^{e_v} x_t, \qquad e_0 = 0,
```

with ``e_v`` = `ends[v]` clamped to `0:n`, ``n`` the length of `x` along
`dims`.
A matrix gives its sums in place of dimension `dims`.
It is differentiable in `x`, with a reverse pass that adds each window's
cotangent to its times.

# Arguments
- `x`: a vector, or a matrix with time along `dims`.
- `ends`: the last time of each window; one not after the end before it
  gives an empty window, whose sum is zero, and the next window starts
  after it, so a time can fall in more than one window.

# Keyword Arguments
- `dims`: the dimension of `x` that is time; the last by default.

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
        dims::Integer = ndims(x)
    )
    1 <= dims <= ndims(x) || throw(
        ArgumentError(
            "dims ($dims) must be a dimension of x, which has $(ndims(x))"
        )
    )
    return _WindowSums(ends, size(x, dims), Int(dims))(x)
end

@doc raw"""
Sum `x` along dimension `dims` over windows given by their first and last
times, which may leave gaps between them or overlap,

```math
s_v = \sum_{t = a_v}^{b_v} x_t,
```

with ``a_v`` = `starts[v]` and ``b_v`` = `stops[v]`, each window cut to the
times `1:n` of `x` along `dims`.
A matrix gives its sums in place of dimension `dims`.
It is differentiable in `x`.

# Arguments
- `x`: a vector, or a matrix with time along `dims`.
- `starts`: the first time of each window.
- `stops`: the last time of each window; one before its start gives an
  empty window, whose sum is zero.

# Keyword Arguments
- `dims`: the dimension of `x` that is time; the last by default.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
daily = [1.0, 2.0, 3.0, 4.0, 5.0, 6.0]
# A gap after the first window, then two windows that share day 5.
CR.window_sums(daily, [1, 4, 5], [2, 5, 7])

# output

3-element Vector{Float64}:
  3.0
  9.0
 11.0
```
"""
function window_sums(
        x::AbstractVecOrMat, starts::AbstractVector{<:Integer},
        stops::AbstractVector{<:Integer}; dims::Integer = ndims(x)
    )
    1 <= dims <= ndims(x) || throw(
        ArgumentError(
            "dims ($dims) must be a dimension of x, which has $(ndims(x))"
        )
    )
    length(starts) == length(stops) || throw(
        ArgumentError(
            "starts and stops give the windows' first and last times, so " *
                "they have the same length; got $(length(starts)) and " *
                "$(length(stops))"
        )
    )
    return _WindowSums(stops, size(x, dims), Int(dims), starts)(x)
end

# == _WindowSums ==

# `window_sums` as an operator of its own. It holds the ends as given, and
# the starts when the windows are not consecutive, so a backend that traces
# the call has no loop to trace before the rule.
struct _WindowSums{E <: AbstractVector{<:Integer}, A} <: AbstractOperator
    ends::E
    n::Int
    dims::Int
    starts::A
end
_WindowSums(ends, n, dims) = _WindowSums(ends, n, dims, nothing)
uses_adjoint(::_WindowSums, ::Run) = true
function _run_forward(op::_WindowSums, x)
    w = _windows(op)
    return _window_sums(op, w, x), w
end

@doc raw"""
Return `(; lo, hi)`, window `v` covering times `lo[v] + 1` to `hi[v]`, empty
when `hi[v] <= lo[v]`.
"""
function _windows(op::_WindowSums)
    ends = _host_ints(op.ends)
    starts = op.starts === nothing ? nothing : _host_ints(op.starts)
    hi = Vector{Int}(undef, length(ends))
    lo = similar(hi)
    prev = 0
    for (v, e) in enumerate(ends)
        hi[v] = clamp(Int(e), 0, op.n)
        lo[v] = clamp(_window_before(starts, v, prev), 0, op.n)
        prev = hi[v]
    end
    return (; lo, hi)
end
@doc raw"""
Return the time before window `v`: before its start when given, else the end
`prev` of the window before it, so consecutive windows start after that end.
"""
_window_before(::Nothing, v, prev) = prev
_window_before(starts, v, prev) = Int(starts[v]) - 1

@doc raw"""
Return the sums of `x` over the windows `lo`, `hi` along `op.dims`.
"""
function _window_sums(op::_WindowSums, (; lo, hi), x::AbstractVecOrMat)
    _on_gpu(x) && return _device_window_sums(op, lo, hi, x)
    V = length(hi)
    dims = x isa AbstractVector ? (V,) :
        op.dims == 1 ? (V, size(x, 2)) : (size(x, 1), V)
    out = _zeros(x, eltype(x), dims...)
    isempty(out) && return out
    f = _overlaps(op, lo, hi) && all(isfinite, x) ? _running_sums! :
        _direct_sums!
    if ndims(x) == 2 && op.dims == 1
        for k in axes(x, 2)
            f(view(out, :, k), view(x, :, k), lo, hi)
        end
    else
        f(out, x, lo, hi)
    end
    return out
end
# Whether the windows hold more than twice the times of the series, so that a
# running sum takes fewer additions than each window's own.
function _overlaps(op, lo, hi)
    return sum(v -> max(hi[v] - lo[v], 0), eachindex(hi); init = 0) > 2 * op.n
end

# Time and the windows are the last dimension of `x` and `out`, and `lines`
# gives the entries that share a time.
_lines(::AbstractVector) = 1:1
_lines(x::AbstractMatrix) = axes(x, 1)
Base.@propagate_inbounds _slot(::AbstractVector, p, t) = t
Base.@propagate_inbounds _slot(x::AbstractMatrix, p, t) = CartesianIndex(p, t)

function _direct_sums!(out, x, lo, hi)
    @inbounds for v in eachindex(hi), t in (lo[v] + 1):hi[v]
        for p in _lines(x)
            out[_slot(out, p, v)] += x[_slot(x, p, t)]
        end
    end
    return out
end

# Each window is the difference of two running sums. A running sum carries the
# rounding error of its additions in `err`, so a window that is small beside
# the sum before it keeps its digits.
function _running_sums!(out, x, lo, hi)
    P, n = length(_lines(x)), size(x, ndims(x))
    sums = zeros(eltype(x), P, n + 1)
    err = zeros(eltype(x), P, n + 1)
    @inbounds for t in 1:n, p in 1:P
        sums[p, t + 1], e = _two_sum(sums[p, t], x[_slot(x, p, t)])
        err[p, t + 1] = err[p, t] + e
    end
    @inbounds for v in eachindex(hi)
        l, h = lo[v] + 1, hi[v] + 1
        h > l || continue
        for p in 1:P
            out[_slot(out, p, v)] =
                (sums[p, h] - sums[p, l]) + (err[p, h] - err[p, l])
        end
    end
    return out
end
# The sum of `a` and `b` and its rounding error.
@inline function _two_sum(a, b)
    s = a + b
    b′ = s - a
    return s, (a - (s - b′)) + (b - b′)
end

# Each time in a window takes that window's cotangent.
function pullback!(grads, op::_WindowSums, ::Run, w)
    _count_pullback()
    x̄ = grads.args[1]
    x̄ === nothing && return nothing
    _window_sums_back!(x̄, op, w, grads.y)
    return nothing
end
@doc raw"""
Add each window's cotangent in `ȳ` to `x̄` at every time the window covers.
"""
function _window_sums_back!(
        x̄::AbstractVecOrMat, op::_WindowSums, (; lo, hi), ȳ
    )
    _on_gpu(x̄) && return _device_window_sums_back!(x̄, op, lo, hi, ȳ)
    f = _overlaps(op, lo, hi) && all(isfinite, ȳ) ? _running_back! :
        _direct_back!
    if ndims(x̄) == 2 && op.dims == 1
        for k in axes(x̄, 2)
            f(view(x̄, :, k), view(ȳ, :, k), lo, hi)
        end
    else
        f(x̄, ȳ, lo, hi)
    end
    return x̄
end
function _direct_back!(x̄, ȳ, lo, hi)
    @inbounds for v in eachindex(hi), t in (lo[v] + 1):hi[v]
        for p in _lines(x̄)
            x̄[_slot(x̄, p, t)] += ȳ[_slot(ȳ, p, v)]
        end
    end
    return x̄
end
# A window's cotangent joins a running sum at its first time and leaves it
# after its last, with the rounding errors carried as in `_running_sums!`.
function _running_back!(x̄, ȳ, lo, hi)
    P, n = length(_lines(x̄)), size(x̄, ndims(x̄))
    steps = zeros(eltype(x̄), P, n + 1)
    err = zeros(eltype(x̄), P, n + 1)
    @inbounds for v in eachindex(hi)
        l, h = lo[v] + 1, hi[v] + 1
        h > l || continue
        for p in 1:P
            ȳv = ȳ[_slot(ȳ, p, v)]
            steps[p, l], e = _two_sum(steps[p, l], ȳv)
            err[p, l] += e
            steps[p, h], e = _two_sum(steps[p, h], -ȳv)
            err[p, h] += e
        end
    end
    @inbounds for p in 1:P
        acc = tail = zero(eltype(x̄))
        for t in 1:n
            acc, e = _two_sum(acc, steps[p, t])
            tail += e + err[p, t]
            x̄[_slot(x̄, p, t)] += acc + tail
        end
    end
    return x̄
end

# == On a device ==

# On a device each sum is one index of a kernel, and in the reverse pass each
# time is one index that adds the cotangents of the windows it falls in, so
# no index writes where another does. A vector is a matrix of one column.
_device_ready(::_WindowSums) = true
@doc raw"""
Return the integers `v` copied into an array on the device of `like`.
"""
_device_ints(like, v) = copyto!(similar(like, Int, length(v)), v)
@doc raw"""
Return the window sums of `x` on its device, one kernel index per sum.
"""
function _device_window_sums(op::_WindowSums, lo, hi, x)
    V = length(hi)
    dims = op.dims == 1 ? (V, size(x, 2)) : (size(x, 1), V)
    out = similar(x, eltype(x), x isa AbstractVector ? (V,) : dims)
    lo, hi = _device_ints(x, lo), _device_ints(x, hi)
    each!(
        _window_sum_at!, _resolve(Serial(), x), length(out), typemax(Int),
        out, x, lo, hi, op.dims == 1, first(dims)
    )
    return out
end
@doc raw"""
Write into `out[i]` the sum of `x` over one window, with `along` true when
time is the first dimension and `m` the rows of `out`.
"""
function _window_sum_at!(i, out, x, lo, hi, along, m)
    a, b = _split_index(i, m)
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
    @inbounds out[i] = acc
    return nothing
end
@doc raw"""
Add each window's cotangent to `x̄` on its device, one kernel index per time.
"""
function _device_window_sums_back!(x̄, op::_WindowSums, lo, hi, ȳ)
    lo, hi = _device_ints(x̄, lo), _device_ints(x̄, hi)
    each!(
        _window_sums_back_at!, _resolve(Serial(), x̄), length(x̄),
        typemax(Int), x̄, ȳ, lo, hi, op.dims == 1, size(x̄, 1)
    )
    return x̄
end
@doc raw"""
Add to `x̄[j]` the cotangents of every window its time falls in, with `along`
as in `_window_sum_at!` and `m` the rows of `x̄`.
"""
function _window_sums_back_at!(j, x̄, ȳ, lo, hi, along, m)
    a, b = _split_index(j, m)
    t = along ? a : b
    acc = zero(eltype(x̄))
    @inbounds for v in eachindex(hi)
        if lo[v] < t <= hi[v]
            acc += along ? ȳ[v, b] : ȳ[a, v]
        end
    end
    @inbounds x̄[j] += acc
    return nothing
end
@doc raw"""
Return the row and column of linear index `i` in a matrix of `m` rows.
"""
_split_index(i, m) = (rem(i - 1, m) + 1, div(i - 1, m) + 1)
