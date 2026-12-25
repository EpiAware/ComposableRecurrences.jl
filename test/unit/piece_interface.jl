# Interfaces.jl declarations: the package's own pieces pass, and pieces
# defined outside the package (a modifier, a coupling) declare and test
# their own.

@testitem "Interfaces: package pieces" begin
    using ComposableRecurrences, Interfaces, LinearAlgebra, SparseArrays
    # Loaded so the pullback component compares with a Jacobian.
    using ForwardDiff
    CR = ComposableRecurrences
    @test Interfaces.test(ComposableRecurrences; show = false)
    for T in (
            Recurrence, Convolution, UniformScaling, Matrix{Float64},
            Diagonal{Float64, Vector{Float64}}, TimeVarying, CR.Depletion,
            CR.Hazard, CR.Floor, CR.Redistribute, CR.Transform,
            CR.Truncate,
        )
        @test Interfaces.implements(CR.PieceInterface, T)
    end
    # A sparse coupling is an AbstractMatrix; test it explicitly.
    K = sparse([1, 2, 3], [1, 3, 2], [0.5, 0.2, 0.9], 3, 3)
    obj = Interfaces.Arguments(;
        piece = K, role = CR.Pressure(), args = (zeros(3), [1.0, 2.0, 3.0], 1)
    )
    @test Interfaces.test(
        CR.PieceInterface{(:pullback,)}, typeof(K), (obj,); show = false
    )
    # A built-in form's pullback check takes the population as any real.
    for form in (
                CR.Hazard(1.5), CR.Floor(1.5), CR.Truncate(), CR.Truncate(0.1),
            ),
            N in (100, 100.0)
        obj = Interfaces.Arguments(;
            piece = form, role = CR.Step(), args = ([2.0, 3.0], [80.0, 60.0], N)
        )
        @test Interfaces.test(
            CR.PieceInterface{(:pullback,)}, typeof(form), (obj,); show = false
        )
    end
end

@testitem "Interfaces: a wrong pullback! fails the pullback check" begin
    using ComposableRecurrences, Interfaces, ForwardDiff
    CR = ComposableRecurrences
    check(T, obj) = Interfaces.test(
        CR.PieceInterface{(:pullback,)}, T, (obj,); show = false
    )
    # A modifier's step: `v′ = a v`, with the parameter's cotangent off by
    # `scale`.
    struct Gain{A, S}
        a::A
        scale::S
    end
    function CR.forward!(m::Gain, ::CR.Step, v, s, t)
        for k in eachindex(v)
            v[k] = m.a * v[k]
        end
        return nothing
    end
    function CR.pullback!(grads, m::Gain, ::CR.Step, v, s, t)
        ā = CR.cotangent(grads.piece, :a)
        for k in eachindex(v)
            CR.add_cotangent!(ā, m.scale * grads.v[k] * v[k])
            grads.v[k] *= m.a
        end
        return nothing
    end
    gain(scale) = Interfaces.Arguments(;
        piece = Gain(0.5, scale), role = CR.Step(),
        args = ([1.0, 2.0], [0.0, 0.0], 1)
    )
    @test check(Gain, gain(1.0))
    @test !check(Gain, gain(1.01))
    # An object marked `pullback = false` passes without the check.
    skipped = Interfaces.Arguments(;
        piece = Gain(0.5, 1.01), role = CR.Step(),
        args = ([1.0, 2.0], [0.0, 0.0], 1), pullback = false
    )
    @test check(Gain, skipped)
    # A depletion form, and the same form whose `α` cotangent is missing.
    struct Share{A}
        α::A
    end
    struct ShareNoα{A}
        α::A
    end
    function CR.step(::Union{Share, ShareNoα}, θ, v, s)
        y = v * (s / θ.N)^θ.α
        return y, s - y
    end
    function share_back(θ, v, s, ȳ, s̄′)
        α, N = θ.α, θ.N
        r = s / N
        p = r^α
        ḡ = ȳ - s̄′
        v̄ = ḡ * p
        s̄ = s̄′ + ḡ * v * α * r^(α - 1) / N
        return v̄, s̄, ḡ * v * p * log(r), -ḡ * v * α * p / N
    end
    function CR.step_pullback(::Share, θ, v, s, ȳ, s̄′)
        v̄, s̄, ᾱ, N̄ = share_back(θ, v, s, ȳ, s̄′)
        return v̄, s̄, (; α = ᾱ, N = N̄)
    end
    function CR.step_pullback(::ShareNoα, θ, v, s, ȳ, s̄′)
        v̄, s̄, _, N̄ = share_back(θ, v, s, ȳ, s̄′)
        return v̄, s̄, (; N = N̄)
    end
    share(f) = Interfaces.Arguments(;
        piece = f, role = CR.Step(), args = ([2.0], [60.0], 80.0)
    )
    @test check(Share, share(Share(1.5)))
    @test !check(ShareNoα, share(ShareNoα(1.5)))
    # A coupling whose pullback forgets the transpose.
    struct Mix{M}
        M::M
    end
    function CR.forward!(C::Mix, ::CR.Pressure, q, p, t)
        q .= C.M * p
        return nothing
    end
    function CR.pullback!(grads, C::Mix, ::CR.Pressure, q, p, t)
        grads.p .+= C.M * grads.q
        grads.piece.M .+= grads.q * p'
        return nothing
    end
    mix(M) = Interfaces.Arguments(;
        piece = Mix(M), role = CR.Pressure(), args = (zeros(2), [1.0, 2.0], 1)
    )
    @test check(Mix, mix([0.9 0.2; 0.2 0.8]))
    @test !check(Mix, mix([0.9 0.1; 0.3 0.8]))
