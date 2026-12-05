# PACKAGE-OWNED — scaffold writes this once and never overwrites it.
#
# Per-backend AD gradient test items. Each backend is its own `@testitem`,
# tagged so the per-backend CI can select it with a tag filter (e.g. `julia
# test/ad/runtests.jl enzyme_reverse`). Harness wiring lives in the managed
# `setup.jl`; the SCENARIOS come from the package's own `ADFixtures`
# registry, and the entrywise checks from `checks.jl`. This starter seed
# covers every backend the kit knows about; add or trim backends and
# categories to match the package afterwards.

@testitem "ForwardDiff gradients" tags = [:ad, :forwarddiff] setup = [ADHelpers, GradientChecks] begin
    test_gradients("ForwardDiff"; category = :rules)
end

@testitem "ReverseDiff (tape) gradients" tags = [:ad, :reversediff] setup = [ADHelpers, GradientChecks] begin
    test_gradients("ReverseDiff (tape)"; category = :rules)
end

@testitem "ReverseDiff (compiled) gradients" tags = [:ad, :reversediff_compiled] setup = [ADHelpers, GradientChecks] begin
    test_gradients("ReverseDiff (compiled)"; category = :rules)
end

# Recording at zero totals must replay at positive ones, so the floor under
# a `Normalised` kernel's total cannot branch on the total.
@testitem "A compiled tape recorded at a zero total replays at a positive one" tags = [:ad, :reversediff_compiled] begin
    using ComposableRecurrences
    using ForwardDiff: ForwardDiff
    using ReverseDiff: ReverseDiff
    CR = ComposableRecurrences
    L, T = 4, 9
    primary = CR.Primary()
    # A table's increments, and a kernel computed entry by entry.
    table(θ) = CR.Increments(TimeVarying(reshape(θ, L, T), primary))
    walked(θ) = CR.Derived(*, θ[1:L], TimeVarying(θ[(L + 1):(2L + T)]))
    kernel(x) = TimeVarying(CR.Normalised(x), primary)
    losses = (
        θ -> sum(sin, Convolution(kernel(table(θ)))(1:T)),
        θ -> sum(sin, transpose(Convolution(kernel(table(θ))))(1:T)),
        θ -> sum(sin, Convolution(kernel(walked(θ)))(1:T)),
        θ -> sum(sin, CR.kernel_weights(kernel(table(θ)), T)),
    )
    θ = vec([0.1 * l + 0.02 * sin(t + l) for l in 1:L, t in 1:T])
    @testset "loss $i" for (i, loss) in enumerate(losses)
        tape = ReverseDiff.compile(ReverseDiff.GradientTape(loss, zero(θ)))
        g = ReverseDiff.gradient!(similar(θ), tape, θ)
        ref = ForwardDiff.gradient(loss, θ)
        @test all(isapprox.(g, ref; rtol = 1.0e-8, atol = 1.0e-12))
    end
end

@testitem "Enzyme forward gradients" tags = [:ad, :enzyme, :enzyme_forward] setup = [ADHelpers, GradientChecks] begin
    test_gradients("Enzyme forward"; category = :rules)
end

# One item per slice of the scenarios and backend; the fixtures item below
# checks that there is one for each of `ADFixtures.REVERSE_SLICES` and that
# the slices cover every scenario once.
# Tagged `compat_floor`, so the Threads workflow runs them on Julia 1.12.
@testitem "Enzyme reverse gradients, and every scenario fires its rule and no twin does (slice 1 of 4)" tags = [:ad, :enzyme, :enzyme_reverse, :compat_floor] setup = [ADHelpers, GradientChecks] begin
    test_reverse_slice("Enzyme reverse", 1)
end

@testitem "Enzyme reverse gradients, and every scenario fires its rule and no twin does (slice 2 of 4)" tags = [:ad, :enzyme, :enzyme_reverse, :compat_floor] setup = [ADHelpers, GradientChecks] begin
    test_reverse_slice("Enzyme reverse", 2)
end

@testitem "Enzyme reverse gradients, and every scenario fires its rule and no twin does (slice 3 of 4)" tags = [:ad, :enzyme, :enzyme_reverse, :compat_floor] setup = [ADHelpers, GradientChecks] begin
    test_reverse_slice("Enzyme reverse", 3)
end

@testitem "Enzyme reverse gradients, and every scenario fires its rule and no twin does (slice 4 of 4)" tags = [:ad, :enzyme, :enzyme_reverse, :compat_floor] setup = [ADHelpers, GradientChecks] begin
    test_reverse_slice("Enzyme reverse", 4)
end

@testitem "Mooncake reverse gradients, and every scenario fires its rule and no twin does (slice 1 of 4)" tags = [:ad, :mooncake, :mooncake_reverse] setup = [ADHelpers, GradientChecks] begin
    test_reverse_slice("Mooncake reverse", 1)
end

