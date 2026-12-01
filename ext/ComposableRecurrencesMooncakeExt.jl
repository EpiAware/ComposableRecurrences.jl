# Mooncake reverse-mode rule for every operator with a `pullback!`: one
# primitive on the internal entry point `_ad(op, args...)`. Tangents are read
# into the mirrors `pullback!` accumulates into, and scalar cotangents are
# returned as rdata.
module ComposableRecurrencesMooncakeExt

using ADTypes: AutoMooncake
using ComposableRecurrences: ComposableRecurrences, Run, Serial, _Current, _ad,
    _ad_wide, _check_flow_parts, _check_form, _check_given, _check_nonnegative,
    _checked_call, _growth_root,
    _check_now, _check_parts, _check_pieces, _check_secondary, _check_unit,
    _convolve_masses, _convolve_masses_back!, _current,
    _fft_convolve!, _fft_convolve_back!, _fit, _flat_groups, _hooked_plain,
    _join_history, _pad_front,
    _movement, _movement_back!, _note_missing_duals, _plain_hook, _route, _run_forward,
    _run_pullback!, _Scan, _scan_rule, _stack_values, _start_times, _untraced
using LinearAlgebra: Adjoint, Transpose, axpy!
using Mooncake: Mooncake, CoDual, NoFData, NoRData, primal, tangent
using Random: Xoshiro

const _IEEEFloat = Union{Float16, Float32, Float64}
const _Inert = Union{
    Nothing, Integer, Symbol, AbstractArray{<:Integer},
    AbstractArray{<:AbstractArray{<:Integer}},
}

# The mirror of primal `x` from its fdata `dx`.
_mc(x::_IEEEFloat, dx) = Ref(zero(x))
_mc(x::_IEEEFloat, ::NoFData) = Ref(zero(x))
_mc(x::_IEEEFloat, ::Mooncake.FData) = Ref(zero(x))
_mc(::_Inert, dx) = nothing
_mc(::_Inert, ::NoFData) = nothing
_mc(::_Inert, ::Mooncake.FData) = nothing
_mc(x::Array{<:_IEEEFloat}, dx::Array) = dx
_mc(x::SubArray, dx::Mooncake.FData) = _view(_mc(parent(x), dx.data.parent), x)
function _mc(x::Base.ReshapedArray, dx::Mooncake.FData)
    return _reshape(_mc(parent(x), dx.data.parent), x)
end
# A transpose or adjoint mirrors its parent, wrapped the same way.
_mc(x::Transpose, dx::Mooncake.FData) = _wrap(transpose, _mc(parent(x), dx.data.parent))
_mc(x::Adjoint, dx::Mooncake.FData) = _wrap(adjoint, _mc(parent(x), dx.data.parent))
_mc(x::Union{Tuple, NamedTuple}, dx::Union{Tuple, NamedTuple}) = map(_mc, x, dx)
# A kernel's columns: each column's mirror from its own tangent. The fdata
# of an array of arrays holds each element's full tangent, which for a view
# is read as its fdata.
_mc(x::AbstractVector{<:AbstractVector{<:_IEEEFloat}}, dx::AbstractVector) = map(_mc, x, dx)
_mc(x::SubArray{<:_IEEEFloat}, dx::Mooncake.Tangent) = _mc(x, Mooncake.fdata(dx))
_mc(x::Union{Tuple, NamedTuple}, ::NoFData) = map(xi -> _mc(xi, NoFData()), x)
_mc(x, dx::Mooncake.FData) = _mc_struct(x, n -> getfield(dx.data, n))
_mc(x, ::NoFData) = _mc_struct(x, _ -> NoFData())
# Unrolled over the field names, so each field is read with a constant name
# and a struct whose fields differ in type builds its mirror without boxing.
@generated function _mc_struct(x, df)
    names = fieldnames(x)
    fs = [:(_mc(getfield(x, $(QuoteNode(n))), df($(QuoteNode(n))))) for n in names]
    return :(NamedTuple{$names}(($(fs...),)))
end
_view(::Nothing, x) = nothing
_view(p, x) = view(p, x.indices...)
_wrap(f, ::Nothing) = nothing
_wrap(f, p) = f(p)
_reshape(::Nothing, x) = nothing
_reshape(p, x) = reshape(p, size(x))

