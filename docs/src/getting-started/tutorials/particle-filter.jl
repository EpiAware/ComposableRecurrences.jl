# # [A particle filter and SMC² for a renewal model](@id tutorial-particle-filter)
#
# ## Introduction
#
# This page estimates the latent infections and two parameters of a stochastic renewal model from daily case counts.
# Part 1 implements a bootstrap particle filter [Gordon1993](@cite), which estimates the infections and the likelihood for fixed parameters.
# Part 2 implements SMC² [Chopin2013](@cite), which estimates the posterior distribution of the parameters.
# Both are written from [resumed calls](@ref explanation-history-state) of a [`Recurrence`](@ref) and [`select`](@ref ComposableRecurrences.select).
# The code is an example of the stepwise interface, and the package does not provide or maintain a sampler.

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

# ## Model
#
# Infections follow a renewal equation [Fraser2007](@cite) with multiplicative noise in transmission and depletion of a finite population of size ``N``:
#
# ```math
# \begin{aligned}
# \epsilon_t &\sim \operatorname{Normal}(0, 1), \\
# \lambda_t &= R \, e^{\sigma \epsilon_t} \sum_{l=1}^{L} g_l \, I_{t-l}, \\
# I_t &= S_{t-1} \big(1 - e^{-\lambda_t / N}\big), \\
# S_t &= S_{t-1} - I_t, \\
# C_t &\sim \operatorname{Poisson}(\rho \, I_t),
# \end{aligned}
# ```
#
# where ``I_t`` is the number of infections on day ``t``, ``S_t`` the number of susceptible people and ``C_t`` the number of reported cases.
# ``g_l`` is the probability that the generation interval is ``l`` days, ``R`` the basic reproduction number, ``\sigma`` the standard deviation of the log transmission noise and ``\rho`` the reporting probability.
# The latent state on day ``t`` is ``x_t = (I_{t-L+1}, \dots, I_t, S_t)``, and the parameters are ``\theta = (R, \rho, \sigma)``.
#
# The second to fourth lines are a [`Recurrence`](@ref) with gain ``R \, e^{\sigma \epsilon_t}`` and a [`Depletion`](@ref ComposableRecurrences.Depletion) modifier.
# The model is described by four objects: the recurrence, the infections before day 1, the gain as a function of the parameters and the noise, and the log density of a count.
# The gain and the log density take `rows`, the index of the parameter value that each stratum reads, which part 1 explains.

gi = [0.1, 0.3, 0.3, 0.2, 0.1]
N = 20_000.0
model = (
    recurrence = Recurrence(gi; modifiers = (Depletion(N),)),
    history = fill(5.0, 1, length(gi)),
    gain = (θ, rows, ε) -> Derived(
        *, Gather(PerStratum(θ.R), rows), PerStratum(exp.(θ.σ .* ε))
    ),
    logobs = (θ, rows, I, c) -> logpdf.(Poisson.(θ.ρ[rows] .* I), c),
)
nothing #hide

# We simulate ``T = 60`` days with ``R = 1.8``, ``\rho = 0.3`` and ``\sigma = 0.25``.
# The noise is drawn first and the recurrence is then deterministic given the noise.

T = 60
truth = (R = [1.8], ρ = [0.3], σ = 0.25)
rng = Xoshiro(1)
ε = randn(rng, 1, T)
infections = vec(
    model.recurrence(
        only(truth.R) .* exp.(truth.σ .* ε); history = model.history
    )
)
cases = rand.(rng, Poisson.(only(truth.ρ) .* infections))

days = DataFrame(day = 1:T, infections = infections, cases = cases)
@chain days begin
    data(_) * (
        mapping(:day, :infections) * visual(Lines, linewidth = 2) +
            mapping(:day, :cases) * visual(Scatter, color = :black)
    )
    draw(_; axis = (xlabel = "Day", ylabel = "Daily count"), figure = small)
end

# The line shows the simulated infections and the points the simulated cases.

