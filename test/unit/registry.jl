# Checks that run across the scenario registry (`ADFixtures.calls`): each is
# written once on a call `(op, args)` and applied to every model the AD
# backends differentiate. The rule's reverse pass is checked against
# ForwardDiff, a run resumed part-way against the whole run, and the
# forward run and the rule's passes on JLArrays against the host.

@testsnippet RegistryChecks begin
    using ADFixtures: ADFixtures
    using ComposableRecurrences
    using JLArrays: JLArrays, JLArray, JLSparseMatrixCSC, JLSparseMatrixCSR
    using Test
    include(joinpath(@__DIR__, "..", "registry", "checks.jl"))
    JLArrays.allowscalar(false)

    const SLICES = 4
    const CSR = ToDevice(JLArray, JLSparseMatrixCSR)
    const CSC = ToDevice(JLArray, JLSparseMatrixCSC)

    # The scenario a call belongs to.
    scenario(name) = first(split(name, " (call "))
    # The scenarios that take plain AD by design, on every backend.
    const PLAIN = ADFixtures.backend_plain_scenarios()["Enzyme reverse"]

    # On a device these calls run forward and take plain AD: the rule's
    # reverse pass of a returned state, of lag contributions and of a
    # sparse route reads on the host.
    const DEVICE_PLAIN = Set(
        [
            "Recurrence returning its state",
            "Recurrence returning its state after its seed",
            "Convolution lag contributions",
            "Convolution lag contributions by input time",
            "Convolution lag contributions of a kernel from a calendar hazard (call 2)",
            "Recurrence routes, dense and sparse",
            "Recurrence routes in a buffer deeper than the kernels",
        ]
    )
    # These refuse a device when they are moved, each with the message that
    # says what to do instead.
    const CHANGE_POINTS = "given by change points runs on the host"
    const LAG_MAPS = "Increments or Normalised fills on the host"
    const DEVICE_REFUSED = Dict(
        "Convolution Primary kernel from change points" => CHANGE_POINTS,
        "Convolution kernel from a held hazard given by change points" => CHANGE_POINTS,
        "Convolution kernel from change points with history" => CHANGE_POINTS,
        "Recurrence Primary per-stratum kernel from change points" => CHANGE_POINTS,
        "Recurrence coupling from change points" => CHANGE_POINTS,
        "Recurrence kernel from change points" => CHANGE_POINTS,
        "Recurrence kernel shortened by a survival on change points" => CHANGE_POINTS,
        "Recurrence modifier without a pullback, parameter from change points" =>
            CHANGE_POINTS,
        "Recurrence parameters from change points" => CHANGE_POINTS,
        "Convolution increments of a table per stratum" => LAG_MAPS,
        "Convolution lag contributions of a kernel from a calendar hazard" => LAG_MAPS,
        "Convolution transpose of normalised increments of a table" => LAG_MAPS,
    )
    # The fixtures' user types here are written for host arrays: they hold
    # arrays with no rule to move them, or index them one entry at a time.
    # A user type runs on a device by its own `Adapt` rule and broadcasts,
    # which `test/unit/pure_step.jl` checks.
    const HOST_FIXTURES = Set(
        [
            "Recurrence blockwise modifier without a pullback",
            "Recurrence checked at the call",
            "Recurrence modifier with a vector field read by time",
            "Recurrence per-stratum modifier without a pullback",
            "Recurrence pointwise modifier with an Init without a pullback",
            "Recurrence user coupling holding a matrix",
            "Recurrence whole-step modifier branching at a tie (occupancy)",
            "Recurrence whole-step modifier branching at a tie over five steps (occupancy)",
            "Recurrence whole-step modifier declared linear",
            "Recurrence whole-step modifier holding a vector",
            "Recurrence whole-step modifier reading a vector by time",
            "Recurrence routes with a user coupling without a pullback",
            "Recurrence user coupling across 30 strata",
            "Recurrence user coupling without a pullback",
            "Recurrence user traces on groups and over the whole step",
            "Recurrence whole-step modifier without a pullback",
        ]
    )

    # The rule's reverse pass of the call against ForwardDiff, or that the
    # call takes plain AD where its scenario does by design.
    function test_rule(c)
        rule = takes_rule(c.op, c.args)
        @test rule == !(scenario(c.name) in PLAIN)
        rule || return nothing
        rtol = c.single ? ADFixtures.FLOAT32_RTOL : ADFixtures.RULE_RTOL
        @test pullback_matches(c.op, c.args...; rtol)
        return nothing
    end

    # A recurrence stopped part-way and resumed gives the whole run.
    function test_resumed(c)
        c.op isa CR.Recurrence || return nothing
        rtol = c.single ? 1.0e-4 : 1.0e-10
        @test resumes(resumed_run(c.op, c.args); rtol)
        return nothing
    end

    # The call on the device `to` against the host: refused with its
    # message, or the same values on device arrays and, where the call
    # takes the rule there, the same cotangents; a recurrence also resumes
    # from a state held on the device.
    function test_device(to, c)
        if haskey(DEVICE_REFUSED, c.name)
            @test_throws DEVICE_REFUSED[c.name] moved(to, c.op)
            return nothing
        elseif c.name in HOST_FIXTURES
            @test_throws Exception device_run(to, c.op, c.args)
            return nothing
        end
        rtol = c.single ? ADFixtures.FLOAT32_RTOL : ADFixtures.RULE_RTOL
        run = device_run(to, c.op, c.args; rtol)
        @test run.values
        @test run.arrays
        @test run.rule == !(c.name in DEVICE_PLAIN)
        run.rule && @test run.cotangents
        c.op isa CR.Recurrence || return nothing
        parts = resumed_run(moved(to, c.op), adapt(to, c.args))
        @test on_device(to, parts.state)
        @test resumes(parts; rtol = c.single ? 1.0e-4 : 1.0e-10)
        @test agree(parts.whole, first(CR._run_forward(c.op, c.args...)); rtol)
        return nothing
    end

    # Slice `k` of the registry through the three checks.
    function test_registry_slice(k)
        for c in ADFixtures.calls(; slice = (k, SLICES))
            @testset "$(c.name)" begin
                @testset "rule" test_rule(c)
                @testset "resumed" test_resumed(c)
                @testset "JLArrays" test_device(CSR, c)
            end
        end
        return nothing
    end
