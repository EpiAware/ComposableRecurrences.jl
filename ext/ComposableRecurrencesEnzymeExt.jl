# Enzyme reverse-mode rule for every operator with a `pullback!`: one
# varargs `augmented_primal`/`reverse` pair on the internal entry point
# `_ADLeaves{X}()(leaves...)`, which takes each leaf of the operator and its
# arguments as its own annotated argument. The leaves' shadows are read into
# the mirrors `pullback!` accumulates into, assembled along the leaves' field
# paths; scalar cotangents are returned for `Active` leaves.
module ComposableRecurrencesEnzymeExt

using ComposableRecurrences: PerStratum, Pressure, Serial, pullback!, _ADLeaves,
    _Current, _call_late, _check_form, _check_from_lag_one, _check_lags,
    _check_nonnegative, _check_population, _check_unit, _checked_call,
    _conv_depth, _count_lags, _count_pullback, _recomputed,
    _check_movement_range, _check_parts, _check_secondary, _check_values,
    _convolve_masses!, _convolve_masses_back!, _current, _fft_convolve!,
    _fft_convolve_back!, _fft_convolve_terms!, _flat_groups, _is_leaf,
    _keep_inputs, _leaf_paths, _note_stopped, _plain_hook,
    _primal, _rebuild_leaves, _Rows, _rows_cotangent, _shadowed,
    _route_forward!, _run_forward, _run_pullback!, _scan!, _scan_back!,
    _shared_shadow, _start_times, _untraced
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

# The mirror of an annotated argument.
_ez(::Const, mode) = nothing
_ez(a::Active, mode) = _ezs(a.val, Enzyme.make_zero(a.val), mode)
_ez(a::Union{Duplicated, DuplicatedNoNeed}, mode) = _ezs(a.val, a.dval, mode)
_ez(a::MixedDuplicated, mode) = _ezs(a.val, a.dval[], mode)

# The mirror of primal `x` from its shadow `dx`.
_ezs(x::_IEEEFloat, dx, mode) = Ref(zero(x))
_ezs(::_Inert, dx, mode) = nothing
_ezs(::Union{AbstractString, Char, Type, Module, Ptr}, dx, mode) = nothing
_ezs(x::AbstractArray{<:_IEEEFloat}, dx::AbstractArray, mode) = _unshared(
    x, dx, mode
)
# A kernel's columns: each column's mirror from its own shadow.
function _ezs(
        x::AbstractVector{
            <:AbstractVector{<:_IEEEFloat},
        }, dx::AbstractVector, mode
    )
    return _unshared(x, map((a, b) -> _ezs(a, b, mode), x, dx), dx, mode)
end
# A shadow, or `nothing` where it is the primal in the `_Shared` mode. The
# mode is read here rather than in `_ezs`, whose methods for structured
# arrays it would make ambiguous.
_unshared(x, dx, ::_Shared) = dx === x ? nothing : dx
_unshared(x, dx, ::_Distinct) = (_distinct(x, dx); dx)
_unshared(x, m, dx, ::_Shared) = dx === x ? nothing : m
_unshared(x, m, dx, ::_Distinct) = (_distinct(x, dx); m)
# Without runtime activity no shadow is its primal; if one were, the pullback
# would write cotangents into the primal, so refuse instead.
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
# A state's rows of a buffer mirror as the same rows of the buffer's.
_ezs(x::_Rows, dx::_Rows, mode) = _rows_cotangent(
    x, _ezs(x.buffer, dx.buffer, mode)
)
_ezs(x::Union{Tuple, NamedTuple}, dx, mode) = map(
    (a, b) -> _ezs(a, b, mode), x, dx
)
function _ezs(x, dx, mode)
    names = fieldnames(typeof(x))
    return NamedTuple{names}(
        map(n -> _ezs(getfield(x, n), getfield(dx, n), mode), names)
    )
end

# Whether any argument's shadow is the same object as its value. Where none
# is, the mirrors need no `nothing` for a shared shadow, so their types infer.
_shares(::Union{Const, Active}) = false
_shares(a::Union{Duplicated, DuplicatedNoNeed}) = _sh(a.val, a.dval)
_shares(a::MixedDuplicated) = _sh(a.val, a.dval[])
_sh(x::AbstractArray{<:_IEEEFloat}, dx::AbstractArray) = dx === x
function _sh(
        x::AbstractVector{<:AbstractVector{<:_IEEEFloat}}, dx::AbstractVector
    )
    return dx === x || any(i -> _sh(x[i], dx[i]), eachindex(x, dx))
