# Enzyme reverse-mode rule for every operator with a `pullback!`: one
# varargs `augmented_primal`/`reverse` pair on the internal entry point
# `_ADLeaves{X}()(leaves...)`, which takes each leaf of the operator and its
# arguments as its own annotated argument. The leaves' shadows are read into
# the mirrors `pullback!` accumulates into, assembled along the leaves' field
# paths; scalar cotangents are returned for `Active` leaves.
module ComposableRecurrencesEnzymeExt

using ComposableRecurrences: PerStratum, Pressure, Serial, pullback!, _ADLeaves,
    _Current, _check_form, _checked_call, _count_pullback,
    _growth_root, _check_parts, _check_secondary,
    _convolve_masses!, _convolve_masses_back!, _current, _fft_convolve!,
    _fft_convolve_back!, _fft_convolve_terms!, _flat_groups, _is_leaf,
    _keep_inputs, _leaf_paths, _note_stopped, _offset, _plain_hook,
    _rebuild_leaves,
    _route_forward!, _run_forward, _run_pullback!, _scan!, _scan_back!,
    _shared_shadow,
    _spawn_blocks, _spawn_chunks, _start_times, _untraced
using Enzyme: Enzyme, EnzymeRules, Annotation, Const, Active, BatchDuplicated,
    BatchDuplicatedNoNeed, Duplicated, DuplicatedNoNeed, MixedDuplicated
using LinearAlgebra: Adjoint, Diagonal, Transpose
using SparseArrays: SparseMatrixCSC, nonzeros

const _IEEEFloat = Union{Float16, Float32, Float64}
const _Inert = Union{
    Nothing, Integer, Symbol, AbstractArray{<:Integer},
    AbstractArray{<:AbstractArray{<:Integer}},
}

# Under runtime activity a constant array's shadow is the primal itself,
# and it gets no mirror. The mirrors are built in one of two modes, read
# from the rule's configuration so each call compiles one: `_Shared()`, under
# runtime activity, checks each array and gives `nothing` for a shared one,
# so a mirror's type is a `Union`; `_Distinct()`, otherwise, uses every
# shadow as given, so the mirrors and the pullback they reach infer.
struct _Shared end
struct _Distinct end

@doc raw"""
The mirror of an annotated argument, built in mode `mode`.
"""
_ez(::Const, mode) = nothing
_ez(a::Active, mode) = _ezs(a.val, Enzyme.make_zero(a.val), mode)
_ez(a::Union{Duplicated, DuplicatedNoNeed}, mode) = _ezs(a.val, a.dval, mode)
_ez(a::MixedDuplicated, mode) = _ezs(a.val, a.dval[], mode)

@doc raw"""
The mirror of primal `x` from its shadow `dx`.
"""
_ezs(x::_IEEEFloat, dx, mode) = Ref(zero(x))
_ezs(::_Inert, dx, mode) = nothing
_ezs(::Union{AbstractString, Char, Type, Module, Ptr}, dx, mode) = nothing
_ezs(x::AbstractArray{<:_IEEEFloat}, dx::AbstractArray, mode) = _unshared(x, dx, mode)
# A kernel's columns: each column's mirror from its own shadow.
function _ezs(x::AbstractVector{<:AbstractVector{<:_IEEEFloat}}, dx::AbstractVector, mode)
    return _unshared(x, map((a, b) -> _ezs(a, b, mode), x, dx), dx, mode)
end
# The mode is read here rather than in `_ezs`, whose methods for structured
# arrays it would make ambiguous.
@doc raw"""
The shadow `dx`, or the mirror `m` when given, or `nothing` where `dx` is
the primal `x` in the `_Shared` mode.
"""
_unshared(x, dx, ::_Shared) = dx === x ? nothing : dx
_unshared(x, dx, ::_Distinct) = (_distinct(x, dx); dx)
_unshared(x, m, dx, ::_Shared) = dx === x ? nothing : m
_unshared(x, m, dx, ::_Distinct) = (_distinct(x, dx); m)
@doc raw"""
Throw if the shadow `dx` is the primal `x`, as without runtime activity the
pullback would then write cotangents into the primal.
"""
function _distinct(x, dx)
    dx === x && throw(
        ArgumentError(
            "Enzyme passed a shadow that is its primal without runtime " *
                "activity; use set_runtime_activity"
        )
    )
    return nothing
end
function _ezs(x::SparseMatrixCSC, dx::SparseMatrixCSC, mode)
    return (; nzval = _ezs(nonzeros(x), nonzeros(dx), mode))
end
_ezs(x::Diagonal, dx::Diagonal, mode) = (; diag = _ezs(x.diag, dx.diag, mode))
_ezs(x::Union{Tuple, NamedTuple}, dx, mode) = map((a, b) -> _ezs(a, b, mode), x, dx)
function _ezs(x, dx, mode)
    names = fieldnames(typeof(x))
    return NamedTuple{names}(
        map(n -> _ezs(getfield(x, n), getfield(dx, n), mode), names)
    )
end

