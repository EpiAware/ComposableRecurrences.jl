# The native Mooncake and Enzyme rules: each backend's own rule tester via
# `test_adjoint` on one AD registry operator of each kind and on shapes the
# registry lacks, proof that the rule fires, user-defined types with no
# AD code of their own, and plain Enzyme AD of a sparse coupling.

@testsnippet AdjointCases begin
    using ADFixtures
    import DifferentiationInterface
    using Test: Test
    using ComposableRecurrences
    using ComposableRecurrences: Derived
    using ComposableRecurrences: ComposableRecurrences as CR
    using LinearAlgebra, Random, SparseArrays

    # Pointwise hazard depletion with a scalar pool, a hand-written
    # `step_pullback` and a pooled initial state.
    struct Hazard{T}
        N::T
    end
    CR.init(::Hazard, θ, history) = θ.N
    function CR.step(::Hazard, θ, v, s)
        x = v / θ.N
        return -s * expm1(-x), s * exp(-x)
    end
    function CR.step_pullback(::Hazard, θ, v, s, v̄′, s̄′)
        x = v / θ.N
        e = exp(-x)
        x̄ = s * e * (v̄′ - s̄′)
        return x̄ / θ.N, -v̄′ * expm1(-x) + s̄′ * e, (; N = -x̄ * x / θ.N)
    end

    # Floored depletion from a per-stratum pool: a pure step with no pullback
    # of its own. A vector of pools is one per stratum.
    struct PoolDepletion{P}
        pop::P
        PoolDepletion(pop::P) where {P} = new{P}(pop)
        PoolDepletion(pop::AbstractVector) = PoolDepletion(PerStratum(pop))
    end
    CR.init(::PoolDepletion, θ, history) = θ.pop
    function CR.step(::PoolDepletion, θ, v, s)
        v′ = max(s / θ.pop, 1.0e-6) * v
        return v′, s - v′
    end

    # A negative binomial probability generating function for `Transform`.
    nb_pgf(q, θ) = (θ.p / (1 - (1 - θ.p) * q))^θ.r

    # The AD registry scenarios whose operators `test_adjoint` checks. Every
    # scenario's gradient runs through its rule on every backend in the
    # registry item; the rule tester adds the operator as an argument of
    # its own (active and constant on Enzyme) and the backend's own checks
    # of the rule's tangents. Those depend on the kinds of field the rule
    # reads and on the call's wrapper, so one operator of each is checked:
    # scalar, mixed-eltype and Float32 fields, pools and flows (past 32
    # leaves), a population over time, imports, movements, dense matrices,
    # `Derived`, a capacity, a seed joined to the output with and without
    # state, traces of pointwise and grouped steps and through a sparse
    # coupling, change points, the automatic convolution, the weights of a
    # computed kernel, the local steps of user types, routes, and an
    # operator checked at the call.
    # So are the operator types and field types no other scenario has: the
    # transpose, lag contributions, kernels computed from a distribution, a
    # hazard and survival or a chain of delays, time-varying, pairwise and
    # per-stratum kernels, sparse and `Diagonal` couplings, `Allocate` alone,
    # dense and sparse routes and a pure step with a per-stratum parameter.
    # Enzyme's pass with the operator constant reaches branches for a
    # constant part that only some operators have, so their scenarios are
    # here too: a constant movement, `Transform(clamp, lo, hi)`, a traced
    # movement, change-point kernels, ragged columns held as given and
    # outputs read by a parameter. `extra_cases` adds the shapes the
    # registry lacks.
    const ADJOINT_SCENARIOS = (
        "Recurrence renewal",
        "Recurrence strata, coupling and depletion",
        "Recurrence scalar modifier field, mixed eltypes",
        "Recurrence array-field and scalar-field modifiers",
        "Recurrence vaccination into a protected pool",
        "Recurrence pool with twelve flows (over 32 leaves)",
        "Recurrence protected pool in Float32",
        "Recurrence population varying over time with births",
        "Recurrence grouped totals with imports and a spill (Allocate)",
        "Recurrence Redistribute of a time-varying movement",
        "Recurrence Redistribute of a movement read from recent outputs",
        "Recurrence dense coupling, Redistribute and imports as Matrix",
        "Recurrence Derived modifier parameters",
        "Recurrence capacity, beds with overflow",
        "Recurrence seeded on a growth path",
        "Recurrence returning its state after its seed",
        "Recurrence trace of pointwise modifiers",
        "Recurrence default traces of user modifiers",
        "Recurrence user traces on groups and over the whole step",
        "Recurrence trace of a protected pool",
        "Recurrence coupling from change points",
        "Recurrence parameters from change points",
        "Convolution long kernel by the transform",
        "Kernel weights of a survival against a delay and calendar hazard",
        "Recurrence per-stratum modifier without a pullback",
        "Recurrence Redistribute, Transform(+) and Transform(clamp)",
        "Recurrence trace of the importation (Redistribute)",
        "Recurrence trace through a sparse coupling",
        "Recurrence Primary per-stratum kernel from change points",
        "Convolution kernel from change points with history",
        "Convolution ragged kernel of views into the parameters",
        "Recurrence feedback from recent outputs",
        "Convolution transpose of a Primary kernel with a tail",
        "Convolution Poisson delay distribution",
        "Convolution kernel from a hazard and a survival",
        "Convolution kernel from a held hazard given by change points",
        "Convolution chain of two delays as masses",
        "Convolution time-varying kernel",
        "Recurrence negative binomial generation interval per stratum",
        "Recurrence kernel shortened by a survival",
        "Recurrence time-varying kernel and coupling",
        "Recurrence pairwise kernel",
        "Recurrence grouped totals (Allocate)",
        "Recurrence routes, dense and sparse",
        "Convolution lag contributions",
        "Recurrence sparse coupling",
        "Recurrence per-stratum kernel, Diagonal coupling",
        "Convolution per-stratum kernel with history",
    )

    # `(name, op, args, rtol)` for each scenario of `ADJOINT_SCENARIOS` at
    # its starting parameters: the operator of the scenario's last call, its
    # Run arguments and the tolerance the entry gives the rule testers.
    function registry_cases()
        calls = ADFixtures.calls(; names = ADJOINT_SCENARIOS)
        of(c) = first(split(c.name, " (call "))
        # In the registry's order, which the slices are cut from.
        names = unique(map(of, calls))
        length(names) == length(ADJOINT_SCENARIOS) ||
            error("an entry of `ADJOINT_SCENARIOS` names no registry scenario")
        return map(names) do name
            c = last(filter(c -> of(c) == name, calls))
            rtol = c.single ? ADFixtures.FLOAT32_RTOL : ADFixtures.RULE_RTOL
            (name, c.op, c.args, rtol)
        end
    end

    # The positional arguments of a Recurrence's Run.
    function rec(gain, add, h; start = 1, states = nothing, stop = nothing)
        return (gain, add, h, states, start, stop)
    end

    # `(name, op, args)` for shapes no registry scenario has: user modifiers
    # with and without pullbacks, scalar gains, short seeds, `Transform`
    # forms, and the shapes of the use cases (random walk, AR(2),
    # time-varying AR, seeded renewal, patch models and strata renewals with
    # imports, doses or a protected pool). Cases with single-precision
    # values carry the single-precision marker as a fourth element.
    function extra_cases()
        rng = Xoshiro(11)
        S, L, T = 3, 3, 6
        g = rand(rng, L) ./ 2
        K = rand(rng, S, S) ./ 2
        h = 1 .+ rand(rng, S, L)
        R = 0.5 .+ rand(rng, S, T)
        Ks = sparse([0.5 0.0 0.2; 0.1 0.6 0.0; 0.0 0.3 0.4])
        f32 = ADFixtures._F32
        cases = [
            (
                "renewal, one series, Float32",
                Recurrence(Float32.(g)), rec(
                    Float32.(R[1, :]), nothing, Float32.(h[1, :])
                ),
                f32,
            ),
            (
                "strata, mixed eltypes, Float32 history",
                Recurrence(Float32.(g); coupling = K), rec(
                    R, nothing, Float32.(h)
                ),
                f32,
            ),
            (
                "sparse coupling with an add input",
                Recurrence(g; coupling = Ks),
                rec(R, copy(R), h),
            ),
            (
                "scalar gain and λ I",
                Recurrence(g; coupling = 0.7I),
                rec(0.9, R, h),
            ),
            (
                "time-varying kernel and coupling from a later start",
                Recurrence(
                    TimeVarying(rand(rng, L, T));
                    coupling = TimeVarying(rand(rng, S, S, T) ./ 2)
                ),
                rec(R, nothing, h; start = 3),
            ),
            (
                "Primary time-varying kernel, one series",
                Recurrence(TimeVarying(rand(rng, L, T), CR.Primary())),
                rec(R[1, :], nothing, h[1, :]; start = L + 1),
            ),
            (
                "Primary pairwise kernel, short seed",
                Recurrence(
                    TimeVarying(
                        Pairwise(rand(rng, S, S, L, T) ./ 3), CR.Primary()
                    )
                ),
                rec(R, nothing, h[:, 1:2]; start = 3),
            ),
            (
                "routes: per-stratum, pairwise and Primary kernels",
                Recurrence(
                    Pairwise(
                        0.7I => PerStratum(rand(rng, S, 2) ./ 2),
                        Diagonal(rand(rng, S)) => Pairwise(
                            rand(rng, S, S, L) ./ 3
                        ),
                        TimeVarying(rand(rng, S, S, T) ./ 2) =>
                            TimeVarying(rand(rng, L, T), CR.Primary())
                    ); modifiers = (Hazard(60.0),)
                ),
                rec(R, nothing, h; start = L + 1),
            ),
            (
                "routes with state, sparse coupling",
                CR._WithState(Recurrence(Pairwise(Ks => g, K => g[1:2]))),
                rec(R, nothing, h),
            ),
            (
                "user modifiers",
                Recurrence(
                    g; coupling = K,
                    modifiers = (
                        PoolDepletion([30.0, 40.0, 50.0]), Hazard(60.0),
                    )
                ),
                rec(R, nothing, h),
            ),
            (
                "with state, user modifier",
                CR._WithState(
                    Recurrence(g; coupling = K, modifiers = (Hazard(60.0),))
                ),
                rec(R, nothing, h),
            ),
            (
                "Transform, scalar parameters",
                Recurrence(
                    [1.0]; modifiers = (
                        CR.Transform(nb_pgf, (; r = 0.5, p = 0.4)),
                    )
                ),
                rec(true, nothing, [0.1]; stop = T),
            ),
            (
                "Transform, per-stratum and time-varying parameters",
                Recurrence(
                    g; coupling = K, modifiers = (
                        CR.Transform(
                            nb_pgf, (;
                                r = PerStratum([0.5, 0.7, 0.9]),
                                p = TimeVarying(0.2 .+ 0.5 .* rand(rng, T)),
                            )
                        ),
                    )
                ),
                rec(R ./ 4, nothing, h ./ 4),
            ),
            (
                "Transform, no parameter and a local rule",
                Recurrence(
                    g; coupling = K, modifiers = (
                        CR.Transform(log1p), CR.Transform(exp),
                    )
                ),
                rec(R, nothing, h),
            ),
            (
                "time-varying per-stratum delay from a later start",
                Convolution(TimeVarying(PerStratum(rand(rng, S, 4, T)))),
                (R, true, nothing, h, 4, nothing),
            ),
            (
                "delay with gain and add",
                Convolution(rand(rng, 4)), (
                    R, rand(rng, T), rand(rng, S, T), h, 2, nothing,
                ),
            ),
            (
                "lag contributions, ragged",
                CR._Contributions(
                    Convolution(
                        TimeVarying([rand(rng, mod(τ, 4)) for τ in 1:T])
                    ),
                    CR.Secondary()
                ),
                (R[1, :], rand(rng, T), h[1, :], 2, nothing),
            ),
            # A late start leaves the inputs no output reads out of the
            # buffer: all of the history, or all but its last times.
            (
                "delay from a start past the history",
                Convolution(rand(rng, 3)), (R, true, nothing, h, 5, nothing),
            ),
            (
                "delay with part of the history in reach",
                Convolution(rand(rng, 3)), (
                    R[1, :], true, nothing, h[1, :], 2, nothing,
                ),
            ),
            (
                "time-varying delay indexed by input from a late start",
                Convolution(TimeVarying(rand(rng, 3, T), CR.Primary())),
                (R, true, nothing, nothing, 4, nothing),
            ),
            (
                "lag contributions from a late start",
                CR._Contributions(Convolution(rand(rng, 3)), CR.Secondary()),
                (R, true, h, 5, nothing),
            ),
        ]
        rng = Xoshiro(21)
        S, L, T = 3, 4, 8
        g = rand(rng, L) ./ 2
        # Off the diagonal, every share a movement built from it moves is
        # further from zero than the rule tester's finite-difference step.
        K = [0.0 0.3 0.4; 0.4 0.0 0.3; 0.5 0.4 0.0]
        h = 1 .+ rand(rng, S, L)
        R = 0.5 .+ rand(rng, S, T)
        ϵ = randn(rng, T)
        pool(N, h::AbstractVector) = N - sum(h)
        pool(N, h::AbstractMatrix) = PerStratum(N .- vec(sum(h; dims = 2)))
        return vcat(
            cases, [
                ("random walk", Recurrence([1.0]), rec(true, ϵ, [0.3])),
                ("AR(2)", Recurrence([0.5, -0.2]), rec(true, ϵ, [0.1, 0.2])),
                (
                    "time-varying AR",
                    Recurrence(TimeVarying(0.3 .* rand(rng, 2, T))), rec(
                        true, ϵ, [0.1, 0.2]
                    ),
                ),
                (
                    "seeded renewal",
                    Recurrence(
                        g; modifiers = (
                            CR.Depletion(
                                60.0; pools = (S = pool(60.0, h[1, :]),)
                            ),
                        )
                    ),
                    rec(R[1, :], nothing, h[1, :]),
                ),
                (
                    "patch model",
                    Recurrence(
                        g; modifiers = (
                            ADFixtures._leaky(CR.Redistribute(K, 0.4).M),
                            CR.Depletion(
                                PerStratum(fill(80.0, S)); pools = (
                                    S = pool(80.0, h),
                                )
                            ),
                        )
                    ),
                    rec(R, nothing, h),
                ),
                (
                    "strata renewal with imports",
                    Recurrence(
                        g; coupling = 0.3 .* rand(rng, S, S),
                        modifiers = (
                            CR.Depletion(PerStratum(fill(80.0, S))),
                            CR.Transform(
                                +, TimeVarying(
                                    PerStratum(0.2 .* rand(rng, S, T))
                                )
                            ),
                        )
                    ),
                    rec(R, nothing, h),
                ),
                (
                    "patch model, sparse kernel",
                    Recurrence(
                        g; modifiers = (
                            ADFixtures._leaky(
                                sparse(CR.Redistribute(K, [0.4, 0.3, 0.2]).M)
                            ),
                        )
                    ),
                    rec(R, nothing, h),
                ),
                (
                    "strata renewal with doses removed",
                    Recurrence(
                        g; modifiers = (
                            CR.Depletion(
                                PerStratum(fill(80.0, S)), CR.Hazard(),
                                CR.Flow(
                                    :S => 0, TimeVarying(
                                        PerStratum(0.5 .+ rand(rng, S, T))
                                    );
                                    form = CR.Truncate()
                                )
                            ),
                        )
                    ),
                    rec(R, nothing, h),
                ),
                (
                    "leaky vaccination into a protected pool",
                    Recurrence(
                        g; coupling = 0.3 .* rand(rng, S, S),
                        modifiers = (
                            CR.Depletion(
                                PerStratum(fill(80.0, S)),
                                CR.Hazard(;
                                    weights = (
                                        S = 1, V = PerStratum([0.2, 0.3, 0.4]),
                                    )
                                ),
                                CR.Flow(
                                    1 => 2, TimeVarying(
                                        PerStratum(0.5 .+ rand(rng, S, T))
                                    );
                                    form = CR.Truncate()
                                ); pools = (S = pool(80.0, h), V = 1.0)
                            ),
                        )
                    ),
                    rec(R, nothing, h),
                ),
            ]
        )
    end

    # Every operator `test_adjoint` checks, as `(name, op, args, rtol)`: the
    # registry's, then the extras. An extra with single-precision values
    # carries the single-precision marker as a fourth element, as a registry
    # entry does (see `ADFixtures.rule_rtol`). With `slice = (k, n)`, only
    # the `k`th of `n` slices of them (see `ADFixtures.take_slice`).
    function adjoint_cases(; slice = nothing)
        extras = map(extra_cases()) do case
            (case[1], case[2], case[3], ADFixtures.rule_rtol(case))
        end
        return ADFixtures.take_slice([registry_cases(); extras], slice)
    end

    # Runs `test_adjoint` on slice `k` of `ADFixtures.ADJOINT_SLICES` of the
    # operators, for the backend named `name`. A job split by `AD_SHARD`
    # runs its part of the slice.
    function test_adjoint_slice(name, backend, k)
        cases = adjoint_cases(; slice = (k, ADFixtures.ADJOINT_SLICES))
        for case in ADFixtures.take_slice(cases, ADFixtures.ad_shard())
            rtol = last(case)
            test_adjoint_case(name, backend, case; rtol, atol = rtol)
        end
        return nothing
    end

    # Runs `check()` in a testset named `label`, for the backend named
    # `name`. A registry scenario marked broken there runs in a testset that
    # only records whether every check passed, as one `@test_broken`, which
    # reports an unexpected pass once it is fixed.
    function scenario_testset(
            check, name, label; broken = _marked_broken(name, label)
        )
        if broken
            probe = @testset Probe "$label" begin
                check()
            end
            @test_broken probe.ok
        else
            @testset "$label" begin
                check()
            end
        end
        return nothing
    end

    # Whether the registry marks scenario `label` broken on the backend
    # named `name`.
    function _marked_broken(name, label)
        broken = get(ADFixtures.backend_broken_scenarios(), name, Dict())
        return haskey(broken, label) ||
            haskey(ADFixtures.broken_scenario_names(), label)
    end

    # Runs `test_adjoint` on `case` for the backend named `name`.
    function test_adjoint_case(name, backend, case; kwargs...)
        label, op, args = case
        scenario_testset(name, label) do
            CR.test_adjoint(backend, op, args...; kwargs...)
        end
        return nothing
    end

    # A testset that records whether every result in it passed or was
    # marked broken, and reports nothing to a parent of another type. A
    # testset nested in it without a type of its own is also a `Probe`, and
    # passes its result up.
    mutable struct Probe <: Test.AbstractTestSet
        description::String
        ok::Bool
    end
    Probe(description; kwargs...) = Probe(description, true)
    _passed(r::Test.Result) = r isa Union{Test.Pass, Test.Broken}
    _passed(ts::Test.DefaultTestSet) = all(_passed, ts.results)
    _passed(ts::Probe) = ts.ok
    Test.record(ts::Probe, r::Union{Test.Result, Test.AbstractTestSet}) =
        (ts.ok &= _passed(r); r)
    function Test.finish(ts::Probe)
        if Test.get_testset_depth() > 0
            parent = Test.get_testset()
            parent isa Probe && Test.record(parent, ts)
        end
        return ts
    end