end

@testitem "Interfaces: user pieces" setup = [TestModifiers] begin
    using ComposableRecurrences, Interfaces
    CR = ComposableRecurrences
    pop = PerStratum([10.0, 20.0])
    objs = (
        Interfaces.Arguments(;
            piece = FlooredDepletion(pop), role = CR.Init(),
            args = (zeros(2), ones(2, 3))
        ),
        Interfaces.Arguments(;
            piece = FlooredDepletion(pop), role = CR.Step(),
            args = ([1.0, 2.0], [10.0, 20.0], 1)
        ),
    )
    @test Interfaces.test(
        CR.PieceInterface, FlooredDepletion, objs; show = false
    )
    objs = (
        Interfaces.Arguments(;
            piece = Scale(2.0), role = CR.Step(), args = (
                [1.0, 2.0], [0.0, 0.0], 1,
            )
        ),
    )
    @test Interfaces.test(CR.PieceInterface, Scale, objs; show = false)
    # A coupling is any struct with forward! on Pressure().
    struct Twice end
    function CR.forward!(::Twice, ::CR.Pressure, q, p, t)
        q .= 2 .* p
        return nothing
    end
    objs = (
        Interfaces.Arguments(;
            piece = Twice(), role = CR.Pressure(), args = (
                zeros(2), [1.0, 2.0], 1,
            )
        ),
    )
    @test Interfaces.test(CR.PieceInterface, Twice, objs; show = false)
    g = [0.5, 0.5]
    @test Recurrence(g; coupling = Twice())(ones(2, 4); history = ones(2, 2)) ≈
        Recurrence(g; coupling = [2.0 0.0; 0.0 2.0])(
        ones(2, 4); history = ones(2, 2)
    )
end

