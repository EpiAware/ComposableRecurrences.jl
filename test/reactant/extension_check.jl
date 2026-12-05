# Checks that loading Reactant, with KernelAbstractions or without it, loads
# the package's Reactant extension, that it adds no method ambiguities, and
# that it still checks a traced coefficient's shape, says CUDA.jl is needed
# when it is not loaded, compiles a program that does not grow with the
# number of strata, launches kernels from `TRACED_MIN_STRATA` strata, and
# takes a right gradient, or says why it cannot, of a kernel per stratum
# with a depletion.
# Run by `runtests.jl` in its own process, as the probes are, so the runner
# does not load Reactant.
using ComposableRecurrences, Reactant, KernelAbstractions, CUDA, Enzyme, Test
using Base.ScopedValues: with

const EXT = Base.get_extension(
    ComposableRecurrences, :ComposableRecurrencesReactantExt
)
const KA_EXT = Base.get_extension(
    ComposableRecurrences, :ComposableRecurrencesReactantKernelAbstractionsExt
)
@testset "Reactant extension" begin
    @test EXT !== nothing
    @test isempty(Test.detect_ambiguities(ComposableRecurrences, EXT))
    @test KA_EXT !== nothing
    @test isempty(Test.detect_ambiguities(ComposableRecurrences, KA_EXT))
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
    f(x) = Reactant.@allowscalar sum(stack(x))
    @test Reactant.@compile(f(x))(x) ≈ 8.0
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
    @test EXT._require_cuda(Base.get_extension(Reactant, :ReactantCUDAExt)) === nothing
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
        f(g) = sum(Recurrence(g; coupling = K, modifiers = (d,))(R; history = h))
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

# Under Reactant's AD, the strata loops of a recurrence with a kernel per
# stratum and a depletion, written out one block a stratum, give a wrong
# gradient (#983); they run as kernels instead, which give the right one,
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

# Without KernelAbstractions the strata loops cannot run as kernels, so the
# gradient of such a call says what it needs rather than give a wrong one;
# the primal call compiles as before.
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
