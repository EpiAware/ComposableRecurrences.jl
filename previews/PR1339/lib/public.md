# Public API — ComposableRecurrences.jl

    ComposableRecurrences

Fast, composable and differentiable recurrences and convolutions.

A recurrence computes each value from its own past values, such as infections
from earlier infections.
A convolution weights the past values of another series, such as reported cases
from earlier infections.
For a single series the two are

```math
y_t = \gamma_t \sum_{l=1}^{L} k_l\, y_{t-l}
\qquad \text{and} \qquad
y_t = \sum_{l=0}^{L-1} k_l\, x_{t-l},
```

where ``y_t`` is the output at time ``t``, ``\gamma_t`` a multiplicative input,
``x_t`` the convolved input and ``k_l`` the kernel weight on lag ``l``.
Every operator is differentiable with forward- and reverse-mode
[automatic differentiation backends](@ref adjoint-backends).

[`Recurrence`](@ref) and [`Convolution`](@ref) are the operators.
A plain array holds one set of coefficients: a kernel's lag weights, a
coupling's `S × S` matrix or a modifier parameter's single value.
[`PerStratum`](@ref) gives one set per stratum, [`Pairwise`](@ref) one per
pair of strata and [`TimeVarying`](@ref) one per time.
Inputs, histories and outputs are strata × time arrays, or a vector for a
single series.
Time is absolute, counted from 1, and a call covers the times `start:stop`.

| concept | how to write it |
| :-- | :-- |
| feedback recursion | `Recurrence(kernel; coupling, modifiers)`, lag 1 first |
| convolution | `Convolution(kernel)`, lag 0 first |
| strata | `PerStratum(x)`, `Pairwise(x)` |
| time variation | `TimeVarying(x)`, `TimeVarying(x, Primary())` |
| strata and time | `TimeVarying(PerStratum(x))`, `TimeVarying(Pairwise(x))` |
| shared across strata | `Gather(p, rows)` |
| moves between strata | `Moving(kernel, P)` |
| batches of strata | `Batched(K)`, an `S × B × h` history |
| multiplicative input | `r(gain; ...)` |
| additive input | `add =`, before the modifiers |
| seed and resume | `history =`, `state =` |
| reorder, repeat or drop strata | `select(state, strata)` |
| step a state in place | `advance!(r, state, gain)` |
| a state as one vector | `vec(state)`, `State(like, x; t)` |
| modifiers | `Depletion`, `Redistribute`, `Allocate`, `Transform` |
| pools and flows | `Depletion(N, Hazard(), Flow(from => to, d); pools)` |
| filling a pool | `Depletion(C, Truncate(; into = :O); pools)` |
| options | structs such as `Hazard()`, `Floor()`, `ToQueue()`, `Primary()` |
| extension | a type with a `step` or a `couple`, or a `forward!` for a role |

To extend the package with a modifier, define a type and add a
[`ComposableRecurrences.step`](@ref) method, and optionally a
[`ComposableRecurrences.step_pullback`](@ref) method.
A coupling adds a [`ComposableRecurrences.couple`](@ref) method, and
optionally a [`ComposableRecurrences.couple_pullback`](@ref) method.
A coupling written in place, or a modifier whose step reads every stratum at
once, adds a [`ComposableRecurrences.forward!`](@ref) method, and optionally a
[`ComposableRecurrences.pullback!`](@ref) method, for its role
([`ComposableRecurrences.Step`](@ref), [`ComposableRecurrences.Init`](@ref),
[`ComposableRecurrences.Pressure`](@ref) or
[`ComposableRecurrences.Trace`](@ref)).

# Examples

```jldoctest
using ComposableRecurrences
g = [0.1, 0.3, 0.6]
y = Recurrence(g)(fill(1.2, 10); history = ones(3))
round.(y; digits = 3)

# output

10-element Vector{Float64}:
 1.2
 1.224
 1.299
 1.461
 1.524
 1.644
 1.798
 1.905
 2.059
 2.227
```

## `AbstractOperator`

The supertype of the operators with a forward pass and a hand-written reverse
pass, which the AD backends call instead of differentiating the loop.
An operator `op` implements `forward(op, Run(), args...)`, which returns the
output ``y`` and a cache ``c``, and `pullback!(grads, op, Run(), c)`, which
adds the cotangents of the arguments given the cotangent of the output:

```math
\bar{x} \mathrel{+}= J^{\top} \bar{y}, \qquad J = \frac{\partial y}{\partial x}.
```

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
Recurrence([0.5]) isa CR.AbstractOperator

# output

true
```

## `AbstractParameter`

The supertype of a value read at each stratum ``k`` and absolute time ``t``,

```math
u_{t,k} = \mathrm{param}(x, k, t),
```

wherever a modifier, a [`Recurrence`](@ref)'s `gain` or `add`, or a
[`Derived`](@ref) takes a parameter.

A subtype implements [`ComposableRecurrences.param`](@ref)`(x, k, t)`, and
[`ComposableRecurrences.add_param!`](@ref)`(x̄, x, v, k, t)` to take a
cotangent.
Arithmetic with one on either side builds a `Derived`.
`PerStratum` and `TimeVarying` are parameters by their contents instead.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
struct Ramp <: CR.AbstractParameter
    slope::Float64
end
CR.param(x::Ramp, k, t) = x.slope * t
round.(CR.param.(Ref(2 * Ramp(0.1)), 1, 1:3); digits = 2)

# output

3-element Vector{Float64}:
 0.2
 0.4
 0.6
```

## `Allocate`

A modifier that rescales each group of [strata](@ref PerStratum) to a total
given from outside the model, each stratum keeping its share of its group:

```math
\begin{aligned}
\sigma_p &= \sum_{j \in G_p} v_j, \\
v'_i &= T_{t,p}\, \frac{v_i}{\sigma_p}, \quad i \in G_p,
\end{aligned}
```

where ``v_i`` is stratum ``i``'s value after the earlier modifiers, ``G_p``
the strata of group ``p`` and ``T_{t,p}`` its total at time ``t``.
A total cannot be shared out over values that sum to zero or less, so such
a group gives `NaN`, unless its total is zero.
With `imports = (fraction, pattern)` a fraction ``\phi_{t,p}`` of each total
is placed by the import pattern ``h = P_t v`` and the rest by the spilled
values ``u = M_t v`` (``u = v`` without `spill`):

```math
\begin{aligned}
\sigma^u_p &= \sum_{j \in G_p} u_j, \qquad
\sigma^h_p = \sum_{j \in G_p} h_j, \qquad
r_p = \mathbb{1}\big[\sigma^h_p > 0\big], \\
v'_i &= T_{t,p} \Big((1 - \phi_{t,p} r_p) \frac{u_i}{\sigma^u_p}
    + \phi_{t,p} \frac{h_i}{\sigma^h_p}\Big), \quad i \in G_p.
\end{aligned}
```

A group with no imports, ``\sigma^h_p = 0``, places its whole total by
``u``, and its term in ``h`` is zero.

`total` and `fraction` are [parameters](@ref ComposableRecurrences.param)
over groups, not strata: `PerStratum` holds one value per group, and a bare
matrix is read as groups × time.
[Allocate with imports](@ref explanation-allocate-imports) works through an
import pattern and a spill.

# Arguments
- `groups`: a vector of index ranges or vectors, one per group,
  partitioning the strata; a group may be empty, as `Int[]` or `3:2`.
  They are stored flat, in the fields `strata` (each group's strata in
  turn) and `offsets` (where each group starts).
- `total`: each group's total, non-negative.

# Keyword Arguments
- `imports`: `nothing` (the default), or `(fraction, pattern)` with
  `fraction` the share of each group's total placed by the import pattern,
  between 0 and 1,
  and `pattern` an `S × S` coupling, or `TimeVarying` of an `S × S × T`
  array; a bare `S × S × T` array is read as the latter.
  With imports the trace of a call with `record = Trace()` holds the state
  and then the imports, in rows named as
  [`ComposableRecurrences.trace_rows`](@ref) gives; without them the split
  keeps no state and records nothing.
- `spill`: `nothing` (the default), or a
  [`ComposableRecurrences.Redistribute`](@ref) applied after the pattern
  reads the values; it needs `imports`.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
totals = [10.0 12.0 15.0 18.0; 2.0 3.0 3.0 4.0]  # groups × time
split = CR.Allocate([1:2, 3:3], TimeVarying(PerStratum(totals)))
r = Recurrence([0.6, 0.4]; modifiers = (split,))
r(fill(1.2, 3, 4); history = ones(3, 2))

# output

3×4 Matrix{Float64}:
 5.0  6.0  7.5  9.0
 5.0  6.0  7.5  9.0
 2.0  3.0  3.0  4.0
```

## `Batched`

A coupling that mixes each batch of strata by the same ``S \times S``
matrix `K`, for ``B`` independent copies of an ``S``-stratum model run as
``B S`` strata.

Stratum ``(b - 1) S + i`` is stratum ``i`` of batch ``b``, and the pressure
on it is

```math
q_{(b-1)S + i} = \sum_{j=1}^{S} K_{ij}\, p_{(b-1)S + j},
\qquad b = 1, \dots, B,
```

where ``p`` holds each stratum's kernel convolution and ``B`` is the number
of strata of the call over ``S``.

# Arguments
- `K`: the ``S \times S`` matrix, ``K_{ij}`` weighting stratum ``j`` in
  stratum ``i`` of the same batch.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
K = [0.9 0.1; 0.2 0.8]
h = ones(2, 3, 2) .* [1.0 2.0 3.0]  # S × B × h
y = Recurrence([0.5, 0.5]; coupling = CR.Batched(K))(1.2; history = h, stop = 4)
each = Recurrence([0.5, 0.5]; coupling = K)
size(y), y[:, 3, :] ≈ each(1.2; history = h[:, 3, :], stop = 4)

# output

((2, 3, 4), true)
```

## `Convolution`

A convolution whose kernel starts at lag 0: each output weights the current
and past inputs, then is scaled by the gain and shifted by the add input,

```math
y_{t,i} = \gamma_{t,i} \sum_{l=0}^{L-1} k_{i,l}(t)\, x_{t-l,i} + a_{t,i},
\qquad t = t_0, \dots, t_1,
```

where ``y_{t,i}`` is the output of [stratum](@ref PerStratum) ``i``
at absolute time ``t``, ``x_{t-l,i}`` its input ``l`` steps earlier,
``k_{i,l}(t)`` = `kernel[l + 1]` the weight on lag ``l``, ``L`` the
kernel length, ``\gamma_{t,i}`` the gain and ``a_{t,i}`` the add input.
``x_\tau`` for ``\tau < 1`` comes from `history` and is zero before it.
Strata do not mix.
In the direct sum a zero weight multiplies its input rather than skipping
it, so ``0 \cdot \infty`` gives `NaN`, as `sum(k .* x)` does, and a
non-finite input reaches every output its lags feed; the transform of
[`ComposableRecurrences.FFTMethod`](@ref) spreads it further.
[`ComposableRecurrences.contributions`](@ref) returns the terms of the sum
over ``l`` before it is taken.

A [`TimeVarying`](@ref) kernel reads its columns as its
[`ComposableRecurrences.Primary`](@ref) or
[`ComposableRecurrences.Secondary`](@ref) indexing sets.
With `lags = 1:length(g)` the weights sit on lags from 1, so that the
convolution of the outputs ``y`` of a [`Recurrence`](@ref) with kernel ``g``
is ``\sum_{l=1}^{L} g_l\, y_{t-l}``.
It is the kernel with zeros on the lags before the first, so its
[`transpose`](@ref Base.transpose(::Convolution)) and its
[`ComposableRecurrences.contributions`](@ref) count lags from 0.

Called as `c(x; gain = 1, add, history = nothing, start = 1, stop)`, the
call covers the absolute times `start:stop`:

  - `x`: the inputs, length `T` or `S × T`, read at absolute time `t`. The
    inputs before `start` come from `x` itself, and the inputs after its
    end are zero.
    A tuple of `S` series, one per stratum and all of length `T`, is read
    as the rows of `S × T`, and the output is then a tuple of `S` series;
    the keywords are as for `S × T`.
  - `gain`: a scalar, a length-`T` vector shared by every stratum, or
    `S × T`, read at time `t`; one when left out.
  - `add`: `nothing`, a scalar, length `T` or `S × T`, read at time `t`.
  - `history`: the inputs before `t = 1`, oldest first (any length `m`, or
    `S × m`, or a number for the one input of a single series before
    `t = 1`, or `PerStratum(x)` of a length-`S` vector for one input of
    each stratum); earlier inputs are zero.
    Not with a `Primary()` kernel, which has no column for them.
  - `start`: the first time; `1` by default.
  - `stop`: the last time; by default the common length of the
    time-indexed inputs (`x`, `gain`, `add`), and a kernel over more times
    than that is then an error.
    It may pass the end of `x`, but `gain` and `add` must cover it.
    Only the outputs that a lag of `x` reaches are summed, so an input
    that is zero from some time on can be passed up to that time, as in
    `c(x[:, 1:(t0 - 1)]; stop = T)`.

  - `at`: the times to return, a vector of absolute times, in the order and
    with the repeats given, in place of `start:stop`.
    The output is the call's output at those times: a vector, or an `S × J`
    matrix for `S × T` inputs.
    For `S × T` inputs it may instead be a vector of `S` vectors of times, one
    for each stratum, and the output is then a vector of `S` vectors.
    Only the outputs asked for are summed when they are few, under a
    sixty-fourth of the last time, and the call is otherwise one run to the
    last time, kept at `at`.
    It is not used with `start` or `stop`.

The output has the layout of `x` and length `stop - start + 1`, or the times
in `at`.

# Arguments
- `kernel`: the kernel, lag 0 first, or a kernel of
  [delays](@ref ComposableRecurrences.delay_masses).

# Keyword Arguments
- `method`: how the lag sum is computed,
  [`ComposableRecurrences.Direct`](@ref) (the default) or
  [`ComposableRecurrences.FFTMethod`](@ref).
- `lags`: for a kernel of delays, the number of lags from lag 0; for an
  array of weights, the range of lags they sit on, such as
  `1:length(g)`, in place of the default `0:(L - 1)`.
- `max_delay`: for a kernel of delays, in place of `lags`, the longest delay
  to keep in the delays' own unit, so that `max_delay = 5` is `lags = 6` at a
  `width` of 1.
  A delay with more than `cutoff` of it past `max_delay` is an error.
- `cutoff`: the share of each delay that `max_delay` may leave out;
  `1e-3` by default.
- `width`: for a kernel of delays only, the width of a lag in the delays'
  own unit; `1` by default.

# Examples
```jldoctest
using ComposableRecurrences
delay = [0.0, 0.5, 0.3, 0.2]         # P(delay = 0, 1, 2, 3)
# Report 40% of the delayed inputs, on a baseline of 1.
Convolution(delay)(ones(8); history = ones(3), gain = 0.4, add = 1.0)

# output

8-element Vector{Float64}:
 1.4
 1.4
 1.4
 1.4
 1.4
 1.4
 1.4
 1.4
```

The outputs at the times of the observations alone:

```jldoctest
using ComposableRecurrences
delay = Convolution([0.0, 0.5, 0.3, 0.2])
delay(collect(1.0:8.0); history = ones(3), at = [8, 2, 8])

# output

3-element Vector{Float64}:
 6.3
 1.0
 6.3
```

## `ConvolutionMethod`

The method a [`Convolution`](@ref) uses to compute its lag sum
```math
\sum_{l=0}^{L-1} k_{i,l}\, x_{t-l,i}.
```
The methods are [`ComposableRecurrences.Direct`](@ref) (the default) and
[`ComposableRecurrences.FFTMethod`](@ref).

# Examples
```jldoctest
using ComposableRecurrences
ComposableRecurrences.Direct() isa ComposableRecurrences.ConvolutionMethod

# output

true
```

## `Depletion`

Depletion of pools: each group of strata holds pools, and parts act on
the step's value and the pools in the order given.
A draw takes the value from the pools, or fills one, and
[`ComposableRecurrences.Flow`](@ref)s move between them.

With one pool ``s`` drawn from, then flows, each
[stratum](@ref PerStratum) ``i`` at absolute time ``t`` from the call's
first time ``t_0`` steps as

```math
s_{t_0 - 1, i} = s_{0,i}, \qquad
(v'_{t,i},\ s^{*}_{t,i}) = F\big(v_{t,i},\ s_{t-1,i},\ N_{t,i}\big),
\qquad s_{t,i} = \Phi_t\big(s^{*}_{t,i}\big),
```

where ``v_{t,i}`` is the value entering the modifier, ``v'_{t,i}`` the value
it passes on, ``s_{0,i}`` the starting pool, ``N_{t,i}`` the population at
time ``t``, ``F`` the draw's form, its `step(form, θ, v, s)`, and
``\Phi_t`` the flows, such as a count ``r_t`` out of the pool,
``s^{*} - \min\big(r_t, \max(s^{*}, 0)\big)``.
The hazard fraction divides by `N` whatever the pool starts at.

With ``n`` pools ``x_1, \dots, x_n`` in a group, a draw takes from the
weighted pools ``P`` and each pool loses the draw in proportion to its
weight:

```math
\begin{aligned}
P &= \sum_i w_i x_i, \qquad (v', \cdot) = F(v, P, N_t), \\
x'_i &= x_i - v' \frac{w_i x_i}{P},
\end{aligned}
```

