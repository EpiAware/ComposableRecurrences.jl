# [Reporting triangle, case reproduction number and expected descendants](@id tutorial-three-towns-forward)

This page computes three quantities indexed by the day of infection from one run of the model of [Three towns, step by step](@ref tutorial-three-towns):

- the reporting triangle, the expected reports by infection day and reporting delay, and its right-truncated form at a given day [Hohle2014](@cite);
- the case reproduction number, the expected number of infections caused by one infection on a given day [Wallinga2004, Fraser2007](@cite);
- the expected number of descendants of one infection on a given day, over all later generations.

The first is the terms of a [`Convolution`](@ref) before its sum over lags.
The second is the transpose of a convolution, a sum over later times.
The third is a [`Recurrence`](@ref) run backwards in time.

## Model and notation

Infections ``I_{t,i}`` in town ``i`` on day ``t`` follow a renewal equation with a coupling between towns and a finite susceptible pool, and reports ``C_{t,i}`` are a delayed share of infections:

```math
\begin{aligned}
p_{t,i} &= \sum_{j=1}^{3} K_{ij} \sum_{l=1}^{L} g_l \, I_{t-l,j}, \\
I_{t,i} &= S_{t-1,i} \big(1 - e^{-R_{t,i} \, p_{t,i} / N_i}\big), \qquad S_{t,i} = S_{t-1,i} - I_{t,i}, \\
C_{t,i} &= \rho \sum_{d=0}^{D} w_d \, I_{t-d,i}.
\end{aligned}
```

The generation interval distribution ``g_l`` has lags ``l = 1, \dots, L`` with ``L = 6``.
The coupling is ``K_{ij}``, the reproduction number in a fully susceptible population ``R_{t,i}`` and the population of town ``i`` ``N_i``.
The reporting delay distribution ``w_d`` has delays ``d = 0, \dots, D`` with ``D = 6``, and the reported share is ``\rho = 0.4``.
The run covers ``T = 75`` days.
The values of `gi`, `K`, `pop`, `seed`, `R`, `towns` and `T` are those of [Three towns, step by step](@ref tutorial-three-towns).

```@setup forward
using ComposableRecurrences
include(
    joinpath(pkgdir(ComposableRecurrences), "docs", "getting_started_model.jl")
)
```

```@example forward
using ComposableRecurrences
using ComposableRecurrences: Depletion, Pressure, Primary, contributions
using CairoMakie, AlgebraOfGraphics, DataFramesMeta
using ForwardDiff

CairoMakie.activate!(type = "png", px_per_unit = 2)

renewal = Recurrence(
    gi; coupling = K, modifiers = (Depletion(PerStratum(pop)),)
)
delay = Convolution([0.0, 0.1, 0.25, 0.3, 0.2, 0.1, 0.05])
ρ = 0.4
run = renewal(R; history = seed, record = Pressure())
infections = run.y
size(infections)
```

Two helpers draw every figure: one puts the rows of a matrix in a long table, and one draws lines from such a table.

```@example forward
# The rows of `x` as named series in a long table, with `days` as its times.
function long(x, names; days = axes(x, 2), name = :series)
    df = DataFrame(permutedims(x), names)
    df.day = collect(days)
    return stack(df, Not(:day); variable_name = name, value_name = :value)
end

# Lines of `:value` against `:day`, coloured by `colour`, with `kwargs`
# passed to the axis.
function lines_by(df, colour; col = nothing, kwargs...)
    by = col === nothing ? mapping(color = colour => "") :
        mapping(color = colour => "", col = col)
    plt = data(df) * mapping(:day, :value) * by * visual(Lines, linewidth = 2)
    return draw(plt; axis = (; kwargs...), figure = (size = (640, 300),))
end
nothing # hide
```

## [Reporting triangle](@id forward-table)

The expected number of reports in town ``i`` of infections on day ``s`` at delay ``d`` is

```math
n_{s,i,d} = \rho \, w_d \, I_{s,i}, \qquad d = 0, \dots, D,
```

and these reports are made on day ``s + d``.
The array ``n`` over infection day and delay is the reporting triangle used in nowcasting [Hohle2014](@cite).
The reports of day ``t`` are its sum over ``s + d = t``, ``C_{t,i} = \sum_d n_{t-d,i,d}``.

[`contributions`](@ref ComposableRecurrences.contributions) returns the terms of a convolution before the sum over lags.
With `indexing = Primary()` each column holds the terms of one input time, here an infection day, and `stop` is the last day on which a term may arrive.

```@example forward
# Expected reports by stratum, delay and infection day, for reports made up
# to day `stop`.
function reporting_triangle(delay, infections, ρ; stop = size(infections, 2))
    return contributions(
        delay, infections; gain = ρ, indexing = Primary(), stop
    )
end

# The sum of a triangle over delays: reports by stratum and infection day.
reported(triangle) = dropdims(sum(triangle; dims = 2); dims = 2)

triangle = reporting_triangle(delay, infections, ρ; stop = T + 6)
size(triangle)
```