end
_sh(x::SparseMatrixCSC, dx::SparseMatrixCSC) = _sh(nonzeros(x), nonzeros(dx))
_sh(x::Diagonal, dx::Diagonal) = _sh(x.diag, dx.diag)
_sh(x::Union{Tuple, NamedTuple}, dx) = any(map(_sh, values(x), values(dx)))
_sh(
    ::Union{_IEEEFloat, _Inert, AbstractString, Char, Type, Module, Ptr}, dx
) = false
function _sh(x::T, dx) where {T}
    isstructtype(T) || return false
    return any(n -> _sh(getfield(x, n), getfield(dx, n)), fieldnames(T))
end
@generated function _any_shares(leaves::Tuple{Vararg{Any, N}}) where {N}
    return Expr(:||, false, (:(_shares(leaves[$i])) for i in 1:N)...)
end

# Whether a mirror holds a nonzero scalar cotangent.
_hasscalar(m::Base.RefValue) = !iszero(m[])
_hasscalar(m::Union{Tuple, NamedTuple}) = any(_hasscalar, values(m))
_hasscalar(m) = false

# The returned cotangent of an `Active` argument: its scalar leaves rebuilt.
_ez_ret(a::Active, m) = _addback(Enzyme.make_zero(a.val), m)
_ez_ret(a, m) = nothing

# Scalar cotangents of a `MixedDuplicated` argument are written back into its
# shadow. A `Duplicated` immutable shadow cannot take them, so refuse rather
# than drop them.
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

# `map` and `foreach` over the rule's leaves, unrolled so that the result is
# concretely typed at any number of leaves: `map` over tuples of 32 or more
# entries returns a `Tuple` of unknown type, which Enzyme rejects as a
# rule's return, and `ntuple` infers each entry only while constant
# propagation reaches it. Each generator reads only the number of leaves,
# as inference does not expand one that reads an argument whose type is not
# concrete, and a leaf's mirror can be a `Union`.
@generated function _map_leaves(f, xs::Tuple{Vararg{Any, N}}) where {N}
    return :(($((:(f(xs[$i])) for i in 1:N)...),))
end
@generated function _map_leaves(
        f, xs::Tuple{Vararg{Any, N}}, ys::Tuple
    ) where {N}
    return :(($((:(f(xs[$i], ys[$i])) for i in 1:N)...),))
end
@generated function _foreach_leaves(
        f, xs::Tuple{Vararg{Any, N}}, ys::Tuple
    ) where {N}
    return Expr(
        :block, (:(f(xs[$i], ys[$i])) for i in 1:N)..., :(return nothing)
    )
end
_val(a) = a.val

_addback(dx, m) = m === nothing ? dx : _addback1(dx, m)
_addback1(dx::Real, m::Base.RefValue) = dx + m[]
_addback1(dx::AbstractArray, m) = dx
_addback1(dx::Union{Tuple, NamedTuple}, m) = map(_addback, dx, m)
# The shadow rebuilt with the same type and new scalar fields, bypassing
# constructors (which may check or convert their arguments).
function _addback1(dx::T, m) where {T}
    fs = Any[_addback(getfield(dx, n), getfield(m, n)) for n in fieldnames(T)]
    return ccall(
        :jl_new_structv, Any, (Any, Ptr{Any}, UInt32), T, fs, length(fs)
    )::T
end

# The plain-AD hook does nothing in forward mode. In reverse mode it says once
# why the call takes plain AD.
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
    _note_stopped(op.val, map(a -> a.val, args)...)
    return EnzymeRules.AugmentedReturn(nothing, nothing, nothing)
end
function EnzymeRules.reverse(
        ::EnzymeRules.RevConfig, ::Const{typeof(_plain_hook)}, ::Type,
        tape, op::Annotation, args::Vararg{Annotation, N}
    ) where {N}
    return map(
        a -> a isa Active ? Enzyme.make_zero(a.val) : nothing, (op, args...)
    )
