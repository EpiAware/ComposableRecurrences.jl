# Delays as kernels: `delay_masses`, and the operators built from delays,
# from Distributions or from a type of their own, against the same operators
# built from the masses.

@testsnippet DelayCases begin
    using ComposableRecurrences, Distributions, LinearAlgebra
    CR = ComposableRecurrences
    masses(d, lags) = [pdf(d, l) for l in 0:(lags - 1)]
    # The masses from lag 1, as a Recurrence reads them.
    tail(d, lags) = masses(d, lags)[2:end]
end

@testitem "delay_masses: a vector is returned as it is" begin
    using ComposableRecurrences
    k = [0.2, 0.5, 0.3]
    @test ComposableRecurrences.delay_masses(k, 3) === k
    @test ComposableRecurrences.delay_masses(k, 5) === k
end

@testitem "delay_masses: a discrete distribution, lag 0 first" setup = [DelayCases] begin
    for d in (Poisson(2.5), NegativeBinomial(3, 0.4), Geometric(0.3))
        m = CR.delay_masses(d, 6)
        @test m isa Vector{Float64}
        @test length(m) == 6
        @test m ≈ masses(d, 6)
    end
    @test (@inferred CR.delay_masses(Poisson(2.0), 4)) ≈ masses(Poisson(2.0), 4)
end

@testitem "delay_masses: a continuous distribution names the censoring package" setup = [DelayCases] begin
    # Whether the censoring extension is loaded depends on which items ran
    # first in this process, so the error is checked directly here and end
    # to end in a fresh process below.
    err = try
        CR._no_censoring(Gamma(2.0, 1.5))
    catch e
        e
    end
    @test err isa ArgumentError
    @test occursin("CensoredDistributions", sprint(showerror, err))
    @test occursin("Gamma", sprint(showerror, err))
    # Anything else reaching the continuous fallback gets an error that
    # names no package.
    err = try
        CR._continuous_masses(:not_a_delay, 3, 1)
    catch e
        e
    end
    @test err isa ArgumentError
    @test occursin("Symbol", sprint(showerror, err))
    @test !occursin("CensoredDistributions", sprint(showerror, err))
end

@testitem "Continuous delays: an error naming CensoredDistributions without it" begin
    script = raw"""
    using ComposableRecurrences, Distributions, LinearAlgebra
    loaded(name) = any(k -> k.name == name, keys(Base.loaded_modules))
    println(loaded("CensoredDistributions"))
    names_it(f) = try
        f()
        false
    catch err
        err isa ArgumentError &&
            occursin("CensoredDistributions", sprint(showerror, err))
    end
    d = LogNormal(1.5, 0.75)
    g = Gamma(2.0, 1.0)
    println(
        all(
            names_it, (
                () -> ComposableRecurrences.delay_masses(d, 4),
                () -> Convolution(d; lags = 4),
                () -> Recurrence(g; lags = 4),
                () -> Recurrence(PerStratum([g, g]); lags = 4),
                () -> Convolution(TimeVarying([g, g]); lags = 4),
                () -> Recurrence(Pairwise(fill(g, 2, 2)); lags = 4),
                () -> Recurrence(Pairwise([1.0 0.0; 0.0 1.0] => g); lags = 4),
            )
        )
    )
    """
    project = Base.active_project()
    cmd = `$(Base.julia_cmd()) --startup-file=no --project=$project -e $script`
    lines = split(read(cmd, String), '\n'; keepempty = false)
    @test lines[1] == "false"
    @test lines[2] == "true"
end

@testitem "delay_lags: a bound, a quantile and a given length" setup = [DelayCases] begin
    using CensoredDistributions: interval_censored
    lags = CR.delay_lags
    d = Gamma(2.0, 2.5)
    # The first lag the delay's quantile falls in, against a scan.
    for d in (d, Exponential(0.01), LogNormal(3.0, 1.0), Poisson(2.5)),
            cutoff in (0.2, 1.0e-3, 1.0e-6), width in (1, 7)

        n = first(n for n in 0:(10^6) if cdf(d, n * width) >= 1 - cutoff)
        @test lags(d; cutoff, width) == n + 1
    end
    @test (@inferred lags(d)) === 25
    @test lags(interval_censored(d, 1.0)) in (24, 25)
    # A finite bound is the length, on whole lags.
    @test lags(truncated(d; upper = 20)) == 21
    @test lags(truncated(d; upper = 19.5)) == 21
    @test lags(truncated(d; upper = 0.9); width = 0.3) == 4
    @test lags(Dirac(3)) == 4
    # A given length is the length, whatever the delay's parameters and bound.
    for d in (d, Gamma(1.0, 1.0), truncated(d; upper = 20), Dirac(3))
        @test lags(d; max_delay = 100) == 101
        @test lags(d; max_delay = 24.1) == 26
        @test lags(d; max_delay = 28, width = 7) == 5
        @test lags(d; max_delay = 29, width = 7) == 6
    end
    # One that leaves out too much names the length needed.
    @test_throws "it needs max_delay >= 24" lags(d; max_delay = 22.9)
    # A bound may be cut where little lies past the length.
    long = truncated(d; upper = 60)
    @test lags(long) == 61
    @test lags(long; max_delay = 30.7) == 32
    @test lags(long; max_delay = 30.7, width = 7) == 6
    @test_throws "it needs max_delay >= 24" lags(long; max_delay = 10)
    @test lags(Poisson(1.0e-4); max_delay = 0) == 1
end

@testitem "delay_lags: masses, chains and delays that may not happen" setup = [DelayCases] begin
    lags = CR.delay_lags
    d = Gamma(2.0, 2.5)
    @test lags([0.2, 0.8]) == 2
    # A chain runs for the sum of its longest lags.
    @test lags((d, Dirac(3), [0.5, 0.5])) == lags(d) + 3 + 1
    @test length(CR.delay_masses((Dirac(3), [0.5, 0.5]), 5)) ==
        lags((Dirac(3), [0.5, 0.5]))
    # A delay that happens with probability `p` runs as long as the delay
    # when it happens, and one that never happens has lag 0 alone.
    struct Maybe{D}
        d::D
        p::Float64
    end
    Distributions.cdf(m::Maybe, x::Real) = m.p * cdf(m.d, x)
    Base.minimum(m::Maybe) = minimum(m.d)
    Base.maximum(m::Maybe) = maximum(m.d)
    @test lags(Maybe(d, 0.3)) == lags(d)
    @test lags(Maybe(d, 0.3); max_delay = 24) == lags(d)
    @test_throws ArgumentError lags(Maybe(d, 0.3); max_delay = 20)
    @test lags(Maybe(d, 0.0)) == 1
    @test lags(Maybe(d, 0.0); max_delay = 24) == 25
end

@testitem "delay_lags: checks its settings" setup = [DelayCases] begin
    d = Gamma(2.0, 2.5)
    for kwargs in (
            (; cutoff = 0), (; cutoff = 1), (; cutoff = NaN),
            (; width = 0), (; width = Inf), (; max_delay = -1),
            (; max_delay = Inf),
            (; max_delay = NaN), (; max_delay = "3"),
        )
        @test_throws ArgumentError CR.delay_lags(d; kwargs...)
    end
end

