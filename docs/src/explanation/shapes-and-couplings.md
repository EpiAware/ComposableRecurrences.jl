# [Shapes and couplings](@id explanation-shapes-couplings)

This page states which [shape](@ref overview-shapes) each coefficient takes, how a delay distribution becomes a kernel, and where a [coupling](@ref overview-couplings) acts in a step.
It is for a reader choosing how a coefficient varies over strata and time, and the [API overview](@ref api-overview) defines the terms used.

```@example shapes
using ComposableRecurrences
using LinearAlgebra: I
using CairoMakie, AlgebraOfGraphics, DataFramesMeta

CairoMakie.activate!(type = "png", px_per_unit = 2)
small = (size = (600, 280),)
nothing # hide
```

## [Slots and shapes](@id explanation-slots)

An operator reads numbers of two kinds.

- Data change from call to call: the inputs, the history, `gain`, `add` and the outputs.
- Coefficients belong to the operator and are set when it is built: its kernel, its coupling and its modifiers' parameters.

A *slot* is a place in an operator that holds a coefficient.
There are three kinds: a kernel, of a `Recurrence` or a `Convolution`, a coupling and a modifier parameter.
The name is that of a slot in a form: the operator fixes where a number goes, and the model chooses what goes there.

```text
Recurrence(k; coupling = K, modifiers = (Depletion(N),))
           |             |                         |
        kernel       coupling             modifier parameter
```

A *shape* is how a coefficient varies across strata and time, and so how many numbers fill its slot.
The name is that of an array's shape, its size along each axis.

- A plain array has only the slot's own axes, so one set of numbers serves every stratum and time.
  These are the lags for a kernel, `S × S` for a coupling and one value for a modifier parameter.
- A [wrapper](@ref explanation-wrappers) adds axes: [`PerStratum`](@ref) a leading strata axis, [`Pairwise`](@ref) leading `S × S` axes and [`TimeVarying`](@ref) a trailing time axis.

Slot and shape are separate because one slot takes many shapes.
The kernel slot of a `Recurrence` holds one kernel for every stratum, one per stratum or one per step.
On two strata, the last output of each shows the difference: the per-stratum kernel gives the strata different values, and the per-step kernel changes the value over time.

```@example shapes
g = [0.5, 0.3, 0.2]
x = fill(1.1, 2, 10)
h = ones(2, 3)
shared = Recurrence(g)
per_stratum = Recurrence(PerStratum([0.5 0.3 0.2; 0.6 0.3 0.1]))
per_step = Recurrence(TimeVarying([g .* (1 + 0.05t) for t in 1:10]))
[r(x; history = h)[:, end] for r in (shared, per_stratum, per_step)]
```

Data are not slots and are not wrapped; their shapes are in [Data shapes](@ref explanation-data-shapes).
Each slot accepts its own set of wrappers.

| Slot | Bare | [`PerStratum`](@ref) | [`TimeVarying`](@ref) | [`Pairwise`](@ref) | `Pairwise` routes | [`Derived`](@ref ComposableRecurrences.Derived) | [`Recent`](@ref ComposableRecurrences.Recent) | [`Gather`](@ref ComposableRecurrences.Gather) |
|---|---|---|---|---|---|---|---|---|
| `Recurrence` kernel | lags | yes | yes | yes | yes | in `TimeVarying(d, Primary())` | no | of a `PerStratum` kernel, fixed or `TimeVarying` |
| `Convolution` kernel | lags | yes | yes | no | no | in `TimeVarying(d, Primary())` | no | no |
| coupling | `S × S` or `λI`; `S × S × T` read as `TimeVarying` | no | yes | no | no | no | no | no |
| modifier parameter | one value; `S × T` read as `TimeVarying(PerStratum(x))` | yes | yes | no | no | yes | yes | yes |
| `Recurrence` gain and add | one value, length `T` or `S × T` | yes | yes | no | no | yes | no | yes |

[`Primary`](@ref ComposableRecurrences.Primary) indexing is for kernels only; anywhere else it is an `ArgumentError`.

## [Wrappers](@id explanation-wrappers)

Three wrappers set the shape of a coefficient:

