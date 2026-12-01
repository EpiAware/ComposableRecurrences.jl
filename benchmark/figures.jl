#!/usr/bin/env julia
# Draw the performance figures for the docs from the benchmark results.
#
#   julia --project=docs benchmark/figures.jl AB_DIR [OUT_DIR]
#       [--routes=benchmark/results/routes.tsv] [--format=svg|png]
#
# `AB_DIR` is a result directory of `ab.jl`, whose `ab.tsv` gives
# `revisions.svg`, `hand_written.svg` and `rule_gain.svg`.
# The routes file, written by `routes/run.jl`, gives `routes.svg` and
# `devices.svg`.
# `OUT_DIR` defaults to `docs/src/assets/benchmarks`.
#
# Each figure is one measure on one axis, a ratio or a time on a log scale,
# with the cases down the side.

using CairoMakie

# ---- style ----------------------------------------------------------------

# Categorical colours in a fixed order, a grey for what is within noise and
# two poles for a change, on a white surface.
const SERIES = [
    "#257de0", "#f47230", "#00b894", "#f2a600", "#ee7fac", "#008a17",
]
const INK, INK2, GRID, AXIS = "#191919", "#666666", "#e7e7e7", "#c2c2c2"
const FASTER, SLOWER, NOISE = "#1b64be", "#dc3c3d", "#9c9c9c"
const TARGET_ORDER = [
    "primal", "ForwardDiff", "Mooncake reverse", "Mooncake forward",
    "Enzyme reverse", "Enzyme forward",
]

function theme()
    return Theme(;
        fontsize = 12, textcolor = INK, backgroundcolor = :white,
        Axis = (;
            xgridcolor = GRID, ygridvisible = false, spinewidth = 1,
            topspinevisible = false, rightspinevisible = false,
            leftspinecolor = AXIS, bottomspinecolor = AXIS,
            xtickcolor = AXIS, ytickcolor = AXIS, xticklabelcolor = INK2,
            yticklabelcolor = INK2, titlealign = :left, titlesize = 12,
            xlabelcolor = INK2, ylabelcolor = INK2,
        ),
        Legend = (;
            framevisible = false, labelcolor = INK2, patchsize = (14, 10),
        ),
    )
end

# ---- data -----------------------------------------------------------------

@doc raw"""
    read_tsv(file)

The rows of a tab-separated file with a header line, as NamedTuples of
strings, skipping `# ` lines.
"""
function read_tsv(file)
    lines = filter(l -> !startswith(l, "# "), readlines(file))
    names = Tuple(Symbol.(split(first(lines), '\t')))
    return [NamedTuple{names}(Tuple(split(l, '\t'))) for l in lines[2:end]]
end

_f(x) = parse(Float64, x)
_cell(r) = replace(string(r.case, "  ", r.size), "_" => " ")
_targets(rows) = filter(t -> any(r -> r.target == t, rows), TARGET_ORDER)
# Round ratios within the limits: finer ones when the limits are within a
# factor of three of one.
function _ratio_ticks(lo, hi)
    fine = [0.5, 0.67, 0.8, 1, 1.25, 1.5, 2]
    coarse = [0.01, 0.02, 0.05, 0.1, 0.2, 0.5, 1, 2, 5, 10, 20, 50, 100]
    return filter(t -> lo <= t <= hi, lo > 1 / 3 && hi < 3 ? fine : coarse)
end
_ticklabel(t) = isinteger(t) ? string(round(Int, t)) : string(t)

# The cells of `rows` in a fixed order, as the y positions of a panel.
function _positions(rows)
    cells = unique(map(_cell, rows))
    n = length(cells)
    return Dict(c => n - i + 1 for (i, c) in enumerate(cells)), cells
end

function _ratio_axis(where, title, cells, limits; xlabel, labels = true)
    ticks = _ratio_ticks(limits...)
    return Axis(
        where; title, xlabel, xscale = log10,
        limits = (limits, (0.3, length(cells) + 0.7)),
        xticks = (ticks, _ticklabel.(ticks)),
        yticks = (1:length(cells), reverse(cells)),
        yticklabelsvisible = labels, yticksvisible = false,
    )
end

function _limits(values)
    return min(0.8, 0.8 * minimum(values)), max(1.25, 1.25 * maximum(values))
end

# ---- candidate against base -----------------------------------------------

