# ComposableRecurrences.jl news

## 0.2.1

### Bug fixes

- With CensoredDistributions loaded, a `PrimaryCensored` delay, or a truncation of one, now throws an `ArgumentError` as a delay.
  In 0.2.0 it was double interval censored, which censored its primary event a second time and gave masses that were wrong without a warning.
  Pass the delay it censors, which gets double interval censoring, or interval censor it on the lag width with `interval_censored(primary_censored(d, Uniform(0, width)), width)`.
- A regular `IntervalCensored` delay now has masses on lags, read at the lag midpoints, when its interval is the lag `width`.
  It had no `delay_masses` method in 0.2.0.
  Another width or arbitrary boundaries throw an `ArgumentError`.
- The masses of a single precision delay keep their number type.

### Other changes

- CensoredDistributions compat is `0.3`: on 0.2 the support of a primary censored delay ignored the primary window, so the masses of the last lag were counted twice and summed past the delay's CDF.