# ## Part 1: bootstrap particle filter
#
# ### Algorithm
#
# The bootstrap particle filter approximates the distribution of ``x_t`` given ``C_{1:t}`` by ``P`` particles ``x^{(p)}_t`` [Gordon1993](@cite).
# On each day it applies three operations:
#
# ```math
# \begin{aligned}
# \tilde x^{(p)}_t &\sim f\big(\cdot \mid x^{(p)}_{t-1}, \theta\big), \\
# w^{(p)}_t &= \operatorname{Poisson}\big(C_t \mid \rho \, \tilde I^{(p)}_t\big), \\
# a_p &\sim \operatorname{Categorical}\big(w_t / \textstyle\sum_q w^{(q)}_t\big),
# \qquad x^{(p)}_t = \tilde x^{(a_p)}_t,
# \end{aligned}
# ```
#
# where ``f`` is the transition density of the model, ``w^{(p)}_t`` the weight of particle ``p`` and ``a_p`` the index of the particle that replaces it.
# The third operation is multinomial resampling.
# The mean weight estimates ``p(C_t \mid C_{1:t-1}, \theta)``, so the likelihood estimate is
#
# ```math
# \hat p(C_{1:T} \mid \theta) = \prod_{t=1}^{T} \frac{1}{P} \sum_{p=1}^{P} w^{(p)}_t .
# ```
#
# This estimate is unbiased [Andrieu2010](@cite).
#
# ### Implementation
#
# The particles are the [strata](@ref explanation-step) of the recurrence, so one call advances all of them.
# The filter runs ``M`` parameter values at once, each with ``P`` particles, as ``M P`` strata.
# Stratum ``(m - 1) P + p`` is particle ``p`` of parameter value ``m``, and `rows[(m - 1) P + p] = m`.
# [`Gather(PerStratum(θ.R), rows)`](@ref ComposableRecurrences.Gather) reads ``R_m`` for each stratum from the ``M`` stored values.
#
# Each operation of the algorithm is one function.
# `initial` returns the [`State`](@ref ComposableRecurrences.State) before day 1: a call with `stop = 0` runs no step.
# `propagate` is deterministic given the noise: it resumes the recurrence from the state for one day, at absolute time ``t`` ([`Resume`](@ref ComposableRecurrences.Resume)).
# `weigh` returns the log weights as a ``P \times M`` matrix.
# `multinomial` draws the ancestors within each column and returns them as strata.

nvalues(θ) = length(θ.R)
strata_rows(θ, P) = repeat(1:nvalues(θ); inner = P)

function initial(model, n)
    history = repeat(model.history, n)
    return model.recurrence(; history, stop = 0, record = Resume()).state
end

function propagate(model, θ, rows, state, t, ε)
    gain = model.gain(θ, rows, ε)
    return model.recurrence(gain; state, stop = t, record = Resume())
end

function weigh(model, θ, rows, I, c, P)
    return reshape(model.logobs(θ, rows, vec(I), c), P, :)
end

function multinomial(rng, logw)
    P, M = size(logw)
    ancestors = similar(logw, Int)
    for m in 1:M
        w = softmax(view(logw, :, m))
        ancestors[:, m] = rand(rng, Categorical(w), P) .+ (m - 1) * P
    end
    return vec(ancestors)
end
nothing #hide

# `filter_step` composes them for one day.
# It draws the noise, propagates, weighs and resamples, and returns the resampled state, the resampled infections and each parameter value's log mean weight.
# [`select(state, ancestors)`](@ref ComposableRecurrences.select) returns the state whose stratum ``i`` is stratum `ancestors[i]`: the last ``L`` infections and the susceptible pool of each ancestor.
# `particle_filter` iterates `filter_step` over the data.

function filter_step(rng, model, θ, state, t, c; P, resample = multinomial)
    rows = strata_rows(θ, P)
    ε = randn(rng, length(rows))
    I, state = propagate(model, θ, rows, state, t, ε)
    logw = weigh(model, θ, rows, I, c, P)
    ancestors = resample(rng, logw)
    loglik = vec(logsumexp(logw; dims = 1)) .- log(P)
    return (; state = select(state, ancestors), I = I[ancestors], loglik)
end

function particle_filter(rng, model, θ, data; P, kwargs...)
    state = initial(model, nvalues(θ) * P)
    loglik = zeros(nvalues(θ))
    filtered = zeros(nvalues(θ) * P, length(data))
    for (t, c) in enumerate(data)
        step = filter_step(rng, model, θ, state, t, c; P, kwargs...)
        state = step.state
        loglik .+= step.loglik
        filtered[:, t] = step.I
    end
    return (; loglik, state, filtered)
