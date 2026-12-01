# WrenDists' `NegativeBinomial` log density under Reactant against plain
# Enzyme, for one count `y` with the same parameters. No CR code is used.
#
#     julia --project=.. nb_nan.jl
using Wren, Wren.Dists, Enzyme, Reactant
using ADTypes: AutoEnzyme, AutoReactant

@wren function nb_one(y, μ)
    φ ~ HalfNormal(0.0, 20.0)
    p = φ ./ (φ .+ μ)
    @batch for t in eachindex(y)
        @observe y[t] ~ NegativeBinomial(φ, p[t])
    end
end

for k in (5.0, 10.0, 20.0, 50.0, 100.0, 150.0, 176.0)
    m = nb_one([k], [10.0])
    vr = VecModel(m, AutoReactant(AutoEnzyme(; mode = Enzyme.Reverse)))
    ve = VecModel(m, AutoEnzyme(; mode = Enzyme.Reverse))
    println("y = ", k, ": Reactant ", lp(vr, [0.5]), ", Enzyme ", lp(ve, [0.5]))
end
