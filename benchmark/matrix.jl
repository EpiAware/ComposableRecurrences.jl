#!/usr/bin/env julia
# The benchmark matrix: every case of `test/ADFixtures/src/matrix_cases.jl`
# at every size of a tier, on every target (primal, gradient backends and
# their NoAdjoint and local arms). The CI suite in `benchmarks.jl` times the
# `ci` tier only; this script runs the full grid.
#
#   julia --project=benchmark benchmark/matrix.jl [options]
#
# Options:
#   --tier=NAME                 size tier, a key of `MatrixCases.TIERS`
#                               (default realistic)
#   --targets=a,b               targets (default: primal and the gradients)
#   --cases=a,b                 cases (default: every case in the tier)
#   --out=DIR                   result directory (default matrix-results)
#   --label=NAME                label written into the results (default HEAD)
#   --timeout=SECONDS           per target process (default 3600)
#   --seconds=SECONDS           BenchmarkTools budget per cell (default 2)
#   --executor=serial|threaded  run the rule arm under this executor
#                               (default serial)
#   --threads=N,M               worker thread counts (default 1)
#
# Each target runs in its own Julia process, so one backend's hang or crash
# does not stop the rest and no process loads two AD stacks. The Reactant
# targets (`Reactant CPU primal`, `Reactant CPU gradient`) run in the
# `test/reactant` environment, so instantiate it first; their `prep_s` is
# the compile time. A worker writes
# `DIR/<tier>-<run>.tsv` and its output goes to `DIR/<tier>-<run>.log`, where
# `<run>` is the target, with the thread count and any executor other than
# serial appended (`primal_t4`, `primal_Threaded_t4`); `matrix_report.jl`
# turns a directory into a Markdown table. Targets that need unmerged work
# are written as `pending`. Every cell gets a row: a forward-mode cell whose
# estimated gradient time exceeds the timeout is skipped with the estimate,
# and each cell a worker does not reach before it times out or crashes is
# written as `not reached`.

using ADTypes: AutoEnzyme, AutoForwardDiff, AutoMooncake, AutoMooncakeForward
using BenchmarkTools: @benchmark
using Dates: now
import DifferentiationInterface as DI
import Pkg
using Printf: @printf
using Statistics: median

using ADFixtures: ADFixtures, MatrixCases

# Gradient targets: name => (module to import, backend expression).
const GRADIENTS = Dict(
    "ForwardDiff" => (:ForwardDiff, :(AutoForwardDiff())),
    "Mooncake reverse" => (:Mooncake, :(AutoMooncake(; config = nothing))),
    "Mooncake forward" => (
        :Mooncake, :(AutoMooncakeForward(; config = nothing)),
    ),
    "Enzyme reverse" => (
        :Enzyme, :(
            AutoEnzyme(;
                mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
                function_annotation = Enzyme.Const,
            )
        ),
    ),
    "Enzyme forward" => (
        :Enzyme, :(
            AutoEnzyme(;
                mode = Enzyme.set_runtime_activity(Enzyme.Forward),
                function_annotation = Enzyme.Const,
            )
        ),
    ),
)

const DEFAULT_TARGETS = [
    "primal", "ForwardDiff", "Mooncake reverse", "Enzyme reverse",
]

# Reactant targets: the loss, or its Enzyme reverse-mode gradient, compiled
# by Reactant on the CPU (`reactant_target.jl`). Their workers run in the
# `test/reactant` environment, which has Reactant, so the benchmark
# environment does not need it. `prep_s` is the compile time.
const REACTANT_TARGETS = Dict(
    "Reactant CPU primal" => false, "Reactant CPU gradient" => true,
)
const REACTANT_PROJECT = normpath(joinpath(@__DIR__, "..", "test", "reactant"))

# Targets not run yet, with what they wait for. CPU threaded runs are not
# listed: every target runs under `Threaded()` with `--executor=threaded`.
const PENDING_TARGETS = [
    ("KA CPU primal", "a `--executor=device` option for `Parallel`"),
    ("CUDA primal", "GPU array path"),
    ("CUDA gradient", "GPU array path and rules"),
    ("Reactant GPU primal", "a GPU runner"),
    ("Reactant GPU gradient", "a GPU runner"),
]

