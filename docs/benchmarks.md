<!-- PACKAGE-OWNED — your benchmark narrative. scaffold writes this once and
never overwrites it. The managed build splices this file verbatim into the
generated `docs/src/benchmarks/over-time.md`, at the FOOT of the page under an
"## About these benchmarks" heading. The page itself is a presentation of
results — a summary across the package, then one section per suite — so this
is the supporting material a reader wants after the numbers, not before them:
what the suite covers, how to run it locally, and anything needed to read the
history correctly. Add your own `## ...` subsections freely. Keep it short;
setup and CI plumbing belongs in the repo, not on a results page. -->

### The suite

The "AD gradients" group times the gradient of each scenario in the package's AD test registry on ForwardDiff, and on Enzyme and Mooncake in forward and reverse mode.
Scenarios declared broken or skipped for a backend are left out of that backend's rows.
The "Evaluation" group times the forward run of each benchmark matrix case at its CI size.
Each matrix case also has gradient rows on the reverse-mode backends, once as users call the operator and once, prefixed "NoAdjoint", with its rules turned off.

Each entry takes one evaluation per sample for up to a second, so a single point in the history is indicative only.
Run the suite locally with `julia --project=benchmark benchmark/run.jl`.

[AD, GPU and performance](@ref performance-summary) compares each documented example with hand-written code, and the [AD comparison](@ref ad-comparison) compares the backends.
