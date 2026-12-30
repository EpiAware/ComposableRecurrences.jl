# Couplings

This page is for a reader whose mixing of strata has structure that a matrix wastes or cannot hold. It assumes [Writing new types](/developer/extending#extending). A coupling maps the kernel-weighted past of every stratum to the pressure on every stratum. A matrix is a coupling. A type with a [`couple`](/lib/public#ComposableRecurrences.couple) method is one that needs no matrix.

```julia
using ComposableRecurrences
const CR = ComposableRecurrences
```

```ansi
ComposableRecurrences
```

## A coupling as a function

`couple(C, θ, p, t)` returns the pressure `q` on each stratum from the kernel-weighted past `p` of each stratum at time `t`. The example sends a share $a$ of the pressure of every stratum to the first,

$$q_i = (1 - a) \, p_i + a \, \delta_{i1} \sum_{j=1}^{S} p_j,$$

where $p_i$ is the kernel-weighted past of stratum $i$ and $q_i$ the pressure on it. The indicator $\delta_{i1}$ is 1 for the first stratum and 0 otherwise, and $S$ is the number of strata.

```julia
struct ToFirst{A}
    share::A
end
CR.couple(::ToFirst, θ, p, t) =
    (1 - θ.share) .* p .+ θ.share * sum(p) .* (eachindex(p) .== 1)

r = Recurrence([0.5, 0.5]; coupling = ToFirst(0.2))
r(1.0; history = ones(2, 2), stop = 4)
```

```ansi
2×4 Matrix{Float64}:
 1.2  1.28  1.392  1.4688
 0.8  0.72  0.608  0.5312
```

The first stratum receives the share of pressure that the second gives up, so its values are the larger.

`θ` holds the coupling's fields with each parameter read at time `t`, as a [`step`](/lib/public#ComposableRecurrences.step) gets them. A number stays a number, a [`TimeVarying`](/lib/public#ComposableRecurrences.TimeVarying) of numbers gives its value at `t`, and a [`PerStratum`](/lib/public#ComposableRecurrences.PerStratum) parameter gives the vector of its values over the strata. So `ToFirst(TimeVarying(shares))` moves a different share at each step with no change to `couple`. Read the parameters from `θ`, not from `C`: the derivative is taken in `θ`, and a parameter read from `C` is an error.

The gradient rule reverses `couple` with dual numbers, in passes over `p` and the parameters. That needs no code, but its cost grows with the number of strata.

## A coupling with a pullback

A [`couple_pullback`](/lib/public#ComposableRecurrences.couple_pullback) replaces the dual passes. It returns the cotangent of `p` and a named tuple of the parameters' cotangents from the cotangent `q̄` of the pressure.

```julia
struct ToFirstFast{A}
    share::A
end
CR.couple(::ToFirstFast, θ, p, t) =
    (1 - θ.share) .* p .+ θ.share * sum(p) .* (eachindex(p) .== 1)
function CR.couple_pullback(::ToFirstFast, θ, p, t, q̄)
    a = θ.share
    p̄ = (1 - a) .* q̄ .+ a * q̄[1]
    return p̄, (; share = q̄[1] * sum(p) - sum(q̄ .* p))
end

r = Recurrence([0.5, 0.5]; coupling = ToFirstFast(0.2))
r(1.0; history = ones(2, 2), stop = 4)
```

```ansi
2×4 Matrix{Float64}:
 1.2  1.28  1.392  1.4688
 0.8  0.72  0.608  0.5312
```

The [`PieceInterface`](/lib/public#ComposableRecurrences.PieceInterface) `pullback` component checks a `couple_pullback` against the Jacobian of `couple`.

## A coupling in place

`couple` returns a new vector at each step. Where that allocation matters, the type can instead write the pressure in place with a [`forward!`](/lib/public#ComposableRecurrences.forward!) method for the role [`Pressure()`](/lib/public#ComposableRecurrences.Pressure). Its [`pullback!`](/lib/public#ComposableRecurrences.pullback!) adds the cotangent of `p` into `grads.p` from that of `q` in `grads.q`, and the cotangents of the coupling's fields into `grads.piece`. The built-in couplings take this form.

```julia
struct ToFirstInPlace{A}
    share::A
end
function CR.forward!(C::ToFirstInPlace, ::CR.Pressure, q, p, t)
    q .= (1 - C.share) .* p
    q[1] += C.share * sum(p)
    return nothing
end
function CR.pullback!(grads, C::ToFirstInPlace, ::CR.Pressure, q, p, t)
    q̄, p̄ = grads.q, grads.p
    for i in eachindex(p, p̄)
        p̄[i] += (1 - C.share) * q̄[i] + C.share * q̄[1]
    end
    ā = q̄[1] * sum(p) - sum(i -> q̄[i] * p[i], eachindex(p))
    CR.add_cotangent!(CR.cotangent(grads.piece, :share), ā)
    return nothing
end

r = Recurrence([0.5, 0.5]; coupling = ToFirstInPlace(0.2))
r(1.0; history = ones(2, 2), stop = 4)
```

```ansi
2×4 Matrix{Float64}:
 1.2  1.28  1.392  1.4688
 0.8  0.72  0.608  0.5312
```

The three forms give the same run. On 5 strata and 100 steps the forward pass of `couple` took about twice as long as the in-place form, and its gradient about three times as long. With a `couple_pullback` the gradient took a fifth longer. On 50 strata the gradient of `couple` took twenty times as long as the in-place form, and with a `couple_pullback` about twice as long. Start with `couple`, add a `couple_pullback` when gradients matter, and write the in-place form where the coupling runs many strata.

## A linear coupling

A coupling whose pressure is linear in `p` and does not depend on `t` is a matrix, which [`islinear`](/lib/public#ComposableRecurrences.islinear) declares. Each call then builds that matrix from the coupling on the basis vectors,

$$q = A p, \qquad A_{\cdot b} = f(e_b), \quad b = 1, \dots, S,$$

where $f$ is the coupling's `couple` or `forward!` and $e_b$ the $b$-th basis vector. The call runs the built-in dense coupling in its place, and the gradient uses that coupling's `pullback!`. The same declaration on a whole-step modifier with no state of its own runs the matrix product as its step.

```julia
struct Mixing{M}
    K::M
end
CR.couple(::Mixing, θ, p, t) = θ.K * p
CR.islinear(::Mixing) = true

K = [0.9 0.2; 0.1 0.8]
r = Recurrence([0.5, 0.5]; coupling = Mixing(K))
r(1.0; history = ones(2, 2), stop = 4)
```

```ansi
2×4 Matrix{Float64}:
 1.1  1.135  1.18225  1.21104
 0.9  0.865  0.81775  0.788963
```

The call runs as if the matrix `K` were passed as the coupling.

The gradient of a declared linear coupling costs about as much as that of the built-in dense coupling. A coupling with a `couple_pullback` or a `pullback!` keeps its own gradient in place of the matrix.
