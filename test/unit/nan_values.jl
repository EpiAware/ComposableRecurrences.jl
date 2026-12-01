# A NaN parameter passes the value checks and gives a NaN output, so a
# sampler can reject its proposal; a real violation still throws.

@testitem "NaN values pass the value checks, and violations still throw" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    S, T = 3, 6
    h = ones(S, 2)
    R = fill(1.2, S, T)
    run(m) = Recurrence([0.5, 0.3]; modifiers = (m,))(R; history = h)
    # A movement whose columns sum to NaN, as an overflowing kernel gives.
    # Each stratum receives from the NaN column, so every output is NaN,
    # where the valid movement gives none.
    M = fill(1 / 3, S, S)
    bad = copy(M)
    bad[:, 2] .= NaN
    @test all(isfinite, run(CR.Redistribute(M)))
    @test all(isnan, run(CR.Redistribute(bad)))
    @test_throws "must sum to one" run(CR.Redistribute(2 .* M))
    # A violation beside a NaN column still throws.
    worse = copy(bad)
    worse[:, 3] .= 2 / 3
    @test_throws "must sum to one" run(CR.Redistribute(worse))
    # An integer movement, fixed or per time, runs as its float copy does.
    P = [0 1 0; 0 0 1; 1 0 0]
    Pt = repeat(P, 1, 1, T)
    for (A, B) in ((P, float(P)), CR.TimeVarying.((Pt, float(Pt)))),
            leak in (false, true)
        @test run(CR.Redistribute(A; leak)) == run(CR.Redistribute(B; leak))
    end
    # A NaN column in an `Allocate` spill, checked at `Init`.
    spill(K) = CR.Redistribute(K, fill(0.1, S))
    split(K) = CR.Allocate(
        [1:2, 3:3], 6.0; imports = (0.1, M), spill = spill(K)
    )
    @test all(isfinite, run(split(M)))
    @test all(isnan, run(split(bad)))
    # A share and a pool's start, checked at construction.
    share(d) = CR.Depletion(CR.Flow(1 => 0, d; form = CR.Share()))
    @test all(isfinite, run(share(0.2)))
    @test all(isnan, run(share(NaN)))
    @test_throws "between 0 and 1" CR.Flow(1 => 0, 1.5; form = CR.Share())
    start(x) = CR.Depletion(10.0; pools = (S = x,))
    @test all(isfinite, run(start(5.0)))
    @test all(isnan, run(start(NaN)))
    @test_throws "non-negative" start(-1.0)
    # The growth rate of a NaN reproduction number or interval.
    g = [0.2, 0.5, 0.3]
    @test isnan(CR.growth(Recurrence(g), NaN).rate)
    @test isnan(CR.growth(Recurrence([0.2, NaN, 0.3]), 1.5).rate)
    @test_throws "positive gain" CR.growth(Recurrence(g), -1.0)
    # Strata that mix give NaN too, from the power iteration.
    mixed = Recurrence(g; coupling = [0.9 0.1; 0.3 0.7])
    nan = CR.growth(mixed, PerStratum([NaN, 1.2]))
    @test isnan(nan.rate)
    @test all(isnan, nan.profile)
    @test_throws "positive gain" CR.growth(mixed, PerStratum([-1.0, -1.0]))
end
