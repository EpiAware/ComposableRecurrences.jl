# [Three towns, by infection day](@id tutorial-three-towns-forward)

[Three towns, step by step](@ref tutorial-three-towns) sums by the day things happen: infections on day ``t`` from earlier infections, and reports on day ``t`` from earlier infections.
This page reads the same run by the day of the infection.
It keeps the terms of the reporting delay as a table, sums the reproduction number forward from each infection day, and runs a recurrence backwards in time for the descendants of each infection.

```@setup forward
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

# The rows of `x` as named series in a long table, one row per day.
long(x, names; name = :town) = @chain DataFrame(permutedims(x), names) begin
    @transform(:day = 1:size(x, 2))
    stack(Not(:day); variable_name = name, value_name = :count)
end
small = (size = (600, 280),)
nothing # hide
```

The model is the finished one of that page, with `gi`, `K`, `pop`, `seed`, `R`, `towns` and `T` as defined there.

```@example forward
renewal = Recurrence(gi; coupling = K, modifiers = (Depletion(PerStratum(pop)),))
delay = Convolution([0.0, 0.1, 0.25, 0.3, 0.2, 0.1, 0.05])
infections = renewal(R; history = seed)
size(infections)
```

## [Reports by infection day and delay](@id forward-table)

A share ``\rho`` of the infections of day ``s`` is reported, each report after its own delay.
The reports of town ``i`` from infection day ``s`` at delay ``d`` are

```math
n_{s,i,d} = \rho \, w_d \, I_{s,i}, \qquad d = 0, \dots, L_w - 1,
```

and they arrive on day ``s + d``.
The reports of day ``t`` are the sum of this table along ``s + d = t``, which is what `delay(infections; gain = 0.4)` returns.
[`contributions`](@ref ComposableRecurrences.contributions) returns the table before the sum.
With `indexing = Primary()` each column is an infection day, and `stop = T + 6` keeps the reports that arrive up to six days after the last infection day.

```@example forward
table = contributions(
    delay, infections; gain = 0.4, indexing = Primary(), stop = T + 6
)
size(table)
```

The table is towns × delays × infection days.
Each infection day's reports sum to ``\rho`` times its infections, as the delay's weights sum to one.

```@example forward
dropdims(sum(table; dims = 2); dims = 2) ≈ 0.4 .* infections
```

```@example forward
@chain DataFrame(
    day = repeat(1:T; inner = 7), delay = repeat(0:6; outer = T),
    count = vec(table[1, :, :])
) begin
    data(_) * mapping(:day, :delay, :count => "Reports") * visual(Heatmap)
    draw(
        _; axis = (xlabel = "Infection day", ylabel = "Delay (days)"),
        figure = small
    )
end
```

Town A's reports are largest for infections around day 36, its peak, and at a delay of three days, the delay's largest weight.

### Cut at the present day

On day 40 the reports with ``s + d > 40`` have not arrived.
A call that stops on day 40 leaves them out: `stop` defaults to the length of the input, and a term that arrives after `stop` is zero.

```@example forward
present = 40
seen = contributions(
    delay, infections[:, 1:present]; gain = 0.4, indexing = Primary()
)
so_far = dropdims(sum(seen; dims = 2); dims = 2)
eventual = 0.4 .* infections[:, 1:present]
round.(so_far[1, 33:40] ./ eventual[1, 33:40]; digits = 2)
```

Summing the cut table over delays gives the reports so far for each infection day.
Infections up to day 34 are fully reported by day 40, and none of day 40's are, as the delay has no weight on lag 0.

```@example forward
@chain long(
    [eventual[1, 25:present] so_far[1, 25:present]]',
    ["All reports", "Reported by day 40"]; name = :series
) begin
    @transform(:day = :day .+ 24)
    data(_) * mapping(:day, :count, color = :series => "") *
        visual(Lines, linewidth = 2)
    draw(
        _; axis = (xlabel = "Infection day", ylabel = "Reports, town A"),
        figure = small
    )
end
```

The reported share of each infection day is the same in every town, as the towns share one delay.
It is the [transpose](@ref Base.transpose(::Convolution)) of the delay applied to a series of ones, a sum that reads forward from each day.

```@example forward
so_far[1, :] ./ eventual[1, :] ≈ delay'(ones(present))
```

## [A forward sum: the case reproduction number](@id forward-sum)

The reproduction number ``R_{t,i}`` of the model is its gain before depletion.
The number each infection passes on is lower, as the susceptible pool runs down.
A call with `record = Pressure()` also returns the pressure ``p_{t,i} = \sum_j K_{ij} \sum_l g_l I_{t-l,j}`` that each day drew against, so the reproduction number as run is

