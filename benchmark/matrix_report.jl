#!/usr/bin/env julia
# Turn a `matrix.jl` result directory into a Markdown report: a target ×
# case table (median time, allocations, ratio to the fastest gradient), the
# rule gain of each backend (NoAdjoint / rule), the design bars, flagged
# opportunities and, given a previous run, its regressions.
#
#   julia benchmark/matrix_report.jl DIR [PREVIOUS_DIR] [--out=FILE]
#       [--docs=benchmark/results/docs.csv]
#       [--extension=benchmark/results/extension.csv]
#
# `--docs` also writes the docs table from the `docs` tier of DIR, and
# `--extension` the routes of a user's extension from its `extension` tier.
#
# A change counts as a regression or an improvement only when the minimum
# and the median both move by at least `THRESHOLD`, so noise on a shared
# host that moves one of them is not reported.

using Printf: @sprintf

const THRESHOLD = 1.1
const RULE_BAR = 1.1
const GRADIENT_ORDER = [
    "ForwardDiff", "Mooncake reverse", "Mooncake forward", "Enzyme reverse",
    "Enzyme forward",
]

# Design bars on the Mooncake gradient at T = 200, L = 20 (µs).
const BARS = [
    ("renewal_depletion", "T200_L20_S1", "Mooncake reverse", 38 * 1.2),
    ("strata_mixing", "T200_L20_S5", "Mooncake reverse", 156 * 1.3),
    ("bvd_patch", "T200_L20_S5", "Mooncake reverse", 306 * 1.2),
]

struct Run
    meta::Dict{String, Dict{String, String}}  # "tier target" => metadata
    rows::Vector{Dict{String, String}}
end

function read_run(dir)
    meta = Dict{String, Dict{String, String}}()
    rows = Dict{String, String}[]
    for f in sort(readdir(dir; join = true))
        endswith(f, ".tsv") || continue
        m = Dict{String, String}()
        header = String[]
        for line in eachline(f)
            if startswith(line, "# ")
                k, v = split(line[3:end], '='; limit = 2)
                m[k] = v
            elseif isempty(header)
                header = split(line, '\t')
            else
                push!(rows, Dict(zip(header, split(line, '\t'))))
                rows[end]["tier"] = get(m, "tier", "")
            end
        end
        haskey(m, "target") && (meta[m["tier"] * " " * m["target"]] = m)
    end
    return Run(meta, rows)
end

_key(r) = (r["tier"], r["case"], r["size"], r["target"], r["arm"])
_num(r, k) = (v = get(r, k, ""); isempty(v) ? NaN : parse(Float64, v))
_ok(r) = get(r, "status", "") == "ok"

function fmt_time(ns)
    isnan(ns) && return "–"
    ns < 1.0e3 && return @sprintf("%.0f ns", ns)
    ns < 1.0e6 && return @sprintf("%.1f µs", ns / 1.0e3)
    ns < 1.0e9 && return @sprintf("%.2f ms", ns / 1.0e6)
    return @sprintf("%.2f s", ns / 1.0e9)
end

fmt_ratio(x) = isnan(x) ? "–" : @sprintf("%.2f×", x)

function _short(status)
    startswith(status, "skipped") && return "skip"
    startswith(status, "error") && return "error"
    startswith(status, "pending") && return "pending"
    startswith(status, "not reached") && return "not reached"
    return status
end

function index(run)
    return Dict(_key(r) => r for r in run.rows if !isempty(get(r, "case", "")))
end

function _targets(run)
    ts = unique(
        r["target"] for r in run.rows
            if haskey(run.meta, r["tier"] * " " * r["target"])
    )
    # Targets beyond the serial CPU ones (a traced or threaded run, say) are
    # named "... primal" or "... gradient" and follow the built-in ones.
    # A target run under an executor is labelled "<target> @ <executor>".
    grads = [t for t in GRADIENT_ORDER if t in ts]
    append!(grads, sort([t for t in ts if !(t in grads) && !_isprimal(t)]))
    primal = "primal" in ts ? ["primal"] : String[]
    append!(primal, sort([t for t in ts if t != "primal" && _isprimal(t)]))
    return primal, grads