# The rdata of primal `x` from its mirror: only scalar leaves carry any.
function _rd(x, m)
    R = Mooncake.rdata_type(Mooncake.tangent_type(typeof(x)))
    R === NoRData && return NoRData()
    return _rd_nz(x, m)
end
_rd_nz(x::_IEEEFloat, m::Base.RefValue) = m[]
_rd_nz(x::Union{Tuple, NamedTuple}, m) = map(_rd, x, m)
@generated function _rd_nz(x, m)
    names = fieldnames(x)
    fs = [
        :(_rd(getfield(x, $(QuoteNode(n))), getfield(m, $(QuoteNode(n)))))
            for n in names
    ]
    return :(Mooncake.RData(NamedTuple{$names}(($(fs...),))))
end

# Plain Mooncake AD of a convolution: BLAS `axpy!` per lag, which Mooncake
# differentiates with one rule, instead of tracing the native loop.
Mooncake.@mooncake_overlay function ComposableRecurrences._axpy!(
        α::T, x::StridedVector{T}, y::StridedVector{T}
    ) where {T <: Union{Float32, Float64}}
    return axpy!(α, x, y)
end
Mooncake.@mooncake_overlay function ComposableRecurrences._axpy4!(
        α₀::T, α₁::T, α₂::T, α₃::T, x₀::StridedVector{T}, x₁::StridedVector{T},
        x₂::StridedVector{T}, x₃::StridedVector{T}, y::StridedVector{T}
    ) where {T <: Union{Float32, Float64}}
    axpy!(α₀, x₀, y)
    axpy!(α₁, x₁, y)
    axpy!(α₂, x₂, y)
    return axpy!(α₃, x₃, y)
end

# The `Recurrence` constructor's checks of its parts, which rebuild them
# with dual numbers and may log, are not differentiated.
Mooncake.@zero_derivative Mooncake.DefaultCtx Tuple{
    typeof(_check_parts), Any, Any, Tuple,
}
# Nor is the same check run by the call of an operator built before
# ForwardDiff was loaded.
Mooncake.@zero_derivative Mooncake.DefaultCtx Tuple{typeof(_check_now), Any}
# Nor are a call's checks against its recurrence, which return only sizes.
Mooncake.@zero_derivative Mooncake.DefaultCtx Tuple{
    typeof(_checked_call), Vararg,
}
# Nor is `growth_rate`'s root on primal values: its last Newton step carries
# the derivative.
Mooncake.@zero_derivative Mooncake.DefaultCtx Tuple{typeof(_growth_root), Any, Any}
# Nor is its check that only the kernel takes `Primary()` indexing.
Mooncake.@zero_derivative Mooncake.DefaultCtx Tuple{
    typeof(_check_secondary), Any, Tuple,
}
# Nor is the `Depletion` constructor's check that its form has a step: its
# method lookups carry no derivative, and traced they cost more than the
# rest of a short run's gradient.
Mooncake.@zero_derivative Mooncake.DefaultCtx Tuple{typeof(_check_form), Any}
# Nor are the `Flow` and `Depletion` constructors' other checks, which
# return nothing: a flow's ends, form and demand type, the values of a share
# and of the pools, the pools the pieces name and the pieces given. Traced,
# each flow's type takes a derived rule of its own.
Mooncake.@zero_derivative Mooncake.DefaultCtx Tuple{
    typeof(_check_flow_parts), Any, Any, Any, Any,
}
Mooncake.@zero_derivative Mooncake.DefaultCtx Tuple{
    typeof(_check_unit), Any, Any,
}
Mooncake.@zero_derivative Mooncake.DefaultCtx Tuple{
    typeof(_check_nonnegative), Any, Any,
}
Mooncake.@zero_derivative Mooncake.DefaultCtx Tuple{
    typeof(_check_pieces), Any, Any,
}
Mooncake.@zero_derivative Mooncake.DefaultCtx Tuple{typeof(_check_given), Any}
# Nor is the `Allocate` constructor's check and flattening of its groups,
# which handles only integers.
Mooncake.@zero_derivative Mooncake.DefaultCtx Tuple{typeof(_flat_groups), Any}
# Change points' starts are integers, so carry no derivative.
Mooncake.@zero_derivative Mooncake.DefaultCtx Tuple{typeof(_start_times), Any}