end
nothing #hide

# ### Filtered infections
#
# We run the filter at the simulating parameters with ``P = 1000``.

fit = particle_filter(Xoshiro(2), model, truth, cases; P = 1000)

band = DataFrame(
    day = 1:T, mean = vec(mean(fit.filtered; dims = 1)),
    lower = [quantile(x, 0.05) for x in eachcol(fit.filtered)],
    upper = [quantile(x, 0.95) for x in eachcol(fit.filtered)]
)
@chain band begin
    data(_) * (
        mapping(:day, :lower, :upper) * visual(Band, alpha = 0.3) +
            mapping(:day, :mean) * visual(Lines, linewidth = 2)
    ) + data(days) * mapping(:day, :infections) *
        visual(Lines, color = :black, linestyle = :dash)
    draw(_; axis = (xlabel = "Day", ylabel = "Infections"), figure = small)
end

# The solid line is the filtering mean, the band the 5% to 95% filtering interval and the dashed line the simulated infections.
# The proportion of days on which the interval contains the simulated infections is

coverage = mean(band.lower .<= infections .<= band.upper)
@assert coverage > 0.6 #hide
round(coverage; digits = 2)

# ### Likelihood estimate
#
# The estimate ``\log \hat p(C_{1:T} \mid \theta)`` varies between runs of the filter.
# Twenty replicates at the simulating parameters are one call with ``M = 20`` identical parameter values.
# Their mean and standard deviation are

replicates = (R = fill(1.8, 20), ρ = fill(0.3, 20), σ = truth.σ)
repeated = particle_filter(Xoshiro(3), model, replicates, cases; P = 1000)
round.((mean(repeated.loglik), std(repeated.loglik)); digits = 2)

# A profile over ``R`` at the simulating ``\rho`` and ``\sigma`` is also one call.

Rs = collect(1.4:0.1:2.2)
grid = (R = Rs, ρ = fill(0.3, length(Rs)), σ = truth.σ)
profile = particle_filter(Xoshiro(4), model, grid, cases; P = 1000)

@chain DataFrame(R = Rs, loglik = profile.loglik) begin
    data(_) * mapping(:R, :loglik) * (visual(Lines) + visual(Scatter)) +
        mapping([only(truth.R)]) * visual(VLines, linestyle = :dash)
    draw(
        _; axis = (xlabel = "R", ylabel = "Log likelihood estimate"),
        figure = small
    )
end

# The dashed line marks the simulating value of ``R``.

@assert abs(Rs[argmax(profile.loglik)] - only(truth.R)) <= 0.2 #hide

# ## Part 2: SMC²
#
# ### Algorithm
#
# SMC² targets the posterior ``p(\theta \mid C_{1:t})`` sequentially in ``t`` [Chopin2013](@cite).
# It holds ``M`` parameter particles ``\theta_m`` drawn from the prior ``\pi``, each with its own particle filter of ``P`` state particles.
# After day ``t`` the weight of ``\theta_m`` is multiplied by its filter's mean weight:
#
# ```math
# W_{m,t} = W_{m,t-1} \, \frac{1}{P} \sum_{p=1}^{P} w^{(m,p)}_t .
# ```
#
# When the effective sample size ``\big(\sum_m \bar W_{m,t}^2\big)^{-1}`` of the normalised weights ``\bar W`` falls below ``M / 2``, the parameter particles are resampled with their state particles and their weights are reset.
# Each is then moved by one particle marginal Metropolis–Hastings step [Andrieu2010](@cite).
# A proposal ``\theta'_m`` is drawn from a symmetric random walk, a new particle filter is run for it on ``C_{1:t}``, and it is accepted with probability
#
# ```math
# \min\Big(1,\ \frac{\hat p(C_{1:t} \mid \theta'_m) \, \pi(\theta'_m)}{\hat p(C_{1:t} \mid \theta_m) \, \pi(\theta_m)}\Big).
# ```
#
# An accepted proposal replaces ``\theta_m``, its state particles and its likelihood estimate.
# The product of the weighted mean incremental weights estimates the model evidence ``p(C_{1:T})``.
#
# ### Prior
#
# We estimate ``R`` and ``\rho`` and fix ``\sigma`` at its simulating value.
# The parameters are sampled on unconstrained scales, ``z = (\log R, \operatorname{logit} \rho)``, with priors ``\log R \sim \operatorname{Normal}(\log 1.5, 0.5)`` and ``\operatorname{logit} \rho \sim \operatorname{Normal}(0, 1)``.

