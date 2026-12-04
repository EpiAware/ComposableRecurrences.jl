# # [Conjugate gamma–Poisson estimation of the instantaneous reproduction number](@id tutorial-conjugate-rt)
#
# ## Introduction
#
# This page is for readers who want the instantaneous reproduction number ``R_t`` over windows of days from daily counts of new infections, with an exact posterior and no sampler.
# Under a Poisson renewal model with a gamma prior, the posterior of each window is a gamma distribution whose parameters are two sums: of the counts and of the infection pressure [Cori2013](@cite).
# One call to [`pressure`](@ref ComposableRecurrences.pressure) and one to [`window_sums`](@ref ComposableRecurrences.window_sums) give the posterior of every window, and one call covers thousands of simulated outbreaks held as strata.
#
# Conjugate updates are one way to fit these models.
# The operators are ordinary differentiable Julia functions, so any fitting approach works with them, including particle filters, optimisation and MCMC with [Turing.jl](https://turinglang.org) or a similar package.
# For Bayesian fitting we recommend [Wren.jl](https://juliabayes.org/Wren.jl/).
#
# The page first estimates ``R_t`` by week for one simulated outbreak.
# It then adapts the same two calls to common features of real data: the choice of window, several regions, a changing generation interval, imported cases and depletion.
# The last sections handle counts that vary more than a Poisson count, following [Nemcova2026](@cite).
# The counts are simulated and treated as observed in full.
#
# It assumes you have read [Three towns, step by step](@ref tutorial-three-towns) and [The reproduction number from a run](@ref tutorial-reproduction-number), which introduces the pressure.

# ## Packages used

using ComposableRecurrences
using ComposableRecurrences: Primary, Recent, Transform, pressure,
    window_sums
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
# The reproduction number is constant over a window of days ``w = \{a_w, \dots, b_w\}``, with prior ``R_w \sim \operatorname{Gamma}(\alpha, \beta)`` of shape ``\alpha`` and rate ``\beta``.
# The posterior distribution is then
#
# ```math
# R_w \mid I_{b_w}, I_{b_w - 1}, \dots \sim
# \operatorname{Gamma}\Big(\alpha + \sum_{t \in w} I_t,\ \beta + \sum_{t \in w} \Lambda_t\Big).
# ```
#
# The posterior mean is the ratio of the two parameters.
#
# ::: details Why the posterior is gamma
#
# Given the incidence before day ``t``, the pressure ``\Lambda_t`` is a known number.
# The likelihood of the counts in the window, each conditional on the counts before it, is then
#
# ```math
# \prod_{t \in w} \operatorname{Poisson}(I_t \mid R_w \Lambda_t)
# \propto R_w^{\sum_{t \in w} I_t} \exp\Big(-R_w \sum_{t \in w} \Lambda_t\Big),
# ```
#
# which is the kernel of a gamma density in ``R_w``.
# This is the estimator of [Cori2013](@cite), who parameterise the gamma distribution by its shape and its scale ``1 / \beta``.
# The posterior coefficient of variation is ``(\alpha + \sum_{t \in w} I_t)^{-1/2}``, which depends on the data only through the number of cases in the window.
#
# :::
#
# ::: details When the posterior is exact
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
# - When the generation interval is uncertain, the posterior is a mixture of gamma distributions over the distribution of ``g``.
# - Cases are reported with a delay or with a probability below one. ``\Lambda_t`` then depends on infections that are not observed.
# - The most recent counts are incomplete. ``\sum_{t \in w} I_t`` is then too small in the last windows, and the posterior is biased downwards.
# - The incidence before day 1 is not known. ``\Lambda_t`` is then too small on the first ``L`` days, and the posterior is biased upwards.
#
# :::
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
# Two more functions tabulate and draw a set of posterior distributions.

