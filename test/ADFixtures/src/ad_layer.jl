# The registry's AD layer: the scenarios as DifferentiationInterface
# gradient problems with their ForwardDiff references, and the backends
# that take them. Included by `ADFixtures` after `registry.jl`, with the AD
# packages loaded.

# ForwardDiff reference gradient, cached by scenario name so a `NoAdjoint`
# twin reuses its scenario's.
const _REFERENCES = Dict{String, Any}()
function _reference(f, θ, name)
    ref = get!(_REFERENCES, chopprefix(name, "NoAdjoint ")) do
        DifferentiationInterface.gradient(f, AutoForwardDiff(), θ)
    end
    return copy(ref)
end

@doc raw"""
    scenarios(;
        with_reference = false, category = :marginal, precision = :all,
        backend = nothing, slice = nothing, dynamic = false
    )

The AD gradient scenarios. Each is a `DIT.Scenario{:gradient, :out}` whose
`res1` carries a ForwardDiff reference when `with_reference = true`.
The category `:marginal` holds every scenario and its `NoAdjoint` twin,
which the benchmarks time and the reverse-mode backends with a rule test.
The category `:rules` holds every scenario without its twin, for the
backends where the twin takes the same path as its scenario.
`precision = :single` keeps the scenarios with single-precision parameters
and `:double` the others, so each set is checked at its own tolerance (see
`gradient_rtol`).
With `backend` set to a backend's name, a scenario that takes plain AD on
that backend by design (see `backend_plain_scenarios`) keeps no twin there,
since the twin would take the same plain path as its scenario.
Scenarios the loaded ComposableRecurrences cannot run are left out (see
`unsupported_scenarios`).
`slice` keeps one slice of the selection (see `take_slice`).
Each scenario's function is called with its type known, which is what a
benchmark times.
`dynamic = true` reaches it through one dynamic call instead, for the tests
(see `Dynamic`).
"""
function scenarios(;
        with_reference::Bool = false, category::Symbol = :marginal,
        precision::Symbol = :all, backend::Union{Nothing, String} = nothing,
        slice::Union{Nothing, Tuple{Int, Int}} = nothing,
        dynamic::Bool = false
    )
    category in _CATEGORIES || throw(
        ArgumentError(
            "unknown category $(repr(category)); choose one of " *
                "$(join(_CATEGORIES, ", "))"
        )
    )
    precision in _PRECISIONS || throw(
        ArgumentError(
            "unknown precision $(repr(precision)); choose one of " *
                "$(join(_PRECISIONS, ", "))"
        )
    )
    plain = isnothing(backend) ? Set{String}() :
        get(backend_plain_scenarios(), backend, Set{String}())
    twins = filter(_TWINS) do (name, _, _, single)
        base = chopprefix(name, "NoAdjoint ")
        twin = base != name
        (category === :marginal || !twin) && !(twin && base in plain) &&
            (precision === :all || single == (precision === :single))
    end
    return map(take_slice(twins, slice)) do (name, direct, θ0, _)
        f = dynamic ? Dynamic(direct) : direct
        θ = θ0()
        # With no rule a compiled tape keeps the branches it was recorded on,
        # so a twin is recorded at its own point, not at zeros.
        x = startswith(name, "NoAdjoint ") ? copy(θ) : zero(θ)
        DIT.Scenario{:gradient, :out}(
            f, θ; name, prep_args = (; x, contexts = ()),
            res1 = with_reference ? _reference(f, θ, name) : nothing
        )
    end
end

