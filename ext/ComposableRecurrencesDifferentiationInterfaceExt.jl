# `gradient_routes`: the gradient time of a recurrence by each route its
# pure steps can take, through DifferentiationInterface.
module ComposableRecurrencesDifferentiationInterfaceExt

using ADTypes: AbstractADType
using ComposableRecurrences: ComposableRecurrences as CR, Init, NoAdjoint,
    PieceInterface, Recurrence, Run, Step
import DifferentiationInterface as DI
using Interfaces: Interfaces
using LinearAlgebra: dot, norm

# A pure step with its `step_pullback` hidden: the wrapper has none, so the
# rule takes the local derivative, and it reads and adds the wrapped
# modifier's parameters.
struct _Hidden{M}
    m::M
end
@inline CR.step(w::_Hidden, θ, v, s) = @inline CR.step(w.m, θ, v, s)
@inline CR.init(w::_Hidden, θ, h) = @inline CR.init(w.m, θ, h)
CR._starts_state(w::_Hidden) = CR._starts_state(w.m)
CR.isstateless(w::_Hidden) = CR.isstateless(w.m)
CR.blocks(w::_Hidden) = CR.blocks(w.m)
CR._step_rule(w::_Hidden) = CR._step_rule(w.m)
Base.@propagate_inbounds CR._theta(w::_Hidden, k, t) = CR._theta(w.m, k, t)
Base.@propagate_inbounds function CR._add_theta!(
        m̄, w::_Hidden, θ̄::NamedTuple, k, t
    )
    return CR._add_theta!(CR.cotangent(m̄, :m), w.m, θ̄, k, t)
end

_written(m) = CR._canonical(m) && CR._has_step_pullback(m)
_hide(m) = _written(m) ? _Hidden(m) : m
_hide(r::Recurrence) = Recurrence(r.kernel, r.coupling, map(_hide, r.modifiers))

# The routes of `r`, by name: with its `step_pullback` methods where it has
# any, and with every step's local derivative.
function _routes(r::Recurrence)
    any(_written, r.modifiers) || return (; var"local derivative" = r)
    return (; step_pullback = r, var"local derivative" = _hide(r))
end

# Fixed weights of the output's shape: the cotangent of the timed loss.
_weights(y) = cos.(0.37 .* reshape(1:length(y), size(y)))

# == Timing ==

# The fastest of the calls of `f` that fit in `seconds`, at least three, as
# its time in nanoseconds with the allocations and bytes of that call. The
# counts are of what the call allocates, whether or not a collection ran.
function _fastest(f::F, seconds) where {F}
    f()
    best = @timed f()
    deadline = time() + seconds
    n = 1
    while n < 3 || time() < deadline
        s = @timed f()
        s.time < best.time && (best = s)
        n += 1
    end
    return (;
        time_ns = 1.0e9 * best.time,
        allocs = Base.gc_alloc_count(best.gcstats), bytes = best.bytes,
    )
end

_row(route, array, via, t) = (; route, array, via, t...)

# == The rule's own passes ==

# The forward and reverse pass of the rule on `op`, as an AD backend calls
# them: the cotangents of the parameters, the input and the history of the
# loss `dot(w, y)`.
function _rule_passes(op, args, w)
    y, cache = CR._run_forward(op, args...)
    piece = CR._zero_mirror(op)
    rest = map(a -> nothing, Base.tail(args))
    grads = (; piece, y = copy(w), args = (zero(first(args)), rest...))
    CR._run_pullback!(grads, op, cache)
    return y, grads
end

function _rule_args(op, x, history)
    return (CR._run_args(op, x, history, nothing, nothing, 1)..., nothing)
end

# == The checks ==

# The `step` component of `PieceInterface` on each step with a
# `step_pullback`, at one point: the outputs of the first time as the
# values, and the starting state. The values a step sees in the run are
# covered by the comparison of the routes' gradients.
function _check_steps(r, y, history)
    S = ndims(y) == 1 ? 1 : size(y, 1)
    v = collect(vec(selectdim(reshape(y, S, :), 2, 1)))
    H = reshape(history, S, :)
    for m in r.modifiers
        _written(m) || continue
        s = zeros(eltype(v), CR.nstate(m, S))
        CR.forward!(m, Init(), s, H)
        args = (v, s, 1)
        obj = Interfaces.Arguments(; piece = m, role = Step(), args)
        ok = Interfaces.test(
            PieceInterface{(:step,)}, typeof(m), (obj,); show = false
        )
        ok || throw(
            ArgumentError(
                "the step_pullback of $(nameof(typeof(m))) fails the " *
                    "`step` component of PieceInterface: no times are reported"
            )
        )
    end
    return nothing
