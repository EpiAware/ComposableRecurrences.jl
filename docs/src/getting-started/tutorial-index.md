# [Tutorials](@id tutorials)

Each tutorial builds one model, gives its equations before its code, and ends with its timings against a hand-written loop.
They are grouped here by what they model, and each can be read on its own after [Three towns, step by step](@ref tutorial-three-towns).
The [FAQ](@ref infectious-disease-models) goes the other way, from a model feature to the tutorial that builds it.

## Renewal models

- [Renewal then delay](@ref tutorial-renewal-delay) builds a renewal process with a finite population and a reporting delay.
- [Imported cases](@ref tutorial-imports) adds infections from outside, before or after depletion.
- [Forecasting](@ref tutorial-forecasting) continues a run past the last day with data.
- [The reproduction number from a run](@ref tutorial-reproduction-number) reads the reproduction number back from the infections.
- [Latent processes driving R_t](@ref tutorial-latent-rt) drives the reproduction number with a random walk or an autoregression.

## Populations and places

- [Vaccination](@ref tutorial-vaccination) moves susceptibles into a protected pool, with all-or-nothing, leaky and waning protection.
- [Spatial models](@ref tutorial-spatial-strata) mixes places through couplings, movement and shared totals.
- [Branching processes](@ref tutorial-branching) computes the expected cases by type, isolation and the probability of extinction.

## Delays and outcomes

- [Clinical outcomes](@ref tutorial-clinical-outcomes) chains delays from infection to onset, admission and death.
- [Time-varying delays and kernels](@ref tutorial-time-varying-kernels) changes a delay or a generation interval over time.
- [Occupancy and capacity](@ref tutorial-occupancy) turns admissions into bed occupancy, with and without a bed cap.
