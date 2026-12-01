#!/usr/bin/env julia
# Time the gradient of benchmark matrix cases on one reverse-mode backend,
# with the hand-written `step_pullback` of some pure steps hidden, so the
# rule takes their local forward-mode derivative instead. One process times
# one arm, so the arms alternate in fresh processes:
#
#   julia --project=benchmark benchmark/step_pullback_ab.jl \
#       --backend=mooncake --hide=Hazard,Floor --cases=renewal_depletion:1 \
#       --label=dual --out=ab.tsv
#
# Options:
#   --backend=mooncake|enzyme|forwarddiff|primal
#                               the gradient backend, or the plain call
#   --hide=A,B                  pure steps whose `step_pullback` is hidden
#                               (names in ComposableRecurrences; default none)
#   --cases=name:S,...          matrix cases with their strata
#   --arm=rule|NoAdjoint        the case's arm (default rule)
#   --T=200 --L=20              the size
#   --seconds=2                 BenchmarkTools budget per case
#   --label=NAME                written into each row
#   --out=FILE                  appended to, tab-separated
#
# A row is `label backend case S arm min_ns median_ns allocs`.

using ADTypes: AutoEnzyme, AutoForwardDiff, AutoMooncake
using BenchmarkTools: @benchmark
import DifferentiationInterface as DI
using Statistics: median

using ADFixtures: MatrixCases
import ComposableRecurrences as CR

function options(args)
    opts = Dict(
        "backend" => "mooncake", "hide" => "", "cases" => "", "T" => "200",
        "L" => "20", "seconds" => "2", "label" => "run", "out" => "",
        "arm" => "rule",
    )
    for a in args
        m = match(r"^--([a-zA-Z]+)=(.*)$", a)
        m === nothing && error("unknown argument $a")
        opts[m.captures[1]] = m.captures[2]
    end
    return opts
end

const OPTS = options(ARGS)

# Hidden before any case is built, so the route compiles without it.
for name in split(OPTS["hide"], ','; keepempty = false)
    T = getfield(CR, Symbol(name))
    @eval CR._has_step_pullback(::$T) = false
end

if OPTS["backend"] == "mooncake"
    import Mooncake
    const BACKEND = AutoMooncake(; config = nothing)
elseif OPTS["backend"] == "forwarddiff"
    import ForwardDiff
    const BACKEND = AutoForwardDiff()
elseif OPTS["backend"] == "primal"
    const BACKEND = nothing
else
    import Enzyme
    const BACKEND = AutoEnzyme(;
        mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
        function_annotation = Enzyme.Const,
    )
end

function time_case(name, S)
    c = only(filter(c -> c.name == name, MatrixCases.CASES))
    z = MatrixCases.Size(parse(Int, OPTS["T"]), parse(Int, OPTS["L"]), S)
    f, θ = MatrixCases.build(c, z, OPTS["arm"])
    if BACKEND === nothing
        f(θ)
        b = @benchmark $f($θ) seconds = parse(Float64, OPTS["seconds"])
        return minimum(b).time, median(b).time, b.allocs
    end
    prep = DI.prepare_gradient(f, BACKEND, θ)
    DI.gradient(f, prep, BACKEND, θ)
    b = @benchmark DI.gradient($f, $prep, $BACKEND, $θ) seconds = parse(
        Float64, OPTS["seconds"]
    )
    return minimum(b).time, median(b).time, b.allocs
end

function main()
    rows = String[]
    for spec in split(OPTS["cases"], ','; keepempty = false)
        name, S = split(spec, ':')
        lo, med, allocs = time_case(String(name), parse(Int, S))
        row = join(
            (
                OPTS["label"], OPTS["backend"], name, S, OPTS["arm"],
                round(Int, lo), round(Int, med), allocs,
            ), '\t'
        )
        println(row)
        push!(rows, row)
    end
    isempty(OPTS["out"]) || open(OPTS["out"], "a") do io
        foreach(r -> println(io, r), rows)
    end
    return nothing
end

main()
