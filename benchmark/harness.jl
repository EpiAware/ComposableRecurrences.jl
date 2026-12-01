# Shared by `ab.jl` and `suite/run.jl`: options, git, the machine's
# description and one timed process of `matrix.jl`.

using LinearAlgebra: BLAS

const REPO = normpath(joinpath(@__DIR__, ".."))

@doc raw"The targets of `matrix.jl` a comparison or a suite run times."
const HARNESS_TARGETS = [
    "primal", "ForwardDiff", "Mooncake reverse", "Mooncake forward",
    "Enzyme reverse", "Enzyme forward",
]

@doc raw"""
    options(args, defaults)

`defaults` with each `--name=value` of `args` set, and `--name` alone set
to `"true"`.
An argument that names no default is an error.
"""
function options(args, defaults)
    opts = copy(defaults)
    for a in args
        m = match(r"^--([a-z-]+)(?:=(.*))?$", a)
        (m === nothing || !haskey(opts, m.captures[1])) &&
            error("unknown argument $a; options are --", join(keys(opts), ", --"))
        opts[m.captures[1]] = something(m.captures[2], "true")
    end
    return opts
end

git(args...; dir = REPO) = readchomp(`git -C $dir $args`)

@doc raw"""
    run_target(tree, dir, target, opts)

Run one target of `matrix.jl` from the checkout `tree` in a fresh process
on one Julia thread, writing its rows and log to `dir`.
`opts` gives the `tier`, `cases`, `seconds`, `timeout` and `heap` size
hint.
Returns whether the process finished within the timeout.
"""
function run_target(tree, dir, target, opts)
    mkpath(dir)
    cmd = `$(Base.julia_cmd()) --project=$(joinpath(tree, "benchmark"))
        --startup-file=no --threads=1 --heap-size-hint=$(opts["heap"])
        $(joinpath(tree, "benchmark", "matrix.jl")) --worker=$target
        --tier=$(opts["tier"]) --cases=$(opts["cases"]) --out=$dir
        --seconds=$(opts["seconds"]) --timeout=$(opts["timeout"])`
    # One BLAS thread: with more, small matrix products take a different
    # time from one process to the next.
    cmd = addenv(cmd, "OPENBLAS_NUM_THREADS" => "1", "MKL_NUM_THREADS" => "1")
    log = joinpath(dir, replace(target, ' ' => '_') * ".log")
    p = run(pipeline(cmd; stdout = log, stderr = log); wait = false)
    timeout = parse(Float64, opts["timeout"])
    done = timedwait(() -> process_exited(p), timeout; pollint = 1.0) === :ok
    done || (kill(p, Base.SIGKILL); wait(p))
    return done && success(p)
end

@doc raw"""
    machine()

The machine's description as `name => value` pairs: timings are comparable
only between runs on the same machine with the same settings.
"""
function machine()
    return [
        "cpu" => strip(Sys.cpu_info()[1].model),
        "cpu_threads" => string(Sys.CPU_THREADS),
        "memory_gb" => string(round(Int, Sys.total_memory() / 2^30)),
        "os" => string(Sys.KERNEL), "arch" => string(Sys.ARCH),
        "julia" => string(VERSION), "julia_threads" => "1",
        "blas" => basename(BLAS.get_config().loaded_libs[1].libname),
        "blas_threads" => "1",
    ]
end

@doc raw"""
    machine_id()

A short name for the machine, from `BENCHMARK_MACHINE` when it is set and
else from the CPU model and thread count, so runs on the same hardware
share a folder.
"""
function machine_id()
    name = get(ENV, "BENCHMARK_MACHINE", "")
    isempty(name) &&
        (name = string(Sys.cpu_info()[1].model, " ", Sys.CPU_THREADS, "t"))
    return strip(replace(lowercase(name), r"[^a-z0-9]+" => "-"), '-')
end