end

_base(t) = first(split(t, " @ "))
_isprimal(t) = endswith(_base(t), "primal")

# The row of a target as users call the operator: the `rule` arm, or
# `traced` for a target that compiles the call.
function _user_row(ix, tier, c, sz, t)
    r = get(ix, (tier, c, sz, t, "rule"), nothing)
    return r === nothing ? get(ix, (tier, c, sz, t, "traced"), nothing) : r
end

function _rules(run, target)
    return any(
        get(m, "target", "") == target && get(m, "rules", "") == "true"
            for m in values(run.meta)
    )
end

function cases_in(run, tier)
    seen = Tuple{String, String, String}[]
    for r in run.rows
        r["tier"] == tier && !isempty(get(r, "case", "")) || continue
        startswith(get(r, "status", ""), "pending") && continue
        k = (r["case"], r["size"], get(r, "nparams", ""))
        k in seen || push!(seen, k)
    end
    return seen
end

function metadata_section(io, run)
    println(io, "## Runs\n")
    println(
        io,
        "| Tier and target | Label | Revision | Julia | Threads | Rules | " *
            "Load start → end | Versions |"
    )
    println(io, "|:--|:--|:--|:--|--:|:--|:--|:--|")
    for (t, m) in sort(collect(run.meta); by = first)
        vs = join(
            [
                "$k $(m[k])" for k in (
                        "ComposableRecurrences",
                        "Mooncake",
                        "Enzyme",
                        "ForwardDiff",
                    ) if haskey(m, k)
            ], ", "
        )
        println(
            io, "| ", t, " | ", get(m, "label", ""), " | `",
            first(get(m, "rev", ""), 8), "` | ", get(m, "julia", ""), " | ",
            get(m, "threads", ""), " | ", get(m, "rules", ""), " | ",
            get(m, "load_start", ""), " → ", get(m, "load_end", ""), " | ",
            vs, " |"
        )
    end
    return println(io)
end

function timings_section(io, run, tier)
    ix = index(run)
    primal, grads = _targets(run)
    cols = vcat(primal, grads)
    println(io, "## Timings, tier `", tier, "`\n")
    println(
        io, "Median time · allocations, rule arm (the operator as users call ",
        "it). Gradient cells also give the ratio to the fastest gradient in ",
        "the row.\n"
    )
    println(io, "| Case | Size | Params | ", join(cols, " | "), " |")
    println(io, "|:--|:--|--:|", repeat("--:|", length(cols)))
    for (c, sz, np) in cases_in(run, tier)
        rs = [_user_row(ix, tier, c, sz, t) for t in cols]
        best = minimum(
            (
                _num(r, "median_ns") for (t, r) in zip(cols, rs)
                    if r !== nothing && !_isprimal(t) && _ok(r)
            ); init = Inf
        )
        cells = map(zip(cols, rs)) do (t, r)
            r === nothing && return ""
            _ok(r) || return _short(r["status"])
            med = _num(r, "median_ns")
            s = fmt_time(med) * " · " * r["allocs"]
            _isprimal(t) && return s
            return s * " · " * fmt_ratio(med / best)
        end
        println(
            io, "| ", c, " | ", sz, " | ", np, " | ", join(cells, " | "), " |"
        )
    end
    return println(io)
end

