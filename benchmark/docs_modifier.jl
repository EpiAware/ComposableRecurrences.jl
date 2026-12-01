# A user-written modifier, timed by the benchmark matrix (cases
# `custom_modifier` and `custom_modifier_pullback`) to compare the local
# derivative with a hand-written `step_pullback`.
#
# Saturation caps each value smoothly at `κ`: `y = v κ / (κ + v)`. It is
# pointwise and keeps no state. `Saturation` implements `step` only, so the
# rule takes its local derivative; `SaturationPullback` is the same modifier
# with a hand-written `step_pullback`. The Performance section of "Writing
# new types" reports these timings.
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
