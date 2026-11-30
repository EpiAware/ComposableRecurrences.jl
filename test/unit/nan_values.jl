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
    M = fill(1 / 3, S, S)
    bad = copy(M)
    bad[:, 2] .= NaN
    @test all(isnan, run(CR.Redistribute(bad))[2, :])
    @test_throws "must sum to one" run(CR.Redistribute(2 .* M))
    # The same as the spill of an `Allocate` with imports, checked at `Init`.
    split(K) = CR.Allocate(
        [1:2, 3:3], 6.0; imports = (0.1, M), spill = CR.Redistribute(K, fill(0.1, S))
    )
    @test any(isnan, run(split(bad)))
    # A share and a pool's start, checked at construction.
    @test any(isnan, run(CR.Depletion(CR.Flow(1 => 0, NaN; form = CR.Share()))))
    @test_throws "between 0 and 1" CR.Flow(1 => 0, 1.5; form = CR.Share())
    @test any(isnan, run(CR.Depletion(10.0; pools = (S = NaN,))))
    @test_throws "non-negative" CR.Depletion(10.0; pools = (S = -1.0,))
    # The growth rate of a NaN reproduction number or interval.
    g = [0.2, 0.5, 0.3]
    @test isnan(CR.growth_rate(NaN, g))
    @test isnan(CR.growth_rate(1.5, [0.2, NaN, 0.3]))
    @test_throws "R must be positive" CR.growth_rate(-1.0, g)
end