- [`PerStratum(x)`](@ref PerStratum): one kernel or parameter per stratum, strata first.
- [`Pairwise(A)`](@ref Pairwise): one kernel per pair of strata, receiving stratum first; `Pairwise(K₁ => k₁, K₂ => k₂)` sums routes, each a coupling and a kernel.
- [`TimeVarying(x)`](@ref TimeVarying): a kernel, coupling or parameter that changes over time, time last.

The others compute a coefficient from parameters or from the run:

- [`Derived(f, args...)`](@ref ComposableRecurrences.Derived): a parameter computed by `f`, or a cohort kernel computed inside the operator.
- [`Gather(p, rows)`](@ref ComposableRecurrences.Gather): a parameter or kernel read by stratum `k` at row `rows[k]` of `p`, so strata [share the rows](@ref explanation-shared-parameters) they read.
- [`Lags(lags, w)`](@ref ComposableRecurrences.Lags): a kernel with weights `w` on the lags `lags` alone, any dense kernel with one weight for each lag read, so each step reads only those lags.
- [`Moving(k, P)`](@ref ComposableRecurrences.Moving): a kernel whose values move between strata by the matrix `P` at each step.
- [`Survival(h)`](@ref ComposableRecurrences.Survival): each cohort's survival against a hazard `h`, for a computed kernel.
- [`Increments(x)`](@ref ComposableRecurrences.Increments): a computed kernel's differences along its lags, such as a delay's mass from its distribution, `Increments(1 - Survival(h))`, whose masses sum to one less the survival through the last lag.
- [`Normalised(x)`](@ref ComposableRecurrences.Normalised): a computed kernel's weights over each cohort's total across its lags, so `Normalised(Increments(1 - Survival(h)))` sums to one; it fills on the host only.
- Either map also takes a kernel's weights, `TimeVarying(K, Primary())`, such as a table from [`kernel_weights`](@ref ComposableRecurrences.kernel_weights) that other code reads too.
- [`Recent(n)`](@ref ComposableRecurrences.Recent): a parameter that sums the recurrence's own last `n` outputs.

A kernel that reads a few distant lags, such as lag `s` of a seasonal model, is `Lags(lags, w)`.
It runs as the dense kernel with zeros between the lags, but each step costs the number of lags given, not the largest lag.
The weights take the dense kernel's wrappers, with the lag axis holding one weight for each lag read.
So `Lags(lags, PerStratum(W))` has weights per stratum, `Lags(lags, TimeVarying(G))` weights per time, and `Lags(lags, Pairwise(A))` weights that mix strata.
A wrapper outside `Lags` builds the same kernel, so `PerStratum(Lags(lags, W))` is `Lags(lags, PerStratum(W))`.
A `Lags` kernel can also be a route of `Pairwise(C => k, ...)`.
In a `Convolution` the lags start at 0, as the dense kernel's do.

```@example shapes
using ComposableRecurrences: Lags
seasonal = Recurrence(Lags([1, 52], [0.4, 0.6]))
last_year = 100 .+ 40 .* cospi.(2 .* (1:52) ./ 52)
two_years = seasonal(; history = last_year, stop = 104)

@chain DataFrame(week = 1:104, count = two_years) begin
    data(_) * mapping(:week, :count) * visual(Lines, linewidth = 2)
    draw(_; axis = (xlabel = "Week", ylabel = "Cases"), figure = small)
end
```

Each week follows the week before it and the same week of the year before.

A `TimeVarying` kernel can be a vector with one kernel per step, each of any length.
It can also be change points: `start => value` pairs, each value holding from its start time.
Inside a differentiated function, build them as [`TimeVarying`](@ref) says.

- By default, column ``\tau`` of a time-varying kernel belongs to output time ``\tau``, [`ComposableRecurrences.Secondary()`](@ref ComposableRecurrences.Secondary).
  It holds the weights the output at ``\tau`` puts on earlier times, such as the delays of the reports at ``\tau``.
- With [`Primary()`](@ref ComposableRecurrences.Primary), column ``\tau`` belongs to input time ``\tau``.
  It holds how the value at ``\tau`` spreads over later times, such as the delays of the infections at ``\tau``.
  For a recurrence, the value at ``\tau`` is its own output.

