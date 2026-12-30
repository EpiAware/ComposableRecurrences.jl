# Gradient rules, AD backends, executors and GPU arrays

Every call of an operator is differentiable by automatic differentiation (AD). This page states how the gradient of a call is computed, which AD backends are supported, and how the executors run a call on CPU threads and on GPU arrays. It is for a reader choosing a backend or an executor, or writing a type that should take the rule. The [API overview](/explanation/api-overview#api-overview) defines the terms used, and [Performance](/benchmarks/performance#performance-summary) gives the timings.

## Rules and plain AD

Each operator call is differentiated in one of two ways.
- The _rule_ is a reverse pass written for the operator, which the [Mooncake](/extensions/mooncake#extension-mooncake) and [Enzyme](/extensions/enzyme#extension-enzyme) extensions register.

- Under _plain AD_ the backend differentiates the operator's forward loop.

A call takes the rule when each of its components takes it, as in the table below, and every float it holds is a `Float16`, `Float32` or `Float64`. The choice depends only on these types.

The rule of a [`Recurrence`](/lib/public#ComposableRecurrences.Recurrence) runs [the step](/explanation/operators#explanation-step) backwards in time, with the symbols defined there. With $\bar x$ the cotangent of $x$, each step from `stop` down to `start` computes

$$\begin{aligned}
\big(\bar v_t,\ \bar s_{t-1}\big) &= M^{*}_t\big(\bar y_t,\ \bar s_t\big), \\
\bar \gamma_t &= \bar v_t \odot K_t \, p_t, \qquad \bar a_t = \bar v_t, \\
\bar p_t &= K_t^{\top} \big(\gamma_t \odot \bar v_t\big), \qquad
\bar K_t = \big(\gamma_t \odot \bar v_t\big) \, p_t^{\top}, \\
\bar y_{t-l} &\mathrel{+}= k_l \, \bar p_t, \qquad
\bar k_l \mathrel{+}= \bar p_t^{\top} y_{t-l}, \qquad l = 1, \dots, L,
\end{aligned}$$

where $s_t$ is the modifiers' state and $M^{*}_t$ their [`pullback!`](/lib/public#ComposableRecurrences.pullback!) methods in reverse tuple order. $\bar y_t$ holds the cotangent of the output plus what later steps added to it. The coupling's `pullback!` for [`Pressure()`](/lib/public#ComposableRecurrences.Pressure) gives $\bar p_t$ and $\bar K_t$. The last line is for a kernel shared by every stratum.

A user-written coupling, modifier or depletion form takes the rule in one of two ways.

|                                                                                     Component |                                                                                                                                                     Takes the rule |
| ---------------------------------------------------------------------------------------------:| ------------------------------------------------------------------------------------------------------------------------------------------------------------------:|
| modifier or depletion form written as a pure [`step`](/lib/public#ComposableRecurrences.step) | always, by its [local derivative](/explanation/adjoints-and-backends#adjoint-local-step) or its [`step_pullback`](/lib/public#ComposableRecurrences.step_pullback) |
|    coupling or modifier written with [`forward!`](/lib/public#ComposableRecurrences.forward!) |                                                       with a `pullback!`, or declared [`islinear`](/lib/public#ComposableRecurrences.islinear); otherwise plain AD |

The package finds a component's `pullback!` from its methods, so writing the method is enough. [`gradient_routes`](/lib/public#ComposableRecurrences.gradient_routes) gives the routes a recurrence can take, with the gradient time of each.

>
> A component declared linear runs as the matrix its `forward!` gives, built once per call outside the rule. A modifier that sets its starting state with `forward!` for [`Init()`](/lib/public#ComposableRecurrences.Init) needs a `pullback!` for it too. A [`Derived`](/lib/public#ComposableRecurrences.Derived) parameter or kernel whose map holds floats sends the operator to plain AD, as no pullback reaches those floats.
>

The `Recurrence` constructor logs an `@info` when a component sends the operator to plain AD, naming the component and the reason. It logs each message once per session.

>
> The rule also needs the call's numbers and arrays to be ones it can read and write. It takes IEEE floats and integers, held in an `Array`, a sparse matrix, a `Diagonal`, or a view, reshape, transpose or adjoint of an `Array`. A range, and a `PermutedDimsArray`, `Symmetric` or `Hermitian` of an `Array`, is copied to an `Array` on the way into the rule. The backend differentiates that copy, so a range built from parameters keeps their gradients. This holds for the kernel, the coupling, a modifier's parameters, the input and the history. A call with any other array type, such as a static array or a symmetric wrapper of a sparse matrix, takes plain AD. So does a call with a field of abstract type. A reverse-mode backend that would have run the rule then logs the same `@info` once, naming the field or argument and its type. A call on dual numbers, tracked values, `BigFloat` or another number type that no rule runs takes plain AD by design and logs nothing.
>

### The local derivative of a pure step

A pure step maps one stratum's value $v$, state $s$ and parameters $\theta$ to a new value and state. The rule's reverse pass needs the product of its Jacobian's transpose with the output cotangents,

$$\big(\bar v,\ \bar s,\ \bar\theta\big) =
\Big(\frac{\partial (v', s')}{\partial (v, s, \theta)}\Big)^{\top}
\big(\bar v',\ \bar s'\big),$$

where a bar marks a cotangent and a prime the step's output. It takes that product from one evaluation of `step` on dual numbers, each float of $(v, s, \theta)$ seeded with a partial of its own. A group step seeds its group's values and state in the same pass, and more than 24 floats take further passes.

>
> The local derivative reaches every field that is a [parameter](/lib/public#ComposableRecurrences.param), or a tuple or named tuple of parameters. Integer fields, index ranges, integer arrays and functions without fields are structure, and reach the step unchanged. A float array that is not a parameter, or a closure that captures a float, is out of its reach, so such a modifier sends the operator to plain AD. Wrap an array in [`PerStratum`](/lib/public#ComposableRecurrences.PerStratum) or [`TimeVarying`](/lib/public#ComposableRecurrences.TimeVarying) to make it a parameter.
>

>
> The dual numbers compare by value only, as plain floats do. So at a tie, such as `x > 0 ? y / x : zero(x)` at `x = 0`, the derivative is that of the branch the step takes. A backend's own rule for a function with a kink can pick the other side, as for `abs` at zero and, on Mooncake, `clamp` at a bound. The same holds for a [`Transform`](/lib/public#ComposableRecurrences.Transform) whose map has no [closed-form derivative](/developer/extending-parameters#extending-map-derivatives).
>

## Backends

|                                                       Backend |                                             Rule |                      Plain AD |
| -------------------------------------------------------------:| ------------------------------------------------:| -----------------------------:|
|                                                   ForwardDiff |                                            never |       always, on dual numbers |
| [ReverseDiff](/extensions/reverse-diff#extension-reversediff) | when the call is a `Recurrence` or `Convolution` |  otherwise, on tracked values |
|                                              Mooncake forward |                                            never |                        always |
|                                                Enzyme forward |                                            never |                        always |
|                                              Mooncake reverse |                     when the call takes the rule |                     otherwise |
|                                                Enzyme reverse |                     when the call takes the rule |                     otherwise |
|           [Reactant](/extensions/reactant#extension-reactant) |                                            never | always, on the traced program |

The supported backends are ForwardDiff, ReverseDiff, Mooncake and Enzyme, and the AD tests run each of them. ReverseDiff records a `Recurrence` or `Convolution` call with tracked values as one node on its tape, whose reverse pass is the rule, and differentiates the plain code otherwise, as a tape or a compiled tape. Forward-mode backends run the same forward code with or without the rule, so a rule only changes the cost of reverse mode. Forward mode costs one pass per parameter and reverse mode one pass per output, so forward mode is the cheaper for a model with few parameters. The [AD comparison](/benchmarks/ad-comparison#ad-backends) times every backend on the same scenarios.

>
> Reactant traces a call into one compiled program and Enzyme differentiates that program, so the package's rules never run under it. Its [support matrix](https://github.com/EpiAware/ComposableRecurrences.jl/blob/main/test/reactant/RESULTS.md) gives the result of every scenario of the AD tests, forward and reverse. Most scenarios that do not run build components from traced values, such as sparse couplings and delay distributions, or branch with `if` on traced values in a modifier. A model that does not run under Reactant runs unchanged on the other backends.
>

## Which rules are kept

A rule is kept only where it beats plain AD by about 10% in reverse mode on Mooncake or Enzyme. [`NoAdjoint`](/lib/public#ComposableRecurrences.NoAdjoint) wraps an operator so that its rules are turned off, which gives the plain AD time to compare with. The [rule timings](/developer/testing#rule-timings) give each rule's time over that of plain AD.

>
> Two rules stay on inside a `NoAdjoint` call.
> - Under Mooncake, a convolution adds each lag with `axpy!`, which Mooncake differentiates with its own rule.
>
> - Under Enzyme, a sparse route coupling's pressure is differentiated by the coupling's own `pullback!`.
>
>
> Rules for building components before the call also stay: the masses of a chain of delays and the movement matrix of `Redistribute(K, ε)`.
>

>
> A recurrence of one stratum with one fixed lag, an `I` or `λ * I` coupling and no modifiers runs as a scan that keeps its running value in a register. Random walks, cumulative sums from a seed and AR(1) series take it. Mooncake takes the operator's rule for the scan, and Enzyme a rule on the scan alone.
>

## Checking a rule

A rule is checked against [plain AD](/developer/testing#compare-plain-ad) through `NoAdjoint`. [`ComposableRecurrences.test_adjoint`](/lib/public#ComposableRecurrences.test_adjoint) runs a backend's own rule tester on an operator's rule. The [Mooncake](/extensions/mooncake#extension-mooncake) and [EnzymeTestUtils](/extensions/enzyme-test-utils#extension-enzyme-test-utils) extensions add it.

## Executors

An executor sets how an operator's loops over strata or output times run. [`EXECUTOR`](/lib/public#ComposableRecurrences.EXECUTOR) holds the one in use.
- [`Serial`](/lib/public#ComposableRecurrences.Serial) runs each loop in order, and is the default.

- [`Threaded`](/lib/public#ComposableRecurrences.Threaded) splits a loop across CPU threads.

- [`Parallel`](/lib/public#ComposableRecurrences.Parallel) runs a loop as a kernel on a KernelAbstractions backend, such as a GPU.

On arrays that live on a GPU, `Serial` and `Threaded` both run as `Parallel` on the arrays' own backend.

Starting and joining tasks has a fixed cost, so `Threaded` runs a loop in order when its work is below `min_work`, 500 000 multiply-adds by default. The [`Threaded`](/lib/public#ComposableRecurrences.Threaded) docstring states how the work of each loop is counted. The threshold is set per call:

```julia
using Base.ScopedValues: with
using ComposableRecurrences: EXECUTOR, Threaded
with(EXECUTOR => Threaded(; min_work = 1_000_000)) do
    r(R; history = seed)
end
```

The executors support the backends as follows.

|            Executor | Forward run |        ForwardDiff | ReverseDiff | Mooncake and Enzyme forward |                                  Mooncake and Enzyme reverse |
| -------------------:| -----------:| ------------------:| -----------:| ---------------------------:| ------------------------------------------------------------:|
|          `Serial()` |         yes |                yes |         yes |                         yes |                                                          yes |
|        `Threaded()` |         yes |      yes, threaded |  not tested |                 yes, serial |                  the rule's passes threaded, plain AD serial |
| `Parallel(backend)` |         yes | dual-number inputs |  not tested |                  not tested | yes on CUDA (`CuArray`), when the call takes the device rule |

>
> Mooncake and Enzyme do not differentiate tasks, so code they trace runs serially whatever executor is set. A rule's forward pass is not traced, so it uses the set executor, and its reverse pass splits the strata the same way. A coupling that mixes strata, a pairwise kernel, routes and modifiers that read across strata run their reverse steps on the calling task. Cotangents of parameters shared between threads are summed after the loop, so they agree with `Serial()` up to rounding. Cotangents of the inputs, the history and an `S × T` gain or `add` match exactly.
>

## GPU arrays

A call on arrays that live on a GPU runs each loop over strata or output times as one kernel. The [GPUArrays page](/extensions/gpuarrays#extension-gpuarrays) has a runnable example.
- Independent strata are one kernel per call, with each thread stepping its stratum through time.

- The groups of a modifier that steps a group of strata, such as a `Depletion` with several pools, are one kernel per call, unless the call records a trace.

- Strata that mix are one kernel per step, with the time loop on the host, so such a recurrence launches a kernel at every step.

Every array the call reads must live on the same device: the inputs, gain, `add`, history, a resumed state, the kernel, the coupling and the modifiers' parameters. A call that mixes device inputs with a host float array is an error. `Adapt.adapt(CuArray, r)` moves every parameter of an operator `r` to the device, and buffers, states and outputs are allocated from the inputs.

An output takes its float type from every array and number a call holds, so one `Float64` scalar parameter, such as a population, promotes the run to `Float64`. [`convert_floats(Float32, r)`](/lib/public#ComposableRecurrences.convert_floats) converts every float of `r`, so `Adapt.adapt(CuArray, convert_floats(Float32, r))` runs on the device in `Float32`.

Every operator, coupling and built-in modifier runs on a device, including coefficients given by change points, `contributions`, `pressure`, `window_sums`, `kernel_weights` and a convolution's transpose. Four restrictions apply.
- A kernel with [`Increments`](/lib/public#ComposableRecurrences.Increments) or [`Normalised`](/lib/public#ComposableRecurrences.Normalised) fills on the host, so its coefficients must be host arrays.

- A sparse coupling is a device sparse matrix in CSR form. Another device sparse form is converted to CSR when the recurrence is built, where the array package can convert it.

- A user-written modifier type that holds arrays needs an `Adapt.adapt_structure` method. Arrays captured by the function of a `Transform` or `Derived` are not moved.

- A user-written coupling, a modifier whose step runs on the whole vectors and an `Init` get the device vectors on the host. Their `forward!` must use array operations, such as broadcasts and `mul!`, as a loop over entries stops with a scalar-indexing error. A pointwise or blockwise modifier's step runs inside a kernel, so it may loop over its entries.

>
> The package's rules run on device arrays for these calls.
> - A convolution, or its `contributions` and `transpose`, whose kernel is fixed, time-varying (including ragged columns and change points) or computed from coefficients (a `Survival` or `Derived` kernel).
>
> - A recurrence with such a kernel or a `Pairwise` one, with an identity, scalar, `Diagonal`, dense or CSR coupling, fixed, over time or from change points, and with the built-in modifiers. Calls returning `Resume()` state or `Trace()` also take the rule.
>
> - A recurrence over routes whose couplings are matrices on the device and whose kernels are fixed.
>
> - A user-written modifier that is a pure `step`, or that runs per stratum or on fixed groups of strata with scalar parameters.
>
> - `pressure` (including computed kernels), `window_sums` and `kernel_weights`.
>
>

>
> These calls take plain AD on device arrays.
> - A convolution configured with `FFTMethod()` (which runs the direct sum on a device).
>
> - Routes with a coupling that is not a matrix, or with a time-varying kernel.
>
> - A `Redistribute` whose moves are a time-varying array.
>
> - A user-written modifier that works on the whole step, holds an array or has a `pullback!` for the whole step.
>
>

The forward run and the rules' passes are tested on JLArrays and OpenCL. End-to-end reverse-mode differentiation with Enzyme and Mooncake on GPU arrays is supported on CUDA (`CuArray`). Metal and OpenCL arrays support forward execution and forward-mode dual numbers. For compiled reverse-mode differentiation outside CUDA arrays, use [Reactant](/extensions/reactant#extension-reactant), which compiles traced arrays for XLA CPU or CUDA targets.
