# Discrete delay distributions as delays: their masses are their
# probabilities on whole units, summed over the `width` units of a lag, so
# `Recurrence(kernel; lags)` and `Convolution(kernel; lags)` take them as
# they take any type with a `delay_masses` method. A continuous distribution
# has no masses on whole lags until a censoring choice discretises it.
module ComposableRecurrencesDistributionsExt

using ComposableRecurrences: ComposableRecurrences, _no_censoring
using Distributions: ContinuousUnivariateDistribution,
    DiscreteUnivariateDistribution, pdf

function ComposableRecurrences.delay_masses(
        d::DiscreteUnivariateDistribution, lags; width = 1
    )
    n = _units_per_lag(width)
    isone(n) && return map(l -> pdf(d, l), 0:(lags - 1))
    return map(l -> sum(j -> pdf(d, l * n + j), 0:(n - 1)), 0:(lags - 1))
end

# A discrete delay has mass on whole units only, so a lag holds a whole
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
function ComposableRecurrences.delay_masses(
        d::ContinuousUnivariateDistribution, lags; kwargs...
    )
    return _no_censoring(d)
end

@noinline function ComposableRecurrences._no_censoring(
        d::ContinuousUnivariateDistribution
    )
    throw(
        ArgumentError(
            "a continuous delay has no masses on whole lags until a " *
                "censoring choice discretises it; discretise " *
                "$(nameof(typeof(d))) explicitly with CensoredDistributions " *
                "(double_interval_censored(d; primary_event = Uniform(0, width), interval = width) " *
                "or interval_censored(d, width)), or pass a delay that is " *
                "already discretised"
        )
    )
end

end # module ComposableRecurrencesDistributionsExt