where ``w_i`` is pool ``i``'s weight, zero for a pool `weights` does not
name.
A draw into pool ``f`` (`into = f`) fills it instead, up to ``N_t``:
``(v', \cdot) = F(v, N_t - x_f, N_t)`` and ``x'_f = x_f + v'``.
The `Hazard()` of a draw takes its hazard from the value over the
population, ``v / N_t``; the demand of a `Hazard()`
[flow](@ref ComposableRecurrences.Flow) is the rate itself.
[Pools, draws and flows](@ref explanation-depletion-pools) gives the
overflow, the order of flows and the layout of strata and state, and
[Depletion in practice](@ref explanation-depletion-examples) builds
births and deaths, leaky protection, beds, allowances and a ward.

# Arguments
- `N`: the population a draw reads, or the capacity a draw fills up to,
  a [parameter](@ref ComposableRecurrences.param) read at each step's group
  and time, a bare matrix being groups × time; left out for a `Depletion`
  without a draw, or whose truncated draws from its pools do not read it.
- `pieces`: the draws and flows, in the order they act; `Hazard()` alone
  when none are given.
  A draw is a [depletion form](@ref explanation-depletion-forms), such as
  [`ComposableRecurrences.Hazard`](@ref),
  [`ComposableRecurrences.Floor`](@ref) or
  [`ComposableRecurrences.Truncate`](@ref).

# Keyword Arguments
- `pools`: each pool's name and starting value, a named tuple such as
  `(S = N, V = 0.0)`, or a tuple of names when each takes its default;
  `(S = nothing,)` by default.
  A starting value is one value or `PerStratum`, or `nothing` for `N` at
  time 1 in the first pool the first draw from the pools names, and zero
  in the others.
  A `Depletion` without a draw takes its pools from the history instead,
  so each starts at `nothing`.
  A seed drawn from the pool is `pools = (S = max(N - sum(seed), 0),)`.

A draw takes these keywords on its form:
- `weights`: each pool's weight in the draw, a named tuple such as
  `(S = 1, V = σ)`; the first pool's alone at `1` by default.
  A weight is one value or `PerStratum`, constant over time and between 0
  and 1; an integer weight is fixed, a float one a parameter.
  One pool is drawn with weight `1`.
- `into`: the name of the pool the draw fills, in place of `weights`, or
  `nothing`.
- `overflow`: where what the draw leaves goes: `nothing` (the default),
  [`ComposableRecurrences.ToStratum`](@ref)`()` or
  [`ComposableRecurrences.ToQueue`](@ref)`()`; one draw at most has a queue.

# Examples

Depletion from a pool that starts below the population by the seed:

```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
seed = [1.0, 2.0]
depletion = CR.Depletion(100.0, CR.Hazard(); pools = (S = 100.0 - sum(seed),))
r = Recurrence([0.5, 0.5]; modifiers = (depletion,))
y = r(fill(2.0, 8); history = seed)
round.(y; digits = 3)

# output

8-element Vector{Float64}:
  2.867
  4.472
  6.344
  8.541
 10.342
 11.087
 10.29
  8.287
```

## `Derived`

    Derived(f, args...)

A value computed from at least one argument `args` by a function `f`: a
modifier parameter, or the weights of a cohort kernel.

As a modifier parameter, at stratum ``k`` and absolute time ``t``,

```math
u_{t,k} = f\big(a_{1,t,k}, \dots, a_{n,t,k}\big),
```

where ``a_{j,t,k}`` is argument ``j`` read by
[`ComposableRecurrences.param`](@ref), any parameter including another
`Derived`.
A `Derived` of parameters goes wherever a modifier takes a parameter.

As a kernel, `TimeVarying(d, Primary())`, the weight on lag ``l`` of cohort
``\tau`` (the input at time ``\tau``) in stratum ``k`` is

```math
w_{k,l}(\tau) = f\big(a_{1,k,l}(\tau), \dots, a_{n,k,l}(\tau)\big),
```

with each argument read at that entry:

| argument                          | read at entry ``(k, l, \tau)``    |
|:--------------------------------- |:--------------------------------- |
| a number `c`                      | `c`                               |
| a vector `p` of lag weights       | `p[i]`, the kernel's `i`th lag    |
| `PerStratum(v)`, `PerStratum(P)`  | `v[k]`, `P[k, i]`                 |
| `TimeVarying(x, Primary())`       | at time ``\tau``                  |
| `TimeVarying(x)`                  | at time ``\tau + l``              |
| `Derived`, [`ComposableRecurrences.Survival`](@ref) | its own weight |

`i` is the lag's index in the kernel: lag ``l = i - 1`` in a
[`Convolution`](@ref) and ``l = i`` in a [`Recurrence`](@ref).
So a `TimeVarying(x)` argument is read, in both uses, at the time the value
acts: the step ``t`` of a modifier, or the time ``\tau + l`` a weight lands,
and a calendar-time series such as a hazard is `TimeVarying(h)`.
Every argument with a lag axis has the kernel's number of lags, and every
argument with a strata axis the call's strata; a kernel with any of them is
per stratum.
The arguments with a lag axis, and those with `Primary()` indexing, make a
`Derived` a kernel only: as a modifier parameter it is an error.

A call with a kernel computes the weights it reads inside its own call, a
cohort at a time, and runs as with the dense kernel of those weights, on the
calling task and on host arrays.
[`ComposableRecurrences.kernel_weights`](@ref) returns them as an array.

The reverse pass, for the cotangent ``\bar u`` of a value read, is

```math
\bar a_j \mathrel{+}=
    \frac{\partial f}{\partial a_j}\big(a_1, \dots, a_n\big)\, \bar u,
```

with the partial derivatives in closed form for `+`, `-`, `*` and `/` in a
kernel, and otherwise from one local forward-mode derivative of `f`.
Values captured inside `f` (a closure, or a callable struct with float
fields) are not arguments: an operator with such a map is differentiated by
the AD backend instead, so they keep their gradients.

Arithmetic with a `Derived` on either side builds another `Derived`, so
`κ * x`, `x + c`, `x - c`, `x / N`, `x ^ p` and `-x` all work when `x` is
a `Derived`, with a number, a vector, `PerStratum` or `TimeVarying` on the
other side.
`+`, `-`, `*` and `/` also work with a
[`ComposableRecurrences.Survival`](@ref) on either side.
Wrap a plain parameter as `Derived(identity, x)` to start such an
expression.

# Arguments
- `f`: the function, called as `f(a_1, ..., a_n)` on the arguments' values.
- `args`: the arguments, at least one.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
# A multiplier from a scale and a log value that varies with t.
logR = TimeVarying(0.3 .* sin.(1:10))
β = 0.8 * CR.Derived(exp, logR)
r = Recurrence([0.5, 0.5]; modifiers = (CR.Transform(*, β),))
round.(r(; history = ones(2), stop = 10); digits = 3)

# output

10-element Vector{Float64}:
 1.03
 1.067
 0.875
 0.619
 0.448
 0.392
 0.409
 0.432
 0.381
 0.276
```

## `Direct`

The lag sum of a [`Convolution`](@ref) taken term by term,
```math
\sum_{l=0}^{L-1} k_{i,l}(t)\, x_{t-l,i},
```
at ``O(T L)`` cost for ``T`` outputs and ``L`` lags.
It is the default method, and takes every kernel and number type.

# Examples
```jldoctest
using ComposableRecurrences
direct = Convolution([0.5, 0.5]; method = ComposableRecurrences.Direct())
direct([1.0, 2.0, 4.0])

# output

3-element Vector{Float64}:
 0.5
 1.5
 3.0
```

## `EXECUTOR`

The executor that operator calls use for their parallel loops, [`Serial`](@ref)
by default.

Set it for a block of code with `with`; operator types do not change.
An operator `op` gives the same output under any two executors `e_1` and
`e_2`:

```math
\operatorname{op}_{e_1}(x) = \operatorname{op}_{e_2}(x).
```

Each operator call reads it once.
`Threaded` needs every modifier the loops run, including user-defined ones,
to write only its own stratum's slots.
Some AD backends do not differentiate tasks, so code they trace runs
serially; a rule's [forward and reverse passes](@ref executors) use the set
executor.

# Examples
```jldoctest
using ComposableRecurrences
using Base.ScopedValues: with
const CR = ComposableRecurrences
with(CR.EXECUTOR => CR.Threaded()) do
    CR.EXECUTOR[]
end

# output

ComposableRecurrences.Threaded(500000, 0)
```

## `Executor`

A strategy for how [`ComposableRecurrences.each!`](@ref) runs a loop over
independent indices.
Every executor `e` calls the same bodies, so the result does not depend on
it:

```math
\operatorname{each!}_e(\operatorname{body}, n) =
\{\operatorname{body}(k) : k = 1, \ldots, n\}.
```

# Examples
```jldoctest
using ComposableRecurrences
ComposableRecurrences.Serial() isa ComposableRecurrences.Executor

# output

true
```

## `ExponentForm`

The supertype of the depletion forms with a heterogeneity exponent ``\alpha``:
`Hazard` and `Floor`.
Each form maps the value asked for, ``v``, and the pool, ``s``, to the value
drawn and the pool left,

```math
(v, s) \mapsto (v', s').
```

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
CR.Hazard() isa CR.ExponentForm

# output

true
```

## `FFTMethod`

The lag sum of a [`Convolution`](@ref) through the discrete Fourier
transform of the zero-padded series, by overlap-add,
```math
\sum_{l=0}^{L-1} k_{i,l}\, x_{t-l,i}
= \mathcal{F}^{-1}\!\left[\mathcal{F}(k_i)\, \mathcal{F}(x_i)\right]_t .
```
The ``n = m + t_1`` buffered inputs, ``m`` from the history and the rest up
to the last time ``t_1``, are split into blocks of ``N - L + 1``, each
transformed at size ``N``, the smallest 5-smooth number at least
``\min(n + L - 1, 8L)``.
Lags from ``n`` on reach no input and are dropped first.
A block of the whole series is one transform.
For a series much longer than the kernel the cost is ``O(n \log L)``
rather than ``O(T L)``.
It runs only when asked for with `method = FFTMethod()`.
It is faster than the direct method from about 300 lags and 1000 outputs;
time both on the sizes of a model before choosing it.
The reverse pass uses the same transforms.

It runs once the weak dependency of the
[FFT extension](@ref extension-fftw) is loaded; without it, a call with
this method is refused.
It runs for a fixed kernel (a vector or [`PerStratum`](@ref)) on
`Float32` or `Float64` arrays; a [`TimeVarying`](@ref) kernel, any other
number type (dual numbers, say) and other arrays (device or traced) take
[`ComposableRecurrences.Direct`](@ref).
It does not use the set [`ComposableRecurrences.EXECUTOR`](@ref).

The transform's error in each sum is about the machine epsilon times the
size of the inputs and kernel in its block, not times the sum itself.
So each sum is checked against an estimate ``\epsilon_b`` of that error,
```math
\epsilon_b = \tfrac{1}{2} \log_2(N)\, \epsilon\, \lVert a_b \rVert_2\, \lVert k \rVert_2,
```
summed over the blocks ``a_b`` that reach it, with ``\epsilon`` the machine
epsilon; measured errors stay below about half of it.
The check is on each output after the gain and add input, on each input
cotangent with what it already holds, and on each kernel cotangent, summed
over the strata when they share the kernel.
A value whose estimate exceeds ``10^{-6}`` of it (``10^{-4}`` in `Float32`)
has its sum taken directly instead, and once such sums would cost more than
a quarter of the direct method, the whole pass takes the direct method.
So the outputs and gradients match the direct method to that relative
accuracy, and they cannot come out negative from a positive kernel and
inputs.
A series spanning many orders of magnitude, such as a long exponential
growth, then costs up to both methods together.
A `NaN` or `Inf` input makes every output its block's transform reaches
`NaN`, including earlier ones.

# Examples
```jldoctest; setup = :(using ComposableRecurrences, FFTW)
k = [0.1, 0.4, 0.3, 0.2]
x = collect(1.0:6.0)
fft = Convolution(k; method = ComposableRecurrences.FFTMethod())
fft(x) ≈ Convolution(k)(x)

# output

true
```

## `Floor`

The floored depletion form: the value is scaled by the share of the pool
left, with a floor.

For one stratum at one step,

```math
f = \max\!\Big(\max\big(\tfrac{s}{N}, 0\big)^{\alpha},\ 10^{-6}\Big),
\qquad v' = f\, v, \qquad s' = s - v',
```

where ``v`` is the value asked for, ``s`` the pool before the step, ``N`` the
population, ``\alpha`` the heterogeneity exponent, ``f`` the scaling, ``v'``
the value drawn and ``s'`` the pool after the step.
The pool can go negative, and then the floor applies.
A population of zero draws nothing.

# Arguments
- `α`: the heterogeneity exponent, as for
  [`ComposableRecurrences.Hazard`](@ref).

# Keyword Arguments
- `weights`, `into`, `overflow`: make the form a draw in a
  [`ComposableRecurrences.Depletion`](@ref), whose keyword arguments
  define them.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
CR.step(CR.Floor(), (; α = nothing, N = 100.0), 2.0, 80.0)

# output

(1.6, 78.4)
```

## `Flow`

A flow from pool `from` into pool `to` of a
[`ComposableRecurrences.Depletion`](@ref), out of it with `to = 0` or into
it with `from = 0`, that moves its `demand` by a form.

Each step it moves an amount ``m_f`` out of pool `from` and into `to`,

```math
x'_{\mathrm{from}} = x_{\mathrm{from}} - m_f, \qquad
x'_{\mathrm{to}} = x_{\mathrm{to}} + m_f,
```

with the form setting ``m_f`` from the demand ``d_f`` and the pool ``x``
it leaves:

| form | demand | ``m_f`` |
|:---- |:------ |:------- |
| [`ComposableRecurrences.Hazard`](@ref) (the default) | a hazard rate | ``x\, d_f \big(1 - e^{-H}\big) / H``, with ``H`` the sum of the hazard rates out of ``x`` |
| [`ComposableRecurrences.Share`](@ref) | a share | ``d_f\, x`` |
| [`ComposableRecurrences.Truncate`](@ref) | a count | ``\min\big(d_f, \max(x, 0)\big)``, or a smooth one with `Truncate(κ)` |
| [`ComposableRecurrences.Split`](@ref) | a count, from several pools | each source's part of ``d_f``, in proportion to the pools the step starts from |

The hazard rates out of one pool compete, as in the `Hazard` depletion
form, so together they move ``x (1 - e^{-H})``; with non-negative, finite
rates a non-negative pool stays non-negative.
A per-step probability ``p < 1`` is the rate ``-\log(1 - p)``.
A constant rate out of a compartment is a geometric stay in it; for
another stay, convolve the inflow with its
[survival](@ref tutorial-occupancy).
A `Hazard()` flow's demand is the rate itself, with no population and no
heterogeneity, where a `Hazard()` depletion draws the value divided by
its population `N`.
For each group at absolute time ``t``, with pools ``x``, hazard flows
``f`` at rates ``r_f`` and share flows at shares ``p_f``, these act
together on the pools before the step's flows,

```math
\begin{aligned}
H_i &= \sum_{\mathrm{Hazard}\ f \text{ out of } i} r_f, \qquad
P_i = \sum_{\mathrm{Share}\ f \text{ out of } i} p_f, \\
y_j &= \big(e^{-H_j} - P_j\big) x_j + \sum_{f \text{ into } j} m_f,
\end{aligned}
```

then each count flow, in the order given, moves its ``m_f`` out of what
remains in ``y``.
Each share is between 0 and 1, checked unless it is a [`Derived`](@ref),
which is only known at each step.
Shares out of one pool that sum to more than ``e^{-H_i}`` leave it
negative.
A negative count adds ``-d_f`` to pool `from`, without a cap, and moves
nothing into `to`.
A flow from `0` is a count from outside the `Depletion`, which never runs out:
it moves ``m_f = d_f`` into `to`, and a negative one moves nothing.
Its form is `Truncate()` or `Truncate(κ)`.
The derivative through ``\min`` and ``\max`` takes the active branch.
Rates are not checked.

# Arguments
- `pools`: `from => to`, each a pool's name or its position from 1, with
  `to = 0` to leave the `Depletion` and `from = 0` to enter it; for
  `Split()`, `from` is a tuple of two or more pools.
- `demand`: the rate, share or count, a
  [parameter](@ref ComposableRecurrences.param) read at each step's group
  and time, with `PerStratum` holding one per group; a bare matrix is
  read as groups × time.

# Keyword Arguments
- `form`: `Hazard()`, the default, `Share()`, `Truncate()`,
  `Truncate(κ)` or `Split()`.
- `name`: `nothing`, the default, or a `Symbol`.
  When every flow of a `Depletion` without a draw is named, its trace
  returns the amount each moves by name
  (see [`ComposableRecurrences.trace_rows`](@ref)).
  Named flows in a `Depletion` have different names.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
waning = CR.Flow(:V => :S, 0.1)
transfers = CR.Flow(1 => 0, 3.0; form = CR.Truncate())
waning.form, transfers.to

# output

(ComposableRecurrences.Hazard(), 0)
```

## `Gather`

    Gather(p, rows)

A parameter read, for stratum ``k``, from row ``r_k`` = `rows[k]` of the
parameter `p`, so strata share the rows they read:

```math
u_{t,k} = p_{t, r_k},
```

with ``p_{t,r}`` read by [`ComposableRecurrences.param`](@ref)
([Parameters shared across strata](@ref explanation-shared-parameters)).

# Arguments
- `p`: a parameter with a row axis, such as `PerStratum(v)`,
  `TimeVarying(PerStratum(P))`, a `Derived` of them, or a per-stratum
  kernel.
- `rows`: the row of `p` each stratum reads, a vector of indices.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
force = TimeVarying(PerStratum([1.0 2.0; 10.0 20.0]))  # groups × time
x = CR.Gather(force, [1, 1, 2])
[CR.param(x, k, t) for k in 1:3, t in 1:2]

# output

3×2 Matrix{Float64}:
  1.0   2.0
  1.0   2.0
 10.0  20.0
```

## `Hazard`

The hazard depletion form: the value is drawn from the pool as a hazard, so
the pool never goes negative.

For one stratum at one step,

```math
\lambda = \frac{v}{N} \Big(\frac{s}{N}\Big)^{\alpha - 1}, \qquad
v' = s\,\big(1 - e^{-\lambda}\big), \qquad
s' = s\, e^{-\lambda},
```

where ``v`` is the value asked for, ``s`` the pool before the step, ``N`` the
population, ``\alpha`` the heterogeneity exponent, ``\lambda`` the hazard,
``v'`` the value drawn and ``s'`` the pool after the step.
With `α > 1`, infections slow sooner as the pool shrinks, as when the most
susceptible are infected first.

The default draw of a [`ComposableRecurrences.Depletion`](@ref).
As the form of a [`ComposableRecurrences.Flow`](@ref) it takes no
exponent.

# Arguments
- `α`: the heterogeneity exponent; `nothing`, the default, or `true` for
  an exponent of exactly one that is not a parameter, so the step skips
  the power and its derivative.
  `false` is a fixed exponent of zero.
  In a `Depletion` any other integer takes the population's float type;
  pass a float to differentiate the exponent.

# Keyword Arguments
- `weights`, `into`, `overflow`: make the form a draw in a
  [`ComposableRecurrences.Depletion`](@ref), whose keyword arguments
  define them.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
v′, s′ = CR.step(CR.Hazard(), (; α = nothing, N = 100.0), 2.0, 80.0)
round(v′; digits = 3), round(s′; digits = 3)

# output

(1.584, 78.416)
```

## `Increments`

The increments of a computed kernel along its lags.

Inside a kernel `TimeVarying(Increments(x), Primary())`, the weight on lag
``l`` of cohort ``\tau`` in stratum ``k`` is

```math
w_{k,l}(\tau) = x_{k,l}(\tau) - x_{k,l-1}(\tau),
```

where ``x_{k,l}(\tau)`` is the weight of the kernel `TimeVarying(x,
Primary())`, and ``x`` before the kernel's first lag is zero.
On a cumulative distribution, such as `1 - Survival(hazard)`, it gives the
probability mass at each lag.
The mass of `1 - Survival(hazard)` is taken as the hazard times the survival
to the lag before, so a small hazard keeps its digits.
`Normalised(Increments(1 - Survival(hazard)))` rescales the masses to sum
to one over the lags, as they otherwise leave out the delays after
``L - 1``.

# Arguments
- `x`: the kernel to take the increments of, a [`Derived`](@ref), a
  [`ComposableRecurrences.Survival`](@ref) or another computed kernel, or a
  kernel's weights, `TimeVarying(K, Primary())`, as
  [`kernel_weights`](@ref ComposableRecurrences.kernel_weights) returns them.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
# The probability a delay with hazard `h` ends at each lag.
h = [0.2, 0.3, 0.4]
pmf = CR.Increments(1 - CR.Survival(h))
round.(CR.kernel_weights(TimeVarying(pmf, CR.Primary()), 1); digits = 3)

# output

3×1 Matrix{Float64}:
 0.2
 0.24
 0.224
```

## `Init`

The role of the starting state of a whole-step modifier, in
`forward!(m, Init(), s, history)` and
`pullback!(grads, m, Init(), s, history)`.

It sets the state before the first step of a call that starts at time
``t_0``,

```math
s_{t_0 - 1} = I_M(h), \qquad h = (y_{t_0 - m}, \dots, y_{t_0 - 1}),
```

where ``I_M`` is the modifier's map, ``y`` the output and ``h`` the whole
history, of length ``m``.
`forward!` writes the state into `s`; without a method the state is zero.
`pullback!` reads the cotangent of the state in `grads.s`, adds that of the
history into `grads.history` and those of the modifier's parameters into
`grads.piece`.
A modifier with a [`ComposableRecurrences.step`](@ref) method starts its
state with [`ComposableRecurrences.init`](@ref) and has no method for this
role.

# Arguments
- `s`: the state, of [`ComposableRecurrences.nstate`](@ref) entries.
- `history`: the history, a vector for one stratum or a matrix of strata by
  time.
- `grads`: `(; piece, s, history)`, for `pullback!`.

Each method takes these arguments untyped and returns `nothing`.
[Steps across strata](@ref extending-roles) gives the roles side by side.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
struct Carried end
function CR.forward!(::Carried, ::CR.Init, s, history)
    s .= sum(history)
    return nothing
end
function CR.forward!(::Carried, ::CR.Step, v, s, t)
    v .+= s
    return nothing
end
function CR.pullback!(grads, ::Carried, ::CR.Step, v, s, t)
    grads.s .+= grads.v
    return nothing
end
function CR.pullback!(grads, ::Carried, ::CR.Init, s, history)
    grads.history === nothing || (grads.history .+= sum(grads.s))
    return nothing
end
r = Recurrence([1.0]; modifiers = (Carried(),))
r(1.0; history = [1.0, 2.0], stop = 3)

# output

3-element Vector{Float64}:
  5.0
  8.0
 11.0
```

## `LagMap`

The supertype of the maps of a computed kernel's weights over its lags:
`Increments` and `Normalised`.
A map ``m`` takes the weights ``w_1, \ldots, w_L`` of a kernel to new weights
on the same lags,

```math
(w_1, \ldots, w_L) \mapsto (m_1, \ldots, m_L).
```

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
CR.Increments(1 - CR.Survival([0.2, 0.3])) isa CR.LagMap

# output

true
```

## `Lags`

    Lags(lags, w)

A kernel with weights on the lags `lags` alone, every other lag weighing
zero.
In a [`Recurrence`](@ref)

```math
p_{t,i} = \sum_{j=1}^{n} w_{i,j}\, y_{t-l_j,i},
```

with ``l_j`` = `lags[j]`, ``w_{i,j}`` the weight on that lag for stratum
``i`` and ``n`` the number of lags given.
It is the dense kernel `k` with `k[lags] = w` and zeros elsewhere, but each
step reads only the ``n`` lags given, so a seasonal model that reads lag
`s`, or lags `[1, s]`, costs the same per step whatever `s` is.
A short kernel with many of its lags given is faster as a dense vector, so
use `Lags` where few lags are read out of many.
The buffer still holds the last `maximum(lags)` outputs, which the kernel
keeps as its `depth`.

The weights are a dense kernel whose lag axis holds one weight for each lag
read:

  - a vector shared by every stratum;
  - `PerStratum(W)`, with `W` strata × `n`, or
    [`Gather`](@ref ComposableRecurrences.Gather) of one;
  - `Pairwise(A)`, with `A` strata × strata × `n`;
  - a [`TimeVarying`](@ref) kernel of any of these, read by
    [`ComposableRecurrences.Secondary`](@ref) or
    [`ComposableRecurrences.Primary`](@ref) time.

A wrapper outside builds the same kernel, so `PerStratum(Lags(lags, W))`
is `Lags(lags, PerStratum(W))`.
A `Lags` kernel can be a route of `Pairwise(C => k, ...)`.
It can also be a [`Convolution`](@ref) kernel, whose lags start at 0.
`ComposableRecurrences.FFTMethod()` takes the dense kernel instead, as its
transform costs what the dense kernel's does.
Computed weights, such as `Survival`, are defined over consecutive lags, so
`Lags` does not take them.

With no lags, as `Lags(Int[], Float64[])`, the pressure of every step is zero
and the kernel has depth 0, so the output is the add input, an identity.
A model whose order sets the number of lags then has one type for every order,
order zero included.
[`ComposableRecurrences.growth`](@ref) needs at least one lag.

# Arguments
- `lags`: the lags read, increasing integers, from 1 in a `Recurrence` and
  from 0 in a `Convolution`, or none.
- `w`: their weights, a dense kernel with `length(lags)` lags.

# Examples
```jldoctest
using ComposableRecurrences
using ComposableRecurrences: Lags
R, h = fill(1.1, 8), ones(4)
sparse = Recurrence(Lags([1, 4], [0.3, 0.6]))(R; history = h)
dense = Recurrence([0.3, 0.0, 0.0, 0.6])(R; history = h)
sparse ≈ dense

# output

true
```

## `Moving`

A [`Recurrence`](@ref) or [`Convolution`](@ref) kernel for people who move:
weights on the lags for the stratum a value came from, and a matrix that moves
the values between strata at each step,

```math
p_{t} = \sum_{l} P^{l} \,(w_{l} \odot y_{t-l}),
```

where ``w_{j,l}`` is stratum ``j``'s weight on lag ``l``, ``y_{t-l}`` the
strata's values ``l`` steps earlier and ``P_{ij}`` the share of stratum ``j``
that is in stratum ``i`` a step later.
A value at lag ``l`` has moved ``l`` times.
The lags run from 1 in a `Recurrence`, whose coupling applies to ``p_t`` after
the moves, and from 0 in a `Convolution`, where a value on lag 0 has not moved.

It is the [`Pairwise`](@ref) kernel ``A_{ij,l} = (P^l)_{ij} w_{j,l}``, summed
as ``P(w_1 y_{t-1} + P(w_2 y_{t-2} + \dots))`` with one product by ``P`` for
each lag and no strata × strata × lags array.
For a handful of strata whose weights and moves are fixed, the `Pairwise` array
built once is the faster of the two.
``P`` is the same at every step.
Its columns sum to one where nobody leaves, which is not checked.

# Arguments
- `k`: the weights, a vector of lag weights shared by the strata, a
  [`PerStratum`](@ref) matrix, or delays in either form for an operator built
  with `lags` or `max_delay`.
- `P`: the `S × S` matrix of moves in one step, from column to row.

# Examples
```jldoctest
using ComposableRecurrences
using ComposableRecurrences: Moving
P = [0.9 0.2; 0.1 0.8]
c = Convolution(Moving([0.5, 0.5], P))
c([10.0 0.0 0.0; 0.0 0.0 0.0])

# output

2×3 Matrix{Float64}:
 5.0  4.5  0.0
 0.0  0.5  0.0
```

## `NoAdjoint`

An operator wrapper that the AD backend differentiates through its forward
loop, bypassing the operator's rule, the package's own reverse pass.

It is called like the wrapped operator and computes the same output,

```math
f_{\mathrm{NoAdjoint(op)}}(u) = f_{\mathrm{op}}(u),
```

for every input ``u``, so its gradient ``\nabla_u f`` is the same quantity
by a different route: the backend's derivative of the forward loop rather
than the rule's pullback.
Use it to time the rule against plain AD, and to check the two gradients
agree.

It turns off the operator's rules, with two exceptions inside the call;
rules for what is built before the call still apply.
[Which rules are kept](@ref rule-policy) lists them, with their backends
and measured costs.

# Examples
```jldoctest
using ComposableRecurrences
r = Recurrence([0.2, 0.3, 0.5])
y = ComposableRecurrences.NoAdjoint(r)(fill(1.1, 6); history = ones(3))
round.(y; digits = 3)

# output

6-element Vector{Float64}:
 1.1
 1.122
 1.16
 1.23
 1.271
 1.323
```

## `Normalised`

The weights of a computed kernel over their total across its lags.

Inside a kernel `TimeVarying(Normalised(x), Primary())`, the weight on lag
``l`` of cohort ``\tau`` in stratum ``k`` is

```math
w_{k,l}(\tau) = \frac{x_{k,l}(\tau)}{\sum_{j} x_{k,j}(\tau)},
```

where ``x_{k,l}(\tau)`` is the weight of the kernel `TimeVarying(x,
Primary())` and the sum runs over all of the kernel's lags.
A total below ``10^{-154}``, or ``10^{-19}`` in single precision, is replaced
by a number of that size, so a cohort whose weights are all zero keeps
weights of zero.
A total that is not finite is kept: a `NaN` total gives that cohort
weights of `NaN`, and an infinite one gives zero for its finite entries
and `NaN` for its infinite ones.
Every lag of each cohort enters its total, so for ``n`` cohorts and ``L``
lags a `TimeVarying(h)` argument needs the times up to ``n + L - 1`` in a
[`Convolution`](@ref) and ``n + L`` in a [`Recurrence`](@ref).

# Arguments
- `x`: the kernel to normalise, a [`Derived`](@ref), a
  [`ComposableRecurrences.Survival`](@ref) or another computed kernel, or a
  kernel's weights, `TimeVarying(K, Primary())`, as
  [`kernel_weights`](@ref ComposableRecurrences.kernel_weights) returns them.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
# The probability mass of a delay with hazard `h`, given that it ends by
# the last lag.
h = [0.2, 0.3, 0.4]
pmf = CR.Normalised(CR.Increments(1 - CR.Survival(h)))
round.(CR.kernel_weights(TimeVarying(pmf, CR.Primary()), 1); digits = 3)

# output

3×1 Matrix{Float64}:
 0.301
 0.361
 0.337
```

## `Pairwise`

A [`Recurrence`](@ref) kernel for every pair of strata: adds leading
`S × S` axes, so it is `S × S × L`.

Each stratum's pressure sums every stratum's past values through its own
lag weights:

```math
q_{t,i} = \sum_{j=1}^{S} \sum_{l=1}^{L} k_{ij,l}\, y_{t-l,j},
```

where ``k_{ij,l}`` = `x[i, j, l]` weights stratum ``j``'s output at lag
``l`` in stratum ``i``, ``y_{t-l,j}`` is that output at absolute time
``t - l``, and ``q_{t,i}`` replaces the coupled pressure ``K_t p_t`` of a
[`Recurrence`](@ref).
The kernel already mixes strata, so the coupling must be `I`.
`TimeVarying(Pairwise(A))` has `A` `S × S × L × T`.

`Pairwise(K₁ => k₁, K₂ => k₂, ...)` holds the same kernel as its routes,
``k_{ij,l} = \sum_r K^{(r)}_{ij} k^{(r)}_l``, such as community and funeral
contacts with different generation intervals.
Route ``r`` convolves the past values with its own kernel, then mixes the
result with its own coupling:

```math
z^{(r)}_{t,j} = \sum_{l=1}^{L_r} k^{(r)}_{j,l}(t)\, y_{t-l,j},
\qquad
q_t = \sum_{r=1}^{R} K^{(r)}_t\, z^{(r)}_t,
```

with ``L_r`` the length of route ``r``'s kernel and ``K^{(r)}_t`` its
``S \times S`` coupling.
A route kernel is any [`Recurrence`](@ref) kernel but routes, and a route
coupling any [`Recurrence`](@ref) coupling; kernels may differ in length,
and the history covers the longest.
A dense `S × S × L` array costs ``S^2 L`` a step; routes cost one kernel
convolution and one coupling product each, and a sparse route coupling
stays sparse.
The keyword constructor `Recurrence(routes)` folds routes with a cheaper
form, and the positional `Recurrence(routes, I, ())` keeps them as given: one
route is its kernel with its coupling, and routes whose couplings are all
`λ * I` on vector kernels are the one kernel ``\sum_r \lambda_r k^{(r)}``.
The recurrence's rule applies when it covers every route coupling, as for
the coupling of a [`Recurrence`](@ref).

# Examples
```jldoctest
using ComposableRecurrences
P = fill(0.25, 2, 2, 2)
Recurrence(Pairwise(P))(ones(2, 4); history = ones(2, 2))

# output

2×4 Matrix{Float64}:
 1.0  1.0  1.0  1.0
 1.0  1.0  1.0  1.0
```

## `Parallel`

An executor that runs every index of a loop as one thread of a kernel on a
KernelAbstractions backend, such as a GPU's: thread `k` computes

```math
\operatorname{body}(k), \qquad k = 1, \ldots, n.
```

`backend` is a `KernelAbstractions` backend, such as `CUDABackend()`, and
the arrays the loop reads and writes must live on it.
Kernel launches on one device run in order, so a loop reads the writes of
the loop before it; reading the result on the host waits for them.
A loop whose `work` is below `min_work` runs in order on the calling task,
as [`Serial`](@ref) does.
Set `min_work` only for a backend with arrays in host memory, such as the
KernelAbstractions CPU backend: on a GPU that loop would read the device
arrays one entry at a time from the host.
The default `0` launches every loop.
Needs `KernelAbstractions` to be loaded.
Under the default [`Serial`](@ref) executor, or [`Threaded`](@ref),
operator calls on arrays that live on a GPU (with GPUArrays loaded)
run their strata loops with it without being asked.
Every array a call reads must live on the device.
Independent strata run as [one kernel per call](@ref gpu-arrays), and
strata that mix as one kernel per step with the time loop on the host.

A loop body takes device data only, on every backend.

# Examples
```jldoctest; setup = :(using JLArrays, KernelAbstractions)
using ComposableRecurrences, JLArrays, KernelAbstractions
const CR = ComposableRecurrences
y = JLArray(zeros(4))
ex = CR.Parallel(KernelAbstractions.get_backend(y))
CR.each!((k, y) -> (y[k] = k^2; nothing), ex, 4, 4, y)
Array(y)

# output

4-element Vector{Float64}:
  1.0
  4.0
  9.0
 16.0
```

## `PerStratum`

A coefficient given per stratum: adds a leading strata axis to its slot.

A stratum is one of ``S`` parallel series computed together, such as a
place or an age group.
As a [`Recurrence`](@ref) kernel it is `S × L`, one row of lag weights per
stratum, and stratum ``i`` convolves only its own past values:

```math
p_{t,i} = \sum_{l=1}^{L} k_{i,l}\, y_{t-l,i},
```

with ``k_{i,l}`` = `x[i, l]` the weight on lag ``l``, ``y_{t-l,i}`` the
output of stratum ``i`` at absolute time ``t - l`` and ``p_{t,i}`` the
value passed on to the coupling.
A [`Convolution`](@ref) kernel is read the same way from lag 0.
Rows of any lengths, `PerStratum([k1, k2])`, are stacked into one `S × L`
array, with the shorter rows padded with zero weights.
As a modifier parameter it is a length-`S` vector, ``\theta_i`` = `x[i]`.
A coefficient per stratum and per time is `TimeVarying(PerStratum(x))`.

# Examples
```jldoctest
using ComposableRecurrences
G = [0.2 0.8; 0.5 0.5]
Recurrence(PerStratum(G))(ones(2, 4); history = ones(2, 2))

# output

2×4 Matrix{Float64}:
 1.0  1.0  1.0  1.0
 1.0  1.0  1.0  1.0
```

## `PieceInterface`

    
   
 



An Interfaces.jl `Interface` with mandatory components `(:forward, :adjoint, :linear)` and optional components `(:nstate, :stateless, :pullback, :step)`.



An operator, coupling, modifier or depletion form in one of its roles.

The mandatory `forward` component checks that the type runs in its role and
keeps to the role's conventions: `forward` for `Run()`, a modifier's step
on the whole vectors for `Step()` (its pure
[`ComposableRecurrences.step`](@ref) at each stratum or group, or a
whole-step modifier's `forward!`), a depletion form's draw at each entry,
the starting state for `Init()`, a coupling's `forward!` for `Pressure()`
and a modifier's trace for `Trace()`.
Outputs are written into the leading arrays, `forward!` returns `nothing`
and inputs are unchanged.
The mandatory `adjoint` component checks that a `pullback!` method for the
type and role is found by [`ComposableRecurrences.uses_adjoint`](@ref): a
method with a typed `grads` or typed arguments after the role is not, and
needs a `uses_adjoint` method, and one with the wrong number of arguments
fails too.
The mandatory `linear` component checks a type declared linear
([`ComposableRecurrences.islinear`](@ref)): for a coupling's `Pressure()`,
or a whole-step modifier's `Step()`, built as the matrix ``A`` from
`forward!` on the basis vectors, `forward!` on a fixed input ``x`` equals
``A x`` at `rtol = 1e-8`, at the given time and at a later one, and a
modifier's step leaves its state as it was; it passes any other type and
role, and fails a declared modifier that is not a whole-step one.
The optional `nstate` component checks the state length against
[`ComposableRecurrences.nstate`](@ref).
The optional `stateless` component checks that a modifier declared
[`ComposableRecurrences.isstateless`](@ref) leaves its state as it was in
`Step()`, and passes any other modifier and role.
The optional `pullback` component checks the pullback of a modifier's or a
depletion form's `Step()`, or a coupling's `Pressure()`, against the
Jacobian ``J`` of the forward step from `ForwardDiff`: for a fixed
cotangent ``\bar o`` of the outputs it compares the cotangents of the
type's float parameters ``\theta`` and the role's inputs ``u``,

```math
(\bar\theta, \bar u) = J^\top \bar o, \qquad
J = \frac{\partial o}{\partial (\theta, u)},
```

at `rtol = 1e-8`.
It passes any other role and a type the rule does not take.

The optional `step` component checks a modifier or depletion form written
as a pure [`ComposableRecurrences.step`](@ref), at each stratum or group of
its `Step()` arguments: each of its `step`, `init`, `step_pullback` and
`trace` methods takes its arguments after the modifier untyped, as a typed
method is not found, and so does each `forward!` of a whole-step modifier
for `Init()` and `Trace()` after the role; the step's result type is
inferred from its arguments; the step reads its float parameters from `θ`
and not from the type's own fields (its result is unchanged when those
fields change and `θ` is held); and a
[`ComposableRecurrences.step_pullback`](@ref) gives the cotangents of the
local forward-mode derivative at `rtol = 1e-8`, with no cotangent left out
for a parameter the step depends on.
It passes any other type and role.

Test objects are `Arguments(; piece, role, args)`, with `kwargs` for `Run()`
and `pullback = false` for an object the `pullback` component passes
without a check.
The arguments are those of the role on whole vectors: `(v, s, t)` for a
modifier's `Step()`, `(v, s, N)` with a float population `N` for a
depletion form's, `(s, history)` for `Init()`, `(q, p, t)` for `Pressure()`
and `(r, v, s, v′, s′, t)`, with `r` the step's column of
[`ComposableRecurrences.ntrace`](@ref) rows, for `Trace()`.

# Examples

```jldoctest
using ComposableRecurrences, Interfaces, ForwardDiff
CR = ComposableRecurrences
Interfaces.test(CR.PieceInterface, CR.Transform; show = false)

# output

true
```



# Extended help

## Mandatory keys:

* `forward`: forward or forward! runs in its role
* `adjoint`: uses_adjoint finds a pullback! method for the role
* `linear`: a type declared islinear is its matrix at every time

## Optional keys:

* `nstate`: Init and Step keep the state at nstate(m, S) entries
* `stateless`: a type declared isstateless keeps its state in Step
* `pullback`: the step's pullback matches its `ForwardDiff` Jacobian
* `step`: a pure step has untyped methods, infers and matches its step_pullback

## `Pressure`

The role of a coupling: `forward!(C, Pressure(), q, p, t)` writes into `q`
the mixing of the per-stratum kernel convolutions `p` at absolute time `t`,
and returns `nothing`.
A coupling with a [`ComposableRecurrences.couple`](@ref) method has this
`forward!` from it.

For the built-in couplings

```math
q_{t,i} = \sum_{j=1}^{S} K_{t,ij}\, p_{t,j},
```

where ``p_{t,j}`` is stratum ``j``'s kernel convolution of its past values,
``q_{t,i}`` the pressure on stratum ``i`` and ``K_{t,ij}`` the weight of
stratum ``j`` in stratum ``i``, with ``S`` [strata](@ref PerStratum).
`λ * I` gives ``K_{t,ij} = \lambda \delta_{ij}``, a matrix `C` gives
``K_{t,ij}`` = `C[i, j]` at every ``t``, and a [`TimeVarying`](@ref)
coupling gives ``K_{t,ij}`` = `C.x[i, j, t]`.
To add a coupling, define a type and add this method; it may compute any
``q_t`` from ``p_t`` and ``t``.
Add a [`ComposableRecurrences.pullback!`](@ref) method for a
[rule](@ref extending-coupling).

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
q = zeros(2)
CR.forward!([0.9 0.1; 0.2 0.8], CR.Pressure(), q, [1.0, 2.0], 1)
q

# output

2-element Vector{Float64}:
 1.1
 1.8
```

## `Primary`

The indexing of a [`TimeVarying`](@ref) kernel whose column `τ` is the kernel
of the input at absolute time `τ`, which spreads forward through it.

For a [`Convolution`](@ref) with kernel length ``L``,

```math
y_{t,i} = \sum_{l=0}^{L-1} k_{i,l}(t - l)\, x_{t-l,i},
```

where ``y_{t,i}`` is the output of stratum ``i`` at absolute time ``t``,
``x_{t-l,i}`` the input ``l`` steps earlier, and ``k_{i,l}(\tau)`` the weight
on delay ``l`` (`kernel[l + 1]`) in column ``\tau``, the column of the
input's own time.
When every column sums to one, each input's total is kept once all its
delays fall inside the window.
In a [`Recurrence`](@ref) with kernel length ``L`` the input is the
output itself, so each output keeps the kernel of the time it was produced:

```math
p_{t,i} = \sum_{l=1}^{L} k_{i,l}(t - l)\, y_{t-l,i},
```

where ``p_{t,i}`` is stratum ``i``'s kernel convolution at time ``t``,
``y_{t-l,i}`` its output ``l`` steps earlier and ``k_{i,l}(\tau)`` the weight
on lag ``l`` (`kernel[l]`) in column ``\tau``.
Only outputs at times from 1 have a column, so a seed of length ``m`` needs
`start > m`.
Kernel slots only: anywhere else it is an `ArgumentError`.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
P = [0.6 0.2 0.4; 0.4 0.8 0.6]         # one delay pmf per input time
Convolution(TimeVarying(P, CR.Primary()))(ones(3))

# Cohorts from time 3 on transmit less.
K = [0.5 0.5 0.2 0.2 0.2 0.2; 0.5 0.5 0.2 0.2 0.2 0.2]
r = Recurrence(TimeVarying(K, CR.Primary()))
h = [1.0, 1.0]
round.(vcat(h, r(fill(1.5, 6); history = h, start = 3)); digits = 3)

# output

6-element Vector{Float64}:
 1.0
 1.0
 1.5
 1.2
 0.81
 0.603
```

## `Recent`

A modifier parameter read from the recurrence's own recent outputs.

At stratum ``k`` and absolute time ``t``,

```math
u_{t,k} = \sum_{l=1}^{W} w_l\, y_{t-l,k}
\qquad \text{or, with a coupling,} \qquad
u_{t,k} = \sum_{j=1}^{S} K_{kj} \sum_{l=1}^{W} w_l\, y_{t-l,j},
```

where ``y_{t-l,k}`` is the final output of stratum ``k`` at time ``t - l``,
after every modifier, ``w_l`` the weight on lag ``l``, ``W`` the number of
weights and ``K`` the `S × S` coupling, ``K_{kj}`` weighting stratum ``j``
in stratum ``k``.
A coupling of ones reads the total over strata, and a contact matrix the
incidence each stratum sees.
`Recent(n)` with an integer `n` sums the last `n` outputs, ``w_l = 1``.
Outputs before the history are zero.

A `Recent` goes wherever a modifier takes a parameter, alone or inside a
[`Derived`](@ref).
Arithmetic with a `Recent` on either side builds a `Derived`, so
`κ * Recent(7)` and `Derived(exp, -κ * Recent(7))` work.
The [`Recurrence`](@ref) binds it to its outputs once per call and keeps at
least ``W`` past outputs, its [`ComposableRecurrences.depth`](@ref).
Outside a recurrence it has no outputs to read, and
[`ComposableRecurrences.param`](@ref) throws.

The reverse pass sends the cotangent ``\bar u_{t,k}`` of the value read to
the outputs it read, the weights and the coupling,

```math
\bar y_{t-l,j} \mathrel{+}= K_{kj}\, w_l\, \bar u_{t,k}, \qquad
\bar w_l \mathrel{+}= \sum_{j} K_{kj}\, y_{t-l,j}\, \bar u_{t,k}, \qquad
\bar K_{kj} \mathrel{+}= \sum_{l} w_l\, y_{t-l,j}\, \bar u_{t,k},
```

with ``K = I`` without a coupling.
These run inside the recurrence's own reverse pass, so the gradient
follows the feedback through the outputs.

It works only in the modifiers of a [`Recurrence`](@ref), and the
recurrence's rule gives its gradient.

# Arguments
- `w`: the weights, lag 1 first, or an integer `n` for the sum of the last
  `n` outputs.
  The weights are real numbers and keep their element type, so integer,
  `Float32` and traced weights are held as given.

# Keyword Arguments
- `coupling`: `nothing` to read each stratum's own outputs, or an `S × S`
  matrix of real numbers mixing them.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
# Transmission falls as the last week's incidence grows.
β = CR.Derived(exp, -0.05 * CR.Recent(7))
r = Recurrence([0.2, 0.5, 0.3]; modifiers = (CR.Transform(*, β),))
round.(r(fill(2.0, 8); history = ones(3)); digits = 3)

# output

8-element Vector{Float64}:
 1.721
 1.807
 2.196
 2.404
 2.432
 2.505
 2.414
 2.273
```

## `Recurrence`

A recurrence over strata whose kernel starts at lag 1, stepped from a window
of its own past values.

At absolute time ``t``, each stratum's kernel convolution of its last ``L``
values is mixed by the coupling, scaled by the gain (a multiplier on each
step's value, such as a reproduction number) and shifted by the add input,
then passed through the modifiers ``M_1, \dots, M_m`` in tuple order:

```math
\begin{aligned}
p_{t,i} &= \sum_{l=1}^{L} k_{i,l}(t)\, y_{t-l,i}, \\
v^{(0)}_t &= \gamma_t \odot K_t\, p_t + a_t, \\
\big(v^{(n)}_t,\ s^{(n)}_t\big) &= M_n\big(v^{(n-1)}_t,\ s^{(n)}_{t-1},\ t\big),
\quad n = 1, \dots, m, \\
y_t &= v^{(m)}_t,
\end{aligned}
```

for ``t = t_0, \dots, t_1`` (`start`, `stop`), where

  - ``y_{t,i}`` is the output of [stratum](@ref PerStratum) ``i``
    at time ``t``, one of ``S`` strata; for ``t < t_0`` it is the history;
  - ``k_{i,l}(t)`` is the kernel's weight on lag ``l``, `kernel[l]`, the
    same for every ``i`` and ``t`` unless the kernel is
    [`PerStratum`](@ref) or [`TimeVarying`](@ref);
  - ``p_t`` holds each stratum's kernel convolution and ``K_t`` is the
    ``S \times S`` coupling, ``K_{t,ij}`` weighting stratum ``j`` in
    stratum ``i``;
  - ``\gamma_t`` is the gain and ``a_t`` the add input, and ``\odot`` is the
    element-wise product;
  - ``v^{(0)}_t`` is the value entering the modifiers, ``v^{(n)}_t`` the
    value after the ``n``-th and ``s^{(n)}_t`` that modifier's state after
    step ``t``; with no modifiers ``y_t = v^{(0)}_t``.

A [`Pairwise`](@ref) kernel replaces ``K_t p_t`` with
``\sum_{j} \sum_{l} k_{ij,l}(t)\, y_{t-l,j}``; its docstring gives the
rules for its coupling.
A [`TimeVarying`](@ref) kernel reads its columns as its
[`ComposableRecurrences.Primary`](@ref) or
[`ComposableRecurrences.Secondary`](@ref) indexing sets, and only a kernel
takes `Primary()`.

Called as `r(gain = 1; history, state, add, start, stop, record,
include_history)`, it covers the absolute times `start:stop` and returns
`stop - start + 1` outputs for a single series, or `S` rows of them:

  - `gain`: a scalar, a length-`T` vector, `S × T` or a
    [parameter](@ref ComposableRecurrences.param), read at absolute time
    `t`; one when left out.
  - `history`: the outputs before `start`, oldest first, length `h`,
    `S × h`, `PerStratum(x)` for one output per stratum, or `S × B × h`
    for [batches](@ref explanation-batches); zeros stand for any that are
    missing, and a call with no history needs an `add` input or a modifier
    ([History and state](@ref explanation-history-state)).
  - `state`: a [`ComposableRecurrences.State`](@ref) to resume from, in
    place of `history`; [`ComposableRecurrences.advance!`](@ref) runs the
    same steps in the state's own buffer.
  - `add`: `nothing`, or an input of the forms `gain` takes.
  - `start`, `stop`: the first and last times; `start` is `1`, or `state.t`
    when resuming, and `stop` the common length of `gain` and `add`,
    required when neither has one or the kernel covers more times.
  - `record`: [`Resume()`](@ref ComposableRecurrences.Resume),
    [`Pressure()`](@ref ComposableRecurrences.Pressure) or
    [`Trace()`](@ref ComposableRecurrences.Trace), alone or in a tuple, for
    a named tuple of `y` and those parts
    ([What a call returns](@ref explanation-returns)).
  - `include_history`: `true` for the history followed by the run.
  - `at`: the times to return, a vector of absolute times, or for strata one
    vector of times for each stratum, as for a
    [`Convolution`](@ref).
    The run goes to the last of the times and returns the outputs at them
    only; it is not used with `stop`, `record` or `include_history`.

# Arguments
- `kernel`: the kernel, lag 1 first, or a kernel of
  [delays](@ref ComposableRecurrences.delay_masses).
  Without one, `Recurrence(; coupling, modifiers)` carries each stratum's
  previous value forward, as the kernel `[true]` does: the modifiers and
  the add input then set how the values change.

# Keyword Arguments
- `coupling`: how the strata's kernel convolutions mix: `I` (the
  default) or `λ * I`, an `S × S` matrix, a [`TimeVarying`](@ref)
  `S × S × T` array, or a struct with `forward!` on
  [`ComposableRecurrences.Pressure`](@ref).
- `modifiers`: a modifier, or a tuple of modifiers applied in order after
  the core of each step, or a named tuple, as
  `modifiers = (; pool, imports)`, whose names key their traces; a
  [new modifier](@ref extending) is a struct with a
  [`ComposableRecurrences.step`](@ref), or with `forward!` on
  [`ComposableRecurrences.Step`](@ref) for a step on every stratum.
- `lags`: for a kernel of delays only, the number of lags from lag 0.
  A delay's mass on lag 0 is its `same_day` weight.
- `max_delay`: for a kernel of delays, in place of `lags`, the longest delay
  to keep in the delays' own unit, so that `max_delay = 5` is `lags = 6` at a
  `width` of 1.
  A delay with more than `cutoff` of it past `max_delay` is an error.
- `cutoff`: the share of each delay that `max_delay` may leave out;
  `1e-3` by default.
- `width`: for a kernel of delays only, the width of a lag in the delays'
  own unit; `1` by default.
- `same_day`: the kernel's weight ``k_{i,0}(t)`` on lag 0, a
  [parameter](@ref ComposableRecurrences.param); `nothing` for none.
  `kernel` still starts at lag 1 and nothing is rescaled, so the two
  together hold all of a delay's masses.
  ``p_{t,i}`` then gains ``k_{i,0}(t)\, y_{t,i}``, and the step solves for
  its own output ([The same step](@ref explanation-same-step)).
  The modifiers act inside that solve, so what one adds to the value leads
  to more within the step, up to the first that declares
  [`ComposableRecurrences.aftersolve`](@ref); it and those after it act once
  on the solved value.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
g = [0.6, 0.3, 0.1]                   # weights on lags 1, 2, 3
K = [0.9 0.1; 0.2 0.8]
R = fill(1.1, 2, 10)
r = Recurrence(g; coupling = K)
y = r(R; history = ones(2, 3))

# The seed followed by the run, with the seed at times 1 to 3: the seed's
# 3 columns, then the run's 10.
h = ones(2, 3)
whole = r(hcat(h, R); history = h, start = 4, include_history = true)

# Resume from the returned state over the same inputs.
fit = r(R; history = ones(2, 3), stop = 5, record = CR.Resume())
size(whole), y ≈ hcat(fit.y, r(R; state = fit.state))

# output

((2, 13), true)
```

## `Redistribute`

A modifier that moves a share of each [stratum](@ref PerStratum)'s value to
others through a movement matrix whose columns sum to one, so the total is
conserved:

```math
\begin{aligned}
s'_i &= \sum_{j \ne i} M_{t,ij}\, v_j, \\
v'_i &= M_{t,ii}\, v_i + s'_i = \sum_j M_{t,ij}\, v_j,
\end{aligned}
```

where ``v_i`` is the value entering the modifier at time ``t``, ``v'_i``
the value it passes on, ``M_{t,ij}`` the share of origin ``j``'s value
realised in destination ``i`` and ``s'_i`` the arrivals, kept as the state.
`Redistribute(K, ε)` builds ``M`` from a kernel ``K`` and an origin
intensity ``\varepsilon``, a share ``\varepsilon_q K_{pq}`` of origin
``q``'s value moving to ``p \ne q`` and the rest staying:

```math
M = I - \operatorname{diag}(\varepsilon \odot o)
    + K \operatorname{diag}(\varepsilon),
\qquad o_q = \sum_p K_{pq}.
```

The column sums are checked to within the square root of the machine
epsilon.

# Arguments
- `M`: the movement matrix, `M[p, q]` the share of origin `q` realised in
  destination `p`, non-negative.
- `K`: in place of `M`, the `S × S` kernel matrix, `K[p, q]` the weight
  from origin `q` to `p`, non-negative.
- `ε`: with `K`, the origin intensity: one value, a vector over origins, an
  origins × time matrix, `PerStratum` or `TimeVarying(PerStratum)` of
  these, or any other parameter, read at each step.
  The share moved from origin `q` to the others, ``\varepsilon_q`` times
  the sum of column `q` of `K` off the diagonal, is between 0 and 1.
  A vector of one value is used for every origin.

# Keyword Arguments
- `leak`: `false` (the default), or `true` to allow columns summing to less
  than one.
  It is the type parameter `L` of `Redistribute{L}`: pass a literal, or
  call `Redistribute{leak}(M)` for a flag read from a variable.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
movement = CR.Redistribute([0.0 0.3; 0.2 0.0], 0.1)
r = Recurrence([0.5, 0.5]; modifiers = (movement,))
y = r(fill(1.2, 2, 5); history = [1.0 1.0; 0.0 0.0])
round.(y; digits = 3)

# output

2×5 Matrix{Float64}:
 1.176  1.28  1.445  1.604  1.796
 0.024  0.04  0.067  0.095  0.131
```

## `Resume`

The marker that asks a [`Recurrence`](@ref) call for the
[`ComposableRecurrences.State`](@ref) to resume from.

A call with `record = Resume()` that ends at time ``t_1`` returns
`(; y, state)`, with

```math
\mathrm{state} = \big(\, (y_{t_1 - D + 1}, \dots, y_{t_1}),\ \
(s^{(1)}_{t_1}, \dots, s^{(m)}_{t_1}),\ \ t_1 + 1 \,\big),
```

the last outputs, each modifier's state and the next time, as for
[`ComposableRecurrences.State`](@ref).
A call with `state` continues from where it ended, as one call over both
ranges would.
It sits in a `record` tuple beside [`ComposableRecurrences.Pressure`](@ref)
and [`ComposableRecurrences.Trace`](@ref).

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
r = Recurrence([0.5, 0.5])
R = fill(1.1, 6)
first_half = r(R; history = ones(2), stop = 3, record = CR.Resume())
rest = r(R; state = first_half.state)
vcat(first_half.y, rest) ≈ r(R; history = ones(2))

# output

true
```

## `Secondary`

The default indexing of a [`TimeVarying`](@ref) coefficient: column `t` is
read at time `t`.

For a kernel, the weight on lag ``l`` of the output at time ``t`` is

```math
k_l(t),
```

where ``k_l(\tau)`` is the kernel's weight on lag ``l`` in column ``\tau``
and ``t`` is the absolute time of the output, counted from 1.
A time-varying coupling or modifier parameter ``\theta`` is likewise read
as ``\theta(t)``.
This is the only indexing outside a kernel.

# Examples
```jldoctest
using ComposableRecurrences
typeof(TimeVarying([0.8 0.7; 0.2 0.3], ComposableRecurrences.Secondary()))

# output

TimeVarying{ComposableRecurrences.Secondary, Matrix{Float64}}
```

## `Serial`

An executor that runs every index in order on the calling task:

```math
\operatorname{body}(1), \operatorname{body}(2), \ldots, \operatorname{body}(n).
```

# Examples
```jldoctest
using ComposableRecurrences
const CR = ComposableRecurrences
y = zeros(3)
CR.each!((k, y) -> (y[k] = k^2; nothing), CR.Serial(), 3, 3, y)
y

# output

3-element Vector{Float64}:
 1.0
 4.0
 9.0
```

## `Share`

The share flow form: a [`ComposableRecurrences.Flow`](@ref) with this form
moves a share ``p`` of the pool it leaves.

Flow ``f`` out of pool ``i``, with demand ``p_f``, moves

```math
m_f = p_f\, x_i,
```

with ``x_i`` the pool before the step's flows, alongside any
[`ComposableRecurrences.Hazard`](@ref) flows.
Shares out of one pool that sum to more than it holds leave it negative.
`Share()` is a form for flows only, not a depletion form.

# Keyword Arguments
- `bounded`: whether a flow checks, when it is built, that a share given
  as a number or an array lies between 0 and 1; `true` by default.
  `Share(; bounded = false)` takes any share, such as a rate whose prior
  has no upper bound.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
CR.Flow(1 => 0, 0.15; form = CR.Share()).form,
CR.Flow(1 => 0, 1.5; form = CR.Share(; bounded = false)).form

# output

(ComposableRecurrences.Share(), ComposableRecurrences.Share(bounded = false))
```

## `Split`

The split flow form: a [`ComposableRecurrences.Flow`](@ref) with this form
draws one count ``b`` from several pools, in proportion to the pools the
step starts from.

A split flow names its sources as a tuple, `(i_1, …, i_n) => to`, with
``n \ge 2``.
With ``w_j`` the pool ``i_j`` before the step's flows and
``W = \sum_j w_j``, source ``j``'s share is

```math
c_j = b\, \frac{w_j}{W},
```

or, when ``W \le 0``, all of ``b`` for the first source.
A source that holds less than its share when the flow runs passes the
part it cannot cover, ``\max(c_j - y_j, 0)`` with ``y_j`` what it holds,
to the other sources in proportion to their ``w``, or to the first other
source when theirs sum to zero or less.
Each source then loses its share and what it was passed, capped as a
`Truncate()` count is, and `to` gains what they lose.
`Split()` is a form for flows only, not a depletion form.

# Examples
Discharges ``b`` split between unconfirmed and confirmed patients by the
patients present at the start of each day, after half the unconfirmed
patients are confirmed.
On the second day the unconfirmed patients' share is 1.25, but they hold
0.75, so the confirmed patients take the other 0.5:

```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
leave = CR.Flow((:u, :c) => 0, CR.TimeVarying([2.0, 5.0]); form = CR.Split())
d = CR.Depletion(
    CR.Flow(:u => :c, 0.5; form = CR.Share()), leave; pools = (:u, :c)
)
Recurrence(; modifiers = (d,))(; history = [6.0; 2.0;;], stop = 2)

# output

2×2 Matrix{Float64}:
 1.5  0.0
 4.5  1.0
```

## `State`

The state a [`Recurrence`](@ref) call with
`record = ComposableRecurrences.Resume()` returns with its output, passed
back as `state` to resume.

After a call that ended at absolute time ``t_1`` it carries

```math
\big(\, (y_{t_1 - D + 1}, \dots, y_{t_1}),\ \
(s^{(1)}_{t_1}, \dots, s^{(m)}_{t_1}),\ \ t_1 + 1 \,\big),
```

where ``y_t`` is the output at time ``t`` (one entry per stratum),
``D`` the buffer depth and ``s^{(n)}_{t_1}`` the state of the
``n``-th of ``m`` modifiers after the last step.
The buffer depth is the number of kernel weights, or the furthest any
part reads back if that is more.
`history` holds the last ``D`` outputs, `states` each modifier's state and
`t` the time of the next step, ``t_1 + 1``.
`widths` holds each modifier's number of values per group, the strata
[`ComposableRecurrences.select`](@ref) keeps together.
`owned` says whether `history` reads a buffer that
[`ComposableRecurrences.advance!`](@ref) may write in.
A call with `state` continues exactly as one call over both ranges would
([History and state](@ref explanation-history-state)).
[`ComposableRecurrences.advance!`](@ref) steps a state without copying
it, and [`vec(state)`](@ref Base.vec(::ComposableRecurrences.State)) and
`State(like, x; t)` convert it to and from one vector.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
r = Recurrence([0.5, 0.5])
(; state) = r(fill(1.1, 6); history = ones(2), stop = 3, record = CR.Resume())
state.t, round.(r(fill(1.1, 6); state); digits = 3)

# output

(4, [1.317, 1.407, 1.498])
```

    State(like::State, x::AbstractVector; t = like.t)

Return the [`ComposableRecurrences.State`](@ref) at time `t` with the
outputs and modifier states in `x`, in the shape of `like`.

It is the inverse of
[`vec(state)`](@ref Base.vec(::ComposableRecurrences.State)), with the next
step at time `t`.

# Arguments
- `like`: a state of the recurrence with the strata wanted, such as the
  one a call with `stop = start - 1` returns.
- `x`: a vector of `length(like)` values.

# Keyword Arguments
- `t`: the time of the next step; `like.t` by default.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
r = Recurrence([0.5, 0.5])
like = r(; history = zeros(2), stop = 0, record = CR.Resume()).state
state = CR.State(like, [1.0, 3.0]; t = 5)
state.t, r(1.0; state, stop = 5)

# output

(5, [2.0])
```

## `Step`

The role of one step of a whole-step modifier, in
`forward!(m, Step(), v, s, t)` and `pullback!(grads, m, Step(), v, s, t)`.

At absolute time ``t`` the modifier ``M`` maps the values and its state to
new ones,

```math
(v', s') = M(v, s, t), \qquad v, v' \in \mathbb{R}^S,
```

where ``v`` holds one value per [stratum](@ref PerStratum), ``S`` is the
number of strata, ``s`` is the state after the previous step and ``s'`` the
state after this one.
`forward!` overwrites `v` and `s` with ``v'`` and ``s'``.
`pullback!` overwrites the cotangents of ``v'`` and ``s'`` in `grads.v` and
`grads.s` with those of ``v`` and ``s``, and adds those of the modifier's
parameters into `grads.piece`.
A modifier with a [`ComposableRecurrences.step`](@ref) method has no method
for this role.

# Arguments
- `v`: the values, one per stratum.
- `s`: the state, of [`ComposableRecurrences.nstate`](@ref) entries.
- `t`: the absolute time.
- `grads`: `(; piece, v, s)`, for `pullback!`.

Each method takes these arguments untyped and returns `nothing`.
[Steps across strata](@ref extending-roles) shows a modifier written with
this role.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
v, s = [2.0, 3.0], [0.0, 0.0]
CR.forward!(CR.Redistribute([0.9 0.2; 0.1 0.8]), CR.Step(), v, s, 1)
round.(v; digits = 2), round.(s; digits = 2)

# output

([2.4, 2.6], [0.6, 0.2])
```

## `Survival`

The survival of each cohort through each lag of a kernel against a hazard.

Inside a kernel `TimeVarying(s, Primary())`, the weight on lag ``l`` of
cohort ``\tau`` in stratum ``k`` is

```math
s_{k,l}(\tau) = \prod_{j = \max(f, l_0)}^{l} \big(1 - \eta_{k,j}(\tau)\big),
```

where ``\eta_{k,j}(\tau)`` is the hazard at lag ``j``, any argument of a
[`Derived`](@ref) kernel read as there, ``f`` = `from` (0 by default) is the
first lag the hazard acts at and ``l_0`` is the kernel's first lag (0 in
a [`Convolution`](@ref), 1 in a [`Recurrence`](@ref)).
Lags before `from` have survival one.
A hazard below 0 or above 1 makes the survival `NaN` from its lag on.
The share of a cohort that has left by each lag, its cumulative
distribution, is `1 - Survival(hazard)`, and
`kernel_weights(TimeVarying(1 - Survival(hazard), Primary()), n)` returns
it as a table for `n` cohorts.
A hazard that changes with calendar time is `TimeVarying(h)`, read at the
time ``\tau + j`` each lag lands; one that changes with the lag is a vector
of lag weights.

