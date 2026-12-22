# [Modifiers](@id explanation-modifiers)

This page describes each built-in [modifier](@ref overview-modifiers), the depletion forms and pools, and how the order, state and scope of modifiers set what a step computes.
It is for a reader choosing modifiers for a model or placing them in order, and the [API overview](@ref api-overview) defines the terms used.

```@example modifiers
using ComposableRecurrences
using ComposableRecurrences: Depletion, Floor, Transform, Resume
```

## [Built-in modifiers](@id explanation-builtin-modifiers)

A [`Depletion`](@ref ComposableRecurrences.Depletion) of a population draws each step's value from the people left to infect.
Over 40 steps with a gain of 2, a population of 1000 holds the total infections below 1000:

```@example modifiers
N, gain, seed = 1000.0, fill(2.0, 40), [1.0, 2.0, 3.0]
depleted = Recurrence([0.3, 0.4, 0.3]; modifiers = (Depletion(N),))
total(r) = round(sum(r(gain; history = seed)))
total(depleted)
```

- `Depletion(N, parts...; pools)` draws each step's value from named pools, such as `(S = N, V = 0.0)`, through its parts: draws and [`Flow`](@ref ComposableRecurrences.Flow)s, in the order given.
  A draw is a [depletion form](@ref explanation-depletion-forms), [`Hazard()`](@ref ComposableRecurrences.Hazard) by default, and its `overflow` keyword sends what a small pool cannot give to a second stratum, a queue or nowhere.
  A `Flow(from => to, rate)` moves values between pools, with `0` for outside the model; with flows and no draw a `Depletion` only moves values.
  Named flows (`Flow(from => to, rate; name = :out)`) name the rows of its trace.
- [`Redistribute(M; leak)`](@ref ComposableRecurrences.Redistribute) moves a share of each stratum's value to others through a matrix whose columns sum to one, or less with `leak = true`; `Redistribute(K, ε)` moves `ε[q] * K[p, q]` of stratum `q` to `p`.
- [`Allocate(groups, total)`](@ref ComposableRecurrences.Allocate) rescales each group of strata to a known total, keeping each stratum's share.
- [`Transform(f, θ)`](@ref ComposableRecurrences.Transform) maps each value through ``f(v, \theta)``, such as `Transform(+, b)` or `Transform(clamp, lo, hi)`, or [several strata together](@ref explanation-transform-group).

Each modifier here has its own [hand-written gradient](@ref adjoint-routing).

::: details Gradients of a `Transform`

A `Transform` has one when `f` holds no numbers of its own: from `f`'s [closed-form derivative](@ref extending-map-derivatives) when it has one, or else from a local forward-mode derivative.
The gradient of `Transform(clamp, lo, hi)` goes to the active bound, or to the value when neither bound is active.
A plain number `γ` in `Transform(*, γ)` is fixed and has no gradient.

:::

## [A map of several strata](@id explanation-transform-group)

`Transform(f, θ; group = n)` maps the values of ``n`` strata together, so that one can be set from another at the same step.
An observation-driven model uses it to draw each observation from its mean and feed both back,

```math
\lambda_t = \omega + \alpha\, y_{t-1} + \beta\, \lambda_{t-1}, \qquad
y_t = Q(\lambda_t, u_t),
```

where ``\lambda_t`` is the mean, ``y_t`` the observation, ``Q`` a quantile function and ``u_t`` a uniform draw.
The first stratum is ``\lambda`` and the second is ``y``.
The first line is linear, so the kernel and the added input give it, and the map gives the second.

```@example modifiers
using Distributions
ω, α, β = 2.0, 0.3, 0.5
u = [0.2, 0.9, 0.6, 0.4, 0.7]
draw = Transform(((λ, _), u) -> (λ, quantile(Poisson(λ), u)), TimeVarying(u); group = 2)
kernel = Pairwise(reshape([β 0.0; α 0.0]', 2, 2, 1))
ingarch = Recurrence(kernel; modifiers = (draw,))
ingarch(; history = [10.0; 10.0;;], add = [fill(ω, 1, 5); zeros(1, 5)])
```