```math
e_{t,i} = \frac{I_{t,i}}{p_{t,i}}.
```

```@example forward
run = renewal(R; history = seed, record = Pressure())
effective = run.y ./ run.pressure
round.(effective[:, [1, 36, 50, 75]]; digits = 2)
```

``e_{t,i}`` belongs to the day infections happen.
An infection in town ``j`` on day ``s`` causes ``K_{ij} \, g_l \, e_{s+l,i}`` infections in town ``i`` on day ``s + l``, so the number it causes in all is

```math
R^c_{s,j} = \sum_{l=1}^{L} g_l \sum_{i=1}^{3} K_{ij} \, e_{s+l,i},
```

the case reproduction number.
It is a sum over later days, so it is the transpose of a convolution.
The inner sum maps the towns that are infected to the town that infects, and is the matrix product `K' * effective`.
The generation interval starts at lag 1, so its convolution kernel has a zero on lag 0.
The days after day 75 are not in the run, and `tail` holds them at the last day's values.

```@example forward
forward = Convolution(vcat(0, gi))'
passed_on = K' * effective
case_R = forward(passed_on; tail = repeat(passed_on[:, end], 1, 6))
round.(case_R[:, [1, 36, 50, 75]]; digits = 2)
```

```@example forward
@chain [("As run", effective), ("Case", case_R)] begin
    map(((series, x),) -> @transform(long(x, towns), :series = series), _)
    reduce(vcat, _)
    data(_) * mapping(:day, :count, color = :series => "", col = :town) *
        visual(Lines, linewidth = 2)
    draw(_; axis = (xlabel = "Day", ylabel = "Reproduction number"))
end
```

The case reproduction number falls about three days before the one as run, as the mean generation interval is 3.4 days.
In town A it is below one from day 35, and the one as run from day 38.
In towns B and C it starts to fall before the intervention on day 50, because the infections of those days are passed on after it.

## [A recurrence backwards in time: descendants](@id forward-recurrence)

The case reproduction number counts the infections one infection causes directly.
Those infections cause more.
The expected number of infections that descend from one infection in town ``j`` on day ``s``, itself included, reads its own later values:

```math
Z_{s,j} = 1 + \sum_{l=1}^{L} g_l \sum_{i=1}^{3} K_{ij} \, e_{s+l,i} \, Z_{s+l,i}.
```

This is a recurrence that runs from the last day to the first.
With ``W_{s,i} = e_{s,i} Z_{s,i}`` it has the form of a [`Recurrence`](@ref), with the gain and the add input both ``e_{s,i}`` and the coupling transposed:

```math
W_{s,i} = e_{s,i} \sum_{m=1}^{3} K_{mi} \sum_{l=1}^{L} g_l \, W_{s+l,m} + e_{s,i},
\qquad
Z_{s,j} = 1 + \sum_{l=1}^{L} g_l \sum_{i=1}^{3} K_{ij} \, W_{s+l,i}.
```

[`reverse`](@ref Base.reverse(::Recurrence)) of a recurrence runs it backwards in time.
Its inputs and outputs keep their days, and each day reads the days after it.
Without a `tail` the days after day 75 are zero, so ``Z`` counts descendants up to day 75.

```@example forward
backwards = reverse(Recurrence(gi; coupling = transpose(K)))
W = backwards(effective; add = effective)
Z = 1 .+ forward(K' * W)
round.(Z[:, [1, 20, 40, 60, 75]]; digits = 1)
```

```@example forward
@chain long(Z, towns) begin
    data(_) * mapping(:day, :count, color = :town => "Town") *
        visual(Lines, linewidth = 2)
    draw(
        _; axis = (
            xlabel = "Infection day", ylabel = "Descendants by day 75",
            yscale = log10,
        ),
        figure = small
    )
end
```

One infection on day 1 has about 1,200 descendants by day 75 in town A, and about 12,700 in town B, whose susceptible pool lasts longer.
An infection on day 75 has only itself.

The same numbers are a gradient.
With the reproduction numbers as run held fixed, the renewal is linear in an added infection, and ``Z_{s,j}`` is the derivative of all infections with respect to one added in town ``j`` on day ``s``.

```@example forward
linear = Recurrence(gi; coupling = K)
total(a) = sum(linear(effective; history = seed, add = reshape(a, 3, T)))
reshape(ForwardDiff.gradient(total, zeros(3 * T)), 3, T) ≈ Z
```

A reversed recurrence takes the modifiers of a forward one.
The [extinction probability of a branching process](@ref domain-branching) from each day, for example, is a reversed recurrence with a [`Transform`](@ref ComposableRecurrences.Transform) that applies the offspring generating function.