@testitem "Interfaces: a pullback! the rule cannot find fails" begin
    using ComposableRecurrences, Interfaces
    CR = ComposableRecurrences
    struct Halving end
    function CR.forward!(::Halving, ::CR.Step, v, s, t)
        for k in eachindex(v, s)
            v[k], s[k] = v[k] / 2, s[k]
        end
        return nothing
    end
    obj = Interfaces.Arguments(
        ; piece = Halving(), role = CR.Step(), args = ([2.0], [0.0], 1)
    )
    @test Interfaces.test(CR.PieceInterface, Halving, (obj,); show = false)
    # A typed method is missed by `uses_adjoint`, so the rule would drop it.
    function CR.pullback!(
            grads, ::Halving, ::CR.Step, v::AbstractVector, s::AbstractVector, t
        )
        for k in eachindex(v, s)
            grads.v[k], grads.s[k] = grads.v[k] / 2, grads.s[k]
        end
        return nothing
    end
    @test !CR.uses_adjoint(Halving(), CR.Step())
    @test !Interfaces.test(CR.PieceInterface, Halving, (obj,); show = false)
    # Declaring it, or writing the method with untyped arguments, passes.
    CR.uses_adjoint(::Halving, ::CR.Step) = true
    @test Interfaces.test(CR.PieceInterface, Halving, (obj,); show = false)
    struct Third end
    function CR.forward!(::Third, ::CR.Step, v, s, t)
        for k in eachindex(v, s)
            v[k], s[k] = v[k] / 3, s[k]
        end
        return nothing
    end
    function CR.pullback!(grads, ::Third, ::CR.Step, v, s, t)
        for k in eachindex(v, s)
            grads.v[k], grads.s[k] = grads.v[k] / 3, grads.s[k]
        end
        return nothing
    end
    obj = Interfaces.Arguments(
        ; piece = Third(), role = CR.Step(), args = ([3.0], [0.0], 1)
    )
    @test CR.uses_adjoint(Third(), CR.Step())
    @test Interfaces.test(CR.PieceInterface, Third, (obj,); show = false)
end

@testitem "Interfaces: a step that returns instead of writing fails" begin
    using ComposableRecurrences, Interfaces
    CR = ComposableRecurrences
    # A step that returns its new value and state instead of writing them.
    struct Returning end
    CR.forward!(::Returning, ::CR.Step, v, s, t) = (2 * first(v), first(s))
    r = Recurrence([0.5, 0.5]; modifiers = (Returning(),))
    @test_throws ArgumentError r(ones(4); history = ones(2))
    err = try
        r(ones(4); history = ones(2))
    catch e
        e
    end
    @test occursin("return nothing", err.msg)
    obj = Interfaces.Arguments(
        ; piece = Returning(), role = CR.Step(), args = ([2.0], [0.0], 1)
    )
    @test !Interfaces.test(CR.PieceInterface, Returning, (obj,); show = false)
end

