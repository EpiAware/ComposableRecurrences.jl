# [Writing new types](@id extending)

This page is for a reader who wants a modifier the package does not ship.
It assumes the [operators](@ref explanation-operators) and [modifiers](@ref explanation-modifiers) pages are familiar.
A modifier is a type with a [`step`](@ref ComposableRecurrences.step) method: a pure function that maps the value and state of one stratum at one time to the new value and state.
One modifier is defined below, run in a model, differentiated and checked.
Steps on groups of strata, traces, depletion forms, couplings and parameters each have [a page of their own](@ref extending-next).

```@setup extending
using ComposableRecurrences
snippets = joinpath(pkgdir(ComposableRecurrences), "docs", "src", "developer")
include(joinpath(snippets, "snippets", "setup.jl"))
```

The examples use `CR` for the package.

```julia
using ComposableRecurrences
const CR = ComposableRecurrences
```

## [A pointwise modifier](@id extending-pointwise)

A pointwise modifier acts on each stratum separately.
The example is exponential smoothing,

```math
s_t = a \, s_{t-1} + (1 - a) \, v_t, \qquad v'_t = s_t,
```

where ``v_t`` is the value the modifier receives at time ``t`` and ``v'_t`` the value it passes on.
The state is ``s_t`` and the smoothing weight ``a``.

```@example extending
include(snippet("smooth.jl")) # hide
show_snippet("smooth.jl") # hide
```

The method `step` takes the parameters `θ`, the value `v` and the state `s`, and returns the new value and state.
The named tuple `θ` has one entry per field of the type, each read at the stratum and time, so `θ.a` is the smoothing weight there.
A step reads its parameters from `θ`, as the gradient is taken with respect to `θ`.

::: details Fields read from the modifier

Inside the step a float parameter field of the modifier holds no value, so `m.a * v` is an `ArgumentError`.
Fields that are not floats, such as a `Bool` or a function, are read from the modifier.

:::

The method [`init`](@ref ComposableRecurrences.init) returns the state before the first step from the stratum's history, here its last value.
A modifier that keeps state has an `init`: there is no default, and a call without one is an `ArgumentError`.
`init(::Smooth, θ, history) = 0` starts the state at zero.
A modifier that keeps no state declares [`isstateless`](@ref ComposableRecurrences.isstateless) in place of an `init`, and its `step` receives `nothing` as `s`.

::: details Parameter forms and where the step runs

A field may hold any [parameter](@ref ComposableRecurrences.param) with the same `step`: a number, a [`PerStratum`](@ref) for one value per stratum, a [`TimeVarying`](@ref) for one per time, or `TimeVarying(PerStratum(A))` for both.
A field that is not a parameter, such as an integer or an index vector, reaches `step` unchanged.

The same method runs in every loop of the package: serially, under [`Threaded()`](@ref ComposableRecurrences.Threaded) and inside a kernel on a device array.
It therefore takes its arguments untyped, allocates nothing and writes nothing.
[Rules for every type](@ref extending-rules) lists the full requirements.

:::

## [In a model](@id extending-model)

A modifier is passed in the `modifiers` tuple of an operator, and the modifiers act in the order of the tuple.
With `Smooth` before a [`Depletion`](@ref ComposableRecurrences.Depletion), each step is

```math
y_t = h\Big(f\big(\gamma_t \sum_{l} k_l \, y_{t-l},\ s_{t-1}\big)\Big),
```

where ``f`` is the smoothing step and ``h`` the depletion draw.
The kernel weight at lag ``l`` is ``k_l``, the gain ``\gamma_t`` and the output ``y_t``.
The example returns the time of the peak for three smoothing weights.

```@example extending
seed = [1.0, 2.0, 3.0]
N = 10_000.0
pool = CR.Depletion(N; pools = (S = N - sum(seed),))
model(a) = Recurrence(
    [0.1, 0.3, 0.3, 0.2, 0.1]; modifiers = (Smooth(a), pool)
)
[argmax(model(a)(fill(1.8, 80); history = seed)) for a in (0.0, 0.5, 0.8)]
```

The model is differentiable on every [backend](@ref adjoint-backends) without further methods.
In reverse mode the operator's [rule](@ref adjoint-routing) differentiates `step` with one forward-mode pass over `(v, s, θ)` at each stratum and time.
The example compares a reverse-mode gradient with a forward-mode one.

```@example extending
using DifferentiationInterface, ForwardDiff, Mooncake

loss(a) = sum(model(a[1])(fill(1.8, 80); history = seed))
gradient(loss, AutoMooncake(; config = nothing), [0.5]) ≈
    gradient(loss, AutoForwardDiff(), [0.5])
```

## [Its pullback](@id extending-pullback)

A [`step_pullback`](@ref ComposableRecurrences.step_pullback) method returns the cotangents of the step's inputs in closed form, in place of the forward-mode pass.
The method is optional.
It is needed in two cases: where a benchmark shows it to be faster, and where the forward-mode pass multiplies zero by an infinite slope and returns `NaN` ([A form at an empty pool](@ref extending-form-empty)).
For the smoothing step the new value and the new state are both ``s'``, so

