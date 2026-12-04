# advance!: a state stepped in its own buffer, and a state as one flat
# vector. Each is checked against the single run and the resumed call, for
# each layout a modifier's state takes, on the host and on a device.

@testsnippet AdvanceRuns begin
    # The outputs of `r` run a chunk at a time with `advance!` from the
    # state before time 1, with `between` applied to the state after each
    # chunk, and the state after the last.
    function advanced(r, gain, history, lengths; between = identity)
        state = r(gain; history, stop = 0, record = CR.Resume()).state
        parts = map(lengths) do n
            out = CR.advance!(r, state, gain; stop = state.t + n - 1)
            state = between(out.state)
            Array(out.y)
        end
        return reduce(hcat, parts), state
    end
    # A state through its flat vector and back.
    flat(state) = CR.State(state, vec(state); t = state.t)
    reselected(state) = select(state, collect(axes(state.history, 1)))
end

@testitem "advance! runs the steps of the single run, a step or a chunk at a time" setup = [SelectCases, AdvanceRuns] begin
    @testset "$name" for (name, case) in CASES
        r = case(identity)
        final = r(R; history = H, record = Resume()).state
        for lengths in (fill(1, T), [2, 1, 4, 2], [T])
            y, state = advanced(r, R, H, lengths)
            @test y ≈ whole(case)
            @test state.t == T + 1
            @test vec(state) ≈ vec(final)
        end
        # A state selected in place, or passed through its vector, steps on.
        for between in (reselected, flat, reselected ∘ flat)
            y, state = advanced(r, R, H, fill(1, T); between)
            @test y ≈ whole(case)
            @test vec(state) ≈ vec(final)
        end
        # The outputs, pressure and state of the resumed call.
        a = r(R; history = H, stop = A, record = Resume())
        want = r(
            R; state = a.state, stop = A + 2,
            record = (Resume(), CR.Pressure())
        )
        got = CR.advance!(r, a.state, R; stop = A + 2, record = CR.Pressure())
        @test got.y == want.y
        @test got.pressure == want.pressure
        @test vec(got.state) == vec(want.state)
        @test got.state.t == want.state.t
    end
    # A modifier's trace comes back beside them.
    r = Recurrence(G0; modifiers = (Depletion(PerStratum(POP)),))
    a = r(R; history = H, stop = A, record = Resume())
    want = r(R; state = a.state, stop = A + 2, record = CR.Trace())
    got = CR.advance!(r, a.state, R; stop = A + 2, record = CR.Trace())
    @test got.trace == want.trace
    @test_throws "record takes" CR.advance!(r, got.state, R; record = :trace)
end

@testitem "advance! runs on a device as on the host" setup = [SelectCases, AdvanceRuns] begin
    using JLArrays: JLArrays, JLArray
    JLArrays.allowscalar(false)
    move(x::AbstractArray{<:AbstractFloat}) = JLArray(x)
    move(x::AbstractArray) = x
    move(x) = Adapt.adapt(JLArray, x)
    @testset "$name" for (name, case) in CASES
        r = move(case(identity))
        for between in (identity, flat, s -> select(s, JLArray(collect(1:S))))
            y, state = advanced(r, move(R), move(H), [1, 1, 3, 4]; between)
            @test y ≈ whole(case)
            @test vec(state) isa JLArray
        end
    end
end