function gain_section(io, run, tier)
    ix = index(run)
    _, grads = _targets(run)
    grads = filter(t -> t != "ForwardDiff", grads)
    isempty(grads) && return
    println(io, "## Rule gain, tier `", tier, "`\n")
    norules = filter(t -> !_rules(run, t), grads)
    if !isempty(norules)
        gains = Float64[]
        for r in run.rows
            r["tier"] == tier && r["arm"] == "rule" && _ok(r) &&
                r["target"] in norules || continue
            n = get(
                ix,
                (tier, r["case"], r["size"], r["target"], "NoAdjoint"),
                nothing
            )
            n !== nothing && _ok(n) &&
                push!(gains, _num(n, "median_ns") / _num(r, "median_ns"))
        end
        println(
            io, "No rules on this revision for ", join(norules, ", "),
            ": both arms run the same plain AD, so their ratio is the noise ",
            "floor of this run",
            isempty(gains) ? "" :
                @sprintf(" (%.2f× to %.2f×)", minimum(gains), maximum(gains)),
            ".\n"
        )
    end
    println(
        io, "NoAdjoint median / rule median. Below ", RULE_BAR,
        "× a rule is a deletion candidate.\n"
    )
    println(io, "| Case | Size | ", join(grads, " | "), " |")
    println(io, "|:--|:--|", repeat("--:|", length(grads)))
    for (c, sz, _) in cases_in(run, tier)
        cells = map(grads) do t
            r = get(ix, (tier, c, sz, t, "rule"), nothing)
            n = get(ix, (tier, c, sz, t, "NoAdjoint"), nothing)
            (r === nothing || n === nothing) && return ""
            _ok(r) && _ok(n) || return _short(
                _ok(r) ? n["status"] : r["status"]
            )
            g = _num(n, "median_ns") / _num(r, "median_ns")
            flag = _rules(run, t) && g < RULE_BAR ? " ⚠" : ""
            return fmt_ratio(g) * flag
        end
        println(io, "| ", c, " | ", sz, " | ", join(cells, " | "), " |")
    end
    return println(io)
end

# Cases with baseline arms: every arm per target, as median and ratio to
# the package as users call it.
function baselines_section(io, run, tier)
    ix = index(run)
    extra = unique(
        (r["case"], r["arm"]) for r in run.rows
            if r["tier"] == tier && !(
                get(r, "arm", "") in ("", "rule", "NoAdjoint")
            )
    )
    isempty(extra) && return
    println(io, "## Against code without the package, tier `", tier, "`\n")
    println(
        io, "Median time and ratio to the package's own call (`rule`). ",
        "Every arm computes the same loss.\n"
    )
    for c in unique(first.(extra))
        armnames = vcat(
            ["rule", "NoAdjoint"], [a for (k, a) in extra if k == c]
        )
        println(io, "| Case | Size | Target | ", join(armnames, " | "), " |")
        println(io, "|:--|:--|:--|", repeat("--:|", length(armnames)))
        for (cc, sz, _) in cases_in(run, tier)
            cc == c || continue
            for t in vcat(["primal"], GRADIENT_ORDER)
                ref = get(ix, (tier, c, sz, t, "rule"), nothing)
                (ref === nothing || !_ok(ref)) && continue
                cells = map(armnames) do a
                    r = get(ix, (tier, c, sz, t, a), nothing)
                    r === nothing && return ""
                    _ok(r) || return _short(r["status"])
                    med = _num(r, "median_ns")
                    return fmt_time(med) * " · " *
                        fmt_ratio(med / _num(ref, "median_ns"))
                end
                println(
                    io,
                    "| ",
                    c,
                    " | ",
                    sz,
                    " | ",
                    t,
                    " | ",
                    join(cells, " | "),
                    " |"
                )
            end
        end
        println(io)
    end
    return nothing
end

# Whether a target label names an executor run (`"<target> @ Threaded t4"`),
# rather than the serial default on one or more threads.
_isexecutor(t) = occursin(r" @ [A-Z]", t)

# Speed-up of each executor over the serial one-thread run of the same
# target.
function executor_section(io, run, tier)
    ix = index(run)
    targets = Set(r["target"] for r in run.rows if r["tier"] == tier)
    labels = sort([t for t in targets if _isexecutor(t)])
    isempty(labels) && return
    println(io, "## Executors, tier `", tier, "`\n")
    println(io, "Serial one-thread median / executor median, rule arm.\n")
    missing_base = unique(_base(t) for t in labels if !(_base(t) in targets))
    if !isempty(missing_base)
        println(
            io, "No serial one-thread run of ",
            join(("`" * t * "`" for t in missing_base), ", "),
            " to compare against: run it with `--threads=1` and the ",
            "default executor, into the same directory.\n"
        )
    end
    filter!(t -> _base(t) in targets, labels)
    isempty(labels) && return
    println(io, "| Case | Size | ", join(labels, " | "), " |")
    println(io, "|:--|:--|", repeat("--:|", length(labels)))
    for (c, sz, _) in cases_in(run, tier)
        cells = map(labels) do t
            r = get(ix, (tier, c, sz, t, "rule"), nothing)
            b = get(ix, (tier, c, sz, _base(t), "rule"), nothing)
            (r === nothing || b === nothing) && return ""
            _ok(r) && _ok(b) || return _short(
                _ok(r) ? b["status"] : r["status"]
            )
            return fmt_ratio(_num(b, "median_ns") / _num(r, "median_ns"))
        end
        all(isempty, cells) && continue
        println(io, "| ", c, " | ", sz, " | ", join(cells, " | "), " |")
    end
    return println(io)