Most wrappers hold the stored array without copying it.
Where a bare array's shape has one reading, the wrapper can be left out: a coupling's third axis can only be time, and a modifier parameter's matrix can only be strata × time.

::: details Shapes with one reading and shapes with two

A bare array also needs no wrapper as a `Depletion`'s population, a `Flow`'s demand, or an `Allocate`'s total and import fraction, whose rows are groups.
An `Allocate`'s import pattern is a coupling, so its bare third axis is time too.
Where a shape has two readings, the wrapper names the reading, and a bare array is an error that names both.
These shapes have two readings:

- a modifier parameter's vector: one value per stratum, or one per time;
- a kernel matrix: strata × lags, or lags × time;
- a three-dimensional kernel: strata × lags × time, or strata × strata × lags.

A `Derived` argument always takes its wrapper, as it can feed a kernel or a modifier.

:::

```@example shapes
rate = fill(0.1, 2, 10)
imports = ComposableRecurrences.Transform(+, rate)
imports.θ isa TimeVarying
```

The bare strata × time matrix `rate` is stored as a `TimeVarying` parameter.

## [Data shapes](@id explanation-data-shapes)

Inputs, outputs and histories are strata × time arrays, or a vector for a single series.
The call's `gain` and `add` take three shapes:

| Shape | What it means |
|:--|:--|
| scalar | one value for every stratum and time |
| length-`T` vector | one value per time, shared by every stratum |
| `S × T` matrix | one value per stratum and time |

A bare vector is always read as time.
A recurrence also takes a parameter, such as [`PerStratum`](@ref), [`TimeVarying`](@ref), [`Gather`](@ref ComposableRecurrences.Gather) or a [`Derived`](@ref ComposableRecurrences.Derived) of them, read at each stratum and time.
A parameter has no length, so give `stop`.
For a recurrence, a value per stratum that is constant over time is `PerStratum(ρ)`, with `ρ` a vector of `S` values:

```@example shapes
r = Recurrence([0.5, 0.3])
r(PerStratum([1.0, 2.0]); history = ones(2, 2), stop = 4)
```

For a convolution it is `repeat(ρ, 1, T)` as the gain, or `ρ .* c(x)` without `add`.

## [Parameters shared across strata](@id explanation-shared-parameters)

Strata can cross two factors, such as age groups and locations, or the particles of a filter and the strata of the model.
A parameter then differs over one factor only, and a `PerStratum` of it would repeat each value.
[`Gather(p, rows)`](@ref ComposableRecurrences.Gather) stores the parameter once per level and reads it by an index:

```math
u_{t,k} = p_{t, r_k},
```

where ``u_{t,k}`` is the value stratum ``k`` reads at time ``t``.
The stored parameter ``p`` has a row per level, and ``r_k`` = `rows[k]` is the level of stratum ``k``.
Here four strata are two ages in each of two places, with a susceptibility per age and a population per place:

```@example shapes
using ComposableRecurrences: Depletion, Gather, select
age = [1, 2, 1, 2]
place = [1, 1, 2, 2]
susceptibility = Gather(PerStratum([1.0, 0.6]), age)
population = Gather(PerStratum([500.0, 200.0]), place)
r = Recurrence([0.5, 0.3]; modifiers = (Depletion(population),))
r(susceptibility; history = ones(4, 2), stop = 3)
```

The `Gather` is the outer wrapper, so a level's value over time is `Gather(TimeVarying(PerStratum(P)), rows)`.
It is a modifier parameter, a `Derived` argument, a gain or add, a `Depletion`'s population or a `Recurrence` kernel.
In a gradient the strata that share a row add their cotangents into it, so an AD backend differentiates the stored array.

[`select(parameter, strata)`](@ref ComposableRecurrences.select) reads a parameter at chosen strata.
It changes the index and leaves the stored values where they are:

```@example shapes
kept = select(population, [4, 1])
kept.rows
```

## [Batches of strata](@id explanation-batches)

A batch is ``B`` independent copies of an ``S``-stratum model.
The copies run as ``B S`` strata, with stratum ``(b - 1) S + i`` being stratum ``i`` of batch ``b``, so there is no batch axis inside the operators.
A coupling and a shared parameter make the copies one model.