This is the [`Recurrence`](@ref) `Recurrence([1])` with gain ``1 - \eta``
and a history of one, run over each cohort's lags, computed as part of the
kernel: one pass per cohort forward, and one back.

# Arguments
- `hazard`: the hazard, any argument of a `Derived` kernel.

# Keyword Arguments
- `from`: the first lag the hazard acts at, `0` by default.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
# Cohorts confirmed from the step after entry at a hazard `h` per step, and
# still present with probability `S[l + 1]` at lag `l`.
h = [0.1, 0.2, 0.3, 0.4]
S = [1.0, 0.8, 0.5]
confirmed = S * (1 - CR.Survival(TimeVarying(h); from = 1))
CR.kernel_weights(TimeVarying(confirmed, CR.Primary()), 2)

# output

3×2 Matrix{Float64}:
 0.0   0.0
 0.16  0.24
 0.22  0.29
```

## `Threaded`

An executor that runs the indices of a loop in contiguous chunks, one task
per chunk, the first on the calling task.
With `m` chunks, chunk `c` covers

```math
k = \lfloor (c - 1) n / m \rfloor + 1, \ldots, \lfloor c n / m \rfloor,
\qquad c = 1, \ldots, m.
```

There are `m = min(ntasks, n)` chunks, with `ntasks` the number of threads
unless it is set.
`ntasks` fixes the number of chunks whatever the thread count, so a test can
exercise the split paths the same way on any machine.
A loop whose `work` is below `min_work`, or with one chunk, runs in order on
the calling task, as [`Serial`](@ref) does.
The threshold applies to each loop.
`min_work = 0` forces every loop of more than one index to split and is meant
for tests of the threaded paths.
The loops of strata that mix then split every step and start tasks every
step, so at small sizes it runs much slower than [`Serial`](@ref).
`work` counts multiply-adds.
Operators split three kinds of loop, and count the work of each kind so
that one `min_work` sets where each of them breaks even:

- strata that mix through a coupling, a pairwise kernel or a modifier with
  a vector step: one loop per step, counted in full;
- independent strata, each over the whole series: one loop per call,
  counted as an eighth, so it splits from eight times `min_work`;
- a convolution with a fixed kernel, over its times: one loop per call,
  counted as an eighth too.
  Its lag contributions, and a convolution with a time-varying kernel, run
  over the strata and count as a sixteenth.

In the loops split once per call, a multiply-add counts once per 64-bit
word of the element type, so a dual number with 8 partials counts 9.
An element type that is not a bits type, such as `BigFloat`, counts as one
word, as do the floats of an AD backend that carries
its tangents or shadows beside the arrays rather than in them.
Loops split every step count each multiply-add once whatever the type.

The default `min_work` of 500 000 comes from timings of whole losses.
Strata that mix split only with a pairwise kernel over a few hundred strata
or a coupling over tens of thousands.
Results are identical to [`Serial`](@ref) because each index writes only
its own slots.
A reverse pass sums per chunk the cotangents of parameters that chunks of
strata share, such as a scalar modifier parameter, so those agree with
[`Serial`](@ref) up to rounding.
Errors inside a split loop arrive wrapped in a `CompositeException`: an
error in a chunk on a new task as a `TaskFailedException`, and one in the
chunk the calling task runs as an exception that shows it with its
backtrace.
On arrays that live on a GPU, `Threaded` runs a call as [`Parallel`](@ref)
on the arrays' own backend, as [`Serial`](@ref) does: host threads cannot
index them.

# Examples
```jldoctest
using ComposableRecurrences
const CR = ComposableRecurrences
y = zeros(4)
ex = CR.Threaded(; min_work = 0, ntasks = 2)
CR.each!((k, y) -> (y[k] = k^2; nothing), ex, 4, 4, y)
y

