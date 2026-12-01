# `gradient_routes`: the gradient time of a recurrence by each route its
# pure steps can take, through DifferentiationInterface.
module ComposableRecurrencesDifferentiationInterfaceExt

using ADTypes: AbstractADType
using ComposableRecurrences: ComposableRecurrences as CR, Init, NoAdjoint,
    PieceInterface, Recurrence, Run, Step
import DifferentiationInterface as DI
using Interfaces: Interfaces
using LinearAlgebra: dot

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
    any(_written, r.modifiers) ||
        return (; var"local derivative" = r)
    return (; step_pullback = r, var"local derivative" = _hide(r))
end

# Fixed weights of the output's shape: the cotangent of the timed loss.
_weights(y) = cos.(0.37 .* reshape(1:length(y), size(y)))

# == Timing ==

# The fastest of the calls of `f` that fit in `seconds`, at least three, as
# its time in nanoseconds with the allocations and bytes of that call.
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
# `step_pullback`, at the first values and the starting state of the run.
function _check_steps(r, y, history)
    S = ndims(y) == 1 ? 1 : size(y, 1)
    v = collect(vec(selectdim(reshape(y, S, :), 2, 1)))
    H = reshape(history, S, :)
    for m in r.modifiers
        _written(m) || continue
        s = zeros(eltype(v), CR.nstate(m, S))
        CR.forward!(m, Init(), s, H)
        obj = Interfaces.Arguments(; piece = m, role = Step(), args = (v, s, 1))
        ok = Interfaces.test(
            PieceInterface{(:step,)}, typeof(m), (obj,); show = false
        )
        ok || throw(
            ArgumentError(
                "the step_pullback of $(nameof(typeof(m))) fails the `step` " *
                    "component of PieceInterface: no times are reported"
            )
        )
    end
    return nothing
end

_leaves(x::AbstractArray{<:Real}) = vec(collect(x))
_leaves(x::Real) = [float(x)]
_leaves(x::Base.RefValue) = _leaves(x[])
_leaves(x::Union{Tuple, NamedTuple}) = reduce(
    vcat, map(_leaves, values(x)); init = Float64[]
)
_leaves(x) = fieldcount(typeof(x)) == 0 ? Float64[] :
    _leaves(ntuple(i -> getfield(x, i), fieldcount(typeof(x))))

function _agree(name, a, b, rtol)
    isapprox(a, b; rtol, atol = rtol) || throw(
        ArgumentError(
            "the gradient by $name differs from the local derivative's " *
                "beyond rtol = $rtol: no times are reported"
        )
    )
    return nothing
end

# == The tool ==

function CR.gradient_routes(
        backend::AbstractADType, r::Recurrence, x; history,
        devices = (;), seconds = 0.2, rtol = 1.0e-8, io = stdout
    )
    y = r(x; history)
    w = _weights(y)
    routes = _routes(r)
    _check_steps(r, y, history)
    hasmethod(CR.test_adjoint, Tuple{typeof(backend), Any, Run, Vararg}) &&
        CR.test_adjoint(backend, r, Run(), _rule_args(r, x, history)...)
    loss = z -> dot(w, z.r(z.x; history = z.h))
    ops = (; routes..., var"plain AD" = NoAdjoint(r))
    preps = map(op -> DI.prepare_gradient(loss, backend, (; r = op, x, h = history)), ops)
    grads = map(ops, preps) do op, prep
        _leaves(DI.gradient(loss, prep, backend, (; r = op, x, h = history)))
    end
    reference = grads[Symbol("local derivative")]
    foreach(keys(ops)) do n
        _agree(n, grads[n], reference, rtol)
    end
    via = string(nameof(typeof(backend)))
    rows = map(collect(pairs(ops))) do (name, op)
        z = (; r = op, x, h = history)
        t = _fastest(() -> DI.gradient(loss, preps[name], backend, z), seconds)
        _row(string(name), "Array", via, t)
    end
    moves = (; Array = identity, devices...)
    for (array, move) in pairs(moves), (name, op) in pairs(routes)
        dop, dw = move(op), move(w)
        args = _rule_args(dop, move(x), move(history))
        _, g = _rule_passes(dop, args, dw)
        _agree(
            "$name on $array", _leaves(g.piece),
            _leaves(first(_rule_passes(op, _rule_args(op, x, history), w)[2])), rtol
        )
        t = _fastest(() -> _rule_passes(dop, args, dw), seconds)
        push!(rows, _row(string(name), string(array), "rule passes", t))
    end
    io === nothing || _print(io, rows)
    return rows
end

function _print(io, rows)
    println(io, rpad("route", 18), rpad("array", 16), rpad("via", 14),
        lpad("time (µs)", 11), lpad("allocs", 8), lpad("bytes", 10))
    for r in rows
        println(io, rpad(r.route, 18), rpad(r.array, 16), rpad(r.via, 14),
            lpad(round(r.time_ns / 1.0e3; digits = 1), 11), lpad(r.allocs, 8),
            lpad(r.bytes, 10))
    end
    return nothing
end

end