@testitem "Interfaces: a trace writes in place and keeps its inputs" begin
    using ComposableRecurrences, Interfaces
    CR = ComposableRecurrences
    # A pointwise trace: one value per stratum, written into the step's
    # column.
    struct Gap end
    CR.step(::Gap, θ, v, s) = (0.75 * v, s)
    CR.init(::Gap, θ, history) = 0
    CR.ntrace(::Gap, S) = S
    CR.trace(::Gap, θ, v, s, v′, s′) = (v - v′,)
    pointwise = (zeros(2), [2.0, 3.0], [0.0, 0.0], [1.5, 2.25], [0.0, 0.0], 1)
    obj = Interfaces.Arguments(
        ; piece = Gap(), role = CR.Trace(), args = pointwise
    )
    @test Interfaces.test(CR.PieceInterface, Gap, (obj,); show = false)
    r = zeros(2)
    CR._trace!(r, Gap(), pointwise[2:end]...)
    @test r == [0.5, 0.75]
    # A blockwise trace: one value per group of two strata.
    struct GroupGap end
    CR.blocks(::GroupGap) = (2, 1)
    CR.step(::GroupGap, θ, v, s) = ((v[1] / 2, v[2]), s)
    CR.init(::GroupGap, θ, history) = 0
    CR.ntrace(::GroupGap, S) = S ÷ 2
    CR.trace(::GroupGap, θ, v, s, v′, s′) = (v[1] - v′[1],)
    # Group 1 is entries 1 and 3, group 2 entries 2 and 4.
    group = (
        zeros(2), [2.0, 3.0, 1.0, 4.0], [0.0, 0.0], [1.0, 1.5, 1.0, 4.0],
        [0.0, 0.0], 1,
    )
    obj = Interfaces.Arguments(
        ; piece = GroupGap(), role = CR.Trace(), args = group
    )
    @test Interfaces.test(CR.PieceInterface, GroupGap, (obj,); show = false)
    r = zeros(2)
    CR._trace!(r, GroupGap(), group[2:end]...)
    @test r == [1.0, 1.5]
    # A trace that returns its record instead of writing it fails.
    struct ReturnedGap end
    CR.forward!(::ReturnedGap, ::CR.Trace, r, v, s, v′, s′, t) = v .- v′
    whole = (zeros(2), [2.0, 3.0], [0.0, 0.0], [1.5, 2.0], [0.0, 0.0], 1)
    obj = Interfaces.Arguments(
        ; piece = ReturnedGap(), role = CR.Trace(), args = whole
    )
    @test !Interfaces.test(CR.PieceInterface, ReturnedGap, (obj,); show = false)
    # A trace that writes into the step's values fails.
    struct WritingGap end
    function CR.forward!(::WritingGap, ::CR.Trace, r, v, s, v′, s′, t)
        r .= v .- v′
        v′ .= v
        return nothing
    end
    obj = Interfaces.Arguments(
        ; piece = WritingGap(), role = CR.Trace(), args = whole
    )
    @test !Interfaces.test(CR.PieceInterface, WritingGap, (obj,); show = false)
    # A trace that is the state after the step passes, and the trace is
    # empty for a modifier whose state never changes.
    struct Total end
    CR.step(::Total, θ, v, s) = (v, s + v)
    CR.init(::Total, θ, history) = 0
    CR.trace(::Total, θ, v, s, v′, s′) = (s′,)
    obj = Interfaces.Arguments(;
        piece = Total(), role = CR.Trace(), args = whole
    )
    @test Interfaces.test(CR.PieceInterface, Total, (obj,); show = false)
    obj = Interfaces.Arguments(;
        piece = CR.Transform(clamp, 0.0, 1.0), role = CR.Trace(),
        args = (zeros(0), whole[2:end]...)
    )
    @test Interfaces.test(CR.PieceInterface, CR.Transform, (obj,); show = false)
end

@testitem "Interfaces: a group's entries of the strata vectors" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    # Group `g` of `G` reads and writes entry `(i - 1) G + g` of each
    # compartment `i`.
    x = collect(1.0:12.0)
    @test CR._gather(x, Val(3), 4, 2) == (2.0, 6.0, 10.0)
    CR._scatter!(x, (-1.0, -2.0, -3.0), 4, 2)
    @test x[[2, 6, 10]] == [-1.0, -2.0, -3.0]
    @test x[[1, 3, 4, 5]] == [1.0, 3.0, 4.0, 5.0]
    # A blockwise Depletion's step on the whole vectors gives what its group
    # step gives on each group's gathered values: without a draw, with a
    # queue, with an overflow into a stratum, and with flows after a
    # weighted draw.
    deps = (
        CR.Depletion(
            CR.Flow(:A => :B, 0.1), CR.Flow(:B => 0, 2.0; form = CR.Truncate());
            pools = (:A, :B)
        ),
        CR.Depletion(
            5.0,
            CR.Truncate(; into = :O, overflow = CR.ToQueue()); pools = (:O,)
        ),
        CR.Depletion(
            5.0,
            CR.Truncate(; into = :O, overflow = CR.ToStratum()); pools = (:O,)
        ),
        CR.Depletion(
            100.0, CR.Hazard(; weights = (S = 1, V = 0.3)),
            CR.Flow(:S => :V, 2.0; form = CR.Truncate()); pools = (:S, :V)
        ),
    )
    G = 3
    for m in deps
        nv, ns = CR.blocks(m)
        v = [1.0 + 0.5 * k for k in 1:(nv * G)]
        s = [3.0 + k for k in 1:(ns * G)]
        v′, s′ = copy(v), copy(s)
        CR._stage!(m, v′, s′, 1)
        for g in 1:G
            vg, sg = CR._gather(v, Val(nv), G, g), CR._gather(s, Val(ns), G, g)
            out = CR._block_step(m, vg, sg, 1, g)
            @test out[1] == CR._gather(v′, Val(nv), G, g)
            @test out[2] == CR._gather(s′, Val(ns), G, g)
        end
    end
