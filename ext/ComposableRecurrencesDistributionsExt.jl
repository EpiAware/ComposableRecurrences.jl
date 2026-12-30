# Discrete delay distributions as delays: their masses are their
# probabilities on whole units, summed over the `width` units of a lag, so
# `Recurrence(kernel; lags)` and `Convolution(kernel; lags)` take them as
# they take any type with a `delay_masses` method. A continuous distribution
# takes its masses from the CensoredDistributions extension, which makes the
# censoring choice.
module ComposableRecurrencesDistributionsExt

using ComposableRecurrences: ComposableRecurrences, _at_values,
    _check_no_mass_below_zero, _continuous_masses, _count_lags, _describe,
    _on_replay, _peak_value
using Distributions: ContinuousUnivariateDistribution,
    DiscreteUnivariateDistribution, UnivariateDistribution, ccdf, cdf, pdf, var

# The variance of an offspring law, for `second_moment`.
ComposableRecurrences._offspring_var(d::UnivariateDistribution) = var(d)

function ComposableRecurrences.delay_masses(
        d::DiscreteUnivariateDistribution, lags; width = 1
    )
    _check_no_mass_below_zero(d)
    eltype(d) <: Integer || return _cdf_masses(d, lags, width)
    n = _units_per_lag(width)
    isone(n) && return map(l -> pdf(d, l), 0:(lags - 1))
    return map(l -> sum(j -> pdf(d, l * n + j), 0:(n - 1)), 0:(lags - 1))
end

# A discrete delay off the integers: the mass in each lag is the difference of
# the CDF just below its two ends, as a mass on an end belongs to the lag that
# starts there. The step below the end is past the rounding of `l * width` and
# of the delay's own values. `F(b) S(a) - F(a) S(b)`, with `S = 1 - F`, is that
# difference with its digits kept where both CDFs are near one.
function _cdf_masses(d, lags, width)
    T = float(eltype(d))
    below(x) = x - 8 * max(eps(x), oftype(x, eps(T(x))))
    ends = map(l -> below(float(l * width)), 1:lags)
    F, S = map(x -> cdf(d, x), ends), map(x -> ccdf(d, x), ends)
    return map(1:lags) do l
        l == 1 ? F[1] : F[l] * S[l - 1] - F[l - 1] * S[l]
    end
end

# A delay on the integers has mass on whole units only, so a lag holds a whole
# number of them.
function _units_per_lag(width)
    width isa Real && width > 0 && isinteger(width) || throw(
        ArgumentError(
            "a discrete delay has mass on whole units only, so width must " *
                "be a positive whole number; got $(repr(width))"
        )
    )
    return Int(width)
end
@inline function ComposableRecurrences.delay_masses(
        d::ContinuousUnivariateDistribution, lags; width = 1
    )
    _check_no_mass_below_zero(d)
    return _continuous_masses(d, lags, width)
end

# Reached only while the CensoredDistributions extension is not loaded.
@noinline function ComposableRecurrences._no_censoring(
        d::ContinuousUnivariateDistribution
    )
    throw(
        ArgumentError(
            "a continuous delay has no masses on whole lags until a " *
                "censoring choice discretises it; load CensoredDistributions " *
                "to double interval censor $(nameof(typeof(d))) with its " *
                "defaults, or pass a delay that is already discretised"
        )
    )
end

# == The number of lags of a delay ==

function ComposableRecurrences.delay_lags(
        d; max_delay = nothing, cutoff = 1.0e-3, width = 1
    )
    cutoff isa Real && 0 < cutoff < 1 || throw(
        ArgumentError("cutoff is a number in (0, 1), got $(_describe(cutoff))")
    )
    width isa Real && 0 < width < Inf || throw(
        ArgumentError("width is a positive number, got $(_describe(width))")
    )
    max_delay === nothing ||
        max_delay isa Real && 0 <= max_delay < Inf || throw(
        ArgumentError(
            "max_delay is a finite number of at least zero, got " *
                "$(_describe(max_delay)); leave it out for the delay's own " *
                "length"
        )
    )
    return _count_lags(d, max_delay, cutoff, width)
end

function ComposableRecurrences._count_lags(d, max_delay, cutoff, width)
    p = _at_values(identity, d)
    applicable(cdf, p, 1.0) || throw(
        ArgumentError(
            "$(_describe(p)) has no `cdf` method, so its length is not " *
                "known; give `lags`, the number of lags from lag 0"
        )
    )
    _check_no_mass_below_zero(p)
    n = _lags_kept(p, max_delay, cutoff, width)
    _on_replay(q -> _check_left_out(q, n, max_delay, cutoff, width), d)
    return n
end

_lags_kept(p, ::Nothing, cutoff, width) = _own_lags(p, cutoff, width)
# The delay's parameters do not change a length that is given.
function _lags_kept(p, max_delay, cutoff, width)
    n = ceil(Int, _near_whole(Float64(max_delay / width))) + 1
    _check_left_out(p, n, max_delay, cutoff, width)
    return n
end

# The delay's distribution function in lags, and its value at infinity.
function _reach(p, width)
    F(l) = Float64(_peak_value(cdf(p, l * width)))
    total = F(Inf)
    isnan(total) && throw(
        ArgumentError(
            "the distribution function of $(_describe(p)) is NaN, so it has " *
                "no number of lags; check its parameters"
        )
    )
    return F, total
end

function _own_lags(p, cutoff, width)
    F, total = _reach(p, width)
    total > 0 || return 1
    upper = Float64(_peak_value(maximum(p)))
    isfinite(upper) && return ceil(Int, _near_whole(upper / width)) + 1
    return _quantile_lag(l -> F(l) >= (1 - cutoff) * total, p) + 1
end

# A replayed tape keeps the `n` lags it was recorded with, so this runs again
# there on the delay's new parameters.
function _check_left_out(p, n, max_delay, cutoff, width)
    F, total = _reach(p, width)
    reached(l) = F(l) >= (1 - cutoff) * total
    reached(n - 1) && return nothing
    kept = max_delay === nothing ?
        "a gradient recorded with $(n) lags, and replayed at new parameters," :
        "max_delay = $(max_delay)"
    throw(
        ArgumentError(
            "$(kept) leaves out " *
                "$(round(1 - F(n - 1) / total; sigdigits = 3)) of " *
                "$(_describe(p)), more than cutoff = $(cutoff); it needs " *
                "max_delay >= $(_quantile_lag(reached, p) * width), or a " *
                "delay truncated there"
        )
    )
end
# A number of lags within rounding of a whole one, such as 0.3 / 0.1.
_near_whole(x) = isapprox(x, round(x)) ? round(x) : x

# The first lag that has reached the quantile: doubled until one has, then
# halved between the last that had not and it.
function _quantile_lag(reached, d)
    reached(0) && return 0
    lo, hi = 0, 1
    while !reached(hi)
        hi > 2^40 && throw(
            ArgumentError(
                "$(_describe(d)) does not reach its cutoff quantile in a " *
                    "finite number of lags; give `lags` or a truncated delay"
            )
        )
        lo, hi = hi, 2 * hi
    end
    while hi - lo > 1
        mid = (lo + hi) ÷ 2
        reached(mid) ? (hi = mid) : (lo = mid)
    end
    return hi
end

end # module ComposableRecurrencesDistributionsExt
