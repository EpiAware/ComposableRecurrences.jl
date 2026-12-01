# The docs pages' performance plots, read from
# `benchmark/results/docs.csv`: the minimum time of each method on the
# forward run and each gradient backend. A page includes this file and
# calls `performance_plot(block)` or `speedup_plot()`, so the docs build
# times nothing itself.
module DocsPerformance

    using AlgebraOfGraphics, CairoMakie, DataFramesMeta
    using ComposableRecurrences: ComposableRecurrences
    using Markdown: Markdown

    export performance_plot, speedup_plot

    const RESULTS = joinpath(
        pkgdir(ComposableRecurrences), "benchmark", "results", "docs.csv"
    )

    const TARGETS = [
        "primal" => "Forward run", "ForwardDiff" => "ForwardDiff",
        "Mooncake reverse" => "Mooncake", "Enzyme reverse" => "Enzyme",
    ]

    # The method name of the package run with its rules turned off.
    const PLAIN_AD = "plain AD"

    # The targets that call the package's rules: a forward-mode `PLAIN_AD`
    # time would time the same code as the package's.
    const RULE_TARGETS = ["Mooncake reverse", "Enzyme reverse"]

    # The results as a table of strings, or `nothing` when the file is absent.
    function read_results(file)
        isfile(file) || return nothing
        lines = readlines(file)
        header = Symbol.(split(first(lines), ','))
        rows = split.(lines[2:end], ',')
        return DataFrame(
            [h => String.(getindex.(rows, i)) for (i, h) in enumerate(header)]
        )
    end

    # The revision, whether the reverse backends ran with the package's rules,
    # and the methods a backend could not differentiate, one sentence a line.
    function caption(rows)
        revision = join(unique(rows.revision), ", ")
        reverse = ["Mooncake reverse", "Enzyme reverse"]
        rules = unique(@subset(rows, in.(:target, Ref(reverse))).rules)
        lines = [
            "Minimum times at revision $revision.",
            "The Mooncake and Enzyme bars run " *
                (rules == ["true"] ? "with" : "without") * " the package's rules.",
            "The forward run and ForwardDiff do not use them.",
        ]
        failed = @subset(rows, :status .== "error")
        if !isempty(failed)
            names = Dict(TARGETS)
            push!(
                lines, "No bar: " * join(unique(getindex.(Ref(names), failed.target)), ", ") *
                    " could not differentiate " * join(unique(failed.method), " or ") * "."
            )
        end
        return join(lines, '\n')
    end

    """
        performance_plot(block; size = nothing, file = RESULTS)

    Bars of the minimum time of each method of `block` in `file`, on the
    forward run and each gradient backend, on a log scale.
    `size` picks one of the block's sizes, such as `"T200_L20_S3"`; the last
    one in the file by default.
    """
    function performance_plot(block; size = nothing, file = RESULTS)
        bench = read_results(file)
        bench === nothing && return Markdown.parse(
            "The benchmark results are not available in this build."
        )
        rows = @subset(bench, :block .== block)
        isempty(rows) && throw(ArgumentError("no block $(repr(block)) in $file"))
        rows = @subset(rows, :size .== something(size, last(rows.size)))
        # Plain-AD rows are drawn by `speedup_plot`, not as bars.
        rows = @subset(rows, :method .!= PLAIN_AD)
        methods = unique(rows.method)
        timed = @chain rows begin
            @subset(:status .== "ok", in.(:target, Ref(first.(TARGETS))))
            @transform(:min_us = parse.(Float64, :min_us))
        end
        # The decade at or below half the shortest bar, so every bar shows.
        floor_us = 10.0^floor(log10(minimum(timed.min_us) / 2))
        fg = @chain timed begin
            data(_) * mapping(
                :target => renamer(TARGETS...) => "",
                :min_us => "Minimum time (μs)",
                color = :method => sorter(methods...) => "",
                dodge = :method => sorter(methods...) => "",
            ) * visual(BarPlot, fillto = floor_us)
            draw(
                _; axis = (yscale = log10,), figure = (size = (800, 460),),
                legend = (position = :bottom,)
            )
        end
        Label(
            fg.figure[end + 1, :], caption(rows); tellwidth = false, fontsize = 12
        )
        return fg
    end

    # The method a block's package time is compared with: its hand loop, or
    # its first hand-loop variant, or `nothing` for a block without one.
    function reference_method(methods)
        "hand loop" in methods && return "hand loop"
        i = findfirst(m -> startswith(m, "hand loop"), methods)
        return i === nothing ? nothing : methods[i]
    end

    # The minimum time of `method` on `target` in `rows`, or `nothing`.
    function min_time(rows, method, target)
        hit = @subset(rows, :method .== method, :target .== target, :status .== "ok")
        return isempty(hit) ? nothing : parse(Float64, only(hit.min_us))
    end

    # The reference's minimum time over the package's on `target`, or
    # `nothing` when either time is missing.
    function ratio(rows, ref, target)
        pkg = min_time(rows, "ComposableRecurrences", target)
        other = min_time(rows, ref, target)
        return (pkg === nothing || other === nothing) ? nothing : other / pkg
    end

    # Each block of `bench` with a package row and a reference, as
    # `(block, rows, ref)`: its rows at its largest size, and its hand loop,
    # or its hand rules when `reference = :hand_rules`.
    function compared_blocks(bench, reference)
        blocks = Tuple{String, DataFrame, String}[]
        for block in unique(bench.block)
            rows = @subset(bench, :block .== block)
            rows = @subset(rows, :size .== last(rows.size))
            methods = unique(rows.method)
            ref = reference === :hand_rules ?
                ("hand rules" in methods ? "hand rules" : nothing) :
                reference_method(methods)
            (ref === nothing || !("ComposableRecurrences" in methods)) && continue
            push!(blocks, (block, rows, ref))
        end
        return blocks
    end

    # The name each block has on the docs pages.
    const EXAMPLES = [
        "naive vs package" => "Three towns",
        "backend renewal" => "Case study: renewal",
        "backend patches" => "Case study: patches",
        "backend delay" => "Case study: delay",
        "renewal" => "Renewal then delay",
        "vaccination" => "Vaccination",
        "imports" => "Imported cases",
        "clinical outcomes" => "Clinical outcomes",
        "forecasting" => "Forecasting",
        "reproduction number" => "Reproduction number",
        "spatial strata" => "Spatial models",
        "occupancy" => "Occupancy and capacity",
        "latent processes" => "Latent processes",
        "time-varying delays" => "Time-varying delays",
        "transform" => "Branching processes",
    ]

    # What each reference is, for the axis label.
    const REFERENCES = (
        hand_loop = "Hand loop", plain_ad = "Plain AD",
        hand_rules = "Hand loop with hand rules",
    )

    """
        speedup_plot(; reference = :hand_loop, file = RESULTS)

    One point per example of `file` at its largest size, in one panel per
    target: the reference's minimum time over the package's, on a log scale.
    Right of the line at 1 the package is faster; left of it, slower.
    `reference = :hand_loop` compares with each example's hand-written loop,
    differentiated by the same backend.
    `reference = :plain_ad` compares with the package with its rules turned
    off, on the reverse backends, the only ones that call the rules.
    `reference = :hand_rules` compares with the hand loop given hand-written
    Mooncake rules, in the examples that have them.
    """
    function speedup_plot(; reference = :hand_loop, file = RESULTS)
        bench = read_results(file)
        bench === nothing && return Markdown.parse(
            "The benchmark results are not available in this build."
        )
        targets = reference === :hand_loop ? TARGETS :
            reference === :plain_ad ? TARGETS[3:4] : TARGETS[3:3]
        blocks = compared_blocks(
            bench, reference === :hand_rules ? :hand_rules : :hand_loop
        )
        names = Dict(EXAMPLES)
        points = DataFrame(example = String[], target = String[], ratio = Float64[])
        for (block, rows, ref) in blocks, (target, _) in targets
            r = ratio(rows, reference === :plain_ad ? PLAIN_AD : ref, target)
            r === nothing && continue
            push!(points, (get(names, block, block), target, r))
        end
        order = reverse(unique(points.example))
        panel = :target => renamer(targets...)
        label = "$(REFERENCES[reference]) time over package time"
        marks = data(points) * mapping(
            :ratio => label, :example => sorter(order...) => ""; col = panel
        ) * visual(Scatter, markersize = 11)
        line = data(DataFrame(target = first.(targets), ratio = 1.0)) *
            mapping(:ratio => label; col = panel) *
            visual(VLines, color = :gray50, linestyle = :dash)
        ticks = [0.5, 1.0, 2.0, 5.0, 10.0, 20.0]
        fg = draw(
            line + marks;
            axis = (xscale = log10, xticks = (ticks, ["0.5×", "1×", "2×", "5×", "10×", "20×"])),
            figure = (size = (800, 120 + 24 * length(order)),)
        )
        Label(
            fg.figure[end + 1, :],
            "Right of the dashed line the package is faster.\n" *
                "Minimum times at each example's largest size, revision " *
                "$(join(unique(bench.revision), ", ")).";
            tellwidth = false, fontsize = 12
        )
        return fg
    end

end # module DocsPerformance

using .DocsPerformance: performance_plot, speedup_plot
