# The mean and variance of incidence from a renewal with an offspring law:
# the second moment alongside the mean that `Recurrence` gives.

@doc raw"""
Return the operator that gives the mean and the variance of each step of the
renewal `r`, from the variance of the offspring law `offspring`.

Each case infected at lag ``\tau`` back has a number of offspring of mean
``R_t`` and variance ``v`` and passes each on to the step with probability
``g_\tau``, the kernel's weight, as a thinning.
The new cases of a step are then, given the past,

```math
I_t = \sum_{\tau} \sum_{k=1}^{I_{t-\tau}} Z_{k\tau}, \qquad
\mathbb{E}[I_t \mid \text{past}] = R_t \sum_\tau g_\tau I_{t-\tau}, \qquad
\operatorname{Var}[I_t \mid \text{past}] = \sum_\tau I_{t-\tau}
\big(g_\tau^2 v + g_\tau (1 - g_\tau) R_t\big),
```

where ``Z_{k\tau}`` is the offspring of one case that reaches step ``t``.
Offspring that reach different steps are taken as independent given the past,
as in a renewal likelihood.
The law of total variance then gives the mean ``m_t`` and the covariance
``P_t`` of the last ``L`` steps, for kernel length ``L``, by a recurrence in
the window of steps: with ``w`` the window of means and ``a_t = R_t g``,

```math
m_t = a_t^\top w, \qquad
\operatorname{Var}[I_t] = a_t^\top P\, a_t +
\sum_\tau w_\tau \big(g_\tau^2 v + g_\tau (1 - g_\tau) R_t\big),
```

and ``\operatorname{Cov}[I_t, I_{t-k}] = (P a_t)_k``.
The history is given, so its covariance is zero.

With a Poisson offspring law, ``v = R_t``, so the variance given the past
equals its mean.

# Arguments
- `r`: a [`Recurrence`](@ref) with a vector kernel, the identity coupling and no
  modifiers.
- `offspring`: the variance of the offspring law, a number or one per step, or
  a distribution whose variance is read (with Distributions loaded).

The returned operator takes the gain, a vector with one entry per step, and the
`history` keyword, a vector of at least the kernel's length, oldest first, as
`r` does.
It returns `(; mean, variance)`, each with one entry per step.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
r = Recurrence([0.5, 0.3])
# Offspring of variance 2.0 with reproduction numbers 1.1 to 1.3, from a
# history of 1 then 0.5.
m = CR.second_moment(r, 2.0)([1.1, 1.2, 1.3]; history = [1.0, 0.5])
round.(m.variance; digits = 3)

# output

3-element Vector{Float64}:
 0.798
 0.987
 1.504
```
"""
function second_moment(r::Recurrence, offspring)
    return _SecondMoment(
        _checked_moment_recurrence(r), _offspring_var(offspring)
    )
end
# The variance an offspring law gives; the Distributions extension reads it
# from a distribution.
_offspring_var(v) = v

struct _SecondMoment{R <: Recurrence, V}
    r::R
    offspring::V
end

function _checked_moment_recurrence(r::Recurrence)
    r.kernel isa AbstractVector{<:Number} || throw(
        ArgumentError("second_moment takes a recurrence with a vector kernel")
    )
    r.coupling isa UniformScaling && isone(r.coupling.λ) || throw(
        ArgumentError(
            "second_moment takes a recurrence with the identity coupling"
        )
    )
    isempty(r.modifiers) || throw(
        ArgumentError("second_moment takes a recurrence with no modifiers")
    )
    return r
end

# The variance of the offspring law at step `t`: one number, or one per step.
_offspring_variance(v::Number, t) = v
_offspring_variance(v::AbstractVector{<:Number}, t) = v[t]

@inline function (sm::_SecondMoment)(
        gain::AbstractVector{<:Number}; history::AbstractVector{<:Number}
    )
    return _second_moment(sm, gain, history)
end
function _second_moment(sm, gain, history)
    g = sm.r.kernel
    L = length(g)
    length(history) >= L || throw(
        ArgumentError(
            "history has $(length(history)) entries, fewer than the kernel's $L"
        )
    )
    sm.offspring isa AbstractVector && length(sm.offspring) != length(gain) &&
        throw(ArgumentError("one offspring variance per step is needed"))
    T = _moment_type(
        eltype(g), eltype(gain), eltype(history), _variance_type(sm.offspring)
    )
    # `w` holds the last `L` means, newest first; `P` their covariance.
    w = T[history[end + 1 - k] for k in 1:L]
    P = zeros(T, L, L)
    μ = Vector{T}(undef, length(gain))
    σ² = Vector{T}(undef, length(gain))
    for t in eachindex(gain)
        R = gain[t]
        v = _offspring_variance(sm.offspring, t)
        a = R .* g
        Pa = P * a
        noise = sum(w .* (g .^ 2 .* v .+ g .* (1 .- g) .* R))
        μ[t] = dot(a, w)
        σ²[t] = dot(a, Pa) + noise
        Pn = zeros(T, L, L)
        Pn[1, 1] = σ²[t]
        for k in 1:(L - 1)
            Pn[1, k + 1] = Pa[k]
            Pn[k + 1, 1] = Pa[k]
            for l in 1:(L - 1)
                Pn[k + 1, l + 1] = P[k, l]
            end
        end
        P = Pn
        w = vcat(μ[t], w[1:(L - 1)])
    end
    return (; mean = μ, variance = σ²)
end
_variance_type(v::Number) = typeof(v)
_variance_type(v::AbstractVector{<:Number}) = eltype(v)

# The element type of the moments, from the types of the products and sums
# that make them, which also holds for number types that do not promote.
function _moment_type(
        ::Type{G}, ::Type{R}, ::Type{H}, ::Type{V}
    ) where {G, R, H, V}
    return Base.promote_op(
        +, Base.promote_op(*, G, R), Base.promote_op(*, H, V)
    )
end
