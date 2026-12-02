@interface PieceInterface Any (
    mandatory = (
        forward = "forward or forward! runs in its role" =>
            a -> _forward_ok(a.piece, a.role, a.args, _kwargs(a)),
        adjoint = "uses_adjoint finds a pullback! method for the role" =>
            a -> _adjoint_found(a.piece, a.role),
        linear = "a type declared islinear is its matrix at every time" =>
            a -> !islinear(a.piece) || _linear_ok(a.piece, a.role, a.args),
    ),
    optional = (
        nstate = "Init and Step keep the state at nstate(m, S) entries" =>
            a -> _nstate_ok(a.piece, a.role, a.args),
        stateless = "a type declared isstateless keeps its state in Step" =>
            a -> _stateless_ok(a.piece, a.role, a.args),
        pullback = "the step's pullback matches its `ForwardDiff` Jacobian" =>
            a -> !_checks_pullback(a) || _pullback_ok(a.piece, a.role, a.args),
        step = "a pure step has untyped methods, infers and matches its step_pullback" =>
            a -> _step_ok(a.piece, a.role, a.args),
    ),
) "An operator, coupling, modifier or depletion form in one of its roles.

The mandatory `forward` component checks that the type runs in its role and
keeps to the role's conventions: `forward` for `Run()`, a modifier's step
on the whole vectors for `Step()` (its pure
[`ComposableRecurrences.step`](@ref) at each stratum or group, or a
whole-step modifier's `forward!`), a depletion form's draw at each entry,
the starting state for `Init()`, a coupling's `forward!` for `Pressure()`
and a modifier's trace for `Trace()`.
Outputs are written into the leading arrays, `forward!` returns `nothing`
and inputs are unchanged.
The mandatory `adjoint` component checks that a `pullback!` method for the
type and role is found by [`ComposableRecurrences.uses_adjoint`](@ref): a
method with a typed `grads` or typed arguments after the role is not, and
needs a `uses_adjoint` method, and one with the wrong number of arguments
fails too.
The mandatory `linear` component checks a type declared linear
([`ComposableRecurrences.islinear`](@ref)): for a coupling's `Pressure()`,
or a whole-step modifier's `Step()`, built as the matrix ``A`` from
`forward!` on the basis vectors, `forward!` on a fixed input ``x`` equals
``A x`` at `rtol = 1e-8`, at the given time and at a later one, and a
modifier's step leaves its state as it was; it passes any other type and
role, and fails a declared modifier that is not a whole-step one.
The optional `nstate` component checks the state length against
[`ComposableRecurrences.nstate`](@ref).
The optional `stateless` component checks that a modifier declared
[`ComposableRecurrences.isstateless`](@ref) leaves its state as it was in
`Step()`, and passes any other modifier and role.
The optional `pullback` component checks the pullback of a modifier's or a
depletion form's `Step()`, or a coupling's `Pressure()`, against the
Jacobian ``J`` of the forward step from `ForwardDiff`: for a fixed
cotangent ``\\bar o`` of the outputs it compares the cotangents of the
type's float parameters ``\\theta`` and the role's inputs ``u``,

```math
(\\bar\\theta, \\bar u) = J^\\top \\bar o, \\qquad
J = \\frac{\\partial o}{\\partial (\\theta, u)},
```

at `rtol = 1e-8`.
It passes any other role and a type the rule does not take.

The optional `step` component checks a modifier or depletion form written
as a pure [`ComposableRecurrences.step`](@ref), at each stratum or group of
its `Step()` arguments: each of its `step`, `init`, `step_pullback` and
`trace` methods takes its arguments after the modifier untyped, as a typed
method is not found, and so does each `forward!` of a whole-step modifier
for `Init()` and `Trace()` after the role; the step's result type is
inferred from its arguments; the step reads its float parameters from `θ`
and not from the type's own fields (its result is unchanged when those
fields change and `θ` is held); and a
[`ComposableRecurrences.step_pullback`](@ref) gives the cotangents of the
local forward-mode derivative at `rtol = 1e-8`, with no cotangent left out
for a parameter the step depends on.
It passes any other type and role.

Test objects are `Arguments(; piece, role, args)`, with `kwargs` for `Run()`
and `pullback = false` for an object the `pullback` component passes
without a check.
The arguments are those of the role on whole vectors: `(v, s, t)` for a
modifier's `Step()`, `(v, s, N)` with a float population `N` for a
depletion form's, `(s, history)` for `Init()`, `(q, p, t)` for `Pressure()`
and `(r, v, s, v′, s′, t)`, with `r` the step's column of
[`ComposableRecurrences.ntrace`](@ref) rows, for `Trace()`.