# Where no shadow is shared, the mirrors need no `nothing` for one, so their
# types infer.
@doc raw"""
Whether the shadow of the annotated argument `a` is, or holds, the same
object as its value.
"""
_shares(::Union{Const, Active}) = false
_shares(a::Union{Duplicated, DuplicatedNoNeed}) = _sh(a.val, a.dval)
_shares(a::MixedDuplicated) = _sh(a.val, a.dval[])
@doc raw"""
Whether the shadow `dx` is, or holds, the same array as the primal `x`.
"""
_sh(x::AbstractArray{<:_IEEEFloat}, dx::AbstractArray) = dx === x
function _sh(x::AbstractVector{<:AbstractVector{<:_IEEEFloat}}, dx::AbstractVector)
    return dx === x || any(i -> _sh(x[i], dx[i]), eachindex(x, dx))
end
_sh(x::SparseMatrixCSC, dx::SparseMatrixCSC) = _sh(nonzeros(x), nonzeros(dx))
_sh(x::Diagonal, dx::Diagonal) = _sh(x.diag, dx.diag)
_sh(x::Union{Tuple, NamedTuple}, dx) = any(map(_sh, values(x), values(dx)))
_sh(::Union{_IEEEFloat, _Inert, AbstractString, Char, Type, Module, Ptr}, dx) = false
function _sh(x::T, dx) where {T}
    isstructtype(T) || return false
    return any(n -> _sh(getfield(x, n), getfield(dx, n)), fieldnames(T))
end
@doc raw"""
Whether any of the annotated `leaves` has a shadow that is, or holds, the
same object as its value.
"""
@generated function _any_shares(leaves::Tuple{Vararg{Any, N}}) where {N}
    return Expr(:||, false, (:(_shares(leaves[$i])) for i in 1:N)...)
end

@doc raw"""
Whether a mirror holds a nonzero scalar cotangent.
"""
_hasscalar(m::Base.RefValue) = !iszero(m[])
_hasscalar(m::Union{Tuple, NamedTuple}) = any(_hasscalar, values(m))
_hasscalar(m) = false

@doc raw"""
The returned cotangent of an `Active` argument: its scalar leaves rebuilt.
"""
_ez_ret(a::Active, m) = _addback(Enzyme.make_zero(a.val), m)
_ez_ret(a, m) = nothing

@doc raw"""
Write the scalar cotangents in mirror `m` back into the shadow of a
`MixedDuplicated` argument, and refuse those of a `Duplicated` one, whose
immutable shadow cannot take them, rather than drop them.
"""
_ez_writeback!(a, m) = nothing
function _ez_writeback!(a::MixedDuplicated, m)
    a.dval[] = _addback(a.dval[], m)
    return nothing
end
function _ez_writeback!(a::Union{Duplicated, DuplicatedNoNeed}, m)
    _hasscalar(m) && throw(
        ArgumentError(
            "a Duplicated $(typeof(a.val)) has scalar float fields whose " *
                "cotangents Enzyme cannot receive; annotate it Active or " *
                "MixedDuplicated, or Const"
        )
    )
    return nothing
end

# `map` over tuples of 32 or more entries returns a `Tuple` of unknown type,
# which Enzyme rejects as a rule's return, and `ntuple` infers each entry
# only while constant propagation reaches it. Each generator reads only the
# number of leaves, as inference does not expand one that reads an argument
# whose type is not concrete, and a leaf's mirror can be a `Union`.
@doc raw"""
`map` over the rule's leaves, unrolled so that the result is concretely
typed at any number of leaves.
"""
@generated function _map_leaves(f, xs::Tuple{Vararg{Any, N}}) where {N}
    return :(($((:(f(xs[$i])) for i in 1:N)...),))
end
@generated function _map_leaves(f, xs::Tuple{Vararg{Any, N}}, ys::Tuple) where {N}
    return :(($((:(f(xs[$i], ys[$i])) for i in 1:N)...),))
end
@doc raw"""
`foreach` over the rule's leaves `xs` and their partners `ys`, unrolled.
"""
@generated function _foreach_leaves(f, xs::Tuple{Vararg{Any, N}}, ys::Tuple) where {N}
    return Expr(:block, (:(f(xs[$i], ys[$i])) for i in 1:N)..., :(return nothing))
end
@doc raw"""
The value of the annotated argument `a`.
"""
_val(a) = a.val

@doc raw"""
The shadow `dx` with the scalar cotangents of mirror `m` added, or `dx`
itself when `m` is `nothing`.
"""
_addback(dx, m) = m === nothing ? dx : _addback1(dx, m)
@doc raw"""
The shadow `dx` with the scalar cotangents of the mirror `m`, which is not
`nothing`, added.
"""
_addback1(dx::Real, m::Base.RefValue) = dx + m[]
_addback1(dx::AbstractArray, m) = dx
_addback1(dx::Union{Tuple, NamedTuple}, m) = map(_addback, dx, m)
# The shadow rebuilt with the same type and new scalar fields, bypassing
# constructors (which may check or convert their arguments).
function _addback1(dx::T, m) where {T}
    fs = Any[_addback(getfield(dx, n), getfield(m, n)) for n in fieldnames(T)]
    return ccall(:jl_new_structv, Any, (Any, Ptr{Any}, UInt32), T, fs, length(fs))::T
end

