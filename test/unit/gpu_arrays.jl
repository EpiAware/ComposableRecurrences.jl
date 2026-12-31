# The forward pass on GPU arrays, run on JLArrays without a GPU: every
# operator, coupling and built-in modifier gives the CPU values with every
# array on the device, without scalar indexing, and returns device arrays.

@testmodule GPUCases begin
    using ComposableRecurrences
    using ComposableRecurrences: Derived
    using ComposableRecurrences: Allocate, Depletion,
        Flow, Floor, Hazard, Primary, Recent, Redistribute, Share, Survival,
        Truncate, Transform, contributions
    using JLArrays: JLSparseMatrixCSR
    using LinearAlgebra: Diagonal, I
    using SparseArrays: sparse

    const S, T, L = 3, 20, 4
    const g0 = [0.4, 0.3, 0.2, 0.1]
    const R0 = collect(range(0.9, 1.2; length = T))
    const RS = [0.9 + 0.1 * k + 0.01 * t for k in 1:S, t in 1:T]
    const H1 = [1.0, 2.0, 1.5, 1.0]
    const HS = [1.0 + 0.5 * k + 0.1 * i for k in 1:S, i in 1:L]
    const K0 = [0.8 0.1 0.1; 0.2 0.7 0.1; 0.1 0.2 0.7]
    const x0 = collect(range(1.0, 3.0; length = T))
    const HX = [0.5, 1.0, 1.5]
    # Time-varying kernels: lags × time, strata × lags × time and
    # strata × strata × lags × time.
    const TVK = repeat(g0, 1, T) .* (1 .+ 0.01 .* (1:T)')
    const TVPS = repeat(reshape(TVK, 1, L, T), S) .* (1:S) ./ S
    const TVPW = reshape(K0, S, S, 1, 1) .* reshape(TVK, 1, 1, L, T)
    # Ragged kernel columns, one to `L` lags long.
    const KR = [g0[1:mod1(t, L)] .* (1 + 0.01 * t) for t in 1:T]
    const NS = [60.0, 50.0, 40.0]
    const TOT = [4.0 + 0.2 * t + p for p in 1:2, t in 1:T]
    # Hazards over time, shared by the strata or one per stratum.
    const HZ1 = 0.1 .+ 0.05 .* sin.(1:T)
    const HZS = [0.1 + 0.05 * sin(k + t) for k in 1:S, t in 1:T]
    # An intensity of movement per origin and time.
    const EM = [0.1 + 0.01 * k + 0.005 * t for k in 1:S, t in 1:T]

    # A sparse coupling on the host, or in CSR form on the device.
    _sparse(d, K) = d(zeros(1)) isa Array ? sparse(K) : JLSparseMatrixCSR(
            sparse(K)
        )

    # Each case maps `d`, which moves an array to the device (or leaves it
    # on the host), to the output of one call with every array moved. A case
    # with a scalar parameter also takes its float type `F`, so a run in
    # `Float32` holds no `Float64` that would promote its output.
    const CASES = [
        "Recurrence, fixed kernel" =>
            d -> Recurrence(d(g0))(d(R0); history = d(H1)),
        "Recurrence, scalar gain and add" =>
            (d, F = Float64) -> Recurrence(d([0.5, 0.2]))(
            F(1); history = d(H1), add = d(0.1 .* sin.(1:T))
        ),
        "Recurrence, strata with add" =>
            d -> Recurrence(d(g0))(d(RS); history = d(HS), add = d(0.1 .* RS)),
        "Recurrence, start" =>
            d -> Recurrence(d(g0))(d(R0); history = d(H1), start = 5),
        "Recurrence, PerStratum kernel" =>
            d -> Recurrence(PerStratum(d(repeat(g0', S) .* (1:S) ./ S)))(
            d(RS); history = d(HS)
        ),
        "Recurrence, Pairwise kernel" =>
            d -> Recurrence(
            Pairwise(d(reshape(K0, S, S, 1) .* reshape(g0, 1, 1, L)))
        )(
            d(RS); history = d(HS)
        ),
        "Recurrence, TimeVarying kernel" =>
            d -> Recurrence(TimeVarying(d(TVK)))(d(R0); history = d(H1)),
        "Recurrence, TimeVarying PerStratum kernel" =>
            d -> Recurrence(TimeVarying(PerStratum(d(TVPS))))(
            d(RS); history = d(HS)
        ),
        "Recurrence, TimeVarying Pairwise kernel" =>
            d -> Recurrence(TimeVarying(Pairwise(d(TVPW))))(
            d(RS); history = d(HS)
        ),
        "Recurrence, Primary kernel" =>
            d -> Recurrence(TimeVarying(d(TVK), Primary()))(
            d(R0); history = d(H1), start = 5
        ),
        "Recurrence, Primary PerStratum kernel" =>
            d -> Recurrence(TimeVarying(PerStratum(d(TVPS)), Primary()))(
            d(RS); history = d(HS), start = 5
        ),
        "Recurrence, Primary Pairwise kernel" =>
            d -> Recurrence(TimeVarying(Pairwise(d(TVPW)), Primary()))(
            d(RS); history = d(HS), start = 5
        ),
        "Recurrence, ragged kernel" =>
            d -> Recurrence(TimeVarying(d.(KR)))(d(RS); history = d(HS)),
        "Recurrence, ragged Primary kernel" =>
            d -> Recurrence(TimeVarying(d.(KR), Primary()))(
            d(R0); history = d(H1), start = 5
        ),
        "Recurrence, inputs as views" =>
            d -> Recurrence(d(g0))(view(d(RS), :, 1:T); history = d(HS)),
        "Recurrence, dense coupling" =>
            d -> Recurrence(d(g0); coupling = d(K0))(d(RS); history = d(HS)),
        "Recurrence, sparse coupling" =>
            (d, F = Float64) -> Recurrence(
            d(g0); coupling = _sparse(d, F.(K0))
        )(d(RS); history = d(HS)),
        "Recurrence, Diagonal coupling" =>
            d -> Recurrence(d(g0); coupling = Diagonal(d([0.5, 1.0, 1.5])))(
            d(RS); history = d(HS)
        ),
        "Recurrence, scaled I coupling" =>
            (d, F = Float64) -> Recurrence(d(g0); coupling = F(0.5) * I)(
            d(RS); history = d(HS)
        ),
        "Recurrence, TimeVarying coupling" =>
            d -> Recurrence(
            d(g0); coupling = TimeVarying(d(repeat(K0, 1, 1, T)))
        )(
            d(RS); history = d(HS)
        ),
        "Convolution, fixed kernel" =>
            d -> Convolution(d(g0))(d(x0); history = d(HX)),
        "Convolution, strata with gain and history" =>
            d -> Convolution(d(g0))(
            d(RS); history = d(HS[:, 1:3]), gain = d(RS)
        ),
        "Convolution, gain and add" =>
            d -> Convolution(d(g0))(d(x0); gain = d(R0), add = d(0.1 .* x0)),
        "Convolution, start and stop" =>
            d -> Convolution(d(g0))(d(x0); start = 3, stop = 15),
        "Convolution, PerStratum kernel" =>
            d -> Convolution(PerStratum(d(repeat(g0', S))))(d(RS)),
        "Convolution, TimeVarying kernel, Secondary()" =>
            d -> Convolution(TimeVarying(d(TVK)))(d(x0); history = d(HX)),
        "Convolution, TimeVarying kernel, Primary()" =>
            d -> Convolution(TimeVarying(d(TVK), Primary()))(d(x0)),
        "Convolution, TimeVarying PerStratum kernel, Secondary()" =>
            d -> Convolution(TimeVarying(PerStratum(d(TVPS))))(d(RS)),
        "Convolution, TimeVarying PerStratum kernel, Primary()" =>
            d -> Convolution(TimeVarying(PerStratum(d(TVPS)), Primary()))(
            d(RS)
        ),
        "Convolution, ragged kernel, Secondary()" =>
            d -> Convolution(TimeVarying(d.(KR)))(d(x0); history = d(HX)),
        "Convolution, ragged kernel, Primary()" =>
            d -> Convolution(TimeVarying(d.(KR), Primary()))(d(RS)),
        "contributions" =>
            d -> contributions(Convolution(d(g0)), d(x0)),
        "contributions by input time, Primary kernel with a gain" =>
            d -> contributions(
            Convolution(TimeVarying(d(TVK), Primary())), d(RS[:, 1:(T - 2)]);
            gain = d(RS), stop = T, indexing = Primary()
        ),
        "Recurrence reversed in time, kernel over time and depletion" =>
            d -> reverse(
            Recurrence(
                TimeVarying(d(TVK)); coupling = d(K0),
                modifiers = (Depletion(PerStratum(d(NS))),)
            )
        )(d(RS); add = d(RS), tail = d(HS), start = 2),
        "Depletion (Hazard)" =>
            (d, F = Float64) -> Recurrence(
            d(g0); modifiers = (Depletion(F(60)),)
        )(
            d(1.5 .* R0); history = d(H1)
        ),
        "Depletion (Floor), PerStratum population" =>
            d -> Recurrence(
            d(g0); modifiers = (Depletion(PerStratum(d(NS)), Floor()),)
        )(d(RS); history = d(HS)),
        "Depletion, heterogeneity and starting pool" =>
            (d, F = Float64) -> Recurrence(
            d(g0); modifiers = (
                Depletion(F(60), Hazard(F(2)); pools = (S = F(50),)),
            )
        )(d(R0); history = d(H1)),
        "Depletion with removals" =>
            (d, F = Float64) -> Recurrence(
            d(g0);
            modifiers = (
                Depletion(
                    F(60), Hazard(),
                    Flow(
                        :S => 0, TimeVarying(d(0.5 .+ 0.2 .* sin.(1:T)));
                        form = Truncate()
                    )
                ),
            )
        )(d(1.5 .* R0); history = d(H1)),
        "Depletion with a protected pool" =>
            d -> Recurrence(
            d(g0);
            modifiers = (
                Depletion(
                    PerStratum(d(NS)),
                    Hazard(
                        ; weights = (S = 1, V = PerStratum(d([0.3, 0.2, 0.1])))
                    ),
                    Flow(
                        1 => 2,
                        TimeVarying(
                            PerStratum(d(fill(0.3, S, T)))
                        ); form = Truncate()
                    );
                    pools = (S = nothing, V = PerStratum(d([1.0, 2.0, 3.0])))
                ),
            )
        )(d(RS); history = d(HS)),
        "Flows, one group of three compartments with every form" =>
            (d, F = Float64) -> Recurrence(
            d([1.0]);
            modifiers = (
                Depletion(
                    Flow(1 => 2, PerStratum(d([0.3]))),
                    Flow(1 => 0, F(0.05)),
                    Flow(2 => 3, TimeVarying(d(fill(0.1, T))); form = Share()),
                    Flow(3 => 0, F(0.2); form = Truncate()); pools = (
                        :A, :B, :C,
                    )
                ),
            )
        )(d(RS); history = d(HS[:, end:end])),
        "Depletion with a protected pool and waning flows" =>
            (d, F = Float64) -> Recurrence(
            d(g0);
            modifiers = (
                Depletion(
                    PerStratum(d(NS)),
                    Hazard(
                        ; weights = (S = 1, V = PerStratum(d([0.3, 0.2, 0.1])))
                    ),
                    Flow(
                        1 => 2,
                        TimeVarying(
                            PerStratum(d(fill(0.3, S, T)))
                        ); form = Truncate()
                    ),
                    Flow(2 => 1, PerStratum(d([0.05, 0.1, 0.2]))),
                    Flow(1 => 0, F(0.01); form = Share()); pools = (:S, :V)
                ),
            )
        )(d(RS); history = d(HS)),
        "Depletion with a rate removal" =>
            d -> Recurrence(
            d(g0);
            modifiers = (
                Depletion(
                    PerStratum(d(NS)), Hazard(),
                    Flow(1 => 0, PerStratum(d([0.01, 0.02, 0.03])))
                ),
            )
        )(d(RS); history = d(HS)),
        "Allocate" =>
            d -> Recurrence(
            d(g0); modifiers = (
                Allocate([1:2, 3:3], TimeVarying(PerStratum(d(TOT)))),
            )
        )(d(RS); history = d(HS)),
        "Allocate, one total per group" =>
            d -> Recurrence(
            d(g0); modifiers = (
                Allocate([[1, 3], [2]], PerStratum(d([6.0, 3.0]))),
            )
        )(d(RS); history = d(HS)),
        "Allocate with imports and a spill" =>
            d -> Recurrence(
            d(g0);
            modifiers = (
                Allocate(
                    [1:2, 3:3], TimeVarying(PerStratum(d(TOT)));
                    imports = (
                        PerStratum(d([0.2, 0.1])),
                        d([0.0 0.0 0.6; 0.0 0.0 0.4; 0.3 0.7 0.0]),
                    ),
                    spill = Redistribute(
                        d(
                            Redistribute(
                                [0.0 1.0 0.0; 1.0 0.0 0.0; 0.0 0.0 0.0], [
                                    0.1, 0.2, 0.3,
                                ]
                            ).M
                        )
                    )
                ),
            )
        )(d(RS); history = d(HS)),
        "Transform" =>
            d -> Recurrence(
            d(g0);
            modifiers = (
                Transform(
                    (v, c) -> c * v / (c + v),
                    TimeVarying(d(5.0 .+ 0.1 .* (1:T)))
                ),
            )
        )(d(R0); history = d(H1)),
        "Transform with a tuple and Derived" =>
            (d, F = Float64) -> Recurrence(
            d(g0);
            modifiers = (
                Transform(
                    (v, θ) -> θ[1] * v + θ[2],
                    (
                        F(0.8) * Derived(
                            exp, TimeVarying(d(0.03 .* sin.(1:T)))
                        ),
                        PerStratum(d([0.1, 0.2, 0.3])),
                    )
                ),
            )
        )(d(RS); history = d(HS)),
        "Transform(+, b)" =>
            d -> Recurrence(
            d(g0); modifiers = (Transform(+, TimeVarying(d(0.1 .* cos.(1:T)))),)
        )(
            d(R0); history = d(H1)
        ),
        "Transform(clamp, lo, hi)" =>
            d -> Recurrence(
            d(g0);
            modifiers = (
                Transform(
                    clamp, TimeVarying(PerStratum(d(fill(1.2, S, T)))),
                    PerStratum(d([1.5, 1.6, 1.7]))
                ),
            )
        )(d(RS); history = d(HS)),
        "Redistribute" =>
            d -> Recurrence(
            d(g0);
            modifiers = (
                Redistribute(
                    TimeVarying(
                        d(
                            cat(
                                (
                                    Redistribute(
                                        K0 - 0.5I, 0.1 + 0.001 * t
                                    ).M for t in 1:T
                                )...;
                                dims = 3
                            )
                        )
                    )
                ),
            )
        )(d(RS); history = d(HS)),
        "Redistribute, one intensity per stratum" =>
            d -> Recurrence(
            d(g0);
            modifiers = (
                Redistribute(d(Redistribute(K0 - 0.5I, [0.1, 0.2, 0.3]).M)),
            )
        )(d(RS); history = d(HS)),
        "Redistribute, a kernel and an intensity over time" =>
            d -> Recurrence(
            d(g0);
            modifiers = (
                Redistribute(d(K0 - 0.5I), d(EM)),
            )
        )(d(RS); history = d(HS)),
        "Redistribute, a kernel that leaks" =>
            d -> Recurrence(
            d(g0);
            modifiers = (
                Redistribute(
                    d(0.5 .* (K0 - 0.5I)), d(fill(0.2, S, T)); leak = true
                ),
            )
        )(d(RS); history = d(HS)),
        "Recurrence, routes" =>
            d -> Recurrence(
            Pairwise(d(K0) => d(g0[2:4]), d(0.5 .* K0) => d(g0))
        )(d(RS); history = d(HS)),
        "Convolution transpose, Primary kernel with a tail" =>
            d -> transpose(Convolution(TimeVarying(d(TVK), Primary())))(
            d(RS); tail = d(HS[:, 1:(L - 1)]), start = 2
        ),
        "Convolution, kernel from a hazard and a survival" =>
            (d, F = Float64) -> Convolution(
            TimeVarying(
                d(g0) * (F(1) - Survival(TimeVarying(d(HZ1)); from = 1)),
                Primary()
            )
        )(d(RS)),
        "contributions by input time, kernel from a hazard and a survival" =>
            (d, F = Float64) -> contributions(
            Convolution(
                TimeVarying(
                    d(g0) * (F(1) - Survival(TimeVarying(d(HZ1)); from = 1)),
                    Primary()
                )
            ), d(RS); indexing = Primary()
        ),
        "Recurrence, kernel shortened by a survival per stratum" =>
            d -> Recurrence(
            TimeVarying(
                d(g0) * Survival(TimeVarying(PerStratum(d(HZS)))), Primary()
            );
            coupling = d(K0)
        )(d(RS); history = d(HS), start = L + 1),
        "Recurrence, feedback from recent outputs across strata" =>
            (d, F = Float64) -> Recurrence(
            d(g0);
            modifiers = (
                Transform(
                    *,
                    Derived(
                        exp, F(-0.05) * Recent(d(g0[1:3]); coupling = d(K0))
                    )
                ),
            )
        )(d(RS); history = d(HS)),
        "Recurrence, feedback from recent outputs" =>
            (d, F = Float64) -> Recurrence(
            d(g0); coupling = d(K0),
            modifiers = (
                Transform(*, Derived(exp, F(-0.05) * Recent(d(g0[1:3])))),
            )
        )(d(RS); history = d(HS)),
        "Modifiers in a chain with a dense coupling" =>
            (d, F = Float64) -> Recurrence(
            d(g0); coupling = d(K0),
            modifiers = (
                Transform(+, F(0.1)), Depletion(PerStratum(d(NS))),
                Allocate([1:2, 3:3], TimeVarying(PerStratum(d(TOT)))),
                Transform(clamp, F(0), F(10)),
            )
        )(d(RS); history = d(HS)),
    ]

    # A run stopped part way and resumed from its state, with the states of
    # pointwise and vector-step modifiers.
    function resumed(d)
        r = Recurrence(
            d(g0);
            modifiers = (
                Depletion(PerStratum(d(NS))),
                Redistribute(d(Redistribute(K0 - 0.5I, 0.1).M)),
                Depletion(
                    60.0, Hazard(; weights = (S = 1, V = 0.3)),
                    Flow(1 => 2, 0.2; form = Truncate()); pools = (:S, :V)
                ),
                Allocate([1:2, 3:3], TimeVarying(PerStratum(d(TOT)))),
            )
        )
        y1, state = r(
            d(RS); history = d(HS), stop = 8,
            record = ComposableRecurrences.Resume()
        )
        return y1, state, r(d(RS); state)
    end

    # Case `f` at float type `F`, which a case with no scalar parameter does
    # not take.
    at(f, d, F) = applicable(f, d, F) ? f(d, F) : f(d)
end

# A run in Float32 stays in Float32: every array is Float32 and each scalar
# parameter is built in Float32, so a Float64 inside the package would
# promote the output. Every case runs once on the host and once on the
# device, there under an explicit `Parallel` executor whose launches are
# recorded, so the one device run checks the values, the element type and
# the kernel arguments. The registry items run the device in Float64
# (`test/unit/registry.jl`). The default executor, which a device array
# resolves to the same `Parallel`, runs three representative cases: an
# operator with a dense coupling, a convolution with strata, and a chain of
# modifiers.
@testitem "Every GPU case in Float32 returns Float32 on the host and on JLArrays, there with plain kernel arguments" tags = [:threads] setup = [GPUCases] begin
    using Adapt: adapt
    using ComposableRecurrences: ComposableRecurrences as CR
    using Base.ScopedValues: with
    using JLArrays, KernelAbstractions
    JLArrays.allowscalar(false)
    KAExt = Base.get_extension(CR, :ComposableRecurrencesKernelAbstractionsExt)
    host(x) = Float32.(x)
    device(x) = JLArray(Float32.(x))
    # A backend that compiles kernels takes plain data only: bits types, or
    # immutable structs whose concretely typed fields are plain, with the
    # backend's device arrays as leaves. JLArrays run kernels as Julia code
    # and do not check, so each launch's arguments are recorded and checked
    # as the launch adapts them.
    # A device array is a leaf: whether its element type can live on the
    # device is the backend's concern, not the launch's.
    plain(::Type{<:JLArrays.JLDeviceArray}) = true
    function plain(T::Type)
        isbitstype(T) && return true
        isconcretetype(
            T
        ) && isstructtype(T) && !ismutabletype(T) || return false
        return all(plain, fieldtypes(T))
    end
    launched(args) = typeof(adapt(JLArrays.Adaptor(), args))
    # The JLArrays backend, keeping the arguments of each launch.
    struct Recording{B}
        inner::B
        args::Vector{Any}
    end
    function KAExt._launch!(b::Recording, body::F, args, n) where {F}
        push!(b.args, args)
        return KAExt._launch!(b.inner, body, args, n)
    end
    jl = KernelAbstractions.get_backend(JLArray(ones(1)))
    # A transpose runs the convolution's reverse blocks, which launch on the
    # arrays' own backend whatever executor is set, so its launches need not
    # be recorded.
    on_arrays_backend = ("Convolution transpose, Primary kernel with a tail",)
    for (name, f) in GPUCases.CASES
        @testset "$name" begin
            reference = f(identity)
            @testset "host" begin
                y = GPUCases.at(f, host, Float32)
                @test y isa Array{Float32}
                @test y ≈ reference rtol = 1.0e-4
            end
            @testset "Parallel executor, plain kernel arguments" begin
                b = Recording(jl, Any[])
                y = with(CR.EXECUTOR => CR.Parallel(b)) do
                    GPUCases.at(f, device, Float32)
                end
                @test y isa JLArray{Float32}
                @test Array(y) ≈ reference rtol = 1.0e-4
                name in on_arrays_backend || @test !isempty(b.args)
                @test all(a -> plain(launched(a)), b.args)
            end
        end
    end
    @testset "default executor" begin
        cases = Dict(GPUCases.CASES)
        for name in (
                "Recurrence, dense coupling",
                "Convolution, strata with gain and history",
                "Modifiers in a chain with a dense coupling",
            )
            @testset "$name" begin
                y = GPUCases.at(cases[name], device, Float32)
                @test y isa JLArray{Float32}
                @test Array(y) ≈ cases[name](identity) rtol = 1.0e-4
            end
        end
    end
    # The call's executor is not plain data, so it must not reach a kernel.
    @test !plain(launched((CR._current(),)))
end

@testitem "KernelAbstractions alone adapts wrappers and modifiers" begin
    # Adapt.jl rules load with KernelAbstractions, which loads Adapt, so a
    # kernel launch on a backend without GPUArrays (such as the CPU
    # backend) adapts the arrays the wrappers and modifiers hold.
    project = dirname(Base.active_project())
    code = """
    using ComposableRecurrences, KernelAbstractions, Adapt
    const CR = ComposableRecurrences
    gpu = Base.get_extension(CR, :ComposableRecurrencesGPUArraysExt)
    ka = Base.get_extension(CR, :ComposableRecurrencesKernelAbstractionsExt)
    m = CR.Depletion(PerStratum([60.0, 50.0]); pools = (S = PerStratum([50.0, 40.0]),))
    y = adapt(Array{Float32}, m)
    println("RESULT ", gpu === nothing, " ", ka !== nothing, " ", eltype(y.pieces[1].N.x), " ", y isa CR.Depletion)
    """
    out = read(
        `$(Base.julia_cmd()) --startup-file=no --project=$project -e $code`,
        String
    )
    @test "RESULT true true Float32 true" in split(out, '\n')
end

@testitem "JLArrays: dual numbers carry tangents through the device forward pass" setup = [GPUCases] begin
    using ForwardDiff: Dual, partials, value
    using JLArrays
    JLArrays.allowscalar(false)
    # One tangent direction on the inputs, pushed forward on the device and
    # on the CPU.
    dual(x, v) = Dual.(x, v)
    for name in (
            "Recurrence, dense coupling", "Recurrence, TimeVarying kernel",
            "Convolution, TimeVarying kernel, Primary()",
            "Depletion with a protected pool",
            "Redistribute", "Modifiers in a chain with a dense coupling",
        )
        f = Dict(GPUCases.CASES)[name]
        @testset "$name" begin
            cpu = f(x -> dual(x, ones(size(x))))
            y = f(x -> JLArray(dual(x, ones(size(x)))))
            @test y isa JLArray
            @test value.(Array(y)) ≈ value.(cpu)
            @test map(d -> partials(d, 1), Array(y)) ≈ map(
                d -> partials(d, 1), cpu
            )
        end
    end
end

# Enzyme frees the array of a view once too often on a GPU
# (https://github.com/EpiAware/ComposableRecurrences.jl/issues/1387), so the
# inputs of a run with a weight on lag 0 are not views there.
@testitem "JLArrays: a weight on lag 0 reads no view of an input" begin
    using ComposableRecurrences, JLArrays
    CR = ComposableRecurrences
    JLArrays.allowscalar(false)
    x, X = collect(1.0:6.0), [i + 0.1t for i in 1:2, t in 1:6]
    for A in (x, X)
        d = JLArray(A)
        @test CR._at_times(d, 1:6) === d
        @test CR._at_times(d, 2:4) isa JLArray{Float64, ndims(A)}
        @test Array(CR._at_times(d, 2:4)) == CR._at_times(A, 2:4)
        @test CR._at_times(A, 1:6) isa SubArray
    end
    # Runs to the end and stopped early, against the host.
    g, w, h = [0.3, 0.2], [0.1, 0.2], ones(2, 2)
    moved(A, p::PerStratum) = PerStratum(A(p.x))
    moved(A, p::TimeVarying) = TimeVarying(A(p.x))
    for day in (PerStratum(w), TimeVarying(0.05 .* x)), stop in (6, 4)
        run(A) = Recurrence(A(g); same_day = moved(A, day))(
            A(X); history = A(h), stop
        )
        @test Array(run(JLArray)) ≈ run(identity)
    end
end

@testitem "JLArrays: host parameters and ragged kernels on device inputs are errors" begin
    using ComposableRecurrences, JLArrays, SparseArrays
    using ComposableRecurrences: Depletion, Derived, Primary
    JLArrays.allowscalar(false)
    # JLArrays run kernels on the CPU, where a host array inside a kernel
    # works; on a GPU it does not, so the call refuses it.
    x, h = JLArray(ones(2, 5)), JLArray(ones(2, 2))
    g = JLArray([0.5, 0.5])
    for r in (
            Recurrence([0.5, 0.5]),
            Recurrence(g; coupling = [0.8 0.2; 0.1 0.9]),
            Recurrence(g; coupling = sparse([0.8 0.2; 0.1 0.9])),
            Recurrence(g; modifiers = (Depletion(PerStratum([50.0, 60.0])),)),
        )
        @test_throws ArgumentError r(x; history = h)
    end
    @test_throws ArgumentError Recurrence(g)(ones(2, 5); history = h)
    @test_throws ArgumentError Recurrence(g)(1.0; history = h, add = ones(2, 5))
    @test_throws ArgumentError Convolution([0.5, 0.5])(x)
    @test_throws ArgumentError Convolution(g)(x; gain = ones(2, 5))
    # Weights that are integers are refused as well.
    C = [1 0; 0 1]
    for r in (
            Recurrence([1]), Recurrence(PerStratum([1 0; 0 1])),
            Recurrence(TimeVarying(ones(Int, 2, 5))),
            Recurrence(ComposableRecurrences.Lags([2], [1])),
            Recurrence(g; coupling = C), Recurrence(g; coupling = sparse(C)),
            Recurrence(g; same_day = PerStratum([0, 0])),
            Recurrence(g; same_day = PerStratum([0.0, 0.5])),
            Recurrence(Pairwise(JLArray(1.0 .* C) => g, C => g)),
            Recurrence(g; modifiers = (Depletion(PerStratum([50, 60])),)),
        )
        @test_throws "is a host array" r(x; history = h)
    end
    @test_throws "is a host array" Convolution([1, -1])(x)
    @test_throws "is a host array" Convolution(g)(x; gain = ones(Int, 2, 5))
    # Integers that are indices are copied to the device by the call.
    lags = Recurrence(ComposableRecurrences.Lags([1, 2], g))
    @test lags(x; history = h) isa JLArray
    # The opposite mix, host inputs with a device kernel, is refused too.
    @test_throws "lives on a device" Recurrence(g)(
        ones(2, 5); history = ones(2, 2)
    )
    @test_throws "lives on a device" Convolution(g)(ones(5))
    # A call on host arrays alone passes the check, and so does a type
    # that holds itself or a field of abstract type.
    host = Recurrence([0.5, 0.5]; modifiers = (Depletion(50.0),))
    @test host(ones(2, 5); history = ones(2, 2)) isa Matrix{Float64}
    ext = Base.get_extension(
        ComposableRecurrences, :ComposableRecurrencesGPUArraysExt
    )
    mutable struct Node
        next::Node
        x::Any
        Node() = new()
    end
    @test !ext._device_type(Tuple{Node, Vector{Float64}})
    @test ext._device_type(Tuple{Node, typeof(g)})
    ks = [[0.5, 0.5], [1.0], [0.25, 0.75]]
    @test_throws ArgumentError Convolution(TimeVarying(ks, Primary()))(
        JLArray(ones(3))
    )
    @test_throws ArgumentError Recurrence(TimeVarying(ks))(
        JLArray(ones(3)); history = JLArray(ones(2))
    )
    # A coupled `Recent` with a host coupling is refused too.
    recent = ComposableRecurrences.Recent(g; coupling = [0.8 0.2; 0.1 0.9])
    feedback = ComposableRecurrences.Transform(*, Derived(exp, -0.1 * recent))
    r = Recurrence(g; modifiers = (feedback,))
    @test_throws "is a host array" r(x; history = h)
end

@testitem "JLArrays: a device sparse coupling with no conversion to CSR is an error" begin
    using ComposableRecurrences, JLArrays
    using GPUArrays: AbstractGPUSparseMatrixBSR, AbstractGPUSparseMatrixCOO
    # JLArrays has only CSC and CSR device sparse matrices, so stubs with no
    # `csr_type` stand in for the COO and BSR forms of a GPU array package.
    struct StubSparseCOO <: AbstractGPUSparseMatrixCOO{Float64, Int} end
    struct StubSparseBSR <: AbstractGPUSparseMatrixBSR{Float64, Int} end
    Base.size(::Union{StubSparseCOO, StubSparseBSR}) = (2, 2)
    g = JLArray([0.5, 0.5])
    for C in (StubSparseCOO(), StubSparseBSR())
        err = try
            Recurrence(g; coupling = C)
        catch e
            e
        end
        @test err isa ArgumentError
        @test occursin(string(nameof(typeof(C))), err.msg)
        @test occursin("CSR", err.msg)
    end
end

@testitem "JLArrays: coefficients from change points run and adapt on a device" begin
    using ComposableRecurrences, JLArrays, KernelAbstractions, Adapt
    using ComposableRecurrences: Transform, Primary, contributions,
        exponential_history, pressure, window_sums
    JLArrays.allowscalar(false)
    x0, h0 = ones(2, 6), ones(2, 2)
    x, h = JLArray(x0), JLArray(h0)
    g1_0, g2_0 = [0.5, 0.5], [0.3, 0.7]
    g1, g2 = JLArray(g1_0), JLArray(g2_0)
    for I in (ComposableRecurrences.Secondary(), Primary())
        kh = TimeVarying([1 => g1_0, 4 => g2_0], I)
        kd = TimeVarying([1 => g1, 4 => g2], I)
        @test Array(Convolution(kd)(JLArray(ones(6)))) ≈ Convolution(kh)(
            ones(6)
        )
        @test Array(Recurrence(kd)(x; history = h, start = 3)) ≈
            Recurrence(kh)(x0; history = h0, start = 3)
    end
    Ch = TimeVarying([1 => [0.9 0.1; 0.2 0.8], 3 => [1.0 0.0; 0.0 1.0]])
    Cd = adapt(JLArray, Ch)
    @test Array(Recurrence(g1; coupling = Cd)(x; history = h)) ≈
        Recurrence(g1_0; coupling = Ch)(x0; history = h0)
    mh = Transform(+, TimeVarying([1 => 0.1, 3 => 0.2]))
    md = adapt(JLArray, mh)
    @test Array(Recurrence(g1; modifiers = (md,))(x; history = h)) ≈
        Recurrence(g1_0; modifiers = (mh,))(x0; history = h0)
    r = Recurrence(TimeVarying([1 => [0.5, 0.5], 4 => [0.3, 0.7]]))
    rd = adapt(JLArray, r)
    @test rd.kernel.x.x isa JLArray
    @test rd.kernel.x.starts isa JLArray
    @test Array(rd(x; history = h)) ≈ r(x0; history = h0)

    # Device helpers: contributions, exponential_history, 1D scalar/empty
    # history
    eh = exponential_history(JLArray([10.0, 20.0]), 0.1, 3)
    @test eh isa JLArray
    @test Array(eh) ≈ exponential_history([10.0, 20.0], 0.1, 3)
    y1 = Recurrence(JLArray([0.6]))(JLArray(ones(4)); history = 2.0)
    @test Array(y1) ≈ Recurrence([0.6])(ones(4); history = 2.0)
    y1_empty = Recurrence(JLArray([0.6]))(JLArray(ones(4)); add = 1.0)
    @test Array(y1_empty) ≈ Recurrence([0.6])(ones(4); add = 1.0)
    p1 = pressure(Recurrence(JLArray([0.6, 0.4])), JLArray(ones(5)))
    @test Array(p1) ≈ pressure(Recurrence([0.6, 0.4]), ones(5))
    ws = window_sums(x, [3, 6])
    @test Array(ws) ≈ window_sums(x0, [3, 6])
    ct = contributions(
        Convolution(g1), x; gain = JLArray(fill(0.5, 2, 6)),
        indexing = Primary(), stop = 6
    )
    @test Array(ct) ≈ contributions(
        Convolution(g1_0), x0; gain = fill(0.5, 2, 6),
        indexing = Primary(), stop = 6
    )
    tbl = contributions(JLArray(ones(2, 3, 5)); stop = 6)
    @test Array(tbl) ≈ contributions(ones(2, 3, 5); stop = 6)
end

@testitem "JLArrays: wrappers and built-in modifiers adapt every array they hold" setup = [GPUCases] begin
    using Adapt: adapt
    using ComposableRecurrences
    using ComposableRecurrences: Derived
    using ComposableRecurrences: Allocate, Depletion,
        Flow, Hazard, Primary, Redistribute, Share, Transform, Truncate
    using JLArrays
    # Inside a kernel each wrapper and modifier must hold device arrays only:
    # no `JLArray`, the host-side handle, is left after adapting.
    holds_host(x::AbstractArray) = x isa JLArray
    holds_host(x::Union{Number, Function, Nothing, Symbol}) = false
    holds_host(x::Tuple) = any(holds_host, x)
    holds_host(x::T) where {T} = any(
        i -> holds_host(getfield(x, i)), 1:fieldcount(T)
    )
    v, m = JLArray([1.0, 2.0, 3.0]), JLArray(ones(3, 3))
    tv = TimeVarying(JLArray(ones(20)))
    for x in (
            PerStratum(v), Pairwise(JLArray(ones(3, 3, 2))), tv,
            TimeVarying(PerStratum(JLArray(ones(3, 20)))),
            ComposableRecurrences._oldest_first(
                Pairwise(JLArray(ones(3, 3, 2)))
            ),
            TimeVarying([JLArray([0.5, 0.5]), JLArray([1.0])]),
            Depletion(
                PerStratum(v),
                Hazard(; weights = (S = 1, V = PerStratum(v ./ 4))),
                Flow(1 => 2, tv; form = Truncate()); pools = (:S, :V)
            ),
            Transform(
                +, tv
            ), Transform(clamp, PerStratum(v), tv), Redistribute(m),
            Transform(*, 0.8 * Derived(exp, tv)),
            Depletion(
                Flow(1 => 2, PerStratum(v)),
                Flow(2 => 0, tv; form = Share()),
                Flow(1 => 0, tv; form = Truncate()); pools = (:A, :B)
            ),
            Depletion(
                PerStratum(v), Hazard(; weights = (S = 1, V = 0.3)),
                Flow(2 => 1, PerStratum(v)); pools = (:S, :V)
            ),
            Transform(*, Derived(exp, -0.1 * ComposableRecurrences.Recent(v))),
            Recurrence(Pairwise(m => v, 0.5 .* m => v[1:2])).kernel,
            transpose(Convolution(TimeVarying(m, Primary()))),
            ComposableRecurrences.Survival(tv; from = 1),
            ComposableRecurrences._KernelWeights(
                TimeVarying(v * ComposableRecurrences.Survival(tv), Primary())
            ),
        )
        @test holds_host(x)
        y = adapt(JLArrays.Adaptor(), x)
        @test typeof(y).name === typeof(x).name
        @test !holds_host(y)
    end
    # The rebuild keeps a Transform's map and the order of its bounds.
    y = adapt(JLArrays.Adaptor(), Transform(clamp, PerStratum(v), tv))
    @test y.f === clamp && y.θ[1] isa PerStratum && y.θ[2] isa TimeVarying
    # A survival keeps the first lag its hazard acts at.
    y = adapt(JLArrays.Adaptor(), ComposableRecurrences.Survival(tv; from = 2))
    @test y.from == 2
end

@testitem "JLArrays: adapting an operator moves its parameters to the device" begin
    using Adapt: adapt
    using ComposableRecurrences
    using ComposableRecurrences: Allocate, Depletion
    using JLArrays
    JLArrays.allowscalar(false)
    g, K = [0.4, 0.3, 0.2, 0.1], [0.8 0.1 0.1; 0.2 0.7 0.1; 0.1 0.2 0.7]
    R, H = fill(1.1, 3, 10), ones(3, 4)
    r = Recurrence(
        g; coupling = K,
        modifiers = (
            Depletion(PerStratum([60.0, 50.0, 40.0])), Allocate(
                [1:2, 3:3], TimeVarying(fill(9.0, 10))
            ),
        )
    )
    rd = adapt(JLArray, r)
    @test rd isa Recurrence
    @test rd.kernel isa JLArray
    @test rd.coupling isa JLArray
    @test rd.modifiers[1].pieces[1].N.x isa JLArray
    @test rd.modifiers[2].total.x isa JLArray
    @test Array(rd(JLArray(R); history = JLArray(H))) ≈ r(R; history = H)
    c = Convolution(PerStratum(repeat(g', 3)))
    cd = adapt(JLArray, c)
    @test cd.kernel.x isa JLArray
    @test Array(cd(JLArray(R))) ≈ c(R)
    # A ragged kernel moves its columns and their offsets.
    cr = Convolution(TimeVarying([g[1:mod1(t, 4)] for t in 1:10]))
    crd = adapt(JLArray, cr)
    @test crd.kernel.x.values isa JLArray
    @test crd.kernel.x.offsets isa JLArray
    @test Array(crd(JLArray(R))) ≈ cr(R)
end

@testitem "JLArrays: adapting a State moves history and modifier states between host and device" begin
    using Adapt: adapt
    using ComposableRecurrences
    using ComposableRecurrences: ComposableRecurrences as CR
    using ComposableRecurrences: Allocate, Depletion
    using JLArrays
    JLArrays.allowscalar(false)
    g, K = [0.4, 0.3, 0.2, 0.1], [0.8 0.1 0.1; 0.2 0.7 0.1; 0.1 0.2 0.7]
    R, H = fill(1.1, 3, 10), ones(3, 4)
    r = Recurrence(
        g; coupling = K,
        modifiers = (
            Depletion(PerStratum([60.0, 50.0, 40.0])),
            Allocate([1:2, 3:3], TimeVarying(fill(9.0, 10))),
        )
    )
    rd = adapt(JLArray, r)
    out_dev = rd(
        JLArray(R); history = JLArray(H), stop = 5, record = CR.Resume()
    )
    st_host = adapt(Array, out_dev.state)
    @test st_host isa CR.State
    @test st_host.history isa Matrix{Float64}
    @test st_host.states isa Tuple{Vector{Float64}, Vector{Float64}}
    @test st_host.t == 6
    @test st_host.widths == (1, 1)
    @test !st_host.owned
    out_cpu = r(R; history = H, stop = 5, record = CR.Resume())
    @test out_cpu.state.owned
    @test r(R; state = st_host) ≈ r(R; state = out_cpu.state)
    st_dev = adapt(JLArray, out_cpu.state)
    @test st_dev isa CR.State
    @test st_dev.history isa AbstractMatrix{Float64}
    @test !(st_dev.history isa Array)
    @test all(s -> s isa JLArray, st_dev.states)
    @test !st_dev.owned
    @test Array(rd(JLArray(R); state = st_dev)) ≈ r(R; state = out_cpu.state)
end

@testitem "JLArrays: a buffer deeper than the kernel runs and resumes on the device" begin
    using ComposableRecurrences
    using ComposableRecurrences: ComposableRecurrences as CR
    using JLArrays
    JLArrays.allowscalar(false)
    # Passes the value through and asks for a buffer `w` steps deep.
    struct DeepPass
        w::Int
    end
    CR.step(::DeepPass, θ, v, s) = (v, s)
    CR.init(::DeepPass, θ, history) = 0
    CR.depth(m::DeepPass) = m.w
    S, L, T, D = 3, 3, 9, 7
    g, K = [0.5, 0.3, 0.2], [0.8 0.1 0.1; 0.2 0.7 0.1; 0.1 0.2 0.7]
    h = [1.0 + 0.1 * (k + i) for k in 1:S, i in 1:(D + 2)]
    R = [0.9 + 0.05 * k + 0.01 * t for k in 1:S, t in 1:T]
    for C in (nothing, K)
        r = C === nothing ? Recurrence(g; modifiers = (DeepPass(D),)) :
            Recurrence(g; coupling = C, modifiers = (DeepPass(D),))
        rd = C === nothing ? Recurrence(
                JLArray(g); modifiers = (DeepPass(D),)
            ) :
            Recurrence(
                JLArray(g); coupling = JLArray(C), modifiers = (DeepPass(D),)
            )
        y = rd(JLArray(R); history = JLArray(h))
        @test y isa JLArray
        @test Array(y) ≈ r(R; history = h)
        y1, st = rd(
            JLArray(R); history = JLArray(h), stop = 4, record = CR.Resume()
        )
        @test st.history isa JLArray
        @test size(st.history) == (S, D)
        @test hcat(Array(y1), Array(rd(JLArray(R); state = st))) ≈ r(
            R; history = h
        )
    end
end

@testitem "Adapting a flow does not read its demand on the host" begin
    # A kernel launch adapts a Flow to device arrays, which the host cannot
    # read entry by entry, so rebuilding it must not check its demand again.
    using ComposableRecurrences, Adapt, KernelAbstractions
    using ComposableRecurrences: Depletion, Flow, Share, Truncate
    struct NoHostRead{T, N, A <: AbstractArray{T, N}} <: AbstractArray{T, N}
        x::A
    end
    Base.size(a::NoHostRead) = size(a.x)
    Base.getindex(::NoHostRead, i::Int...) = error("read on the host")
    struct ToNoHostRead end
    Adapt.adapt_storage(::ToNoHostRead, x::Array) = NoHostRead(x)
    f = Flow(2 => 3, TimeVarying(fill(0.1, 5)); form = Share())
    g = adapt(ToNoHostRead(), f)
    @test g.demand.x isa NoHostRead
    @test (g.from, g.to, g.form) == (f.from, f.to, f.form)
    m = Depletion(
        Flow(1 => 2, PerStratum([0.3])), f, Flow(
            3 => 0, 0.2; form = Truncate()
        );
        pools = (:A, :B, :C)
    )
    @test adapt(ToNoHostRead(), m) isa Depletion
end

@testitem "Rebuilding a flow from its fields keeps its structural checks" begin
    # `setproperties` rebuilds through `constructorof`, as a kernel launch
    # does, so it skips only the host reads of the demand's entries.
    using ComposableRecurrences, ConstructionBase
    using ComposableRecurrences: Flow, Hazard, Share
    f = Flow(1 => 2, 0.5; form = Share())
    @test setproperties(f, (; demand = 0.25)).demand == 0.25
    @test_throws ArgumentError setproperties(f, (; demand = 1.5))
    @test_throws ArgumentError setproperties(f, (; demand = -0.2))
    @test_throws ArgumentError setproperties(f, (; demand = "x"))
    @test_throws ArgumentError setproperties(f, (; from = 2))
    @test_throws ArgumentError setproperties(f, (; from = -1))
    @test_throws ArgumentError setproperties(f, (; from = 0))
    @test_throws ArgumentError setproperties(
        f, (; form = Hazard(; weights = (S = 1, V = 0.3)))
    )
    @test_throws MethodError Flow{Float64, Share, Int}(1, 2, 1.5, Share())
end

# A device convolution with a gathering kernel runs one output per kernel
# index, so a launch covers every output rather than one index per stratum.
# A backend that records each launch's size and runs it on JLArrays checks
# the launch without a GPU.
@testitem "JLArrays: a device convolution launches one index per output" begin
    using Adapt: adapt
    using ComposableRecurrences: ComposableRecurrences as CR,
        PerStratum,
        TimeVarying
    using Base.ScopedValues: with
    using JLArrays, KernelAbstractions
    JLArrays.allowscalar(false)
    KAExt = Base.get_extension(CR, :ComposableRecurrencesKernelAbstractionsExt)
    struct RecordingBackend end
    launches = Int[]
    jl = KernelAbstractions.get_backend(JLArray(ones(1)))
    function KAExt._launch!(::RecordingBackend, body, args, n)
        push!(launches, n)
        return KAExt._launch!(jl, body, args, n)
    end
    S, T, L = 3, 20, 4
    g = [0.4, 0.3, 0.2, 0.1]
    x = [1.0 + 0.1 * k + 0.01 * t for k in 1:S, t in 1:T]
    kernels = (
        "fixed" => g,
        "PerStratum" => PerStratum(repeat(g', S) .* (1:S) ./ S),
        "TimeVarying" => TimeVarying(repeat(g, 1, T) .* (1 .+ 0.01 .* (1:T)')),
    )
    for (name, k) in kernels
        @testset "$name" begin
            empty!(launches)
            y = with(CR.EXECUTOR => CR.Parallel(RecordingBackend())) do
                CR.Convolution(adapt(JLArray, k))(JLArray(x))
            end
            @test S * T in launches
            @test Array(y) ≈ CR.Convolution(k)(x)
        end
    end
end

@testitem "JLArrays: views and reshapes of device arrays run on the device" tags = [:threads] begin
    using ComposableRecurrences
    using ComposableRecurrences: Primary, Survival
    using JLArrays, KernelAbstractions
    const CR = ComposableRecurrences
    JLArrays.allowscalar(false)
    x = JLArray(collect(1.0:6.0))
    backend = CR.Parallel(KernelAbstractions.get_backend(x))
    for a in (view(x, 2:5), Base.ReshapedArray(x, (2, 3), ()))
        @test CR._on_gpu(a)
        @test CR._resolve(CR.Serial(), a) == backend
        @test CR._resolve(CR.Threaded(), a) == backend
    end
    # On the host they stay host arrays, decided from the type.
    h = collect(1.0:6.0)
    for a in (view(h, 2:5), reshape(view(h, :), 2, 3), reshape(h, 2, 3))
        @test !(@inferred CR._on_gpu(a))
        @test (@inferred CR._resolve(CR.Serial(), a)) === CR.Serial()
    end
    # A kernel built from views into one parameter vector, with its input a
    # reshaped view of the same vector, runs on the device.
    T, L = 20, 4
    g0 = [0.4, 0.3, 0.2, 0.1]
    hz = 0.1 .+ 0.05 .* sin.(1:T)
    θ = vcat(g0, hz, 1 .+ 0.1 .* sin.(1:(3T)))
    function run(θ)
        g, η = view(θ, 1:L), view(θ, (L + 1):(L + T))
        k = TimeVarying(g * (1 - Survival(TimeVarying(η); from = 1)), Primary())
        X = reshape(view(θ, (L + T + 1):length(θ)), 3, T)
        return Convolution(k)(X)
    end
    y = run(JLArray(θ))
    @test y isa JLArray
    @test Array(y) ≈ run(θ)
end

@testitem "JLArrays: PerStratum growth and growth_gain stay on the device" begin
    using ComposableRecurrences: ComposableRecurrences as CR,
        PerStratum,
        Recurrence
    using JLArrays
    JLArrays.allowscalar(false)
    G = [0.2 0.5 0.3; 0.6 0.3 0.1; 0.1 0.1 0.8]
    R = [1.5, 0.8, 2.2]
    per_cpu = Recurrence(PerStratum(G))
    per_gpu = Recurrence(PerStratum(JLArray(G)))
    out_gpu = CR.growth(per_gpu, PerStratum(JLArray(R)))
    @test out_gpu.rate isa JLVector
    @test Array(out_gpu.rate) ≈ CR.growth(per_cpu, PerStratum(R)).rate
    g_vec = CR.growth_gain(per_gpu, out_gpu.rate)
    @test g_vec isa JLVector
    @test Array(g_vec) ≈ R
    g_sca = CR.growth_gain(per_gpu, 0.1)
    @test g_sca isa JLVector
    @test Array(g_sca) ≈ CR.growth_gain(per_cpu, 0.1)
end