With ``G`` series, strata 1 to ``G`` hold the means and strata ``G + 1`` to ``2G`` the observations.

## [Movement from a kernel](@id explanation-redistribute-kernel)

A `Redistribute(K, ε)` holds its movement as the kernel ``K`` and the origin intensity ``\varepsilon``, and reads the matrix ``M`` from them.
A step costs one product with ``K``, and no matrix is stored per time.
An intensity `ε` of one value or a vector over origins gives one matrix, and an origins × time matrix gives an `S × S × T` movement.
An intensity `PerStratum(ε)` or `TimeVarying(PerStratum(E))` is read as the vector or the matrix it holds.
Any other [parameter](@ref ComposableRecurrences.param) is read at each step as ``\varepsilon_{t,q}``.

::: details The gradient in the kernel

The diagonal of ``M`` is ``M_{qq} = 1 - \varepsilon_q \sum_{p \ne q} K_{pq}`` whatever the diagonal of ``K``, so the derivative in ``K`` includes that column sum:

```math
\frac{\partial M_{pq}}{\partial K_{pq}} = \varepsilon_q, \qquad
\frac{\partial M_{qq}}{\partial K_{pq}} = -\varepsilon_q, \qquad p \ne q.
```

A movement written as ``M_{qq} = 1 - \varepsilon_q``, for a kernel whose columns are taken to sum to one, has the same values on such kernels.
Its gradient in ``K`` differs by a constant down each column.
The two agree once ``K`` is built so that its columns sum to one, for example by a softmax over each column.

:::

## [Depletion forms](@id explanation-depletion-forms)

A depletion form sets how a pool gives up what a step asks for.
Each form is a type, passed as an instance.
The same run with [`Floor`](@ref ComposableRecurrences.Floor) in place of the default hazard form gives a different total:

```@example modifiers
floored = Recurrence([0.3, 0.4, 0.3]; modifiers = (Depletion(N, Floor()),))
total(floored)
```

| Name | What it does |
|:--|:--|
| [`Hazard(α)`](@ref ComposableRecurrences.Hazard) | draws the value as a hazard, so the pool never goes negative; the default |
| [`Floor(α)`](@ref ComposableRecurrences.Floor) | scales the value by the share of the pool left, with a floor |
| [`Truncate(κ)`](@ref ComposableRecurrences.Truncate) | draws what is asked for, up to what is left; `κ` in [0, 1) smooths the cap |
| [`Share()`](@ref ComposableRecurrences.Share) | a flow that moves a share of its pool at each step |
| [`Split()`](@ref ComposableRecurrences.Split) | a flow that draws one count from several pools, in proportion to the pools the step starts from |

- `α` in `Hazard(α)` and `Floor(α)` is the heterogeneity exponent, one by default.
  Above one, infections slow sooner as the pool shrinks, as when the most susceptible are infected first.
- A flow's form is `Hazard()` by default, a rate that competes with the pool's other flows.
  With `Truncate()` or `Truncate(κ)` a flow is a count, capped by what remains.
  With `Split()` a flow from a tuple of pools, `(:a, :b) => to`, is one count split between them.
- The docstring of each form gives its formula, and [A depletion form](@ref extending-form) shows how to write a new one.

## [Pools, draws and flows](@id explanation-depletion-pools)

A [`Depletion`](@ref ComposableRecurrences.Depletion) holds pools for each group of strata, and its parts act on the step's value and the pools in the order given.
Its docstring gives the formula of a draw from one pool, from several pools and into a pool.

- A draw from several pools takes from their weighted sum ``P``; when ``P \le 0`` it takes from the first pool `weights` names alone.
- A draw into a pool (`into`) fills it up to the capacity ``N_t``, as admissions fill beds.
  Its form is `Truncate()` or `Truncate(κ)`, and its capacity is not negative.