end

@testsnippet UserTypes begin
    # A stand-in for a user package: an operator, a modifier and a coupling
    # with pullbacks written against the public API, and twins without, and
    # no Mooncake or Enzyme code.
    module UserPkg
    using ComposableRecurrences: ComposableRecurrences as CR
    using LinearAlgebra: mul!

    const CALLS = Ref(0)

    # y_t = ρ y_{t-1} + x_t from y_0.
    struct Decay{T} <: CR.AbstractOperator
        ρ::T
    end
    function CR.forward(op::Decay, ::CR.Run, y0, x)
        y = similar(x, promote_type(typeof(op.ρ), typeof(y0), eltype(x)))
        prev = y0
        for t in eachindex(x)
            prev = op.ρ * prev + x[t]
            y[t] = prev
        end
        return y, (; y0, y)
    end
    function CR.pullback!(grads, op::Decay, ::CR.Run, c)
        CALLS[] += 1
        ȳ = grads.y
        y0̄, x̄ = grads.args
        λ = zero(eltype(ȳ))
        ρ̄ = zero(λ)
        for t in reverse(eachindex(ȳ))
            λ = ȳ[t] + op.ρ * λ
            CR.add_cotangent!(x̄, λ, t)
            ρ̄ += λ * (t == 1 ? c.y0 : c.y[t - 1])
        end
        CR.add_cotangent!(CR.cotangent(grads.piece, :ρ), ρ̄)
        CR.add_cotangent!(y0̄, op.ρ * λ)
        return nothing
    end
    CR.uses_adjoint(::Decay, ::CR.Run) = true

    struct DecayNoPB{T} <: CR.AbstractOperator
        ρ::T
    end
    CR.forward(op::DecayNoPB, ::CR.Run, y0, x) = CR.forward(
        Decay(op.ρ), CR.Run(), y0, x
    )

    # v′ = v / (1 + v / K), vector-level.
    struct Saturate{V}
        K::V
    end
    function CR.forward!(m::Saturate, ::CR.Step, v, s, t)
        v ./= 1 .+ v ./ m.K
        return nothing
    end
    function CR.pullback!(grads, m::Saturate, ::CR.Step, v, s, t)
        CALLS[] += 1
        K̄, v̄ = CR.cotangent(grads.piece, :K), grads.v
        for k in eachindex(v)
            d = 1 + v[k] / m.K[k]
            CR.add_cotangent!(K̄, v̄[k] * v[k]^2 / (m.K[k]^2 * d^2), k)
            v̄[k] /= d^2
        end
        return nothing
    end
    CR.uses_adjoint(::Saturate, ::CR.Step) = true
    struct SaturateNoPB{V}
        K::V
    end
    function CR.forward!(m::SaturateNoPB, ::CR.Step, v, s, t)
        return CR.forward!(Saturate(m.K), CR.Step(), v, s, t)
    end

    # q = β ⊙ (K p).
    struct Mix{M, V}
        K::M
        β::V
    end
    function CR.forward!(C::Mix, ::CR.Pressure, q, p, t)
        mul!(q, C.K, p)
        q .*= C.β
        return nothing
    end
    function CR.pullback!(grads, C::Mix, ::CR.Pressure, q, p, t)
        CALLS[] += 1
        z = grads.q .* C.β
        K̄, β̄ = CR.cotangent(grads.piece, :K), CR.cotangent(grads.piece, :β)
        β̄ === nothing || (β̄ .+= grads.q .* (C.K * p))
        K̄ === nothing || (K̄ .+= z .* transpose(p))
        grads.p .+= transpose(C.K) * z
        return nothing
    end
    CR.uses_adjoint(::Mix, ::CR.Pressure) = true
    struct MixNoPB{M, V}
        K::M
        β::V
    end
    function CR.forward!(C::MixNoPB, ::CR.Pressure, q, p, t)
        return CR.forward!(Mix(C.K, C.β), CR.Pressure(), q, p, t)
    end
    end

    using .UserPkg
    using ComposableRecurrences
    using ComposableRecurrences: ComposableRecurrences as CR
    using Random

    # `(name, has own pullback, θ -> loss, θ)`: θ builds the user types'
    # fields, so the gradient checks their cotangents.
    function user_cases()
        rng = Xoshiro(5)
        S, L, T = 3, 3, 6
        K0 = [0.5 0.1 0.1; 0.2 0.4 0.1; 0.0 0.3 0.5]
        g = rand(rng, L) ./ 2
        h = 1 .+ rand(rng, S, L)
        R = 1 .+ rand(rng, S, T)
        W = randn(rng, S, T)
        x = rand(rng, T)
        rec(r) = sum(W .* r(R; history = h))
        return [
            (
                "operator",
                true,
                θ -> sum(UserPkg.Decay(θ[1])(θ[2], θ[3:end])),
                [0.7; 1.0; x],
            ),
            (
                "operator, no pullback", false,
                θ -> sum(UserPkg.DecayNoPB(θ[1])(θ[2], θ[3:end])), [
                    0.7; 1.0; x
                ],
            ),
            (
                "modifier", true,
                θ -> rec(
                    Recurrence(
                        g; coupling = K0, modifiers = (UserPkg.Saturate(θ),)
                    )
                ),
                5 .+ rand(rng, S),
            ),
            (
                "modifier, no pullback", false,
                θ -> rec(
                    Recurrence(
                        g; coupling = K0, modifiers = (UserPkg.SaturateNoPB(θ),)
                    )
                ),
                5 .+ rand(rng, S),
            ),
            (
                "coupling", true,
                θ -> rec(
                    Recurrence(
                        g; coupling = UserPkg.Mix(
                            reshape(θ[1:9], 3, 3), θ[10:12]
                        )
                    )
                ),
                [vec(K0); 1 .+ rand(rng, S)],
            ),
            (
                "coupling, no pullback", false,
                θ -> rec(
                    Recurrence(
                        g; coupling = UserPkg.MixNoPB(
                            reshape(θ[1:9], 3, 3), θ[10:12]
                        )
                    )
                ),
                [vec(K0); 1 .+ rand(rng, S)],
            ),
        ]
    end
end

# A scenario marked broken whose checks all pass is reported, so a fixed
# entry is taken off the broken list, as `@test_broken` reports it in the
# registry items.
@testitem "A scenario marked broken that passes is reported" tags = [:ad, :mooncake, :mooncake_reverse, :enzyme, :enzyme_reverse] setup = [AdjointCases] begin
    using Test: Test, @test, @testset
    # A testset that keeps its results and passes none up.
    mutable struct Kept <: Test.AbstractTestSet
        description::String
        results::Vector{Any}
    end
    Kept(description; kwargs...) = Kept(description, Any[])
    Test.record(ts::Kept, r) = (push!(ts.results, r); r)
    Test.finish(ts::Kept) = ts
    function results(pass)
        ts = @testset Kept "probe" begin
            scenario_testset("backend", "scenario"; broken = true) do
                @test pass
            end
        end
        return ts.results
    end
    fixed, failing = results(true), results(false)
    @test length(fixed) == 1
    @test only(fixed) isa Test.Error
    @test only(fixed).test_type === :test_unbroken
    @test length(failing) == 1
    @test only(failing) isa Test.Broken
end

# One item per slice of the operators and backend; the fixtures item in
# scenarios.jl checks that there is one for each of
# `ADFixtures.ADJOINT_SLICES`, and the item after them that the slices cover
# every operator once.
@testitem "Mooncake: test_adjoint on one operator of each kind (slice 1 of 2)" tags = [:ad, :mooncake, :mooncake_reverse] setup = [AdjointCases] begin
    using ADTypes: AutoMooncake
    import Mooncake
    test_adjoint_slice("Mooncake reverse", AutoMooncake(; config = nothing), 1)
end

@testitem "Mooncake: test_adjoint on one operator of each kind (slice 2 of 2)" tags = [:ad, :mooncake, :mooncake_reverse] setup = [AdjointCases] begin
    using ADTypes: AutoMooncake
    import Mooncake
    test_adjoint_slice("Mooncake reverse", AutoMooncake(; config = nothing), 2)
end

# Tagged `compat_floor`, so the Threads workflow runs them on Julia 1.12.
@testitem "Enzyme: test_adjoint on one operator of each kind (slice 1 of 2)" tags = [:ad, :enzyme, :enzyme_reverse, :compat_floor] setup = [AdjointCases] begin
    using ADTypes: AutoEnzyme
    import Enzyme, EnzymeTestUtils
    test_adjoint_slice("Enzyme reverse", AutoEnzyme(), 1)
end

@testitem "Enzyme: test_adjoint on one operator of each kind (slice 2 of 2)" tags = [:ad, :enzyme, :enzyme_reverse, :compat_floor] setup = [AdjointCases] begin
    using ADTypes: AutoEnzyme
    import Enzyme, EnzymeTestUtils
    test_adjoint_slice("Enzyme reverse", AutoEnzyme(), 2)
end

# Both reverse backends take the same slices, and the check differentiates
# nothing, so it runs with the registry's other bookkeeping in the
# ForwardDiff job, which has the time the reverse jobs lack.
@testitem "The test_adjoint slices cover every operator once" tags = [:ad, :forwarddiff] setup = [AdjointCases] begin
    n = ADFixtures.ADJOINT_SLICES
    cases = adjoint_cases()
    slices = [ADFixtures.take_slice(eachindex(cases), (k, n)) for k in 1:n]
    @test sort(reduce(vcat, slices)) == collect(eachindex(cases))
    for (k, idx) in enumerate(slices)
        @test first.(adjoint_cases(; slice = (k, n))) == first.(cases[idx])
    end
end

# Enzyme reverse checks the delay and grouped totals through the registry.
@testitem "Rules fire through the public call" tags = [:ad, :mooncake, :mooncake_reverse, :enzyme, :enzyme_reverse] setup = [AdjointCases, JobBackends] begin
    using ADTypes: AutoMooncake, AutoEnzyme, AutoForwardDiff
    using DifferentiationInterface: gradient
    import Mooncake, Enzyme, ForwardDiff
    using ComposableRecurrences: NoAdjoint
    mooncake = job_backends(
        :mooncake_reverse => AutoMooncake(; config = nothing)
    )
    backends = (
        mooncake...,
        job_backends(
            :enzyme_reverse => AutoEnzyme(;
                mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
                function_annotation = Enzyme.Const
            ),
        )...,
    )
    rng = Xoshiro(3)
    g, h, W = rand(rng, 3) ./ 2, 1 .+ rand(rng, 3), randn(rng, 8)
    renewal(θ) = sum(
        W .* Recurrence(g; modifiers = (Hazard(θ[1]),))(θ[2:end]; history = h)
    )
    renewal_na(θ) = sum(
        W .* NoAdjoint(Recurrence(g; modifiers = (Hazard(θ[1]),)))(
            θ[2:end]; history = h
        )
    )
    # Two groups of strata, one of them not contiguous, with totals over
    # time: the totals and the gains get cotangents.
    W2, h2 = randn(rng, 3, 4), 1 .+ rand(rng, 3, 3)
    split(θ) = CR.Allocate(
        [[1, 3], [2]], TimeVarying(PerStratum(reshape(θ[1:8], 2, 4)))
    )
    allocate(θ) = sum(
        W2 .* Recurrence(g; modifiers = (split(θ),))(
            reshape(θ[9:end], 3, 4); history = h2
        )
    )
    allocate_na(θ) = sum(
        W2 .* NoAdjoint(Recurrence(g; modifiers = (split(θ),)))(
            reshape(θ[9:end], 3, 4); history = h2
        )
    )
    for (f, θ, fires, bs) in (
                (renewal, [50.0; 1 .+ rand(rng, 8)], true, backends),
                (renewal_na, [50.0; 1 .+ rand(rng, 8)], false, backends),
                (allocate, 1 .+ rand(rng, 20), true, mooncake),
                (allocate_na, 1 .+ rand(rng, 20), false, mooncake),
            ), backend in bs
        ref = gradient(f, AutoForwardDiff(), θ)
        n0 = CR._PULLBACK_CALLS[]
        @test gradient(f, backend, θ) ≈ ref
        @test (CR._PULLBACK_CALLS[] > n0) == fires
    end
end

@testitem "Transform: the rule runs unless the map has float fields" tags = [:ad, :mooncake, :mooncake_reverse, :enzyme, :enzyme_reverse] setup = [AdjointCases, JobBackends] begin
    using ADTypes: AutoMooncake, AutoEnzyme, AutoForwardDiff
    using DifferentiationInterface: gradient
    import Mooncake, Enzyme, ForwardDiff
    using ComposableRecurrences: NoAdjoint
    backends = job_backends(
        :mooncake_reverse => AutoMooncake(; config = nothing),
        :enzyme_reverse => AutoEnzyme(;
            mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
            function_annotation = Enzyme.Const
        ),
    )
    W = [cos(a * t) for a in 1:2, t in 1:8]
    K = [0.8 0.2; 0.3 0.7]
    function run(w, m)
        r = Recurrence([0.6, 0.3]; coupling = K, modifiers = (m,))
        return sum(W .* w(r)(fill(1.1, 2, 8); history = fill(0.2, 2, 2)))
    end
    # Parameters in θ: per stratum, time-varying and scalar.
    θm(θ) = CR.Transform(
        nb_pgf, (; r = PerStratum(θ[1:2]), p = TimeVarying(θ[3:10]))
    )
    # A closure's captured value is not in θ, so plain AD takes it.
    shift(b) = (v, a) -> a * v + b
    cm(θ) = CR.Transform(shift(θ[1]), θ[2])
    θ0 = [0.5, 0.8, collect(range(0.2, 0.6; length = 8))...]
    # Without the rule the map already takes plain AD, so its `NoAdjoint`
    # would repeat that call.
    for (m, θ, fires) in ((θm, θ0, true), (cm, [0.1, 0.9], false)),
            w in (fires ? (identity, NoAdjoint) : (identity,))
        f(θ) = run(w, m(θ))
        ref = gradient(f, AutoForwardDiff(), θ)
        for backend in backends
            n0 = CR._PULLBACK_CALLS[]
            @test gradient(f, backend, θ) ≈ ref
            @test (CR._PULLBACK_CALLS[] > n0) == (fires && w === identity)
        end
    end
end

@testitem "Derived: the rule runs unless the map has float fields" tags = [:ad, :mooncake, :mooncake_reverse, :enzyme, :enzyme_reverse] setup = [AdjointCases, JobBackends] begin
    using ComposableRecurrences: Derived
    using ADTypes: AutoMooncake, AutoEnzyme, AutoForwardDiff
    using DifferentiationInterface: gradient
    import Mooncake, Enzyme, ForwardDiff
    using ComposableRecurrences: NoAdjoint
    backends = job_backends(
        :mooncake_reverse => AutoMooncake(; config = nothing),
        :enzyme_reverse => AutoEnzyme(;
            mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
            function_annotation = Enzyme.Const
        ),
    )
    W = [cos(a * t) for a in 1:2, t in 1:8]
    K = [0.8 0.2; 0.3 0.7]
    function run(w, m)
        r = Recurrence([0.6, 0.3]; coupling = K, modifiers = (m,))
        return sum(W .* w(r)(fill(1.1, 2, 8); history = fill(0.2, 2, 2)))
    end
    # A scalar times a function of a time-varying parameter.
    θm(θ) = CR.Transform(+, θ[1] * Derived(exp, TimeVarying(θ[2:9])))
    # A closure's captured value is not an argument, so plain AD takes it.
    scaled(c) = x -> c * exp(x)
    cm(θ) = CR.Transform(+, Derived(scaled(θ[1]), TimeVarying(θ[2:9])))
    θ0 = [0.5, collect(range(-0.2, 0.6; length = 8))...]
    # Without the rule the map already takes plain AD, so its `NoAdjoint`
    # would repeat that call.
    for (m, fires) in ((θm, true), (cm, false)),
            w in (fires ? (identity, NoAdjoint) : (identity,))
        f(θ) = run(w, m(θ))
        ref = gradient(f, AutoForwardDiff(), θ0)
        for backend in backends
            n0 = CR._PULLBACK_CALLS[]
            @test gradient(f, backend, θ0) ≈ ref
            @test (CR._PULLBACK_CALLS[] > n0) == (fires && w === identity)
        end
    end
end

