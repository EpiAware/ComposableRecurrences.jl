# Batched: one coupling within each batch of strata, and a history with a
# batch axis. Values against the batches run one at a time, the pullback
# against ForwardDiff, and the rule passes on a device against the host.

@testitem "Batched: each batch runs as the model alone" begin
    using ComposableRecurrences
    using ComposableRecurrences: Batched, Depletion, Gather, Pressure, Resume
    using LinearAlgebra: I, kron
    S, B, T = 3, 4, 8
    K = [0.8 0.1 0.1; 0.2 0.7 0.1; 0.1 0.2 0.7]
    g = [0.5, 0.3, 0.2]
    h = [1.0 + 0.1 * s + 0.2 * b + 0.05 * i for s in 1:S, b in 1:B, i in 1:3]
    R = [1.0 + 0.1 * sin(s + t + b) for s in 1:S, b in 1:B, t in 1:T]
    pop = [50.0, 80.0, 60.0]
    # The population is stored once and read by each batch.
    rows = repeat(1:S, B)
    batched = Recurrence(
        g; coupling = Batched(K),
        modifiers = (Depletion(Gather(PerStratum(pop), rows)),)
    )
    each = Recurrence(
        g; coupling = K, modifiers = (Depletion(PerStratum(pop)),)
    )
    rec = (Resume(), Pressure())
    out = @inferred batched(R; history = h, record = rec)
    @test size(out.y) == size(out.pressure) == (S, B, T)
    for b in 1:B
        one = each(R[:, b, :]; history = h[:, b, :], record = rec)
        @test out.y[:, b, :] ≈ one.y
        @test out.pressure[:, b, :] ≈ one.pressure
        rows_b = ((b - 1) * S + 1):(b * S)
        @test out.state.history[rows_b, :] ≈ one.state.history
    end
    # The same coupling written out, and a scalar gain with an add input.
    flat(x) = reshape(x, S * B, :)
    dense = Recurrence(
        g; coupling = kron(Matrix(I, B, B), K), modifiers = batched.modifiers
    )
    @test flat(out.y) ≈ dense(flat(R); history = flat(h))
    @test batched(flat(R); history = flat(h)) ≈ flat(out.y)
    @test (@inferred batched(1.1; history = h, add = 0.1 .* R)) ≈
        reshape(dense(1.1; history = flat(h), add = 0.1 .* flat(R)), S, B, T)
    # A resumed call takes inputs with a batch axis too.
    first_part = batched(R; history = h, stop = 3, record = Resume())
    @test batched(R; state = first_part.state) ≈ out.y[:, :, 4:end]
    # Dual numbers take the same product.
    using ForwardDiff: Dual, value
    @test value.(batched(Dual.(R, 1.0); history = h)) ≈ out.y

    @test_throws DimensionMismatch Batched(ones(2, 3))
    @test_throws "multiple of 3" batched(ones(4, T); history = ones(4, 3))
    @test sprint(show, Batched(K)) isa String
end

@testitem "Batched: the pullback matches ForwardDiff" setup = [AdjointCheck] begin
    using ComposableRecurrences
    using ComposableRecurrences: Batched
    S, B, T = 2, 3, 6
    K = [0.8 0.2; 0.3 0.7]
    R = [1.0 + 0.1 * sin(k + t) for k in 1:(S * B), t in 1:T]
    h = [1.0 + 0.1 * k + 0.05 * i for k in 1:(S * B), i in 1:2]
    ops = (
        Recurrence([0.5, 0.3]; coupling = Batched(K)),
        Recurrence(
            [0.5, 0.3]; coupling = Batched(K),
            modifiers = (CR.Depletion(60.0),)
        ),
    )
    for r in ops
        args = CR._run_args(r, R, h, nothing, nothing, 1)
        @test pullback_matches(r, args..., nothing)
    end
    @test CR.uses_adjoint(first(ops), CR.Run())
end

@testitem "JLArrays: the rule passes of a Batched coupling match the CPU" setup = [DeviceRules] begin
    using ComposableRecurrences: Batched
    S, B = 2, 3
    K = [0.8 0.2; 0.3 0.7]
    host = recurrence_case(Batched(K), S * B, false)
    device = recurrence_case(Batched(K), S * B, true)
    @test first(device).coupling.K isa JLArray
    @test inferred_route(device[1], device[2]...) === Val(:rule)
    matches_host(host..., device..., S * B)
end
