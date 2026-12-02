# The benchmark harness scripts, run as a user runs them, on result files
# written here: the verdicts of `benchmark/ab.jl`. No benchmark is timed.

@testsnippet BenchmarkFiles begin
    using ComposableRecurrences
    const BENCH = joinpath(pkgdir(ComposableRecurrences), "benchmark")
    const COLUMNS = [
        "case", "size", "target", "arm", "status", "min_ns", "median_ns",
    ]
    # A `matrix.jl` result file for one target: `cells` maps
    # `(case, arm)` to a time in nanoseconds.
    function write_target(dir, target, cells; head = String[])
        mkpath(dir)
        open(joinpath(dir, "ci-$(replace(target, ' ' => '_')).tsv"), "w") do io
            meta = ["tier=ci", "target=$target", head...]
            foreach(l -> println(io, "# ", l), meta)
            println(io, join(COLUMNS, '\t'))
            for ((case, arm), t) in cells
                status = isnan(t) ? "error" : "ok"
                row = (case, "T200_L20_S1", target, arm, status, t, 1.1 * t)
                println(io, join(row, '\t'))
            end
        end
        return dir
    end
    # A user's shell has no test sandbox: the load path and project that
    # the test runner sets would hide the standard libraries from the child.
    function script(args...)
        env = filter(
            p -> !(first(p) in ("JULIA_LOAD_PATH", "JULIA_PROJECT")), ENV
        )
        cmd = `$(Base.julia_cmd()) --startup-file=no $args`
        return read(setenv(cmd, env), String)
    end
end

@testitem "Benchmarks: a verdict is given only outside the A/A band" tags = [:quality] setup = [
    BenchmarkFiles,
] begin
    out = mktempdir()
    # Three rounds. The two base runs differ by a few percent, which sets
    # the band. `slow` is 30% slower in the candidate in every round,
    # `fast` 30% faster, `flat` moves within the band, and `mixed` moves by
    # more than the band but in both directions.
    jitter = [(1.0, 1.03), (1.02, 0.99), (0.98, 1.01)]
    mixed = [1.3, 0.75, 1.3]
    cases = ["slow", "fast", "flat", "mixed", "other"]
    broken = ("broken", "rule") => 1000.0
    for (r, (j1, j2)) in enumerate(jitter)
        base(j) = Dict(
            broken, (
                ((c, arm) => 1000.0 * j * (arm == "loop" ? 2 : 1))
                    for c in cases for arm in ("rule", "loop")
            )...
        )
        cand = base(1.0)
        cand[("broken", "rule")] = NaN
        cand[("slow", "rule")] *= 1.3
        cand[("fast", "rule")] /= 1.3
        cand[("flat", "rule")] *= 1.01
        cand[("mixed", "rule")] *= mixed[r]
        round = joinpath(out, "round-$r")
        write_target(joinpath(round, "base"), "primal", base(j1))
        write_target(joinpath(round, "cand"), "primal", cand)
        write_target(joinpath(round, "base2"), "primal", base(j2))
    end
    script(
        joinpath(BENCH, "ab.jl"), "--report", "--out=$out", "--base=HEAD",
        "--cand=HEAD"
    )
    rows = map(l -> split(l, '\t'), readlines(joinpath(out, "ab.tsv"))[2:end])
    verdict(comparison, case, arm) = only(
        r[end] for r in rows
            if r[1] == comparison && r[3] == case && r[5] == arm
    )
    @test verdict("revisions", "slow", "rule") == "slower"
    @test verdict("revisions", "fast", "rule") == "faster"
    @test verdict("revisions", "flat", "rule") == "same"
    @test verdict("revisions", "mixed", "rule") == "same"
    @test verdict("revisions", "other", "loop") == "same"
    # The package's arm against the hand loop, twice as slow: faster by a
    # half, and by more than the band, where the candidate did not change.
    @test verdict("arms", "other", "loop") == "faster"
    @test verdict("arms", "flat", "loop") == "faster"
    # A cell that failed in the candidate, or in one base run, has no
    # ratio for that round and so no row; the rest keep theirs.
    count_of(v) = count(r -> r[1] == "revisions" && r[end] == v, rows)
    @test (count_of("faster"), count_of("slower"), count_of("same")) ==
        (1, 1, 8)
    slow = only(
        r for r in rows
            if r[1] == "revisions" && r[3] == "slow" && r[5] == "rule"
    )
    @test 1.25 < parse(Float64, slow[6]) < 1.35
    @test parse(Float64, slow[7]) < 1.05
    @test !any(r -> r[3] == "broken", rows)
    @test isfile(joinpath(out, "REPORT.md"))
end

@testitem "Benchmarks: the extension results hold every route the docs read" tags = [:quality] begin
    using ComposableRecurrences
    # The Performance page of "Writing new types" divides these times, so a
    # results file without one of them fails here and not in the docs build.
    file = joinpath(
        pkgdir(ComposableRecurrences), "benchmark", "results", "extension.csv"
    )
    lines = readlines(file)
    @test startswith(first(lines), "model,route,target,size,min_us")
    rows = Set(Tuple(split(l, ',')[1:3]) for l in lines[2:end])
    routes = Dict(
        "hazard depletion" => (
            "built-in rule", "user step_pullback", "user step only", "plain AD",
        ),
        "saturation" => ("user step_pullback", "user step only", "plain AD"),
    )
    for (model, names) in routes, route in names,
            target in ("Mooncake reverse", "Enzyme reverse")
        @test (model, route, target) in rows
    end
    revisions = unique(split(l, ',')[9] for l in lines[2:end])
    @test length(revisions) == 1
end

@testitem "Benchmarks: the parity results agree on every row" begin
    using ComposableRecurrences
    file = joinpath(
        pkgdir(ComposableRecurrences), "benchmark", "results", "parity.csv"
    )
    lines = readlines(file)
    @test startswith(first(lines), "dimension,agree,builtin_us,user_us")
    rows = split.(lines[2:end], ',')
    @test length(rows) >= 15
    @test all(r -> r[2] == "true", rows)
    @test length(unique(r[7] for r in rows)) == 1
end