# On Julia 1.11, Enzyme reverse mode with runtime activity drops the
# cotangent of a float held in an immutable value next to an array once that
# value passes through a call it cannot infer (for example a closure that
# captures a boxed variable), so the gradient of the float is zero. That
# call is in the caller's code, out of sight of these rules, so they warn
# once per operator type whenever the operator has an active scalar float.
# The annotations fix whether a scalar is active, so each annotation type is
# checked once and later calls only look it up.
const _SCALAR_LOSS_MSG = "On Julia 1.11, Enzyme reverse mode can return a " *
    "zero gradient for a scalar float field of an operator when the code " *
    "that builds the operator is not type-stable. Keep that code " *
    "type-stable (check it with `@code_warntype`), or use Julia 1.12 or later."
const _SCALAR_LOSS_CHECKED = Set{Any}()
const _SCALAR_LOSS_WARNED = Set{Any}()
const _SCALAR_LOSS_LOCK = ReentrantLock()
@doc raw"""
Warn once per operator type `T` when `active(annotations)` finds an active
scalar float, checking each annotation type once.
"""
function _warn_scalar_loss(::Type{T}, annotations, active::F) where {T, F}
    A = typeof(annotations)
    @lock _SCALAR_LOSS_LOCK (A in _SCALAR_LOSS_CHECKED) && return nothing
    warn = active(annotations)
    new = @lock _SCALAR_LOSS_LOCK begin
        push!(_SCALAR_LOSS_CHECKED, A)
        warn && !(T in _SCALAR_LOSS_WARNED) && (push!(_SCALAR_LOSS_WARNED, T); true)
    end
    new === true && @warn "$(nameof(T)): $(_SCALAR_LOSS_MSG)"
    return nothing
end
@doc raw"""
Whether a leaf of the rule's entry point is, or holds, an active scalar
float.
"""
_active_float(::Active{<:_IEEEFloat}) = true
_active_float(a::MixedDuplicated) = _holds_float(typeof(a.val))
_active_float(a) = false
@doc raw"""
Whether any of `leaves` is, or holds, an active scalar float.
"""
_any_active_float(leaves) = any(_active_float, leaves)
@doc raw"""
Whether a value of type `T` holds a float outside any array.
"""
_holds_float(::Type{<:_IEEEFloat}) = true
function _holds_float(::Type{T}) where {T}
    isconcretetype(T) && isstructtype(T) && !ismutabletype(T) || return false
    return any(_holds_float, fieldtypes(T))
end
@doc raw"""
Whether the annotated plain-AD operator `op` has a shadow that can take a
scalar float's cotangent.
"""
_active_operator(::Union{Const, Active}) = false
_active_operator(op) = _holds_float(typeof(op.val))

# The plain-AD hook does nothing in forward mode. In reverse mode it says once
# why the call takes plain AD, and warns on Julia 1.11 when the operator has
# an active scalar float.
function EnzymeRules.forward(
        ::EnzymeRules.FwdConfig, ::Const{typeof(_plain_hook)}, ::Type,
        args::Vararg{Annotation, N}
    ) where {N}
    return nothing
end
function EnzymeRules.augmented_primal(
        ::EnzymeRules.RevConfig, ::Const{typeof(_plain_hook)}, ::Type,
        op::Annotation, args::Vararg{Annotation, N}
    ) where {N}
    VERSION < v"1.12" && _warn_scalar_loss(typeof(op.val), op, _active_operator)
    _note_stopped(op.val, map(a -> a.val, args)...)
    return EnzymeRules.AugmentedReturn(nothing, nothing, nothing)
end
function EnzymeRules.reverse(
        ::EnzymeRules.RevConfig, ::Const{typeof(_plain_hook)}, ::Type,
        tape, op::Annotation, args::Vararg{Annotation, N}
    ) where {N}
    return map(a -> a isa Active ? Enzyme.make_zero(a.val) : nothing, (op, args...))
end
# The `Recurrence` constructor's checks of its parts, which rebuild them
# with dual numbers and may log, are not differentiated.
EnzymeRules.inactive(::typeof(_check_parts), args...) = nothing
# Nor are a call's checks against its recurrence, which return only sizes.
EnzymeRules.inactive(::typeof(_checked_call), args...) = nothing
# Nor is the root of `growth` on primal values: the Newton step after it
# carries the derivative.
EnzymeRules.inactive(::typeof(_growth_root), args...) = nothing
# Nor is its check that only the kernel takes `Primary()` indexing.
EnzymeRules.inactive(::typeof(_check_secondary), args...) = nothing
# Nor is the `Depletion` constructor's check that its form has a step.
EnzymeRules.inactive(::typeof(_check_form), args...) = nothing
EnzymeRules.inactive(::typeof(_start_times), args...) = nothing
# Nor is the `Allocate` constructor's check and flattening of its groups.
EnzymeRules.inactive(::typeof(_flat_groups), args...) = nothing

