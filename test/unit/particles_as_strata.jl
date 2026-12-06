# The bootstrap filter of the particle filtering page with the particles as
# strata: one `advance!` a day for every particle, the noise as a gain for
# each stratum and `select` as the resampling step. With the noise and the
# ancestors passed in, it gives the estimate of a filter written a particle
# at a time, on the host and on a device.

@testitem "A bootstrap filter with particles as strata matches one written by hand, on the host and on a device" begin
    using ComposableRecurrences
    using ComposableRecurrences: Depletion, Resume, advance!, select
    using Adapt: adapt
    using JLArrays: JLArrays, JLArray
    using LogExpFunctions: logsumexp
    using Random: Xoshiro
    JLArrays.allowscalar(false)

    g = [0.1, 0.3, 0.3, 0.2, 0.1]
    N = 20_000.0
    renewal = Recurrence(g; modifiers = (Depletion(N),))
    transmission(θ, ε) = θ.R * exp(θ.σ * ε)
    log_factorial(c) = sum(log, 1:c; init = 0.0)
    count_logpdf(c, I, θ) = c * log(θ.ρ * I) - θ.ρ * I - log_factorial(c)

    # The page's resampler and filter.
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
    function batched_filter(renewal, θ, cases, history; noise!, resample)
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
    # The same filter a particle at a time, from the model's equations.
    function by_hand(θ, cases, seed, draws, ancestors)
        P, L = length(first(draws)), length(g)
        I = [copy(seed) for _ in 1:P]
        pool = fill(N, P)
        loglik = 0.0
        for (t, c) in enumerate(cases)
            logw = map(1:P) do p
                λ = transmission(θ, draws[t][p]) *
                    sum(g[l] * I[p][end + 1 - l] for l in 1:L)
                new = pool[p] * (1 - exp(-λ / N))
                pool[p] -= new
                push!(I[p], new)
                count_logpdf(c, new, θ)
            end
            loglik += logsumexp(logw) - log(P)
            I = [copy(I[a]) for a in ancestors[t]]
            pool = pool[ancestors[t]]
        end
        return loglik
    end

    P = 40
    θ = (R = 1.8, ρ = 0.3, σ = 0.25)
    cases = [2, 1, 3, 2, 4, 3, 5, 6, 4, 7, 9, 8]
    seed = fill(5.0, length(g))
    history = repeat(permutedims(seed), P)
    rng = Xoshiro(1)
    draws = [randn(rng, P) for _ in cases]
    ancestors = [rand(rng, 1:P, P) for _ in cases]
    # Each call takes the next of the draws made above.
    function fed(xs, take)
        i = Ref(0)
        return x -> take(x, xs[i[] += 1])
    end
    passed() = (;
        noise! = fed(draws, copyto!), resample = fed(ancestors, (_, a) -> a),
    )
    reference = by_hand(θ, cases, seed, draws, ancestors)
    @test batched_filter(renewal, θ, cases, history; passed()...) ≈ reference
    on_device = batched_filter(
        adapt(JLArray, renewal), θ, cases, JLArray(history); passed()...
    )
    @test on_device ≈ reference
    # A device index selects as a host one does.
    device_index = fed(ancestors, (_, a) -> JLArray(a))
    @test batched_filter(
        adapt(JLArray, renewal), θ, cases, JLArray(history);
        noise! = fed(draws, copyto!), resample = device_index
    ) ≈ reference
end

@testitem "The page's systematic resampler matches a direct search" begin
    # JLArrays has no device cumulative sum, so the device run of the
    # resampler is checked on a GPU, in `test/cuda/particle_filter.jl`.
    using Random: Xoshiro

    # The page's resampler.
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
    # Particle `i` takes the first ancestor whose cumulative share of the
    # weight reaches `(u + i - 1) / P`.
    function direct(w, u)
        c = cumsum(w) ./ sum(w)
        point(i) = (u + i - 1) / length(w)
        return [min(length(w), searchsortedfirst(c, point(i))) for i in eachindex(w)]
    end
    rng = Xoshiro(3)
    for P in (1, 7, 100), _ in 1:5
        w = rand(rng, P) .^ 3
        u = rand(rng)
        @test systematic(w, u) == direct(w, u)
    end
    # Ancestors are in order, and a particle with no weight is never one.
    w = [0.0, 1.0, 0.0, 3.0]
    a = systematic(w, 0.5)
    @test issorted(a) && all(in((2, 4)), a)
end
