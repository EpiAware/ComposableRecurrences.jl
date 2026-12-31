# PACKAGE-OWNED — scaffold writes this once and never overwrites it.
#
# Package-specific configuration read by the managed `make.jl`: the
# Literate.jl tutorial pipeline, README/index link rewrites, and linkcheck
# ignore list. Defaults below build a site with no tutorials, so a fresh
# package needs no edits here; fill these in as the docs grow.

# Tutorial source `.jl` files (Literate scripts), named by their path
# relative to `TUTORIALS_SUBDIR`. Each renders to a `.md` next to its
# source, and every keyed list below uses the same relative path.
# Light tutorials emit `@example` blocks Documenter runs in-process; keep
# cheap tutorials here.
const LIGHT_TUTORIALS = String[]

# Heavy tutorials (live MCMC fits, multi-backend AD, plotting) each run once
# in a fresh subprocess so native/memory state cannot accumulate. The
# kit-managed AD-comparison page is registered in `HEAVY_BENCHMARKS` below
# instead, so this list starts empty and is yours to fill.
const HEAVY_TUTORIALS = [
    "transmission/renewal-then-delay.jl",
    "populations-and-places/vaccination.jl",
    "transmission/imported-cases.jl",
    "delays-and-reporting/clinical-outcomes.jl",
    "forecasting-and-fitting/forecasting.jl",
    "forecasting-and-fitting/conjugate-reproduction-number.jl",
    "forecasting-and-fitting/overdispersed-reproduction-number.jl",
    "forecasting-and-fitting/particle-filter.jl",
    "transmission/reproduction-number.jl",
    "transmission/latent-processes.jl",
    "populations-and-places/spatial-strata.jl",
    "delays-and-reporting/time-varying-delays.jl",
    "delays-and-reporting/occupancy.jl",
    "delays-and-reporting/nowcasting.jl",
    "transmission/transform.jl",
    "backend-case-study.jl",
]

# Where tutorial `.jl` sources and rendered `.md` pages live, relative to
# `docs/src`.
const TUTORIALS_SUBDIR = "tutorials"

# Fast-build stubs (`--skip-notebooks`): `"dir/file.md" => "# Heading"`
# pairs, keyed by the rendered page's path relative to `TUTORIALS_SUBDIR`.
# Preserve the tutorial's `@id` in the heading (e.g. `"# [Title](@id
# my-anchor)"`) so cross-references still resolve in a fast build.
const TUTORIAL_STUBS = [
    "transmission/renewal-then-delay.md" =>
        "# [A renewal process with susceptible depletion and a reporting delay](@id tutorial-renewal-delay)",
    "populations-and-places/vaccination.md" =>
        "# [All-or-nothing, leaky and waning vaccination](@id tutorial-vaccination)",
    "transmission/imported-cases.md" =>
        "# [Imported cases before or after susceptible depletion](@id tutorial-imports)",
    "delays-and-reporting/clinical-outcomes.md" =>
        "# [Symptom onsets, hospital admissions and deaths as a chain of delays](@id tutorial-clinical-outcomes)",
    "forecasting-and-fitting/forecasting.md" =>
        "# [Forecasting by continuing a run from its state](@id tutorial-forecasting)",
    "forecasting-and-fitting/conjugate-reproduction-number.md" =>
        "# [Conjugate gamma–Poisson estimation of the instantaneous reproduction number](@id tutorial-conjugate-rt)",
    "forecasting-and-fitting/overdispersed-reproduction-number.md" =>
        "# [Estimating the reproduction number from overdispersed counts](@id tutorial-conjugate-overdispersion)",
    "forecasting-and-fitting/particle-filter.md" =>
        "# [Particle filtering of a renewal model with LowLevelParticleFilters.jl](@id tutorial-particle-filter)",
    "transmission/reproduction-number.md" =>
        "# [The instantaneous and effective reproduction numbers from a run](@id tutorial-reproduction-number)",
    "transmission/latent-processes.md" =>
        "# [Latent processes driving the reproduction number](@id tutorial-latent-rt)",
    "populations-and-places/spatial-strata.md" =>
        "# [Renewal models of places that mix: couplings, movement, shared totals and routes](@id tutorial-spatial-strata)",
    "delays-and-reporting/time-varying-delays.md" =>
        "# [Reporting delays and generation intervals that change over time](@id tutorial-time-varying-kernels)",
    "delays-and-reporting/occupancy.md" =>
        "# [Hospital bed occupancy and bed capacity from admissions](@id tutorial-occupancy)",
    "delays-and-reporting/nowcasting.md" =>
        "# [Nowcasting reported cases from a right-truncated reporting triangle](@id tutorial-nowcasting)",
    "transmission/transform.md" =>
        "# [Expected cases and the probability of extinction of a branching process](@id tutorial-branching)",
    "backend-case-study.md" =>
        "# [Porting a patch model from hand-written loops](@id tutorial-backend-case-study)\n\n" *
        "## [Porting from a hand-written loop](@id porting-hand-loops)",
]