end
# The `Recurrence` constructor's checks of its parts, which rebuild them
# with dual numbers and may log, are not differentiated.
EnzymeRules.inactive(::typeof(_check_parts), args...) = nothing
# Nor are a call's checks against its recurrence, which return only sizes.
EnzymeRules.inactive(::typeof(_checked_call), args...) = nothing
# Nor is a value found by a search, such as the root of `growth`, its vectors
# or the log scale of its sums: the steps after it carry the derivative.
EnzymeRules.inactive(::typeof(_recomputed), args...) = nothing
# Nor is the number of lags of a delay, an integer.
EnzymeRules.inactive(::typeof(_count_lags), args...) = nothing
# Nor is its check that only the kernel takes `Primary()` indexing.
EnzymeRules.inactive(::typeof(_check_secondary), args...) = nothing
# Nor is the `Depletion` constructor's check that its form has a step.
EnzymeRules.inactive(::typeof(_check_form), args...) = nothing
# Nor are the checks of a modifier's values and of a `Lags` kernel's lags, or
# the depth of those lags. On a GPU they copy from the device, which Enzyme
# cannot reverse.
EnzymeRules.inactive(::typeof(_check_population), args...) = nothing
EnzymeRules.inactive(::typeof(_check_nonnegative), args...) = nothing
EnzymeRules.inactive(::typeof(_check_unit), args...) = nothing
EnzymeRules.inactive(::typeof(_check_lags), args...) = nothing
EnzymeRules.inactive(::typeof(_check_from_lag_one), args...) = nothing
EnzymeRules.inactive(::typeof(_conv_depth), args...) = nothing
EnzymeRules.inactive(::typeof(_start_times), args...) = nothing
# Nor is the `Allocate` constructor's check and flattening of its groups.
EnzymeRules.inactive(::typeof(_flat_groups), args...) = nothing
# Nor are the checks of a piece's values, which return nothing.
function EnzymeRules.inactive(
        ::Union{typeof(_check_movement_range), typeof(_check_values)}, args...
    )
    return nothing
end

# The executor carries no derivative. Forward mode and plain reverse mode
# (a `NoAdjoint` route) do not differentiate tasks or the scoped value
# lookup, so a call they trace runs serially whatever executor is set. The
# reverse rule below runs its forward pass as primal code, so it uses the
# set executor.
EnzymeRules.inactive_type(::Type{_Current}) = true
# Code Enzyme traces reads `Serial()` (below), so it never makes the call for
# the other executors.
EnzymeRules.inactive(::typeof(_call_late), args...) = nothing
function EnzymeRules.forward(
        config::EnzymeRules.FwdConfig, ::Const{typeof(_current)}, ::Type{
            <:Const,
        }
    )
    return EnzymeRules.needs_primal(config) ? _Current(Serial()) : nothing
end
function EnzymeRules.augmented_primal(
        config::EnzymeRules.RevConfig, ::Const{typeof(_current)}, ::Type{
            <:Const,
        }
    )
    primal = EnzymeRules.needs_primal(config) ? _Current(Serial()) : nothing
    return EnzymeRules.AugmentedReturn(primal, nothing, nothing)
end
function EnzymeRules.reverse(
        ::EnzymeRules.RevConfig, ::Const{
            typeof(_current),
        }, ::Type{<:Const}, tape
    )
    return ()
end

# Code Enzyme traces is not run as primal code, so a convolution it traces
# takes the direct method, which it can differentiate.
# Enzyme skips these rules once the call has a constant argument, so they
# are kept as they are, with no arguments.
function EnzymeRules.forward(
        config::EnzymeRules.FwdConfig, ::Const{typeof(_untraced)}, ::Type{
            <:Const,
        }
    )
    return EnzymeRules.needs_primal(config) ? false : nothing
end
function EnzymeRules.augmented_primal(
        config::EnzymeRules.RevConfig, ::Const{typeof(_untraced)}, ::Type{
            <:Const,
        }
    )
    primal = EnzymeRules.needs_primal(config) ? false : nothing
    return EnzymeRules.AugmentedReturn(primal, nothing, nothing)
