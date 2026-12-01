# Three Wren models, each written with ComposableRecurrences (CR) and with
# hand-written loops. Each pair has the same parameters and log density.
using Wren, Wren.Dists
using ComposableRecurrences
using ComposableRecurrences: Depletion, Primary
using LinearAlgebra: I
using Random: Xoshiro

# == Shared inputs ==

# Generation interval (lags 1 to 7) and reporting delay (lags 0 to 9).
const GI = let w = [exp(-(l - 4.0)^2 / 4) for l in 1:7]
    w ./ sum(w)
end
const DELAY = let w = [exp(-(l - 3.0)^2 / 6) for l in 0:9]
    w ./ sum(w)
end

# Negative binomial with mean `μ` and shape `φ`.
nb(μ, φ) = NegativeBinomial(φ, φ / (φ + μ))

# Draws counts from means, for simulated data.
function simulate_counts(rng, μ, φ)
    return [Float64(rand(rng, nb(m, φ))) for m in μ]
end

# == (a) Single-series renewal with a delay to reported cases ==

@wren function renewal_cr(y, gi, delay)
    T = length(y)
    σ ~ HalfNormal(0.0, 0.1)
    logR0 ~ Normal(0.0, 0.2)
    I0 ~ LogNormal(log(10.0), 0.5)
    φ ~ HalfNormal(0.0, 20.0)
    ε ~ MvNormalScale(zeros(T), I)
    R = exp.(logR0 .+ σ .* cumsum(ε))
    infections = Recurrence(gi)(R; history = fill(I0, length(gi)))
    μ = Convolution(delay)(infections; history = fill(I0, length(gi)))
    p = φ ./ (φ .+ μ)
    @batch for t in 1:T
        @observe y[t] ~ NegativeBinomial(φ, p[t])
    end
    return μ
end

# Same model; the renewal and delay are written as loops.
function renewal_loop(R, I0, gi)
    T, L = length(R), length(gi)
    x = fill(zero(I0 * R[1]), L + T)
    x[1:L] .= I0
    for t in 1:T
        p = zero(eltype(x))
        for l in 1:L
            p += gi[l] * x[L + t - l]
        end
        x[L + t] = R[t] * p
    end
    return x
end

# `x` holds `L` seeds and then the `T` infections; the delay reads the
# seeds before time 1 and zero before them.
function delay_loop(x, delay, L)
    T, Ld = length(x) - L, length(delay)
    μ = similar(x, T)
    for t in 1:T
        c = zero(eltype(x))
        for l in 0:min(Ld - 1, L + t - 1)
            c += delay[l + 1] * x[L + t - l]
        end
        μ[t] = c
    end
    return μ
end

@wren function renewal_hand(y, gi, delay)
    T = length(y)
    σ ~ HalfNormal(0.0, 0.1)
    logR0 ~ Normal(0.0, 0.2)
    I0 ~ LogNormal(log(10.0), 0.5)
    φ ~ HalfNormal(0.0, 20.0)
    ε ~ MvNormalScale(zeros(T), I)
    R = exp.(logR0 .+ σ .* cumsum(ε))
    x = renewal_loop(R, I0, gi)
    μ = delay_loop(x, delay, length(gi))
    p = φ ./ (φ .+ μ)
    @batch for t in 1:T
        @observe y[t] ~ NegativeBinomial(φ, p[t])
    end
    return μ
end

function renewal_data(T = 60; rng = Xoshiro(1))
    R = [1.4 - 0.6 * (t > T ÷ 2) for t in 1:T]
    x = renewal_loop(R, 10.0, GI)
    μ = delay_loop(x, DELAY, length(GI))
    return (; y = simulate_counts(rng, μ, 20.0), gi = GI, delay = DELAY)
end

# == (b) Stratified renewal with mixing and susceptible depletion ==