# Heavy tutorials that always render from their `TUTORIAL_STUBS` heading and
# never execute, independent of `--skip-notebooks` — the escape hatch for a
# tutorial with its own problem (e.g. a model that never terminates). Leave
# empty; every heavy tutorial without such a problem should execute. Shared
# with the `docs/src/benchmarks/` pipeline below, so `ad-comparison.jl` is
# parked by naming it here too.
const FORCE_STUB_TUTORIALS = String[]

# Heavy tutorials that build against their own environment instead of the
# shared `docs/` one, as `"file.jl" => "environment/dir"` pairs. The directory
# is relative to `docs/` unless absolute. The escape hatch for a dependency
# that cannot co-resolve with the rest of the docs environment, e.g. one
# capping a shared dependency below the version this package's own extension
# needs; everything else belongs in `docs/Project.toml`.
#
# The environment is package-owned: the kit never writes it, exactly as it
# never writes `docs/Project.toml`. Create the directory with a
# `Project.toml` declaring the tutorial's dependencies plus `Literate` (the
# tutorial runs in a subprocess resolving against that environment alone),
# and a `[sources]` entry pointing at the package root so `using` this
# package resolves. It is instantiated before the tutorial runs, and a
# missing or incomplete one fails the build rather than quietly stubbing the
# page. Shared with the `docs/src/benchmarks/` pipeline below, matched by
# source file name.
#
# One environment per tutorial that needs one, under `environments/` (so
# `"environments/my-tutorial"` here, `docs/environments/my-tutorial/` on
# disk). Each resolves on its own manifest, so two tutorials wanting
# incompatible versions simply get one environment each. The managed
# Dependabot config watches that path and nowhere else: an environment
# elsewhere still builds, but its dependencies are never updated.
const TUTORIAL_ENVIRONMENTS = Pair{String, String}[]

# How many heavy tutorials execute at once, each still in its own subprocess.
# `1` runs them one after another, which is the right default: memory rather
# than cores is what bounds a sampling tutorial, and two concurrent Turing
# subprocesses can each hold several GB.
#
# Raise it when this package has several heavy tutorials and its docs build
# is running long — the tutorials have no ordering between them, so the wall
# clock falls close to linearly. The thread budget is divided, not
# multiplied: each worker is launched with `JULIA_NUM_THREADS ÷ workers`
# threads (at least one), so `2` on a 4-core runner gives two tutorials two
# threads each rather than four apiece. Chains within a tutorial then get
# fewer threads, so this trades intra-tutorial parallelism for
# inter-tutorial parallelism. It wins when there are more tutorials than
# there are chains to spread over.
#
# Watch memory before raising it above 2 on a standard CI runner. Under a
# parallel build each tutorial's output is printed as one block when it
# finishes, and every failure is named at the end.
const HEAVY_TUTORIAL_WORKERS = 1