# output

4-element Vector{Float64}:
  1.0
  4.0
  9.0
 16.0
```

## `TimeVarying`

A coefficient that changes over time: adds a trailing time axis to its slot.

Column ``\tau`` of the array holds the coefficient ``c(\tau)`` for absolute
time ``\tau``, counted from 1, so a resumed call carries on through the same
array.
With the default indexing the step at time ``t`` reads ``c(t)``; a
`Primary()` kernel's weight on lag ``l`` is read from column ``t - l``:

```math
\text{Secondary: } k_l(t), \qquad \text{Primary: } k_l(t - l).
```
A kernel is `L × T`, or `TimeVarying(PerStratum(G))` with `G` `S × L × T`:
`TimeVarying` is always the outer wrapper.
It may also be a vector of `T` columns of any lengths, `ks[τ]` being
column ``\tau``, with zero weight past each column's end, so a `Primary()`
pmf truncated at the horizon visits only its entries.
Like an array, the columns are held as given, not copied: host columns of
one concrete type, vectors or views, are read where they are, so changing
one after building the kernel changes the kernel.
Columns of mixed types and columns on a device
are stacked into one vector instead, as is a kernel that `adapt` moves to a
device.
A [`Recurrence`](@ref) coupling is `S × S × T`.
A modifier parameter is length `T`, or `TimeVarying(PerStratum(B))` with
`B` `S × T`.

A coefficient that changes at a few times is given by its change points,
`[t_1 => c_1, t_2 => c_2, ..., t_J => c_J]` with
``1 = t_1 < t_2 < \dots < t_J``:

```math
c(\tau) = c_j, \qquad t_j \le \tau < t_{j+1}, \quad t_{J+1} = \infty,
```

so the last value holds at every later time and the coefficient covers any
`stop`.
Each value has the form of one column: a number for a parameter, a vector
of lag weights for a kernel (shorter ones padded with zero weights), an
`S × S` matrix for a coupling, or a [`PerStratum`](@ref) of these.
Only the ``J`` values are stored: they are copied when stacked into one
array, so changing a value after building the coefficient does not change
it.
[`Pairwise`](@ref) values are not taken; a pairwise kernel is the dense
`TimeVarying(Pairwise(A))`.
Values and gradients equal those of the dense array that repeats each
value over its segment.
Inside a differentiated function, build the pairs as
`Pair.(starts, values)` or a comma-separated literal, not by `vcat`,
whose derivatives one backend loses.

The indexing sets which time a kernel's column belongs to, and is held as
a type parameter so nothing branches on it:

  - [`ComposableRecurrences.Secondary`](@ref) (the default): column `t`
    weights the inputs reaching output `t`. This is the only meaning
    outside a kernel.
  - [`ComposableRecurrences.Primary`](@ref): column `c` is the kernel of
    the input at time `c`, which spreads forward through it.
    In a [`Recurrence`](@ref) the input is the output at time `c`, so each
    output keeps the kernel of the time it was produced.

The two agree for a fixed kernel.

# Arguments
- `x`: the coefficients, time on the last axis, a [`PerStratum`](@ref)
  of them, a vector of kernel columns, or a vector of `start => value`
  change points.
- `indexing`: `Secondary()` (default) or `Primary()`.

# Examples
```jldoctest
using ComposableRecurrences
G = [0.8 0.7; 0.2 0.3]  # lags 1 and 2 over two steps
Recurrence(TimeVarying(G))(1.0; history = [1.0, 1.0], stop = 2)