end

function bars_section(io, run)
    ix = index(run)
    lines = String[]
    for (c, sz, t, bar) in BARS, tier in unique(r["tier"] for r in run.rows)
        r = get(ix, (tier, c, sz, t, "rule"), nothing)
        (r === nothing || !_ok(r)) && continue
        µs = _num(r, "median_ns") / 1.0e3
        push!(
            lines, @sprintf(
                "| %s | %s | %s | %.1f | %.1f | %s |", c, sz, t, µs, bar,
                !_rules(run, t) ? "no rules" : µs <= bar ? "meets" : "misses"
            )
        )
    end
    isempty(lines) && return
    println(io, "## Design bars\n")
    println(io, "| Case | Size | Target | Median (µs) | Bar (µs) | |")
    println(io, "|:--|:--|:--|--:|--:|:--|")
    foreach(l -> println(io, l), unique(lines))
    return println(io)
end

function opportunities_section(io, run)
    ix = index(run)
    notes = String[]
    for r in run.rows
        _ok(r) || continue
        tier, c, sz, t, arm = _key(r)
        t == "primal" && continue
        p = get(ix, (tier, c, sz, "primal", "rule"), nothing)
        if p !== nothing && _ok(p) && arm == "rule" && _rules(run, t)
            ratio = _num(r, "median_ns") / _num(p, "median_ns")
            ratio > 20 && t != "ForwardDiff" && push!(
                notes, @sprintf(
                    "%s %s %s: gradient is %.0f× the primal", c, sz, t, ratio
                )
            )
        end
        if arm == "rule" && _rules(run, t)
            n = get(ix, (tier, c, sz, t, "NoAdjoint"), nothing)
            if n !== nothing && _ok(n)
                g = _num(n, "median_ns") / _num(r, "median_ns")
                g < RULE_BAR && push!(
                    notes, @sprintf(
                        "%s %s %s: rule gain %.2f× is under %.1f×", c, sz,
                        t, g, RULE_BAR
                    )
                )
            end
        end
    end
    # Allocations growing with T mean a per-step allocation. Plain AD
    # records a tape per step, so only the primal and rule paths are checked.
    for r in run.rows, s in run.rows
        (_ok(r) && _ok(s)) || continue
        r["target"] == "primal" ||
            (r["arm"] == "rule" && _rules(run, r["target"])) || continue
        same = all(r[k] == s[k] for k in ("tier", "case", "S", "target", "arm"))
        same && parse(Int, s["T"]) > parse(Int, r["T"]) || continue
        a, b = parse(Int, r["allocs"]), parse(Int, s["allocs"])
        b > 1.5 * a && b - a > 10 && push!(
            notes, @sprintf(
                "%s S%s %s %s: allocations grow with T (%d at T%s, %d at T%s)",
                r["case"], r["S"], r["target"], r["arm"], a, r["T"], b, s["T"]
            )
        )
    end
    # Backends far apart on the same cell, as users call the operator.
    for r in run.rows
        _ok(r) && r["target"] == "Mooncake reverse" && r["arm"] == "rule" ||
            continue
        e = get(
            ix,
            (r["tier"], r["case"], r["size"], "Enzyme reverse", r["arm"]),
            nothing
        )
        (e === nothing || !_ok(e)) && continue
        x = _num(e, "median_ns") / _num(r, "median_ns")
        (x > 2 || x < 0.5) && push!(
            notes, @sprintf(
                "%s %s: Enzyme / Mooncake = %.2f×", r["case"], r["size"], x
            )
        )
    end
    println(io, "## Opportunities\n")
    isempty(notes) && println(io, "None flagged.")
    foreach(n -> println(io, "- ", n), unique(notes))
    return println(io)
