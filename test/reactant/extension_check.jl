# Checks that loading Reactant, with KernelAbstractions or without it, loads
# the package's Reactant extension, that it adds no method ambiguities, and
# that it still checks a traced coefficient's shape, says CUDA.jl is needed
# when it is not loaded, compiles a program that does not grow with the
# number of strata, launches kernels from `TRACED_MIN_STRATA` strata, and
# takes a right gradient, or says why it cannot, of a kernel per stratum
# with a depletion.
# Run on its own, beside `runtests.jl`, whose header has the command.
using ComposableRecurrences, Reactant, KernelAbstractions, CUDA, Enzyme, Test
using CensoredDistributions, Distributions, FillArrays, ForwardDiff
using Base.ScopedValues: with

const EXT = Base.get_extension(
    ComposableRecurrences, :ComposableRecurrencesReactantExt
)
const KA_EXT = Base.get_extension(
    ComposableRecurrences, :ComposableRecurrencesReactantKernelAbstractionsExt
)
# The ambiguities a method of extension `ext` is part of. Those between the
# package and another package loaded here are not the extension's.
function added_ambiguities(ext)
    pairs = Test.detect_ambiguities(ComposableRecurrences, ext)
    return filter(p -> any(m -> m.module === ext, p), pairs)
end
@testset "Reactant extension" begin
    @test EXT !== nothing
    @test isempty(added_ambiguities(EXT))
    @test KA_EXT !== nothing
    @test isempty(added_ambiguities(KA_EXT))
end

# The values of a traced movement are not known while tracing, so its range
# cannot raise an error. Traced: the intensity, the kernel of moves, or both.
@testset "Reactant movement with traced values" begin
    K, R, h = [0.0 0.2; 0.3 0.0], fill(1.1, 2, 6), ones(2, 2)
    function run(K, e)
        ε = e isa AbstractVector ? PerStratum(e) : TimeVarying(PerStratum(e))
        moves = ComposableRecurrences.Redistribute(K, ε)
        r = Recurrence([0.6, 0.4]; modifiers = moves)
        return sum(abs2, r(R; history = h))
    end
    traced = Reactant.to_rarray
    for e in ([0.4, 0.5], 0.4 .+ 0.05 .* reshape(1:12, 2, 6))
        @test (Reactant.@jit run(K, traced(e))) ≈ run(K, e)
        @test (Reactant.@jit run(traced(K), e)) ≈ run(K, e)
        @test (Reactant.@jit run(traced(K), traced(e))) ≈ run(K, e)
    end
    # A plain kernel is checked whatever the share is.
    e = traced(fill(0.4, 2, 6))
    @test_throws "K is non-negative" Reactant.@jit run(-K, e)
    # A share outside its range gives NaN.
    for e in (fill(9.0, 2, 6), [9.0, 0.5], [-1.0, 0.5])
        @test isnan(Float64(Reactant.@jit run(K, traced(e))))
    end
end

# A traced pool weight outside its range gives NaN too.
@testset "Reactant depletion with a traced pool weight" begin
    function run(w)
        form = ComposableRecurrences.Floor(; weights = (S = 1, V = w))
        pools = (S = 60.0, V = 10.0)
        r = Recurrence(
            [0.6, 0.4];
            modifiers = ComposableRecurrences.Depletion(70.0, form; pools)
        )
        return sum(abs2, r(fill(1.1, 2, 6); history = ones(2, 2)))
    end
    @test (Reactant.@jit run(Reactant.ConcreteRNumber(0.4))) ≈ run(0.4)
    @test isnan(Float64(Reactant.@jit run(Reactant.ConcreteRNumber(2.0))))
end

# A kernel with no lags, in each shape a kernel may take.
@testset "Reactant kernels with no lags" begin
    kernels = (
        (identity, zeros(0)), (PerStratum, zeros(2, 0)),
        (k -> ComposableRecurrences.Gather(PerStratum(k), [2, 1]), zeros(2, 0)),
        (ComposableRecurrences.Pairwise, zeros(2, 2, 0)),
    )
    a = [1.0 2.0 3.0; 4.0 5.0 6.0]
    for (wrap, k) in kernels
        function loss(k, a)
            y = Recurrence(wrap(k))(1.0; history = ones(2, 1), add = a)
            return sum(abs2, y)
        end
        kt, at = Reactant.to_rarray(k), Reactant.to_rarray(a)
        @test (Reactant.@jit loss(kt, at)) ≈ sum(abs2, a)
        grad(k, a) = Enzyme.gradient(Enzyme.Reverse, loss, k, a)[2]
        @test Array(Reactant.@jit grad(kt, at)) ≈ 2 .* a
    end
end