@testitem "delay_masses: censored and discrete laws against their CDF" begin
    using ComposableRecurrences, Distributions, CensoredDistributions
    using ComposableRecurrences: delay_masses
    # `P(lΔ <= D < (l + 1)Δ)` from the CDF just below each end.
    below(d, x) = x <= 0 ? 0.0 : cdf(d, x - 1.0e-6)
    masses(d, lags, width) = [
        below(d, (l + 1) * width) - below(d, l * width) for l in 0:(lags - 1)
    ]
    n = Poisson(2.0)
    for (d, width) in (
            (n, 1), (n, 2), (truncated(n; upper = 5), 1),
            (DiscreteNonParametric([0.5, 1.5], [0.5, 0.5]), 1),
            (n + 0.5, 1), (0.5 * n, 1), (0.1 * n, 0.1),
        )
        m = delay_masses(d, 6; width)
        @test m ≈ masses(d, 6, width) rtol = 1.0e-6
        @test all(>=(0), m) && sum(m) <= 1 + 1.0e-12
    end
    @test delay_masses(0.1 * n, 6; width = 0.1) ≈ pdf.(n, 0:5)
    # Single precision values, with the width in double precision.
    single = DiscreteNonParametric(
        Float32[0.6, 0.7, 1.4], Float32[0.2, 0.3, 0.5]
    )
    @test findall(>(0), delay_masses(single, 16; width = 0.1)) == [7, 8, 15]
    @test_throws "cannot have" delay_masses(
        interval_censored(Gamma(2.0, 2.0), 1), 4; width = 1.5
    )
    # A truncated interval censored delay has the masses of its intervals.
    c = interval_censored(Gamma(2.0, 2.0), 2.0)
    m = delay_masses(truncated(c; upper = 10), 6; width = 2)
    @test sum(m) ≈ 1
    @test m ≈ delay_masses(c, 6; width = 2) ./ cdf(Gamma(2.0, 2.0), 12)
    @test_throws "interval 2.0" delay_masses(truncated(c; upper = 10), 6)
    # The interval and the width compare in the interval's precision.
    f = interval_censored(Gamma(2.0f0, 1.0f0), 0.1f0)
    @test delay_masses(f, 3; width = 0.1) isa Vector{Float32}
    # No mass is negative in the tail.
    for d in (Gamma(2.0f0, 1.0f0), LogNormal(1.0f0, 0.3f0), Gamma(2.0, 1.0))
        @test all(>=(0), delay_masses(d, 60))
    end
end

@testitem "Delays: mass below zero is an error" begin
    using ComposableRecurrences, Distributions, CensoredDistributions
    using ComposableRecurrences: delay_lags, delay_masses
    for d in (
            Normal(5.0, 2.0), DiscreteUniform(-1, 3),
            interval_censored(Normal(5.0, 2.0), 1.0),
        )
        @test_throws "no mass below zero" delay_masses(d, 5)
        @test_throws "no mass below zero" delay_lags(d)
    end
    @test delay_lags(truncated(Normal(5.0, 2.0); lower = 0)) == 13
end

@testitem "delay_lags: the masses and operators on them" begin
    using ComposableRecurrences, Distributions, CensoredDistributions
    using ComposableRecurrences: delay_lags, delay_masses, nlags
    for d in (Gamma(2.0, 2.5), Poisson(3.0), truncated(Gamma(2.0); upper = 6)),
            width in (1, 7)

        lags = delay_lags(d; width)
        @test 1 - 1.0e-3 <= sum(delay_masses(d, lags; width)) <= 1 + 1.0e-12
        @test nlags(Convolution(d; lags, width)) == lags
        # A recurrence starts at lag 1.
        @test nlags(Recurrence(d; lags = lags + 1, width)) == lags
    end
    # `max_delay` is in the delay's unit.
    d = truncated(Gamma(2.0, 2.5); upper = 60)
    @test delay_lags(d; width = 7) == 10
    @test delay_lags(d; width = 7, max_delay = 28) == 5
    @test_throws "is NaN" delay_lags(Gamma(2.0, Inf; check_args = false))
    # Nothing of the delay lies within the length.
    @test_throws "leaves out 1.0" delay_lags(
        LogNormal(4.0, 0.01); max_delay = 5
    )
end

@testitem "nlags: the lags of each kernel form" begin
    using ComposableRecurrences, LinearAlgebra
    using ComposableRecurrences: Lags, Gather, Primary, nlags
    using ComposableRecurrences: exponential_history
    G = ones(2, 3) ./ 3
    @test nlags(Convolution(ones(3))) == 3
    for kernel in (
            ones(3), PerStratum(G), Pairwise(ones(2, 2, 3)),
            Lags([1, 3], [0.5, 0.5]),
            TimeVarying(ones(3, 4)), TimeVarying(ones(3, 4), Primary()),
            Gather(PerStratum(G), [1, 2, 1]),
            Pairwise(I => ones(2), I => ones(3)),
        )
        r = Recurrence(kernel)
        @test nlags(r) == 3
    end
    # A history of that length seeds every lag.
    r = Recurrence([0.2, 0.5, 0.3])
    h = exponential_history(1.0, 0.1, nlags(r))
    @test length(h) == 3
end

@testitem "Convolution: a delay distribution from lag 0" setup = [DelayCases] begin
    d = Poisson(1.5)
    x = [1.0, 3.0, 2.0, 5.0, 4.0, 1.0]
    c = @inferred Convolution(d; lags = 4)
    @test c.kernel ≈ masses(d, 4)
    @test c(x) ≈ Convolution(masses(d, 4))(x)
    c2 = Convolution(d; lags = 4, method = CR.Direct())
    @test c2(x) ≈ c(x)
    @test Convolution(d; lags = 1).kernel ≈ masses(d, 1)
    @test (@inferred Convolution(d)).kernel ≈ masses(d, CR.delay_lags(d))
end

@testitem "Recurrence: a delay distribution keeps its lag 0" setup = [DelayCases] begin
    d = NegativeBinomial(4, 0.6)
    # `lags` counts from lag 0, so 5 lags read 4 earlier outputs.
    r = @inferred Recurrence(d; lags = 5)
    @test CR.nlags(r) == 4
    R = fill(1.3, 8)
    h = ones(4)
    m = masses(d, 5)
    own(; kwargs...) = Recurrence(m[2:end]; same_day = m[1], kwargs...)
    @test r(R; history = h) ≈ own()(R; history = h)
    C = [0.9 0.1; 0.2 0.8]
    rc = Recurrence(d; lags = 5, coupling = C)
    @test rc.coupling == C
    RS, hS = fill(1.3, 2, 8), ones(2, 4)
    @test rc(RS; history = hS) ≈ own(; coupling = C)(RS; history = hS)
    @test_throws "leave same_day out" Recurrence(d; lags = 5, same_day = 0.1)
    @test CR.nlags(@inferred Recurrence(d)) == CR.delay_lags(d) - 1
end