# The executor carries no derivative. Forward mode and plain reverse mode
# (a `NoAdjoint` route) do not differentiate tasks or the scoped value
# lookup, so a call they trace runs serially whatever executor is set. The
# reverse rule below runs its forward pass as primal code, so it uses the
# set executor.
EnzymeRules.inactive_type(::Type{_Current}) = true
# Code Enzyme traces reads `Serial()` (below) but still compiles each loop's
# threaded branch, so the task spawners are inactive.
EnzymeRules.inactive(::typeof(_spawn_chunks), args...) = nothing
EnzymeRules.inactive(::typeof(_spawn_blocks), args...) = nothing
function EnzymeRules.forward(
        config::EnzymeRules.FwdConfig, ::Const{typeof(_current)}, ::Type{<:Const}
    )
    return EnzymeRules.needs_primal(config) ? _Current(Serial()) : nothing
end
function EnzymeRules.augmented_primal(
        config::EnzymeRules.RevConfig, ::Const{typeof(_current)}, ::Type{<:Const}
    )
    primal = EnzymeRules.needs_primal(config) ? _Current(Serial()) : nothing
    return EnzymeRules.AugmentedReturn(primal, nothing, nothing)
end
function EnzymeRules.reverse(
        ::EnzymeRules.RevConfig, ::Const{typeof(_current)}, ::Type{<:Const}, tape
    )
    return ()
end

# Code Enzyme traces is not run as primal code, so a convolution it traces
# takes the direct method, which it can differentiate.
# The routes differ by Julia version. On 1.12 Enzyme calls these rules, so
# traced code takes the direct method, the faster one for short kernels. On
# 1.11 it runs a call that returns a `Bool` as it is, without its rule, so
# traced code takes the transform through the rules of `_fft_convolve!`
# below. 1.12 also skips these rules once the call has a constant argument,
# so they are kept as they are, with no arguments.
function EnzymeRules.forward(
        config::EnzymeRules.FwdConfig, ::Const{typeof(_untraced)}, ::Type{<:Const}
    )
    return EnzymeRules.needs_primal(config) ? false : nothing
end
function EnzymeRules.augmented_primal(
        config::EnzymeRules.RevConfig, ::Const{typeof(_untraced)}, ::Type{<:Const}
    )
    primal = EnzymeRules.needs_primal(config) ? false : nothing
    return EnzymeRules.AugmentedReturn(primal, nothing, nothing)
end
function EnzymeRules.reverse(
        ::EnzymeRules.RevConfig, ::Const{typeof(_untraced)}, ::Type{<:Const}, tape
    )
    return ()
end

# Traced code that reaches the transform (see the `_untraced` rules above)
# is differentiated by these rules, without tracing its FFTW calls. The lag
# sum `Y += c ⋆ X` is linear in the kernel `c` and in the input `X`, so its
# tangent is `Ẏ += ċ ⋆ X + c ⋆ Ẋ` and its reverse pass is the transform's
# own.

# Under runtime activity an inactive argument can come as its own shadow,
# which must neither carry a tangent nor take a cotangent. An `Active`
# kernel (an immutable vector) has no shadow: its cotangent is returned
# instead.
@doc raw"""
The `i`th shadow of an argument, or `nothing` when it has none.
"""
_lane(::Union{Const, Active}, i) = nothing
_lane(a::Union{Duplicated, DuplicatedNoNeed}, i) = _live(a.dval, a.val)
function _lane(a::Union{BatchDuplicated, BatchDuplicatedNoNeed}, i)
    return _live(a.dval[i], a.val)
end
function _lane(a::Annotation, i)
    throw(
        ArgumentError(
            "the FFT convolution rules take a Const, Active, Duplicated or " *
                "BatchDuplicated argument; got $(nameof(typeof(a)))"
        )
    )
end
@doc raw"""
The shadow `dv`, or `nothing` where it is the primal `v`.
"""
_live(dv, v) = _aliases(dv, v) ? nothing : dv
@doc raw"""
Whether the shadow `dv` holds the same array as the primal `v`.
"""
_aliases(dv, v) = dv === v
_aliases(dv::PerStratum, v::PerStratum) = dv.x === v.x

@doc raw"""
The shadow returned for the output buffer `Y`: zero if it is constant, one
per lane of the width `w`.
"""
_out_shadow(Y::Const, w) = w == 1 ? zero(Y.val) : ntuple(_ -> zero(Y.val), w)
_out_shadow(Y, w) = Y.dval

@doc raw"""
A mutable mirror of the kernel `c` for its cotangent.
"""
_kernel_mirror(c::AbstractVector) = zeros(eltype(c), length(c))
_kernel_mirror(c::PerStratum) = PerStratum(zeros(eltype(c.x), size(c.x)))
@doc raw"""
The cotangent of an `Active` kernel `c`, rebuilt from its mirror `k̄` in
the kernel's own type.
"""
_kernel_cotangent(c::AbstractVector, k̄) = convert(typeof(c), k̄)
_kernel_cotangent(c::PerStratum, k̄) = PerStratum(convert(typeof(c.x), k̄.x))

@doc raw"""
The nonzero terms of the tangent `ċ ⋆ X + c ⋆ Ẋ` of a lag sum `c ⋆ X`, with
`dk` for `ċ` and `dX` for `Ẋ`, to be taken and checked as one sum.
"""
_tangent_terms(c, dX, dk, X) = ((c, dX), (dk, X))
_tangent_terms(c, ::Nothing, dk, X) = ((dk, X),)
_tangent_terms(c, dX, ::Nothing, X) = ((c, dX),)
_tangent_terms(c, ::Nothing, ::Nothing, X) = ()

