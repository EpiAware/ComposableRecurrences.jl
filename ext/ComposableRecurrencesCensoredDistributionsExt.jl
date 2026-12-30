# Delay distributions from CensoredDistributions.
#
# A continuous delay has masses on whole lags once it is double interval
# censored, so its masses on lags `width` units wide are those of
# `double_interval_censored(d, Uniform(0, width); interval = width)`: the
# primary event is uniform over one lag and the delay is read on lags of the
# same width.
# The censoring arithmetic stays in CensoredDistributions.
# The masses are read from one CDF and one survival for each lag boundary, an
# approach from primarycensored and from Jessica Cox's WrenOpt
# (JuliaBayes/Wren.jl).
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
    ccdf,
    cdf,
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
# The share of each lag's mass that is kept, for lags with middles `mids`.
_kept(d::IntervalCensored, mids, w) = map(one, mids)
# A truncation keeps an interval that ends after its lower bound and starts at
# or before its upper one, as its total mass `tp` does. A bound close to a start
# is read as on it, as `l * width` is rounded.
function _kept(d::_TruncatedInterval, mids, w)
    near = w / 1000
    return map(mids) do x
        start = x - w / 2
        inside = (d.lower === nothing || start > d.lower - w + near) &&
            (d.upper === nothing || start < d.upper + near)
        return inside / d.tp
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
    # One CDF and one survival for each lag, and one before lag 0, where the
    # CDF is zero. A mass between `a` and `b` is `F(b) S(a) - F(a) S(b)`, with
    # `S = 1 - F`. It equals `F(b) - F(a)`, which has no digits left of a small
    # mass once both CDFs are near one.
    # The censored CDF at `x` is the delay's CDF at the upper end of the
    # interval holding `x`. It is read at the middle of an interval, so
    # rounding in `l * width` cannot move the read into a neighbouring one.
    # The read keeps the interval's number type. CensoredDistributions'
    # censored CDFs return `Float64` whatever the precision of the delay, so a
    # single precision delay's masses are converted back; a number type with
    # derivatives is left as the CDF gives it.
    T = float(typeof(w))
    xs = map(l -> (T(l) - T(1) / 2) * T(width), 0:lags)
    # While tracing, `map` would trace the lags, which are plain numbers.
    F, S = cdf(c, xs), [ccdf(c, x) for x in xs]
    kept = _kept(d, view(xs, 2:(lags + 1)), w)
    # Rounding could leave a mass of nearly zero just below it.
    return map(1:lags) do i
        m = F[i + 1] * S[i] - F[i] * S[i + 1]
        _keep_precision(T, max(m, zero(m)) * kept[i])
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
