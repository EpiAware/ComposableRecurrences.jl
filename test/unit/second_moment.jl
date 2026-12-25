@testitem "second_moment: one lag follows the variance recurrence" begin
    using ComposableRecurrences: ComposableRecurrences as CR
    R = [1.1, 0.9, 1.3, 1.2]
    v = [2.0, 1.5, 0.5, 3.0]
    m = CR.second_moment(Recurrence([1.0]), v)(R; history = [4.0])
    # With a single lag of weight one, Var[I_t] = R_t^2 Var[I_{t-1}] + v_t
    # E[I_{t-1}].
    function expected(R, v, mean0)
        means, variances = similar(R), similar(R)
        mean_prev, var_prev = mean0, zero(mean0)
        for t in eachindex(R)
            var_prev = R[t]^2 * var_prev + v[t] * mean_prev
            mean_prev = R[t] * mean_prev
            means[t], variances[t] = mean_prev, var_prev
        end
        return means, variances
    end
    means, variances = expected(R, v, 4.0)
    @test m.mean ≈ means
    @test m.variance ≈ variances
    # The mean is the mean of the recurrence.
    @test m.mean ≈ Recurrence([1.0])(R; history = [4.0])
end

@testitem "second_moment: Poisson offspring match a simulation of the renewal" begin
    using ComposableRecurrences: ComposableRecurrences as CR
    using Distributions, Random
    g = [0.5, 0.3]
    R = [1.1, 1.2, 1.3, 1.1, 0.9, 1.0]
    h = [1.0, 0.5]
    r = Recurrence(g)
    m = CR.second_moment(r, R)(R; history = h)
    @test m.mean ≈ r(R; history = h)
    # Given the past, new cases are Poisson with the renewal mean.
    rng = Xoshiro(1)
    n = 200_000
    draws = zeros(n, length(R))
    for k in 1:n
        w = (h[2], h[1])
        for t in eachindex(R)
            x = rand(rng, Poisson(R[t] * (g[1] * w[1] + g[2] * w[2])))
            draws[k, t] = x
            w = (x, w[1])
        end
    end
    @test vec(mean(draws; dims = 1)) ≈ m.mean rtol = 0.01
    @test vec(var(draws; dims = 1)) ≈ m.variance rtol = 0.02
    # A Poisson law has variance one beside its mean, here 1.0.
    @test CR.second_moment(r, Poisson(1.0))(R; history = h).variance ≈
        CR.second_moment(r, 1.0)(R; history = h).variance
end

@testitem "second_moment: what it takes" begin
    using ComposableRecurrences: ComposableRecurrences as CR
    r = Recurrence([0.5, 0.3])
    @test_throws ArgumentError CR.second_moment(
        Recurrence([0.5, 0.3]; coupling = [0.5 0.1; 0.2 0.6]), 1.0
    )
    @test_throws ArgumentError CR.second_moment(r, 1.0)(
        [1.0, 1.0]; history = [1.0]
    )
    @test_throws ArgumentError CR.second_moment(r, [1.0])(
        [1.0, 1.0]; history = [1.0, 2.0]
    )
end

@testitem "second_moment: the result type follows the inputs" begin
    using Test
    CR = ComposableRecurrences
    for kernel in ([1.0], [0.5, 0.3], [0.5, 0.3, 0.2])
        sm = CR.second_moment(Recurrence(kernel), 2.0)
        h = fill(1.0, length(kernel))
        m = @inferred sm([1.1, 1.2, 1.3]; history = h)
        @test m.mean isa Vector{Float64}
        @test m.variance isa Vector{Float64}
    end
    sm = CR.second_moment(Recurrence(Float32[0.5, 0.3]), 2.0f0)
    m = sm(Float32[1.1, 1.2]; history = Float32[1, 0.5])
    @test m.variance isa Vector{Float32}
    @test isempty(sm(Float32[]; history = Float32[1, 0.5]).mean)
end
