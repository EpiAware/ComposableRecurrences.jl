# == _Routes ==

# The kernel `Pairwise(K₁ => k₁, K₂ => k₂, ...)` builds: its routes' couplings
# and kernels, in route order.
struct _Routes{C <: Tuple, G <: Tuple}
    "Each route's coupling."
    couplings::C
    "Each route's kernel, lag 1 first."
    kernels::G
    function _Routes(
            ::_Checked, couplings::C, kernels::G
        ) where {C <: Tuple, G <: Tuple}
        length(couplings) == length(kernels) || throw(
            ArgumentError(
                "Pairwise has $(length(couplings)) couplings and " *
                    "$(length(kernels)) kernels"
            )
        )
        isempty(couplings) &&
            throw(ArgumentError("Pairwise needs at least one route"))
        foreach(_check_coupling_shape, couplings)
        # Only a kernel takes `Primary()` indexing.
        _check_times(:coupling, couplings, nothing)
        foreach(_check_route_kernel, kernels)
        stored = map(_route_coupling, couplings)
        return new{typeof(stored), G}(stored, kernels)
    end
end

# A device sparse matrix is the exception: the GPUArrays extension stores
# it in the form its loop reads, as it does a recurrence's coupling.
@doc raw"""
Return route coupling `C` in the form it is stored, which is `C` itself unless a
method for its type says otherwise.
"""
_route_coupling(C) = C

function Pairwise(route::Pair, routes::Pair...)
    rs = (route, routes...)
    return _Routes(_Checked(), map(first, rs), map(last, rs))
end
function Pairwise(route, routes...)
    throw(
        ArgumentError(
            string(
                "Pairwise takes one S × S × L array, or routes as coupling => ",
                "kernel pairs; got ",
                join(map(_describe, (route, routes...)), ", ")
            )
        )
    )
end

# Printed as written.
function Base.show(io::IO, R::_Routes)
    show(io, Pairwise)
    print(io, "(")
    for (i, route) in enumerate(map(Pair, R.couplings, R.kernels))
        i > 1 && print(io, ", ")
        show(io, route)
    end
    print(io, ")")
    return nothing
end

# A rebuild from the fields skips the pairing.
function ConstructionBase.constructorof(::Type{<:_Routes})
    return (couplings, kernels) -> _Routes(_Checked(), couplings, kernels)
end

@doc raw"""
Check a route's kernel `g`, which may hold delays until the operator is built
with `lags`, and reject routes given as a kernel.
"""
function _check_route_kernel(g)
    _has_delays(typeof(g)) && return nothing
    _check_kernel_shape(g)
    return _check_from_lag_one(g)
end
function _check_route_kernel(::_Routes)
    throw(ArgumentError("a route's kernel cannot itself be routes"))
end

function _describe(R::_Routes)
    n = length(R.kernels)
    return string("Pairwise with ", n, n == 1 ? " route" : " routes")
end

_check_kernel_shape(::_Routes) = nothing
function _check_coupling_shape(R::_Routes)
    return _kernel_as_coupling_error(R, "Pairwise(C => k, ...)", "Pairwise")
end
function _check_pairwise_coupling(::_Routes, coupling)
    return _check_unit_coupling(
        coupling,
        "Pairwise routes hold each route's coupling, so the Recurrence coupling"
    )
end

# == Folding to a plain kernel ==

# One route is its kernel with its coupling, unless that kernel is pairwise;
# routes on `λ * I` with vector kernels sum into one kernel. Decided from the
# types.
function _fold(R::_Routes, J::UniformScaling{Bool})
    _check_pairwise_coupling(R, J)
    return _fold_routes(R.couplings, R.kernels, R, J)
end
@doc raw"""
Return the kernel and coupling that routes with couplings `Cs` and kernels `gs`
fold to, or `(R, J)` when they do not fold.
"""
_fold_routes(Cs, gs, R, J) = (R, J)
function _fold_routes(Cs::Tuple{Any}, gs::Tuple{Any}, R, J)
    return _fold_one(only(Cs), only(gs), R, J)
end
function _fold_routes(
        Cs::Tuple{UniformScaling}, gs::Tuple{AbstractVector}, R, J
    )
    return _fold_one(only(Cs), only(gs), R, J)
end
function _fold_routes(
        Cs::Tuple{Vararg{UniformScaling}}, gs::Tuple{Vararg{AbstractVector}},
        R, J
    )
    return _scaled_sum(Cs, gs), J