## The mean and central 95% interval of each posterior, one for each day.
function summarise(posterior, days; series = "Posterior")
    return DataFrame(
        day = collect(days), mean = mean.(posterior),
        lower = quantile.(posterior, 0.025),
        upper = quantile.(posterior, 0.975), series = series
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
# Each count is the Poisson quantile at a uniform draw ``u_t``,
#
# ```math
# I_t = F^{-1}_{\operatorname{Poisson}(R_t \Lambda_t)}(u_t), \qquad
# u_t \sim \operatorname{Uniform}(0, 1),
# ```
#
# where ``F^{-1}`` is the quantile function.
# The recurrence is deterministic once the draws are made.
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

# Incidence grows, falls after day 28 and grows again after day 49, following the three levels of ``R_t``.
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

week_of_day = repeat(1:length(posterior); inner = 7)
plot_posterior(summarise(posterior[week_of_day], 1:T), truth)

# The line is the posterior mean, the band the central 95% posterior interval and the dashed line the simulating ``R_t``.
#
# ### Calibration
#
# Before using the estimate on data, you can check the whole set-up by simulation.
# Draw ``R`` from the prior, simulate data from the model, and count how often the 95% interval contains the drawn ``R``,
#
# ```math
# R^{(i)} \sim \operatorname{Gamma}(1, 0.2), \qquad
# I^{(i)}_t \sim \operatorname{Poisson}\big(R^{(i)} \Lambda^{(i)}_t\big), \qquad i = 1, \dots, 2000.
# ```
#
# If the posterior is exact, the share is 0.95.
# The replicates are the [strata](@ref explanation-step) of one recurrence, so one call simulates 2000 runs of 10 days and one call returns their pressures.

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

# The first number is the share of replicates whose interval contains the drawn ``R``, and the second its binomial standard error.
#
# ## [Variations with a gamma posterior](@id conjugate-variations)
#
# Real data rarely match the model of the first section exactly.
# The posterior stays gamma whenever the mean of each explained count ``y_t`` is ``R_w E_t``, with ``E_t`` fixed by the earlier counts and by known quantities.
# Each variation below is a common feature of real data, and each states its ``y_t`` and ``E_t`` and passes them to `window_totals`.
#
# ### Window width
#
# The width of the window trades noise against delay.
# A short window follows changes in ``R_t`` quickly but has few cases and a wide interval.
# A long window has a narrow interval but blurs changes.
# A window of ``k`` days that ends on day ``t`` uses the last ``k`` days of ``I`` and ``\Lambda``, and the windows below slide by one day.

widths = (3, 7, 14)
by_width = map(widths) do k
    w = sliding(k, 1:T)
    fit = gamma_posterior(prior, window_totals(incidence, Λ, w))
    summarise(fit, w.stops; series = "$k days")
end
plot_posterior(reduce(vcat, by_width), truth; col = :series)

# The 14-day windows lag behind each change in ``R_t``, and the 3-day windows are the noisiest.
# The mean width of the 95% interval for each window width is

interval_width(df) = mean(df.upper .- df.lower)
round.(interval_width.(by_width); digits = 2)

# and the share of windows whose interval contains the simulating ``R_t`` of their last day is

share_covered(df) = mean(df.lower .<= R[df.day] .<= df.upper)
round.(share_covered.(by_width); digits = 2)

# Wider windows give narrower intervals and cover the simulating value less often, since more of them contain a change.
#
# ::: details Sliding windows and the joint posterior
#
# A window of ``k`` days that ends on day ``t`` is ``w = \{t - k + 1, \dots, t\}``, and its posterior is
#
# ```math
# R_w \mid I_t, I_{t-1}, \dots \sim \operatorname{Gamma}\Big(\alpha + \sum_{j=0}^{k-1} I_{t-j},\ \beta + \sum_{j=0}^{k-1} \Lambda_{t-j}\Big).
# ```
#
# Each posterior is exact for the model in which ``R`` is constant over that window.
# Sliding windows overlap, so the posteriors of different days are not jointly a posterior distribution.
#
# :::
#
# ### Strata, pooled and coupled
#
# Data often come by region.
# Each region can have its own ``R_t``, or the regions can share one, which narrows the interval.
# When regions infect each other, the pressure on each region includes infections from the others.
#
# The posterior of each region's ``R_w`` is gamma with ``y_t = I_{t,i}`` and ``E_t = \Lambda_{t,i}``, the pressure that region ``i`` receives.
# A shared ``R_w`` adds the two totals over regions.
# Three regions with no coupling share the ``R_t`` above and start from 2, 5 and 20 infections a day.
#
# ::: details The pressure under a coupling
#
# With strata ``i = 1, \dots, S`` and a coupling ``K``, the pressure on stratum ``i`` mixes the strata,
#
# ```math
# \Lambda_{t,i} = \sum_{j=1}^{S} K_{ij} \sum_{s=1}^{L} g_s \, I_{t-s,j}, \qquad
# I_{t,i} \sim \operatorname{Poisson}(R_{w,i} \, \Lambda_{t,i}).
# ```
#
# ``\Lambda_{t,i}`` is fixed by the earlier counts of all strata, so the posterior of each ``R_{w,i}`` is gamma.
# The likelihood is a product over strata, so the ``R_{w,i}`` are independent in the posterior.
# If the strata share one reproduction number ``R_w``, its posterior adds the totals over strata,
#
# ```math
# R_w \mid \cdot \sim \operatorname{Gamma}\Big(\alpha + \sum_{i=1}^{S} \sum_{t \in w} I_{t,i},\ \beta + \sum_{i=1}^{S} \sum_{t \in w} \Lambda_{t,i}\Big).
# ```
#
# Both are exact.
#
# :::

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
    summarise(fit[week_of_day], 1:T; series = name) for (fit, name) in
        zip((eachrow(separate)..., pooled), (region_names..., "Pooled"))
]
plot_posterior(reduce(vcat, strata_fits), truth; col = :series)