# The `docs/src/benchmarks/` Literate pipeline: its own heavy list and stubs,
# mirroring `HEAVY_TUTORIALS`/`TUTORIAL_STUBS` above but rooted at
# `docs/src/benchmarks`, so a benchmark report gets its own top-level
# "Benchmarks" nav group rather than reading as a how-to under Tutorials. The
# `ad-comparison.jl` entry is seeded when scaffolded with `ad = true`: the
# page itself is kit-managed; only this registration is package-owned.
const HEAVY_BENCHMARKS = String[
    "ad-comparison.jl",
]

# Fast-build stubs for `HEAVY_BENCHMARKS`, same convention as
# `TUTORIAL_STUBS`.
const BENCHMARK_STUBS = Pair{String, String}[
    "ad-comparison.md" => "# [AD backend comparison](@id ad-comparison)\n\n## [Choosing a backend](@id ad-backends)",
]

# Where the AD-comparison page finds the gradient numbers this package's
# benchmark run published, relative to `docs/` unless absolute. It is a
# benchmark results file, or a directory of them, in which case `latest.json`
# wins and otherwise the most recently written file does.
#
# `nothing` (the default) needs no change for the usual case. The build then
# reads the results `benchmark-history.yaml` deploys to the `benchmarks`
# branch under `history/results/`, and measures every (backend, scenario) pair
# itself only where that branch carries no gradient numbers. Measuring live is
# fine for a small registry and stops fitting in a CI job for a large one.
#
# The numbers come from the `"AD gradients"` group of `benchmark/benchmarks.jl`,
# the same group the pull request benchmark comment folds into its AD matrix, so
# one suite definition feeds both. Set this to name a different location, e.g. a
# results directory a workflow put on disk. The `AD_BENCHMARK_RESULTS`
# environment variable overrides it, so CI can name the location without this
# file changing.
#
# Named either way, the page never measures live: a build with no results
# renders with a note saying the numbers are not available, and a build whose
# run covered only some backends renders those and names the rest.
const AD_BENCHMARK_RESULTS = nothing

# The benchmark tier whose published results the AD comparison page reads from
# the `benchmarks` branch, when `AD_BENCHMARK_RESULTS` is `nothing`. `nothing`
# reads the tier every push times. `"ad"` is the registry gradient grid on
# every benchmarked backend, which `benchmark-history.yaml` times once a day
# (see `BENCHMARK_TIER` in `benchmark/benchmarks.jl`).
const AD_BENCHMARK_TIER = "ad"

# Whether this package advertises itself as part of the EpiAware ecosystem: a
# "Part of the EpiAware ecosystem" README section, and the EpiAware logo + org
# links in the docs footer. Opt-in, off by default (the kit also scaffolds
# non-org packages). Set `true` in an EpiAware org package.
const ORG_BRANDING = true

# Regexes for URLs to skip during the (full-build) linkcheck, e.g. a page
# published by a separate workflow that is not yet live.
const LINKCHECK_IGNORE = Regex[
    # Remove once the first release deploys the stable docs.
    r"^https://composablerecurrences\.epiaware\.org/stable",
]