marginals = (Normal(log(1.5), 0.5), Normal(0, 1))
prior = (
    draw = (rng, M) -> hcat((rand(rng, d, M) for d in marginals)...),
    logpdf = z -> sum(logpdf.(d, z[:, i]) for (i, d) in enumerate(marginals)),
    parameters = z -> (R = exp.(z[:, 1]), ρ = logistic.(z[:, 2]), σ = 0.25),
)
nothing #hide

# ### Implementation
#
# The state particles of all parameter particles are one set of ``M P`` strata, so the daily update is `filter_step` from part 1.
# Parameter particle ``m`` owns strata ``(m - 1) P + 1`` to ``m P``.
# `resample_parameters` draws the ancestors ``b`` of the parameter particles, and `select(state, b; each = P)` selects their blocks of strata.
# `rejuvenate` runs `particle_filter` from part 1 for all ``M`` proposals in one call.
# `vcat` joins the current and the proposed states along the strata, and one `select` takes each block from the accepted one.

function resample_parameters(rng, particles, W, P)
    (; z, loglik, state) = particles
    b = rand(rng, Categorical(W), length(W))
    state = select(state, b; each = P)
    return (; z = z[b, :], loglik = loglik[b], state)
end

function rejuvenate(rng, model, prior, particles, data, scale; P)
    (; z, loglik, state) = particles
    M = size(z, 1)
    z′ = z .+ scale' .* randn(rng, size(z))
    proposed = particle_filter(rng, model, prior.parameters(z′), data; P)
    ratio = proposed.loglik .- loglik .+ prior.logpdf(z′) .- prior.logpdf(z)
    accept = log.(rand(rng, M)) .< ratio
    blocks = ifelse.(accept, (M + 1):(2M), 1:M)
    return (;
        z = ifelse.(accept, z′, z),
        loglik = ifelse.(accept, proposed.loglik, loglik),
        state = select(vcat(state, proposed.state), blocks; each = P),
    )
end

## The weighted standard deviation of each column of `z`.
function weighted_std(z, W)
    centre = sum(W .* z; dims = 1)
    return sqrt.(vec(sum(W .* (z .- centre) .^ 2; dims = 1)))
end

function smc2(rng, model, prior, data; M, P, step_size = 0.5)
    z = prior.draw(rng, M)
    particles = (; z, loglik = zeros(M), state = initial(model, M * P))
    logW, evidence, moved = zeros(M), 0.0, Int[]
    for (t, c) in enumerate(data)
        θ = prior.parameters(particles.z)
        step = filter_step(rng, model, θ, particles.state, t, c; P)
        evidence += logsumexp(logW .+ step.loglik) - logsumexp(logW)
        logW .+= step.loglik
        loglik = particles.loglik .+ step.loglik
        particles = (; particles.z, loglik, step.state)
        W = softmax(logW)
        1 / sum(abs2, W) < M / 2 || continue
        scale = step_size .* weighted_std(particles.z, W)
        particles = resample_parameters(rng, particles, W, P)
        particles = rejuvenate(
            rng, model, prior, particles, data[1:t], scale; P
        )
        logW .= 0
        push!(moved, t)
    end
    θ = prior.parameters(particles.z)
    return (; θ, W = softmax(logW), evidence, moved)
end
nothing #hide

# ### Posterior
#
# We run SMC² with ``M = 200`` and ``P = 200``, which is ``40\,000`` strata.

posterior = smc2(Xoshiro(5), model, prior, cases; M = 200, P = 200)
posterior.moved

# The parameter particles were resampled and moved on these days.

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
        axis = (xlabel = "R", ylabel = "ρ"),
        legend = (show = false,), figure = small
    )
end

