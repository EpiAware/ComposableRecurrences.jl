# Checks each model under `AutoReactant(AutoEnzyme(; mode = Reverse))` on
# the CPU: `test_ad` against ForwardDiff, then `benchmark_model` if it
# passes. Loads Reactant alone, as Wren's docs do; pass `ka` to also load
# KernelAbstractions and Adapt.
# The counts are capped at 40, as WrenDists' `NegativeBinomial` returns NaN
# under Reactant for larger counts (176 does, 50 does not).
#
#     julia --project=. reactant_check.jl [ka] [model ...]
using LinearAlgebra: BLAS
BLAS.set_num_threads(1)
using Enzyme: Enzyme
using Reactant: Reactant
using ADTypes: AutoEnzyme, AutoReactant
const KA = "ka" in ARGS
if KA
    using KernelAbstractions: KernelAbstractions
    using Adapt: Adapt
end
include("models.jl")

const AD = AutoReactant(AutoEnzyme(; mode = Enzyme.Reverse))
names = Symbol.(filter(!=("ka"), ARGS))
names = isempty(names) ? collect(keys(MODELS)) : names
println("KernelAbstractions and Adapt loaded: ", KA)
for name in names
    mcr, mhand, data = MODELS[name]
    d = data()
    d = merge(d, (; y = min.(d.y, 40.0)))
    cr, hand = mcr(d...), mhand(d...)
    for (version, model) in (("cr", cr), ("hand", hand))
        label = "$name/$version/reactant"
        try
            t = @elapsed res = test_ad(model, AD; verbose = false)
            maxerr = maximum(abs, res.grad_actual .- res.grad_expected)
            println(
                label, ": test_ad passed in ", round(t; digits = 1),
                " s, max |grad error| = ", maxerr
            )
            r = benchmark_model(model, AD; seconds = 2.0)
            println(
                label, ": lp ", r.lp_bench.time, " s, lp_and_grad ",
                r.lp_and_grad_bench.time, " s"
            )
        catch e
            msg = sprint(showerror, e)
            println(label, ": FAILED: ", first(msg, 2000))
        end
        flush(stdout)
    end
end
