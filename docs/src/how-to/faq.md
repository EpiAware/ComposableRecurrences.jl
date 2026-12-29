# [FAQ](@id getting-started-faq)

This page is for readers who know the model they want and need the page that builds it.

## [Which page builds a given model feature?](@id infectious-disease-models)

Each table lists model features with the types that build them and the page that gives the equations and the code.
The [API overview](@ref api-overview) defines the terms used.

### [Transmission](@id domain-transmission)

| Model feature | Built with | Page |
|:--|:--|:--|
| Renewal process | [`Recurrence`](@ref) | [Three towns, step by step](@ref overview-build) |
| Control measure that scales transmission over a period | the gain | [Three towns, step by step](@ref overview-build) |
| Imported cases | the `add` input, or [`Transform`](@ref ComposableRecurrences.Transform) after depletion | [Imported cases](@ref tutorial-imports) |
| Instantaneous or effective reproduction number from a run | [`pressure`](@ref ComposableRecurrences.pressure) | [The reproduction number from a run](@ref tutorial-reproduction-number) |
| Log reproduction number as a random walk or an autoregression | [`Recurrence`](@ref) on innovations | [Latent processes driving the reproduction number](@ref tutorial-latent-rt) |
| Transmission that responds to incidence | [`Transform`](@ref ComposableRecurrences.Transform) before `Depletion` | [Latent processes driving the reproduction number](@ref tutorial-latent-rt) |

### [Susceptible depletion and vaccination](@id domain-depletion)

| Model feature | Built with | Page |
|:--|:--|:--|
| Susceptible depletion | [`Depletion`](@ref ComposableRecurrences.Depletion) | [Renewal then delay](@ref tutorial-renewal-delay) |
| Doses or places used up in full | [`Truncate`](@ref ComposableRecurrences.Truncate) | [Depletion forms](@ref explanation-depletion-forms) |
| All-or-nothing, leaky and waning vaccination | `Depletion` with two pools and a [`Flow`](@ref ComposableRecurrences.Flow) | [Vaccination](@ref tutorial-vaccination) |
| Births into a changing population | `Depletion` with a `Flow` from outside | [Depletion in practice](@ref explanation-depletion-examples) |
| Vaccine doses from a weekly budget | `Depletion` with a budget pool | [Depletion in practice](@ref explanation-depletion-examples) |

### [Reporting and clinical delays](@id domain-delays)

| Model feature | Built with | Page |
|:--|:--|:--|
| Reporting delay | [`Convolution`](@ref) | [Three towns, step by step](@ref overview-build) |
| Chain of clinical transitions, each with a probability | one `Convolution` per transition, with a gain | [Clinical outcomes](@ref tutorial-clinical-outcomes) |
| Delay that changes over time, by report day or infection day | [`TimeVarying`](@ref), [`Primary`](@ref ComposableRecurrences.Primary) | [Time-varying delays and kernels](@ref tutorial-time-varying-kernels) |
| Delay from a hazard with an effect of the reporting day | [`Survival`](@ref ComposableRecurrences.Survival), [`Increments`](@ref ComposableRecurrences.Increments) | [Nowcasting](@ref nowcasting-hazard) |
| Reports by infection day and delay, cut at the present day | [`contributions`](@ref ComposableRecurrences.contributions) | [Reporting triangle](@ref forward-table) |
| Eventual counts of recent days from the reports made so far | the transpose of a `Convolution` | [Nowcasting](@ref nowcasting-known-delay) |

### [Places and groups](@id domain-places)

| Model feature | Built with | Page |
|:--|:--|:--|
| Mixing between places or groups | a coupling | [Spatial models](@ref tutorial-spatial-strata) |
| Generation interval per group or per pair of groups | [`PerStratum`](@ref), [`Pairwise`](@ref) | [Spatial models](@ref tutorial-spatial-strata) |
| Transmission routes, each with its own coupling and kernel | [`Pairwise`](@ref) | [Spatial models](@ref tutorial-spatial-strata) |
| Infections moved between patches | [`Redistribute`](@ref ComposableRecurrences.Redistribute) | [Spatial models](@ref tutorial-spatial-strata) |
| Districts that share a total fixed elsewhere | [`Allocate`](@ref ComposableRecurrences.Allocate) | [Spatial models](@ref tutorial-spatial-strata) |
| Imported cases of each district within a fixed total | `Allocate` with `imports` | [Allocate with imports](@ref explanation-allocate-imports) |

