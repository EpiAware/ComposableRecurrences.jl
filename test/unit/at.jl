@testitem "at: a convolution at chosen times equals the whole call there" begin
    using ComposableRecurrences
    k = [0.1, 0.4, 0.3, 0.2]
    c = Convolution(k)
    x, h = collect(1.0:200.0), [2.0, 1.0]
    # Few times of a long run, so each is a call of its own, and many times of
    # a short one, so the run is one call.
    for (series, at) in (
            (x, [199, 7, 100, 7]), (x[1:12], [5, 1, 12, 5, 5, 3, 9, 2]),
        )
        full = c(series; history = h, gain = 0.5, add = 1.0)
        @test c(series; history = h, gain = 0.5, add = 1.0, at) ≈ full[at]
    end
    X = [x'; 2 .* x'; 0.1 .* x']
    H = [h'; h'; h']
    shared = [199, 7, 100]
    @test c(X; history = H, at = shared) ≈ c(X; history = H)[:, shared]
    @test c(X[:, 1:12]; at = [5, 1, 12]) ≈ c(X[:, 1:12])[:, [5, 1, 12]]
end

@testitem "at: a vector of times for each stratum" begin
    using ComposableRecurrences
    c = Convolution([0.1, 0.4, 0.3, 0.2])
    for T in (12, 400)
        X = [sin.(1:T)'; cos.(1:T)'; 1 ./ (1:T)']
        full = c(X)
        for ats in ([[2, 9], [1, 5, 12], [7]], [[T, 3], [T - 1], [T, 9, 9]])
            out = c(X; at = ats)
            @test out isa Vector{Vector{Float64}}
            @test all(isapprox.(out, [full[s, ats[s]] for s in 1:3]))
        end
    end
    @test_throws ArgumentError c(ones(2, 5); at = [[1], [2], [3]])
end

@testitem "at: a recurrence at chosen times" begin
    using ComposableRecurrences
    r = Recurrence([0.6, 0.3, 0.1])
    R, h = fill(1.2, 10), ones(3)
    at = [4, 2, 10, 4]
    @test r(R; history = h, at) ≈ r(R; history = h)[at]
    # The run stops at the last time asked for.
    @test r(R; history = h, at = [4, 2]) ≈ r(R; history = h, stop = 4)[[4, 2]]
    S = Recurrence([0.6, 0.3, 0.1]; coupling = [0.9 0.1; 0.2 0.8])
    M, H = fill(1.2, 2, 10), ones(2, 3)
    @test S(M; history = H, at = [3, 7]) ≈ S(M; history = H)[:, [3, 7]]
    ats = [[1, 5], [3, 3, 8]]
    out = S(M; history = H, at = ats)
    @test all(isapprox.(out, [S(M; history = H)[s, ats[s]] for s in 1:2]))
end

@testitem "at: bad times and keywords" begin
    using ComposableRecurrences
    c, r = Convolution([0.5, 0.5]), Recurrence([0.5, 0.5])
    @test_throws ArgumentError c(ones(5); at = 3)
    @test_throws ArgumentError c(ones(5); at = [[1, 2]])
    @test_throws "not used with start or stop" c(ones(5); at = [2], stop = 4)
    @test_throws "not used with start or stop" c(ones(5); at = [2], start = 2)
    @test_throws ArgumentError r(ones(5); history = ones(2), at = 3)
    @test_throws DimensionMismatch r(ones(5); history = ones(2), at = [9])
    @test_throws ArgumentError r(ones(5); history = ones(2), at = [2], stop = 4)
    resume = ComposableRecurrences.Resume()
    @test_throws ArgumentError r(
        ones(5); history = ones(2), at = [2], record = resume
    )
end
