# ComposableRecurrences <img src="docs/src/assets/logo.svg" width="150" alt="ComposableRecurrences logo" align="right">

<!-- badges:start -->
| **Documentation** | **Build Status** | **Code Quality** | **License & DOI** | **Downloads** |
|:-----------------:|:----------------:|:----------------:|:-----------------:|:-------------:|
| [![Stable](https://img.shields.io/badge/docs-stable-blue.svg)](https://composablerecurrences.epiaware.org/stable/) [![Dev](https://img.shields.io/badge/docs-dev-blue.svg)](https://composablerecurrences.epiaware.org/dev/) | [![Test](https://github.com/EpiAware/ComposableRecurrences.jl/actions/workflows/test.yaml/badge.svg?branch=main)](https://github.com/EpiAware/ComposableRecurrences.jl/actions/workflows/test.yaml) [![codecov](https://codecov.io/gh/EpiAware/ComposableRecurrences.jl/graph/badge.svg)](https://codecov.io/gh/EpiAware/ComposableRecurrences.jl) [![AD](https://github.com/EpiAware/ComposableRecurrences.jl/actions/workflows/ad.yaml/badge.svg?branch=main)](https://github.com/EpiAware/ComposableRecurrences.jl/actions/workflows/ad.yaml) | [![code style: runic](https://img.shields.io/badge/code_style-%E1%9A%B1%E1%9A%A2%E1%9A%BE%E1%9B%81%E1%9A%B2-black)](https://github.com/fredrikekre/Runic.jl) [![Aqua QA](https://raw.githubusercontent.com/JuliaTesting/Aqua.jl/master/badge.svg)](https://github.com/JuliaTesting/Aqua.jl) [![JET](https://img.shields.io/badge/%E2%9C%88%EF%B8%8F%20tested%20with%20-%20JET.jl%20-%20red)](https://github.com/aviatesk/JET.jl) | [![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT) | [![Downloads](https://img.shields.io/badge/dynamic/json?url=http%3A%2F%2Fjuliapkgstats.com%2Fapi%2Fv1%2Ftotal_downloads%2FComposableRecurrences&query=total_requests&label=Downloads)](https://juliapkgstats.com/pkg/ComposableRecurrences) [![Downloads](https://img.shields.io/badge/dynamic/json?url=http%3A%2F%2Fjuliapkgstats.com%2Fapi%2Fv1%2Fmonthly_downloads%2FComposableRecurrences&query=total_requests&suffix=%2Fmonth&label=Downloads)](https://juliapkgstats.com/pkg/ComposableRecurrences) |

| ForwardDiff | ReverseDiff (tape) | ReverseDiff (compiled) | Enzyme forward | Enzyme reverse | Mooncake reverse | Mooncake forward | Reactant |
|:---:|:---:|:---:|:---:|:---:|:---:|:---:|:---:|
| [![cov ForwardDiff](https://codecov.io/gh/EpiAware/ComposableRecurrences.jl/graph/badge.svg?flag=ad-forwarddiff)](https://app.codecov.io/gh/EpiAware/ComposableRecurrences.jl?flags%5B0%5D=ad-forwarddiff) | [![cov ReverseDiff](https://codecov.io/gh/EpiAware/ComposableRecurrences.jl/graph/badge.svg?flag=ad-reversediff)](https://app.codecov.io/gh/EpiAware/ComposableRecurrences.jl?flags%5B0%5D=ad-reversediff) | [![cov ReverseDiff compiled](https://codecov.io/gh/EpiAware/ComposableRecurrences.jl/graph/badge.svg?flag=ad-reversediff-compiled)](https://app.codecov.io/gh/EpiAware/ComposableRecurrences.jl?flags%5B0%5D=ad-reversediff-compiled) | [![cov Enzyme forward](https://codecov.io/gh/EpiAware/ComposableRecurrences.jl/graph/badge.svg?flag=ad-enzyme-forward)](https://app.codecov.io/gh/EpiAware/ComposableRecurrences.jl?flags%5B0%5D=ad-enzyme-forward) | [![cov Enzyme reverse](https://codecov.io/gh/EpiAware/ComposableRecurrences.jl/graph/badge.svg?flag=ad-enzyme-reverse)](https://app.codecov.io/gh/EpiAware/ComposableRecurrences.jl?flags%5B0%5D=ad-enzyme-reverse) | [![cov Mooncake reverse](https://codecov.io/gh/EpiAware/ComposableRecurrences.jl/graph/badge.svg?flag=ad-mooncake-reverse)](https://app.codecov.io/gh/EpiAware/ComposableRecurrences.jl?flags%5B0%5D=ad-mooncake-reverse) | [![cov Mooncake forward](https://codecov.io/gh/EpiAware/ComposableRecurrences.jl/graph/badge.svg?flag=ad-mooncake-forward)](https://app.codecov.io/gh/EpiAware/ComposableRecurrences.jl?flags%5B0%5D=ad-mooncake-forward) | [![Reactant](https://github.com/EpiAware/ComposableRecurrences.jl/actions/workflows/reactant.yaml/badge.svg?branch=main)](https://github.com/EpiAware/ComposableRecurrences.jl/blob/main/test/reactant/RESULTS.md) |
<!-- badges:end -->

Composable and differentiable recurrences and convolutions in Julia, for renewal and delay models.

## Why ComposableRecurrences?

- **Two operators, many models**: `Recurrence` feeds a series back into itself and `Convolution` spreads one series into another.
  Renewal processes, autoregressions and reporting delays are built from these two.
- **Add a part, keep the model**: Age groups, travel between places, a finite population or a delay that changes over time are parts added to an operator.
  The rest of the model stays as it was.
- **Gradients come with the model**: A model can be fitted without a gradient written by hand.
  Mooncake and Enzyme use a reverse-mode rule written for each operator.
  ForwardDiff, ReverseDiff and Reactant differentiate the operators directly.
  All five are tested.
- **Built to match a hand-written loop**: A general tool replaces hand-written loops only if it is as fast.
  The [performance page](https://composablerecurrences.epiaware.org/stable/performance/) gives timings against them.
- **No epidemiology built in**: The package takes kernels, gains and histories and returns series.
  What they mean is set by the model that uses them.

## Getting started

The example is a renewal model of an outbreak in three towns.
Infections in each town arise from earlier infections in that town and, through travel, in the other two.
Each town has a finite population.
A share of infections is reported after a delay.
The reproduction number falls in every town between days 50 and 56.
The model is

```math
\begin{aligned}
v_{t,i} &= R_{t,i} \sum_{j=1}^{3} K_{ij} \sum_{l=1}^{L} g_l \, I_{t-l,j}, \\
I_{t,i} &= S_{t-1,i} \big(1 - e^{-v_{t,i} / N_i}\big), \qquad S_{t,i} = S_{t-1,i} \, e^{-v_{t,i} / N_i}, \\
C_{t,i} &= \rho \sum_{l=0}^{L_w - 1} w_l \, I_{t-l,i}, \\
K_{ij} &= 0.998 \, \delta_{ij} + 0.002 \, \frac{G_{ij}}{\sum_{m} G_{im}}, \qquad G_{ij} = \frac{N_j}{d_{ij}^2} \text{ for } i \neq j, \\
R_{t,i} &= 1.8 - \min\Big(\max\Big(\frac{t - 50}{6}, 0\Big), 1\Big),
\end{aligned}
```

where $I_{t,i}$ is the number of infections in town $i$ on day $t$, $C_{t,i}$ the number of reports and $R_{t,i}$ the reproduction number.
The value $v_{t,i}$ is the number of new infections before depletion, and the susceptible pool $S_{t,i}$ starts at the population $N_i$.
The generation interval has weight $g_l$ on lag $l$ over $L$ lags, the reporting delay has weight $w_l$ over $L_w$ lags, and a share $\rho = 0.4$ of infections is reported.
The gravity coupling $K_{ij}$ comes from the populations and the distances $d_{ij}$ between towns, with $G_{ii} = 0$.
The term $\delta_{ij}$ is 1 when $i = j$ and 0 otherwise.
Town A has 10 infections on each of the six days before day 1, and the other towns none.
The renewal and the delay both read these as their `history`, so the reports from day 1 include them.
In the code, `PerStratum(pop)` gives each town its own population, and the run covers $T = 75$ days.

<!-- INDEX_REWRITES in docs/docs_config.jl matches the last line of this block to hide its output on the docs home page; keep the two in step. -->
```julia
using ComposableRecurrences
using ComposableRecurrences: Depletion

gi = [0.05, 0.2, 0.3, 0.25, 0.12, 0.08]
T = 75
towns = ["A", "B", "C"]
pop = [60_000.0, 25_000.0, 10_000.0]
dist = [0.0 20.0 45.0; 20.0 0.0 30.0; 45.0 30.0 0.0]
gravity = [a == b ? 0.0 : pop[b] / dist[a, b]^2 for a in 1:3, b in 1:3]
K = 0.998 * [a == b for a in 1:3, b in 1:3] + 0.002 * gravity ./ sum(gravity; dims = 2)
seed = [fill(10.0, 1, 6); zeros(2, 6)]
R = [1.8 - clamp((t - 50) / 6, 0, 1) for _ in towns, t in 1:T]

renewal = Recurrence(gi; coupling = K, modifiers = (Depletion(PerStratum(pop)),))
delay = Convolution([0.0, 0.1, 0.25, 0.3, 0.2, 0.1, 0.05])
infections = renewal(R; history = seed)
reports = delay(infections; gain = 0.4, history = seed)
```

![Infections, reports and the remaining susceptible share in each town, with the intervention from day 50 to 56 shaded](docs/src/assets/readme-example.png)

[Three towns, step by step](https://composablerecurrences.epiaware.org/stable/getting-started/three-towns/) builds this model one part at a time.

## Related packages

- [ComposableTuringIDModels.jl](https://composableturingidmodels.epiaware.org/stable/) builds infectious disease models from renewal, delay and latent process components.
- [ConvolvedDistributions.jl](https://convolveddistributions.epiaware.org/stable/) builds convolutions of distributions, such as the total of two independent delays.
- [CensoredDistributions.jl](https://censoreddistributions.epiaware.org/stable/) discretises delay distributions into the probability mass functions these operators take as kernels.

## Where to learn more

- The [getting started pages](https://composablerecurrences.epiaware.org/stable/getting-started/) list the tutorials, each of which builds one model.
- The [API overview](https://composablerecurrences.epiaware.org/stable/explanation/api-overview/) defines each concept of the package.
- The [performance page](https://composablerecurrences.epiaware.org/stable/performance/) gives timings against hand-written loops and gradients.
- The [extensions table](https://composablerecurrences.epiaware.org/stable/getting-started/#extensions-overview) lists what each optional package adds.
- The [developer documentation](https://composablerecurrences.epiaware.org/stable/developer/) shows how to write a new modifier or coupling.

<!-- standard-sections:start -->
<!-- MANAGED by EpiAwarePackageTools.scaffold — do not edit between the
     markers. These standard sections are re-rendered on every update;
     edit the package-owned sections outside them, or CITATION.cff. -->

## Part of the EpiAware ecosystem

ComposableRecurrences is part of [EpiAware](https://epiaware.org), a set of composable tools for infectious disease modelling. See the [other packages](https://github.com/EpiAware) in the ecosystem.

## Contributing

We welcome contributions and new contributors! Please open an issue or pull request on [GitHub](https://github.com/EpiAware/ComposableRecurrences.jl). This package follows [ColPrac](https://github.com/SciML/ColPrac) and is formatted with [Runic](https://github.com/fredrikekre/Runic.jl).

## How to cite

If you use ComposableRecurrences in your work, please cite it. Citation metadata lives in [`CITATION.cff`](https://github.com/EpiAware/ComposableRecurrences.jl/blob/main/CITATION.cff), which GitHub renders as a "Cite this repository" button on the repository page.

## Code of conduct

Please note that the ComposableRecurrences project is released with a [Contributor Code of Conduct](https://github.com/EpiAware/.github/blob/main/CODE_OF_CONDUCT.md). By contributing, you agree to abide by its terms.
<!-- standard-sections:end -->