```math
\bar g = \bar v' + \bar s', \qquad
\bar v = (1 - a) \, \bar g, \qquad
\bar s = a \, \bar g, \qquad
\bar a = (s - v) \, \bar g,
```

where a bar marks a cotangent, the gradient of a scalar loss with respect to that quantity.
The sum of the cotangents of the two outputs is ``\bar g``, and ``v`` and ``s`` are the value and state before the step.

The method takes the arguments of `step`, then the cotangents of the new value and state.
It returns the cotangents of the value and state before the step, and a named tuple of the cotangents of the parameters, named as in `θ`.

::: details When a `step_pullback` is not called

A typed `step_pullback` is not called.
The forward-mode pass is used in its place, so the gradient is unchanged and only the speed differs.
[`gradient_routes`](@ref ComposableRecurrences.gradient_routes) and the `:step` check below report which of the two a modifier takes.

:::

```@example extending
function CR.step_pullback(::Smooth, θ, v, s, v̄′, s̄′)
    ḡ = v̄′ + s̄′
    return (1 - θ.a) * ḡ, θ.a * ḡ, (; a = (s - v) * ḡ)
end

CR.step_pullback(Smooth(0.5), (; a = 0.5), 2.0, 1.0, 1.0, 0.5)
```

The result holds the cotangents of the value and the state, then the named tuple with the cotangent of `a`.

## [A step on a group of strata](@id extending-group-step)

A blockwise modifier acts on groups of a fixed number of strata.
It declares the group shape with [`blocks`](@ref ComposableRecurrences.blocks) as `(nv, ns)`, the number of values and of state entries per group, and its `step` takes and returns them as tuples.
The example moves a share ``a`` of the first value of each pair to the second and keeps the amount moved as its state,

```math
x = a \, v_1, \qquad v'_1 = v_1 - x, \qquad v'_2 = v_2 + x, \qquad s' = x,
```

where ``v_1`` and ``v_2`` are the pair's values and ``x`` the amount moved.

```@example extending
struct Transfer{A}
    a::A
end
CR.blocks(::Transfer) = (2, 1)
CR.init(::Transfer, θ, history) = 0
function CR.step(::Transfer, θ, v, s)
    x = θ.a * v[1]
    return (v[1] - x, v[2] + x), (x,)
end

r = Recurrence([0.6, 0.4]; modifiers = (Transfer(PerStratum([0.1, 0.3])),))
r(fill(1.1, 4, 3); history = ones(4, 2))
```

With `blocks` `(2, 1)` the four strata form two groups: strata 1 and 2 hold the first value of each group, strata 3 and 4 the second, and each group keeps one state entry.
A parameter is read at the group, so the `PerStratum` holds one entry per group.
[Steps across strata](@ref extending-steps) gives the layout in general.

## [Checking a new type](@id extending-checks)

[`PieceInterface`](@ref ComposableRecurrences.PieceInterface) is the conformance test for a new type.
It takes one `Arguments` per role, and the optional checks named in braces; [Checking your type](@ref overview-gradients) lists every check.

::: details What the `:step` check requires

The `:step` check requires that the result type of `step` is inferred and that `step_pullback` agrees with the forward-mode pass.
It also requires that no method of `step`, `init`, `step_pullback` or `trace` types its arguments after the modifier.
The check fails a step that reads a parameter from the modifier's fields and not from `θ`, as the gradient with respect to that parameter would be zero.

:::

```@example extending
using Interfaces: Interfaces, Arguments

m = Smooth(PerStratum([0.3, 0.6]))
Interfaces.test(
    CR.PieceInterface{(:nstate, :pullback, :step)}, Smooth,
    [
        Arguments(; piece = m, role = CR.Init(), args = (zeros(2), ones(2, 3))),
        Arguments(;
            piece = m, role = CR.Step(), args = ([1.0, 2.0], [0.5, 0.5], 1)
        ),
    ]
)
```

The rule is checked against plain automatic differentiation (AD) of the operator's code, which [`NoAdjoint`](@ref ComposableRecurrences.NoAdjoint) selects.
The comparison uses a reverse-mode backend, Mooncake or Enzyme, as forward-mode backends do not take the rule, and a loss that depends on every parameter.

```@example extending
smooth(a) = Recurrence([0.5, 0.5]; modifiers = (Smooth(a[1]),))
abs2_loss(op) = a -> sum(abs2, op(a)(fill(1.2, 30); history = [1.0, 2.0]))
backend = AutoMooncake(; config = nothing)
gradient(abs2_loss(smooth), backend, [0.3]) ≈
    gradient(abs2_loss(CR.NoAdjoint ∘ smooth), backend, [0.3])
```

## [On a device array](@id extending-device)

A call whose arrays are device arrays, such as GPU arrays, runs its loop over strata as a kernel on the device ([Running on GPU arrays](@ref extension-gpuarrays)).
The package calls `step`, `init`, `trace` and the local derivative or `step_pullback` inside that kernel, so the forward run, the rule's reverse pass and the trace need no method written for the device.
The author of a modifier writes one method for it: `Adapt.adapt_structure`, which moves the arrays its parameters hold.

