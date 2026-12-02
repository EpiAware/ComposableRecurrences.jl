include(joinpath(@__DIR__, "forms.jl"))
using Printf
data = simulate(Xoshiro(1), 60)
cases = data.cases
u, y = observed(cases)
P = 1000; K = parse(Int, get(ENV, "K", "200"))
h = repeat(permutedims(seed), P)
pf = filter_a(P, truth); pfh = filter_hand(P, truth)
pf1 = filter_a(P, truth; resample_threshold = 1.0)
est = Dict{String, Vector{Float64}}()
est["a: LLPF + CR step (ESS < P/2)"] = [(Random.seed!(k); loglik(pf, u, y)) for k in 1:K]
est["LLPF + hand step (ESS < P/2)"] = [(Random.seed!(k); loglik(pfh, u, y)) for k in 1:K]
est["LLPF + CR step, resampled every step"] = [(Random.seed!(k); loglik(pf1, u, y)) for k in 1:K]
est["b: batched, systematic every step"] = [(Random.seed!(k); batched_filter(renewal, truth, cases, h).loglik) for k in 1:K]
est["c: #928 filter, multinomial every step"] = [only(particle_filter(Xoshiro(k), model928, truth928(), cases; P).loglik) for k in 1:K]
# the same seed gives LLPF the same estimate with either step
println("same seed, CR step == hand step: ", maximum(abs, est["a: LLPF + CR step (ESS < P/2)"] .- est["LLPF + hand step (ESS < P/2)"]))
println("form\tmean\tse\tsd\tlog mean exp")
for (name, x) in sort(collect(est); by = first)
    @printf("%s\t%.3f\t%.3f\t%.3f\t%.3f\n", name, mean(x), std(x) / sqrt(K), std(x), logsumexp(x) - log(K))
end
# gradient: ForwardDiff through each
import ForwardDiff
fb(σ) = (Random.seed!(3); batched_filter(renewal, (R = 1.8, ρ = 0.3, σ = σ), cases, repeat(permutedims(seed), 200)).loglik)
try
    println("batched ForwardDiff d/dσ: ", ForwardDiff.derivative(fb, 0.25), "  central difference: ", (fb(0.25 + 1e-6) - fb(0.25 - 1e-6)) / 2e-6)
catch e
    println("batched ForwardDiff failed: ", sprint(showerror, e)[1:min(end, 300)])
end
fa(σ) = (Random.seed!(3); θ = (R = 1.8, ρ = 0.3, σ = σ); loglik(filter_a(200, θ), u, y, θ))
try
    println("LLPF ForwardDiff d/dσ: ", ForwardDiff.derivative(fa, 0.25))
catch e
    println("LLPF ForwardDiff failed: ", first(sprint(showerror, e), 300))
end
# JLArrays
using JLArrays, Adapt
JLArrays.allowscalar(false)
try
    rd = Adapt.adapt(JLArray, renewal)
    hd = JLArray(repeat(permutedims(seed), 200))
    noise = [randn(Xoshiro(t), 200) for t in 1:60]; i = Ref(0)
    draw = ε -> (i[] += 1; copyto!(ε, noise[i[]]))
    Random.seed!(7)
    host = batched_filter(renewal, truth, cases, repeat(permutedims(seed), 200); noise = draw).loglik
    i[] = 0; Random.seed!(7)
    dev = batched_filter(rd, truth, cases, hd; noise = draw).loglik
    println("JLArray batched: ", dev, " host with the same noise: ", host)
catch e
    println("JLArray batched failed: ", first(sprint(showerror, e), 400))
end
