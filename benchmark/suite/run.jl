#!/usr/bin/env julia
# The hand-run benchmark suite: time this commit on this machine and keep
# the result with the earlier runs, so performance can be read over time.
#
#   julia benchmark/suite/run.jl [options]
#   task -t benchmark/Taskfile.yml suite -- [options]
#
# Options:
#   --no-save                   print the results and keep them only in
#                               `benchmark/suite/results/`, which git ignores
#   --store=DIR                 save into the directory DIR, not onto the
#                               `benchmark-results` branch
#   --label=TEXT                label of the run (default: the commit's
#                               subject line)
#   --release                   label the run `v<version>`; the commit must
#                               have that tag
#   --repeats=N                 runs of each target (default 2)
#   --tier=NAME --targets=a,b --cases=a,b --seconds=S --timeout=S --heap=SIZE
#                               as `ab.jl`
#
# It is run by hand on one named machine, not on CI: a shared runner's
# timings differ more from job to job than most changes do.
# Each target of `matrix.jl` runs `--repeats` times, each a fresh process on
# one Julia thread and one BLAS thread.
# The repeats time the same code, so their spread is the run's own noise
# band, which the history page uses to tell a change from noise.
#
# A run is one file, `<UTC time>-<short sha>.tsv`, with the commit, the
# machine and the package versions in its head.
# It is saved under `runs/<machine>/`, where `<machine>` is
# `BENCHMARK_MACHINE` or the CPU model and thread count, and the history
# page `history.html` beside `runs/` is rewritten.
# A run with uncommitted changes is not saved: its commit would not
# describe the code that was timed.

using Dates: Dates, UTC, now, @dateformat_str
using TOML: TOML

include(joinpath(@__DIR__, "..", "harness.jl"))
include(joinpath(@__DIR__, "..", "verdict.jl"))
include(joinpath(@__DIR__, "store.jl"))
include(joinpath(@__DIR__, "history.jl"))

const SUITE_DEFAULTS = Dict(
    "no-save" => "false", "store" => "", "label" => "", "release" => "false",
    "repeats" => "2", "tier" => "ci", "targets" => join(HARNESS_TARGETS, ","),
    "cases" => "", "seconds" => "1", "timeout" => "3600", "heap" => "6G",
)
# The columns of a run file: the repeat, then those of `matrix.jl`.
const RUN_COLUMNS = [
    "repeat", "case", "size", "target", "arm", "status", "min_ns",
    "median_ns", "allocs", "memory", "prep_s", "relerr",
]
# The packages whose versions a run records.
const RECORDED = [
    "Mooncake", "Enzyme", "ForwardDiff", "DifferentiationInterface",
]

function release_label()
    version = TOML.parsefile(joinpath(REPO, "Project.toml"))["version"]
    tag = "v" * version
    tag in split(git("tag", "--points-at", "HEAD")) || error(
        "this commit does not have the tag $tag; check the tag out first"
    )
    return tag
end

function run_label(opts, dirty)
    opts["release"] == "true" && return release_label()
    isempty(opts["label"]) || return opts["label"]
    subject = git("log", "-1", "--format=%s")
    return dirty ? subject * " (dirty)" : subject
end

function versions(dir)
    found = Dict{String, String}()
    for f in readdir(dir; join = true), (k, v) in read_meta_tsv(f)
        k in RECORDED && (found[k] = v)
    end
    return [k => found[k] for k in RECORDED if haskey(found, k)]
end
read_meta_tsv(f) = endswith(f, ".tsv") ? read_meta(f) : Dict{String, String}()

@doc raw"""
    run_meta(opts, label, dirty, dirs)

The head of a run file as `name => value` pairs: the commit, the label, the
machine and the versions the workers under `dirs` recorded.
"""
function run_meta(opts, label, dirty, dirs)
    date = `git -C $REPO log -1 --format=%cd
        --date=format-local:%Y-%m-%dT%H:%M:%SZ`
    return [
        "schema" => "1",
        "timestamp" => Dates.format(now(UTC), dateformat"yyyy-mm-ddTHH:MM:SSZ"),
        "git_sha" => git("rev-parse", "HEAD"),
        "commit_date" => readchomp(addenv(date, "TZ" => "UTC")),
        "label" => label, "dirty" => string(dirty),
        "machine" => machine_id(), machine()...,
        "tier" => opts["tier"], "targets" => opts["targets"],
        "repeats" => opts["repeats"], "seconds" => opts["seconds"],
        versions(first(dirs))...,
    ]
end

function write_run(file, meta, dirs)
    mkpath(dirname(file))
    open(file, "w") do io
        foreach(((k, v),) -> println(io, "# ", k, "=", v), meta)
        println(io, join(RUN_COLUMNS, '\t'))
        for (i, dir) in enumerate(dirs), r in read_run(dir).rows
            r["repeat"] = string(i)
            println(io, join((get(r, c, "") for c in RUN_COLUMNS), '\t'))
        end
    end
    return file
end

@doc raw"""
    print_run(io, file)

A table of the run in `file`: the fastest `rule` time of each case over the
repeats, by target, and the run's noise band.
"""
function print_run(io, file)
    run = read_suite_run(file)
    targets = unique(k[1] for k in keys(run.times))
    cells = sort!(unique((k[2], k[3]) for k in keys(run.times)))
    println(io, rpad("case", 46), join(lpad.(targets, 18)))
    for (case, size) in cells
        print(io, rpad("$case $size", 46))
        for t in targets
            ns = get(run.times, (t, case, size, "rule"), NaN)
            print(io, lpad(isnan(ns) ? "-" : fmt_time(ns), 18))
        end
        println(io)
    end
    println(io, "\nNoise band between the repeats, by target:")
    for t in targets
        b = get(run.bands, t, NaN)
        println(io, "  ", rpad(t, 18), isnan(b) ? "one repeat" : _pct(exp(b)))
    end
    return nothing
end

function suite_main(args)
    opts = options(args, SUITE_DEFAULTS)
    save = opts["no-save"] == "false"
    dirty = !isempty(git("status", "--porcelain", "--untracked-files=no"))
    save && dirty && error(
        "there are uncommitted changes: commit them or pass --no-save"
    )
    label = run_label(opts, dirty)
    sha = git("rev-parse", "--short", "HEAD")
    println("Commit: ", sha, "\nLabel: ", label, "\nMachine: ", machine_id())
    stamp = Dates.format(now(UTC), dateformat"yyyymmddTHHMMSSZ")
    work = mktempdir()
    dirs = [joinpath(work, "repeat-$i") for i in 1:parse(Int, opts["repeats"])]
    for dir in dirs, target in split(opts["targets"], ',')
        t0 = time()
        ok = run_target(REPO, dir, String(target), opts)
        println(
            basename(dir), "  ", rpad(target, 17), ok ? "done" : "FAILED",
            " in ", round(Int, time() - t0), " s"
        )
    end
    file = write_run(
        joinpath(@__DIR__, "results", "$stamp-$sha.tsv"),
        run_meta(opts, label, dirty, dirs), dirs
    )
    print_run(stdout, file)
    println("\nwrote ", file)
    save || return nothing
    store(root) = save_run(root, file, machine_id())
    if isempty(opts["store"])
        update_results_branch(store, "Add benchmark results for $sha")
        println("saved to the ", RESULTS_BRANCH, " branch")
    else
        println("saved to ", store(mkpath(abspath(opts["store"]))))
    end
    return nothing
end

abspath(PROGRAM_FILE) == @__FILE__() && suite_main(ARGS)
