# [AD, GPU and performance](@id adjoints-backends)

Every operator call can be differentiated, and an executor sets where its loops run.
This page covers how gradients are computed, which automatic differentiation (AD) backends are supported, threads and GPU arrays, and how the package's speed compares with hand-written code.
The [API overview](@ref api-overview) defines the terms used here.

## [Rules and plain AD](@id adjoint-routing)

Each operator call is differentiated in one of two ways.

- The rule is a reverse pass written for the operator, which the [Mooncake](@ref extension-mooncake) and [Enzyme](@ref extension-enzyme) extensions register.
- Under plain AD the backend differentiates the operator's forward loop.

A call takes the rule when [`uses_adjoint(op, Run())`](@ref ComposableRecurrences.uses_adjoint) is `true` and every float it holds is a `Float16`, `Float32` or `Float64`.
These floats may sit in an `Array`, a view or reshape of one, a sparse matrix or a `Diagonal`.
Dual numbers, tracked values, `BigFloat`, abstractly typed fields and other array types take plain AD.
The choice depends only on these types.

The rule of a [`Recurrence`](@ref) runs [the step](@ref explanation-step) backwards in time, with the symbols defined there.
With ``\bar x`` the cotangent of ``x``, each step from `stop` down to `start` computes

```math
\begin{aligned}
\big(\bar v_t,\ \bar s_{t-1}\big) &= M^{*}_t\big(\bar y_t,\ \bar s_t\big), \\
\bar \gamma_t &= \bar v_t \odot K_t \, p_t, \qquad \bar a_t = \bar v_t, \\
\bar p_t &= K_t^{\top} \big(\gamma_t \odot \bar v_t\big), \qquad
\bar K_t = \big(\gamma_t \odot \bar v_t\big) \, p_t^{\top}, \\
\bar y_{t-l} &\mathrel{+}= k_l \, \bar p_t, \qquad
\bar k_l \mathrel{+}= \bar p_t^{\top} y_{t-l}, \qquad l = 1, \dots, L,
\end{aligned}
```

where ``s_t`` is the modifiers' state and ``M^{*}_t`` their [`pullback!`](@ref ComposableRecurrences.pullback!) methods in reverse tuple order.
``\bar y_t`` holds the cotangent of the output plus what later steps added to it.
The coupling's `pullback!` for [`Pressure()`](@ref ComposableRecurrences.Pressure) gives ``\bar p_t`` and ``\bar K_t``.
The last line is for a kernel shared by every stratum.

A coupling, modifier or depletion form you write takes the rule in one of two ways.

| Component | Takes the rule |
|---|---|
| modifier or depletion form written as a pure [`step`](@ref ComposableRecurrences.step) | always, by its [local derivative](@ref adjoint-local-step) or its [`step_pullback`](@ref ComposableRecurrences.step_pullback) |
| coupling or modifier written with [`forward!`](@ref ComposableRecurrences.forward!) | with a `pullback!`, or declared [`islinear`](@ref ComposableRecurrences.islinear); otherwise plain AD |

`uses_adjoint` finds a component's `pullback!` from its methods, so writing the method is enough.
A component declared linear runs as the matrix its `forward!` gives, built once per call outside the rule.
A modifier that sets its starting state with `forward!` for [`Init()`](@ref ComposableRecurrences.Init) needs a `pullback!` for it too.
A [`Derived`](@ref ComposableRecurrences.Derived) parameter or kernel whose map holds floats sends the operator to plain AD, as no pullback reaches those floats.

The `Recurrence` constructor logs an `@info` when a component sends the operator to plain AD, naming the component and the reason.
It logs each message once per session.
A call sent to plain AD by its float or array types logs nothing.

### [The local derivative of a pure step](@id adjoint-local-step)

A pure step maps one stratum's value ``v``, state ``s`` and parameters ``\theta`` to a new value and state.
The rule's reverse pass needs the product of its Jacobian's transpose with the output cotangents,

```math
\big(\bar v,\ \bar s,\ \bar\theta\big) =
\Big(\frac{\partial (v', s')}{\partial (v, s, \theta)}\Big)^{\top}
\big(\bar v',\ \bar s'\big),
```

where a bar marks a cotangent and a prime the step's output.
It takes that product from one evaluation of `step` on dual numbers, each float of ``(v, s, \theta)`` seeded with a partial of its own.
A group step seeds its group's values and state in the same pass, and more than 24 floats take further passes.

The local derivative reaches every field that is a [parameter](@ref ComposableRecurrences.param), or a tuple or named tuple of parameters.
Integer fields, index ranges, integer arrays and functions without fields are structure, and reach the step unchanged.
A float array that is not a parameter, or a closure that captures a float, is out of its reach, so such a modifier sends the operator to plain AD.
Wrap an array in [`PerStratum`](@ref) or [`TimeVarying`](@ref) to make it a parameter.

The dual numbers compare by value only, as plain floats do.
So at a tie, such as `x > 0 ? y / x : zero(x)` at `x = 0`, the derivative is that of the branch the step takes.
A backend's own rule for a function with a kink can pick the other side, as for `abs` at zero and, on Mooncake, `clamp` at a bound.
The same holds for a [`Transform`](@ref ComposableRecurrences.Transform) whose map has no [local rule](@ref extending-local-rules).