end
function EnzymeRules.reverse(
        ::EnzymeRules.RevConfig, ::Const{
            typeof(_untraced),
        }, ::Type{<:Const}, tape
    )
    return ()
end

# Traced code that reaches the transform (see the `_untraced` rules above)
# is differentiated by these rules, without tracing its FFTW calls. The lag
# sum `Y += c ⋆ X` is linear in the kernel `c` and in the input `X`, so its
# tangent is `Ẏ += ċ ⋆ X + c ⋆ Ẋ` and its reverse pass is the transform's
# own.

# The `i`th shadow of an argument, or `nothing` when it has none. Under
# runtime activity an inactive argument can come as its own shadow, which
# must neither carry a tangent nor take a cotangent; without it such a shadow
# is one like any other. An `Active` kernel (an immutable vector) has no
# shadow: its cotangent is returned instead.
_lane(config, ::Union{Const, Active}, i) = nothing
function _lane(config, a::Union{Duplicated, DuplicatedNoNeed}, i)
    return _live(config, a.dval, a.val)
end
function _lane(config, a::Union{BatchDuplicated, BatchDuplicatedNoNeed}, i)
    return _live(config, a.dval[i], a.val)
end
function _lane(config, a::Annotation, i)
    throw(
        ArgumentError(
            "the FFT convolution rules take a Const, Active, Duplicated or " *
                "BatchDuplicated argument; got $(nameof(typeof(a)))"
        )
    )
end
function _live(config, dv, v)
    return EnzymeRules.runtime_activity(config) && _aliases(dv, v) ? nothing :
        dv
end
_aliases(dv, v) = dv === v
_aliases(dv::PerStratum, v::PerStratum) = dv.x === v.x

# The shadow returned for the output buffer `Y`: zero if it is constant.
_out_shadow(Y::Const, w) = w == 1 ? zero(Y.val) : ntuple(_ -> zero(Y.val), w)
_out_shadow(Y, w) = Y.dval

# A mutable mirror of the kernel for its cotangent, and the cotangent of an
# `Active` kernel rebuilt from it in the kernel's own type.
_kernel_mirror(c::AbstractVector) = zeros(eltype(c), length(c))
_kernel_mirror(c::PerStratum) = PerStratum(zeros(eltype(c.x), size(c.x)))
_kernel_cotangent(c::AbstractVector, k̄) = convert(typeof(c), k̄)
_kernel_cotangent(c::PerStratum, k̄) = PerStratum(convert(typeof(c.x), k̄.x))

# The tangent of a lag sum `c ⋆ X` is `ċ ⋆ X + c ⋆ Ẋ`: its nonzero terms,
# taken and checked as one sum.
_tangent_terms(c, dX, dk, X) = ((c, dX), (dk, X))
_tangent_terms(c, ::Nothing, dk, X) = ((dk, X),)
_tangent_terms(c, dX, ::Nothing, X) = ((c, dX),)
_tangent_terms(c, ::Nothing, ::Nothing, X) = ()

# The trailing gain and add inputs only choose which sums the transform
# takes directly; the lag sums do not depend on them.
_vals(extra) = map(a -> a.val, extra)
_no_cotangent(a::Active) = zero(a.val)
_no_cotangent(a) = nothing

function EnzymeRules.forward(
        config::EnzymeRules.FwdConfig, ::Const{typeof(_fft_convolve!)},
        ::Type, Y::Annotation, kernel::Annotation, X::Annotation,
        m::Const, start::Const, extra::Vararg{Annotation, N}
    ) where {N}
    w = EnzymeRules.width(config)
    for i in 1:w
        dY, dk, dX = map(a -> _lane(config, a, i), (Y, kernel, X))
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
    tape = (deepcopy(kernel.val), copy(X.val))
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
    c, Xv = tape
    w = EnzymeRules.width(config)
    k̄s = kernel isa Active ? ntuple(_ -> _kernel_mirror(c), w) : nothing
    # The input cotangent of a constant input is not needed: one buffer
    # takes it for every lane.
    sink = nothing
    for i in 1:w
        Ȳ, X̄ = _lane(config, Y, i), _lane(config, X, i)
        k̄ = k̄s === nothing ? _lane(config, kernel, i) : k̄s[i]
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
    return (
        nothing, k̄, nothing, nothing, nothing, map(_no_cotangent, extra)...,
    )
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
    tape = (copy(a.val), copy(b.val))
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
    av, bv = tape
    for i in 1:EnzymeRules.width(config)
        c̄ = _lane(config, c, i)
        c̄ === nothing && continue
        _convolve_masses_back!(
            _lane(config, a, i), _lane(config, b, i), c̄, av, bv
        )
    end
    return (nothing, nothing, nothing)
