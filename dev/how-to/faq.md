# FAQ

This page is for readers who know the model they want and need the page that builds it.

## Which page builds a given model feature?

Each table lists model features with the types that build them and the page that gives the equations and the code. The [API overview](/explanation/api-overview#api-overview) defines the terms used.

### Transmission

| Model feature                                                 | Built with                                                                                     | Page                                                                                                            |
|:------------------------------------------------------------- |:---------------------------------------------------------------------------------------------- |:--------------------------------------------------------------------------------------------------------------- |
| Renewal process                                               | [`Recurrence`](/lib/public#ComposableRecurrences.Recurrence)                                   | [Three towns, step by step](/tutorials/getting-started/three-towns#overview-build)                              |
| Control measure that scales transmission over a period        | the gain                                                                                       | [Three towns, step by step](/tutorials/getting-started/three-towns#overview-build)                              |
| Imported cases                                                | the `add` input, or [`Transform`](/lib/public#ComposableRecurrences.Transform) after depletion | [Imported cases](/tutorials/transmission/imported-cases#tutorial-imports)                                       |
| Instantaneous or effective reproduction number from a run     | [`pressure`](/lib/public#ComposableRecurrences.pressure)                                       | [The reproduction number from a run](/tutorials/transmission/reproduction-number#tutorial-reproduction-number)  |
| Log reproduction number as a random walk or an autoregression | [`Recurrence`](/lib/public#ComposableRecurrences.Recurrence) on innovations                    | [Latent processes driving the reproduction number](/tutorials/transmission/latent-processes#tutorial-latent-rt) |
| Transmission that responds to incidence                       | [`Transform`](/lib/public#ComposableRecurrences.Transform) before `Depletion`                  | [Latent processes driving the reproduction number](/tutorials/transmission/latent-processes#tutorial-latent-rt) |

### Susceptible depletion and vaccination

| Model feature                                | Built with                                                                        | Page                                                                                    |
|:-------------------------------------------- |:--------------------------------------------------------------------------------- |:--------------------------------------------------------------------------------------- |
| Susceptible depletion                        | [`Depletion`](/lib/public#ComposableRecurrences.Depletion)                        | [Renewal then delay](/tutorials/transmission/renewal-then-delay#tutorial-renewal-delay) |
| Doses or places used up in full              | [`Truncate`](/lib/public#ComposableRecurrences.Truncate)                          | [Depletion forms](/explanation/modifiers#explanation-depletion-forms)                   |
| All-or-nothing, leaky and waning vaccination | `Depletion` with two pools and a [`Flow`](/lib/public#ComposableRecurrences.Flow) | [Vaccination](/tutorials/populations-and-places/vaccination#tutorial-vaccination)       |
| Births into a changing population            | `Depletion` with a `Flow` from outside                                            | [Depletion in practice](/explanation/modifiers#explanation-depletion-examples)          |
| Vaccine doses from a weekly budget           | `Depletion` with a budget pool                                                    | [Depletion in practice](/explanation/modifiers#explanation-depletion-examples)          |

### Reporting and clinical delays

| Model feature                                                | Built with                                                                                                             | Page                                                                                                                 |
|:------------------------------------------------------------ |:---------------------------------------------------------------------------------------------------------------------- |:-------------------------------------------------------------------------------------------------------------------- |
| Reporting delay                                              | [`Convolution`](/lib/public#ComposableRecurrences.Convolution)                                                         | [Three towns, step by step](/tutorials/getting-started/three-towns#overview-build)                                   |
| Chain of clinical transitions, each with a probability       | one `Convolution` per transition, with a gain                                                                          | [Clinical outcomes](/tutorials/delays-and-reporting/clinical-outcomes#tutorial-clinical-outcomes)                    |
| Delay that changes over time, by report day or infection day | [`TimeVarying`](/lib/public#ComposableRecurrences.TimeVarying), [`Primary`](/lib/public#ComposableRecurrences.Primary) | [Time-varying delays and kernels](/tutorials/delays-and-reporting/time-varying-delays#tutorial-time-varying-kernels) |
| Delay from a hazard with an effect of the reporting day      | [`Survival`](/lib/public#ComposableRecurrences.Survival), [`Increments`](/lib/public#ComposableRecurrences.Increments) | [Nowcasting](/tutorials/delays-and-reporting/nowcasting#nowcasting-hazard)                                           |
| Reports by infection day and delay, cut at the present day   | [`contributions`](/lib/public#ComposableRecurrences.contributions)                                                     | [Reporting triangle](/tutorials/delays-and-reporting/three-towns-forward#forward-table)                              |
| Eventual counts of recent days from the reports made so far  | the transpose of a `Convolution`                                                                                       | [Nowcasting](/tutorials/delays-and-reporting/nowcasting#nowcasting-known-delay)                                      |

### Places and groups

| Model feature                                              | Built with                                                                                                             | Page                                                                                       |
|:---------------------------------------------------------- |:---------------------------------------------------------------------------------------------------------------------- |:------------------------------------------------------------------------------------------ |
| Mixing between places or groups                            | a coupling                                                                                                             | [Spatial models](/tutorials/populations-and-places/spatial-strata#tutorial-spatial-strata) |
| Generation interval per group or per pair of groups        | [`PerStratum`](/lib/public#ComposableRecurrences.PerStratum), [`Pairwise`](/lib/public#ComposableRecurrences.Pairwise) | [Spatial models](/tutorials/populations-and-places/spatial-strata#tutorial-spatial-strata) |
| Transmission routes, each with its own coupling and kernel | [`Pairwise`](/lib/public#ComposableRecurrences.Pairwise)                                                               | [Spatial models](/tutorials/populations-and-places/spatial-strata#tutorial-spatial-strata) |
| Infections moved between patches                           | [`Redistribute`](/lib/public#ComposableRecurrences.Redistribute)                                                       | [Spatial models](/tutorials/populations-and-places/spatial-strata#tutorial-spatial-strata) |
| Districts that share a total fixed elsewhere               | [`Allocate`](/lib/public#ComposableRecurrences.Allocate)                                                               | [Spatial models](/tutorials/populations-and-places/spatial-strata#tutorial-spatial-strata) |
| Imported cases of each district within a fixed total       | `Allocate` with `imports`                                                                                              | [Allocate with imports](/explanation/modifiers#explanation-allocate-imports)               |

### Branching processes and isolation

| Model feature                                  | Built with                                                                     | Page                                                                                                                 |
|:---------------------------------------------- |:------------------------------------------------------------------------------ |:-------------------------------------------------------------------------------------------------------------------- |
| Multi-type offspring with a mean matrix        | a `Recurrence` of one lag with a coupling                                      | [Branching processes](/tutorials/transmission/transform#tutorial-branching)                                          |
| Isolation, with a delay shared or set by type  | a thinned kernel, [`PerStratum`](/lib/public#ComposableRecurrences.PerStratum) | [Branching processes](/tutorials/transmission/transform#tutorial-branching)                                          |
| Contact tracing with traced and untraced types | [`Pairwise`](/lib/public#ComposableRecurrences.Pairwise)                       | [Branching processes](/tutorials/transmission/transform#tutorial-branching)                                          |
| Probability of extinction by generation        | [`Transform`](/lib/public#ComposableRecurrences.Transform)                     | [Branching processes](/tutorials/transmission/transform#tutorial-branching)                                          |
| Isolation that starts on a set day             | `TimeVarying` with `Primary`                                                   | [Time-varying delays and kernels](/tutorials/delays-and-reporting/time-varying-delays#tutorial-time-varying-kernels) |

### Hospital occupancy and capacity

| Model feature                                      | Built with                                                                                    | Page                                                                                   |
|:-------------------------------------------------- |:--------------------------------------------------------------------------------------------- |:-------------------------------------------------------------------------------------- |
| Bed occupancy from admissions and a length of stay | `Convolution`, or a `Recurrence` for a geometric stay                                         | [Occupancy and capacity](/tutorials/delays-and-reporting/occupancy#tutorial-occupancy) |
| Bed cap                                            | `Transform`, with [`Recent`](/lib/public#ComposableRecurrences.Recent) for any length of stay | [Occupancy and capacity](/tutorials/delays-and-reporting/occupancy#tutorial-occupancy) |
| Patients moving between the pools of a ward        | `Depletion` with `Flow`s                                                                      | [Occupancy and capacity](/tutorials/delays-and-reporting/occupancy#tutorial-occupancy) |
| Isolation beds with overflow                       | `Depletion` with `Truncate`                                                                   | [Depletion in practice](/explanation/modifiers#explanation-depletion-examples)         |

### Seeding and forecasting

| Model feature                                           | Built with                                                                                                           | Page                                                                                           |
|:------------------------------------------------------- |:-------------------------------------------------------------------------------------------------------------------- |:---------------------------------------------------------------------------------------------- |
| Seed on an exponential growth path                      | [`exponential_history`](/lib/public#ComposableRecurrences.exponential_history)                                       | [Renewal then delay](/tutorials/transmission/renewal-then-delay#tutorial-renewal-delay)        |
| Growth rate from a reproduction number, and the reverse | [`growth`](/lib/public#ComposableRecurrences.growth), [`growth_gain`](/lib/public#ComposableRecurrences.growth_gain) | [Seeding](/explanation/operators#explanation-seeding)                                          |
| Seed days returned with the run                         | `include_history`                                                                                                    | [What a call returns](/explanation/operators#explanation-returns)                              |
| Case reproduction number                                | the transpose of a `Convolution`                                                                                     | [Case reproduction number](/tutorials/delays-and-reporting/three-towns-forward#forward-sum)    |
| Expected descendants of one infection                   | the reverse of a `Recurrence`                                                                                        | [Expected descendants](/tutorials/delays-and-reporting/three-towns-forward#forward-recurrence) |
| Forecast that continues a run                           | [`Resume`](/lib/public#ComposableRecurrences.Resume)                                                                 | [Forecasting](/tutorials/forecasting-and-fitting/forecasting#tutorial-forecasting)             |
| Sample paths stepped forward from a state               | [`advance!`](/lib/public#ComposableRecurrences.advance!)                                                             | [Forecasting](/tutorials/forecasting-and-fitting/forecasting#tutorial-forecasting)             |

### Fitting

Any fitting tool works, as the operators are ordinary differentiable Julia functions. These pages show two that need no gradients.

| Model feature                                                   | Built with                                                                                                               | Page                                                                                                                           |
|:--------------------------------------------------------------- |:------------------------------------------------------------------------------------------------------------------------ |:------------------------------------------------------------------------------------------------------------------------------ |
| Closed-form posterior of the reproduction number by window      | [`pressure`](/lib/public#ComposableRecurrences.pressure), [`window_sums`](/lib/public#ComposableRecurrences.window_sums) | [Conjugate estimation](/tutorials/forecasting-and-fitting/conjugate-reproduction-number#tutorial-conjugate-rt)                 |
| Intervals for the reproduction number from overdispersed counts | [`pressure`](/lib/public#ComposableRecurrences.pressure), [`window_sums`](/lib/public#ComposableRecurrences.window_sums) | [Overdispersed counts](/tutorials/forecasting-and-fitting/overdispersed-reproduction-number#tutorial-conjugate-overdispersion) |
| Particle filter of a stochastic renewal model                   | [`advance!`](/lib/public#ComposableRecurrences.advance!), [`select`](/lib/public#ComposableRecurrences.select)           | [Particle filtering](/tutorials/forecasting-and-fitting/particle-filter#tutorial-particle-filter)                              |