# The trailing gain and add inputs only choose which sums the transform
# takes directly; the lag sums do not depend on them.
@doc raw"""
The values of the annotated trailing inputs `extra`.
"""
_vals(extra) = map(a -> a.val, extra)
@doc raw"""
The cotangent of a trailing input: zero if it is `Active`, else `nothing`.
"""
_no_cotangent(a::Active) = zero(a.val)
_no_cotangent(a) = nothing

function EnzymeRules.forward(
        config::EnzymeRules.FwdConfig, ::Const{typeof(_fft_convolve!)},
        ::Type, Y::Annotation, kernel::Annotation, X::Annotation,
        m::Const, start::Const, extra::Vararg{Annotation, N}
    ) where {N}
    w = EnzymeRules.width(config)
    for i in 1:w
        dY, dk, dX = _lane(Y, i), _lane(kernel, i), _lane(X, i)
        dY === nothing && continue
        terms = _tangent_terms(kernel.val, dX, dk, X.val)
        isempty(terms) || _fft_convolve_terms!(dY, terms, m.val, start.val)
    end
    _fft_convolve!(Y.val, kernel.val, X.val, m.val, start.val, _vals(extra)...)
    p, s = EnzymeRules.needs_primal(config), EnzymeRules.needs_shadow(config)
    s || return p ? Y.val : nothing
    dY = _out_shadow(Y, w)
    p || return dY
    return w == 1 ? Duplicated(Y.val, dY) : BatchDuplicated(Y.val, dY)
end

function EnzymeRules.augmented_primal(
        config::EnzymeRules.RevConfig, ::Const{typeof(_fft_convolve!)},
        ::Type, Y::Annotation, kernel::Annotation, X::Annotation,
        m::Const, start::Const, extra::Vararg{Annotation, N}
    ) where {N}
    _fft_convolve!(Y.val, kernel.val, X.val, m.val, start.val, _vals(extra)...)
    # The reverse pass reads the kernel and the input: keep copies if later
    # code overwrites them.
    ow = EnzymeRules.overwritten(config)
    c = ow[3] ? deepcopy(kernel.val) : nothing
    tape = (c, ow[4] ? copy(X.val) : nothing)
    p = EnzymeRules.needs_primal(config) ? Y.val : nothing
    s = EnzymeRules.needs_shadow(config) ?
        _out_shadow(Y, EnzymeRules.width(config)) : nothing
    return EnzymeRules.AugmentedReturn(p, s, tape)
end

function EnzymeRules.reverse(
        config::EnzymeRules.RevConfig, ::Const{typeof(_fft_convolve!)},
        ::Type, tape, Y::Annotation, kernel::Annotation, X::Annotation,
        m::Const, start::Const, extra::Vararg{Annotation, N}
    ) where {N}
    c = something(tape[1], kernel.val)
    Xv = something(tape[2], X.val)
    w = EnzymeRules.width(config)
    k̄s = kernel isa Active ? ntuple(_ -> _kernel_mirror(c), w) : nothing
    # The input cotangent of a constant input is not needed: one buffer
    # takes it for every lane.
    sink = nothing
    for i in 1:w
        Ȳ, X̄ = _lane(Y, i), _lane(X, i)
        k̄ = k̄s === nothing ? _lane(kernel, i) : k̄s[i]
        (Ȳ === nothing || (k̄ === nothing && X̄ === nothing)) && continue
        if X̄ === nothing
            sink === nothing && (sink = zero(Xv))
            X̄ = sink
        end
        _fft_convolve_back!(X̄, k̄, c, Xv, Ȳ, m.val, start.val)
    end
    k̄ = k̄s === nothing ? nothing :
        w == 1 ? _kernel_cotangent(c, only(k̄s)) :
        map(b -> _kernel_cotangent(c, b), k̄s)
    return (nothing, k̄, nothing, nothing, nothing, map(_no_cotangent, extra)...)
end

# The reverse pass of the transform runs inside the rules, as primal code.
# Its rules keep Enzyme from differentiating its FFTW calls if traced code
# ever reaches it.
const _FFT_TRACED = "the reverse pass of an FFT convolution was reached " *
    "from AD-traced code"
function EnzymeRules.forward(
        ::EnzymeRules.FwdConfig, ::Const{typeof(_fft_convolve_back!)}, ::Type,
        args::Vararg{Annotation, N}
    ) where {N}
    throw(ErrorException(_FFT_TRACED))
end
function EnzymeRules.augmented_primal(
        ::EnzymeRules.RevConfig, ::Const{typeof(_fft_convolve_back!)}, ::Type,
        args::Vararg{Annotation, N}
    ) where {N}
    throw(ErrorException(_FFT_TRACED))
end
function EnzymeRules.reverse(
        ::EnzymeRules.RevConfig, ::Const{typeof(_fft_convolve_back!)}, ::Type,
        tape, args::Vararg{Annotation, N}
    ) where {N}
    throw(ErrorException(_FFT_TRACED))
end

