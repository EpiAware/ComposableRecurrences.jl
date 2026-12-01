# [Writing new types](@id extending)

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
A step reads its parameters from `θ` and not from the modifier, as the gradient is taken with respect to `θ`.

The method [`init`](@ref ComposableRecurrences.init) returns the state before the first step from the stratum's history, here its last value.
A modifier that keeps state has an `init`: there is no default, and a call without one is an `ArgumentError`.
`init(::Smooth, θ, history) = 0` starts the state at zero.
A modifier that keeps no state declares [`isstateless`](@ref ComposableRecurrences.isstateless) in place of an `init`, and its `step` receives `nothing` as `s`.

A field may hold any [parameter](@ref ComposableRecurrences.param) with the same `step`: a number, a [`PerStratum`](@ref) for one value per stratum, a [`TimeVarying`](@ref) for one per time, or `TimeVarying(PerStratum(A))` for both.
A field that is not a parameter, such as an integer or an index vector, reaches `step` unchanged.

The same method runs in every loop of the package: serially, under [`Threaded()`](@ref ComposableRecurrences.Threaded) and inside a kernel on a device array.
It therefore takes its arguments untyped, allocates nothing and writes nothing.
[Rules for every type](@ref extending-rules) lists the full requirements.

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
A typed `step_pullback` is not called: the forward-mode pass is used in its place, so the gradient is unchanged and only the speed differs.
[`gradient_routes`](@ref ComposableRecurrences.gradient_routes) and the `:step` check below report which of the two a modifier takes.

```@example extending
function CR.step_pullback(::Smooth, θ, v, s, v̄′, s̄′)
    ḡ = v̄′ + s̄′
    return (1 - θ.a) * ḡ, θ.a * ḡ, (; a = (s - v) * ḡ)
end

CR.step_pullback(Smooth(0.5), (; a = 0.5), 2.0, 1.0, 1.0, 0.5)
```

## [A step on a group of strata](@id extending-group-step)

A blockwise modifier acts on groups of a fixed number of strata.
It declares the group shape with [`blocks`](@ref ComposableRecurrences.blocks) as `(nv, ns)`, the number of values and of state entries per group, and its `step` takes and returns them as tuples.
The example moves a share ``a`` of the first value of each pair to the second and keeps the amount moved as its state,

```math
x = a \, v_1, \qquad v'_1 = v_1 - x, \qquad v'_2 = v_2 + x, \qquad s' = x,
```

where ``v_1`` and ``v_2`` are the pair's values and ``x`` the amount moved.

```@example extending
struct Shift{A}
    a::A
end
CR.blocks(::Shift) = (2, 1)
CR.init(::Shift, θ, history) = 0
function CR.step(::Shift, θ, v, s)
    x = θ.a * v[1]
    return (v[1] - x, v[2] + x), (x,)
end

r = Recurrence([0.6, 0.4]; modifiers = (Shift(PerStratum([0.1, 0.3])),))
r(fill(1.1, 4, 3); history = ones(4, 2))
```

With `blocks` `(2, 1)` the four strata form two groups: strata 1 and 2 hold the first value of each group, strata 3 and 4 the second, and each group keeps one state entry.
A parameter is read at the group, so the `PerStratum` holds one entry per group.
[Steps across strata](@ref extending-steps) gives the layout in general.

## [Checking a new type](@id extending-checks)

[`PieceInterface`](@ref ComposableRecurrences.PieceInterface) is the conformance test for a new type.
It takes one `Arguments` per role, and the optional checks named in braces; [Checking your type](@ref overview-gradients) lists every check.
The `:step` check requires that the result type of `step` is inferred and that `step_pullback` agrees with the forward-mode pass.
It also requires that no method of `step`, `init`, `step_pullback` or `trace` types its arguments after the modifier.
The check fails a step that reads a parameter from the modifier's fields and not from `θ`, as the gradient with respect to that parameter would be zero.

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

## [Steps that read every stratum](@id extending-every-stratum)

A whole-step modifier is one whose step reads every stratum at once, such as a mean over strata or a library call on the whole vector.
It has no pure form and is written with [the roles](@ref extending-roles): a [`forward!`](@ref ComposableRecurrences.forward!) method that updates the values `v` and the state `s` of every stratum in place.
It runs on host arrays only, and takes the rule when it has a [`pullback!`](@ref ComposableRecurrences.pullback!) or is declared [linear](@ref ComposableRecurrences.islinear).
Without either, the whole operator takes plain AD.

## [Where next](@id extending-next)

- [Steps across strata](@ref extending-steps): blockwise steps and whole-step modifiers.
- [Traces](@ref extending-trace): the series a modifier records at each step.
- [Depletion forms](@ref extending-form): the draw of a `Depletion` as a pure step.
- [Couplings](@ref extending-coupling): the mixing of strata.
- [Parameters and gradients](@ref extending-parameters): parameter forms, the gradient mirror and local rules for maps.
- [Rules for every type](@ref extending-rules): untyped arguments, number types and threads.
- [Performance and trimming](@ref extending-performance): timings, trimmed executables and specialised methods.
- [Extension API](@ref overview-extending): every function, role and check.
