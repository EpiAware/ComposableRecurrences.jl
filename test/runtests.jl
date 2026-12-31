# PACKAGE-OWNED — scaffold writes this once and never overwrites it.
#
# Main test entry. Discovers `@testitem`s (the managed QA testset under
# `test/package/` plus the package's own unit tests) with TestItemRunner.
# `:ad`-tagged items live under `test/ad/` with their own environment and
# run in dedicated per-backend CI, so are excluded here (test/ad/runtests.jl).
#
# Which files are searched is scoped by the managed `JuliaTestItems.toml` at
# the package root, so a nested worktree checked out under the repo cannot
# inject test items or shadow a same-named `@testsnippet`.
#
# Filters:
#   skip_quality  — skip the QA testset (fast local iteration)
#   quality_only  — run only the QA testset
#   readme_only   — run only `:readme`-tagged items (README/tutorial tests)
#   usecase_only  — run only `:usecase`-tagged items (real models in
#                   test/usecases/ checked against their original code)
#   threads_only  — run only `:threads`-tagged items (those that use
#                   `Threaded`, `EXECUTOR` or `Threads`)
#
# On CI the QA testset runs only on Linux: its checks (Aqua, JET, doctests,
# formatting, the standards, and the benchmark and Reactant result files)
# do not depend on the operating system, and the
# Test workflow's Linux cell already runs them, so the macOS cell would only
# repeat them. Locally they run on every system.
#
# The JLArrays device items (`DEVICE_FILES`, and any item named
# "JLArrays: ...") also run only on Linux on CI. JLArrays emulates a device
# in plain Julia on the host, so these items do not depend on the operating
# system. The OpenCL workflow covers a real device backend.
#
# `:usecase_pending` items need API that has not landed yet, so only
# `usecase_only` runs them; drop the tag once they pass.
#
# The selected items are split across worker processes, balanced by the
# times recorded in `item_times.tsv`; each line of a worker's output is
# printed as it comes, prefixed with the worker. `CR_TEST_WORKERS` sets the
# number of workers; the default is one per core, at most four, and one per
# 2.5 GiB of memory. Where memory is short a worker runs its share in several
# fresh processes, one after another (see `nprocesses`);
# `CR_TEST_PROCESSES` sets how many. `record_times` writes the measured item
# times to `item_times.tsv` with their assertion counts, keeping those of
# items the run did not select. The run warns when its wall time exceeds
# the budget the standards tests hold the recorded times to (`TEST_BUDGET`
# in `item_times.jl`).

using TestItemRunner

const TEST_DIR = @__DIR__
const PKG_DIR = dirname(TEST_DIR)

include(joinpath(TEST_DIR, "item_times.jl"))

_linux_or_local() = !(get(ENV, "CI", "") == "true" && !Sys.islinux())

const DEVICE_FILES = ("device_rules.jl", "gpu_arrays.jl")

_device_item(ti) = startswith(ti.name, "JLArrays") ||
    basename(ti.filename) in DEVICE_FILES

function mode_filter(args)
    "quality_only" in args && return ti -> :quality in ti.tags
    "readme_only" in args && return ti -> :readme in ti.tags
    "usecase_only" in args && return ti -> :usecase in ti.tags
    "threads_only" in args && return ti -> :threads in ti.tags
    here = _linux_or_local()
    quality = !("skip_quality" in args) && here
    return ti -> (quality || !(:quality in ti.tags)) && !(:ad in ti.tags) &&
        !(:usecase_pending in ti.tags) && (here || !_device_item(ti))
end

# The names of the items a run with `args` selects. Discovery only: no item
# runs, and the empty summary is not printed.
function selected_items(args)
    keep = mode_filter(args)
    names = String[]
    redirect_stdout(devnull) do
        TestItemRunner.run_tests(
            PKG_DIR; filter = ti -> (keep(ti) && push!(names, ti.name); false)
        )
    end
    return names
end

# The item testsets of a finished run, found by name below its root: each
# item's time and its assertion count.
function item_records!(out, ts, names)
    for r in ts.results
        r isa TestItemRunner.Test.DefaultTestSet || continue
        if r.description in names && r.time_end !== nothing
            out[r.description] = (r.time_end - r.time_start, assertions(r))
        else
            item_records!(out, r, names)
        end
    end
    return out
end

# The assertions a testset holds, passed or not, with those of the sets
# nested in it.
function assertions(ts)
    nested = (r for r in ts.results if r isa TestItemRunner.Test.DefaultTestSet)
    own = count(r -> !(r isa TestItemRunner.Test.DefaultTestSet), ts.results)
    return ts.n_passed + own + sum(assertions, nested; init = 0)
end

# A worker runs the items assigned to it and writes their times to `out`,
# whether or not they pass.
# Each item's name is printed as it starts, so a job stopped at its time
# limit names the item it was in.
function run_worker(args, i, n, out)
    names = selected_items(args)
    shard, _ = assign(names, read_times(), n)
    mine = Set(k for k in names if shard[k] == i)
    root = Ref{Any}(nothing)
    function testset(name; kw...)
        ts = TestItemRunner.Test.DefaultTestSet(name; kw...)
        root[] === nothing && (root[] = ts)
        if name in mine
            println("▶ ", name)
            flush(stdout)
        end
        return ts
    end
    try
        TestItemRunner.run_tests(
            PKG_DIR; filter = ti -> ti.name in mine, testset
        )
    finally
        records = Dict{String, Tuple{Float64, Int}}()
        root[] === nothing || item_records!(records, root[], mine)
        open(out, "w") do io
            for (k, (t, n)) in records
                println(io, round(t; digits = 2), '\t', n, '\t', k)
            end
        end
    end
    return nothing
