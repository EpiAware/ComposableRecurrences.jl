# # [Conjugate gamma–Poisson estimation of the instantaneous reproduction number](@id tutorial-conjugate-rt)
#
# ## Introduction
#
# This page estimates the instantaneous reproduction number ``R_t`` over windows of days from daily counts of new infections.
# The counts are simulated and treated as observed in full, except in the section on imported cases, which splits them into local and imported infections.
# Under a Poisson renewal model with a gamma prior, the posterior of each window is a gamma distribution whose parameters are two sums: of the counts and of the infection pressure [Cori2013](@cite).
# One call to [`pressure`](@ref ComposableRecurrences.pressure) and one to [`window_sums`](@ref ComposableRecurrences.window_sums) therefore give the exact posterior of every window, with no sampler, and one call covers thousands of simulated outbreaks held as strata.
# The last sections follow [Nemcova2026](@cite), who show that this posterior is too narrow when counts are overdispersed, and compute their corrected intervals with the same two calls.
#
# The page computes, in order:
#
# - the gamma posterior of ``R_t`` for each week of a simulated outbreak, checked against the simulating values and by its coverage over 2000 replicates;
# - the posteriors for windows of 3, 7 and 14 days;
# - separate and pooled posteriors for three regions, with and without the coupling between them;
# - posteriors under a generation interval that changes by day of infection or by day of the infector's infection;
# - posteriors from local cases and from all cases when some cases are imported;
# - the reproduction number in a fully susceptible population, from a pressure scaled by the susceptible share;
# - the case reproduction number, a weighted sum of the window posteriors;
# - the coverage of the Poisson interval for negative binomial counts, and an exact beta prime posterior for counts whose dispersion is proportional to the pressure;
# - the quasi-Poisson interval and the interval for counts of constant dispersion of [Nemcova2026](@cite).

# ## Packages used

using ComposableRecurrences
using ComposableRecurrences: Primary, Recent, Transform, pressure,
    window_spread, window_sums
using Distributions: BetaPrime, Gamma, NegativeBinomial, Poisson, logpdf,
    mean, quantile, rate, shape, var
using Random, Statistics
using CairoMakie, AlgebraOfGraphics, DataFramesMeta

CairoMakie.activate!(type = "png", px_per_unit = 2)

# ## [Model](@id conjugate-model)
#
# Let ``I_t`` be the number of new infections on day ``t`` and ``g_s`` the probability that the generation interval is ``s`` days, for ``s = 1, \dots, L``.
# Incidence follows a renewal equation [Fraser2007](@cite) with Poisson counts,
#
# ```math
# \begin{aligned}
# \Lambda_t &= \sum_{s=1}^{L} g_s \, I_{t-s}, \\
# I_t \mid I_{t-1}, I_{t-2}, \dots &\sim \operatorname{Poisson}(R_t \, \Lambda_t),
# \end{aligned}
# ```
#
# where ``\Lambda_t`` is the infection pressure on day ``t`` and ``R_t`` the instantaneous reproduction number.
# The reproduction number is constant over a window of days ``w = \{a_w, \dots, b_w\}``, so ``R_t = R_w`` for ``t \in w``, with prior distribution
#
# ```math
# R_w \sim \operatorname{Gamma}(\alpha, \beta),
# ```
#
# where ``\alpha`` is the shape and ``\beta`` the rate.
# Given the incidence before day ``t``, the pressure ``\Lambda_t`` is a known number.
# The likelihood of the counts in the window, each conditional on the counts before it, is then
#
# ```math
# \prod_{t \in w} \operatorname{Poisson}(I_t \mid R_w \Lambda_t)
# \propto R_w^{\sum_{t \in w} I_t} \exp\Big(-R_w \sum_{t \in w} \Lambda_t\Big),
# ```
#
# which is the kernel of a gamma density in ``R_w``.
# The posterior distribution is therefore
#
# ```math
# R_w \mid I_{b_w}, I_{b_w - 1}, \dots \sim
# \operatorname{Gamma}\Big(\alpha + \sum_{t \in w} I_t,\ \beta + \sum_{t \in w} \Lambda_t\Big).
# ```
#
# This is the estimator of [Cori2013](@cite), who parameterise the gamma distribution by its shape and its scale ``1 / \beta``.
# The posterior mean is the ratio of the two parameters.
# The posterior coefficient of variation is ``(\alpha + \sum_{t \in w} I_t)^{-1/2}``, which depends on the data only through the number of cases in the window.
#
# ### Conditions for exactness
#
# The posterior is exact under four conditions.
#
# - Each count is Poisson given the earlier counts, with mean ``R_t \Lambda_t``.
# - The generation interval ``g`` is known and has no mass at lag 0.
# - The incidence is observed completely and without delay on every day up to ``b_w``, including the ``L`` days before day 1.
# - ``R_t`` is constant within the window, and its prior distribution is gamma.
#
# The likelihood conditions on the incidence before the window and assumes nothing about how that incidence arose.
# The joint likelihood of all days is the product of the window likelihoods.
# With independent priors, the ``R_w`` of windows that share no day are therefore independent in the posterior.
# Windows that overlap each have an exact posterior under their own model, and these posteriors do not form one joint distribution.
#
# The posterior is not exact in the following cases.
#
# - The generation interval is uncertain: the posterior is then a mixture of gamma distributions over the distribution of ``g``.
# - Cases are reported with a delay or with a probability below one: ``\Lambda_t`` then depends on infections that are not observed.
# - The most recent counts are incomplete: ``\sum_{t \in w} I_t`` is too small in the last windows, and the posterior is biased downwards.
# - The incidence before day 1 is not known: ``\Lambda_t`` is too small on the first ``L`` days, and the posterior is biased upwards.
#
# ## [Computation](@id conjugate-computation)
#
# The computation has three steps, each one function call.
# [`pressure(renewal, incidence; history)`](@ref ComposableRecurrences.pressure) returns ``\Lambda_t`` for every day, where `renewal` is the [`Recurrence`](@ref) with kernel ``g`` and `history` holds the incidence before day 1.
# [`window_sums(x, starts, stops)`](@ref ComposableRecurrences.window_sums) returns the sum of `x` over each window.
# The posterior parameters are then
#
# ```math
# \alpha_w = \alpha + \sum_{t \in w} y_t, \qquad
# \beta_w = \beta + \sum_{t \in w} E_t,
# ```
#
# where ``y_t`` are the counts that the model explains and ``E_t`` the multiplier of ``R_w`` in their mean.
# In the model above ``y_t = I_t`` and ``E_t = \Lambda_t``.
# The functions below take ``y`` and ``E`` as arguments, so each later variation supplies its own.
# A set of windows is a named tuple of first and last days.

