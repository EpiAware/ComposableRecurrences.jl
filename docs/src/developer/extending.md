# [Writing new types](@id extending)

A new modifier is a type with a [`step`](@ref ComposableRecurrences.step) method, a pure function of one stratum's value and state.
One modifier built end to end shows each part, and the [pages after this one](@ref extending-next) cover couplings, steps that read every stratum and the other cases.

```@example extending
using ComposableRecurrences
const CR = ComposableRecurrences
```

## [A first modifier](@id extending-pointwise)

This modifier smooths each stratum exponentially:

```math
s_t = a \, s_{t-1} + (1 - a) \, v_t, \qquad v'_t = s_t,
```

where ``v_t`` is the value it receives, ``v'_t`` the value it passes on and ``s_t`` its state.

```@example extending
struct Smooth{A}
    a::A
end
CR.init(::Smooth, θ, history) = last(history)
function CR.step(::Smooth, θ, v, s)
    s′ = θ.a * s + (1 - θ.a) * v
    return s′, s′
end
nothing # hide
```

The method `step` takes the parameters `θ`, the value `v` and the state `s` of one stratum at one time, and returns the new value and state.
The parameters `θ` are a named tuple with one entry per field of the type, so `θ.a` is the field `a` read at this stratum and time.
The method [`init`](@ref ComposableRecurrences.init) returns the starting state from the stratum's history, here its last value; without it the state starts at zero.

The field `a` may be any [parameter](@ref ComposableRecurrences.param), and `step` stays the same: one number, [`PerStratum`](@ref) for one per stratum, [`TimeVarying`](@ref) for one per time, or `TimeVarying(PerStratum(A))` for both.
A field that is not a parameter, such as an integer or an index vector, reaches `step` unchanged.
Read parameters from `θ`, not from the modifier, as the gradient is taken in `θ`.

The same method runs in every loop of the package: in order, under [`Threaded()`](@ref ComposableRecurrences.Threaded) and inside a kernel on a device array.
So it takes its arguments untyped, allocates nothing and writes nothing.
[Rules for every type](@ref extending-rules) lists what else a step must respect, such as taking dual numbers.

## [In a model](@id extending-model)

The modifier goes in the modifier tuple beside the built-in ones.
Placed before [`Depletion`](@ref ComposableRecurrences.Depletion), it smooths the infections drawn from the pool.
With ``f`` the smoothing and ``h`` the depletion draw, each step gives

```math
y_t = h\Big(f\big(\gamma_t \sum_{l} k_l \, y_{t-l},\ s_{t-1}\big)\Big),
```

where ``k_l`` is the kernel, ``\gamma_t`` the gain and ``y_t`` the output.
More smoothing delays the peak.

```@example extending
seed = [1.0, 2.0, 3.0]
N = 10_000.0
pool = CR.Depletion(N; pools = (S = N - sum(seed),))
model(a) = Recurrence(
    [0.1, 0.3, 0.3, 0.2, 0.1]; modifiers = (Smooth(a), pool)
)
[argmax(model(a)(fill(1.8, 80); history = seed)) for a in (0.0, 0.5, 0.8)]
```

The model is differentiable on every [backend](@ref adjoint-backends) with nothing more written.
In reverse mode the operator's [rule](@ref adjoint-routing) differentiates `step` with one forward-mode pass over `(v, s, θ)` at each stratum and time.

```@example extending
using DifferentiationInterface, ForwardDiff, Mooncake

loss(a) = sum(model(a[1])(fill(1.8, 80); history = seed))
gradient(loss, AutoMooncake(; config = nothing), [0.5]) ≈
    gradient(loss, AutoForwardDiff(), [0.5])
```

## [Its pullback](@id extending-pullback)

A [`step_pullback`](@ref ComposableRecurrences.step_pullback) gives the derivative in closed form instead.
It is optional, and worth writing only where it is measurably faster than the forward-mode pass.
The forward-mode pass gives `NaN` where the step multiplies zero by an infinite slope, such as a power of an empty pool.
Branch around that value, as [A form at an empty pool](@ref extending-form-empty) shows, or write a `step_pullback`.
The new value and state are both ``s'``, so their cotangents add:

```math
\bar g = \bar v' + \bar s', \qquad
\bar v = (1 - a) \, \bar g, \qquad
\bar s = a \, \bar g, \qquad
\bar a = (s - v) \, \bar g,
```

where a bar marks a cotangent, ``\bar g`` is the summed cotangent and ``s`` is the state before the step.

The method takes the arguments of `step`, then the cotangents of the new value and state.
It returns the cotangents of the old value and state, and a named tuple of the cotangents of the parameters, named as in `θ`.