# A rule so a chain of delays' convolution, `c += a ⊛ b`, is not
# differentiated loop by loop; `c̄` passes through unchanged.
const _Floats = AbstractVector{<:_IEEEFloat}
function EnzymeRules.augmented_primal(
        config::EnzymeRules.RevConfig, ::Const{typeof(_convolve_masses!)},
        ::Type{<:Annotation}, c::Annotation{<:_Floats},
        a::Annotation{<:_Floats}, b::Annotation{<:_Floats}
    )
    _convolve_masses!(c.val, a.val, b.val)
    ow = EnzymeRules.overwritten(config)
    tape = (ow[3] ? copy(a.val) : nothing, ow[4] ? copy(b.val) : nothing)
    p = EnzymeRules.needs_primal(config) ? c.val : nothing
    s = EnzymeRules.needs_shadow(config) ?
        _out_shadow(c, EnzymeRules.width(config)) : nothing
    return EnzymeRules.AugmentedReturn(p, s, tape)
end
function EnzymeRules.reverse(
        config::EnzymeRules.RevConfig, ::Const{typeof(_convolve_masses!)},
        ::Type{<:Annotation}, tape, c::Annotation{<:_Floats},
        a::Annotation{<:_Floats}, b::Annotation{<:_Floats}
    )
    av, bv = something(tape[1], a.val), something(tape[2], b.val)
    for i in 1:EnzymeRules.width(config)
        c̄ = _lane(c, i)
        c̄ === nothing && continue
        _convolve_masses_back!(_lane(a, i), _lane(b, i), c̄, av, bv)
    end
    return (nothing, nothing, nothing)
end

# One stratum's one-lag scan (`_scan!`) takes its own rule, without the
# leaves and mirrors of the operators' rule; its reverse pass is the
# package's `_scan_back!`. The outputs are copied only when the caller
# overwrites them before the reverse pass, since the cotangents of the
# coefficient and gain read them.
const _ScanOut = Annotation{<:Array{<:_IEEEFloat}}
function EnzymeRules.augmented_primal(
        config::EnzymeRules.RevConfig, ::Const{typeof(_scan!)},
        ::Type{<:Const}, y::_ScanOut, c::Annotation, gain::Annotation,
        add::Annotation, v::Annotation, τ0::Const, k::Const, S::Const,
        o::Const
    )
    _scan!(
        y.val, c.val, gain.val, add.val, v.val, τ0.val, k.val, S.val, o.val
    )
    tape = EnzymeRules.overwritten(config)[2] ? copy(y.val) : nothing
    return EnzymeRules.AugmentedReturn(nothing, nothing, tape)
end
function EnzymeRules.reverse(
        config::EnzymeRules.RevConfig, ::Const{typeof(_scan!)},
        ::Type{<:Const}, tape, y::_ScanOut, c::Annotation, gain::Annotation,
        add::Annotation, v::Annotation, τ0::Const, k::Const, S::Const,
        o::Const
    )
    _count_pullback()
    yv = something(tape, y.val)
    w = EnzymeRules.width(config)
    sums = ntuple(Val(w)) do i
        ȳ = _lane(y, i)
        ȳ === nothing && return nothing
        out = _scan_back!(
            _scan_slots(gain, i), _scan_slots(add, i), ȳ, yv, c.val,
            gain.val, v.val, τ0.val, k.val, S.val, o.val
        )
        _scan_zero!(ȳ, k.val, S.val, o.val)
        return out
    end
    return (
        nothing, _scan_active(c, sums, :c̄), _scan_active(gain, sums, :ḡ),
        _scan_active(add, sums, :ā), _scan_active(v, sums, :v̄),
        nothing, nothing, nothing, nothing,
    )
end
@doc raw"""
An array input's cotangent lane, or `nothing` for a scalar or a constant.
"""
_scan_slots(x::Annotation{<:AbstractArray}, i) = _lane(x, i)
_scan_slots(x::Annotation, i) = nothing
@doc raw"""
The cotangent an `Active` scalar returns, one per lane past the first.
"""
_scan_active(x::Annotation, sums, name) = nothing
_scan_active(x::Active, sums::Tuple{Any}, name) = _scan_sum(x, only(sums), name)
function _scan_active(x::Active, sums::Tuple, name)
    return map(s -> _scan_sum(x, s, name), sums)
end
@doc raw"""
The cotangent `name` of a lane's sums `s` in the type of `x`'s value, or
zero for a lane with none.
"""
_scan_sum(x, ::Nothing, name) = zero(x.val)
_scan_sum(x, s, name) = convert(typeof(x.val), getfield(s, name))
@doc raw"""
Zero the cotangent of stratum `k`'s outputs after a joined history's `o′`
times, as those outputs are overwritten and pass no cotangent on.
"""
function _scan_zero!(ȳ, k, S, o′)
    o = _offset(o′)
    @inbounds for j in (o * S + k):S:length(ȳ)
        ȳ[j] = zero(eltype(ȳ))
    end
    return nothing
end