# The interval narrows as the number of cases grows, and the pooled interval is the narrowest.
# The mean width of the 95% interval in the three regions and pooled is

round.(interval_width.(strata_fits); digits = 2)

# from these total numbers of infections in each region:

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
# A separate ``R`` for each infecting stratum makes the mean a sum over several unknowns, and the posterior is not gamma.
#
# ### A generation interval that changes over time
#
# The generation interval can change during an outbreak, for example as isolation shortens it.
# It can depend on the day of the new infection, ``g_s(t)``, or on the day the infector was infected, ``g_s(t - s)``.
# Either way the pressure is fixed by the earlier counts when every ``g_s(\cdot)`` is known, so the posterior is gamma with ``E_t`` that pressure.
# A [`TimeVarying`](@ref) kernel holds one column of ``g`` for each day and gives the first form, and with [`Primary()`](@ref ComposableRecurrences.Primary) the second.
#
# ::: details The two pressures
#
# ```math
# \Lambda^{\text{day}}_t = \sum_{s=1}^{L} g_s(t) \, I_{t-s}, \qquad
# \Lambda^{\text{cohort}}_t = \sum_{s=1}^{L} g_s(t - s) \, I_{t-s}.
# ```
#
# :::
#
# In the next run the generation interval shortens from a mean of 3.4 days to a mean of 2.5 days for infections from day 29.
# The estimate with the changing kernel is set against one that keeps the first kernel throughout.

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

# The fixed kernel is too long after day 28, which moves the estimate away from 1: down while incidence falls and up while it grows.
# The posterior means for the weeks that end on days 49 and 70 are, for the two kernels,

at_days(df, days) = round.(df.mean[indexin(days, df.day)]; digits = 2)
at_days.(gi_fits, Ref([49, 70]))

