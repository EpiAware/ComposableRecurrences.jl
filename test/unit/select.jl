# select: strata of a state or of a parameter. The selected state resumes
# as the selected strata of the resumed state do, for each layout a
# modifier's state takes, on the host and on a device.

@testsnippet SelectCases begin
    using ComposableRecurrences
    using ComposableRecurrences: Depletion, Flow, Gather, Hazard, Resume,
        Truncate, ToQueue, ToStratum, select
    using Adapt: Adapt
    const CR = ComposableRecurrences
    const S, T, A = 4, 9, 4
    const G0 = [0.5, 0.3, 0.2]
    const R = [1.0 + 0.1 * sin(k + t) for k in 1:S, t in 1:T]
    const H = [1.0 + 0.2 * k + 0.1 * i for k in 1:S, i in 1:3]
    const POP = [50.0, 80.0, 60.0, 70.0]

    # A modifier with a step and nothing else: its state is its own business.
    struct Smooth{P}
        a::P
    end
    Adapt.@adapt_structure Smooth
    CR.init(::Smooth, θ, history) = last(history)
    function CR.step(::Smooth, θ, v, s)
        s′ = θ.a * s + (1 - θ.a) * v
        return s′, s′
    end

    # Each case builds its recurrence from `p`, which reads a parameter with
    # a row per stratum at the selected strata, and has the gain of a call.
    two_pools(p) = Depletion(
        p(PerStratum(POP)), Hazard(; weights = (S = 1, V = 0.4)),
        Flow(:S => :V, 0.3; form = Truncate()); pools = (:S, :V)
    )
    const CASES = [
        "no modifier" => p -> Recurrence(G0),
        "one pool per stratum" =>
            p -> Recurrence(G0; modifiers = (Depletion(p(PerStratum(POP))),)),
        "two pools per stratum" =>
            p -> Recurrence(G0; modifiers = (two_pools(p),)),
        "a pure step and a pool" => p -> Recurrence(
            G0; modifiers = (
                Smooth(p(PerStratum([0.2, 0.4, 0.6, 0.8]))),
                Depletion(p(PerStratum(POP))),
            )
        ),
        "a kernel per stratum" => p -> Recurrence(
            p(PerStratum([0.5 0.3 0.2; 0.4 0.4 0.2; 0.6 0.2 0.2; 0.3 0.3 0.4]))
        ),
    ]
    # The run to `A`, then the rest from the state selected at `strata`.
    function selected_run(case, strata; move = identity)
        first_part = move(case(identity))(
            move(R); history = move(H), stop = A, record = Resume()
        )
        rest = move(case(x -> select(x, strata)))
        state = select(first_part.state, move(strata))
        return rest(move(R[strata, :]); state), first_part.state
    end
    whole(case) = case(identity)(R; history = H)
end

@testitem "select: a selected state resumes as the selected strata" setup = [SelectCases] begin
    selections = (
        "identity" => collect(1:S), "permutation" => [3, 1, 4, 2],
        "resampled" => [2, 2, 4, 2], "dropped" => [4, 1],
        "grown" => [1, 2, 3, 4, 1],
    )
    @testset "$name, $what" for (name, case) in CASES,
            (what, strata) in selections

        y, state = selected_run(case, strata)
        @test y ≈ whole(case)[strata, (A + 1):T]
        if what == "identity"
            same = select(state, strata)
            @test same.history == state.history
            @test same.states == state.states
            @test same.t == state.t
        end
    end
end

@testitem "select: a state on a device, with its index on either side" setup = [SelectCases] begin
    using Adapt: adapt
    using JLArrays
    JLArrays.allowscalar(false)
    move(x::AbstractArray{<:AbstractFloat}) = JLArray(x)
    move(x::AbstractArray) = x
    move(x) = adapt(JLArray, x)
    strata = [3, 1, 1, 4]
    @testset "$name" for (name, case) in CASES
        y, state = selected_run(case, strata; move)
        @test y isa JLArray
        @test Array(y) ≈ whole(case)[strata, (A + 1):T]
        on_device = select(state, JLArray(strata))
        @test on_device.history isa JLArray
        @test Array(on_device.history) == Array(select(state, strata).history)
    end
