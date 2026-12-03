# MANAGED by EpiAwarePackageTools.scaffold — do not edit by hand.
# EPIAWARE_MANAGED_PAGES
#
# The docs navigation tree, regenerated on every `scaffold`/`update`. Group
# labels, ordering and placement are the kit's; a package adds its own
# content through `docs/docs_config.jl` (PACKAGE_TUTORIALS, PACKAGE_SECTIONS,
# DEVELOPMENT_EXTEND_PAGE, GETTING_STARTED_FAQ) rather than editing this file
# — any edit made here is overwritten on the next sync (#170/#328/#354).
#
# The Extensions group is written from whatever `[extensions]` the package
# declares in Project.toml, one entry per extension pointing at a page under
# `docs/src/extensions/`; a build drops any entry whose page is missing.
#
# The Benchmarks entry is written with `benchmarks = true`, `ad = true`, or
# both: its own top-level nav group under `docs/src/benchmarks/`, never
# nested inside Tutorials. Performance over time appears with
# `benchmarks = true`, the AD-comparison report with `ad = true`. That report
# is the only AD page the kit writes; the AD-backends tutorial that used to sit
# under Getting started is retired, and its `ad-backends` anchor moved onto the
# report.
#
# Every entry must resolve to a page the package writes or `make.jl`
# generates. Docs about the kit itself live on the kit's own site (#194).

pages = [
    "Home" => "index.md",
    # Authored quickstart, distinct from the README-derived home page. The
    # optional FAQ and the package's own tutorials are both supplied from
    # docs_config.jl.
    "Getting started" => [
        "Overview" => "getting-started/index.md",
        "FAQ" => "getting-started/faq.md",
        "Three towns, step by step" => "getting-started/three-towns.md",
        "Time units" => "getting-started/time-units.md",
        "Transmission" => [
            "Renewal then delay" => "getting-started/tutorials/renewal-then-delay.md",
            "Imported cases" => "getting-started/tutorials/imported-cases.md",
            "Reproduction number from a run" => "getting-started/tutorials/reproduction-number.md",
            "Latent processes driving the reproduction number" => "getting-started/tutorials/latent-processes.md",
            "Branching processes" => "getting-started/tutorials/transform.md",
        ],
        "Populations and places" => [
            "Vaccination" => "getting-started/tutorials/vaccination.md",
            "Spatial models" => "getting-started/tutorials/spatial-strata.md",
        ],
        "Delays and reporting" => [
            "Reporting triangle, case reproduction number and descendants" => "getting-started/tutorials/three-towns-forward.md",
            "Clinical outcomes" => "getting-started/tutorials/clinical-outcomes.md",
            "Time-varying delays and kernels" => "getting-started/tutorials/time-varying-delays.md",
            "Occupancy and capacity" => "getting-started/tutorials/occupancy.md",
            "Nowcasting" => "getting-started/tutorials/nowcasting.md",
        ],
        "Forecasting and fitting" => [
            "Forecasting" => "getting-started/tutorials/forecasting.md",
            "Conjugate estimation of the reproduction number" => "getting-started/tutorials/conjugate-reproduction-number.md",
            "Particle filtering" => "getting-started/tutorials/particle-filter.md",
        ],
    ],
    "API reference" => [
        "Public API" => "lib/public.md",
        "Internal API" => "lib/internals.md",
    ],
    "Extensions" => [
        "ADTypes + DifferentiationInterface" => "extensions/differentiation-interface.md",
        "ADTypes + Enzyme + EnzymeTestUtils" => "extensions/enzyme-test-utils.md",
        "ADTypes + Mooncake + Random" => "extensions/mooncake.md",
        "Adapt + KernelAbstractions" => "extensions/kernel-abstractions.md",
        "Adapt + KernelAbstractions + Reactant" => "extensions/reactant-kernel-abstractions.md",
        "CensoredDistributions + Distributions" => "extensions/censored-distributions.md",
        "Distributions" => "extensions/distributions.md",
        "Enzyme" => "extensions/enzyme.md",
        "FFTW" => "extensions/fftw.md",
        "Functors" => "extensions/functors.md",
        "GPUArrays + KernelAbstractions" => "extensions/gpuarrays.md",
        "LogExpFunctions" => "extensions/log-exp-functions.md",
        "Reactant" => "extensions/reactant.md",
    ],
    "Benchmarks" => [
        "Performance over time" => "benchmarks/over-time.md",
        "AD comparison" =>
            "benchmarks/ad-comparison.md",
    ],
    "Performance" => "performance/index.md",
    "How it works" => [
        "API overview" => "explanation/api-overview.md",
        "Operators" => "explanation/operators.md",
        "Shapes and couplings" => "explanation/shapes-and-couplings.md",
        "Modifiers" => "explanation/modifiers.md",
        "Gradient rules, AD backends, executors and GPU arrays" => "explanation/adjoints-and-backends.md",
    ],
    "References" => "references.md",
    "Development" => [
        "Overview" => "developer/index.md",
        "Contributing" => "developer/contributing.md",
        "Extending" => [
            "Writing new types" => "developer/extending.md",
            "Parameters and gradients" => "developer/extending-parameters.md",
            "Couplings" => "developer/extending-couplings.md",
            "Steps across strata" => "developer/extending-steps.md",
            "Traces" => "developer/extending-traces.md",
            "Depletion forms" => "developer/extending-forms.md",
            "Extension API" => "developer/extending-api.md",
            "Rules for every type" => "developer/extending-rules.md",
            "Performance and trimming" => "developer/extending-performance.md",
            "Testing and benchmarking" => "developer/testing.md",
            "Case study: a backend model" => "getting-started/tutorials/backend-case-study.md",
        ],
        "Release process" => "developer/release-process.md",
        "Developer FAQ" => "developer/faq.md",
    ],
    # Generated by `make.jl` from the repo's published GitHub releases; the
    # page degrades to a link when they cannot be fetched, so the entry is
    # always safe to keep.
    "Release notes" => "release-notes.md",
]
