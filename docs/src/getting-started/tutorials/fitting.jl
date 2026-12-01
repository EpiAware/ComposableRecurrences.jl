# # [Fitting to data](@id tutorial-fitting)
#
# ## Introduction
#
# A town reports its cases each day, and we want the infections behind them and the parameters that drive them.
# Transmission varies from day to day by chance, so the infections cannot be computed from the parameters alone.
# A particle filter runs many copies of the model, one day at a time, and keeps the copies that agree with each day's report.
# This page writes one from [resumed calls](@ref explanation-history-state), then fits the parameters with a filter of filters, SMC².
# The filters show the stepwise interface and are not a supported sampler.

# ## Packages used

using ComposableRecurrences
using ComposableRecurrences: Depletion, Derived, Gather, Resume, select
using Distributions: Categorical, Normal, Poisson, logpdf
using LogExpFunctions: logistic, logsumexp, softmax
using Random, Statistics
using CairoMakie, AlgebraOfGraphics, DataFramesMeta

CairoMakie.activate!(type = "png", px_per_unit = 2)
small = (size = (600, 280),)
nothing #hide

# ## The model and the data
#
# Infections follow a renewal process in a town of ``N`` people, with transmission that varies by day:
#
# ```math
# v_t = R \, \xi_t \sum_{l=1}^{L} g_l \, I_{t-l}, \qquad
# \xi_t = e^{\sigma \epsilon_t}, \qquad
# I_t = S_{t-1} \big(1 - e^{-v_t / N}\big), \qquad
# S_t = S_{t-1} - I_t,
# ```
#
# where ``I_t`` is the number of infections on day ``t`` and ``g_l`` the generation interval's weight on lag ``l``.
# ``R`` is the reproduction number and ``\xi_t`` the noise in transmission, with ``\epsilon_t`` a standard normal draw and ``\sigma`` its scale.
# ``S_t`` is the pool of people not yet infected, which a [`Depletion`](@ref ComposableRecurrences.Depletion) holds and draws the infections from.
# Each day's report is a Poisson count of a share ``\rho`` of that day's infections:
#
# ```math
# C_t \sim \operatorname{Poisson}(\rho \, I_t),
# ```
#
# where ``C_t`` is the number of reports on day ``t``.
# The noise multiplies each day's weighted sum, so ``R \, \xi_t`` is the gain of the [`Recurrence`](@ref).
# The data are 60 days simulated with ``R = 1.8``, ``\rho = 0.3`` and ``\sigma = 0.25``.

gi = [0.1, 0.3, 0.3, 0.2, 0.1]
N = 20_000.0
renewal = Recurrence(gi; modifiers = (Depletion(N),))
T = 60
seed = 5.0
truth = (R = [1.8], ρ = [0.3], σ = 0.25)

rng = Xoshiro(1)
ξ = exp.(truth.σ .* randn(rng, T))
infections = renewal(only(truth.R) .* ξ; history = fill(seed, length(gi)))
reports = rand.(rng, Poisson.(only(truth.ρ) .* infections))

days = DataFrame(day = 1:T, infections = infections, reports = reports)
@chain days begin
    data(_) * (
        mapping(:day, :infections) * visual(Lines, linewidth = 2) +
            mapping(:day, :reports) * visual(Scatter, color = :black)
    )
    draw(_; axis = (xlabel = "Day", ylabel = "Daily count"), figure = small)
end

# The line is the infections and the points are the reports.
# Only the reports are observed.

# ## Part 1: a particle filter
#
# ### Particles are strata
#
# A particle is one copy of the model with its own noise.
# The filter holds ``P`` of them as the [strata](@ref explanation-step) of one recurrence, so one call steps every particle:
#
# ```math
# I^{(p)}_t = F\big(R \, \xi^{(p)}_t,\ x^{(p)}_{t-1}\big), \qquad p = 1, \dots, P,
# ```
#
# where ``F`` is one step of the model above and ``x^{(p)}_{t-1}`` the state of particle ``p`` after day ``t - 1``: its last ``L`` infections and its pool.
# That state is the [`State`](@ref ComposableRecurrences.State) a call with `record = Resume()` returns.
# A call with `stop = 0` runs no step and returns the state before day 1.
# The call for day ``t`` resumes from the last state with `stop = t`.
# Its gain is the noise drawn for that day, one value per particle, so it is a [`PerStratum`](@ref) and has no time axis.

