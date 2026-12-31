# Nowcasting reported cases from a right-truncated reporting triangle

## Introduction

This tutorial is for a user who needs to estimate recent counts that are still incomplete because of reporting delays. Cases are counted by their _reference day_, here the day of infection, and each is reported some days later. On a given day the counts of recent reference days are incomplete, because many of their reports have not yet been made. A _nowcast_ estimates the eventual count of each reference day from the reports made so far [[5](/reference/references#Hohle2014), [7](/reference/references#Lawless1994)]. The tutorial simulates daily infections and their reports, truncates the reports at day $\tau$ and computes the following, in order.
- the share of each reference day's reports made by day $\tau$, from the transpose of the delay convolution;

- the nowcast of each eventual count as the reports to date over that share;

- the exact posterior predictive distribution of each eventual count under a Poisson model with a gamma prior, and its coverage over 1000 simulated report sets;

- the same nowcast with a delay whose hazard depends on the reporting day;

- the gradient of the log-likelihood of the observed reports with respect to the parameters of that delay.

The delay is known in each section except the last, which differentiates the likelihood that an estimate of the delay would maximise.

It assumes you have read [Reporting triangle, case reproduction number and expected descendants](/tutorials/delays-and-reporting/three-towns-forward#tutorial-three-towns-forward). The posterior section uses the result of [Conjugate gamma–Poisson estimation](/tutorials/forecasting-and-fitting/conjugate-reproduction-number#tutorial-conjugate-rt).

## Packages used

Besides ComposableRecurrences, this page loads Distributions, ForwardDiff, CairoMakie, AlgebraOfGraphics and DataFramesMeta. [Set up](/tutorials/index#setup) shows how to get them.

```julia
using ComposableRecurrences
using ComposableRecurrences: Depletion, Derived, Increments, Normalised,
    Primary, Survival, contributions
using Distributions: Gamma, NegativeBinomial, Poisson, quantile, rate, shape
using Random, Statistics
using ForwardDiff
using CairoMakie, AlgebraOfGraphics, DataFramesMeta

CairoMakie.activate!(type = "png", px_per_unit = 2)
```

## Model

Infections $I_s$ on day $s$ follow a renewal equation with a finite susceptible population, as in [Renewal then delay](/tutorials/transmission/renewal-then-delay#tutorial-renewal-delay). Each infection is reported with probability $\rho$, and a reported infection is reported $d$ days after infection with probability $w_d$, for $d = 0, \dots, D$. The number of reports of infections on day $s$ made at delay $d$ is

$$n_{s,d} \sim \operatorname{Poisson}(\lambda_s w_d), \qquad
\lambda_s = \rho \, I_s ,$$

independently over $s$ and $d$, where $\lambda_s$ is the expected eventual count of reference day $s$. The array $n$ over reference day and delay is the reporting triangle. On day $\tau$ the cells with $s + d \le \tau$ are observed, and the count reported to date and the eventual count of day $s$ are

$$N_s(\tau) = \sum_{d=0}^{\min(D, \tau - s)} n_{s,d}, \qquad
N_s = \sum_{d=0}^{D} n_{s,d} .$$

The run covers $T = 60$ days with $D = 14$, and the nowcast is made on day $\tau = 50$.

```julia
gi = [0.05, 0.2, 0.3, 0.25, 0.12, 0.08]
T, τ, D = 60, 50, 14
population = 20_000.0
seed = fill(5.0, length(gi))
R = [t <= 35 ? 1.5 : 0.9 for t in 1:T]
pool = Depletion(population; pools = (S = population - sum(seed),))
infections = Recurrence(gi; modifiers = (pool,))(R; history = seed)

w = let x = [d * exp(-d / 2) + 0.02 for d in 0:D]
    x ./ sum(x)
end
delay = Convolution(w)
ρ = 0.3
```

## Simulated reports

The expected triangle $\lambda_s w_d$ is the terms of the delay convolution before its sum over delays. [`contributions`](/lib/public#ComposableRecurrences.contributions) returns them, with one column per reference day when `indexing = Primary()`, and leaves out every term that arrives after `stop`. Given a table by reference day in place of a convolution, it leaves out the cells reported after `stop` in the same way, which truncates the simulated triangle at day $\tau$.

>
> A Poisson count with mean $m$ is drawn as the Poisson quantile function at a uniform draw $u$, $n = F^{-1}_{\operatorname{Poisson}(m)}(u)$. The uniform draws are made apart from the functions that use them, so later sections can reuse the same draws.
>

```julia
# Poisson counts with means `m`, drawn at the uniforms `u`.
poisson_counts(m, u) = float.(quantile.(Poisson.(m), u))

# The sum of a triangle over delays, by reference day.
by_reference_day(triangle) = vec(sum(triangle; dims = 1))

u = rand(Xoshiro(1), D + 1, T)
expected = contributions(
    delay, infections; gain = ρ, indexing = Primary(), stop = T + D
)
cells = poisson_counts(expected, u)
observed = contributions(cells; stop = τ)
to_date = by_reference_day(observed)
eventual = by_reference_day(cells)[1:τ]
days = (τ - 19):τ

# Lines of each column of values `ys` over `days`, named by `labels`.
function lines_by(days, ys, labels; ylabel, limits = (nothing, nothing))
    df = DataFrame(
        day = repeat(collect(days), length(ys)), value = reduce(vcat, ys),
        series = repeat(collect(labels); inner = length(days))
    )
    plt = data(df) *
        mapping(:day, :value, color = :series => sorter(labels...) => "") *
        visual(ScatterLines, linewidth = 2)
    return draw(
        plt; axis = (; xlabel = "Reference day", ylabel, limits),
        figure = (size = (640, 300),)
    )
end

lines_by(
    days, (to_date[days], eventual[days]),
    ("Reported by day 50", "Eventual"); ylabel = "Reports"
)
```

The counts of the most recent days are well below their eventual values.

## Nowcast with a known delay

The expected count reported by day $\tau$ is the expected eventual count times the share of the delay distribution that falls by $\tau$.

$$\operatorname{E}[N_s(\tau)] = \lambda_s F_s, \qquad
F_s = \sum_{d=0}^{\min(D, \tau - s)} w_d, \qquad
\hat N_s = \frac{N_s(\tau)}{F_s} .$$

$F_s$ sums the delay forward from day $s$ to day $\tau$, which is the [transpose](/lib/internals#Base.transpose-Tuple{Convolution}) of the delay convolution applied to a series of ones. $\hat N_s$ is the maximum likelihood estimate of $\lambda_s$ from the reports to date.

```julia
# The share of each reference day's reports made by day `τ`.
reported_share(delay, τ) = delay'(ones(τ))

# The reports to date over the share reported by day `τ`.
nowcast(to_date, share) = to_date ./ share

F = reported_share(delay, τ)
draw(
    data(DataFrame(day = days, share = F[days])) *
        mapping(:day, :share) * visual(ScatterLines, linewidth = 2);
    axis = (xlabel = "Reference day", ylabel = "Share reported by day 50"),
    figure = (size = (640, 300),)
)
```

On day 50 almost none of day 50's reports have been made, since $w_0$ is small.

## Exact posterior of the eventual count

With a gamma prior on $\lambda_s$, the reports to date have the gamma posterior of [Conjugate gamma–Poisson estimation](/tutorials/forecasting-and-fitting/conjugate-reproduction-number#tutorial-conjugate-rt), with the share $F_s$ in place of the infection pressure.

$$\lambda_s \sim \operatorname{Gamma}(\alpha, \beta)
\quad \Longrightarrow \quad
\lambda_s \mid N_s(\tau) \sim \operatorname{Gamma}\big(\alpha + N_s(\tau),\ \beta + F_s\big).$$

The reports still to come are then negative binomial, so the posterior predictive distribution of the eventual count is exact and needs no sampler.

>
> The reports still to come, $N_s - N_s(\tau)$, are Poisson with mean $\lambda_s (1 - F_s)$ and independent of those already made given $\lambda_s$. Over the gamma posterior they are negative binomial,
>
> $$N_s - N_s(\tau) \mid N_s(\tau) \sim
> \operatorname{NegBin}\Big(\text{size} = \alpha + N_s(\tau),\ p = \frac{\beta + F_s}{\beta + 1}\Big),$$
>
> and the eventual count is the reports to date plus this count.
>

The prior has shape $\alpha = 1$ and rate $\beta = 0.01$, a mean of 100 reports a day.

```julia
# The posterior predictive distribution of the reports still to come on
# each reference day, from a gamma prior and the reports to date.
function still_to_come(prior, to_date, share)
    size = shape(prior) .+ to_date
    p = (rate(prior) .+ share) ./ (rate(prior) + 1)
    return NegativeBinomial.(size, p)
end

# The quantiles `p` of the eventual count of each reference day.
function eventual_quantiles(prior, to_date, share, p)
    remaining = still_to_come(prior, to_date, share)
    return to_date .+ quantile.(remaining, p)
end

prior = Gamma(1, 100)
posterior_table = DataFrame(
    day = collect(days), eventual = eventual[days], to_date = to_date[days],
    nowcast = nowcast(to_date, F)[days],
    lower = eventual_quantiles(prior, to_date, F, 0.025)[days],
    median = eventual_quantiles(prior, to_date, F, 0.5)[days],
    upper = eventual_quantiles(prior, to_date, F, 0.975)[days]
)

draw(
    data(posterior_table) * (
        mapping(:day, :lower, :upper) * visual(Band, alpha = 0.3) +
            mapping(:day, :median) * visual(Lines, linewidth = 2) +
            mapping(:day, :to_date) * visual(Scatter, marker = :circle) +
            mapping(:day, :eventual) *
            visual(Scatter, color = :black, marker = :xcross)
    );
    axis = (xlabel = "Reference day", ylabel = "Reports"),
    figure = (size = (640, 300),)
)
```

The band is the central 95% posterior predictive interval of the eventual count, the line its median, the circles the counts reported by day 50 and the crosses the eventual counts.

The interval is exact for counts drawn from the model with $\lambda_s$ drawn from the prior. Here $\lambda_s$ is fixed by the run, so the check is the coverage over 1000 report sets drawn from the same expected triangle, for the last 14 reference days.

```julia
# The share of report sets in which the central 95% interval of each
# reference day's eventual count contains it.
function coverage(prior, delay, expected, τ, draws)
    share = reported_share(delay, τ)
    hits = map(draws) do u
        cells = poisson_counts(expected, u)
        to_date = by_reference_day(contributions(cells; stop = τ))
        eventual = by_reference_day(cells)[1:τ]
        lower = eventual_quantiles(prior, to_date, share, 0.025)
        upper = eventual_quantiles(prior, to_date, share, 0.975)
        lower .<= eventual .<= upper
    end
    return vec(mean(reduce(hcat, hits); dims = 2))
end

rng = Xoshiro(2)
draws = [rand(rng, D + 1, T) for _ in 1:1000]
recent = (τ - 13):τ
covered = coverage(prior, delay, expected, τ, draws)[recent]
lines_by(
    recent, (covered, fill(0.95, length(recent))),
    ("Coverage", "Level of the interval"); ylabel = "Share covered",
    limits = (nothing, (0.9, 1))
)
```

The coverage is above 0.95 because $\lambda_s$ is fixed by the run rather than drawn from the prior, which is wider.

## A delay whose hazard depends on the reporting day

Reports are often made less often on some days of the week. A discrete-time hazard expresses this. The probability of a report at delay $d$ given none before it depends on the day the report would be made [[5](/reference/references#Hohle2014), [8](/reference/references#Gunther2021)]. With a baseline $\beta_d$ by delay and an effect $\eta_t$ of reporting day $t$,

$$h_{s,d} = \operatorname{logit}^{-1}\big(\beta_d + \eta_{s+d}\big),
\qquad
m_{s,d} = h_{s,d} \prod_{k=0}^{d-1} \big(1 - h_{s,k}\big),
\qquad
w_{s,d} = \frac{m_{s,d}}{\sum_{j=0}^{D} m_{s,j}},
\qquad
n_{s,d} \sim \operatorname{Poisson}(\lambda_s w_{s,d}).$$

The delay distribution $w_{s,\cdot}$ depends on the reference day, and so does the share $F_s = \sum_{d \le \tau - s} w_{s,d}$.

>
> The masses $m_{s,d}$ sum to one less the share of reports made after delay $D$. So $w_{s,d}$ divides them by their sum, and each $w_{s,\cdot}$ then sums to one over the delays $d = 0, \dots, D$ in turn. The operator [`Derived`](/lib/public#ComposableRecurrences.Derived) computes the hazard from its two parts. The operator [`Survival`](/lib/public#ComposableRecurrences.Survival) computes the product. The operator [`Increments`](/lib/public#ComposableRecurrences.Increments) computes the mass at each delay. The operator [`Normalised`](/lib/public#ComposableRecurrences.Normalised) divides the masses by their sum.
>

A [`TimeVarying`](/lib/public#ComposableRecurrences.TimeVarying) kernel with [`Primary()`](/lib/public#ComposableRecurrences.Primary) indexing gives each reference day its own column of masses, and the same transpose returns $F_s$. Here $\eta_t = -1.5$ on days 6 and 7 of each week and 0 otherwise.

```julia
inverse_logit(b, e) = 1 / (1 + exp(-(b + e)))

# The delay convolution whose hazard is a baseline by delay `β` plus an
# effect `η` of the reporting day, given that reports end by the last delay.
function hazard_delay(β, η)
    hazard = Derived(inverse_logit, β, TimeVarying(η))
    mass = Normalised(Increments(1 - Survival(hazard)))
    return Convolution(TimeVarying(mass, Primary()))
end

β = [-2.0; fill(-0.8, D)]
η = [mod1(t, 7) >= 6 ? -1.5 : 0.0 for t in 1:(T + D)]
weekly = hazard_delay(β, η)
expected_weekly = contributions(
    weekly, infections; gain = ρ, indexing = Primary(), stop = T + D
)
cells_weekly = poisson_counts(expected_weekly, u)
to_date_weekly = by_reference_day(contributions(cells_weekly; stop = τ))
eventual_weekly = by_reference_day(cells_weekly)[1:τ]
F_weekly = reported_share(weekly, τ)
no_effect = reported_share(hazard_delay(β, zero(η)), τ)
lines_by(
    days, (F_weekly[days], no_effect[days]),
    ("With the weekly effect", "Without it");
    ylabel = "Share reported by day 50"
)
```

Days 48 and 49 are days 6 and 7 of the week, so fewer reports are made on them, and the shares of the days before them are lower. A nowcast that ignores the weekly effect uses the shares without it.

```julia
weekly_fits = map(
    (F_weekly, no_effect),
    ("Hazard by reporting day", "Hazard without the weekly effect")
) do share, label
    q = [
        eventual_quantiles(prior, to_date_weekly, share, p)[days]
            for p in (0.025, 0.5, 0.975)
    ]
    DataFrame(
        day = collect(days), lower = q[1], median = q[2], upper = q[3],
        eventual = eventual_weekly[days], series = label
    )
end

draw(
    data(reduce(vcat, weekly_fits)) * mapping(col = :series) * (
        mapping(:day, :lower, :upper) * visual(Band, alpha = 0.3) +
            mapping(:day, :median) * visual(Lines, linewidth = 2) +
            mapping(:day, :eventual) *
            visual(Scatter, color = :black, marker = :xcross)
    );
    axis = (xlabel = "Reference day", ylabel = "Reports"),
    figure = (size = (640, 300),)
)
```

The error of one report set is noisy, so the comparison uses the 1000 report sets of the previous section. The next figure is the mean absolute error of the posterior median on each of the last 14 reference days, for the shares with and without the weekly effect.

```julia
# The mean absolute error of the posterior median of each reference day,
# over the report sets `draws` from `expected`.
function median_error(prior, share, expected, τ, draws)
    errors = map(draws) do u
        cells = poisson_counts(expected, u)
        to_date = by_reference_day(contributions(cells; stop = τ))
        eventual = by_reference_day(cells)[1:τ]
        median = eventual_quantiles(prior, to_date, share, 0.5)
        abs.(median .- eventual)
    end
    return mean(errors)
end

errors = map(
    share -> median_error(prior, share, expected_weekly, τ, draws)[recent],
    (F_weekly, no_effect)
)
lines_by(
    recent, errors, ("With the weekly effect", "Without it");
    ylabel = "Mean absolute error"
)
```

Ignoring the weekly effect gives a larger error on most days, and most of all on days 46 to 48. On days 49 and 50 few reports have been made either way, and the two errors are close.

## The gradient with respect to the delay

When the delay is estimated, its parameters maximise the likelihood of the observed cells. With $\lambda_s$ given, the log-likelihood of the truncated triangle is

$$\ell(\beta) = \sum_{s + d \le \tau} \Big(n_{s,d} \log\big(\lambda_s w_{s,d}(\beta)\big) - \lambda_s w_{s,d}(\beta)\Big) + \text{const},$$

and the expected cells $\lambda_s w_{s,d}(\beta)$ are the truncated expected triangle. The triangle is a function of $\beta$ through the operators, so its gradient comes from automatic differentiation.

```julia
# The Poisson log-likelihood, up to a constant, of the observed cells
# given the expected cells of the same shape.
function log_likelihood(observed, expected)
    return sum(observed .* log.(expected) .- expected)
end

# The log-likelihood of the cells observed by day `τ` for the hazard
# baselines `β`, with expected eventual counts `λ`.
function delay_log_likelihood(β, η, λ, observed, τ)
    delay = hazard_delay(β, η)
    expected = contributions(delay, λ; indexing = Primary(), stop = τ)
    keep = observed .> 0
    return log_likelihood(observed[keep], expected[keep]) -
        sum(expected[.!keep])
end

λ = ρ .* infections[1:τ]
observed_weekly = contributions(cells_weekly; stop = τ)
ℓ(β) = delay_log_likelihood(β, η, λ, observed_weekly, τ)
gradient = ForwardDiff.gradient(ℓ, β)
draw(
    data(DataFrame(delay = 0:D, gradient = gradient)) *
        mapping(:delay, :gradient) * visual(BarPlot);
    axis = (xlabel = "Delay d (days)", ylabel = "∂ℓ / ∂β_d"),
    figure = (size = (640, 300),)
)
```

These are the derivatives of $\ell$ with respect to $\beta_0, \dots, \beta_D$ at the simulating values. They are the score of the delay model, which is zero in expectation at the simulating values and is what a gradient-based fit of $\beta$ follows.

## Learning more
- [Reporting triangle, case reproduction number and expected descendants](/tutorials/delays-and-reporting/three-towns-forward#tutorial-three-towns-forward) builds the reporting triangle of a model with three towns.

- [Conjugate gamma–Poisson estimation](/tutorials/forecasting-and-fitting/conjugate-reproduction-number#tutorial-conjugate-rt) derives the gamma posterior used here.

- [Time-varying delays and kernels](/tutorials/delays-and-reporting/time-varying-delays#tutorial-time-varying-kernels) covers kernels indexed by reference or reporting day.

## References
1. M. Höhle and M. an der Heiden. _Bayesian nowcasting during the STEC O104:H4 outbreak in Germany, 2011_. [Biometrics **70**, 993–1002](https://doi.org/10.1111/biom.12194) (2014).

2. J. F. Lawless. _Adjustments for reporting delays and the prediction of occurred but not reported events_. [Canadian Journal of Statistics **22**, 15–31](https://doi.org/10.2307/3315826.n1) (1994).

3. F. Günther, A. Bender, K. Katz, H. Küchenhoff and M. Höhle. _Nowcasting the COVID-19 pandemic in Bavaria_. [Biometrical Journal **63**, 490–502](https://doi.org/10.1002/bimj.202000112) (2021).