## Windows of `width` days that end on each day of `days` in turn.
function sliding(width, days)
    stops = (first(days) + width - 1):last(days)
    return (starts = stops .- (width - 1), stops = stops)
end

## Windows of `width` days that follow one another over `days`.
function consecutive(width, days)
    starts = first(days):width:(last(days) - width + 1)
    return (starts = starts, stops = starts .+ (width - 1))
end

## The sums of the counts `y` and of the multipliers `E` over each window.
function window_totals(y, E, w)
    return (
        cases = window_sums(y, w.starts, w.stops),
        pressure = window_sums(E, w.starts, w.stops),
    )
end

## The gamma posterior of each window, from a gamma prior and the totals.
function gamma_posterior(prior, totals)
    return Gamma.(
        shape(prior) .+ totals.cases,
        1 ./ (rate(prior) .+ totals.pressure)
    )
end
nothing #hide

# `Distributions.Gamma` takes a shape and a scale, so the second argument is ``1 / \beta_w``.
# Three more functions tabulate and draw a set of posterior distributions.
# [`window_spread`](@ref ComposableRecurrences.window_spread) places the value of each window on each day of that window.

## The mean and central 95% interval of each posterior, one for each day.
function summarise(posterior, days; series = "Posterior")
    return DataFrame(
        day = collect(days), mean = mean.(posterior),
        lower = quantile.(posterior, 0.025),
        upper = quantile.(posterior, 0.975), series = series
    )
end

## The same for the posterior of each window in `w`, on each day of `days`
## in that window.
function summarise_days(posterior, w, days; series = "Posterior")
    spread(x) = window_spread(x, w.starts, w.stops, last(days))[days]
    return DataFrame(
        day = collect(days), mean = spread(mean.(posterior)),
        lower = spread(quantile.(posterior, 0.025)),
        upper = spread(quantile.(posterior, 0.975)), series = series
    )
end

## A table with its floating point columns rounded to two digits.
function rounded(df)
    cols = names(df, AbstractFloat)
    return transform(df, cols .=> ByRow(x -> round(x; digits = 2)) .=> cols)
end

## A line and a band by day for each series, with `truth` dashed in black.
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
nothing #hide

# ## [Check on simulated data](@id conjugate-check)
#
# ### Simulation
#
# The simulation draws from the model of [the first section](@ref conjugate-model).
# A Poisson count with mean ``v`` is the quantile function of the Poisson distribution at a uniform draw ``u``,
#
# ```math
# I_t = F^{-1}_{\operatorname{Poisson}(R_t \Lambda_t)}(u_t), \qquad
# u_t \sim \operatorname{Uniform}(0, 1),
# ```
#
# where ``F^{-1}`` is the quantile function.
# The uniform draws are made first, and the recurrence is deterministic given them.
# The count is a [`Transform`](@ref ComposableRecurrences.Transform) modifier that reads ``u_t`` as a [`TimeVarying`](@ref) parameter.

poisson_count(v, u) = float(quantile(Poisson(v), u))
per_day(u::AbstractVector) = TimeVarying(u)
per_day(u::AbstractMatrix) = TimeVarying(PerStratum(u))

## A modifier that replaces each value by a count drawn from it with `u`.
counts(u; draw = poisson_count) = Transform(draw, per_day(u))
nothing #hide

# The generation interval has ``L = 6`` lags and a mean of 3.4 days.
# The simulation runs for ``T = 70`` days from 10 infections on each of the 6 days before day 1.
# ``R_t`` is 1.6 on days 1 to 28, 0.8 on days 29 to 49 and 1.2 on days 50 to 70.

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

# The run has a total of
Int(sum(incidence))
# infections.
#
# ### Posterior against the simulating values
#
# The windows are the ten weeks of the run, so ``R_t`` is constant within each window as the model assumes.
# The prior has mean 5 and standard deviation 5, which is ``\alpha = 1`` and ``\beta = 0.2``, the prior of [Thompson2019](@cite).
# `pressure` reads the kernel of `renewal` and ignores its modifiers.