end
@doc raw"""
Return a lone route's kernel `g` and coupling `C`, or `(R, J)` when `g` is
itself pairwise.
"""
_fold_one(C, g, R, J) = (g, C)
_fold_one(C, g::_PairwiseKernel, R, J) = (R, J)

@doc raw"""
Return `Σ_r λ_r g_r` for scaled identity couplings `Cs` and vector kernels `gs`,
each kernel zero past its end.
"""
function _scaled_sum(Cs, gs)
    T = promote_type(map(C -> typeof(C.λ), Cs)..., map(eltype, gs)...)
    g = _zeros(first(gs), T, maximum(map(length, gs)))
    foreach((C, gr) -> view(g, eachindex(gr)) .+= C.λ .* gr, Cs, gs)
    return g
end

# == Checks and adjoint traits ==

_nlags(R::_Routes) = maximum(map(_nlags, R.kernels))

function _check_kernel_strata(R::_Routes, S)
    foreach(C -> _check_coupling(C, S), R.couplings)
    foreach(g -> _check_kernel_strata(g, S), R.kernels)
    return nothing
end

function _check_kernel_times(R::_Routes, stop)
    _check_times(:coupling, R.couplings, stop)
    foreach(g -> _check_kernel_times(g, stop), R.kernels)
    return nothing
end

function _check_primary_seed(R::_Routes, history, start)
    foreach(g -> _check_primary_seed(g, history, start), R.kernels)
    return nothing
end

# The rule covers the routes when it covers every route coupling, as for the
# coupling of a `Recurrence`.
function _kernel_adjoint(R::_Routes)
    return all(C -> _coupling_adjoint(C) !== :none, R.couplings)
end

# Routes reverse on the calling task, one route at a time: each route's
# coupling as a coupling's pressure does, and its kernel one stratum per
# kernel index. A fixed kernel's strata write only their own entries; a
# route coupling must be a matrix on the device.
function _device_ready(r::Recurrence{<:_Routes})
    R = r.kernel
    return _device_coupling(r.coupling) && _device_routes(R.couplings) &&
        _device_route_kernels(R.kernels) && _device_modifiers(r.modifiers)
end
@doc raw"""
Return whether every route coupling in `Cs` is a matrix on the device.
"""
_device_routes(::Tuple{}) = true
function _device_routes(Cs::Tuple)
    C = first(Cs)
    return C isa AbstractMatrix && _on_gpu(C) && _device_routes(Base.tail(Cs))
end
@doc raw"""
Return whether every route kernel in `gs` is a fixed kernel.
"""
_device_route_kernels(::Tuple{}) = true
function _device_route_kernels(gs::Tuple)
    return first(gs) isa _FixedKernel && _device_route_kernels(Base.tail(gs))
end

# The plain-AD note names the route couplings the rule cannot use.
function _no_adjoint_kernel(R::_Routes)
    return Tuple(
        _part_why(C) for C in R.couplings if _coupling_adjoint(C) === :none
    )
end

# == Forward pass ==

# Each route's kernel oldest first, with its length and work vectors.
struct _RouteKernels{C <: Tuple, G <: Tuple, L <: Tuple, W}
    couplings::C
    kernels::G
    lags::L
    z::W
    w::W
end
function _run_kernel(::Type{Tp}, R::_Routes, h, S) where {Tp}
    return _RouteKernels(
        R.couplings, map(_oldest_first, R.kernels), map(_nlags, R.kernels),
        _zeros(h, Tp, S), _zeros(h, Tp, S)
    )
end

function _kwork(k::_RouteKernels, S, L)
    return sum(map((g, Lr) -> _kwork(g, S, Lr) + S, k.kernels, k.lags))
end

# The routes mix strata, so the strata do not run on their own.
_independent(::_PointwiseCoupling, ::_RouteKernels, ::Tuple, rec, H) = false

# The routes' pressure fills `p` before each step, under coupling `I`. Route
# `r` reads buffer rows `t + L - L_r` to `t + L - 1`.
function _prepare!(ex, p, q, C::UniformScaling, k::_RouteKernels, H, t, τ, L)
    fill!(p, zero(eltype(p)))
    _routes_pressure!(
        ex, p, k.z, k.w, k.couplings, k.kernels, k.lags, H, t, τ, L
    )
    return nothing
end
function _pressure_at(C::UniformScaling, k::_RouteKernels, p, q, H, t, τ, L, a)
    return p[a], C.λ * p[a]
end
@doc raw"""
Add each route's coupled pressure at step `t` to `p`, with `z` and `w` as work
vectors.
"""
function _routes_pressure!(
        ex, p, z, w, ::Tuple{}, ::Tuple{}, ::Tuple{}, H, t, τ, L
    )
    return nothing
