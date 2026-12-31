# Gradients in the inputs under a threaded executor match the serial
# gradients exactly; cotangents of parameters every stratum shares are
# summed per chunk, so they match up to rounding. ForwardDiff runs the
# threaded loops. Under Enzyme and Mooncake reverse mode the native rule
# runs its forward and reverse passes threaded, and a NoAdjoint call they
# trace runs serially. Enzyme and Mooncake forward mode run serially under
# any executor.

@testsnippet ExecutorAD begin
    using ComposableRecurrences, DifferentiationInterface, ForwardDiff
    using ADTypes: AutoForwardDiff
    using Base.ScopedValues: with
    using Random: Xoshiro
    const CR = ComposableRecurrences

    function executor_losses()
        rng = Xoshiro(7)
        S, T, L = 6, 30, 4
        g = [0.1, 0.3, 0.4, 0.2]
        seed = ones(S, L)
        w = rand(rng, S, T)
        r = Recurrence(
            PerStratum(repeat(g', S));
            modifiers = (CR.Depletion(1.0e4; pools = (S = 1.0e4,)),)
        )
        rc = Recurrence(g; coupling = fill(1 / S, S, S))
        c = Convolution(g)
        # Vector steps that read every stratum: a protected pool and
        # grouped totals.
        doses = TimeVarying(PerStratum(fill(5.0, S, T)))
        rv = Recurrence(
            g; modifiers = (
                CR.Depletion(
                    1.0e3, CR.Hazard(; weights = (S = 1, V = 0.3)),
                    CR.Flow(1 => 2, doses; form = CR.Truncate()); pools = (
                        :S, :V,
                    )
                ),
            )
        )
        totals = TimeVarying(PerStratum(fill(8.0, 2, T)))
        ra = Recurrence(g; modifiers = (CR.Allocate([1:3, 4:6], totals),))
        # The same groups with an empty group between them.
        padded = TimeVarying(PerStratum(fill(8.0, 3, T)))
        rae = Recurrence(g; modifiers = (CR.Allocate([1:3, 4:3, 4:6], padded),))
        rva = Recurrence(
            g; modifiers = (
                CR.Depletion(
                    1.0e3, CR.Hazard(; weights = (S = 1, V = 0.3)),
                    CR.Flow(1 => 2, doses; form = CR.Truncate()); pools = (
                        :S, :V,
                    )
                ),
                CR.Allocate([1:3, 4:6], totals),
            )
        )
        losses = Any[]
        for op in (r, rc, c, rv, ra, rae, rva), route in (op, CR.NoAdjoint(op))
            push!(
                losses, op isa Convolution ?
                    θ -> sum(w .* route(reshape(θ, S, T))) :
                    θ -> sum(w .* route(reshape(θ, S, T); history = seed))
            )
        end
        return Tuple(losses), vec(1.0 .+ 0.05 .* rand(rng, S, T))
    end

    # Losses in every parameter, so the reverse pass adds into shared kernel,
    # coupling and modifier cotangents: independent strata, strata mixed by
    # a dense coupling, and a convolution.
    function shared_losses()
        rng = Xoshiro(11)
        S, T, L = 8, 30, 4
        seed = ones(S, L)
        w = rand(rng, S, T)
        split(θ, n) = (θ[1:n], reshape(θ[(n + 1):end], S, T))
        independent = function (θ)
            g, R = split(θ, L + 1)
            r = Recurrence(
                g[1:L]; modifiers = (
                    CR.Depletion(1.0e3, CR.Floor()), CR.Transform(+, g[L + 1]),
                )
            )
            return sum(w .* r(R; history = seed))
        end
        # The coupling is read from θ, so its cotangent reaches θ directly.
        mixed = function (θ)
            g, R = split(θ, L + S^2)
            K = reshape(view(g, (L + 1):(L + S^2)), S, S)
            r = Recurrence(g[1:L]; coupling = K)
            return sum(w .* r(R; history = seed))
        end
        convolution = function (θ)
            g, X = split(θ, L)
            return sum(w .* Convolution(g)(X))
        end
        g0 = [0.1, 0.3, 0.4, 0.2]
        R0 = vec(1.0 .+ 0.05 .* rand(rng, S, T))
        K0 = vec(fill(0.05, S, S) .+ 0.5 .* (1:S .== (1:S)'))
        return (
            (independent, vcat(g0, 0.5, R0)), (mixed, vcat(g0, K0, R0)),
            (convolution, vcat(g0, R0)),
        )
    end

    # The reverse pass of each loss runs on more than one task under a
    # threaded executor, and its gradient matches the serial one.
    function test_reverse_split(backend)
        ex = CR.Threaded(; min_work = 0, ntasks = 3)
        for (loss, θ) in shared_losses()
            ref = DifferentiationInterface.gradient(loss, AutoForwardDiff(), θ)
            gs = DifferentiationInterface.gradient(loss, backend, θ)
            calls, splits = CR._PULLBACK_CALLS[], CR._SPLIT_BLOCKS[]
            g = with(CR.EXECUTOR => ex) do
                DifferentiationInterface.gradient(loss, backend, θ)
            end
            @test CR._PULLBACK_CALLS[] > calls
            @test CR._SPLIT_BLOCKS[] > splits
            @test g ≈ gs
            @test g ≈ ref
        end
        return nothing
    end

    # The gradient under a threaded executor matches the serial gradient on
    # the same backend, and the serial ForwardDiff gradient. A threaded pass
    # may sum in another order, which moves only the last bits, so the
    # serial gradient on the same backend is matched to a relative 1e-12.
    # The serial gradients do not depend on the executor, so each is taken
    # once per loss.
    function test_executor_gradients(backend)
        losses, θ = executor_losses()
        for loss in losses
            ref = DifferentiationInterface.gradient(loss, AutoForwardDiff(), θ)
            gs = DifferentiationInterface.gradient(loss, backend, θ)
            for ex in (
                    CR.Threaded(; min_work = 0),
                    CR.Threaded(; min_work = 0, ntasks = 3),
                )
                g = with(CR.EXECUTOR => ex) do
                    DifferentiationInterface.gradient(loss, backend, θ)
                end
                @test g ≈ gs rtol = 1.0e-12
                @test g ≈ ref
            end
        end
        return nothing
    end
end

@testitem "Executor gradients: ForwardDiff" tags = [:ad, :executor, :forwarddiff] setup = [ExecutorAD] begin
    test_executor_gradients(AutoForwardDiff())
end

@testitem "Executor gradients: ReverseDiff" tags = [:ad, :executor, :reversediff] setup = [ExecutorAD] begin
    using ReverseDiff: ReverseDiff
    using ADTypes: AutoReverseDiff
    test_executor_gradients(AutoReverseDiff())
end

@testitem "Executor gradients: Enzyme reverse" tags = [:ad, :executor, :enzyme, :enzyme_reverse] setup = [ExecutorAD, RuntimeEnzyme] begin
    # Runtime activity for the constant history; the losses close
    # over constant operators.
    test_executor_gradients(runtime_enzyme(Enzyme.Reverse))
end

@testitem "Executor gradients: Mooncake reverse" tags = [:ad, :executor, :mooncake, :mooncake_reverse] setup = [ExecutorAD] begin
    using Mooncake: Mooncake
    using ADTypes: AutoMooncake
    test_executor_gradients(AutoMooncake(; config = nothing))
end

@testitem "Executor gradients: Enzyme forward" tags = [:ad, :executor, :enzyme, :enzyme_forward] setup = [ExecutorAD, RuntimeEnzyme] begin
    test_executor_gradients(runtime_enzyme(Enzyme.Forward))
end

@testitem "Executor gradients: Mooncake forward" tags = [:ad, :executor, :mooncake, :mooncake_forward] setup = [ExecutorAD] begin
    using Mooncake: Mooncake
    using ADTypes: AutoMooncakeForward
    test_executor_gradients(AutoMooncakeForward())
end

@testitem "Executor gradients: Enzyme reverse splits the reverse pass" tags = [:ad, :executor, :enzyme, :enzyme_reverse] setup = [ExecutorAD, RuntimeEnzyme] begin
    test_reverse_split(runtime_enzyme(Enzyme.Reverse))
end

@testitem "Executor gradients: Mooncake reverse splits the reverse pass" tags = [:ad, :executor, :mooncake, :mooncake_reverse] setup = [ExecutorAD] begin
    using Mooncake: Mooncake
    using ADTypes: AutoMooncake
    test_reverse_split(AutoMooncake(; config = nothing))
end

# In a process of its own, as a failure crashes Julia, which can then hang.
@testitem "Executor gradients: Enzyme reverse with runtime activity in spawned tasks" tags = [:ad, :executor, :enzyme, :enzyme_reverse] begin
    script = raw"""
    using ComposableRecurrences, Enzyme, FFTW, LinearAlgebra
    using Base.ScopedValues: with
    const CR = ComposableRecurrences
    const S, T = 24, 20
    const K = fill(0.2 / S, S, S) + 0.8I
    const H, w = fill(10.0, S, 3), [sin(i)^2 / 100 for i in 1:200]
    recur(z) = sum(
        Recurrence([0.2, 0.5, 0.3]; coupling = K)(
            exp.(0.1 .* reshape(z, S, T)); history = H
        )
    )
    transform(z) = sum(
        abs2, Convolution(w .* z[1]; method = CR.FFTMethod())(repeat(z, 4))
    )
    # Arrays made around the calls, as a crash needs Enzyme to allocate there.
    function loss(call, z)
        s = 0.0
        for i in 1:3
            b = [z[1] * i, z[2], z[1] + z[2]] .* z[2]
            s += sum(exp.(b ./ (1 .+ abs.(b)))) + call(z .* i)
        end
        return s
    end
    function gradient(call, z)
        dz = zero(z)
        mode = set_runtime_activity(Reverse)
        autodiff(mode, Const(loss), Active, Const(call), Duplicated(z, dz))
        return dz
    end
    # Whether every gradient is right and ends on the thread it began on.
    function check(call, z, want, n)
        return all(1:n) do _
            id = Threads.threadid()
            gradient(call, copy(z)) ≈ want && Threads.threadid() == id
        end
    end
    FFTW.set_num_threads(4)
    z = [sin(i) / 3 for i in 1:(S * T)]
    for (call, n) in ((recur, 600), (transform, 100))
        want = gradient(call, z)
        good = with(CR.EXECUTOR => CR.Threaded(; min_work = 0)) do
            all(fetch, [Threads.@spawn(check(call, z, want, n)) for _ in 1:8])
        end
        println(call, " ", good)
    end
    """
    project = dirname(Base.active_project())
    flags = `-t 4 --startup-file=no --project=$project`
    out = Pipe()
    cmd = pipeline(
        ignorestatus(`$(Base.julia_cmd()) $flags -e $script`); stdout = out,
        stderr = devnull
    )
    child = run(cmd; wait = false)
    close(out.in)
    timer = Timer(_ -> kill(child, Base.SIGKILL), 600)
    @test read(out, String) == "recur true\ntransform true\n"
    wait(child)
    close(timer)
    @test success(child)
end
