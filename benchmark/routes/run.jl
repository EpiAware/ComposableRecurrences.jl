#!/usr/bin/env julia
# Time the gradient routes of the user-written modifier of
# `benchmark/docs_modifier.jl` with `gradient_routes`, over the number of
# strata, on host arrays, on JLArrays and on OpenCL arrays run by pocl on
# the CPU.
#
#   julia --project=benchmark/routes benchmark/routes/run.jl [OUT.tsv]
#
# There is no GPU here: JLArrays run device code as Julia on the host, and
# pocl compiles the same kernels for the CPU. Their times show the cost of
# launching kernels and how it scales with the strata, not what a GPU does.
#
# A row is `backend S T L route array via time_ns allocs bytes`.

using ADTypes: AutoEnzyme, AutoMooncake
using Adapt: adapt
using ComposableRecurrences
using ComposableRecurrences: ComposableRecurrences as CR
import DifferentiationInterface
import Enzyme, Mooncake
using JLArrays: JLArray
using OpenCL, pocl_jll

include(joinpath(@__DIR__, "..", "docs_modifier.jl"))

# pocl, even where another OpenCL platform is present.
let i = findfirst(p -> occursin("Portable", p.name), cl.platforms())
    i === nothing && error("no pocl OpenCL platform")
    cl.platform!(cl.platforms()[i])
end

const BACKENDS = (
    "Mooncake reverse" => AutoMooncake(; config = nothing),
    "Enzyme reverse" => AutoEnzyme(;
        mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
        function_annotation = Enzyme.Const,
    ),
)
const DEVICES = (;
    JLArray = a -> adapt(JLArray, a),
    var"CLArray (pocl)" = a -> adapt(CLArray, a),
)
const STRATA = (1, 10, 100, 1000)
const T, L = 200, 20
const COLUMNS = (
    "backend", "S", "T", "L", "route", "array", "via", "time_ns", "allocs",
    "bytes",
)

function inputs(S)
    x = [1.1 + 0.2 * sin(k + t) for k in 1:S, t in 1:T]
    S == 1 && return vec(x), ones(L)
    return x, ones(S, L)
end

function main(out)
    kernel = fill(1 / L, L)
    open(out, "w") do io
        println(io, "# cpu=", strip(Sys.cpu_info()[1].model))
        println(io, "# julia=", VERSION)
        println(io, "# opencl=", cl.device().name)
        println(io, join(COLUMNS, '\t'))
        for (name, backend) in BACKENDS, S in STRATA
            x, history = inputs(S)
            r = Recurrence(kernel; modifiers = (SaturationPullback(50.0),))
            println("== ", name, ", S = ", S)
            rows = CR.gradient_routes(
                backend, r, x; history, devices = DEVICES, seconds = 1
            )
            for row in rows
                println(io, join((name, S, T, L, values(row)...), '\t'))
            end
            flush(io)
        end
    end
    return println("wrote ", out)
end

main(get(ARGS, 1, joinpath(@__DIR__, "..", "results", "routes.tsv")))
