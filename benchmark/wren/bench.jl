# Times one model in a fresh process with Wren's `benchmark_model` (the
# function behind `@bmodel`): `lp`, then `lp_and_grad` on each backend.
# Appends one tab-separated line per backend to `results/raw.tsv`.
#
#     julia --project=. bench.jl <model> <cr|hand> <label> <round>
using LinearAlgebra: BLAS
BLAS.set_num_threads(1)
using Enzyme: Enzyme
using Mooncake: Mooncake
using ADTypes: AutoEnzyme, AutoMooncake
include("models.jl")

const SECONDS = 2.0
name, version, label, round = Symbol(ARGS[1]), ARGS[2], ARGS[3], ARGS[4]
cr, hand = model_pair(name)
model = version == "cr" ? cr : hand

backends = (
    enzyme_reverse = AutoEnzyme(; mode = Enzyme.Reverse),
    mooncake_reverse = AutoMooncake(; config = nothing),
)
mkpath("results")
open(joinpath("results", "raw.tsv"), "a") do io
    for (bname, adtype) in pairs(backends)
        r = benchmark_model(model, adtype; seconds = SECONDS)
        g = r.lp_and_grad_bench
        println(
            io, join(
                (
                    name, label, round, bname, r.lp_bench.time,
                    g.time, g.allocs, g.bytes,
                ), '\t'
            )
        )
        println(
            name, " ", label, " ", bname, ": lp ", r.lp_bench.time,
            " s, lp_and_grad ", g.time, " s"
        )
    end
end
