# Posterior coverage of the simulating values over repeated data sets.
include(joinpath(@__DIR__, "forms.jl"))
using Printf
form = ARGS[1]; first_set = parse(Int, ARGS[2]); last_set = parse(Int, ARGS[3])
T = 60
wq(x, w, p) = (o = sortperm(x); c = cumsum(w[o]); x[o][searchsortedfirst(c, p * c[end])])
for k in first_set:last_set
    cases = simulate(Xoshiro(1000 + k), T).cases
    t0 = time()
    if form == "a" || form == "b"
        Random.seed!(k)
        n = 4000; burn = 1000
        zs, lls = form == "a" ? pmmh_a(cases; P = 200, n) : pmmh_b(cases; P = 200, n)
        z = reduce(hcat, zs)[:, (burn + 1):end]
        R = exp.(z[1, :]); ρ = logistic.(z[2, :]); w = fill(1 / length(R), length(R))
        acc = mean(zs[i] != zs[i - 1] for i in (burn + 1):n)
    else
        post = smc2(Xoshiro(k), model928, prior928, cases; M = 200, P = 200)
        R, ρ, w = post.θ.R, post.θ.ρ, post.W
        acc = length(post.moved)
    end
    @printf("%s\t%d\t%.4f\t%.4f\t%.4f\t%.4f\t%.4f\t%.4f\t%.3f\t%.1f\n", form, k,
        wq(R, w, 0.05), sum(w .* R), wq(R, w, 0.95), wq(ρ, w, 0.05), sum(w .* ρ), wq(ρ, w, 0.95), acc, time() - t0)
    flush(stdout)
end