- What a draw leaves of the value it takes, ``u = v - v'``, goes nowhere by default.
  With `overflow = ToStratum()` it goes to the group's second value, ``v'_2 = v_2 + u``.
  With `overflow = ToQueue()` it goes to a queue held after the pools in the state, and joins the draw's value at the next step.
- Each draw takes the value the parts before it pass on.
- Flows act on the pools where they stand among the parts, as when patients leave before the step's admissions.
  Hazard and share flows given one after another act together, then each count flow acts in the order given.
  A count flow from `0` brings its demand in from outside.

::: details How the strata and state are laid out

One pool, with draws that leave nothing over, is a pointwise step whose state is the pool.
Any other `Depletion` is [blockwise](@ref ComposableRecurrences.blocks).
Each group has one value, or two with `overflow = ToStratum()`, and value ``(j - 1) G + g`` is value ``j`` of group ``g`` for ``G`` groups.
The state holds pool 1 of every group, then pool 2, and so on, then the queue.
A `Depletion` covers every stratum, so a stratum without a cap takes an infinite `N`.
With `overflow = ToStratum()` group ``g`` overflows into stratum ``G + g``, so another pairing permutes the strata.
Groups that share one overflow stratum take a `Redistribute` after the `Depletion`, with ``\varepsilon = 1`` on the other overflow strata and `K` sending each to the shared one.

Without a draw the pools are the step's values, pool by pool, so value ``(i - 1) G + g`` is pool ``i`` of group ``g``.
On a [`Recurrence`](@ref) with kernel `[1.0]` the core carries the previous step's pools forward, and the `Depletion` applies the step's flows, ``v' = \Phi_t(v)``.
The state then holds what flowed into each pool at the step, where a negative count adds nothing.

:::

## [Order](@id explanation-modifier-order)

The modifiers of a [`Recurrence`](@ref) act on each step's value in tuple order, after the gain and `add`.
With modifiers ``M_1, \dots, M_m``, each with its own state ``s^{(n)}``, a step computes

```math
v^{(0)}_t = v_t, \qquad
\big(v^{(n)}_t,\ s^{(n)}_t\big) = M_n\big(v^{(n-1)}_t,\ s^{(n)}_{t-1}\big), \qquad
y_t = v^{(m)}_t,
```

where ``v_t`` is the value after the gain and `add`, ``v^{(n)}_t`` the value modifier ``n`` passes on, and ``y_t`` the output.
Each sees the value the one before it passed on, so the order belongs to the model.
A cap applied before a `Depletion` draws the capped value from its pool, the quantity it carries from step to step, while a cap applied after it only limits what is reported.
With the cap ``c(v) = \min(\max(v, 0), 8)`` and the [hazard form](@ref ComposableRecurrences.Hazard) of a pool ``S_t`` of ``N``, the two orders give

```math
\begin{aligned}
\text{cap first:} \quad & y_t = S_{t-1} \big(1 - e^{-c(v_t)/N}\big), & S_t &= S_{t-1} \, e^{-c(v_t)/N}, \\
\text{cap last:} \quad & y_t = c\big(S_{t-1} \big(1 - e^{-v_t/N}\big)\big), & S_t &= S_{t-1} \, e^{-v_t/N}.
\end{aligned}
```

```@example modifiers
k = [0.3, 0.4, 0.3]
gain = fill(2.5, 15)
seed = [1.0, 2.0, 3.0]
pool(N) = Depletion(N; pools = (S = N - sum(seed),))
cap_first = Recurrence(k; modifiers = (Transform(clamp, 0.0, 8.0), pool(100.0)))
cap_last = Recurrence(k; modifiers = (pool(100.0), Transform(clamp, 0.0, 8.0)))
round.(cap_first(gain; history = seed)[end-2:end]; digits = 2),
round.(cap_last(gain; history = seed)[end-2:end]; digits = 2)
```

Imported infections have the same choice: through `add` they are drawn from the pool, and through a [`Transform(+, b)`](@ref ComposableRecurrences.Transform) after a `Depletion` they do not deplete it.
A `Transform(*, γ)` first in the tuple scales the `add` input with the kernel's value, so the scale acts on both before an `Allocate` or a draw.

