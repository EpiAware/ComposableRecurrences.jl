# A coupling written as the pure function `couple`, with and without its
# own `couple_pullback`, against the same coupling written in place.

@testmodule CoupleCases begin
    using ComposableRecurrences
    const CR = ComposableRecurrences

    # A share `a` of every stratum's pressure goes to the first.
    to_first(a, p) = (1 - a) .* p .+ a * sum(p) .* (eachindex(p) .== 1)
    struct ToFirst{A}
        share::A
    end
    CR.couple(::ToFirst, θ, p, t) = to_first(θ.share, p)
    # The same, with its own pullback, which counts its calls.
    const BACKS = Ref(0)
    struct ToFirstBack{A}
        share::A
    end
    CR.couple(::ToFirstBack, θ, p, t) = to_first(θ.share, p)
    function CR.couple_pullback(::ToFirstBack, θ, p, t, q̄)
        BACKS[] += 1
        a = θ.share
        return (1 - a) .* q̄ .+ a * q̄[1], (
                ; share = q̄[1] * sum(p) - sum(q̄ .* p),
            )
    end
    # The same in place.
    struct ToFirstInPlace{A}
        share::A
    end
    function CR.forward!(C::ToFirstInPlace, ::CR.Pressure, q, p, t)
        q .= to_first(C.share, p)
        return nothing
    end
    # A matrix that is not a parameter, scaled per stratum.
    struct Scaled{A, B, M}
        share::A
        scale::B
        K::M
    end
    CR.couple(::Scaled, θ, p, t) = θ.scale .* (θ.K * p) .+ θ.share * sum(p)
    # A float matrix the rule cannot see: plain AD.
    struct Hidden{M}
        K::M
    end
    CR.couple(::Hidden, θ, p, t) = θ.K * p
    # Linear and declared so.
    struct Mix{M}
        K::M
    end
    CR.couple(::Mix, θ, p, t) = θ.K * p
    CR.islinear(::Mix) = true
    struct MixBack{M}
        K::M
    end
    CR.couple(::MixBack, θ, p, t) = θ.K * p
    CR.couple_pullback(::MixBack, θ, p, t, q̄) = (transpose(θ.K) * q̄, (;))
    CR.islinear(::MixBack) = true

    const K3 = [1 0 0; 0 1 1; 0 0 1]
    const PIECES = (
        ToFirst(0.2), ToFirst(TimeVarying(fill(0.2, 6))), ToFirstBack(0.2),
        Scaled(0.1, PerStratum([1.0, 2.0, 0.5]), K3),
        Scaled(
            TimeVarying([0.1, 0.4, 0.2, 0.3, 0.1, 0.2]),
            TimeVarying(
                PerStratum(
                    [
                        1.0 2.0 1.5 1.0 0.5 1.0;
                        0.3 0.5 0.1 0.2 0.3 0.4;
                        2.0 1.0 1.0 1.0 1.0 1.0
                    ]
                )
            ),
            K3
        ),
    )
end

@testitem "couple: a pure coupling runs as its in-place form" setup = [CoupleCases] begin
    using ComposableRecurrences
    using LinearAlgebra: I
    CR = ComposableRecurrences
    (; ToFirst, ToFirstBack, ToFirstInPlace) = CoupleCases
    R, h = [1.1 0.9 1.2 1.0; 0.8 1.3 1.0 0.7; 1.0 1.0 1.1 0.9], ones(3, 2)
    run(C) = Recurrence([0.6, 0.4]; coupling = C)(R; history = h)
    @test run(ToFirst(0.2)) ≈ run(ToFirstInPlace(0.2))
    @test run(ToFirstBack(0.2)) ≈ run(ToFirstInPlace(0.2))
    # A parameter over time is read at the step's time: the first step is
    # time 1, after the history.
    a = [0.1, 0.3, 0.2, 0.4, 0.5, 0.1]
    y = run(ToFirst(TimeVarying(a)))
    @test y[:, 1] ≈ run(ToFirst(a[1]))[:, 1]
    # The pressure may come back as a tuple.
    struct Tupled end
    CR.couple(::Tupled, θ, p, t) = Tuple(p)
    @test run(Tupled()) ≈ run(I)
    # The parameters are read at the time, over strata where they vary.
    θ = CR._coupling_theta(CoupleCases.PIECES[5], 2, 3)
    @test θ.share == 0.4
    @test θ.scale == [2.0, 0.5, 1.0]
    @test θ.K === CoupleCases.K3
end

@testitem "couple: the pullback matches the Jacobian" setup = [CoupleCases] begin
    using ComposableRecurrences, Interfaces
    # Loaded so the pullback component compares with a Jacobian.
    using ForwardDiff
    CR = ComposableRecurrences
    pressure(piece) = (
        Interfaces.Arguments(;
            piece, role = CR.Pressure(), args = (zeros(3), [1.0, 2.0, 3.0], 2)
        ),
    )
    for C in CoupleCases.PIECES
        @test CR.uses_adjoint(C, CR.Pressure())
        @test Interfaces.test(
            CR.PieceInterface, typeof(C), pressure(C); show = false
        )
    end
    # A written `couple_pullback` is the one the rule calls.
    CoupleCases.BACKS[] = 0
    @test CR._pullback_matches(
        CoupleCases.ToFirstBack(0.2), CR.Pressure(), (
            zeros(3), [1.0, 2.0, 3.0], 1,
        )
    )
    @test CoupleCases.BACKS[] == 1
    # A float array the rule cannot see takes plain AD.
    @test !CR.uses_adjoint(
        CoupleCases.Hidden([0.5 0.5; 0.5 0.5]), CR.Pressure()
    )
