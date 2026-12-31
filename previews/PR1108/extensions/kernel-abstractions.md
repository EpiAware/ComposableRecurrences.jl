# KernelAbstractions kernels

Loading KernelAbstractions runs each loop of the [`Parallel`](/lib/public#ComposableRecurrences.Parallel) executor as one kernel on a backend. It also adds the Adapt.jl rules that carry coefficient wrappers and built-in modifiers into a kernel. On host arrays `Parallel(CPU())` runs loops on threads as [`Threaded`](/lib/public#ComposableRecurrences.Threaded) does, so use `Threaded` there. A new modifier type that holds arrays needs an `Adapt.adapt_structure` method.

The example runs on JLArrays, which stand in for a GPU.

```julia
using ComposableRecurrences, JLArrays, KernelAbstractions
using ComposableRecurrences: EXECUTOR, Parallel
using Base.ScopedValues: with
r = Recurrence(JLArray([0.5, 0.3]))
R, h = JLArray(fill(1.5, 3, 4)), JLArray([1.0 1.0; 2.0 2.0; 5.0 5.0])
y = with(() -> r(R; history = h), EXECUTOR => Parallel(get_backend(R)))
round.(Array(y); digits = 2)

# output

3×4 Matrix{Float64}:
 1.2  1.35  1.55  1.77
 2.4  2.7   3.11  3.54
 6.0  6.75  7.76  8.86
```

The default serial executor runs the same kernels on device arrays, and gives the same values on the host. Executors are compared in [Executors](/explanation/adjoints-and-backends#executors); device arrays need the [GPUArrays extension](/extensions/gpuarrays#extension-gpuarrays).
