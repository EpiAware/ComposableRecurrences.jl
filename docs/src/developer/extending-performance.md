# [Performance and trimming](@id extending-performance)

This page is for a reader who has a working new type and wants it fast, or wants it in a trimmed executable.
The speed of a new type depends on its methods allocating nothing and on its field types being concrete.

```@setup extending-performance
using ComposableRecurrences
snippets = joinpath(pkgdir(ComposableRecurrences), "docs", "src", "developer")
include(joinpath(snippets, "snippets", "setup.jl"))
include(snippet("routes.jl"))
const BENCH = joinpath(pkgdir(CR), "benchmark")
```

## [Fast methods](@id extending-fast)

- A `step` allocates nothing and writes nothing, so that it is a pure function of its arguments.
- A `forward!` or `pullback!` of a coupling or whole-step modifier allocates nothing: it loops with `eachindex` over the arrays it indexes, writes in place, and uses `@inbounds` only in such loops.
- Field types are concrete through type parameters, so that every call is type stable.

## [The cost of a gradient by route](@id extending-routes)

A route is the way the gradient of an operator with a user's modifier is computed.
There are three.

- Plain AD: the backend differentiates the code of the whole operator, which [`NoAdjoint`](@ref ComposableRecurrences.NoAdjoint) selects.
- `step` only: the operator's rule runs, and differentiates `step` with its [local derivative](@ref adjoint-local-step), one forward-mode pass per stratum and time.
- `step_pullback`: the rule runs, and calls the modifier's [`step_pullback`](@ref ComposableRecurrences.step_pullback) in place of the local derivative.

The example is a user's copy of the built-in hazard depletion, a step with state that calls `exp` and `expm1`,

```math
y_t = s_{t-1} \big(1 - e^{-v_t / N}\big), \qquad s_t = s_{t-1} \, e^{-v_t / N},
```

where ``v_t`` is the value asked for, ``y_t`` the value drawn and ``s_t`` the pool, with population ``N``.
The same computation is a `Depletion(N)` with its default `Hazard` form, which has a rule of its own in the package, so the user's routes are compared with it.

```@example extending-performance
show_code(joinpath(BENCH, "docs_draw.jl")) # hide
```

The model is a seeded renewal with this depletion, the case `renewal_depletion` of the [benchmark matrix](@ref testing) and its two copies `user_depletion` and `user_depletion_pullback`.
The table gives the minimum time of one call in microseconds: the forward run, and the gradient with respect to the kernel, the seed and the gain on each backend.
The hand loop is the same model written as one loop without the package, differentiated by plain AD, and the hand rule is a hand-written Mooncake rule for that loop.

```@example extending-performance
routes_table("hazard depletion") # hide
```

```@example extending-performance
routes_summary() # hide
```

```@example extending-performance
routes_reading() # hide
```

The local derivative of a step costs one evaluation of the step on dual numbers, so a `step_pullback` saves time only where its closed form costs less than that evaluation.
The ForwardDiff column has no rule: forward-mode differentiation runs the same code by every route.

The second example is a step of a few operations.
The saturation ``v \kappa / (\kappa + v)`` in `benchmark/docs_modifier.jl` keeps no state and calls no special function.

```@example extending-performance
routes_table("saturation") # hide
```

```@example extending-performance
saturation_summary() # hide
```

A `step_pullback` is therefore added only where a benchmark shows a gain, or where the local derivative fails ([A form at an empty pool](@ref extending-form-empty)).
[`gradient_routes`](@ref ComposableRecurrences.gradient_routes) times the routes of a user's own model in one call.
The cases above are in the tier the benchmark workflow times on each change, so a change in the cost of any route is reported there.

## [Parity with a built-in](@id extending-parity)

The user's copy of the hazard depletion, with its `step_pullback`, a `trace` and an `Adapt.adapt_structure` method, is run beside the built-in `Depletion` on each way a model is run.
The model has per-stratum populations and starting pools, a kernel of 20 lags and 200 steps, on 5 strata where the row does not say.
The column `Agree` says whether the two give the same output, trace or gradient to a relative `1e-8`.
The times are the fastest call in microseconds, the ratio is the user copy's time over the built-in's, and the band is the largest ratio between the built-in's own two times in a round.
A ratio is told apart from one when it lies outside its band and outside 0.9 to 1.1.