# against simulating values of 0.8 and 1.2.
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
# Cases infected outside the population add to the pressure but are not caused by it.
# Counting them as local overstates ``R_t``.
# With ``\iota_t`` imported and ``I^{\text{loc}}_t`` local cases on day ``t``, the posterior is gamma with ``y_t = I^{\text{loc}}_t`` and ``E_t = \Lambda_t``, where the pressure counts both.
# This is the treatment of imported cases of [Thompson2019](@cite), and it is exact when each case is known to be local or imported.
#
# ::: details The model with imports
#
# ```math
# \Lambda_t = \sum_{s=1}^{L} g_s \big(I^{\text{loc}}_{t-s} + \iota_{t-s}\big), \qquad
# I^{\text{loc}}_t \sim \operatorname{Poisson}(R_w \Lambda_t).
# ```
#
# The model places no distribution on ``\iota_t``.
#
# :::
#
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
    summarise(fit[week_of_day], 1:T; series = label)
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
# A known multiplier ``m_t`` of the pressure, such as the share of the population still susceptible, separates the reproduction number in a fully susceptible population from the effective one.
# The posterior of ``R_w`` is gamma with ``y_t = I_t`` and ``E_t = m_t \Lambda_t``.
# The same holds for any known ``m_t``, such as the effect of a vaccination programme with known coverage and efficacy.
#
# ::: details The model with a multiplier
#
# ```math
# I_t \sim \operatorname{Poisson}(R_w \, m_t \, \Lambda_t), \qquad
# m_t = 1 - \frac{1}{N} \sum_{\tau < t} I_\tau .
# ```
#
# ``m_t`` must be fixed by the earlier counts and by known quantities, and must not depend on ``R_w``.
# The [hazard form](@ref ComposableRecurrences.Hazard) of a [`Depletion`](@ref ComposableRecurrences.Depletion) has mean ``S_{t-1} \big(1 - e^{-R_w \Lambda_t / N}\big)``, which is not proportional to ``R_w``, and its posterior is not gamma.
#
# :::
#
# In the simulation ``m_t`` is a [`Recent`](@ref ComposableRecurrences.Recent) parameter, which reads the sum of the earlier counts.
# For the estimate, the gain of a [`Convolution`](@ref) on lags 1 to ``L`` multiplies the pressure by ``m_t``.
# ``R_t`` is 1.8 on every day and the population is ``N = 5000``.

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

# With ``E_t = m_t \Lambda_t`` the posterior is that of the simulating value 1.8.
# With ``E_t = \Lambda_t`` it is that of the effective reproduction number ``1.8 \, m_t``, which falls as the population is depleted.
# The figure stops at day 49, after which the run has one more infection.
#
# ### Case reproduction number
#
# The *case reproduction number* of day ``s`` is the expected number of infections caused by one infection on day ``s`` [Wallinga2004, Fraser2007](@cite).
# It answers how many people someone infected on day ``s`` goes on to infect, where ``R_t`` answers how many people each infectious person infects on day ``t``.
# It is the instantaneous reproduction number summed forward over the generation interval, so it is a weighted sum of the window posteriors.
# The weights are the [forward sum](@ref forward-sum), the transpose of the convolution with ``g``, applied to the indicator of each window.
# ``R^c_s`` needs ``R_t`` up to day ``s + L``, so it is defined up to day ``T - L``.
#
# ::: details Its mean, variance and quantiles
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
#
# :::

