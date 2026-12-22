# Delay distributions from CensoredDistributions.
#
# A continuous delay has masses on whole lags once it is double interval
# censored, so its masses on lags `width` units wide are those of
# `double_interval_censored(d, Uniform(0, width); interval = width)`: the
# primary event is uniform over one lag and the delay is read on lags of the
# same width.
# The censoring arithmetic stays in CensoredDistributions.
# The masses are read from one CDF for each lag boundary, an approach from
# primarycensored and from Jessica Cox's WrenOpt (JuliaBayes/Wren.jl).
#
# A delay that is already censored is not censored again. A regular
# `IntervalCensored` delay has its own masses, read at the lag midpoints when
# its interval is the lag width. A `PrimaryCensored` delay, bare or truncated,
# has had its primary event censored, and censoring it a second time would
# double count the primary event window, so it is rejected.
#
# ComposableRecurrences owns the `delay_masses` methods for these
# CensoredDistributions types. A CensoredDistributions extension that defines
# them as well would overwrite these when both load.
module ComposableRecurrencesCensoredDistributionsExt

using ComposableRecurrences: ComposableRecurrences,
    _check_no_mass_below_zero, _primal_type
using CensoredDistributions: CensoredDistributions, IntervalCensored,
    PrimaryCensored, double_interval_censored
using Distributions: ContinuousUnivariateDistribution,
    Discrete,
    Truncated,
    Uniform,
    cdf,
    partype

function ComposableRecurrences._continuous_masses(
        d::ContinuousUnivariateDistribution, lags; width = 1
    )
    # The window has the delay's precision, so a single precision delay has
    # single precision masses. It is fixed, so it is a plain number whatever
    # number the delay holds.
    w = float(_primal_type(partype(d)))(width)
    c = double_interval_censored(d, Uniform(zero(w), w); interval = w)
    return ComposableRecurrences.delay_masses(c, lags; width = w)
end

# The whole of a lag is one interval of the delay, so its masses are the
# interval masses, provided the intervals are the lags.
const _TruncatedInterval = Truncated{<:IntervalCensored, Discrete}
_interval(d::IntervalCensored) = d
_interval(d::_TruncatedInterval) = d.untruncated
_cdfs(d::IntervalCensored, xs) = cdf(d, xs)
_cdfs(d::_TruncatedInterval, xs) = map(x -> cdf(d, x), xs)
function ComposableRecurrences.delay_masses(
        d::Union{IntervalCensored, _TruncatedInterval}, lags; width = 1
    )
    _check_no_mass_below_zero(d)
    c = _interval(d)
    CensoredDistributions.is_regular_intervals(c) || throw(
        ArgumentError(
            "an IntervalCensored delay needs regular intervals to have " *
                "masses on lags, but its boundaries are arbitrary; use " *
                "`interval_censored(dist, width)`"
        )
    )
    w = CensoredDistributions.interval_width(c)
    w == float(typeof(w))(width) || throw(
        ArgumentError(
            "an IntervalCensored delay with interval $(w) cannot have " *
                "masses on lags of width $(width); censor it on the lag " *
                "width with `interval_censored(dist, $(width))`"
        )
    )
    # One CDF for each lag and one before lag 0, and each mass the difference
    # of two adjacent values, so CensoredDistributions evaluates each CDF
    # once. The censored CDF at `x` is the delay's CDF at the upper end of the
    # interval holding `x`. It is read at the middle of an interval, so
    # rounding in `l * width` cannot move the read into a neighbouring one,
    # and before lag 0 it is zero.
    # The read keeps the interval's number type. CensoredDistributions'
    # censored CDFs return `Float64` whatever the precision of the delay, so a
    # single precision delay's masses are converted back; a number type with
    # derivatives is left as the CDF gives it.
    T = float(typeof(w))
    xs = map(l -> (T(l) - T(1) / 2) * T(width), 0:lags)
    F = _cdfs(d, xs)
    # Far in the tail the CDF is flat but for rounding, which would give
    # negative masses.
    return map(1:lags) do i
        _keep_precision(T, max(F[i + 1] - F[i], zero(F[i])))
    end
end
function _keep_precision(
        ::Type{T}, x::AbstractFloat
    ) where {T <: Union{Float16, Float32}}
    return T(x)
end
_keep_precision(::Type, x) = x

# Primary event censoring is part of the delay already.
function ComposableRecurrences.delay_masses(
        ::Union{PrimaryCensored, Truncated{<:PrimaryCensored}}, lags;
        width = 1
    )
    throw(
        ArgumentError(
            "a PrimaryCensored delay, or a truncation of one, has had its " *
                "primary event censored, so reading it as a delay would " *
                "censor the primary event a second time; pass the delay it " *
                "censors for double interval censoring, or interval censor " *
                "it on the lag width with `interval_censored(d, $(width))`"
        )
    )
end

end # module ComposableRecurrencesCensoredDistributionsExt