```@example extending
function CR.step_pullback(::Smooth, θ, v, s, v̄′, s̄′)
    ḡ = v̄′ + s̄′
    return (1 - θ.a) * ḡ, θ.a * ḡ, (; a = (s - v) * ḡ)
end

CR.step_pullback(Smooth(0.5), (; a = 0.5), 2.0, 1.0, 1.0, 0.5)
```

## [A step on a group of strata](@id extending-group-step)

A modifier that mixes a fixed number of strata declares its shape with [`blocks`](@ref ComposableRecurrences.blocks), and its `step` takes the group's values and state as tuples.
This one moves a share ``a`` of the first value of each pair to the second, and keeps what moved as its state:

```math
x = a \, v_1, \qquad v'_1 = v_1 - x, \qquad v'_2 = v_2 + x, \qquad s' = x,
```

where ``v_1`` and ``v_2`` are the pair's values and ``x`` the amount moved.

```@example extending
struct Shift{A}
    a::A
end
CR.blocks(::Shift) = (2, 1)
function CR.step(::Shift, θ, v, s)
    x = θ.a * v[1]
    return (v[1] - x, v[2] + x), (x,)
end

r = Recurrence([0.6, 0.4]; modifiers = (Shift(PerStratum([0.1, 0.3])),))
r(fill(1.1, 4, 3); history = ones(4, 2))
```

With `blocks` `(2, 1)` the four strata are two groups: strata 1 and 2 are the first values, strata 3 and 4 the second, and each group keeps one state entry.
A parameter is read at the group, so the `PerStratum` holds one entry per group.

## [Checking a new type](@id extending-checks)

The test [`PieceInterface`](@ref ComposableRecurrences.PieceInterface) checks the modifier with one `Arguments` per role, and here also the optional checks in braces; [Checking your type](@ref overview-gradients) lists them all.
The `step` check asks that the step's result type is inferred and that `step_pullback` agrees with the forward-mode pass.
It also fails a step that reads a parameter from the modifier's own fields instead of `θ`, whose gradient would be silently zero.

```@example extending
using Interfaces: Interfaces, Arguments

m = Smooth(PerStratum([0.3, 0.6]))
Interfaces.test(
    CR.PieceInterface{(:pointwise, :nstate, :pullback, :step)}, Smooth,
    [
        Arguments(; piece = m, role = CR.Init(), args = (zeros(2), ones(2, 3))),
        Arguments(;
            piece = m, role = CR.Step(), args = ([1.0, 2.0], [0.5, 0.5], 1)
        ),
    ]
)
```

Last, compare a reverse-mode gradient through the operator with its [`NoAdjoint`](@ref ComposableRecurrences.NoAdjoint) twin, which takes plain automatic differentiation (AD) of the operator's code.
Use Mooncake or Enzyme, and a loss that changes with every parameter, as forward-mode backends never take the rule.

```@example extending
smooth(a) = Recurrence([0.5, 0.5]; modifiers = (Smooth(a[1]),))
abs2_loss(op) = a -> sum(abs2, op(a)(fill(1.2, 30); history = [1.0, 2.0]))
backend = AutoMooncake(; config = nothing)
gradient(abs2_loss(smooth), backend, [0.3]) ≈
    gradient(abs2_loss(CR.NoAdjoint ∘ smooth), backend, [0.3])
```

## [Steps that read every stratum](@id extending-every-stratum)

A step that cannot be written per stratum or per group, such as one that calls a library on the whole vector, adds a [`forward!`](@ref ComposableRecurrences.forward!) method for the role [`Step()`](@ref ComposableRecurrences.Step) instead.
It updates the values `v` and the state `s` in place, runs on host arrays, and takes the rule when it has a [`pullback!`](@ref ComposableRecurrences.pullback!) or is declared [linear](@ref ComposableRecurrences.islinear).
Without either, the whole operator takes plain AD.
[Steps across strata](@ref extending-steps) builds one.

## [Where next](@id extending-next)

- [Parameters and gradients](@ref extending-parameters): parameters of any form, `grads.piece`, and local rules for maps.
- [Couplings](@ref extending-coupling): new ways to mix strata.
- [Steps across strata](@ref extending-steps): steps that read other strata.
- [Traces](@ref extending-trace): what a modifier records.
- [Depletion forms](@ref extending-form): new ways for a pool to give.
- [Extension API](@ref overview-extending): every role and name.
- [Rules for every type](@ref extending-rules): number types, threads and pointwise steps.
- [Performance and trimming](@ref extending-performance): speed and trimmed executables.
