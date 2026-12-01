# [API overview](@id api-overview)

The package has a small number of concepts.
A model below uses most of them, and each then has one entry that says what it is, names its types and links the page that covers it.

Some public names are not exported, so `using ComposableRecurrences` does not bring them in.
They are written here without the package prefix, and `using ComposableRecurrences: Depletion, Floor, Recent` loads them.
Internal names, such as `ComposableRecurrences.State`, keep the prefix.
The neural network package Lux also exports a `Recurrence`, so with both loaded write [`ComposableRecurrences.Recurrence`](@ref Recurrence).

## [How the parts fit together](@id overview-map)

An operator is built from coefficients and called on data.

![How kernels, couplings, modifiers, shapes, operators, calls and executors fit together](../assets/api-map.svg)

## [A worked example](@id overview-example)

The example uses `gi`, `pop`, `K`, `seed` and `R` from the model of [Three towns, step by step](@ref tutorial-three-towns).
They are a generation interval, each town's population, a gravity coupling, the seed infections and the reproduction number.

```@setup api-overview
using ComposableRecurrences
include(
    joinpath(pkgdir(ComposableRecurrences), "docs", "getting_started_model.jl")
)
```

```@example api-overview
using ComposableRecurrences
using ComposableRecurrences: Depletion
renewal = Recurrence(
    gi; coupling = K, modifiers = (Depletion(PerStratum(pop)),)
)
infections = renewal(R; history = seed)
delay = Convolution([0.0, 0.1, 0.25, 0.3, 0.2, 0.1, 0.05])
reports = delay(infections; gain = 0.4, history = seed)
size(reports)
```

Here `renewal` and `delay` are operators, and the three towns are strata.
`gi` and the vector of delays are kernels, `K` is a coupling and `Depletion(PerStratum(pop))` is a modifier.
`PerStratum` is a shape, `R` is a gain and `seed` is a history.
The last two lines are calls, and each returns a towns × days matrix.

## [Operator](@id overview-operators)

An operator is a part of a model that is built once from its coefficients and then called on data like a function.
There are two.
A [`Recurrence`](@ref) computes each value from its own past values, as a renewal process does.
A [`Convolution`](@ref) computes each value from the past values of an input series, as a reporting delay does.
[Building an operator](@ref explanation-build) lists the keywords of each.

## [Step](@id overview-step)

A step is one unit of model time, counted from 1.
Both operators compute their outputs one step at a time, and a daily model has a step of one day.
[A step](@ref explanation-step) gives the equations, and [Time units](@ref time-units) covers data and delays in other units.

## Stratum

A stratum is one of several series that run side by side, such as a town or an age group.
Inputs and outputs are strata × time matrices, or vectors for a single series.
[Data shapes](@ref explanation-data-shapes) gives the shapes each input takes.

## Kernel

A kernel is a vector of weights on lags, where lag ``l`` is the value ``l`` steps back.
A generation interval is the kernel of a renewal process, and a reporting delay is the kernel of a convolution.
A recurrence's kernel starts at lag 1 and a convolution's at lag 0, for the reason [given here](@ref explanation-lag-origin).

## [Delay distribution](@id overview-delays)

A delay distribution can be passed in place of a kernel, with the number of lags.
The operator turns it into the probability that the delay falls on each whole lag.
[Delay distributions as kernels](@ref explanation-delays) shows how, and which packages to load.

## History

The history holds the values before a call's first step, oldest first.
A recurrence reads its own earlier outputs there, and a convolution its earlier inputs.
A seed is a history built to start an outbreak.
[History and state](@ref explanation-history-state) and [Seeding](@ref explanation-seeding) cover both.

## Gain and add

The gain multiplies each step's weighted sum, as the reproduction number does in a renewal process.
The `add` input is added after the gain, as imported infections are.
Both are data, passed to a call and not held by the operator.

## [Coupling](@id overview-couplings)

A coupling mixes the strata within a step.
It is a matrix of weights with a row for each receiving stratum and a column for each sending one, and `I` means no mixing.
The pressure on a stratum is the coupled sum it receives, before the gain.
[Where the coupling acts](@ref explanation-coupling) lists the coupling types and says where a per-stratum coefficient belongs.

## [Modifier](@id overview-modifiers)

A modifier changes each step's value of a recurrence, after the gain and `add`, and can keep state from one step to the next.
Four are built in.

- [`Depletion`](@ref ComposableRecurrences.Depletion) draws each value from a finite pool, such as the people left to infect.
- [`Redistribute`](@ref ComposableRecurrences.Redistribute) moves a share of each stratum's value to other strata.
- [`Allocate`](@ref ComposableRecurrences.Allocate) rescales groups of strata to known totals.
- [`Transform`](@ref ComposableRecurrences.Transform) applies a function, such as an addition or a cap.

Modifiers act in the order given, and [Order](@ref explanation-modifier-order) shows why that matters.
[Built-in modifiers](@ref explanation-builtin-modifiers) describes each one.

## [Depletion form](@id overview-variants)

A pool is the quantity a `Depletion` carries from step to step.
A depletion form sets how a pool gives up what a step asks for.
[`Hazard`](@ref ComposableRecurrences.Hazard) is the default, and [`Floor`](@ref ComposableRecurrences.Floor) and [`Truncate`](@ref ComposableRecurrences.Truncate) are the other draws.
[Depletion forms](@ref explanation-depletion-forms) compares them.

## [Shape](@id overview-shapes)

A coefficient is a number the operator holds: a kernel weight, a coupling weight or a modifier's parameter.
Its shape is how it varies across strata and time.
A plain array is shared by every stratum and step.
[`PerStratum`](@ref) gives each stratum its own, [`Pairwise`](@ref) each pair of strata, and [`TimeVarying`](@ref) each step.
[Slots and shapes](@ref explanation-slots) says which wrapper each coefficient takes.

## [Call](@id overview-calls)

A call runs an operator from step `start` to step `stop` and returns its outputs.
The `record` keyword asks for more.
[`Resume()`](@ref ComposableRecurrences.Resume) returns the state a later call continues from, which is how a forecast follows a fit.
[`Pressure()`](@ref ComposableRecurrences.Pressure) returns each step's pressure, and [`Trace()`](@ref ComposableRecurrences.Trace) what each modifier recorded.
[Calls](@ref explanation-calls) lists every call form.

## [Time-series process](@id overview-time-series)

Random walks, autoregressions and moving averages are recurrences or convolutions of innovations.
[Time-series processes](@ref explanation-time-series) writes each as an operator.

## [Executor](@id overview-executors)

An executor sets where a call's loops run.
[`Serial`](@ref ComposableRecurrences.Serial) is the default, [`Threaded`](@ref ComposableRecurrences.Threaded) uses CPU threads and [`Parallel`](@ref ComposableRecurrences.Parallel) runs kernels on a device such as a GPU.
[Executors](@ref executors) says how to choose.

## Rule

Every call can be differentiated.
A rule is a reverse pass written for an operator, which Mooncake and Enzyme run in place of differentiating the operator's loop.
[Rules and plain AD](@ref adjoint-routing) says when a call takes its rule, and what it gains.

## [Writing your own](@id overview-own)

A new coupling, modifier or depletion form is a type with one or two methods.
[Writing new types](@ref extending) shows how to write one.