end

function regressions_section(io, run, prev)
    println(io, "## Regressions\n")
    if prev === nothing
        println(io, "No previous run given.\n")
        return
    end
    for (t, m) in run.meta
        p = get(prev.meta, t, nothing)
        p === nothing && continue
        diffs = [
            "$k $(get(p, k, "–")) → $(get(m, k, "–"))" for k in (
                    "julia", "threads", "host", "rules", "Mooncake", "Enzyme",
                    "ForwardDiff",
                ) if get(p, k, "") != get(m, k, "")
        ]
        isempty(diffs) || println(
            io, "- ", t, " setup changed (compare with care): ",
            join(diffs, "; ")
        )
    end
    pix = index(prev)
    worse, better, status = String[], String[], String[]
    for r in run.rows
        isempty(get(r, "case", "")) && continue
        p = get(pix, _key(r), nothing)
        p === nothing && continue
        label = join(_key(r)[2:end], " ")
        if _ok(r) != _ok(p)
            push!(
                status,
                "| $label | $(_short(p["status"])) | $(_short(r["status"])) |"
            )
            continue
        end
        _ok(r) || continue
        med = _num(r, "median_ns") / _num(p, "median_ns")
        mn = _num(r, "min_ns") / _num(p, "min_ns")
        line = "| $label | $(fmt_time(_num(p, "median_ns"))) | " *
            "$(fmt_time(_num(r, "median_ns"))) | $(fmt_ratio(med)) | " *
            "$(fmt_ratio(mn)) | $(p["allocs"]) → $(r["allocs"]) |"
        if med >= THRESHOLD && mn >= THRESHOLD
            push!(worse, line)
        elseif med <= 1 / THRESHOLD && mn <= 1 / THRESHOLD
            push!(better, line)
        end
    end
    println(io)
    head = (
        "| Cell | Before | After | Median ratio | Min ratio | Allocations |\n"
    ) *
        "|:--|--:|--:|--:|--:|--:|"
    for (title, lines) in (("Slower", worse), ("Faster", better))
        println(
            io, "### ", title, " (min and median both ", THRESHOLD,
            "× or more ", lowercase(title), ")\n"
        )
        if isempty(lines)
            println(io, "None.\n")
        else
            println(io, head)
            foreach(l -> println(io, l), lines)
            println(io)
        end
    end
    if !isempty(status)
        println(io, "### Status changes\n")
        println(io, "| Cell | Before | After |\n|:--|:--|:--|")
        foreach(l -> println(io, l), status)
        println(io)
    end
    return nothing
end

function pending_section(io, run)
    ps = filter(r -> startswith(get(r, "status", ""), "pending"), run.rows)
    isempty(ps) && return
    println(io, "## Pending\n")
    for r in ps
        what = isempty(r["case"]) ? "target " * r["target"] : "case " * r[
                "case",
            ]
        println(
            io,
            "- ",
            what,
            ": waits on ",
            replace(r["status"], "pending: " => "")
        )
    end
    return println(io)
end

function details_section(io, run)
    println(io, "<details><summary>Every cell</summary>\n")
    println(
        io,
        "| Tier | Case | Size | Target | Arm | Status | Min | Median | " *
            "Allocs | Memory | First call (s) | Rel. error | Checked against |"
    )
    println(io, "|:--|:--|:--|:--|:--|:--|--:|--:|--:|--:|--:|--:|:--|")
    for r in run.rows
        isempty(get(r, "case", "")) && continue
        println(
            io, "| ", join(
                [
                    r["tier"], r["case"], r["size"], r["target"], r["arm"],
                    r["status"], fmt_time(_num(r, "min_ns")),
                    fmt_time(_num(r, "median_ns")), r["allocs"], r["memory"],
                    r["prep_s"], r["relerr"], r["check"],
                ], " | "
            ), " |"
        )
    end
    return println(io, "\n</details>")
end