P = 200
h = fill(seed, P, length(gi))
state = renewal(; history = h, stop = 0, record = Resume()).state
paths = zeros(P, T)
rng = Xoshiro(2)
for t in 1:T
    global state
    noise = PerStratum(only(truth.R) .* exp.(truth.σ .* randn(rng, P)))
    paths[:, t], state = renewal(noise; state, stop = t, record = Resume())
end

# One series per particle, in a long table.
function long(x)
    return DataFrame(
        day = repeat(1:size(x, 2); inner = size(x, 1)),
        particle = repeat(1:size(x, 1); outer = size(x, 2)),
        infections = vec(x)
    )
end
@chain long(paths[1:50, :]) begin
    data(_) * mapping(:day, :infections, group = :particle => nonnumeric) *
        visual(Lines, color = (:grey, 0.4)) +
        data(days) * mapping(:day, :infections) * visual(Lines, linewidth = 2)
    draw(_; axis = (xlabel = "Day", ylabel = "Infections"), figure = small)
end

# Each grey line is a particle and the dark line is the truth.
# Without the reports the particles disagree, by a factor of three at the peak.
# The 60 calls give the values one call over the 60 days would, as a [run in chunks](@ref ComposableRecurrences.Resume) is the single run.

# ### Weighing and resampling
#
# A report says which particles to keep.
# Each particle is weighed by the probability of the day's report given its infections, and the next generation is drawn in proportion to the weights:
#
# ```math
# w^{(p)}_t = \operatorname{Poisson}\big(C_t \mid \rho \, I^{(p)}_t\big), \qquad
# a_p \sim \operatorname{Categorical}\big(w_t / \textstyle\sum_q w^{(q)}_t\big), \qquad
# x^{(p)}_t \leftarrow x^{(a_p)}_t,
# ```
#
# where ``w^{(p)}_t`` is the weight of particle ``p`` and ``a_p`` the particle that replaces it, its ancestor.
# The weight is a `logpdf` from Distributions.
# [`select(state, a)`](@ref ComposableRecurrences.select) returns the state whose particle ``p`` is particle ``a_p`` of the one given: the last infections and the pool of each ancestor.
# The function below draws the ancestors from a ``P \times M`` matrix of log weights, one column per set of particles.
# Part 1 has one set, ``M = 1``.

function resample(rng, logw)
    P, M = size(logw)
    a = similar(logw, Int)
    for m in 1:M
        w = softmax(view(logw, :, m))
        a[:, m] = rand(rng, Categorical(w), P) .+ (m - 1) * P
    end
    return vec(a)
end
nothing #hide

# ### The filter
#
# The filter repeats three moves each day: step, weigh, resample.
# It takes the parameters as vectors of ``M`` values and runs ``P`` particles for each, as ``M P`` strata.
# Stratum ``(m - 1) P + p`` is particle ``p`` of value ``m``, and reads the reproduction number
#
# ```math
# R_{(m-1)P + p} = R_m,
# ```
#
# where ``R_m`` is the ``m``-th value.
# [`Gather(PerStratum(θ.R), rows)`](@ref ComposableRecurrences.Gather) is that read: the ``M`` values are stored once, and `rows` holds ``m`` for each stratum.
# The gain is the reproduction number times the day's noise, a [`Derived`](@ref ComposableRecurrences.Derived) of the two.