::: details What a device compiler accepts

A device compiler accepts a `step` under these conditions.

- Each field is a bits type, such as a number or a `Val`, or a parameter that holds device arrays.
- The method allocates nothing and captures no host array.
- The method raises no error whose message interpolates a value.
- The number type of the result follows the arguments, so that `Float32` inputs give `Float32` results.

:::

The example runs `Smooth` with one weight per stratum in single precision on a `JLArray`, and compares the output with the host run.

```@example extending
using Adapt, JLArrays, KernelAbstractions

Adapt.adapt_structure(to, m::Smooth) = Smooth(adapt(to, m.a))
weights = PerStratum(Float32[0.3, 0.6])
host = Recurrence(Float32[0.5, 0.5]; modifiers = (Smooth(weights),))
x = Float32[1.1 1.2 1.3 1.2; 0.9 1.0 1.1 1.0]
h = ones(Float32, 2, 2)
device = adapt(JLArray, host)
y = device(JLArray(x); history = JLArray(h))
typeof(y), Array(y) ≈ host(x; history = h)
```

The output stays a `JLArray` and matches the host run.

[`gradient_routes`](@ref ComposableRecurrences.gradient_routes) with `devices` checks a modifier on a device.
It runs the rule's forward and reverse pass on the host and on each device, and throws unless the cotangents agree.
The rows with `rule passes` time those two passes.

```@example extending
devices = (; JLArray = a -> adapt(JLArray, a))
CR.gradient_routes(backend, host, x; history = h, devices)
nothing # hide
```

::: details Limits of the device support

The device support has these limits.

- JLArrays runs each kernel as Julia code on the CPU, so it checks the kernel's result and not the conditions a device compiler sets.
  The OpenCL workflow compiles the pure steps of `test/device/rules.jl` as device code, on the CPU device of pocl.
  No user modifier has been run on a physical GPU.
- A user's whole-step modifier does not take the rule on a device: the operator takes plain AD there.
- [`PieceInterface`](@ref ComposableRecurrences.PieceInterface) checks a modifier on host arrays.

:::

## [Under Reactant](@id extending-reactant)

[Reactant](@ref extension-reactant) traces a call into one compiled program: each number in `step` is then a traced value, and a comparison of traced values is not a `Bool`.
A `step` therefore has no branch on a value ([Traced values](@ref extending-traced)).
A branch written with `if`, `&&`, `||` or the ternary operator on a traced comparison raises a `TypeError` when the call is compiled.
The same step written with `ifelse`, `min`, `max` or `clamp` compiles, with no method written for Reactant.

```julia
# Refused under Reactant: a branch on a value.
CR.step(::Cap, θ, v, s) = (v > θ.c ? θ.c : v, nothing)
# Compiles: both arms are computed and one is selected.
CR.step(::Cap, θ, v, s) = (ifelse(v > θ.c, θ.c, v), nothing)
CR.step(::Cap, θ, v, s) = (min(v, θ.c), nothing)
```

::: details Branches, ties and untested paths under Reactant

A branch on a type, a size or an integer field is known when the model is built and is unaffected.
Both arms of an `ifelse` are computed, so neither may throw, and for a gradient neither may be `NaN` or infinite where it is not selected.
Reactant differentiates the traced program, so a `step_pullback` is not called.
Reading one entry of a traced array in the code around a model needs `Reactant.@allowscalar`.

`Smooth` has no branch and compiles as written.
The test "Reactant traces a user's pure step without a branch" in `test/reactant/extension_check.jl` compiles these steps and compares the forward run and the reverse-mode gradient with the host.
At an exact tie, where both arguments of `min` are equal, the reverse-mode gradient under Reactant is that of the first argument and the gradient of the host run is that of the second.
A user's `trace` method and a user's blockwise step have not been run under Reactant.
The Reactant support matrix in `test/reactant` lists what else runs ([Testing and benchmarking](@ref testing)).

:::

## [Steps that read every stratum](@id extending-every-stratum)

A modifier whose step reads every stratum at once, such as a mean over strata, has no pure form and is written with [the roles](@ref extending-roles).

## [Where next](@id extending-next)

- [Steps across strata](@ref extending-steps): blockwise steps and whole-step modifiers.
- [Traces](@ref extending-trace): the series a modifier records at each step.
- [Depletion forms](@ref extending-form): the draw of a `Depletion` as a pure step.
- [Couplings](@ref extending-coupling): the mixing of strata.
- [Parameters and gradients](@ref extending-parameters): parameter forms, the gradient mirror and local rules for maps.
- [Rules for every type](@ref extending-rules): untyped arguments, number types and threads.
- [Performance](@ref extending-performance): timings and specialised methods.
- [Trimmed builds and shared libraries](@ref trimming): standalone executables and C-callable shared libraries with `JuliaC`.
- [Extension API](@ref overview-extending): every function, role and check.