prior = Gamma(1, 5)
weeks = consecutive(7, 1:T)
Λ = pressure(renewal, incidence; history = seed)
posterior = gamma_posterior(prior, window_totals(incidence, Λ, weeks))
weekly = summarise(posterior, weeks.stops)
weekly.R = R[weeks.stops]
weekly.covered = weekly.lower .<= weekly.R .<= weekly.upper
@assert sum(weekly.covered) >= 8 #hide
rounded(weekly[:, [:day, :R, :mean, :lower, :upper]])

# Each row is one week, labelled by its last day, with the posterior mean and the 2.5% and 97.5% posterior quantiles.
# The number of weeks in which the interval contains the simulating value is
sum(weekly.covered)
# out of 10.

plot_posterior(summarise_days(posterior, weeks, 1:T), truth)

# The line is the posterior mean, the band the central 95% posterior interval and the dashed line the simulating ``R_t``.
#
# ### Calibration
#
# If ``R`` is drawn from the prior and the data from the model, a 95% posterior interval contains the drawn ``R`` with probability 0.95.
# This holds only if the posterior is exact, so it tests the computation.
# The test uses 2000 replicates of a 10-day run with one window, each replicate with its own ``R`` from the prior,
#
# ```math
# R^{(i)} \sim \operatorname{Gamma}(1, 0.2), \qquad
# I^{(i)}_t \sim \operatorname{Poisson}\big(R^{(i)} \Lambda^{(i)}_t\big), \qquad i = 1, \dots, 2000.
# ```
#
# The replicates are the [strata](@ref explanation-step) of one recurrence, so one call simulates them and one call returns their pressures.

## Whether the central interval of each posterior contains `value`.
function covers(posterior, value; level = 0.95)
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
coverage = mean(covers(fits, R_drawn))
standard_error = sqrt(coverage * (1 - coverage) / n)
@assert abs(coverage - 0.95) < 3 * standard_error #hide
round.((coverage, standard_error); digits = 3)

# The first number is the proportion of replicates whose interval contains the drawn ``R``, and the second its binomial standard error.
#
# ## [Variations with a gamma posterior](@id conjugate-variations)
#
# The derivation of [the first section](@ref conjugate-model) uses one property of the model.
# The mean of each explained count ``y_t`` is ``R_w E_t``, where ``E_t`` is fixed by the earlier counts and by known quantities.
# Any model with this property has the posterior ``\operatorname{Gamma}(\alpha + \sum_{t \in w} y_t,\ \beta + \sum_{t \in w} E_t)``.
# Each variation below states its ``y_t`` and ``E_t`` and passes them to `window_totals`.
#
# ### Window width
#
# A window of ``k`` days that ends on day ``t`` is ``w = \{t - k + 1, \dots, t\}``, and its posterior is
#
# ```math
# R_w \mid I_t, I_{t-1}, \dots \sim \operatorname{Gamma}\Big(\alpha + \sum_{j=0}^{k-1} I_{t-j},\ \beta + \sum_{j=0}^{k-1} \Lambda_{t-j}\Big).
# ```
#
# Each posterior is exact for the model in which ``R`` is constant over that window.
# Sliding windows overlap, so the posteriors of different days are not jointly a posterior distribution.

widths = (3, 7, 14)
by_width = map(widths) do k
    w = sliding(k, 1:T)
    fit = gamma_posterior(prior, window_totals(incidence, Λ, w))
    summarise(fit, w.stops; series = "$k days")
end
plot_posterior(reduce(vcat, by_width), truth; col = :series)

# The mean width of the 95% interval over the windows of each width is

interval_width(df) = mean(df.upper .- df.lower)
round.(interval_width.(by_width); digits = 2)

# A window that contains a change in ``R_t`` estimates a value between the two levels.
# The proportion of windows whose interval contains the simulating ``R_t`` of their last day is

share_covered(df) = mean(df.lower .<= R[df.day] .<= df.upper)
round.(share_covered.(by_width); digits = 2)

# Wider windows give narrower intervals and cover the simulating value less often, since more of them contain a change.
#
# ### Strata, pooled and coupled
#
# With strata ``i = 1, \dots, S`` and a coupling ``K``, the pressure on stratum ``i`` mixes the strata,
#
# ```math
# \Lambda_{t,i} = \sum_{j=1}^{S} K_{ij} \sum_{s=1}^{L} g_s \, I_{t-s,j}, \qquad
# I_{t,i} \sim \operatorname{Poisson}(R_{w,i} \, \Lambda_{t,i}).
# ```
#
# ``\Lambda_{t,i}`` is fixed by the earlier counts of all strata, so the posterior of each ``R_{w,i}`` is gamma with ``y_t = I_{t,i}`` and ``E_t = \Lambda_{t,i}``.
# The likelihood is a product over strata, so the ``R_{w,i}`` are independent in the posterior.
# If the strata share one reproduction number ``R_w``, its posterior adds the totals over strata,
#
# ```math
# R_w \mid \cdot \sim \operatorname{Gamma}\Big(\alpha + \sum_{i=1}^{S} \sum_{t \in w} I_{t,i},\ \beta + \sum_{i=1}^{S} \sum_{t \in w} \Lambda_{t,i}\Big).
# ```
#
# Both are exact.
# Three regions with no coupling, ``K`` the identity, share the ``R_t`` above and start from 2, 5 and 20 infections a day.

