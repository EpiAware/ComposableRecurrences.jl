# [ReverseDiff](@id extension-reverse-diff)

Loading ReverseDiff lets the package take the value of a tracked number where it holds a quantity fixed.
[`growth`](@ref ComposableRecurrences.growth) finds its root and Jacobian on these values and takes one Newton step from the root in tracked numbers, as it does with ForwardDiff's dual numbers.

```julia
using ComposableRecurrences, ReverseDiff
K = [0.8 0.1 0.1; 0.2 0.7 0.1; 0.0 0.3 0.7]
g = [0.4, 0.3, 0.2, 0.1]
function loss(logR)
    r = Recurrence(PerStratum(repeat(g', 3)); coupling = K)
    return ComposableRecurrences.growth(r, PerStratum(exp.(logR))).rate
end
ReverseDiff.gradient(loss, log.([1.6, 0.9, 1.2]))
```
