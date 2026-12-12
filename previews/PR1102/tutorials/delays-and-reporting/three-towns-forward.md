# Reporting triangle, case reproduction number and expected descendants

This page is for a user who wants quantities indexed by the day of infection, such as for nowcasting or for reporting the case reproduction number. It computes three of them from one run of the model of [Three towns, step by step](/tutorials/getting-started/three-towns#tutorial-three-towns), which you should read first.
- the reporting triangle, the expected reports by infection day and reporting delay, and its right-truncated form at a given day [[5](/reference/references#Hohle2014)];

- the case reproduction number, the expected number of infections caused by one infection on a given day [[1](/reference/references#Fraser2007), [6](/reference/references#Wallinga2004)];

- the expected number of descendants of one infection on a given day, over all later generations.

The first is the terms of a [`Convolution`](/lib/public#ComposableRecurrences.Convolution) before its sum over lags. The second is the transpose of a convolution, a sum over later times. The third is a [`Recurrence`](/lib/public#ComposableRecurrences.Recurrence) run backwards in time.

## Model and notation

Infections $I_{t,i}$ in town $i$ on day $t$ follow a renewal equation with a coupling between towns and a finite susceptible pool. Reports $C_{t,i}$ are a delayed share of infections.

$$\begin{aligned}
p_{t,i} &= \sum_{j=1}^{3} K_{ij} \sum_{l=1}^{L} g_l \, I_{t-l,j}, \\
I_{t,i} &= S_{t-1,i} \big(1 - e^{-R_{t,i} \, p_{t,i} / N_i}\big), \qquad S_{t,i} = S_{t-1,i} - I_{t,i}, \\
C_{t,i} &= \rho \sum_{d=0}^{D} w_d \, I_{t-d,i}.
\end{aligned}$$

The generation interval distribution $g_l$ has lags $l = 1, \dots, L$ with $L = 6$. The coupling is $K_{ij}$, the reproduction number in a fully susceptible population $R_{t,i}$ and the population of town $i$ $N_i$. The reporting delay distribution $w_d$ has delays $d = 0, \dots, D$ with $D = 6$, and the reported share is $\rho = 0.4$. The run covers $T = 75$ days. The values of `gi`, `K`, `pop`, `seed`, `R`, `towns` and `T` are those of [Three towns, step by step](/tutorials/getting-started/three-towns#tutorial-three-towns).

```julia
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

```ansi
(3, 75)
```

Two helpers draw every figure. One puts the rows of a matrix in a long table, and one draws lines from such a table.

```julia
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
```

## Reporting triangle

The expected number of reports in town $i$ of infections on day $s$ at delay $d$ is

$$n_{s,i,d} = \rho \, w_d \, I_{s,i}, \qquad d = 0, \dots, D,$$

and these reports are made on day $s + d$. The array $n$ over infection day and delay is the reporting triangle used in nowcasting [[5](/reference/references#Hohle2014)]. The reports of day $t$ are its sum over $s + d = t$, $C_{t,i} = \sum_d n_{t-d,i,d}$.

[`contributions`](/lib/public#ComposableRecurrences.contributions) returns the terms of a convolution before the sum over lags. With `indexing = Primary()` each column holds the terms of one input time, here an infection day, and `stop` is the last day on which a term may arrive.

```julia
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

```ansi
(3, 7, 75)
```

With `stop = T + 6` every delay of every infection day is included, so each infection day's reports sum to $\rho I_{s,i}$.

```julia
reported(triangle) ≈ ρ .* infections
```

```ansi
true
```

```julia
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

![](wmgivtr.png){width=640px height=300px}

In town A the largest cell is infection day 36, the day of peak infections, at a delay of 3 days, the mode of $w$.

### Right truncation

At day $\tau$ only the cells with $s + d \le \tau$ have been observed, and the same call with `stop = τ` leaves out every term that arrives later. [Nowcasting reported cases from a right-truncated reporting triangle](/tutorials/delays-and-reporting/nowcasting#tutorial-nowcasting) estimates the eventual reports of recent days from such a triangle, with a fixed delay and with a delay whose hazard depends on the reporting day.

## Case reproduction number

The instantaneous reproduction number is the ratio of new infections to the infection pressure on the same day [[1](/reference/references#Fraser2007), [2](/reference/references#Cori2013)]. In this model it is

$$e_{t,i} = \frac{I_{t,i}}{p_{t,i}},$$

which is below $R_{t,i}$ once the susceptible pool is depleted. A call with `record = Pressure()` returns $p_{t,i}$ beside the infections.

```julia
instantaneous = run.y ./ run.pressure
round.(instantaneous[:, [1, 36, 50, 75]]; digits = 2)
```

```ansi
3×4 Matrix{Float64}:
 1.8  1.1   0.55  0.23
 1.8  1.75  1.29  0.41
 1.8  1.73  1.16  0.37
```

The case reproduction number is the expected number of infections caused by one infection on day $s$ [[1](/reference/references#Fraser2007), [6](/reference/references#Wallinga2004)]. An infection in town $j$ on day $s$ causes $K_{ij} \, g_l \, e_{s+l,i}$ infections in town $i$ on day $s + l$, so

$$R^c_{s,j} = \sum_{l=1}^{L} g_l \sum_{i=1}^{3} K_{ij} \, e_{s+l,i}.$$

The sum over $i$ is the matrix product $K^\top e$, and the sum over $l$ reads later days, so it is the transpose of the convolution with $g$ on lags $1, \dots, L$. The days after $T$ are not in the run. `tail` supplies them, here as the values of day $T$.

```julia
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

```ansi
3×4 Matrix{Float64}:
 1.8  0.9   0.36  0.23
 1.8  1.7   0.76  0.41
 1.8  1.65  0.68  0.37
```

```julia
# A long table of `x` by town, labelled as the series `label`.
by_town(x, label) = @transform(long(x, towns; name = :town), :series = label)

lines_by(
    vcat(by_town(instantaneous, "Instantaneous"), by_town(case, "Case")),
    :series; col = :town, xlabel = "Day", ylabel = "Reproduction number"
)
```

![](ycdwnhc.png){width=640px height=300px}

The case reproduction number is the instantaneous one averaged over the following generation interval, whose mean is 3.4 days. It falls below 1 on day 35 in town A, 49 in town B and 48 in town C, and the instantaneous reproduction number on days 38, 52 and 52.

## Expected descendants

Let $Z_{s,j}$ be the expected number of infections up to day $T$ that descend from one infection in town $j$ on day $s$, that infection included. Each infection caused on day $s + l$ in town $i$ has $Z_{s+l,i}$ descendants of its own, so

$$Z_{s,j} = 1 + \sum_{l=1}^{L} g_l \sum_{i=1}^{3} K_{ij} \, e_{s+l,i} \, Z_{s+l,i},
\qquad Z_{s,j} = 0 \text{ for } s > T.$$

The value of $Z$ on day $s$ depends on its own values on later days, so it is a recurrence in decreasing $s$. [`reverse`](/lib/internals#Base.reverse-Tuple{Recurrence}) of a recurrence runs it.

>
> With $W_{s,i} = e_{s,i} Z_{s,i}$,
>
> $$W_{s,i} = e_{s,i} \sum_{m=1}^{3} K_{mi} \sum_{l=1}^{L} g_l \, W_{s+l,m} + e_{s,i},
> \qquad
> Z_{s,j} = 1 + \sum_{l=1}^{L} g_l \sum_{i=1}^{3} K_{ij} \, W_{s+l,i},$$
>
> which is the form of a [`Recurrence`](/lib/public#ComposableRecurrences.Recurrence) with kernel $g$, coupling $K^\top$, gain $e$ and add input $e$, read at times $s + l$ in place of $s - l$. `reverse` of a recurrence is that run. Its `tail`, the values after the last day, is zero by default, which is the terminal condition above.
>

```julia
# Expected descendants by stratum and infection day, up to the last day.
function expected_descendants(g, K, instantaneous)
    backwards = reverse(Recurrence(g; coupling = transpose(K)))
    W = backwards(instantaneous; add = instantaneous)
    return 1 .+ forward_sum(g)(K' * W)
end

descendants = expected_descendants(gi, K, instantaneous)
round.(descendants[:, [1, 20, 40, 60, 75]]; digits = 1)
```

```ansi
3×5 Matrix{Float64}:
  1219.8   36.2   2.5  1.3  1.0
 12669.0  424.9  12.3  1.7  1.0
  9886.0  333.0   9.9  1.6  1.0
```

```julia
lines_by(
    long(descendants, towns), :series;
    xlabel = "Infection day", ylabel = "Expected descendants by day 75",
    yscale = log10
)
```

![](xrakijs.png){width=640px height=300px}

One infection on day 1 has 1,220 expected descendants by day 75 in town A, 12,669 in town B and 9,886 in town C. An infection on day 75 has 1, itself.

The expected number of descendants is also a sensitivity. With $e$ held fixed the renewal equation is linear in an added infection $a_{s,j}$, and $Z_{s,j}$ is the derivative of the total number of infections with respect to $a_{s,j}$. The two computations agree.

```julia
linear = Recurrence(gi; coupling = K)
total(a) = sum(linear(instantaneous; history = seed, add = reshape(a, 3, T)))
reshape(ForwardDiff.gradient(total, zeros(3 * T)), 3, T) ≈ descendants
```

```ansi
true
```

## References
1. C. Fraser. _Estimating individual and household reproduction numbers in an emerging epidemic_. [PLoS ONE **2**, e758](https://doi.org/10.1371/journal.pone.0000758) (2007).

2. A. Cori, N. M. Ferguson, C. Fraser and S. Cauchemez. _A new framework and software to estimate time-varying reproduction numbers during epidemics_. [American Journal of Epidemiology **178**, 1505–1512](https://doi.org/10.1093/aje/kwt133) (2013).

3. M. Höhle and M. an der Heiden. _Bayesian nowcasting during the STEC O104:H4 outbreak in Germany, 2011_. [Biometrics **70**, 993–1002](https://doi.org/10.1111/biom.12194) (2014).

4. J. Wallinga and P. Teunis. _Different epidemic curves for severe acute respiratory syndrome reveal similar impacts of control measures_. [American Journal of Epidemiology **160**, 509–516](https://doi.org/10.1093/aje/kwh255) (2004).
