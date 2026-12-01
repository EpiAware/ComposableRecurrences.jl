# Checks that the CR and hand versions of each model give the same log
# density at parameters drawn from the CR model's prior.
# Exits with an error if any pair differs by more than a relative 1e-8.
#
#     julia --project=. check_primal.jl
include("models.jl")

for name in keys(MODELS)
    cr, hand = model_pair(name)
    p = parameters(simulate(cr))
    lcr, lh = logjoint(cr, p), logjoint(hand, p)
    println(name, ": logjoint CR = ", lcr, " hand = ", lh, " diff = ", lcr - lh)
    @assert isapprox(lcr, lh; rtol = 1.0e-8) "$name: CR $lcr vs hand $lh"
end
