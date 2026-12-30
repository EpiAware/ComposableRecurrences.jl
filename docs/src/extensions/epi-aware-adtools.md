# [The number of lags of a differentiated delay](@id extension-epiaware-ad-tools)

[`delay_lags`](@ref ComposableRecurrences.delay_lags) counts the lags a delay runs for from the values of its parameters.
Inside a gradient those parameters carry derivatives, which many distribution functions do not take.
Loading EpiAwareADTools lets the count strip them first; CensoredDistributions loads it.
A delay type of your own whose `params` do not rebuild it needs a method of `EpiAwareADTools.primal_distribution`.
With ReverseDiff it needs one when you give `lags` too, as the check that a delay has no mass below zero reads the same plain values.

```jldoctest
using ComposableRecurrences, CensoredDistributions, Distributions, ForwardDiff
function reports(θ)
    delay = Gamma(θ[1], θ[2])
    lags = ComposableRecurrences.delay_lags(delay)
    return sum(Convolution(delay; lags)(ones(10)))
end
round.(ForwardDiff.gradient(reports, [2.0, 1.5]); digits = 2)

# output

2-element Vector{Float64}:
 -1.47
 -1.92
```

The masses keep their derivatives, and the number of lags has none.