function report(dir, prevdir = nothing)
    run = read_run(dir)
    prev = prevdir === nothing ? nothing : read_run(prevdir)
    io = IOBuffer()
    println(io, "# Benchmark matrix: ", basename(rstrip(dir, '/')), "\n")
    metadata_section(io, run)
    tiers = unique(
        r["tier"] for r in run.rows
            if !isempty(get(r, "case", "")) &&
            !startswith(get(r, "status", ""), "pending")
    )
    for tier in tiers
        timings_section(io, run, tier)
        gain_section(io, run, tier)
        baselines_section(io, run, tier)
        executor_section(io, run, tier)
    end
    bars_section(io, run)
    opportunities_section(io, run)
    regressions_section(io, run, prev)
    pending_section(io, run)
    details_section(io, run)
    return String(take!(io))
end

# The docs table: the getting-started model and the tutorials' models
# against code written without the package and against the package with its
# rules turned off, the user modifier under plain AD and through the rule
# with and without its `pullback!`, and the case study's backend kernels
# against their hand loops with and without hand-written rules. Each row is
# one method on one target; `ratio` is its median over the reference
# method's (the package, or the modifier with `forward` only).
const DOCS_BLOCKS = [
    (
        "naive vs package", "overview", "ComposableRecurrences",
        [
            ("overview", "rule") => "ComposableRecurrences",
            ("overview", "NoAdjoint") => "plain AD",
            ("overview", "loop") => "hand loop",
            ("overview", "copy loop") => "hand loop (window copies)",
            ("overview", "accumulate") => "accumulate",
            ("overview", "handrule") => "hand rules",
        ],
    ),
    (
        "backend renewal", "bvd_renewal", "ComposableRecurrences",
        [
            ("bvd_renewal", "rule") => "ComposableRecurrences",
            ("bvd_renewal", "NoAdjoint") => "plain AD",
            ("bvd_renewal", "loop") => "hand loop",
            ("bvd_renewal", "handrule") => "hand rules",
        ],
    ),
    (
        "backend patches", "bvd_patches", "ComposableRecurrences",
        [
            ("bvd_patches", "rule") => "ComposableRecurrences",
            ("bvd_patches", "NoAdjoint") => "plain AD",
            ("bvd_patches", "loop") => "hand loop",
            ("bvd_patches", "handrule") => "hand rules",
        ],
    ),
    (
        "backend delay", "bvd_delay", "ComposableRecurrences",
        [
            ("bvd_delay", "rule") => "ComposableRecurrences",
            ("bvd_delay", "NoAdjoint") => "plain AD",
            ("bvd_delay", "loop") => "hand loop",
            ("bvd_delay", "handrule") => "hand rules",
        ],
    ),
    (
        "backend onset anchor", "bvd_onset_anchor", "ComposableRecurrences",
        [
            ("bvd_onset_anchor", "rule") => "ComposableRecurrences",
            ("bvd_onset_anchor", "NoAdjoint") => "plain AD",
            ("bvd_onset_anchor", "loop") => "hand loop",
            ("bvd_onset_anchor", "handrule") => "hand rules",
        ],
    ),
    (
        "backend onset anchor, shared table", "bvd_onset_anchor_table",
        "ComposableRecurrences",
        [
            ("bvd_onset_anchor_table", "rule") => "ComposableRecurrences",
            ("bvd_onset_anchor_table", "NoAdjoint") => "plain AD",
            ("bvd_onset_anchor_table", "loop") => "hand loop",
            ("bvd_onset_anchor_table", "handrule") => "hand rules",
        ],
    ),
    (
        "backend bins", "bvd_bins", "ComposableRecurrences",
        [
            ("bvd_bins", "rule") => "ComposableRecurrences",
            ("bvd_bins", "NoAdjoint") => "plain AD",
            ("bvd_bins", "loop") => "hand loop",
            ("bvd_bins", "handrule") => "hand rules",
        ],
    ),
    (
        "backend pre-zones", "bvd_pre_zones", "ComposableRecurrences",
        [
            ("bvd_pre_zones", "rule") => "ComposableRecurrences",
            ("bvd_pre_zones", "NoAdjoint") => "plain AD",
            ("bvd_pre_zones", "loop") => "hand loop",
            ("bvd_pre_zones", "handrule") => "hand rules",
            ("bvd_pre_zones", "short input") => "short input",
        ],
    ),
    (
        "window weights construction", "window_weights_construction",
        "ComposableRecurrences",
        [
            ("window_weights_construction", "rule") => "ComposableRecurrences",
            ("window_weights_construction", "NoAdjoint") => "plain AD",
            ("window_weights_construction", "loop") => "hand loop",
            ("window_weights_construction", "handrule") => "hand rules",
        ],
    ),
    (
        "backend window reports", "bvd_window_reports", "ComposableRecurrences",
        [
            ("bvd_window_reports", "rule") => "ComposableRecurrences",
            ("bvd_window_reports", "NoAdjoint") => "plain AD",
            ("bvd_window_reports", "loop") => "hand loop",
            ("bvd_window_reports", "handrule") => "hand rules",
        ],
    ),
    (
        "backend row bins", "bvd_bin_rows", "ComposableRecurrences",
        [
            ("bvd_bin_rows", "rule") => "ComposableRecurrences",
            ("bvd_bin_rows", "NoAdjoint") => "plain AD",
            ("bvd_bin_rows", "loop") => "hand loop",
            ("bvd_bin_rows", "handrule") => "hand rules",
        ],
    ),
    (
        "backend knots", "bvd_knots", "ComposableRecurrences",
        [
            ("bvd_knots", "rule") => "ComposableRecurrences",
            ("bvd_knots", "NoAdjoint") => "plain AD",
            ("bvd_knots", "loop") => "hand loop",
        ],
    ),
]
# The tutorials' models against their hand loops, one block per page. The
# forecast's loop runs every day in one pass, with no state to resume. The
# cases in `HAND_RULE_CASES` also time the loop with hand-written Mooncake
# rules, from `benchmark/tutorial_handrule.jl`. It repeats
# `TUTORIAL_HANDRULE_CASES` in `test/ADFixtures/src/matrix_cases.jl`, which
# this file runs without; a case added there goes here too.
const HAND_RULE_CASES = Set(
    [
        "ar", "renewal_depletion", "renewal_imports", "transform",
        "delay_primary", "outcome_chain", "renewal_forecast", "reproduction",
        "reproduction_pressure",
        "strata_waning", "strata_routes", "ward_flows", "overview",
    ]
)
for (block, case, loop) in (
        ("renewal", "renewal_depletion", "hand loop"),
        ("vaccination", "strata_waning", "hand loop"),
        ("imports", "renewal_imports", "hand loop"),
        ("clinical outcomes", "outcome_chain", "hand loop"),
        ("forecasting", "renewal_forecast", "hand loop (one pass)"),
        ("reproduction number", "reproduction", "hand loop"),
        ("spatial strata", "strata_routes", "hand loop"),
        ("occupancy", "ward_flows", "hand loop"),
        ("latent processes", "ar", "hand loop"),
        ("time-varying delays", "delay_primary", "hand loop"),
        ("transform", "transform", "hand loop"),
    )
    push!(
        DOCS_BLOCKS, (
            block, case, "ComposableRecurrences",
            [
                (case, "rule") => "ComposableRecurrences",
                (case, "NoAdjoint") => "plain AD", (case, "loop") => loop,
                (
                    case in HAND_RULE_CASES ?
                        [(case, "handrule") => "hand rules"] : []
                )...,
            ],
        )
    )
