#!/usr/bin/env julia
# EXPERIMENT (see README.md): the fixed cost per call and the memory
# traffic of a chain of operators as separate calls, against the same
# chain fused by hand on the package's loops and as hand-written loops.
#
#   julia --project=benchmark --threads=1 benchmark/composite/fixed_cost.jl
include(joinpath(@__DIR__, "common.jl"))
header()

println("\n## Forward runs: separate calls, fused on the package's loops, hand loops\n")
for (label, R, h) in (
        ("1 series, T = 20", gain_series(20), seed_series()),
        ("1 series, T = 60", gain_series(60), seed_series()),
        ("1 series, T = 1000", gain_series(1000), seed_series()),
        ("5 strata, T = 20", gain_strata(5, 20), seed_strata(5)),
        ("5 strata, T = 60", gain_strata(5, 60), seed_strata(5)),
        ("5 strata, T = 1000", gain_strata(5, 1000), seed_strata(5)),
        ("50 strata, T = 200", gain_strata(50, 200), seed_strata(50)),
        ("1000 strata, T = 200", gain_strata(1000, 200), seed_strata(1000)),
    )
    check_forms(R, h)
    row(
        "2 operators, $label", "separate" => () -> separate2(R, h),
        "fused" => () -> fused2(R, h), "hand" => () -> hand2(R, h),
        "joined" => () -> joined2(R, h)
    )
    row(
        "4 operators, $label", "separate" => () -> separate4(R, h),
        "fused" => () -> fused4(R, h), "hand" => () -> hand4(R, h)
    )
end

# Where a call's fixed cost goes, at the shortest series: the checks
# alone, and each operator's call against its bare loop.
println("\n## Parts of a call, 1 series, T = 20\n")
let R = gain_series(20), h = seed_series()
    y = RENEWAL(R; history = h)
    row(
        "renewal call", "call" => () -> RENEWAL(R; history = h),
        "checks" => () -> CR._checked_call(RENEWAL, R, nothing, h, nothing, 1, nothing),
        "hand loop" => () -> renewal_loop(R, h, GI)
    )
    row(
        "delay call with a history", "call" => () -> REPORT(y; history = h),
        "checks" => () -> CR._check_conv(DELAY, y, true, nothing, h, 1, nothing),
        "hand loop" => () -> delay_loop(vcat(h, y), DELAY, length(h))
    )
    row(
        "delay call, no history", "call" => () -> REPORT(y),
        "checks" => () -> CR._check_conv(DELAY, y, true, nothing, nothing, 1, nothing),
        "hand loop" => () -> delay_loop(y, DELAY, 0)
    )
    row(
        "delay call with a gain", "call" => () -> REPORT(y; gain = 0.4),
        "hand loop" => () -> delay_loop(y, DELAY, 0, 0.4)
    )
end
# The cost of a call that does almost no arithmetic: what is fixed per
# call, whatever the length.
println("\n## Calls of one step\n")
let R1 = gain_series(1), h = seed_series(), y1 = [10.0]
    S1, hs, ys = gain_strata(5, 1), seed_strata(5), fill(10.0, 5, 1)
    row(
        "one step, 1 series", "renewal" => () -> RENEWAL(R1; history = h),
        "delay with a history" => () -> REPORT(y1; history = h),
        "delay, no history" => () -> REPORT(y1),
        "an empty vector" => () -> Vector{Float64}(undef, 8)
    )
    row(
        "one step, 5 strata", "renewal" => () -> RENEWAL(S1; history = hs),
        "delay with a history" => () -> REPORT(ys; history = hs),
        "delay, no history" => () -> REPORT(ys)
    )
end
println("\nallocations (bytes): separate2 / fused2 / hand2, separate4 / fused4 / hand4")
for (R, h) in ((gain_series(20), seed_series()), (gain_strata(50, 200), seed_strata(50)))
    println(
        size(R), ": ",
        (@allocated separate2(R, h)), " / ", (@allocated fused2(R, h)), " / ",
        (@allocated hand2(R, h)), ", ", (@allocated separate4(R, h)), " / ",
        (@allocated fused4(R, h)), " / ", (@allocated hand4(R, h))
    )
end
