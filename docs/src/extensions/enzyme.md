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

## When runtime activity is needed

Enzyme's default mode decides before it runs which values carry a derivative, and refuses a call where a constant array could be stored among them, with an `EnzymeRuntimeActivityError`.
Runtime activity makes that decision as the call runs.

| Call | Reverse, default mode | Forward, default mode |
|:--|:--|:--|
| An operator that takes its [rule](@ref adjoint-routing), with its arrays arguments of the loss or captured by it | correct | an error when a coupling matrix, a `PerStratum` population or a convolution's kernel is differentiated; correct in the other calls tested |
| The same, built inside the loss from `const` global arrays | an error for a coupling matrix or a population | an error |
| An operator that takes plain AD: a [`NoAdjoint`](@ref ComposableRecurrences.NoAdjoint), or a coupling without a `pullback!` | an error | an error |

The rule itself needs no runtime activity.
The errors come from code Enzyme differentiates as it is written.
Forward mode and plain AD run the operator's loop, which writes constants and differentiated values into one buffer.
A `const` global array is a constant of the compiled loss, and the constructor's checks return it unchanged through calls Julia does not inline.
Building the operator outside the loss, or passing the arrays into the loss, avoids the second.
The tests check the first row in the default mode and every other call with runtime activity.

Enzyme's place among the other backends is in [Backends](@ref adjoint-backends).

All extensions are listed in the [overview](@ref extensions-overview).