end

# The float leaves of a gradient or a mirror, flat and on the host.
_leaves(x::AbstractArray{<:Real}) = vec(Array(x))
_leaves(x::Real) = [float(x)]
_leaves(x::Base.RefValue) = _leaves(x[])
function _leaves(x::Union{Tuple, NamedTuple})
    return reduce(vcat, map(_leaves, values(x)); init = Float64[])
end
function _leaves(x)
    n = fieldcount(typeof(x))
    return n == 0 ? Float64[] : _leaves(ntuple(i -> getfield(x, i), n))
end

# The gradients agree relative to the largest entry of the reference: an
# absolute tolerance would pass a wrong cotangent that is small.
function _agree(name, a, b, rtol)
    atol = rtol * norm(b, Inf)
    length(a) == length(b) && isapprox(a, b; rtol, atol, norm = _inf) ||
        throw(
        ArgumentError(
            "the gradient by $name differs from the local derivative's " *
                "by $(_gap(a, b)) at rtol = $rtol: no times are reported"
        )
    )
    return nothing
end
_inf(x) = norm(x, Inf)
_gap(a, b) = length(a) == length(b) ? _inf(a .- b) : "its length"

# The backend's own rule tester, where it has a method.
function _test_adjoint(backend, r, x, history)
    sig = Tuple{typeof(backend), Any, Run, Vararg}
    hasmethod(CR.test_adjoint, sig) || return nothing
    CR.test_adjoint(backend, r, Run(), _rule_args(r, x, history)...)
    return nothing
end

# == The rows ==

# Each route and plain AD through `backend`, on host arrays, after checking
# that their gradients agree.
function _backend_rows(backend, routes, r, x, history, w, seconds, rtol)
    loss = z -> dot(w, z.r(z.x; history = z.h))
    ops = (; routes..., var"plain AD" = NoAdjoint(r))
    inputs = map(op -> (; r = op, x, h = history), ops)
    preps = map(z -> DI.prepare_gradient(loss, backend, z), inputs)
    grads = map(inputs, preps) do z, prep
        _leaves(DI.gradient(loss, prep, backend, z))
    end
    reference = grads[Symbol("local derivative")]
    foreach(n -> _agree(n, grads[n], reference, rtol), keys(ops))
    via = string(nameof(typeof(backend)))
    return map(collect(keys(ops))) do n
        z, prep = inputs[n], preps[n]
        t = _fastest(() -> DI.gradient(loss, prep, backend, z), seconds)
        _row(string(n), "Array", via, t)
    end
end

# The rule's own passes of each route on the arrays `move` makes, after
# checking their cotangents against the host's.
function _rule_rows(array, move, routes, x, history, w, seconds, rtol)
    return map(collect(keys(routes))) do n
        op = routes[n]
        host = _rule_passes(op, _rule_args(op, x, history), w)[2]
        dop, dw = move(op), move(w)
        args = _rule_args(dop, move(x), move(history))
        device = _rule_passes(dop, args, dw)[2]
        both(g) = [_leaves(g.piece); _leaves(first(g.args))]
        _agree("$n on $array", both(device), both(host), rtol)
        t = _fastest(() -> _rule_passes(dop, args, dw), seconds)
        _row(string(n), string(array), "rule passes", t)
    end
end

function CR.gradient_routes(
        backend::AbstractADType, r::Recurrence, x; history,
        devices = (;), seconds = 0.2, rtol = 1.0e-8, io = stdout
    )
    y = r(x; history)
    w = _weights(y)
    routes = _routes(r)
    _check_steps(r, y, history)
    _test_adjoint(backend, r, x, history)
    haskey(devices, :Array) && throw(
        ArgumentError("`devices` cannot name `Array`, which is the host")
    )
    rows = _backend_rows(backend, routes, r, x, history, w, seconds, rtol)
    for (array, move) in pairs((; Array = identity, devices...))
        append!(
            rows,
            _rule_rows(array, move, routes, x, history, w, seconds, rtol)
        )
    end
    io === nothing || _print(io, rows)
    return rows
end

function _print(io, rows)
    line(r) = println(
        io, rpad(r[1], 18), rpad(r[2], 16), rpad(r[3], 14), lpad(r[4], 11),
        lpad(r[5], 8), lpad(r[6], 10)
    )
    line(("route", "array", "via", "time (µs)", "allocs", "bytes"))
    for r in rows
        µs = round(r.time_ns / 1.0e3; digits = 1)
        line((r.route, r.array, r.via, µs, r.allocs, r.bytes))
    end
    return nothing
end

end
