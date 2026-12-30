# Testing rules with EnzymeTestUtils

Loading ADTypes, Enzyme and EnzymeTestUtils adds [`test_adjoint`](/lib/public#ComposableRecurrences.test_adjoint) for `AutoEnzyme`. It runs `EnzymeTestUtils.test_reverse` on the rule of an operator at its positional arguments.

```julia
using ComposableRecurrences, ADTypes, Enzyme, EnzymeTestUtils
using ComposableRecurrences: test_adjoint
c = Convolution([0.5, 0.3, 0.2])
# The input, gain, add, history, start time and trace of a run.
args = (abs.(sin.(1:20)), true, nothing, [1.0, 1.0], 1, nothing)
test_adjoint(AutoEnzyme(), c, args...; rtol = 1.0e-7, atol = 1.0e-7)
true

# output

true
```
