# Particle filtering of a renewal model with LowLevelParticleFilters.jl

## Introduction

This page is for readers who want to fit a stochastic renewal model to daily case counts with a particle filter. It estimates the latent infections and two parameters of the model. The filtering and the sampling are done by [LowLevelParticleFilters.jl](https://github.com/baggepinnen/LowLevelParticleFilters.jl), and a [`Recurrence`](/lib/public#ComposableRecurrences.Recurrence) supplies the one-step dynamics of each particle. The first part runs a bootstrap particle filter [[13](/reference/references#Gordon1993)] for fixed parameters. The second part samples the posterior distribution of the parameters by particle marginal Metropolis–Hastings [[14](/reference/references#Andrieu2010)]. The third part runs the same filter with the particles as [strata](/explanation/operators#explanation-step) of one recurrence, which is faster and also runs on a device array.

A particle filter is one choice among many. The operators are ordinary differentiable Julia functions, so any fitting approach works with them, from conjugate updates to optimisation and MCMC with [Turing.jl](https://turinglang.org) or a similar package. For Bayesian fitting we recommend [Wren.jl](https://juliabayes.org/Wren.jl/).

It assumes you have read [Three towns, step by step](/tutorials/getting-started/three-towns#tutorial-three-towns) and [Forecasting](/tutorials/forecasting-and-fitting/forecasting#tutorial-forecasting), which introduces a [`State`](/lib/public#ComposableRecurrences.State).

## Packages used

```julia
using ComposableRecurrences
using ComposableRecurrences: Depletion, Resume, State, advance!, select
using LowLevelParticleFilters
using StaticArrays: SVector
using Distributions: Dirac, Normal, Poisson, product_distribution
using LogExpFunctions: logistic, logsumexp
using SpecialFunctions: loggamma
using Adapt: adapt
using JLArrays: JLArray
using Random, Statistics
using CairoMakie, AlgebraOfGraphics, DataFramesMeta

CairoMakie.activate!(type = "png", px_per_unit = 2)
small = (size = (600, 280),)
```

```
┌ Warning: Runtime invalidation was disabled, but the CPU info is out-of-date.
│ Will continue with incorrect CPU name (from build time).
└ @ HostCPUFeatures ~/.julia/packages/HostCPUFeatures/ZTXz4/src/cpu_info.jl:71
┌ Warning: Runtime invalidation was disabled, but the CPU info is out-of-date.
│ Will continue with incorrect CPU feature flag: +avx512ifma.
└ @ HostCPUFeatures ~/.julia/packages/HostCPUFeatures/ZTXz4/src/cpu_info.jl:56
┌ Warning: Runtime invalidation was disabled, but the CPU info is out-of-date.
│ Will continue with incorrect CPU feature flag: +avx512vpopcntdq.
└ @ HostCPUFeatures ~/.julia/packages/HostCPUFeatures/ZTXz4/src/cpu_info.jl:56
┌ Warning: Runtime invalidation was disabled, but the CPU info is out-of-date.
│ Will continue with incorrect CPU feature flag: +avx512vp2intersect.
└ @ HostCPUFeatures ~/.julia/packages/HostCPUFeatures/ZTXz4/src/cpu_info.jl:56
┌ Warning: Runtime invalidation was disabled, but the CPU info is out-of-date.
│ Will continue with incorrect CPU feature flag: +avx512cd.
└ @ HostCPUFeatures ~/.julia/packages/HostCPUFeatures/ZTXz4/src/cpu_info.jl:56
┌ Warning: Runtime invalidation was disabled, but the CPU info is out-of-date.
│ Will continue with incorrect CPU feature flag: +evex512.
└ @ HostCPUFeatures ~/.julia/packages/HostCPUFeatures/ZTXz4/src/cpu_info.jl:56
┌ Warning: Runtime invalidation was disabled, but the CPU info is out-of-date.
│ Will continue with incorrect CPU feature flag: +avxvnni.
└ @ HostCPUFeatures ~/.julia/packages/HostCPUFeatures/ZTXz4/src/cpu_info.jl:56
┌ Warning: Runtime invalidation was disabled, but the CPU info is out-of-date.
│ Will continue with incorrect CPU feature flag: +avx512vl.
└ @ HostCPUFeatures ~/.julia/packages/HostCPUFeatures/ZTXz4/src/cpu_info.jl:56
┌ Warning: Runtime invalidation was disabled, but the CPU info is out-of-date.
│ Will continue with incorrect CPU feature flag: +gfni.
└ @ HostCPUFeatures ~/.julia/packages/HostCPUFeatures/ZTXz4/src/cpu_info.jl:56
┌ Warning: Runtime invalidation was disabled, but the CPU info is out-of-date.
│ Will continue with incorrect CPU feature flag: +avx512f.
└ @ HostCPUFeatures ~/.julia/packages/HostCPUFeatures/ZTXz4/src/cpu_info.jl:56
┌ Warning: Runtime invalidation was disabled, but the CPU info is out-of-date.
│ Will continue with incorrect CPU feature flag: +avx512bf16.
└ @ HostCPUFeatures ~/.julia/packages/HostCPUFeatures/ZTXz4/src/cpu_info.jl:56
┌ Warning: Runtime invalidation was disabled, but the CPU info is out-of-date.
│ Will continue with incorrect CPU feature flag: +avx512vnni.
└ @ HostCPUFeatures ~/.julia/packages/HostCPUFeatures/ZTXz4/src/cpu_info.jl:56
┌ Warning: Runtime invalidation was disabled, but the CPU info is out-of-date.
│ Will continue with incorrect CPU feature flag: +avx512bw.
└ @ HostCPUFeatures ~/.julia/packages/HostCPUFeatures/ZTXz4/src/cpu_info.jl:56
┌ Warning: Runtime invalidation was disabled, but the CPU info is out-of-date.
│ Will continue with incorrect CPU feature flag: +avx512bitalg.
└ @ HostCPUFeatures ~/.julia/packages/HostCPUFeatures/ZTXz4/src/cpu_info.jl:56
┌ Warning: Runtime invalidation was disabled, but the CPU info is out-of-date.
│ Will continue with incorrect CPU feature flag: +avx512vbmi2.
└ @ HostCPUFeatures ~/.julia/packages/HostCPUFeatures/ZTXz4/src/cpu_info.jl:56
┌ Warning: Runtime invalidation was disabled, but the CPU info is out-of-date.
│ Will continue with incorrect CPU feature flag: +avx512vbmi.
└ @ HostCPUFeatures ~/.julia/packages/HostCPUFeatures/ZTXz4/src/cpu_info.jl:56
┌ Warning: Runtime invalidation was disabled, but the CPU info is out-of-date.
│ Will continue with incorrect CPU feature flag: +avx512dq.
└ @ HostCPUFeatures ~/.julia/packages/HostCPUFeatures/ZTXz4/src/cpu_info.jl:56

```

## Model

Infections follow a renewal equation [[1](/reference/references#Fraser2007)] with multiplicative noise in transmission and depletion of a finite population of size $N$:

$$\begin{aligned}
\epsilon_t &\sim \operatorname{Normal}(0, 1), \\
\lambda_t &= R \, e^{\sigma \epsilon_t} \sum_{l=1}^{L} g_l \, I_{t-l}, \\
I_t &= S_{t-1} \big(1 - e^{-\lambda_t / N}\big), \\
S_t &= S_{t-1} - I_t, \\
C_t &\sim \operatorname{Poisson}(\rho \, I_t),
\end{aligned}$$

where $I_t$ is the number of infections on day $t$, $S_t$ the number of susceptible people and $C_t$ the number of reported cases. $g_l$ is the probability that the generation interval is $l$ days. $R$ is the basic reproduction number, $\sigma$ the standard deviation of the log transmission noise and $\rho$ the reporting probability. The latent state on day $t$ is $x_t = (I_{t-L+1}, \dots, I_t, S_t)$, and the parameters are $\theta = (R, \rho, \sigma)$.

The model is three objects, one for each of its parts. `renewal` is the second to fourth lines given the gain $R \, e^{\sigma \epsilon_t}$. It is a [`Recurrence`](/lib/public#ComposableRecurrences.Recurrence) with a [`Depletion`](/lib/public#ComposableRecurrences.Depletion) modifier. `transmission` returns the gain from the parameters and a noise draw. It draws nothing itself. `count_logpdf` is the log density of the last line.

```julia
generation_interval = [0.1, 0.3, 0.3, 0.2, 0.1]
population = 20_000.0
renewal = Recurrence(generation_interval; modifiers = (Depletion(population),))

transmission(θ, ε) = θ.R * exp(θ.σ * ε)
count_logpdf(c, I, θ) = c * log(θ.ρ * I) - θ.ρ * I - loggamma(c + 1)
```

We simulate $T = 60$ days with $R = 1.8$, $\rho = 0.3$ and $\sigma = 0.25$. The run starts from 5 infections on each of the $L$ days before day 1.

```julia
T = 60
truth = (R = 1.8, ρ = 0.3, σ = 0.25)
seed = fill(5.0, length(generation_interval))
Random.seed!(1)
infections = renewal(transmission.(Ref(truth), randn(T)); history = seed)
cases = rand.(Poisson.(truth.ρ .* infections))

days = DataFrame(day = 1:T, infections = infections, cases = cases)
@chain days begin
    data(_) * (
        mapping(:day, :infections) * visual(Lines, linewidth = 2) +
            mapping(:day, :cases) * visual(Scatter, color = :black)
    )
    draw(_; axis = (xlabel = "Day", ylabel = "Daily count"), figure = small)
end
```

The line shows the simulated infections and the points the simulated cases.

## The model as a state-space model

LowLevelParticleFilters.jl holds each particle as a static vector and asks the model for three functions: the transition of one particle, the expected observation and the log density of an observation. Its `AdvancedParticleFilter` takes a transition that draws its own noise, which this model needs because the noise is not additive.

A [`State`](/lib/public#ComposableRecurrences.State) holds what the next step of a recurrence reads, and `vec` returns it as one vector: the last $L$ infections, oldest first, then the susceptible pool. That vector is $x_t$. `before` is the state before day 1, which a call with `stop = 0` returns without running a step.

```julia
before = renewal(; history = seed, stop = 0, record = Resume()).state
vec(before)
```

```
6-element Vector{Float64}:
     5.0
     5.0
     5.0
     5.0
     5.0
 20000.0
```

The transition rebuilds the state from the particle with [`State(before, x)`](/lib/public#ComposableRecurrences.State), runs one step with [`advance!`](/lib/public#ComposableRecurrences.advance!) and returns the new state as a vector. `randn_noise(noise)` is the filter's standard normal draw, and zero when the filter asks for the transition without noise. Time is absolute in every call of a recurrence and the particle holds none. Nothing in this model varies with time, so each particle steps from `before.t`; a model with a time-varying part passes the day as `State(before, x; t)`.

```julia
function renewal_dynamics(renewal, before)
    return function (x, u, θ, t, noise = false)
        gain = transmission(θ, randn_noise(noise))
        state = advance!(renewal, State(before, x), gain).state
        return oftype(x, vec(state))
    end
end
latest_infections(x) = x[end - 1]
expected_cases(x, u, θ, t, noise = false) = SVector(θ.ρ * latest_infections(x))
likelihood(x, u, c, θ, t) = count_logpdf(c, latest_infections(x), θ)
```

The state before day 1 is known, so the initial distribution is a point mass at `vec(before)`. `particle_filter` builds the filter for a parameter value.

```julia
dynamics = renewal_dynamics(renewal, before)
initial = product_distribution(Dirac.(vec(before)))
function particle_filter(θ; particles = 1000)
    return AdvancedParticleFilter(
        particles, dynamics, expected_cases, likelihood, nothing, initial; p = θ
    )
end
```

## Part 1: bootstrap particle filter

The filter keeps a weighted set of particles, each a guess of $x_t$, and reweights them by how well they predict each day's count.

>
> The filter approximates the distribution of $x_t$ given $C_{1:t}$ by $P$ particles $x^{(p)}_t$ with weights $w^{(p)}_t$ [[13](/reference/references#Gordon1993)]. On each day it draws $x^{(p)}_t$ from the transition density given $x^{(p)}_{t-1}$ and multiplies each weight by the observation density:
>
> $$w^{(p)}_t = w^{(p)}_{t-1} \operatorname{Poisson}\big(C_t \mid \rho \, I^{(p)}_t\big).$$
>
> The effective sample size is $\big(\sum_p (\bar w^{(p)}_t)^2\big)^{-1}$, where $\bar w$ are the normalised weights. When it falls below $P / 2$, the particles are resampled in proportion to their weights and the weights are reset to $1 / P$ [[15](/reference/references#Liu1998)]. These are the defaults of `AdvancedParticleFilter`, which uses systematic resampling [[16](/reference/references#Carpenter1999)]. The product over days of the weighted mean of the observation densities is an unbiased estimate of the likelihood $p(C_{1:T} \mid \theta)$ [[14](/reference/references#Andrieu2010)].
>

### Filtered infections

The filter updates with an observation and then predicts, so the data start with a missing value for the state before day 1. The model has no input, which the filter still takes as a vector. We run it at the simulating parameters with $P = 1000$.

```julia
observed = [missing; cases]
inputs = zeros(T + 1)
Random.seed!(2)
fit = forward_trajectory(particle_filter(truth), inputs, observed)

central = latest_infections.(weighted_mean(fit.x, fit.we))
lower = latest_infections.(weighted_quantile(fit, 0.05))
upper = latest_infections.(weighted_quantile(fit, 0.95))
band = DataFrame(
    day = 1:T, mean = central[2:end], lower = lower[2:end],
    upper = upper[2:end]
)
@chain band begin
    data(_) * (
        mapping(:day, :lower, :upper) * visual(Band, alpha = 0.3) +
            mapping(:day, :mean) * visual(Lines, linewidth = 2)
    ) + data(days) * mapping(:day, :infections) *
        visual(Lines, color = :black, linestyle = :dash)
    draw(_; axis = (xlabel = "Day", ylabel = "Infections"), figure = small)
end
```

The solid line is the filtering mean, the band the 5% to 95% filtering interval and the dashed line the simulated infections. The proportion of days on which the interval contains the simulated infections is

```julia
coverage = mean(band.lower .<= infections .<= band.upper)
round(coverage; digits = 2)
```

```
0.88
```

### Likelihood estimate

The estimate $\log \hat p(C_{1:T} \mid \theta)$ varies between runs of the filter. The mean and standard deviation of 50 runs at the simulating parameters are

```julia
replicates(f, n) = [f() for _ in 1:n]
summary(x) = round.((mean(x), std(x)); digits = 2)

filter_at_truth = particle_filter(truth)
by_particle = replicates(50) do
    loglik(filter_at_truth, inputs, observed)
end
summary(by_particle)
```

```
(-226.99, 0.37)
```

## Part 2: particle marginal Metropolis–Hastings

Particle marginal Metropolis–Hastings is a Metropolis–Hastings sampler of $\theta$ in which the likelihood is replaced by the estimate of a particle filter [[14](/reference/references#Andrieu2010)]. It samples the parameters that part 1 held fixed.

>
> From the current value $\theta$ with estimate $\hat p(C_{1:T} \mid \theta)$, a proposal $\theta'$ is drawn from a symmetric random walk. A new filter is run for it, and it is accepted with probability
>
> $$\min\Big(1,\ \frac{\hat p(C_{1:T} \mid \theta') \, \pi(\theta')}{\hat p(C_{1:T} \mid \theta) \, \pi(\theta)}\Big),$$
>
> where $\pi$ is the prior density. The estimate of an accepted proposal is kept with it. Because the estimate is unbiased, the chain targets the posterior distribution $p(\theta \mid C_{1:T})$ for any number of particles.
>

### Prior

We estimate $R$ and $\rho$ and fix $\sigma$ at its simulating value. The parameters are sampled on unconstrained scales, $z = (\log R, \operatorname{logit} \rho)$, with priors $\log R \sim \operatorname{Normal}(\log 1.5, 0.5)$ and $\operatorname{logit} \rho \sim \operatorname{Normal}(0, 1)$.

```julia
priors = [Normal(log(1.5), 0.5), Normal(0, 1)]
parameters(z) = (R = exp(z[1]), ρ = logistic(z[2]), σ = truth.σ)
```

### Posterior

`log_likelihood_fun` returns the function $z \mapsto \log \hat p(C_{1:T} \mid z) + \log \pi(z)$ from a function that builds the filter for $z$, and `metropolis` runs the sampler on it. We use $P = 200$ particles, 4000 iterations and a random walk with standard deviations 0.05 and 0.08, and discard the first 1000 iterations.

```julia
log_target = log_likelihood_fun(
    z -> particle_filter(parameters(z); particles = 200), priors, inputs,
    observed
)
proposal(z) = z .+ [0.05, 0.08] .* randn(2)
Random.seed!(3)
chain, _ = metropolis(log_target, 4000, [log(1.5), 0.0], proposal)
kept = chain[1001:end]
acceptance = mean(kept[i] != kept[i - 1] for i in 2:length(kept))
round(acceptance; digits = 2)
```

```
0.3
```

The value above is the proportion of proposals accepted.

```julia
draws = DataFrame(R = exp.(first.(kept)), ρ = logistic.(last.(kept)))
@chain draws begin
    data(_) * mapping(:R, :ρ) *
        visual(Scatter, color = (:grey, 0.3), markersize = 4) +
        mapping([truth.R], [truth.ρ]) *
        visual(Scatter, color = :black, marker = :cross, markersize = 18)
    draw(_; axis = (xlabel = "R", ylabel = "ρ"), figure = small)
end
```

Each point is a draw from the chain, and the cross marks the simulating values. The posterior mean and the 5% and 95% posterior quantiles of each parameter are

```julia
function interval(x)
    return round.((mean(x), quantile(x, 0.05), quantile(x, 0.95)); digits = 2)
end
estimates = (R = interval(draws.R), ρ = interval(draws.ρ))
```

```
(R = (1.64, 1.52, 1.77), ρ = (0.31, 0.29, 0.34))
```

For this data set the interval of $\rho$ contains its simulating value, 0.3, and the interval of $R$ lies below its simulating value, 1.8. A 90% interval misses the simulating value for one data set in ten.

## Part 3: particles as strata

### Implementation

The filter above calls the recurrence once for each particle on each day. A recurrence steps any number of independent strata in one call, so the $P$ particles can be its strata. One call of `advance!` then advances every particle by a day, with the noise as a gain for each stratum, [`PerStratum`](/lib/public#ComposableRecurrences.PerStratum). [`select(state, ancestors)`](/lib/public#ComposableRecurrences.select) returns the state whose stratum $i$ is stratum `ancestors[i]`, which is the resampling step.

`batched_filter` is the bootstrap filter of part 1 with resampling on every day, and returns the log likelihood estimate. It uses the same `transmission` and `count_logpdf`, and takes the noise draw and the resampler as arguments. The weights stay where the particles are, so on a device only two numbers a day return to the host. These are the largest log weight and the sum of the weights.

The resampler is systematic resampling [[17](/reference/references#Kitagawa1996)]. One uniform draw $u$ places the points $(u + i - 1) / P$ for $i = 1, \ldots, P$. Particle $i$ then takes the first ancestor whose cumulative weight reaches its point. Each point is found by a binary search, written so that it runs inside a kernel on a device.

```julia
function first_reaching(cumulative, point)
    lo, hi = 1, length(cumulative)
    while lo < hi
        mid = (lo + hi) >>> 1
        @inbounds cumulative[mid] < point ? (lo = mid + 1) : (hi = mid)
    end
    return lo
end

function systematic(w, u = rand())
    cumulative = cumsum(w)
    points = similar(w)
    points .= (u .+ (0:(length(w) - 1))) ./ length(w) .* sum(w)
    return map(point -> first_reaching(cumulative, point), points)
end

function batched_filter(
        renewal, θ, cases, history; noise! = randn!, resample = systematic
    )
    state = renewal(; history, stop = 0, record = Resume()).state
    P = size(history, 1)
    ε = similar(history, P)
    loglik = 0.0
    for c in cases
        gain = PerStratum(transmission.(Ref(θ), noise!(ε)))
        (; y, state) = advance!(renewal, state, gain)
        logw = count_logpdf.(c, vec(y), Ref(θ))
        m = maximum(logw)
        w = exp.(logw .- m)
        loglik += m + log(sum(w) / P)
        state = select(state, resample(w))
    end
    return loglik
end
```

### Agreement with part 1

The history has a row for each particle. The mean and standard deviation of 50 runs at the simulating parameters, with $P = 1000$, are

```julia
history = repeat(permutedims(seed), 1000)
by_stratum = replicates(50) do
    batched_filter(renewal, truth, cases, history)
end
summary(by_stratum)
```

```
(-227.07, 0.39)
```

Both filters estimate the same likelihood without bias, so the logarithms of the means of their estimates agree up to Monte Carlo error. Their difference and its standard error are

```julia
log_mean(x) = logsumexp(x) - log(length(x))
# The delta-method standard error of the log of a mean of estimates.
function log_mean_error(x)
    return std(exp.(x .- maximum(x))) /
        (mean(exp.(x .- maximum(x))) * sqrt(length(x)))
end
difference = log_mean(by_particle) - log_mean(by_stratum)
standard_error = hypot(log_mean_error(by_particle), log_mean_error(by_stratum))
round.((difference, standard_error); digits = 2)
```

```
(0.08, 0.08)
```

### Time for one pass

The time of one pass of each filter with $P = 1000$, in milliseconds, on the machine that built this page:

```julia
function milliseconds(f)
    f()
    return round(1000 * minimum(@elapsed(f()) for _ in 1:5); digits = 1)
end
(
    by_particle = milliseconds(() -> loglik(filter_at_truth, inputs, observed)),
    by_stratum = milliseconds(
        () -> batched_filter(renewal, truth, cases, history)
    ),
)
```

```
(by_particle = 12.0, by_stratum = 4.2)
```

### On a device array

`batched_filter` indexes no array outside a kernel, so it runs unchanged when the recurrence and the history are on a device. [JLArrays.jl](https://github.com/JuliaGPU/GPUArrays.jl) provides a reference device array that runs on the CPU. It has no cumulative sum on the device, so here the weights come to the host for the resampling. On a GPU they stay on the device.

```julia
on_device = batched_filter(
    adapt(JLArray, renewal), truth, cases, JLArray(history);
    resample = w -> systematic(Array(w))
)
round(on_device; digits = 2)
```

```
-227.2
```

The value is one more draw of the estimate above, from the device's random number generator.

## Running on a GPU

With CUDA.jl loaded with KernelAbstractions.jl, the [device extension](/tutorials/index#extensions-overview) runs the same filter on an NVIDIA GPU. The recurrence and the history move to the device with `adapt`, and [`convert_floats`](/lib/public#ComposableRecurrences.convert_floats) sets single precision. The step, the weights, the cumulative sum and the search for each particle's ancestor all run on the device.

```julia
using CUDA, KernelAbstractions, Functors
using ComposableRecurrences: convert_floats
P = 100_000
on_gpu = adapt(CuArray, convert_floats(Float32, renewal))
history_gpu = CuArray(Float32.(repeat(permutedims(seed), P)))
batched_filter(on_gpu, map(Float32, truth), cases, history_gpu)
```

On Apple silicon, Metal.jl gives the same filter on the Mac's GPU. Metal has no double precision, so `convert_floats` to `Float32` is required here, not just faster.

```julia
using Metal, KernelAbstractions, Functors
using ComposableRecurrences: convert_floats
P = 100_000
on_mac = adapt(MtlArray, convert_floats(Float32, renewal))
history_mac = MtlArray(Float32.(repeat(permutedims(seed), P)))
batched_filter(on_mac, map(Float32, truth), cases, history_mac)
```

This page is built without a GPU, so the blocks above do not run here. In the [GPU tests](https://github.com/EpiAware/ComposableRecurrences.jl/tree/main/test/cuda), `particle_filter.jl` checks the estimate against the host's and `particle_filter_timings.jl` times one pass. On an NVIDIA RTX 2070, in milliseconds:

| Particles | Host | GPU, resampling on the host | GPU `Float64` | GPU `Float32` |
| ---------:| ----:| ---------------------------:| -------------:| -------------:|
|     1,000 |  6.7 |                          20 |            23 |            23 |
|    10,000 |   87 |                          96 |          874* |            25 |
|   100,000 |  882 |                         483 |            46 |            37 |
| 1,000,000 |    – |                       4,330 |           951 |           747 |

Each time is one pass over 60 days, the best of five runs on the GPU and of two on the host, with the GPU shared with another job. That job most likely slowed the starred time, which is out of line with its neighbours.

Below about 10,000 particles the host is faster, since each day costs a few kernel launches whatever the number of particles. Above it the GPU is faster, and resampling on the device matters. Copying the weights to the host each day makes the GPU run up to ten times slower.

## References
1. C. Fraser. _Estimating individual and household reproduction numbers in an emerging epidemic_. [PLoS ONE **2**, e758](https://doi.org/10.1371/journal.pone.0000758) (2007).

2. N. J. Gordon, D. J. Salmond and A. F. Smith. _Novel approach to nonlinear/non-Gaussian Bayesian state estimation_. [IEE Proceedings F (Radar and Signal Processing) **140**, 107–113](https://doi.org/10.1049/ip-f-2.1993.0015) (1993).

3. C. Andrieu, A. Doucet and R. Holenstein. _Particle Markov chain Monte Carlo methods_. [Journal of the Royal Statistical Society: Series B (Statistical Methodology) **72**, 269–342](https://doi.org/10.1111/j.1467-9868.2009.00736.x) (2010).

4. J. S. Liu and R. Chen. _Sequential Monte Carlo methods for dynamic systems_. [Journal of the American Statistical Association **93**, 1032–1044](https://doi.org/10.1080/01621459.1998.10473765) (1998).

5. J. Carpenter, P. Clifford and P. Fearnhead. _Improved particle filter for nonlinear problems_. [IEE Proceedings - Radar, Sonar and Navigation **146**, 2–7](https://doi.org/10.1049/ip-rsn:19990255) (1999).

6. G. Kitagawa. _Monte Carlo filter and smoother for non-Gaussian nonlinear state space models_. [Journal of Computational and Graphical Statistics **5**, 1–25](https://doi.org/10.1080/10618600.1996.10474692) (1996).
