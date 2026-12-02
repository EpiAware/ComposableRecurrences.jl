# [Tutorials](@id tutorials)

Each tutorial builds one model.
It states the model's equations before its code and ends with its run time against a hand-written loop.
Each can be read alone after [Three towns, step by step](@ref tutorial-three-towns).
The [FAQ](@ref infectious-disease-models) lists model features with the tutorial that builds each.

## Renewal models

- [Renewal then delay](@ref tutorial-renewal-delay): a renewal process with a finite population and a reporting delay.
- [Imported cases](@ref tutorial-imports): infections from outside the model, added before or after depletion.
- [Forecasting](@ref tutorial-forecasting): a run continued past the last day with data.
- [The reproduction number from a run](@ref tutorial-reproduction-number): the instantaneous and effective reproduction numbers computed from infections.
- [Latent processes driving the reproduction number](@ref tutorial-latent-rt): a reproduction number from a random walk or an autoregression.

## Populations and places

- [Vaccination](@ref tutorial-vaccination): all-or-nothing, leaky and waning protection as flows between two pools.
- [Spatial models](@ref tutorial-spatial-strata): places mixed through couplings, movement and shared totals.
- [Branching processes](@ref tutorial-branching): expected cases by type, isolation and the probability of extinction.

## Delays and outcomes

- [Clinical outcomes](@ref tutorial-clinical-outcomes): a chain of delays from infection to onset, admission and death.
- [Time-varying delays and kernels](@ref tutorial-time-varying-kernels): a delay or a generation interval that changes over time.
- [Occupancy and capacity](@ref tutorial-occupancy): bed occupancy from admissions, with and without a bed cap.
