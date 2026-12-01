# Verdicts for an interleaved A/B benchmark with an A/A noise band, used by
# `ab.jl`. Pure functions on the rows `matrix.jl` writes: nothing here runs
# a benchmark.
#
# A round holds three runs on one machine, each a fresh process: the base
# revision (`base`), the candidate (`cand`) and the base again (`base2`).
# The two base runs time the same code, so their ratio is noise. A cell,
# one `(target, case, size, arm)`, gets a verdict only when the candidate's
# ratio lies outside the band that noise sets.

using Printf: @sprintf
using Statistics: median, quantile

include(joinpath(@__DIR__, "matrix_report.jl"))

@doc raw"""
The statistics a verdict is read from: the minimum and the median time of
a cell.
A change counts only when both move outside their noise bands, so a
minimum that moves with the heap's state and a median that moves with the
machine's load do not count alone.
"""
const STATISTICS = ("min_ns", "median_ns")

@doc raw"""
The quantile of the pooled A/A ratios that sets a target's band.
At 0.9 one noisy cell among a target's twenty does not widen the band of
the rest; that cell's own largest ratio still widens its own.
"""
const BAND_QUANTILE = 0.9

@doc raw"The slots of a round, in the order of a round's first rotation."
const SLOTS = ("base", "cand", "base2")

_cell_key(r) = (r["target"], r["case"], r["size"], r["arm"])

@doc raw"""
    cell_times(rows, stat)

The time `stat` of each cell of a run that finished, by
`(target, case, size, arm)`.
"""
function cell_times(rows, stat)
    times = Dict{NTuple{4, String}, Float64}()
    for r in rows
        _ok(r) || continue
        t = _num(r, stat)
        isfinite(t) && t > 0 && (times[_cell_key(r)] = t)
    end
    return times
end

@doc raw"""
    read_rounds(dir)

The rounds under `dir`, each a NamedTuple of the rows of its `base`,
`cand` and `base2` runs, read from `dir/round-<r>/<slot>`.
A slot that has not run yet has no rows, so a report can be written while
the rounds are going.
"""
function read_rounds(dir)
    names = filter(startswith("round-"), readdir(dir))
    sort!(names; by = n -> parse(Int, n[7:end]))
    rows(d) = isdir(d) ? read_run(d).rows : Dict{String, String}[]
    return map(names) do n
        NamedTuple{Symbol.(SLOTS)}(map(s -> rows(joinpath(dir, n, s)), SLOTS))
    end
end

@doc raw"""
    log_ratios(rounds, stat)

The log ratios of each cell over the rounds: `aa`, the second base run over
the first, and `ab`, the candidate over the geometric mean of the two base
runs,

```math
a_r = \log \frac{b'_r}{b_r}, \qquad
d_r = \log \frac{c_r}{\sqrt{b_r b'_r}},
```

where ``b_r``, ``b'_r`` and ``c_r`` are the times of the cell in round
``r``.
A cell missing from a run of a round has no ratio for that round.
"""
function log_ratios(rounds, stat)
    aa = Dict{NTuple{4, String}, Vector{Float64}}()
    ab = Dict{NTuple{4, String}, Vector{Float64}}()
    for round in rounds
        b = cell_times(round.base, stat)
        c = cell_times(round.cand, stat)
        b2 = cell_times(round.base2, stat)
        for (k, t) in b
            haskey(b2, k) || continue
            push!(get!(aa, k, Float64[]), log(b2[k] / t))
            haskey(c, k) &&
                push!(get!(ab, k, Float64[]), log(c[k] / sqrt(t * b2[k])))
        end
    end
    return (; aa, ab)
end