function particle_filter(rng, θ, reports; P)
    M = length(θ.R)
    rows = repeat(1:M; inner = P)
    R = Gather(PerStratum(θ.R), rows)
    ρ = θ.ρ[rows]
    h = fill(seed, M * P, length(gi))
    state = renewal(; history = h, stop = 0, record = Resume()).state
    loglik = zeros(M)
    filtered = zeros(M * P, length(reports))
    for (t, c) in enumerate(reports)
        ## Step: each particle draws its noise and moves one day.
        noise = PerStratum(exp.(θ.σ .* randn(rng, M * P)))
        gain = Derived(*, R, noise)
        y, state = renewal(gain; state, stop = t, record = Resume())
        ## Weigh: the probability of the report given each particle.
        logw = reshape(logpdf.(Poisson.(ρ .* vec(y)), c), P, M)
        loglik .+= vec(logsumexp(logw; dims = 1)) .- log(P)
        ## Resample: keep the particles in proportion to their weights.
        a = resample(rng, logw)
        state = select(state, a)
        filtered[:, t] = y[a]
    end
    return (; loglik, state, filtered)
end

fit = particle_filter(Xoshiro(3), truth, reports; P = 1000)

band = DataFrame(
    day = 1:T, mean = vec(mean(fit.filtered; dims = 1)),
    lower = [quantile(c, 0.05) for c in eachcol(fit.filtered)],
    upper = [quantile(c, 0.95) for c in eachcol(fit.filtered)]
)
@chain band begin
    data(_) * (
        mapping(:day, :lower, :upper) * visual(Band, alpha = 0.3) +
            mapping(:day, :mean) * visual(Lines, linewidth = 2)
    ) + data(days) * mapping(:day, :infections) *
        visual(Lines, color = :black, linestyle = :dash)
    draw(_; axis = (xlabel = "Day", ylabel = "Infections"), figure = small)
end

# The solid line is the mean of the particles kept each day and the band holds 90% of them.
# The dashed line is the truth, which the filter did not see.

@assert mean(band.lower .<= infections .<= band.upper) > 0.6 #hide

# ### The likelihood estimate
#
# The mean weight on a day estimates the probability of that day's report given the earlier ones.
# Their product estimates the likelihood of the parameters:
#
# ```math
# \hat p(C_{1:T} \mid \theta) = \prod_{t=1}^{T} \frac{1}{P} \sum_{p=1}^{P} w^{(p)}_t,
# ```
#
# where ``\theta = (R, \rho, \sigma)`` are the parameters.
# The filter returns its logarithm, `loglik`.

only(fit.loglik)

# The estimate is noisy but unbiased, which is what lets a sampler use it in place of the likelihood.
# A profile over ``R`` is one call: nine values of ``R``, each with its own 1000 particles, run as 9000 strata.

Rs = collect(1.4:0.1:2.2)
grid = (R = Rs, ρ = fill(0.3, length(Rs)), σ = truth.σ)
profile = particle_filter(Xoshiro(4), grid, reports; P = 1000)

@chain DataFrame(R = Rs, loglik = profile.loglik) begin
    data(_) * mapping(:R, :loglik) * (visual(Lines) + visual(Scatter)) +
        mapping([only(truth.R)]) * visual(VLines, linestyle = :dash)
    draw(
        _; axis = (xlabel = "Reproduction number", ylabel = "Log likelihood"),
        figure = small
    )
end

# The estimate peaks near the value that made the data, the dashed line.

@assert abs(Rs[argmax(profile.loglik)] - only(truth.R)) <= 0.2 #hide

# ## Part 2: SMC² for the parameters
#
# ### Parameter particles
#
# SMC² treats the parameters as the filter treated the infections.
# It holds ``M`` parameter particles ``\theta_m``, drawn from the prior, and each has its own ``P`` state particles.
# The state particles of all of them are one batch of ``M P`` strata, as in the profile above.
# Each day the filter's mean weight for ``\theta_m`` updates the weight of that parameter particle:
#
# ```math
# W_{m,t} = W_{m,t-1} \, \frac{1}{P} \sum_{p=1}^{P} w^{(m,p)}_t,
# ```
#
# where ``W_{m,t}`` is the weight of ``\theta_m`` after day ``t`` and ``w^{(m,p)}_t`` the weight of its state particle ``p``.
# The parameters are ``R`` and ``\rho``, with ``\sigma`` known.
# They are held on unbounded scales, ``z = (\log R, \operatorname{logit} \rho)``, with normal priors.

