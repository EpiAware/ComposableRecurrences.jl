# The scenarios read as calls: the operator each scenario builds and the
# positional arguments of its run, at the scenario's starting parameters.
# A check written once on `(op, args)`, such as the rule's reverse pass
# against a reference or a run on device arrays against the host, then runs
# across the registry, on the models every AD backend differentiates.

# A route that records the operator it reaches and the positional arguments
# of its run, then runs it as the operator itself would.
struct Capture{O}
    op::O
    seen::Vector{Any}
end
# The benchmark history loads these fixtures with releases that route calls
# differently, where the scenarios are not read as calls.
const RECORDS_CALLS = all(
    name -> isdefined(CR, name),
    (
        :_invoke, :_contributions, :_pressure, :_reroute, :adjoint_call,
        :constructorof,
    )
)
@static if RECORDS_CALLS
    (c::Capture)(args...; kwargs...) = CR._invoke(c.op, c, args...; kwargs...)
    function CR.contributions(c::Capture, args...; kwargs...)
        return CR._contributions(c.op, c, args...; kwargs...)
    end
    function CR.pressure(c::Capture{<:Recurrence}, y; kwargs...)
        return CR._pressure(c.op, c, y; kwargs...)
    end
    CR._reroute(c::Capture, op) = Capture(op, c.seen)
    function CR.adjoint_call(c::Capture, args...)
        push!(c.seen, (c.op, args))
        return CR.adjoint_call(c.op, args...)
    end
end

@doc raw"""
    plain(x)

`x` with each view copied to an array of its own.
The scenarios cut their slots as views of one parameter vector; finite
differences read a view's parent, and a device array is built from an array.
"""
plain(x::Union{SubArray, Base.ReshapedArray}) = collect(x)
plain(x::Diagonal) = Diagonal(plain(x.diag))
plain(x::AbstractArray) = x
plain(x::Union{Tuple, NamedTuple}) = map(plain, x)
# The walk does not specialise on `x`: a deep operator, such as a
# depletion's tuple of flows, has a nested type for each field.
function plain(@nospecialize x)
    T = typeof(x)
    isstructtype(T) && fieldcount(T) > 0 || return x
    fields = Any[plain(getfield(x, i)) for i in 1:fieldcount(T)]
    return CR.constructorof(T)(fields...)
end

# The scenarios whose loss never reaches a recording route: they wrap the
# operator in a function that takes only an operator or its `NoAdjoint`
# (`reverse`), call a method that takes no operator (a table's
# contributions), or run no routed call (the growth rate, second moment, and
# a scan seeded by a number).
const UNREACHED = Set(
    [
        "Recurrence one-lag scan with a number as its history",
        "Recurrence reversed in time, with a coupling over time and depletion",
        "Recurrence reversed in time, then a transposed convolution",
        "Convolution lag contributions of a table cut at a report day",
        "Convolution transpose of a constant series",
        "Incidence variance from an offspring variance",
        "Growth rate from a reproduction number",
        "Growth rate from a kernel built an entry at a time",
        "Growth rate of one stratum",
        "Growth rate of strata with a factor each",
        "Growth rate of strata with a kernel each and one gain",
        "Growth rate and profile of strata that mix",
        "Growth rate at a very small reproduction number",
        "Growth rate of strata that mix at a very small reproduction number",
        "Growth rate of strata that mix with a kernel each at a very small " *
            "reproduction number",
        "Growth rate of strata that mix with a kernel over time at a very " *
            "small reproduction number",
        "Growth rate of each stratum at a very small reproduction number",
        "Growth rate of each stratum with a kernel over time at a very " *
            "small reproduction number",
        GROWTH_FORMS...,
    ]
)

@doc raw"""
    calls(; names = nothing, slice = nothing)

The registry's scenarios as calls: a vector of `(; name, op, args, single)`,
one for each routed call a scenario's loss makes at its starting parameters.
`op` is the operator the call reaches and `args` the positional arguments of
its run, with views copied to arrays (see `plain`); `single` says whether
the scenario's values are single precision.
A scenario that makes several calls has one entry for each, named with its
position from the second on.
The scenarios in `UNREACHED` have no entry.
`names` keeps the scenarios named, and `slice` one slice of the scenarios
(see `take_slice`).
"""
function calls(
        ; names = nothing, slice::Union{Nothing, Tuple{Int, Int}} = nothing
    )
    entries = filter(_SCENARIOS) do entry
        supports(_requires(entry[1])...) && !(entry[1] in UNREACHED) &&
            (names === nothing || entry[1] in names)
    end
    out = @NamedTuple{name::String, op::Any, args::Any, single::Bool}[]
    for entry in take_slice(entries, slice)
        name, f, θ0 = entry
        seen = Any[]
        f(op -> Capture(op, seen), θ0())
        isempty(seen) &&
            error("scenario $(repr(name)) reached no recording route")
        for (j, (op, args)) in enumerate(seen)
            label = j == 1 ? name : "$name (call $j)"
            push!(
                out, (;
                    name = label, op = plain(op), args = plain(args),
                    single = single_precision(entry),
                )
            )
        end
    end
    return out