end
const DOCS_COLUMNS = [
    "block", "size", "method", "target", "status", "median_us", "min_us",
    "allocs",
    "ratio", "relerr", "check", "revision", "rules", "case", "julia", "cpu",
]

function docs_csv(run)
    io = IOBuffer()
    println(io, join(DOCS_COLUMNS, ','))
    ix = index(run)
    for (block, refcase, refname, methods) in DOCS_BLOCKS
        sizes = unique(
            r["size"] for r in run.rows if get(r, "case", "") == refcase &&
                _ok(r)
        )
        for sz in sizes, target in vcat(["primal"], GRADIENT_ORDER)
            ref = nothing
            for ((c, arm), name) in methods
                name == refname && (
                    ref = get(ix, ("docs", c, sz, target, arm), nothing)
                )
            end
            (ref === nothing || !_ok(ref)) && continue
            for ((c, arm), name) in methods
                r = get(ix, ("docs", c, sz, target, arm), nothing)
                r === nothing && continue
                startswith(r["status"], "skipped") && continue
                m = run.meta["docs " * target]
                ok = _ok(r)
                status = ok ? "ok" : first(split(r["status"], ':'))
                num(k) = ok ? @sprintf("%.2f", _num(r, k) / 1.0e3) : ""
                println(
                    io, join(
                        [
                            replace(block, "," => ""), sz, name, target, status,
                            num("median_ns"),
                            num("min_ns"), ok ? r["allocs"] : "",
                            ok ? @sprintf(
                                    "%.3f", _num(r, "median_ns") / _num(
                                        ref, "median_ns"
                                    )
                                ) : "",
                            r["relerr"], r["check"], first(
                                get(m, "rev", ""), 8
                            ),
                            get(m, "rules", ""), c, get(m, "julia", ""),
                            replace(get(m, "cpu", ""), ',' => ' '),
                        ], ','
                    )
                )
            end
        end
    end
    return String(take!(io))