region_names = ["Region 1", "Region 2", "Region 3"]
region_seeds = [2.0, 5.0, 20.0] .* ones(1, L)
U = rand(Xoshiro(3), 3, T)
regions = Recurrence(gi; modifiers = (counts(U),))
by_region = regions(repeat(R', 3); history = region_seeds)
Λ_regions = pressure(regions, by_region; history = region_seeds)
totals = window_totals(by_region, Λ_regions, weeks)
separate = gamma_posterior(prior, totals)

## The totals of a set of strata added over the strata.
pool(totals) = map(x -> vec(sum(x; dims = 1)), totals)
pooled = gamma_posterior(prior, pool(totals))

strata_fits = [
    summarise_days(fit, weeks, 1:T; series = name) for (fit, name) in
        zip((eachrow(separate)..., pooled), (region_names..., "Pooled"))
]
plot_posterior(reduce(vcat, strata_fits), truth; col = :series)

# The mean width of the 95% interval in the three regions and pooled is

round.(interval_width.(strata_fits); digits = 2)

# The interval narrows as the number of cases grows, and the pooled interval is the narrowest.
# The regions have these numbers of infections in total:

Int.(vec(sum(by_region; dims = 2)))

# With a coupling, the same two calls apply, since `pressure` applies the coupling of the recurrence it is given.
# In the next run region 1 receives 10% of its pressure from region 2, and region 3 receives 20% of its pressure from region 2.
# The reproduction numbers are constant at 0.7, 1.3 and 1.0, and there is one window of 70 days.

K = [0.9 0.1 0.0; 0.0 1.0 0.0; 0.0 0.2 0.8]
R_regions = [0.7, 1.3, 1.0]
coupled = Recurrence(gi; coupling = K, modifiers = (counts(U),))
mixed = coupled(repeat(R_regions, 1, T); history = region_seeds)
all_days = (starts = [1], stops = [T])

## The posterior of each stratum's `R` over one window, as rows of a table.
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
@assert coupling_table.mean[1] < 0.8 < coupling_table.mean[4] #hide
rounded(coupling_table)

# With the coupling, the posterior means are close to the simulating values.
# Without it, the infections that regions 1 and 3 receive from region 2 are attributed to their own transmission, and both estimates are near 1.3.
#
# The gamma posterior requires that ``R_{w,i}`` multiplies the pressure that stratum ``i`` receives, as the gain of a [`Recurrence`](@ref) does.
# If instead each infecting stratum ``j`` has its own ``R_{w,j}``, the mean is ``\sum_j K_{ij} R_{w,j} \sum_s g_s I_{t-s,j}``, a sum over several unknowns, and the likelihood is not a product of gamma kernels.
#
# ### A generation interval that changes over time
#
# The generation interval can depend on the day of the new infection, ``g_s(t)``, or on the day the infector was infected, ``g_s(t - s)``:
#
# ```math
# \Lambda^{\text{day}}_t = \sum_{s=1}^{L} g_s(t) \, I_{t-s}, \qquad
# \Lambda^{\text{cohort}}_t = \sum_{s=1}^{L} g_s(t - s) \, I_{t-s}.
# ```
#
# Both are fixed by the earlier counts when every ``g_s(\cdot)`` is known, so the posterior is gamma with ``E_t`` either pressure.
# A [`TimeVarying`](@ref) kernel holds one column of ``g`` for each day and gives the first form, and with [`Primary()`](@ref ComposableRecurrences.Primary) the second.
# In the next run the generation interval shortens from a mean of 3.4 days to a mean of 2.5 days for infections from day 29.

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

# The posterior means for the weeks that end on days 49 and 70 are, for the two kernels,

at_days(df, days) = round.(df.mean[indexin(days, df.day)]; digits = 2)
at_days.(gi_fits, Ref([49, 70]))

# against simulating values of 0.8 and 1.2.
# The fixed kernel is too long after day 28, which moves the estimate away from 1: down while incidence falls and up while it grows.
#
# A cohort kernel needs a column for the day of every infector, including those in the history.
# The history is therefore placed on days 1 to ``L`` of the kernel's calendar, and the run starts on day ``L + 1``.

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
cohort_table = summarise(cohort_fit, weeks.stops)
cohort_table.R = R[weeks.stops]
rounded(cohort_table[:, [:day, :R, :mean, :lower, :upper]])

# The window indices count from the first day of the run, so `weeks` applies unchanged.

# ### Imported cases
#
# Let ``\iota_t`` be the number of cases on day ``t`` that were infected outside the population, and ``I^{\text{loc}}_t`` the number infected inside it.
# Both add to the pressure, and only the local cases are explained by it:
#
# ```math
# \Lambda_t = \sum_{s=1}^{L} g_s \big(I^{\text{loc}}_{t-s} + \iota_{t-s}\big), \qquad
# I^{\text{loc}}_t \sim \operatorname{Poisson}(R_w \Lambda_t).
# ```
#
# The posterior is gamma with ``y_t = I^{\text{loc}}_t`` and ``E_t = \Lambda_t``, and it is exact when each case is known to be local or imported.
# The model places no distribution on ``\iota_t``.
# This is the treatment of imported cases of [Thompson2019](@cite).
# In the simulation the imports are a [`Transform(+, ι)`](@ref ComposableRecurrences.Transform) after the count, so they are added to the local cases and enter the pressure of later days.
# Here 15 cases a day are imported on days 29 to 49.

ι = [29 <= t <= 49 ? 15.0 : 0.0 for t in 1:T]
imports = Transform(+, TimeVarying(ι))
open_population = Recurrence(gi; modifiers = (counts(u), imports))
all_cases = open_population(R; history = seed)
Λ_open = pressure(open_population, all_cases; history = seed)
import_fits = map(
    (all_cases .- ι, all_cases), ("Local cases", "All cases")
) do y, label
    fit = gamma_posterior(prior, window_totals(y, Λ_open, weeks))
    summarise_days(fit, weeks, 1:T; series = label)
end
plot_posterior(reduce(vcat, import_fits), truth; col = :series)

# Over days 29 to 49 the mean of the three weekly posterior means is, for local cases and for all cases,

mean_over(df, days) = round(mean(df.mean[days]); digits = 2)
mean_over.(import_fits, Ref(29:49))

# against a simulating value of 0.8.
# Counting the imports as local attributes them to transmission and raises the estimate.
#
# ### A known multiplier of the pressure
#
# Let ``m_t`` multiply the pressure, where ``m_t`` is fixed by the earlier counts and by known quantities:
#
# ```math
# I_t \sim \operatorname{Poisson}(R_w \, m_t \, \Lambda_t), \qquad
# m_t = 1 - \frac{1}{N} \sum_{\tau < t} I_\tau .
# ```
#
# The posterior of ``R_w`` is gamma with ``y_t = I_t`` and ``E_t = m_t \Lambda_t``.
# The ``m_t`` given here is the share of a population of ``N`` not yet infected, so ``R_w`` is the reproduction number in a fully susceptible population.
# The same holds for any known ``m_t``, such as the effect of a vaccination programme with known coverage and efficacy.
# In the simulation ``m_t`` is a [`Recent`](@ref ComposableRecurrences.Recent) parameter, which reads the sum of the earlier counts.
# For the estimate, the gain of a [`Convolution`](@ref) on lags 1 to ``L`` multiplies the pressure by ``m_t``.
# ``R_t`` is 1.8 on every day and ``N = 5000``.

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
    summarise_days(fit, weeks, days; series = label)
end
plot_posterior(
    reduce(vcat, depletion_fits), DataFrame(day = days, R = 1.8);
    col = :series
)

# With ``E_t = m_t \Lambda_t`` the posterior is that of the simulating value 1.8.
# With ``E_t = \Lambda_t`` it is that of the effective reproduction number ``1.8 \, m_t``, which falls as the population is depleted.
# The figure stops at day 49, after which the run has one more infection.
#
# The multiplier must not depend on ``R_w``.
# The [hazard form](@ref ComposableRecurrences.Hazard) of a [`Depletion`](@ref ComposableRecurrences.Depletion) has mean ``S_{t-1} \big(1 - e^{-R_w \Lambda_t / N}\big)``, which is not proportional to ``R_w``, and its posterior is not gamma.
#
# ### Case reproduction number
#
# The case reproduction number of day ``s`` is the expected number of infections caused by one infection on day ``s`` [Wallinga2004, Fraser2007](@cite).
# It is the instantaneous reproduction number summed forward over the generation interval,
#
# ```math
# R^c_s = \sum_{l=1}^{L} g_l \, R_{s+l} = \sum_{w} c_{s,w} \, R_w, \qquad
# c_{s,w} = \sum_{l=1}^{L} g_l \, \mathbf{1}[s + l \in w],
# ```
#
# where the second form holds for consecutive windows and ``c_{s,w}`` is the share of the generation interval from day ``s`` that falls in window ``w``.
# The ``R_w`` of consecutive windows are independent gamma variables, so ``R^c_s`` is a weighted sum of independent gamma variables with different rates.
# That sum is gamma only when one window has all the weight.
# Its mean and variance are in closed form,
#
# ```math
# \operatorname{E}[R^c_s] = \sum_w c_{s,w} \operatorname{E}[R_w], \qquad
# \operatorname{Var}[R^c_s] = \sum_w c_{s,w}^2 \operatorname{Var}[R_w],
# ```
#
# and its quantiles follow from draws of the ``R_w``.
# The weights are the [forward sum](@ref forward-sum), the transpose of the convolution with ``g``, applied to the indicator of each window.
# ``R^c_s`` needs ``R_t`` up to day ``s + L``, so it is defined up to day ``T - L``.

forward = Convolution(gi; lags = 1:L)'
indicator = [a <= t <= b for (a, b) in zip(weeks.starts, weeks.stops), t in 1:T]
c = forward(float.(indicator))
case_days = 1:(T - L)
case_mean = (c' * mean.(posterior))[case_days]
case_sd = sqrt.((c .^ 2)' * var.(posterior))[case_days]

draws = reduce(hcat, rand.(Xoshiro(4), posterior, 4000))'
case_draws = (c' * draws)[case_days, :]
case = DataFrame(
    day = case_days, mean = case_mean,
    lower = quantile.(eachrow(case_draws), 0.025),
    upper = quantile.(eachrow(case_draws), 0.975), series = "Case"
)
case_truth = DataFrame(day = case_days, R = forward(R)[case_days])
@assert maximum(abs, std(case_draws; dims = 2) .- case_sd) < 0.01 #hide
plot_posterior(case, case_truth)

# The dashed line is the forward sum of the simulating ``R_t``.
# The largest difference between the closed-form standard deviation and that of the 4000 draws is

round(maximum(abs, std(case_draws; dims = 2) .- case_sd); digits = 4)

# ### Variations without a gamma posterior
#
# In each of the following the mean of a count is not ``R_w`` times a quantity fixed by the earlier counts.
#
# - A reporting delay or a reporting probability: the infections are latent.
# - A reproduction number for each infecting stratum under a coupling: the mean is a sum over several unknowns.
# - Depletion by a hazard: the mean is not linear in ``R_w``.
# - A prior that links the ``R_w`` of different windows, such as a random walk on ``\log R_t``: the joint prior is not a product of gamma densities.
# - An unknown generation interval.
#
# The page *A particle filter and SMC² for a renewal model* estimates a model with the first, third and fourth of these.
#
# ## [Count distributions other than the Poisson](@id conjugate-beyond-poisson)
#
# The gamma posterior is specific to the Poisson distribution.
# One negative binomial model with known dispersion has a closed-form posterior in another family, the beta prime distribution.
# A second has a finite mixture of gamma distributions, and a third has no closed form.
# No model with unknown dispersion has one.
# This section derives each statement and measures what the Poisson assumption costs when counts are overdispersed.
#
# ### What the Poisson assumption costs
#
# Let ``\mu_t = R_w \Lambda_t`` be the conditional mean of ``I_t`` and ``\sigma^2_t`` its conditional variance.
# [Nemcova2026](@cite) show that the Poisson model understates the standard error of the estimate of ``R_w`` by the factor
#
# ```math
# \sqrt{\phi}, \qquad \phi = \frac{\sum_{t \in w} \sigma^2_t}{\sum_{t \in w} \mu_t},
# ```
#
# whatever the form of the relationship between ``\sigma^2_t`` and ``\mu_t``.
# A nominal 95% interval then has coverage ``1 - 2 \Phi(-1.96 / \sqrt{\phi})``, with ``\Phi`` the standard normal distribution function.
# They derive this for the maximum likelihood estimate and report that the gamma posterior behaves alike unless incidence is very low.
# They also note that the conjugate approach is difficult to extend, and fit quasi-Poisson and negative binomial models by maximum likelihood.
# A quasi-Poisson model specifies a mean and a variance and no distribution, so it has no posterior.
#
# ### Dispersion proportional to the pressure
#
# Let the count be negative binomial with mean ``R_w \Lambda_t`` and size ``\kappa \Lambda_t``, with ``\kappa`` known:
#
# ```math
# I_t \mid I_{t-1}, \dots \sim \operatorname{NegBin}\Big(\text{size} = \kappa \Lambda_t,\ p = \frac{\kappa}{\kappa + R_w}\Big), \qquad
# \sigma^2_t = \mu_t \Big(1 + \frac{R_w}{\kappa}\Big).
# ```
#
# This is the count when each unit of pressure causes a Poisson number of infections whose rate is gamma distributed with mean ``R_w`` and shape ``\kappa``.
# With the whole generation interval on one lag it is the branching process with negative binomial offspring that [Johnson2021](@cite) call the generation model.
# The probability ``p`` does not depend on ``t``, so the likelihood of a window is
#
# ```math
# \prod_{t \in w} p^{\kappa \Lambda_t} (1 - p)^{I_t} = p^{\kappa \sum_{t \in w} \Lambda_t} (1 - p)^{\sum_{t \in w} I_t},
# ```
#
# the kernel of a beta density in ``p``.
# A beta prior on ``p`` is a beta prime prior on ``R_w / \kappa = (1 - p) / p``, and the posterior is in the same family:
#
# ```math
# \frac{R_w}{\kappa} \sim \operatorname{BetaPrime}(\alpha, \kappa \beta)
# \quad \Longrightarrow \quad
# \frac{R_w}{\kappa} \mid I_{b_w}, \dots \sim \operatorname{BetaPrime}\Big(\alpha + \sum_{t \in w} I_t,\ \kappa \Big(\beta + \sum_{t \in w} \Lambda_t\Big)\Big).
# ```
#
# [Johnson2021](@cite) give this posterior for that model, as a beta distribution for ``R_w / (R_w + \kappa)``.
# The derivation above shows that it holds for any known generation interval when the size is proportional to the pressure.
# The posterior uses the two window totals of the gamma posterior, and it tends to ``\operatorname{Gamma}(\alpha + \sum I_t, \beta + \sum \Lambda_t)`` as ``\kappa \to \infty``.
# Its variance is that of the gamma posterior multiplied by approximately ``1 + R_w / \kappa``, the ratio ``\phi`` of this model.

## The posterior of each window for counts whose size is `κ` times the
## pressure, from the totals and the parameters of the limiting gamma prior.
function beta_prime_posterior(prior, totals, κ)
    return κ .* BetaPrime.(
        shape(prior) .+ totals.cases,
        κ .* (rate(prior) .+ totals.pressure)
    )
end

## A count with mean `v` and size `κ v / R`, drawn at the uniform `u`.
function nb_count(κ, R)
    return function (v, u)
        v > 0 || return 0.0
        count = NegativeBinomial(κ * v / R, κ / (κ + R))
        return float(quantile(count, u))
    end
end
nothing #hide

# The test simulates 2000 replicates of 21 days with ``R = 1.5`` and ``\kappa = 0.5``, so ``\phi = 4``, from 20 infections a day.
# Each replicate has one window, days 8 to 21.

κ, R_over = 0.5, 1.5
draw = nb_count(κ, R_over)
dispersed = Recurrence(
    gi; modifiers = (counts(rand(Xoshiro(5), n, 21); draw),)
)
seeds_over = fill(20.0, n, L)
over = dispersed(fill(R_over, n, 21); history = seeds_over)
Λ_over = pressure(dispersed, over; history = seeds_over)
fortnight = (starts = [8], stops = [21])
totals_over = window_totals(over, Λ_over, fortnight)
as_poisson = vec(gamma_posterior(prior, totals_over))
exact = vec(beta_prime_posterior(prior, totals_over, κ))
coverages = (
    poisson = mean(covers(as_poisson, R_over)),
    beta_prime = mean(covers(exact, R_over)),
)
@assert coverages.poisson < 0.75 #hide
@assert abs(coverages.beta_prime - 0.95) < 0.02 #hide
round.(values(coverages); digits = 3)

# The first number is the proportion of replicates in which the 95% interval of the gamma posterior contains 1.5, and the second that of the beta prime posterior.
# The binomial standard errors are 0.010 and 0.005.
# The coverage that [Nemcova2026](@cite) predict for ``\phi = 4`` is ``1 - 2 \Phi(-0.98) = 0.673``.
# The median ratio of the widths of the two intervals is

interval(d) = quantile(d, 0.975) - quantile(d, 0.025)
round(median(interval.(exact) ./ interval.(as_poisson)); digits = 2)

# against ``\sqrt{\phi} = 2``.
# The beta prime posterior is checked against the model directly for the first replicate.
# The log posterior density less the log likelihood and the log prior density is the same at every ``R``, to the difference shown.

window = 8:21
log_likelihood(r) = sum(
    logpdf(NegativeBinomial(κ * λ, κ / (κ + r)), y)
        for (λ, y) in zip(Λ_over[1, window], over[1, window])
)
prior_over = κ * BetaPrime(shape(prior), κ * rate(prior))
grid = 0.5:0.25:3
gap = logpdf.(exact[1], grid) .- log_likelihood.(grid) .-
    logpdf.(prior_over, grid)
@assert maximum(abs, gap .- first(gap)) < 1.0e-8 #hide
maximum(abs, gap .- first(gap))

# ### Other negative binomial models
#
# If the size is proportional to the mean, ``\xi R_w \Lambda_t`` with ``\xi`` known, the variance is ``(1 + 1 / \xi) \mu_t`` with a ratio ``\phi`` that does not depend on ``R_w``.
# This is the model that [Nemcova2026](@cite) call NegBin-L.
# Its likelihood is
#
# ```math
# \prod_{t \in w} \frac{\Gamma(I_t + \xi R_w \Lambda_t)}{\Gamma(\xi R_w \Lambda_t) \, I_t!} \Big(\frac{\xi}{1 + \xi}\Big)^{\xi R_w \Lambda_t} \Big(\frac{1}{1 + \xi}\Big)^{I_t}
# \propto e^{-c R_w \sum_{t \in w} \Lambda_t} \prod_{t \in w} \prod_{j=0}^{I_t - 1} (\xi \Lambda_t R_w + j),
# ```
#
# with ``c = \xi \log(1 + 1 / \xi)``.
# The double product is a polynomial in ``R_w`` with non-negative coefficients and degree ``\sum_{t \in w} I_t``.
# With a gamma prior the posterior is therefore a finite mixture of the distributions ``\operatorname{Gamma}(\alpha + k, \beta + c \sum_{t \in w} \Lambda_t)`` over ``k``.
# It is exact, and it is not a gamma distribution: the number of components grows with the number of cases in the window.
#
# If the size is a constant ``\psi``, the model that [Nemcova2026](@cite) call NegBin-Q, the likelihood is
#
# ```math
# \prod_{t \in w} (R_w \Lambda_t)^{I_t} (\psi + R_w \Lambda_t)^{-(I_t + \psi)} .
# ```
#
# Each day contributes a factor with its own ``\Lambda_t``, and no prior family is closed under multiplication by these factors unless ``\Lambda_t`` is constant.
#
# With an unknown dispersion, the posterior of ``R_w`` is a mixture of the posteriors above over the posterior of the dispersion, which has no closed form in any of the three models.
# The negative binomial distribution also arises within the Poisson model: the predictive distribution of a count, with ``R_w`` integrated over its gamma posterior, is negative binomial.
# That is a property of the gamma posterior and does not make the model overdispersed, since the counts remain Poisson given ``R_w``.
#
# ## [Intervals that allow for overdispersion](@id conjugate-overdispersion)
#
# [Nemcova2026](@cite) replace the Poisson interval by two intervals that hold when counts are overdispersed.
# Both are computed below from the same window sums, on 2000 replicates of 21 days with one window, days 8 to 21.
# Each interval is a Wald interval, the estimate plus or minus 1.96 standard errors.
#
# ### Quasi-Poisson
#
# A quasi-Poisson model keeps the mean ``\mu_t = R_w \Lambda_t`` and sets the variance to ``\phi \mu_t``.
# The estimate of ``R_w`` is the Poisson maximum likelihood estimate, and its standard error is the Poisson one multiplied by ``\sqrt{\hat\phi_w}``:
#
# ```math
# \hat R_w = \frac{\sum_{t \in w} I_t}{\sum_{t \in w} \Lambda_t}, \qquad
# \hat\phi_w = \frac{1}{n_w - 1} \sum_{t \in w} \frac{(I_t - \hat R_w \Lambda_t)^2}{\hat R_w \Lambda_t}, \qquad
# \operatorname{se}(\hat R_w) = \frac{\hat R_w}{\sqrt{\sum_{t \in w} I_t}} \sqrt{\hat\phi_w},
# ```
#
# where ``n_w`` is the number of days in the window and ``\hat\phi_w`` the Pearson estimate of the dispersion [McCullagh1989](@cite).
# The replicates are those of the beta prime posterior above, with ``\phi = 4``.

## The Poisson maximum likelihood estimate of each window and its
## standard error.
function poisson_fit(y, E, w)
    totals = window_totals(y, E, w)
    estimate = totals.cases ./ totals.pressure
    return (; estimate, se = estimate ./ sqrt.(totals.cases))
end

## The Pearson estimate of the dispersion in each window, for counts `y`
## with mean `estimate` times `E`.
function pearson_dispersion(y, E, estimate, w)
    μ = window_spread(estimate, w.starts, w.stops, size(E, 2)) .* E
    days = window_sums(ones(size(E, 2)), w.starts, w.stops)
    return window_sums((y .- μ) .^ 2 ./ μ, w.starts, w.stops) ./ (days' .- 1)
end

## The share of Wald intervals, `estimate ± 1.96 se`, that contain `value`.
function wald_coverage(estimate, se, value)
    return mean(abs.(estimate .- value) .<= 1.96 .* se)
end
nothing #hide

# The mean of the estimated dispersions over the replicates is

poisson_over = poisson_fit(over, Λ_over, fortnight)
ϕ_over = pearson_dispersion(over, Λ_over, poisson_over.estimate, fortnight)
@assert abs(mean(ϕ_over) - 4) < 0.2 #hide
round(mean(ϕ_over); digits = 2)

# and the coverage of the Poisson and quasi-Poisson intervals is

quasi = (
    poisson = wald_coverage(poisson_over.estimate, poisson_over.se, R_over),
    quasi_poisson = wald_coverage(
        poisson_over.estimate, poisson_over.se .* sqrt.(ϕ_over), R_over
    ),
)
@assert abs(quasi.poisson - 0.673) < 0.03 #hide
@assert abs(quasi.quasi_poisson - 0.95) < 0.04 #hide
round.(values(quasi); digits = 3)

# The Poisson coverage is close to the 0.673 that the formula of [Nemcova2026](@cite) gives for ``\phi = 4``.
# The quasi-Poisson coverage is below 0.95 because ``\hat\phi_w`` is estimated from the 14 days of each window.
#
# ### Constant dispersion
#
# If each count is negative binomial with mean ``R_w \Lambda_t`` and a constant size ``\psi``, the variance is ``\mu_t + \mu_t^2 / \psi``, the model NegBin-Q of the previous section.
# Its maximum likelihood estimate has no closed form.
# When the overdispersion is strong, [Nemcova2026](@cite) approximate it by the mean of the daily ratios, each day weighted equally:
#
# ```math
# \hat R_w \approx \frac{1}{n_w} \sum_{t \in w} \frac{I_t}{\Lambda_t}, \qquad
# \operatorname{se}(\hat R_w) \approx \frac{\hat R_w}{\sqrt{\psi \, n_w}} .
# ```
#
# The ratios are the counts divided by the pressure, and their mean over each window is one call to `window_sums` with `mean = true`.
# The test uses ``R = 1.5`` and ``\psi = 2`` with ``\psi`` known, from 20 infections a day.

## A count with mean `v` and constant size `ψ`, drawn at the uniform `u`.
function constant_size_count(ψ)
    return function (v, u)
        v > 0 || return 0.0
        return float(quantile(NegativeBinomial(ψ, ψ / (ψ + v)), u))
    end
end

## The mean of the daily ratios `y ./ E` in each window and its approximate
## standard error for counts of size `ψ`.
function ratio_fit(y, E, w, ψ)
    days = window_sums(ones(size(E, 2)), w.starts, w.stops)'
    estimate = window_sums(y ./ E, w.starts, w.stops; mean = true)
    return (; estimate, se = estimate ./ sqrt.(ψ .* days))
end
nothing #hide

# The coverage of the Poisson interval and of the interval from the daily ratios is

ψ, R_q = 2.0, 1.5
constant = Recurrence(
    gi; modifiers = (
        counts(rand(Xoshiro(6), n, 21); draw = constant_size_count(ψ)),
    )
)
y_q = constant(fill(R_q, n, 21); history = seeds_over)
Λ_q = pressure(constant, y_q; history = seeds_over)
poisson_q = poisson_fit(y_q, Λ_q, fortnight)
ratio_q = ratio_fit(y_q, Λ_q, fortnight, ψ)
constant_coverage = (
    poisson = wald_coverage(poisson_q.estimate, poisson_q.se, R_q),
    ratio = wald_coverage(ratio_q.estimate, ratio_q.se, R_q),
)
@assert constant_coverage.poisson < 0.3 #hide
@assert abs(constant_coverage.ratio - 0.95) < 0.04 #hide
round.(values(constant_coverage); digits = 3)

# The median ratio of the two standard errors is

@assert median(ratio_q.se ./ poisson_q.se) > 5 #hide
round(median(ratio_q.se ./ poisson_q.se); digits = 1)

# With strong overdispersion the variance is close to ``\mu_t^2 / \psi``, so each daily ratio ``I_t / \Lambda_t`` has a variance close to ``R_w^2 / \psi`` whatever the pressure.
# The ratio estimate therefore weights each day equally, where the Poisson estimate weights each day by its pressure.
#
# ## References
#
# ```@bibliography
# Pages = ["conjugate-reproduction-number.md"]
# Canonical = false
# ```