prior = (Normal(log(1.5), 0.5), Normal(0, 1))
logprior(z) = logpdf.(prior[1], z[:, 1]) .+ logpdf.(prior[2], z[:, 2])
parameters(z) = (R = exp.(z[:, 1]), ρ = logistic.(z[:, 2]), σ = truth.σ)
nothing #hide

# ### Resampling and rejuvenation
#
# The weights concentrate on a few parameter particles as the days pass.
# When their effective number falls below ``M / 2``, the parameter particles are resampled with their state particles:
#
# ```math
# \Big(\sum_{m=1}^{M} \bar W_m^2\Big)^{-1} < \frac{M}{2}, \qquad
# b_m \sim \operatorname{Categorical}(\bar W), \qquad
# \big(\theta_m,\ x^{(m,1:P)}_t\big) \leftarrow \big(\theta_{b_m},\ x^{(b_m,1:P)}_t\big),
# ```
#
# where ``\bar W`` are the weights scaled to sum to one and ``b_m`` the ancestor of parameter particle ``m``.
# Each parameter particle owns a block of ``P`` consecutive strata, so `select(state, b; each = P)` moves whole blocks.
# The parameter values are stored once per particle, so they are resampled as `z[b, :]`.
#
# Resampling leaves copies of the same values.
# A rejuvenation move spreads them: each ``\theta_m`` proposes a new value, the part 1 filter runs for every proposal over the days so far, and a proposal is accepted with probability
#
# ```math
# \min\Big(1,\ \frac{\hat p(C_{1:t} \mid \theta'_m) \, \pi(\theta'_m)}{\hat p(C_{1:t} \mid \theta_m) \, \pi(\theta_m)}\Big),
# ```
#
# where ``\theta'_m`` is the proposal, a normal step from ``\theta_m`` on the unbounded scales, and ``\pi`` the prior.
# The ``M`` proposals run as one call of `particle_filter`.
# An accepted proposal brings the state particles of its own filter.
# `vcat(state, proposed.state)` joins the two states along the strata, and one `select` takes each block from the state that won.

function smc2(rng, reports; M, P)
    z = hcat(rand(rng, prior[1], M), rand(rng, prior[2], M))
    rows = repeat(1:M; inner = P)
    h = fill(seed, M * P, length(gi))
    state = renewal(; history = h, stop = 0, record = Resume()).state
    loglik, logW, evidence = zeros(M), zeros(M), 0.0
    moved = Int[]
    for (t, c) in enumerate(reports)
        ## One day of the filter for every parameter particle.
        θ = parameters(z)
        noise = PerStratum(exp.(θ.σ .* randn(rng, M * P)))
        gain = Derived(*, Gather(PerStratum(θ.R), rows), noise)
        y, state = renewal(gain; state, stop = t, record = Resume())
        logw = reshape(logpdf.(Poisson.(θ.ρ[rows] .* vec(y)), c), P, M)
        state = select(state, resample(rng, logw))
        ## The mean weights update the parameter weights.
        step = vec(logsumexp(logw; dims = 1)) .- log(P)
        evidence += logsumexp(logW .+ step) - logsumexp(logW)
        loglik .+= step
        logW .+= step
        W = softmax(logW)
        1 / sum(abs2, W) < M / 2 || continue
        ## Resample the parameter particles, each with its block of strata.
        centre = sum(W .* z; dims = 1)
        spread = sqrt.(vec(sum(W .* (z .- centre) .^ 2; dims = 1)))
        b = rand(rng, Categorical(W), M)
        z, loglik, logW = z[b, :], loglik[b], zeros(M)
        state = select(state, b; each = P)
        ## Rejuvenate: a filter for every proposal, then accept or keep.
        z′ = z .+ 0.5 .* spread' .* randn(rng, M, 2)
        proposed = particle_filter(rng, parameters(z′), reports[1:t]; P)
        ratio = proposed.loglik .- loglik .+ logprior(z′) .- logprior(z)
        accept = log.(rand(rng, M)) .< ratio
        won = ifelse.(accept, (M + 1):(2M), 1:M)
        state = select(vcat(state, proposed.state), won; each = P)
        z = ifelse.(accept, z′, z)
        loglik = ifelse.(accept, proposed.loglik, loglik)
        push!(moved, t)
    end
    return (; θ = parameters(z), W = softmax(logW), evidence, moved)