# output

2-element Vector{Float64}:
 1.0
 1.0
```

## `ToQueue`

    ToQueue()

The `overflow` of a draw in a [`ComposableRecurrences.Depletion`](@ref)
that holds what the draw leaves in a queue, which joins the draw's value at
the next step.

For a draw that fills a pool with room ``f_t`` from the value ``d_t``,

```math
y_t = \min(d_t + Q_{t-1}, f_t), \qquad Q_t = d_t + Q_{t-1} - y_t,
```

where ``Q_t`` is the queue, which the state holds after the pools.
One draw at most has a queue.

See also [`ComposableRecurrences.ToStratum`](@ref).

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
beds = CR.Depletion(
    2.0, CR.Flow(:O => 0, 0.5; form = CR.Share()),
    CR.Truncate(; into = :O, overflow = CR.ToQueue()); pools = (:O,)
)
r = Recurrence(Float64[]; modifiers = (beds,))
r(; history = zeros(1, 0), add = [3.0 1.0 0.5])

# output

1×3 Matrix{Float64}:
 2.0  1.0  1.0
```

## `ToStratum`

    ToStratum()

The `overflow` of a draw in a [`ComposableRecurrences.Depletion`](@ref)
that sends what the draw leaves to a second stratum of its group, which the
step returns beside the first.

For a draw that fills a pool with room ``f_t`` from the value ``d_t``,

```math
y_{1,t} = \min(d_t, f_t), \qquad y_{2,t} = d_t - y_{1,t},
```

where ``y_{1,t}`` is the value of the first stratum and ``y_{2,t}`` that of
the second.

See also [`ComposableRecurrences.ToQueue`](@ref).

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
beds = CR.Depletion(
    2.0, CR.Flow(:O => 0, 0.5; form = CR.Share()),
    CR.Truncate(; into = :O, overflow = CR.ToStratum()); pools = (:O,)
)
r = Recurrence(Float64[]; modifiers = (beds,))
r(; history = zeros(2, 0), add = [3.0 1.0 0.5; 0.0 0.0 0.0])

# output

2×3 Matrix{Float64}:
 2.0  1.0  0.5
 1.0  0.0  0.0