# ForwardDiff costs one primal per chunk of parameters: above this many
# parameters gradients are checked against the rule arm, not ForwardDiff.
const FD_MAX = 4000

const COLUMNS = [
    "case", "size", "S", "T", "L", "target", "arm", "status", "min_ns",
    "median_ns", "allocs", "memory", "prep_s", "relerr", "check", "nparams",
    "load",
]

function parse_args(args)
    opts = Dict(
        "tier" => "realistic", "targets" => join(DEFAULT_TARGETS, ","),
        "cases" => "", "out" => "matrix-results", "label" => "",
        "timeout" => "3600", "seconds" => "2", "worker" => "",
        "executor" => "serial", "threads" => "1",
    )
    for a in args
        m = match(r"^--([a-z]+)(?:=(.*))?$", a)
        m === nothing && error("unknown argument $a")
        opts[m.captures[1]] = something(m.captures[2], "true")
    end
    return opts
end

_list(s) = isempty(s) ? String[] : String.(split(s, ','))
_file(label) = replace(label, r"[ @]+" => '_')

const EXECUTORS = ("serial", "threaded")

function git_rev()
    return try
        readchomp(`git -C $(@__DIR__) rev-parse HEAD`)
    catch
        "unknown"
    end
end

loadavg() = try
    first(split(read("/proc/loadavg", String)))
catch
    "unknown"
end

# ---- worker ---------------------------------------------------------------

# The name a run's rows carry: the target, with the thread count appended
# when it is not one and the executor when it is not serial. A serial run on
# more threads is `"<target> @ t<n>"`; only other executors are named, so
# the report's executor table leaves serial runs out.
function target_label(target, executor, n)
    executor == "serial" && n == 1 && return target
    executor == "serial" && return "$target @ t$n"
    return "$target @ $(titlecase(executor)) t$n"
end

# The `<run>` part of a run's result and log file names.
run_name(target, executor, n) = _file(target_label(target, executor, n))

# The executor for `--executor`, from the package on this revision.
function executor(CR, name)
    name == "threaded" && isdefined(CR, :Threaded) && return CR.Threaded()
    return error("executor $name is not defined on this revision")
end

function metadata(opts, target)
    return [
        "label" => isempty(opts["label"]) ? git_rev()[1:min(end, 8)] : opts[
                "label",
            ],
        "rev" => git_rev(), "tier" => opts["tier"], "target" => target,
        "julia" => string(VERSION), "threads" => string(Threads.nthreads()),
        "host" => gethostname(), "cpu" => first(Sys.cpu_info()).model,
        "started" => string(now()),
        "load_start" => loadavg(),
    ]
end

function versions(names)
    deps = Pkg.dependencies()
    return [
        n => string(something(d.version, "dev")) for d in values(deps)
            for n in names if d.name == n
    ]
end

# Whether the package's rules for `pkg` are loaded on this revision.
function has_rules(CR, pkg)
    ext = Symbol("ComposableRecurrences", pkg, "Ext")
    return Base.get_extension(CR, ext) !== nothing
end

# Why a cell is not run, or `nothing` to run it.
function skip_reason(c, target, arm, θ, rules)
    # A primal takes no rule, and Reactant never runs the package's rules: it
    # differentiates the traced program.
    (target == "primal" || haskey(REACTANT_TARGETS, target)) &&
        arm in ("NoAdjoint", "local") && return "same as rule arm"
    # The hand rules are Mooncake reverse rules: every other target runs the
    # same code as the `loop` arm.
    if target != "Mooncake reverse" && arm == "handrule"
        return "same as loop arm"
    end
    direct = arm == "loop" && c.name in MatrixCases.DIRECT_SPARSE_LOOPS
    if target == "Enzyme reverse" && c.sparse && !direct &&
            (!(arm in ("rule", "local")) || !rules)
        return "known wrong: plain Enzyme on a repeated sparse mul!"
    end
    # The overview's hand-written baselines do not compile under forward
    # Enzyme: one calls BLAS, which has no forward rule with runtime
    # activity, and the other fails its type analysis. The package's arms
    # match ForwardDiff there.
    if target == "Enzyme forward" && c.name == "overview" &&
            arm in ("copy loop", "accumulate")
        return "Enzyme forward does not compile this baseline"
    end
    return nothing
