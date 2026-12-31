# [Time units](@id time-units)

This page is for anyone whose delays, parameters or data are not on the same time unit as the model.
It shows how to match them to the model's one time unit, its step.
It assumes you have worked through [Three towns, step by step](@ref tutorial-three-towns).
Besides ComposableRecurrences, this page loads Distributions, CensoredDistributions, CairoMakie, AlgebraOfGraphics and DataFramesMeta.
[Set up](@ref setup) shows how to get them.

```@example time-units
using ComposableRecurrences, Distributions, CensoredDistributions
using ComposableRecurrences: Transform
using CairoMakie, AlgebraOfGraphics, DataFramesMeta

CairoMakie.activate!(type = "png", px_per_unit = 2)
small = (size = (600, 280),)
gi = Gamma(2.0, 2.5)   # a generation interval in days, mean 5 days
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
masses = ComposableRecurrences.delay_masses(gi, 15)

@chain DataFrame(lag = 0:14, mass = masses) begin
    data(_) * mapping(:lag, :mass) * visual(BarPlot)
    draw(_; axis = (xlabel = "Lag (days)", ylabel = "Mass"), figure = small)
end
```

A `Recurrence` built from this delay takes the masses from lag 1 as its kernel, and the mass on lag 0 as the infections that lead to more [within the same step](@ref explanation-same-step).

::: details Discrete and continuous delays

A [discrete distribution](@ref extension-distributions) sums the masses of the whole units in each step, as in the formula above.
A [continuous one](@ref extension-censored-distributions) also takes the delay's start as uniform within its step and censors its end to whole steps, so four quarter-day masses do not sum to the daily mass.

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

Compose the distributions as distributions, for example with ConvolvedDistributions, and pass the sum as one delay.
Its masses come from the [CensoredDistributions](@ref extension-censored-distributions) extension.

A tuple of two continuous delays is the first form.
Each delay is censored on its own, then the masses are convolved.

Two gamma delays with the same scale sum to a gamma delay, so the two forms can be compared directly.

```@example time-units
chained = Convolution((Gamma(5.0, 1.0), Gamma(2.0, 1.0)); lags = 20).kernel
summed = Convolution(Gamma(7.0, 1.0); lags = 20).kernel

@chain DataFrame(
    lag = repeat(0:19, 2), mass = vcat(chained, summed),
    form = repeat(["tuple", "one delay"], inner = 20)
) begin
    data(_) * mapping(:lag, :mass, color = :form => "") *
        visual(ScatterLines, linewidth = 2)
    draw(_; axis = (xlabel = "Lag (days)", ylabel = "Mass"), figure = small)
end
```

The two are close.
The tuple is a little wider, from the rounding that each separately censored delay carries.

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
   This keeps the daily timing, and costs a latent series to fit.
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
weekly_renewal = Recurrence(gi; lags = 4, width = 7)
round.(ComposableRecurrences.delay_masses(gi, 4; width = 7); digits = 3)
```

With a generation interval shorter than the step much of its mass lies within one step.
Here about 40% is on lag 0, the infections that lead to more within their own week, and the renewal [keeps them](@ref explanation-same-step).
A reproduction number above about 2.5 would then give infections without end within the week, so a growing epidemic needs a shorter step.

## [Steps finer than the data's unit](@id time-units-finer)

A model on quarter days with delays in days has ``\Delta = 0.25``.
The kernel's `lags` count steps, not days, so 10 days of a delay are 40 lags.

```@example time-units
delay = Convolution(LogNormal(1.5, 0.75); lags = 40, width = 0.25)
length(delay.kernel), round(sum(delay.kernel); digits = 2)
```

The history, `gain` and `add` are then given per quarter day too.