end

@testitem "Interfaces: state length" begin
    using ComposableRecurrences, Interfaces, LinearAlgebra
    CR = ComposableRecurrences
    # A protected pool keeps two entries per stratum.
    d = CR.Depletion(
        100.0, CR.Hazard(; weights = (S = 1, V = 0.3)),
        CR.Flow(1 => 2, 1.0; form = CR.Truncate()); pools = (:S, :V)
    )
    objs = (
        Interfaces.Arguments(
            ; piece = d, role = CR.Init(), args = (zeros(4), ones(2, 3))
        ),
        Interfaces.Arguments(;
            piece = d, role = CR.Step(), args = (
                [1.0, 2.0], [90.0, 80.0, 5.0, 6.0], 1,
            )
        ),
    )
    @test Interfaces.test(
        CR.PieceInterface{(:nstate,)}, CR.Depletion, objs; show = false
    )
    # A pointwise modifier that claims more than one entry per stratum fails.
    struct DoubleState end
    CR.nstate(::DoubleState, S) = 2S
    CR.step(::DoubleState, θ, v, s) = (v, s)
    CR.init(::DoubleState, θ, history) = 0
    obj = Interfaces.Arguments(;
        piece = DoubleState(), role = CR.Step(), args = (
            [1.0, 2.0], zeros(4), 1,
        )
    )
    @test !Interfaces.test(
        CR.PieceInterface{(:nstate,)}, DoubleState, (obj,); show = false
    )
    # A state that does not match nstate fails.
    obj = Interfaces.Arguments(;
        piece = CR.Transform(clamp, 0.0, 1.0), role = CR.Step(),
        args = ([1.0, 2.0], zeros(3), 1)
    )
    @test !Interfaces.test(
        CR.PieceInterface{(:nstate,)}, CR.Transform, (obj,); show = false
    )
    # Roles other than Init and Step have no state to check.
    obj = Interfaces.Arguments(;
        piece = 0.5I, role = CR.Pressure(), args = (zeros(2), [1.0, 2.0], 1)
    )
    @test Interfaces.test(
        CR.PieceInterface{(:nstate,)}, UniformScaling, (obj,); show = false
    )
end

@testitem "param_eltype recurses through fields" setup = [TestModifiers] begin
    using ComposableRecurrences, ForwardDiff, LinearAlgebra
    CR = ComposableRecurrences
    D = ForwardDiff.Dual{Nothing, Float64, 1}
    d = ForwardDiff.Dual{Nothing}(1.0, 1.0)
    @test CR.param_eltype(LooseScale(1.0f0, (; b = 2))) == Float32
    @test CR.param_eltype(LooseScale(1.0, (; b = d))) == D
    @test CR.param_eltype((1.0f0, [d])) == D
    @test CR.param_eltype(Recurrence([1.0f0]; coupling = 2.0I)) == Float64
    @test CR.param_eltype(nothing) == Bool
    @test CR.param_eltype(HistoryTotal()) == Bool
end