end

@testitem "select: groups that share a state stay whole" setup = [SelectCases] begin
    # Each group holds two values, a stratum and the stratum its draw
    # overflows into, and one pool: strata 1 and 3 are a group, 2 and 4 the
    # other.
    beds(C) = Depletion(
        C, Truncate(; into = :O, overflow = ToStratum()); pools = (:O,)
    )
    r = Recurrence(G0; modifiers = (beds(PerStratum([3.0, 5.0])),))
    a = r(R; history = H, stop = A, record = Resume())
    @test a.state.widths == (2,)
    y = r(R; state = a.state)
    # Both groups swapped, and the first repeated.
    for groups in ([2, 1], [1, 1, 2])
        strata = vcat(groups, groups .+ 2)
        rs = Recurrence(G0; modifiers = (beds(PerStratum([3.0, 5.0][groups])),))
        @test rs(R[strata, :]; state = select(a.state, strata)) ≈ y[strata, :]
    end
    @test_throws "splits a group" select(a.state, [1, 2, 4, 3])
    @test_throws "splits a group" select(a.state, [1, 4])
    @test_throws "splits a group" select(a.state, [1, 2, 3])
    @test_throws "splits a group" select(a.state, [3, 4, 1, 2])
end

@testitem "select: a state per stratum and slot, and what it refuses" setup = [SelectCases] begin
    # An `Allocate` with imports keeps its pattern after its values.
    P = [0.0 0.5 0.5 0.0; 0.5 0.0 0.0 0.5; 0.5 0.0 0.0 0.5; 0.0 0.5 0.5 0.0]
    M = [0.9 0.1 0.0 0.0; 0.1 0.9 0.0 0.0; 0.0 0.0 1.0 0.0; 0.0 0.0 0.0 1.0]
    allocate(groups) = CR.Allocate(
        groups, 9.0; imports = (0.2, P), spill = CR.Redistribute(M)
    )
    r = Recurrence(G0; modifiers = (allocate([1:2, 3:4]),))
    a = r(R; history = H, stop = A, record = Resume())
    @test length(only(a.state.states)) == CR.nstate(only(r.modifiers), S) > S
    back = select(select(a.state, [3, 4, 1, 2]), [3, 4, 1, 2])
    @test back.states == a.state.states
    @test r(R; state = back) == r(R; state = a.state)

    @test_throws "from 1 to 4" select(a.state, [0, 1])
    @test_throws "from 1 to 4" select(a.state, [5])
    one = Recurrence(G0)(
        R[1, :]; history = H[1, :], stop = A, record = Resume()
    )
    @test_throws "single series" select(one.state, [1])
    # A state whose length is no whole number per stratum.
    odd = CR.State(a.state.history, (zeros(S + 1),), a.state.t, (1,))
    @test_throws "whole number" select(odd, [1, 2])
end

@testitem "select: a parameter is read at the selected rows, without a copy" setup = [SelectCases] begin
    using ComposableRecurrences: Derived, Gather
    v = [1.0, 2.0, 3.0]
    x = select(PerStratum(v), [3, 1, 1])
    @test x isa Gather
    @test x.p.x === v
    @test [CR.param(x, k, 1) for k in 1:3] == [3.0, 1.0, 1.0]
    again = select(x, [2, 2, 1])
    @test again.p.x === v
    @test again.rows == [1, 1, 3]
    P = [10.0 * p + t for p in 1:3, t in 1:4]
    tv = select(TimeVarying(PerStratum(P)), [2, 3])
    @test [CR.param(tv, k, t) for k in 1:2, t in 1:4] == P[[2, 3], :]
    d = select(Derived(exp, PerStratum(v)), [2])
    @test CR.param(d, 1, 1) == exp(2.0)
    @inferred select(PerStratum(v), [3, 1, 1])
    # A parameter's rows are checked as a state's strata are.
    @test_throws "from 1 to 3" select(PerStratum(v), [4])
    @test_throws "from 1 to 3" select(x, [0])
    @test_throws "from 1" select(Derived(exp, PerStratum(v)), [0])
    @test_throws "each is at least 1" select(x, [1]; each = 0)
    @test_throws "do not divide" select(x, [1]; each = 2)