end

relerr(a, b) = maximum(abs.(a .- b)) / max(1.0, maximum(abs.(b)))

const FORWARD_TARGETS = ("ForwardDiff", "Enzyme forward", "Mooncake forward")

_width(::DI.BatchSizeSettings{B}) where {B} = B

# A forward-mode gradient takes one pass per batch of parameters, and each
# pass costs at least one primal, timed as the fastest of five calls so a
# garbage collection does not inflate it. When that lower bound, for the
# gradient taken while preparing and the one timed, exceeds the worker's
# timeout, the cell is skipped with the estimate rather than left to time
# the worker out.
function forward_too_slow(f, θ, backend, opts)
    f(θ)
    t = minimum(@elapsed(f(θ)) for _ in 1:5)
    width = try
        _width(DI.pick_batchsize(backend, θ))
    catch
        1
    end
    passes = cld(length(θ), width)
    estimate = t * passes
    timeout = parse(Float64, opts["timeout"])
    2 * estimate > timeout || return nothing
    return string(
        "forward mode needs at least ", round(Int, estimate), " s a gradient (",
        passes, " passes of ", round(t; sigdigits = 2), " s), over the ",
        round(Int, timeout), " s worker timeout"
    )
end

function run_worker(opts)
    target = opts["worker"]
    label = target_label(target, opts["executor"], Threads.nthreads())
    outdir = mkpath(opts["out"])
    name = run_name(target, opts["executor"], Threads.nthreads())
    file = joinpath(outdir, "$(opts["tier"])-$name.tsv")
    meta = metadata(opts, label)
    push!(meta, "executor" => opts["executor"])
    reactant = haskey(REACTANT_TARGETS, target)
    grad = target != "primal" && !reactant
    backend = nothing
    if grad
        mod, backend_expr = GRADIENTS[target]
        @eval import ForwardDiff, $mod
        backend = @eval $backend_expr
    elseif reactant
        include(joinpath(@__DIR__, "reactant_target.jl"))
    end
    CR = MatrixCases.ComposableRecurrences
    rules = grad && has_rules(CR, String(GRADIENTS[target][1]))
    push!(meta, "rules" => string(rules))
    append!(
        meta, versions(
            [
                "ComposableRecurrences", "Mooncake", "Enzyme", "ForwardDiff",
                "DifferentiationInterface", "Reactant",
            ]
        )
    )
    ex = opts["executor"] == "serial" ? nothing : executor(CR, opts["executor"])
    # Rows are written as they finish, so a crash keeps the cells before it.
    open(file, "w") do io
        for (k, v) in meta
            println(io, "# ", k, "=", v)
        end
        println(io, join(COLUMNS, '\t'))
        flush(io)
        # The backend's methods are newer than this function: run the cells
        # in the latest world, under the executor when one is asked for.
        cells = () -> Base.invokelatest(
            run_cells, io, opts, target, label, backend, rules
        )
        if ex === nothing
            cells()
        else
            Base.ScopedValues.with(cells, CR.EXECUTOR => ex)
        end
        println(io, "# load_end=", loadavg())
        println(io, "# finished=", now())
    end
    println("wrote ", file)
    return nothing
end