@testitem "param_eltype infers through nested structs" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    struct Outer{T}
        x::T
    end
    struct Inner{A, B, C}
        a::A
        b::B
        c::C
    end
    struct Leaf end
    # An inner struct or tuple with more fields than the outer one.
    x = (Outer((Inner(Leaf(), 1.0f0, (Leaf(), 2.0, (; c = 3.0f0))),)),)
    @test (@inferred CR.param_eltype(x)) == Float64
    @test (@inferred CR.param_eltype(Outer(Leaf()))) == Bool
    # A tuple wider than a variadic `promote_type` infers.
    @test (
        @inferred CR.param_eltype(ntuple(i -> Float32(i), Val(40)))
    ) == Float32
    @test (
        @inferred CR.param_eltype((ntuple(Float32, Val(39))..., 1.0))
    ) == Float64
end

@testitem "NoAdjoint forwards to the operator" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    r = Recurrence([0.2, 0.3, 0.5])
    R = fill(1.1, 8)
    @test CR.NoAdjoint(r)(R; history = ones(3)) == r(R; history = ones(3))
    c = Convolution([0.5, 0.5])
    @test CR.NoAdjoint(c)(R) == c(R)
end

@testitem "Interfaces: the built-ins' steps on the whole vectors" begin
    using ComposableRecurrences, LinearAlgebra
    CR = ComposableRecurrences
    # The built-in pointwise modifiers and forms run their step on one
    # stratum when the operators step the whole vectors, as a user's pure
    # step does.
    pool = CR.Depletion(
        100.0, CR.Hazard(), CR.Flow(
            0 => 1, 2.0; form = CR.Truncate()
        ); pools = (:S,)
    )
    for m in (CR.Depletion(PerStratum([100.0, 80.0])), pool)
        v, s = [2.0, 3.0], [70.0, 60.0]
        CR._stage!(m, v, s, 1)
        @test (v[2], s[2]) == CR._step(m, 3.0, 60.0, 1, 2)
        g = (; piece = nothing, v = [1.0, 1.0], s = [0.5, 0.5])
        CR._vector_pullback!(g, m, [2.0, 3.0], [70.0, 60.0], 1)
        @test (g.v[2], g.s[2]) == CR._step_pullback(
            (; piece = nothing, v = 1.0, s = 0.5), m, 3.0, 60.0, 1, 2
        )
    end
    grads = (; piece = (; θ = Ref(0.0)), v = 1.0, s = 0.5)
    @test CR._step_pullback(grads, CR.Transform(+, 1.0), 2.0, 0.0, 1, 1) == (
        1.0, 0.5,
    )
    @test grads.piece.θ[] == 1.0
    grads = (; piece = (; θ = (Ref(0.0), Ref(0.0))), v = 1.0, s = 0.0)
    @test CR._step_pullback(
        grads, CR.Transform(clamp, 0.0, 1.0), 2.0, 0.0, 1, 1
    ) == (0.0, 0.0)
    @test grads.piece.θ[2][] == 1.0
    @test grads.piece.θ[1][] == 0.0
    # A form's draw is its pure step with the population as `θ.N` beside
    # its own fields; the cotangents of its parameters, summed over the
    # entries, go to the form's mirror.
    for form in (CR.Hazard(1.0), CR.Floor(1.0), CR.Truncate(), CR.Truncate(0.1))
        names = fieldnames(typeof(form))
        fields = map(n -> getfield(form, n), names)
        θ = NamedTuple{(names..., :N)}((fields..., 100.0))
        @test CR._draw(form, 3.0, 1.5, 100.0) == CR.step(form, θ, 3.0, 1.5)
        m̄, m̄1, m̄2 = (CR._zero_mirror(form) for _ in 1:3)
        for (v, s, m̄k) in ((2.0, 80.0, m̄1), (3.0, 1.5, m̄2)), x̄ in (m̄, m̄k)
            ḡ = (; piece = x̄, v = 1.0, s = 0.5)
            CR._form_pullback(ḡ, form, v, s, 100.0)
        end
        @test CR._mirror_params(m̄, form) ≈
            CR._mirror_params(m̄1, form) + CR._mirror_params(m̄2, form)
    end
    # A diagonal coupling scales each stratum's pressure.
    q = zeros(2)
    CR.forward!(Diagonal([0.5, 2.0]), CR.Pressure(), q, [2.0, 3.0], 1)
    @test q == [1.0, 6.0]