@testitem "Delay distributions: lags is checked" setup = [DelayCases] begin
    d = Poisson(1.0)
    @test_throws ArgumentError Recurrence(d; lags = 1)
    @test_throws ArgumentError Recurrence(d; lags = 0)
    @test_throws ArgumentError Convolution(d; lags = 0)
    @test_throws ArgumentError Convolution(d; lags = 2.0)
    @test_throws ArgumentError Recurrence(PerStratum([d, d]); lags = 1)
    # A kernel of masses alone takes no `lags`.
    @test_throws ArgumentError Recurrence([0.3, 0.2]; lags = 5)
    @test_throws ArgumentError Convolution([0.3, 0.2]; lags = 5)
    @test_throws ArgumentError Recurrence(PerStratum(ones(2, 3)); lags = 4)
    err = try
        Recurrence(d; lags = 1)
    catch e
        e
    end
    @test occursin("lag 1", sprint(showerror, err))
end

@testitem "Delay distributions: a bare array needs a wrapper" setup = [DelayCases] begin
    ds = [Poisson(1.0), Poisson(2.0)]
    @test_throws ArgumentError Recurrence(ds; lags = 3)
    @test_throws ArgumentError Convolution(ds; lags = 3)
    @test_throws ArgumentError Recurrence(fill(Poisson(1.0), 2, 2); lags = 3)
    err = try
        Recurrence(fill(Poisson(1.0), 2, 2); lags = 3)
    catch e
        e
    end
    @test occursin(
        "PerStratum, Pairwise or TimeVarying", sprint(showerror, err)
    )
end

@testitem "delay_masses: a method of the wrong length is caught" setup = [DelayCases] begin
    struct ShortDelay <: DiscreteUnivariateDistribution end
    CR.delay_masses(::ShortDelay, lags; width = 1) = [1.0]
    @test_throws ArgumentError Convolution(ShortDelay(); lags = 3)
end

@testitem "PerStratum: a delay distribution per stratum" setup = [DelayCases] begin
    ds = [Poisson(1.0), Poisson(2.0), Geometric(0.5)]
    # A vector of one distribution type infers; a mixed one cannot.
    @inferred Recurrence(PerStratum([Poisson(1.0), Poisson(2.0)]); lags = 4)
    c = Convolution(PerStratum(ds); lags = 4)
    @test size(c.kernel.x) == (3, 4)
    r = Recurrence(PerStratum(ds); lags = 4)
    for (i, d) in enumerate(ds)
        @test c.kernel.x[i, :] ≈ masses(d, 4)
    end
    x = [1.0 2.0 3.0 4.0; 2.0 1.0 0.5 1.0; 3.0 3.0 1.0 2.0]
    @test c(x) ≈ Convolution(PerStratum(c.kernel.x))(x)
    h, G = ones(3, 3), c.kernel.x
    @test r(ones(3, 5); history = h) ≈ Recurrence(
        PerStratum(G[:, 2:end]); same_day = PerStratum(G[:, 1])
    )(ones(3, 5); history = h)
end

@testitem "TimeVarying: a delay distribution per time" setup = [DelayCases] begin
    ds = [Poisson(0.5 + t / 4) for t in 1:5]
    c = @inferred Convolution(TimeVarying(ds); lags = 3)
    @test c.kernel isa TimeVarying{CR.Secondary}
    @test size(c.kernel.x) == (3, 5)
    for (t, d) in enumerate(ds)
        @test c.kernel.x[:, t] ≈ masses(d, 3)
    end
    cp = Convolution(TimeVarying(ds, CR.Primary()); lags = 3)
    @test cp.kernel isa TimeVarying{CR.Primary}
    x = [1.0, 2.0, 4.0, 3.0, 1.0]
    @test cp(x) ≈ Convolution(TimeVarying(c.kernel.x, CR.Primary()))(x)
    r = @inferred Recurrence(TimeVarying(ds); lags = 3)
    G = c.kernel.x
    @test r(ones(5); history = ones(2)) ≈ Recurrence(
        TimeVarying(G[2:end, :]); same_day = TimeVarying(G[1, :])
    )(ones(5); history = ones(2))
end

@testitem "TimeVarying: a delay distribution per stratum and time" setup = [DelayCases] begin
    D = [Poisson(0.5 + s + t / 4) for s in 1:2, t in 1:4]
    c = @inferred Convolution(TimeVarying(PerStratum(D)); lags = 3)
    @test size(c.kernel.x.x) == (2, 3, 4)
    r = Recurrence(TimeVarying(PerStratum(D), CR.Primary()); lags = 3)
    @test CR._earlier_lags(r).kernel isa TimeVarying{CR.Primary}
    for s in 1:2, t in 1:4
        @test c.kernel.x.x[s, :, t] ≈ masses(D[s, t], 3)
        @test CR._earlier_lags(r).kernel.x.x[s, :, t] ≈ tail(D[s, t], 3)
    end
    P = [Poisson(0.5 + i + j + t / 4) for i in 1:2, j in 1:2, t in 1:4]
    rp = @inferred Recurrence(TimeVarying(Pairwise(P)); lags = 3)
    @test size(CR._earlier_lags(rp).kernel.x.x) == (2, 2, 2, 4)
    @test CR._earlier_lags(rp).kernel.x.x[1, 2, :, 3] ≈ tail(P[1, 2, 3], 3)
end

@testitem "Pairwise: a delay distribution per pair" setup = [DelayCases] begin
    D = [Poisson(1.0) Poisson(2.0); Geometric(0.4) Poisson(3.0)]
    @inferred Recurrence(Pairwise(fill(Poisson(1.0), 2, 2)); lags = 4)
    r = Recurrence(Pairwise(D); lags = 4)
    @test size(CR._earlier_lags(r).kernel.x) == (2, 2, 3)
    for i in 1:2, j in 1:2
        @test CR._earlier_lags(r).kernel.x[i, j, :] ≈ tail(D[i, j], 4)
    end
end

@testitem "Pairwise routes: delay distributions on routes" setup = [DelayCases] begin
    C1 = [0.9 0.1; 0.1 0.9]
    C2 = [0.0 0.4; 0.4 0.0]
    d1, d2 = Poisson(1.0), NegativeBinomial(2, 0.5)
    r = Recurrence(Pairwise(C1 => d1, C2 => d2); lags = 5)
    @test CR._earlier_lags(r).kernel.couplings == (C1, C2)
    @test CR._earlier_lags(r).kernel.kernels[1] ≈ tail(d1, 5)
    @test CR._earlier_lags(r).kernel.kernels[2] ≈ tail(d2, 5)
    # A route of masses beside a route of a distribution.
    g = [0.5, 0.3]
    mixed = Recurrence(Pairwise(C1 => g, C2 => d2); lags = 5)
    @test CR._earlier_lags(mixed).kernel.kernels[1] == g
    @test CR._earlier_lags(mixed).kernel.kernels[2] ≈ tail(d2, 5)
    # A route kernel per stratum.
    ps = Recurrence(Pairwise(C1 => PerStratum([d1, d2])); lags = 3)
    @test CR._earlier_lags(ps).kernel.x[2, :] ≈ tail(d2, 3)
    @test CR.nlags(Recurrence(Pairwise(C1 => d1, C2 => d2))) ==
        max(CR.delay_lags(d1), CR.delay_lags(d2)) - 1
    @test_throws ArgumentError Recurrence(Pairwise(C1 => d1); lags = 1)
    # Routes of arrays alone take no `lags`.
    arrays = Pairwise(C1 => [0.5, 0.3], C2 => [0.1, 0.1, 0.2])
    @test_throws ArgumentError Recurrence(arrays; lags = 4)
end

