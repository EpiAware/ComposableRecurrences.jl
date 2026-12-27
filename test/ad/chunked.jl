# The chunked-resume contract of `Resume`, checked once over the scenario
# registry instead of once per piece. Every scenario takes a wrapper of its
# operator, so a wrapper that runs each `Recurrence` call in chunks, each
# resumed from the last one's state, puts every scenario through the
# contract: its loss reads the outputs, and where it asks for them the
# pressure, the trace and the final state. The chunks after the first run
# through the call or through `advance!`, which steps the state in place.

@testsnippet ChunkedRuns begin
    using ADFixtures: ADFixtures
    using ComposableRecurrences
    using ComposableRecurrences: ComposableRecurrences as CR
    using ComposableRecurrences: Pressure, Resume, Trace, select
    using Adapt: adapt
    using JLArrays: JLArray

    # A `Recurrence` whose calls run in `n` chunks. `between` maps the state
    # passed from one chunk to the next, `resume` runs a chunk from it, and
    # `to` and `from` move a call's arrays to where it runs and its results
    # back.
    struct Chunked{R, B, C, M, F}
        r::R
        n::Int
        between::B
        resume::C
        to::M
        from::F
    end
    # A chunk from `state` to `stop`: the resumed call, or `advance!`.
    called(r, state, gain; add, stop, record) =
        r(gain; state, add, stop, record)
    advanced(r, state, gain; add, stop, record) = CR.advance!(
        r, state, gain; add, stop, record = filter(m -> !(m isa Resume), record)
    )
    # A state through its flat vector and back.
    flat(state) = CR.State(state, vec(state); t = state.t)
    # A selection of every stratum in place, where the state has strata.
    function reselected(state)
        state.history isa AbstractMatrix || return state
        return select(state, collect(axes(state.history, 1)))
    end
    function chunked(
            n = 3; between = reselected, resume = called, to = identity,
            from = identity
        )
        return op -> op isa Recurrence ?
            Chunked(op, n, between, resume, to, from) : op
    end
    # A step at a time through `advance!`: more chunks than any scenario
    # has times, so each is one step.
    stepped(; kwargs...) = chunked(1000; resume = advanced, kwargs...)
    # Every array of a call on a device, and its results back on the host.
    to_device(x::AbstractArray{<:AbstractFloat}) = JLArray(collect(x))
    to_device(x) = adapt(JLArray, x)
    to_host(x::AbstractArray) = Array(x)
    to_host(x::CR.State) = CR.State(
        to_host(x.history), map(to_host, x.states), x.t, x.widths
    )
    to_host(x::Union{Tuple, NamedTuple}) = map(to_host, x)
    to_host(x) = x
    on_device(n; kwargs...) =
        chunked(n; to = to_device, from = to_host, kwargs...)

    markers(::Nothing) = ()
    markers(m::Tuple) = m
    markers(m) = (m,)
    # The last time the inputs given as arrays cover.
    horizon(gain, add) = something(extent(gain), extent(add), Some(nothing))
    extent(x::AbstractArray) = size(x, ndims(x))
    extent(x) = nothing
    # The last time of each chunk of `from:to`.
    function chunk_stops(from, to, n)
        len = to - from + 1
        return unique!([from - 1 + cld(i * len, n) for i in 1:n])
    end
    # Two parts of a run joined along time.
    joined(a::AbstractArray, b::AbstractArray) = cat(a, b; dims = ndims(a))
    joined(a::Union{Tuple, NamedTuple}, b) = map(joined, a, b)
    joined(a::CR.State, b::CR.State) = b

    function (c::Chunked)(
            gain = true; history = nothing, state = nothing, add = nothing,
            start = state === nothing ? 1 : state.t, stop = nothing,
            record = nothing, include_history = false, at = nothing
        )
        # The outputs at chosen times are the whole run's, gathered.
        at === nothing || (stop = CR._last_time(at))
        r = c.to(c.r)
        gain, add, history = c.to(gain), c.to(add), c.to(history)
        asked = markers(record)
        rec = (Resume(), filter(m -> !(m isa Resume), asked)...)
        last_time = something(stop, horizon(gain, add))
        stops = chunk_stops(start, last_time, c.n)
        out = r(
            gain; history, state, add, start, stop = first(stops),
            record = rec, include_history
        )
        for t in stops[2:end]
            state = c.between(out.state)
            next = c.resume(r, state, gain; add, stop = t, record = rec)
            out = map(joined, out, next)
        end
        out = c.from(out)
        record === nothing && return at === nothing ? out.y :
            CR._gather(out.y, at, start)
        any(m -> m isa Resume, asked) && return out
        return Base.structdiff(out, (; state = nothing))
    end
    # A scenario may run its operator's other entry points, which have no
    # chunks.
    Base.reverse(c::Chunked) = reverse(c.r)
    CR.pressure(c::Chunked, args...; kwargs...) =
        c.from(CR.pressure(c.to(c.r), map(c.to, args)...; kwargs...))

    losses() = [
        (; name = s[1], loss = s[2], θ = s[3]()) for s in ADFixtures._SCENARIOS
    ]