end

@testitem "Interfaces: the generic steps on a user type's pure step" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    # A pointwise modifier, a blockwise one and a depletion form, each with
    # a pure step and its own pullback, run through the generic kernels.
    struct Halve end
    CR.step(::Halve, θ, v, s) = (v / 2, s + v / 2)
    CR.step_pullback(::Halve, θ, v, s, v̄′, s̄′) = ((v̄′ + s̄′) / 2, s̄′, (;))
    @test CR.uses_adjoint(Halve(), CR.Step())
    @test CR._step(Halve(), 2.0, 1.0, 1, 3) == (1.0, 2.0)
    pointwise = (; piece = nothing, v = 1.0, s = 1.0)
    @test CR._step_pullback(pointwise, Halve(), 2.0, 1.0, 1, 3) == (1.0, 1.0)
    struct Swap end
    CR.blocks(::Swap) = (2, 0)
    CR.step(::Swap, θ, v, s) = ((v[2], v[1]), ())
    CR.step_pullback(::Swap, θ, v, s, v̄′, s̄′) = ((v̄′[2], v̄′[1]), (), (;))
    @test CR._block_step(Swap(), (1.0, 2.0), (), 1, 2) == ((2.0, 1.0), ())
    blockwise = (; piece = nothing, v = (3.0, 4.0), s = ())
    @test CR._block_back(blockwise, Swap(), (1.0, 2.0), (), 1, 2) == (
        (4.0, 3.0), (),
    )
    struct Half end
    CR.step(::Half, θ, v, s) = (v / 2, s - v / 2)
    CR.step_pullback(::Half, θ, v, s, v̄′, s̄′) = ((v̄′ - s̄′) / 2, s̄′, (;))
    @test CR._draw(Half(), 2.0, 5.0, 100.0) == (1.0, 4.0)
    form = (; piece = nothing, v = 1.0, s = 0.5)
    @test CR._form_pullback(form, Half(), 2.0, 5.0, 100.0) == (0.25, 0.5, 0.0)
end

@testitem "Interfaces: a modifier with no step says what it needs" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    # A type made a modifier without a `step` or a `forward!` for `Step()`
    # has no step to run.
    struct NoStep end
    r = Recurrence([0.5, 0.5]; modifiers = (NoStep(),))
    msg = "has neither step(m, θ, v, s) nor forward!(m, Step(), v, s, t)"
    @test_throws msg r(ones(2, 3); history = ones(2, 2))
end

@testitem "Interfaces: the stateless component checks the declaration" begin
    using ComposableRecurrences, Interfaces
    CR = ComposableRecurrences
    # Whole-step modifiers: one keeps its state, one declared stateless
    # moves it.
    struct Halve end
    CR.isstateless(::Halve) = true
    function CR.forward!(::Halve, ::CR.Step, v, s, t)
        v ./= 2
        return nothing
    end
    # Declared stateless, but its step moves the state.
    struct Drift end
    CR.isstateless(::Drift) = true
    function CR.forward!(::Drift, ::CR.Step, v, s, t)
        s .+= 1
        return nothing
    end
    step(m) = Interfaces.Arguments(;
        piece = m, role = CR.Step(), args = (ones(3), zeros(3), 1)
    )
    stateless = CR.PieceInterface{(:stateless,)}
    @test Interfaces.test(stateless, Halve, (step(Halve()),); show = false)
    @test !Interfaces.test(stateless, Drift, (step(Drift()),); show = false)
    # A modifier not declared stateless passes whatever its step does.
    @test Interfaces.test(
        stateless, CR.Depletion, (step(CR.Depletion(9.0)),); show = false
    )
end