# Traced, each pair's read of a change point's value costs a closure call and
# a tangent per entry.
Mooncake.@is_primitive(
    Mooncake.DefaultCtx, Mooncake.ReverseMode,
    Tuple{typeof(_stack_values), Type{P}, typeof(last), Vector{Pair{Int, P}}} where {
        P <: _IEEEFloat,
    }
)
function Mooncake.rrule!!(
        ::CoDual{typeof(_stack_values)}, ::CoDual, ::CoDual{typeof(last)},
        ps::CoDual{Vector{Pair{Int, P}}}
    ) where {P <: _IEEEFloat}
    x, dx = primal(ps), tangent(ps)
    v = P[last(p) for p in x]
    dv = zero(v)
    function stack_values_pb(::NoRData)
        @inbounds for i in eachindex(dx)
            t = dx[i]
            dx[i] = typeof(t)((; first = t.fields.first, second = t.fields.second + dv[i]))
        end
        return NoRData(), NoRData(), NoRData(), NoRData()
    end
    return CoDual(v, dv), stack_values_pb
end
# The route a call takes, read from the sizes of its parts, carries no
# derivative either. Traced, its walk over a part's fields dispatches on
# each field's type, and for a field that is a view Julia 1.13 crashed
# compiling the derived rule.
Mooncake.@zero_derivative Mooncake.DefaultCtx Tuple{typeof(_fit), Vararg}
# The plain-AD hook carries no derivative.
Mooncake.@is_primitive Mooncake.DefaultCtx Tuple{typeof(_plain_hook), Vararg}
function Mooncake.frule!!(
        ::Mooncake.Dual{typeof(_plain_hook)}, args::Vararg{Mooncake.Dual, N}
    ) where {N}
    return Mooncake.zero_dual(nothing)
end
function Mooncake.rrule!!(
        f::CoDual{typeof(_plain_hook)}, op::CoDual, args::Vararg{CoDual, N}
    ) where {N}
    _note_missing_duals(primal(op))
    return Mooncake.zero_fcodual(nothing), Mooncake.NoPullback(f, op, args...)
end

# Reading the `EXECUTOR` scoped value walks task-local state Mooncake cannot
# differentiate, and the executor carries no derivative. Forward mode and
# plain reverse mode (a `NoAdjoint` route) do not differentiate tasks, so a
# call they trace runs serially whatever executor is set. The native rule
# above runs its forward pass as primal code, so it uses the set executor.
Mooncake.@is_primitive Mooncake.DefaultCtx Tuple{typeof(_current)}
function Mooncake.frule!!(::Mooncake.Dual{typeof(_current)})
    return Mooncake.zero_dual(_Current(Serial()))
end
function Mooncake.rrule!!(f::CoDual{typeof(_current)})
    return Mooncake.zero_fcodual(_Current(Serial())), Mooncake.NoPullback(f)
end

# Code Mooncake traces is not run as primal code, so a convolution it traces
# takes the direct method, which it can differentiate.
Mooncake.@is_primitive Mooncake.DefaultCtx Tuple{typeof(_untraced)}
function Mooncake.frule!!(::Mooncake.Dual{typeof(_untraced)})
    return Mooncake.zero_dual(false)
end
function Mooncake.rrule!!(f::CoDual{typeof(_untraced)})
    return Mooncake.zero_fcodual(false), Mooncake.NoPullback(f)
end
# The transforms are never reached from traced code, which `_untraced`
# sends to the direct method; as primitives, Mooncake does not derive rules
# through their FFTW calls.
const _FFTCall = Union{typeof(_fft_convolve!), typeof(_fft_convolve_back!)}
const _FFT_TRACED = "an FFT convolution was reached from AD-traced code"
Mooncake.@is_primitive Mooncake.DefaultCtx Tuple{_FFTCall, Vararg}
function Mooncake.frule!!(::Mooncake.Dual{<:_FFTCall}, args::Vararg{Any, N}) where {N}
    throw(ErrorException(_FFT_TRACED))
