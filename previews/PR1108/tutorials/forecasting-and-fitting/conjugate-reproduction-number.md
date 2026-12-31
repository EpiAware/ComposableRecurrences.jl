# Conjugate gamma–Poisson estimation of the instantaneous reproduction number

## Introduction

This page is for readers who want the instantaneous reproduction number $R_t$ over windows of days from daily counts of new infections, with an exact posterior and no sampler. Under a Poisson renewal model with a gamma prior, the posterior of each window is a gamma distribution whose parameters are two sums: of the counts and of the infection pressure [[2](/reference/references#Cori2013)]. One call to [`pressure`](/lib/public#ComposableRecurrences.pressure) and one to [`window_sums`](/lib/public#ComposableRecurrences.window_sums) give the posterior of every window, and one call covers thousands of simulated outbreaks held as strata.

Conjugate updates are one way to fit these models. The operators are ordinary differentiable Julia functions, so any fitting approach works with them, including particle filters, optimisation and MCMC with [Turing.jl](https://turinglang.org) or a similar package. For Bayesian fitting we recommend [Wren.jl](https://juliabayes.org/Wren.jl/).

The page first estimates $R_t$ by week for one simulated outbreak. It then adapts the same two calls to common features of real data: the choice of window, several regions, a changing generation interval, imported cases and depletion. The counts are simulated and treated as observed in full. [Overdispersed counts](/tutorials/forecasting-and-fitting/overdispersed-reproduction-number#tutorial-conjugate-overdispersion) extends the same calls to counts that vary more than a Poisson count.

It assumes you have read [Three towns, step by step](/tutorials/getting-started/three-towns#tutorial-three-towns) and [The reproduction number from a run](/tutorials/transmission/reproduction-number#tutorial-reproduction-number), which introduces the pressure.

## Packages used

Besides ComposableRecurrences, this page loads Distributions, CairoMakie, AlgebraOfGraphics and DataFramesMeta. [Set up](/tutorials/index#setup) shows how to get them.

```julia
using ComposableRecurrences
using ComposableRecurrences: Primary, Recent, Transform, pressure,
    window_sums
using Distributions: Gamma, Poisson, mean, quantile, rate, shape
using Random, Statistics
using CairoMakie, AlgebraOfGraphics, DataFramesMeta

CairoMakie.activate!(type = "png", px_per_unit = 2)
```

## Model

Let $I_t$ be the number of new infections on day $t$ and $g_s$ the probability that the generation interval is $s$ days, for $s = 1, \dots, L$. Incidence follows a renewal equation [[1](/reference/references#Fraser2007)] with Poisson counts,

$$\begin{aligned}
\Lambda_t &= \sum_{s=1}^{L} g_s \, I_{t-s}, \\
I_t \mid I_{t-1}, I_{t-2}, \dots &\sim \operatorname{Poisson}(R_t \, \Lambda_t),
\end{aligned}$$

where $\Lambda_t$ is the infection pressure on day $t$ and $R_t$ the instantaneous reproduction number. The reproduction number is constant over a window of days $w = \{a_w, \dots, b_w\}$, with prior $R_w \sim \operatorname{Gamma}(\alpha, \beta)$ of shape $\alpha$ and rate $\beta$. The posterior distribution is then

$$R_w \mid I_{b_w}, I_{b_w - 1}, \dots \sim
\operatorname{Gamma}\Big(\alpha + \sum_{t \in w} I_t,\ \beta + \sum_{t \in w} \Lambda_t\Big).$$

The posterior mean is the ratio of the two parameters.

>
> Given the incidence before day $t$, the pressure $\Lambda_t$ is a known number. The likelihood of the counts in the window, each conditional on the counts before it, is then
>
> $$\prod_{t \in w} \operatorname{Poisson}(I_t \mid R_w \Lambda_t)
> \propto R_w^{\sum_{t \in w} I_t} \exp\Big(-R_w \sum_{t \in w} \Lambda_t\Big),$$
>
> which is the kernel of a gamma density in $R_w$. This is the estimator of [[2](/reference/references#Cori2013)], who parameterise the gamma distribution by its shape and its scale $1 / \beta$. The posterior coefficient of variation is $(\alpha + \sum_{t \in w} I_t)^{-1/2}$, which depends on the data only through the number of cases in the window.
>

>
> The posterior is exact under four conditions.
> - Each count is Poisson given the earlier counts, with mean $R_t \Lambda_t$.
>
> - The generation interval $g$ is known and has no mass at lag 0.
>
> - The incidence is observed completely and without delay on every day up to $b_w$, including the $L$ days before day 1.
>
> - $R_t$ is constant within the window, and its prior distribution is gamma.
>
>
> The likelihood conditions on the incidence before the window and assumes nothing about how that incidence arose. The joint likelihood of all days is the product of the window likelihoods. With independent priors, the $R_w$ of windows that share no day are therefore independent in the posterior. Windows that overlap each have an exact posterior under their own model, and these posteriors do not form one joint distribution.
>
> The posterior is not exact in the following cases.
> - When the generation interval is uncertain, the posterior is a mixture of gamma distributions over the distribution of $g$.
>
> - Cases are reported with a delay or with a probability below one, so $\Lambda_t$ depends on infections that are not observed.
>
> - The most recent counts are incomplete, so $\sum_{t \in w} I_t$ is too small in the last windows and the posterior is biased downwards.
>
> - The incidence before day 1 is not known, so $\Lambda_t$ is too small on the first $L$ days and the posterior is biased upwards.
>
>

## Computation

The computation has three steps, each one function call. [`pressure(renewal, incidence; history)`](/lib/public#ComposableRecurrences.pressure) returns $\Lambda_t$ for every day, where `renewal` is the [`Recurrence`](/lib/public#ComposableRecurrences.Recurrence) with kernel $g$ and `history` holds the incidence before day 1. [`window_sums(x, starts, stops)`](/lib/public#ComposableRecurrences.window_sums) returns the sum of `x` over each window. The posterior parameters are then

$$\alpha_w = \alpha + \sum_{t \in w} y_t, \qquad
\beta_w = \beta + \sum_{t \in w} E_t,$$

where $y_t$ are the counts that the model explains and $E_t$ the multiplier of $R_w$ in their mean. In the model above $y_t = I_t$ and $E_t = \Lambda_t$. The functions below take $y$ and $E$ as arguments, so each later variation supplies its own. A set of windows is a named tuple of first and last days.

```julia
# Windows of `width` days that end on each day of `days` in turn.
function sliding(width, days)
    stops = (first(days) + width - 1):last(days)
    return (starts = stops .- (width - 1), stops = stops)
end

# Windows of `width` days that follow one another over `days`.
function consecutive(width, days)
    starts = first(days):width:(last(days) - width + 1)
    return (starts = starts, stops = starts .+ (width - 1))
end

# The sums of the counts `y` and of the multipliers `E` over each window.
function window_totals(y, E, w)
    return (
        cases = window_sums(y, w.starts, w.stops),
        pressure = window_sums(E, w.starts, w.stops),
    )
end

# The gamma posterior of each window, from a gamma prior and the totals.
function gamma_posterior(prior, totals)
    return Gamma.(
        shape(prior) .+ totals.cases,
        1 ./ (rate(prior) .+ totals.pressure)
    )
end
```

`Distributions.Gamma` takes a shape and a scale, so the second argument is $1 / \beta_w$. Two more functions summarise and draw a set of posterior distributions.

```julia
# The mean and central 95% interval of each posterior, one for each day.
function summarise(posterior, days; series = "Posterior")
    return DataFrame(
        day = collect(days), mean = mean.(posterior),
        lower = quantile.(posterior, 0.025),
        upper = quantile.(posterior, 0.975), series = series
    )
end

# A line and a band by day for each series, with `truth` dashed in black.
function plot_posterior(df, truth; col = nothing, kwargs...)
    order = sorter(unique(df.series))
    by = col === nothing ? mapping(color = :series => order => "") :
        mapping(color = :series => order => "", col = col => order)
    estimate = data(df) * by * (
        mapping(:day, :lower, :upper) * visual(Band, alpha = 0.3) +
            mapping(:day, :mean) * visual(Lines, linewidth = 2)
    )
    reference = data(truth) * mapping(:day, :R) *
        visual(Lines, color = :black, linestyle = :dash)
    axis = (; xlabel = "Day", ylabel = "Reproduction number", kwargs...)
    return draw(
        estimate + reference; axis, legend = (show = false,),
        figure = (size = (640, 300),)
    )
end
```

## Check on simulated data

### Simulation

The simulation draws from the model of [the first section](/tutorials/forecasting-and-fitting/conjugate-reproduction-number#conjugate-model). Each count is the Poisson quantile at a uniform draw $u_t$,

$$I_t = F^{-1}_{\operatorname{Poisson}(R_t \Lambda_t)}(u_t), \qquad
u_t \sim \operatorname{Uniform}(0, 1),$$

where $F^{-1}$ is the quantile function. The recurrence is deterministic once the draws are made. The count is a [`Transform`](/lib/public#ComposableRecurrences.Transform) modifier that reads $u_t$ as a [`TimeVarying`](/lib/public#ComposableRecurrences.TimeVarying) parameter.

```julia
poisson_count(v, u) = float(quantile(Poisson(v), u))
per_day(u::AbstractVector) = TimeVarying(u)
per_day(u::AbstractMatrix) = TimeVarying(PerStratum(u))

# A modifier that replaces each value by a count drawn from it with `u`.
counts(u; draw = poisson_count) = Transform(draw, per_day(u))
```

The generation interval has $L = 6$ lags and a mean of 3.4 days. The simulation runs for $T = 70$ days from 10 infections on each of the 6 days before day 1. $R_t$ is 1.6 on days 1 to 28, 0.8 on days 29 to 49 and 1.2 on days 50 to 70.

```julia
gi = [0.05, 0.2, 0.3, 0.25, 0.12, 0.08]
L = length(gi)
T = 70
R = [t <= 28 ? 1.6 : t <= 49 ? 0.8 : 1.2 for t in 1:T]
seed = fill(10.0, L)
u = rand(Xoshiro(1), T)
renewal = Recurrence(gi; modifiers = (counts(u),))
incidence = renewal(R; history = seed)
truth = DataFrame(day = 1:T, R = R)

@chain DataFrame(day = 1:T, incidence = incidence) begin
    data(_) * mapping(:day, :incidence) * visual(Scatter, color = :black)
    draw(
        _; axis = (xlabel = "Day", ylabel = "Incidence"),
        figure = (size = (640, 300),)
    )
end
```

Incidence grows, falls after day 28 and grows again after day 49, following the three levels of $R_t$.

### Posterior against the simulating values

The windows are the ten weeks of the run, so $R_t$ is constant within each window as the model assumes. The prior has mean 5 and standard deviation 5, which is $\alpha = 1$ and $\beta = 0.2$, the prior of [[9](/reference/references#Thompson2019)]. `pressure` reads the kernel of `renewal` and ignores its modifiers.

```julia
prior = Gamma(1, 5)
weeks = consecutive(7, 1:T)
Λ = pressure(renewal, incidence; history = seed)
posterior = gamma_posterior(prior, window_totals(incidence, Λ, weeks))
week_of_day = repeat(1:length(posterior); inner = 7)
plot_posterior(summarise(posterior[week_of_day], 1:T), truth)
```

The line is the posterior mean, the band the central 95% posterior interval and the dashed line the simulating $R_t$.

### Calibration

Before using the estimate on data, you can check the whole set-up by simulation. Draw $R$ from the prior, simulate data from the model, and count how often the central interval at each level contains the drawn $R$,

$$R^{(i)} \sim \operatorname{Gamma}(1, 0.2), \qquad
I^{(i)}_t \sim \operatorname{Poisson}\big(R^{(i)} \Lambda^{(i)}_t\big), \qquad i = 1, \dots, 2000.$$

If the posterior is exact, the share equals the level. The replicates are the [strata](/explanation/operators#explanation-step) of one recurrence, so one call simulates 2000 runs of 10 days and one call returns their pressures.

```julia
# Whether the central interval of each posterior contains `value`.
function covers(posterior, value, level)
    lower = quantile.(posterior, (1 - level) / 2)
    upper = quantile.(posterior, (1 + level) / 2)
    return lower .<= value .<= upper
end

n = 2000
rng = Xoshiro(2)
R_drawn = rand(rng, prior, n)
replicates = Recurrence(gi; modifiers = (counts(rand(rng, n, 10)),))
seeds = repeat(seed', n)
runs = replicates(repeat(R_drawn, 1, 10); history = seeds)
Λ_runs = pressure(replicates, runs; history = seeds)
whole = (starts = [1], stops = [10])
fits = vec(gamma_posterior(prior, window_totals(runs, Λ_runs, whole)))
levels = 0.05:0.1:0.95
calibration = DataFrame(
    level = levels,
    share = [mean(covers(fits, R_drawn, level)) for level in levels],
    error = @. 2 * sqrt(levels * (1 - levels) / n)
)
draw(
    data(calibration) * (
        mapping(:level, :level) *
            visual(Lines, color = :black, linestyle = :dash) +
            mapping(:level, :share) * visual(Scatter) +
            mapping(:level, :share, :error) * visual(Errorbars)
    );
    axis = (xlabel = "Level of the interval", ylabel = "Share covered"),
    figure = (size = (400, 360),)
)
```

Each point is the share of replicates whose interval contains the drawn $R$, with a bar of two binomial standard errors either side. The points follow the dashed line, where the share equals the level.

## Variations with a gamma posterior

Real data rarely match the model of the first section exactly. The posterior stays gamma whenever the mean of each explained count $y_t$ is $R_w E_t$, with $E_t$ fixed by the earlier counts and by known quantities. Each variation below is a common feature of real data, and each states its $y_t$ and $E_t$ and passes them to `window_totals`.

### Window width

The width of the window trades noise against delay. A short window follows changes in $R_t$ quickly but has few cases and a wide interval. A long window has a narrow interval but blurs changes. A window of $k$ days that ends on day $t$ uses the last $k$ days of $I$ and $\Lambda$, and the windows below slide by one day.

```julia
widths = (3, 7, 14)
by_width = map(widths) do k
    w = sliding(k, 1:T)
    fit = gamma_posterior(prior, window_totals(incidence, Λ, w))
    summarise(fit, w.stops; series = "$k days")
end
plot_posterior(reduce(vcat, by_width), truth; col = :series)
```

The 14-day windows lag behind each change in $R_t$, and the 3-day windows are the noisiest. The next figure gives the mean width of the 95% interval, and the share of windows whose interval contains the simulating $R_t$ of their last day.

```julia
interval_width(df) = mean(df.upper .- df.lower)
share_covered(df) = mean(df.lower .<= R[df.day] .<= df.upper)
panels = ["Mean interval width", "Share covered"]
by_window = DataFrame(
    days = repeat(collect(widths), 2), panel = repeat(panels; inner = 3),
    value = [interval_width.(by_width)..., share_covered.(by_width)...]
)
draw(
    data(by_window) *
        mapping(:days, :value; col = :panel => sorter(panels)) *
        visual(ScatterLines);
    axis = (xlabel = "Window width (days)", ylabel = "", xticks = [3, 7, 14]),
    facet = (; linkyaxes = :none), figure = (size = (640, 300),)
)
```

Wider windows give narrower intervals and cover the simulating value less often, since more of them contain a change.

>
> A window of $k$ days that ends on day $t$ is $w = \{t - k + 1, \dots, t\}$, and its posterior is
>
> $$R_w \mid I_t, I_{t-1}, \dots \sim \operatorname{Gamma}\Big(\alpha + \sum_{j=0}^{k-1} I_{t-j},\ \beta + \sum_{j=0}^{k-1} \Lambda_{t-j}\Big).$$
>
> Each posterior is exact for the model in which $R$ is constant over that window. Sliding windows overlap, so the posteriors of different days are not jointly a posterior distribution.
>

### Strata, pooled and coupled

Data often come by region. Each region can have its own $R_t$, or the regions can share one, which narrows the interval. When regions infect each other, the pressure on each region includes infections from the others.

The posterior of each region's $R_w$ is gamma with $y_t = I_{t,i}$ and $E_t = \Lambda_{t,i}$, the pressure that region $i$ receives. A shared $R_w$ adds the two totals over regions. Three regions with no coupling share the $R_t$ above and start from 2, 5 and 20 infections a day.

>
> With strata $i = 1, \dots, S$ and a coupling $K$, the pressure on stratum $i$ mixes the strata,
>
> $$\Lambda_{t,i} = \sum_{j=1}^{S} K_{ij} \sum_{s=1}^{L} g_s \, I_{t-s,j}, \qquad
> I_{t,i} \sim \operatorname{Poisson}(R_{w,i} \, \Lambda_{t,i}).$$
>
> $\Lambda_{t,i}$ is fixed by the earlier counts of all strata, so the posterior of each $R_{w,i}$ is gamma. The likelihood is a product over strata, so the $R_{w,i}$ are independent in the posterior. If the strata share one reproduction number $R_w$, its posterior adds the totals over strata,
>
> $$R_w \mid \cdot \sim \operatorname{Gamma}\Big(\alpha + \sum_{i=1}^{S} \sum_{t \in w} I_{t,i},\ \beta + \sum_{i=1}^{S} \sum_{t \in w} \Lambda_{t,i}\Big).$$
>
> Both are exact.
>

```julia
region_names = ["Region 1", "Region 2", "Region 3"]
region_seeds = [2.0, 5.0, 20.0] .* ones(1, L)
U = rand(Xoshiro(3), 3, T)
regions = Recurrence(gi; modifiers = (counts(U),))
by_region = regions(repeat(R', 3); history = region_seeds)
Λ_regions = pressure(regions, by_region; history = region_seeds)
totals = window_totals(by_region, Λ_regions, weeks)
separate = gamma_posterior(prior, totals)

# The totals of a set of strata added over the strata.
pool(totals) = map(x -> vec(sum(x; dims = 1)), totals)
pooled = gamma_posterior(prior, pool(totals))

strata_fits = [
    summarise(fit[week_of_day], 1:T; series = name) for (fit, name) in
        zip((eachrow(separate)..., pooled), (region_names..., "Pooled"))
]
plot_posterior(reduce(vcat, strata_fits), truth; col = :series)
```

The next figure sets the mean width of the 95% interval against the number of infections it uses.

```julia
region_totals = vec(sum(by_region; dims = 2))
narrowing = DataFrame(
    infections = [region_totals; sum(region_totals)],
    width = interval_width.(strata_fits), series = [region_names; "Pooled"]
)
draw(
    data(narrowing) *
        mapping(
        :infections, :width;
        color = :series => sorter([region_names; "Pooled"]) => ""
    ) *
        visual(Scatter, markersize = 14);
    axis = (xlabel = "Infections", ylabel = "Mean interval width"),
    figure = (size = (640, 300),)
)
```

The interval narrows as the number of infections grows, and the pooled interval is the narrowest.

With a coupling, the same two calls apply, since `pressure` applies the coupling of the recurrence it is given. In the next run region 1 receives 10% of its pressure from region 2, and region 3 receives 20% of its pressure from region 2. The reproduction numbers are constant at 0.7, 1.3 and 1.0, and there is one window of 70 days.

```julia
K = [0.9 0.1 0.0; 0.0 1.0 0.0; 0.0 0.2 0.8]
R_regions = [0.7, 1.3, 1.0]
coupled = Recurrence(gi; coupling = K, modifiers = (counts(U),))
mixed = coupled(repeat(R_regions, 1, T); history = region_seeds)
all_days = (starts = [1], stops = [T])

# The posterior of each stratum's `R` over one window, as rows of a table.
function one_window(operator, y; history, label)
    Λ = pressure(operator, y; history)
    fit = vec(gamma_posterior(prior, window_totals(y, Λ, all_days)))
    df = summarise(fit, region_names; series = label)
    return rename(df, :day => :region)
end

coupling_table = vcat(
    one_window(coupled, mixed; history = region_seeds, label = "With K"),
    one_window(
        Recurrence(gi), mixed; history = region_seeds, label = "Without K"
    )
)
simulated = DataFrame(region = region_names, R = R_regions)
labels = sorter("With K", "Without K")
draw(
    data(coupling_table) *
        mapping(color = :series => labels => "", dodge_x = :series => labels) *
        (
        mapping(:region, :mean) * visual(Scatter) +
            mapping(:region, :lower, :upper) * visual(Rangebars)
    ) +
        data(simulated) * mapping(:region, :R) *
        visual(Scatter, color = :black, marker = :xcross),
    scales(DodgeX = (; width = 0.4));
    axis = (xlabel = "", ylabel = "Reproduction number"),
    figure = (size = (640, 300),)
)
```

The points are the posterior means, the bars the 95% intervals and the crosses the simulating values. With the coupling, the posterior means are close to the simulating values. Without it, the infections that regions 1 and 3 receive from region 2 are attributed to their own transmission, and both estimates are near 1.3.

The gamma posterior requires that $R_{w,i}$ multiplies the pressure that stratum $i$ receives, as the gain of a [`Recurrence`](/lib/public#ComposableRecurrences.Recurrence) does. A separate $R$ for each infecting stratum makes the mean a sum over several unknowns, and the posterior is not gamma.

### A generation interval that changes over time

The generation interval can change during an outbreak, for example as isolation shortens it. It can depend on the day of the new infection, $g_s(t)$, or on the day the infector was infected, $g_s(t - s)$. Either way the pressure is fixed by the earlier counts when every $g_s(\cdot)$ is known, so the posterior is gamma with $E_t$ that pressure. A [`TimeVarying`](/lib/public#ComposableRecurrences.TimeVarying) kernel holds one column of $g$ for each day and gives the first form, and with [`Primary()`](/lib/public#ComposableRecurrences.Primary) the second.

>
> $$\Lambda^{\text{day}}_t = \sum_{s=1}^{L} g_s(t) \, I_{t-s}, \qquad
> \Lambda^{\text{cohort}}_t = \sum_{s=1}^{L} g_s(t - s) \, I_{t-s}.$$
>

In the next run the generation interval shortens from a mean of 3.4 days to a mean of 2.5 days for infections from day 29. The estimate with the changing kernel is set against one that keeps the first kernel throughout.

```julia
short = [0.25, 0.35, 0.2, 0.12, 0.05, 0.03]
G = reduce(hcat, (t <= 28 ? gi : short for t in 1:T))
changing = Recurrence(TimeVarying(G); modifiers = (counts(u),))
shortened = changing(R; history = seed)

week = sliding(7, 1:T)
gi_fits = map(
    (changing, Recurrence(gi)), ("g by day", "g fixed at its first value")
) do operator, label
    Λ_g = pressure(operator, shortened; history = seed)
    fit = gamma_posterior(prior, window_totals(shortened, Λ_g, week))
    summarise(fit, week.stops; series = label)
end
plot_posterior(reduce(vcat, gi_fits), truth; col = :series)
```

The fixed kernel is too long after day 28, which moves the estimate away from 1: down while incidence falls and up while it grows.

A cohort kernel needs a column for the day of every infector, including those in the history. The history is therefore placed on days 1 to $L$ of the kernel's calendar, and the run starts on day $L + 1$.

```julia
G_cohort = reduce(hcat, (t <= L + 28 ? gi : short for t in 1:(L + T)))
u_cohort = vcat(zeros(L), u)
cohorts = Recurrence(
    TimeVarying(G_cohort, Primary()); modifiers = (counts(u_cohort),)
)
R_cohort = vcat(ones(L), R)
by_cohort = cohorts(R_cohort; history = seed, start = L + 1)
Λ_cohort = pressure(cohorts, by_cohort; history = seed, start = L + 1)
cohort_fit = gamma_posterior(
    prior, window_totals(by_cohort, Λ_cohort, weeks)
)
plot_posterior(summarise(cohort_fit[week_of_day], 1:T), truth)
```

The window indices count from the first day of the run, so `weeks` applies unchanged.

### Imported cases

Cases infected outside the population add to the pressure but are not caused by it. Counting them as local overstates $R_t$. With $\iota_t$ imported and $I^{\text{loc}}_t$ local cases on day $t$, the posterior is gamma with $y_t = I^{\text{loc}}_t$ and $E_t = \Lambda_t$, where the pressure counts both. This is the treatment of imported cases of [[9](/reference/references#Thompson2019)], and it is exact when each case is known to be local or imported.

>
> $$\Lambda_t = \sum_{s=1}^{L} g_s \big(I^{\text{loc}}_{t-s} + \iota_{t-s}\big), \qquad
> I^{\text{loc}}_t \sim \operatorname{Poisson}(R_w \Lambda_t).$$
>
> The model places no distribution on $\iota_t$.
>

In the simulation the imports are a [`Transform(+, ι)`](/lib/public#ComposableRecurrences.Transform) after the count, so they are added to the local cases and enter the pressure of later days. Here 15 cases a day are imported on days 29 to 49.

```julia
ι = [29 <= t <= 49 ? 15.0 : 0.0 for t in 1:T]
imports = Transform(+, TimeVarying(ι))
open_population = Recurrence(gi; modifiers = (counts(u), imports))
all_cases = open_population(R; history = seed)
Λ_open = pressure(open_population, all_cases; history = seed)
import_fits = map(
    (all_cases .- ι, all_cases), ("Local cases", "All cases")
) do y, label
    fit = gamma_posterior(prior, window_totals(y, Λ_open, weeks))
    summarise(fit[week_of_day], 1:T; series = label)
end
plot_posterior(reduce(vcat, import_fits), truth; col = :series)
```

Over days 29 to 49, the days with imports, the estimate from local cases is near the simulating value of 0.8. Counting the imports as local attributes them to transmission and raises the estimate.

### A known multiplier of the pressure

A known multiplier $m_t$ of the pressure, such as the share of the population still susceptible, separates the reproduction number in a fully susceptible population from the effective one. The posterior of $R_w$ is gamma with $y_t = I_t$ and $E_t = m_t \Lambda_t$. The same holds for any known $m_t$, such as the effect of a vaccination programme with known coverage and efficacy.

>
> $$I_t \sim \operatorname{Poisson}(R_w \, m_t \, \Lambda_t), \qquad
> m_t = 1 - \frac{1}{N} \sum_{\tau < t} I_\tau .$$
>
> $m_t$ must be fixed by the earlier counts and by known quantities, and must not depend on $R_w$. The [hazard form](/lib/public#ComposableRecurrences.Hazard) of a [`Depletion`](/lib/public#ComposableRecurrences.Depletion) has mean $S_{t-1} \big(1 - e^{-R_w \Lambda_t / N}\big)$, which is not proportional to $R_w$, and its posterior is not gamma.
>

In the simulation $m_t$ is a [`Recent`](/lib/public#ComposableRecurrences.Recent) parameter, which reads the sum of the earlier counts. For the estimate, the gain of a [`Convolution`](/lib/public#ComposableRecurrences.Convolution) on lags 1 to $L$ multiplies the pressure by $m_t$. $R_t$ is 1.8 on every day and the population is $N = 5000$.

```julia
N = 5000.0
susceptible_share = 1 - Recent(L + T) / N
depleting = Recurrence(
    gi; modifiers = (Transform(*, susceptible_share), counts(u))
)
outbreak = depleting(fill(1.8, T); history = seed)

earlier = Convolution(ones(L + T); lags = 1:(L + T))
m = 1 .- earlier(outbreak; history = seed) ./ N
exposure = Convolution(gi; lags = 1:L)(outbreak; gain = m, history = seed)
Λ_outbreak = pressure(depleting, outbreak; history = seed)
days = 1:49
depletion_fits = map(
    (exposure, Λ_outbreak), ("E = m Λ", "E = Λ")
) do E, label
    fit = gamma_posterior(prior, window_totals(outbreak, E, weeks))
    summarise(fit[week_of_day[days]], days; series = label)
end
plot_posterior(
    reduce(vcat, depletion_fits), DataFrame(day = days, R = 1.8);
    col = :series
)
```

With $E_t = m_t \Lambda_t$ the posterior is that of the simulating value 1.8. With $E_t = \Lambda_t$ it is that of the effective reproduction number $1.8 \, m_t$, which falls as the population is depleted. The figure stops at day 49, after which the run has one more infection.

### Case reproduction number

The _case reproduction number_ of day $s$ is the expected number of infections caused by one infection on day $s$ [[1](/reference/references#Fraser2007), [6](/reference/references#Wallinga2004)]. It answers how many people someone infected on day $s$ goes on to infect, where $R_t$ answers how many people each infectious person infects on day $t$. It is the instantaneous reproduction number summed forward over the generation interval, so it is a weighted sum of the window posteriors. The weights are the [forward sum](/tutorials/delays-and-reporting/three-towns-forward#forward-sum), the transpose of the convolution with $g$, applied to the indicator of each window. $R^c_s$ needs $R_t$ up to day $s + L$, so it is defined up to day $T - L$.

>
> $$R^c_s = \sum_{l=1}^{L} g_l \, R_{s+l} = \sum_{w} c_{s,w} \, R_w, \qquad
> c_{s,w} = \sum_{l=1}^{L} g_l \, \mathbf{1}[s + l \in w],$$
>
> where the second form holds for consecutive windows and $c_{s,w}$ is the share of the generation interval from day $s$ that falls in window $w$. The $R_w$ of consecutive windows are independent gamma variables, so $R^c_s$ is a weighted sum of independent gamma variables with different rates. That sum is gamma only when one window has all the weight. Its mean and variance are in closed form,
>
> $$\operatorname{E}[R^c_s] = \sum_w c_{s,w} \operatorname{E}[R_w], \qquad
> \operatorname{Var}[R^c_s] = \sum_w c_{s,w}^2 \operatorname{Var}[R_w],$$
>
> and its quantiles follow from draws of the $R_w$.
>

```julia
forward = Convolution(gi; lags = 1:L)'
indicator = [a <= t <= b for (a, b) in zip(weeks.starts, weeks.stops), t in 1:T]
c = forward(float.(indicator))
case_days = 1:(T - L)
case_mean = (c' * mean.(posterior))[case_days]

draws = reduce(hcat, rand.(Xoshiro(4), posterior, 4000))'
case_draws = (c' * draws)[case_days, :]
case = DataFrame(
    day = case_days, mean = case_mean,
    lower = quantile.(eachrow(case_draws), 0.025),
    upper = quantile.(eachrow(case_draws), 0.975), series = "Case"
)
case_truth = DataFrame(day = case_days, R = forward(R)[case_days])
plot_posterior(case, case_truth)
```

The dashed line is the forward sum of the simulating $R_t$. The case reproduction number changes before $R_t$ does, as infections near a change cause infections after it.

### Variations without a gamma posterior

In each of the following the mean of a count is not $R_w$ times a quantity fixed by the earlier counts, so the posterior is not gamma.
- With a reporting delay or a reporting probability, the infections are latent.

- With a reproduction number for each infecting stratum under a coupling, the mean is a sum over several unknowns.

- With depletion by a hazard, the mean is not linear in $R_w$.

- A prior that links the $R_w$ of different windows, such as a random walk on $\log R_t$. The joint prior is then not a product of gamma densities.

- An unknown generation interval.

These need another fitting approach. [Particle filtering of a renewal model with LowLevelParticleFilters.jl](/tutorials/forecasting-and-fitting/particle-filter#tutorial-particle-filter) estimates a model with the first and third of these.

## Next steps

The gamma posterior assumes Poisson counts. Real counts often vary more than that, and the intervals above are then too narrow. [Overdispersed counts](/tutorials/forecasting-and-fitting/overdispersed-reproduction-number#tutorial-conjugate-overdispersion) widens them with the same two window totals.

## References
1. C. Fraser. _Estimating individual and household reproduction numbers in an emerging epidemic_. [PLoS ONE **2**, e758](https://doi.org/10.1371/journal.pone.0000758) (2007).

2. A. Cori, N. M. Ferguson, C. Fraser and S. Cauchemez. _A new framework and software to estimate time-varying reproduction numbers during epidemics_. [American Journal of Epidemiology **178**, 1505–1512](https://doi.org/10.1093/aje/kwt133) (2013).

3. J. Wallinga and P. Teunis. _Different epidemic curves for severe acute respiratory syndrome reveal similar impacts of control measures_. [American Journal of Epidemiology **160**, 509–516](https://doi.org/10.1093/aje/kwh255) (2004).

4. R. N. Thompson, J. E. Stockwin, R. D. van Gaalen, J. A. Polonsky, Z. N. Kamvar, P. A. Demarsh, E. Dahlqwist, S. Li, E. Miguel, T. Jombart, J. Lessler, S. Cauchemez and A. Cori. _Improved inference of time-varying reproduction numbers during infectious disease outbreaks_. [Epidemics **29**, 100356](https://doi.org/10.1016/j.epidem.2019.100356) (2019).
