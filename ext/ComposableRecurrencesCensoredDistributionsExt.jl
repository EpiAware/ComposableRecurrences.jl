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
    logpdf,
    partype

function ComposableRecurrences._continuous_masses(
        d::ContinuousUnivariateDistribution, lags, width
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
# The log mass of the interval holding each of `xs`, the middles of lags.
_log_masses(d::IntervalCensored, xs, w) = logpdf(d, xs)
# A truncation keeps an interval whose start is within its bounds. A bound
# close to a start is read as on it, as `l * width` is rounded.
function _log_masses(d::_TruncatedInterval, xs, w)
    logp = logpdf(d.untruncated, xs)
    near = w / 1000
    return map(xs, logp) do x, lp
        start = x - w / 2
        kept = (d.lower === nothing || start > d.lower - near) &&
            (d.upper === nothing || start < d.upper + near)
        return kept ? lp - d.logtp : oftype(lp - d.logtp, -Inf)
    end
end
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
    # The masses are taken from their logs, as a difference of two CDFs near
    # one has no digits left of a mass far in the tail. CensoredDistributions
    # evaluates each CDF once for all the lags. Each mass is read at the middle
    # of its interval, so rounding in `l * width` cannot move the read into a
    # neighbouring one.
    # The read keeps the interval's number type. CensoredDistributions' log
    # masses are `Float64` whatever the precision of the delay, so a single
    # precision delay's masses are converted back; a number type with
    # derivatives is left as it is.
    T = float(typeof(w))
    xs = map(l -> (T(l) + T(1) / 2) * T(width), 0:(lags - 1))
    return map(lp -> _keep_precision(T, exp(lp)), _log_masses(d, xs, w))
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