end

function nworkers()
    haskey(ENV, "CR_TEST_WORKERS") && return parse(Int, ENV["CR_TEST_WORKERS"])
    by_memory = Int(Sys.total_memory() * 2 ÷ (5 * 2^30))
    return clamp(min(Sys.CPU_THREADS, by_memory), 1, 4)
end

# A worker process keeps the code it compiles, so its memory grows with the
# items it runs: from 0.45 GiB once loaded to 5.1 GiB after the 60 slowest
# items (43 minutes of recorded item time) in one process, so about
# `GIB_PER_MINUTE` for each minute of recorded item time. Each worker runs
# its share of the items in as many processes, one after another, as keep
# each process within its part of the memory (`memory / (n + 1)`, the
# parent's part included). Two workers on a 7 GiB machine each ran half the
# suite in one process and swapped until the job's time limit; there each
# worker now runs its half in three processes. `minutes` is the recorded
# time of the items the run selects, not of every recorded item.
# `CR_TEST_PROCESSES` sets the number of processes per worker.
const GIB_PER_MINUTE = 0.11
const BASE_GIB = 0.5

function selected_minutes(args)
    times = read_times()
    return sum(k -> get(times, k, 0.0), selected_items(args); init = 0.0) / 60
end

function nprocesses(n, minutes)
    haskey(ENV, "CR_TEST_PROCESSES") &&
        return parse(Int, ENV["CR_TEST_PROCESSES"])
    part = Sys.total_memory() / (n + 1) / 2^30 - BASE_GIB
    per_process = max(part, 0.5) / GIB_PER_MINUTE
    return max(1, ceil(Int, minutes / n / per_process))
end

function run_parallel(args, n)
    budget = TEST_BUDGET.minutes
    per = nprocesses(n, selected_minutes(args))
    m = n * per
    dir = mktempdir()
    cmd = Base.julia_cmd()
    project = Base.active_project()
    threads = Threads.threadpoolsize()
    # A worker peaks above 2 GiB; the hint makes each collect before the
    # workers together fill the memory.
    heap = Sys.total_memory() ÷ (n + 1)
    start = time()
    printing = ReentrantLock()
    # Worker `i` runs parts `i`, `i + n`, ... of the `m` parts of the items,
    # each in a fresh process.
    tasks = map(1:n) do i
        Threads.@spawn map(i:n:m) do j
            out = joinpath(dir, "part$j.tsv")
            flags = `--project=$project --threads=$threads`
            hint = `--heap-size-hint=$heap`
            tail = `worker=$j/$m out=$out`
            worker = `$cmd $flags $hint $(@__FILE__) $args $tail`
            pipe = Pipe()
            p = run(
                pipeline(
                    ignorestatus(worker); stdout = pipe, stderr = pipe
                ); wait = false
            )
            close(pipe.in)
            for line in eachline(pipe)
                @lock printing println("[w$i] ", line)
            end
            wait(p)
            t = round((time() - start) / 60; digits = 1)
            part = per == 1 ? "" : " (part $(cld(j, n)) of $per)"
            @lock printing println(
                "──── worker $i of $n$part: " *
                    "$(success(p) ? "passed" : "FAILED") after $t min ────"
            )
            (success(p), out)
        end
    end
    results = reduce(vcat, fetch.(tasks))
    wall = (time() - start) / 60
    times = Dict{String, Float64}()
    counts = Dict{String, Int}()
    for (_, out) in results
        isfile(out) || continue
        merge!(times, read_times(out))
        merge!(counts, read_counts(out))
    end
    if !isempty(times)
        println("──── slowest items ────")
        for (k, t) in first(sort!(collect(times); by = last, rev = true), 20)
            println(lpad(round(t; digits = 1), 8), " s  ", k)
        end
        println(
            "items: $(length(times)), summed item time ",
            round(sum(values(times)) / 60; digits = 1), " min, wall time ",
            round(wall; digits = 1), " min on $n workers, ",
            per, per == 1 ? " process" : " processes", " each"
        )
    end
    passed = all(first, results)
    if "record_times" in args
        # Keep the records of items this run did not reach, but not of
        # items that no longer exist.
        current = Set(default_items())
        times = filter(p -> first(p) in current, merge(read_times(), times))
        counts = filter(p -> first(p) in current, merge(read_counts(), counts))
        open(TIMES_FILE, "w") do io
            println(
                io, "# seconds\tassertions\titem, written by ",
                "`test/runtests.jl record_times`"
            )
            for (k, t) in sort!(collect(times); by = first)
                # No count is an empty field, so a zero is a measured zero.
                println(
                    io, round(t; digits = 1), '\t', get(counts, k, ""), '\t', k
                )
            end
        end
    end
    wall > budget && @warn (
        "The test run took $(round(wall; digits = 1)) min, "
    ) *
        "over the $budget min budget."
    passed || error("a test worker failed; see its output above")
    return nothing
end

let args = filter(
        a -> !startswith(a, "worker=") && !startswith(a, "out="), ARGS
    )
    worker = findfirst(startswith("worker="), ARGS)
    if worker !== nothing
        i, n = parse.(Int, split(ARGS[worker][8:end], '/'))
        out = ARGS[findfirst(startswith("out="), ARGS)][5:end]
        run_worker(args, i, n, out)
    elseif nworkers() > 1
        run_parallel(args, nworkers())
    else
        @warn "Running the tests in one process: the items are not split, " *
            "`record_times` records nothing and the time budget is not checked."
        TestItemRunner.run_tests(PKG_DIR; filter = mode_filter(args))
    end
end