# Examples

```jldoctest
using ComposableRecurrences, Interfaces, ForwardDiff
CR = ComposableRecurrences
Interfaces.test(CR.PieceInterface, CR.Transform; show = false)

# output

true
```"

# == The forward component ==

@doc raw"""
Return the keyword arguments of the test object `a`, or none.
"""
_kwargs(a) = haskey(a, :kwargs) ? a.kwargs : (;)
@doc raw"""
Return whether `piece` runs in `role` on `args` and keeps to the role's
conventions.
"""
function _forward_ok(op, ::Run, args, kwargs)
    x = copy(first(args))
    y, cache = forward(op, Run(), args...; kwargs...)
    return size(y) == size(x) && first(args) == x
end
@doc raw"""
Run a modifier's step on the whole vectors, or a depletion form's draw at
each entry, told from a modifier's step by a float population where a
modifier takes an integer time.
"""
function _run_step!(m, v, s, x)
    _draws_from(m, x) || return _stage!(m, v, s, x)
    for k in eachindex(v, s)
        v[k], s[k] = _draw(m, v[k], s[k], x)
    end
    return nothing
end
@doc raw"""
Return whether `m` called with `x` is a depletion form's draw, told by a
float population `x` where a modifier takes an integer time.
"""
_draws_from(m, x) = x isa AbstractFloat
function _forward_ok(m, ::Step, args, kwargs)
    v, s = float(copy(args[1])), float(copy(args[2]))
    out = _forward_step!(m, v, s, args[3])
    return out === nothing && length(v) == length(args[1]) &&
        length(s) == length(args[2])
end
@doc raw"""
Run the step of `m` on the whole vectors, calling a whole-step modifier's own
`forward!` directly so that a value it returns fails the check.
"""
function _forward_step!(m, v, s, x)
    direct = !_draws_from(m, x) && _whole_step(m) && _has_whole_step(m)
    return direct ? forward!(m, Step(), v, s, x) : _run_step!(m, v, s, x)
end
function _forward_ok(m, ::Init, args, kwargs)
    s = float(copy(args[1]))
    return _init!(m, s, args[2], 1) === nothing && all(isfinite, s)
end
function _forward_ok(C, ::Pressure, args, kwargs)
    q, p = float(copy(args[1])), copy(args[2])
    out = forward!(C, Pressure(), q, p, args[3])
    return out === nothing && p == args[2] && all(isfinite, q)
end
# A trace writes the step's column `r` and leaves the step's values and
# state as they were.
function _forward_ok(m, ::Trace, args, kwargs)
    r, ins = float(copy(args[1])), map(_snapshot, args[2:end])
    direct = _whole_step(m) && _has_whole_trace(m)
    out = direct ? forward!(m, Trace(), r, args[2:end]...) :
        _trace!(r, m, args[2:end]...)
    return out === nothing && map(_snapshot, args[2:end]) == ins &&
        all(isfinite, r)
end
@doc raw"""
Return a copy of `x` if it is an array, else `x` itself.
"""
_snapshot(x::AbstractArray) = copy(x)
_snapshot(x) = x

# == The linear component ==

@doc raw"""
Return whether a type declared linear is the matrix its `forward!` gives on
the basis vectors, at the given time and a later one, on an input whose
entries do not sum to one, so an offset shows.
"""
_linear_ok(piece, role, args) = true
function _linear_ok(C, ::Pressure, args)
    p = _linear_probe(args[2])
    A = _coupling_matrix(C, length(p))
    q, q′ = zero(p), zero(p)
    forward!(C, Pressure(), q, p, args[3])
    forward!(C, Pressure(), q′, p, args[3] + 7)
    return isapprox(q, A * p; rtol = 1.0e-8) && q′ == q
end
function _linear_ok(m, ::Step, args)
    _whole_step(m) || return false
    v = _linear_probe(args[1])
    A = _step_matrix(m, length(v))
    s = float(copy(args[2]))
    v′, s′, v″ = copy(v), copy(s), copy(v)
    _stage!(m, v′, s′, args[3])
    _stage!(m, v″, copy(s), args[3] + 7)
    return isapprox(v′, A * v; rtol = 1.0e-8) && v″ == v′ && s′ == s
end
@doc raw"""
Return a float input shaped as `x` whose entries do not sum to one.
"""
_linear_probe(x) = [float(eltype(x))(1 + sin(3k)) for k in eachindex(x)]

