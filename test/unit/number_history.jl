# A number as `history` seeds one lag of one stratum, as a length-one
# history does.

@testitem "A number history runs as its length-one history does" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    R = fill(1.2, 5)
    for r in (Recurrence([0.9]), Recurrence([0.5, 0.3]))
        @test r(R; history = 2.0) == r(R; history = [2.0])
        @test r(permutedims(R); history = 2.0) ==
            r(permutedims(R); history = [2.0;;])
        @test r(R; history = 2.0, include_history = true) ==
            r(R; history = [2.0], include_history = true)
        @test r(; history = 2.0, add = ones(3)) ==
            r(; history = [2.0], add = ones(3))
        @test r(R; history = 2.0, record = CR.Resume())[2].history ==
            r(R; history = [2.0], record = CR.Resume())[2].history
        # The rule's run rounds its products in another order than a plain call
        # of one lag does.
        y = CR.forward(r, CR.Run(), R; history = 2.0)[1]
        @test y == CR.forward(r, CR.Run(), R; history = [2.0])[1]
        @test y ≈ r(R; history = [2.0]) rtol = 4 * eps()
        @test CR.pressure(r, R; history = 2.0) ==
            CR.pressure(r, R; history = [2.0])
    end
    c = Convolution([0.3, 0.7])
    x = [1.0, 2.0, 3.0, 4.0]
    @test c(x; history = 2.0) == c(x; history = [2.0])
    @test c(permutedims(x); history = 2.0) ==
        c(permutedims(x); history = [2.0;;])
    @test CR.contributions(c, x; history = 2.0) ==
        CR.contributions(c, x; history = [2.0])
    # A Primary() kernel reads a number as a seed of length one.
    G = ones(1, 6)
    p = Recurrence(TimeVarying(G, CR.Primary()))
    @test p(ones(4); history = 2.0, start = 2, stop = 4) ==
        p(ones(4); history = [2.0], start = 2, stop = 4)
    @test_throws "seed of length 1" p(ones(3); history = 2.0, stop = 3)
    # A number seeds one stratum, and is not a state.
    @test_throws DimensionMismatch Recurrence([0.9])(ones(2, 5); history = 2.0)
    @test_throws DimensionMismatch c(ones(2, 4); history = 2.0)
    # A Primary() delay has no column for a history, a number included.
    q = Convolution(TimeVarying(ones(2, 4), CR.Primary()))
    @test_throws ArgumentError q(x; history = 2.0)
    _, st = Recurrence([0.9])(R; history = [1.0], record = CR.Resume())
    @test_throws "not both" Recurrence([0.9])(R; history = 2.0, state = st)
end
