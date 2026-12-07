# [Couplings](@id extending-coupling)

This page is for a reader whose mixing of strata has structure that a matrix wastes or cannot hold.
It assumes [Writing new types](@ref extending).
A coupling maps the kernel-weighted past of every stratum to the pressure on every stratum.
A matrix is a coupling.
A type with a [`couple`](@ref ComposableRecurrences.couple) method is one that needs no matrix.

```@example extending-couplings
using ComposableRecurrences
const CR = ComposableRecurrences
```

## [A coupling as a function](@id extending-couple)

`couple(C, θ, p, t)` returns the pressure `q` on each stratum from the kernel-weighted past `p` of each stratum at time `t`.
The example sends a share ``a`` of the pressure of every stratum to the first,

```math
q_i = (1 - a) \, p_i + a \, \delta_{i1} \sum_{j=1}^{S} p_j,
```

where ``p_i`` is the kernel-weighted past of stratum ``i`` and ``q_i`` the pressure on it.
The indicator ``\delta_{i1}`` is 1 for the first stratum and 0 otherwise, and ``S`` is the number of strata.

```@example extending-couplings
struct ToFirst{A}
    share::A
end
CR.couple(::ToFirst, θ, p, t) =
    (1 - θ.share) .* p .+ θ.share * sum(p) .* (eachindex(p) .== 1)

r = Recurrence([0.5, 0.5]; coupling = ToFirst(0.2))
r(1.0; history = ones(2, 2), stop = 4)
```

The first stratum receives the share of pressure that the second gives up, so its values are the larger.

`θ` holds the coupling's fields with each parameter read at time `t`, as a [`step`](@ref ComposableRecurrences.step) gets them.
A number stays a number, a [`TimeVarying`](@ref) of numbers gives its value at `t`, and a [`PerStratum`](@ref) parameter gives the vector of its values over the strata.
So `ToFirst(TimeVarying(shares))` moves a different share at each step with no change to `couple`.
Read the parameters from `θ`, not from `C`: the derivative is taken in `θ`, and a parameter read from `C` is an error.

The gradient rule reverses `couple` with dual numbers, in passes over `p` and the parameters.
That needs no code, but its cost grows with the number of strata.

## [A coupling with a pullback](@id extending-coupling-pullback)

A [`couple_pullback`](@ref ComposableRecurrences.couple_pullback) replaces the dual passes.
It returns the cotangent of `p` and a named tuple of the parameters' cotangents from the cotangent `q̄` of the pressure.

```@example extending-couplings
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

The [`PieceInterface`](@ref ComposableRecurrences.PieceInterface) `pullback` component checks a `couple_pullback` against the Jacobian of `couple`.

## [A coupling in place](@id extending-coupling-in-place)

`couple` returns a new vector at each step.
Where that allocation matters, the type can instead write the pressure in place with a [`forward!`](@ref ComposableRecurrences.forward!) method for the role [`Pressure()`](@ref ComposableRecurrences.Pressure).
Its [`pullback!`](@ref ComposableRecurrences.pullback!) adds the cotangent of `p` into `grads.p` from that of `q` in `grads.q`, and the cotangents of the coupling's fields into `grads.piece`.
The built-in couplings take this form.

```@example extending-couplings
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

The three forms give the same run.
On 5 strata and 100 steps the forward pass of `couple` took about twice as long as the in-place form, and its gradient about three times as long; with a `couple_pullback` the gradient took a fifth longer.
On 50 strata the gradient of `couple` took twenty times as long as the in-place form, and with a `couple_pullback` about twice as long.
Start with `couple`, add a `couple_pullback` when gradients matter, and write the in-place form where the coupling runs many strata.

## [A linear coupling](@id extending-linear)

A coupling whose pressure is linear in `p` and does not depend on `t` is a matrix, which [`islinear`](@ref ComposableRecurrences.islinear) declares.
Each call then builds that matrix from the coupling on the basis vectors,

```math
q = A p, \qquad A_{\cdot b} = f(e_b), \quad b = 1, \dots, S,
```

where ``f`` is the coupling's `couple` or `forward!` and ``e_b`` the ``b``-th basis vector.
The call runs the built-in dense coupling in its place, and the gradient uses that coupling's `pullback!`.
The same declaration on a whole-step modifier with no state of its own runs the matrix product as its step.

```@example extending-couplings
struct Mixing{M}
    K::M
end
CR.couple(::Mixing, θ, p, t) = θ.K * p
CR.islinear(::Mixing) = true

K = [0.9 0.2; 0.1 0.8]
r = Recurrence([0.5, 0.5]; coupling = Mixing(K))
r(1.0; history = ones(2, 2), stop = 4)
```

The call runs as if the matrix `K` were passed as the coupling.

The gradient of a declared linear coupling costs about as much as that of the built-in dense coupling.
A coupling with a `couple_pullback` or a `pullback!` keeps its own gradient in place of the matrix.