end

# == The routes of a user's extension ==

# The rows of `benchmark/results/extension.csv`, which the Performance page
# of "Writing new types" reads: per model, each route of its gradient as
# `(case, arm) => route`, from a run of the `extension` tier.
const EXTENSION_MODELS = [
    "hazard depletion" => [
        ("renewal_depletion", "rule") => "built-in rule",
        ("user_depletion_pullback", "rule") => "user step_pullback",
        ("user_depletion", "rule") => "user step only",
        ("user_depletion", "NoAdjoint") => "plain AD",
        ("renewal_depletion", "loop") => "hand loop",
        ("renewal_depletion", "handrule") => "hand loop with hand rule",
    ],
    "saturation" => [
        ("custom_modifier_pullback", "rule") => "user step_pullback",
        ("custom_modifier", "rule") => "user step only",
        ("custom_modifier", "NoAdjoint") => "plain AD",
    ],
]
const EXTENSION_COLUMNS = [
    "model", "route", "target", "size", "min_us", "median_us", "allocs",
    "relerr", "revision", "julia", "cpu", "load",
]

function extension_csv(run)
    io = IOBuffer()
    println(io, join(EXTENSION_COLUMNS, ','))
    ix = index(run)
    sizes = unique(r["size"] for r in run.rows if r["tier"] == "extension")
    for (model, routes) in EXTENSION_MODELS, target in [
                "primal"; GRADIENT_ORDER
            ]
        m = get(run.meta, "extension " * target, nothing)
        m === nothing && continue
        for sz in sizes, ((case, arm), route) in routes
            r = get(ix, ("extension", case, sz, target, arm), nothing)
            (r === nothing || !_ok(r)) && continue
            us(k) = @sprintf("%.2f", _num(r, k) / 1.0e3)
            row = [
                model, route, target, sz, us("min_ns"), us("median_ns"),
                r["allocs"], r["relerr"], first(get(m, "rev", ""), 8),
                get(m, "julia", ""), replace(get(m, "cpu", ""), ',' => ' '),
                get(m, "load_start", ""),
            ]
            println(io, join(row, ','))
        end
    end
    return String(take!(io))
end

# Write `make(run)` to the file an option `--name=FILE` gives, if any.
function write_option(name, make, dir)
    j = findfirst(a -> startswith(a, "--$name="), ARGS)
    j === nothing && return nothing
    file = ARGS[j][(length(name) + 4):end]
    mkpath(dirname(file))
    write(file, make(read_run(dir)))
    println("wrote ", file)
    return nothing
end

if abspath(PROGRAM_FILE) == @__FILE__
    pos = filter(a -> !startswith(a, "--"), ARGS)
    i = findfirst(a -> startswith(a, "--out="), ARGS)
    out = i === nothing ? joinpath(first(pos), "REPORT.md") : ARGS[i][7:end]
    write(out, report(first(pos), get(pos, 2, nothing)))
    println("wrote ", out)
    write_option("docs", docs_csv, first(pos))
    write_option("extension", extension_csv, first(pos))
end