# Reactant alone loads the extension and compiles a recurrence, in a fresh
# process, as the one above has loaded KernelAbstractions. The loop over 4
# strata reaches `TRACED_MIN_STRATA`, so with KernelAbstractions it would
# run as a kernel; without it the program has no kernel call.
@testset "Reactant extension without KernelAbstractions" begin
    code = """
    using ComposableRecurrences, Reactant
    using Base.ScopedValues: with
    ext = Base.get_extension(
        ComposableRecurrences, :ComposableRecurrencesReactantExt
    )
    ext === nothing && error("the Reactant extension did not load")
    name = :ComposableRecurrencesReactantKernelAbstractionsExt
    ka = Base.get_extension(ComposableRecurrences, name)
    ka === nothing || error("KernelAbstractions is loaded")
    R = fill(1.1, 4, 6)
    h = fill(1.0, 4, 4)
    K = [i == j ? 0.8 : 0.05 for i in 1:4, j in 1:4]
    f(g) = sum(Recurrence(g; coupling = K)(R; history = h))
    g = [0.4, 0.3, 0.2, 0.1]
    gr = Reactant.to_rarray(g)
    with(ComposableRecurrences.TRACED_MIN_STRATA => 4) do
        m = string(Reactant.@code_hlo optimize = false f(gr))
        occursin("kernel_call", m) && error("a kernel was launched")
        y, z = (Reactant.@compile f(gr))(gr), f(g)
        isapprox(y, z) || error("traced \$y, plain \$z")
    end
    """
    project = dirname(Base.active_project())
    cmd = `$(Base.julia_cmd()) --project=$project --startup-file=no -e $code`
    @test success(pipeline(cmd; stdout = devnull, stderr = stderr))
end

# `contributions` (both `Secondary` and `Primary` reporting triangles, plus
# table cuts) and sibling operators (`window_sums`, `pressure`, `transpose`,
# `kernel_weights`, `Trace`, `State`, `growth_gain`, `delay_masses`) compile
# and differentiate under Reactant without `@allowscalar`, and
# `Reactant.to_rarray` moves piecewise change-point operators without breaking
# integer segment indices.
@testset "Reactant contributions, sibling operators, and to_rarray (#1093, #1095)" begin
    S, T, L = 3, 100, 21
    X0 = [1.0 + 0.1 * k + 0.02 * t for k in 1:S, t in 1:T]
    w0 = [exp(-0.2 * d) for d in 0:(L - 1)]
    w0 ./= sum(w0)
    Xr = Reactant.to_rarray(X0)
    wr = Reactant.to_rarray(w0)

    tri_loss(x, w) = sum(
        ComposableRecurrences.contributions(
            Convolution(w), x;
            indexing = ComposableRecurrences.Primary(), stop = 100
        )
    )
    sec_loss(x, w) = sum(
        ComposableRecurrences.contributions(
            Convolution(w), x; indexing = ComposableRecurrences.Secondary()
        )
    )
    @test (Reactant.@compile tri_loss(Xr, wr))(Xr, wr) ≈ tri_loss(X0, w0)
    @test (Reactant.@compile sec_loss(Xr, wr))(Xr, wr) ≈ sec_loss(X0, w0)

    grad_tri(x, w) = Enzyme.gradient(Enzyme.Reverse, tri_loss, x, w)
    t_compile = @elapsed begin
        c_grad = Reactant.@compile raise = true raise_first = true grad_tri(
            Xr, wr
        )
    end
    @test t_compile < 60.0
    gx, gw = c_grad(Xr, wr)
    ref_gx, ref_gw = Enzyme.gradient(
        Enzyme.Reverse, Enzyme.Const(tri_loss), X0, w0
    )
    @test Array(gx) ≈ ref_gx
    @test Array(gw) ≈ ref_gw

    CR = ComposableRecurrences

    # Table contributions cut without @allowscalar
    K0 = [0.5 + 0.1 * k + 0.01 * l + 0.02 * t for k in 1:2, l in 1:4, t in 1:6]
    Kr = Reactant.to_rarray(K0)
    tbl_f(K) = sum(CR.contributions(K; stop = 5))
    @test (Reactant.@compile tbl_f(Kr))(Kr) ≈ tbl_f(K0)

    # window_sums, pressure, transpose, kernel_weights, Trace, State,
    # growth_gain
    ws_f(x) = sum(CR.window_sums(x, [25, 50, 75, 100]))
    @test (Reactant.@compile ws_f(Xr))(Xr) ≈ ws_f(X0)
    # One series, with windows that overlap and one that is empty.
    series_f(x) = CR.window_sums(x, [1, 1, 5, 3], [1, 2, 4, 4])
    x4 = [1.0, 2.0, 3.0, 4.0]
    x4r = Reactant.to_rarray(x4)
    @test Array((Reactant.@compile series_f(x4r))(x4r)) ≈ series_f(x4)
    series_loss(x) = sum(abs2, series_f(x))
    series_∇(x) = Enzyme.gradient(Enzyme.Reverse, series_loss, x)[1]
    @test Array((Reactant.@compile series_∇(x4r))(x4r)) ≈
        ForwardDiff.gradient(series_loss, x4)

    g_rec = [0.5, 0.3, 0.2]
    h_rec = fill(1.0, S, 3)
    pr_f(x) = sum(CR.pressure(Recurrence(g_rec), x; history = h_rec))
    @test (Reactant.@compile pr_f(Xr))(Xr) ≈ pr_f(X0)

    tr_conv(x, w) = sum(transpose(Convolution(w))(x))
    @test (Reactant.@compile tr_conv(Xr, wr))(Xr, wr) ≈ tr_conv(X0, w0)
    # Transposed edge cases: stop > last and last > stop
    tr_past(x, w) = sum(transpose(Convolution(w))(x; stop = 12))
    x_short0 = collect(1.0:4.0)
    w_short0 = [0.5, 0.3, 0.2]
    x_short = Reactant.to_rarray(x_short0)
    w_short = Reactant.to_rarray(w_short0)
    @test Float64(
        (Reactant.@compile tr_past(x_short, w_short))(x_short, w_short)
    ) ≈ tr_past(x_short0, w_short0)
    tr_sub(x, w) = sum(transpose(Convolution(w))(x; stop = 4))
    x_long0 = collect(1.0:10.0)
    x_long = Reactant.to_rarray(x_long0)
    @test Float64(
        (Reactant.@compile tr_sub(x_long, w_short))(x_long, w_short)
    ) ≈ tr_sub(x_long0, w_short0)

    kw_f(w) = sum(
        CR.kernel_weights(
            TimeVarying(1 - CR.Survival(w), CR.Primary()), 8; stop = 10
        )
    )
    w_haz = [0.1, 0.2, 0.15, 0.25]
    wr_haz = Reactant.to_rarray(w_haz)
    @test (Reactant.@compile kw_f(wr_haz))(wr_haz) ≈ kw_f(w_haz)

    d_mod = CR.Depletion(PerStratum([200.0, 300.0, 400.0]))
    r_tr = Recurrence(g_rec; modifiers = (d_mod,))
    R0 = fill(1.15, S, 8)
    Rr = Reactant.to_rarray(R0)
    trace_f(R) = sum(r_tr(R; history = h_rec, record = CR.Trace()).trace[1])
    @test (Reactant.@compile trace_f(Rr))(Rr) ≈ trace_f(R0)

    like_st = r_tr(R0; history = h_rec, stop = 2, record = CR.Resume()).state
    sv0 = vec(like_st)
    svr = Reactant.to_rarray(sv0)
    st_f(sv) = sum(r_tr(R0; state = CR.State(like_st, sv), stop = 6))
    @test (Reactant.@compile st_f(svr))(svr) ≈ st_f(sv0)

    gg_f(g) = CR.growth_gain(Recurrence(g), 0.08)
    gr_rec = Reactant.to_rarray(g_rec)
    @test Float64((Reactant.@compile gg_f(gr_rec))(gr_rec)) ≈ gg_f(g_rec)

    dm_f(a, b) = sum(CR.delay_masses((a, b), 5))
    @test (Reactant.@compile dm_f(gr_rec, wr_haz))(gr_rec, wr_haz) ≈
        dm_f(g_rec, w_haz)

    # Reactant.to_rarray on a model holding piecewise change points
    pw_op = Recurrence(TimeVarying([1 => [0.6, 0.4], 4 => [0.3, 0.7]]))
    pw_r = Reactant.to_rarray(pw_op)
    @test pw_r.kernel.x.starts isa Vector{Int}
    r1d = fill(1.2, 6)
    r1d_r = Reactant.to_rarray(r1d)
    pw_call(op, r) = sum(op(r; history = [1.0, 1.0]))
    @test (Reactant.@compile pw_call(pw_r, r1d_r))(pw_r, r1d_r) ≈
        pw_call(pw_op, r1d)
