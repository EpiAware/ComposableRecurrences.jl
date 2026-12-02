# A user copy of the built-in hazard depletion: the draw
# `y = s (1 - exp(-v / N))` from the pool `s`, which keeps `s exp(-v / N)`.
struct Draw{T, P}
    N::T
    pool::P
end
# The same step, with a hand-written `step_pullback`.
struct DrawPullback{T, P}
    N::T
    pool::P
end
const _Drawing = Union{Draw, DrawPullback}

CR.init(::_Drawing, θ, history) = θ.pool
# One call gives both `exp(-x) - 1` and `exp(-x)`.
function CR.step(::_Drawing, θ, v, s)
    em = expm1(-v / θ.N)
    return -s * em, s * (em + 1)
end

# With `x = v / N`: ∂y/∂x = -∂s′/∂x = s exp(-x), ∂y/∂s = 1 - exp(-x) and
# ∂s′/∂s = exp(-x).
function CR.step_pullback(::DrawPullback, θ, v, s, v̄′, s̄′)
    x = v / θ.N
    em = expm1(-x)
    e = em + 1
    x̄ = s * e * (v̄′ - s̄′)
    return x̄ / θ.N, s̄′ * e - v̄′ * em, (; N = -x̄ * x / θ.N)
end