@testitem "Discrete delays: a width sums whole lags" setup = [DelayCases] begin
    for (d, n) in ((Poisson(6.0), 7), (NegativeBinomial(3, 0.4), 2))
        by_hand = [sum(pdf(d, n * l + j) for j in 0:(n - 1)) for l in 0:4]
        m = @inferred CR.delay_masses(d, 5; width = n)
        @test m ≈ by_hand
        @test CR.delay_masses(d, 5; width = float(n)) ≈ by_hand
        @test Convolution(d; lags = 5, width = n).kernel ≈ by_hand
        r = Recurrence(d; lags = 5, width = n)
        @test CR._earlier_lags(r).kernel ≈ by_hand[2:end]
    end
    @test CR.delay_masses(Poisson(2.0), 4; width = 1) == masses(Poisson(2.0), 4)
    for width in (0.25, 1.5, 0, -2)
        @test_throws ArgumentError CR.delay_masses(Poisson(2.0), 4; width)
    end
    err = try
        Convolution(Poisson(2.0); lags = 4, width = 0.25)
    catch e
        e
    end
    @test occursin("whole number", sprint(showerror, err))
end

@testitem "Delay distributions: width is checked" setup = [DelayCases] begin
    k = [0.2, 0.5, 0.3]
    @test CR.delay_masses(k, 3; width = 7) === k
    d = Poisson(1.0)
    for width in (0, -1, :week, nothing)
        @test_throws ArgumentError Convolution(d; lags = 3, width)
        @test_throws ArgumentError Recurrence(d; lags = 3, width)
    end
    # A width needs a kernel of delays.
    @test_throws ArgumentError Convolution(k; width = 7)
    @test_throws ArgumentError Recurrence(k; width = 7)
    @test_throws ArgumentError Recurrence(k; lags = 3, width = 7)
    @test_throws "for a kernel of delays" Recurrence(k; width = 7)
    @test Convolution(k; width = 1).kernel === k
end

@testitem "Discrete delays: gradients reach the parameters on a width" setup = [ReferenceAD, DelayCases] begin
    x = [1.0, 3.0, 2.0, 5.0, 4.0, 1.0]
    conv(λ) = sum(Convolution(Poisson(λ); lags = 4, width = 2)(x))
    g = ReferenceAD.derivative(conv, 1.5)
    ϵ = 1.0e-6
    @test g ≈ (conv(1.5 + ϵ) - conv(1.5 - ϵ)) / 2ϵ rtol = 1.0e-6
    @test g != 0
end

@testitem "Delay distributions: gradients reach the parameters" setup = [ReferenceAD, DelayCases] begin
    using ForwardDiff
    x = [1.0, 3.0, 2.0, 5.0, 4.0, 1.0]
    conv(λ) = sum(Convolution(Poisson(λ); lags = 4)(x))
    rec(λ) = sum(
        Recurrence(Poisson(λ); lags = 4)(fill(1.1, 6); history = ones(3))
    )
    strata(λ) = sum(
        Recurrence(PerStratum([Poisson(λ), Poisson(2λ)]); lags = 4)(
            fill(1.1, 2, 6); history = ones(2, 3)
        )
    )
    for f in (conv, rec, strata)
        g = ReferenceAD.derivative(f, 1.5)
        ϵ = 1.0e-6
        @test g ≈ (f(1.5 + ϵ) - f(1.5 - ϵ)) / 2ϵ rtol = 1.0e-6
        @test g != 0
    end
end

@testitem "Pairwise routes: arrays alone hold no delays" setup = [DelayCases] begin
    using SparseArrays
    routes = Pairwise(
        [0.9 0.1; 0.1 0.9] => [0.5, 0.3], sparse([0.0 0.4; 0.4 0.0]) => [
            0.1, 0.2, 0.3,
        ]
    )
    folded = Pairwise(0.5I => [0.5, 0.3], 0.2I => [0.1, 0.2])
    R = fill(1.2, 2, 6)
    h = ones(2, 3)
    for rs in (routes, folded)
        r = @inferred Recurrence(rs)
        @test_throws ArgumentError Recurrence(rs; lags = 4)
        @test typeof(@inferred Recurrence(rs; coupling = I)) == typeof(r)
    end
    @test !(@inferred CR._has_delays(typeof(routes)))
    @test @inferred CR._has_delays(
        typeof(Pairwise(I => Poisson(1.0), I => [0.1]))
    )
end

@testsnippet ChainedDelays begin
    using ComposableRecurrences, Distributions, LinearAlgebra
    CR = ComposableRecurrences
    # The full linear convolution of `a` and `b`, by the definition.
    function full(a, b)
        c = zeros(promote_type(eltype(a), eltype(b)), length(a) + length(b) - 1)
        for i in eachindex(a), j in eachindex(b)
            c[i + j - 1] += a[i] * b[j]
        end
        return c
    end
    cut(c, lags) = [
        l < length(c) ? c[l + 1] : zero(eltype(c)) for l in 0:(lags - 1)
    ]
end

@testitem "delay_masses: a chain of mass vectors is their full convolution" setup = [ChainedDelays] begin
    a = [0.1 * l for l in 1:6] ./ 2.1
    b = [0.4, 0.3, 0.2, 0.1]
    @test (@inferred CR.delay_masses((a, b), 9)) ≈ full(a, b)
    # Cut before the end, and zeros past it.
    @test CR.delay_masses((a, b), 4) ≈ full(a, b)[1:4]
    @test CR.delay_masses((a, b), 12) ≈ cut(full(a, b), 12)
    @test CR.delay_masses((b, a), 9) ≈ CR.delay_masses((a, b), 9)
    # Three links, and one.
    c = [0.7, 0.3]
    @test (@inferred CR.delay_masses((a, b, c), 10)) ≈ full(full(a, b), c)
    @test CR.delay_masses((a,), 8) == cut(a, 8)
    @test CR.delay_masses((a, (b, c)), 10) ≈ full(full(a, b), c)
    # The convolution of `b` padded with zeros, as a series.
    padded = Convolution(a)(vcat(b, zeros(length(a) - 1)))
    @test CR.delay_masses((a, b), 9) ≈ padded
    # Integer masses keep their type.
    @test CR.delay_masses(([1, 2], [3, 4]), 3) == [3, 10, 8]
    @test !CR._isdelay(Tuple{})
    @test CR._isdelay(Tuple{Vector{Float64}, Vector{Float64}})
    @test CR._isdelay(Tuple{Vector{Float64}, Tuple{Vector{Float64}}})
    @test !CR._isdelay(Tuple{Float64, Float64})
    @test !CR._isdelay(Tuple{Vector{Float64}, Symbol})
    @test !CR._isdelay(Tuple{Vararg{Vector{Float64}}})
    # A union of tuple types is a delay when each member is.
    @test CR._isdelay(
        Union{Tuple{Vector{Float64}}, Tuple{Vector{Float64}, Vector{Float64}}}
    )
    @test !CR._isdelay(Union{Tuple{Vector{Float64}}, Tuple{Float64}})
    @test !CR._isdelay(Tuple{Vector{Poisson{Float64}}, Vector{Float64}})
    @test_throws ArgumentError Convolution(
        (Poisson.([1.0, 2.0]), [0.5, 0.5]); lags = 3
    )
end

