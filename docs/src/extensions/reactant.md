# [Compiling with Reactant](@id extension-reactant)

Loading Reactant lets operator calls on traced arrays compile with `Reactant.@compile`, which makes Reactant one of the [backends](@ref adjoint-backends).
The time loop compiles to one loop, so the program does not grow with steps.
With KernelAbstractions loaded too, a large loop over strata [runs as one kernel](@ref extension-reactant-kernel-abstractions).
Pass the history as a traced array too, to [join it](@ref explanation-returns) to a traced output.
For example:

```julia
using ComposableRecurrences, Reactant, KernelAbstractions, CUDA, Enzyme
r = Recurrence([0.5, 0.3])
R = Reactant.to_rarray(fill(1.1, 50))
f(R) = r(R; history = [1.0, 1.0])
y = (Reactant.@compile f(R))(R)

loss(R) = sum(f(R))
grad(R) = Enzyme.gradient(Enzyme.Reverse, loss, R)[1]
dR = (Reactant.@compile raise = true raise_first = true grad(R))(R)
```

A loop over many strata runs as one kernel, which compiles through CUDA.jl, so load CUDA, on the CPU too.
An Enzyme gradient through the loop's kernels compiles once Reactant raises them to array operations, so pass `raise = true raise_first = true` to `@compile`, as above.
A user modifier follows the rules for [traced values](@ref extending-traced).

A traced value outside its range, such as a pool weight above 1, gives `NaN` where a plain one gives an error.
The entries of a traced movement matrix or kernel of moves are not checked.
Check those before the call, as impossible ones give numbers that look like a result.

::: details Executors, rules and `growth` under Reactant

A traced call ignores the set [executor](@ref executors), and Enzyme differentiates the traced program rather than the package's rules.
[`growth`](@ref ComposableRecurrences.growth) solves for its root inside the compiled program, in a loop that stops when the root has settled.

:::

## What does not trace

A sparse coupling built from traced nonzeros traces, and so do change points written as `Pair.(starts, values)` over traced values.
Three things do not trace.

- **A user modifier that branches with `if` on a traced value.**
  A traced program cannot follow a branch on a value it does not have.
  Write the same modifier with `ifelse`, which picks between two values and traces.
- **A Distributions.jl constructor given traced parameters.**
  The constructors take only real numbers.
  Build the kernel outside the traced function, or pass its weights.
  The scenarios with a Poisson or negative binomial delay fail for this reason.
  A continuous delay of a type of your own traces when its closed-form `convolved_cdf` with a uniform event does.
- **A reverse pass over a value for each stratum as the history.**
  Reactant's optimiser gives an invalid program for that gradient.
  The forward call traces, and the bug is for Reactant to fix.

Differentiating a function compiled with Reactant gives a gradient of the wrong sign for `atanh` and a wrong one for `acosh`, with the right value and no error.
Whether the fault is in how those functions are compiled or in how the compiled program is differentiated is not known.
A function of your own that calls one, such as `Derived(atanh, x)`, has a wrong gradient too.
Write `(log1p(x) - log1p(-x)) / 2` for `atanh(x)` and `log(x + sqrt(x^2 - 1))` for `acosh(x)`, whose gradients are right.

A recurrence with [a weight on lag 0](@ref explanation-same-step) and strata that mix or modifiers repeats each step up to 30 times, where other calls stop once the step settles.
A step that has not settled by then gives `NaN`, which can happen when each case leads to more than about 0.6 others on its own day.

The [support matrix](https://github.com/EpiAware/ComposableRecurrences.jl/blob/main/test/reactant/RESULTS.md) records which scenarios compile and match.