end

posterior = smc2(Xoshiro(5), reports; M = 200, P = 200)
posterior.moved

# These are the days on which the parameter particles were resampled and moved.
# Each of the 60 days is one call over 40,000 strata, and each move is one filter over the same number.

draws = DataFrame(
    R = posterior.θ.R, ρ = posterior.θ.ρ, weight = posterior.W
)
@chain draws begin
    data(_) * mapping(:R, :ρ, markersize = :weight) *
        visual(Scatter, color = (:grey, 0.5)) +
        mapping([only(truth.R)], [only(truth.ρ)]) *
        visual(Scatter, color = :black, marker = :cross, markersize = 18)
    draw(
        _, scales(MarkerSize = (; sizerange = (3, 12)));
        axis = (xlabel = "Reproduction number", ylabel = "Reported share"),
        legend = (show = false,), figure = small
    )
end

# Each point is a parameter particle, sized by its weight, and the cross is the truth.
# The weighted means and the estimate of the log evidence, the probability of the data under the model and its priors, are

summary = (
    R = sum(posterior.W .* posterior.θ.R),
    ρ = sum(posterior.W .* posterior.θ.ρ),
    evidence = posterior.evidence,
)
@assert abs(summary.R - only(truth.R)) < 0.3 #hide
@assert abs(summary.ρ - only(truth.ρ)) < 0.05 #hide
map(x -> round(x; digits = 2), summary)

# The reported share is found closely, as the outbreak's size fixes it.
# The reproduction number is less certain, as the daily noise can also explain a faster or slower rise.
# The cross sits at the edge of the cloud: this one outbreak favours a lower reproduction number, as the profile in part 1 did.

# ## Other ways to fit
#
# A particle filter suits a model with noise inside its steps.
# Other models have other fits, and these pages and packages cover them.
#
# - Gradients: every operator is differentiable, so a model without noise in its steps fits by optimisation or gradient-based sampling on any of the [AD backends](@ref adjoint-backends).
# - Full Bayesian models: [ComposableTuringIDModels.jl](https://composableturingidmodels.epiaware.org) builds infectious disease models with priors and observation models on these operators.
# - JuliaBayes models: [Wren.jl](https://github.com/JuliaBayes/Wren.jl) fits models written against the JuliaBayes interfaces.
# - Delays from data: [CensoredDistributions.jl](https://censoreddistributions.epiaware.org) and [ConvolvedDistributions.jl](https://convolveddistributions.epiaware.org) build the delay distributions a kernel takes, as [Distributions](@ref extension-distributions) and [CensoredDistributions](@ref extension-censored-distributions) show.

# ## Learning more
#
# - [History and state](@ref explanation-history-state): what a `State` holds and how `select` reads it.
# - [Parameters shared across strata](@ref explanation-shared-parameters): `Gather` with strata that cross two factors.
# - [Batches of strata](@ref explanation-batches): copies of a model with several strata each.
# - [Forecasting](@ref tutorial-forecasting): a second call from the state a fit leaves.
# - [Public API](@ref public-api): every public name with its docstring.
