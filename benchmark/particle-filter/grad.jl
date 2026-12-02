include(joinpath(@__DIR__, "forms.jl"))
import ForwardDiff
using JLArrays, Adapt
data = simulate(Xoshiro(1), 60); cases = data.cases; u, y = observed(cases)
multinomial1(logw) = rand(Categorical(softmax(logw)), length(logw))
function page_filter(renewal, θ, cases, history; noise! = randn!, resample = multinomial1)
    state = renewal(; history, stop = 0, record = Resume()).state
    ε = similar(history, size(history, 1))
    loglik = 0.0
    for c in cases
        g = PerStratum(gain.(Ref(θ), noise!(ε)))
        (; y, state) = advance!(renewal, state, g)
        logw = Array(logobs.(vec(y), c, Ref(θ)))
        loglik += logsumexp(logw) - log(length(logw))
        state = select(state, resample(ForwardDiff.value.(logw)))
    end
    return loglik
end
h = repeat(permutedims(seed), 500)
fb(R) = (Random.seed!(3); page_filter(renewal, (R = R, ρ = 0.3, σ = 0.25), cases, h))
println("batched ForwardDiff d/dR: ", ForwardDiff.derivative(fb, 1.8), "   central difference (same seed, h = 1e-6): ", (fb(1.8 + 1e-6) - fb(1.8 - 1e-6)) / 2e-6)
fb2(R) = (Random.seed!(3); st = 0.0; page_filter(renewal, (R = R, ρ = 0.3, σ = 0.25), cases, h; resample = logw -> rand(Categorical(softmax(logw)), length(logw))))
try; println("batched ForwardDiff with the page's resampler as written: ", ForwardDiff.derivative(fb2, 1.8)); catch e; println("as written fails: ", first(sprint(showerror, e), 200)); end
# #928 filter on a device, as written
try
    m = merge(model928, (; history = JLArray(model928.history)))
    println(particle_filter(Xoshiro(1), m, truth928(), cases; P = 100).loglik)
catch e
    println("#928 filter on JLArray fails: ", first(sprint(showerror, e), 200))
end
try
    println(ForwardDiff.derivative(R -> only(particle_filter(Xoshiro(1), model928, (R = [R], ρ = [0.3], σ = 0.25), cases; P = 100).loglik), 1.8))
catch e
    println("#928 filter under ForwardDiff fails: ", first(sprint(showerror, e), 200))
end