function run_cells(io, opts, target, label, backend, rules)
    grad = backend !== nothing
    reactant = get(REACTANT_TARGETS, target, nothing)
    tier = opts["tier"]
    seconds = parse(Float64, opts["seconds"])
    names = _list(opts["cases"])
    for c in MatrixCases.CASES
        isempty(names) || c.name in names || continue
        for z in MatrixCases.sizes(c, tier)
            grads = Dict{String, Vector{Float64}}()
            for arm in MatrixCases.arms(c)
                MatrixCases.available(c, arm) || continue
                row = Dict{String, Any}(
                    "case" => c.name, "size" => string(z), "S" => z.S,
                    "T" => z.T, "L" => z.L, "target" => label, "arm" => arm,
                    "load" => loadavg(),
                )
                f, θ = MatrixCases.build(c, z, arm)
                # Refuses a function behind the tests' dynamic call.
                f = ADFixtures.direct_call(f)
                row["nparams"] = length(θ)
                reason = opts["executor"] != "serial" && arm != "rule" ?
                    "the executor applies to the rule arm only" :
                    skip_reason(c, target, arm, θ, rules)
                if reason === nothing && target in FORWARD_TARGETS
                    reason = forward_too_slow(f, θ, backend, opts)
                end
                if reason !== nothing
                    row["status"] = "skipped: $reason"
                    println(io, join(_row(row), '\t'))
                    flush(io)
                    continue
                end
                try
                    if reactant !== nothing
                        _time_reactant!(row, f, θ, seconds, reactant)
                    elseif grad
                        _time_gradient!(row, grads, f, θ, backend, seconds, arm)
                    else
                        _time_primal!(row, f, θ, seconds)
                    end
                    row["status"] = "ok"
                catch e
                    row["status"] = "error: " *
                        first(replace(sprint(showerror, e), r"\s+" => " "), 150)
                end
                println(io, join(_row(row), '\t'))
                flush(io)
                @printf(
                    "%-18s %-14s %-9s %-16s %s\n", c.name, string(z), arm,
                    target, _cell(row)
                )
                flush(stdout)
            end
        end
    end
    return nothing
end

_row(row) = [string(get(row, k, "")) for k in COLUMNS]
function _cell(row)
    haskey(row, "median_ns") || return string(get(row, "status", ""))
    return string(round(row["median_ns"] / 1.0e3; digits = 1), " µs")
end

function _record!(row, b)
    row["min_ns"] = minimum(b.times)
    row["median_ns"] = median(b.times)
    row["allocs"] = b.allocs
    row["memory"] = b.memory
    return row
end

function _time_primal!(row, f, θ, seconds)
    t0 = time()
    f(θ)
    row["prep_s"] = round(time() - t0; digits = 2)
    b = @benchmark $f($θ) samples = 1000 evals = 1 seconds = seconds
    return _record!(row, b)
end

function _time_gradient!(row, grads, f, θ, backend, seconds, arm)
    t0 = time()
    prep = DI.prepare_gradient(f, backend, copy(θ))
    g = similar(θ)
    DI.gradient!(f, g, prep, backend, θ)
    row["prep_s"] = round(time() - t0; digits = 2)
    # Check against ForwardDiff where affordable, else against the other arm.
    if length(θ) <= FD_MAX
        row["relerr"] = relerr(g, ForwardDiff.gradient(f, θ))
        row["check"] = "ForwardDiff"
    elseif haskey(grads, "rule")
        row["relerr"] = relerr(g, grads["rule"])
        row["check"] = "rule arm"
    else
        row["check"] = "none"
    end
    grads[arm] = copy(g)
    b = @benchmark(
        $(DI.gradient!)($f, $g, $prep, $backend, $θ);
        samples = 1000, evals = 1, seconds = seconds
    )
    return _record!(row, b)
end

# ---- orchestrator ---------------------------------------------------------

# Every cell a worker for this tier and case list writes a row for, as
# `(case, size, arm)`, in the order it runs them.
function expected_cells(opts)
    names = _list(opts["cases"])
    cells = Tuple{String, String, String}[]
    for c in MatrixCases.CASES
        isempty(names) || c.name in names || continue
        for z in MatrixCases.sizes(c, opts["tier"]), arm in MatrixCases.arms(c)
            MatrixCases.available(c, arm) || continue
            push!(cells, (c.name, string(z), arm))
        end
    end
    return cells
end