# Contact mixing between `S` strata: a share `m` of contacts is spread over
# the other strata by the weights `C` (rows sum to one; zero on the
# diagonal only).
mixing(m, C) = (1 - m) .* (C .== 0) .+ m .* C

@wren function strata_cr(y, gi, delays, pop, C, seed)
    S, T = size(y)
    σ ~ HalfNormal(0.0, 0.1)
    logR0 ~ Normal(0.3, 0.2)
    m ~ Beta(2.0, 8.0)
    I0 ~ LogNormal(log(10.0), 0.5)
    φ ~ HalfNormal(0.0, 20.0)
    ε ~ MvNormalScale(zeros(S * T), I)
    R = exp.(logR0 .+ σ .* cumsum(reshape(ε, S, T); dims = 2))
    renewal = Recurrence(
        gi; coupling = mixing(m, C),
        modifiers = (Depletion(PerStratum(pop)),)
    )
    infections = renewal(R; history = I0 .* seed)
    μ = Convolution(PerStratum(delays))(infections)
    p = φ ./ (φ .+ μ)
    @batch for k in eachindex(y)
        @observe y[k] ~ NegativeBinomial(φ, p[k])
    end
    return μ
end

# Renewal over `S` strata with coupling `K` and a pool per stratum that
# starts at its population and loses what each step draws.
function strata_loop(R, K, gi, pop, h)
    (S, T), L = size(R), length(gi)
    Tp = typeof(R[1] * K[1] * h[1])
    x = zeros(Tp, S, L + T)
    x[:, 1:L] .= h
    pool = Tp.(pop)
    p = zeros(Tp, S)
    for t in 1:T
        fill!(p, zero(Tp))
        for l in 1:L, j in 1:S
            p[j] += gi[l] * x[j, L + t - l]
        end
        for i in 1:S
            v = zero(Tp)
            for j in 1:S
                v += K[i, j] * p[j]
            end
            v *= R[i, t]
            keep = exp(-v / pop[i])
            x[i, L + t] = pool[i] * (1 - keep)
            pool[i] *= keep
        end
    end
    return x[:, (L + 1):end]
end

# Per-stratum delays (rows of `D`, lag 0 first), zero before time 1.
function strata_delay_loop(x, D)
    (S, T), Ld = size(x), size(D, 2)
    μ = zero(x)
    for t in 1:T, i in 1:S, l in 0:min(Ld - 1, t - 1)
        μ[i, t] += D[i, l + 1] * x[i, t - l]
    end
    return μ
end

@wren function strata_hand(y, gi, delays, pop, C, seed)
    S, T = size(y)
    σ ~ HalfNormal(0.0, 0.1)
    logR0 ~ Normal(0.3, 0.2)
    m ~ Beta(2.0, 8.0)
    I0 ~ LogNormal(log(10.0), 0.5)
    φ ~ HalfNormal(0.0, 20.0)
    ε ~ MvNormalScale(zeros(S * T), I)
    R = exp.(logR0 .+ σ .* cumsum(reshape(ε, S, T); dims = 2))
    infections = strata_loop(R, mixing(m, C), gi, pop, I0 .* seed)
    μ = strata_delay_loop(infections, delays)
    p = φ ./ (φ .+ μ)
    @batch for k in eachindex(y)
        @observe y[k] ~ NegativeBinomial(φ, p[k])
    end
    return μ
end

function strata_data(T = 60; S = 5, rng = Xoshiro(2))
    pop = [2.0e4, 5.0e4, 1.0e5, 3.0e4, 8.0e4][1:S]
    G = [a == b ? 0.0 : pop[b] / (1 + abs(a - b)) for a in 1:S, b in 1:S]
    C = G ./ sum(G; dims = 2)
    delays = permutedims(
        reduce(
            hcat, [
                let w = [exp(-(l - c)^2 / 6) for l in 0:9]
                    w ./ sum(w)
                end for c in range(2.0, 5.0; length = S)
            ]
        )
    )
    seed = zeros(S, length(GI))
    seed[1, :] .= 1.0
    R = fill(1.6, S, T)
    x = strata_loop(R, mixing(0.1, C), GI, pop, 10.0 .* seed)
    μ = strata_delay_loop(x, delays)
    y = reshape(simulate_counts(rng, μ, 20.0), S, T)
    return (; y, gi = GI, delays, pop, C, seed)