@testitem "User modifiers: functions, index ranges and constructors" tags = [:ad, :mooncake, :mooncake_reverse, :enzyme, :enzyme_reverse] setup = [JobBackends] begin
    using ComposableRecurrences
    using ComposableRecurrences: ComposableRecurrences as CR
    using ADTypes: AutoMooncake, AutoEnzyme
    using DifferentiationInterface: gradient
    import Enzyme, Mooncake, ForwardDiff
    using ComposableRecurrences: NoAdjoint
    # A pure step with no pullback that maps the value through a stored
    # function and scales it by `a`.
    struct MapBy{F, T}
        f::F
        a::T
    end
    CR.step(::MapBy, θ, v, s) = (θ.a * θ.f(v), s)
    CR.init(::MapBy, θ, history) = 0
    # A closure's captured value is a parameter the local derivative does not
    # reach, so the operator takes plain AD; a plain function keeps the rule.
    scale(b) = x -> b * x
    # A modifier with `forward!` and its `pullback!` that scales the strata
    # in index ranges.
    struct Pick{I, T}
        idx::I
        a::T
    end
    _in(k, idx) = k in idx
    _in(k, idx::AbstractVector{<:AbstractVector}) = any(i -> k in i, idx)
    function CR.forward!(m::Pick, ::CR.Step, v, s, t)
        for k in eachindex(v, s)
            v[k] = _in(k, m.idx) ? m.a * v[k] : v[k]
        end
        return nothing
    end
    function CR.pullback!(grads, m::Pick, ::CR.Step, v, s, t)
        for k in eachindex(v, s)
            _in(k, m.idx) || continue
            CR.add_cotangent!(CR.cotangent(grads.piece, :a), grads.v[k] * v[k])
            grads.v[k] *= m.a
        end
        return nothing
    end
    backends = job_backends(
        :mooncake_reverse => AutoMooncake(; config = nothing),
        :enzyme_reverse => AutoEnzyme(;
            mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
            function_annotation = Enzyme.Const
        ),
    )
    W = cos.(reshape(1:18, 3, 6))
    function run(w, m, θ)
        r = Recurrence([0.3, 0.2]; modifiers = (m,))
        return sum(W .* w(r)(θ .* ones(3, 6); history = ones(3, 2)))
    end
    # A pure step's type is never rebuilt, so a keyword-only constructor, a
    # field typed `Float64` and a constructor that transforms its argument
    # all take the rule.
    struct ScaleKw
        a::Float64
        ScaleKw(; a) = new(a)
    end
    struct ScaleF
        a::Float64
    end
    struct Doubled{T}
        a::T
        Doubled(a::T) where {T} = new{T}(2a)
    end
    for M in (ScaleKw, ScaleF, Doubled)
        @eval CR.step(::$M, θ, v, s) = (θ.a * v, s)
        @eval CR.init(::$M, θ, history) = 0
    end
    # Depletion forms written as pure steps, with the population as `θ.N`:
    # the local derivative covers them.
    struct Linear end
    function CR.step(::Linear, θ, v, s)
        y = v * max(s, 0) / θ.N
        return y, s - y
    end
    struct LinearRate{T, A}
        c::T
        α::A
    end
    function CR.step(::LinearRate, θ, v, s)
        y = θ.c * v * max(s, 0)^θ.α / θ.N
        return y, s - y
    end
    struct DoubledRate{T}
        c::T
        DoubledRate(c::T) where {T} = new{T}(2c)
    end
    function CR.step(::DoubledRate, θ, v, s)
        y = θ.c * v * max(s, 0) / θ.N
        return y, s - y
    end
    # `(modifier, uses_adjoint, rule fires)`.
    cases = (
        (θ -> MapBy(scale(θ), 0.9), false, false),
        (θ -> MapBy(sqrt, θ), true, true),
        (θ -> Pick(2:3, θ), true, true),
        (θ -> Pick(1:2:3, θ), true, true),
        (θ -> Pick([1:1, 3:3], θ), true, true),
        (θ -> Pick([1, 3], θ), true, true),
        (θ -> ScaleKw(; a = θ), true, true),
        (θ -> ScaleF(θ), true, true),
        (θ -> Doubled(θ), true, true),
        (θ -> CR.Depletion(100 * θ, Linear()), true, true),
        (θ -> CR.Depletion(100.0, LinearRate(θ, 1.1)), true, true),
        (
            θ -> CR.Depletion(
                100.0, Linear(), CR.Flow(:S => 0, θ; form = CR.Truncate())
            ),
            true, true,
        ),
        (θ -> CR.Depletion(100.0, DoubledRate(θ)), true, true),
    )
    # Where the rule does not fire the operator already takes plain AD, so
    # its `NoAdjoint` would repeat that call.
    for (m, adj, fires) in cases, w in (
                fires ? (identity, NoAdjoint) : (identity,)
            )
        @test CR.uses_adjoint(
            Recurrence([0.3]; modifiers = (m(0.8),)), CR.Run()
        ) == adj
        f(θ) = run(w, m(θ[1]), θ[2])
        θ = [0.8, 1.1]
        # Central differences: a field typed `Float64` cannot hold the
        # dual numbers of ForwardDiff.
        e(i) = 1.0e-6 .* (1:2 .== i)
        ref = [(f(θ + e(i)) - f(θ - e(i))) / 2.0e-6 for i in 1:2]
        @test all(!iszero, ref)
        for backend in backends
            n0 = CR._PULLBACK_CALLS[]
            @test gradient(f, backend, θ) ≈ ref rtol = 1.0e-6
            @test (CR._PULLBACK_CALLS[] > n0) == (fires && w === identity)
        end
    end
end

@testitem "User-defined operator, modifier and coupling" tags = [:ad, :mooncake, :mooncake_reverse, :enzyme, :enzyme_reverse] setup = [UserTypes, JobBackends] begin
    using ADTypes: AutoMooncake, AutoEnzyme, AutoForwardDiff
    using DifferentiationInterface: gradient
    import Mooncake, Enzyme, ForwardDiff
    backends = job_backends(
        :mooncake_reverse => AutoMooncake(; config = nothing),
        :enzyme_reverse => AutoEnzyme(;
            mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
            function_annotation = Enzyme.Const
        ),
    )
    for (name, own, f, θ) in user_cases(), backend in backends
        @testset "$name $(nameof(typeof(backend)))" begin
            ref = gradient(f, AutoForwardDiff(), θ)
            n0, u0 = CR._PULLBACK_CALLS[], UserPkg.CALLS[]
            @test gradient(f, backend, θ) ≈ ref
            @test (UserPkg.CALLS[] > u0) == own
            # A user operator's own pullback is not the package's. A coupling
            # or a whole-step modifier without one takes plain AD.
            rule = own
            occursin("operator", name) ||
                @test (CR._PULLBACK_CALLS[] > n0) == rule
        end
    end
    @test Base.return_types(
        CR._route_val, (UserPkg.Decay{Float64}, Float64, Vector{Float64})
    ) == [Val{:rule}]
    @test Base.return_types(
        CR._route_val, (UserPkg.DecayNoPB{Float64}, Float64, Vector{Float64})
    ) == [Val{:plain}]
end

# Tagged `compat_floor`, so the Threads workflow runs it on Julia 1.12.
@testitem "User-defined types: test_adjoint" tags = [:ad, :mooncake, :mooncake_reverse, :enzyme, :enzyme_reverse, :compat_floor] setup = [UserTypes, JobBackends] begin
    using ADTypes: AutoMooncake, AutoEnzyme
    import Mooncake, Enzyme, EnzymeTestUtils
    using LinearAlgebra
    S, L, T = 3, 3, 5
    K0 = [0.5 0.1 0.1; 0.2 0.4 0.1; 0.0 0.3 0.5]
    args = (1 .+ rand(S, T), nothing, 1 .+ rand(S, L), nothing, 1, nothing)
    cases = (
        (UserPkg.Decay(0.7), (1.0, rand(T))),
        (
            Recurrence(
                rand(L); coupling = K0,
                modifiers = (UserPkg.Saturate(5 .+ rand(S)),)
            ),
            args,
        ),
        (Recurrence(rand(L); coupling = UserPkg.Mix(K0, 1 .+ rand(S))), args),
    )
    for (op, xs) in cases,
            backend in job_backends(
                :mooncake_reverse => AutoMooncake(; config = nothing),
                :enzyme_reverse => AutoEnzyme(),
            )
        @testset "$(typeof(op).name.name) $(nameof(typeof(backend)))" begin
            CR.test_adjoint(backend, op, xs...)
        end
    end
end

# A parameter unpacked from a flat vector is a view, and Enzyme does not
# compile `vcat` of a view with an array, so a kernel given on its lags is
# padded without one.
@testitem "Enzyme: a kernel on its lags may be a view of the parameters" tags = [:ad, :enzyme, :enzyme_forward, :enzyme_reverse, :compat_floor] setup = [JobBackends] begin
    using ComposableRecurrences
    using Enzyme: Enzyme, Const
    using ForwardDiff: ForwardDiff
    x = [1.0 + 0.1 * sin(t) for t in 1:8]
    X = [1.0 + 0.1 * sin(t + k) for k in 1:2, t in 1:8]
    losses = (
        θ -> sum(abs2, Convolution(view(θ, 1:3); lags = 1:3)(x)),
        θ -> sum(
            abs2, Convolution(
                PerStratum(reshape(view(θ, 1:6), 2, 3)); lags = 1:3
            )(X)
        ),
    )
    θ = [0.5, 0.3, 0.2, 0.4, 0.1, 0.25]
    modes = job_backends(
        :enzyme_forward => Enzyme.set_runtime_activity(Enzyme.Forward),
        :enzyme_reverse => Enzyme.set_runtime_activity(Enzyme.Reverse),
    )
    for loss in losses, mode in modes
        g = Enzyme.gradient(mode, Const(loss), θ)[1]
        @test g ≈ ForwardDiff.gradient(loss, θ) rtol = 1.0e-8
    end
end

@testitem "Enzyme: the chained delay rule's pullback" tags = [:ad, :enzyme, :enzyme_reverse] begin
    using ComposableRecurrences, Enzyme, ForwardDiff
    CR = ComposableRecurrences
    a, b = [0.5, 0.3, 0.2], [0.6, 0.3, 0.1, 0.05]
    for lags in (3, 6, 8)
        c̄ = collect(1.0:lags) ./ lags
        Ja = ForwardDiff.jacobian(a -> CR._convolve_masses(a, b, lags), a)
        Jb = ForwardDiff.jacobian(b -> CR._convolve_masses(a, b, lags), b)
        ā, b̄, dc = zero(a), zero(b), copy(c̄)
        Enzyme.autodiff(
            Reverse, CR._convolve_masses!, Const,
            Duplicated(zeros(lags), dc), Duplicated(a, ā), Duplicated(b, b̄)
        )
        @test ā ≈ Ja' * c̄
        @test b̄ ≈ Jb' * c̄
        # `c += a ⊛ b` passes the cotangent of `c` through.
        @test dc == c̄
        ā = zero(a)
        Enzyme.autodiff(
            Reverse, CR._convolve_masses!, Const,
            Duplicated(zeros(lags), copy(c̄)), Duplicated(a, ā), Const(b)
        )
        @test ā ≈ Ja' * c̄
    end
end

