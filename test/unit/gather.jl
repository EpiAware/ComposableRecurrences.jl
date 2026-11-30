# Gather: a parameter read at another row. Values against arrays, its use as
# a modifier parameter and as a gain or add, and its checks.

@testitem "Gather: values against the gathered array" begin
    using ComposableRecurrences
    using ComposableRecurrences: Derived, Gather
    CR = ComposableRecurrences
    S, T = 5, 8
    rows = [1, 1, 2, 2, 2]
    P = [1.0 + p + 0.1 * t for p in 1:2, t in 1:T]
    x = Gather(TimeVarying(PerStratum(P)), rows)
    @test [CR.param(x, k, t) for k in 1:S, t in 1:T] == P[rows, :]
    @test [CR.param(Gather(PerStratum([2.0, 3.0]), rows), k, 1) for k in 1:S] ==
        [2.0, 2.0, 3.0, 3.0, 3.0]
    h = ones(S, 2)
    r = Recurrence([0.5, 0.3])
    # As the add, and inside a Derived add.
    @test r(; history = h, add = x, stop = T) ≈ r(; history = h, add = P[rows, :])
    w = [0.5, 0.6, 0.7, 0.8, 0.9]
    a = Derived(*, PerStratum(w), x)
    @test r(; history = h, add = a, stop = T) ≈
        r(; history = h, add = w .* P[rows, :])
    # As a modifier parameter.
    gathered = TimeVarying(PerStratum(P[rows, :]))
    shift(b) = Recurrence([0.5, 0.3]; modifiers = (CR.Transform(+, b),))
    @test shift(x)(ones(S, T); history = h) ≈
        shift(gathered)(ones(S, T); history = h)
end

@testitem "Gather: checks" begin
    using ComposableRecurrences
    using ComposableRecurrences: Gather
    CR = ComposableRecurrences
    h = ones(3, 2)
    r = Recurrence([0.5, 0.3])
    # A row outside the parameter, and a row per stratum.
    @test_throws "reads rows" r(
        ; history = h, add = Gather(PerStratum([1.0, 2.0]), [1, 2, 3]), stop = 4
    )
    bad = Gather(PerStratum([1.0, 2.0]), [0, 1, 2])
    @test_throws "reads rows" CR.Transform(+, bad)
    @test_throws DimensionMismatch r(
        ; history = h, add = Gather(PerStratum([1.0, 2.0]), [1, 2]), stop = 4
    )
    # Its parameter is checked as any other is.
    kernel = TimeVarying(ones(2, 4))
    @test_throws ArgumentError CR.Transform(+, Gather(kernel, [1, 1, 2]))
end