end

# == (c) Time-varying delay by infection time ==

# Delay weights over lags 0 to `Ld - 1` for each infection time: an
# exponential decay whose mean moves from `exp(a)` to `exp(a + b)`.
function delay_table(a, b, T, Ld)
    rate = exp.(-(a .+ b .* (0:(T - 1))' ./ (T - 1)))
    W = exp.(-(0:(Ld - 1)) .* rate)
    return W ./ sum(W; dims = 1)
end

@wren function tvdelay_cr(y, gi, Ld)
    T = length(y)
    σ ~ HalfNormal(0.0, 0.1)
    logR0 ~ Normal(0.0, 0.2)
    I0 ~ LogNormal(log(10.0), 0.5)
    φ ~ HalfNormal(0.0, 20.0)
    a ~ Normal(log(2.0), 0.3)
    b ~ Normal(0.0, 0.5)
    ε ~ MvNormalScale(zeros(T), I)
    R = exp.(logR0 .+ σ .* cumsum(ε))
    infections = Recurrence(gi)(R; history = fill(I0, length(gi)))
    W = delay_table(a, b, T, Ld)
    μ = Convolution(TimeVarying(W, Primary()))(infections)
    p = φ ./ (φ .+ μ)
    @batch for t in 1:T
        @observe y[t] ~ NegativeBinomial(φ, p[t])
    end
    return μ
end

# Each infection at time `τ` spreads over later times by column `τ` of `W`.
function tvdelay_loop(x, W)
    T, Ld = length(x), size(W, 1)
    μ = zero(x)
    for t in 1:T, l in 0:min(Ld - 1, t - 1)
        μ[t] += W[l + 1, t - l] * x[t - l]
    end
    return μ
end

@wren function tvdelay_hand(y, gi, Ld)
    T = length(y)
    σ ~ HalfNormal(0.0, 0.1)
    logR0 ~ Normal(0.0, 0.2)
    I0 ~ LogNormal(log(10.0), 0.5)
    φ ~ HalfNormal(0.0, 20.0)
    a ~ Normal(log(2.0), 0.3)
    b ~ Normal(0.0, 0.5)
    ε ~ MvNormalScale(zeros(T), I)
    R = exp.(logR0 .+ σ .* cumsum(ε))
    x = renewal_loop(R, I0, gi)
    W = delay_table(a, b, T, Ld)
    μ = tvdelay_loop(x[(length(gi) + 1):end], W)
    p = φ ./ (φ .+ μ)
    @batch for t in 1:T
        @observe y[t] ~ NegativeBinomial(φ, p[t])
    end
    return μ
end

function tvdelay_data(T = 60; Ld = 15, rng = Xoshiro(3))
    R = [1.3 - 0.5 * (t > T ÷ 2) for t in 1:T]
    x = renewal_loop(R, 10.0, GI)[(length(GI) + 1):end]
    μ = tvdelay_loop(x, delay_table(log(2.0), 0.5, T, Ld))
    return (; y = simulate_counts(rng, μ, 20.0), gi = GI, Ld)
end

# == Model registry ==

const MODELS = (
    renewal = (renewal_cr, renewal_hand, renewal_data),
    strata = (strata_cr, strata_hand, strata_data),
    tvdelay = (tvdelay_cr, tvdelay_hand, tvdelay_data),
)

# The CR and hand versions of model `name` on the same data.
function model_pair(name::Symbol, T = 60)
    cr, hand, data = MODELS[name]
    d = data(T)
    return cr(d...), hand(d...)
end