@testitem "Chained delays: as kernels" setup = [ChainedDelays] begin
    a, b = [0.5, 0.3, 0.2], [0.6, 0.4]
    c = @inferred Convolution((a, b); lags = 4)
    @test c.kernel ≈ full(a, b)
    r = @inferred Recurrence((a, b); lags = 4, coupling = [0.9 0.1; 0.2 0.8])
    @test CR._earlier_lags(r).kernel ≈ full(a, b)[2:end]
    x = [1.0, 3.0, 2.0, 5.0, 4.0]
    @test c(x) ≈ Convolution(full(a, b))(x)
    # Delays chain through their own masses.
    d, e = Poisson(1.5), Geometric(0.4)
    m(d) = pdf.(d, 0:5)
    @test Convolution((d, e); lags = 6).kernel ≈ cut(full(m(d), m(e)), 6)
    @test Convolution((d, b); lags = 6).kernel ≈ cut(full(m(d), b), 6)
    # On a width, each delay's masses are on lags of that width.
    @test Convolution((d, e); lags = 3, width = 2).kernel ≈ cut(
        full(
            CR.delay_masses(d, 3; width = 2), CR.delay_masses(e, 3; width = 2)
        ), 3
    )
    # A chain per stratum.
    d2, e2 = Poisson(2.5), Geometric(0.6)
    ps = @inferred Recurrence(PerStratum([(d, e), (d2, e2)]); lags = 4)
    @test CR._earlier_lags(ps).kernel.x[2, :] ≈
        cut(full(m(d2), m(e2)), 4)[2:end]
    @test Convolution((a, b)).kernel ≈ full(a, b)
    @test CR.nlags(Recurrence((a, b))) == length(a) + length(b) - 2
    # A tuple of anything else is no delay, so it keeps the kernel errors.
    @test_throws ArgumentError Convolution((a, :not_a_delay); lags = 3)
    @test_throws ArgumentError Convolution((0.5, 0.5))
end

@testitem "Chained delays: the Jacobian is the convolution transposed" setup = [ReferenceAD, ChainedDelays] begin
    a = [0.5, 0.3, 0.2]
    b = [0.6, 0.3, 0.1, 0.05]
    function toeplitz(v, lags, n)
        return [
            0 <= l - j < length(v) ? v[l - j + 1] : 0.0 for l in 0:(lags - 1),
                j in 0:(n - 1)
        ]
    end
    for lags in (3, 6, 8)
        Ja = ReferenceAD.jacobian(a -> CR.delay_masses((a, b), lags), a)
        Jb = ReferenceAD.jacobian(b -> CR.delay_masses((a, b), lags), b)
        # Entry `(l, j)` of the Jacobian in `a` is `b[l - j]`, and in `b` it
        # is `a[l - j]`.
        @test Ja == toeplitz(b, lags, length(a))
        @test Jb == toeplitz(a, lags, length(b))
    end
    # Through a distribution's parameter, and the operator built from it.
    x = [1.0, 3.0, 2.0, 5.0, 4.0, 1.0]
    conv(λ) = sum(Convolution((Poisson(λ), b); lags = 5)(x))
    g = ReferenceAD.derivative(conv, 1.5)
    ϵ = 1.0e-6
    @test g ≈ (conv(1.5 + ϵ) - conv(1.5 - ϵ)) / 2ϵ rtol = 1.0e-6
    @test g != 0
end

@testsnippet OwnDelay begin
    using ComposableRecurrences, LinearAlgebra
    CR = ComposableRecurrences
    # A delay type that is not a Distributions type, with its own method,
    # which serves a width of 1 only.
    struct GeometricDelay{T}
        p::T
    end
    function CR.delay_masses(d::GeometricDelay, lags; width = 1)
        isone(width) || throw(ArgumentError("whole units only"))
        return map(l -> d.p * (1 - d.p)^l, 0:(lags - 1))
    end
    masses(d, lags) = CR.delay_masses(d, lags)
    tail(d, lags) = masses(d, lags)[2:end]
end

@testitem "A delay type of its own: one delay" setup = [OwnDelay] begin
    d = GeometricDelay(0.4)
    @test CR._isdelay(GeometricDelay{Float64})
    @test !CR._isdelay(Vector{Float64})
    @test !CR._isdelay(Float64)
    c = @inferred Convolution(d; lags = 4)
    @test c.kernel ≈ masses(d, 4)
    r = @inferred Recurrence(d; lags = 4, coupling = [0.9 0.1; 0.2 0.8])
    @test CR._earlier_lags(r).kernel ≈ tail(d, 4)
    x = [1.0, 3.0, 2.0, 5.0, 4.0]
    @test c(x) ≈ Convolution(masses(d, 4))(x)
    @test_throws "give `lags`" Convolution(d)
    @test_throws "give `lags`" Recurrence(d)
    @test_throws ArgumentError Recurrence(d; lags = 1)
end

@testitem "A delay type of its own: in each wrapper" setup = [OwnDelay] begin
    ds = [GeometricDelay(0.2), GeometricDelay(0.5), GeometricDelay(0.7)]
    ps = @inferred Recurrence(PerStratum(ds); lags = 4)
    @test size(CR._earlier_lags(ps).kernel.x) == (3, 3)
    @test CR._earlier_lags(ps).kernel.x[2, :] ≈ tail(ds[2], 4)
    tv = @inferred Convolution(TimeVarying(ds); lags = 3)
    @test tv.kernel.x[:, 3] ≈ masses(ds[3], 3)
    D = [GeometricDelay(0.1 * (i + j)) for i in 1:2, j in 1:2]
    pw = @inferred Recurrence(Pairwise(D); lags = 4)
    @test CR._earlier_lags(pw).kernel.x[2, 1, :] ≈ tail(D[2, 1], 4)
    G = [GeometricDelay(0.1 * (s + t)) for s in 1:2, t in 1:3]
    tvs = @inferred Recurrence(TimeVarying(PerStratum(G)); lags = 3)
    @test CR._earlier_lags(tvs).kernel.x.x[2, :, 3] ≈ tail(G[2, 3], 3)
    C1 = [0.9 0.1; 0.1 0.9]
    rt = Recurrence(Pairwise(C1 => ds[1], 0.5I => [0.2, 0.1]); lags = 4)
    @test CR._earlier_lags(rt).kernel.kernels[1] ≈ tail(ds[1], 4)
    @test CR._earlier_lags(rt).kernel.kernels[2] == [0.2, 0.1]
    @test_throws ArgumentError Recurrence(Pairwise(C1 => ds[1]))
    @test_throws ArgumentError Recurrence(ds; lags = 3)
end

@testitem "A delay type of its own: a width" setup = [OwnDelay] begin
    # A method with `width`: the masses of `width` units summed for a lag.
    struct SteppedDelay
        p::Float64
    end
    function CR.delay_masses(d::SteppedDelay, lags; width = 1)
        q = (1 - d.p)^width
        return map(l -> (1 - q) * q^l, 0:(lags - 1))
    end
    units = CR.delay_masses(SteppedDelay(0.3), 12)
    c = @inferred Convolution(SteppedDelay(0.3); lags = 4, width = 3)
    @test c.kernel ≈ vec(sum(reshape(units, 3, :); dims = 1))
    r = Recurrence(SteppedDelay(0.3); lags = 4, width = 3)
    @test CR._earlier_lags(r).kernel ≈ c.kernel[2:end]
    # A method that serves a width of 1 only still takes the keyword.
    @test Convolution(GeometricDelay(0.4); lags = 4, width = 1).kernel ≈
        masses(GeometricDelay(0.4), 4)
    @test_throws ArgumentError Convolution(
        GeometricDelay(0.4); lags = 4, width = 2
    )
    # The operators always pass `width`, so a method without it is a
    # MethodError, even at a width of 1.
    struct UnitDelay end
    CR.delay_masses(::UnitDelay, lags) = fill(0.25, lags)
    @test CR._isdelay(UnitDelay)
    @test_throws MethodError Convolution(UnitDelay(); lags = 4)