```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
# Imports added after the depletion, so not drawn from the pool.
imports = CR.Transform(+, TimeVarying([1.0, 0.0, 2.0]))
mods = (CR.Depletion(50.0, CR.Floor()), imports)
Recurrence([1.0]; modifiers = mods)(1.0; history = [2.0], stop = 3)

# output

3-element Vector{Float64}:
 3.0
 2.88
 4.598912
```

## [State](@id explanation-modifier-state)

Each modifier keeps its own state ``s^{(n)}_t`` from step to step, such as the remaining pool of a [`Depletion`](@ref ComposableRecurrences.Depletion).
The state starts from the call's history through the modifier's `Init`, or at zero.
It is carried in the [`State`](@ref ComposableRecurrences.State) a call returns, so a [resumed call](@ref explanation-history-state) carries on with it.

```@example modifiers
r = Recurrence(k; modifiers = (pool(100.0),))
y, state = r(gain; history = seed, record = Resume())
state.states
```

A modifier's state is one entry per stratum unless its [`blocks`](@ref ComposableRecurrences.blocks) gives another count, which [`nstate`](@ref ComposableRecurrences.nstate) reads.
A modifier that needs no state leaves it at zero.

## [Scope](@id explanation-modifier-scope)

A modifier's step reads one [stratum](@ref explanation-step), one group of strata or every stratum.
The trait [`blocks`](@ref ComposableRecurrences.blocks) is `(1, 1)` for the first, the values and state entries of each group for the second, and `nothing` for the third.
A pointwise modifier reads and writes each stratum on its own.
The scope sets how much the step can do, and how well it runs under [`Threaded`](@ref ComposableRecurrences.Threaded): strata run apart only when every modifier is pointwise.

| Built-in | Step reads | State holds | Place it |
|---|---|---|---|
| [`Depletion`](@ref ComposableRecurrences.Depletion) | one stratum with its pools | each pool, then the queue with `overflow = ToQueue()` | after anything that should draw from the pool |
| [`Redistribute`](@ref ComposableRecurrences.Redistribute) | every stratum | what each stratum received | before a `Depletion` that should deplete where values are realised |
| [`Allocate`](@ref ComposableRecurrences.Allocate) | one group of strata, or every stratum with `imports` | nothing, or the import pattern after the spilled values | after what it rescales |
| [`Transform`](@ref ComposableRecurrences.Transform) | one stratum | nothing | where the map applies |

[Pools, draws and flows](@ref explanation-depletion-pools) gives the strata and state of a `Depletion` with several pools, an overflow or no draw.
A `Transform(+, b)` after an `Allocate` adds to its totals, and a spill whose pattern reads the values before the `Allocate` goes in its `spill`.
A `Transform(+, b)` goes where the addition should enter, and a `Transform(clamp, lo, hi)` after what it bounds.

A modifier's parameters take every form in [Slots](@ref explanation-slots).

## [Allocate with imports](@id explanation-allocate-imports)

[`Allocate`](@ref ComposableRecurrences.Allocate) with `imports` places a share of each group's total by an import pattern, read before an optional `spill`.
A fifth of the first group's total lands where the third stratum sends, read before the first two strata spill a tenth of their values to each other.
The second group imports nothing:

```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
P = [0.0 0.0 0.2; 0.0 0.0 0.8; 0.0 0.0 0.0]
within = CR.Redistribute([0.9 0.1 0.0; 0.1 0.9 0.0; 0.0 0.0 1.0])
split = CR.Allocate(
    [1:2, 3:3], PerStratum([10.0, 2.0]);
    imports = (PerStratum([0.2, 0.0]), P), spill = within
)
r = Recurrence([1.0]; modifiers = (split,))
y = r(ones(3, 1); history = [3.0; 1.0; 1.0;;])
round.(y; digits = 3)

# output

3×1 Matrix{Float64}:
 6.0
 4.0
 2.0
```