@doc raw"""
The mirrors of the operator and its arguments, assembled from the leaves'
mirrors `ms` along the leaf paths of `X` as `_ezs` builds them, with
`nothing` for one whose leaves are all `Const`.
"""
@generated function _assemble(::Type{X}, ::Type{A}, ms::Tuple) where {X, A}
    k = Ref(0)
    function build(T)
        _is_leaf(T) && return :(ms[$(k[] += 1)])
        T === Nothing && return :nothing
        parts = [build(fieldtype(T, i)) for i in 1:fieldcount(T)]
        T <: Tuple && return :(($(parts...),))
        return :(NamedTuple{$(fieldnames(T))}(($(parts...),)))
    end
    tops = map(fieldtypes(X)) do T
        n = length(_leaf_paths(T))
        consts = all(i -> fieldtype(A, k[] + i) <: Const, 1:n)
        consts ? (k[] += n; :nothing) : build(T)
    end
    return :(($(tops...),))
end

@doc raw"""
Whether `ow`, one flag per leaf, marks a leaf of the operator's input, the
second argument.
"""
@generated function _input_overwritten(::Type{X}, ow::Tuple) where {X}
    idx = findall(p -> first(p) == 2, _leaf_paths(X))
    isempty(idx) && return false
    return foldl((a, b) -> :($a || $b), (:(ow[$i]) for i in idx))
end

# The forward pass runs on the copies and the reverse pass rebuilds the
# operator from them, so it reads the values the call ran on even when later
# code overwrites the operator's arrays. `Enzyme`'s overwritten marks do not
# cover this: they mark a `Diagonal` whose array is written after the call
# as kept, so every array is copied, once per call; against a gradient's
# cost this measures at most about 1 µs, on a small, cheap coupling.
@doc raw"""
The leaves' values `vals` with a copy of each of the operator's float
arrays.
"""
@generated function _kept_operator(::Type{X}, vals::Tuple) where {X}
    keep(i, p) = first(p) == 1 ? :(_kept_leaf(vals[$i])) : :(vals[$i])
    return :(($(map(keep, eachindex(_leaf_paths(X)), _leaf_paths(X))...),))
end
# The operator is rebuilt field by field. A leaf kept as it is is not
# protected against a later overwrite; nor are the arrays inside a mutable
# struct or an abstractly typed field, which are leaves of their own.
@doc raw"""
A copy of the leaf `x` of the same type, or `x` itself where its copy would
have another type.
"""
_kept_leaf(x) = x
_kept_leaf(x::AbstractArray{<:AbstractFloat}) = _same_type(x, _kept_array(x))
@doc raw"""
`y` where it has the type of `x`, else `x`.
"""
_same_type(x, y) = y isa typeof(x) ? y : x
@doc raw"""
A copy of the array `x`, with a view, reshape, transpose, adjoint or
`Diagonal` rebuilt around a copy of what it wraps.
"""
_kept_array(x::AbstractArray) = copy(x)
_kept_array(x::SubArray) = view(_kept_array(parent(x)), parentindices(x)...)
function _kept_array(x::Base.ReshapedArray)
    return Base.ReshapedArray(_kept_array(parent(x)), size(x), x.mi)
end
_kept_array(x::Transpose) = transpose(_kept_array(parent(x)))
_kept_array(x::Adjoint) = adjoint(_kept_array(parent(x)))
_kept_array(x::Diagonal) = Diagonal(_kept_array(x.diag))

# The primal and shadow are typed by the return annotation, which is the
# inferred return type of `_ADLeaves` and may be abstract.
function EnzymeRules.augmented_primal(
        config::EnzymeRules.RevConfig, ::Const{_ADLeaves{X}},
        ::Type{RA}, leaves::Vararg{Annotation, N}
    ) where {X, RA <: Annotation, N}
    EnzymeRules.width(config) == 1 ||
        throw(ArgumentError("batched Enzyme reverse mode is not supported"))
    VERSION < v"1.12" &&
        _warn_scalar_loss(fieldtype(X, 1), leaves, _any_active_float)
    vals = _kept_operator(X, _map_leaves(_val, leaves))
    args = _rebuild_leaves(X, vals)
    y, cache = _run_forward(args...)
    # A cache that holds the input keeps a copy of it when later code may
    # overwrite it.
    ow = _input_overwritten(X, Base.tail(EnzymeRules.overwritten(config)))
    cache = _keep_inputs(cache, ow)
    dy, cache = EnzymeRules.needs_shadow(config) ? _shadow_of(first(args), y, cache) :
        (nothing, cache)
    ret = EnzymeRules.needs_primal(config) ? y : nothing
    R = eltype(RA)
    P = EnzymeRules.needs_primal(config) ? R : Nothing
    D = EnzymeRules.needs_shadow(config) ? R : Nothing
    tape = (cache, y, dy, vals)
    return EnzymeRules.AugmentedReturn{P, D, typeof(tape)}(ret, dy, tape)
end

function EnzymeRules.reverse(
        config::EnzymeRules.RevConfig, ::Const{_ADLeaves{X}}, ::Type{<:Annotation},
        tape, leaves::Vararg{Annotation, N}
    ) where {X, N}
    cache, y, dy, vals = tape
    # An unused output still owes each `Active` leaf a zero cotangent.
    dy === nothing && return _map_leaves(l -> _ez_ret(l, nothing), leaves)
    if EnzymeRules.runtime_activity(config)
        # The inferred mirrors save most on a single series, whose setup is
        # much of its gradient; elsewhere they cost more to compile than they
        # save, so other outputs keep the checked mode.
        y isa AbstractVector ||
            return _reverse_leaves(_Shared(), X, cache, y, dy, leaves, vals)
        _any_shares(leaves) && return _reverse_shared(X, cache, y, dy, leaves, vals)
    end
    return _reverse_leaves(_Distinct(), X, cache, y, dy, leaves, vals)