end

@testitem "A delay type of its own: gradients reach the parameter" setup = [ReferenceAD, OwnDelay] begin
    x = [1.0, 3.0, 2.0, 5.0, 4.0, 1.0]
    conv(p) = sum(Convolution(GeometricDelay(p); lags = 4)(x))
    rec(p) = sum(
        Recurrence(GeometricDelay(p); lags = 4)(fill(1.1, 6); history = ones(3))
    )
    for f in (conv, rec)
        g = ReferenceAD.derivative(f, 0.4)
        ϵ = 1.0e-6
        @test g ≈ (f(0.4 + ϵ) - f(0.4 - ϵ)) / 2ϵ rtol = 1.0e-6
        @test g != 0
    end
end

@testsnippet CensoredDelays begin
    using ComposableRecurrences, Distributions, CensoredDistributions
    CR = ComposableRecurrences
    censored(d, lags) =
        [
        pdf(
            double_interval_censored(d, Uniform(0, 1); interval = 1), l
        ) for l in 0:(lags - 1)
    ]
    # The double interval censored mass on lag `l`, by hand: the primary
    # event uniform on `[0, Δ)`, the delay read on `[lΔ, (l + 1)Δ)`, the
    # average over the primary event by the midpoint rule.
    function by_hand(d, l, Δ; n = 4000)
        us = ((1:n) .- 0.5) .* (Δ / n)
        return sum(u -> cdf(d, (l + 1) * Δ - u) - cdf(d, l * Δ - u), us) / n
    end
end

@testitem "Continuous delays: double interval censored with the defaults" setup = [CensoredDelays] begin
    for d in (LogNormal(1.5, 0.75), Gamma(2.0, 3.0))
        m = @inferred CR.delay_masses(d, 30)
        @test m isa Vector{Float64}
        @test m ≈ censored(d, 30)
        @test CR.delay_masses(d, 30; width = 1) ≈ m
        @test m ≈ [by_hand(d, l, 1) for l in 0:29] atol = 1.0e-8
    end
    @test CR._isdelay(LogNormal{Float64})
    # A single precision delay keeps its number type.
    m32 = CR.delay_masses(LogNormal(1.5f0, 0.75f0), 30)
    @test m32 isa Vector{Float32}
    @test m32 ≈ CR.delay_masses(LogNormal(1.5, 0.75), 30) rtol = 1.0e-3
end

@testitem "Continuous delays: as kernels" setup = [CensoredDelays] begin
    d = LogNormal(1.5, 0.75)
    c = @inferred Convolution(d; lags = 30)
    @test c.kernel ≈ censored(d, 30)
    g = Gamma(2.0, 3.0)
    r = @inferred Recurrence(g; lags = 20)
    @test CR._earlier_lags(r).kernel ≈ censored(g, 20)[2:end]
    ps = Recurrence(PerStratum([g, Gamma(3.0, 2.0)]); lags = 6)
    @test CR._earlier_lags(ps).kernel.x[2, :] ≈
        censored(Gamma(3.0, 2.0), 6)[2:end]
    # A discrete and a continuous delay on separate routes.
    mixed = Pairwise(
        [0.9 0.1; 0.1 0.9] => Poisson(2.0), [0.0 0.4; 0.4 0.0] => g
    )
    rt = Recurrence(mixed; lags = 6)
    @test CR._earlier_lags(rt).kernel.kernels[2] ≈ censored(g, 6)[2:end]
end

@testitem "Continuous delays: gradients reach the parameters" setup = [ReferenceAD, CensoredDelays] begin
    x = [1.0, 3.0, 2.0, 5.0, 4.0, 1.0, 2.0, 3.0]
    conv(μ) = sum(Convolution(LogNormal(μ, 0.75); lags = 8)(x))
    g = ReferenceAD.derivative(conv, 1.2)
    ϵ = 1.0e-6
    @test g ≈ (conv(1.2 + ϵ) - conv(1.2 - ϵ)) / 2ϵ rtol = 1.0e-5
    @test g != 0
end

# The law has no `params`, so nothing can rebuild it with plain values.
@testitem "Continuous delays: gradients of a law without `params`" setup = [ReferenceAD, CensoredDelays] begin
    struct OwnExponential{T} <: ContinuousUnivariateDistribution
        rate::T
    end
    Distributions.partype(::OwnExponential{T}) where {T} = T
    Distributions.minimum(::OwnExponential) = 0.0
    Distributions.maximum(::OwnExponential) = Inf
    Distributions.pdf(d::OwnExponential, x::Real) = d.rate * exp(-d.rate * x)
    Distributions.logpdf(d::OwnExponential, x::Real) = log(d.rate) - d.rate * x
    Distributions.cdf(d::OwnExponential, x::Real) = -expm1(-d.rate * x)
    Distributions.logcdf(d::OwnExponential, x::Real) = log(cdf(d, x))
    Distributions.ccdf(d::OwnExponential, x::Real) = exp(-d.rate * x)
    Distributions.logccdf(d::OwnExponential, x::Real) = -d.rate * x
    Distributions.quantile(d::OwnExponential, p::Real) = -log1p(-p) / d.rate
    scored(law) = r -> sum(sin.(1:8) .* CR.delay_masses(law(r), 8))
    named(r) = Exponential(inv(r))
    @test scored(OwnExponential)(0.3) ≈ scored(named)(0.3)
    @test ReferenceAD.derivative(scored(OwnExponential), 0.3) ≈
        ReferenceAD.derivative(scored(named), 0.3)
end

@testitem "Continuous delays: a weekly width on a daily delay" setup = [CensoredDelays] begin
    d = Gamma(2.0, 3.0)
    m = @inferred CR.delay_masses(d, 5; width = 7)
    @test m ≈ [by_hand(d, l, 7) for l in 0:4] atol = 1.0e-8
    # Censoring on weeks by hand with CensoredDistributions.
    weeks = double_interval_censored(d, Uniform(0, 7); interval = 7)
    @test m ≈ [pdf(weeks, 7l) for l in 0:4]
    @test CR.delay_masses(d, 5; width = 7.0) ≈ m
    c = @inferred Convolution(d; lags = 5, width = 7)
    @test c.kernel ≈ m
    r = @inferred Recurrence(d; lags = 5, width = 7)
    @test CR._earlier_lags(r).kernel ≈ m[2:end]
    ps = Recurrence(PerStratum([d, Gamma(3.0, 2.0)]); lags = 5, width = 7)
    @test CR._earlier_lags(ps).kernel.x[1, :] ≈ m[2:end]
end