@testitem "Enzyme: NoAdjoint on a sparse coupling matches ForwardDiff" tags = [:ad, :enzyme, :enzyme_reverse] begin
    using ComposableRecurrences
    using ComposableRecurrences: NoAdjoint
    using SparseArrays
    import Enzyme, ForwardDiff
    mode = Enzyme.set_runtime_activity(Enzyme.Reverse)
    patterns = (
        sparse([0.5 0.0 0.2; 0.1 0.6 0.0; 0.0 0.3 0.4]),
        sparse([0.0 0.5 0.0; 0.0 0.0 0.5; 0.5 0.0 0.0]),
        sparse([0.3 0.3 0.3; 0.0 0.0 0.0; 0.2 0.1 0.4]),
    )
    dense8 = ntuple(_ -> fill(0.02, 3, 3) => [0.1], 8)
    # The coupling, a second route and a ninth route, each sparse.
    ops = (
        K -> Recurrence([0.3, 0.2]; coupling = K),
        K -> Recurrence(Pairwise(fill(0.2, 3, 3) => [0.1], K => [0.3, 0.2])),
        K -> Recurrence(Pairwise(dense8..., K => [0.3, 0.2])),
    )
    sparse_of(K, nz) = SparseMatrixCSC(3, 3, K.colptr, K.rowval, nz)
    @testset "pattern $i, op $j, $T steps" for (i, K) in enumerate(patterns),
            (j, op) in enumerate(ops), T in (1, 40)
        h, R = ones(3, 2), 0.9 .+ 0.1 .* cos.((1:3) .+ (1:T)')
        W = sin.((1:3) .* (1:T)')
        f(r) = sum(W .* NoAdjoint(r)(R; history = h))
        ref = ForwardDiff.gradient(nz -> f(op(sparse_of(K, nz))), copy(K.nzval))
        dr = Enzyme.gradient(mode, Enzyme.Const(f), op(K))[1]
        dK = j == 1 ? dr.coupling : last(dr.kernel.couplings)
        @test dK.nzval ≈ ref
    end
    # The history joined in front of the output, by coupling and by route.
    @testset "joined, op $j" for (j, op) in enumerate(ops[1:2])
        K, h, R = first(patterns), ones(3, 2), fill(0.9, 3, 10)
        fp = r -> sum(abs2, hcat(h, NoAdjoint(r)(R; history = h)))
        ref = ForwardDiff.gradient(
            nz -> fp(op(sparse_of(K, nz))), copy(K.nzval)
        )
        dr = Enzyme.gradient(mode, Enzyme.Const(fp), op(K))[1]
        dK = j == 1 ? dr.coupling : last(dr.kernel.couplings)
        @test dK.nzval ≈ ref
    end
    # A constant coupling with the gain and history active, over a resumed
    # call, so the cotangent reaches the buffer through the coupling. Its
    # data is bound in a `let`, as the closures in the loop above capture
    # only loop variables: read as test-item globals, the call is not
    # inferred and Enzyme cannot type it.
    fs = let K = first(patterns), dense8 = dense8
        function (θ)
            R, h = reshape(θ[1:120], 3, 40), reshape(θ[121:126], 3, 2)
            r = NoAdjoint(Recurrence(Pairwise(dense8..., K => [0.3, 0.2])))
            y1, s = r(
                R[:, 1:20]; history = h, record = ComposableRecurrences.Resume()
            )
            y2 = r(R; state = s)
            return sum(abs2, y1) + sum(abs2, y2)
        end
    end
    θ = [vec(0.5 .+ 0.01 .* (1:120)); ones(6)]
    @test Enzyme.gradient(mode, Enzyme.Const(fs), θ)[1] ≈ ForwardDiff.gradient(
        fs, θ
    )
end

@testitem "Enzyme: a sparse route coupling's rule against a ForwardDiff Jacobian" tags = [:ad, :enzyme, :enzyme_reverse, :compat_floor] begin
    using ComposableRecurrences
    using SparseArrays
    import Enzyme, ForwardDiff
    using Enzyme: Const, Duplicated
    CR = ComposableRecurrences
    # A stored zero and an empty row, so every entry's place is checked.
    K = sparse(
        [1, 3, 1, 2, 3], [1, 1, 2, 3, 3], [0.5, 0.2, 0.0, 0.7, 0.4], 3, 3
    )
    n = nnz(K)
    z, w̄0 = [0.3, -1.2, 2.0], [1.0, -0.5, 0.25]
    Kof(nz) = SparseMatrixCSC(3, 3, K.colptr, K.rowval, nz)
    J = ForwardDiff.jacobian(θ -> Kof(θ[1:n]) * θ[(n + 1):end], [K.nzval; z])
    ref = J' * w̄0
    # The pressure written, and the cotangents of an active coupling and of `z`.
    function back(mode, Ka)
        w, w̄, z̄ = zeros(3), copy(w̄0), zeros(3)
        Enzyme.autodiff(
            mode, CR._route_forward!, Const, Ka, Duplicated(w, w̄),
            Duplicated(copy(z), z̄), Const(1)
        )
        return w, w̄, z̄
    end
    K̄ = Kof(zeros(n))
    w, w̄, z̄ = back(Enzyme.Reverse, Duplicated(K, K̄))
    @test w ≈ K * z
    @test iszero(w̄)
    @test z̄ ≈ ref[(n + 1):end]
    @test K̄.nzval ≈ ref[1:n]
    # A constant coupling, and one whose shadow is its primal under runtime
    # activity, give `z` its cotangent and leave the coupling as it was.
    nz0 = copy(K.nzval)
    for (mode, Ka) in (
            (Enzyme.Reverse, Const(K)),
            (Enzyme.set_runtime_activity(Enzyme.Reverse), Duplicated(K, K)),
        )
        _, w̄c, z̄c = back(mode, Ka)
        @test iszero(w̄c)
        @test z̄c ≈ ref[(n + 1):end]
        @test K.nzval == nz0
    end
    # An active coupling with a constant `z` gets its cotangent alone.
    w, w̄ = zeros(3), copy(w̄0)
    K̄ = Kof(zeros(n))
    Enzyme.autodiff(
        Enzyme.Reverse, CR._route_forward!, Const, Duplicated(K, K̄),
        Duplicated(w, w̄), Const(copy(z)), Const(1)
    )
    @test w ≈ K * z
    @test iszero(w̄)
    @test K̄.nzval ≈ ref[1:n]
end

@testitem "Enzyme: a scalar operator field gets its cotangent" tags = [:ad, :enzyme, :enzyme_reverse] begin
    using ComposableRecurrences
    using LinearAlgebra
    import Enzyme
    h, R = ones(3, 2), ones(3, 5)
    f(r) = sum(r(R; history = h))
    fλ(λ) = f(Recurrence([0.3, 0.2]; coupling = λ * I))
    ḡ = Enzyme.gradient(
        Enzyme.set_runtime_activity(Enzyme.Reverse), Enzyme.Const(f),
        Recurrence([0.3, 0.2]; coupling = 0.7I)
    )[1]
    @test ḡ.coupling.λ ≈ (fλ(0.7001) - fλ(0.6999)) / 0.0002 rtol = 1.0e-6
end

# Tagged `compat_floor`, so the Threads workflow runs it on Julia 1.12.
@testitem "Enzyme reverse: a scalar modifier field next to an array-field modifier" tags = [:ad, :enzyme, :enzyme_reverse, :compat_floor] begin
    using ComposableRecurrences
    using ComposableRecurrences: ComposableRecurrences as CR
    import Enzyme, ForwardDiff
    mode = Enzyme.set_runtime_activity(Enzyme.Reverse)
    # Local variables, so the losses are closures with typed fields.
    let W = [cos(a * t) for a in 1:3, t in 1:8], h = ones(3, 2),
            R = 1.0 .+ 0.05 .* [sin(a + t) for a in 1:3, t in 1:8],
            pool = PerStratum([60.0, 90.0, 70.0])

        mods(b) = (CR.Depletion(pool, CR.Floor()), CR.Transform(+, b))
        op(b) = Recurrence([0.3, 0.2]; modifiers = mods(b))
        ws(r) = r(R; history = h, stop = 4, record = CR.Resume())
        # The operator built from `b` inside the loss.
        for f in (
                b -> sum(W .* op(b[1])(R; history = h)),
                b -> sum(W[:, 1:4] .* ws(op(b[1]))[1]),
            )
            @test Enzyme.gradient(mode, Enzyme.Const(f), [0.5])[1] ≈
                ForwardDiff.gradient(f, [0.5])
        end
        # The operator as the differentiated argument.
        for f in (
                r -> sum(W .* r(R; history = h)),
                r -> sum(abs2, ws(r)[2].history),
                r -> sum(W[:, 1:4] .* r(R; state = ws(r)[2])),
            )
            ḡ = Enzyme.gradient(mode, Enzyme.Const(f), op(0.5))[1]
            @test ḡ.modifiers[2].θ ≈ ForwardDiff.derivative(b -> f(op(b)), 0.5)
        end
        # Fixed scalar fields with only the input active.
        g(Rx) = sum(W .* op(0.5)(Rx; history = h))
        @test Enzyme.gradient(
            mode, Enzyme.Const(g), R
        )[1] ≈ ForwardDiff.gradient(g, R)
    end
end

# Guards the gradient of a scalar field of an operator built by a call Enzyme
# cannot infer, here a `Depletion` inside a `NoAdjoint` called through a
# global that is not constant. Tagged `compat_floor`, so the Threads workflow
# runs it on Julia 1.12.
@testitem "Enzyme reverse keeps a Depletion scalar's gradient through an uninferred NoAdjoint" tags = [:ad, :enzyme, :enzyme_reverse, :compat_floor] begin
    using ComposableRecurrences
    using ComposableRecurrences: ComposableRecurrences as CR, NoAdjoint
    import Enzyme, ForwardDiff
    wrap = NoAdjoint
    W = [cos(a * t) for a in 1:3, t in 1:12]
    h = ones(3, 4)
    R = exp.(0.3 .+ [0.1 * sin(a + t) for a in 1:3, t in 1:12])
    g = exp.(-0.4 .* (1:4)) ./ sum(exp.(-0.4 .* (1:4)))
    f(θ) = sum(
        W .* log.(
            wrap(Recurrence(g; modifiers = (CR.Depletion(θ[1]),)))(
                R; history = h
            )
        )
    )
    mode = Enzyme.set_runtime_activity(Enzyme.Reverse)
    ḡ = Enzyme.gradient(mode, Enzyme.Const(f), [80.0])[1]
    ref = ForwardDiff.gradient(f, [80.0])
    @test ḡ ≈ ref
end

@testitem "A protected pool in Float32 keeps Float32 gradients" tags = [:ad, :forwarddiff, :mooncake, :mooncake_reverse, :mooncake_forward, :enzyme, :enzyme_reverse, :enzyme_forward] setup = [JobBackends] begin
    using ADFixtures
    using ADTypes: AutoForwardDiff,
        AutoMooncake,
        AutoMooncakeForward,
        AutoEnzyme
    using DifferentiationInterface: value_and_gradient
    import Enzyme, ForwardDiff, Mooncake
    # The registry's scenario and twin, whose gradients the registry items
    # already check against ForwardDiff; their own functions, so a backend
    # compiles each once for both items. Only the element types are new here.
    names = (
        "Recurrence protected pool in Float32",
        "NoAdjoint Recurrence protected pool in Float32",
    )
    scens = filter(
        s -> s.name in names,
        ADFixtures.scenarios(; precision = :single, dynamic = true)
    )
    @test length(scens) == length(names)
    backends = job_backends(
        :forwarddiff => AutoForwardDiff(),
        :mooncake_reverse => AutoMooncake(; config = nothing),
        :mooncake_forward => AutoMooncakeForward(; config = nothing),
        :enzyme_reverse => AutoEnzyme(;
            mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
            function_annotation = Enzyme.Const
        ),
        :enzyme_forward => AutoEnzyme(;
            mode = Enzyme.set_runtime_activity(Enzyme.Forward),
            function_annotation = Enzyme.Const
        ),
    )
    for s in scens
        θ = s.x
        @test eltype(θ) == Float32
        _, ref = value_and_gradient(s.f, AutoForwardDiff(), Float64.(θ))
        for backend in backends
            y, ∇ = value_and_gradient(s.f, backend, θ)
            @test y isa Float32
            @test eltype(∇) == Float32
            @test ∇ ≈ ref rtol = 1.0e-3
        end
    end
end

@testitem "Conserving dense movement through both rules" tags = [:ad, :mooncake, :mooncake_reverse, :enzyme, :enzyme_reverse] setup = [JobBackends] begin
    using ComposableRecurrences
    using ComposableRecurrences: ComposableRecurrences as CR
    using ADTypes: AutoMooncake, AutoEnzyme, AutoForwardDiff
    using DifferentiationInterface: gradient
    import Enzyme, ForwardDiff, Mooncake
    # The kernel and the intensity are the parameters, so the dense
    # movement matrix's columns sum to one at every input and the
    # conserving (`leak = false`) path runs with its column check.
    h, R = ones(3, 2), 1 .+ 0.1 .* reshape(1:18, 3, 6)
    W = cos.(reshape(1:18, 3, 6))
    function f(θ)
        K, ε = reshape(θ[1:9], 3, 3), θ[10:12]
        r = Recurrence(
            [0.3, 0.2]; coupling = [0.5 0.1 0.0; 0.0 0.6 0.1; 0.1 0.0 0.5],
            modifiers = (
                CR.Redistribute(K, ε),
                CR.Depletion(PerStratum(fill(40.0, 3))),
            )
        )
        return sum(W .* r(R; history = h))
    end
    θ = [0.0, 0.6, 0.4, 0.3, 0.0, 0.7, 0.5, 0.5, 0.0, 0.2, 0.3, 0.1]
    ref = gradient(f, AutoForwardDiff(), θ)
    for backend in job_backends(
            :mooncake_reverse => AutoMooncake(; config = nothing),
            :enzyme_reverse => AutoEnzyme(;
                mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
                function_annotation = Enzyme.Const
            ),
        )
        n0 = CR._PULLBACK_CALLS[]
        @test gradient(f, backend, θ) ≈ ref
        @test CR._PULLBACK_CALLS[] > n0
    end
end

@testitem "Movement read from recent outputs with an active scale" tags = [:ad, :enzyme, :enzyme_reverse] begin
    using ComposableRecurrences
    using ComposableRecurrences: Derived
    using ComposableRecurrences: ComposableRecurrences as CR
    using ADTypes: AutoEnzyme, AutoForwardDiff
    using DifferentiationInterface: gradient
    import Enzyme, ForwardDiff
    # The scale of the intensity is a parameter, so its gradient flows
    # through the intensity held by the movement as well as through the
    # outputs the intensity reads. The data are bound in a `let` so `f`
    # is inferred; the next item builds the same model from uninferred code.
    f = let g = exp.(-0.4 .* (1:4)) ./ sum(exp.(-0.4 .* (1:4))),
            pop = [60.0, 90.0, 70.0], h = fill(5.0, 3, 4),
            R = exp.(0.1 .* sin.((1:3) .+ (1:12)')), W = cos.((1:3) .* (1:12)')
        function (θ)
            K, κ = reshape(θ[1:9], 3, 3), θ[10]
            ε = Derived(x -> 0.2 * tanh(x), κ * CR.Recent(3))
            mods = (
                CR.Redistribute(K, ε),
                CR.Depletion(PerStratum(pop)),
            )
            y = Recurrence(g; modifiers = mods)(R; history = h)
            return sum(W .* log.(y))
        end
    end
    θ = [0.0, 0.6, 0.4, 0.5, 0.0, 0.5, 0.2, 0.3, 0.0, 0.05]
    ref = gradient(f, AutoForwardDiff(), θ)
    backend = AutoEnzyme(;
        mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
        function_annotation = Enzyme.Const
    )
    n0 = CR._PULLBACK_CALLS[]
    @test gradient(f, backend, θ) ≈ ref
    @test CR._PULLBACK_CALLS[] > n0
    @test ref[10] != 0
end

@testitem "Movement read from recent outputs, built from uninferred code" tags = [:ad, :enzyme, :enzyme_reverse, :compat_floor] begin
    using ComposableRecurrences
    using ComposableRecurrences: Derived, Recent
    using ComposableRecurrences: ComposableRecurrences as CR
    using ADTypes: AutoEnzyme, AutoForwardDiff
    using DifferentiationInterface: gradient
    import Enzyme, ForwardDiff
    # The kernel is hidden from inference, so `Redistribute(K, ε)` is called
    # dynamically with the intensity. Enzyme reverse finds no shadow for a
    # value that holds a scalar parameter beside an integer array when it
    # passes through a dynamic call, so `Recent(n)` holds no weight array.
    f = let g = exp.(-0.4 .* (1:4)) ./ sum(exp.(-0.4 .* (1:4))),
            pop = [60.0, 90.0, 70.0], h = fill(5.0, 3, 4),
            R = exp.(0.1 .* sin.((1:3) .+ (1:12)')), W = cos.((1:3) .* (1:12)')
        function (θ)
            K = Base.inferencebarrier(reshape(θ[1:9], 3, 3))
            ε = Derived(x -> 0.2 * tanh(x), θ[10] * CR.Recent(3))
            mods = (
                CR.Redistribute(K, ε),
                CR.Depletion(PerStratum(pop)),
            )
            y = Recurrence(g; modifiers = mods)(R; history = h)
            return sum(W .* log.(y))
        end
    end
    θ = [0.0, 0.6, 0.4, 0.5, 0.0, 0.5, 0.2, 0.3, 0.0, 0.05]
    ref = gradient(f, AutoForwardDiff(), θ)
    backend = AutoEnzyme(;
        mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
        function_annotation = Enzyme.Const
    )
    n0 = CR._PULLBACK_CALLS[]
    ḡ = gradient(f, backend, θ)
    @test ḡ ≈ ref
    @test CR._PULLBACK_CALLS[] > n0
    @test ref[10] != 0
end

@testitem "Sparse Redistribute matrix through both rules" tags = [:ad, :mooncake, :mooncake_reverse, :enzyme, :enzyme_reverse] setup = [JobBackends] begin
    using ComposableRecurrences
    using ComposableRecurrences: ComposableRecurrences as CR
    using ADTypes: AutoMooncake, AutoEnzyme, AutoForwardDiff
    using DifferentiationInterface: gradient
    using SparseArrays
    import Enzyme, ForwardDiff, Mooncake
    # Columns summing to one, with the diagonal stored.
    # Constants, so the loss infers.
    const M = sparse([0.8 0.2 0.0; 0.1 0.8 0.3; 0.1 0.0 0.7])
    const h, R = ones(3, 2), 1 .+ 0.1 .* reshape(1:18, 3, 6)
    const W = cos.(reshape(1:18, 3, 6))
    function f(θ)
        Mθ = SparseMatrixCSC(3, 3, M.colptr, M.rowval, θ)
        r = Recurrence(
            [0.3, 0.2]; coupling = [0.5 0.1 0.0; 0.0 0.6 0.1; 0.1 0.0 0.5],
            modifiers = (
                CR.Redistribute(Mθ), CR.Depletion(PerStratum(fill(40.0, 3))),
            )
        )
        return sum(W .* r(R; history = h))
    end
    θ = copy(M.nzval)
    ref = gradient(f, AutoForwardDiff(), θ)
    for backend in job_backends(
            :mooncake_reverse => AutoMooncake(; config = nothing),
            :enzyme_reverse => AutoEnzyme(;
                mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
                function_annotation = Enzyme.Const
            ),
        )
        n0 = CR._PULLBACK_CALLS[]
        @test gradient(f, backend, θ) ≈ ref
        @test CR._PULLBACK_CALLS[] > n0
    end
end

@testitem "Rule gradients survive inputs mutated after the call" tags = [:ad, :mooncake, :mooncake_reverse, :enzyme, :enzyme_reverse] setup = [JobBackends] begin
    using ComposableRecurrences
    using SparseArrays: SparseMatrixCSC
    using ADTypes: AutoMooncake, AutoEnzyme, AutoForwardDiff
    using DifferentiationInterface: gradient
    import Enzyme, ForwardDiff, Mooncake
    # Constants, so each loss captures concrete types.
    const g, W = [0.3, 0.2], sin.(1:6)
    # The gain and history are overwritten after the operator has run.
    function f(θ)
        R, h = θ[1:6] .* 1, θ[7:8] .* 1
        y = Recurrence(g)(R; history = h)
        R .= 2 .* R
        h .= 0
        return sum(W .* y)
    end
    # The kernel is overwritten after the call and after `pressure`; a
    # single series reads it through a view.
    const x, hx = [1.1, 0.9, 1.2, 1.0], [1.0, 2.0, 0.5]
    function kernel(θ)
        k = θ[1:3]
        y = Recurrence(k)(x; history = hx)
        k .= 0
        return sum(abs2, y)
    end
    function kernel_pressure(θ)
        k = θ[1:3]
        q = ComposableRecurrences.pressure(Recurrence(k), x; history = hx)
        k .= 0
        return sum(abs2, q)
    end
    # A one-lag recurrence, which runs as a scan, with the gain an array or a
    # view, and with its history joined in front.
    function scan(θ)
        R = θ[1:6] .* 1
        y = Recurrence([0.3])(R; history = θ[7:7])
        R .= 2 .* R
        return sum(W .* y)
    end
    function scan_view(θ)
        buf = θ[1:6] .* 1
        y = Recurrence([0.3])(view(buf, 1:6); history = θ[7:7])
        buf .= 0
        return sum(W .* y)
    end
    function scan_joined(θ)
        R, a, h = θ[1:6] .* 1, θ[1:6] .* 2, θ[7:7] .* 1
        y = Recurrence([0.3])(R; add = a, history = h, include_history = true)
        foreach(v -> v .= 0, (R, a, h))
        return sum(abs2, y)
    end
    # A gain and an add input given as parameters.
    function wrapped(θ)
        R = θ[1:2] .* 1
        y = Recurrence(g)(PerStratum(R); history = ones(2, 2), stop = 4)
        R .= 0
        return sum(abs2, y)
    end
    function derived(θ)
        R, a = θ[1:6] .* 1, θ[1:6] .* 1
        input(v) = ComposableRecurrences.Derived(exp, TimeVarying(v))
        y = Recurrence(g)(input(R); add = input(a), history = hx, stop = 6)
        R .= 0
        a .= 0
        return sum(W .* y)
    end
    # A convolution's kernel and input, and a chain of delays' masses.
    function convolved(θ)
        k, v = θ[1:3] .* 1, θ[3:8] .* 1
        y = Convolution(k)(v)
        k .= 0
        v .= 0
        return sum(W .* y)
    end
    function masses(θ)
        a, b, c = θ[1:3] .* 1, θ[4:6] .* 1, zeros(eltype(θ), 5)
        ComposableRecurrences._convolve_masses!(c, a, b)
        a .= 0
        b .= 0
        return sum(W[1:5] .* c)
    end
    # A sparse route's values, without the operator's rule.
    function route(θ)
        nz = θ[1:3] .* 1
        K = SparseMatrixCSC(2, 2, [1, 3, 4], [1, 2, 2], nz)
        r = Recurrence(Pairwise([0.5 0.1; 0.2 0.4] => g, K => g))
        y = ComposableRecurrences.NoAdjoint(r)(
            ones(2, 4); history = ones(2, 2)
        )
        nz .= 0
        return sum(abs2, y)
    end
    θ = [1.1, 0.9, 1.2, 1.0, 0.8, 1.3, 1.0, 2.0]
    mooncake = AutoMooncake(; config = nothing)
    enzyme(mode) = AutoEnzyme(; mode, function_annotation = Enzyme.Const)
    runtime = enzyme(Enzyme.set_runtime_activity(Enzyme.Reverse))
    for backend in job_backends(
                :mooncake_reverse => mooncake, :enzyme_reverse => runtime,
                :enzyme_reverse => enzyme(Enzyme.Reverse),
            ),
            fn in (
                f, kernel, scan, scan_view, scan_joined, wrapped, derived,
                convolved, masses,
            )
        @test gradient(fn, backend, θ) ≈ gradient(fn, AutoForwardDiff(), θ)
    end
    # Enzyme's default mode refuses these losses: package code outside the
    # rules mixes constant and active arrays, which needs runtime activity.
    for backend in job_backends(
                :mooncake_reverse => mooncake, :enzyme_reverse => runtime
            ),
            fn in (kernel_pressure, route)
        @test gradient(fn, backend, θ) ≈ gradient(fn, AutoForwardDiff(), θ)
    end
end

@testitem "Rule gradients survive an operator's arrays overwritten after the call" tags = [:ad, :mooncake, :mooncake_reverse, :enzyme, :enzyme_reverse] setup = [JobBackends] begin
    using ComposableRecurrences
    using ComposableRecurrences: ComposableRecurrences as CR
    using ADTypes: AutoMooncake, AutoEnzyme, AutoForwardDiff
    using DifferentiationInterface: gradient
    using LinearAlgebra: Diagonal
    import Enzyme, ForwardDiff, Mooncake
    # The reverse pass reads the coupling's and the modifiers' arrays, so
    # an array the loss overwrites after the call must reach it unchanged:
    # a `Diagonal`, whose array `Enzyme` does not mark as overwritten, a
    # dense coupling, wrapped as the fixtures wrap it and nested, and a pool.
    # Constants, so each loss captures concrete types.
    const x = [1.1 0.9 1.2 1.0; 0.8 1.3 1.0 0.7]
    const h = [1.0 2.0; 0.5 1.5]
    const g = [0.3, 0.2]
    function diagonal(θ)
        d = θ[1:2]
        y = Recurrence(g; coupling = Diagonal(d))(x; history = h)
        d .= 0
        return sum(abs2, y)
    end
    function dense(θ)
        K = reshape(θ[1:4], 2, 2)
        y = Recurrence(g; coupling = K)(x; history = h)
        K .= 0
        return sum(abs2, y)
    end
    function dense_view(θ)
        buf = θ[1:4] .* 1
        y = Recurrence(g; coupling = reshape(view(buf, 1:4), 2, 2))(
            x; history = h
        )
        buf .= 0
        return sum(abs2, y)
    end
    function nested(θ)
        buf = θ[1:6] .* 1
        K = view(reshape(view(buf, 1:6), 2, 3), :, 1:2)
        y = Recurrence(g; coupling = K)(x; history = h)
        buf .= 0
        return sum(abs2, y)
    end
    function transposed(θ)
        K = reshape(θ[1:4], 2, 2)
        y = Recurrence(g; coupling = transpose(K))(x; history = h)
        K .= 0
        return sum(abs2, y)
    end
    function pool(θ)
        N = θ[1:2] .* 10
        m = CR.Depletion(CR.PerStratum(N))
        y = Recurrence(g; modifiers = (m,))(x; history = h)
        N .= 1
        return sum(abs2, y)
    end
    θ = [1.1, 0.9, 0.2, 0.8, 0.3, 0.4]
    for backend in job_backends(
                :mooncake_reverse => AutoMooncake(; config = nothing),
                :enzyme_reverse => AutoEnzyme(;
                    mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
                    function_annotation = Enzyme.Const
                ),
                :enzyme_reverse => AutoEnzyme(;
                    mode = Enzyme.Reverse, function_annotation = Enzyme.Const
                ),
            ),
            f in (diagonal, dense, dense_view, nested, transposed, pool)
        @test gradient(f, backend, θ) ≈ gradient(f, AutoForwardDiff(), θ)
    end
end

@testitem "A pool held in a view gets its gradient" tags = [:ad, :mooncake, :mooncake_reverse, :enzyme, :enzyme_reverse] setup = [JobBackends] begin
    using ComposableRecurrences
    using ComposableRecurrences: ComposableRecurrences as CR
    using ADTypes: AutoMooncake, AutoEnzyme, AutoForwardDiff
    using DifferentiationInterface: gradient
    import Enzyme, ForwardDiff, Mooncake
    # A whole-step modifier with no pullback and a float-array field: routed
    # to plain AD, which must still give the pool its gradient.
    struct PoolDep{P}
        pop::P
    end
    CR.forward!(m::PoolDep, ::CR.Init, s, history) = (s .= m.pop; nothing)
    function CR.forward!(m::PoolDep, ::CR.Step, v, s, t)
        for k in eachindex(v, s)
            v′ = max(s[k] / m.pop[k], 1.0e-6) * v[k]
            v[k], s[k] = v′, s[k] - v′
        end
        return nothing
    end
    W = cos.(reshape(1:18, 3, 6))
    function f(θ)
        pop = view(exp.(θ) .* 50, 1:3)
        r = Recurrence([0.3, 0.2]; modifiers = (PoolDep(pop),))
        s = r(ones(3, 6); history = ones(3, 2))
        r2 = Recurrence(
            [0.3, 0.2]; modifiers = (CR.Depletion(PerStratum(pop)),)
        )
        return sum(W .* s) + sum(W .* r2(ones(3, 6); history = ones(3, 2)))
    end
    θ = [0.1, 0.2, 0.3]
    ref = gradient(f, AutoForwardDiff(), θ)
    @test all(!iszero, ref)
    for backend in job_backends(
            :mooncake_reverse => AutoMooncake(; config = nothing),
            :enzyme_reverse => AutoEnzyme(;
                mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
                function_annotation = Enzyme.Const
            ),
        )
        @test gradient(f, backend, θ) ≈ ref
    end
end

@testitem "Empty protected pools: rules match ForwardDiff" tags = [:ad, :mooncake, :mooncake_reverse, :enzyme, :enzyme_reverse] setup = [JobBackends] begin
    using ComposableRecurrences
    using ComposableRecurrences: ComposableRecurrences as CR
    using ADTypes: AutoMooncake, AutoEnzyme, AutoForwardDiff
    using DifferentiationInterface: gradient
    import Enzyme, ForwardDiff, Mooncake
    # Both pools start empty with sizes set by parameters, so the combined
    # pool is zero with a non-zero ForwardDiff tangent at every step.
    W = collect(range(0.5, 1.5; length = 6))
    function f(θ)
        d = CR.Depletion(
            100.0, CR.Hazard(; weights = (S = 1, V = θ[2])); pools = (
                S = θ[1], V = θ[3],
            )
        )
        r = Recurrence([0.3, 0.5, 0.2]; modifiers = (d,))
        return sum(W .* r(fill(2.0, 6); history = [5.0]))
    end
    θ = [0.0, 0.3, 0.0]
    ref = gradient(f, AutoForwardDiff(), θ)
    @test all(isfinite, ref)
    for backend in job_backends(
            :mooncake_reverse => AutoMooncake(; config = nothing),
            :enzyme_reverse => AutoEnzyme(;
                mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
                function_annotation = Enzyme.Const
            ),
        )
        @test gradient(f, backend, θ) ≈ ref
    end
end

@testitem "Empty pools with removals or a dual population: rules match ForwardDiff" tags = [:ad, :mooncake, :mooncake_reverse, :enzyme, :enzyme_reverse] setup = [JobBackends] begin
    using ComposableRecurrences
    using ComposableRecurrences: ComposableRecurrences as CR
    using ADTypes: AutoMooncake, AutoEnzyme, AutoForwardDiff
    using DifferentiationInterface: gradient
    import Enzyme, ForwardDiff, Mooncake
    W = collect(range(0.5, 1.5; length = 6))
    function total(d)
        r = Recurrence([0.3, 0.5, 0.2]; modifiers = (d,))
        return sum(W .* r(fill(2.0, 6); history = [5.0]))
    end
    # A seeded pool emptied by removals: with all-or-nothing protection the
    # pool stays at zero with a tangent from `σ`, a tie in the removal.
    by_removals(θ) = total(
        CR.Depletion(
            100.0, CR.Hazard(; weights = (S = 1, V = θ[3])),
            CR.Flow(1 => 2, TimeVarying(fill(θ[2], 6)); form = CR.Truncate());
            pools = (S = θ[1], V = nothing)
        )
    )
    # An empty pool with a dual population and an integer heterogeneity,
    # alone and with a protected pool.
    by_population(θ) = total(
        CR.Depletion(θ[1], CR.Hazard(2); pools = (S = θ[2],))
    )
    by_protected(θ) = total(
        CR.Depletion(
            θ[1], CR.Hazard(; weights = (S = 1, V = θ[3]));
            pools = (S = θ[2], V = nothing)
        )
    )
    # A differentiated heterogeneity at an empty pool.
    by_heterogeneity(θ) = total(
        CR.Depletion(100.0, CR.Hazard(θ[1]); pools = (S = θ[2],))
    )
    cases = (
        (by_removals, [3.0, 4.0, 0.0]), (by_population, [100.0, 0.0]),
        (by_protected, [100.0, 0.0, 0.3]), (by_heterogeneity, [1.0, 0.0]),
    )
    for (f, θ) in cases
        ref = gradient(f, AutoForwardDiff(), θ)
        @test all(isfinite, ref)
        for backend in job_backends(
                :mooncake_reverse => AutoMooncake(; config = nothing),
                :enzyme_reverse => AutoEnzyme(;
                    mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
                    function_annotation = Enzyme.Const
                ),
            )
            @test gradient(f, backend, θ) ≈ ref
        end
    end
end

@testitem "Empty and seeded pools: forward modes match ForwardDiff" tags = [:ad, :mooncake, :mooncake_forward, :enzyme, :enzyme_forward] setup = [JobBackends] begin
    using ComposableRecurrences
    using ComposableRecurrences: ComposableRecurrences as CR
    using ADTypes: AutoMooncakeForward, AutoEnzyme, AutoForwardDiff
    using DifferentiationInterface: gradient
    import Enzyme, ForwardDiff, Mooncake
    # Forward modes differentiate the step itself, so the pool power at an
    # empty pool must not give the exponent a `log(0)` tangent.
    W = collect(range(0.5, 1.5; length = 6))
    function f(θ)
        d = CR.Depletion(100.0, CR.Hazard(θ[1]); pools = (S = θ[2],))
        r = Recurrence([0.3, 0.5, 0.2]; modifiers = (d,))
        return sum(W .* r(fill(2.0, 6); history = [5.0]))
    end
    backends = job_backends(
        :mooncake_forward => AutoMooncakeForward(),
        :enzyme_forward => AutoEnzyme(;
            mode = Enzyme.set_runtime_activity(Enzyme.Forward),
            function_annotation = Enzyme.Const
        ),
    )
    for θ in ([1.0, 0.0], [2.0, 0.0], [1.0, 30.0], [1.5, 30.0])
        ref = gradient(f, AutoForwardDiff(), θ)
        @test all(isfinite, ref)
        for backend in backends
            @test gradient(f, backend, θ) ≈ ref
        end
    end
end

@testitem "Mooncake tangent layout the rule reads (canary)" tags = [:ad, :mooncake, :mooncake_reverse] begin
    import Mooncake
    using SparseArrays, LinearAlgebra
    # The Mooncake rule reads struct fdata through `.data`, a view's parent
    # tangent through `.data.parent` and scalar fields as rdata. A Mooncake
    # release that changes these breaks the rule; this fails first.
    fd(x) = Mooncake.fdata(Mooncake.zero_tangent(x))
    @test fd(view(ones(4), 1:2)).data.parent isa Vector{Float64}
    @test fd(reshape(view(ones(4), 1:4), 2, 2)).data.parent.data.parent isa
        Vector{Float64}
    @test fd(sparse([1.0 0.0; 0.0 1.0])).data.nzval isa Vector{Float64}
    @test fd(Diagonal(ones(2))).data.diag isa Vector{Float64}
    @test fd((; a = ones(2), b = 1.0)) isa NamedTuple
    @test Mooncake.rdata_type(
        Mooncake.tangent_type(typeof(0.5I))
    ) !== Mooncake.NoRData
    @test Mooncake.rdata_type(
        Mooncake.tangent_type(Vector{Float64})
    ) === Mooncake.NoRData
end

@testsnippet FoldedTraces begin
    using ComposableRecurrences
    const CR = ComposableRecurrences
    const S = 5
    const T = 8
    const g = [0.5, 0.3, 0.2]
    const h = [1.0 + 0.1 * k + 0.05 * j for k in 1:S, j in 1:3]
    const K = [p == q ? 0.0 : 0.02 * (p + q) for p in 1:S, q in 1:S]
    const groups = [1:2, [3, 5], 4:4]
    # An import pattern, zero within each group.
    const P = [
        0.0 0.0 0.3 0.2 0.1
        0.0 0.0 0.1 0.4 0.2
        0.5 0.2 0.0 0.3 0.0
        0.1 0.1 0.2 0.0 0.3
        0.4 0.3 0.0 0.1 0.0
    ]
    const W = reshape(sin.(1:(S * T)), S, T)
    rates(θ) = reshape(θ[1:(S * T)], S, T)
    weigh(x) = sum(sin.(1:length(x)) .* vec(x))
    # Redistribute's trace, its arrivals, beside a Depletion whose trace the
    # loss does not read.
    function arrivals(θ; both = false)
        m = (
            CR.Redistribute(K, θ[end]),
            CR.Depletion(CR.PerStratum(fill(50.0, S))),
        )
        (; y, trace) = Recurrence(g; modifiers = m)(
            rates(θ); history = h, record = CR.Trace()
        )
        a = weigh(first(trace))
        return both ? a + sum(W .* y) : a
    end
    # Allocate with imports, whose state is longer than the strata and
    # whose trace holds the imports after it, as named rows.
    function allocated(θ)
        m = CR.Allocate(groups, θ[end]; imports = (0.2, P))
        (; y, trace) = Recurrence(g; modifiers = (m,))(
            rates(θ); history = h, record = CR.Trace()
        )
        return sum(W .* y) + weigh(vcat(values(only(trace))...))
    end
    # Depletion's trace alone, so Redistribute's trace has a zero
    # cotangent and Depletion's takes the general pullback.
    function depleted(θ)
        m = (
            CR.Redistribute(K, θ[end]),
            CR.Depletion(CR.PerStratum(fill(50.0, S))),
        )
        (; trace) = Recurrence(g; modifiers = m)(
            rates(θ); history = h, record = CR.Trace()
        )
        return weigh(last(trace))
    end
    # A traced call whose loss reads only `y`, so the trace has no
    # cotangent.
    function output_only(θ)
        r = Recurrence(g; modifiers = (CR.Redistribute(K, θ[end]),))
        return sum(W .* r(rates(θ); history = h, record = CR.Trace()).y)
    end
    const θ0 = vcat(vec(1.0 .+ 0.1 .* sin.(1:(S * T))), 0.3)
end

@testitem "Trace: a state trace folded into its step, against ForwardDiff" tags = [:ad, :mooncake, :mooncake_reverse, :enzyme, :enzyme_reverse] setup = [JobBackends, FoldedTraces] begin
    using ADTypes: AutoEnzyme, AutoMooncake
    using DifferentiationInterface: gradient
    import Enzyme, ForwardDiff, Mooncake
    # Redistribute and Allocate fold their trace cotangent into the step's;
    # Depletion keeps the trace pullback, skipped when its cotangent is
    # zero. Runtime activity covers Enzyme's shared mode, where an unread
    # trace's mirror is `nothing`.
    @test CR._trace_is_state(CR.Redistribute(K, 0.3))
    @test !CR._trace_is_state(CR.Depletion(50.0))
    losses = (
        arrivals, θ -> arrivals(θ; both = true), allocated, depleted,
        output_only,
    )
    for backend in job_backends(
                :mooncake_reverse => AutoMooncake(; config = nothing),
                :enzyme_reverse => AutoEnzyme(;
                    mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
                    function_annotation = Enzyme.Const
                ),
            ),
            f in losses
        @test gradient(f, backend, θ0) ≈ ForwardDiff.gradient(f, θ0)
    end
end

@testitem "Trace: a folded state trace gives the same gradient split across tasks" tags = [:ad, :executor, :mooncake, :mooncake_reverse] setup = [FoldedTraces] begin
    using ADTypes: AutoMooncake
    using Base.ScopedValues: with
    using DifferentiationInterface: gradient
    import Mooncake
    backend = AutoMooncake(; config = nothing)
    for f in (arrivals, allocated)
        serial = gradient(f, backend, θ0)
        split = with(CR.EXECUTOR => CR.Threaded(; min_work = 0, ntasks = 2)) do
            gradient(f, backend, θ0)
        end
        @test split ≈ serial
    end
end

# Tagged `allocations` so the Threads workflow, which runs without coverage,
# runs the count.
@testitem "Mooncake rule route folds at compile time (allocation guard)" tags = [:ad, :mooncake, :mooncake_reverse, :allocations] begin
    using ComposableRecurrences
    using ComposableRecurrences: ComposableRecurrences as CR
    using ADTypes: AutoMooncake
    using DifferentiationInterface: gradient!, prepare_gradient
    import Mooncake
    # A route that is not decided at compile time costs a dynamic dispatch
    # under Mooncake, which added about 330 allocations per gradient when it
    # regressed; folded, these cases allocate about 160 and 95.
    W = sin.(1:50)
    renewal(θ) = sum(
        W .* Recurrence(
            θ[1:5]; modifiers = (CR.Depletion(1.0e3; pools = (S = 995.0,)),)
        )(
            θ[6:55]; history = ones(5)
        )
    )
    delay(θ) = sum(W .* Convolution(θ[1:5])(θ[6:55]))
    backend = AutoMooncake(; config = nothing)
    # Coverage instrumentation allocates, so the count is checked only
    # without it.
    coverage = Base.JLOptions().code_coverage != 0
    for f in (renewal, delay)
        θ = [fill(0.2, 5); ones(50)]
        prep = prepare_gradient(f, backend, θ)
        grad = similar(θ)
        gradient!(f, grad, prep, backend, θ)
        @test (
            @allocations gradient!(f, grad, prep, backend, θ)
        ) < 300 skip = coverage
    end
end

@testitem "A plain convolution call takes the rule in the layout of its input" tags = [:ad, :mooncake, :mooncake_reverse, :enzyme, :enzyme_reverse] setup = [JobBackends] begin
    using ComposableRecurrences
    using ADTypes: AutoEnzyme, AutoMooncake
    using DifferentiationInterface: gradient
    import Enzyme, ForwardDiff, Mooncake
    using Random: Xoshiro
    rng = Xoshiro(43)
    S, T, L = 5, 40, 9
    x0, c0, W = rand(rng, S, T), rand(rng, L), randn(rng, S, T)
    g0, a0 = rand(rng, S, T), rand(rng, T)
    unpack(θ) = θ[1:L], reshape(θ[(L + 1):(L + S * T)], S, T)
    plain(θ) = sum(W .* Convolution(θ[1:L])(last(unpack(θ))))
    function scaled(θ)
        y = Convolution(θ[1:L])(last(unpack(θ)); gain = g0, add = a0)
        return sum(W .* y)
    end
    series(θ) = sum(W[1, :] .* Convolution(θ[1:L])(θ[(L + 1):(L + T)]))
    # The rule keeps the input itself, so an input that later code
    # overwrites must reach the reverse pass unchanged.
    function overwritten(θ)
        c, x = unpack(θ)
        y = Convolution(c)(x)
        x .= 0
        return sum(W .* y)
    end
    θ = vcat(c0, vec(x0))
    for backend in job_backends(
                :mooncake_reverse => AutoMooncake(; config = nothing),
                :enzyme_reverse => AutoEnzyme(;
                    mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
                    function_annotation = Enzyme.Const
                ),
            ),
            f in (plain, scaled, series, overwritten)
        @test gradient(f, backend, θ) ≈ ForwardDiff.gradient(f, θ)
    end
end

@testitem "Plain-AD note logs once when a reverse-mode backend differentiates" tags = [:ad, :mooncake, :mooncake_reverse, :enzyme, :enzyme_reverse] setup = [JobBackends] begin
    using ComposableRecurrences
    using ComposableRecurrences: ComposableRecurrences as CR
    using ADTypes: AutoMooncake, AutoEnzyme
    using DifferentiationInterface: gradient
    import Enzyme, Mooncake, ForwardDiff
    # Whole-step modifiers with `forward!` and no `pullback!`, so the
    # operator takes plain AD; one type per backend, as the note is logged
    # once per operator type.
    struct ScaleM
        a::Float64
    end
    struct ScaleE
        a::Float64
    end
    for M in (ScaleM, ScaleE)
        @eval function CR.forward!(m::$M, ::CR.Step, v, s, t)
            v .*= m.a
            return nothing
        end
    end
    for (M, backend) in job_backends(
            :mooncake_reverse => (ScaleM, AutoMooncake(; config = nothing)),
            :enzyme_reverse => (
                ScaleE,
                AutoEnzyme(;
                    mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
                    function_annotation = Enzyme.Const
                ),
            ),
        )
        f(θ) = sum(
            Recurrence([0.3, 0.2]; modifiers = (M(0.9),))(θ; history = ones(2))
        )
        θ = ones(4)
        # Differentiated, the operator notes the plain path once; building it
        # says nothing.
        empty!(CR._PLAIN_NOTED)
        g = @test_logs (
            :info, r"plain AD of the whole operator",
        ) match_mode = :any gradient(f, backend, θ)
        @test all(isfinite, g)
        @test_logs gradient(f, backend, θ)
    end
end

@testitem "A pure step takes the rule at any size, a coupling without a pullback plain AD" tags = [:ad, :mooncake, :mooncake_reverse, :enzyme, :enzyme_reverse] setup = [JobBackends] begin
    using ComposableRecurrences
    using ComposableRecurrences: ComposableRecurrences as CR, NoAdjoint
    using ADTypes: AutoMooncake, AutoEnzyme, AutoForwardDiff
    using DifferentiationInterface: gradient
    import Enzyme, ForwardDiff, Mooncake
    # Each backend with its place in a case's `fires`.
    backends = job_backends(
        :mooncake_reverse => (1, AutoMooncake(; config = nothing)),
        :enzyme_reverse => (
            2,
            AutoEnzyme(;
                mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
                function_annotation = Enzyme.Const
            ),
        ),
    )
    # A coupling without a pullback: the strata average, weighted by `a`.
    struct Blend{A}
        a::A
    end
    function CR.forward!(C::Blend, ::CR.Pressure, q, p, t)
        m = sum(p) / length(p)
        q .= (1 - C.a) .* p .+ C.a * m
        return nothing
    end
    # A pure step that reads a per-stratum parameter.
    struct Plain{K}
        κ::K
    end
    CR.step(::Plain, θ, v, s) = (v / (1 + v / θ.κ), s)
    CR.init(::Plain, θ, history) = 0
    blend(a, S) = [(1 - a) * (i == j) + a / S for i in 1:S, j in 1:S]
    function loss(w, θ, S)
        W = [cos(a * t) for a in 1:S, t in 1:6]
        r = Recurrence(
            [0.3, 0.2]; coupling = Blend(θ[1]),
            modifiers = (Plain(PerStratum(θ[2:(S + 1)])),)
        )
        return sum(W .* w(r)(fill(1.1, S, 6); history = ones(S, 2)))
    end
    # The same mixing as a matrix, which has its own pullback.
    function loss_matrix(w, θ, S)
        W = [cos(a * t) for a in 1:S, t in 1:6]
        r = Recurrence(
            [0.3, 0.2]; coupling = blend(θ[1], S),
            modifiers = (Plain(PerStratum(θ[2:(S + 1)])),)
        )
        return sum(W .* w(r)(fill(1.1, S, 6); history = ones(S, 2)))
    end
    # The pure step takes the rule at any number of strata; the coupling
    # without a pullback sends the operator to plain AD at any size.
    # `fires` holds the Mooncake and the Enzyme outcome.
    cases = (
        (loss_matrix, 3, (true, true)), (loss_matrix, 24, (true, true)),
        (loss_matrix, 48, (true, true)), (loss, 3, (false, false)),
    )
    # Where the rule does not fire on a backend the operator already takes
    # plain AD there, so its `NoAdjoint` would repeat that call.
    for (L, S, fires) in cases
        θ = [0.4; fill(5.0, S)]
        for w in (identity, NoAdjoint)
            f(θ) = L(w, θ, S)
            ref = gradient(f, AutoForwardDiff(), θ)
            for (i, backend) in backends
                w === NoAdjoint && !fires[i] && continue
                n0 = CR._PULLBACK_CALLS[]
                @test gradient(f, backend, θ) ≈ ref
                @test (CR._PULLBACK_CALLS[] > n0) == (
                    fires[i] && w === identity
                )
            end
        end
    end
end

# A loss whose parameter blocks infer lets Enzyme compile the operator's
# construction into the loss. A fixed exponent stored as a `Bool` field of
# `Depletion` then failed Enzyme's type analysis when the loss was compiled
# with coverage, as CI runs it. The loss and θ are the registry's
# vaccination scenario, unpacked without a closure.
@testitem "Enzyme: a type-stable loss through a protected pool" tags = [:ad, :enzyme, :enzyme_forward, :enzyme_reverse] setup = [JobBackends] begin
    using ComposableRecurrences, ADFixtures, ForwardDiff
    using ADFixtures: S, L, T, G0, K0, POP, WS
    import DifferentiationInterface as DI
    using Enzyme
    const CR = ComposableRecurrences
    scen = only(
        filter(
            s -> s.name == "Recurrence vaccination into a protected pool",
            ADFixtures.scenarios()
        )
    )
    function loss(w, θ)
        n = S * L + 2 * S * T
        logh = reshape(view(θ, 1:(S * L)), S, L)
        logR = reshape(view(θ, (S * L + 1):(S * L + S * T)), S, T)
        doses = reshape(view(θ, (S * L + S * T + 1):n), S, T)
        d = CR.Depletion(
            PerStratum(POP), CR.Hazard(; weights = (S = 1, V = θ[n + 1])),
            CR.Flow(
                1 => 2, TimeVarying(PerStratum(doses)); form = CR.Truncate()
            );
            pools = (:S, :V)
        )
        r = Recurrence(G0; coupling = K0, modifiers = (d,))
        return sum(WS .* log.(w(r)(exp.(logR); history = exp.(logh))))
    end
    θ = copy(scen.x)
    tag(e) = e.name == "Enzyme forward" ? :enzyme_forward : :enzyme_reverse
    enzyme = filter(
        e -> startswith(
            e.name, "Enzyme"
        ) && job_runs(tag(e)), ADFixtures.backends()
    )
    for w in (identity, CR.NoAdjoint)
        f(θ) = loss(w, θ)
        @test f(θ) ≈ scen.f(θ, map(c -> c.data, scen.contexts)...)
        ref = ForwardDiff.gradient(f, θ)
        for entry in enzyme
            @test DI.gradient(f, entry.backend, θ) ≈ ref
        end
    end
end

@testitem "Enzyme reverse: a constant ragged kernel takes no mirror" tags = [:ad, :enzyme, :enzyme_reverse] begin
    using ComposableRecurrences, ADTypes, Enzyme, ForwardDiff
    import DifferentiationInterface as DI
    CR = ComposableRecurrences
    # Columns held as given and closed over: under runtime activity their
    # shadow is the columns themselves, so the rule reads no kernel mirror
    # and only the input's gradient is formed.
    ks = [[0.5, 0.2], [0.3], [0.4, 0.1, 0.1], [0.6]]
    W = [0.5 + 0.1 * t for t in 1:4]
    x = [1.0, 2.0, 0.5, 1.5]
    b = AutoEnzyme(;
        mode = Enzyme.set_runtime_activity(
            Enzyme.Reverse
        ), function_annotation = Enzyme.Const
    )
    for I in (CR.Secondary(), CR.Primary())
        f(x) = sum(W .* Convolution(TimeVarying(ks, I))(x))
        CR._PULLBACK_CALLS[] = 0
        @test DI.gradient(f, b, x) ≈ ForwardDiff.gradient(f, x)
        @test CR._PULLBACK_CALLS[] > 0
    end
end

@testitem "Enzyme reverse: an unused output gives each active argument a zero cotangent" tags = [:ad, :enzyme, :enzyme_reverse, :compat_floor] begin
    using ComposableRecurrences
    using ComposableRecurrences: ComposableRecurrences as CR
    import Enzyme
    mode = Enzyme.set_runtime_activity(Enzyme.Reverse)
    # Each call's output is dropped, so Enzyme calls the rule with a `Const`
    # return; the active scalar still takes a zero cotangent from it, and
    # the gradient is that of `ρ^2` alone.
    @noinline unused(y) = nothing
    let x = [0.1, 0.2, 0.3]
        losses = (
            (ρ, x) -> (
                unused(Recurrence([1.0])(ρ; history = [0.5], add = x));
                ρ^2 + sum(x)
            ),
            (ρ, x) -> (
                unused(
                    Recurrence([0.5]; modifiers = (CR.Transform(+, ρ),))(
                        x; history = [0.5]
                    )
                );
                ρ^2 + sum(x)
            ),
            (ρ, x) -> (
                unused(Convolution([0.3, 0.2])(x; gain = ρ)); ρ^2 + sum(x)
            ),
            (ρ, x) -> (
                unused(
                    Recurrence([0.5]; modifiers = (CR.Depletion(1000 * ρ),))(
                        x; history = [0.5]
                    )
                );
                ρ^2 + sum(x)
            ),
        )
        for f in losses
            dx = zero(x)
            ((dρ, _),) = Enzyme.autodiff(
                mode, Enzyme.Const(f), Enzyme.Active, Enzyme.Active(0.7),
                Enzyme.Duplicated(x, dx)
            )
            @test dρ ≈ 1.4
            @test dx == ones(3)
        end
    end
end

@testitem "Enzyme reverse: the rule returns a typed tuple past 32 leaves" tags = [:ad, :enzyme, :enzyme_reverse] begin
    using ComposableRecurrences, ADTypes, Enzyme, ForwardDiff
    using ComposableRecurrences: Flow, Depletion, Hazard
    import DifferentiationInterface as DI
    CR = ComposableRecurrences
    ext = Base.get_extension(CR, :ComposableRecurrencesEnzymeExt)
    # `map` over a tuple of 32 or more entries does not infer; the rule's
    # own map does at any length, with a mirror that may be a `Union`.
    xs = ntuple(i -> isodd(i) ? Float64(i) : i, Val(40))
    @test (@inferred ext._map_leaves(float, xs)) === map(float, xs)
    U = Tuple{ntuple(_ -> Union{Nothing, Float64}, 40)...}
    second(x, y) = y
    @test Base.return_types(
        ext._map_leaves, (typeof(second), typeof(xs), U)
    ) == [U]
    # A pool with a scalar rate on each of eight flows has more than 32
    # leaves, and its gradient takes the rule.
    function op(θ)
        ring = (:A, :B, :C, :D)
        fs = ntuple(
            i -> Flow(ring[mod1(i, 4)] => ring[mod1(i + 1, 4)], θ[i]), Val(8)
        )
        d = Depletion(
            1000.0, Hazard(), fs...; pools = NamedTuple{ring}(
                (900.0, 50.0, 30.0, 20.0)
            )
        )
        return Recurrence([0.3, 0.2, 0.1]; modifiers = (d,))
    end
    f(θ) = sum(log.(op(θ)(fill(2.0, 20); history = [1.0, 1.0, 1.0])))
    θ = [0.05 + 0.01 * i for i in 1:8]
    args = (fill(2.0, 20), nothing, [1.0, 1.0, 1.0], nothing, 1, nothing)
    @test length(CR._leaf_paths(Tuple{typeof(op(θ)), typeof.(args)...})) >= 32
    b = AutoEnzyme(;
        mode = Enzyme.set_runtime_activity(
            Enzyme.Reverse
        ), function_annotation = Enzyme.Const
    )
    CR._PULLBACK_CALLS[] = 0
    @test DI.gradient(f, b, θ) ≈ ForwardDiff.gradient(f, θ)
    @test CR._PULLBACK_CALLS[] > 0
end

@testitem "Enzyme reverse: a field of 32 or more entries" tags = [:ad, :enzyme, :enzyme_reverse] begin
    using ComposableRecurrences, ADTypes, Enzyme, ForwardDiff
    using ComposableRecurrences: Flow, Depletion, Hazard
    import DifferentiationInterface as DI
    CR = ComposableRecurrences
    b = AutoEnzyme(;
        mode = Enzyme.set_runtime_activity(
            Enzyme.Reverse
        ), function_annotation = Enzyme.Const
    )
    # The parts written out as the call's arguments. Under coverage a splat
    # of 33 or more arguments stays a call resolved at run time, whose boxed
    # result Enzyme's type analysis reads only to its first 512 bytes.
    @generated function pool_of(N, pools, fs::Tuple)
        args = [:(fs[$i]) for i in 1:fieldcount(fs)]
        return :(Depletion(N, Hazard(), $(args...); pools = pools))
    end
    # A pool with a scalar rate on each of `n` flows, built in the loss.
    function flows_loss(θ, ::Val{n}) where {n}
        ring = (:A, :B, :C, :D)
        fs = ntuple(
            i -> Flow(ring[mod1(i, 4)] => ring[mod1(i + 1, 4)], θ[i]), Val(n)
        )
        d = pool_of(1000.0, NamedTuple{ring}((900.0, 50.0, 30.0, 20.0)), fs)
        r = Recurrence([0.3, 0.2, 0.1]; modifiers = (d,))
        return sum(log.(r(fill(2.0, 20); history = [1.0, 1.0, 1.0])))
    end
    # Each check takes the size as a type, so the loss it builds infers.
    function check(loss, θ, v)
        f = θ -> loss(θ, v)
        CR._PULLBACK_CALLS[] = 0
        @test DI.gradient(f, b, θ) ≈ ForwardDiff.gradient(f, θ)
        @test CR._PULLBACK_CALLS[] > 0
        return nothing
    end
    for v in (Val(32), Val(33), Val(64))
        n = typeof(v).parameters[1]
        check(flows_loss, [0.005 + 0.0005 * i for i in 1:n], v)
    end
    # A pure step holding one tuple of `n` active scalars, which its local
    # derivative seeds in two passes.
    struct Weights{W}
        w::W
    end
    CR.isstateless(::Weights) = true
    CR.step(::Weights, θ, v, s) = (v * sum(θ.w) / length(θ.w), nothing)
    function weights_loss(θ, ::Val{n}) where {n}
        m = Weights(ntuple(i -> θ[i], Val(n)))
        r = Recurrence([0.3, 0.2]; modifiers = (m,))
        return sum(r(fill(1.5, 20); history = [1.0, 1.0]))
    end
    for v in (Val(35), Val(40))
        n = typeof(v).parameters[1]
        check(weights_loss, [1.0 + 0.01 * i for i in 1:n], v)
    end
end

@testitem "Blocks: blockwise, pointwise and vector modifiers under the rule" tags = [:ad, :mooncake, :mooncake_reverse, :enzyme, :enzyme_reverse] setup = [JobBackends] begin
    using ComposableRecurrences
    using ComposableRecurrences: ComposableRecurrences as CR
    using ADTypes: AutoMooncake, AutoEnzyme
    using DifferentiationInterface: gradient
    import Enzyme, ForwardDiff, Mooncake
    backends = job_backends(
        :mooncake_reverse => AutoMooncake(; config = nothing),
        :enzyme_reverse => AutoEnzyme(;
            mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
            function_annotation = Enzyme.Const
        ),
    )
    # Two compartments per group: a share `a` of the first moves to the
    # second, and the state keeps what moved.
    struct Move{A}
        a::A
    end
    CR.blocks(::Move) = (2, 1)
    function CR.step(::Move, θ, v, s)
        x = θ.a * v[1]
        return (v[1] - x, v[2] + x), (x,)
    end
    CR.init(::Move, θ, history) = 0
    function CR.step_pullback(::Move, θ, v, s, v̄′, s̄′)
        c = v̄′[2] + s̄′[1] - v̄′[1]
        return (v̄′[1] + θ.a * c, v̄′[2]), (zero(c),), (; a = c * v[1])
    end
    # Two values and two state entries per group, with its own pullback.
    struct Keep{A}
        a::A
    end
    CR.blocks(::Keep) = (2, 2)
    function CR.step(::Keep, θ, v, s)
        return (v[1] * θ.a, v[2] + s[1]), (s[1] + v[1], s[2] + 1)
    end
    CR.init(::Keep, θ, history) = 0
    function CR.step_pullback(::Keep, θ, v, s, v̄′, s̄′)
        v̄ = (v̄′[1] * θ.a + s̄′[1], v̄′[2])
        s̄ = (v̄′[2] + s̄′[1], s̄′[2])
        return v̄, s̄, (; a = v̄′[1] * v[1])
    end
    g = [0.5, 0.5]
    R = [1.0 + 0.1 * sin(k + t) for k in 1:4, t in 1:6]
    h = ones(4, 2)
    K = [0.0 0.1 0.0 0.0; 0.1 0.0 0.0 0.0; 0.0 0.0 0.0 0.1; 0.0 0.0 0.1 0.0]
    function loss(θ)
        ms = (
            CR.Transform(clamp, 0.0, 50.0), Move(PerStratum(θ[1:2])), Keep(
                θ[3]
            ),
            CR.Redistribute(K, 0.5),
        )
        return sum(abs2, Recurrence(g; modifiers = ms)(R; history = h))
    end
    θ = [0.2, 0.4, 0.8]
    ref = ForwardDiff.gradient(loss, θ)
    for backend in backends
        n = CR._PULLBACK_CALLS[]
        @test gradient(loss, backend, θ) ≈ ref
        @test CR._PULLBACK_CALLS[] > n
    end
end

@testitem "Enzyme reverse under runtime activity: shared and distinct shadows" tags = [:ad, :enzyme, :enzyme_reverse] begin
    using ComposableRecurrences, Enzyme, ForwardDiff
    using ComposableRecurrences: ComposableRecurrences as CR
    ext = Base.get_extension(CR, :ComposableRecurrencesEnzymeExt)
    mode = Enzyme.set_runtime_activity(Enzyme.Reverse)
    h, ϵ = [0.3], [0.1 * sin(t) for t in 1:8]
    # The output is read twice, so its shadow takes cotangents from both
    # reads before the rule's reverse pass runs.
    f(w, ϵ) = (
        y = Recurrence(w)(1.0; history = h, add = ϵ); sum(y) + sum(abs2, y)
    )
    w = [0.6]
    ref_w = ForwardDiff.gradient(x -> f(x, ϵ), w)
    ref_ϵ = ForwardDiff.gradient(x -> f(w, x), ϵ)
    # Every shadow distinct from its value.
    dw, dϵ = zero(w), zero(ϵ)
    Enzyme.autodiff(
        mode, Const(f), Active, Duplicated(w, dw), Duplicated(ϵ, dϵ)
    )
    @test dw ≈ ref_w
    @test dϵ ≈ ref_ϵ
    # The kernel's shadow is the kernel itself, which runtime activity reads
    # as constant: no cotangent is written into it.
    dϵ = zero(ϵ)
    Enzyme.autodiff(mode, Const(f), Active, Duplicated(w, w), Duplicated(ϵ, dϵ))
    @test dϵ ≈ ref_ϵ
    @test w == [0.6]
    # The check reads each kind of shadow as the rule's mirrors do.
    x, dx = rand(3), zeros(3)
    @test !ext._any_shares((Const(x), Active(1.0), Duplicated(x, dx)))
    @test ext._any_shares((Duplicated(x, dx), Duplicated(x, x)))
    @test ext._any_shares((Duplicated(PerStratum(x), PerStratum(x)),))
    @test !ext._any_shares((Duplicated(PerStratum(x), PerStratum(dx)),))
    @test ext._any_shares((Duplicated([x, x], [x, dx]),))
    @test ext._any_shares((Duplicated((x, 1.0), (x, 0.0)),))
end

@testitem "Mooncake reverse: a call the rule cannot take gets plain AD's gradient" tags = [:ad, :mooncake, :mooncake_reverse] begin
    using ComposableRecurrences, DifferentiationInterface, ForwardDiff, Mooncake
    using ADTypes: AutoForwardDiff, AutoMooncake
    CR = ComposableRecurrences
    # A whole-step modifier with a `pullback!` for its step that sets its
    # initial state with `forward!` and has no `pullback!` for it, so every
    # call takes plain AD.
    struct DirectRead{K}
        κ::K
    end
    CR.forward!(::DirectRead, ::CR.Init, s, history) = (fill!(s, 0); nothing)
    function CR.forward!(m::DirectRead, ::CR.Step, v, s, t)
        for k in eachindex(v, s)
            v[k] = v[k] / (1 + v[k] / m.κ.x[k])
        end
        return nothing
    end
    function CR.pullback!(grads, m::DirectRead, ::CR.Step, v, s, t)
        κ̄ = CR.cotangent(grads.piece, :κ)
        for k in eachindex(v, s)
            d = inv(1 + v[k] / m.κ.x[k])^2
            CR.add_cotangent!(κ̄, grads.v[k] * (v[k] / m.κ.x[k])^2 * d, k)
            grads.v[k] *= d
        end
        return nothing
    end
    W = [cos(a * t) for a in 1:3, t in 1:8]
    function loss(θ)
        r = Recurrence(
            [0.3, 0.2]; modifiers = (DirectRead(PerStratum(θ[1:3])),)
        )
        return sum(W .* r(fill(1.1, 3, 8); history = ones(3, 2)))
    end
    function loss_add(θ)
        r = Recurrence(
            [0.3, 0.2]; modifiers = (DirectRead(PerStratum(θ[1:3])),)
        )
        return sum(W .* r(fill(1.1, 3, 8); history = ones(3, 2), add = θ[4]))
    end
    θ = [5.0, 6.0, 7.0, 0.5]
    m = DirectRead(PerStratum(θ[1:3]))
    @test !CR.uses_adjoint(m, CR.Step())
    @test !CR.uses_adjoint(Recurrence([0.3, 0.2]; modifiers = (m,)), CR.Run())
    mc = AutoMooncake(; config = nothing)
    ref = gradient(loss, AutoForwardDiff(), θ)
    prep = prepare_gradient(loss, mc, θ)
    n = CR._PULLBACK_CALLS[]
    @test gradient(loss, prep, mc, θ) ≈ ref
    # A second call through the same prepared gradient.
    @test gradient(loss, prep, mc, θ) ≈ ref
    @test gradient(loss_add, mc, θ) ≈ gradient(loss_add, AutoForwardDiff(), θ)
    @test CR._PULLBACK_CALLS[] == n
    # A gradient prepared in a newer world.
    @eval _a_method_for_a_newer_world() = nothing
    prep2 = Base.invokelatest(prepare_gradient, loss, mc, θ)
    @test Base.invokelatest(gradient, loss, prep2, mc, θ) ≈ ref
end

@testitem "Parameters over a transpose or adjoint take the rule" tags = [:ad, :mooncake, :mooncake_reverse, :enzyme, :enzyme_reverse] setup = [JobBackends] begin
    using ComposableRecurrences, Mooncake, Enzyme, ForwardDiff
    using ComposableRecurrences: Derived
    CR = ComposableRecurrences
    # The gain and add read a log growth held days by strata through a
    # wrapper, which the gate reads through to its parent.
    S, T = 3, 12
    r = Recurrence([0.5, 0.3, 0.2])
    pre = [0.01 * (k + t) for k in 1:S, t in 1:T]
    δ = [0.1 * sin(k * t) for t in 1:T, k in 1:S]
    for wrap in (transpose, adjoint)
        f(δ) = let D = TimeVarying(PerStratum(wrap(δ)))
            add = Derived(*, D, TimeVarying(PerStratum(pre)))
            sum(abs2, r(Derived(exp, D); history = zeros(S, 1), add, stop = T))
        end
        g = ForwardDiff.gradient(f, δ)
        n = CR._PULLBACK_CALLS[]
        if job_runs(:mooncake_reverse)
            rule = Mooncake.build_rrule(f, δ)
            @test Mooncake.value_and_gradient!!(rule, f, δ)[2][2] ≈ g
        end
        if job_runs(:enzyme_reverse)
            mode = Enzyme.set_runtime_activity(Enzyme.Reverse)
            @test Enzyme.gradient(mode, Enzyme.Const(f), δ)[1] ≈ g
        end
        # Each backend's pullback runs the rule once.
        @test CR._PULLBACK_CALLS[] - n ==
            count(job_runs, (:mooncake_reverse, :enzyme_reverse))
    end
end

@testitem "Change points: Mooncake's rules for the pairs' values and starts" tags = [:ad, :mooncake, :mooncake_reverse] begin
    using ComposableRecurrences, Mooncake
    using Random: Xoshiro
    CR = ComposableRecurrences
    for P in (Float64, Float32)
        ps = [1 => P(0.2), 5 => P(0.7), 9 => P(0.4)]
        for (f, args) in (
                (CR._stack_values, (P, last, ps)), (CR._start_times, (ps,)),
            )
            Mooncake.TestUtils.test_rule(
                Xoshiro(1), f, args...;
                is_primitive = true,
                perf_flag = :none,
                mode = Mooncake.ReverseMode
            )
        end
    end
end

@testitem "Joined history: Mooncake's rules for the join and the padded trace" tags = [:ad, :mooncake, :mooncake_reverse] begin
    using ComposableRecurrences, Mooncake
    using Random: Xoshiro
    CR = ComposableRecurrences
    for P in (Float64, Float32)
        h, y = P.(reshape(1:6, 2, 3)), P.(reshape(7:16, 2, 5))
        cases = (
            (CR._join_history, (h, y)), (CR._join_history, (vec(h), vec(y))),
            (CR._pad_front, (y, 3)), (CR._pad_front, (vec(y), 3)),
            (CR._join_history, (h[:, 1:0], y)), (CR._pad_front, (y, 0)),
        )
        for (f, args) in cases
            Mooncake.TestUtils.test_rule(
                Xoshiro(1), f, args...;
                is_primitive = true,
                perf_flag = :none,
                mode = Mooncake.ReverseMode
            )
        end
    end
end

@testitem "Computed kernels with change points: Mooncake and Enzyme against the padded hazard" tags = [:ad, :mooncake, :mooncake_reverse, :enzyme, :enzyme_reverse] setup = [JobBackends] begin
    using ComposableRecurrences, ForwardDiff, Mooncake, Enzyme
    using ComposableRecurrences: Survival, Primary
    # A hazard read a day late and held past the grid: `hand` reads it as a
    # dense, padded vector and `held` as change points. The losses capture
    # nothing, so Enzyme
    # sees no captured array or binding.
    function hand(h)
        pmf = [0.4, 0.3, 0.2, 0.1]
        x = [1.0 + 0.1 * sin(t) for t in eachindex(h)]
        late = vcat(h[1], h, fill(h[end], length(pmf)))
        k = pmf * Survival(TimeVarying(late); from = 1)
        return sum(Convolution(TimeVarying(k, Primary()))(x))
    end
    function held(h)
        pmf = [0.4, 0.3, 0.2, 0.1]
        x = [1.0 + 0.1 * sin(t) for t in eachindex(h)]
        tv = TimeVarying(Pair.([1; 2:(length(h) + 1)], vcat(h[1], h)))
        k = pmf * Survival(tv; from = 1)
        return sum(Convolution(TimeVarying(k, Primary()))(x))
    end
    h = [0.05 + 0.01 * sin(t) for t in 1:12]
    @test held(h) == hand(h)
    g = ForwardDiff.gradient(hand, h)
    @test ForwardDiff.gradient(held, h) ≈ g
    if job_runs(:mooncake_reverse)
        rule = Mooncake.build_rrule(held, h)
        @test Mooncake.value_and_gradient!!(rule, held, h)[2][2] ≈ g
    end
    if job_runs(:enzyme_reverse)
        for mode in (
                Enzyme.Reverse, Enzyme.set_runtime_activity(Enzyme.Reverse),
            )
            @test Enzyme.gradient(mode, Enzyme.Const(held), h)[1] ≈ g
        end
    end
    # The same inside the lag maps, `Increments` alone and normalised, whose
    # total reads the hazard past the last cohort.
    using ComposableRecurrences: Increments, Normalised
    function mapped(W, tv)
        x = [1.0 + 0.1 * sin(t) for t in 1:8]
        k = W(ones(5) * (1 - Survival(tv; from = 1)))
        return sum(Convolution(TimeVarying(k, Primary()))(x))
    end
    v = [0.2, 0.3, 0.4]
    for W in (Increments, Normalised ∘ Increments)
        hold(v) = mapped(W, TimeVarying(Pair.([1, 3, 5], v)))
        pad(v) = mapped(W, TimeVarying(v[[1, 1, 2, 2, fill(3, 9)...]]))
        @test hold(v) == pad(v)
        g = ForwardDiff.gradient(pad, v)
        if job_runs(:mooncake_reverse)
            rule = Mooncake.build_rrule(hold, v)
            @test Mooncake.value_and_gradient!!(rule, hold, v)[2][2] ≈ g
        end
        if job_runs(:enzyme_reverse)
            mode = Enzyme.set_runtime_activity(Enzyme.Reverse)
            @test Enzyme.gradient(mode, Enzyme.Const(hold), v)[1] ≈ g
        end
    end
end

@testitem "Enzyme: the one-lag scan's rule against the buffer run" tags = [:ad, :enzyme, :enzyme_reverse, :compat_floor] begin
    using ComposableRecurrences, Enzyme, ForwardDiff, LinearAlgebra
    CR = ComposableRecurrences
    # Kernel, gain, seed and add input, odd and even lengths, as vectors and
    # as one-row matrices, with and without runtime activity, against the
    # buffer run.
    function loss(θ, T, row, wrap, lags)
        k = θ[1]
        g, h, a = θ[2:(1 + T)], θ[(2 + T):(2 + T)], θ[(3 + T):end]
        if row
            g, h, a = reshape(g, 1, T), reshape(h, 1, 1), reshape(a, 1, T)
        end
        r = wrap(Recurrence(vcat(k, zeros(lags - 1)); coupling = 1.5I))
        y = r(g; history = h, add = a)
        return sum(abs2, y) + sum(sin, y)
    end
    modes = (Reverse, set_runtime_activity(Reverse))
    arms = ((mode, wrap) for wrap in (identity, CR.NoAdjoint) for mode in modes)
    for T in (6, 7), row in (false, true)
        θ = vcat(0.8, 1 .+ 0.1 .* sin.(1:T), 0.3, cos.(1:T))
        ref = ForwardDiff.gradient(θ -> loss(θ, T, row, CR.NoAdjoint, 2), θ)
        for (mode, wrap) in arms
            n0 = CR._PULLBACK_CALLS[]
            g = Enzyme.gradient(mode, θ -> loss(θ, T, row, wrap, 1), θ)[1]
            @test g ≈ ref
            # The rule runs, and `NoAdjoint` differentiates the loop.
            @test (CR._PULLBACK_CALLS[] > n0) == (wrap === identity)
        end
    end
end

@testitem "Mooncake: the one-lag scan's rule against the buffer run" tags = [:ad, :mooncake, :mooncake_reverse] begin
    using ComposableRecurrences, ForwardDiff, LinearAlgebra
    using ADTypes: AutoMooncake
    import DifferentiationInterface as DI
    import Mooncake
    CR = ComposableRecurrences
    # Kernel, coupling scale, gain, seed and add input, odd and even
    # lengths, as vectors and as one-row matrices, vector and scalar gain
    # and add input, against the buffer run.
    function loss(θ, T, row, wrap, lags, scalars)
        k, λ = θ[1], θ[2]
        g, h, a = θ[3:(2 + T)], θ[(3 + T):(3 + T)], θ[(4 + T):end]
        if row
            g, h, a = reshape(g, 1, T), reshape(h, 1, 1), reshape(a, 1, T)
        end
        g, a = scalars ? (g[1], a[1]) : (g, a)
        r = wrap(Recurrence(vcat(k, zeros(lags - 1)); coupling = λ * I))
        y = r(g; history = h, add = a, stop = T)
        return sum(abs2, y) + sum(sin, y)
    end
    backend = AutoMooncake(; config = nothing)
    for T in (6, 7), row in (false, true), scalars in (false, true)
        θ = vcat(0.8, 1.2, 1 .+ 0.1 .* sin.(1:T), 0.3, cos.(1:T))
        ref = ForwardDiff.gradient(
            θ -> loss(θ, T, row, CR.NoAdjoint, 2, scalars), θ
        )
        for wrap in (identity, CR.NoAdjoint)
            f = θ -> loss(θ, T, row, wrap, 1, scalars)
            n0 = CR._PULLBACK_CALLS[]
            @test DI.gradient(f, backend, θ) ≈ ref
            # The rule runs, and `NoAdjoint` differentiates the loop.
            @test (CR._PULLBACK_CALLS[] > n0) == (wrap === identity)
        end
    end
end

@testitem "include_history: Mooncake and Enzyme gradients against the joined run" tags = [:ad, :mooncake, :mooncake_reverse, :enzyme, :enzyme_reverse] setup = [JobBackends] begin
    using ComposableRecurrences, ForwardDiff, Mooncake, Enzyme
    using DifferentiationInterface, ADTypes
    CR = ComposableRecurrences
    T = 9
    backends = job_backends(
        :mooncake_reverse => AutoMooncake(; config = nothing),
        :enzyme_reverse => AutoEnzyme(; mode = set_runtime_activity(Reverse)),
        :enzyme_reverse => AutoEnzyme(; mode = Reverse),
    )
    # The scan and the buffer run, each with a history that is a view of
    # the parameters, as a sampled vector hands it over. The operator and
    # weights are built inside each loss, so Enzyme sees no captured array.
    weighted(y) = sum(cos.(1:length(y)) .* y)
    for n in (1, 2)
        function joined(θ)
            r = Recurrence(n == 1 ? [0.9] : [0.6, 0.3])
            h = view(θ, 1:n)
            add = view(θ, (n + 1):length(θ))
            return weighted(r(1.0; history = h, add, include_history = true))
        end
        function by_hand(θ)
            r = Recurrence(n == 1 ? [0.9] : [0.6, 0.3])
            h = θ[1:n]
            return weighted(vcat(h, r(1.0; history = h, add = θ[(n + 1):end])))
        end
        θ = vcat(0.3 .* (1:n), 0.2 .* sin.(1:T))
        ref = ForwardDiff.gradient(by_hand, θ)
        @test ForwardDiff.gradient(joined, θ) ≈ ref
        for b in backends
            @test DifferentiationInterface.gradient(joined, b, θ) ≈ ref
        end
    end
    # Strata, with a history of two times that is a reshaped view, so the
    # history's columns and the strata's offsets are differentiated. One
    # stratum takes the scan, three the buffer run.
    for S in (1, 3), n in (1, 2)
        function joined_strata(θ)
            r = Recurrence(n == 1 ? [0.9] : [0.6, 0.3])
            h = reshape(view(θ, 1:(2 * S)), S, 2)
            add = reshape(view(θ, (2 * S + 1):length(θ)), S, T)
            y = r(1.0; history = h, add, include_history = true)
            return weighted(vec(y))
        end
        function by_hand_strata(θ)
            r = Recurrence(n == 1 ? [0.9] : [0.6, 0.3])
            h = reshape(θ[1:(2 * S)], S, 2)
            add = reshape(θ[(2 * S + 1):end], S, T)
            return weighted(vec(cat(h, r(1.0; history = h, add); dims = 2)))
        end
        θ = vcat(0.1 .* (1:(2 * S)), 0.2 .* sin.(1:(S * T)))
        ref = ForwardDiff.gradient(by_hand_strata, θ)
        @test ForwardDiff.gradient(joined_strata, θ) ≈ ref
        for b in backends
            g = DifferentiationInterface.gradient(joined_strata, b, θ)
            @test g ≈ ref
        end
    end
end

@testitem "Ragged PerStratum rows: reverse gradients come back to each row as given" tags = [:ad, :mooncake, :mooncake_reverse, :enzyme, :enzyme_reverse] setup = [JobBackends] begin
    using ComposableRecurrences, ForwardDiff, Mooncake, Enzyme, ReverseDiff
    R = [1.1 + 0.1 * k * t for k in 1:2, t in 1:8]
    H = [1.0 + 0.1 * k * l for k in 1:2, l in 1:3]
    rows = [[0.2, 0.5, 0.3], [0.6]]
    loss(ks) = sum(Recurrence(PerStratum(ks))(R; history = H))
    flat(v) = loss([v[1:3], v[4:4]])
    g = ForwardDiff.gradient(flat, reduce(vcat, rows))
    expected = [g[1:3], g[4:4]]
    if job_runs(:mooncake_reverse)
        cache = Mooncake.prepare_gradient_cache(loss, rows)
        _, (_, ḡ) = Mooncake.value_and_gradient!!(cache, loss, rows)
        @test length.(ḡ) == [3, 1]
        @test ḡ ≈ expected
    end
    if job_runs(:enzyme_reverse)
        # The fixed arrays go in as `Const` arguments, not captured.
        run(ks, R, H) = sum(Recurrence(PerStratum(ks))(R; history = H))
        ē = Enzyme.gradient(
            Enzyme.Reverse, Enzyme.Const(run), rows, Enzyme.Const(R),
            Enzyme.Const(H)
        )[1]
        @test length.(ē) == [3, 1]
        @test ē ≈ expected
    end
    # ReverseDiff takes a flat vector, which `flat` splits into rows.
    @test ReverseDiff.gradient(flat, reduce(vcat, rows)) ≈ g
end

@testitem "Allocate: gradients through its traced imports against ForwardDiff of plain AD" tags = [:ad, :mooncake, :mooncake_reverse, :enzyme, :enzyme_reverse] setup = [JobBackends] begin
    using ComposableRecurrences, ForwardDiff, LinearAlgebra, Mooncake, Enzyme
    CR = ComposableRecurrences
    S, T = 5, 8
    P = [
        0.6 0.2 0.1 0.05 0.05; 0.1 0.5 0.2 0.1 0.1; 0.1 0.1 0.6 0.1 0.1;
        0.05 0.05 0.1 0.7 0.1; 0.1 0.1 0.1 0.1 0.6
    ]
    M = Matrix(0.9I, S, S) .+ 0.02
    M ./= sum(M; dims = 1)
    groups = [1:2, 3:5]
    tot = [10.0 + t for p in 1:2, t in 1:(T + 2)]
    h = ones(S, 2)
    W = [sin(k + t) for k in 1:S, t in 1:T]
    # Every row of the trace and the output, the fraction and the gain
    # differentiated, with and without a spill.
    function loss(wrap, x, spill)
        f = reshape(x[1:(2T + 4)], 2, T + 2)
        g = reshape(x[(2T + 5):end], S, T + 2)
        # The module by its name: `CR` is a global the loss must not read.
        split = ComposableRecurrences.Allocate(
            groups, TimeVarying(PerStratum(tot));
            imports = (TimeVarying(PerStratum(f)), P), spill
        )
        q = wrap(Recurrence([0.5, 0.3]; modifiers = (; split)))
        rec = ComposableRecurrences.Trace()
        o = q(g; history = h, start = 3, stop = T + 2, record = rec)
        return sum(sum(W .* r) for r in o.trace.split) + sum(o.y)
    end
    x = vcat(fill(0.2, 2T + 4), fill(1.2, S * (T + 2)))
    for spill in (nothing, CR.Redistribute(M, 0.3))
        g = ForwardDiff.gradient(z -> loss(CR.NoAdjoint, z, spill), x)
        f = z -> loss(identity, z, spill)
        if job_runs(:mooncake_reverse)
            n0 = CR._PULLBACK_CALLS[]
            rule = Mooncake.build_rrule(f, x)
            @test Mooncake.value_and_gradient!!(rule, f, x)[2][2] ≈ g
            @test CR._PULLBACK_CALLS[] > n0
        end
        if job_runs(:enzyme_reverse)
            mode = Enzyme.set_runtime_activity(Enzyme.Reverse)
            @test Enzyme.gradient(mode, Enzyme.Const(f), x)[1] ≈ g
        end
    end
end

@testitem "Recurrence: a record of the pressure or the trace against plain AD of both" tags = [:ad, :mooncake, :mooncake_reverse, :enzyme, :enzyme_reverse] setup = [JobBackends] begin
    using ComposableRecurrences, ForwardDiff, LinearAlgebra
    using ComposableRecurrences: Depletion, Transform, NoAdjoint,
        Pressure, Trace, _PULLBACK_CALLS
    using ADTypes: AutoMooncake, AutoEnzyme
    import DifferentiationInterface as DI
    import Mooncake, Enzyme
    T = 8
    # The pool's size, the imports and the gain are differentiated through
    # the pressure, the pool's trace or both, each recorded alone, against
    # ForwardDiff of plain AD of a call that records both.
    function build(θ)
        pool = Depletion(PerStratum(θ[1:2] .* 50))
        rate = reshape(θ[3:(2 + 2T)], 2, T)
        imports = Transform(+, TimeVarying(PerStratum(rate)))
        return Recurrence(
            [0.6, 0.3]; coupling = [0.9 0.1; 0.2 0.8],
            modifiers = (; pool, imports)
        )
    end
    gain(θ) = reshape(θ[(3 + 2T):end], 2, T)
    h = ones(2, 2)
    pressure(run) = run.pressure
    pool(run) = run.trace.pool
    both(run) = vcat(vec(run.trace.pool), vec(run.pressure))
    θ = vcat([1.0, 1.2], fill(0.1, 2T), fill(1.1, 2T))
    backends = job_backends(
        :mooncake_reverse => AutoMooncake(; config = nothing),
        :enzyme_reverse => AutoEnzyme(;
            mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
            function_annotation = Enzyme.Duplicated
        ),
    )
    for (record, part) in (
            Pressure() => pressure, Trace() => pool,
            (Trace(), Pressure()) => both,
        )
        f = θ -> sum(abs2, part(build(θ)(gain(θ); history = h, record)))
        ref = θ -> sum(
            abs2,
            part(
                NoAdjoint(build(θ))(
                    gain(θ); history = h, record = (Pressure(), Trace())
                )
            )
        )
        expected = ForwardDiff.gradient(ref, θ)
        for b in backends
            n0 = _PULLBACK_CALLS[]
            @test DI.gradient(f, b, θ) ≈ expected
            @test _PULLBACK_CALLS[] > n0
        end
    end
end

@testitem "Recurrence: a record through a function barrier, without a kernel and with an unbounded share, against the plain forms" tags = [:ad, :mooncake, :mooncake_reverse, :enzyme, :enzyme_reverse] setup = [JobBackends] begin
    using ComposableRecurrences, ForwardDiff
    using ComposableRecurrences: Depletion, Flow, Share, Truncate, Split,
        Derived, Pressure, Trace, _PULLBACK_CALLS
    using ADTypes: AutoMooncake, AutoEnzyme
    import DifferentiationInterface as DI
    import Mooncake, Enzyme
    const T = 8
    # A ward of two pools with a rate above one, as an unbounded share or
    # a `Derived` share, carried without a kernel or with the kernel
    # `[true]`, its pools starting empty.
    function ward(θ, ::Val{unbounded}) where {unbounded}
        a = TimeVarying(θ[1:T])
        κ = θ[T + 1]
        share(x) = unbounded ? (x, Share(; bounded = false)) :
            (Derived(identity, x), Share())
        confirm, leave = share(a), share(κ)
        return Depletion(
            Flow(:u => :c, confirm[1]; form = confirm[2]),
            Flow(:c => 0, leave[1]; form = leave[2]),
            Flow(0 => :u, TimeVarying(θ[(T + 2):end]); form = Truncate());
            pools = (:u, :c)
        )
    end
    const pool = ComposableRecurrences.Transform(clamp, 0.0, Inf)
    # The record reaches the call through a function that is not inlined.
    @noinline run(r, record) = r(; stop = T, record)
    function loss(θ, ::Val{bare}, unbounded::Val) where {bare}
        mods = (; flows = ward(θ, unbounded), pool)
        r = bare ? Recurrence(; modifiers = mods) :
            Recurrence([true]; modifiers = mods)
        out = run(r, (Pressure(), Trace()))
        return sum(abs2, out.y) + sum(out.trace.flows) +
            sum(abs2, out.pressure)
    end
    θ = vcat(fill(0.3, T), 1.2, fill(2.0, T))
    @test (@inferred loss(θ, Val(true), Val(true))) ≈
        loss(θ, Val(false), Val(false))
    expected = ForwardDiff.gradient(z -> loss(z, Val(false), Val(false)), θ)
    backends = job_backends(
        :mooncake_reverse => AutoMooncake(; config = nothing),
        :enzyme_reverse => AutoEnzyme(;
            mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
            function_annotation = Enzyme.Duplicated
        ),
    )
    forms = (
        (Val(true), Val(true)), (Val(true), Val(false)), (
            Val(false), Val(true),
        ),
    )
    for b in backends, (bare, unbounded) in forms
        n0 = _PULLBACK_CALLS[]
        @test DI.gradient(z -> loss(z, bare, unbounded), b, θ) ≈ expected
        @test _PULLBACK_CALLS[] > n0
    end
end

@testitem "Lazy host arrays take the rule; other containers are named once" tags = [:ad, :mooncake, :mooncake_reverse, :enzyme, :enzyme_reverse] setup = [JobBackends] begin
    using ComposableRecurrences, LinearAlgebra, SparseArrays
    using ComposableRecurrences: ComposableRecurrences as CR
    using ADTypes: AutoMooncake, AutoEnzyme
    using DifferentiationInterface: gradient
    import Enzyme, Mooncake, ForwardDiff
    # An array type the rule does not know; one per backend, as the note is
    # logged once per message.
    struct WrappedM{T} <: AbstractVector{T}
        x::Vector{T}
    end
    struct WrappedE{T} <: AbstractVector{T}
        x::Vector{T}
    end
    for W in (WrappedM, WrappedE)
        @eval Base.size(v::$W) = size(v.x)
        @eval Base.getindex(v::$W, i::Int) = v.x[i]
    end
    struct Loss{F}
        model::F
    end
    function (l::Loss)(θ)
        r, x, h = l.model(θ)
        return sum(abs2, r(x; history = h))
    end
    g, R, h = [0.5, 0.3, 0.2], fill(1.1, 2, 6), ones(2, 3)
    span(θ, n) = range(θ[1], θ[2]; length = n)
    depletion(N) = CR.Depletion(PerStratum(N))
    # Each model holds θ in a range or a lazy wrapper, as a kernel, a
    # parameter, an input, a history or a coupling.
    lazy = (
        θ -> (Recurrence(span(θ, 3)), R, h),
        θ -> (Recurrence(LinRange(θ[1], θ[2], 3)), R, h),
        θ -> (Recurrence(g; modifiers = (depletion(span(80 .* θ, 2)),)), R, h),
        θ -> (Recurrence(g), span(θ, 6), ones(3)),
        θ -> (Recurrence(g), reshape(span(θ, 12), 2, 6), h),
        θ -> (
            Recurrence(g),
            PermutedDimsArray(θ[1] .* fill(θ[2], 6, 2), (2, 1)),
            h,
        ),
        θ -> (Recurrence(g), fill(1.1, 6), span(θ, 3)),
        θ -> (Recurrence(g; coupling = Diagonal(span(θ, 2))), R, h),
        θ -> (Recurrence(g; coupling = Symmetric([θ[1] 0.1; 0.3 θ[2]])), R, h),
    )
    θ = [0.4, 0.7]
    for (W, backend) in job_backends(
            :mooncake_reverse => (WrappedM, AutoMooncake(; config = nothing)),
            :enzyme_reverse => (
                WrappedE,
                AutoEnzyme(;
                    mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
                    function_annotation = Enzyme.Const
                ),
            ),
        )
        @testset "lazy model $i" for (i, model) in enumerate(lazy)
            l = Loss(model)
            calls = CR._PULLBACK_CALLS[]
            got = @test_logs gradient(l, backend, θ)
            @test got ≈ ForwardDiff.gradient(l, θ) rtol = 1.0e-8
            @test CR._PULLBACK_CALLS[] > calls
        end
        # A container the rule does not take: plain AD, with its field and
        # type named once.
        told = (
            θ -> (Recurrence(W([θ[1], θ[2], 0.1])), R, h),
            θ -> (
                Recurrence(
                    g; coupling = Symmetric(sparse([θ[1] 0.1; 0.1 θ[2]]))
                ),
                R, h,
            ),
        )
        names = (
            Regex("kernel is a .*$(nameof(W))"), r"coupling is a .*Symmetric",
        )
        # On Julia 1.12 Enzyme reverse doubles the cotangents read through
        # `Symmetric` of a sparse matrix, without the package
        # (https://github.com/EpiAware/ComposableRecurrences.jl/issues/931#issuecomment-7409355615).
        broken = (false, backend isa AutoEnzyme && VERSION < v"1.13")
        empty!(CR._PLAIN_NOTED)
        empty!(CR._PLAIN_SEEN)
        @testset "named container $i" for (i, model) in enumerate(told)
            l = Loss(model)
            calls = CR._PULLBACK_CALLS[]
            got = @test_logs (:info, names[i]) match_mode = :any gradient(
                l, backend, θ
            )
            @test got ≈ ForwardDiff.gradient(
                l, θ
            ) rtol = 1.0e-8 broken = broken[i]
            @test CR._PULLBACK_CALLS[] == calls
            @test_logs gradient(l, backend, θ)
        end
    end
    # Dual numbers take plain AD by design, with nothing logged.
    @test_logs ForwardDiff.gradient(Loss(first(lazy)), θ)
end

@testitem "Mooncake: the mirror of a device array is its tangent" tags = [:ad, :mooncake_reverse] begin
    # Mooncake's tangent of a device array is an array of the same type, as
    # of an `Array`, so the rule's mirror is that array.
    using ComposableRecurrences, Mooncake, JLArrays
    ext = Base.get_extension(
        ComposableRecurrences, :ComposableRecurrencesMooncakeExt
    )
    x, dx = JLArray([1.0, 2.0]), JLArray([0.5, 0.25])
    @test ext._mc(x, dx) === dx
    @test ext._mc((x, [1.0]), (dx, [3.0])) == (dx, [3.0])
end

@testitem "Mooncake: the mirror of a device sparse matrix is its values' tangent" tags = [:ad, :mooncake_reverse] begin
    # A device sparse matrix is a mutable struct, whose tangent Mooncake
    # gives as a `MutableTangent`: on CUDA the values' tangent is a
    # `CuArray`, here an `Array`, and the rest have none.
    using ComposableRecurrences, Mooncake, JLArrays, SparseArrays
    using JLArrays: JLSparseMatrixCSR
    ext = Base.get_extension(
        ComposableRecurrences, :ComposableRecurrencesMooncakeExt
    )
    C = JLSparseMatrixCSR(sparse([1.0 0.0; 0.5 2.0]))
    no = Mooncake.NoTangent()
    nz = [0.1, 0.2, 0.3]
    dC = Mooncake.MutableTangent(
        (; rowPtr = no, colVal = no, nzVal = nz, dims = no, nnz = no)
    )
    @test ComposableRecurrences.cotangent(ext._mc(C, dC), :nzVal) === nz
end
