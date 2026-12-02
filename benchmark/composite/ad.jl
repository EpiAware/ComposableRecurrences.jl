#!/usr/bin/env julia
# EXPERIMENT (see README.md): one AD rule for a chain against one rule per
# operator, and both against hand-written loops under plain AD.
#
#   julia --project=benchmark --threads=1 benchmark/composite/ad.jl [backend]
#
# `backend` is `mooncake`, `enzyme` or `forwarddiff`; none runs all three.
# Gradients are prepared once and each is called directly.
include(joinpath(@__DIR__, "common.jl"))
header()
using ADTypes: AutoEnzyme, AutoForwardDiff, AutoMooncake
import DifferentiationInterface as DI
import Enzyme, ForwardDiff, Mooncake

const BACKENDS = Dict(
    "mooncake" => AutoMooncake(; config = nothing),
    "enzyme" => AutoEnzyme(;
        mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
        function_annotation = Enzyme.Const,
    ),
    "forwarddiff" => AutoForwardDiff(),
)

# The loss of one form of a chain in the reproduction numbers alone: one
# concrete type for the preparation and the call.
struct Loss{F, H}
    chain::F
    h::H
end
(f::Loss)(R) = sum(abs2, f.chain(R, f.h))

function gradient(backend, chain, R, h)
    f = Loss(chain, h)
    prep = DI.prepare_gradient(f, backend, R)
    return () -> DI.gradient(f, prep, backend, R)
end

# The gradient of the same loss with no AD backend: each stage's forward
# pass and reverse pass called directly, as a rule calls them. No rule,
# however the chain is cut into rules, can be faster than this, so the gap
# from a backend's gradient to it bounds what fewer rules could save.
function passes_alone(ch, R, h)
    y, cache = CR._run_forward(ch, R, nothing, h, nothing, 1, nothing)
    R̄ = zero(R)
    grads = (;
        piece = nothing, y = 2 .* y,
        args = (R̄, nothing, nothing, nothing, nothing, nothing),
    )
    CR._run_pullback!(grads, ch, cache)
    return R̄
end

# How many of the package's reverse passes one gradient runs, which shows
# that the rules fire (a chain as one rule still runs one pass per stage).
function passes(g)
    before = CR._PULLBACK_CALLS[]
    g()
    return CR._PULLBACK_CALLS[] - before
end

function rows(name, backend)
    println("\n## ", name, "\n")
    fd = name == "forwarddiff"
    sizes = [
        ("1 series, T = 20", gain_series(20), seed_series()),
        ("1 series, T = 60", gain_series(60), seed_series()),
        ("1 series, T = 1000", gain_series(1000), seed_series()),
        ("5 strata, T = 60", gain_strata(5, 60), seed_strata(5)),
    ]
    # 10 000 inputs take a second a gradient in forward mode.
    fd || push!(sizes, ("50 strata, T = 200", gain_strata(50, 200), seed_strata(50)))
    for (label, R, h) in sizes
        for (n, sep, one, hand, ch) in (
                (2, separate2, fd ? fused2 : chain2, hand2, CHAIN2),
                (4, separate4, fd ? fused4 : chain4, hand4, CHAIN4),
            )
            gs, go, gh = gradient(backend, sep, R, h),
                gradient(backend, one, R, h), gradient(backend, hand, R, h)
            same(gs(), go()) || error("the one-rule gradient differs")
            same(gs(), gh()) || error("the hand gradient differs")
            same(gs(), passes_alone(ch, R, h)) || error("the passes differ")
            if fd
                row(
                    "$n operators, $label", "separate" => gs, "fused" => go,
                    "hand loops" => gh
                )
            else
                println(
                    "reverse passes of the package run: separate ", passes(gs),
                    ", one rule ", passes(go), ", hand ", passes(gh)
                )
                row(
                    "$n operators, $label", "separate" => gs, "one rule" => go,
                    "hand loops, plain AD" => gh,
                    "passes called directly" => () -> passes_alone(ch, R, h)
                )
            end
        end
    end
    return nothing
end

for name in (isempty(ARGS) ? ["mooncake", "enzyme", "forwarddiff"] : ARGS)
    rows(name, BACKENDS[name])
end
