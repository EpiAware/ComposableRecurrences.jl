# The gradient times of `benchmark/results/extension.csv`, for the
# Performance page: a table of a model's routes by target, and the ratio of
# two routes' times.
const ROUTE_FILE = joinpath(
    pkgdir(CR), "benchmark", "results", "extension.csv"
)
const ROUTE_TARGETS = [
    "primal" => "forward run", "ForwardDiff" => "ForwardDiff",
    "Mooncake reverse" => "Mooncake reverse",
    "Enzyme reverse" => "Enzyme reverse",
]
function route_rows()
    lines = readlines(ROUTE_FILE)
    names = Symbol.(split(first(lines), ','))
    row(l) = NamedTuple{Tuple(names)}(Tuple(split(l, ',')))
    return map(row, lines[2:end])
end
# The minimum time in microseconds of a route on a target, or `nothing`.
function route_time(model, route, target)
    hit = filter(
        r -> (r.model, r.route, r.target) == (model, route, target),
        route_rows()
    )
    return isempty(hit) ? nothing : parse(Float64, only(hit).min_us)
end
route_cell(::Nothing) = "–"
route_cell(t) = string(round(t; sigdigits = 3))
function routes_table(model)
    rows = filter(r -> r.model == model, route_rows())
    io = IOBuffer()
    println(io, "| Route | ", join(last.(ROUTE_TARGETS), " | "), " |")
    println(io, "|:--|", "--:|"^length(ROUTE_TARGETS))
    for route in unique(r.route for r in rows)
        cells = map(first.(ROUTE_TARGETS)) do t
            route_cell(route_time(model, route, t))
        end
        println(io, "| ", route, " | ", join(cells, " | "), " |")
    end
    return Markdown.parse(String(take!(io)))
end
# The time of route `a` over that of route `b`, to two decimals.
function route_ratio(model, a, b, target)
    return round(
        route_time(model, a, target) / route_time(model, b, target); digits = 2
    )
end
# The conditions of the run: the size, revision, Julia version and CPU.
function route_conditions()
    r = first(route_rows())
    T, L = match(r"T(\d+)_L(\d+)", r.size).captures
    return (; T, L, revision = r.revision, julia = r.julia, cpu = r.cpu)
end
# One sentence part per reverse-mode backend: "x on Mooncake and y on Enzyme".
const ROUTE_BACKENDS = ("Mooncake reverse", "Enzyme reverse")
function on_backends(f)
    parts = ("$(f(t)) on $(first(split(t)))" for t in ROUTE_BACKENDS)
    return join(parts, " and ")
end
ratio_on(model, a, b) = on_backends(t -> route_ratio(model, a, b, t))
# The conditions of the run and the three ratios of the hazard depletion.
function routes_summary()
    c = route_conditions()
    m = "hazard depletion"
    local_ad = ratio_on(m, "user step only", "plain AD")
    hand = ratio_on(m, "user step_pullback", "user step only")
    builtin = ratio_on(m, "user step_pullback", "built-in rule")
    return Markdown.parse(
        "The times are from one run of " *
            "`task -t benchmark/Taskfile.yml matrix-extension` at `T` " *
            "$(c.T) and `L` $(c.L), one stratum, revision " *
            "`$(c.revision)`, Julia $(c.julia), on one core of this CPU: " *
            "$(c.cpu).\n\n" *
            "Three ratios summarise the table.\n" *
            "The time with `step` only over the time of plain AD is " *
            "$local_ad.\n" *
            "The time with the `step_pullback` over the time with `step` " *
            "only is $hand.\n" *
            "The time with the `step_pullback` over the time of the " *
            "built-in rule is $builtin."
    )
end
function saturation_summary()
    r = ratio_on("saturation", "user step_pullback", "user step only")
    return Markdown.parse(
        "For the saturation, the time with the `step_pullback` over the " *
            "time with `step` only is $r."
    )
end
# A ratio in words: inside `0.9` to `1.1` two routes are not told apart.
function ratio_word(x)
    0.9 <= x <= 1.1 && return "the same"
    return x < 0.9 ? "lower" : "higher"
end
function word_on(model, a, b)
    return on_backends(t -> ratio_word(route_ratio(model, a, b, t)))
end
# What the three ratios show, in words that follow the numbers.
function routes_reading()
    m = "hazard depletion"
    plain = word_on(m, "user step only", "plain AD")
    hand = word_on(m, "user step_pullback", "user step only")
    builtin = word_on(m, "user step_pullback", "built-in rule")
    return Markdown.parse(
        "A ratio between 0.9 and 1.1 is not distinguished from the " *
            "variation between runs.\n" *
            "Against plain AD, the time with `step` only is $plain.\n" *
            "Against `step` only, the time with the `step_pullback` is " *
            "$hand.\n" *
            "Against the built-in rule, the time with the `step_pullback` " *
            "is $builtin."
    )
end

# The rows of `benchmark/results/parity.csv`: the built-in hazard depletion
# against the user copy, on each way a model is run.
const PARITY_FILE = joinpath(pkgdir(CR), "benchmark", "results", "parity.csv")
function parity_rows()
    lines = readlines(PARITY_FILE)
    names = Symbol.(split(first(lines), ','))
    row(l) = NamedTuple{Tuple(names)}(Tuple(split(l, ',')))
    return map(row, lines[2:end])
end
function parity_table()
    io = IOBuffer()
    println(io, "| Run | Agree | Built-in | User copy | Ratio | Band |")
    println(io, "|:--|:--|--:|--:|--:|--:|")
    for r in parity_rows()
        name = replace(r.dimension, ";" => ",")
        agree = r.agree == "true" ? "yes" : "no"
        times = route_cell.(parse.(Float64, (r.builtin_us, r.user_us)))
        cells = (name, agree, times..., r.ratio, r.band)
        println(io, "| ", join(cells, " | "), " |")
    end
    return Markdown.parse(String(take!(io)))
end
# The rows whose ratio is told apart from one: outside the band, the
# largest ratio of the built-in's own two times in a round, and outside
# `0.9` to `1.1`, as on the routes above.
function parity_outside()
    return filter(parity_rows()) do r
        ratio = parse(Float64, r.ratio)
        band = max(parse(Float64, r.band), 1.1)
        !(1 / band <= ratio <= band)
    end
end
function parity_summary()
    rows = parity_rows()
    r = first(rows)
    out = parity_outside()
    label(x) = "$(replace(x.dimension, ";" => ",")) ($(x.ratio))"
    names = join(map(label, out), "; ")
    outside = isempty(out) ? "No ratio is told apart from one." :
        "$(length(out)) of $(length(rows)) ratios are told apart from " *
        "one: $names."
    return Markdown.parse(
        "The times are from one run of `benchmark/parity.jl` at revision " *
            "`$(r.revision)`, Julia $(r.julia), with $(r.threads) threads " *
            "on this CPU: $(r.cpu).\n" * outside
    )
end