# == The nstate component ==

@doc raw"""
Return whether the state keeps `nstate(m, S)` entries through `Init` and
`Step`, one per stratum for a pointwise modifier.
"""
_nstate_ok(piece, role, args) = true
function _nstate_ok(m, ::Init, args)
    n = nstate(m, _nstrata(args[2]))
    s = float(copy(args[1]))
    length(s) == n || return false
    _init!(m, s, args[2], 1)
    return length(s) == n
end
function _nstate_ok(m, ::Step, args)
    v, s = float(copy(args[1])), float(copy(args[2]))
    S = length(v)
    n = nstate(m, S)
    length(s) == n || return false
    blocks(m) === (1, 1) && n != S && return false
    _run_step!(m, v, s, args[3])
    return length(s) == n
end

# == The stateless component ==

@doc raw"""
Return whether a modifier declared `isstateless` leaves its state as it was
in `Step`, compared by `isequal` so a NaN state left as it was passes.
"""
_stateless_ok(piece, role, args) = true
function _stateless_ok(m, ::Step, args)
    isstateless(m) || return true
    v, s = float(copy(args[1])), float(copy(args[2]))
    s0 = copy(s)
    _stage!(m, v, s, args[3])
    return isequal(s, s0)
end

# == The step component ==

@doc raw"""
Return whether a pure step has untyped methods and, at each stratum or group
of its `Step()` arguments, a result type that infers and a `step_pullback`
that agrees with the local derivative.
"""
_step_ok(piece, role, args) = true
function _step_ok(m, ::Step, args::Tuple{Any, Any, Any})
    _untyped_ok(m) || return false
    _canonical(m) || return true
    v, s, t = float(copy(args[1])), float(copy(args[2])), args[3]
    _draws_from(m, t) && return _form_step_ok(m, v, s, t)
    return _units_ok(_blocks(m), m, v, s, t)
end
@doc raw"""
Return whether each method of the pure step's functions for `m` takes its
arguments after the modifier untyped, and each `forward!` of a whole-step
modifier its arguments after the role, as a typed one is not found.
"""
function _untyped_ok(m)
    T, A = typeof(m), Any
    sigs = (
        step => Tuple{T, A, A, A}, init => Tuple{T, A, A},
        step_pullback => Tuple{T, A, A, A, A, A},
        trace => Tuple{T, A, A, A, A, A},
        forward! => Tuple{T, Init, A, A},
        forward! => Tuple{T, Trace, A, A, A, A, A, A},
    )
    return !any(((f, sig),) -> _typed_method(f, sig), sigs)
end
@doc raw"""
Return whether the pure step of `m` passes `_unit_ok` at each stratum, or at
each group for the blocks `Val((nv, ns))`.
"""
function _units_ok(::Nothing, m, v, s, t)
    w = _probe_cotangent(2 * length(v))
    return all(eachindex(v)) do k
        sk = isstateless(m) ? nothing : s[k]
        s̄k = isstateless(m) ? nothing : w[length(v) + k]
        _unit_ok(m, _theta(m, k, t), v[k], sk, w[k], s̄k)
    end
end
function _units_ok(::Val{B}, m, v, s, t) where {B}
    nv, ns = B
    G = length(v) ÷ nv
    w = _probe_cotangent(nv + ns)
    v̄, s̄ = Tuple(w[1:nv]), Tuple(w[(nv + 1):end])
    return all(1:G) do g
        vg, sg = _gather(v, Val(nv), G, g), _gather(s, Val(ns), G, g)
        isstateless(m) && return _unit_ok(m, _theta(m, g, t), vg, nothing, v̄, nothing)
        _unit_ok(m, _theta(m, g, t), vg, sg, v̄, s̄)
    end
end
@doc raw"""
Return whether the pure step of the depletion form `f` passes `_unit_ok` at
each entry, for the population `N`.
"""
function _form_step_ok(f, v, s, N)
    w = _probe_cotangent(2 * length(v))
    return all(eachindex(v)) do k
        _unit_ok(f, _form_theta(f, N), v[k], s[k], w[k], w[length(v) + k])
    end
