# [Compiling with Reactant](@id extension-reactant)

Loading Reactant lets operator calls on traced arrays compile with `Reactant.@compile`, which makes Reactant one of the [backends](@ref adjoint-backends).
The time loop compiles to one loop, so the program does not grow with steps.
With KernelAbstractions loaded too, a large loop over strata [runs as one kernel](@ref extension-reactant-kernel-abstractions).
Pass the history as a traced array too, to [join it](@ref explanation-returns) to a traced output.
These blocks are not run in the docs build, which has no Reactant:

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

## A wrong gradient with ReactantCore 0.1.27 and 0.1.28

A fresh install resolves ReactantCore 0.1.28 beside Reactant 0.2.308.
With it, and with 0.1.27, the reverse gradient of a recurrence with a capacity, a `Truncate` with an `overflow`, is wrong with no error, or does not compile.
The value of the call is right, and with ReactantCore 0.1.26 the gradient is right too.
The extension warns once when it loads beside either version; until a later release is shown to be right, hold ReactantCore at 0.1.26:

```julia
using Pkg
Pkg.add(name = "ReactantCore", version = "0.1.26")
```

## Known issues

| Symptom | Workaround |
|---|---|
| Error asking for CUDA.jl once a loop has `TRACED_MIN_STRATA` strata, as Reactant compiles kernels through it | `using CUDA`, on the CPU too |
| Enzyme gradient fails in Reactant's pass pipeline | Pass `raise = true raise_first = true` to `@compile` |
| With ReactantCore 0.1.27 or 0.1.28, the gradient of a model with a capacity (`Truncate` with an `overflow`) is wrong, with no error, or does not compile | Hold ReactantCore at 0.1.26, `Pkg.add(name = "ReactantCore", version = "0.1.26")`; the extension warns when it loads beside either version |
| `if` refuses a traced `Bool` in a user modifier | Use `ifelse(v > c, c, v)`; see [Traced values](@ref extending-traced) |
| `SparseMatrixCSC` refuses a traced array of nonzeros | Pass a vector of traced numbers, `[v[i] for i in eachindex(v)]`, under `Reactant.@allowscalar` |
| `Pair.(starts, values)` fails over a traced array | Write the change points one by one, `[1 => v[1], 4 => v[2]]`, under `Reactant.@allowscalar` |
| A distribution refuses a traced parameter | Pass the delay's masses as a traced vector |
| `NaN` gradient through `ifelse` | Keep both arms finite: `ifelse(n > 0, k / ifelse(n > 0, n, one(n)), zero(n))` |

A traced call ignores the set [executor](@ref executors), and Enzyme differentiates the traced program rather than the package's rules.
[`growth`](@ref ComposableRecurrences.growth) solves for its root inside the compiled program, in a loop that stops when the root has settled.
The [support matrix](https://github.com/EpiAware/ComposableRecurrences.jl/blob/main/test/reactant/RESULTS.md) records which scenarios compile and match.