# README -> index.md link rewrites: `from => to` pairs applied line by line,
# e.g. rewriting an absolute docs URL to an in-site `@ref`.
const INDEX_REWRITES = Pair{String, String}[
    # The README's figure, relative to the site root.
    "](docs/src/assets/" => "](assets/",
    # The README's links to pages of this site, as in-site references.
    "](https://composablerecurrences.epiaware.org/stable/tutorials/getting-started/three-towns)" =>
        "](@ref tutorial-three-towns)",
    "](https://composablerecurrences.epiaware.org/stable/tutorials/)" =>
        "](@ref getting-started)",
    "](https://composablerecurrences.epiaware.org/stable/explanation/api-overview)" =>
        "](@ref api-overview)",
    "](https://composablerecurrences.epiaware.org/stable/benchmarks/performance)" =>
        "](@ref performance-summary)",
    "](https://composablerecurrences.epiaware.org/stable/tutorials/#extensions-overview)" =>
        "](@ref extensions-overview)",
    "](https://composablerecurrences.epiaware.org/stable/developer/)" =>
        "](@ref developer)",
    "](https://composablerecurrences.epiaware.org/stable/developer/trimming)" =>
        "](@ref trimming)",
    # The README's model blocks print nothing on the home page.
    "reports = delay(infections; gain = 0.4, history = seed)" =>
        "reports = delay(infections; gain = 0.4, history = seed)\nnothing # hide",
    "one_report = delay(one_town; gain = 0.4, history = one_seed)" =>
        "one_report = delay(one_town; gain = 0.4, history = one_seed)\nnothing # hide",
]

# Whether README ```julia blocks become runnable `@example readme` blocks on
# the home page. Keep `true` for real, runnable examples; set `false` when
# they are illustrative (placeholder names) and must not execute.
const README_EXECUTE = true

# README headings whose whole section (heading + body, to the next heading of
# the same or higher level) is dropped from the home page. The managed badge
# block is always stripped via its `<!-- badges:start/end -->` markers; this
# list is the package-owned hook for omitting any other named section. Leave
# empty to keep the whole README.
const INDEX_STRIP_SECTIONS = String[]

# Whether the build generates the benchmark page
# (`src/benchmarks/over-time.md`): the package-owned `docs/benchmarks.md`
# prose hook plus a summary table, trend plot, and one section per suite,
# rendered from the `benchmarks` branch timeline. Defaults to the
# `benchmarks` scaffold flag; `false` drops the page and its `pages.jl` nav
# entry. The trend plot needs `Plots` in `docs/Project.toml` (lazily loaded;
# degrades to a table-only page with an `@info` note when absent).
const BENCHMARK_PAGE = true

# Headline benchmark suites to keep on the performance-history page. A suite
# is the first `/`-segment of a benchmark's name (e.g. "AD gradients" in
# "AD gradients/Convolved Normal+Normal/ForwardDiff"). Empty keeps every
# suite; name a few when the full list makes the page too long.
const HISTORY_SUITES = String[]

# How many of the most-recent revisions (columns) to show in the overall
# summary and history ratio table. The published `table.md` can carry every
# benchmarked release; this caps the rendered table (and trend plot) so it
# stays readable. Columns are relabelled with commit dates.
const HISTORY_COMMITS = 5

# Ratio (median benchmark value at the most recent shown revision, over its
# value at the oldest shown revision) at or above which a suite's `Status`
# flags "⚠ reg". 1.1 == a 10% increase counts as a regression; raise for a
# noisier suite, lower for a stricter one. Must be > 1.0, or a suite with no
# change (or an improvement) would flag.
const HISTORY_REGRESSION_THRESHOLD = 1.1

# --- docs/pages.jl: the documentation skeleton ------------------------------
#
# `docs/pages.jl` is MANAGED: `scaffold`/`update` regenerate it on every run.
# The kit owns the top-level groups and their order: Home, Tutorials, How-to
# guides, Explanation, Reference, Benchmarks, PACKAGE_SECTIONS below,
# Development and Release notes. A group with no pages is left out. Name the
# package's pages here instead of editing `pages.jl`, each as a
# `"Title" => "page.md"` pair relative to its group's folder under
# `docs/src`, or a `"Title" => [...]` sub-group of them.