const VERDICT_STYLE = Dict(
    "same" => (NOISE, :circle, "within noise"),
    "faster" => (FASTER, :ltriangle, "faster"),
    "slower" => (SLOWER, :rtriangle, "slower"),
    "none" => (NOISE, :xcross, "no A/A"),
)

@doc raw"""
    revisions_figure(rows; arm = "rule")

The candidate's time over the base's for each cell of `arm`, a panel a
target: a mark at the median ratio of the rounds, on the cell's A/A noise
band.
A mark is coloured and pointed only when the cell's verdict is a change.
"""
function revisions_figure(rows; arm = "rule")
    rows = filter(r -> r.comparison == "revisions" && r.arm == arm, rows)
    ys, cells = _positions(rows)
    targets = _targets(rows)
    values = [_f(r.min_ratio) for r in rows if r.min_ratio != "NaN"]
    bands = [_f(r.min_band) for r in rows if r.min_band != "NaN"]
    limits = _limits([values; bands; inv.(bands)])
    height = 150 + 17 * length(cells) * cld(length(targets), 3)
    fig = Figure(; size = (980, height))
    for (i, t) in enumerate(targets)
        row, col = fldmod1(i, 3)
        ax = _ratio_axis(
            fig[row, col], t, cells, limits;
            xlabel = "candidate time / base time", labels = col == 1
        )
        vlines!(ax, 1; color = AXIS, linewidth = 1)
        for r in filter(r -> r.target == t, rows)
            y, b = ys[_cell(r)], _f(r.min_band)
            isnan(b) || linesegments!(
                ax, [(1 / b, y), (b, y)]; color = (NOISE, 0.35), linewidth = 7
            )
            color, marker, _ = VERDICT_STYLE[r.verdict]
            scatter!(
                ax, [_f(r.min_ratio)], [y]; color, marker, markersize = 11,
                strokecolor = :white, strokewidth = 1.5
            )
        end
    end
    used = filter(["same", "faster", "slower", "none"]) do v
        any(r -> r.verdict == v, rows)
    end
    marks = map(used) do v
        color, marker, _ = VERDICT_STYLE[v]
        MarkerElement(; color, marker, markersize = 11)
    end
    band = LineElement(; color = (NOISE, 0.35), linewidth = 7)
    Legend(
        fig[0, 1:min(3, length(targets))], [marks; band],
        [[VERDICT_STYLE[v][3] for v in used]; "A/A noise band"];
        orientation = :horizontal, halign = :left
    )
    return fig
end

# ---- the rule against other arms ------------------------------------------

@doc raw"""
    arms_figure(rows, arms; xlabel, targets)

The `rule` arm's time over each of `arms`, a panel a target and a colour an
arm: left of one the package's rule is faster.
"""
function arms_figure(rows, arms; xlabel, targets = TARGET_ORDER)
    rows = filter(rows) do r
        r.comparison == "arms" && r.arm in arms && r.target in targets &&
            r.min_ratio != "NaN"
    end
    ys, cells = _positions(rows)
    targets = _targets(rows)
    limits = _limits([_f(r.min_ratio) for r in rows])
    ncol = min(3, length(targets))
    height = 150 + 17 * length(cells) * cld(length(targets), ncol)
    fig = Figure(; size = (330 * ncol, height))
    present = filter(a -> any(r -> r.arm == a, rows), arms)
    for (i, t) in enumerate(targets)
        row, col = fldmod1(i, ncol)
        ax = _ratio_axis(
            fig[row, col], t, cells, limits; xlabel, labels = col == 1
        )
        vlines!(ax, 1; color = AXIS, linewidth = 1)
        for (k, a) in enumerate(present)
            mine = filter(r -> r.target == t && r.arm == a, rows)
            isempty(mine) && continue
            scatter!(
                ax, [_f(r.min_ratio) for r in mine],
                [ys[_cell(r)] for r in mine]; color = SERIES[k],
                markersize = 10, strokecolor = :white, strokewidth = 1.5
            )
        end
    end
    if length(present) > 1
        marks = [
            MarkerElement(;
                color = SERIES[k], marker = :circle, markersize = 10
            ) for k in eachindex(present)
        ]
        Legend(
            fig[0, 1:ncol], marks, present; orientation = :horizontal,
            halign = :left
        )
    end
    return fig
end

# ---- routes and devices ---------------------------------------------------

const ROUTES = ["step_pullback", "local derivative", "plain AD"]