end
@doc raw"""
Return whether the step of `m` at one stratum or group infers a concrete
type, reads its parameters from `θ`, and has no `step_pullback` or one that
matches the local derivative for the cotangents `v̄` and `s̄`.
"""
function _unit_ok(m, θ, v, s, v̄, s̄)
    R = Core.Compiler.return_type(step, typeof((m, θ, v, s)))
    isconcretetype(R) || return false
    _reads_theta(m, θ, v, s) || return false
    _has_step_pullback(m) || return true
    hand = step_pullback(m, θ, v, s, v̄, s̄)
    loc = _local_grads(m, θ, v, s, v̄, s̄, Val(true))
    return _grads_close(hand[1], loc[1]) && _grads_close(hand[2], loc[2]) &&
        _theta_close(hand[3], loc[3])
end
# A type that cannot be rebuilt from changed parameters passes.
@doc raw"""
Return whether the step of `m` reads its parameters from `θ`, where the
derivative is taken: with the float parameters of `m` itself changed and `θ`
held, its result is the same.
"""
function _reads_theta(m, θ, v, s)
    other = _perturbed(m)
    other === nothing && return true
    return isequal(step(other, θ, v, s), step(m, θ, v, s))
end
@doc raw"""
Return `m` rebuilt with its float parameters changed, or `nothing` when it
has none or cannot be rebuilt from them.
"""
function _perturbed(m)
    p = _params(m)
    isempty(p) && return nothing
    T = eltype(p)
    return try
        _rebuild(m, T(1.37) .* p .+ T(0.11))
    catch e
        e isa Union{MethodError, ArgumentError, TypeError, DomainError} ||
            rethrow()
        nothing
    end
end
@doc raw"""
Return whether the cotangents `a` and `b` agree leaf by leaf, a `nothing` on
either side agreeing with anything.
"""
_grads_close(a::Real, b::Real) = isapprox(a, b; rtol = 1.0e-8, atol = 1.0e-12)
_grads_close(::Nothing, ::Nothing) = true
_grads_close(::Nothing, b) = true
_grads_close(a, ::Nothing) = true
function _grads_close(a::Union{Tuple, NamedTuple}, b::Union{Tuple, NamedTuple})
    return all(map(_grads_close, values(a), values(b)))
end
@doc raw"""
Return whether the parameter cotangents `hand` of the hand pullback and `loc`
of the local derivative agree, where one `hand` leaves out is zero in `loc`.
"""
function _theta_close(hand::NamedTuple, loc::NamedTuple)
    return all(keys(loc)) do k
        haskey(hand, k) ? _grads_close(hand[k], loc[k]) : _all_zero(loc[k])
    end
end
@doc raw"""
Return whether every leaf of `x` is zero or `nothing`.
"""
_all_zero(x::Real) = iszero(x)
_all_zero(::Nothing) = true
_all_zero(x::Union{Tuple, NamedTuple}) = all(_all_zero, values(x))

# == The adjoint component ==

# Without this check the rule would drop a `pullback!` the folded lookup
# misses without a word.
@doc raw"""
Return whether `uses_adjoint` finds the `pullback!` method of `x` for `role`,
where a type that declares its own `uses_adjoint` passes.
"""
function _adjoint_found(x, role)
    role isa Union{Run, Step, Pressure} || return true
    sig = Tuple{Any, typeof(x), typeof(role), Vararg{Any}}
    isempty(methods(pullback!, sig)) && return true
    default = which(uses_adjoint, Tuple{Any, Any})
    own = which(uses_adjoint, Tuple{typeof(x), typeof(role)})
    return own !== default || uses_adjoint(x, role)
end

# == The pullback component ==

@doc raw"""
Return whether the test object `a` asks for the `pullback` check.
"""
_checks_pullback(a) = !haskey(a, :pullback) || a.pullback
@doc raw"""
Return whether the pullback of `piece` in `role` matches the Jacobian of its
forward step, when the rule takes it.
"""
_pullback_ok(piece, role, args) = true
function _pullback_ok(x, role::Union{Step, Pressure}, args)
    _checked_adjoint(x, role, args) || return true
    return _pullback_matches(x, role, args)
end
@doc raw"""
Return whether the pullback of `x` in `role` is checked: when it uses its
adjoint, or for a depletion form's draw, when the rule takes its pure step.
"""
_checked_adjoint(x, role, args) = uses_adjoint(x, role)
function _checked_adjoint(x, ::Step, args)
    _draws_from(x, args[3]) && return _form_adjoint(x)
    return uses_adjoint(x, Step())
