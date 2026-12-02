# [Enzyme gradients](@id extension-enzyme)

Loading Enzyme registers the [rule](@ref adjoint-routing) of every operator as an Enzyme reverse-mode rule, so Enzyme is one of the [backends](@ref adjoint-backends).
Use reverse mode with runtime activity:

```jldoctest
using ComposableRecurrences, Enzyme
using DifferentiationInterface: AutoEnzyme, gradient
backend = AutoEnzyme(; mode = Enzyme.set_runtime_activity(Enzyme.Reverse))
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

Runtime activity is needed when an operator holds an array defined outside the loss, such as a global.

Enzyme's place among the other backends is in [Backends](@ref adjoint-backends).

All extensions are listed in the [overview](@ref extensions-overview).