end

@testitem "couple: parameters in tuples and derived forms" begin
    using ComposableRecurrences
    # Loaded so the pullback component compares with a Jacobian.
    using ForwardDiff
    CR = ComposableRecurrences
    # Fields that hold parameters in a tuple and a named tuple, a derived
    # parameter over strata, and a field that holds no float.
    struct Nested{A, B, D, N}
        shares::A
        scales::B
        boost::D
        name::N
    end
    function CR.couple(::Nested, θ, p, t)
        a, b = θ.shares
        return θ.scales.lo .* p .+ a * sum(p) .+ b .* θ.boost .* p
    end
    C = Nested(
        (0.1, TimeVarying([0.2, 0.3])), (; lo = PerStratum([1.0, 0.5, 2.0])),
        2 * CR.Derived(exp, PerStratum([0.1, 0.2, 0.3])), :mix
    )
    θ = CR._coupling_theta(C, 2, 3)
    @test θ.shares == (0.1, 0.3)
    @test θ.scales.lo == [1.0, 0.5, 2.0]
    @test θ.boost ≈ 2 .* exp.([0.1, 0.2, 0.3])
    @test θ.name === :mix
    @test CR.uses_adjoint(C, CR.Pressure())
    args = (zeros(3), [1.0, 2.0, 3.0], 2)
    @test CR._pullback_matches(C, CR.Pressure(), args)
    # The rule adds each cotangent where its parameter was read.
    grads = (; piece = CR._zero_mirror(C), q = [1.0, 0.0, 0.0], p = zeros(3))
    CR._coupling_back!(grads, C, [1.0, 2.0, 3.0], 2)
    @test grads.p ≈ ForwardDiff.gradient(
        p -> CR.couple(C, θ, p, 2)[1], [1.0, 2.0, 3.0]
    )
    r = Recurrence([0.6, 0.4]; coupling = C)
    @test all(isfinite, r(fill(1.1, 3, 2); history = ones(3, 2)))
    # A cotangent from the host is copied over before it is added into an
    # array that is not a host `Array`, as on a device.
    p̄ = view(ones(4), 1:3)
    CR._add_into!(p̄, [1.0, 2.0, 3.0])
    @test p̄ == [2.0, 3.0, 4.0]
end

@testitem "couple: gradients through the rule" setup = [CoupleCases] begin
    using ComposableRecurrences, ADTypes, DifferentiationInterface, Mooncake
    using ForwardDiff
    CR = ComposableRecurrences
    backend = AutoMooncake(; config = nothing)
    R, h = [1.1 0.9 1.2 1.0; 0.8 1.3 1.0 0.7; 1.0 1.0 1.1 0.9], ones(3, 2)
    makers = (
        x -> CoupleCases.ToFirst(x[1]),
        x -> CoupleCases.ToFirstBack(x[1]),
        x -> CoupleCases.Scaled(x[1], PerStratum(x[2:4]), CoupleCases.K3),
    )
    for make in makers
        loss(x) = sum(
            abs2, Recurrence([0.6, 0.4]; coupling = make(x))(R; history = h)
        )
        x = [0.2, 1.0, 2.0, 0.5]
        @test gradient(loss, backend, x) ≈ ForwardDiff.gradient(loss, x)
    end
end

@testitem "couple: a declared linear coupling runs as its matrix" setup = [CoupleCases] begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    # A matrix of integers holds no float, so the rule takes the coupling.
    K = [2 1; 1 3]
    # The dual pass loses to the matrix; a written pullback keeps its own.
    @test CR._primary_adjoint(CoupleCases.Mix(K)) === :linear
    @test CR._primary_adjoint(CoupleCases.MixBack(K)) === :pullback
    @test CR._coupling_matrix(CoupleCases.Mix(K), 2) == K
    run(C) = Recurrence([0.5, 0.5]; coupling = C)(
        1.0; history = ones(2, 2), stop = 4
    )
    @test run(CoupleCases.Mix(K)) ≈ run(float(K))
end

@testitem "couple: errors name the fix" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    struct Typed end
    CR.couple(::Typed, θ::NamedTuple, p::Vector, t) = p
    struct Nope end
    run(C) = Recurrence([0.5]; coupling = C)(
        1.0; history = ones(1, 1), stop = 2
    )
    @test_throws "types its arguments after the coupling" run(Typed())
    @test_throws "Nope() is not a coupling" run(Nope())
    # A parameter read from the coupling, not from θ, is an error.
    struct FromC{A}
        a::A
    end
    CR.couple(C::FromC, θ, p, t) = C.a .* p
    @test_throws "read it from θ" run(FromC(0.5))
end
