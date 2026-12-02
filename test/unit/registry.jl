# Checks that run across the scenario registry (`ADFixtures.calls`): each is
# written once on a call `(op, args)` and applied to the models the AD
# backends differentiate. The rule's reverse pass is checked against
# ForwardDiff, a run resumed part-way against the whole run, and the
# forward run and the rule's passes on JLArrays against the host.
#
# Each call compiles afresh, so these items run the scenarios of
# `ADFixtures.COVER`, which between them hold every kind of piece in the
# registry; the ForwardDiff AD job checks that they still do. With
# `CR_REGISTRY=full` in the environment they run every scenario, as the
# device jobs do (`test/device/registry.jl`).

@testsnippet RegistryChecks begin
    # `test/ADFixtures` is not a dependency of the test environment; it is
    # loaded by path.
    fixtures = joinpath(@__DIR__, "..", "ADFixtures")
    fixtures in LOAD_PATH || push!(LOAD_PATH, fixtures)
    using ADFixtures: ADFixtures
    using ComposableRecurrences
    using JLArrays: JLArrays, JLArray, JLSparseMatrixCSC, JLSparseMatrixCSR
    using Test
    include(joinpath(@__DIR__, "..", "registry", "rule.jl"))
    include(joinpath(@__DIR__, "..", "registry", "device.jl"))
    include(joinpath(@__DIR__, "..", "registry", "tests.jl"))
    JLArrays.allowscalar(false)

    const SLICES = 2
    const NAMES = get(ENV, "CR_REGISTRY", "") == "full" ? nothing : ADFixtures.COVER
    const CSR = ToDevice(JLArray, JLSparseMatrixCSR)
    const CSC = ToDevice(JLArray, JLSparseMatrixCSC)

    # Slice `k` of the registry through the three checks.
    function test_registry_slice(k)
        for c in ADFixtures.calls(; names = NAMES, slice = (k, SLICES))
            @testset "$(c.name)" begin
                @testset "rule" test_rule(c)
                @testset "resumed" test_resumed(c)
                @testset "JLArrays" test_device(CSR, c)
            end
        end
        return nothing
    end
end

# Every name in the lists is a call of a scenario, so a renamed scenario
# cannot leave an entry that no longer applies. The scenarios are not run
# here.
@testitem "Registry: the lists name scenarios the registry holds" setup = [RegistryChecks] begin
    scenarios = [first(e) for e in ADFixtures._SCENARIOS]
    @test ADFixtures.UNREACHED ⊆ scenarios
    listed = union(DEVICE_PLAIN, keys(DEVICE_REFUSED), keys(HOST_FIXTURES))
    @test scenario.(listed) ⊆ setdiff(scenarios, ADFixtures.UNREACHED)
    @test isdisjoint(DEVICE_PLAIN, keys(HOST_FIXTURES))
    @test isdisjoint(DEVICE_PLAIN, keys(DEVICE_REFUSED))
    @test isdisjoint(keys(DEVICE_REFUSED), keys(HOST_FIXTURES))
    # One item below for each slice.
    @test SLICES == 2
    # Loaded by path, the registry takes its dependencies from the test
    # environment, which must therefore declare each of them.
    deps(dir) = keys(Base.parsed_toml(joinpath(dir, "Project.toml"))["deps"])
    tests = joinpath(@__DIR__, "..")
    needed = setdiff(deps(joinpath(tests, "ADFixtures")), ["ComposableRecurrences"])
    @test needed ⊆ deps(tests)
    @test ADFixtures.COVER ⊆ setdiff(scenarios, ADFixtures.UNREACHED)
    @test allunique(ADFixtures.COVER)
    # A call says which kinds of piece it exercises.
    c = only(ADFixtures.calls(; names = ["Recurrence strata, coupling and depletion"]))
    @test ["Depletion", "Floor", "PerStratum", "Recurrence"] ⊆ ADFixtures.pieces(c.op)
end

@testitem "Registry (slice 1 of 2): the rule against ForwardDiff, a resumed run, and JLArrays against the host" setup = [RegistryChecks] begin
    test_registry_slice(1)
end
@testitem "Registry (slice 2 of 2): the rule against ForwardDiff, a resumed run, and JLArrays against the host" setup = [RegistryChecks] begin
    test_registry_slice(2)
end

# A device sparse matrix in CSC form is stored in CSR form, as a coupling
# and as a route's coupling, so the scenarios with a sparse matrix give the
# host's values and cotangents from either form.
@testitem "Registry on JLArrays: a sparse matrix moved in CSC form" setup = [RegistryChecks] begin
    using SparseArrays: SparseMatrixCSC
    names = [
        "Recurrence sparse coupling", "Recurrence trace through a sparse coupling",
        "Recurrence routes, dense and sparse",
        "Recurrence routes in a buffer deeper than the kernels",
    ]
    sparse_calls = ADFixtures.calls(; names)
    @test all(c -> "SparseMatrixCSC" in ADFixtures.pieces(c), sparse_calls)
    @test length(sparse_calls) == length(names)
    for c in sparse_calls
        @testset "$(c.name)" test_device(CSC, c)
    end
end