# Append a `not reached` row for each cell the worker for `target` on `n`
# threads did not write, so a worker that times out or crashes still leaves
# a row per cell. Returns how many rows it added.
function fill_unreached(opts, outdir, target, n, why)
    label = target_label(target, opts["executor"], n)
    name = run_name(target, opts["executor"], n)
    file = joinpath(outdir, "$(opts["tier"])-$name.tsv")
    done = Set{Tuple{String, String, String}}()
    if isfile(file)
        for line in eachline(file)
            (startswith(line, '#') || startswith(line, "case\t")) && continue
            f = split(line, '\t')
            length(f) >= 7 && push!(done, (f[1], f[2], f[7]))
        end
    end
    todo = filter(!in(done), expected_cells(opts))
    isempty(todo) && return 0
    open(file, isfile(file) ? "a" : "w") do io
        if position(io) == 0
            println(io, "# target=", label)
            println(io, join(COLUMNS, '\t'))
        end
        for (case, size, arm) in todo
            row = Dict(
                "case" => case, "size" => size, "target" => label, "arm" => arm,
                "status" => "not reached: $why",
            )
            println(io, join(_row(row), '\t'))
        end
    end
    return length(todo)
end

function write_pending(opts, outdir)
    file = joinpath(outdir, "$(opts["tier"])-pending.tsv")
    open(file, "w") do io
        println(io, "# tier=", opts["tier"])
        println(io, join(COLUMNS, '\t'))
        for (target, waits) in PENDING_TARGETS
            row = Dict("target" => target, "status" => "pending: $waits")
            println(io, join(_row(row), '\t'))
        end
        for (name, waits) in MatrixCases.pending_cases()
            row = Dict("case" => name, "status" => "pending: $waits")
            println(io, join(_row(row), '\t'))
        end
    end
    return file
end

function run_all(opts)
    outdir = mkpath(opts["out"])
    timeout = parse(Float64, opts["timeout"])
    project = Base.active_project()
    opts["executor"] in EXECUTORS || error(
        "unknown executor $(opts["executor"]); choose from ",
        join(EXECUTORS, ", ")
    )
    threads = map(_list(opts["threads"])) do n
        k = tryparse(Int, n)
        k !== nothing && k >= 1 ||
            error("--threads takes positive integers, not $n")
        k
    end
    targets = _list(opts["targets"])
    for target in targets
        target == "primal" || haskey(GRADIENTS, target) ||
            haskey(REACTANT_TARGETS, target) || error(
            "unknown target $target; choose from primal, ",
            join(
                [collect(keys(GRADIENTS)); collect(keys(REACTANT_TARGETS))],
                ", "
            )
        )
    end
    for target in targets, n in threads
        args = [
            "--worker=$target", "--tier=$(opts["tier"])",
            "--cases=$(opts["cases"])", "--out=$outdir",
            "--label=$(opts["label"])", "--seconds=$(opts["seconds"])",
            "--executor=$(opts["executor"])", "--timeout=$(opts["timeout"])",
        ]
        env = haskey(REACTANT_TARGETS, target) ? REACTANT_PROJECT : project
        cmd = `$(Base.julia_cmd()) --project=$env --startup-file=no
            --threads=$n $(@__FILE__) $args`
        name = run_name(target, opts["executor"], n)
        log = joinpath(outdir, "$(opts["tier"])-$name.log")
        println("== $target, $(opts["executor"]), $n threads (log: $log)")
        t0 = time()
        p = run(pipeline(cmd; stdout = log, stderr = log); wait = false)
        timed_out = timedwait(
            () -> process_exited(p), timeout; pollint = 2.0
        ) ===
            :timed_out
        if timed_out
            kill(p, Base.SIGKILL)
            wait(p)
        end
        @printf(
            "   %s after %.0f s\n",
            timed_out ? "timed out" : "exit $(p.exitcode)", time() - t0
        )
        why = timed_out ? "worker timed out after $(round(Int, timeout)) s" :
            "worker exited with code $(p.exitcode)"
        missing = fill_unreached(opts, outdir, target, n, why)
        missing > 0 && println("   $missing cells not reached: $why")
    end
    println("wrote ", write_pending(opts, outdir))
    return nothing
end

if abspath(PROGRAM_FILE) == @__FILE__
    opts = parse_args(ARGS)
    haskey(MatrixCases.TIERS, opts["tier"]) ||
        error(
        "unknown tier $(opts["tier"]); choose from ",
        join(keys(MatrixCases.TIERS), ", ")
    )
    isempty(opts["worker"]) ? run_all(opts) : run_worker(opts)
end