end
function Mooncake.rrule!!(::CoDual{<:_FFTCall}, args::Vararg{Any, N}) where {N}
    throw(ErrorException(_FFT_TRACED))
end

# Primitive so a chain of delays' convolution is not traced loop by loop.
# It takes vectors and views of them, whose mirrors `_mc` reads.
const _MassVector{P} = Union{
    Vector{P}, SubArray{P, 1, <:Array{P}},
    Base.ReshapedArray{P, 1, <:Union{Array{P}, SubArray{P, 1, <:Array{P}}}},
}
Mooncake.@is_primitive(
    Mooncake.DefaultCtx, Mooncake.ReverseMode,
    Tuple{typeof(_convolve_masses), A, B, Int} where {
        P <: _IEEEFloat, A <: _MassVector{P}, B <: _MassVector{P},
    }
)
function Mooncake.rrule!!(
        ::CoDual{typeof(_convolve_masses)}, a::CoDual{<:_MassVector{P}},
        b::CoDual{<:_MassVector{P}}, lags::CoDual{Int}
    ) where {P <: _IEEEFloat}
    pa, pb = primal(a), primal(b)
    c = _convolve_masses(pa, pb, primal(lags))
    c̄ = zero(c)
    function _convolve_masses_pullback(::NoRData)
        ā, b̄ = _mc(pa, tangent(a)), _mc(pb, tangent(b))
        _convolve_masses_back!(ā, b̄, c̄, pa, pb)
        return NoRData(), NoRData(), NoRData(), NoRData()
    end
    return CoDual(c, c̄), _convolve_masses_pullback
end

# Primitive so a joined history, or a trace padded over it, is not traced as
# a store per entry: each input's cotangent is its slice of the output's.
const _TimeArray{P} = Union{Vector{P}, Matrix{P}}
Mooncake.@is_primitive(
    Mooncake.DefaultCtx, Mooncake.ReverseMode,
    Tuple{typeof(_join_history), A, A} where {P <: _IEEEFloat, A <: _TimeArray{P}}
)
function Mooncake.rrule!!(
        ::CoDual{typeof(_join_history)}, x::CoDual{A}, y::CoDual{A}
    ) where {P <: _IEEEFloat, A <: _TimeArray{P}}
    px, py = primal(x), primal(y)
    out = _join_history(px, py)
    ō = zero(out)
    function _join_history_pullback(::NoRData)
        m, d = size(px, ndims(px)), ndims(out)
        tangent(x) .+= selectdim(ō, d, 1:m)
        tangent(y) .+= selectdim(ō, d, (m + 1):size(out, d))
        return NoRData(), NoRData(), NoRData()
    end
    return CoDual(out, ō), _join_history_pullback
end
Mooncake.@is_primitive(
    Mooncake.DefaultCtx, Mooncake.ReverseMode,
    Tuple{typeof(_pad_front), A, Int} where {P <: _IEEEFloat, A <: _TimeArray{P}}
)
function Mooncake.rrule!!(
        ::CoDual{typeof(_pad_front)}, x::CoDual{A}, m::CoDual{Int}
    ) where {P <: _IEEEFloat, A <: _TimeArray{P}}
    px = primal(x)
    out = _pad_front(px, primal(m))
    ō = zero(out)
    function _pad_front_pullback(::NoRData)
        d = ndims(out)
        tangent(x) .+= selectdim(ō, d, (primal(m) + 1):size(out, d))
        return NoRData(), NoRData(), NoRData()
    end
    return CoDual(out, ō), _pad_front_pullback
end

