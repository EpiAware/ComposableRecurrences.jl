# Continuous delay distributions

Loading CensoredDistributions lets [`Recurrence`](/lib/public#ComposableRecurrences.Recurrence) and [`Convolution`](/lib/public#ComposableRecurrences.Convolution) take a continuous delay distribution as a [kernel of delays](/explanation/api-overview#overview-delays), with the number of lags. Its masses on lags `width` units wide are those of `double_interval_censored(d; primary_event = Uniform(0, width), interval = width)`.

```julia
using ComposableRecurrences, CensoredDistributions, Distributions
d = LogNormal(1.5, 0.75)
delay = Convolution(d; lags = 30)
censored = double_interval_censored(d; interval = 1)
delay.kernel ≈ [pdf(censored, l) for l in 0:29]

# output

true
```

The kernel equals the double interval censored masses on each whole lag. For another censoring choice, build the masses with CensoredDistributions and pass the vector.
