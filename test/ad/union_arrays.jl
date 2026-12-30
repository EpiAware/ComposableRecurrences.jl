# Inputs whose element type still allows `missing`, as a table column's does.
# In a copy between two such arrays Enzyme loses derivatives in reverse mode and
# uses values as derivatives in forward mode. It can hide in a short array, so
# these are longer and their lengths are read at run time.

@testsnippet FittedArray begin
    # The plain data `A`, with a fitted value as its last entry, in an array
    # that allows `missing`.
    function fitted(A, value)
        B = Array{Union{Missing, typeof(value)}}(undef, size(A))
        for i in eachindex(A)
            B[i] = A[i]
        end
        B[end] = value
        return B
    end
end

@testitem "Gradients over inputs whose element type allows missing" tags = [
    :ad, :forwarddiff, :reversediff, :reversediff_compiled, :mooncake,
    :mooncake_forward, :mooncake_reverse, :enzyme, :enzyme_forward,
    :enzyme_reverse,
] setup = [FittedArray, JobBackends, RuntimeEnzyme] begin
    using ComposableRecurrences
    using ADTypes: AutoForwardDiff, AutoMooncake, AutoMooncakeForward,
        AutoReverseDiff
    using DifferentiationInterface: gradient
    import ForwardDiff, Mooncake, ReverseDiff
    maybe(A) = Array{Union{Missing, Float64}}(A)
    const n = parse(Int, "40")
    const g = [0.2, 0.5, 0.3]
    const x, h = maybe(1.0:n), maybe(1.0:(n ÷ 2))
    const X = maybe([i + 0.1t for i in 1:3, t in 1:n])
    const H = maybe([i * t / n for i in 1:3, t in 1:(n ÷ 2)])
    const x0, X0, h0, H0 = Float64.(x), Float64.(X), Float64.(h), Float64.(H)
    const real_x, real_h = Vector{Real}(x0), Vector{Real}(h0)
    const H2 = H[1:2, :]
    const K = [0.2 0.5 0.3; 0.1 0.1 0.8; 0.4 0.4 0.2]
    const W = [sin(i + t) for i in 1:3, t in 1:n]
    losses = (
        "history" => θ ->
        sum(abs2, Convolution(θ[1] .* g)(θ[2] .* x0; history = h)),
        "history of strata" => θ ->
        sum(W .* Convolution(θ[1] .* g)(θ[2] .* X0; history = H)),
        "PerStratum history" => θ ->
        sum(W .* Convolution(θ[1] .* g)(θ[2] .* X0; history = PerStratum(H))),
        "input" => θ ->
        sum(abs2, Convolution(θ[1] .* g)(x; gain = θ[2], history = h0)),
        "input of strata" => θ ->
        sum(
            W .* Convolution(PerStratum(θ[1] .* K))(
                X; gain = θ[2], history = H
            )
        ),
        "outputs after the input" => θ ->
        sum(abs2, Convolution(θ[1] .* g)(x; gain = θ[2], stop = n + 2)),
        "recurrence history" => θ ->
        sum(
            abs2, Recurrence(θ[1] .* g)(θ[2] .* one.(x0); history = h)
        ),
        "input and history" => θ ->
        sum(abs2, Convolution(θ[1] .* g)(x; gain = θ[2], history = h)),
        "Real history" => θ ->
        sum(abs2, Convolution(θ[1] .* g)(θ[2] .* x0; history = real_h)),
        "Real input and history" => θ ->
        sum(
            abs2, Convolution(θ[1] .* g)(
                real_x; gain = θ[2], history = real_h
            )
        ),
        "a tuple of series" => θ ->
        sum(
            y -> sum(abs2, y),
            Convolution(θ[1] .* g)((x, x); gain = θ[2], history = H2)
        ),
        "a tuple of series without the rule" => θ ->
        sum(
            y -> sum(abs2, y), ComposableRecurrences.NoAdjoint(
                Convolution(θ[1] .* g)
            )((x, x); gain = θ[2])
        ),
        # A fitted value inside the array beside the data.
        "fitted value in the input" => θ ->
        sum(abs2, Convolution(θ[1] .* g)(fitted(x0, θ[2]); history = h0)),
        "fitted value in the history" => θ ->
        sum(abs2, Convolution(θ[1] .* g)(x0; history = fitted(h0, θ[2]))),
        "fitted value in an input of strata" => θ ->
        sum(W .* Convolution(θ[1] .* g)(fitted(X0, θ[2]); history = H0)),
        "fitted value in a recurrence's history" => θ ->
        sum(abs2, Recurrence(θ[1] .* g)(one.(x0); history = fitted(h0, θ[2]))),
    )
    backends = job_backends(
        :forwarddiff => AutoForwardDiff(),
        :reversediff => AutoReverseDiff(),
        :reversediff_compiled => AutoReverseDiff(; compile = true),
        :mooncake_forward => AutoMooncakeForward(),
        :mooncake_reverse => AutoMooncake(),
        :enzyme_forward => runtime_enzyme(Enzyme.Forward),
        :enzyme_reverse => runtime_enzyme(Enzyme.Reverse),
    )
    θ, ε = [0.8, 1.1], 1.0e-5
    for (name, f) in losses
        central = map(eachindex(θ)) do i
            e = ε .* (eachindex(θ) .== i)
            (f(θ .+ e) - f(θ .- e)) / 2ε
        end
        @testset "$name, $(nameof(typeof(b)))" for b in backends
            @test gradient(f, b, θ) ≈ central rtol = 1.0e-6
        end
    end