# Tutorials, under `TUTORIALS_SUBDIR` (`docs/src/tutorials/`). The overview,
# `tutorials/index.md`, comes first, then one sub-group per sub-folder.
const TUTORIALS = Pair{String, Any}[
    "Getting started" => [
        "Three towns, step by step" => "getting-started/three-towns.md",
        "Time units" => "getting-started/time-units.md",
    ],
    "Transmission" => [
        "Renewal then delay" => "transmission/renewal-then-delay.md",
        "Imported cases" => "transmission/imported-cases.md",
        "Reproduction number from a run" =>
            "transmission/reproduction-number.md",
        "Latent processes driving the reproduction number" =>
            "transmission/latent-processes.md",
        "Branching processes" => "transmission/transform.md",
    ],
    "Populations and places" => [
        "Vaccination" => "populations-and-places/vaccination.md",
        "Spatial models" => "populations-and-places/spatial-strata.md",
    ],
    "Delays and reporting" => [
        "Reporting triangle, case reproduction number and descendants" =>
            "delays-and-reporting/three-towns-forward.md",
        "Clinical outcomes" => "delays-and-reporting/clinical-outcomes.md",
        "Time-varying delays and kernels" =>
            "delays-and-reporting/time-varying-delays.md",
        "Occupancy and capacity" => "delays-and-reporting/occupancy.md",
        "Nowcasting" => "delays-and-reporting/nowcasting.md",
    ],
    "Forecasting and fitting" => [
        "Forecasting" => "forecasting-and-fitting/forecasting.md",
        "Conjugate estimation of the reproduction number" =>
            "forecasting-and-fitting/conjugate-reproduction-number.md",
        "Overdispersed counts" =>
            "forecasting-and-fitting/overdispersed-reproduction-number.md",
        "Particle filtering" =>
            "forecasting-and-fitting/particle-filter.md",
    ],
]

# How-to guides: task pages and the FAQ, under `docs/src/how-to/`.
const HOW_TO_GUIDES = Pair{String, Any}[
    "FAQ" => "faq.md",
]

# Explanation: concept pages, under `docs/src/explanation/`.
const EXPLANATION = Pair{String, Any}[
    "API overview" => "api-overview.md",
    "Operators" => "operators.md",
    "Shapes and couplings" => "shapes-and-couplings.md",
    "Modifiers" => "modifiers.md",
    "Gradient rules, AD backends, executors and GPU arrays" =>
        "adjoints-and-backends.md",
]

# Reference pages after the generated API pages and Extensions, under
# `docs/src/reference/`.
const REFERENCE = Pair{String, Any}[
    "References" => "references.md",
]

# Benchmark pages after the kit's own, under `docs/src/benchmarks/`.
const BENCHMARK_PAGES = Pair{String, Any}[
    "Performance" => "performance.md",
]

# Whole extra top-level groups for anything outside the skeleton, as
# `"Title" => content` pairs naming pages relative to `docs/src`. Placed after
# Benchmarks and before Development, in list order.
const PACKAGE_SECTIONS = Pair{String, Any}[]

# The one package-specific leaf in the managed "Development" group's fixed
# skeleton (Overview, Contributing, this leaf, Release process, Developer
# FAQ), relative to `docs/src`. The group appears only when this is set.
const DEVELOPMENT_EXTEND_PAGE = "Extending" => [
    "Writing new types" => "developer/extending.md",
    "Parameters and gradients" => "developer/extending-parameters.md",
    "Couplings" => "developer/extending-couplings.md",
    "Steps across strata" => "developer/extending-steps.md",
    "Traces" => "developer/extending-traces.md",
    "Depletion forms" => "developer/extending-forms.md",
    "Extension API" => "developer/extending-api.md",
    "Rules for every type" => "developer/extending-rules.md",
    "Performance" => "developer/extending-performance.md",
    "Trimmed builds and shared libraries" => "developer/trimming.md",
    "Testing and benchmarking" => "developer/testing.md",
    "Case study: a backend model" => "tutorials/backend-case-study.md",
]

# The managed developer pages this package writes itself, by file name under
# `docs/src/developer/`. A listed page is seeded once if missing and then
# never re-rendered. Both pages carry this package's own workflow, checks
# and release steps.
const DEVELOPMENT_OWNED_PAGES = ["contributing.md", "release-process.md"]
