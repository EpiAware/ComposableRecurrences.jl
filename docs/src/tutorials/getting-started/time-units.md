# [Time units](@id time-units)

This page is for anyone whose delays, parameters or data are not on the same time unit as the model.
It shows how to match them to the model's one time unit, its step.
It assumes you have worked through [Three towns, step by step](@ref tutorial-three-towns).

```@example time-units
using ComposableRecurrences, Distributions
using ComposableRecurrences: Transform
# Discretise a continuous delay with a uniform primary window and interval width `width`;
# CensoredDistributions.double_interval_censored provides this method directly.
function double_interval_masses(d, lags; width = 1, n = 400)
    us = ((1:n) .- 0.5) .* (width / n)
    return [sum(u -> cdf(d, (l + 1) * width - u) - cdf(d, l * width - u), us) / n for l in 0:(lags - 1)]
end
gi_dist = Gamma(2.0, 2.5)   # a generation interval in days, mean 5 days
gi = double_interval_masses(gi_dist, 15)
```

## [The step is the unit](@id time-units-step)

A [`Recurrence`](@ref) steps once per index:

```math
y_t = R_t \sum_{l=1}^{L} g_l \, y_{t-l},
```

where ``t`` counts steps and ``g_l`` weights the value ``l`` steps back.
The kernel, the history, `gain` and `add` all have one value per step.
A daily model reads each of them by day.

A delay gives its masses on whole steps of its own unit:

```math
p_l = P\big(l \Delta \le D < (l + 1) \Delta\big), \qquad l = 0, \dots, L - 1,
```

where ``D`` is the delay in its own unit and ``\Delta`` is the lag width in that unit.
``\Delta`` is the `width` keyword of [`delay_masses`](@ref ComposableRecurrences.delay_masses), and `Recurrence` and [`Convolution`](@ref) pass it on.
It is 1 by default, so a delay in days gives masses on days.

```@example time-units
Recurrence(gi; lags = 15).kernel ≈ gi[2:end]
```

The kernel of a renewal process is these masses from lag 1.

::: details Discrete and continuous delays

A [discrete distribution](@ref extension-distributions) sums the masses of the whole units in each step, as in the formula above.
A continuous distribution discretised with double interval censoring takes the delay's start as uniform within its step and censors its end to whole steps.
Because of that primary window, four quarter-day masses do not sum to the daily mass.
For this discretisation, use `double_interval_censored(d; primary_event = Uniform(0, width), interval = width)` in [CensoredDistributions.jl](https://censoreddistributions.epiaware.org/stable/).

:::

## [Delays in sequence](@id time-units-chained)

A delay made of two delays in sequence, such as incubation then onset to report, has two forms.
Each is a different model.

When each delay rounds to whole steps before the next one starts, the chain's masses are the full linear convolution of the two delays' masses ``a_l`` and ``b_l``:

```math
(a \circledast b)_l = \sum_{j=0}^{l} a_j\, b_{l-j}, \qquad l = 0, \dots, L - 1.
```

A tuple of delays gives this, through the [`delay_masses`](@ref ComposableRecurrences.delay_masses) method for a tuple.
It also composes delays that are already masses, such as fitted PMFs.

When the delays add in continuous time, the sum ``D = D_1 + D_2`` is one continuous delay, censored once:

```math
p_l = P\big(l \Delta \le D_1 + D_2 < (l + 1) \Delta\big), \qquad l = 0, \dots, L - 1.
```

Compose the distributions as distributions, for example with ConvolvedDistributions, and discretise the sum as one delay.
Its masses follow the double interval censoring formula above (or `double_interval_censored` in [CensoredDistributions.jl](https://censoreddistributions.epiaware.org/stable/)).

A tuple of two separately discretised delays is the first form.
Each delay is censored on its own, then the masses are convolved.

Two gamma delays with the same scale sum to a gamma delay, so the two forms can be compared directly.

```@example time-units
d1 = double_interval_masses(Gamma(5.0, 1.0), 20)
d2 = double_interval_masses(Gamma(2.0, 1.0), 20)
chained = Convolution((d1, d2); lags = 20).kernel
summed = Convolution(double_interval_masses(Gamma(7.0, 1.0), 20); lags = 20).kernel
round(maximum(abs, chained .- summed); digits = 3)
```

The difference is the rounding that each separately censored delay carries.

## [Parameters coarser than the step](@id time-units-parameters)

A weekly reproduction number in a daily model holds each week's value over the days of that week:

```math
R_t = R^{\text{week}}_j, \qquad 7 (j - 1) < t \le 7 j.
```

The gain is data, one value per step, so it is the weekly values repeated.

```@example time-units
Rw = [1.4, 1.1, 0.8]
R = repeat(Rw; inner = 7)
R[6:9]
```

A kernel, coupling or modifier parameter that changes at a few times is given by its change points, `[t => value]` in [`TimeVarying`](@ref).
Each value holds from its start until the next.
Here imports fall each week.

```@example time-units
imports = Transform(+, TimeVarying([1 => 2.0, 8 => 0.5, 15 => 0.0]))
renewal = Recurrence(gi; lags = 15, modifiers = (imports,))
y = renewal(R; history = ones(14))
nothing # hide
```

## [Data coarser than the step, observed](@id time-units-observed)

Weekly counts of a daily model are the sums of its days:

```math
C^{\text{week}}_j = \sum_{t = 7 (j - 1) + 1}^{7 j} C_t.
```

Keep the model daily and sum its outputs in the likelihood.

```@example time-units
weekly = vec(sum(reshape(y, 7, :); dims = 1))
```

## [Data coarser than the step, driving](@id time-units-driving)

A weekly series that drives a daily model, such as a seed or an input ``w_j``, needs daily values ``x_t`` with

```math
\sum_{t = 7 (j - 1) + 1}^{7 j} x_t = w_j.
```

There are three choices.

1. Spread it uniformly, ``x_t = w_j / 7``.
   This costs nothing, but puts jumps at the week boundaries that the data do not show.
2. Infer the daily series as a latent process, with the weekly sums as its likelihood.
   This is the most faithful choice, and costs a latent series to fit.
3. Step at the data's cadence, with the delays censored on weeks through `width`.
   This needs no daily series, but loses the timing within a week.

The first is one line.

```@example time-units
w = [70.0, 140.0, 210.0]
x = repeat(w ./ 7; inner = 7)
x[6:9]
```

The third steps by week, with the delays censored on weeks.

```@example time-units
gi_weekly = double_interval_masses(gi_dist, 4; width = 7)
weekly_renewal = Recurrence(gi_weekly; lags = 4)
k = weekly_renewal.kernel
round.(k; digits = 3), round(sum(k); digits = 2)
```

A `Recurrence` kernel starts at lag 1, so the mass within one step, ``p_0``, is left out.
With a generation interval shorter than the step much of the mass lies there.
Here the kernel sums to about 0.6, so the weekly model drops the 40% of transmission that happens within the week of infection.

## [Steps finer than the data's unit](@id time-units-finer)

A model on quarter days with delays in days has ``\Delta = 0.25``.
The kernel's `lags` count steps, not days, so 10 days of a delay are 40 lags.

```@example time-units
delay_qtr = double_interval_masses(LogNormal(1.5, 0.75), 40; width = 0.25)
delay = Convolution(delay_qtr; lags = 40)
length(delay.kernel), round(sum(delay.kernel); digits = 2)
```

The history, `gain` and `add` are then given per quarter day too.