end

# Data in constant globals, for which Enzyme's default modes give no error.
@testsnippet MissingGlobals begin
    using ComposableRecurrences
    using Enzyme: Enzyme, Const
    using ForwardDiff: ForwardDiff
    const n = parse(Int, "40")
    const g, x0, h0 = [0.2, 0.5, 0.3], collect(1.0:n), collect(1.0:(n ÷ 2))
    const x = Vector{Union{Missing, Float64}}(x0)
    const h = Vector{Union{Missing, Float64}}(h0)
    function test_missing_globals(mode)
        losses = (
            "history" => θ ->
            sum(Convolution(g)(θ[1] .* x0; history = h)),
            "input" => θ ->
            sum(Convolution(g)(x; gain = θ[1], history = h0)),
            "input and history" => θ ->
            sum(Convolution(g)(x; gain = θ[1], history = h)),
            "outputs after the input" => θ ->
            sum(Convolution(θ[1] .* g)(x; stop = n + 2)),
            "fitted value in the history" => θ ->
            sum(Convolution(g)(x0; history = fitted(h0, θ[1]))),
            "fitted value in the input" => θ ->
            sum(Convolution(g)(fitted(x0, θ[1]); history = h0)),
        )
        for (name, loss) in losses
            @testset "$name" begin
                G = only(Enzyme.gradient(mode, Const(loss), [0.7]))
                @test collect(G) ≈ ForwardDiff.gradient(loss, [0.7])
            end
        end
        # With the number type read from the values, these modes stop with an
        # error of Enzyme's. The other test covers runtime activity.
        real_x, real_h = Vector{Real}(x0), Vector{Real}(h0)
        for (x, h) in ((x0, real_h), (real_x, h0), (real_x, real_h))
            loss = (θ, x, h) -> sum(Convolution(g)(θ[1] .* x; history = h))
            @test_throws Exception Enzyme.gradient(
                mode, Const(loss), [0.7], Const(x), Const(h)
            )
        end
        return nothing
    end
end

@testitem "Enzyme forward over constant globals whose element type allows missing" tags = [:ad, :enzyme, :enzyme_forward] setup = [FittedArray, MissingGlobals] begin
    test_missing_globals(Enzyme.Forward)
end

@testitem "Enzyme reverse over constant globals whose element type allows missing" tags = [:ad, :enzyme, :enzyme_reverse] setup = [FittedArray, MissingGlobals] begin
    test_missing_globals(Enzyme.Reverse)
end
