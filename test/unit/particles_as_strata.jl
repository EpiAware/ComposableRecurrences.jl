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

    # The page's filter.
    function batched_filter(renewal, θ, cases, history; noise!, resample)
        state = renewal(; history, stop = 0, record = Resume()).state
        ε = similar(history, size(history, 1))
        loglik = 0.0
        for c in cases
            gain = PerStratum(transmission.(Ref(θ), noise!(ε)))
            (; y, state) = advance!(renewal, state, gain)
            logw = Array(count_logpdf.(c, vec(y), Ref(θ)))
            loglik += logsumexp(logw) - log(length(logw))
            state = select(state, resample(logw))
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
