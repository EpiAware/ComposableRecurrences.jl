# `pressure`: the sum each step of a recurrence draws against, recomputed
# from its outputs. Without modifiers the outputs over it recover the gain,
# for every kernel and coupling form; with depletion they give the
# effective value. The first steps, start and state, zero pressures and the
# argument checks.

@testmodule PressureCases begin
    using ComposableRecurrences, LinearAlgebra, SparseArrays

    const S, T = 3, 12
    const g = [0.4, 0.3, 0.2, 0.1]
    const G = [0.4 0.3 0.2 0.1; 0.1 0.5 0.3 0.1; 0.25 0.25 0.25 0.25]
    const K = [0.8 0.1 0.1; 0.2 0.7 0.1; 0.0 0.3 0.7]
    const A = [0.05 * (a + 2b + l) / 10 for a in 1:S, b in 1:S, l in 1:4]
    const R = [1.0 + 0.2 * sin(k + t) for k in 1:S, t in 1:T]
    const h = [1.0 + 0.1 * (k + l) for k in 1:S, l in 1:5]

    # The gain recovered from a run without modifiers.
    recovered(r, R, h; kw...) = (
        y = r(R; history = h, kw...); y ./ pressure(r, y; history = h, kw...)
    )
    const pressure = ComposableRecurrences.pressure
end

