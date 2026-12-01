include("models.jl")
for name in keys(MODELS)
    cr, hand = model_pair(name)
    r = simulate(cr)
    p = parameters(r)
    lcr = logjoint(cr, p); lh = logjoint(hand, p)
    println(name, ": logjoint CR = ", lcr, " hand = ", lh, " diff = ", lcr - lh)
end