end

# One stratum's one-lag scan (`_scan!`) takes its own rule, without the
# leaves and mirrors of the operators' rule; its reverse pass is the
# package's `_scan_back!`, which reads the outputs and the gain.
const _ScanOut = Annotation{<:Array{<:_IEEEFloat}}
function EnzymeRules.augmented_primal(
        config::EnzymeRules.RevConfig, ::Const{typeof(_scan!)},
        ::Type{<:Const}, y::_ScanOut, c::Annotation, gain::Annotation,
        add::Annotation, v::Annotation, τ0::Const, k::Const, S::Const
    )
    _scan!(y.val, c.val, gain.val, add.val, v.val, τ0.val, k.val, S.val)
    tape = (copy(y.val), copy(gain.val))
    return EnzymeRules.AugmentedReturn(nothing, nothing, tape)
end
function EnzymeRules.reverse(
        config::EnzymeRules.RevConfig, ::Const{typeof(_scan!)},
        ::Type{<:Const}, tape, y::_ScanOut, c::Annotation, gain::Annotation,
        add::Annotation, v::Annotation, τ0::Const, k::Const, S::Const
    )
    _count_pullback()
    yv, gv = tape
    w = EnzymeRules.width(config)
    sums = ntuple(Val(w)) do i
        ȳ = _lane(config, y, i)
        ȳ === nothing && return nothing
        out = _scan_back!(
            _scan_slots(config, gain, i), _scan_slots(config, add, i), ȳ, yv,
            c.val, gv, v.val, τ0.val, k.val, S.val
        )
        _scan_zero!(ȳ, k.val, S.val)
        return out
    end
    return (
        nothing, _scan_active(c, sums, :c̄), _scan_active(gain, sums, :ḡ),
        _scan_active(add, sums, :ā), _scan_active(v, sums, :v̄),
        nothing, nothing, nothing,
    )
end
# An array input's cotangent lane, or `nothing` for a scalar or a constant.
function _scan_slots(config, x::Annotation{<:AbstractArray}, i)
    return _lane(config, x, i)
end
_scan_slots(config, x::Annotation, i) = nothing
# The cotangent an `Active` scalar returns, one per lane past the first.
_scan_active(x::Annotation, sums, name) = nothing
_scan_active(x::Active, sums::Tuple{Any}, name) = _scan_sum(x, only(sums), name)
function _scan_active(x::Active, sums::Tuple, name)
    return map(s -> _scan_sum(x, s, name), sums)
end
_scan_sum(x, ::Nothing, name) = zero(x.val)
_scan_sum(x, s, name) = convert(typeof(x.val), getfield(s, name))
# The overwritten outputs of stratum `k` pass no cotangent on.
function _scan_zero!(ȳ, k, S)
    @inbounds for j in k:S:length(ȳ)
        ȳ[j] = zero(eltype(ȳ))
    end
    return nothing
end

# The mirrors of the operator and its arguments, assembled from the leaves'
# mirrors `ms` along the leaf paths of `X`, as `_ezs` builds them. An
# operator or argument whose leaves are all `Const` mirrors as `nothing`.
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

# Whether any leaf of the operator takes a cotangent.
@generated function _operator_active(::Type{X}, leaves::Tuple) where {X}
    idx = findall(p -> first(p) == 1, _leaf_paths(X))
    return Expr(:||, false, (:(_takes(leaves[$i])) for i in idx)...)
end
_takes(::Const) = false
_takes(a) = !_shares(a)

# Later code may overwrite an array before the reverse pass reads it.
# `Enzyme`'s overwritten marks can miss that, even for a plain vector, so
# every rule here copies what its reverse pass reads, once per call.

