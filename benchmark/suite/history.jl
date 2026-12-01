# The history page of the suite's runs: `history.html`, one self-contained
# file beside `runs/`, with a compare view of two runs and a chart of every
# run in commit order. Run alone to rewrite the page of a store:
#
#   julia benchmark/suite/history.jl STORE
#
# It needs `harness.jl`, `verdict.jl` and `store.jl`, which `run.jl`
# includes first.

if !@isdefined(read_meta)
    include(joinpath(@__DIR__, "..", "harness.jl"))
    include(joinpath(@__DIR__, "..", "verdict.jl"))
    include(joinpath(@__DIR__, "store.jl"))
end

const HISTORY_TEMPLATE = joinpath(@__DIR__, "history_template.html")

@doc raw"""
    read_suite_run(file)

A run file as its `meta`, the `times` of its cells, each the fastest
minimum over the repeats in nanoseconds, by `(target, case, size, arm)`,
and the noise `bands` of its targets.

A target's band is the [`BAND_QUANTILE`](@ref) quantile, over its cells, of
the absolute log ratio of the minimum times of each pair of repeats; a run
with one repeat has none.
"""
function read_suite_run(file)
    meta = read_meta(file)
    lines = filter(l -> !startswith(l, "# "), readlines(file))
    header = split(first(lines), '\t')
    rows = [Dict(zip(header, split(l, '\t'))) for l in lines[2:end]]
    repeats = Dict{NTuple{4, String}, Vector{Float64}}()
    for r in rows
        _ok(r) || continue
        push!(get!(repeats, _cell_key(r), Float64[]), _num(r, "min_ns"))
    end
    times = Dict(k => minimum(v) for (k, v) in repeats)
    spread = Dict{String, Vector{Float64}}()
    for (k, v) in repeats, i in eachindex(v), j in (i + 1):length(v)
        push!(get!(spread, k[1], Float64[]), abs(log(v[j] / v[i])))
    end
    bands = Dict(t => quantile(v, BAND_QUANTILE) for (t, v) in spread)
    return (; meta, times, bands)
end

# ---- JSON, for the page's data --------------------------------------------

_json(io, x::AbstractString) = print(io, '"', escape_string(x, '/'), '"')
_json(io, x::Real) = print(io, isfinite(x) ? x : "null")
function _json(io, x::AbstractVector)
    print(io, '[')
    for (i, v) in enumerate(x)
        i > 1 && print(io, ',')
        _json(io, v)
    end
    return print(io, ']')
end
function _json(io, x::AbstractDict)
    print(io, '{')
    for (i, k) in enumerate(sort!(collect(keys(x))))
        i > 1 && print(io, ',')
        _json(io, string(k))
        print(io, ':')
        _json(io, x[k])
    end
    return print(io, '}')
end

function _run_json(file, store)
    run = read_suite_run(file)
    return Dict(
        "file" => relpath(file, store), "meta" => run.meta,
        "bands" => run.bands,
        "times" => Dict(join(k, '|') => round(t) for (k, t) in run.times),
    )
end

@doc raw"""
    write_history(store)

Write `store/history.html` from the runs under `store/runs`.
"""
function write_history(store)
    runs = [_run_json(f, store) for f in run_files(store)]
    data = sprint(_json, runs)
    page = replace(read(HISTORY_TEMPLATE, String), "/*RUNS*/[]" => data)
    return write(joinpath(store, "history.html"), page)
end

if abspath(PROGRAM_FILE) == @__FILE__()
    write_history(abspath(only(ARGS)))
    println("wrote ", joinpath(abspath(only(ARGS)), "history.html"))
end