@doc raw"""
    routes_figure(rows; S = "1")

The gradient time of the user-written modifier by route, a panel a backend,
at `S` strata on host arrays.
"""
function routes_figure(rows; S = "1")
    rows = filter(rows) do r
        r.S == S && r.array == "Array" && r.via != "rule passes"
    end
    backends = unique(r.backend for r in rows)
    fig = Figure(; size = (330 * length(backends), 190))
    for (i, b) in enumerate(backends)
        mine = filter(r -> r.backend == b, rows)
        times = map(ROUTES) do route
            _f(only(r for r in mine if r.route == route).time_ns) / 1.0e3
        end
        ax = Axis(
            fig[1, i]; title = b, xlabel = "gradient time (µs)",
            yticks = (1:3, reverse(ROUTES)), yticklabelsvisible = i == 1,
            yticksvisible = false,
            limits = ((0, 1.25 * maximum(times)), (0.4, 3.6)),
        )
        barplot!(
            ax, 3:-1:1, times; direction = :x, color = SERIES[1], width = 0.45
        )
        text!(
            ax, times, 3:-1:1;
            text = [string(round(t; sigdigits = 3)) for t in times],
            align = (:left, :center), offset = (5, 0), color = INK,
            fontsize = 11
        )
    end
    return fig
end

@doc raw"""
    devices_figure(rows; backend)

The time of the rule's forward and reverse pass against the number of
strata, a line an array type and a panel a route.
"""
function devices_figure(rows; backend = first(rows).backend)
    rows = filter(r -> r.backend == backend && r.via == "rule passes", rows)
    arrays = unique(r.array for r in rows)
    routes = filter(x -> any(r -> r.route == x, rows), ROUTES)
    fig = Figure(; size = (360 * length(routes), 300))
    strata = sort!(unique(_f(r.S) for r in rows))
    decades = 10.0 .^ (0:6)
    for (i, route) in enumerate(routes)
        ax = Axis(
            fig[1, i]; title = "rule passes, $route", xlabel = "strata",
            ylabel = i == 1 ? "time (µs)" : "", xscale = log10, yscale = log10,
            ygridvisible = true, ygridcolor = GRID,
            xticks = (strata, string.(round.(Int, strata))),
            yticks = (decades, string.(round.(Int, decades))),
        )
        for (k, a) in enumerate(arrays)
            mine = filter(r -> r.route == route && r.array == a, rows)
            sort!(mine; by = r -> _f(r.S))
            scatterlines!(
                ax, [_f(r.S) for r in mine],
                [_f(r.time_ns) / 1.0e3 for r in mine]; color = SERIES[k],
                linewidth = 2, markersize = 9, strokecolor = :white,
                strokewidth = 1.5, label = a
            )
        end
        i == length(routes) && axislegend(ax; position = :rb)
    end
    return fig
end

# ---- main -----------------------------------------------------------------

function figures_main(args)
    pos = filter(a -> !startswith(a, "--"), args)
    k = findfirst(startswith("--routes="), args)
    here = @__DIR__
    routes = k === nothing ? joinpath(here, "results", "routes.tsv") :
        args[k][10:end]
    out = mkpath(
        get(pos, 2, joinpath(here, "..", "docs", "src", "assets", "benchmarks"))
    )
    figures = Pair{String, Any}[]
    if !isempty(pos)
        rows = read_tsv(joinpath(first(pos), "ab.tsv"))
        push!(
            figures, "revisions" => revisions_figure(rows),
            "hand_written" => arms_figure(
                rows, ["loop", "handrule", "accumulate", "copy loop"];
                xlabel = "package time / hand-written time"
            ),
            "rule_gain" => arms_figure(
                rows, ["NoAdjoint", "local"];
                xlabel = "rule time / time without it",
                targets = ["Mooncake reverse", "Enzyme reverse"]
            ),
        )
    end
    if isfile(routes)
        rows = read_tsv(routes)
        push!(
            figures, "routes" => routes_figure(rows),
            "devices" => devices_figure(rows),
        )
    end
    f = findfirst(startswith("--format="), args)
    format = f === nothing ? "svg" : args[f][10:end]
    for (name, fig) in figures
        file = joinpath(out, string(name, ".", format))
        save(file, fig; px_per_unit = 2)
        println("wrote ", file)
    end
    return nothing
end

if abspath(PROGRAM_FILE) == @__FILE__()
    with_theme(() -> figures_main(ARGS), theme())
end