@testitem "Mooncake reverse gradients, and every scenario fires its rule and no twin does (slice 2 of 4)" tags = [:ad, :mooncake, :mooncake_reverse] setup = [ADHelpers, GradientChecks] begin
    test_reverse_slice("Mooncake reverse", 2)
end

@testitem "Mooncake reverse gradients, and every scenario fires its rule and no twin does (slice 3 of 4)" tags = [:ad, :mooncake, :mooncake_reverse] setup = [ADHelpers, GradientChecks] begin
    test_reverse_slice("Mooncake reverse", 3)
end

@testitem "Mooncake reverse gradients, and every scenario fires its rule and no twin does (slice 4 of 4)" tags = [:ad, :mooncake, :mooncake_reverse] setup = [ADHelpers, GradientChecks] begin
    test_reverse_slice("Mooncake reverse", 4)
end

@testitem "Mooncake forward gradients" tags = [:ad, :mooncake, :mooncake_forward] setup = [ADHelpers, GradientChecks] begin
    test_gradients("Mooncake forward"; category = :rules)
end

# The ForwardDiff reference every backend is checked against matches
# central differences, so a wrong reference cannot pass every backend. Each
# entry is checked to the differences' precision.
@testitem "ForwardDiff reference against central differences" tags = [:ad, :forwarddiff] setup = [ADHelpers, GradientChecks] begin
    scens = ADFixtures.scenarios(;
        with_reference = true, category = :rules, dynamic = true
    )
    @testset "$(s.name)" for s in scens
        @test isempty(differing_entries(s.f, s.x, s.res1; rtol = 1.0e-5))
    end
end

# The backends without a rule of their own run the scenarios without their
# twins, so these two twins run the `NoAdjoint` wrapper's own call and its
# `contributions` method there.
@testitem "Without a rule: the NoAdjoint wrapper's own calls" tags = [:ad, :forwarddiff, :reversediff, :reversediff_compiled, :enzyme, :enzyme_forward, :mooncake, :mooncake_forward] setup = [ADHelpers, GradientChecks, JobBackends] begin
    twins = ("NoAdjoint Recurrence renewal", "NoAdjoint Convolution lag contributions")
    scens = filter(
        s -> s.name in twins,
        ADFixtures.scenarios(; with_reference = true, dynamic = true)
    )
    @test length(scens) == length(twins)
    names = job_backends(
        :forwarddiff => "ForwardDiff",
        :reversediff => "ReverseDiff (tape)",
        :reversediff_compiled => "ReverseDiff (compiled)",
        :enzyme_forward => "Enzyme forward",
        :mooncake_forward => "Mooncake forward",
    )
    backends = [b.backend for b in ADFixtures.backends() if b.name in names]
    rtol = ADFixtures.GRADIENT_RTOL
    DIT.test_differentiation(
        backends, scens; correctness = true, type_stability = :none,
        logging = false, rtol, atol = 0.0
    )
    @testset "$(s.name) on $(nameof(typeof(b))), entry by entry" for s in scens, b in backends
        @test all(g -> entrywise(g, s.res1; rtol), gradients(s, b))
    end
end

# A benchmark times a scenario's own function. Reached through the tests'
# dynamic call, a backend pays a run-time lookup of a microsecond or more,
# so the timing code refuses such a function and the registry hands one
# out only when asked.
@testitem "Benchmarks call each scenario and matrix case directly" tags = [:ad, :forwarddiff] begin
    using ADFixtures
    using ADFixtures: MatrixCases, has_barrier, direct_call
    direct = ADFixtures.scenarios()
    dynamic = ADFixtures.scenarios(; dynamic = true)
    @test [s.name for s in direct] == [s.name for s in dynamic]
    @test !any(s -> has_barrier(s.f), direct)
    @test all(s -> has_barrier(s.f), dynamic)
    # A direct call is inferred, so no dynamic call hides at its top, and
    # the dynamic one is the same function behind the barrier. Two scenarios
    # are not inferred by design: one chooses its modifier's type at run
    # time, and one reads its outputs by name from a record.
    uninferred = [
        prefix * name for prefix in ("", "NoAdjoint ") for name in (
                "Recurrence modifier chosen at run time",
                "Recurrence pressure and a named trace read from one record",
            )
    ]
    inferred(s) = isconcretetype(Base.promote_op(s.f, typeof(s.x)))
    @test sort!([s.name for s in direct if !inferred(s)]) == sort!(uninferred)
    @test all(d -> Base.promote_op(d.f, typeof(d.x)) === Any, dynamic)
    @test all(((s, d),) -> d.f.f === s.f, zip(direct, dynamic))
    @test all(s -> direct_call(s.f) === s.f, direct)
    barrier = first(dynamic).f
    @test_throws ArgumentError direct_call(barrier)
    # A function that holds one reaches it too.
    @test_throws ArgumentError direct_call(abs ∘ barrier)
    @test_throws ArgumentError direct_call(Base.Fix1(map, barrier))
    @test_throws ArgumentError direct_call(Base.Fix1(map, (abs, barrier)))
    @test_throws ArgumentError direct_call(Base.Fix2(map, (; f = barrier)))
    for c in MatrixCases.CASES, z in MatrixCases.sizes(c, "ci")
        for arm in MatrixCases.arms(c)
            MatrixCases.available(c, arm) || continue
            @test !has_barrier(first(MatrixCases.build(c, z, arm)))
        end
    end