# Each point is a parameter particle with area proportional to its weight, and the cross marks the simulating values.
# The posterior mean and the 5% and 95% posterior quantiles of each parameter, from the weighted particles, are

function summarise(x, W; rng = Xoshiro(6), n = 10_000)
    sample = x[rand(rng, Categorical(W), n)]
    return round.((sum(W .* x), quantile(sample, (0.05, 0.95))...); digits = 2)
end
estimates = (
    R = summarise(posterior.θ.R, posterior.W),
    ρ = summarise(posterior.θ.ρ, posterior.W),
)
estimates

# The 90% interval for ``R`` does not contain the simulating value, 1.8.
#
# ### Check against a grid
#
# A grid over ``(R, \rho)`` gives a reference for the same posterior.
# The likelihood estimate at each grid point is averaged over ``K`` runs of the part 1 filter and multiplied by the prior density:
#
# ```math
# p(R, \rho \mid C_{1:T}) \propto
# \Big(\frac{1}{K} \sum_{k=1}^{K} \hat p_k(C_{1:T} \mid R, \rho)\Big)
# \frac{\pi\big(z(R, \rho)\big)}{R \, \rho \, (1 - \rho)},
# ```
#
# where ``\hat p_k`` is the estimate from run ``k`` and the denominator is the Jacobian of ``z = (\log R, \operatorname{logit} \rho)``.
# Each run evaluates every grid point in one call.

function grid_posterior(rng, model, prior, data; Rs, ρs, K, P)
    θ = (
        R = repeat(collect(Rs); inner = length(ρs)),
        ρ = repeat(collect(ρs); outer = length(Rs)), σ = 0.25,
    )
    runs = [particle_filter(rng, model, θ, data; P).loglik for _ in 1:K]
    loglik = vec(logsumexp(reduce(hcat, runs); dims = 2)) .- log(K)
    z = hcat(log.(θ.R), log.(θ.ρ ./ (1 .- θ.ρ)))
    jacobian = log.(θ.R) .+ log.(θ.ρ .* (1 .- θ.ρ))
    return (; θ, W = softmax(loglik .+ prior.logpdf(z) .- jacobian))
end

gridded = grid_posterior(
    Xoshiro(7), model, prior, cases;
    Rs = range(1.3, 2.4; length = 34), ρs = range(0.24, 0.4; length = 25),
    K = 4, P = 300
)
reference = (
    R = summarise(gridded.θ.R, gridded.W),
    ρ = summarise(gridded.θ.ρ, gridded.W),
)
@assert abs(estimates.R[1] - reference.R[1]) < 0.1 #hide
@assert abs(estimates.ρ[1] - reference.ρ[1]) < 0.02 #hide
reference

# The grid posterior agrees with the SMC² posterior, and its 90% interval for ``R`` also lies below 1.8.
# The interval is a property of this data set and not of the sampler.

# The estimate of the log evidence ``\log p(C_{1:T})`` is

round(posterior.evidence; digits = 2)

# ## Limitations
#
# - The bootstrap proposal ignores the next observation, so the weights degenerate when observations are informative relative to the transition noise [Gordon1993](@cite).
# - One rejuvenation step per resampling leaves duplicated parameter particles when the acceptance rate is low, and ``P`` is fixed here where SMC² as published increases it when acceptance falls [Chopin2013](@cite).
# - The SMC² intervals are narrower than the grid's.
#   Over 40 simulated data sets, the 90% interval for ``R`` contained the simulating value in 32 with SMC² as configured here and in 37 with the grid.
# - Multinomial resampling takes ancestor indices that are not differentiable, so this filter gives no gradient of the likelihood estimate with respect to ``\theta``.
#
# ## Related approaches
#
# - A model without noise inside its steps has a deterministic likelihood, which is differentiable on each of the [AD backends](@ref adjoint-backends).
# - [ComposableTuringIDModels.jl](https://composableturingidmodels.epiaware.org) defines Bayesian infectious disease models with priors and observation models on these operators.
# - [Wren.jl](https://github.com/JuliaBayes/Wren.jl) is a probabilistic programming package in the JuliaBayes organisation.
#
# ## References
#
# ```@bibliography
# Pages = ["particle-filter.md"]
# Canonical = false
# ```
