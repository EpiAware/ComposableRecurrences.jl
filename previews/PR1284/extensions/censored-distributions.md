# Continuous delay distributions

Loading CensoredDistributions lets [`Recurrence`](/lib/public#ComposableRecurrences.Recurrence) and [`Convolution`](/lib/public#ComposableRecurrences.Convolution) take a continuous delay distribution as a [kernel of delays](/explanation/api-overview#overview-delays), with the number of lags. Its masses on lags `width` units wide are those of `double_interval_censored(d, Uniform(0, width); interval = width)`.

```julia
using ComposableRecurrences, CensoredDistributions, Distributions
using CairoMakie

delay = Convolution(LogNormal(1.5, 0.75); lags = 30)
barplot(
    0:29, delay.kernel;
    axis = (xlabel = "Delay (days)", ylabel = "Probability"),
    figure = (size = (640, 300),)
)
```

![](emajkby.png){width=640px height=300px}

For another censoring choice, build the masses with CensoredDistributions and pass the vector.

## Delays that are already censored

A delay that CensoredDistributions has censored is not censored again.

A regular `IntervalCensored` delay has its own masses, those of its intervals read at the lag midpoints. They are the masses on lags only when the interval is the lag `width`, so `interval_censored(d, 7)` takes `width = 7`, and any other width throws an `ArgumentError`. An `IntervalCensored` delay with arbitrary boundaries has no lags and throws too.

A `PrimaryCensored` delay, or a truncation of one, has had its primary event censored. Reading it as a delay would censor the primary event a second time, so it throws an `ArgumentError`. Pass the delay it censors for double interval censoring, or interval censor it on the lag width with `interval_censored(primary_censored(d, Uniform(0, width)), width)`.

```julia
d = Gamma(2.0, 3.0)
daily = interval_censored(primary_censored(d, Uniform(0, 1)), 1.0)
Convolution(daily; lags = 12)
```

```ansi
Convolution(12 lags)
```

Its kernel is that of `Convolution(d; lags = 12)`.
