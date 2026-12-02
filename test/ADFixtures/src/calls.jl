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

"""
    plain(x)

`x` with each view copied to an array of its own.
The scenarios cut their slots as views of one parameter vector; finite
differences read a view's parent, and a device array is built from an array.
"""
plain(x::Union{SubArray, Base.ReshapedArray}) = collect(x)
plain(x::Diagonal) = Diagonal(plain(x.diag))
plain(x::AbstractArray) = x
plain(x::Union{Tuple, NamedTuple}) = map(plain, x)
# The walk does not specialise on `x`: inferring it for each nested type of
# a deep operator, such as a depletion's tuple of flows, took minutes on
# Julia 1.13.
function plain(@nospecialize x)
    T = typeof(x)
    isstructtype(T) && fieldcount(T) > 0 || return x
    fields = Any[plain(getfield(x, i)) for i in 1:fieldcount(T)]
    return CR.constructorof(T)(fields...)
end

# The scenarios whose loss never reaches a recording route: they wrap the
# operator in a function that takes only an operator or its `NoAdjoint`
# (`reverse`), or run no routed call (the growth rate, and a
# scan seeded by a number).
const UNREACHED = Set(
    [
        "Recurrence one-lag scan with a number as its history",
        "Recurrence reversed in time, with a coupling over time and depletion",
        "Recurrence reversed in time, then a transposed convolution",
        "Growth rate from a reproduction number",
        "Growth rate and profile of strata that mix",
    ]
)

"""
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
function calls(; names = nothing, slice::Union{Nothing, Tuple{Int, Int}} = nothing)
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
        ::Type{<:Union{Number, Array, Nothing, Symbol, Tuple, NamedTuple, Function}},
        out
    )
    return out
end
function _piece_names(::Type{T}, out) where {T}
    return push!(out, lstrip(string(nameof(T)), '_'))
end

"""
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
