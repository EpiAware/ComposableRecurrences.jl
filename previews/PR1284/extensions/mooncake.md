# Mooncake gradients

Loading Mooncake registers the [rule](/explanation/adjoints-and-backends#adjoint-routing) of every operator as a Mooncake reverse-mode rule, so Mooncake is one of the [backends](/explanation/adjoints-and-backends#adjoint-backends). It also adds [`test_adjoint`](/lib/public#ComposableRecurrences.test_adjoint) for `AutoMooncake`, which runs `Mooncake.TestUtils.test_rule` on an operator's rule.

```julia
using ComposableRecurrences, DifferentiationInterface, Mooncake
backend = AutoMooncake(; config = nothing)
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

The gradient runs through the operator's rule, registered when Mooncake loads.
