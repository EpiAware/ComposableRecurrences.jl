# [Link-function rules with LogExpFunctions](@id extension-log-exp-functions)

Loading LogExpFunctions gives `logistic`, `log1pexp` and `logit` their own [local rules](@ref extending-local-rules).
A [`Derived`](@ref ComposableRecurrences.Derived) parameter or a [`Transform`](@ref ComposableRecurrences.Transform) whose map is one of them then takes its closed-form derivative rather than dual numbers.
The rule for `logistic` reads the forward value ``y`` and returns ``y (1 - y)``:

```jldoctest
using ComposableRecurrences, LogExpFunctions
using ComposableRecurrences: Local, pullback!
y = logistic(0.5)
pullback!((;), logistic, Local(), y, 0.5)

# output

(0.23500371220159452,)
```