end
# A shared shadow is found only at run time. Its return type is the same as
# the distinct one's: an `Active` leaf's cotangent has its value's type and
# every other leaf returns `nothing`.
@doc raw"""
The reverse pass in the `_Shared` mode, hidden from inference by
`invokelatest` so it is compiled only for calls that take it.
"""
@noinline function _reverse_shared(::Type{X}, cache, y, dy, leaves, vals) where {X}
    ret = Base.invokelatest(_reverse_leaves, _Shared(), X, cache, y, dy, leaves, vals)
    return ret::_rets(typeof(leaves))
end
@doc raw"""
The type of the cotangents the reverse pass returns for leaves annotated
as `L`.
"""
@generated function _rets(::Type{L}) where {L <: Tuple}
    return Tuple{(A <: Active ? A.parameters[1] : Nothing for A in L.parameters)...}
end
@doc raw"""
The output's shadow, sharing the reverse pass's buffer where it can.
"""
function _shadow_of(op, y, cache)
    dy, c = _shared_shadow(op, y, cache)
    return dy === nothing ? (Enzyme.make_zero(y), c) : (dy, c)
end
# Inlined into the rule, it ran slower on a coupled run with a modifier.
@doc raw"""
Run the pullback, compiled on its own for the mirrors' types.
"""
@noinline _pullback_call(grads, op, cache) = _run_pullback!(grads, op, cache)
@doc raw"""
The cotangents of the rule's leaves by the reverse pass in mode `mode`, with
the operator rebuilt from the values the forward pass ran on (`vals`).
"""
function _reverse_leaves(mode, ::Type{X}, cache, y, dy, leaves, vals) where {X}
    lms = _map_leaves(a -> _ez(a, mode), leaves)
    ms = _assemble(X, typeof(leaves), lms)
    grads = (; piece = first(ms), y = _ezs(y, dy, mode), args = Base.tail(ms))
    _pullback_call(grads, _rebuild_leaves(X, vals)[1], cache)
    _foreach_leaves(_ez_writeback!, leaves, lms)
    return _map_leaves(_ez_ret, leaves, lms)
end

# A sparse route coupling's pressure `w = C z`, which plain AD reaches
# under `NoAdjoint` or when a route coupling has no `pullback!`. Plain
# Enzyme differentiates it correctly but slower than the coupling's own
# `pullback!`, which this rule runs, clearing `w̄` because the step
# overwrites `w`. `z` is a buffer the next route overwrites, so an active
# coupling keeps a copy.
const _SparseArg = Union{
    Const{<:SparseMatrixCSC}, Duplicated{<:SparseMatrixCSC},
    DuplicatedNoNeed{<:SparseMatrixCSC},
}
function EnzymeRules.augmented_primal(
        config::EnzymeRules.RevConfig, ::Const{typeof(_route_forward!)},
        ::Type{<:Annotation}, C::_SparseArg, w::Annotation, z::Annotation,
        τ::Annotation
    )
    EnzymeRules.width(config) == 1 ||
        throw(ArgumentError("batched Enzyme reverse mode is not supported"))
    _route_forward!(C.val, w.val, z.val, τ.val)
    tape = _active(C) ? copy(z.val) : nothing
    return EnzymeRules.AugmentedReturn(nothing, nothing, tape)
end
function EnzymeRules.reverse(
        ::EnzymeRules.RevConfig, ::Const{typeof(_route_forward!)},
        ::Type{<:Annotation}, tape, C::_SparseArg, w::Annotation, z::Annotation,
        τ::Annotation
    )
    _active(w) && _route_pullback!(C.val, _shadow(C), w.dval, z, tape)
    return (nothing, nothing, nothing, nothing)
end
@doc raw"""
Whether the annotated `x` is active: not `Const`, and with a shadow that is
not its primal, which is constant under runtime activity.
"""
_active(x::Const) = false
_active(x) = x.dval !== x.val
@doc raw"""
The shadow of the annotated coupling `C`, or `nothing` where it is not
active.
"""
_shadow(C::Const) = nothing
_shadow(C) = _active(C) ? C.dval : nothing
@doc raw"""
Pull the pressure cotangent `w̄` back through the coupling `K` into the
cotangents of `z` and of `K` (`K̄`, where wanted), then clear `w̄`; `z0` is
a kept copy of `z`, if any.
"""
function _route_pullback!(K, K̄, w̄, z, z0)
    if _active(z) || K̄ !== nothing
        z̄ = _active(z) ? z.dval : zero(z.val)
        piece = K̄ === nothing ? nothing : (; nzval = nonzeros(K̄))
        p = z0 === nothing ? z.val : z0
        pullback!((; piece, q = w̄, p = z̄), K, Pressure(), w̄, p, 1)
    end
    fill!(w̄, zero(eltype(w̄)))
    return nothing
end
end