@testitem "Continuous delays: a quarter-day width on a daily delay" setup = [CensoredDelays] begin
    d = LogNormal(1.5, 0.75)
    m = CR.delay_masses(d, 80; width = 0.25)
    @test m ≈ [by_hand(d, l, 0.25) for l in 0:79] atol = 1.0e-8
    @test Convolution(d; lags = 80, width = 0.25).kernel ≈ m
    # Lags count steps, so 80 quarter days cover the 20 days of 20 daily
    # lags. The primary event spans one lag, a quarter day here, so the
    # sums of four quarter days are not the daily masses, whose primary
    # event spans a day.
    daily = CR.delay_masses(d, 20)
    @test sum(m) ≈ sum(daily) atol = 0.01
    @test !(vec(sum(reshape(m, 4, :); dims = 1)) ≈ daily)
end

@testitem "Continuous delays: gradients reach the parameters on a width" setup = [ReferenceAD, CensoredDelays] begin
    x = [1.0, 3.0, 2.0, 5.0, 4.0, 1.0, 2.0, 3.0]
    conv(μ) = sum(Convolution(LogNormal(μ, 0.75); lags = 4, width = 7)(x))
    g = ReferenceAD.derivative(conv, 1.2)
    ϵ = 1.0e-6
    @test g ≈ (conv(1.2 + ϵ) - conv(1.2 - ϵ)) / 2ϵ rtol = 1.0e-5
    @test g != 0
end

@testitem "Censored delays: a regular IntervalCensored gives its masses" setup = [CensoredDelays] begin
    d = Gamma(2.0, 3.0)
    # The masses are the interval masses on the lags, whatever the
    # underlying distribution has censored already.
    ic = interval_censored(d, 1.0)
    m = @inferred CR.delay_masses(ic, 12)
    @test m isa Vector{Float64}
    @test m ≈ [cdf(d, l + 1) - cdf(d, l) for l in 0:11]
    @test Convolution(ic; lags = 12).kernel ≈ m
    r = Recurrence(ic; lags = 12)
    @test CR._earlier_lags(r).kernel ≈ m[2:end]
    # The same masses as double interval censoring when the primary event
    # is censored by hand.
    pc = primary_censored(d, Uniform(0, 1))
    dic = interval_censored(pc, 1.0)
    @test CR.delay_masses(dic, 12) ≈ CR.delay_masses(d, 12)
    # An integer width reads the same intervals as a float one.
    wk = interval_censored(d, 7)
    @test CR.delay_masses(wk, 5; width = 7) ≈
        [cdf(d, 7 * (l + 1)) - cdf(d, 7 * l) for l in 0:4]
    @test CR.delay_masses(wk, 5; width = 7.0) ≈ CR.delay_masses(
        wk, 5; width = 7
    )
    @test CR._isdelay(typeof(ic))
    # A single precision delay keeps its number type.
    m32 = CR.delay_masses(interval_censored(Gamma(2.0f0, 3.0f0), 1.0f0), 8)
    @test m32 isa Vector{Float32}
    @test m32 ≈ [
        cdf(Gamma(2.0, 3.0), l + 1) - cdf(Gamma(2.0, 3.0), l) for l in 0:7
    ] rtol = 1.0e-4
end

@testitem "Censored delays: an IntervalCensored of another width is rejected" setup = [CensoredDelays] begin
    d = Gamma(2.0, 3.0)
    err = try
        CR.delay_masses(interval_censored(d, 7.0), 5; width = 1)
    catch e
        e
    end
    @test err isa ArgumentError
    @test occursin("7.0", sprint(showerror, err))
    @test occursin("width 1", sprint(showerror, err))
    # Irregular intervals have no lags.
    err = try
        CR.delay_masses(interval_censored(d, [0.0, 2.0, 5.0, 10.0]), 3)
    catch e
        e
    end
    @test err isa ArgumentError
    @test occursin("arbitrary", sprint(showerror, err))
    @test_throws ArgumentError Convolution(
        interval_censored(d, 2.0); lags = 4
    )
end

@testitem "Censored delays: a PrimaryCensored delay is rejected, not censored twice" setup = [CensoredDelays] begin
    d = Gamma(2.0, 3.0)
    pc = primary_censored(d, Uniform(0, 1))
    for delay in (pc, truncated(pc; upper = 20.0))
        err = try
            CR.delay_masses(delay, 5)
        catch e
            e
        end
        @test err isa ArgumentError
        @test occursin("primary event", sprint(showerror, err))
        @test occursin("second time", sprint(showerror, err))
        @test_throws ArgumentError Convolution(delay; lags = 5)
        @test_throws ArgumentError Recurrence(delay; lags = 5)
        @test_throws ArgumentError Recurrence(
            PerStratum([delay, delay]); lags = 5
        )
    end
    # A truncated delay that is not primary censored is still censored.
    td = truncated(d; upper = 20.0)
    @test CR.delay_masses(td, 5) ≈ censored(td, 5)
end

@testitem "Censored delays: gradients reach an IntervalCensored delay" setup = [ReferenceAD, CensoredDelays] begin
    x = [1.0, 3.0, 2.0, 5.0, 4.0, 1.0, 2.0, 3.0]
    conv(μ) = sum(
        Convolution(interval_censored(LogNormal(μ, 0.75), 1.0); lags = 8)(x)
    )
    g = ReferenceAD.derivative(conv, 1.2)
    ϵ = 1.0e-6
    @test g ≈ (conv(1.2 + ϵ) - conv(1.2 - ϵ)) / 2ϵ rtol = 1.0e-5
    @test g != 0
end

@testitem "Continuous delays: the masses sum to the censored CDF" setup = [CensoredDelays] begin
    using CensoredDistributions: primary_censored
    # On CensoredDistributions 0.2 the support of a primary censored delay
    # ignored the primary window, so the last bin was counted twice and the
    # masses summed past the CDF (1.00072 for this delay at 16 lags).
    d = Gamma(2.0, 3.0)
    L = 16
    m = CR.delay_masses(d, L)
    pc = primary_censored(d, Uniform(0, 1))
    @test sum(m) ≈ cdf(pc, L) atol = 1.0e-12
    @test sum(m) <= 1
    @test m ≈ [cdf(pc, l + 1) - cdf(pc, l) for l in 0:(L - 1)] atol = 1.0e-12
end