# The leaves' values with a copy of each of the operator's float arrays, and
# of those of a gain or add input given as a parameter. The forward pass runs
# on the copies and the reverse pass rebuilds the operator from them. The
# cache holds its own copy of an input that is an array; the reverse pass does
# not read a tuple of series or of states.
@generated function _kept_leaves(::Type{X}, vals::Tuple) where {X}
    function keep(i, p)
        T = fieldtype(X, first(p))
        given = first(p) > 1 && T <: Union{Tuple, AbstractArray}
        return given ? :(vals[$i]) : :(_kept_leaf(vals[$i]))
    end
    return :(($(map(keep, eachindex(_leaf_paths(X)), _leaf_paths(X))...),))
end
# A copy of the same type, as the operator is rebuilt field by field. An
# array is copied, and a view, reshape, transpose, adjoint or `Diagonal` is
# rebuilt around a copy of what it wraps, so the innermost array is copied.
# A leaf whose copy would have another type is kept as it is, and is not
# protected against a later overwrite; nor are the arrays inside a mutable
# struct or an abstractly typed field, which are leaves of their own.
_kept_leaf(x) = x
_kept_leaf(x::AbstractArray{<:AbstractFloat}) = _same_type(x, _kept_array(x))
_same_type(x, y) = y isa typeof(x) ? y : x
_kept_array(x::AbstractArray) = copy(x)
_kept_array(x::SubArray) = view(_kept_array(parent(x)), parentindices(x)...)
function _kept_array(x::Base.ReshapedArray)
    return Base.ReshapedArray(_kept_array(parent(x)), size(x), x.mi)
end
_kept_array(x::Transpose) = transpose(_kept_array(parent(x)))
_kept_array(x::Adjoint) = adjoint(_kept_array(parent(x)))
_kept_array(x::Diagonal) = Diagonal(_kept_array(x.diag))

# `_shadowed` gives a constant array a zero shadow of its own, so an operator
# holding it beside a fitted array is differentiated as a whole. Under runtime
# activity the shadow is the array itself, which marks it as constant.
_shadow_array(config, x::Annotation) = x.dval
function _shadow_array(config, x::Const)
    dx = EnzymeRules.runtime_activity(config) ? x.val :
        Enzyme.make_zero(x.val)
    W = EnzymeRules.width(config)
    return W == 1 ? dx : ntuple(Returns(dx), Val(W))
end
function EnzymeRules.forward(
        config::EnzymeRules.FwdConfig, ::Const{typeof(_shadowed)},
        ::Type{<:Annotation}, x::Annotation
    )
    P = EnzymeRules.needs_primal(config)
    EnzymeRules.needs_shadow(config) || return P ? x.val : nothing
    dx = _shadow_array(config, x)
    EnzymeRules.runtime_activity(config) || _check_tangents(x.val, dx)
    return P ? _with_shadow(x.val, dx) : dx
end
# In forward mode an array in a global that is not constant, passed by keyword
# to an operator in such a global, comes with itself as its tangent.
_check_tangents(x, dxs::Tuple) = foreach(dx -> _check_tangents(x, dx), dxs)
_check_tangents(x, dx) = dx === x ? _own_tangent_error() : nothing
@noinline function _own_tangent_error()
    throw(
        ArgumentError(
            "an array of a call is its own tangent, which would give a wrong " *
                "gradient. Enzyme's forward mode does this to a global that " *
                "is not `const` when it is passed by keyword: make it " *
                "`const`, pass it to the loss as an argument, or put the " *
                "code in a function. A direction equal to the array must be " *
                "a copy of it"
        )
    )
end
_with_shadow(y, dy) = Duplicated(y, dy)
_with_shadow(y, dys::Tuple) = BatchDuplicated(y, dys)
function EnzymeRules.augmented_primal(
        config::EnzymeRules.RevConfig, ::Const{typeof(_shadowed)},
        ::Type{<:Annotation}, x::Annotation
    )
    y = EnzymeRules.needs_primal(config) ? x.val : nothing
    dy = EnzymeRules.needs_shadow(config) ? _shadow_array(config, x) : nothing
    return EnzymeRules.AugmentedReturn(y, dy, nothing)