```@example extending-performance
parity_table() # hide
```

```@example extending-performance
parity_summary() # hide
```

A gradient through the trace is the row where a user's step differs most from the built-in, by the ratio in the table.

::: details Why the trace gradient differs, and where the checks live

The reverse pass differentiates a user's `trace` by one pass of dual numbers, and adds the cotangent of each parameter whether or not the trace reads it.
The built-in's trace has a closed-form derivative.

The tests in `test/unit/parity.jl` hold the agreement, and the cases `renewal_depletion` and `user_depletion_pullback` of the benchmark matrix hold the times.
JLArrays runs each kernel on the CPU, so the two device rows compare the kernels' overhead and not times on a GPU.

:::

## [Trimmed executables](@id trimming)

`juliac --trim=safe` compiles an app into an executable that holds only the code the app can reach.
The build fails on any call the compiler cannot resolve from the argument types.
A build can pass and the executable still fail, for example on a call the runtime makes, so the check runs the app as well as building it.

The app in `test/trim` checks the forward path of each operator, a depletion with flows, a derived parameter and a [`Threaded`](@ref ComposableRecurrences.Threaded) loop.
The Trim workflow builds and runs it when `src` or the app changes.
Its operator calls run serially, as a trimmed app cannot set [`EXECUTOR`](@ref ComposableRecurrences.EXECUTOR) with `with` on Julia 1.12, and gradients and the extensions are not trim-tested.
A new type used in a trimmed app needs concrete field types, and methods whose calls resolve from the argument types.

To run the check locally, with JuliaC installed in a shared environment:

```bash
julia --project=@juliac -e 'using Pkg; Pkg.add("JuliaC")'
cd test/trim
julia --project=. -e 'using Pkg; Pkg.instantiate()'
julia --project=@juliac -e 'using JuliaC; JuliaC.main(ARGS)' -- \
    --output-exe trimapp --bundle build --trim=safe --experimental .
build/bin/trimapp
```

## [Specialising for speed](@id specialising)

Every call of an operator has one form, and the work behind it is chosen by dispatch on the types of its kernel, coupling, modifiers and numbers.
A method for a narrower type replaces the general one for that type alone, so a faster path for one combination needs no new interface and no change to any call.

| To speed up | Add a method |
|---|---|
| a coupling with structure, such as low rank or banded | `forward!(C::MyCoupling, Pressure(), q, p, t)`, and its `pullback!`, in place of `couple` |
| the derivative of a coupling written with `couple` | `couple_pullback(C::MyCoupling, θ, p, t, q̄)` |
| a modifier or depletion form at one parameter form | `step(m::MyModifier{<:PerStratum}, θ, v, s)`, typed in the modifier only |
| the derivative of a pure step | `step_pullback(m::MyModifier, θ, v, s, v̄′, s̄′)`, where timing shows it is faster |

A rank-one coupling ``K = u w^\top`` mixes the strata in ``2S`` operations, where a dense matrix takes ``S^2``:

```math
q_a = u_a \sum_{b=1}^{S} w_b \, p_b,
```

where ``p_b`` is stratum ``b``'s kernel-weighted past and ``q_a`` the mixed value of stratum ``a``.

```@example extending-performance
struct RankOne{V}
    u::V
    w::V
end
function CR.forward!(C::RankOne, ::CR.Pressure, q, p, t)
    c = zero(eltype(q))
    for b in eachindex(p)
        c += C.w[b] * p[b]
    end
    for a in eachindex(q)
        q[a] = C.u[a] * c
    end
    return nothing
end

u, w = [0.9, 0.1, 0.4], [0.5, 0.3, 0.2]
R = fill(1.2, 3, 6)
h = ones(3, 2)
low = Recurrence([0.5, 0.5]; coupling = RankOne(u, w))(R; history = h)
dense = Recurrence([0.5, 0.5]; coupling = u * w')(R; history = h)
low ≈ dense
```

The rank-one coupling gives the same run as the dense matrix `u * w'`.

The package specialises its own internal code the same way, in `_kdot`, `_independent`, `_series_body!`, `_convolve_series!` and `_public`, which may change without notice.