Its trace is its state after each step.
With `imports` it also holds `imports`, the part of each stratum's value the import term placed, and names its rows ([`trace_rows`](@ref ComposableRecurrences.trace_rows)): `spilled`, `pattern` and `imports`.
Named in the modifiers, it is read by name:

```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
P = [0.0 0.0 0.2; 0.0 0.0 0.8; 0.0 0.0 0.0]
within = CR.Redistribute([0.9 0.1 0.0; 0.1 0.9 0.0; 0.0 0.0 1.0])
split = CR.Allocate(
    [1:2, 3:3], PerStratum([10.0, 2.0]);
    imports = (PerStratum([0.2, 0.0]), P), spill = within
)
r = Recurrence([1.0]; modifiers = (; split))
out = r(ones(3, 1); history = [3.0; 1.0; 1.0;;], record = CR.Trace())
round.(out.trace.split.imports; digits = 3)

# output

3×1 Matrix{Float64}:
 0.4
 1.6
 0.0
```

The imports of the first group are its fifth of the total, 2, split by the pattern as 0.4 and 1.6.

::: details How the imports are placed

A group's imports sum to ``\phi_{t,p} T_{t,p}``.
The pattern places ``r_p`` of them and, while the pattern sums to less than ``\epsilon``, the spilled values place the rest:

```math
\text{imports}_i = \phi_{t,p} T_{t,p} \Big(\frac{h_i}{\sigma^h_p}
    + (1 - r_p) \frac{u_i}{\sigma^u_p}\Big), \quad i \in G_p .
```

Below ``\epsilon`` the pattern places the share ``\phi_{t,p} r_p`` of the total, so the split changes continuously.
A group whose pattern sums to zero takes all of its total by ``u``.
An `Allocate` is meant for non-negative values: a group sum at or below zero is floored to ``\epsilon``.

:::

## [Choosing a modifier](@id explanation-choosing-modifier)

- To bound values, `Transform(clamp, lo, hi)` cuts them, and a `Depletion` filled up to a capacity keeps account of what is cut.
- To mix strata before the gain use a [coupling](@ref explanation-coupling), and after it a `Redistribute`.
- To map values, `Transform` takes any function; a [new modifier](@ref extending-pointwise) suits a map that keeps state or reads other strata, and composes with the built-ins in the same tuple.

## [Depletion in practice](@id explanation-depletion-examples)

A [`Depletion`](@ref ComposableRecurrences.Depletion) builds each model below from a draw and flows, in the order given.

| model | parts |
|:----- |:------ |
| a population with births and deaths | a `TimeVarying` `N`, `Hazard()`, then the births as a count `Flow(0 => :S, b; form = Truncate())` and the deaths as one out of `:S` |
| leaky protection at relative susceptibility ``\sigma`` | `Hazard(; weights = (S = 1, V = σ))`, then the doses as `Flow(:S => :V, d; form = Truncate())` |
| beds that a share ``\delta`` leaves each step | `Flow(:O => 0, δ; form = Share())`, then `Truncate(; into = :O)`, with `N` the beds |
| an allowance granted ``b_t`` at each period start | `Flow(0 => :B, TimeVarying(b); form = Truncate())`, then `Truncate()` |
| the same without carry over | as above, with `Flow(:B => 0, starts; form = Share())` before the grant |

Here `starts` is a `TimeVarying` share of one at each period start and zero otherwise, and a lifetime allowance is a starting pool alone.
A second pool gives [leaky, all-or-nothing and waning protection](@ref tutorial-vaccination); a delay from dose to protection is a [`Convolution`](@ref) of the doses before the call.

::: details Changing populations and lengths of stay

The step reads `N` at its own time, and a pool is not rescaled when `N` changes: arrivals enter it only through the flows.
A share ``\delta`` leaving the beds is a geometric length of stay, with survival ``(1 - \delta)^k`` after ``k`` steps.
For another stay, convolve the admissions with its survival, as a [`ComposableRecurrences.Primary`](@ref) indexed [`TimeVarying`](@ref) kernel for cohorts, and bound the sum with `Transform(clamp, lo, hi)` or a `Depletion` that fills a pool.