end

# The types whose names say nothing of the model: plain arrays, numbers,
# containers and functions. A structured array, such as a sparse matrix,
# names a coupling.
function _piece_names(
        ::Type{
            <:Union{
                Number, Array, Nothing, Symbol, Tuple, NamedTuple, Function,
            },
        },
        out
    )
    return out
end
function _piece_names(::Type{T}, out) where {T}
    return push!(out, lstrip(string(nameof(T)), '_'))
end

@doc raw"""
    pieces(op)

The names of the package and user types `op` is built from (its operator,
kernel wrappers, coupling, modifiers and their forms), sorted, so a check
that runs across the registry can say which kind of piece a call exercises.
"""
function pieces(op)
    out = Set{String}()
    _walk_pieces!(out, op)
    return sort!(collect(out))
end
pieces(c::NamedTuple{(:name, :op, :args, :single)}) = pieces((c.op, c.args))

# The scenarios whose calls, between them, hold every kind of piece any
# call of the registry holds (see `uncovered_pieces`): the set a check runs
# across where the whole registry would take too long, such as in the
# default test suite, which compiles each call afresh.
const COVER = [
    "Recurrence gain per stratum and add read per group (Gather)",
    "Recurrence scalar modifier field, mixed eltypes",
    "Recurrence array-field and scalar-field modifiers",
    "Recurrence discharges split between two pools (Split flow)",
    "Recurrence gain and add as parameters over a transpose",
    "Recurrence grouped totals with imports and a spill (Allocate)",
    "Recurrence Redistribute of a movement read from recent outputs",
    "Recurrence per-stratum kernel, Diagonal coupling",
    "Recurrence per-stratum kernel on a few lags with a coupling (Lags)",
    "Recurrence time-varying pairwise kernel on a few lags (Lags)",
    "Recurrence pairwise kernel",
    "Recurrence kernel with strata that move (Moving)",
    "Recurrence returning its state",
    "Convolution ragged kernel of views into the parameters",
    "Convolution lag contributions",
    "Convolution lag contributions by input time",
    "Convolution transpose of normalised increments of a table",
    "Convolution on a few lags (Lags)",
    "Recurrence with a weight on lag 0 and a pool",
    "Recurrence with a weight on lag 0, a coupling and a pool",
    "Recurrence delays of each route with their lag 0",
    "Recurrence delays of routes with a user's coupling and their lag 0",
    "Recurrence noise on a solved value between two pools",
    "Recurrence capacity, beds with overflow",
    "Recurrence capacity, weekly budget with a queue",
    "Recurrence trace of pointwise modifiers",
    "Recurrence default traces of user modifiers",
    "Recurrence user traces on groups and over the whole step",
    "Recurrence effective reproduction number from its pressure",
    "Recurrence routes in a buffer deeper than the kernels",
    "Convolution kernel from a held hazard given by change points",
    "Kernel weights of a survival against a delay and calendar hazard",
    "Window sums of each series, either way round",
    "Recurrence pointwise modifier with an Init without a pullback",
    "Recurrence blockwise modifier without a pullback",
    "Recurrence modifier with a vector field read by time",
    "Recurrence user coupling holding a matrix",
    "Recurrence whole-step modifier holding a vector",
    "Recurrence whole-step modifier reading a vector by time",
    "Recurrence checked at the call",
    "Recurrence whole-step modifier branching at a tie (occupancy)",
    "Recurrence whole-step modifier declared linear",
    "Recurrence modifier with Bool and Int fields beside floats",
    "Recurrence user copy of the hazard depletion",
]

@doc raw"""
    uncovered_pieces()

The kinds of piece (see `pieces`) that some call of the registry holds and
no call of the scenarios in `COVER` does; empty while `COVER` covers the
registry.
A scenario added with a new kind of piece shows here until it, or another
scenario with that piece, joins `COVER`.
"""
function uncovered_pieces()
    of(cs) = reduce(union!, map(pieces, cs); init = Set{String}())
    return sort!(collect(setdiff(of(calls()), of(calls(; names = COVER)))))
end
function _walk_pieces!(out, @nospecialize x)
    T = typeof(x)
    _piece_names(T, out)
    x isa Union{Number, Symbol, Nothing, AbstractString, Function} && return out
    if x isa AbstractArray
        isconcretetype(eltype(x)) && eltype(x) <: Number && return out
        x isa Array && return (foreach(v -> _walk_pieces!(out, v), x); out)
    end
    for i in 1:fieldcount(T)
        isdefined(x, i) && _walk_pieces!(out, getfield(x, i))
    end
    return out
end
