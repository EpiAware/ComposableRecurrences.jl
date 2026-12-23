# Enzyme gradients

Loading Enzyme registers the [rule](/explanation/adjoints-and-backends#adjoint-routing) of every operator as an Enzyme reverse-mode rule, so Enzyme is one of the [backends](/explanation/adjoints-and-backends#adjoint-backends). Use reverse mode:

```julia
using ComposableRecurrences, Enzyme
using DifferentiationInterface: AutoEnzyme, gradient
backend = AutoEnzyme(; mode = Enzyme.Reverse)
r = Recurrence([0.5, 0.3])
loss(R) = sum(r(R; history = [1.0, 1.0]))
round.(gradient(loss, backend, fill(1.1, 4)); digits = 3)

# output

4-element Vector{Float64}:
 2.17
 1.615
 1.04
 0.613
```

Reverse mode through an operator's rule needs no runtime activity; forward mode and calls that take plain AD do.

Code outside the operators can need it too. Enzyme's default mode refuses a loss that reads its data from globals that are not `const`, or that computes with a constant global array or wraps one, as `K .+ 0.05` and `Diagonal(d)` do. Pass the data to the loss as an argument, or build it inside the loss.

On Julia 1.13 Enzyme's reverse mode can crash Julia on a loss that calls a closure for each series of a tuple, as `sum(ntuple(k -> sum(w .* ys[k]), 3))` does. Sum over the series in a loop instead:

```julia
function loss(θ)
    ys = Convolution(θ)(xs)
    total = zero(eltype(θ))
    for k in eachindex(ys)
        total += sum(w .* ys[k])
    end
    return total
end
```

Enzyme's place among the other backends is in [Backends](/explanation/adjoints-and-backends#adjoint-backends).

All extensions are listed in the [overview](/tutorials/index#extensions-overview).