With `stop = T + 6` every delay of every infection day is included, so each infection day's reports sum to ``\rho I_{s,i}``.

```@example forward
reported(triangle) ≈ ρ .* infections
```

```@example forward
cells = DataFrame(
    day = repeat(1:T; inner = 7), delay = repeat(0:6; outer = T),
    value = vec(triangle[1, :, :])
)
draw(
    data(cells) * mapping(:day, :delay, :value => "Expected reports") *
        visual(Heatmap);
    axis = (xlabel = "Infection day", ylabel = "Delay (days)"),
    figure = (size = (640, 300),)
)
```

In town A the largest cell is infection day 36, the day of peak infections, at a delay of 3 days, the mode of ``w``.

### Right truncation

At day ``\tau`` only the cells with ``s + d \le \tau`` have been observed.
The right-truncated triangle is the same call stopped at ``\tau``, in which a term that arrives after `stop` is zero.

```@example forward
τ = 40
truncated = reporting_triangle(delay, infections[:, 1:τ], ρ)
observed_share = reported(truncated) ./ (ρ .* infections[:, 1:τ])
round.(observed_share[1, 33:τ]; digits = 2)
```

The share of an infection day's reports observed by day ``\tau`` is ``\sum_{d=0}^{\tau - s} w_d``, the delay distribution function at ``\tau - s``.
It is 1 for infection days up to 34 and 0 for day 40, since ``w_0 = 0``.
It does not depend on the town, as the towns share one delay distribution.
It is also the transpose of the delay convolution applied to a series of ones, a sum over later days.

```@example forward
observed_share[1, :] ≈ delay'(ones(τ))
```

```@example forward
recent = 25:τ
lines_by(
    long(
        [ρ .* infections[1, recent] reported(truncated)[1, recent]]',
        ["All reports", "Observed by day 40"]; days = recent
    ),
    :series; xlabel = "Infection day", ylabel = "Expected reports, town A"
)
```

### A delay from a hazard by reporting day

Reporting delays are often modelled through a discrete-time hazard, the probability of a report at delay ``d`` given none before it, with effects of the day the report would be made [Hohle2014, Gunther2021](@cite).
With a baseline ``\beta_d`` by delay and an effect ``\eta_t`` of reporting day ``t``,

```math
h_{s,d} = \operatorname{logit}^{-1}\big(\beta_d + \eta_{s+d}\big),
\qquad
w_{s,d} = h_{s,d} \prod_{k=0}^{d-1} \big(1 - h_{s,k}\big),
\qquad
n_{s,i,d} = \rho \, w_{s,d} \, I_{s,i}.
```

The delay distribution ``w_{s,\cdot}`` now depends on the infection day ``s``.
[`Derived`](@ref ComposableRecurrences.Derived) computes the hazard from its two parts, [`Survival`](@ref ComposableRecurrences.Survival) the product, and [`Increments`](@ref ComposableRecurrences.Increments) the mass at each delay.
Here ``\eta_t = -1.5`` on days 6 and 7 of each week and 0 otherwise.

```@example forward
using ComposableRecurrences: Derived, Increments, Survival

inverse_logit(b, e) = 1 / (1 + exp(-(b + e)))

# The delay convolution whose hazard is a baseline by delay `β` plus an
# effect `η` of the reporting day.
function hazard_delay(β, η)
    hazard = Derived(inverse_logit, β, TimeVarying(η))
    mass = Increments(1 - Survival(hazard))
    return Convolution(TimeVarying(mass, Primary()))
end

β = [-3.0, -1.0, 0.0, 0.3, 0.3, 0.3, 0.3]
η = [mod1(t, 7) >= 6 ? -1.5 : 0.0 for t in 1:τ]
by_hazard = reporting_triangle(hazard_delay(β, η), infections[:, 1:τ], ρ)
size(by_hazard)
```

The effect ``\eta`` is given for days 1 to ``\tau`` only.
The truncated triangle needs no later value, since a term that arrives after ``\tau`` is not computed.

```@example forward
share = reported(by_hazard) ./ (ρ .* infections[:, 1:τ])
round.(share[1, 29:τ]; digits = 2)
```

```@example forward
cells = DataFrame(
    day = repeat(20:τ; inner = 7), delay = repeat(0:6; outer = τ - 19),
    value = vec(by_hazard[1, :, 20:τ])
)
draw(
    data(cells) * mapping(:day, :delay, :value => "Expected reports") *
        visual(Heatmap);
    axis = (xlabel = "Infection day", ylabel = "Delay (days)"),
    figure = (size = (640, 300),)
)
```

With every delay included, between 96% and 99% of an infection day's reports are made within six days, depending on the day of the week.
By day 40 the share observed is 0.94 for infection day 36, 0.65 for day 38 and 0.05 for day 40.

## [Case reproduction number](@id forward-sum)

The instantaneous reproduction number is the ratio of new infections to the infection pressure on the same day [Fraser2007, Cori2013](@cite).
In this model it is

```math
e_{t,i} = \frac{I_{t,i}}{p_{t,i}},
```