@doc raw"""
    arm_ratios(rounds, stat; reference = "rule")

The log ratios of the `reference` arm over each other arm of the same
target, case and size: `aa`, the change of that ratio between the two base
runs of a round, and `ab`, the ratio in the candidate run.
Both arms of a ratio are timed in one process, so `aa` is the noise of a
ratio taken that way.
A cell's key names the other arm.
"""
function arm_ratios(rounds, stat; reference = "rule")
    aa = Dict{NTuple{4, String}, Vector{Float64}}()
    ab = Dict{NTuple{4, String}, Vector{Float64}}()
    for round in rounds
        b, b2 = _arm_logs(round.base, stat, reference),
            _arm_logs(round.base2, stat, reference)
        for (k, v) in _arm_logs(round.cand, stat, reference)
            push!(get!(ab, k, Float64[]), v)
        end
        for (k, v) in b
            haskey(b2, k) && push!(get!(aa, k, Float64[]), b2[k] - v)
        end
    end
    return (; aa, ab)
end

function _arm_logs(rows, stat, reference)
    times = cell_times(rows, stat)
    logs = Dict{NTuple{4, String}, Float64}()
    for (k, t) in times
        k[4] == reference && continue
        ref = get(times, (k[1], k[2], k[3], reference), nothing)
        ref === nothing || (logs[k] = log(ref / t))
    end
    return logs
end

@doc raw"""
    noise_bands(aa; q = BAND_QUANTILE)

The noise band of each cell from its A/A log ratios `aa`: the larger of the
`q` quantile of ``|a|`` pooled over the cells and rounds of the cell's
target, and the cell's own largest ``|a|``.
The pooled quantile gives a cell with few rounds the spread of its
neighbours; its own largest ratio widens the band of a cell that is noisier
than they are.
"""
function noise_bands(aa; q = BAND_QUANTILE)
    pooled = Dict{String, Vector{Float64}}()
    for (k, a) in aa
        append!(get!(pooled, k[1], Float64[]), abs.(a))
    end
    target = Dict(t => quantile(v, q) for (t, v) in pooled)
    return Dict(k => max(target[k[1]], maximum(abs, a)) for (k, a) in aa),
        target
end

@doc raw"""
    verdict(d, band)

`:slower`, `:faster` or `:same` for the log ratios `d` of a cell over the
rounds and its noise `band`: a change counts when every round has the same
sign and the median of `d` is outside the band.
"""
function verdict(d, band)
    isempty(d) && return :none
    m = median(d)
    abs(m) > band && all(x -> sign(x) == sign(m), d) || return :same
    return m > 0 ? :slower : :faster
end

@doc raw"""
    verdicts(ratios)

A row for each cell of `ratios`, a NamedTuple of `aa` and `ab` for each of
[`STATISTICS`](@ref): the cell's key, the ratio and band of each statistic
as plain ratios, the rounds it has, and its verdict.
A cell is `:slower` or `:faster` only when every statistic says so.
"""
function verdicts(ratios)
    bands = map(r -> first(noise_bands(r.aa)), ratios)
    cells = sort!(collect(keys(first(ratios).ab)))
    return map(cells) do k
        per = map(ratios, bands) do r, b
            d = get(r.ab, k, Float64[])
            band = get(b, k, NaN)
            (;
                ratio = isempty(d) ? NaN : exp(median(d)), band = exp(band),
                rounds = exp.(d),
                verdict = isnan(band) ? :none : verdict(d, band),
            )
        end
        vs = unique(map(p -> p.verdict, per))
        v = length(vs) == 1 ? only(vs) : :none in vs ? :none : :same
        (;
            target = k[1], case = k[2], size = k[3], arm = k[4], per,
            verdict = v,
        )
    end
end

@doc raw"""
    compare(rounds)

The verdicts of the candidate against the base, cell by cell, and of the
candidate's `rule` arm against each of its other arms.
"""
function compare(rounds)
    revisions = map(s -> log_ratios(rounds, s), STATISTICS)
    arms = map(s -> arm_ratios(rounds, s), STATISTICS)
    return (; revisions = verdicts(revisions), arms = verdicts(arms))
end

# ---- report ---------------------------------------------------------------

