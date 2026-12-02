<!-- PACKAGE-OWNED — your benchmark narrative. scaffold writes this once and
never overwrites it. The managed build splices this file verbatim into the
generated `docs/src/benchmarks/over-time.md`, at the FOOT of the page under an
"## About these benchmarks" heading. The page itself is a presentation of
results — a summary across the package, then one section per suite — so this
is the supporting material a reader wants after the numbers, not before them:
what the suite covers, how to run it locally, and anything needed to read the
history correctly. Add your own `## ...` subsections freely. Keep it short;
setup and CI plumbing belongs in the repo, not on a results page. -->

The suite times a fixed set of cases of the benchmark matrix at one size each.
The "Evaluation" group is the forward run of each case.
The "AD gradients" group is its gradient on ForwardDiff, Mooncake reverse and Enzyme reverse.
The "Convolution body" group is the lag sum of a convolution against two loops over lags.

Each entry takes one evaluation per sample for up to a second.
The runs are on shared GitHub-hosted runners, so a single point of the history carries their noise.

[Performance](@ref performance-summary) compares the package with hand-written loops and gradients, and gives the cost of each gradient relative to the forward run.
Run the suite locally with `julia --project=benchmark benchmark/run.jl`.