end

@testitem "A run in chunks, or advanced a step at a time, equals the single run, on the host and on a device, for every scenario" tags = [:ad, :mooncake, :mooncake_reverse] setup = [ChunkedRuns] begin
    using JLArrays: JLArrays
    JLArrays.allowscalar(false)
    # A chunk and a whole run each stop within the solver's tolerance.
    solved = (
        "Recurrence with a weight on lag 0 and a pool",
        "Recurrence with a weight on lag 0, a coupling and a pool",
    )
    @test solved ⊆ [s.name for s in losses()]
    tol(s) = eltype(s.θ) == Float32 ? 1.0f-5 :
        s.name in solved ? 1.0e-8 : 1.0e-10
    device_tol(θ) = eltype(θ) == Float32 ? 1.0f-4 : 1.0e-8
    attempt(f) =
    try
        f()
    catch e
        e
    end
    on_a_device = Ref(0)
    @testset "$(s.name)" for s in losses()
        whole = s.loss(identity, s.θ)
        # Three chunks, with every stratum selected in place between them.
        @test s.loss(chunked(3), s.θ) ≈ whole rtol = tol(s)
        # A step at a time in the state's own buffer, and with the state
        # selected in place and passed through its vector between steps.
        rtol = tol(s)
        @test s.loss(stepped(; between = identity), s.θ) ≈ whole rtol = rtol
        through = stepped(; between = flat ∘ reselected)
        @test s.loss(through, s.θ) ≈ whole rtol = rtol
        # A scenario a device cannot run is refused in chunks as it is whole.
        one = attempt(() -> s.loss(on_device(1), s.θ))
        three = attempt(() -> s.loss(on_device(3), s.θ))
        if one isa Exception
            @test three isa typeof(one)
        else
            on_a_device[] += 1
            @test one ≈ whole rtol = device_tol(s.θ)
            @test three ≈ one rtol = tol(s)
            steps = on_device(3; resume = advanced, between = flat)
            @test s.loss(steps, s.θ) ≈ one rtol = tol(s)
        end
    end
    # Most of the registry runs on a device, so the device arm is not empty.
    @test on_a_device[] > length(losses()) ÷ 2
end

# A gradient of each scenario compiles the wrapper and the rule for it, so
# the gradient is checked on every `stride`-th scenario on each backend;
# `CR_CHUNKED_GRADIENT_STRIDE=1` checks them all.
@testitem "The gradient of a run in chunks, or advanced a step at a time, equals that of the single run" tags = [:ad, :forwarddiff, :reversediff, :mooncake, :mooncake_reverse, :enzyme, :enzyme_reverse] setup = [ChunkedRuns, JobBackends, RuntimeEnzyme] begin
    using DifferentiationInterface: gradient
    import Enzyme, ForwardDiff, Mooncake, ReverseDiff
    named(name) =
        only(b.backend for b in ADFixtures.backends() if b.name == name)
    backends = job_backends(
        :forwarddiff => "ForwardDiff", :reversediff => "ReverseDiff (tape)",
        :mooncake_reverse => "Mooncake reverse",
        :enzyme_reverse => "Enzyme reverse",
    )
    stride = parse(Int, get(ENV, "CR_CHUNKED_GRADIENT_STRIDE", "6"))
    # With code coverage on, Julia 1.13 copies this scenario's `Depletion` out
    # of a constant in the chunked and stepped runs, and Enzyme's type analysis
    # rejects the one-byte read of the share's flag beside the constant's
    # floats, an upstream bug.
    coverage_broken(name, s) = name == "Enzyme reverse" &&
        s.name == "Recurrence two draws on one pool with a flow between" &&
        ADFixtures._coverage() && VERSION >= v"1.13"
    # A job split by `AD_SHARD` runs its part of the scenarios.
    picked = ADFixtures.take_slice(
        losses()[1:stride:end], ADFixtures.ad_shard()
    )
    @testset "$name: $(s.name)" for name in backends, s in picked

        # `Chunked` takes an operator and is not inlined, which Enzyme refuses
        # without runtime activity.
        backend = name == "Enzyme reverse" ? runtime_enzyme(Enzyme.Reverse) :
            named(name)
        rtol = eltype(s.θ) == Float32 ? 1.0f-3 : 1.0e-8
        broken = coverage_broken(name, s)
        whole = gradient(θ -> s.loss(identity, θ), backend, s.θ)
        # Each gradient is taken inside its test, so an error counts as
        # broken where that is expected.
        parts() = gradient(θ -> s.loss(chunked(3), θ), backend, s.θ)
        @test parts() ≈ whole rtol = rtol broken = broken
        through = stepped(; between = flat)
        steps() = gradient(θ -> s.loss(through, θ), backend, s.θ)
        @test steps() ≈ whole rtol = rtol broken = broken
    end
end
