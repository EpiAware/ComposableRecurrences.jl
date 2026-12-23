# KernelAbstractions kernels

Loading KernelAbstractions runs each loop of the [`Parallel`](/lib/public#ComposableRecurrences.Parallel) executor as one kernel on a backend. It also adds the Adapt.jl rules that carry coefficient wrappers and built-in modifiers into a kernel. It works without a GPU package, here on the CPU backend, though [`Threaded`](/lib/public#ComposableRecurrences.Threaded) is faster there. A new modifier type that holds arrays needs an `Adapt.adapt_structure` method.

```julia
using ComposableRecurrences, KernelAbstractions
using ComposableRecurrences: EXECUTOR, Parallel
using Base.ScopedValues: with
r = Recurrence([0.5, 0.3])
R, h = fill(1.5, 3, 4), [1.0 1.0; 2.0 2.0; 5.0 5.0]
y = with(() -> r(R; history = h), EXECUTOR => Parallel(CPU()))
round.(y; digits = 2)

# output

3×4 Matrix{Float64}:
 1.2  1.35  1.55  1.77
 2.4  2.7   3.11  3.54
 6.0  6.75  7.76  8.86
```

The default serial run gives the same values. Executors are compared in [Executors](/explanation/adjoints-and-backends#executors); device arrays need the [GPUArrays extension](/extensions/gpuarrays#extension-gpuarrays).
