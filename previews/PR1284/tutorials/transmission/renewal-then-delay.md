# A renewal process with susceptible depletion and a reporting delay

## Introduction

This tutorial is for a user building their first model of one population. It builds the model in three parts:
- a renewal process for infections, with a reproduction number that changes over time [[1](/reference/references#Fraser2007), [2](/reference/references#Cori2013)];

- depletion of a finite susceptible population, in two forms;

- reported cases as a share of infections after a delay.

It also compares a seed of one day with a seed on an exponential growth path.

It assumes you have read [Three towns, step by step](/tutorials/getting-started/three-towns#tutorial-three-towns).

## Packages used

```julia
using ComposableRecurrences
using ComposableRecurrences: Depletion, Floor, exponential_history
using CairoMakie, AlgebraOfGraphics, DataFramesMeta

CairoMakie.activate!(type = "png", px_per_unit = 2)
```

Two functions draw every figure.

```julia
# The named series, each a vector over `days`, as one long table.
function long(series::Pair...; days = eachindex(last(first(series))))
    table = DataFrame("day" => collect(days), series...)
    return stack(table, Not(:day); variable_name = :series)
end

# Lines of `:value` against `:day`, one colour a series, with `kwargs`
# passed to the axis.
function lines_by(table; kwargs...)
    layers = data(table) * mapping(:day, :value, color = :series => "") *
        visual(Lines, linewidth = 2)
    return draw(layers; axis = (; xlabel = "Day", kwargs...))
end
```

## A renewal process

Infections on day $t$ are a weighted sum of earlier infections, scaled by the reproduction number:

$$I_t = R_t \sum_{l=1}^{L} g_l \, I_{t-l}, \qquad
R_t = \begin{cases} 1.4, & t \le 30, \\ 0.9, & 30 < t \le 50, \\ 1.2, & t > 50, \end{cases}$$

where $I_t$ is the number of infections on day $t$ and $R_t$ the reproduction number. The weight of the generation interval on lag $l$ is $g_l$, with $L = 5$ lags. $R_t$ is the gain of the [`Recurrence`](/lib/public#ComposableRecurrences.Recurrence) and $g$ its kernel. The history is 5 infections on the day before day 1, and the run covers $T = 80$ days.

```julia
gi = [0.1, 0.3, 0.3, 0.2, 0.1]
T = 80
R = [t <= 30 ? 1.4 : t <= 50 ? 0.9 : 1.2 for t in 1:T]

# Infections on days 1 to `length(R)` of the renewal process with
# generation interval `gi`, after applying `modifiers`.
function infections(gi, R, history; modifiers = ())
    return Recurrence(gi; modifiers)(R; history)
end

single_seed = infections(gi, R, [5.0])
lines_by(long("Infections" => single_seed); ylabel = "Infections")
```

### Seeding on a growth path

A [seed](/explanation/operators#explanation-seeding) of $L$ days that grows at rate $r$ per day is

$$h_l = I_0 \, e^{r (l - L)}, \quad l = 1, \dots, L,$$

where $h_l$ is the seed on the $l$-th of the $L$ days before day 1 and $I_0$ the seed on the last of them. [`exponential_history`](/lib/public#ComposableRecurrences.exponential_history) returns $h$. Here $I_0 = 5$ and $r = 0.12$, close to the growth rate of this renewal process at $R_t = 1.4$. A run on a growth path of rate $r$ has a daily growth ratio $I_t / I_{t-1}$ of $e^{r}$.

```julia
r0 = 0.12
growing = exponential_history(5.0, r0, length(gi))

# The ratio of each value of `y` to the one before it.
growth_ratio(y) = y[2:end] ./ y[1:(end - 1)]

ratios = long(
    "Growing seed" => growth_ratio(infections(gi, R, growing))[1:24],
    "Single seed day" => growth_ratio(single_seed)[1:24];
    days = 2:25
)
lines_by(ratios; ylabel = "Daily growth ratio", limits = (nothing, (0, 2)))
```

With the growing seed the ratio is between 1.1265 and 1.1272 on days 2 to 25, against $e^{0.12} = 1.1275$. With a single seed day it ranges from 1.06 to 3.14 over the same days.

## Susceptible depletion

A [`Depletion`](/lib/public#ComposableRecurrences.Depletion) draws the infections of each day from a pool $S_t$ of susceptible people in a population of $N$:

$$v_t = R_t \sum_{l=1}^{L} g_l \, I_{t-l}, \qquad
I_t = \begin{cases}
  S_{t-1} \big(1 - e^{-v_t / N}\big) & \text{hazard form,} \\
  v_t \max\big(\max(S_{t-1} / N,\ 0),\ 10^{-6}\big) & \text{floored form,}
\end{cases} \qquad
S_t = S_{t-1} - I_t,$$

where $v_t$ is the number of new infections before depletion and $S_0 = N$. `Depletion(N)` takes the [hazard form](/lib/public#ComposableRecurrences.Hazard), and `Depletion(N, Floor())` the [floored form](/lib/public#ComposableRecurrences.Floor). Here $N = 2000$ and $R_t = 1.8$ on every day.

```julia
N = 2_000.0
R_high = fill(1.8, T)
hazard = infections(gi, R_high, [5.0]; modifiers = (Depletion(N),))
floored = infections(gi, R_high, [5.0]; modifiers = (Depletion(N, Floor()),))

lines_by(long("Hazard" => hazard, "Floor" => floored); ylabel = "Infections")
```

The susceptible pool after day $t$ is $N$ less the infections up to day $t$.

```julia
# The pool left after each day, from a population `N` and `infections`.
susceptible(N, infections) = N .- cumsum(infections)

lines_by(
    long(
        "Hazard" => susceptible(N, hazard),
        "Floor" => susceptible(N, floored)
    );
    ylabel = "Susceptible"
)
```

The hazard form peaks at 84 infections on day 24 and leaves 531 people susceptible on day 80. The floored form peaks at 90 infections on the same day and leaves 494.

>
> The hazard form draws $S_{t-1} (1 - e^{-v_t / N})$ and the floored form about $S_{t-1} v_t / N$. Since $1 - e^{-x} < x$ for $x > 0$, the hazard form draws less from the same pool.
>

## Reported cases

Reports are a share $\rho$ of the infections of the hazard form, after a delay:

$$C_t = \rho \sum_{l=0}^{L_w - 1} w_l \, I_{t-l},$$

where $C_t$ is the number of reports on day $t$ and $w_l$ the weight of the reporting delay on lag $l$, with $L_w = 7$ lags. $w$ is the kernel of a [`Convolution`](/lib/public#ComposableRecurrences.Convolution) and $\rho = 0.4$ its gain.

```julia
delay = Convolution([0.0, 0.1, 0.25, 0.3, 0.2, 0.1, 0.05])
reports = delay(hazard; gain = 0.4)

lines_by(long("Infections" => hazard, "Reports" => reports); ylabel = "Count")
```

Reports peak at 33 on day 27, three days after infections peak.

## Performance

The timed model is a seeded renewal process with hazard depletion over 200 days, with a generation interval of 20 lags. The figure gives its minimum time and that of a preallocated hand-written loop of the same model.

```julia
performance_plot("renewal")
```

## References
1. C. Fraser. _Estimating individual and household reproduction numbers in an emerging epidemic_. [PLoS ONE **2**, e758](https://doi.org/10.1371/journal.pone.0000758) (2007).

2. A. Cori, N. M. Ferguson, C. Fraser and S. Cauchemez. _A new framework and software to estimate time-varying reproduction numbers during epidemics_. [American Journal of Epidemiology **178**, 1505–1512](https://doi.org/10.1093/aje/kwt133) (2013).

## Learning more
- [Imported cases](/tutorials/transmission/imported-cases#tutorial-imports) adds infections from outside to this model, before and after depletion.

- [Vaccination](/tutorials/populations-and-places/vaccination#tutorial-vaccination) adds a second pool of vaccinated people.

- [Clinical outcomes](/tutorials/delays-and-reporting/clinical-outcomes#tutorial-clinical-outcomes) chains further delays after the infections.
