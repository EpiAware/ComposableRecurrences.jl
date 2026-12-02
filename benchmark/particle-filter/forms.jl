# The three forms of the fitting page on one model, for the comparison.
using ComposableRecurrences
using ComposableRecurrences: Depletion, Derived, Gather, Resume, select, advance!
const CR = ComposableRecurrences
using LowLevelParticleFilters, StaticArrays, Distributions, Random, Statistics
using LogExpFunctions: logistic, logsumexp, softmax
using SpecialFunctions: loggamma
const LLPF = LowLevelParticleFilters

# ---- model (as the #928 page) ------------------------------------------------
const gi = [0.1, 0.3, 0.3, 0.2, 0.1]
const L = length(gi)
const N = 20_000.0
const seed = fill(5.0, L)
const truth = (R = 1.8, ρ = 0.3, σ = 0.25)

function simulate(rng, T; θ = truth)
    r = Recurrence(gi; modifiers = (Depletion(N),))
    ε = randn(rng, T)
    infections = r(θ.R .* exp.(θ.σ .* ε); history = seed)
    cases = rand.(rng, Poisson.(θ.ρ .* infections))
    return (; infections, cases)
end

# shared small functions
gain(θ, ε) = θ.R * exp(θ.σ * ε)
logobs(I, c, θ) = c * log(θ.ρ * I) - θ.ρ * I - loggamma(c + 1)

# ---- (a) LLPF with a CR step -------------------------------------------------
const renewal = Recurrence(gi; modifiers = (Depletion(N),))
const like = renewal(; history = seed, stop = 0, record = Resume()).state
const NX = length(like)
function step_a(x, u, θ, t, noise = false)
    state = CR.State(like, x)
    out = advance!(renewal, state, gain(θ, randn_noise(noise)))
    return SVector{NX}(vec(out.state))
end
expected_a(x, u, θ, t, noise = false) = SVector(θ.ρ * x[L])
loglik_a(x, u, c, θ, t) = logobs(x[L], c, θ)
const x0 = product_distribution(Dirac.(vec(like)))
function filter_a(P, θ; kw...)
    return AdvancedParticleFilter(P, step_a, expected_a, loglik_a, nothing, x0; p = θ, kw...)
end
observed(cases) = (zeros(length(cases) + 1), [missing; cases])

# hand-written step for reference
function step_hand(x, u, θ, t, noise = false)
    v = gain(θ, randn_noise(noise)) * (gi[1] * x[5] + gi[2] * x[4] + gi[3] * x[3] + gi[4] * x[2] + gi[5] * x[1])
    s = x[6]
    I = s * (1 - exp(-v / N))
    return SVector(x[2], x[3], x[4], x[5], I, s - I)
end
filter_hand(P, θ; kw...) = AdvancedParticleFilter(P, step_hand, expected_a, loglik_a, nothing, x0; p = θ, kw...)

# ---- (b) batched: particles as strata ----------------------------------------
normal_noise(like) = randn!(similar(like))
function batched_filter(r, θ, cases, history; noise = normal_noise, step! = advance!)
    P = size(history, 1)
    state = r(; history, stop = 0, record = Resume()).state
    ε = similar(history, P)
    loglik = 0.0
    filtered = Matrix{Float64}(undef, P, length(cases))
    for (t, c) in enumerate(cases)
        (; y, state) = step!(r, state, PerStratum(gain.(Ref(θ), noise(ε))))
        logw = Array(logobs.(vec(y), c, Ref(θ)))
        loglik += logsumexp(logw) - log(P)
        a = LLPF.resample(LLPF.ResampleSystematic, softmax(logw))
        state = select(state, a)
        filtered[:, t] = Array(vec(y))[a]
    end
    return (; loglik, filtered)
end
resumed_step(r, state, gain) = r(gain; state, stop = state.t, record = Resume())

# ---- (c) the #928 page, verbatim -----------------------------------------------
const model928 = (
    recurrence = Recurrence(gi; modifiers = (Depletion(N),)),
    history = fill(5.0, 1, length(gi)),
    gain = (θ, rows, ε) -> Derived(
        *, Gather(PerStratum(θ.R), rows), PerStratum(exp.(θ.σ .* ε))
    ),
    logobs = (θ, rows, I, c) -> logpdf.(Poisson.(θ.ρ[rows] .* I), c),
)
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
const marginals = (Normal(log(1.5), 0.5), Normal(0, 1))
const prior928 = (
    draw = (rng, M) -> hcat((rand(rng, d, M) for d in marginals)...),
    logpdf = z -> sum(logpdf.(d, z[:, i]) for (i, d) in enumerate(marginals)),
    parameters = z -> (R = exp.(z[:, 1]), ρ = logistic.(z[:, 2]), σ = 0.25),
)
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
truth928(M = 1) = (R = fill(truth.R, M), ρ = fill(truth.ρ, M), σ = truth.σ)

# ---- parameter fits ------------------------------------------------------------
const priors = [marginals...]
params(z) = (R = exp(z[1]), ρ = logistic(z[2]), σ = truth.σ)
function pmmh_a(cases; P, n, step = [0.05, 0.08], z0 = [log(1.5), 0.0])
    u, y = observed(cases)
    ll = log_likelihood_fun(z -> filter_a(P, params(z)), priors, u, y)
    return metropolis(ll, n, z0, z -> z .+ step .* randn(2))
end
function pmmh_b(cases; P, n, step = [0.05, 0.08], z0 = [log(1.5), 0.0])
    history = repeat(permutedims(seed), P)
    ll = z -> sum(logpdf.(priors, z)) + batched_filter(renewal, params(z), cases, history).loglik
    return metropolis(ll, n, z0, z -> z .+ step .* randn(2))
end
