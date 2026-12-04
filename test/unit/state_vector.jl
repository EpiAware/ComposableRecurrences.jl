# A state as one flat vector and back: the layout, the round trip and the
# time, for each layout a modifier's state takes, on the host and on a
# device.

@testitem "A state is one vector, each stratum's outputs then each modifier's state" setup = [SelectCases] begin
    using JLArrays: JLArrays, JLArray
    JLArrays.allowscalar(false)
    function move_state(x)
        return CR.State(
            JLArray(collect(x.history)), map(JLArray, x.states), x.t, x.widths
        )
    end
    @testset "$name" for (name, case) in CASES
        r = case(identity)
        state = r(R; history = H, stop = A, record = Resume()).state
        x = vec(state)
        D = size(state.history, 2)
        @test length(x) == length(state) ==
            S * D + sum(length, state.states; init = 0)
        @test reshape(x[1:(S * D)], D, S) == permutedims(state.history)
        @test x[(S * D + 1):end] == reduce(vcat, state.states; init = Float64[])
        # The state rebuilt from the vector resumes as the state does.
        again = CR.State(state, x)
        @test again.t == state.t
        @test r(R; state = again) == r(R; state)
        # Time is not in the vector, so the caller sets it.
        later = CR.State(state, x; t = state.t + 2)
        @test later.t == state.t + 2
        @test vec(later) == x
        # Any vector of the state's length, of any number type.
        ramp = range(1.0, 2.0; length = length(x))
        @test vec(CR.State(state, ramp)) == collect(ramp)
        @test eltype(vec(CR.State(state, Float32.(x)))) == Float32
        @test_throws DimensionMismatch CR.State(state, x[2:end])
        # On a device the vector and the state rebuilt from it stay there.
        on_device = move_state(state)
        xd = vec(on_device)
        @test xd isa JLArray
        @test length(on_device) == length(xd) == length(x)
        @test Array(xd) == x
        @test Array(vec(CR.State(on_device, xd))) == x
    end
end

@testitem "A state with no outputs keeps its strata through its vector" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    r = Recurrence(Float64[])
    o = r(ones(2, 8); history = ones(2, 3), stop = 3, record = CR.Resume())
    @test size(o.state.history) == (2, 0)
    again = CR.State(o.state, vec(o.state))
    @test size(again.history) == (2, 0)
    @test r(ones(2, 8); state = again) == r(ones(2, 8); state = o.state)
end