@doc raw"""
    replay_points()

The points a compiled ReverseDiff tape is replayed at, for the scenarios whose
default points do not suit them, by scenario name.
"""
function replay_points()
    at(name) = only(θ0() for (n, _, θ0, _) in _TWINS if n == name)
    shifted(name, shifts) = (x = at(name); [x .+ d for d in shifts])
    # One entry of `x` moved by `d`.
    moved(name, is, ds) = [
        (x = at(name); x[i] += d; x) for i in is for d in ds
    ]
    noise = "Recurrence noise on a solved value between two pools"
    single = "Recurrence protected pool in Float32"
    tie = "Recurrence whole-step modifier branching at a tie "
    points = Dict(
        # The noise grows with a square root, which has no derivative at the
        # zero infections of an empty pool.
        noise => () -> shifted(noise, (0.4, -0.4, 1.2, -1.2)),
        # The default points in the precision of the tape, which the default
        # shifts would widen.
        single => () -> [
            shifted(single, (0.4f0, -0.4f0, 1.2f0, -1.2f0, 2.5f0, -2.5f0));
            [at(single) .* m for m in (0.1f0, 0.3f0, 3, 10)];
            moved(single, 1:6, (1.5f0, -1.5f0, 0.3f0, -0.3f0))
        ],
        # A whole-step modifier with no `pullback!` is taped number by number,
        # so a tape holds only for the branches it was recorded on, and these
        # points stay on them.
        tie * "(occupancy)" =>
            () -> moved(tie * "(occupancy)", 1:4, (0.3, -0.3)),
        tie * "over five steps (occupancy)" => () -> moved(
            tie * "over five steps (occupancy)", 1:4, (0.3, -0.3)
        ),
    )
    held = Set(first(t) for t in _TWINS)
    return Dict(n => f() for (n, f) in points if n in held)
end

@doc raw"""
    backends()

The AD backends to test, as `(; name, backend)` named tuples.

The Enzyme backends mark the function `Const`.
The matrix-case losses are closures over constant data (weights,
populations, kernels), which Enzyme cannot always prove read-only.
Without the annotation, Enzyme reverse on Julia 1.13 throws an
`EnzymeMutabilityException` on them.

`Reactant` (Enzyme reverse mode compiled by Reactant) is listed only when
Reactant is loaded, as it is in `test/reactant/`.
DifferentiationInterface has no Reactant extension, so `test/reactant/`
compiles each scenario itself rather than through its `backend`; the AD
jobs and the benchmark suite do not load Reactant and so never see it.
"""
function backends()
    list = [
        (name = "ForwardDiff", backend = AutoForwardDiff()),
        (
            name = "ReverseDiff (tape)",
            backend = AutoReverseDiff(compile = false),
        ),
        (
            name = "ReverseDiff (compiled)",
            backend = AutoReverseDiff(compile = true),
        ),
        (name = "Enzyme forward", backend = _enzyme(Enzyme.Forward)),
        (name = "Enzyme reverse", backend = _enzyme(Enzyme.Reverse)),
        (name = "Mooncake reverse", backend = AutoMooncake(config = nothing)),
        (name = "Mooncake forward", backend = AutoMooncakeForward()),
    ]
    if reactant_loaded()
        push!(
            list, (
                name = "Reactant",
                backend = AutoReactant(;
                    mode = AutoEnzyme(; mode = Enzyme.Reverse)
                ),
            )
        )
    end
    return list
end

"Whether Reactant, and with it the package's Reactant extension, is loaded."
function reactant_loaded()
    ext = :ComposableRecurrencesReactantExt
    return Base.get_extension(ComposableRecurrences, ext) !== nothing
end

@doc raw"""
    backend_names()

The names of every backend `backends` can list, Reactant included whether
or not it is loaded, as a `Set{String}`: the keys the per-backend scenario
lists may use.
"""
function backend_names()
    return union(
        Set(b.name for b in backends()),
        Set(["Reactant", "Reactant forward", "Reactant reverse"])
    )
end

_enzyme(mode) = AutoEnzyme(; mode, function_annotation = Enzyme.Const)

@doc raw"""
    benchmarked_backends()

The backends `benchmark/benchmarks.jl` times: every backend but ReverseDiff,
which the AD tests run and the benchmark suite does not.
"""
function benchmarked_backends()
    return filter(e -> !startswith(e.name, "ReverseDiff"), backends())
end
