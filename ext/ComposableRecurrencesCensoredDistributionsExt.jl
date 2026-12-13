# Delay distributions from CensoredDistributions.
#
# A continuous delay has masses on whole lags once it is double interval
# censored, so its masses on lags `width` units wide are those of
# `double_interval_censored(d; primary_event = Uniform(0, width), interval =
# width)`: the primary event is uniform over one lag and the delay is read on
# lags of the same width. A width of 1 is CensoredDistributions' defaults.
# The censoring arithmetic stays in CensoredDistributions.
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

using ComposableRecurrences: ComposableRecurrences
using CensoredDistributions: CensoredDistributions, IntervalCensored,
    PrimaryCensored, double_interval_censored
using Distributions: ContinuousUnivariateDistribution, Truncated, Uniform, partype,
    pdf

function ComposableRecurrences._continuous_masses(
        d::ContinuousUnivariateDistribution, lags; width = 1
    )
    # The window keeps the delay's number type, so a single precision delay
    # has single precision masses.
    w = float(partype(d))(width)
    c = double_interval_censored(
        d; primary_event = Uniform(zero(w), w), interval = w
    )
    return ComposableRecurrences.delay_masses(c, lags; width = w)
end

# The whole of a lag is one interval of the delay, so its masses are the
# interval masses, provided the intervals are the lags.
function ComposableRecurrences.delay_masses(
        d::IntervalCensored, lags; width = 1
    )
    CensoredDistributions.is_regular_intervals(d) || throw(
        ArgumentError(
            "an IntervalCensored delay needs regular intervals to have " *
                "masses on lags, but its boundaries are arbitrary; use " *
                "`interval_censored(dist, width)`"
        )
    )
    w = CensoredDistributions.interval_width(d)
    w == width || throw(
        ArgumentError(
            "an IntervalCensored delay with interval $(w) cannot have " *
                "masses on lags of width $(width); censor it on the lag " *
                "width with `interval_censored(dist, $(width))`"
        )
    )
    # Lag `l` is read at the middle of its interval, so rounding in
    # `l * width` cannot move the read into the interval before.
    # The read keeps the interval's number type. CensoredDistributions'
    # censored CDFs return `Float64` whatever the precision of the delay, so a
    # single precision delay's masses are converted back; a number type with
    # derivatives is left as the CDF gives it.
    T = float(typeof(w))
    return map(l -> _keep_precision(T, pdf(d, (T(l) + T(1) / 2) * T(width))), 0:(lags - 1))
end
_keep_precision(::Type{T}, x) where {T <: Union{Float16, Float32}} = T(x)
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