end
# Its own function so an AD backend can give it a rule.
@doc raw"""
Write into `w` the pressure that route coupling `C` gives from the route's
kernel pressure `z`.
"""
_route_forward!(C, w, z, τ) = forward!(C, Pressure(), w, z, τ)
function _routes_pressure!(
        ex, p, z, w, Cs::Tuple, gs::Tuple, Ls::Tuple, H, t, τ, L
    )
    Lr = first(Ls)
    _kernel_pressure!(ex, z, first(gs), H, t + L - Lr, τ, Lr)
    _route_forward!(first(Cs), w, z, τ)
    p .+= w
    return _routes_pressure!(
        ex, p, z, w, Base.tail(Cs), Base.tail(gs), Base.tail(Ls), H, t, τ, L
    )
end

# == Reverse pass ==

@doc raw"""
Return each route's mirror from `x̄s`, or `nothing` for each route in `xs` when
no cotangent is carried.
"""
_route_mirrors(::Nothing, xs) = map(_ -> nothing, xs)
_route_mirrors(x̄s, xs) = x̄s

# Each route's kernel buffer and coupling buffers, made once per reverse
# pass so a step allocates nothing.
struct _RouteBuffers{K <: Tuple, P <: Tuple}
    kernels::K
    pressures::P
end
function _kernel_buffer(ḡ, k::_RouteKernels, H, S, L)
    ḡs = _route_mirrors(cotangent(ḡ, :kernels), k.kernels)
    C̄s = _route_mirrors(cotangent(ḡ, :couplings), k.couplings)
    kbufs = map(ḡs, k.kernels, k.lags) do ḡr, g, Lr
        _kernel_buffer(ḡr, g, H, S, Lr)
    end
    pbufs = map(C̄s, k.couplings) do C̄, C
        _pressure_buffers(C̄, C, eltype(H))
    end
    return _RouteBuffers(kbufs, pbufs)
end

function _kernel_back!(kbuf, ḡ, k::_RouteKernels, p̄, H, H̄, t, τ, L)
    C̄s = _route_mirrors(cotangent(ḡ, :couplings), k.couplings)
    ḡs = _route_mirrors(cotangent(ḡ, :kernels), k.kernels)
    _routes_back!(
        kbuf.kernels, kbuf.pressures, ḡs, C̄s, k.couplings, k.kernels, k.lags,
        k.z, k.w, p̄, H, H̄, t, τ, L
    )
    return nothing
end
# The routes share `z` and `w` and mix strata, so their pullback runs on the
# calling task.
function _kernels_back!(accs, kbuf, k::_RouteKernels, p̄, H, H̄, t, τ, L)
    _kernel_back!(kbuf, _own(first(accs).ḡ), k, p̄, H, H̄, t, τ, L)
    return nothing
end
@doc raw"""
For each route, recompute its convolution `z`, send `p̄` back through its
coupling into `z̄`, then through its kernel into its buffer in `kbuf`.
"""
function _routes_back!(
        ::Tuple{}, pbufs, ḡs, C̄s, Cs, gs, Ls, z, z̄, p̄, H, H̄, t, τ, L
    )
    return nothing
end
function _routes_back!(
        kbuf::Tuple, pbufs, ḡs, C̄s, Cs, gs, Ls, z, z̄, p̄, H, H̄, t, τ, L
    )
    Lr, g = first(Ls), first(gs)
    tr = t + L - Lr
    _kernel_pressure!(Serial(), z, g, H, tr, τ, Lr)
    fill!(z̄, zero(eltype(z̄)))
    _pressure_back!(z̄, first(C̄s), first(Cs), p̄, z, τ, first(pbufs))
    _kernel_back!(first(kbuf), first(ḡs), g, z̄, H, H̄, tr, τ, Lr)
    return _routes_back!(
        Base.tail(kbuf), Base.tail(pbufs), Base.tail(ḡs), Base.tail(C̄s),
        Base.tail(Cs), Base.tail(gs), Base.tail(Ls), z, z̄, p̄, H, H̄, t, τ, L
    )
end

# Each route's buffer adds into its kernel's cotangent as that kernel reads it.
function _kernel_finish!(ḡ, kbuf::_RouteBuffers, k)
    kbufs = kbuf.kernels
    ḡs = _route_mirrors(cotangent(ḡ, :kernels), kbufs)
    foreach(_kernel_finish!, ḡs, kbufs, k.kernels)
    return nothing
end