end

# The methods for traced numbers leave the growth rate of plain ones inferred.
@testset "Growth is inferred with Reactant loaded" begin
    CR = ComposableRecurrences
    g, K = [0.1, 0.3, 0.4, 0.2], [0.8 0.1 0.1; 0.1 0.8 0.1; 0.1 0.1 0.8]
    G, R = repeat(g', 3), PerStratum([1.5, 1.2, 0.9])
    @test (@inferred CR.growth(Recurrence(g), 1.5)).rate > 0
    for r in (
            Recurrence(g), Recurrence(PerStratum(G)),
            Recurrence(TimeVarying(PerStratum(repeat(G, 1, 1, 5)))),
            Recurrence(g; coupling = K),
            Recurrence(PerStratum(G); coupling = K),
            Recurrence(CR.Pairwise(reshape(K, 3, 3, 1) .* reshape(g, 1, 1, 4))),
        )
        rate = (@inferred CR.growth(r, R)).rate
        @test all(isfinite, @inferred CR.growth_gain(r, rate))
    end
end

# A kernel whose values move between strata at each step.
@testset "Reactant calls of a Moving kernel" begin
    P0, w0 = [0.8 0.1 0.2; 0.1 0.8 0.1; 0.1 0.1 0.7], [0.5, 0.3, 0.2]
    X0 = [1.0 + 0.1k + 0.02t for k in 1:3, t in 1:12]
    kernel(w, P) = ComposableRecurrences.Moving(PerStratum(w .* ones(3, 3)), P)
    conv(w, P, x) = sum(abs2, Convolution(kernel(w', P))(x))
    function rec(w, P, x)
        r = Recurrence(kernel(w', P); coupling = 0.9 .* P)
        return sum(abs2, r(x; history = ones(3, 3)))
    end
    args = map(Reactant.to_rarray, (w0, P0, X0))
    # Outputs from time 3 on, whose last read times past the series.
    function back(w, P, x)
        c = transpose(Convolution(kernel(w', P)))
        return sum(abs2, c(x)) + sum(abs2, c(x; start = 3))
    end
    @testset "$f" for f in (conv, rec, back)
        ∇(w, P, x) = Enzyme.gradient(Enzyme.Reverse, f, w, P, x)
        @test (Reactant.@compile f(args...))(args...) ≈ f(w0, P0, X0)
        traced, host = (Reactant.@compile ∇(args...))(args...), ∇(w0, P0, X0)
        @test all(map((a, b) -> Array(a) ≈ b, traced, host))
    end
end

# A delay with a traced rate, with its own closed form for the CDF of a delay
# from a uniform primary event: a numeric one reads quantiles of the delay,
# which a traced number does not have while tracing.
struct TracedExponential{T} <: ContinuousUnivariateDistribution
    rate::T
end
Distributions.partype(::TracedExponential{T}) where {T} = T
Distributions.minimum(::TracedExponential) = 0.0
Distributions.maximum(::TracedExponential) = Inf
const ConvolvedDistributions = CensoredDistributions.ConvolvedDistributions
function ConvolvedDistributions.convolved_cdf(
        ::ConvolvedDistributions.Convolved,
        (window, delay)::Tuple{Uniform, TracedExponential}, x::Real,
        ::ConvolvedDistributions.AnalyticalSolver
    )
    w, r = maximum(window), delay.rate
    u = clamp(x, 0, w)
    return (u - (exp(-r * (x - u)) - exp(-r * x)) / r) / w
end
# The masses ask for every lag's value in one call.
function ConvolvedDistributions.convolved_cdf(
        d::ConvolvedDistributions.Convolved,
        pair::Tuple{Uniform, TracedExponential}, xs::AbstractVector{<:Real},
        method::ConvolvedDistributions.AnalyticalSolver
    )
    # `map` would trace the points, which are plain numbers.
    return [
        ConvolvedDistributions.convolved_cdf(d, pair, x, method) for x in xs
    ]
end
@testset "Reactant masses of a delay, and a constant series" begin
    CR = ComposableRecurrences
    masses(θ) = sum(abs2, CR.delay_masses(TracedExponential(sum(θ)), 5))
    @test masses([0.3]) ≈ sum(abs2, CR.delay_masses(Exponential(1 / 0.3), 5))
    series(p) = sum(abs2, Convolution(p)'(Fill(1.5, 12)))
    strata(p) = sum(abs2, Convolution(p)'(Fill(1.5, 2, 12)))
    own(p) = sum(
        abs2, Convolution(PerStratum(reshape(p, 2, 2)))'(Fill(1.5, 2, 12))
    )
    p = [0.5, 0.3, 0.2, 0.1]
    for (f, θ) in ((masses, [0.3]), (series, p), (strata, p), (own, p))
        x = Reactant.to_rarray(θ)
        @test Reactant.@compile(f(x))(x) ≈ f(θ)
        ∇ = ForwardDiff.gradient(f, θ)
        for mode in (Enzyme.Reverse, Enzyme.Forward)
            g(x) = Enzyme.gradient(mode, f, x)[1]
            @test Float64.(collect(Reactant.@compile(g(x))(x))) ≈ ∇
        end
    end
end

# A hazard outside 0 to 1 gives NaN when its value is not known while tracing.
@testset "Reactant hazard outside 0 to 1" begin
    CR = ComposableRecurrences
    delay(h) = TimeVarying(CR.Increments(1 - CR.Survival(h)), CR.Primary())
    f(h) = Convolution(delay(h))(ones(4))
    g = Reactant.@compile f(Reactant.to_rarray([0.2, 0.3, 0.4]))
    h = [0.1, 1.0, 0.4]
    @test Array(g(Reactant.to_rarray(h))) ≈ f(h)
    # The traced product reads every lag, so the first time is NaN too.
    for h in ([0.1, 1.2, 0.4], [0.1, -0.2, 0.4])
        @test all(isnan, f(h)[2:end])
        @test all(isnan, Array(g(Reactant.to_rarray(h))))
    end
end

# A traced coefficient skips only the check that its entries are `Real`: a
# traced PerStratum is still a vector or a matrix.
@testset "Reactant traced coefficient shapes" begin
    check(x) = (ComposableRecurrences._check_coefficient(PerStratum(x)); sum(x))
    x3 = Reactant.to_rarray(zeros(2, 2, 2))
    @test_throws ArgumentError Reactant.@compile check(x3)
    # A matrix compiles: the test is only that the call does not throw.
    x2 = Reactant.to_rarray(zeros(2, 3))
    @test Reactant.@compile(check(x2)) isa Any
end

# Traced weights and a traced coupling count as real entries, so a Recent
# holds them; an array of no number type is still refused.
@testset "Reactant Recent from traced weights and coupling" begin
    w = Reactant.to_rarray([0.5, 0.2])
    C = Reactant.to_rarray(ones(2, 2))
    build(w, C) = (ComposableRecurrences.Recent(w; coupling = C); sum(w))
    @test Reactant.@compile(build(w, C)) isa Any
    @test_throws ArgumentError ComposableRecurrences.Recent(Any[0.5])
end

# A history, of traced numbers or a view of a traced array, loads
# into the traced buffer and gives the plain call's output.
@testset "Reactant history into a traced buffer" begin
    r = Recurrence([0.5, 0.2])
    numbers(θ) = sum(r(; history = [sum(θ)], add = fill(1.0, 5)))
    viewed(θ) = sum(r(; history = reshape(view(θ, 1:2), 2), add = fill(1.0, 5)))
    # Longer than the buffer's two rows: only the last two values load.
    longer(θ) = sum(r(; history = reshape(view(θ, 1:3), 3), add = fill(1.0, 5)))
    # A matrix history loads through the core's block copy.
    matrix(θ) = sum(
        r(; history = reshape(view(θ, 1:2), 1, 2), add = fill(1.0, 1, 5))
    )
    θ = [0.1, 0.3, 0.2]
    x = Reactant.to_rarray(θ)
    for f in (numbers, viewed, longer, matrix)
        @test Reactant.@compile(f(x))(x) ≈ f(θ)
    end
end

# A record written at a traced step, whether the history it is shaped on is
# a host array or not, takes each step's column at that step.
@testset "Reactant step records at a traced step" begin
    CR = ComposableRecurrences
    # No fill: a traced record on a host array starts at zero, so the
    # columns the step does not write read as zeros.
    function record(x, t)
        R = CR._unset(zeros(1), eltype(x), 2, 3)
        CR._copy_column!(R, x, t)
        return R
    end
    x = Reactant.to_rarray([1.0, 2.0])
    t = Reactant.ConcreteRNumber(2)
    R = Array(Reactant.@compile(record(x, t))(x, t))
    @test R == [0.0 1.0 0.0; 0.0 2.0 0.0]
    @test CR._unset(zeros(1), Float64, 2, 3) isa Matrix{Float64}
end

# A traced scalar input reads as the same value at every stratum and time.
@testset "Reactant traced scalar input" begin
    at(x) = ComposableRecurrences._at(x, 2, 3)
    x = Reactant.ConcreteRNumber(1.5)
    @test Reactant.@compile(at(x))(x) == 1.5
end

# A vector of traced masses is a link in a chain of delays, alone or with
# real masses, so a chain of them turns into masses at `lags`.
# A traced `growth` gives the host's rate where there is a root and NaN
# where there is none, and compiles without a warning.
@testset "Reactant growth with and without a root" begin
    rate(g, R) = ComposableRecurrences.growth(Recurrence(g), R).rate
    g = [0.2, 0.5, 0.3]
    x, gain = Reactant.to_rarray(g), Reactant.ConcreteRNumber
    f = @test_logs min_level = Base.CoreLogging.Warn begin
        Reactant.@compile rate(x, gain(1.5))
    end
    @test Float64(f(x, gain(1.5))) ≈ rate(g, 1.5)
    @test isnan(Float64(f(x, gain(-1.0))))
    @test isnan(Float64(f(x, gain(0.0))))
end

# A traced rate's value is not known while tracing, so the sums are always
# scaled: at a very small reproduction number with a long kernel, where
# `exp(-ρ l)` overflows, a traced `growth` and `growth_gain` give the host's
# values, for one series and for strata that mix or do not, with a traced
# kernel or a host one, and the gradient is the host's.
@testset "Reactant growth at a very small reproduction number" begin
    CR = ComposableRecurrences
    C = Reactant.ConcreteRNumber
    k = vcat(0.5, 0.5, zeros(196), 1.0e-300)
    pair = vcat(0.5, 0.5, zeros(197))
    K = [0.7 0.3; 0.4 0.6]
    rate(g, R) = CR.growth(Recurrence(g), R).rate
    gain(g, ρ) = CR.growth_gain(Recurrence(g), ρ)
    for g in (k, pair, [0.2, 0.5, 0.3]), R in (1.5, 1.0e-6)
        x = Reactant.to_rarray(g)
        ρ = rate(g, R)
        @test Float64((Reactant.@compile rate(x, C(R)))(x, C(R))) ≈ ρ
        @test Float64((Reactant.@compile rate(g, C(R)))(g, C(R))) ≈ ρ
        @test Float64((Reactant.@compile gain(x, C(ρ)))(x, C(ρ))) ≈ R
    end
    x = Reactant.to_rarray(pair)
    @test isnan(Float64((Reactant.@compile rate(x, C(-1.0)))(x, C(-1.0))))
    mixed(g, R) = CR.growth(
        Recurrence(g; coupling = K), PerStratum([R, R])
    ).rate
    mixed_gain(g, ρ) = CR.growth_gain(Recurrence(g; coupling = K), ρ)
    ρ = mixed(pair, 1.0e-6)
    @test Float64((Reactant.@compile mixed(x, C(1.0e-6)))(x, C(1.0e-6))) ≈ ρ
    @test Float64((Reactant.@compile mixed_gain(x, C(ρ)))(x, C(ρ))) ≈ 1.0e-6
    # One stratum coupled to itself, whose matrix is one entry.
    alone(g, R) = CR.growth(
        Recurrence(g; coupling = ones(1, 1)), PerStratum([R])
    ).rate
    y = Reactant.to_rarray([0.2, 0.5, 0.3])
    @test Float64((Reactant.@compile alone(y, C(1.5)))(y, C(1.5))) ≈
        rate([0.2, 0.5, 0.3], 1.5)
    apart(g, R) = CR.growth(Recurrence(g), PerStratum([R, 1.0e-3])).rate
    @test Array((Reactant.@compile apart(x, C(1.0e-6)))(x, C(1.0e-6))) ≈
        apart(pair, 1.0e-6)
    loss(g, R) = rate(g, R)^2
    f = Reactant.@compile Enzyme.gradient(Enzyme.Reverse, loss, x, C(1.0e-6))
    ∂g, ∂R = f(Enzyme.Reverse, loss, x, C(1.0e-6))
    r = rate(pair, 1.0e-6)
    E = exp.(-r .* (1:2) .+ 2r)
    A, B = sum(0.5 .* E), sum((1:2) .* 0.5 .* E)
    # The implicit derivatives, `∂ρ/∂R = A / (R B)` and
    # `∂ρ/∂k_l = e^{-ρ l} / B` scaled as `E` is.
    @test Float64(∂R) ≈ 2r * A / (1.0e-6 * B)
    @test Array(∂g)[1:2] ≈ 2r .* E ./ B
end

@testset "Reactant traced masses in a chain of delays" begin
    CR = ComposableRecurrences
    Tr = Reactant.TracedRArray{Float64, 1}
    @test CR._links(Tuple{Tr, Tr})
    @test CR._links(Tuple{Tr, Vector{Float64}})
end

# A ragged kernel's columns stack past an empty traced column: the stacking
# skips it, as a copy from an empty traced array does not build.
@testset "Reactant ragged kernel with an empty traced column" begin
    CR = ComposableRecurrences
    stack(x) = CR._ragged([x[1:2], x[1:0], x[2:3]]).values
    x = Reactant.to_rarray([1.0, 2.0, 3.0])
    f(x) = sum(stack(x))
    @test Reactant.@compile(f(x))(x) ≈ 8.0
end

# A step that solves for its own output takes a fixed number of passes, and
# gives NaN where it has not settled.
@testset "Reactant weight on lag 0 with a coupling" begin
    CR = ComposableRecurrences
    r = CR.Recurrence([0.5]; same_day = 0.4, coupling = [1.0 0.1; 0.1 1.0])
    f(g) = r(g; history = ones(2, 1))
    compiled = Reactant.@compile f(Reactant.to_rarray(ones(2, 5)))
    g = fill(1.2, 2, 5)
    @test Array(compiled(Reactant.to_rarray(g))) ≈ f(g)
    @test all(isnan, Array(compiled(Reactant.to_rarray(2 .* g))))
end

# Reactant compiles the kernels through CUDA.jl, so a traced call without it
# says to load it.
@testset "Reactant traced call needs CUDA.jl" begin
    err = try
        EXT._require_cuda(nothing)
    catch e
        e
    end
    @test err isa ArgumentError
    @test occursin("using CUDA", sprint(showerror, err))
    @test EXT._require_cuda(
        Base.get_extension(Reactant, :ReactantCUDAExt)
    ) === nothing
end

# Strata that read one another, through a dense coupling and a depletion,
# compile to much the same program at 4 and at 32 strata, forward and
# reverse, when every loop runs as a kernel: XLA's choices vary a few
# operations with the sizes, where written-out strata loops added some 30 a
# stratum.
@testset "Reactant program size does not grow with the strata" begin
    function nops(S, reverse)
        R = [0.9 + 0.2 * k / S + 0.01 * t for k in 1:S, t in 1:6]
        h = [1.0 + k / S + 0.1 * i for k in 1:S, i in 1:4]
        K = [i == j ? 0.8 : 0.2 / S for i in 1:S, j in 1:S]
        d = ComposableRecurrences.Depletion(PerStratum(fill(1.0e3, S)))
        f(g) = sum(
            Recurrence(g; coupling = K, modifiers = (d,))(R; history = h)
        )
        g = Reactant.to_rarray([0.4, 0.3, 0.2, 0.1])
        grad(g) = Enzyme.gradient(Enzyme.Reverse, f, g)
        m = if reverse
            Reactant.@code_hlo raise = true raise_first = true grad(g)
        else
            Reactant.@code_hlo f(g)
        end
        return count(l -> occursin("stablehlo.", l), split(string(m), '\n'))
    end
    with(ComposableRecurrences.TRACED_MIN_STRATA => 1) do
        @test nops(32, false) <= 1.1 * nops(4, false)
        @test nops(32, true) <= 1.1 * nops(4, true)
    end
end

# A loop over fewer strata than `TRACED_MIN_STRATA` is written out, and one
# over as many runs as a kernel.
@testset "Reactant kernel from TRACED_MIN_STRATA strata" begin
    function kernels(S)
        R = fill(1.0, S, 6)
        h = fill(1.0, S, 4)
        K = [i == j ? 0.8 : 0.2 / S for i in 1:S, j in 1:S]
        f(g) = Recurrence(g; coupling = K)(R; history = h)
        g = Reactant.to_rarray([0.4, 0.3, 0.2, 0.1])
        m = Reactant.@code_hlo optimize = false f(g)
        return count(l -> occursin("kernel_call", l), split(string(m), '\n'))
    end
    with(ComposableRecurrences.TRACED_MIN_STRATA => 4) do
        @test kernels(3) == 0
        @test kernels(4) > 0
    end
    # The default threshold, 32.
    @test kernels(31) == 0
    @test kernels(32) > 0
end

# A user's pure step traces as written when it has no branch on a value:
# the smoothing step of the developer docs, and a cap spelled with `ifelse`
# and with `min`. The same cap written with a branch is refused, as a
# traced comparison is not a `Bool`. The parameters keep `min` away from a
# tie, where its one-sided derivative is the other one.
struct UserSmooth{A}
    a::A
end
ComposableRecurrences.init(::UserSmooth, θ, history) = last(history)
function ComposableRecurrences.step(::UserSmooth, θ, v, s)
    s′ = θ.a * s + (1 - θ.a) * v
    return s′, s′
end
struct CapBranch{C}
    c::C
end
struct CapIfelse{C}
    c::C
end
struct CapMin{C}
    c::C
end
const _Cap = Union{CapBranch, CapIfelse, CapMin}
ComposableRecurrences.isstateless(::_Cap) = true
function ComposableRecurrences.step(::CapBranch, θ, v, s)
    return (v > θ.c ? θ.c : v, nothing)
end
function ComposableRecurrences.step(::CapIfelse, θ, v, s)
    return (ifelse(v > θ.c, θ.c, v), nothing)
end
ComposableRecurrences.step(::CapMin, θ, v, s) = (min(v, θ.c), nothing)
@testset "Reactant traces a user's pure step without a branch" begin
    w = collect(range(0.5, 2.0; length = 6))
    function loss(M)
        return function (θ)
            m = M(Reactant.@allowscalar(θ[1]))
            r = Recurrence([0.5, 0.5]; modifiers = (m,))
            return sum(w .* r(θ[2:end]; history = [1.0, 2.0]))
        end
    end
    θ = [0.9, 1.2, 1.1, 1.3, 1.05, 0.9, 0.95]
    x = Reactant.to_rarray(θ)
    @testset "$M" for M in (UserSmooth, CapIfelse, CapMin)
        f = loss(M)
        grad(z) = Enzyme.gradient(Enzyme.Reverse, f, z)[1]
        @test (Reactant.@compile f(x))(x) ≈ f(θ)
        # A central difference, as the runner loads no other AD package.
        fd = map(eachindex(θ)) do i
            e = 1.0e-6 * (eachindex(θ) .== i)
            (f(θ .+ e) - f(θ .- e)) / 2.0e-6
        end
        @test Array((Reactant.@compile grad(x))(x)) ≈ fd rtol = 1.0e-6
    end
    f = loss(CapBranch)
    @test_throws TypeError Reactant.@compile f(x)
end

# In a gradient compiled with Reactant, the strata loops of a recurrence with
# a kernel per stratum and a depletion, written out one block a stratum, give
# a wrong gradient; they run as kernels instead, which give the right one,
# while the primal call keeps the usual executor.
@testset "Reactant gradient of a kernel per stratum with a depletion" begin
    G = [0.3 0.2 0.1; 0.5 0.1 0.1; 0.4 0.3 0.1]
    h = [1.0 + k + 0.1 * i for k in 1:3, i in 1:3]
    d = ComposableRecurrences.Depletion(PerStratum([40.0, 60.0, 80.0]))
    r = Recurrence(PerStratum(G); modifiers = (d,))
    f(θ) = sum(log.(r(exp.(θ); history = h)))
    θ = [0.5 + 0.1 * k + 0.02 * t for k in 1:3, t in 1:8]
    x = Reactant.to_rarray(θ)
    grad(θ) = Enzyme.gradient(Enzyme.Reverse, f, θ)[1]
    @test Reactant.@compile(f(x))(x) ≈ f(θ)
    c = Reactant.@compile raise = true raise_first = true grad(x)
    @test Array(c(x)) ≈ Enzyme.gradient(Enzyme.Reverse, Enzyme.Const(f), θ)[1]
end

# The power of an empty pool's share has no finite derivative, so the program
# must not differentiate it, whatever the exponent.
@testset "Reactant gradient of a depletion's exponent past an empty pool" begin
    (; Depletion, Flow, Hazard, Truncate) = ComposableRecurrences
    function loss(x)
        α = Reactant.@allowscalar x[1]
        removals = Flow(:S => 0, 1000.0; form = Truncate())
        pool = Depletion(
            100.0, Hazard(α), removals; pools = (S = 50.0,)
        )
        r = Recurrence([0.6, 0.4]; modifiers = (pool,))
        return sum(r(fill(2.0, 4); history = [5.0, 5.0]))
    end
    grad(x) = Enzyme.gradient(Enzyme.Reverse, Enzyme.Const(loss), x)[1]
    for α in (0.5, 1.5)
        traced = Reactant.@jit grad(Reactant.to_rarray([α]))
        @test Array(traced) ≈ ForwardDiff.gradient(loss, [α])
    end
end

@testset "Reactant gradient of a gain from $f" for (f, x0) in (
        (atanh, [0.1, 0.4, 0.7]), (acosh, [1.2, 1.5, 2.5]),
    )
    function loss(x)
        gain = ComposableRecurrences.Derived(f, TimeVarying(x))
        return sum(
            Recurrence([0.6, 0.4])(gain; history = [1.0, 2.0], stop = 3)
        )
    end
    grad(x) = Enzyme.gradient(Enzyme.Reverse, Enzyme.Const(loss), x)[1]
    traced = Reactant.@jit grad(Reactant.to_rarray(x0))
    @test Array(traced) ≈ ForwardDiff.gradient(loss, x0)
end

@testset "Reactant gradient of a history of one value per stratum" begin
    R = Reactant.to_rarray([1.0 + 0.1 * k + 0.02 * t for k in 1:3, t in 1:8])
    loss(h, R) = sum(abs2, Recurrence([0.9])(R; history = PerStratum(h)))
    grad(h, R) = Enzyme.gradient(
        Enzyme.Reverse, Enzyme.Const(loss), h, Enzyme.Const(R)
    )[1]
    h0 = [1.0, 2.0, 3.0]
    traced = Reactant.@jit grad(Reactant.to_rarray(h0), R)
    @test Array(traced) ≈ ForwardDiff.gradient(h -> loss(h, Array(R)), h0)
end

# Without KernelAbstractions the strata loops cannot run as kernels, so the
# gradient of such a call says what it needs rather than give a wrong one;
# the primal call keeps the usual executor.
@testset "Reactant gradient of a kernel per stratum without kernels" begin
    code = """
    using ComposableRecurrences, Reactant, Enzyme
    name = :ComposableRecurrencesReactantKernelAbstractionsExt
    Base.get_extension(ComposableRecurrences, name) === nothing ||
        error("KernelAbstractions is loaded")
    G = [0.3 0.2 0.1; 0.5 0.1 0.1; 0.4 0.3 0.1]
    h = [1.0 + k + 0.1 * i for k in 1:3, i in 1:3]
    d = ComposableRecurrences.Depletion(PerStratum([40.0, 60.0, 80.0]))
    r = Recurrence(PerStratum(G); modifiers = (d,))
    f(θ) = sum(log.(r(exp.(θ); history = h)))
    θ = [0.5 + 0.1 * k + 0.02 * t for k in 1:3, t in 1:8]
    x = Reactant.to_rarray(θ)
    isapprox(Reactant.@compile(f(x))(x), f(θ)) || error("wrong primal")
    grad(θ) = Enzyme.gradient(Enzyme.Reverse, f, θ)[1]
    err = try
        Reactant.@compile raise = true raise_first = true grad(x)
        nothing
    catch e
        e
    end
    msg = err === nothing ? "" : sprint(showerror, err)
    occursin("PerStratum", msg) && occursin("Depletion", msg) &&
        occursin("using KernelAbstractions, CUDA", msg) ||
        error("the gradient did not name what it needs: \$msg")
    """
    project = dirname(Base.active_project())
    cmd = `$(Base.julia_cmd()) --project=$project --startup-file=no -e $code`
    @test success(pipeline(cmd; stdout = devnull, stderr = stderr))
end

# A dense coupling is solved on whole arrays: the traced program has no
# kernel call, so it needs no raising, and is the same size on both sides of
# `TRACED_MIN_STRATA`. Values and gradients are the host's for a kernel that
# strata share and one for each, and for gains held in time or not.
@testset "Reactant growth with a dense coupling" begin
    CR = ComposableRecurrences
    g = [0.4, 0.3, 0.2, 0.1]
    dense(S) = [(i == j ? 0.8 : 0.0) + 0.2 / S for i in 1:S, j in 1:S]
    gains(S) = [1 + 0.3 * (i - 1) / S for i in 1:S]
    shared(R, g, K) = CR.growth(
        Recurrence(g; coupling = K), PerStratum(R)
    ).rate
    each(R, g, K) = CR.growth(
        Recurrence(PerStratum(R .* transpose(g)); coupling = K)
    ).rate
    timed(R, g, K) = CR.growth(
        Recurrence(g; coupling = K),
        TimeVarying(PerStratum(R .* [1.0 0.5])); at = 2
    ).rate
    profile(R, g, K) = CR.growth(
        Recurrence(g; coupling = K), PerStratum(R)
    ).profile
    scale(R, g, K) = CR.growth_gain(
        Recurrence(g; coupling = K), sum(R) / (10 * length(R))
    )
    grad(f, R, g, K) = Enzyme.gradient(
        Enzyme.Reverse, Enzyme.Const(f), R, g, K
    )
    inputs(S) = Reactant.to_rarray.((gains(S), g, dense(S)))
    function program(f, S)
        x = inputs(S)
        return string(Reactant.@code_hlo optimize = false f(x...))
    end
    nops(m) = count(l -> occursin("stablehlo.", l), split(m, '\n'))
    for f in (shared, each, scale, (x...) -> grad(shared, x...))
        small, large = program(f, 4), program(f, 40)
        @test nops(large) <= 1.1 * nops(small)
        @test !occursin("kernel_call", large)
    end
    for S in (1, 4, 40)
        x, h = inputs(S), (gains(S), g, dense(S))
        for f in (shared, each, timed, scale)
            # One stratum with a gain of one has a rate of zero.
            @test isapprox(
                Float64(Reactant.@jit f(x...)), f(h...);
                atol = 1.0e-12, rtol = 1.0e-8
            )
        end
        @test Array(Reactant.@jit profile(x...)) ≈ profile(h...)
    end
    for S in (4, 40), f in (shared, each, scale)
        R, K = gains(S), dense(S)
        ∂R, ∂g, ∂K = Reactant.@jit grad(f, inputs(S)...)
        @test Array(∂R) ≈ ForwardDiff.gradient(R -> f(R, g, K), R)
        @test Array(∂g) ≈ ForwardDiff.gradient(g -> f(R, g, K), g)
        S == 4 && @test Array(∂K) ≈ ForwardDiff.gradient(K -> f(R, g, K), K)
    end
end