- [`Batched(K)`](@ref ComposableRecurrences.Batched) is the coupling that mixes the strata of each batch by the same ``S \times S`` matrix,

  ```math
  q_{(b-1)S + i} = \sum_{j=1}^{S} K_{ij} \, p_{(b-1)S + j}, \qquad b = 1, \dots, B,
  ```

  where ``p`` holds each stratum's kernel-weighted past and ``q`` the pressure on it.
  It is one matrix product on the strata reshaped to ``S \times B``.
- A `Gather` stores a parameter once whether it differs by stratum, by batch or by neither.

A call whose `history` is ``S \times B \times h`` runs the batches as strata and returns ``S \times B \times T``, with time last as in every time-indexed input:

```@example shapes
using ComposableRecurrences: Batched
K = [0.9 0.1; 0.2 0.8]
population = Gather(PerStratum([500.0, 200.0]), repeat(1:2, 3))
batched = Recurrence(
    [0.5, 0.3]; coupling = Batched(K), modifiers = (Depletion(population),)
)
h = ones(2, 3, 2) .* [1.0 2.0 4.0]
size(batched(1.4; history = h, stop = 5))
```

A [resumed call](@ref explanation-history-state) takes inputs in either layout and returns its state on the ``B S`` strata, and `select` with `each = S` selects whole batches.

## [Nesting](@id explanation-nesting)

Wrappers nest from the outside in: time, then strata, then the slot's own axes.
`TimeVarying(PerStratum(G))` is an `S × L × T` kernel and `TimeVarying(Pairwise(A))` is `S × S × L × T`.
A `Derived` or `Recent` parameter sits inside arithmetic, as in `β * Recent(7)`, and its arguments may be any other parameter.
`Recent(7; coupling = C)` mixes the recent outputs between strata, so each place responds to the incidence in both:

```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
# Each of two places responds to the incidence in both.
C = [0.8 0.2; 0.2 0.8]
β = CR.Derived(exp, -0.05 * CR.Recent(7; coupling = C))
r = Recurrence([0.2, 0.5, 0.3]; modifiers = (CR.Transform(*, β),))
round.(r([2.0 2.0 2.0; 1.0 1.0 1.0]; history = ones(2, 3)); digits = 3)

# output

2×3 Matrix{Float64}:
 1.721  1.823  2.241
 0.861  0.795  0.691
```

::: details Arguments of a `Derived` kernel

A `Derived` kernel's arguments may also be vectors of lag weights, `Primary()` coefficients and [`Survival`](@ref ComposableRecurrences.Survival).
A time-varying argument, or a `Survival`'s hazard, may be given by change points, whose last value holds past the data.
Change points run on the host, as they do in every other slot.

:::

::: details How a modifier reads a parameter

Every modifier reads a parameter through [`param`](@ref ComposableRecurrences.param), which takes every form.
A new wrapper or parameter form therefore works with every modifier that reads through `param`.
A parameter's cotangent goes back through [`add_param!`](@ref ComposableRecurrences.add_param!), which also takes every form.

:::

## [Delay distributions as kernels](@id explanation-delays)

A delay distribution can stand in for a kernel, as in `Convolution(d)`.
The operator turns it into masses, the probability that the delay falls on each whole lag.
It keeps the lags up to the delay's upper bound, or to its `1 - cutoff` quantile with a `cutoff` of 0.001 by default.
That length moves with the delay's parameters, so give the longest delay to keep as `max_delay`, or the number of lags as `lags`, when the delay is estimated.

```@example shapes
using Distributions, CensoredDistributions
Recurrence(Gamma(2.0, 2.5); lags = 15)
masses = ComposableRecurrences.delay_masses(Gamma(2.0, 2.5), 15)
round(masses[1]; digits = 3), round(sum(masses[2:end]); digits = 3)
```