end

@testitem "select: blocks of strata, and states joined along the strata" setup = [SelectCases] begin
    using JLArrays
    JLArrays.allowscalar(false)
    r = Recurrence(G0; modifiers = (Depletion(100.0),))
    # A call that stops before its start runs no step and returns the
    # state the run starts from.
    start = r(; history = H, stop = 0, record = Resume())
    @test size(start.y) == (S, 0)
    @test start.state.t == 1
    @test r(R; state = start.state) == r(R; history = H)

    a = r(R; history = H, stop = A, record = Resume()).state
    Rb, Hb = 1.3 .* R[1:2, :], 2 .* H[1:2, :]
    b = r(Rb; history = Hb, stop = A, record = Resume()).state
    ya, yb = r(R; state = a), r(Rb; state = b)
    gains = vcat(R, Rb)
    joined = @inferred vcat(a, b)
    @test r(gains; state = joined) == vcat(ya, yb)
    @test r(vcat(gains, R); state = vcat(a, b, a)) == vcat(ya, yb, ya)
    # Blocks of two strata: the third, then the first.
    blocks = @inferred select(joined, [3, 1]; each = 2)
    @test r(gains[[5, 6, 1, 2], :]; state = blocks) == vcat(yb, ya[1:2, :])
    @test select(joined, [3, 1]; each = 1).history == joined.history[[3, 1], :]
    @test_throws "do not divide" select(joined, [1]; each = 4)
    pop = Gather(PerStratum([50.0, 80.0]), [1, 1, 2, 2, 1, 1])
    @test select(pop, [3, 2]; each = 2).rows == [1, 1, 2, 2]
    @test select(PerStratum([1.0, 2.0, 3.0, 4.0]), [2]; each = 2).rows == [3, 4]
    # On a device.
    move(x) = CR.State(
        JLArray(x.history), map(JLArray, x.states), x.t, x.widths
    )
    dj = vcat(move(a), move(b))
    @test dj.history isa JLArray
    @test Array(dj.history) == joined.history
    @test Array(only(dj.states)) == only(joined.states)
    @test Array(select(dj, [3, 1]; each = 2).history) == blocks.history

    # Groups of two strata stay together when states are joined: the
    # strata of the first values, then those of the second.
    beds(C) = Depletion(
        C, Truncate(; into = :O, overflow = ToStratum()); pools = (:O,)
    )
    rb = Recurrence(G0; modifiers = (beds(3.0), Depletion(1000.0)))
    a = rb(R; history = H, stop = A, record = Resume()).state
    b = rb(Rb; history = Hb, stop = A, record = Resume()).state
    ya, yb = rb(R; state = a), rb(Rb; state = b)
    order(x, y) = vcat(x[1:2, :], y[1:1, :], x[3:4, :], y[2:2, :])
    @test rb(order(R, Rb); state = vcat(a, b)) ≈ order(ya, yb)

    later = r(R; history = H, stop = A + 1, record = Resume()).state
    sooner = r(R; history = H, stop = A, record = Resume()).state
    @test_throws "same time" vcat(sooner, later)
    one = Recurrence(G0)(
        R[1, :]; history = H[1, :], stop = A, record = Resume()
    )
    @test_throws "single series" vcat(one.state, one.state)
end