end

# Every scenario is read as a call but those the registry lists, and every
# name in the lists below is a call, so a renamed scenario cannot leave an
# entry that no longer applies.
@testitem "Registry: every scenario is read as a call, and the lists name calls" setup = [RegistryChecks] begin
    calls = ADFixtures.calls()
    names = Set(c.name for c in calls)
    scenarios = Set(first(e) for e in ADFixtures._SCENARIOS)
    @test ADFixtures.UNREACHED ⊆ scenarios
    @test Set(scenario.(names)) == setdiff(scenarios, ADFixtures.UNREACHED)
    @test DEVICE_PLAIN ⊆ names
    @test keys(DEVICE_REFUSED) ⊆ names
    @test HOST_FIXTURES ⊆ names
    @test isdisjoint(DEVICE_PLAIN, HOST_FIXTURES)
    @test isdisjoint(keys(DEVICE_REFUSED), HOST_FIXTURES)
    sliced = [
        c.name for k in 1:SLICES for c in ADFixtures.calls(; slice = (k, SLICES))
    ]
    @test sort(sliced) == sort(collect(names))
    # Each call says which kinds of piece it exercises.
    @test "Depletion" in ADFixtures.pieces(
        only(c.op for c in calls if c.name == "Recurrence strata, coupling and depletion")
    )
end

@testitem "Registry (slice 1 of 4): the rule against ForwardDiff, a resumed run, and JLArrays against the host" setup = [RegistryChecks] begin
    test_registry_slice(1)
end
@testitem "Registry (slice 2 of 4): the rule against ForwardDiff, a resumed run, and JLArrays against the host" setup = [RegistryChecks] begin
    test_registry_slice(2)
end
@testitem "Registry (slice 3 of 4): the rule against ForwardDiff, a resumed run, and JLArrays against the host" setup = [RegistryChecks] begin
    test_registry_slice(3)
end
@testitem "Registry (slice 4 of 4): the rule against ForwardDiff, a resumed run, and JLArrays against the host" setup = [RegistryChecks] begin
    test_registry_slice(4)
end

# A device sparse matrix in CSC form is stored in CSR form, as a coupling
# and as a route's coupling, so the scenarios with a sparse matrix give the
# host's values and cotangents from either form.
@testitem "Registry on JLArrays: a sparse matrix moved in CSC form" setup = [RegistryChecks] begin
    using SparseArrays: SparseMatrixCSC
    sparse_calls = filter(ADFixtures.calls()) do c
        "SparseMatrixCSC" in ADFixtures.pieces(c.op) &&
            !(c.name in HOST_FIXTURES) && !haskey(DEVICE_REFUSED, c.name)
    end
    @test length(sparse_calls) >= 4
    for c in sparse_calls
        @testset "$(c.name)" test_device(CSC, c)
    end
end