### [Branching processes and isolation](@id domain-branching)

| Model feature | Built with | Page |
|:--|:--|:--|
| Multi-type offspring with a mean matrix | a `Recurrence` of one lag with a coupling | [Branching processes](@ref tutorial-branching) |
| Isolation, with a delay shared or set by type | a thinned kernel, [`PerStratum`](@ref) | [Branching processes](@ref tutorial-branching) |
| Contact tracing with traced and untraced types | [`Pairwise`](@ref) | [Branching processes](@ref tutorial-branching) |
| Probability of extinction by generation | [`Transform`](@ref ComposableRecurrences.Transform) | [Branching processes](@ref tutorial-branching) |
| Isolation that starts on a set day | `TimeVarying` with `Primary` | [Time-varying delays and kernels](@ref tutorial-time-varying-kernels) |

### [Hospital occupancy and capacity](@id domain-occupancy)

| Model feature | Built with | Page |
|:--|:--|:--|
| Bed occupancy from admissions and a length of stay | `Convolution`, or a `Recurrence` for a geometric stay | [Occupancy and capacity](@ref tutorial-occupancy) |
| Bed cap | `Transform`, with [`Recent`](@ref ComposableRecurrences.Recent) for any length of stay | [Occupancy and capacity](@ref tutorial-occupancy) |
| Patients moving between the pools of a ward | `Depletion` with `Flow`s | [Occupancy and capacity](@ref tutorial-occupancy) |
| Isolation beds with overflow | `Depletion` with `Truncate` | [Depletion in practice](@ref explanation-depletion-examples) |

### [Seeding and forecasting](@id domain-seeding)

| Model feature | Built with | Page |
|:--|:--|:--|
| Seed on an exponential growth path | [`exponential_history`](@ref ComposableRecurrences.exponential_history) | [Renewal then delay](@ref tutorial-renewal-delay) |
| Growth rate from a reproduction number, and the reverse | [`growth`](@ref ComposableRecurrences.growth), [`growth_gain`](@ref ComposableRecurrences.growth_gain) | [Seeding](@ref explanation-seeding) |
| Seed days returned with the run | `vcat(copy(seed), y)`, or `hcat` for strata | [What a call returns](@ref explanation-returns) |
| Case reproduction number | the transpose of a `Convolution` | [Case reproduction number](@ref forward-sum) |
| Expected descendants of one infection | the reverse of a `Recurrence` | [Expected descendants](@ref forward-recurrence) |
| Forecast that continues a run | [`Resume`](@ref ComposableRecurrences.Resume) | [Forecasting](@ref tutorial-forecasting) |
| Sample paths stepped forward from a state | [`advance!`](@ref ComposableRecurrences.advance!) | [Forecasting](@ref tutorial-forecasting) |

### [Fitting](@id domain-fitting)

Any fitting tool works, as the operators are ordinary differentiable Julia functions.
These pages show two that need no gradients.

| Model feature | Built with | Page |
|:--|:--|:--|
| Closed-form posterior of the reproduction number by window | [`pressure`](@ref ComposableRecurrences.pressure), [`window_sums`](@ref ComposableRecurrences.window_sums) | [Conjugate estimation](@ref tutorial-conjugate-rt) |
| Intervals for the reproduction number from overdispersed counts | [`pressure`](@ref ComposableRecurrences.pressure), [`window_sums`](@ref ComposableRecurrences.window_sums) | [Overdispersed counts](@ref tutorial-conjugate-overdispersion) |
| Particle filter of a stochastic renewal model | [`advance!`](@ref ComposableRecurrences.advance!), [`select`](@ref ComposableRecurrences.select) | [Particle filtering](@ref tutorial-particle-filter) |
