# Operators

This page gives the equations of a [step](/explanation/api-overview#overview-step) of each operator, the forms of a call and how a run reads its inputs, its history and its state. It is for a reader who needs the exact meaning of a call, and the [API overview](/explanation/api-overview#api-overview) defines the terms used.

```julia
using ComposableRecurrences
using ComposableRecurrences: exponential_history, Depletion, Resume,
    Pressure, Trace
using CairoMakie, AlgebraOfGraphics, DataFramesMeta

CairoMakie.activate!(type = "png", px_per_unit = 2)
small = (size = (600, 280),)
```

## A step

[`Recurrence`](/lib/public#ComposableRecurrences.Recurrence) and [`Convolution`](/lib/public#ComposableRecurrences.Convolution) compute their outputs one step at a time, with time the integer step $t$ counted from 1 in the model's [time unit](/tutorials/getting-started/time-units#time-units). Each of the series run side by side, such as one per town, is a stratum. A convolution has no coupling and no modifiers.

![One recurrence step and one convolution output](../assets/recurrence-step.svg)

A call runs from step `start` to step `stop`. For each step $t$ of that range, a recurrence computes

$$\begin{aligned}
p_t &= \sum_{l=1}^{L} k_l \, y_{t-l} \\
v_t &= \gamma_t \odot K_t \, p_t + a_t \\
y_t &= M_m \circ \dots \circ M_1 (v_t)
\end{aligned}$$

and a convolution computes

$$y_t = \gamma_t \odot \sum_{l=0}^{L-1} k_l \, x_{t-l} + a_t ,$$

where $y_t$ is the output, one entry per stratum, $x_t$ the input of a convolution and $p_t$ the weighted sum of past outputs. The kernel has weight $k_l$ on lag $l$ over $L$ lags, $K_t$ is the coupling, $\gamma_t$ the gain and $a_t$ the `add` input. The value before the modifiers $M_1, \dots, M_m$, which act in order, is $v_t$, and $\odot$ multiplies element by element. For a recurrence the `history` holds the outputs before `start`, and for a convolution the inputs before time 1. [Where the coupling acts](/explanation/shapes-and-couplings#explanation-coupling) writes the step stratum by stratum, and [Order](/explanation/modifiers#explanation-modifier-order) writes the modifiers' part.

## Building an operator

Each operator is built once from a kernel and then called like a function.

```julia
delay = Convolution([0.0, 0.1, 0.25, 0.3, 0.2, 0.1, 0.05])
delay([10.0, 20.0, 30.0])
```

```ansi
3-element Vector{Float64}:
 0.0
 1.0
 4.5
```

The output has one entry for each input time.

The constructors are [`Recurrence(kernel; lags, width, coupling, modifiers)`](/lib/public#ComposableRecurrences.Recurrence) and [`Convolution(kernel; lags, width, method)`](/lib/public#ComposableRecurrences.Convolution). `lags` and `width` apply when the kernel is a [delay distribution](/explanation/shapes-and-couplings#explanation-delays). The keyword `method` sets how a convolution sums its lags: [`Direct()`](/lib/public#ComposableRecurrences.Direct), the default, sums them one by one, and [`FFTMethod()`](/lib/public#ComposableRecurrences.FFTMethod) uses a fast Fourier transform, with the [FFTW extension](/extensions/fftw#extension-fftw) loaded.

>
> An operator, modifier or shape wrapper displays in the REPL as one line with its size and parts, such as `Convolution(7 lags)` for `delay`. `repr` and `string` keep the constructor form.
>

## Calls

A recurrence `renewal` takes its gain first, and a convolution `delay` takes its input first and its gain as a keyword.

| Call                                                                                                                          | Returns                                                                                                              |
|:----------------------------------------------------------------------------------------------------------------------------- |:-------------------------------------------------------------------------------------------------------------------- |
| [`renewal(gain; history, add, start, stop)`](/lib/public#ComposableRecurrences.Recurrence)                                    | the run, a vector or strata × time                                                                                   |
| [`delay(x; gain, add, history, start, stop)`](/lib/public#ComposableRecurrences.Convolution)                                  | an array shaped like `x`                                                                                             |
| [`renewal(gain; history, record = (Resume(), Pressure(), Trace()))`](/lib/public#ComposableRecurrences.Recurrence)            | `(; y, state, pressure, trace)`, with the `State` to [resume from](/explanation/operators#explanation-history-state) |
| [`ComposableRecurrences.advance!(renewal, state, gain; add, stop, record)`](/lib/public#ComposableRecurrences.advance!)       | `(; y, state)` as `renewal(gain; state, record = Resume())` returns, run in the buffer of `state`, which it uses up  |
| [`ComposableRecurrences.contributions(delay, x; ...)`](/lib/public#ComposableRecurrences.contributions)                       | each lag's term before the sum, with a column per output time                                                        |
| [`ComposableRecurrences.contributions(delay, x; indexing = Primary(), ...)`](/lib/public#ComposableRecurrences.contributions) | the same terms with a column per input time, zero where they arrive after `stop`                                     |
| [`ComposableRecurrences.contributions(K; start, stop)`](/lib/public#ComposableRecurrences.contributions)                      | the entries of a table `K` held by input time, cut at `stop` as those terms are                                      |
| [`delay'(x; tail, start, stop)`](/lib/internals#Base.transpose-Tuple{Convolution})                                            | the transpose, which reads `x` forward from each time                                                                |
| [`reverse(renewal)(gain; tail, add, start, stop, record)`](/lib/internals#Base.reverse-Tuple{Recurrence})                     | the run backwards in time, each output from the outputs after it                                                     |
| [`ComposableRecurrences.growth(renewal, gain; at)`](/lib/public#ComposableRecurrences.growth)                                 | `(; rate, profile)`, the rate and the profile over strata of the exponential history the step continues              |
| [`ComposableRecurrences.growth_gain(renewal, rate; at)`](/lib/public#ComposableRecurrences.growth_gain)                       | the scale of the gain at which the recurrence grows at `rate`                                                        |
| [`pressure(renewal, y; history, start)`](/lib/public#ComposableRecurrences.pressure)                                          | $K_t p_t$ recomputed from `y`; `y` over it is the gain as run                                                        |
| [`ComposableRecurrences.window_sums(y, ends; dims)`](/lib/public#ComposableRecurrences.window_sums)                           | the sums of `y` over windows ending at `ends`                                                                        |
| [`ComposableRecurrences.window_sums(y, starts, stops; dims)`](/lib/public#ComposableRecurrences.window_sums)                  | the sums of `y` over windows from `starts` to `stops`, which may leave gaps or overlap                               |
| [`ComposableRecurrences.kernel_weights(TimeVarying(w, Primary()), n)`](/lib/public#ComposableRecurrences.kernel_weights)      | the weights a computed kernel `w` gives cohorts 1 to `n`                                                             |

The keyword `stop` defaults to the common length of the time-indexed inputs, and inputs of different lengths without a `stop` are an error. Without a gain, a recurrence takes a gain of 1. A call's `record` takes the markers [`Resume()`](/lib/public#ComposableRecurrences.Resume), [`Pressure()`](/lib/public#ComposableRecurrences.Pressure) and [`Trace()`](/lib/public#ComposableRecurrences.Trace), alone or in a tuple. The call then returns `y` and a field for each marker, always in the order `state`, `pressure`, `trace`. The field `pressure` is the pressure of each step, shaped like `y`. The field `trace` holds one matrix per modifier that records something, with a column per step. A modifier whose state never changes records nothing and is left out. Pass the modifiers as a named tuple, as `modifiers = (; pool, imports)`, and `trace` is keyed by those names, as `trace.pool`.

```julia
pool = Depletion(100.0)
named = Recurrence([0.2, 0.5, 0.3]; modifiers = (; pool))
out = named(fill(1.3, 10); history = ones(3), record = (Pressure(), Trace()))
size(out.trace.pool), size(out.pressure)
```

```ansi
((3, 10), (10,))
```

The trace is read by the name `pool`, and both fields have an entry for each of the 10 steps.

>
> An operator can be built inside a model, once for each draw of its parameters. Its constructor's checks read only types, so building it adds no measurable cost to a call or a gradient. A draw that makes a checked value NaN, such as a share or a pool's start, passes the call's checks and gives a NaN output, so a sampler can reject it. A part the call does not ask for is neither built nor differentiated, and the return type follows from the types of the arguments.
>

The transpose sums forward in time from each $t$. For a reporting delay $w_l$ over $L_w$ lags and data up to time $T$, the share of the infections at time $t$ reported by $T$ is

$$c_t = \sum_{l=0}^{\min(L_w, T - t + 1) - 1} w_l ,$$

and `delay'(ones(T))` returns $c_1, \dots, c_T$. For a delay whose weights sum to 1, it is 1 up to $T - L_w + 1$ and falls to $w_0$ at $T$.

## A recurrence is a convolution of its own outputs

A recurrence reads its own past outputs, so a recurrence with kernel $k$ is a convolution of its outputs with $k$ shifted by one lag, times the gain $\gamma_t$:

$$y_t = \gamma_t \sum_{l=1}^{L} k_l \, y_{t-l} = \gamma_t \sum_{l=0}^{L} \tilde k_l \, y_{t-l},
\qquad \tilde k = (0, k_1, \dots, k_L),$$

where $y_t$ is the output at time $t$, $k_l$ the kernel weight on lag $l$, and $\tilde k$ the convolution kernel `vcat(0, k)`. Without [`same_day`](/explanation/operators#explanation-same-step), a recurrence's value cannot depend on itself in the same step, so its first weight is on the previous value. A convolution can weight the input at the current time, as a reporting delay of zero does. Both are written as the quantity is usually written, so a generation interval or a delay goes in unchanged.

```julia
k = [0.2, 0.5, 0.3]
gain = [1.3, 1.2, 1.0, 0.9]
seed = [1.0, 1.0, 1.0]
y = Recurrence(k)(gain; history = seed)
p = Convolution(vcat(0, k))(y; history = seed)
round.(y ./ p; digits = 2)
```

```ansi
4-element Vector{Float64}:
 1.3
 1.2
 1.0
 0.9
```

The outputs over their weighted sum are the gain the run was given. The same identity recovers any quantity inside a step from the outputs. An operator returns its outputs and what `record` asks for, and any other intermediate is recomputed in this way.

## The same step

A step reads earlier outputs only, so an infection cannot lead to another within the day. With a short generation time that biases the reproduction number. `same_day` gives the kernel a weight $w_0$ on lag 0, and the step solves for its own output:

$$y_t = \gamma_t \left( w_0\, y_t + p_t \right) + a_t
\quad \Rightarrow \quad
y_t = \frac{\gamma_t\, p_t + a_t}{1 - \gamma_t w_0}.$$

```julia
delay = [0.2, 0.5, 0.3]                 # masses on lags 0, 1 and 2
daily = Recurrence(delay[2:end]; same_day = delay[1])
dropped = Recurrence(delay[2:end])
number(r) = round(ComposableRecurrences.growth_gain(r, 0.1); digits = 2)
number(daily), number(dropped)
```

```ansi
(1.11, 1.43)
```

Infections growing at 0.1 a day imply a reproduction number of 1.11, and one of 1.43 when the cases of the same day are left out.
- The kernel still starts at lag 1 and nothing is rescaled, so $w_0$ and the kernel together hold the whole delay.

- $w_0$ is a [parameter](/lib/public#ComposableRecurrences.param), so it can vary by stratum and time.

- Added values $a_t$ lead to more within their own step too.

- [`pressure`](/lib/public#ComposableRecurrences.pressure) and [`growth`](/lib/public#ComposableRecurrences.growth) include the weight.

- When $\gamma_t w_0$ is one or more, each case leads to at least one more within the step, without end, and the output is a number over `1e150`. A shorter step gives a smaller $w_0$.

A recurrence built from [a delay](/explanation/shapes-and-couplings#explanation-delays) takes $w_0$ from the delay's mass on lag 0.

With a coupling $K$ or modifiers $M$ the output is the fixed point of the whole step,

$$y_t = M\big(\gamma_t \odot K_t (p_t + w_0 \odot y_t) + a_t\big).$$

A pool that runs low then limits the cases of the same step too, and the output stays finite whatever $\gamma_t w_0$ is.

An amount $\epsilon$ that a modifier adds leads to more within the step too, so without a coupling it moves the output by $\epsilon / (1 - \gamma_t w_0)$. Noise is spread wider in the same way. Declare [`aftersolve`](/lib/public#ComposableRecurrences.aftersolve) for a noise modifier's type to add the noise once to the solved value instead. Every modifier after it then acts on the noisy value too, so a pool placed there loses what the noise made of the cases.

The output is solved for at each step to a relative error of about `1e-8`. For one series or up to four strata that mix, a run takes about twice as long as one without $w_0$. Five to eight take about 2 to 4 times as long, and more take about 4 to 10 times. A generation time that starts at lag 1 has no $w_0$ and avoids the cost.

### Where the first cases go

A run takes the cases of a step to be spread evenly over it, and so are those in `history`. Cases that all start at time 0, as the initial infections of a compartmental model do, lead to others sooner. Give the cases they cause as `add` in place of a history, from the delay's own distribution:

```julia
using CensoredDistributions, Distributions
generation, R, first_cases = Exponential(4.0), 2.0, 5.0
caused = first_cases .* diff(cdf.(generation, 0:10))
masses = ComposableRecurrences.delay_masses(generation, 10)
renewal = Recurrence(masses[2:end]; same_day = masses[1])
round.(renewal(R; add = R .* caused)[1:5]; digits = 2)
```

```ansi
5-element Vector{Float64}:
 2.87
 3.7
 4.76
 6.13
 7.9
```

This was compared with a continuous-time SIR model of 1000 people, with $R = 2$ and a mean generation time of 4 days. The largest daily gap is 1.3% of the peak with the first cases at time 0, and 3.8% with them in `history`. Without the weight on lag 0 it is about 60% either way.

## Time base

Every time-indexed input is read at absolute time $t$, counted from 1. This holds for `gain`, `add`, a convolution's `x` and every [`TimeVarying`](/lib/public#ComposableRecurrences.TimeVarying) kernel, coupling or parameter. Every time-indexed input must cover `stop`. `start` and `stop` choose which times are computed, not how the inputs are read. A run over a window of longer time-varying inputs therefore needs no slicing: the inputs are passed whole with `start` and `stop` set. A call from `start = 4` reads `gain[4]` at its first step, and the output has `stop - start + 1` entries. With $h_{t}$ the history value at time $t$, that first step is

$$y_4 = \gamma_4 \sum_{l=1}^{3} k_l \, h_{4-l}.$$

```julia
gain = collect(range(1.5, 0.8; length = 10))
r = Recurrence(k)
y_late = r(gain; history = seed, start = 4)
length(y_late)
```

```ansi
7
```

A resumed call, a later `start` and a forecast past the data all read the same column for the same time, so a series built in sections equals one built whole.

## History and state

The `history` holds the values before `start`, oldest first. The recursion reads the last $D$ of them, with $D$ at least $L$ and at least the [`depth`](/lib/internals#ComposableRecurrences.depth) of each part, and zeros stand for any that are missing. Without a history the run starts from zeros, so it needs an `add` input or a modifier that adds values. A recurrence with none of the three is an error, as every output would be zero. A single seed day is then a run in which nothing came before it. A delay is the same: with no history, its first outputs count nothing from before time 1. Reports expected in the first days are too low if infections had already begun, so pass the earlier infections as the `history`.

>
> The strata of a history are those of a strata × time input, or else those of one group of the first modifier whose groups hold more than one value. A `Depletion` whose flows move between named pools is such a modifier. For a single stratum a number is one value before `start`, so `history = 1.0` is `history = [1.0]`. A vector is the values of one series, so one value before `start` for each of $S$ strata is `history = PerStratum(x)`, which is `history = reshape(x, S, 1)`. A modifier's `Init` reads the whole history, so a modifier can set its starting state from more than $L$ values.
>

A [`State`](/lib/public#ComposableRecurrences.State) holds everything the next step reads: the last $D$ outputs, the state of each modifier and the next time. $D$ is the depth of the run's buffer, at least the $L$ lags of the kernel. A call that resumes from a `State` therefore returns the values that one call over both ranges returns, which is how a forecast continues a run.

```julia
modifiers = (Depletion(50.0; pools = (S = 50.0 - sum(seed),)),)
r = Recurrence(k; modifiers)
fit, state = r(fill(1.6, 20); history = seed, stop = 12, record = Resume())
forecast = r(fill(1.6, 20); state)

@chain DataFrame(
    day = 1:20, count = vcat(fit, forecast),
    part = [fill("fit", 12); fill("forecast", 8)]
) begin
    data(_) * mapping(:day, :count, color = :part => "") *
        visual(ScatterLines, linewidth = 2)
    draw(_; axis = (xlabel = "Day", ylabel = "Infections"), figure = small)
end
```

![](kslbfsu.png){width=600px height=280px}

The pool in the `State` carries the depletion over, so the forecast starts from the pool the fit left. A modifier parameter read from past outputs, [`Recent`](/lib/public#ComposableRecurrences.Recent), deepens the window past $L$, and the `State` keeps the deeper window.

A run in chunks, each resumed from the state the one before returned, is the single run. For a run $Y_{t_0:t_1}(h)$ from the history $h$ over the times $t_0$ to $t_1$, and cuts $t_0 \le a < b < t_1$,

$$Y_{t_0:t_1}(h) = \big[\, Y_{t_0:a}(h),\ Y_{a+1:b}(\mathrm{state}_a),\ Y_{b+1:t_1}(\mathrm{state}_b) \,\big],$$

where $\mathrm{state}_a$ is the state the chunk ending at $a$ returns and the brackets join along time. This holds for the outputs, the pressure, the traces, the last state and their gradients, on host and device arrays. Each chunk reads its inputs at [absolute times](/explanation/operators#explanation-time-base), so it takes the inputs of the single run and its own `stop`. An input for one chunk alone, such as the noise of one step, is a number or a `PerStratum` parameter. A call with `stop = start - 1` runs no step and returns the state it starts from, the first state of a stepwise loop.

Between chunks, [`select(state, strata)`](/lib/public#ComposableRecurrences.select) returns the state whose stratum $i$ is stratum $r_i$ = `strata[i]` of the one given:

$$y'_{t,i} = y_{t,r_i}, \qquad s'_{i} = s_{r_i},$$

where $y_t$ are the last outputs the state holds and $s$ each modifier's state. A stratum may be dropped, repeated or moved. The strata of a [group](/lib/public#ComposableRecurrences.blocks) share one state, so they are selected together, value by value. With `each = n`, `strata` names blocks of $n$ consecutive strata. `vcat(state, more...)` joins states at the same time along the strata, so a selection can read from several.

```julia
using ComposableRecurrences: select
pool = Depletion(PerStratum([50.0, 80.0, 60.0]))
r = Recurrence(k; modifiers = (pool,))
R = fill(1.6, 3, 20)
first_part = r(R; history = ones(3, 3), stop = 12, record = Resume())
kept = [3, 1]
r_kept = Recurrence(k; modifiers = (Depletion(PerStratum([60.0, 50.0])),))
rest = r_kept(R[kept, :]; state = select(first_part.state, kept))
size(rest)
```

```ansi
(2, 8)
```

The run goes on with the third stratum and then the first, each from its own outputs and pool.

A method that keeps its own state vector, such as a filter from another package, reads a `State` as one vector and builds one back. The vector [`vec(state)`](/lib/internals#Base.vec-Tuple{ComposableRecurrences.State}) holds each stratum's outputs, oldest first, then each modifier's state. The call [`State(like, x; t)`](/lib/public#ComposableRecurrences.State) returns the state of that shape whose next step is at time `t`. Time is absolute in every call and the vector holds none, so the method passes it.

```julia
state = first_part.state
x = vec(state)
again = ComposableRecurrences.State(state, x; t = state.t)
length(x), again.t
```

```ansi
(12, 13)
```

A resumed call leaves the state it is given as it was: it copies the state's outputs into a new buffer, runs there and returns a new state. The call [`advance!(r, state, gain)`](/lib/public#ComposableRecurrences.advance!) runs the same steps in the buffer the state already has and returns the same outputs and state. A loop of single steps then copies no history. The state passed is used up, and the loop carries on from the one returned.

```julia
using ComposableRecurrences: advance!
function stepwise(r, R, state, n)
    y = zeros(size(R, 1), n)
    for t in 1:n
        out = advance!(r, state, R)
        y[:, t] = out.y
        state = out.state
    end
    return y, state
end
start = r(R; history = ones(3, 3), stop = 0, record = Resume()).state
y, last_state = stepwise(r, R, start, 20)
last_state.t
```

```ansi
21
```

[Particle filtering of a renewal model with LowLevelParticleFilters.jl](/tutorials/forecasting-and-fitting/particle-filter#tutorial-particle-filter) runs a particle filter on a recurrence, a particle at a time and with the particles as strata.

## Seeding

A recurrence needs values before its first step, in one of two places.
- Before time 1, as `history` with `start = 1`. The run starts at time 1, so the gain and other inputs cover the run only.

- At times 1 to $m$, as `history` with `start = m + 1`. The inputs then cover the seed times too, which a [`Primary`](/lib/public#ComposableRecurrences.Primary) kernel needs, since only times from 1 have a column.

[`exponential_history`](/lib/public#ComposableRecurrences.exponential_history) builds a seed that grows at a fixed rate, as at the start of an epidemic. Given the recurrence and its gain it takes the rate the first gain implies, which [`growth`](/lib/public#ComposableRecurrences.growth) finds, and shares a total between strata that mix. Its `n` makes the seed longer than the kernel, for a delay on the same series that has more lags. A seed drawn from a finite pool should leave the pool smaller; the `pools` keyword of [`Depletion`](/lib/public#ComposableRecurrences.Depletion) does this.

```julia
gain = fill(1.2, 13)
seed = exponential_history(2.0, Recurrence(k), gain)
before = Recurrence(k)(gain[4:end]; history = seed)
after = Recurrence(k)(gain; history = seed, start = 4)
length(before), length(after)
```

```ansi
(10, 10)
```

The two placements give the same run whenever the inputs over the seed times are not read.

## What a call returns

A recurrence returns the run alone, from `start` to `stop`. With `include_history = true` it returns the seed followed by the run, which is the whole series a later operator should see. The pressure and each trace then have zero columns over the seed, so they share the output's times, and the returned state is unchanged. It needs `history`, not `state`. A view passed as the history is differentiable on every backend.

```julia
whole = Recurrence(k)(gain; history = seed, include_history = true)
length(gain), length(whole)
```

```ansi
(13, 16)
```

A convolution's `history` holds inputs before time 1, which it reads but does not return.

A delay after a recurrence therefore takes the seed as its own history, and a reporting share or a weekday effect as its `gain`.

```julia
delay = Convolution([0.1, 0.4, 0.3, 0.2])
infections = Recurrence(k)(gain; history = seed)
reports = delay(infections; history = seed)

@chain DataFrame(
    day = repeat(1:13, 2), count = vcat(infections, reports),
    series = repeat(["infections", "reports"], inner = 13)
) begin
    data(_) * mapping(:day, :count, color = :series => "") *
        visual(Lines, linewidth = 2)
    draw(_; axis = (xlabel = "Day", ylabel = "Daily count"), figure = small)
end
```

![](pbswlbd.png){width=600px height=280px}

When the reports should cover the seed times too, pass the delay the run with its seed in front.

## Output number type

The output's number type is the promotion of the number types of every input and field. So Float32 inputs give a Float32 output, and dual numbers pass through any slot.

>
> With integer and `Bool` inputs and fields alone and no modifiers, the output keeps that integer type promoted with `Int`. A signed or `Bool` running total then has the eltype that `cumsum` gives. Otherwise it is the float type. A user coupling whose pressure is not an integer needs a float input.
>

>
> A call takes one of several loops, chosen from its kernel, coupling, modifiers and number of strata, and they add the same terms in different orders. A stratum computed alone and the same stratum computed among others therefore agree to rounding, a relative difference of about $10^{-15}$ in `Float64`, and not bit for bit.
>

## Time-series processes

A time-series process, such as a random walk or an autoregression, builds a series from innovations $\epsilon_t$. Each is a recurrence or a convolution: a recurrence takes the innovations as `add`, and a convolution as its input. As a latent process, one that is not observed, it can drive a gain, such as the reproduction number through its logarithm.

```julia
ϵ = [0.5, -0.25, 0.125, 0.25, -0.5]
Recurrence([1.0])(; history = [0.0], add = ϵ)
```

```ansi
5-element Vector{Float64}:
 0.5
 0.25
 0.375
 0.625
 0.125
```

The output is the running sum of `ϵ`, a random walk from 0.

| Process                                                  | Maths                                                       | Code                                                            |
|:-------------------------------------------------------- |:----------------------------------------------------------- |:--------------------------------------------------------------- |
| Random walk                                              | $z_t = z_{t-1} + \epsilon_t$                                | `Recurrence([1.0])(; history = [z0], add = ϵ)`                  |
| Autoregression, AR(p)                                    | $z_t = \sum_{l=1}^{p} \phi_l z_{t-l} + \epsilon_t$          | `Recurrence(φ)(; history, add = ϵ)`                             |
| Autoregression with a coefficient that changes over time | $z_t = \phi_t z_{t-1} + \epsilon_t$                         | `Recurrence(TimeVarying(reshape(φ, 1, :)))(; history, add = ϵ)` |
| Moving average, MA(q)                                    | $z_t = \epsilon_t + \sum_{l=1}^{q} \theta_l \epsilon_{t-l}$ | `Convolution(vcat(1, θ))(ϵ)`                                    |

These calls have no gain, and the run is as long as `ϵ`. `reshape(φ, 1, :)` makes a kernel of one lag with a column per step. A recurrence's own weighted sum $p_t$ is a convolution of its outputs too, as [above](/explanation/operators#explanation-lag-origin) shows.
