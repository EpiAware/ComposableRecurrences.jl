# The particle filtering page's model, resampler and filter
# (docs/src/tutorials/forecasting-and-fitting/particle-filter.jl), copied so
# the run needs no docs environment, checked against the host on an NVIDIA
# GPU. `runtests.jl` includes it; `particle_filter_timings.jl` times it.
using CUDA, KernelAbstractions, Functors
using Adapt: adapt
using ComposableRecurrences
using ComposableRecurrences: Depletion, Resume, advance!, convert_floats, select
using Distributions: Poisson
using SpecialFunctions: loggamma
using Random: Random, randn!
using Statistics: mean, std
using Test

CUDA.functional() || error("no functional CUDA GPU")
CUDA.allowscalar(false)

# == The page's model and filter ==

generation_interval = [0.1, 0.3, 0.3, 0.2, 0.1]
population = 20_000.0
renewal = Recurrence(generation_interval; modifiers = (Depletion(population),))
transmission(θ, ε) = θ.R * exp(θ.σ * ε)
count_logpdf(c, I, θ) = c * log(θ.ρ * I) - θ.ρ * I - loggamma(c + 1)

T = 60
truth = (R = 1.8, ρ = 0.3, σ = 0.25)
seed = fill(5.0, length(generation_interval))
Random.seed!(1)
infections = renewal(transmission.(Ref(truth), randn(T)); history = seed)
cases = rand.(Poisson.(truth.ρ .* infections))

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

# == Checks ==

on_gpu(P, F) = (
    adapt(CuArray, convert_floats(F, renewal)),
    map(F, truth),
    CuArray(F.(repeat(permutedims(seed), P))),
)
host(P) = (renewal, truth, repeat(permutedims(seed), P))

@testset "CUDA particle filter" begin
    # The resampler gives the host's ancestors on the GPU. The device sums in
    # another order, so a point within rounding of a boundary may take the
    # neighbouring ancestor.
    for P in (1, 7, 1_000, 100_000)
        w = rand(P) .^ 3
        u = rand()
        a = Array(systematic(CuArray(w), u))
        @test issorted(a)
        @test mean(a .== systematic(w, u)) >= 0.999
    end

    # The estimates on the host and the GPU agree in distribution: the means
    # of 50 runs each at P = 10,000, with their standard errors.
    P = 10_000
    r, θ, h = host(P)
    a = [batched_filter(r, θ, cases, h) for _ in 1:50]
    r, θ, h = on_gpu(P, Float64)
    b = [batched_filter(r, θ, cases, h) for _ in 1:50]
    se(x) = std(x) / sqrt(length(x))
    println(
        "mean log likelihood at P = $P: host ", round(mean(a); digits = 3),
        " (", round(se(a); digits = 3), "), GPU ", round(mean(b); digits = 3),
        " (", round(se(b); digits = 3), ")"
    )
    @test abs(mean(a) - mean(b)) < 4 * hypot(se(a), se(b))
end