# Primitive so the movement `Redistribute(K, ε)` builds from a kernel is not
# traced as its `S × S` broadcasts, which cost a sizeable share of a
# gradient whose movement is built in the differentiated code. It takes a
# matrix kernel, or a reshape or view of one, and one intensity or a row of
# them over origins, which is a reshape when the intensities are a view.
const _KernelMatrix{P} = Union{
    Matrix{P}, SubArray{P, 2, <:Array{P}},
    Base.ReshapedArray{P, 2, <:Union{Array{P}, SubArray{P, 1, <:Array{P}}}},
}
Mooncake.@is_primitive(
    Mooncake.DefaultCtx, Mooncake.ReverseMode,
    Tuple{typeof(_movement), K, E} where {
        P <: _IEEEFloat, K <: _KernelMatrix{P}, E <: Union{P, _KernelMatrix{P}},
    }
)
function Mooncake.rrule!!(
        ::CoDual{typeof(_movement)}, K::CoDual{<:_KernelMatrix{P}},
        E::CoDual{<:Union{P, _KernelMatrix{P}}}
    ) where {P <: _IEEEFloat}
    pK, pE = primal(K), primal(E)
    M = _movement(pK, pE)
    M̄ = zero(M)
    function _movement_pullback(::NoRData)
        Ē = pE isa Real ? nothing : _mc(pE, tangent(E))
        e = _movement_back!(_mc(pK, tangent(K)), Ē, M̄, pK, pE)
        return NoRData(), NoRData(), pE isa Real ? e : NoRData()
    end
    return CoDual(M, M̄), _movement_pullback
end

Mooncake.@is_primitive(
    Mooncake.DefaultCtx, Mooncake.ReverseMode, Tuple{typeof(_ad), Vararg}
)

function Mooncake.rrule!!(::CoDual{typeof(_ad)}, args::Vararg{CoDual, N}) where {N}
    ps = map(primal, args)
    y, cache = _run_forward(ps...)
    # A scalar leaf in the output would carry rdata this rule drops.
    Mooncake.rdata_type(Mooncake.tangent_type(typeof(y))) === NoRData || throw(
        ArgumentError("an operator output with scalar float leaves is not supported")
    )
    ydual = _zero_output(y)
    return ydual, _ad_closure(args, ps, y, ydual, cache)
end
# The pullback, built behind a call that the cache's concrete type picks, so
# the closure holds a concrete cache rather than the union the forward run
# returns.
@noinline function _ad_closure(args, ps, y, ydual, cache)
    function _ad_pullback(::NoRData)
        ms = map(a -> _mc(primal(a), tangent(a)), args)
        grads = (; piece = first(ms), y = _mc(y, tangent(ydual)), args = Base.tail(ms))
        _run_pullback!(grads, first(ps), cache)
        return (NoRData(), map((a, m) -> _rd(primal(a), m), args, ms)...)
    end
    return _ad_pullback
end

# The output with a zero cotangent. A float array holds no other arrays, so
# `zero_fcodual`'s alias tracking has nothing to find, and on a short run
# it costs more than the zeroing.
_zero_output(y::Array{<:_IEEEFloat}) = CoDual(y, zero(y))
_zero_output(y) = Mooncake.zero_fcodual(y)

# The rule also covers a call whose local coupling derivative needs a
# second pass of dual numbers (25 to 48 strata and scalars). It beats plain
# AD there on Mooncake, at most 0.81 of its time for a dense coupling. On
# Enzyme it does only for a kernel long against the strata (1.58 at 26
# strata), so Enzyme takes it there alone (`_wide_rule`) and this extension
# makes `_ad_wide` a rule primitive.
Mooncake.@is_primitive(
    Mooncake.DefaultCtx, Mooncake.ReverseMode, Tuple{typeof(_ad_wide), Vararg}
)
function Mooncake.rrule!!(::CoDual{typeof(_ad_wide)}, args::Vararg{CoDual, N}) where {N}
    return Mooncake.rrule!!(Mooncake.zero_fcodual(_ad), args...)
end

# A one-lag scan's call is a primitive that takes the rule, where Enzyme
# keeps plain AD of the scan.
Mooncake.@is_primitive(
    Mooncake.DefaultCtx, Mooncake.ReverseMode, Tuple{typeof(_scan_rule), Vararg}
)
function Mooncake.rrule!!(
        ::CoDual{typeof(_scan_rule)}, kernel::CoDual, C::CoDual,
        args::Vararg{CoDual, N}
    ) where {N}
    op = _Scan(primal(kernel), primal(C))
    dop = _scan_fdata(op, tangent(kernel), tangent(C))
    f = Mooncake.zero_fcodual(_ad)
    y, pb = Mooncake.rrule!!(f, CoDual(op, dop), args...)
    return y, _ScanPullback(pb)
