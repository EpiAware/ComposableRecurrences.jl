# A Wren `@batch` loop whose distribution argument is not a plain index
# expression. Wren then runs the loop unbatched, and building the gradient
# fails.
# Writing `p = φ ./ (φ .+ μ)` first and `p[t]` in the loop works.
# No CR code is used.
#
#     julia --project=.. batch_fallback.jl
using Wren, Wren.Dists, Enzyme, Reactant
using ADTypes: AutoEnzyme, AutoReactant

@wren function nb_inline(y, μ)
    φ ~ HalfNormal(0.0, 20.0)
    @batch for t in eachindex(y)
        @observe y[t] ~ NegativeBinomial(φ, φ / (φ + μ[t]))
    end
end

m = nb_inline([3.0, 4.0, 5.0], [4.0, 4.0, 4.0])
adtypes = (
    enzyme = AutoEnzyme(; mode = Enzyme.Reverse),
    reactant = AutoReactant(AutoEnzyme(; mode = Enzyme.Reverse)),
)
for (name, adtype) in pairs(adtypes)
    msg = try
        string(lp_and_grad(VecModel(m, adtype), [0.5]))
    catch err
        first(split(sprint(showerror, err), '\n'))[1:min(end, 160)]
    end
    println(name, ": ", msg)
end