:::

A herd of 100 with 3 births a step: `N` grows by the births, and the births enter the pool as a count from outside after the draw.

```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
births = fill(3.0, 8)
N = TimeVarying(100.0 .+ cumsum(births))
herd = CR.Depletion(
    N, CR.Hazard(), CR.Flow(0 => :S, TimeVarying(births); form = CR.Truncate());
    pools = (S = 90.0,)
)
r = Recurrence([0.5, 0.5]; modifiers = (herd,))
y = r(fill(1.5, 8); history = [5.0, 5.0])
round.(y; digits = 3)

# output

8-element Vector{Float64}:
 6.32
 6.672
 7.099
 6.951
 6.563
 5.876
 5.085
 4.261
```

Leaky vaccination: 5 doses a step move susceptibles into a pool drawn at a third of the rate, and the protection wanes back at rate 0.1.

```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
leaky = CR.Depletion(
    1000.0, CR.Hazard(; weights = (S = 1, V = 0.3)),
    CR.Flow(:S => :V, 5.0; form = CR.Truncate()), CR.Flow(:V => :S, 0.1);
    pools = (:S, :V)
)
r = Recurrence([0.3, 0.5, 0.2]; modifiers = (leaky,))
y = r(fill(2.0, 6); history = [5.0])
round.(y; digits = 3)

# output

6-element Vector{Float64}:
  2.996
  6.73
  8.846
 12.779
 18.196
 25.151
```

Ten beds, a tenth of patients leaving each step before the admissions: demand above the free beds goes to the community stratum.

```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
beds = CR.Depletion(
    10.0, CR.Flow(:O => 0, 0.1; form = CR.Share()),
    CR.Truncate(; into = :O, overflow = CR.ToStratum()); pools = (O = 0.0,)
)
demand = [4.0 3.0 5.0 6.0 2.0; 0.0 0.0 0.0 0.0 0.0]
r = Recurrence([0.0]; modifiers = (beds,))
y = r(; history = zeros(2, 1), add = demand)
round.(y; digits = 3)

# output

2×5 Matrix{Float64}:
 4.0  3.0  4.06  1.0  1.0
 0.0  0.0  0.94  5.0  1.0
```

A budget of 5 doses a week: the 1.5 doses left in the first week carry over to the second.

```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
grants = TimeVarying([rem(t - 1, 7) == 0 ? 5.0 : 0.0 for t in 1:14])
doses = CR.Depletion(
    CR.Flow(0 => :B, grants; form = CR.Truncate()),
    CR.Truncate(; overflow = CR.ToStratum()); pools = (:B,)
)
demand = [fill(0.5, 1, 7) fill(2.0, 1, 7); zeros(1, 14)]
r = Recurrence([0.0]; modifiers = (doses,))
y = r(; history = zeros(2, 1), add = demand)
y[1, :]'

# output

1×14 adjoint(::Vector{Float64}) with eltype Float64:
 0.5  0.5  0.5  0.5  0.5  0.5  0.5  2.0  2.0  2.0  0.5  0.0  0.0  0.0
```

A ward without a draw: suspected patients are confirmed or ruled out, and confirmed patients are discharged, each at a hazard rate.

```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
ward = CR.Depletion(
    CR.Flow(:suspected => :confirmed, 0.3), CR.Flow(:suspected => 0, 0.4),
    CR.Flow(:confirmed => 0, 0.1); pools = (:suspected, :confirmed)
)
admitted = [fill(10.0, 1, 4); zeros(1, 4)]
r = Recurrence(; modifiers = (ward,))
y = r(; add = admitted)
round.(y; digits = 3)

# output

2×4 Matrix{Float64}:
 4.966  7.432  8.656   9.264
 2.157  5.181  8.449  11.67
```