@testitem "advance! writes in the state's own buffer, and beside no array of the caller's" setup = [SelectCases] begin
    buffer(state) = parent(parent(state.history))
    r = Recurrence(G0; modifiers = (Depletion(PerStratum(POP)),))
    state = r(R; history = H, stop = 0, record = Resume()).state
    # The first step moves the state to a buffer with rows free, and the
    # steps after it write there.
    first_step = CR.advance!(r, state, R).state
    pool = only(first_step.states)
    next = CR.advance!(r, first_step, R).state
    @test buffer(next) === buffer(first_step)
    @test only(next.states) === pool
    # A selected state has the row its next step fills.
    picked = select(next, [2, 2, 4, 1])
    stepped = CR.advance!(r, picked, R[[2, 2, 4, 1], :]).state
    @test buffer(stepped) === buffer(picked)
    # The call that resumes writes in neither the buffer nor the pools.
    state = r(R; history = H, stop = 2, record = Resume()).state
    before = (copy(buffer(state)), copy(only(state.states)))
    again = r(R; state, stop = 3, record = Resume())
    @test buffer(again.state) !== buffer(state)
    @test (buffer(state), only(state.states)) == before
    @test r(R; state, stop = 3) == again.y
    # `advance!` uses up the state it steps, so a copy taken through its
    # vector resumes as the state did before the step.
    owned = CR.advance!(r, next, R).state
    kept = CR.State(owned, vec(owned))
    want = r(R; state = owned, stop = owned.t + 1)
    CR.advance!(r, owned, R; stop = owned.t + 1)
    @test buffer(kept) !== buffer(owned)
    @test r(R; state = kept, stop = kept.t + 1) == want
    # The state of a rule's forward pass shares its arrays with the cache
    # the reverse pass reads, so a step from it writes in neither.
    (_, shared), cache = CR._run_forward(
        CR._WithState(r), R, nothing, H, nothing, 1, 2
    )
    kept = (copy(cache.H), map(copy, cache.states))
    @test CR.advance!(r, shared, R).y == r(R; history = H, stop = 3)[:, 3:3]
    @test (cache.H, cache.states) == kept
    # A state built on a caller's arrays steps in a buffer of its own, in
    # each layout a history takes.
    M = hcat(H, fill(-1.0, S, 4))
    pools = copy(POP)
    made = CR.State(view(M, :, 1:3), (pools,), 1, (1,))
    out = CR.advance!(r, made, R; stop = 2)
    @test out.y == r(R; history = H, stop = 2)
    @test M == hcat(H, fill(-1.0, S, 4))
    @test pools == POP
    Mt = vcat(permutedims(H), fill(-1.0, 4, S))
    made = CR.State(transpose(view(Mt, 1:3, :)), (copy(POP),), 1, (1,))
    @test CR.advance!(r, made, R; stop = 2).y == r(R; history = H, stop = 2)
    @test Mt == vcat(permutedims(H), fill(-1.0, 4, S))
    one = Recurrence(G0)
    v = vcat(H[1, :], fill(-1.0, 4))
    made = CR.State(view(v, 1:3), (), 1, ())
    @test CR.advance!(one, made, R[1, :]; stop = 2).y ==
        one(R[1, :]; history = H[1, :], stop = 2)
    @test v == vcat(H[1, :], fill(-1.0, 4))
end

@testitem "advance! is inferred, and steps one series and dual numbers" setup = [SelectCases, AdvanceRuns] begin
    using ForwardDiff: ForwardDiff
    using Test: @inferred
    r = Recurrence(G0; modifiers = (Depletion(PerStratum(POP)),))
    state = r(R; history = H, stop = 0, record = Resume()).state
    out = @inferred CR.advance!(r, state, R)
    @test @inferred(CR.advance!(r, out.state, R)).state isa typeof(state)
    @test @inferred(select(out.state, [1, 2, 3, 4])) isa typeof(state)
    @test @inferred(flat(state)) isa typeof(state)
    # One series, whose history has no strata axis.
    one = Recurrence(G0; modifiers = (Depletion(80.0),))
    y, last_state = advanced(one, R[1, :], H[1, :], fill(1, T); between = flat)
    @test vec(y) ≈ one(R[1, :]; history = H[1, :])
    @test length(last_state) == 4
    # A gradient through the steps is that of the single run.
    function stepped(θ)
        y, state = advanced(r, θ .* R, θ .* H, fill(1, T); between = flat)
        return sum(abs2, y) + sum(vec(state))
    end
    function single(θ)
        out = r(θ .* R; history = θ .* H, record = Resume())
        return sum(abs2, out.y) + sum(vec(out.state))
    end
    @test ForwardDiff.derivative(stepped, 1.1) ≈
        ForwardDiff.derivative(single, 1.1)
    # A state of floats steps on with a gain of dual numbers.
    state = r(R; history = H, stop = 2, record = Resume()).state
    d = ForwardDiff.Dual(1.0, 1.0)
    @test CR.advance!(r, state, d .* R).y ==
        r(d .* R; state, stop = 3)
end

@testitem "A rule's forward pass on a buffer held strata × time returns the plain run's state" setup = [SelectCases] begin
    # A fixed kernel of few lags over strata, with no modifiers, keeps its
    # cache's buffer strata × time; the state moves out of it, so it has the
    # plain run's type, as an AD rule must return.
    r = Recurrence([0.5, 0.3])
    h = H[:, 2:3]
    (_, shared), cache = CR._run_forward(
        CR._WithState(r), R, nothing, h, nothing, 1, 2
    )
    @test cache.major
    plain = r(R; history = h, stop = 2, record = Resume()).state
    @test shared.history == plain.history
    @test typeof(shared) == typeof(plain)
    @test shared.t == plain.t
    kept = copy(cache.H)
    @test CR.advance!(r, shared, R).y == r(R; history = h, stop = 3)[:, 3:3]
    @test r(R; state = shared, stop = 4) == r(R; history = h, stop = 4)[:, 3:4]
    @test cache.H == kept
end