_pct(band) = @sprintf("±%.0f%%", 100 * (band - 1))
_ratio(x) = isnan(x) ? "n/a" : @sprintf("%.2f", x)
const _WORDS = Dict(
    :same => "within noise", :slower => "**slower**", :faster => "**faster**",
    :none => "no A/A",
)

function _table(io, rows, first_column)
    println(
        io, "| target | case | size | ", first_column,
        " | min ratio | band | median ratio | band | rounds (min) | verdict |"
    )
    println(io, "|:--|:--|:--|:--|--:|--:|--:|--:|:--|:--|")
    for r in rows
        lo, med = r.per
        println(
            io, "| ", r.target, " | ", r.case, " | ", r.size, " | ", r.arm,
            " | ", _ratio(lo.ratio), " | ", _pct(lo.band), " | ",
            _ratio(med.ratio), " | ", _pct(med.band), " | ",
            join(map(_ratio, lo.rounds), " "), " | ", _WORDS[r.verdict], " |"
        )
    end
    return println(io)
end

function _summary(io, rows)
    for t in unique(map(r -> r.target, rows))
        mine = filter(r -> r.target == t, rows)
        n(v) = count(r -> r.verdict == v, mine)
        println(
            io, "- ", t, ": ", length(mine), " cells, ", n(:faster),
            " faster, ", n(:slower), " slower, ", n(:same), " within noise."
        )
    end
    return println(io)
end

@doc raw"""
    ab_report(dir; base, cand)

The Markdown report of the rounds under `dir`, with the revisions named
`base` and `cand`.
"""
function ab_report(dir; base = "base", cand = "candidate")
    rounds = read_rounds(dir)
    out = compare(rounds)
    io = IOBuffer()
    println(io, "# Interleaved comparison: ", cand, " against ", base, "\n")
    println(
        io, length(rounds), " rounds on one machine. ",
        "Each round runs the base, the candidate and the base again, ",
        "each in a fresh process, in an order that rotates by round."
    )
    println(
        io, "A ratio is the candidate's time over the geometric mean of ",
        "the two base runs, and the median over rounds is shown."
    )
    println(
        io, "The band is the noise of the two base runs against each ",
        "other: the larger of the ", round(Int, 100 * BAND_QUANTILE),
        "th percentile over the target's cells and the cell's own largest."
    )
    println(
        io, "A cell is faster or slower only when its minimum and its ",
        "median are both outside their bands and every round agrees.\n"
    )
    println(io, "## Candidate against base\n")
    _summary(io, out.revisions)
    changed = filter(r -> r.verdict in (:faster, :slower), out.revisions)
    if isempty(changed)
        println(io, "No cell is outside its noise band.\n")
    else
        println(io, "Cells outside their noise band:\n")
        _table(io, changed, "arm")
    end
    println(io, "<details><summary>Every cell</summary>\n")
    _table(io, out.revisions, "arm")
    println(io, "</details>\n")
    println(io, "## The package's rule against the other arms\n")
    println(
        io, "The ratio is the `rule` arm's time over the named arm's, in ",
        "the candidate: below one the package is faster.\n"
    )
    _table(io, out.arms, "against")
    return String(take!(io))
end

@doc raw"""
    ab_tsv(dir)

The verdict rows of the rounds under `dir` as tab-separated text, one row a
cell and comparison, for plotting.
"""
function ab_tsv(dir)
    out = compare(read_rounds(dir))
    io = IOBuffer()
    println(
        io, join(
            (
                "comparison", "target", "case", "size", "arm", "min_ratio",
                "min_band", "median_ratio", "median_band", "verdict",
            ), '\t'
        )
    )
    for (name, rows) in pairs(out), r in rows
        lo, med = r.per
        println(
            io, join(
                (
                    name, r.target, r.case, r.size, r.arm, lo.ratio, lo.band,
                    med.ratio, med.band, r.verdict,
                ), '\t'
            )
        )
    end
    return String(take!(io))
end
