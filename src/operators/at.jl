# The outputs of a call at chosen times: the `at` keyword of a `Convolution`
# and of a `Recurrence`.

# The last time `at` asks for, a vector of times or one vector of times for
# each stratum.
_last_time(at::AbstractVector{<:Integer}) = maximum(at)
function _last_time(at::AbstractVector{<:AbstractVector{<:Integer}})
    return maximum(maximum, at)
end
_last_time(at) = _bad_at(at)

# The outputs of times `first:last` kept at the times in `at`, in its order:
# a vector or a matrix of columns for a shared `at`, and for a matrix `y` with
# an `at` for each stratum, a vector of the values of each stratum.
function _gather(y::AbstractVector, at::AbstractVector{<:Integer}, first)
    return y[_columns(at, first, length(y))]
end
function _gather(y::AbstractMatrix, at::AbstractVector{<:Integer}, first)
    return y[:, _columns(at, first, size(y, 2))]
end
function _gather(y::AbstractMatrix, at::AbstractVector{<:AbstractVector}, first)
    size(y, 1) == length(at) || throw(
        ArgumentError(
            "at has $(length(at)) vectors of times, one for each stratum, " *
                "but the call has $(size(y, 1)) strata"
        )
    )
    return [y[s, _columns(at[s], first, size(y, 2))] for s in axes(y, 1)]
end
_gather(y, at, first) = _bad_at(at)

# The columns of times `at` in a run of `n` outputs from time `first`.
function _columns(at, first, n)
    cols = at .- (first - 1)
    all(c -> 1 <= c <= n, cols) || throw(
        ArgumentError(
            "at asks for times outside $first:$(first + n - 1), the times " *
                "of the call"
        )
    )
    return cols
end

@noinline function _bad_at(at)
    throw(
        ArgumentError(
            "at is a vector of times, or for a matrix input one vector of " *
                "times for each stratum, got $(typeof(at))"
        )
    )
end

# The sorted times in `at`, each once, and `at` as positions in them.
_times(at::AbstractVector{<:Integer}) = sort!(unique(at))
_times(at::AbstractVector{<:AbstractVector}) = sort!(unique(reduce(vcat, at)))
_times(at) = _bad_at(at)
function _positions(at::AbstractVector{<:Integer}, times)
    return searchsortedfirst.(Ref(times), at)
end
function _positions(at::AbstractVector{<:AbstractVector}, times)
    return [searchsortedfirst.(Ref(times), a) for a in at]
end

# `at` asks for few times of a long run when each is under this share of the
# run. A call of its own for each time then costs less than the whole run, as
# a call has a set-up cost of about a hundred outputs.
const _SPARSE = 64

# A call for each time of `at` over that one time, joined along the time
# axis, when `at` is sparse; otherwise one call to the last time, kept at `at`.
# `at` may repeat or reorder times.
function _at_each(each, upto, x, at)
    last = _last_time(at)
    _count(at) * _SPARSE > last && return _gather(upto(last), at, 1)
    times = _times(at)
    y = _join_times(x, map(each, times))
    return _gather(y, _positions(at, times), 1)
end
_count(at::AbstractVector{<:Integer}) = length(at)
_count(at::AbstractVector{<:AbstractVector}) = sum(length, at)
_count(at) = _bad_at(at)
_join_times(::AbstractVector, outs) = reduce(vcat, outs)
_join_times(::AbstractMatrix, outs) = reduce(hcat, outs)
_join_times(x, outs) = _bad_at(x)
