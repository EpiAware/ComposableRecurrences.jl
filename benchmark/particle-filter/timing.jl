include(joinpath(@__DIR__, "forms.jl"))
using Printf
data = simulate(Xoshiro(1), 60)
cases = data.cases
u, y = observed(cases)
# Each form's filter pass at θ = truth; the minimum of `reps` runs, in rounds.
function best(f, reps)
    f()
    return minimum(_ -> (GC.gc(false); @elapsed f()), 1:reps)
end
forms = (
    "a: LLPF + CR step" => P -> (pf = filter_a(P, truth); () -> loglik(pf, u, y)),
    "LLPF + hand step" => P -> (pf = filter_hand(P, truth); () -> loglik(pf, u, y)),
    "b: batched, advance!" => P -> (h = repeat(permutedims(seed), P); () -> batched_filter(renewal, truth, cases, h).loglik),
    "batched, resumed call" => P -> (h = repeat(permutedims(seed), P); () -> batched_filter(renewal, truth, cases, h; step! = resumed_step).loglik),
    "c: #928 filter" => P -> (rng = Xoshiro(1); () -> particle_filter(rng, model928, truth928(), cases; P).loglik),
)
println("form\tP\tms_per_pass\tband")
for P in (100, 1000, 10_000)
    reps = P == 10_000 ? 5 : 15
    fs = [name => make(P) for (name, make) in forms]
    res = Dict(name => Float64[] for (name, _) in fs)
    for round in 1:3, (name, f) in fs
        push!(res[name], best(f, reps))
    end
    for (name, _) in fs
        t = res[name]
        @printf("%s\t%d\t%.3f\t%.2f\n", name, P, 1e3 * minimum(t), maximum(t) / minimum(t))
    end
end