@testitem "delay_masses: a mass far in the tail keeps its digits" begin
    using ComposableRecurrences, CensoredDistributions, Distributions
    CR = ComposableRecurrences
    # The masses as differences of the CDF in 2048 bits.
    function exact(d, lags)
        return setprecision(BigFloat, 2048) do
            b = typeof(d).name.wrapper(big.(params(d))...)
            q = primary_censored(b, Uniform(big(0.0), big(1.0)))
            F = [l == 0 ? big(0.0) : cdf(q, big(float(l))) for l in 0:lags]
            Float64.(diff(F))
        end
    end
    # Delays across the priors of a nowcast, a mean log delay of `Normal(1, 1)`
    # and a half normal spread, and the Weibull delays with the same ranges.
    ps = (0.1, 0.3, 0.5, 0.7, 0.9)
    μs = quantile.(Normal(1, 1), ps)
    σs = quantile.(truncated(Normal(); lower = 0), ps)
    for μ in μs, σ in σs, d in (LogNormal(μ, σ), Weibull(1 / σ, exp(μ)))
        m, truth = CR.delay_masses(d, 20), exact(d, 20)
        held = truth .> 1.0e-300
        @test m[held] ≈ truth[held] rtol = 1.0e-12
        @test all(abs.(m[held] ./ truth[held] .- 1) .< 1.0e-5)
    end
    # A truncation far out scales the masses it keeps.
    d = LogNormal(0.0, 0.34)
    c = double_interval_censored(d, Uniform(0.0, 1.0); interval = 1.0)
    m = CR.delay_masses(truncated(c; upper = 25), 30)
    @test m[1:26] ./ exact(d, 26) ≈ ones(26) rtol = 1.0e-5
    @test all(iszero, m[27:30])
    # Bounds on the start of an interval and inside one, against the CDF.
    c = interval_censored(Gamma(2.0, 3.0), 1.0)
    for d in (
            truncated(c; lower = 0.5), truncated(c; lower = 1.0),
            truncated(c, 1.5, 6.5), truncated(c, 2.0, 6.0),
        )
        m = CR.delay_masses(d, 60)
        @test m ≈ diff([0.0; cdf.(d, 0.5:59.5)])
        @test sum(m) ≈ 1 rtol = 1.0e-6
    end
    # A discrete delay off the integers.
    m = CR.delay_masses(0.5 * Poisson(1.0), 14)
    @test m[14] ≈ pdf(Poisson(1.0), 26) + pdf(Poisson(1.0), 27) rtol = 1.0e-10
end

@testitem "delay_masses: censored delays are differences of the CDF" begin
    using ComposableRecurrences, CensoredDistributions, Distributions
    CR = ComposableRecurrences
    masses(d, lags, w) = [
        cdf(d, (l + 0.5) * w) - (l == 0 ? 0.0 : cdf(d, (l - 0.5) * w))
            for l in 0:(lags - 1)
    ]
    for dist in (Gamma(2.0, 1.5), LogNormal(1.2, 0.6), Weibull(1.5, 3.0))
        d = double_interval_censored(dist, Uniform(0.0, 1.0); interval = 1.0)
        @test CR.delay_masses(dist, 14) ≈ masses(d, 14, 1.0)
        @test CR.delay_masses(d, 14) ≈ masses(d, 14, 1.0)
    end
    short = double_interval_censored(
        Gamma(2.0, 1.5), Uniform(0.0, 1.0); upper = 15.0, interval = 1.0
    )
    @test CR.delay_masses(short, 20) ≈ masses(short, 20, 1.0)
    @test sum(CR.delay_masses(short, 20)) ≈ 1
    @test CR.delay_masses(short, 0) == Float64[]
    single = CR.delay_masses(Gamma(2.0f0, 1.5f0), 10; width = 0.5f0)
    @test eltype(single) == Float32
    @test single ≈ CR.delay_masses(Gamma(2.0, 1.5), 10; width = 0.5)
end

@testitem "Operators: max_delay is the lags of the delays it keeps" setup = [DelayCases] begin
    a, b = Poisson(1.0), Binomial(4, 0.4)
    # Wrappers compare by identity, so a kernel is compared by the values in it.
    values_in(x::Union{Number, Nothing, AbstractArray{<:Number}}) = x
    values_in(x) = map(i -> values_in(getfield(x, i)), 1:nfields(x))
    same(p, q) = values_in(p.kernel) == values_in(q.kernel)
    for op in (Convolution, Recurrence)
        @test same(op(a; max_delay = 6), op(a; lags = 7))
        @test same(op(a; max_delay = 9, width = 3), op(a; lags = 4, width = 3))
        @test same(op(a; max_delay = 2, cutoff = 0.1), op(a; lags = 3))
        ds = [a b; b a]
        for kernel in (
                PerStratum([a, b]), TimeVarying([a, b, a]),
                TimeVarying([a, b, a], CR.Primary()),
                TimeVarying(PerStratum(ds)),
            )
            @test same(op(kernel; max_delay = 6), op(kernel; lags = 7))
        end
        # One delay of several that runs on is an error.
        @test_throws "leaves out" op(a; max_delay = 2)
        for kernel in (PerStratum([b, a]), TimeVarying(PerStratum(ds)))
            @test_throws "leaves out" op(kernel; max_delay = 4)
        end
        moves = [0.9 0.2; 0.1 0.8]
        moving = CR.Moving(PerStratum([a, b]), moves)
        @test same(op(moving; max_delay = 6), op(moving; lags = 7))
        @test_throws "leaves out" op(moving; max_delay = 4)
        @test_throws "max_delay is a finite number" op(a; max_delay = Inf)
        @test_throws "give `lags` alone" op(a; max_delay = 6, lags = 7)
        @test_throws "give `lags` alone" op(a; lags = 7, cutoff = 0.1)
        @test_throws "holds none" op([0.5, 0.5]; max_delay = 1)
        @test_throws "holds none" op([0.5, 0.5]; cutoff = 0.1)
        # Without a length the delays run for their own, the longest of them.
        n, m = CR.delay_lags(a), CR.delay_lags(b)
        @test same(op(a), op(a; lags = n))
        @test same(op(a; cutoff = 0.1), op(a; max_delay = 2, cutoff = 0.1))
        weekly = CR.delay_lags(a; width = 7)
        @test same(op(a; width = 7), op(a; lags = weekly, width = 7))
        for kernel in (
                PerStratum([a, b]), TimeVarying([a, b, a]),
                TimeVarying(PerStratum(ds)), moving,
            )
            @test same(op(kernel), op(kernel; lags = max(n, m)))
        end
        @test same(op((a, b)), op((a, b); lags = n + m - 1))
        short = CR.delay_lags((a, b); cutoff = 0.1)
        @test same(op((a, b); cutoff = 0.1), op((a, b); lags = short))
        @test_throws "a chain of delays" op((a, b); max_delay = 9)
    end
    pairs = Pairwise([a b; b a])
    routes = Pairwise([1.0 0.2; 0.2 1.0] => a, [1.0 0.0; 0.0 1.0] => b)
    for kernel in (pairs, routes)
        r = Recurrence(kernel; max_delay = 6)
        by_lags = Recurrence(kernel; lags = 7)
        x, history = fill(0.9, 2, 5), ones(2, 6)
        @test r(x; history) == by_lags(x; history)
        @test_throws "leaves out" Recurrence(kernel; max_delay = 4)
    end
end

@testitem "Delays: an operator on a delay whose length is not known" begin
    using ComposableRecurrences, Distributions
    # A delay with masses alone, and one that keeps half its mass at infinity
    # while its distribution function reaches one there.
    struct MassesAlone end
    ComposableRecurrences.delay_masses(::MassesAlone, lags; width = 1) =
        0.5 .^ (1:lags)
    struct NeverEnds <: DiscreteUnivariateDistribution end
    Distributions.cdf(::NeverEnds, x::Real) = isinf(x) ? 1.0 : 0.5
    Base.minimum(::NeverEnds) = 0
    Base.maximum(::NeverEnds) = Inf
    for op in (Convolution, Recurrence)
        @test op(MassesAlone(); lags = 4) isa op
        @test_throws "no `cdf` method" op(MassesAlone())
        @test_throws "no `cdf` method" op(MassesAlone(); max_delay = 4)
        @test_throws "finite number of lags" op(NeverEnds())
    end
end