forward = Convolution(gi; lags = 1:L)'
indicator = [a <= t <= b for (a, b) in zip(weeks.starts, weeks.stops), t in 1:T]
c = forward(float.(indicator))
case_days = 1:(T - L)
case_mean = (c' * mean.(posterior))[case_days]
case_sd = sqrt.((c .^ 2)' * var.(posterior))[case_days] #hide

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
# The case reproduction number changes before ``R_t`` does, as infections near a change cause infections after it.
#
# ### Variations without a gamma posterior
#
# In each of the following the mean of a count is not ``R_w`` times a quantity fixed by the earlier counts, so the posterior is not gamma.
#
# - With a reporting delay or a reporting probability, the infections are latent.
# - With a reproduction number for each infecting stratum under a coupling, the mean is a sum over several unknowns.
# - With depletion by a hazard, the mean is not linear in ``R_w``.
# - A prior that links the ``R_w`` of different windows, such as a random walk on ``\log R_t``. The joint prior is then not a product of gamma densities.
# - An unknown generation interval.
#
# These need another fitting approach.
# [Particle filtering of a renewal model with LowLevelParticleFilters.jl](@ref tutorial-particle-filter) estimates a model with the first and third of these.
#
# ## [Count distributions other than the Poisson](@id conjugate-beyond-poisson)
#
# Real counts usually vary more than a Poisson count with the same mean, for example through superspreading or clustered reporting.
# The gamma posterior above then has intervals that are too narrow.
# This section measures how much too narrow, and gives an exact posterior for one overdispersed model that uses the same two window totals.
#
# ### What the Poisson assumption costs
#
# Let ``\phi`` be the ratio of the variance of the counts in a window to their mean.
# [Nemcova2026](@cite) show that the Poisson model understates the standard error of the estimate of ``R_w`` by the factor ``\sqrt{\phi}``.
# A nominal 95% interval then has coverage ``1 - 2 \Phi(-1.96 / \sqrt{\phi})``, with ``\Phi`` the standard normal distribution function.
# For ``\phi = 4``, which the next simulation uses, that is 0.673.
#
# ::: details Where the factor comes from
#
# Let ``\mu_t = R_w \Lambda_t`` be the conditional mean of ``I_t`` and ``\sigma^2_t`` its conditional variance.
# The factor is
#
# ```math
# \sqrt{\phi}, \qquad \phi = \frac{\sum_{t \in w} \sigma^2_t}{\sum_{t \in w} \mu_t},
# ```
#
# whatever the form of the relationship between ``\sigma^2_t`` and ``\mu_t``.
# [Nemcova2026](@cite) derive this for the maximum likelihood estimate and report that the gamma posterior behaves alike unless incidence is very low.
# They also note that the conjugate approach is difficult to extend, and fit quasi-Poisson and negative binomial models by maximum likelihood.
# A quasi-Poisson model specifies a mean and a variance and no distribution, so it has no posterior.
#
# :::
#
# ### Dispersion proportional to the pressure
#
# Use this model when each infection's onward transmission varies, so that some cause many more infections than others.
# Each unit of pressure then causes a Poisson number of infections whose rate is gamma distributed with mean ``R_w`` and shape ``\kappa``.
# The count is negative binomial with mean ``R_w \Lambda_t`` and variance ``R_w \Lambda_t (1 + R_w / \kappa)``.
# With ``\kappa`` known, its posterior is a scaled beta prime distribution with the same two window totals as the gamma posterior:
#
# ```math
# \frac{R_w}{\kappa} \mid I_{b_w}, \dots \sim \operatorname{BetaPrime}\Big(\alpha + \sum_{t \in w} I_t,\ \kappa \Big(\beta + \sum_{t \in w} \Lambda_t\Big)\Big).
# ```
#
# It tends to the gamma posterior as ``\kappa \to \infty``, and its variance is that of the gamma posterior multiplied by approximately ``1 + R_w / \kappa``.
#
# ::: details Why the posterior is beta prime
#
# The count is
#
# ```math
# I_t \mid I_{t-1}, \dots \sim \operatorname{NegBin}\Big(\text{size} = \kappa \Lambda_t,\ p = \frac{\kappa}{\kappa + R_w}\Big).
# ```
#
# With the whole generation interval on one lag it is the branching process with negative binomial offspring that [Johnson2021](@cite) call the generation model.
# The probability ``p`` does not depend on ``t``, so the likelihood of a window is
#
# ```math
# \prod_{t \in w} p^{\kappa \Lambda_t} (1 - p)^{I_t} = p^{\kappa \sum_{t \in w} \Lambda_t} (1 - p)^{\sum_{t \in w} I_t},
# ```
#
# the kernel of a beta density in ``p``.
# A beta prior on ``p`` is a beta prime prior on ``R_w / \kappa = (1 - p) / p``, so the prior ``R_w / \kappa \sim \operatorname{BetaPrime}(\alpha, \kappa \beta)`` gives the posterior above.
# [Johnson2021](@cite) give this posterior for their model, as a beta distribution for ``R_w / (R_w + \kappa)``.
# The derivation shows that it holds for any known generation interval when the size is proportional to the pressure.
#
# :::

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

# The simulation has 2000 replicates of 21 days with ``R = 1.5`` and ``\kappa = 0.5``, so ``\phi = 4``, from 20 infections a day.
# Each replicate has one window, days 8 to 21, and is fitted with both posteriors.

κ, R_over = 0.5, 1.5
nb_draw = nb_count(κ, R_over)
dispersed = Recurrence(
    gi; modifiers = (counts(rand(Xoshiro(5), n, 21); draw = nb_draw),)
)
seeds_over = fill(20.0, n, L)
over = dispersed(fill(R_over, n, 21); history = seeds_over)
Λ_over = pressure(dispersed, over; history = seeds_over)
fortnight = (starts = [8], stops = [21])
totals_over = window_totals(over, Λ_over, fortnight)
as_poisson = vec(gamma_posterior(prior, totals_over))
exact = vec(beta_prime_posterior(prior, totals_over, κ))

first_replicates = 1:30
replicate_intervals = vcat(
    (
        DataFrame(
            replicate = first_replicates,
            mean = mean.(fit[first_replicates]),
            lower = quantile.(fit[first_replicates], 0.025),
            upper = quantile.(fit[first_replicates], 0.975),
            posterior = label
        ) for (fit, label) in
            zip((as_poisson, exact), ("Gamma (Poisson)", "Beta prime"))
    )...
)
reference = DataFrame(
    posterior = ["Gamma (Poisson)", "Beta prime"], R = R_over
)
draw(
    data(replicate_intervals) *
        mapping(:replicate, :lower, :upper, col = :posterior) *
        visual(Rangebars) +
        data(replicate_intervals) *
        mapping(:replicate, :mean, col = :posterior) * visual(Scatter) +
        data(reference) * mapping(:R, col = :posterior) *
        visual(HLines, color = :black, linestyle = :dash);
    axis = (xlabel = "Replicate", ylabel = "Reproduction number"),
    figure = (size = (640, 300),)
)

# Each bar is the 95% interval of one replicate and the dashed line the simulating value.
# Many gamma intervals miss 1.5, and the beta prime intervals are wider and miss it rarely.
# Over all 2000 replicates, the share of intervals that contain 1.5 is, for the gamma and the beta prime posterior,

coverages = (
    poisson = mean(covers(as_poisson, R_over)),
    beta_prime = mean(covers(exact, R_over)),
)
@assert coverages.poisson < 0.75 #hide
@assert abs(coverages.beta_prime - 0.95) < 0.02 #hide
round.(values(coverages); digits = 3)

# The binomial standard errors are 0.010 and 0.005, and the gamma coverage is close to the 0.673 predicted above.
# The median ratio of the widths of the two intervals is

interval(d) = quantile(d, 0.975) - quantile(d, 0.025)
round(median(interval.(exact) ./ interval.(as_poisson)); digits = 2)

# against ``\sqrt{\phi} = 2``.
#
# ### Other negative binomial models
#
# Two other negative binomial models with known dispersion have no beta prime posterior.
# If the size is proportional to the mean, the posterior is an exact finite mixture of gamma distributions.
# If the size is constant, there is no closed form.
# With unknown dispersion no model has a closed-form posterior.
#
# ::: details The likelihoods of the other models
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
# It is exact, and it is not a gamma distribution, since the number of components grows with the number of cases in the window.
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
# The negative binomial distribution also arises within the Poisson model.
# The predictive distribution of a count, with ``R_w`` integrated over its gamma posterior, is negative binomial.
# That is a property of the gamma posterior and does not make the model overdispersed, since the counts remain Poisson given ``R_w``.
#
# :::
#
# ## [Intervals that allow for overdispersion](@id conjugate-overdispersion)
#
# When the dispersion is not known, there is no closed-form posterior.
# [Nemcova2026](@cite) instead give two maximum likelihood intervals that hold when counts are overdispersed, and both use the same window sums.
# They are confidence intervals, not posteriors.
# Each is a Wald interval, the estimate plus or minus 1.96 standard errors, computed on 2000 replicates of 21 days with one window, days 8 to 21.
#
# ### Quasi-Poisson
#
# Use the quasi-Poisson interval when you do not want to choose a count distribution.
# It keeps the Poisson estimate ``\hat R_w``, the ratio of the two window totals, and widens its standard error by ``\sqrt{\hat\phi_w}``.
# ``\hat\phi_w`` is the Pearson estimate of the dispersion from the days of the window [McCullagh1989](@cite).
#
# ::: details The estimate and its standard error
#
# A quasi-Poisson model keeps the mean ``\mu_t = R_w \Lambda_t`` and sets the variance to ``\phi \mu_t``.
#
# ```math
# \hat R_w = \frac{\sum_{t \in w} I_t}{\sum_{t \in w} \Lambda_t}, \qquad
# \hat\phi_w = \frac{1}{n_w - 1} \sum_{t \in w} \frac{(I_t - \hat R_w \Lambda_t)^2}{\hat R_w \Lambda_t}, \qquad
# \operatorname{se}(\hat R_w) = \frac{\hat R_w}{\sqrt{\sum_{t \in w} I_t}} \sqrt{\hat\phi_w},
# ```
#
# where ``n_w`` is the number of days in the window.
#
# :::
#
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
    μ = estimate .* E
    days = w.stops .- w.starts .+ 1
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

# close to the simulating ``\phi = 4``.
# The coverage of the Poisson and quasi-Poisson intervals is

quasi = (
    poisson = wald_coverage(poisson_over.estimate, poisson_over.se, R_over),
    quasi_poisson = wald_coverage(
        poisson_over.estimate, poisson_over.se .* sqrt.(ϕ_over), R_over
    ),
)
@assert abs(quasi.poisson - 0.673) < 0.03 #hide
@assert abs(quasi.quasi_poisson - 0.95) < 0.04 #hide
round.(values(quasi); digits = 3)

# The quasi-Poisson coverage is below 0.95 because ``\hat\phi_w`` is estimated from only the 14 days of each window.
#
# ### Constant dispersion
#
# Use this interval when overdispersion is strong and the variance grows with the square of the mean.
# The count is then negative binomial with mean ``R_w \Lambda_t`` and a constant size ``\psi``, the model NegBin-Q above.
# Its maximum likelihood estimate has no closed form.
# [Nemcova2026](@cite) approximate it by the mean of the daily ratios ``I_t / \Lambda_t``, each day weighted equally:
#
# ```math
# \hat R_w \approx \frac{1}{n_w} \sum_{t \in w} \frac{I_t}{\Lambda_t}, \qquad
# \operatorname{se}(\hat R_w) \approx \frac{\hat R_w}{\sqrt{\psi \, n_w}} .
# ```
#
# The mean of the ratios over each window is one call to `window_sums`.
# The simulation uses ``R = 1.5`` and ``\psi = 2`` with ``\psi`` known, from 20 infections a day.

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
    days = (w.stops .- w.starts .+ 1)'
    estimate = window_sums(y ./ E, w.starts, w.stops) ./ days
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

# The Poisson interval almost always misses, and the median ratio of the two standard errors is

@assert median(ratio_q.se ./ poisson_q.se) > 5 #hide
round(median(ratio_q.se ./ poisson_q.se); digits = 1)

# With strong overdispersion each daily ratio has a variance close to ``R_w^2 / \psi`` whatever the pressure.
# The ratio estimate therefore weights each day equally, where the Poisson estimate weights each day by its pressure.
#
# ### Coverage of each interval
#
# The figure collects the coverage of every 95% interval on this page for overdispersed counts.

coverage_table = DataFrame(
    interval = [
        "Gamma posterior", "Beta prime posterior", "Poisson Wald",
        "Quasi-Poisson", "Poisson Wald", "Daily ratios",
    ],
    counts = [
        fill("Size proportional to pressure", 4);
        fill("Constant size", 2)
    ],
    coverage = [
        coverages.poisson, coverages.beta_prime, quasi.poisson,
        quasi.quasi_poisson, constant_coverage.poisson,
        constant_coverage.ratio,
    ]
)
draw(
    data(coverage_table) *
        mapping(:coverage, :interval, color = :counts => "") *
        visual(Scatter, markersize = 12) +
        mapping([0.95]) * visual(VLines, color = :black, linestyle = :dash);
    axis = (xlabel = "Coverage of the 95% interval", ylabel = ""),
    figure = (size = (640, 280),)
)

# The dashed line is the nominal 0.95.
# Every interval built for the overdispersed counts is near it, and every Poisson interval falls well short.
#
# ## References
#
# ```@bibliography
# Pages = ["conjugate-reproduction-number.md"]
# Canonical = false
# ```