end
function EnzymeRules.reverse(
        ::EnzymeRules.RevConfig, ::Const{typeof(_shadowed)},
        ::Type{<:Annotation}, tape, x::Annotation
    )
    return (nothing,)
end

# The primal and shadow are typed by the return annotation, which is the
# inferred return type of `_ADLeaves` and may be abstract.
function EnzymeRules.augmented_primal(
        config::EnzymeRules.RevConfig, ::Const{_ADLeaves{X}},
        ::Type{RA}, leaves::Vararg{Annotation, N}
    ) where {X, RA <: Annotation, N}
    EnzymeRules.width(config) == 1 ||
        throw(ArgumentError("batched Enzyme reverse mode is not supported"))
    vals = _kept_leaves(X, _map_leaves(_val, leaves))
    args = _rebuild_leaves(X, vals)
    y, cache = _run_forward(args...)
    # The input a cache holds is read only for the operator's cotangent.
    _operator_active(X, leaves) && (cache = _keep_inputs(cache))
    dy, cache = EnzymeRules.needs_shadow(config) ? _shadow_of(
            first(args), y, cache
        ) :
        (nothing, cache)
    ret = EnzymeRules.needs_primal(config) ? y : nothing
    R = eltype(RA)
    P = EnzymeRules.needs_primal(config) ? R : Nothing
    D = EnzymeRules.needs_shadow(config) ? R : Nothing
    tape = (cache, y, dy, vals)
    return EnzymeRules.AugmentedReturn{P, D, typeof(tape)}(ret, dy, tape)
end

function EnzymeRules.reverse(
        config::EnzymeRules.RevConfig, ::Const{_ADLeaves{X}}, ::Type{
            <:Annotation,
        },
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
        _any_shares(leaves) && return _reverse_shared(
            X, cache, y, dy, leaves, vals
        )
    end
    return _reverse_leaves(_Distinct(), X, cache, y, dy, leaves, vals)
end
# A shared shadow is found only at run time. `invokelatest` hides the call
# from inference, so that reverse pass is compiled only for calls that take
# it, not for every call beside the distinct one. Its return type is the
# same: an `Active` leaf's cotangent has its value's type and every other
# leaf returns `nothing`.
@noinline function _reverse_shared(
        ::Type{X}, cache, y, dy, leaves, vals
    ) where {X}
    ret = Base.invokelatest(
        _reverse_leaves, _Shared(), X, cache, y, dy, leaves, vals
    )
    return ret::_rets(typeof(leaves))
end
@generated function _rets(::Type{L}) where {L <: Tuple}
    return Tuple{
        (A <: Active ? A.parameters[1] : Nothing for A in L.parameters)...,
    }
end
# The output's shadow, sharing the reverse pass's buffer where it can.
function _shadow_of(op, y, cache)
    dy, c = _shared_shadow(op, y, cache)
    return dy === nothing ? (Enzyme.make_zero(y), c) : (dy, c)
end
# The pullback compiled on its own for the mirrors' types: inlined into the
# rule, it ran slower on a coupled run with a modifier.
@noinline _pullback_call(grads, op, cache) = _run_pullback!(grads, op, cache)
# The operator is rebuilt from the values the forward pass ran on (`vals`).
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
# coupling keeps a copy, as every call does of the coupling's values.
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
    tape = (copy(nonzeros(C.val)), _active(C) ? copy(z.val) : nothing)
    return EnzymeRules.AugmentedReturn(nothing, nothing, tape)
end
function EnzymeRules.reverse(
        ::EnzymeRules.RevConfig, ::Const{typeof(_route_forward!)},
        ::Type{<:Annotation}, tape, C::_SparseArg, w::Annotation, z::Annotation,
        τ::Annotation
    )
    if _active(w)
        nz, z0 = tape
        (; m, n, colptr, rowval) = C.val
        K = SparseMatrixCSC(m, n, colptr, rowval, nz)
        _route_pullback!(K, _shadow(C), w.dval, z, z0)
    end
    return (nothing, nothing, nothing, nothing)
end
# A shadow that is its primal is constant under runtime activity.
_active(x::Const) = false
_active(x) = x.dval !== x.val
_shadow(C::Const) = nothing
_shadow(C) = _active(C) ? C.dval : nothing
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
