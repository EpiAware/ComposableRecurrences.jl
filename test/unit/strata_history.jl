# `history = PerStratum(x)`: a vector read as one value for each stratum,
# where a plain vector is the lags of one series.

@testitem "A PerStratum history seeds one lag of each stratum" begin
    using ComposableRecurrences
    using ComposableRecurrences: Depletion, Resume, select
    using ForwardDiff: ForwardDiff
    using JLArrays: JLArrays, JLArray
    using Adapt: adapt
    CR = ComposableRecurrences
    JLArrays.allowscalar(false)
    move(v::AbstractArray{<:AbstractFloat}) = JLArray(v)
    move(v::AbstractArray) = v
    move(v) = adapt(JLArray, v)
    S, T = 3, 6
    x = [1.0, 2.0, 4.0]
    column = reshape(x, S, 1)
    R = [1.0 + 0.1 * sin(k + t) for k in 1:S, t in 1:T]
    pop = fill(50.0, S)
    K = [0.8 0.1 0.1; 0.2 0.7 0.1; 0.0 0.3 0.7]
    recurrences = (
        Recurrence([0.9]), Recurrence([0.5, 0.3]),
        Recurrence([0.9]; coupling = K),
        Recurrence([0.6, 0.4]; modifiers = (Depletion(PerStratum(pop)),)),
    )
    for r in recurrences
        @test r(R; history = PerStratum(x)) == r(R; history = column)
        @test r(R; history = PerStratum(x), include_history = true) ==
            r(R; history = column, include_history = true)
        @test CR.pressure(r, R; history = PerStratum(x)) ==
            CR.pressure(r, R; history = column)
        # The state of a run seeded this way resumes, and selects.
        a = r(R; history = PerStratum(x), stop = 2, record = Resume())
        b = r(R; history = column, stop = 2, record = Resume())
        @test vec(a.state) == vec(b.state)
        @test r(R; state = a.state) == r(R; state = b.state)
        # On a device.
        @test Array(move(r)(move(R); history = PerStratum(move(x)))) ≈
            r(R; history = column)
    end
    # A matrix is its strata × lags.
    h = [1.0 2.0; 3.0 4.0; 5.0 6.0]
    r = Recurrence([0.5, 0.3])
    @test r(R; history = PerStratum(h)) == r(R; history = h)
    # A selected state of the seeded run.
    a = r(R; history = PerStratum(x), stop = 2, record = Resume())
    keep = [3, 1]
    @test r(R[keep, :]; state = select(a.state, keep)) ==
        r(R; state = a.state)[keep, :]
    # A delay reads the inputs before time 1 the same way.
    c = Convolution([0.3, 0.7])
    @test c(R; history = PerStratum(x)) == c(R; history = column)
    @test CR.contributions(c, R; history = PerStratum(x)) ==
        CR.contributions(c, R; history = column)
    # Its gradient is that of the column.
    f(v) = sum(abs2, r(R; history = PerStratum(v)))
    g(v) = sum(abs2, r(R; history = reshape(v, S, 1)))
    @test ForwardDiff.gradient(f, x) == ForwardDiff.gradient(g, x)
    # A gain over time alone is shared by the strata the history gives.
    @test Recurrence([0.9])(ones(T); history = PerStratum(x)) ==
        Recurrence([0.9])(ones(T); history = column)
    # A history has strata and lags only.
    @test_throws "one value for each stratum" r(
        R; history = PerStratum(ones(S, 2, 2))
    )
end