@testitem "pressure: every kernel and coupling recovers the gain" setup = [PressureCases] begin
    using ComposableRecurrences, LinearAlgebra, SparseArrays, Distributions
    using ComposableRecurrences: Primary
    using .PressureCases: S, T, g, G, K, A, R, h, recovered
    tv(x) = repeat(x, ntuple(_ -> 1, ndims(x))..., T)
    ops = [
        Recurrence(g),
        Recurrence(g; coupling = K),
        Recurrence(PerStratum(G); coupling = K),
        Recurrence(g; coupling = Diagonal([0.9, 1.0, 1.1])),
        Recurrence(g; coupling = 0.7I),
        Recurrence(g; coupling = sparse(K)),
        Recurrence(g; coupling = TimeVarying(tv(K))),
        Recurrence(TimeVarying(g .* (1 .+ 0.01 .* (1:T)')); coupling = K),
        Recurrence(TimeVarying(PerStratum(tv(G)))),
        Recurrence(TimeVarying([1 => g, 7 => reverse(g)]); coupling = K),
        Recurrence(Pairwise(A)),
        Recurrence(TimeVarying(Pairwise(tv(A)))),
        Recurrence(
            Pairwise(K => g, Diagonal(ones(S)) => [0.0, 0.0, 0.0, 0.5, 0.5])
        ),
        Recurrence(NegativeBinomial(4, 0.6); lags = 5, coupling = K),
        Recurrence(NegativeBinomial(4, 0.6); lags = 5, width = 2),
    ]
    for r in ops
        @test recovered(r, R, h) ≈ R atol = 1.0e-12 rtol = 1.0e-12
    end
    # A Primary() kernel, with the seed at times 1 to 5.
    r = Recurrence(TimeVarying(repeat(g, 1, T + 5), Primary()); coupling = K)
    @test recovered(
        r, hcat(ones(S, 5), R), h; start = 6
    ) ≈ R atol = 1.0e-12 rtol = 1.0e-12
    # One series.
    @test recovered(
        Recurrence(g), R[1, :], h[1, :]
    ) ≈ R[1, :] atol = 1.0e-12 rtol = 1.0e-12
end

@testitem "pressure: the history, start and a resumed state" setup = [PressureCases] begin
    using ComposableRecurrences
    using .PressureCases: g, K, R, h, pressure
    L = length(g)
    r = Recurrence(g; coupling = K)
    y = r(R; history = h)
    # Without the history the pressure misses the seed until lag `L` has
    # passed it, then agrees.
    R̂ = y ./ pressure(r, y)
    @test all(R̂[:, 1:L] .!= R[:, 1:L])
    @test R̂[:, (L + 1):end] ≈ R[:, (L + 1):end] atol = 1.0e-12 rtol = 1.0e-12
    # A resumed call: its state's history and time.
    y1, st = r(
        R; history = h, stop = 6, record = ComposableRecurrences.Resume()
    )
    y2 = r(R; state = st)
    @test y2 ./ pressure(r, y2; history = st.history, start = st.t) ≈ R[
        :, 7:end,
    ]
end

@testitem "pressure: a zero pressure gives no value" setup = [PressureCases] begin
    using ComposableRecurrences
    using .PressureCases: K, R, pressure
    Rt = R[1, :]
    # No seed: every output and pressure is zero.
    r = Recurrence([0.5, 0.5])
    y = r(Rt; history = zeros(1))
    @test all(isnan, y ./ pressure(r, y; history = zeros(1)))
    # A kernel on lag 3 alone: only every third step has a pressure.
    r3 = Recurrence([0.0, 0.0, 1.0])
    y = r3(Rt; history = [1.0])
    R̂ = y ./ pressure(r3, y; history = [1.0])
    seeded = (1:length(Rt)) .% 3 .== 0
    @test all(isnan, R̂[.!seeded])
    @test R̂[seeded] ≈ Rt[seeded] atol = 1.0e-12 rtol = 1.0e-12
    # Only the first stratum seeded: the coupling gives the others a
    # pressure from the first step, which their own kernel alone does not.
    seed = [ones(1, 2); zeros(2, 2)]
    rK = Recurrence([0.5, 0.5]; coupling = K)
    y = rK(R; history = seed)
    @test pressure(rK, y; history = seed)[2, 1] > 0
    @test isinf(
        (y ./ pressure(Recurrence([0.5, 0.5]), y; history = seed))[2, 1]
    )
end

@testitem "pressure: the effective value under depletion" setup = [PressureCases] begin
    using ComposableRecurrences
    using ComposableRecurrences: Depletion, Transform
    using .PressureCases: S, T, g, K, R, pressure
    pop = [600.0, 250.0, 100.0]
    seed = fill(2.0, S, 4)
    # The hazard form draws `s_{t-1} (1 - e^{-λ})` with `λ = R_t q_t / N`,
    # so the effective value is `R_t s_{t-1} / N` scaled by `(1 - e^{-λ}) / λ`,
    # from the pools after each step in the trace.
    function depleted(q, pools)
        s = hcat(pop, pools[:, 1:(end - 1)])
        λ = R .* q ./ pop
        return R .* s ./ pop .* -expm1.(-λ) ./ λ
    end
    r = Recurrence(g; coupling = K, modifiers = (Depletion(PerStratum(pop)),))
    y, tr = r(R; history = seed, record = ComposableRecurrences.Trace())
    q = pressure(r, y; history = seed)
    R̂ = y ./ q
    @test R̂ ≈ depleted(q, only(tr)[1:S, :]) atol = 1.0e-12 rtol = 1.0e-12
    @test all(R̂ .< R)
    # Imports after the depletion change the output but not what is drawn:
    # the output less the imports gives the depleted value, as do the drawn
    # values after the pools in the trace.
    ι = [t <= 5 ? 1.0 : 0.0 for _ in 1:S, t in 1:T]
    imports = Transform(+, TimeVarying(PerStratum(ι)))
    ra = Recurrence(
        g; coupling = K, modifiers = (Depletion(PerStratum(pop)), imports)
    )
    ya, tra = ra(R; history = seed, record = ComposableRecurrences.Trace())
    M = only(tra)
    drawn = M[(S + 1):(2S), :]
    @test ya ≈ drawn .+ ι
    qa = pressure(ra, ya; history = seed)
    @test drawn ./ qa ≈ depleted(qa, M[1:S, :]) atol = 1.0e-12 rtol = 1.0e-12
    @test (ya .- ι) ./ qa ≈ drawn ./ qa atol = 1.0e-12 rtol = 1.0e-12
end

@testitem "pressure: argument checks and inference" setup = [PressureCases] begin
    using ComposableRecurrences
    using ComposableRecurrences: Primary
    using .PressureCases: S, T, g, K, R, h, pressure
    r = Recurrence(g; coupling = K)
    y = r(R; history = h)
    @test @inferred(pressure(r, y; history = h)) isa Matrix{Float64}
    @test @inferred(
        pressure(Recurrence(g), y[1, :]; history = h[1, :])
    ) isa Vector{Float64}
    @test @inferred(
        pressure(r, Float32.(y); history = Float32.(h))
    ) isa Matrix{Float64}
    @test_throws DimensionMismatch pressure(r, y; history = h[1:2, :])
    @test_throws DimensionMismatch pressure(r, y; history = h[1, :])
    @test_throws ArgumentError pressure(r, y; history = h, start = 0)
    @test_throws DimensionMismatch pressure(
        Recurrence(g; coupling = ones(2, 2)), y; history = h
    )
    # A Primary() kernel needs its seed at times from 1, and a time-varying
    # kernel must cover the last time.
    rp = Recurrence(TimeVarying(repeat(g, 1, T + 5), Primary()))
    @test_throws ArgumentError pressure(rp, y; history = h)
    @test_throws DimensionMismatch pressure(
        Recurrence(TimeVarying(repeat(g, 1, 3))), y; history = h
    )
end

@testitem "pressure: the rule's pullback against a Jacobian" setup = [
    PressureCases, PullbackChecks, ReferenceAD,
] begin
    using ComposableRecurrences, LinearAlgebra
    CR = ComposableRecurrences
    (; rule_vjp, reference_vjp) = PullbackChecks
    (; S, T, g, G, K, A, R, h) = PressureCases
    function check(r, y, hy, Q̄)
        op, args = CR._Pressure(r), (y, hy, 1)
        @test CR.uses_adjoint(op, CR.Run())
        ref = reference_vjp(ReferenceAD.jacobian, op, args, Q̄)
        @test rule_vjp(op, args, Q̄) ≈ ref
    end
    y = R .+ 0.5
    Q̄ = [sin(k + 2t) for k in 1:S, t in 1:T]
    # The kernels and couplings the rule takes: a fixed, per-stratum and
    # time-varying kernel and one for each pair of strata; no coupling, a matrix
    # and a scalar. (The reference rebuilds a `Diagonal` as a dense matrix, so
    # it is left out.)
    for r in (
            Recurrence(g), Recurrence(g; coupling = K),
            Recurrence(PerStratum(G); coupling = 0.7 * I),
            Recurrence(TimeVarying(repeat(g, 1, T)); coupling = K),
            Recurrence(Pairwise(A)),
            # Modifiers do not enter the pressure.
            Recurrence(
                g; coupling = K,
                modifiers = (CR.Depletion(PerStratum([5.0, 6.0, 7.0])),)
            ),
        )
        check(r, y, h, Q̄)
    end
    # One series, with a history shorter than the kernel.
    check(Recurrence(g), y[1, :], h[1, 1:2], reshape(Q̄[1, :], 1, T))
    check(Recurrence(Pairwise(A)), y, h[:, 1:2], Q̄)
    check(
        Recurrence(Pairwise(A[1:1, 1:1, :])), y[1, :], h[1, :],
        reshape(Q̄[1, :], 1, T)
    )
    # A pair kernel's coupling must be one, so the reference cannot vary it.
    unit = CR._Pressure(Recurrence(Pairwise(A); coupling = 1.0 * I))
    λ̄ = rule_vjp(unit, (y, h, 1), Q̄)[length(A) + 1]
    @test λ̄ ≈ sum(Q̄ .* CR.pressure(unit.r, y; history = h))
    # A computed kernel takes plain AD.
    hz = fill(0.1, T + length(g))
    surv = CR.Survival(TimeVarying(hz); from = 1)
    computed = TimeVarying(g * (1 - surv), CR.Primary())
    rc = Recurrence(computed)
    @test !CR.uses_adjoint(CR._Pressure(rc), CR.Run())
    # `NoAdjoint` gives the same pressure and turns the rule off.
    rk = Recurrence(g; coupling = K)
    @test CR.pressure(CR.NoAdjoint(rk), y; history = h, start = 2) ≈
        CR.pressure(rk, y; history = h, start = 2)
    @test !CR.uses_adjoint(
        CR._reroute(CR.NoAdjoint(rk), CR._Pressure(rk)), CR.Run()
    )
end

@testitem "pressure: a computed kernel reads its filled weights" setup = [PressureCases] begin
    using ComposableRecurrences, ForwardDiff
    CR = ComposableRecurrences
    (; T, g) = PressureCases
    L = length(g)
    start, hh = 5, [1.0, 1.2, 0.9, 1.1]
    stop = start + T - 1
    computed(hz) = TimeVarying(
        g * (1 - CR.Survival(TimeVarying(hz); from = 1)), CR.Primary()
    )
    hz = [0.05 + 0.02 * sin(t) for t in 1:(stop + L)]
    r = Recurrence(computed(hz))
    R = [1.0 + 0.2 * sin(t) for t in 1:T]
    y = r(R; history = hh, start)
    p = CR.pressure(r, y; history = hh, start)
    # The gain is recovered, as for any kernel.
    @test y ./ p ≈ R[start:end]
    # The same as the dense kernel of its weights, and with the rule off.
    K, _ = CR._fill_kernel(r.kernel, 1, stop, stop, Val(false))
    dense = Recurrence(TimeVarying(K, CR.Primary()))
    @test p ≈ CR.pressure(dense, y; history = hh, start)
    @test p ≈ CR.pressure(CR.NoAdjoint(r), y; history = hh, start)
    @test_throws ArgumentError CR.pressure(r, y; start = 0)
    # Differentiable in the hazard, against central differences.
    f(h) = sum(CR.pressure(Recurrence(computed(h)), y; history = hh, start))
    ε = 1.0e-6
    bump(i) = [j == i ? ε : 0.0 for j in eachindex(hz)]
    fd = [(f(hz + bump(i)) - f(hz - bump(i))) / (2ε) for i in eachindex(hz)]
    @test ForwardDiff.gradient(f, hz) ≈ fd rtol = 1.0e-6
end
