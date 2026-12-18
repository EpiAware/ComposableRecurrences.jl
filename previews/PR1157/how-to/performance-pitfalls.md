# Avoiding common performance pitfalls

This page is for a reader whose model gives the right answer and who wants it to run faster. Each section names a pattern that costs time and the call that replaces it. [Performance against hand-written loops and gradients](/benchmarks/performance#performance-summary) times the package against hand-written code.

## Pass the seed as history and the multipliers as gain

A seed joined to the front of a series is convolved with the rest, and its outputs are then cut off. The cut and each multiplication are also separate arrays that a reverse pass has to keep. A [`Convolution`](/lib/public#ComposableRecurrences.Convolution) takes the seed as `history` and a vector of multipliers as `gain`, so the call computes only the days wanted. A [`Recurrence`](/lib/public#ComposableRecurrences.Recurrence) takes `history` and `gain` in the same way.

```julia
using ComposableRecurrences
delay = [0.2, 0.5, 0.3]
seed = [5.0, 6.0, 7.0]
infections = collect(range(10.0, 30.0; length = 20))
weekday = repeat([1.0, 1.1, 0.9, 1.0, 1.2, 0.8, 1.0], 3)[1:20]
share = 0.4
n = length(seed)
joined = Convolution(delay)(vcat(seed, infections))
slow = joined[(n + 1):end] .* weekday .* share
fast = Convolution(delay)(infections; history = seed, gain = weekday .* share)
slow ≈ fast
```

```ansi
true
```

On one machine, for 200 days, a seed of 14 days and a delay of 7 days, the second form takes about two thirds of the time of the first for a Mooncake reverse gradient. It takes a little less for a forward run.

## Differentiate many parameters with a reverse backend

ForwardDiff never takes the package's [rules](/explanation/adjoints-and-backends#adjoint-routing). It runs the forward code on dual numbers that carry one partial per parameter, so its cost grows with the series length times the number of parameters. A reverse backend takes the rules and runs one backward pass for a scalar output, whatever the number of parameters. Use one for a model with many parameters, such as a latent process with one innovation a day.

On the same machine, for a series of 200 days with a renewal and a delay, a gradient on ForwardDiff takes 16 µs with 5 parameters and 252 µs with 80. On Mooncake reverse it takes 25 µs and 36 µs. Forward mode is the faster for a model with few parameters, as [the backends](/explanation/adjoints-and-backends#adjoint-backends) page explains. [Choosing a backend](/benchmarks/ad-comparison#ad-backends) times every backend on each scenario of the AD tests.