which is below ``R_{t,i}`` once the susceptible pool is depleted.
A call with `record = Pressure()` returns ``p_{t,i}`` beside the infections.

```@example forward
instantaneous = run.y ./ run.pressure
round.(instantaneous[:, [1, 36, 50, 75]]; digits = 2)
```

The case reproduction number is the expected number of infections caused by one infection on day ``s`` [Wallinga2004, Fraser2007](@cite).
An infection in town ``j`` on day ``s`` causes ``K_{ij} \, g_l \, e_{s+l,i}`` infections in town ``i`` on day ``s + l``, so

```math
R^c_{s,j} = \sum_{l=1}^{L} g_l \sum_{i=1}^{3} K_{ij} \, e_{s+l,i}.
```

The sum over ``i`` is the matrix product ``K^\top e``, and the sum over ``l`` reads later days, so it is the transpose of the convolution with ``g`` on lags ``1, \dots, L``.
The days after ``T`` are not in the run.
`tail` supplies them, here as the values of day ``T``.

```@example forward
# The transpose of the convolution with the generation interval on lags
# 1 to L: a sum over the L days after each day.
forward_sum(g) = Convolution(g; lags = 1:length(g))'

# The case reproduction number by stratum and infection day, from the
# instantaneous one, holding its last value after the last day.
function case_reproduction_number(g, K, instantaneous)
    x = K' * instantaneous
    return forward_sum(g)(x; tail = repeat(x[:, end], 1, length(g)))
end

case = case_reproduction_number(gi, K, instantaneous)
round.(case[:, [1, 36, 50, 75]]; digits = 2)
```

```@example forward
# A long table of `x` by town, labelled as the series `label`.
by_town(x, label) = @transform(long(x, towns; name = :town), :series = label)

lines_by(
    vcat(by_town(instantaneous, "Instantaneous"), by_town(case, "Case")),
    :series; col = :town, xlabel = "Day", ylabel = "Reproduction number"
)
```

The case reproduction number is the instantaneous one averaged over the following generation interval, whose mean is 3.4 days.
It falls below 1 on day 35 in town A, 49 in town B and 48 in town C, and the instantaneous reproduction number on days 38, 52 and 52.

## [Expected descendants](@id forward-recurrence)

Let ``Z_{s,j}`` be the expected number of infections up to day ``T`` that descend from one infection in town ``j`` on day ``s``, that infection included.
Each infection caused on day ``s + l`` in town ``i`` has ``Z_{s+l,i}`` descendants of its own, so

```math
Z_{s,j} = 1 + \sum_{l=1}^{L} g_l \sum_{i=1}^{3} K_{ij} \, e_{s+l,i} \, Z_{s+l,i},
\qquad Z_{s,j} = 0 \text{ for } s > T.
```

The value of ``Z`` on day ``s`` depends on its own values on later days, so it is a recurrence in decreasing ``s``.
With ``W_{s,i} = e_{s,i} Z_{s,i}``,

```math
W_{s,i} = e_{s,i} \sum_{m=1}^{3} K_{mi} \sum_{l=1}^{L} g_l \, W_{s+l,m} + e_{s,i},
\qquad
Z_{s,j} = 1 + \sum_{l=1}^{L} g_l \sum_{i=1}^{3} K_{ij} \, W_{s+l,i},
```

which is the form of a [`Recurrence`](@ref) with kernel ``g``, coupling ``K^\top``, gain ``e`` and add input ``e``, read at times ``s + l`` in place of ``s - l``.
[`reverse`](@ref Base.reverse(::Recurrence)) of a recurrence is that run.
Its `tail`, the values after the last day, is zero by default, which is the terminal condition above.

```@example forward
# Expected descendants by stratum and infection day, up to the last day.
function expected_descendants(g, K, instantaneous)
    backwards = reverse(Recurrence(g; coupling = transpose(K)))
    W = backwards(instantaneous; add = instantaneous)
    return 1 .+ forward_sum(g)(K' * W)
end

descendants = expected_descendants(gi, K, instantaneous)
round.(descendants[:, [1, 20, 40, 60, 75]]; digits = 1)
```

```@example forward
lines_by(
    long(descendants, towns), :series;
    xlabel = "Infection day", ylabel = "Expected descendants by day 75",
    yscale = log10
)
```

One infection on day 1 has 1,220 expected descendants by day 75 in town A, 12,669 in town B and 9,886 in town C.
An infection on day 75 has 1, itself.

The expected number of descendants is also a sensitivity.
With ``e`` held fixed the renewal equation is linear in an added infection ``a_{s,j}``, and ``Z_{s,j}`` is the derivative of the total number of infections with respect to ``a_{s,j}``.
The two computations agree:

```@example forward
linear = Recurrence(gi; coupling = K)
total(a) = sum(linear(instantaneous; history = seed, add = reshape(a, 3, T)))
reshape(ForwardDiff.gradient(total, zeros(3 * T)), 3, T) ≈ descendants
```

## References

```@bibliography
Pages = ["three-towns-forward.md"]
Canonical = false
```