```

## `Trace`

The role of a modifier's trace: the series a call with `record = Trace()`
records for it at each step.

At absolute time ``t`` the modifier maps its values and state
``(v_t, s_{t-1})`` to ``(v'_t, s_t)``, and its trace is

```math
r_t = R_M\big(v_t,\ s_{t-1},\ v'_t,\ s_t\big), \qquad
r_t \in \mathbb{R}^{n_r},
```

where ``R_M`` is the modifier's map and ``n_r`` its
[`ComposableRecurrences.ntrace`](@ref).
A modifier with a [`ComposableRecurrences.step`](@ref) method defines
``R_M`` with [`ComposableRecurrences.trace`](@ref).
A whole-step modifier defines it with
`forward!(m, Trace(), r, v, s, v′, s′, t)`, which writes ``r_t`` into `r`,
and reverses it with `pullback!(grads, m, Trace(), v, s, t)`; without a
method it records its state, ``r_t = s_t``.
A modifier declared [`ComposableRecurrences.isstateless`](@ref) records
nothing.
A [`ComposableRecurrences.Depletion`](@ref) with a draw records, each over
the strata or groups, its pools after the step, the value it passes on
``y_t`` and the overflow ``d_t + Q_{t-1} - y_t``, where ``d_t`` is the
demand and ``Q_{t-1}`` the queue (zero without one); without a draw it
records the amount each flow moves, one row per flow and group.
[`ComposableRecurrences.Redistribute`](@ref) records its arrivals, its
state.

# Arguments
- `r`: the step's column of the trace, of `ntrace(m, S)` entries.
- `v`, `s`: the values and state before the step.
- `v′`, `s′`: the values and state after it.
- `t`: the absolute time.
- `grads`: `(; piece, trace, v, s, v′, s′)`, for `pullback!`, which reads
  the cotangent of `r` in `trace` and adds into the others.

[Traces](@ref extending-trace) shows a modifier with a trace of its own.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
r = Recurrence([0.5, 0.5]; modifiers = (CR.Depletion(100.0),))
run = r(1.2; history = ones(2), stop = 2, record = CR.Trace())
round.(only(run.trace); digits = 3)

# output

3×2 Matrix{Float64}:
 98.807  97.516
  1.193   1.291
  0.007   0.024
```

## `Transform`

A modifier that maps each [stratum](@ref PerStratum)'s value through a
function `f`:

```math
v'_i = f(v_i, \theta_{t,i}),
```

where ``v_i`` is stratum ``i``'s value when the modifier is reached,
``v'_i`` its value after and ``\theta_{t,i}`` the
[parameter](@ref ComposableRecurrences.param) `θ` read at stratum ``i`` and
time ``t``.
A tuple or NamedTuple of parameters is read entry by entry, and without `θ`
the map is ``f(v_i)``.
`Transform(+, b)` adds, `Transform(*, γ)` scales and
`Transform(clamp, lo, hi)` bounds; [Order](@ref explanation-modifier-order)
says where each goes.
The next steps read ``v'_i``, so a map of the output alone, such as `exp` of a
random walk on the log scale, is a broadcast over what the call returns.
The reverse pass takes the map's
[closed-form derivative](@ref extending-map-derivatives) when it has one,
else a local forward-mode derivative of `f`.
Values captured by `f` are not in ``\theta``, so the AD backend
differentiates the [`Recurrence`](@ref) holding such a map.

# Arguments
- `f`: the map, called as `f(v)` or `f(v, θ)`.
- `θ`: the parameters, or `nothing`.
- `lo`, `hi`: with `clamp`, the lower and upper bounds, each a parameter.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
# Iterate a probability generating function, q_t = G(q_{t-1}) from q_0 = 0:
# q_t is the probability that a negative binomial branching process has
# died out by generation t.
G(s, θ) = (θ.p / (1 - (1 - θ.p) * s))^θ.r
q = CR.Transform(G, (; r = 0.5, p = 0.4))
y = Recurrence([1.0]; modifiers = (q,))(; history = [0.0], stop = 6)
round.(y; digits = 3)

# output

6-element Vector{Float64}:
 0.632
 0.803
 0.879
 0.92
 0.945
 0.961
```

## `Truncate`

The truncated depletion form: the value is drawn in full while the pool
holds it, and the pool is drawn down to zero otherwise.

For one stratum at one step, with ``c = \max(s, 0)``,

```math
v' = \min(v, c), \qquad s' = s - v',
```

where ``v`` is the value asked for, ``s`` the pool before the step, ``v'``
the value drawn and ``s'`` the pool after the step.
The population is not read.
The minimum has a kink at ``v = c`` and the floor one at ``s = 0``; the
derivative takes the active branch, and the value asked for on a tie.
A NaN pool gives a NaN draw.

`Truncate(κ)` replaces the minimum by a smooth one of softness ``\kappa``:

```math
v' = \Big(v^{-1/\kappa} + c^{-1/\kappa}\Big)^{-\kappa},
```

with ``v \ge 0`` and ``v' = 0`` when ``v`` or ``c`` is zero.
Then ``0 \le v' \le \min(v, c)``, with ``v' = 2^{-\kappa} v`` at
``v = c``, and ``v'`` tends to the minimum as ``\kappa \to 0`` or as ``v``
and ``c`` part.
A non-positive value is drawn as it is, and the floor at ``s = 0`` keeps
its kink.
``\kappa = 0`` is the exact minimum; `Truncate()` is that form with no
softness to differentiate.

# Arguments
- `κ`: the softness, with ``0 \le \kappa < 1``; omitted for the exact
  minimum.

# Keyword Arguments
- `weights`, `into`, `overflow`: make the form a draw in a
  [`ComposableRecurrences.Depletion`](@ref), whose keyword arguments
  define them.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
CR.step(CR.Truncate(), (; N = 100.0), 2.0, 1.5)

# output

(1.5, 0.0)
```

## `add_cotangent!`

Add `v` to the mirror `x̄` at index `idx`,

```math
\bar x_{\mathrm{idx}} \leftarrow \bar x_{\mathrm{idx}} + v,
```

so the cotangents from every use of a parameter sum.
This is `x̄[idx...] += v` for an array, `x̄[] += v` for a `Ref` (the index
is ignored), the same into the array of a wrapper's `(; x)` mirror, and
nothing for `nothing` or the empty mirror `(;)` of an object with no fields.

# Arguments
- `x̄`: the mirror: an array, a `Ref`, `(; x)`, `(;)` or `nothing`.
- `v`: the cotangent to add.
- `idx`: the index into an array mirror.

# Examples
```jldoctest
using ComposableRecurrences
x̄ = zeros(2)
ComposableRecurrences.add_cotangent!(x̄, 1.5, 2)
x̄

# output

2-element Vector{Float64}:
 0.0
 1.5
```

## `add_param!`

Add the cotangent `v` of the parameter `x`, read at stratum `k` and absolute
time `t`, into its mirror `x̄`.

For a scalar loss ``\ell`` and the value ``u_{t,k}`` read by
[`ComposableRecurrences.param`](@ref),

```math
\bar x \mathrel{+}= v\, \frac{\partial u_{t,k}}{\partial x},
\qquad v = \frac{\partial \ell}{\partial u_{t,k}},
```

so `v` lands in the entry `param` read, or, for a [`Derived`](@ref)
parameter, in each of its arguments by the chain rule.
A modifier's [`ComposableRecurrences.pullback!`](@ref) writes every
parameter's cotangent through `add_param!`, with `x̄` from
[`ComposableRecurrences.cotangent`](@ref), so it accepts every parameter
form.
A `nothing` mirror takes nothing for `x` itself, but a [`Recent`](@ref)
parameter still sends its cotangent to the outputs it read, so a pullback
calls `add_param!` for every parameter whatever its mirror.

# Arguments
- `x̄`: the mirror of `x`.
- `x`: the parameter.
- `v`: the cotangent of the value read.
- `k`: the stratum.
- `t`: the absolute time.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
x̄ = (; x = zeros(3))
CR.add_param!(x̄, TimeVarying([1.0, 2.0, 3.0]), 0.5, 1, 2)
x̄.x

# output

3-element Vector{Float64}:
 0.0
 0.5
 0.0
```

## `advance!`

Run `r` from `state` to `stop` in the buffer `state` holds and return

```math
y = (y_{t_0}, \dots, y_{t_1}), \qquad \mathrm{state}' = \mathrm{state}_{t_1},
```

the values of `r(gain; state, add, stop, record = Resume())` with ``t_0``
= `state.t` and ``t_1`` = `stop`; the `state` passed is used up.
A call that resumes from it again returns wrong values, not an error, so
keep a copy, `State(state, vec(state))`, to resume from it twice.

# Arguments
- `r`: the [`Recurrence`](@ref).
- `state`: the [`ComposableRecurrences.State`](@ref) to advance.
- `gain`: as in a call of `r`, read at absolute time.

# Keyword Arguments
- `add`: as in a call of `r`, read at absolute time.
- `stop`: the last time to run; `state.t` by default, which is one step.
- `record`: [`ComposableRecurrences.Pressure`](@ref),
  [`ComposableRecurrences.Trace`](@ref) or both, returned beside `y` and
  `state` as a call of `r` returns them.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
r = Recurrence([0.5, 0.5])
R = fill(1.1, 6)
(; state) = r(R; history = ones(2), stop = 3, record = CR.Resume())
rest = CR.advance!(r, state, R; stop = 6)
rest.y ≈ r(R; history = ones(2))[4:6]

# output

true
```

## `aftersolve`

Return whether modifier `m` acts on the solved value of a step with
`same_day`.

Such a step solves for its own output ``x``, with the modifiers before `m`,
``M``, inside the solve.
`m` and every modifier after it, ``M'``, then act once on the value it finds,

```math
x_t = M\big(\gamma_t \odot K_t (p_t + w_0 \odot x_t) + a_t\big), \qquad
y_t = M'(x_t),
```

and later steps read ``y_t``.
The default is `false`, where a modifier acts inside the solve.
Noise around a day's expected cases declares it for its type, so that the
noise is not spread wider by the cases it leads to on the same day.
Without `same_day` it changes nothing.

# Arguments
- `m`: the modifier.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
struct Noise{E}
    e::E
end
CR.isstateless(::Noise) = true
CR.step(::Noise, θ, v, s) = (v + θ.e, nothing)
CR.aftersolve(::Noise) = true
r = Recurrence([0.5]; same_day = 0.5, modifiers = (Noise(0.1),))
r(1.0; history = [1.0], stop = 1)     # 0.5 / (1 - 0.5) + 0.1

# output

1-element Vector{Float64}:
 1.1
```

## `blocks`

Return the group shape of modifier `m`: `(nv, ns)`, its values and state
entries per group, or `nothing` when its step reads the whole vectors.

A modifier with `(nv, ns)` holds ``n_v`` pools of ``G`` groups each in its
values and ``n_s`` in its state, pool by pool: with ``S = n_v G`` strata,
value ``(i - 1) G + g`` is pool ``i`` of group ``g`` and state entry
``(j - 1) G + g`` is state pool ``j`` of group ``g``.
Its step factorises over groups: at absolute time ``t``, group ``g``'s new
values and state depend only on its own,

```math
\big(v'_{1:n_v,\,g},\ s'_{1:n_s,\,g}\big) =
M_g\big(v_{1:n_v,\,g},\ s_{1:n_s,\,g},\ t\big),
\qquad g = 1, \dots, G .
```

`(1, 1)` is a pointwise modifier ([`ComposableRecurrences.ispointwise`](@ref)),
whose groups are the strata, and the default for a modifier with a
[`ComposableRecurrences.step`](@ref) method, which gets each stratum's value
and state as scalars.
Any other shape is blockwise: the modifier's `step` gets the tuple of group
`g`'s ``n_v`` values and the tuple of its ``n_s`` state entries, and returns
the new tuples.
The group step reads parameters at group `g`, so a [`PerStratum`](@ref)
parameter has ``G`` entries.
`blocks` should follow from the type of `m`, not from the value of a field,
so the loops are compiled for its shape; a shape read from a field is known
only at run time.
[`ComposableRecurrences.ispointwise`](@ref) and
[`ComposableRecurrences.nstate`](@ref) follow from it.
The default is `(1, 1)` for a modifier with a `step` method and `nothing`
for any other.
Groups of different sizes, such as the patches of
[`ComposableRecurrences.Allocate`](@ref), are a value of the modifier, so
its `blocks` is `nothing`.

# Arguments
- `m`: the modifier.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
weights = (S = 1, V = 0.3)
leaky = CR.Depletion(100.0, CR.Hazard(; weights); pools = (:S, :V))
CR.blocks(leaky), CR.blocks(CR.Transform(clamp, 0.0, 1.0)), CR.blocks(nothing)

# output

((1, 2), (1, 1), nothing)
```

## `contributions`

Return the terms of a [`Convolution`](@ref) before its sum over lags,

```math
c_{t,i,l} = \gamma_{t,i}\, k_{i,l}(t)\, x_{t-l,i},
\qquad l = 0, \dots, L - 1, \quad t = t_0, \dots, t_1,
```

in the notation of [`Convolution`](@ref), so that
``\sum_l c_{t,i,l} + a_{t,i} = y_{t,i}``.
The output is `L × T` for a single series and `S × L × T` for `S` strata,
lag 0 first, with a column per output time ``t``.

With `indexing = Primary()` a column holds the terms of one input time
``s``,

```math
d_{s,i,l} = c_{s+l,i,l},
\qquad s = t_0, \dots, \min(t_1, n),
```

with ``n`` the length of `x`, and a term whose output time ``s + l`` is
after `stop` is zero.
`stop = n + L - 1` gives every term of the inputs from `start`.

A kernel computed from coefficients needs them only up to `stop`, which
is the length of `x` when left out; terms that land later are zero.

# Arguments
- `c`: the convolution, or its [`ComposableRecurrences.NoAdjoint`](@ref).
- `x`: the inputs, as in a call of `c`.

# Keyword Arguments
- `gain`, `history`, `start`, `stop`: as in a call of `c`.
- `indexing`: the time a column belongs to,
  [`ComposableRecurrences.Secondary()`](@ref ComposableRecurrences.Secondary)
  (the default) for the output's or
  [`ComposableRecurrences.Primary()`](@ref ComposableRecurrences.Primary)
  for the input's.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
c = Convolution([0.5, 0.3, 0.2])
x = [1.0, 2.0, 4.0, 8.0]
by_output = CR.contributions(c, x)
by_input = CR.contributions(c, x; indexing = CR.Primary())
vec(sum(by_output; dims = 1)) ≈ c(x), by_output[:, 4], by_input[:, 4]

# output

(true, [4.0, 1.2, 0.4], [4.0, 0.0, 0.0])
```

Return the entries of a table held by input time,

```math
d_{s,i,l} = K_{i,l,s} \, [s + l \le \text{stop}],
\qquad s = t_0, \dots, \min(t_1, n).
```

It keeps the terms reported by `stop`, so an observed table is cut as
`contributions(c, x; indexing = Primary(), stop)` cuts the expected one.
It is that call for `c = Convolution(TimeVarying(K, Primary()))` and `x`
all ones, and is differentiable in `K`.

# Arguments
- `K`: the table, `L × n` or `S × L × n` for `S` strata, lag 0 first.

# Keyword Arguments
- `start`: the first input time kept, `1` by default.
- `stop`: the last time a term may be reported, `n` by default.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
K = [1.0 2.0 3.0 4.0; 5.0 6.0 7.0 8.0]
CR.contributions(K; stop = 3)

# output

2×3 Matrix{Float64}:
 1.0  2.0  3.0
 5.0  6.0  0.0
```

## `convert_floats`

Convert every float `x` holds to the float type `T`: float arrays, which
stay on their device, and single floats, such as a population or a scale.
Each float ``v`` becomes the nearest value of type `T`,

```math
v \mapsto \operatorname{round}_T(v).
```

Integers, `Bool`s, numbers that are not floats (such as dual numbers),
functions and the structure of `x` are kept.

An operator's output takes its float type from every array and number it
is given, so a `Float64` parameter promotes a run on `Float32` arrays to
`Float64`.
Converting the whole model keeps the run in `T`, which a GPU needs: most
run `Float32` much faster, and some have no `Float64` at all.
Compose it with a device move, for example
`adapt(CuArray, convert_floats(Float32, r))`.

It needs Functors.jl, whose `fmap` walks the model: run `using Functors`
first.

# Arguments
- `T`: the float type, such as `Float32`.
- `x`: an operator, a modifier, a coefficient or an array.

# Examples
```jldoctest
using ComposableRecurrences, Functors
using ComposableRecurrences: Depletion, convert_floats
r = Recurrence([0.5, 0.3]; modifiers = (Depletion(60.0),))
y = convert_floats(Float32, r)(Float32.(fill(1.2, 4)); history = Float32[1, 1])
eltype(y)

# output

Float32
```

## `cotangent`

Return the cotangent of field `name` in the mirror `x̄` of a struct, or
`nothing` when `x̄` is `nothing` or has no such field.

For a struct with fields ``\theta_1, \dots, \theta_n`` and a scalar loss
``\ell``, the mirror holds

```math
\bar\theta_j = \frac{\partial \ell}{\partial \theta_j},
\qquad j = 1, \dots, n,
```

and this returns ``\bar\theta_j`` for the field named `name`.

A mirror holds a struct's cotangents for a
[`ComposableRecurrences.pullback!`](@ref), one
[entry](@ref extending-mirror) per field: a `Ref` for a float scalar, an
array of the same shape for a float array or range, and `nothing` for an
integer, integer range or function.

# Arguments
- `x̄`: the mirror, a NamedTuple of field mirrors or `nothing`.
- `name`: the field.

# Examples
```jldoctest
using ComposableRecurrences
ComposableRecurrences.cotangent((; K = zeros(2)), :K)

# output

2-element Vector{Float64}:
 0.0
 0.0
```

## `couple`

Return the pressure ``q`` on every stratum from the kernel-weighted past
``p`` of every stratum, for coupling `C` at time `t`.

A type with a `couple` method is a coupling:

```math
q = f_C(\theta_t, p),
```

where ``\theta_t`` holds the coupling's parameters read at time ``t``.
`couple` is a pure function: it returns `q`, a vector or tuple as long as
`p`, and changes neither `p` nor `C`.
The call writes `q` into its buffer, and the gradient rule reverses `couple`
by dual numbers, so the type needs neither
[`ComposableRecurrences.forward!`](@ref) nor
[`ComposableRecurrences.pullback!`](@ref).
A [`ComposableRecurrences.couple_pullback`](@ref) method replaces the dual
pass where it is measured to be faster.

`θ` is a named tuple of the coupling's fields.
Each parameter is read at time `t`: a number stays a number, a
[`TimeVarying`](@ref) of numbers gives its value at `t`, and a
[`PerStratum`](@ref) parameter gives the vector of its values over the
strata, at `t` when it is time-varying too.
Any other field reaches `couple` as it is.
Read the parameters from `θ`, not from `C`: the derivative is taken in `θ`.
A coupling that is linear in `p` and does not change with `t` can declare
[`ComposableRecurrences.islinear`](@ref), and a call then runs the matrix
built from `couple` on the basis vectors.

# Arguments
- `C`: the coupling.
- `θ`: its parameters read at time `t`.
- `p`: the kernel-weighted past of every stratum.
- `t`: the time of the step.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
struct ToFirst{A}
    share::A
end
CR.couple(::ToFirst, θ, p, t) =
    (1 - θ.share) .* p .+ θ.share * sum(p) .* (eachindex(p) .== 1)
r = Recurrence([0.5, 0.5]; coupling = ToFirst(0.2))
round.(r(1.0; history = ones(2, 2), stop = 3); digits = 3)

# output

2×3 Matrix{Float64}:
 1.2  1.28  1.392
 0.8  0.72  0.608
```

## `couple_pullback`

Return the cotangents `(p̄, θ̄)` of the input `p` and the parameters `θ` of
[`ComposableRecurrences.couple`](@ref) from the cotangent `q̄` of its output.

For a scalar loss ``\ell`` and ``q = f_C(\theta_t, p)``,

```math
\bar p = \Big(\frac{\partial q}{\partial p}\Big)^{\top} \bar q,
\qquad
\bar\theta = \Big(\frac{\partial q}{\partial \theta_t}\Big)^{\top} \bar q .
```

It is optional: without it the rule takes these from dual numbers, in
passes over `p` and the parameters, so its cost grows with the number of
strata.
Write one where it is measurably faster, and check it with the `pullback`
component of [`ComposableRecurrences.PieceInterface`](@ref).
`p̄` is shaped as `p`.
`θ̄` is a named tuple of the parameters' cotangents, named as in `θ`: a
number for a number and a vector for a parameter over strata.
A parameter it leaves out has no cotangent.

# Arguments
- `C`: the coupling.
- `θ`, `p`, `t`: the arguments `couple` was given.
- `q̄`: the cotangent of the pressure.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
struct Scaled{A}
    a::A
end
CR.couple(::Scaled, θ, p, t) = θ.a .* p
function CR.couple_pullback(::Scaled, θ, p, t, q̄)
    return θ.a .* q̄, (; a = sum(q̄ .* p))
end
CR.couple_pullback(Scaled(2.0), (; a = 2.0), [1.0, 3.0], 1, [1.0, 1.0])

# output

([2.0, 2.0], (a = 4.0,))
```

## `delay_lags`

    delay_lags(d; max_delay = nothing, cutoff = 1.0e-3, width = 1)

Return the number of lags, from lag 0, that a delay `d` runs for: the `lags`
of a [`Recurrence`](@ref), a [`Convolution`](@ref) or
[`ComposableRecurrences.delay_masses`](@ref).

A delay runs to `max_delay` when it is given, rounded up to a whole lag.
Without it, a delay with a finite upper bound ``u``, such as a truncated one,
runs to that, and any other delay to its ``1 - c`` quantile,

```math
L = 1 + \begin{cases}
\lceil m / \Delta \rceil & \text{with a longest delay } m, \\
\lceil u / \Delta \rceil & \text{with a finite bound,} \\
\min \{ n : F(n \Delta) \ge (1 - c)\, F(\infty) \} & \text{otherwise},
\end{cases}
```

with ``F`` the distribution function of the delay, ``m`` = `max_delay`,
``c`` = `cutoff` and ``\Delta`` = `width`.
A delay that may never happen has ``F(\infty) < 1``, so its quantile is that
of the delay when it happens.
A `max_delay` that leaves out more than `cutoff` of the delay is an error.
With `max_delay` the length does not depend on the delay's parameters, so give
it where the parameters are estimated and a compiled gradient is reused.
A compiled gradient that is reused keeps the number of lags it was recorded
with, and is an error where those leave out more than `cutoff` of the delay.

The masses on those lags sum to the mass of the delay less at most `cutoff` of
it, and an operator built on them is `Convolution(d; lags = delay_lags(d))`.
A [`Convolution`](@ref) or a [`Recurrence`](@ref) takes `max_delay` and
`cutoff` itself.

The number of lags is read from the values of the delay's parameters and
carries no derivative.
Where the parameters carry the numbers of an AD backend, an
[extension](@ref extension-epiaware-ad-tools) reads their values.

# Arguments
- `d`: the delay, with `cdf` and `maximum` methods from Distributions.
  A vector of masses has its own length, and a tuple of delays is a chain,
  which runs for the sum of its delays' longest lags.

# Keyword Arguments
- `max_delay`: the longest delay to keep, finite and in the delay's own unit;
  by default the delay's own length.
- `cutoff`: the share of the delay that may be left out, in ``(0, 1)``.
- `width`: the width of a lag in the delay's own unit.

# Examples
```jldoctest
using ComposableRecurrences, Distributions
using ComposableRecurrences: delay_lags
d = Gamma(2.0, 2.5)
delay_lags(d), delay_lags(d; max_delay = 30), delay_lags(d; cutoff = 0.05),
delay_lags(d; width = 7), delay_lags(truncated(d; upper = 14))

# output

(25, 31, 13, 5, 15)
```

## `delay_masses`

    delay_masses(k, lags; width = 1)

Return the masses of a delay `k` on lags `0` to `lags - 1`, lag 0 first, as a
vector of length `lags`:

```math
\big(p_0, p_1, \dots, p_{L-1}\big), \qquad
p_l = P\big(l \Delta \le D < (l + 1) \Delta\big),
```

where ``D`` is the delay in its own unit, ``\Delta`` = `width` is the width
of a lag in that unit and ``L`` = `lags`.
With the default `width = 1` a lag is one unit of the delay.
A delay on continuous time is censored with both windows one lag wide:
its primary event is uniform over one lag and ``D`` runs from the start of
that lag, so four masses with `width = 0.25` do not sum to the mass with
`width = 1`.
A [`Convolution`](@ref) kernel is this vector.
A [`Recurrence`](@ref) kernel starts at lag 1, so it is the vector without
``p_0``, and its sum ``\sum_{l=1}^{L-1} p_l`` scales the gain.
`lags` has no default: a kernel of delays without `lags` is an error, and
so is `lags` on a kernel with no delays.
Both operators pass `width` on, and `width` without `lags` is an error.
A width other than 1 suits a model whose [time unit](@ref time-units)
differs from the delay's unit, such as `width = 7` for weekly steps and
delays in days.

The method for a vector returns it as it is, whatever `lags` and `width`.
A package that owns a delay type adds a method for that type:

  - it returns an `AbstractVector` of length `lags`, lag 0 first;
  - it takes `width` as a keyword, defaulting to 1, and gives lag `l` the
    mass on ``[l \Delta, (l + 1) \Delta)``; the operators always pass it,
    so a method that serves `width = 1` only still takes the keyword;
  - it builds the masses from the delay's parameters with differentiable
    operations, so that gradients reach those parameters through the
    kernel;
  - it does not normalise the masses or fold the mass past `lags - 1` into
    the last lag, since where a delay is cut is the caller's choice.

A type with a method is a delay, whatever its supertype, so
`Recurrence(kernel; lags)` and `Convolution(kernel; lags)` take it.
An array of delays is read by its element type, so that type, or a
supertype of it, needs the method.

A delay on continuous time has masses only once a censoring choice turns it
into one on whole steps, so a method for it belongs with that choice.
A [package extension](@ref explanation-delays) adds one that double interval
censors the delay.
A censored delay's extension reads its CDF once for each lag and takes the
masses as the differences, an approach from primarycensored and Jessica Cox's
WrenOpt (JuliaBayes/Wren.jl).

# Arguments
- `k`: the delay, or a vector of masses.
- `lags`: the number of lags, from lag 0.

# Keyword Arguments
- `width`: the width of a lag in the delay's own unit; `1` by default.

# Examples
```jldoctest
using ComposableRecurrences
k = [0.2, 0.5, 0.3]
ComposableRecurrences.delay_masses(k, 3) === k

# output

true
```

Return the masses of a chain of delays `ds`, each a delay or a vector of
masses: the first `lags` masses of their full linear convolution,

```math
(a \circledast b)_l = \sum_{j=0}^{l} a_j\, b_{l-j},
\qquad l = 0, \dots, L - 1.
```

Each delay's masses come from its own method, on lags `width` units wide.
A vector of masses is read as given, whatever its length and `width`, so
it must already be on lags of that width.

A chain of discretised delays and a
[sum of continuous delays discretised once](@ref time-units-chained) are
different models.

# Examples
```jldoctest
using ComposableRecurrences
a, b = [0.5, 0.5], [0.2, 0.8]
ComposableRecurrences.delay_masses((a, b), 3),
Convolution((a, b); lags = 4).kernel

# output

([0.1, 0.5, 0.4], [0.1, 0.5, 0.4, 0.0])
```

## `exponential_history`

Return a geometric history of `L` steps that grows by a factor ``e^{r}``
each step and ends at `I0`, to seed a [`Recurrence`](@ref).

For one series, and for stratum ``i`` of ``S``, it is

```math
h_l = I_0\, e^{r (l - L)}
\qquad \text{and} \qquad
h_{i,l} = I_{0,i}\, e^{r_i (l - L)},
\qquad l = 1, \dots, L,
```

oldest first, so ``h_L = I_0``.

`exponential_history(I0, recurrence, gain)` takes the rate and the number of
steps from the recurrence, so that the run it seeds carries on growing at the
rate its first gain implies (see [`ComposableRecurrences.growth`](@ref)).
There `I0` may be a number for strata that mix: it is the total at the last
step, which the strata share as they do in that growth.

# Arguments
- `I0`: the value at the last step; a vector gives one per stratum.
- `r`: the rate per step; with a vector `I0`, a scalar or one per
  stratum.
  [`ComposableRecurrences.growth`](@ref) gives it, and the profile over
  strata to scale `I0` by, from a recurrence and its gain.
- `L`: the number of steps, at least 1, usually the kernel length.
- `recurrence`: the [`Recurrence`](@ref) to seed.
- `gain`: as in a call of the recurrence, read at its first step; one when left
  out.
  Where the gain changes after that step, the run leaves the seed's rate then.

# Keyword Arguments
- `n`: with a recurrence, the number of steps, `nlags(recurrence)` by default.
  Give more where a delay on the same series has more lags than the kernel.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
g = [0.2, 0.5, 0.3]
h = CR.exponential_history(5.0, 0.1, length(g))
round.(vcat(h, Recurrence(g)(fill(1.2, 6); history = h)); digits = 3)

# output

9-element Vector{Float64}:
 4.094
 4.524
 5.0
 5.388
 5.922
 6.454
 7.042
 7.694
 8.395
```

Seeded at the rate of its own gain, with enough days for a delay of five lags,
the run continues the seed:

```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
r = Recurrence([0.2, 0.5, 0.3])
R = fill(1.2, 4)
h = CR.exponential_history(5.0, r, R; n = 5)
y = r(R; history = h)
round.(vcat(h, y)[2:end] ./ vcat(h, y)[1:(end - 1)]; digits = 3)

# output

8-element Vector{Float64}:
 1.092
 1.092
 1.092
 1.092
 1.092
 1.092
 1.092
 1.092
```

## `forward!`

Run `x` in `role` on primal arguments `args`, writing the outputs in place.

For the role's inputs ``u`` it computes its outputs

```math
o = f_{\mathrm{role}}(u),
```

with ``f_{\mathrm{role}}`` the map of the role:
[`ComposableRecurrences.Step`](@ref) a modifier step
``(v, s) \mapsto (v', s')``,
[`ComposableRecurrences.Init`](@ref) an initial state from the history,
[`ComposableRecurrences.Pressure`](@ref) a coupling ``q_t = K_t p_t`` and
[`ComposableRecurrences.Trace`](@ref) a modifier's record
``r_t = R_M(v_t, s_{t-1}, v'_t, s_t)``.
The outputs are written into the leading array arguments, and the method
returns `nothing`; returning anything else is an error.
To extend the package with a coupling, or with a modifier whose step
reads every stratum at once, define a type and add this method for its
[role](@ref extending-roles):
[`ComposableRecurrences.Step`](@ref) and [`ComposableRecurrences.Init`](@ref)
for a modifier, [`ComposableRecurrences.Pressure`](@ref)
for a coupling and [`ComposableRecurrences.Trace`](@ref) for a modifier's
record.
A modifier that acts on each stratum, or each group of strata, separately
defines [`ComposableRecurrences.step`](@ref) instead, and has no method
here.

# Arguments
- `x`: the coupling or whole-step modifier.
- `role`: `Step()`, `Init()`, `Pressure()` or `Trace()`.
- `args`: the role's arguments.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
struct Shared{T}
    b::T
end
function CR.forward!(m::Shared, ::CR.Step, v, s, t)
    v .+= m.b * sum(v)
    return nothing
end
CR.islinear(::Shared) = true
r = Recurrence([0.5, 0.5]; modifiers = (Shared(1.0),))
r(1.0; history = ones(2), stop = 4)

# output

4-element Vector{Float64}:
 2.0
 3.0
 5.0
 8.0
```

## `gradient_routes`

Time the gradient of the recurrence `r` by each route its pure steps can
take, after checking that the routes agree.

The gradient is of a weighted sum of the recurrence's output,

```math
\ell = \langle w, y \rangle, \qquad y = r(x; h),
```

in the recurrence's parameters, its input ``x`` and its history ``h``,
where ``w`` holds fixed weights of the shape of ``y``.
The routes are

- `step_pullback`: the rule with each
  [`ComposableRecurrences.step_pullback`](@ref) as written, when a modifier
  of `r` has one;
- `local derivative`: the rule with every pure
  [`ComposableRecurrences.step`](@ref) differentiated by one forward-mode
  pass, any `step_pullback` hidden;
- `plain AD`: `backend` on the whole of
  [`ComposableRecurrences.NoAdjoint`](@ref)`(r)`, without the rule.

Each route is timed through `backend` on host arrays.
The first two are also timed as the rule's forward and reverse pass alone,
on host arrays and on each device.

Before any time is taken, each `step_pullback` must pass the `step`
component of [`ComposableRecurrences.PieceInterface`](@ref) at the first
outputs and the starting state.
The rule must pass [`ComposableRecurrences.test_adjoint`](@ref) where
`backend` has a method, and the gradients of the routes must agree at
`rtol`; a failed check throws.

The method is defined when `ADTypes` and `DifferentiationInterface` are
loaded.

# Arguments
- `backend`: the AD backend, an `ADTypes` type.
- `r`: the recurrence.
- `x`: its input.

# Keyword arguments
- `history`: the history of the call.
- `devices`: a NamedTuple of functions, each moving an operator or an
  array to a device, named as the rows are labelled.
- `seconds`: the time spent on each row, whose fastest call is reported.
- `rtol`: the relative tolerance of the gradient comparison, by default
  the square root of the machine epsilon of the number type of `x`:
  `1.5e-8` for `Float64` and `3.5e-4` for `Float32`.
- `io`: where the table is printed, or `nothing`.

# Returns
A vector of rows `(; route, array, via, time_ns, allocs, bytes)`, where
`via` is the backend or `"rule passes"`.

# Examples
```julia
using ComposableRecurrences, ADTypes, DifferentiationInterface, Mooncake
CR = ComposableRecurrences
struct Scale{A}
    a::A
end
CR.isstateless(::Scale) = true
CR.step(::Scale, θ, v, s) = (θ.a * v, nothing)
function CR.step_pullback(::Scale, θ, v, s, v̄′, s̄′)
    return θ.a * v̄′, nothing, (; a = v * v̄′)
end
r = Recurrence(fill(0.1, 10); modifiers = (Scale(0.9),))
CR.gradient_routes(
    AutoMooncake(; config = nothing), r, fill(1.1, 100); history = ones(10)
)
```

## `growth`

Return `(; rate, profile)`: the rate per step ``\rho`` and the profile
``v`` over [strata](@ref PerStratum) of the exponential history that the
step of `r` at time `at` continues under `gain`,

```math
\gamma_i \sum_j K_{ij} \sum_{l=1}^{L} k_{l}\, e^{-\rho l}\, v_j = v_i ,
\qquad \sum_i v_i = 1,
```

in the notation of [`Recurrence`](@ref).
A weight on lag 0 (`same_day`) joins the sum over lags.
For a single series this is the Euler–Lotka equation
``\gamma \sum_l k_l e^{-\rho l} = 1`` and `profile` is `true`.
With a coupling that does not mix strata, `I`, a multiple of it or a
`Diagonal`, and a kernel that does not either, `rate` has one value per stratum
and `profile` is `true`.
On ordinary arrays each of those strata is solved as a series, which is faster;
the idea follows Jessica Cox's WrenOpt (JuliaBayes/Wren.jl).
Strata that mix but do not all reach each other, directly or through others,
grow in the long run at the rate of the fastest group that does, which is
`rate`; `profile` is that group's, and is zero in strata it does not reach.
Groups that tie for the fastest rate share the profile evenly.
The modifiers of `r` are not applied.
An input with no rate gives `NaN`, and so does a kernel with a negative weight
larger than rounding.

# Arguments
- `r`: the recurrence.
- `gain`: as in a call of `r`; one when left out.
  `PerStratum(R)` gives one gain per stratum.

# Keyword Arguments
- `at`: the absolute time of the step; `1` by default.
  A kernel by cohort, `Primary()` or computed, reads lag `l` from the
  cohort at `at - l`, so `at` is then more than its number of lags.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
r = Recurrence([0.2, 0.5, 0.3]; coupling = [0.9 0.1; 0.3 0.7])
(; rate, profile) = CR.growth(r, PerStratum([1.8, 0.9]))
h = CR.exponential_history(10 .* profile, rate, 3)
y = r(PerStratum([1.8, 0.9]); history = h, stop = 2)
grows = y[:, 2] ≈ exp(rate) .* y[:, 1]
round(rate; digits = 4), round.(profile; digits = 3), grows

# output

(0.2507, [0.793, 0.207], true)
```

## `growth_gain`

Return the scale ``c`` of the gain at which the recurrence `r` grows at
`rate`, the inverse of [`ComposableRecurrences.growth`](@ref):

```math
c = \frac{1}{\lambda_{\max}\big(M(\rho)\big)},
\qquad M_{ij}(\rho) = K_{ij} \sum_{l=1}^{L} k_{l}\, e^{-\rho l},
```

which for a single series is ``1 / \sum_l k_l e^{-\rho l}``.
With the coupling `I` and a kernel that does not mix strata it has one
value per stratum.

# Arguments
- `r`: the recurrence; its modifiers are not applied.
- `rate`: the rate per step, or one per stratum when strata do not mix.

# Keyword Arguments
- `at`: the absolute time of the step, as for `growth`; `1` by default.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
r = Recurrence([0.2, 0.5, 0.3])
R = CR.growth_gain(r, 0.1)
round(R; digits = 4), CR.growth(r, R).rate ≈ 0.1

# output

(1.2307, true)
```

## `init`

Return the starting state of modifier `m` at one stratum, from its
parameters `θ` and the stratum's `history`.

For a modifier with a [`ComposableRecurrences.step`](@ref) method it sets
the state before the first step of the call,

```math
s_{t_0 - 1, i} = I_M(\theta_{t_0,i}, h_i), \qquad
h_i = (y_{t_0 - m, i}, \dots, y_{t_0 - 1, i}),
```

where ``t_0`` is the call's first time, its `start`, ``h_i`` is the whole
history of stratum ``i``, a vector, and ``\theta_{t_0,i}`` the modifier's
parameters read at the stratum and that time.
A blockwise modifier gets the tuple of its group's ``n_v`` histories and
returns the tuple of its ``n_s`` state entries, or one number for all of
them.
A modifier that keeps state has no default: a call is an `ArgumentError`
without this method, and `init(::M, θ, history) = 0` starts the state at
zero.
A modifier that keeps none declares
[`ComposableRecurrences.isstateless`](@ref).
The method takes `θ` and `history` untyped.
The reverse pass differentiates `init` in `θ` and the history with
forward-mode passes.

# Arguments
- `m`: the modifier.
- `θ`: its parameters at this stratum, or group, and the call's first time.
- `history`: the stratum's history, or the tuple of a group's histories.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
struct Carry end
CR.init(::Carry, θ, history) = sum(history)
CR.step(::Carry, θ, v, s) = (v + s, s / 2)
r = Recurrence([1.0]; modifiers = (Carry(),))
r(1.0; history = [1.0, 2.0], stop = 3)

# output

3-element Vector{Float64}:
 5.0
 6.5
 7.25
```

## `islinear`

Return whether `forward!` of coupling or modifier `x` is linear in its input
and does not read the time.

For a coupling this is `forward!(C, Pressure(), q, p, t)` linear in `p`;
for a whole-step modifier ([`ComposableRecurrences.blocks`](@ref) `nothing`,
neither pointwise nor blockwise) with no state of its own, it is
`forward!(m, Step(), v, s, t)` linear in `v`.
Either is then a matrix ``A`` with

```math
q = A p \quad \text{or} \quad v' = A v,
```

for every ``t``.
A [`Recurrence`](@ref) call builds ``A`` once, from `forward!` on the
``S`` basis vectors, and runs the built-in dense coupling, or a dense step,
in its place, so the gradient takes the built-in's `pullback!` and the
outer AD differentiates the ``S`` calls of `forward!`.
A `forward!` written as a matrix product, such as `mul!(q, C.K, p)`, then
gives a gradient close to the built-in's; one written as scalar loops is
differentiated loop by loop, so a `pullback!` of its own is still faster.
A type with its own `pullback!` for the role keeps it, as does a call
through [`ComposableRecurrences.NoAdjoint`](@ref).
Declare it from the type, `ComposableRecurrences.islinear(::MyType) = true`,
so the route folds.
[`ComposableRecurrences.PieceInterface`](@ref) checks the declaration.
The default is `false`.

# Arguments
- `x`: the coupling or modifier.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
struct Mix{M}
    K::M
end
function CR.forward!(C::Mix, ::CR.Pressure, q, p, t)
    q .= C.K * p
    return nothing
end
CR.islinear(::Mix) = true
r = Recurrence([0.5, 0.3]; coupling = Mix([0.9 0.1; 0.2 0.8]))
y = r(fill(1.1, 2, 4); history = ones(2, 2))
y ≈ Recurrence([0.5, 0.3]; coupling = [0.9 0.1; 0.2 0.8])(
    fill(1.1, 2, 4); history = ones(2, 2)
)

# output

true
```

## `ismodifier`

Return whether `m` can go in the `modifiers` of a [`Recurrence`](@ref).

It is `true` for the built-in modifiers, for a type with a
[`ComposableRecurrences.step`](@ref) method and for a whole-step type with a
[`ComposableRecurrences.forward!`](@ref) method for
[`ComposableRecurrences.Step`](@ref),

```math
\operatorname{ismodifier}(m) =
    \big[\, m \text{ has a step } (v, s) \mapsto (v', s') \,\big],
```

and `false` for anything else, such as a depletion form, which is a draw
inside a [`ComposableRecurrences.Depletion`](@ref).
It follows from the type of `m`, so it costs nothing per call, and a caller
can accept a user's own modifier without listing types.

# Arguments
- `m`: any object.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
struct Halve end
CR.isstateless(::Halve) = true
CR.step(::Halve, θ, v, s) = (v / 2, s)
CR.ismodifier(Halve()), CR.ismodifier(CR.Depletion(9.0)), CR.ismodifier(0.5)

# output

(true, true, false)
```

## `isstateless`

Return whether modifier `m` leaves its state unchanged in its
[`ComposableRecurrences.Step`](@ref).

A stateless modifier's state after every step is the state it started
with,

```math
s_t = s_0, \qquad t = 1, \dots, T,
```

where ``s_t`` is the state after the step at time ``t`` and ``T`` the
number of steps.
Its [trace](@ref ComposableRecurrences.Trace) then has no rows, and the
reverse pass reads ``s_0`` in place of a record of the state per step.
The default is `false`; a modifier declares it for its type, and the
optional `stateless` component of
[`ComposableRecurrences.PieceInterface`](@ref) checks the declaration.

# Arguments
- `m`: the modifier.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
CR.isstateless(CR.Transform(clamp, 0.0, 1.0)), CR.isstateless(CR.Depletion(9.0))

# output

(true, false)
```

## `kernel_parts`

    kernel_parts(r)

Return the kernel of recurrence `r` as `(; kernel, same_day)`, the two
arguments that [`Recurrence`](@ref) takes for it:

```math
w_0\, y_t + \sum_{l=1}^{L} w_l\, y_{t-l},
```

with `kernel` the weights ``w_1, \dots, w_L`` and `same_day` the weight
``w_0``, or `nothing` when `r` has none.

`kernel` is a vector when strata and times share it.
It is a [`PerStratum`](@ref) with weights for each stratum, a
[`TimeVarying`](@ref) with weights over time, and a [`Pairwise`](@ref) with
weights for each pair of strata.
A kernel given as delays comes back as its weights.

With delays for each pair of strata, or on routes that do not share one kernel,
the weights on lag 0 are not one `same_day`, so those are an `ArgumentError`.

# Arguments
- `r`: the recurrence.

# Examples
```jldoctest
using ComposableRecurrences
using ComposableRecurrences: kernel_parts
r = Recurrence([0.5, 0.3]; same_day = 0.2, coupling = [0.9 0.1; 0.3 0.7])
parts = kernel_parts(r)
swapped = Recurrence(parts.kernel; parts.same_day, coupling = r.coupling')
parts, kernel_parts(swapped) == parts

# output

((kernel = [0.5, 0.3], same_day = 0.2), true)
```

## `kernel_weights`

Return the weights of the computed kernel `TimeVarying(w, Primary())`,
with `w` a [`Derived`](@ref) or [`ComposableRecurrences.Survival`](@ref).
They cover the cohorts at times `1` to `n`, as an array: `L × n`, or
`S × L × n` with strata, lag 0 first,

```math
K_{l + 1, \tau} = w_l(\tau),
\qquad l = 0, \dots, L - 1, \quad \tau = 1, \dots, n,
```

where ``w_l(\tau)`` is the weight on lag ``l`` of cohort ``\tau`` and ``L``
the kernel's number of lags.

Every entry is computed, so a `TimeVarying(h)` argument read at the time
``\tau + l`` a weight lands covers the times up to `n + L - 1`, and a
`TimeVarying(c, Primary())` one the times up to `n`.
With `stop`, only the weights that land by `stop` are computed, the others
are zero, and the arguments cover the times up to `stop`.
It is differentiable, with the reverse pass of
[`Derived`](@ref) and
[`ComposableRecurrences.Survival`](@ref).

# Arguments
- `kernel`: the kernel, `TimeVarying(w, Primary())` with `w` a `Derived` or
  a `Survival`.
- `n`: the number of cohorts.

# Keyword Arguments
- `stop`: the last time a weight may land; `n + L - 1` when left out.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
# The probability each cohort has been reported by each delay, against a
# hazard that falls with the delay and rises with the calendar time.
base = [0.2, 0.3, 0.4]
level = TimeVarying([1.0, 1.0, 1.2, 1.2])
reported = 1 - CR.Survival(CR.Derived(*, base, level))
round.(CR.kernel_weights(TimeVarying(reported, CR.Primary()), 2); digits = 3)

# output

3×2 Matrix{Float64}:
 0.2    0.2
 0.44   0.488
 0.709  0.734
```

## `nlags`

    nlags(op)

Return the number of lags the kernel of operator `op` spans, from lag 1 for a
[`Recurrence`](@ref) and from lag 0 for a [`Convolution`](@ref):

```math
\text{nlags} = \begin{cases}
    L & \text{for } \sum_{l=1}^{L} w_l x_{t-l}, \\
    L + 1 & \text{for } \sum_{l=0}^{L} w_l x_{t-l}.
\end{cases}
```

A recurrence reads that many values of its `history`, so it is the length to
seed with [`ComposableRecurrences.exponential_history`](@ref).

# Arguments
- `op`: the operator.

# Examples
```jldoctest
using ComposableRecurrences
using ComposableRecurrences: Lags, nlags
nlags(Recurrence([0.2, 0.5, 0.3])), nlags(Recurrence(Lags([1, 7], [0.4, 0.5])))

# output

(3, 7)
```

## `nstate`

Return the number of state entries modifier `m` keeps for `S`
[strata](@ref PerStratum), from its [`ComposableRecurrences.blocks`](@ref).

The recurrence allocates each modifier's state ``s`` with

```math
|s| = n(m, S), \qquad
n(m, S) = \begin{cases} n_s S / n_v & \text{for blocks } (n_v, n_s), \\
S & \text{otherwise}, \end{cases}
```

passes it to the modifier's [`ComposableRecurrences.Init`](@ref) and
[`ComposableRecurrences.Step`](@ref), and checks a resumed state against it.
A pointwise modifier keeps one entry per stratum, and a `Depletion` with two
pools keeps the first pool then the second, ``n(m, S) = 2S``.
Of the built-ins with `blocks` `nothing`, an
[`ComposableRecurrences.Allocate`](@ref) with imports keeps its import
pattern as well.

# Arguments
- `m`: the modifier.
- `S`: the number of strata.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
weights = (S = 1, V = 0.3)
leaky = CR.Depletion(100.0, CR.Hazard(; weights); pools = (:S, :V))
CR.nstate(CR.Transform(clamp, 0.0, 1.0), 3), CR.nstate(leaky, 3)

# output

(3, 6)
```

## `ntrace`

Return the number of rows of a modifier's trace for `S` strata, one column
per step.

For a modifier with ``r`` trace values per stratum, or per group of a
blockwise modifier with ``G`` groups,

```math
n_r = r S \quad \text{or} \quad n_r = r G;
```

the default is the modifier's [`ComposableRecurrences.nstate`](@ref), the
rows of a trace that records its state, or none for a modifier declared
[`ComposableRecurrences.isstateless`](@ref).

# Arguments
- `m`: the modifier.
- `S`: the number of strata.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
CR.ntrace(CR.Transform(clamp, 0.0, 1.0), 3), CR.ntrace(CR.Depletion(100.0), 3)

# output

(0, 9)
```

## `param`

Return the value ``u_{t,k}`` of the modifier parameter `x` at stratum `k`
and absolute time `t`.

A parameter is one value ``x``, [`PerStratum`](@ref) giving ``x_k``,
[`TimeVarying`](@ref) giving ``x_t``, `TimeVarying(PerStratum(x))` giving
``x_{t,k}``, or a [`Derived`](@ref) parameter computed from these:

```math
u_{t,k} = \begin{cases}
x & \text{one value} \\
x_k & \text{per stratum} \\
x_t & \text{per time} \\
x_{t,k} & \text{per stratum and time} \\
f\big(a_{1,t,k}, \dots, a_{n,t,k}\big) & \text{derived},
\end{cases}
```

A [`Recent`](@ref) reads the recurrence's own recent outputs instead.
A modifier reads every parameter through `param`, and writes its cotangent
through [`ComposableRecurrences.add_param!`](@ref), so it accepts every
parameter form, including forms added later.

# Arguments
- `x`: the parameter.
- `k`: the stratum.
- `t`: the absolute time.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
x = TimeVarying(PerStratum([1.0 2.0; 3.0 4.0]))
CR.param(x, 2, 1), round(CR.param(2 * CR.Derived(sqrt, x), 2, 1); digits = 3)

# output

(3.0, 3.464)
```

## `param_rows`

Return how many rows each top-level parameter field of a whole-step modifier
`m` has in a call over `S` strata, or `nothing` to skip the check.

A row is one entry of a [`PerStratum`](@ref) or one row of a
`TimeVarying(PerStratum(x))`.
Before its [`ComposableRecurrences.Init`](@ref), each call checks

```math
\operatorname{rows}(x_f) = r(m, S) \quad \text{for each such field } f,
```

where ``x_f`` is the field and ``r(m, S)`` this count, and throws a
`DimensionMismatch` that names a field that fails.
Pointwise and blockwise modifiers ignore it: their rows follow from
[`ComposableRecurrences.blocks`](@ref).

# Arguments
- `m`: the modifier, with `blocks(m) === nothing`.
- `S`: the number of strata in the call.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
struct Mix{A}
    a::A
end
function CR.forward!(m::Mix, ::CR.Step, v, s, t)
    v .*= CR.param.(Ref(m.a), eachindex(v), t)
    return nothing
end
function CR.pullback!(grads, m::Mix, ::CR.Step, v, s, t)
    ā = CR.cotangent(grads.piece, :a)
    for k in eachindex(v)
        CR.add_param!(ā, m.a, grads.v[k] * v[k], k, t)
        grads.v[k] *= CR.param(m.a, k, t)
    end
    return nothing
end
CR.param_rows(::Mix, S) = S
r = Recurrence([0.5]; modifiers = (Mix(PerStratum([1.0, 2.0])),))
r(ones(3, 2); history = ones(3, 1))

# output

ERROR: DimensionMismatch: a has 2 rows, expected 3
```

## `pressure`

Compute the pressure each step of `r` draws against, given its outputs `y`:
the kernel convolution of the past values, mixed by the coupling, before the
gain, add input and modifiers,

```math
q_{t,i} = \sum_{j=1}^{S} K_{t,ij} \sum_{l=1}^{L} k_{j,l}(t)\, y_{t-l,j},
\qquad t = t_0, \dots, t_0 + T - 1,
```

with the symbols of [`Recurrence`](@ref).
``q_t`` is what the coupling's [`ComposableRecurrences.Pressure`](@ref)
role writes, computed as the step computes it, for any kernel and coupling
a `Recurrence` takes.
``y_\tau`` for ``\tau < t_0`` comes from `history`, as in the call.
For one series with kernel ``k`` and no coupling,
``q_t = \sum_{l=1}^{L} k_l\, y_{t-l}``, the convolution of ``y`` with
``k`` lagged by one step.

A recurrence with a weight on lag 0 (`same_day`) starts the sum at ``l = 0``.

For the outputs of `r(gain; history)` without modifiers or an add input,
``y_t = \gamma_t \odot q_t``, so `y ./ pressure(r, y; history)` returns the
gain.
With modifiers or added values the ratio is the gain as realised on each
step, with their effect included.
Where ``q_{t,i}`` is zero the ratio is `NaN` or `Inf`.
A call with `record = Pressure()` returns the same pressure with its
outputs.
It is differentiable in the outputs, the history, the kernel and the
coupling.
`pressure(NoAdjoint(r), y)` gives the same values with the rule turned off,
as [`ComposableRecurrences.NoAdjoint`](@ref) does for the call.

# Arguments
- `r`: the recurrence, or `NoAdjoint(r)`.
- `y`: its outputs at times `start` to `start + T - 1`, length `T` for a
  single series or `S × T`.

# Keyword Arguments
- `history`: the outputs before `start`, as passed to the call (a number
  for one output of a single stratum); zeros when left out.
- `start`: the first time, as passed to the call; `1` by default.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
r = Recurrence([0.6, 0.4]; coupling = [0.9 0.1; 0.2 0.8])
R = [1.2 1.1 1.0; 0.9 1.3 1.0]
h = [1.0 2.0; 3.0 1.0]
y = r(R; history = h)
y ./ CR.pressure(r, y; history = h) ≈ R

# output

true
```

## `pullback!`

Accumulate the reverse pass of [`ComposableRecurrences.forward!`](@ref) for
`x` in `role`.

For `forward!` computing outputs ``o = f(u, \theta)`` from inputs ``u`` and
the object's parameters ``\theta``, given the output cotangent ``\bar o``
(the gradient of a scalar loss with respect to ``o``) it adds

```math
\bar u \mathrel{+}= \Big(\frac{\partial o}{\partial u}\Big)^{\top} \bar o,
\qquad
\bar\theta \mathrel{+}=
\Big(\frac{\partial o}{\partial \theta}\Big)^{\top} \bar o .
```

`grads` is a NamedTuple: `grads.piece` holds ``\bar\theta``, mirroring the
object's parameters (or is `nothing`), and the other fields are named after
the role's arguments.
Output cotangents are read on entry and input cotangents accumulated; a
buffer `forward!` updated in place is overwritten with the cotangent of its
incoming value.
It returns `nothing`.
The [mirror](@ref extending-mirror) `grads.piece` has one entry per field:
a `Ref` for a float scalar, an array of the same shape for a float array
and `nothing` for a field held constant.
An operator's native rule calls a method whose `grads` and arguments after
the role are untyped, as only such a method sets
[`ComposableRecurrences.uses_adjoint`](@ref).
Without one, the whole operator takes plain AD, unless the object is
declared [linear](@ref ComposableRecurrences.islinear).
A modifier written as a pure [`ComposableRecurrences.step`](@ref) needs no
`pullback!`: the rule takes its
[local derivative](@ref adjoint-local-step).

# Arguments
- `grads`: the cotangents, `(; piece, ...)`, with `piece` the mirror of
  `x`'s parameters.
- `x`: the operator, coupling or whole-step modifier.
- `role`: the role.
- `args`: the primal arguments `forward!` was given.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
C = [0.9 0.1; 0.2 0.8]
grads = (; piece = zeros(2, 2), q = [1.0, 0.0], p = zeros(2))
CR.pullback!(grads, C, CR.Pressure(), nothing, [1.0, 2.0], 1)
grads.p, grads.piece

# output

([0.9, 0.1], [1.0 2.0; 0.0 0.0])
```

## `second_moment`

Return the operator that gives the mean and the variance of each step of the
renewal `r`, from the variance of the offspring law `offspring`.

Each case infected at lag ``\tau`` back has a number of offspring of mean
``R_t`` and variance ``v`` and passes each on to the step with probability
``g_\tau``, the kernel's weight, as a thinning.
The new cases of a step are then, given the past,

```math
I_t = \sum_{\tau} \sum_{k=1}^{I_{t-\tau}} Z_{k\tau}, \qquad
\mathbb{E}[I_t \mid \text{past}] = R_t \sum_\tau g_\tau I_{t-\tau}, \qquad
\operatorname{Var}[I_t \mid \text{past}] = \sum_\tau I_{t-\tau}
\big(g_\tau^2 v + g_\tau (1 - g_\tau) R_t\big),
```

where ``Z_{k\tau}`` is the offspring of one case that reaches step ``t``.
Offspring that reach different steps are taken as independent given the past,
as in a renewal likelihood.
The law of total variance then gives the mean ``m_t`` and the covariance
``P_t`` of the last ``L`` steps, for kernel length ``L``, by a recurrence in
the window of steps: with ``w`` the window of means and ``a_t = R_t g``,

```math
m_t = a_t^\top w, \qquad
\operatorname{Var}[I_t] = a_t^\top P\, a_t +
\sum_\tau w_\tau \big(g_\tau^2 v + g_\tau (1 - g_\tau) R_t\big),
```

and ``\operatorname{Cov}[I_t, I_{t-k}] = (P a_t)_k``.
The history is given, so its covariance is zero.

With a Poisson offspring law, ``v = R_t``, so the variance given the past
equals its mean.

# Arguments
- `r`: a [`Recurrence`](@ref) with a vector kernel, the identity coupling and no
  modifiers.
- `offspring`: the variance of the offspring law, a number or one per step, or
  a distribution whose variance is read (with Distributions loaded).

The returned operator takes the gain, a vector with one entry per step, and the
`history` keyword, a vector of at least the kernel's length, oldest first, as
`r` does.
It returns `(; mean, variance)`, each with one entry per step.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
r = Recurrence([0.5, 0.3])
# Offspring of variance 2.0 with reproduction numbers 1.1 to 1.3, from a
# history of 1 then 0.5.
m = CR.second_moment(r, 2.0)([1.1, 1.2, 1.3]; history = [1.0, 0.5])
round.(m.variance; digits = 3)

# output

3-element Vector{Float64}:
 0.798
 0.987
 1.504
```

## `select`

Return the [`ComposableRecurrences.State`](@ref), or the parameter, whose
stratum ``i`` is stratum ``r_i`` = `strata[i]` of the one given:

```math
y'_{t,i} = y_{t,r_i}, \qquad s'^{(n)}_{i} = s^{(n)}_{r_i},
```

where ``y_t`` are the last outputs the state holds and ``s^{(n)}`` the
state of its ``n``-th modifier.

# Arguments
- `state`: a [`ComposableRecurrences.State`](@ref) with strata, or a
  parameter with a row per stratum, returned as a
  [`ComposableRecurrences.Gather`](@ref).
- `strata`: the stratum each selected stratum is read from.

# Keyword Arguments
- `each`: the number of consecutive strata `strata` names as one block;
  `1` by default.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
pop = PerStratum([50.0, 80.0, 60.0])
r = Recurrence([0.5, 0.5]; modifiers = (CR.Depletion(pop),))
R = fill(1.5, 3, 6)
a = r(R; history = ones(3, 2), stop = 3, record = CR.Resume())
keep = [3, 1, 1]
rk = Recurrence([0.5, 0.5]; modifiers = (CR.Depletion(CR.select(pop, keep)),))
y = rk(R[keep, :]; state = CR.select(a.state, keep))
y ≈ r(R; state = a.state)[keep, :]

# output

true
```

## `step`

Return the new value and state `(v′, s′)` of modifier `m` at one stratum
and time, from its parameters `θ`, the value `v` and the state `s`.

A modifier with a `step` method is a pure step: at absolute time ``t``, for
each [stratum](@ref PerStratum) ``i``,

```math
(v'_i, s'_i) = M(\theta_{t,i}, v_i, s_i),
```

where ``v_i`` is the stratum's value when the modifier is reached,
``s_i`` its state after the previous step and ``\theta_{t,i}`` the
modifier's parameters there.
`θ` is a NamedTuple with one entry per field of `m`: a field that is a
[parameter](@ref ComposableRecurrences.param) is read at the stratum and
time, a tuple or NamedTuple of parameters entry by entry, and any other
field is passed as it is.
Read parameters from `θ`, where the derivative is taken: inside the step a
float parameter field of `m` holds no value, and arithmetic on it is an
`ArgumentError`.
Two kinds of modifier are not caught this way.
A float field declared with a concrete type, such as `a::Float64`, reads
as `NaN`, so a misread gives `NaN` output.
A mutable modifier is passed as it is, and a misread there is not caught.
The method takes `θ`, `v` and `s` untyped, allocates nothing and writes
nothing, so the same method runs in the host loops, under
[`ComposableRecurrences.Threaded`](@ref) and inside a device kernel.

`v` and `s` are scalars by default.
With [`ComposableRecurrences.blocks`](@ref) `(nv, ns)` the step acts on one
group of strata: `v` is the tuple of the group's ``n_v`` values, `s` the
tuple of its ``n_s`` state entries, and `θ` is read at the group.
A modifier declared [`ComposableRecurrences.isstateless`](@ref) gets
`s = nothing` and returns `(v′, nothing)`.

The reverse pass differentiates `step` with one forward-mode pass over
`(v, s, θ)`, or calls
[`ComposableRecurrences.step_pullback`](@ref) when the modifier has one.
[Extending the package](@ref extending) introduces the pure step.

# Arguments
- `m`: the modifier.
- `θ`: its parameters at this stratum, or group, and time.
- `v`: the value, or the tuple of a group's values.
- `s`: the state, the tuple of a group's state entries, or `nothing`.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
struct Smooth{A}
    a::A
end
CR.init(::Smooth, θ, history) = last(history)
function CR.step(::Smooth, θ, v, s)
    s′ = θ.a * s + (1 - θ.a) * v
    return s′, s′
end
r = Recurrence([0.5, 0.5]; modifiers = (Smooth(0.5),))
round.(r(1.2; history = ones(2), stop = 4); digits = 4)

# output

4-element Vector{Float64}:
 1.1
 1.18
 1.274
 1.3732
```

## `step_pullback`

Return the cotangents `(v̄, s̄, θ̄)` of the inputs of
[`ComposableRecurrences.step`](@ref) from the cotangents `v̄′` and `s̄′` of
its outputs.

For the step ``(v', s') = M(\theta, v, s)`` it computes

```math
\bar v = \frac{\partial v'}{\partial v} \bar v' +
    \frac{\partial s'}{\partial v} \bar s', \qquad
\bar s = \frac{\partial v'}{\partial s} \bar v' +
    \frac{\partial s'}{\partial s} \bar s', \qquad
\bar\theta = \Big(\frac{\partial v'}{\partial \theta}\Big)^{\top} \bar v' +
    \Big(\frac{\partial s'}{\partial \theta}\Big)^{\top} \bar s',
```

where ``\bar v'`` and ``\bar s'`` are the gradients of a scalar loss with
respect to the step's outputs.
`θ̄` is a NamedTuple with an entry for each differentiated parameter, named
as in `θ` and shaped as it is there; a parameter it leaves out gets no
cotangent.
The method is optional: without one the reverse pass takes the same
cotangents from one forward-mode pass over `(v, s, θ)`.
Write one only where it is measurably faster, and check it with the `step`
component of [`ComposableRecurrences.PieceInterface`](@ref).
`v`, `s`, `v̄′` and `s̄′` are shaped as in `step`: scalars, tuples for a
blockwise modifier, and `nothing` for the state of a stateless one.

# Arguments
- `m`: the modifier.
- `θ`, `v`, `s`: the arguments `step` was given.
- `v̄′`, `s̄′`: the cotangents of the step's outputs.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
struct Scale{A}
    a::A
end
CR.isstateless(::Scale) = true
CR.step(::Scale, θ, v, s) = (θ.a * v, nothing)
function CR.step_pullback(::Scale, θ, v, s, v̄′, s̄′)
    return θ.a * v̄′, nothing, (; a = v * v̄′)
end
CR.step_pullback(Scale(2.0), (; a = 2.0), 3.0, nothing, 1.0, nothing)

# output

(2.0, nothing, (a = 3.0,))
```

## `test_adjoint`

Test the rule of the operator `op` on its positional arguments `args`
with the AD `backend`'s own rule tester.

The tester checks the pullback against finite differences of the forward
map ``o = f(u)``: for random directions ``\dot u`` and cotangents
``\bar o``,

```math
\big\langle \bar o,\ J \dot u \big\rangle =
\big\langle J^{\top} \bar o,\ \dot u \big\rangle,
\qquad J = \frac{\partial o}{\partial u},
```

with ``J \dot u`` from finite differences and ``J^{\top} \bar o`` from the
pullback.

Methods come from package extensions: `AutoMooncake` with `Mooncake` loaded
(`Mooncake.TestUtils.test_rule`) and `AutoEnzyme` with `EnzymeTestUtils`
loaded (`test_reverse`, with the operator active and constant).

# Arguments
- `backend`: an `AutoMooncake` or `AutoEnzyme` from ADTypes.
- `op`: the operator.
- `args`: the positional arguments.

# Examples
```julia
using ComposableRecurrences
methods(ComposableRecurrences.test_adjoint)
```

## `trace`

Return the values modifier `m` records at one stratum and step, as a tuple,
from its parameters `θ`, the value and state before the step, `v` and `s`,
and after it, `v′` and `s′`.

For a modifier with a [`ComposableRecurrences.step`](@ref) method it is the
map ``R_M`` of the [trace](@ref ComposableRecurrences.Trace) at stratum
``i`` and absolute time ``t``,

```math
r_{t,i} = R_M\big(\theta_{t,i},\ v_{t,i},\ s_{t-1,i},\ v'_{t,i},\ s_{t,i}\big),
```

a tuple of ``n`` numbers, with
[`ComposableRecurrences.ntrace`](@ref) `(m, S)` declared as ``n S``.
A blockwise modifier gets the tuples of its group's values and state
entries, and `ntrace(m, S)` is ``n`` per group.
A modifier that keeps state has no default trace: a call with
`record = Trace()` is an `ArgumentError` without this method, and
`trace(::M, θ, v, s, v′, s′) = (s′,)` records the state after the step.
The method takes its arguments after the modifier untyped, allocates
nothing and writes nothing.
The reverse pass differentiates it with one forward-mode pass over
`(v, s, v′, s′, θ)`.

# Arguments
- `m`: the modifier.
- `θ`: its parameters at this stratum, or group, and time.
- `v`, `s`: the value and state before the step.
- `v′`, `s′`: the value and state after it.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
struct Smooth{A}
    a::A
end
CR.init(::Smooth, θ, history) = last(history)
function CR.step(::Smooth, θ, v, s)
    s′ = θ.a * s + (1 - θ.a) * v
    return s′, s′
end
CR.ntrace(::Smooth, S) = 2S
CR.trace(::Smooth, θ, v, s, v′, s′) = (s′, v - s′)
r = Recurrence([0.5, 0.5]; modifiers = (Smooth(0.5),))
run = r(2.0; history = [1.0, 2.0], stop = 3, record = CR.Trace())
only(run.trace)

# output

2×3 Matrix{Float64}:
 2.5  3.5  4.75
 0.5  1.0  1.25
```

## `trace_rows`

Return the names of a modifier's trace rows for `S` strata, or `nothing`.

A named tuple of row counts ``n_1, \dots, n_J``, in row order and summing
to [`ComposableRecurrences.ntrace`](@ref) ``n_r``,

```math
\sum_{j=1}^{J} n_j = n_r ,
```

makes a call return the trace as a named tuple of views of its matrix, one
per name; `nothing`, the default, returns one matrix.

# Arguments
- `m`: the modifier.
- `S`: the number of strata.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
P = [0.0 1.0 0.0; 1.0 0.0 0.0; 0.0 0.0 1.0]
m = CR.Allocate([1:2, 3:3], 10.0; imports = (0.2, P))
CR.trace_rows(m, 3)

# output

(pattern = 3, imports = 3)
```

## `tuple_blocks`

Return whether a modifier with [`ComposableRecurrences.blocks`](@ref) `(1, 1)`
receives and returns 1-tuples `(v,)` and `(s,)` in
[`ComposableRecurrences.init`](@ref), [`ComposableRecurrences.step`](@ref),
[`ComposableRecurrences.step_pullback`](@ref) and
[`ComposableRecurrences.trace`](@ref), instead of scalars.

The default is `false`.
Declare `ComposableRecurrences.tuple_blocks(::MyModifier) = true` for a
modifier type with several group shapes, so that one set of methods serves
them all.

# Arguments
- `m`: the modifier.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
CR.tuple_blocks(CR.Transform(clamp, 0.0, 1.0))

# output

false
```

## `window_sums`

Sum `x` over consecutive windows along dimension `dims`, the first from
time 1 and each later one from the time after the end before it,

```math
s_v = \sum_{t = e_{v - 1} + 1}^{e_v} x_t, \qquad e_0 = 0,
```

with ``e_v`` = `ends[v]` clamped to `0:n`, ``n`` the length of `x` along
`dims`.
A matrix gives its sums in place of dimension `dims`.
It is differentiable in `x`, with a reverse pass that adds each window's
cotangent to its times.

# Arguments
- `x`: a vector, or a matrix with time along `dims`.
- `ends`: the last time of each window; one not after the end before it
  gives an empty window, whose sum is zero, and the next window starts
  after it, so a time can fall in more than one window.
- `dims`: the dimension of `x` that is time; the last by default.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
daily = [1.0, 2.0, 3.0, 4.0, 5.0, 6.0]
CR.window_sums(daily, [2, 5, 5, 8])

# output

4-element Vector{Float64}:
  3.0
 12.0
  0.0
  6.0
```

Sum `x` along dimension `dims` over windows given by their first and last
times, which may leave gaps between them or overlap,

```math
s_v = \sum_{t = a_v}^{b_v} x_t,
```

with ``a_v`` = `starts[v]` and ``b_v`` = `stops[v]`, each window cut to the
times `1:n` of `x` along `dims`.
A matrix gives its sums in place of dimension `dims`.
It is differentiable in `x`.

# Arguments
- `x`: a vector, or a matrix with time along `dims`.
- `starts`: the first time of each window.
- `stops`: the last time of each window; one before its start gives an
  empty window, whose sum is zero.
- `dims`: the dimension of `x` that is time; the last by default.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
daily = [1.0, 2.0, 3.0, 4.0, 5.0, 6.0]
# A gap after the first window, then two windows that share day 5.
CR.window_sums(daily, [1, 4, 5], [2, 5, 7])

# output

3-element Vector{Float64}:
  3.0
  9.0
 11.0
```