end

# The default test suite runs its registry checks on the scenarios of
# `ADFixtures.COVER`. A scenario added with a kind of piece no scenario there
# holds fails here until the cover names one that does.
@testitem "The registry's covering scenarios hold every kind of piece" tags = [:ad, :forwarddiff] begin
    using ADFixtures
    @test isempty(ADFixtures.uncovered_pieces())
end
# Add latent (or other) scenario groups as the package needs, e.g.:
# @testitem "ForwardDiff gradients (latent)" tags = [:ad, :forwarddiff] setup = [ADHelpers] begin
#     test_working_backend("ForwardDiff"; category = :latent)
# end

# The registry leaves out scenarios and matrix cases whose features the loaded
# version lacks, for the benchmark history on older releases. On the current
# version nothing may be left out, so a misspelt requirement fails here. The
# reverse-mode tags run it on Julia 1.12 in the AD versions workflow,
# where a probe that throws there would drop its scenarios. No scenario is
# skipped, and each broken or plain entry names a backend and a scenario that
# exist, so a renamed scenario cannot leave an entry that no longer applies.
@testitem "AD fixtures need only features this version has, skip nothing and name real scenarios" tags = [:ad, :forwarddiff, :enzyme_reverse, :mooncake_reverse] begin
    using ADFixtures
    using ADFixtures: MatrixCases
    @test isempty(ADFixtures.unsupported_scenarios())
    @test all(MatrixCases.available(c, arm) for c in MatrixCases.CASES for arm in MatrixCases.arms(c))
    @test MatrixCases.LOCAL_CASES ⊆ Set(c.name for c in MatrixCases.CASES)
    @test length(ADFixtures.scenarios()) == 2 * length(ADFixtures._SCENARIOS)
    # The forward modes, ForwardDiff and ReverseDiff test the scenarios
    # without their twins.
    rules = ADFixtures.scenarios(; category = :rules)
    @test length(rules) == length(ADFixtures._SCENARIOS)
    @test all(s -> !startswith(s.name, "NoAdjoint"), rules)
    @test all(isempty, values(ADFixtures.backend_skip_scenarios()))
    # Each reverse backend has one item per slice, and its slices hold every
    # scenario it checks once.
    n = ADFixtures.REVERSE_SLICES
    reverse = ("Enzyme reverse", "Mooncake reverse")
    @test ADFixtures.slice_items("scenarios.jl", "test_reverse_slice") ==
        Dict(name => collect(1:n) for name in reverse)
    for name in reverse, precision in (:double, :single)
        kw = (; category = :marginal, precision, backend = name)
        whole = [s.name for s in ADFixtures.scenarios(; kw...)]
        sliced = [
            s.name for k in 1:n
                for s in ADFixtures.scenarios(; kw..., slice = (k, n))
        ]
        @test sort(sliced) == sort(whole)
    end
    @test_throws ArgumentError ADFixtures.scenarios(; slice = (n + 1, n))
    # Each `test_adjoint` backend has one item per slice.
    @test ADFixtures.slice_items("adjoints.jl", "test_adjoint_slice") == Dict(
        name => collect(1:ADFixtures.ADJOINT_SLICES) for name in reverse
    )
    # A backend's scenarios drop only the twins of the scenarios that take
    # plain AD there by design, and keep those scenarios.
    for (backend, plain) in ADFixtures.backend_plain_scenarios()
        kept = Set(s.name for s in ADFixtures.scenarios(; backend))
        @test setdiff(Set(s.name for s in ADFixtures.scenarios()), kept) ==
            Set("NoAdjoint " .* plain)
        @test plain ⊆ kept
    end
    names = Set(s.name for s in ADFixtures.scenarios())
    # A list may name a backend these jobs do not load, as Reactant.
    backends = ADFixtures.backend_names()
    @test Set(ADFixtures.broken_scenario_names()) ⊆ names
    lists = (
        ADFixtures.backend_broken_scenarios(),
        ADFixtures.backend_plain_scenarios(),
        ADFixtures.direct_compile_failures(),
        ADFixtures.benchmark_crashes(),
    )
    # The benchmarks leave out a scenario whose repeated gradients crash,
    # while the tests, which take one gradient, still run it: the skip
    # lists, which the tests read, are empty above.
    views = "Convolution ragged kernel of views into the parameters"
    for name in (views, "NoAdjoint " * views)
        @test ADFixtures.exclusion_reason(name, "Enzyme forward") !== nothing
    end
    for list in lists
        for (backend, entries) in list
            @test backend in backends
            @test entries ⊆ names
        end
    end
end
