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
    @test r(; history = h, add = x, stop = T) ≈
        r(; history = h, add = P[rows, :])
    w = [0.5, 0.6, 0.7, 0.8, 0.9]
    a = Derived(*, PerStratum(w), x)
    @test r(; history = h, add = a, stop = T) ≈
        r(; history = h, add = w .* P[rows, :])
    # As a modifier parameter.
    gathered = TimeVarying(PerStratum(P[rows, :]))
    shift(b) = Recurrence([0.5, 0.3]; modifiers = (CR.Transform(+, b),))
    @test shift(x)(ones(S, T); history = h) ≈
        shift(gathered)(ones(S, T); history = h)
    # As a population, each stratum's that of its group.
    N = Gather(PerStratum([40.0, 60.0]), rows)
    pool(n) = Recurrence([0.5, 0.3]; modifiers = (CR.Depletion(n),))
    R = fill(1.5, S, T)
    each = PerStratum([40.0, 40.0, 60.0, 60.0, 60.0])
    @test pool(N)(R; history = h) ≈ pool(each)(R; history = h)
    @test sprint(show, x) isa String
end

@testitem "Gather: a kernel launch moves a Derived over it without reading its rows" begin
    using ComposableRecurrences, KernelAbstractions, Adapt
    using ComposableRecurrences: Derived, Gather
    # An array as a kernel launch hands it on, which the host cannot read,
    # as a `CuDeviceArray`.
    struct NoHostRead{T, N} <: AbstractArray{T, N}
        x::Array{T, N}
    end
    Base.size(a::NoHostRead) = size(a.x)
    Base.getindex(::NoHostRead, ::Int...) = error("read on the host")
    struct ToKernel end
    Adapt.adapt_storage(::ToKernel, x::Array) = NoHostRead(x)
    rows = [1, 2, 2]
    gathered = Gather(PerStratum([2.0, 3.0]), rows)
    a = Derived(*, PerStratum([0.5, 0.6, 0.7]), gathered)
    b = adapt(ToKernel(), a)
    @test b isa Derived
    @test b.args[2].rows isa NoHostRead && b.args[2].rows.x == rows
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
    # The upper bound of a time-varying parameter's rows, and a Derived's
    # lower bound, as its rows are found when read.
    tv = TimeVarying(PerStratum(ones(2, 3)))
    @test_throws "2 rows" CR.Transform(+, Gather(tv, [1, 3]))
    @test_throws "rows from 1" CR.Transform(
        +, Gather(ComposableRecurrences.Derived(exp, tv), [0, 1])
    )
    # Its parameter is checked as any other is.
    kernel = TimeVarying(ones(2, 4))
    @test_throws ArgumentError CR.Transform(+, Gather(kernel, [1, 1, 2]))
end

@testitem "Gather: a kernel shared by strata" setup = [AdjointCheck] begin
    using ComposableRecurrences
    using ComposableRecurrences: Gather, Pressure, Primary, Resume
    S, T, L = 5, 8, 3
    rows = [1, 1, 2, 2, 2]
    G = [0.5 0.3 0.2; 0.2 0.3 0.5]
    G3 = [G[p, l] * (1 + 0.05 * sin(t + p)) for p in 1:2, l in 1:L, t in 1:T]
    R = [1.0 + 0.1 * sin(k + t) for k in 1:S, t in 1:T]
    h = [1.0 + 0.1 * k + 0.05 * i for k in 1:S, i in 1:L]
    pairs = (
        Gather(PerStratum(G), rows) => PerStratum(G[rows, :]),
        Gather(TimeVarying(PerStratum(G3)), rows) =>
            TimeVarying(PerStratum(G3[rows, :, :])),
        Gather(TimeVarying(PerStratum(G3), Primary()), rows) =>
            TimeVarying(PerStratum(G3[rows, :, :]), Primary()),
    )
    rec = (Resume(), Pressure())
    for (shared, each) in pairs
        start = each isa TimeVarying{Primary} ? L + 1 : 1
        a = Recurrence(shared; coupling = fill(0.2, S, S))
        b = Recurrence(each; coupling = fill(0.2, S, S))
        ya = @inferred a(R; history = h, start, record = rec)
        yb = b(R; history = h, start, record = rec)
        @test ya.y == yb.y
        @test ya.pressure == yb.pressure
        @test ya.state.history == yb.state.history
        @test CR.pressure(a, ya.y; history = h, start) ≈ ya.pressure
        # Strata that share a row add their cotangents into it.
        args = CR._run_args(a, R, h, nothing, nothing, start)
        @test pullback_matches(a, args..., nothing)
        @test CR.uses_adjoint(a, CR.Run())
    end
    r = Recurrence(Gather(PerStratum(G), rows))
    @test_throws DimensionMismatch r(ones(4, T); history = ones(4, L))
    @test_throws "reads rows" Recurrence(Gather(PerStratum(G), [1, 3]))
    @test_throws "Gather kernel" Recurrence(
        Gather(PerStratum([0.5, 0.5]), [1, 2])
    )
    @test sprint(show, MIME"text/plain"(), r) isa String
end

@testitem "JLArrays: the rule passes of a kernel shared by strata match the CPU" setup = [DeviceRules] begin
    using ComposableRecurrences: Gather
    S = 5
    rows = [1, 1, 2, 2, 2]
    G = vcat(pmf', reverse(pmf)')
    kernels = (
        Gather(PerStratum(G), rows),
        Gather(TimeVarying(PerStratum(tv_per_stratum(2).x.x)), rows),
    )
    for kernel in kernels
        host = recurrence_case(dense(S), S, false; kernel)
        device = recurrence_case(dense(S), S, true; kernel)
        @test CR._array(first(device).kernel.p) isa JLArray
        @test inferred_route(device[1], device[2]...) === Val(:rule)
        matches_host(host..., device..., S)
    end
end

@testitem "JLArrays: the cotangent of a shared kernel is summed on the device" begin
    using ComposableRecurrences
    using JLArrays
    const CR = ComposableRecurrences
    JLArrays.allowscalar(false)
    rows = [2, 1, 2, 3, 2]
    for dims in ((5, 4), (5, 4, 3))
        K̄ = reshape(collect(1.0:prod(dims)), dims)
        G = zeros(3, Base.tail(dims)...)
        CR._add_rows!(G, K̄, rows)
        device = JLArray(zeros(3, Base.tail(dims)...))
        CR._add_rows!(device, JLArray(K̄), JLArray(rows))
        @test device isa JLArray
        @test Array(device) == G
    end
end

@testitem "Gather(PerStratum, rows) does not materialise dense kernel matrix" begin
    using ComposableRecurrences
    using ComposableRecurrences: Gather
    G = PerStratum(hcat(zeros(3, 51), [1.0; 1.0; 1.0]))
    rows = repeat(1:3, 1000)
    r_gather = Recurrence(Gather(G, rows))
    r_direct = Recurrence(PerStratum(G.x[rows, :]))
    h = ones(3000, 52)
    @test r_gather(; history = h, stop = 12) ==
        r_direct(; history = h, stop = 12)
    alloc_gather = @allocated r_gather(; history = h, stop = 12)
    alloc_direct = @allocated r_direct(; history = h, stop = 12)
    @test alloc_gather < alloc_direct
end
