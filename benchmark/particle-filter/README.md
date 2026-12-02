# Comparison behind the particle filtering page

An experiment, not for merging: the scripts and raw output behind the
comparison table of the particle filtering page's pull request.

Run each from this folder, one at a time, on one thread:

```sh
julia --project=. -e 'using Pkg; Pkg.develop(path = "../.."); Pkg.instantiate()'
julia --project=. -t1 timing.jl                # one filter pass, three forms
K=200 julia --project=. -t1 agreement.jl       # log likelihood over seeds,
                                               # ForwardDiff, JLArrays
julia --project=. -t1 coverage.jl a 1 100      # a, b or c; data sets 1 to 100
julia --project=. -t1 grad.jl                  # gradient and device per form
julia --project=. -t1 one_step.jl label        # one resumed call and advance!
```

`forms.jl` holds the three forms on one model: (a) LowLevelParticleFilters
with a `Recurrence` step, (b) the particles as strata, (c) the filter and
SMC² of the page before this one, copied verbatim.
`coverage.jl` prints, for each data set, the 5% quantile, mean and 95%
quantile of `R` and of `ρ`, the acceptance rate (the number of moves for
`c`) and the seconds taken.
`results/` holds the output the table was built from.
