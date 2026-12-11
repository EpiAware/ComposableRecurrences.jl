# [Discrete delay distributions](@id extension-distributions)

Loading Distributions lets [`Recurrence`](@ref) and [`Convolution`](@ref) take a discrete distribution as a [kernel of delays](@ref overview-delays), with the number of lags.
Each lag's mass sums the masses of the `width` whole units in it, through [`delay_masses`](@ref ComposableRecurrences.delay_masses).
A continuous distribution must be discretised first, for example with [CensoredDistributions.jl](https://censoreddistributions.epiaware.org/stable/) (`double_interval_censored` or `interval_censored`).

A Poisson delay with mean 1.5 days, cut at 4 lags, applied to doubling counts:

```jldoctest
using ComposableRecurrences, Distributions
delay = Convolution(Poisson(1.5); lags = 4)
round.(delay([10.0, 20.0, 40.0, 80.0]); digits = 3)

# output

4-element Vector{Float64}:
  2.231
  7.81
 18.129
 37.514
```

Each output sums the counts so far, weighted by the Poisson masses on lags 0 to 3.
