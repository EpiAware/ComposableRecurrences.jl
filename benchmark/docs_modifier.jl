# User-written modifiers, timed by the benchmark matrix to compare the
# routes of a gradient: plain AD of the operator, the rule with the local
# derivative of `step`, the rule with a hand-written `step_pullback`, and
# the package's own rule for the same computation. The Performance page of
# "Writing new types" reports these timings from
# `benchmark/results/extension.csv`.
#
# `Draw` is a user copy of the built-in hazard depletion, a step with state
# that calls `exp` and `expm1` (cases `user_depletion` and
# `user_depletion_pullback`, beside the built-in `renewal_depletion`).
# `Saturation` caps each value at `κ`, `y = v κ / (κ + v)`, and keeps no
# state (cases `custom_modifier` and `custom_modifier_pullback`). Each has a
# twin with a hand-written `step_pullback`.
using ComposableRecurrences
using ComposableRecurrences: ComposableRecurrences as CR

"Saturation at `κ`, with `step` only."
struct Saturation{K}
    κ::K
end

"Saturation at `κ`, with `step` and a hand-written `step_pullback`."
struct SaturationPullback{K}
    κ::K
end

const _Saturating = Union{Saturation, SaturationPullback}

CR.isstateless(::_Saturating) = true
CR.step(::_Saturating, θ, v, s) = (v * θ.κ / (θ.κ + v), nothing)

# The cotangents of `y = v κ / (κ + v)`: ∂y/∂v = κ² / (κ + v)², and
# ∂y/∂κ = v² / (κ + v)².
function CR.step_pullback(::SaturationPullback, θ, v, s, v̄′, s̄′)
    d = inv(θ.κ + v)^2
    return v̄′ * θ.κ^2 * d, nothing, (; κ = v̄′ * v^2 * d)
end

include(joinpath(@__DIR__, "docs_draw.jl"))