end
# The operator's fdata from its fields', which is `NoFData` when none has
# any.
function _scan_fdata(op, dk, dC)
    F = Mooncake.fdata_type(Mooncake.tangent_type(typeof(op)))
    F === NoFData && return NoFData()
    return F((; kernel = dk, coupling = dC))
end
# The operator's cotangents go back to its kernel and coupling.
struct _ScanPullback{P}
    pb::P
end
function (s::_ScanPullback)(ȳ)
    r̄ = s.pb(ȳ)
    k̄, C̄ = _scan_rdata(r̄[2])
    return (NoRData(), k̄, C̄, Base.tail(Base.tail(r̄))...)
end
_scan_rdata(::NoRData) = (NoRData(), NoRData())
_scan_rdata(op̄) = (op̄.data.kernel, op̄.data.coupling)

# `_fit` picks the route per call, so a rule Mooncake derived for `_route`
# would infer plain AD through the whole run even when no call takes it. As
# a primitive the route compiles the rule (`_ad_wide` is the rule here) and
# builds plain AD's rule the first time a call takes it.
Mooncake.@is_primitive(
    Mooncake.DefaultCtx, Mooncake.ReverseMode,
    Tuple{typeof(_route), Val{:rule}, Vararg}
)
function Mooncake.rrule!!(
        ::CoDual{typeof(_route)}, ::CoDual{Val{:rule}}, args::Vararg{CoDual, N}
    ) where {N}
    _fit(map(primal, args)...) === :none && return _plain_route(args...)
    y, pb = Mooncake.rrule!!(Mooncake.zero_fcodual(_ad), args...)
    return y, _RoutePullback(pb)
end
# The route's pullback: the rule's cotangents after one for the `Val`.
struct _RoutePullback{P}
    pb::P
end
function (r::_RoutePullback)(ȳ)
    r̄ = r.pb(ȳ)
    return (first(r̄), NoRData(), Base.tail(r̄)...)
end
# The output is typed as the rule route's, which inference folds, so the
# primitive's return type does not widen for the calls that take the rule.
function _plain_route(args::Vararg{CoDual, N}) where {N}
    rule = _plain_rule(map(primal, args)...)
    y, pb = rule(Mooncake.zero_fcodual(_hooked_plain), args...)
    return _as_rule_output(y, args...), _RoutePullback{Any}(pb)
end
function _as_rule_output(y, args::Vararg{CoDual, N}) where {N}
    R = Base.promote_op(_rule_route, map(typeof, args)...)
    return R isa DataType && R <: Tuple && isconcretetype(fieldtype(R, 1)) ?
        y::fieldtype(R, 1) : y
end
_rule_route(args...) = Mooncake.rrule!!(Mooncake.zero_fcodual(_ad), args...)
# Plain AD's rules, one per argument types, built at the world of the call
# that needs it, as Mooncake builds its lazy rules, and rebuilt when a call
# runs in a newer world. Like Mooncake's own rule caches it keeps an entry
# for each argument types that has taken this route.
const _PLAIN_RULES = Dict{Type, Tuple{UInt, Any}}()
const _PLAIN_RULES_LOCK = ReentrantLock()
function _plain_rule(ps::Vararg{Any, N}) where {N}
    world = Base.tls_world_age()
    return lock(_PLAIN_RULES_LOCK) do
        built = get(_PLAIN_RULES, typeof(ps), nothing)
        built !== nothing && first(built) == world && return last(built)
        interp = Mooncake.get_interpreter(Mooncake.ReverseMode, world)
        sig = Tuple{typeof(_hooked_plain), map(typeof, ps)...}
        rule = Mooncake.build_rrule(interp, sig; skip_world_age_check = true)
        _PLAIN_RULES[typeof(ps)] = (world, rule)
        return rule
    end
end

function ComposableRecurrences.test_adjoint(
        ::AutoMooncake, op, ::Run, args...; rng = Xoshiro(1), kwargs...
    )
    return Mooncake.TestUtils.test_rule(
        rng, _ad, op, args...; is_primitive = true, perf_flag = :none,
        unsafe_perturb = true, mode = Mooncake.ReverseMode, kwargs...
    )
end

end