end
@doc raw"""
Return whether the pullback of `x` in `role` on `args` gives the transposed
Jacobian of its forward step, for a modifier's step the pullback the rule
calls on the whole vectors.
"""
function _pullback_matches(m, ::Step, args::Tuple{Any, Any, Any})
    v, s, t = float(copy(args[1])), float(copy(args[2])), args[3]
    P, nv = _nparams(m), length(v)
    J = _check_jacobian([_params(m); v; s]) do z
        vz, sz = z[(P + 1):(P + nv)], z[(P + nv + 1):end]
        _stage!(_rebuild(m, view(z, 1:P)), vz, sz, t)
        return [vz; sz]
    end
    w = _probe_cotangent(nv + length(s))
    grads = (; piece = _zero_mirror(m), v = w[1:nv], s = w[(nv + 1):end])
    _vector_pullback!(grads, m, v, s, t)
    return _close(J, w, [_mirror_params(grads.piece, m); grads.v; grads.s])
end
# A depletion form's draw, with the cotangent of `N` summed over the entries.
function _pullback_matches(f, ::Step, args::Tuple{Any, Any, AbstractFloat})
    return _form_pullback_matches(f, args)
end
@doc raw"""
Return whether the pullback of the draw of depletion form `f` gives the
transposed Jacobian, with the cotangent of `N` summed over the entries.
"""
function _form_pullback_matches(f, args)
    v, s, N = float(copy(args[1])), float(copy(args[2])), float(args[3])
    P, n = _nparams(f), length(v)
    J = _check_jacobian([_params(f); v; s; N]) do z
        fz = _rebuild(f, view(z, 1:P))
        out = [_draw(fz, z[P + k], z[P + n + k], z[end]) for k in 1:n]
        return [first.(out); last.(out)]
    end
    w = _probe_cotangent(n + length(s))
    f̄ = _zero_mirror(f)
    w̄v, w̄s = w[1:n], w[(n + 1):end]
    N̄ = zero(eltype(w))
    for k in 1:n
        g = (; piece = f̄, v = w̄v[k], s = w̄s[k])
        w̄v[k], w̄s[k], N̄k = _form_pullback(g, f, v[k], s[k], N)
        N̄ += N̄k
    end
    return _close(J, w, [_mirror_params(f̄, f); w̄v; w̄s; N̄])
end
# A coupling: input `p`, output `q`.
function _pullback_matches(C, ::Pressure, args)
    q, p, t = float(copy(args[1])), float(copy(args[2])), args[3]
    P = _nparams(C)
    J = _check_jacobian([_params(C); p]) do z
        qz = similar(z, length(q))
        forward!(_rebuild(C, view(z, 1:P)), Pressure(), qz, z[(P + 1):end], t)
        return qz
    end
    w = _probe_cotangent(length(q))
    grads = (; piece = _zero_mirror(C), q = w, p = zero(p))
    pullback!(grads, C, Pressure(), nothing, p, t)
    return _close(J, w, [_mirror_params(grads.piece, C); grads.p])
end

# == Jacobians, seeds and mirrors ==

@doc raw"""
Return whether the cotangents `ḡ` equal `transpose(J) * w`.
"""
_close(J, w, ḡ) = isapprox(transpose(J) * w, ḡ; rtol = 1.0e-8)

@doc raw"""
Return a fixed, non-degenerate seed of length `n`: entries of both signs and
none zero.
"""
_probe_cotangent(n) = [cospi(0.37 * i + 0.105) for i in 1:n]

_zero_mirror(x::AbstractFloat) = Ref(zero(x))
_zero_mirror(x::AbstractArray{<:AbstractFloat}) = zero(x)
function _zero_mirror(x::SparseMatrixCSC{<:AbstractFloat})
    return (; nzval = zero(nonzeros(x)))
end
_zero_mirror(x::Diagonal{<:AbstractFloat}) = (; diag = zero(x.diag))
_zero_mirror(::_Leafless) = nothing
_zero_mirror(x::Union{Tuple, NamedTuple}) = map(_zero_mirror, x)
# Unrolled field by field, so the mirror's type is inferred as concrete, as
# an AD backend's is. Julia counts a NamedTuple type with an abstract field
# tuple as free of mutable fields, so a write through a `Ref` held in a
# mirror of such a type can be removed as dead code.
@doc raw"""
Return a zero mirror of `x`: a `Ref` for a float scalar, an array for a float
array, `(; nzval)` or `(; diag)` for a sparse or `Diagonal` matrix, a
NamedTuple for a struct and `nothing` otherwise.
"""
@generated function _zero_mirror(x)
    isstructtype(x) || return :(nothing)
    names = fieldnames(x)
    vals = map(n -> :(_zero_mirror(getfield(x, $(QuoteNode(n))))), names)
    return :(NamedTuple{$names}(($(vals...),)))
end
