# Summarises `results/raw.tsv` as a Markdown table: the median over rounds
# of each version's fastest time, and the ratios CR / hand and CR2 / CR
# (the A/A pair, which shows the noise).
#
#     julia --project=. summarise.jl
using Printf: @sprintf
using Statistics: median

rows = [split(l, '\t') for l in eachline(joinpath("results", "raw.tsv"))]
key(r) = (r[1], r[4], r[2])
times = Dict{Tuple{String, String, String}, Vector{NTuple{3, Float64}}}()
for r in rows
    t = (parse(Float64, r[5]), parse(Float64, r[6]), parse(Float64, r[7]))
    push!(get!(times, key(r), NTuple{3, Float64}[]), t)
end
med(m, b, v, i) = median(getindex.(times[(m, b, v)], i))
us(x) = @sprintf("%.2f", x * 1.0e6)
ratio(x) = @sprintf("%.2f", x)

println(
    "| model | backend | `lp` CR (µs) | `lp` hand (µs) | grad CR (µs) | ",
    "grad hand (µs) | grad CR / hand | grad A/A | allocs CR / hand |"
)
println("|:--|:--|--:|--:|--:|--:|--:|--:|--:|")
for m in ("renewal", "strata", "tvdelay")
    for b in ("enzyme_reverse", "mooncake_reverse")
        lc, lh = med(m, b, "cr", 1), med(m, b, "hand", 1)
        gc, gh, g2 = med(m, b, "cr", 2), med(m, b, "hand", 2),
            med(m, b, "cr2", 2)
        ac, ah = med(m, b, "cr", 3), med(m, b, "hand", 3)
        println(
            "| ", m, " | ", b, " | ", us(lc), " | ", us(lh), " | ", us(gc),
            " | ", us(gh), " | ", ratio(gc / gh), " | ", ratio(g2 / gc),
            " | ", Int(ac), " / ", Int(ah), " |"
        )
    end
end
println()
println("Per-round gradient times (µs), CR, hand, CR2:")
for m in ("renewal", "strata", "tvdelay"),
        b in ("enzyme_reverse", "mooncake_reverse")
    per = [us.(getindex.(times[(m, b, v)], 2)) for v in ("cr", "hand", "cr2")]
    println("- ", m, " ", b, ": ", join(join.(per, ", "), " | "))
end
