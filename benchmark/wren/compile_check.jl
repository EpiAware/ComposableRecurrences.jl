# For one model version in a fresh process, on each backend: the time to
# build Wren's `VecModel` (which compiles the gradient), the time of the
# first `lp_and_grad`, whether Wren turned on Enzyme runtime activity, and
# whether `lp` and `lp_and_grad` infer.
#
#     julia --project=. compile_check.jl <model> <cr|hand>
using Test: @inferred
using Enzyme: Enzyme
using Mooncake: Mooncake
using ADTypes: AutoEnzyme, AutoMooncake
include("models.jl")

name, version = Symbol(ARGS[1]), ARGS[2]
cr, hand = model_pair(name)
model = version == "cr" ? cr : hand
backends = (
    enzyme_reverse = AutoEnzyme(; mode = Enzyme.Reverse),
    mooncake_reverse = AutoMooncake(; config = nothing),
)
runtime_activity(adtype::AutoEnzyme) = Enzyme.runtime_activity(adtype.mode)
runtime_activity(adtype) = missing
function inferred(f)
    try
        f()
    catch
        return false
    end
    return true
end
for (bname, adtype) in pairs(backends)
    t_build = @elapsed vm = VecModel(model, adtype)
    p = vm.sample
    t_first = @elapsed lp_and_grad(vm, p)
    println(
        join(
            (
                name, version, bname, round(t_build; digits = 1),
                round(t_first; digits = 2), runtime_activity(vm.adtype),
                inferred(() -> @inferred(lp(vm, p))),
                inferred(() -> @inferred(lp_and_grad(vm, p))),
            ), '\t'
        )
    )
end
