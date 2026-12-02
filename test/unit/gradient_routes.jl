# `gradient_routes`: the routes it reports, the checks it runs first and
# its device rows. Times are only checked to be positive.

@testsnippet RouteSteps begin
    using ComposableRecurrences, ADTypes, DifferentiationInterface, Mooncake
    using ComposableRecurrences: ComposableRecurrences as CR
    const BACKEND = AutoMooncake(; config = nothing)
    # Saturation at `κ`, `y = v κ / (κ + v)`: with `step` only, with a
    # `step_pullback`, and with one whose parameter cotangent is wrong.
    struct Soft{K}
        κ::K
    end
    struct SoftHand{K}
        κ::K
    end
    struct SoftWrong{K}
        κ::K
    end
    const _Softs = Union{Soft, SoftHand, SoftWrong}
    CR.isstateless(::_Softs) = true
    CR.step(::_Softs, θ, v, s) = (v * θ.κ / (θ.κ + v), nothing)
    function CR.step_pullback(::SoftHand, θ, v, s, v̄, s̄)
        d = inv(θ.κ + v)^2
        return v̄ * θ.κ^2 * d, nothing, (; κ = v̄ * v^2 * d)
    end
    function CR.step_pullback(::SoftWrong, θ, v, s, v̄, s̄)
        d = inv(θ.κ + v)^2
        return v̄ * θ.κ^2 * d, nothing, (; κ = 2 * v̄ * v^2 * d)
    end
    # A step with a state it starts itself.
    struct Smooth{A}
        a::A
    end
    CR.init(::Smooth, θ, history) = last(history)
    function CR.step(::Smooth, θ, v, s)
        s′ = θ.a * s + (1 - θ.a) * v
        return s′, s′
    end
    function CR.step_pullback(::Smooth, θ, v, s, v̄, s̄)
        ḡ = v̄ + s̄
        return (1 - θ.a) * ḡ, θ.a * ḡ, (; a = (s - v) * ḡ)
    end
    const KERNEL = fill(0.05, 10)
    routes(m, x; kwargs...) = CR.gradient_routes(
        BACKEND, Recurrence(KERNEL; modifiers = (m,)), x;
        history = ones(size(x)[1:(end - 1)]..., 10), seconds = 0.01,
        io = nothing, kwargs...
    )
end

@testitem "gradient_routes: a step_pullback adds its route" setup = [
    RouteSteps,
] begin
    rows = routes(SoftHand(50.0), fill(1.1, 40))
    @test [(r.route, r.via) for r in rows] == [
        ("step_pullback", "AutoMooncake"),
        ("local derivative", "AutoMooncake"), ("plain AD", "AutoMooncake"),
        ("step_pullback", "rule passes"), ("local derivative", "rule passes"),
    ]
    @test all(r -> r.array == "Array", rows)
    @test all(r -> r.time_ns > 0, rows)
    @test all(r -> r.allocs >= 0 && r.bytes >= 0, rows)
    # Without one there is only the local derivative and plain AD.
    rows = routes(Soft(50.0), fill(1.1, 40))
    @test [r.route for r in rows] ==
        ["local derivative", "plain AD", "local derivative"]
end

@testitem "gradient_routes: a wrong step_pullback reports no time" setup = [
    RouteSteps,
] begin
    @test_throws "fails the `step` component" routes(
        SoftWrong(50.0), fill(1.1, 40)
    )
end

@testitem "gradient_routes: a state started by init, over strata" setup = [
    RouteSteps,
] begin
    x = 1 .+ 0.1 .* abs.(sin.((1:3) .+ (1:40)'))
    rows = routes(Smooth(0.6), x)
    @test count(r -> r.route == "step_pullback", rows) == 2
    io = IOBuffer()
    routes(Smooth(0.6), x; io)
    table = String(take!(io))
    lines = split(strip(table), '\n')
    @test split(first(lines)) ==
        ["route", "array", "via", "time", "(µs)", "allocs", "bytes"]
    @test [join(split(l)[1:(end - 3)], ' ') for l in lines[2:end]] == [
        "step_pullback Array AutoMooncake",
        "local derivative Array AutoMooncake", "plain AD Array AutoMooncake",
        "step_pullback Array rule passes",
        "local derivative Array rule passes",
    ]
    # The host rows cannot be replaced by a device called `Array`.
    @test_throws "cannot name `Array`" routes(
        Smooth(0.6), x; devices = (; Array = identity)
    )
end

@testitem "gradient_routes: device rows run the rule's passes" setup = [
    RouteSteps,
] begin
    using Adapt, JLArrays
    JLArrays.allowscalar(false)
    devices = (; JLArray = a -> adapt(JLArray, a))
    rows = routes(SoftHand(50.0), fill(1.1, 40); devices)
    device = filter(r -> r.array == "JLArray", rows)
    @test [(r.route, r.via) for r in device] == [
        ("step_pullback", "rule passes"),
        ("local derivative", "rule passes"),
    ]
    @test all(r -> r.time_ns > 0, device)
    # A parameter held as an array moves to the device on both routes, the
    # one with the `step_pullback` hidden too, and single precision is
    # compared at its own tolerance.
    Adapt.adapt_structure(to, m::Smooth) = Smooth(adapt(to, m.a))
    m = Smooth(PerStratum(Float32[0.3, 0.6]))
    r = Recurrence(Float32[0.5, 0.5]; modifiers = (m,))
    x = Float32[1.1 1.2 1.3 1.2; 0.9 1.0 1.1 1.0]
    rows = CR.gradient_routes(
        BACKEND, r, x; history = ones(Float32, 2, 2), devices,
        seconds = 0.01, io = nothing
    )
    device = filter(r -> r.array == "JLArray", rows)
    @test [r.route for r in device] == ["step_pullback", "local derivative"]
end