## [Backends](@id adjoint-backends)

| Backend | Rule | Plain AD |
|---|---|---|
| ForwardDiff | never | always, on dual numbers |
| ReverseDiff | never | always, on tracked values |
| Mooncake forward | never | always |
| Enzyme forward | never | always |
| Mooncake reverse | when the call takes the rule | otherwise |
| Enzyme reverse | when the call takes the rule | otherwise |
| [Reactant](@ref extension-reactant) | never | always, on the traced program |

The targets are ForwardDiff, Mooncake and Enzyme.
The AD tests also run ReverseDiff, which is not a target.
Forward-mode backends run the same forward code with or without the rule, so a rule only changes the cost of reverse mode.
Forward mode costs one pass per parameter, so it suits a model with few parameters, and reverse mode one with many.
The [AD comparison](@ref ad-backends) times every backend on the same scenarios.

Enzyme reverse loses the derivatives of values passed through `vcat` of pair vectors, as in change points written `[1 => a; pairs]`.
Build them with `Pair.(starts, values)` or a comma-separated literal.
The [Enzyme page](@ref extension-enzyme) lists its other known issues.

Reactant traces a call into one compiled program and Enzyme differentiates that program, so the package's rules never run under it.
Its [support matrix](https://github.com/EpiAware/ComposableRecurrences.jl/blob/main/test/reactant/RESULTS.md) gives the result of every scenario of the AD tests, forward and reverse.
Most scenarios that do not run build components from traced values, such as sparse couplings and delay distributions, or branch with `if` on traced values in a modifier.
A model that does not run under Reactant runs unchanged on the other backends.

## [Which rules are kept](@id rule-policy)

A rule is kept only where it beats plain AD by about 10% in reverse mode on Mooncake or Enzyme.
[`NoAdjoint`](@ref ComposableRecurrences.NoAdjoint) wraps an operator so that its rules are turned off, which gives the plain AD time to compare with.
The [rule timings](@ref rule-timings) give each rule's time over that of plain AD.

Two rules stay on inside a `NoAdjoint` call, because plain AD is several times slower without them.

- Under Mooncake, a convolution adds each lag with `axpy!`, which Mooncake differentiates with its own rule.
- Under Enzyme, a sparse route coupling's pressure is differentiated by the coupling's own `pullback!`.

Rules for building components before the call also stay: the masses of a chain of delays and the movement matrix of `Redistribute(K, ε)`.

A recurrence of one stratum with one fixed lag, an `I` or `λ * I` coupling and no modifiers runs as a scan that keeps its running value in a register.
Random walks, cumulative sums from a seed and AR(1) series take it.
Mooncake takes the operator's rule for the scan, and Enzyme a rule on the scan alone, which is faster there.

## [Checking a rule](@id adjoint-checks)

A rule is checked against [plain AD](@ref compare-plain-ad) through `NoAdjoint`.
[`ComposableRecurrences.test_adjoint`](@ref) runs a backend's own rule tester on an operator's rule.
The [Mooncake](@ref extension-mooncake) and [EnzymeTestUtils](@ref extension-enzyme-test-utils) extensions add it.

## [Executors](@id executors)

An executor sets how an operator's loops over strata or output times run.
[`EXECUTOR`](@ref ComposableRecurrences.EXECUTOR) holds the one in use.

- [`Serial`](@ref ComposableRecurrences.Serial) runs each loop in order, and is the default.
- [`Threaded`](@ref ComposableRecurrences.Threaded) splits a loop across CPU threads.
- [`Parallel`](@ref ComposableRecurrences.Parallel) runs a loop as a kernel on a KernelAbstractions backend, such as a GPU.

On arrays that live on a GPU, `Serial` and `Threaded` both run as `Parallel` on the arrays' own backend.

Starting and joining tasks costs tens of microseconds, so `Threaded` runs a loop in order when its work is below `min_work`, 500 000 multiply-adds by default.
Raise `min_work` when threads slow a model down, and lower it when they speed up smaller loops.
The [`Threaded`](@ref ComposableRecurrences.Threaded) docstring says how the work of each loop is counted.

```julia
using Base.ScopedValues: with
using ComposableRecurrences: EXECUTOR, Threaded
with(EXECUTOR => Threaded(; min_work = 1_000_000)) do
    r(R; history = seed)
end
```

Each executor supports these backends.

| Executor | Forward run | ForwardDiff | Mooncake and Enzyme forward | Mooncake and Enzyme reverse |
|---|---|---|---|---|
| `Serial()` | yes | yes | yes | yes |
| `Threaded()` | yes | yes, threaded | yes, serial | the rule's passes threaded, plain AD serial |
| `Parallel(backend)` | yes | dual-number inputs | not tested | not tested on a GPU |

Mooncake and Enzyme do not differentiate tasks, so code they trace runs serially whatever executor is set.
A rule's forward pass is not traced, so it uses the set executor, and its reverse pass splits the strata the same way.
A coupling that mixes strata, a pairwise kernel, routes and modifiers that read across strata run their reverse steps on the calling task.
Cotangents of parameters shared between threads are summed after the loop, so they agree with `Serial()` up to rounding.
Cotangents of the inputs, the history and an `S × T` gain or `add` match exactly.

## [GPU arrays](@id gpu-arrays)

A call on arrays that live on a GPU runs each loop over strata or output times as one kernel.
The [GPUArrays page](@ref extension-gpuarrays) has a runnable example.

- Independent strata are one kernel per call, with each thread stepping its stratum through time.
- Strata that mix are one kernel per step, with the time loop on the host.
  Such a recurrence pays a kernel launch per step, so a GPU pays off only with many strata.

Every array the call reads must live on the same device: the inputs, gain, `add`, history, a resumed state, the kernel, the coupling and the modifiers' parameters.
A call that mixes device inputs with a host float array is an error.
`Adapt.adapt(CuArray, r)` moves every parameter of an operator `r` to the device, and buffers, states and outputs are allocated from the inputs.

A GPU runs `Float32` much faster than `Float64`.
An output takes its float type from every array and number a call holds, so one `Float64` scalar parameter, such as a population, promotes the run to `Float64`.
[`convert_floats(Float32, r)`](@ref ComposableRecurrences.convert_floats) converts every float of `r`, so `Adapt.adapt(CuArray, convert_floats(Float32, r))` runs on the device in `Float32`.

Every operator, coupling and built-in modifier runs on a device, as do `pressure`, `window_sums`, `kernel_weights` and a convolution's transpose.
Three points need care.

- A sparse coupling is a device sparse matrix in CSR form.
  Another device sparse form is converted to CSR when the recurrence is built, where the array package can convert it.
- A modifier type you write that holds arrays needs an `Adapt.adapt_structure` method.
  Arrays captured by the function of a `Transform` or `Derived` are not moved.
- A coupling you write, a modifier whose step runs on the whole vectors and an `Init` get the device vectors on the host.
  Their `forward!` must use array operations, such as broadcasts and `mul!`, as a loop over entries stops with a scalar-indexing error.
  A pointwise or blockwise modifier's step runs inside a kernel, so it may loop over its entries.

The package's rules run on device arrays for these calls.

- A convolution whose kernel is fixed, time-varying or computed from coefficients (a `Survival` or `Derived` kernel).
- A recurrence with such a kernel or a `Pairwise` one, with an identity, scalar, `Diagonal`, dense or CSR coupling, fixed or over time, and with the built-in modifiers.
- A recurrence over routes whose couplings are matrices on the device and whose kernels are fixed.
- A modifier you write that is a pure `step`, or that runs per stratum or on fixed groups of strata with scalar parameters.
- `pressure`, `window_sums`, `kernel_weights`, a convolution's transpose and a run that returns its modifiers' traces.

These calls take plain AD on device arrays.

- A kernel given by change points.
- Routes with a coupling that is not a matrix, or with a time-varying kernel.
- A `Redistribute` whose moves are a time-varying array.
- A modifier you write that works on the whole step, holds an array or has a `pullback!` for the whole step.

The forward run and the rules' passes are tested on JLArrays, which run kernels on the CPU.
Mooncake and Enzyme are not tested on device arrays, so take forward-mode derivatives there with dual-number inputs.
`ForwardDiff.gradient` seeds its inputs by scalar indexing, so build the duals directly, as the [GPUArrays page](@ref extension-gpuarrays) does.

## [Performance](@id performance-summary)

The aim is to be as fast as hand-written code with hand-written gradients.
Each documented example is timed on its forward run and on its gradient under ForwardDiff, Mooncake reverse and Enzyme reverse.
Each tutorial shows its own times under its Performance heading, and the plots here compare every example at once.

```@setup performance
using ComposableRecurrences
include(joinpath(pkgdir(ComposableRecurrences), "docs", "performance.jl"))
```

### [Against hand-written code](@id benchmarks-hand-written)

Each example is timed against a hand-written loop of the same model, differentiated by the same backend.

```@example performance
speedup_plot() # hide
```

Reverse-mode gradients gain most, because the package's rules replace differentiating the loop.
The forward run and ForwardDiff use no rules, so they are near the loop's speed, and slower than it on some examples.

### Against plain AD

The same examples are timed with the package's rules turned off by [`NoAdjoint`](@ref ComposableRecurrences.NoAdjoint), on the two backends that call them.

```@example performance
speedup_plot(; reference = :plain_ad) # hide
```

Enzyme has no plain AD time on the spatial model, where it gives a wrong gradient on a repeated sparse `mul!`.

### Against hand-written rules

Some examples also have a hand loop with hand-written Mooncake rules, which is what a modeller would otherwise write for speed.

```@example performance
speedup_plot(; reference = :hand_rules) # hide
```

### The data

The plots read `benchmark/results/docs.csv`, so the docs build times nothing.
Each example is a case in `test/ADFixtures/src/matrix_cases.jl`, and `task -t benchmark/Taskfile.yml matrix-docs` regenerates the file.
[Performance over time](@ref benchmarks) tracks the same suite across commits.
