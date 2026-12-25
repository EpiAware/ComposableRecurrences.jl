# The Performance page's figures and sentences: `benchmark/figures.jl` on
# `benchmark/results/docs.csv` and on the results that the benchmark history
# workflow deploys to the `benchmarks` branch. The docs build times nothing.
module PerformancePage

    using CairoMakie: with_theme, Figure, save
    using ComposableRecurrences: ComposableRecurrences
    using EpiAwarePackageTools.DocsBuild: published_benchmark_results,
        published_benchmark_revision
    using Markdown: Markdown

    export hand_loops, plain_ad, hand_rules, tracked, provenance_note

    const ROOT = pkgdir(ComposableRecurrences)

    include(joinpath(ROOT, "benchmark", "figures.jl"))

    const DOCS = joinpath(ROOT, "benchmark", "results", "docs.csv")
    const REVERSE = ["Mooncake reverse", "Enzyme reverse"]

    unavailable() = Markdown.parse(
        "The benchmark results are not available in this build."
    )

    # The geometric mean, the range and the number above one of the ratios
    # on each target, one sentence a target.
    function summary(ratios, other)
        titles = Dict(EXAMPLE_TARGETS)
        lines = map(unique(r.target for r in ratios)) do target
            x = [r.ratio for r in ratios if r.target == target]
            mean = exp(sum(log, x) / length(x))
            string(
                "- ", titles[target], ": the package takes ", two(mean),
                " times the time of ", other, " as a geometric mean over ",
                length(x), " examples, from ", two(minimum(x)), " to ",
                two(maximum(x)), ", and is slower on ", count(>(1), x), "."
            )
        end
        return Markdown.parse(join(lines, "\n"))
    end
    function two(x)
        r = round(x; sigdigits = 2)
        return isinteger(r) ? string(round(Int, r)) : string(r)
    end

    # The figure of the package against `reference` on `targets`, and the
    # sentences that summarise it.
    function compare(reference, other; targets = first.(EXAMPLE_TARGETS))
        isfile(DOCS) || return unavailable(), unavailable()
        rows = read_csv(DOCS)
        fig = with_theme(theme()) do
            examples_figure(rows, reference; targets)
        end
        return fig, summary(example_ratios(rows, reference; targets), other)
    end

    hand_loops() = compare("hand loop", "the hand-written loop")
    plain_ad() = compare("plain AD", "plain AD"; targets = REVERSE)
    function hand_rules()
        return compare(
            "hand rules", "the loop with hand-written rules";
            targets = ["Mooncake reverse"]
        )
    end

    # The machine and revision of `benchmark/results/docs.csv`.
    function provenance_note()
        isfile(DOCS) || return unavailable()
        return Markdown.parse(provenance(read_csv(DOCS)))
    end

    # The range over the cases of each backend's gradient time over the
    # forward run's time, one list item a backend.
    function cost_lines(file)
        times = tracked_times(file)
        primal = Dict(r.case => r.min_us for r in times if r.target == "primal")
        targets = unique(
            r.target for r in times
                if r.target != "primal" && haskey(primal, r.case)
        )
        return map(targets) do target
            x = [
                r.min_us / primal[r.case] for r in times
                    if r.target == target && haskey(primal, r.case)
            ]
            string(
                "- ", target, ": from ", two(minimum(x)), " to ",
                two(maximum(x)), " times the forward run, over ", length(x),
                " cases."
            )
        end
    end

    # The figure of the tracked suite and the sentences that give its
    # revision and the range of each backend.
    function tracked()
        file = published_benchmark_results(ROOT)
        file === nothing && return unavailable(), unavailable()
        times = tracked_times(file)
        primal = Set(r.case for r in times if r.target == "primal")
        any(r -> r.target != "primal" && r.case in primal, times) ||
            return unavailable(), unavailable()
        fig = with_theme(() -> tracked_figure(times), theme())
        rev = published_benchmark_revision(ROOT)
        revision = rev === nothing ? "the latest commit on `main`" :
            "revision `$(first(rev, 8))`"
        note = "Timed at $revision by the benchmark history workflow, on a " *
            "GitHub-hosted `ubuntu-latest` runner."
        return fig, Markdown.parse(join([note; ""; cost_lines(file)], "\n"))
    end

end

using .PerformancePage