Both operators keep every mass, 0.022 on lag 0 and 0.957 on lags 1 to 14, and nothing is rescaled.
A convolution's kernel starts at lag 0.
A recurrence's kernel [starts at lag 1](@ref explanation-lag-origin), and its mass on lag 0 counts the cases that lead to more [within the same step](@ref explanation-same-step).
To leave lag 0 out, pass the later masses as a vector: `Recurrence(masses[2:end])`.
`max_delay = 14` keeps the delays of 0 to 14 days, as `lags = 15` does, and is an error when it leaves out more than `cutoff` of a delay.
[`delay_lags`](@ref ComposableRecurrences.delay_lags) gives the number of lags a delay, or a chain of them, runs for.
To know the days of infections a model needs before its first day of data, take one from the length of its chain, as in `delay_lags((incubation, shedding)) - 1`.
The keyword `width` is the width of one lag in the delay's unit, 1 by default.
A model with a weekly [time unit](@ref time-units) and delays in days takes `width = 7`.

Discrete distributions have masses with [Distributions.jl](@ref extension-distributions) loaded, and continuous ones with [CensoredDistributions.jl](@ref extension-censored-distributions).
Any other type works as a delay when it has a [`delay_masses`](@ref ComposableRecurrences.delay_masses) method, which gives its masses on lags `0` to `lags - 1`.
Here is a delay type with masses ``p (1 - p)^l`` on whole units, and the masses of `width` units summed for a lag:

```jldoctest
using ComposableRecurrences
struct GeometricDelay
    p::Float64
end
function ComposableRecurrences.delay_masses(d::GeometricDelay, lags; width = 1)
    q = (1 - d.p)^width
    return map(l -> (1 - q) * q^l, 0:(lags - 1))
end
Convolution(GeometricDelay(0.5); lags = 3).kernel,
Convolution(GeometricDelay(0.5); lags = 3, width = 2).kernel

# output

([0.5, 0.25, 0.125], [0.75, 0.1875, 0.046875])
```

Delays take the same wrappers as arrays, such as `PerStratum(ds)` or `TimeVarying(ds, Primary())`, with `Pairwise` for `Recurrence` only.
`Pairwise(D)` is a matrix of delays with `D[i, j]` the delay of stratum `j` in stratum `i`, and `TimeVarying` also takes `PerStratum` or `Pairwise` of delays, with time last.
A tuple `(d₁, d₂)` is a [chain of delays](@ref time-units-chained), one after another, and is itself a delay.

## [Where the coupling acts](@id explanation-coupling)

The coupling mixes the strata after the kernel and before the gain.
It has no lag of its own: it mixes each stratum's kernel-weighted past at the current step.
For ``S`` strata, the [step](@ref explanation-step) before the modifiers is, stratum by stratum,

```math
v_{t,i} = \gamma_{t,i} \sum_{j=1}^{S} K_{ij} \sum_{l=1}^{L} k_{j,l} \, y_{t-l,j} + a_{t,i},
```

where ``y_{t,j}`` is the value of stratum ``j`` at time ``t`` and ``k_{j,l}`` its kernel weight on lag ``l``.
``K_{ij}`` is the coupling's weight of stratum ``j`` in stratum ``i``, and ``\gamma_{t,i}`` and ``a_{t,i}`` the gain and `add` of stratum ``i``.

A coupling is square: a recurrence's outputs are its own later inputs, so they have the same strata.
A map of a series from ``S`` strata to ``S'`` is a matrix product `W * X`, with `W` an ``S' \times S`` matrix, before or after an operator.
Towns summed to a region, or one series shared out to several, are such maps.
A delay per mapped stratum is then `Convolution(PerStratum(P))(W * X)`.

This order sets what a per-stratum coefficient means.

- A [`PerStratum`](@ref) kernel belongs to the stratum sending, since the kernel weights each stratum's own past.
- A gain of `S` rows belongs to the stratum receiving, since it multiplies the mixed value.
- A row of the coupling is the stratum receiving, and a column the stratum sending.

The transmissibility of a sending stratum therefore goes in the kernel or the columns of the coupling, and the susceptibility of a receiving stratum in the gain or the rows.
Scaling ``k_{j,l}`` by a transmissibility ``\sigma_j`` gives the same step as scaling ``K_{ij}`` by ``\sigma_j``.

```@example shapes
k = [0.4, 0.4, 0.2]
K = [0.8 0.3; 0.2 0.7]
gain = fill(1.1, 2, 8)
h = ones(2, 3)
σ = [1.0, 0.5]                  # transmissibility of each sender
by_kernel = Recurrence(PerStratum(σ .* k'); coupling = K)(gain; history = h)
by_kernel[:, end]
```

A receiver's susceptibility ``\rho_i`` in the gain gives the same run as in the rows of the coupling.

The coupling can be `I`, `λ * I`, a dense, `Diagonal` or sparse matrix, a [`TimeVarying`](@ref) array with time last, a [`Batched`](@ref explanation-batches) matrix or a [type you write](@ref explanation-own-coupling).

## [Coupling or pairwise kernel](@id explanation-pairwise)

A coupling with a shared kernel assumes every pair of strata has the same lag shape, scaled by the coupling.
A [`Pairwise`](@ref) kernel gives each pair its own lag shape, so it does the coupling's job and the coupling stays `I`:

```math
v_{t,i} = \gamma_{t,i} \sum_{j=1}^{S} \sum_{l=1}^{L} A_{ij,l} \, y_{t-l,j} + a_{t,i},
```

where ``A_{ij,l}`` weights stratum ``j`` in stratum ``i`` at lag ``l``.
When every pair shares the shape, ``A_{ij,l} = K_{ij} k_l``, the two give the same values, and the coupling is cheaper.

```@example shapes
within, between = [0.6, 0.3, 0.1], [0.1, 0.3, 0.6]
A = [(i == j ? within : between)[l] * K[i, j] for i in 1:2, j in 1:2, l in 1:3]
pairwise = Recurrence(Pairwise(A))(gain; history = h)
pairwise[:, end]
```

Infection within a stratum here takes less time than infection between strata.

[`Pairwise(K₁ => k₁, K₂ => k₂)`](@ref Pairwise) sits between the two: a sum of a few kernels, each with its own coupling, such as household and community contacts with different generation intervals.
With routes ``r``, each a coupling ``K^{(r)}`` and a kernel ``k^{(r)}``,

```math
v_{t,i} = \gamma_{t,i} \sum_{r} \sum_{j=1}^{S} K^{(r)}_{ij} \sum_{l=1}^{L} k^{(r)}_l \, y_{t-l,j} + a_{t,i}.
```

Use a coupling when one lag shape fits, `Pairwise` routes for a few shapes, and a `Pairwise` array when the shape differs by pair.

### [People who move between strata](@id explanation-moving)

People infected in one stratum may be in another by the time they infect others or are reported.
[`Moving(k, P)`](@ref ComposableRecurrences.Moving) takes the delay of the stratum they were infected in and the share `P[i, j]` of stratum `j` that is in stratum `i` a step later:

```math
p_t = \sum_{l} P^l \, (k_l \odot y_{t-l}).
```

```@example shapes
using ComposableRecurrences: Moving
P = [0.9 0.2; 0.1 0.8]
renewal = Recurrence(Moving(PerStratum([0.6 0.4; 0.3 0.7]), P); coupling = K)
infections = renewal(gain; history = h)
reports = Convolution(Moving([0.1, 0.5, 0.4], P))(infections)
reports[:, end]
```

A value at lag `l` has moved `l` times.
The lags of a `Recurrence` run from 1 and those of a `Convolution` from 0, so a report on the day of infection has not moved.
The coupling of a `Recurrence` applies after the moves.
It costs one product by `P` for each lag, where the `Pairwise` array of the same weights holds one matrix for each lag.

## [Your own coupling](@id explanation-own-coupling)

Write your own coupling type when the mixing has structure a matrix wastes, such as low rank or a formula in time.
The type needs a [`couple`](@ref ComposableRecurrences.couple) method that returns the [pressure](@ref extending-coupling) `q` on each stratum from each stratum's kernel-weighted past `p`, and may add a [`couple_pullback`](@ref ComposableRecurrences.couple_pullback) for a hand-written gradient.
A coupling that must not allocate writes the pressure in place with `forward!` and `pullback!` instead.
[Specialising for speed](@ref specialising) writes a rank-one coupling this way.
