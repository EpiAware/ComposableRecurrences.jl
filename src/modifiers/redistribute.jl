# == Redistribute ==

@doc raw"""
A modifier that moves a share of each [stratum](@ref PerStratum)'s value to
others through a movement matrix whose columns sum to one, so the total is
conserved:

```math
\begin{aligned}
s'_i &= \sum_{j \ne i} M_{t,ij}\, v_j, \\
v'_i &= M_{t,ii}\, v_i + s'_i = \sum_j M_{t,ij}\, v_j,
\end{aligned}
```

where ``v_i`` is the value entering the modifier at time ``t``, ``v'_i``
the value it passes on, ``M_{t,ij}`` the share of origin ``j``'s value
realised in destination ``i`` and ``s'_i`` the arrivals, kept as the state.
`Redistribute(K, ε)` builds ``M`` from a kernel ``K`` and an origin
intensity ``\varepsilon``, a share ``\varepsilon_q K_{pq}`` of origin
``q``'s value moving to ``p \ne q`` and the rest staying:

```math
M = I - \operatorname{diag}(\varepsilon \odot o)
    + K \operatorname{diag}(\varepsilon),
\qquad o_q = \sum_p K_{pq}.
```

The column sums are checked to within the square root of the machine
epsilon.

# Arguments
- `M`: the movement matrix, `M[p, q]` the share of origin `q` realised in
  destination `p`.
- `K`: in place of `M`, the `S × S` kernel matrix, `K[p, q]` the weight
  from origin `q` to `p`.
- `ε`: with `K`, the origin intensity: one value, a vector over origins, an
  origins × time matrix, `PerStratum` or `TimeVarying(PerStratum)` of
  these, or any other parameter, read at each step.

# Keyword Arguments
- `leak`: `false` (the default), or `true` to allow columns summing to less
  than one.
  It is the type parameter `L` of `Redistribute{L}`: pass a literal, or
  call `Redistribute{leak}(M)` for a flag read from a variable.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
movement = CR.Redistribute([0.0 0.3; 0.2 0.0], 0.1)
r = Recurrence([0.5, 0.5]; modifiers = (movement,))
y = r(fill(1.2, 2, 5); history = [1.0 1.0; 0.0 0.0])
round.(y; digits = 3)

# output

2×5 Matrix{Float64}:
 1.176  1.28  1.445  1.604  1.796
 0.024  0.04  0.067  0.095  0.131
```
"""
struct Redistribute{L, A}
    "The movement matrix, `M[p, q]` from origin `q` to destination `p`."
    M::A
    function Redistribute{L}(M::A) where {L, A}
        L isa Bool ||
            throw(ArgumentError("leak is true or false, got $(repr(L))"))
        _check_movement_shape(M)
        return new{L, A}(M)
    end
end
# A branch on a literal `leak` names the type parameter in each arm, so the
# call is inferred.
function Redistribute(M; leak::Bool = false)
    return leak ? Redistribute{true}(M) : Redistribute{false}(M)
end
# Julia 1.11 carries the literal `leak` through only with aggressive constant
# propagation.
Base.@constprop :aggressive function Redistribute(K, ε; leak::Bool = false)
    return Redistribute(_kernel_movement(K, ε); leak)
end
function ConstructionBase.constructorof(::Type{<:Redistribute{L}}) where {L}
    return Redistribute{L}
end

@doc raw"""
Check that the movement `M` is a square matrix, or a `TimeVarying` of an
`S × S × T` array.
"""
function _check_movement_shape(M::AbstractMatrix)
    size(M, 1) == size(M, 2) || throw(
        DimensionMismatch("M is $(size(M)), expected a square matrix")
    )
    return nothing
end
function _check_movement_shape(M::TimeVarying)
    _check_coupling_shape(M)
    size(M.x, 1) == size(M.x, 2) || throw(
        DimensionMismatch("M is $(size(M.x)), expected S × S × T")
    )
    return nothing
end
function _check_movement_shape(M)
    throw(
        ArgumentError(
            "M is an S × S matrix or TimeVarying of an S × S × T array, got " *
                _describe(M)
        )
    )
end

# The docstring of `Redistribute` gives the maths.
@doc raw"""
Return the movement of kernel `K` and intensity `ε`: a matrix for one
intensity or one per origin, and otherwise a `TimeVarying` `_Movement`.
"""
function _kernel_movement(K::AbstractMatrix, ε::Union{Real, AbstractVector})
    return _movement(K, _origins(ε))
end
function _kernel_movement(K::AbstractMatrix, ε::AbstractMatrix)
    return TimeVarying(_Movement(K, ε))
end
function _kernel_movement(K::AbstractMatrix, ε::PerStratum{<:AbstractVector})
    return _kernel_movement(K, ε.x)
end
function _kernel_movement(
        K::AbstractMatrix, ε::TimeVarying{<:Any, <:PerStratum{<:AbstractMatrix}}
    )
    return _kernel_movement(K, ε.x.x)
end
function _kernel_movement(K::AbstractMatrix, ε)
    return TimeVarying(_Movement(K, _check_param(:ε, ε)))
end
function _kernel_movement(K, ε)
    throw(
        ArgumentError(
            "Redistribute(K, ε) takes an S × S kernel matrix, got " *
                _describe(K)
        )
    )
end
@doc raw"""
Return the intensity `ε` as one value, or as a row with one per origin.
"""
_origins(ε::Real) = ε
_origins(ε::AbstractVector) = permutedims(ε)
@doc raw"""
Return the movement matrix `I ∘ (1 − o ∘ E) + K ∘ E` of kernel `K` and
intensities `E`, with `o` the column sums of `K`.
"""
function _movement(K, E)
    size(K, 1) == size(K, 2) || throw(
        DimensionMismatch("K is $(size(K)), expected a square matrix")
    )
    o = sum(K; dims = 1)
    return (axes(K, 1) .== permutedims(axes(K, 2))) .* (1 .- o .* E) .+ K .* E
end
@doc raw"""
Add the pullback of `_movement` for the cotangent `M̄` into `K̄` and `Ē`, and
return the cotangent of one intensity when `Ē` is `nothing`; a row of one
entry is broadcast over every origin, so it gathers every origin's
cotangent.
"""
function _movement_back!(K̄, Ē, M̄, K, E)
    e = zero(eltype(M̄))
    for q in axes(K, 2)
        Eq = _origin_at(E, q)
        d = M̄[q, q]
        o = zero(eltype(K))
        a = zero(eltype(M̄))
        for p in axes(K, 1)
            o += K[p, q]
            a += M̄[p, q] * K[p, q]
            K̄[p, q] += (M̄[p, q] - d) * Eq
        end
        ē = a - d * o
        Ē === nothing ? (e += ē) : (Ē[1, _origin_column(E, q)] += ē)
    end
    return e
end
@doc raw"""
Return origin `q`'s intensity in `E`.
"""
_origin_at(E::Real, q) = E
_origin_at(E::AbstractMatrix, q) = E[1, _origin_column(E, q)]
@doc raw"""
Return the column of the row `E` that holds origin `q`'s intensity.
"""
_origin_column(E, q) = size(E, 2) == 1 ? 1 : q

# Columns sum to one by construction. A struct, not an array, so the rules
# read its cotangent field by field; its loops beat building the `S × S × T`
# array on the primal and every AD backend (benchmark `materialised` arm).
struct _Movement{KT <: AbstractMatrix, ET}
    K::KT
    E::ET
    function _Movement(K::KT, E::ET) where {KT <: AbstractMatrix, ET}
        _check_movement_sizes(K, E)
        return new{KT, ET}(K, E)
    end
end
@doc raw"""
Check that kernel `K` is square and that an intensity matrix `E` is
origins × time; a parameter intensity's strata are checked where the run's
are known.
"""
@noinline function _check_movement_sizes(K, E::AbstractMatrix)
    size(K, 1) == size(K, 2) == size(E, 1) || throw(
        DimensionMismatch(
            "K is $(size(K)) and ε is $(size(E)); expected S × S and S × T"
        )
    )
    return nothing
end
@noinline function _check_movement_sizes(K, E)
    size(K, 1) == size(K, 2) || throw(
        DimensionMismatch("K is $(size(K)), expected a square matrix")
    )
    return nothing
end
@doc raw"""
Return the intensity `E` of origin `q` at time `t`.
"""
_intensity(E::AbstractMatrix, q, t) = E[q, t]
_intensity(E, q, t) = param(E, q, t)
@doc raw"""
Add `x` into the intensity's mirror `Ē` at origin `q` and time `t`.
"""
_add_intensity!(Ē, E::AbstractMatrix, x, q, t) = add_cotangent!(Ē, x, q, t)
_add_intensity!(Ē, E, x, q, t) = add_param!(Ē, E, x, q, t)
@doc raw"""
Check that an intensity matrix `E` has a column for time `t`.
"""
_check_time(E::AbstractMatrix, t) = checkbounds(E, :, t)
_check_time(E, t) = nothing
@doc raw"""
Return the number of times an intensity matrix `E` covers, or 1 for a
parameter.
"""
_ntimes(E::AbstractMatrix) = size(E, 2)
_ntimes(E) = 1
Base.size(m::_Movement) = (size(m.K, 1), size(m.K, 2), _ntimes(m.E))
Base.size(m::_Movement, d::Integer) = size(m)[d]
Base.ndims(::_Movement) = 3
@doc raw"""
Return the sum of column `b` of `K`.
"""
function _colsum(K, b)
    o = zero(eltype(K))
    for a in axes(K, 1)
        o += K[a, b]
    end
    return o
end
function Base.getindex(m::_Movement, p::Integer, q::Integer, t::Integer)
    e = _intensity(m.E, q, t)
    return (p == q) * (1 - e * _colsum(m.K, q)) + m.K[p, q] * e
end
_over_time(::_Movement) = true
_array(m::_Movement) = m
_extent(m::_Movement{<:AbstractMatrix, <:AbstractMatrix}) = size(m.E, 2)
_extent(m::_Movement) = nothing
# A movement covers the times its intensity does: an origins × time matrix
# its columns, a parameter whatever its own time-varying parts cover.
function _check_leaf(name, x::TimeVarying{Secondary, <:_Movement}, stop)
    E = x.x.E
    E isa AbstractMatrix && return _check_covers(name, size(E, 2), stop)
    return _check_times(name, E, stop)
end
_check_leaf(name, ::TimeVarying{Secondary, <:_Movement}, ::Nothing) = nothing
_check_coupling_shape(::TimeVarying{Secondary, <:_Movement}) = nothing
_check_columns(::_Movement, leak) = nothing
@doc raw"""
Return whether movement `M` moves nothing: with one stratum a movement of a
kernel and an intensity is the identity whatever their values
(`1 − ε o + K ε` with `o = K`), so neither has a gradient and the step
passes the value on with no arrivals.
"""
_stays(M) = false
_stays(M::TimeVarying{<:Any, <:_Movement}) = size(M.x.K, 1) == 1

# The step reads `M_t v = (1 − E_t ∘ o) ∘ v + K (E_t ∘ v)`, with each
# column's sum taken as the column is read.
function forward!(C::TimeVarying{Secondary, <:_Movement}, ::Pressure, q, p, t)
    (; K, E) = C.x
    _check_time(E, t)
    _check_pressure(K, q, p)
    fill!(q, zero(eltype(q)))
    for b in axes(K, 2)
        e = _intensity(E, b, t)
        w = e * p[b]
        o = zero(eltype(K))
        for a in axes(K, 1)
            q[a] += K[a, b] * w
            o += K[a, b]
        end
        q[b] += (1 - e * o) * p[b]
    end
    return nothing
end

# With `c = Kᵀ q̄`: `p̄ += E_t ∘ c + (1 − E_t ∘ o) ∘ q̄` and
# `Ē_t += p ∘ (c − o ∘ q̄)`; `K̄[a, b] += w_b (q̄_a − q̄_b)` with
# `w = E_t ∘ p`, the second term through the column sum.
function pullback!(
        grads, C::TimeVarying{Secondary, <:_Movement}, ::Pressure, q, p, t
    )
    X̄ = cotangent(grads.piece, :x)
    q̄, p̄ = grads.q, grads.p
    (; K, E) = C.x
    K̄, Ē = cotangent(X̄, :K), cotangent(X̄, :E)
    for b in axes(K, 2)
        c = zero(eltype(p̄))
        o = zero(eltype(K))
        e = _intensity(E, b, t)
        w = e * p[b]
        for a in axes(K, 1)
            c += K[a, b] * q̄[a]
            o += K[a, b]
            add_cotangent!(K̄, w * (q̄[a] - q̄[b]), a, b)
        end
        p̄[b] += e * c + (1 - e * o) * q̄[b]
        _add_intensity!(Ē, E, p[b] * (c - o * q̄[b]), b, t)
    end
    return nothing
end

@doc raw"""
Add `x` into entry `(a, b)` at `t` of the mirror `X̄` of a movement's array:
through `K`, `E` and, on the diagonal, the column sum of `K`.
"""
_add_movement_entry!(::Nothing, X::_Movement, x, a, b, t) = nothing
function _add_movement_entry!(X̄, X::_Movement, x, a, b, t)
    e = _intensity(X.E, b, t)
    K̄ = cotangent(X̄, :K)
    add_cotangent!(K̄, x * e, a, b)
    Ē = cotangent(X̄, :E)
    _add_intensity!(Ē, X.E, x * (X.K[a, b] - (a == b) * _colsum(X.K, b)), b, t)
    if a == b
        for r in axes(X.K, 1)
            add_cotangent!(K̄, -x * e, r, b)
        end
    end
    return nothing
end

# Redistribute over a movement of a kernel and an intensity in one pass:
# column `b` adds `K[:, b] w_b` to the arrivals, finds its sum, and sets
# `v[b]` to its own share `M_bb v_b`; the arrivals then join.
function forward!(
        m::Redistribute{<:Any, <:TimeVarying{Secondary, <:_Movement}}, ::Step,
        v, s, t
    )
    _stays(m.M) && return (fill!(s, zero(eltype(s))); nothing)
    (; K, E) = m.M.x
    _check_time(E, t)
    _check_pressure(K, s, v)
    # Every movement steps forward as kernels on a device, though only those
    # `_device_modifier` admits reverse there: a call that takes plain AD
    # runs this forward step on the device too, so it must not index from
    # the host.
    _on_gpu(v) && return _device_movement_step!(K, E, v, s, t)
    fill!(s, zero(eltype(s)))
    for b in axes(K, 2)
        e = _intensity(E, b, t)
        w = e * v[b]
        o = zero(eltype(K))
        for a in axes(K, 1)
            s[a] += K[a, b] * w
            o += K[a, b]
        end
        s[b] -= K[b, b] * w
        v[b] = (1 - e * o) * v[b] + K[b, b] * w
    end
    for a in eachindex(v, s)
        v[a] += s[a]
    end
    return nothing
end

@doc raw"""
Step the movement on a device: a thread per destination sums its arrivals
into `s`, then a second kernel updates `v`, as every arrival reads the old
`v`.
"""
function _device_movement_step!(K, E::AbstractMatrix, v, s, t)
    S = length(v)
    _each!(_movement_arrivals!, Serial(), v, S, typemax(Int), s, K, E, v, t)
    _each!(_movement_keep!, Serial(), v, S, typemax(Int), v, s, K, E, t)
    return nothing
end
@doc raw"""
Write into `s[a]` what destination `a` receives from the other origins.
"""
function _movement_arrivals!(a, s, K, E, v, t)
    acc = zero(eltype(s))
    @inbounds for b in axes(K, 2)
        b == a && continue
        acc += K[a, b] * (_intensity(E, b, t) * v[b])
    end
    @inbounds s[a] = acc
    return nothing
end
@doc raw"""
Set `v[a]` to the share of `v[a]` that destination `a` keeps plus its
arrivals `s[a]`.
"""
function _movement_keep!(a, v, s, K, E, t)
    e = _intensity(E, a, t)
    @inbounds v[a] = (1 - e * _colsum(K, a)) * v[a] + K[a, a] * (e * v[a]) +
        s[a]
    return nothing
end
# A parameter intensity can cost a pass over the strata per read, such as
# recent outputs read through a coupling, so a thread per origin reads it
# once per step into `e`, and the arrivals and the update read that.
function _device_movement_step!(K, E, v, s, t)
    S = length(v)
    e = similar(v)
    _each!(_movement_intensity!, Serial(), v, S, typemax(Int), e, E, t)
    _each!(_movement_arrivals!, Serial(), v, S, typemax(Int), s, K, e, v)
    _each!(_movement_keep!, Serial(), v, S, typemax(Int), v, s, K, e)
    return nothing
end
@doc raw"""
Write origin `b`'s intensity at time `t` into `e[b]`.
"""
function _movement_intensity!(b, e, E, t)
    @inbounds e[b] = _intensity(E, b, t)
    return nothing
end
function _movement_arrivals!(a, s, K, e::AbstractVector, v)
    acc = zero(eltype(s))
    @inbounds for b in axes(K, 2)
        b == a && continue
        acc += K[a, b] * (e[b] * v[b])
    end
    @inbounds s[a] = acc
    return nothing
end
function _movement_keep!(a, v, s, K, e::AbstractVector)
    @inbounds ea = e[a]
    @inbounds v[a] = (1 - ea * _colsum(K, a)) * v[a] + K[a, a] * (ea * v[a]) +
        s[a]
    return nothing
end

# The matrix is checked against the strata, and its columns, once per call,
# not on every step.
function _check_modifier_strata(m::Redistribute{L}, S) where {L}
    _check_coupling(m.M, S)
    _check_columns(_movement_array(m.M), L)
    _check_intensity_strata(m.M, S)
    return nothing
end
@doc raw"""
Check the parameter intensity of a movement `M` against `S` strata.
"""
_check_intensity_strata(M, S) = nothing
function _check_intensity_strata(M::TimeVarying{<:Any, <:_Movement}, S)
    E = M.x.E
    E isa AbstractMatrix || _check_param_strata(:ε, E, S)
    return nothing
end
# Checked with the other inputs, before a fresh or a resumed run.
@doc raw"""
Check, when the history `h` is on a device, that no modifier's moves are a
sparse matrix, as a step there reads the moves' entries in kernels.
"""
function _check_device_moves(h, modifiers)
    _on_gpu(h) && foreach(_device_moves, modifiers)
    return nothing
end
@doc raw"""
Throw for a sparse matrix among the moves of `x`, which a device cannot read.
"""
_device_moves(x) = nothing
_device_moves(m::Redistribute) = _device_moves(m.M)
function _device_moves(M::TimeVarying{<:Any, <:_Movement})
    _device_moves(M.x.K)
    _device_moves(M.x.E)
    return nothing
end
_device_moves(M::AbstractSparseMatrix) = _device_moves_error(M)
@doc raw"""
Throw the error for a sparse matrix `M` of moves on a device.
"""
@noinline function _device_moves_error(M)
    throw(
        ArgumentError(
            "Redistribute on device arrays cannot read a sparse matrix, got " *
                "$(_describe(M)); move a dense copy to the device"
        )
    )
end
@doc raw"""
Return the array of the movement `M`, unwrapping a `TimeVarying`.
"""
_movement_array(M::AbstractMatrix) = M
_movement_array(M::TimeVarying) = M.x
@doc raw"""
Check that every column of `A` sums to one, or to at most one when `leak`.
"""
function _check_columns(A, leak)
    tol = sqrt(eps(float(_primal_type(eltype(A)))))
    lo, hi = _column_sum_range(A)
    ok = leak ? hi <= 1 + tol : (abs(lo - 1) <= tol && abs(hi - 1) <= tol)
    ok || _columns_error(leak, lo, hi)
    return nothing
end
@doc raw"""
Throw the error for column sums ranging over `(lo, hi)`, which should be
one, or at most one when `leak`.
"""
@noinline function _columns_error(leak, lo, hi)
    hint = leak ? "" : " (or pass leak = true for columns that lose a share)"
    throw(
        ArgumentError(
            "every column of M must sum to " * (leak ? "at most one" : "one") *
                hint * "; the column sums range over $((lo, hi))"
        )
    )
end
@doc raw"""
Return the smallest and largest column sums over every column (and time),
but for any NaN sum, which passes (see `_meets`): one pass over a host
array, a reduction elsewhere; where every sum is NaN the range is one.
"""
_column_sum_range(A) = _range_but_nan(sum(A; dims = 1))
# A `Diagonal`'s column sums are its diagonal, read without indexing it.
_column_sum_range(A::Diagonal) = _range_but_nan(A.diag)
function _column_sum_range(A::Array)
    cs = CartesianIndices(Base.tail(axes(A)))
    T = float(typeof(_colsum(A, first(cs))))
    lo, hi = T(Inf), T(-Inf)
    for c in cs
        o = _colsum(A, c)
        isnan(o) && continue
        lo, hi = min(lo, o), max(hi, o)
    end
    return _nan_free_range(lo, hi)
end
# The closures capture values, not a type, so a device kernel takes them.
@doc raw"""
Return the smallest and largest entries of `s` but for any NaN, or
`(1, 1)` when every entry is NaN.
"""
function _range_but_nan(s)
    inf = float(eltype(s))(Inf)
    lo = mapreduce(x -> _unless_nan(x, inf), min, s)
    hi = mapreduce(x -> _unless_nan(x, -inf), max, s)
    return _nan_free_range(lo, hi)
end
@doc raw"""
Return `x` as the type of `y`, or `y` when `x` is NaN.
"""
_unless_nan(x, y) = isnan(x) ? y : oftype(y, x)
@doc raw"""
Return `(lo, hi)`, or a range of one when no entry set them.
"""
_nan_free_range(lo, hi) = lo > hi ? (one(lo), one(hi)) : (lo, hi)

# The product `s = M v`, then each stratum keeps its own share and the
# arrivals are what the others sent.
function forward!(m::Redistribute, ::Step, v, s, t)
    _stays(m.M) && return (fill!(s, zero(eltype(s))); nothing)
    forward!(m.M, Pressure(), s, v, t)
    S = length(eachindex(v, s))
    _each!(_redistribute_body!, Serial(), v, S, S, v, s, m.M, t)
    return nothing
end
@doc raw"""
Set `v[p]` to entry `p` of `s = M v`, and `s[p]` to that less stratum
`p`'s own share: its arrivals from the others.
"""
function _redistribute_body!(p, v, s, M, t)
    kept = _diag_at(M, p, t) * v[p]
    v[p] = s[p]
    s[p] -= kept
    return nothing
end
@doc raw"""
Return the diagonal entry `(p, p)` of `M` at time `t`.
"""
_diag_at(M::AbstractMatrix, p, t) = M[p, p]
_diag_at(M::TimeVarying, p, t) = M.x[p, p, t]

# With `q̄ = v̄′ + s̄′`: `v̄ = Mᵀ q̄ − diag(M) ∘ s̄′` and
# `M̄ = q̄ vᵀ − diag(s̄′ ∘ v)`, the coupling's transposed product.
function pullback!(grads, m::Redistribute, ::Step, v, s, t)
    M = m.M
    v̄, s̄ = grads.v, grads.s
    _stays(M) && return (fill!(s̄, zero(eltype(s̄))); nothing)
    M̄ = cotangent(grads.piece, :M)
    # Only the moves `_device_modifier` admits reverse on a device.
    _on_gpu(v) && _device_modifier(m) &&
        return _device_redistribute_back!(M̄, M, v̄, s̄, v, t)
    for p in eachindex(v, v̄, s̄)
        _redistribute_back_body!(p, M̄, M, v̄, s̄, v, t)
    end
    pullback!((; piece = M̄, q = s̄, p = v̄), M, Pressure(), s̄, v, t)
    fill!(s̄, zero(eltype(s̄)))
    return nothing
end
@doc raw"""
Run the pullback of a `Redistribute` step on a device: a thread per
stratum takes the diagonal's share, then the coupling's products run as on
a device coupling.
"""
function _device_redistribute_back!(M̄, M, v̄, s̄, v, t)
    _each!(
        _redistribute_back_body!, Serial(), v, length(v), typemax(Int),
        M̄, M, v̄, s̄, v, t
    )
    pullback!((; piece = M̄, q = s̄, p = v̄), M, Pressure(), s̄, v, t)
    fill!(s̄, zero(eltype(s̄)))
    return nothing
end
@doc raw"""
Take stratum `p`'s share of the step's pullback through the diagonal of
`M` into `s̄`, `v̄` and `M̄`.
"""
function _redistribute_back_body!(p, M̄, M, v̄, s̄, v, t)
    @inbounds s̄p = s̄[p]
    @inbounds s̄[p] = v̄[p] + s̄p
    @inbounds v̄[p] = -_diag_at(M, p, t) * s̄p
    _add_diag!(M̄, M, -s̄p * v[p], p, t)
    return nothing
end
@doc raw"""
Add `x` into the mirror `M̄` at the diagonal entry `(p, p)` at time `t`.
"""
_add_diag!(M̄, M::AbstractMatrix, x, p, t) = _add_entry!(M̄, M, x, p, p)
function _add_diag!(M̄, M::TimeVarying, x, p, t)
    return add_cotangent!(cotangent(M̄, :x), x, p, p, t)
end
function _add_diag!(M̄, M::TimeVarying{<:Any, <:_Movement}, x, p, t)
    return _add_movement_entry!(cotangent(M̄, :x), M.x, x, p, p, t)
end

# The same over a movement, fused with its `Pressure` pullback so no entry
# of `M` is rebuilt from its column sum. It must agree with the general
# pullback above through `_add_movement_entry!` and that `Pressure` pullback.
function pullback!(
        grads, m::Redistribute{<:Any, <:TimeVarying{Secondary, <:_Movement}},
        ::Step, v, s, t
    )
    v̄, s̄ = grads.v, grads.s
    _stays(m.M) && return (fill!(s̄, zero(eltype(s̄))); nothing)
    (; K, E) = m.M.x
    X̄ = cotangent(cotangent(grads.piece, :M), :x)
    K̄, Ē = cotangent(X̄, :K), cotangent(X̄, :E)
    _on_gpu(v) && _device_modifier(m) &&
        return _device_movement_back!(K̄, Ē, K, E, v̄, s̄, v, t)
    # `v̄` holds `s̄′` until its column is done, which reads it for the
    # diagonal.
    for p in eachindex(v, v̄, s̄)
        _movement_swap!(p, v̄, s̄)
    end
    for b in axes(K, 2)
        e = _intensity(E, b, t)
        w = e * v[b]
        d = v̄[b]
        c = zero(eltype(v̄))
        o = zero(eltype(K))
        # The diagonal is read only when the state's cotangent asks for it.
        if iszero(d)
            for a in axes(K, 1)
                c += K[a, b] * s̄[a]
                o += K[a, b]
                add_cotangent!(K̄, w * (s̄[a] - s̄[b]), a, b)
            end
            v̄[b] = e * c + (1 - e * o) * s̄[b]
            ē = v[b] * (c - o * s̄[b])
        else
            xe = -d * v[b] * e
            for a in axes(K, 1)
                c += K[a, b] * s̄[a]
                o += K[a, b]
                add_cotangent!(K̄, w * (s̄[a] - s̄[b]) - xe, a, b)
            end
            add_cotangent!(K̄, xe, b, b)
            diag = -(1 - e * o + K[b, b] * e) * d
            v̄[b] = diag + e * c + (1 - e * o) * s̄[b]
            ē = v[b] * (c - o * s̄[b]) - d * v[b] * (K[b, b] - o)
        end
        _add_intensity!(Ē, E, ē, b, t)
    end
    fill!(s̄, zero(eltype(s̄)))
    return nothing
end

# The body is the host loop's second branch: with `d` zero it gives the
# first branch, so the device needs no `iszero(d)` check.
@doc raw"""
Run the fused pullback of a movement step on a device: per origin `b`, one
thread writes column `b` of `K̄`, `Ē[b, t]` and `v̄[b]`; every thread reads
`s̄`, so the swap runs first as its own kernel.
"""
function _device_movement_back!(K̄, Ē, K, E, v̄, s̄, v, t)
    S = length(v)
    _each!(_movement_swap!, Serial(), v, S, typemax(Int), v̄, s̄)
    _movement_back_origins!(K̄, Ē, K, E, v̄, s̄, v, t, S)
    fill!(s̄, zero(eltype(s̄)))
    return nothing
end
@doc raw"""
Run `_movement_back_body!` for each of the `S` origins on a device.
"""
function _movement_back_origins!(K̄, Ē, K, E::AbstractMatrix, v̄, s̄, v, t, S)
    _each!(
        _movement_back_body!, Serial(), v, S, typemax(Int),
        K̄, Ē, K, E, v̄, s̄, v, t
    )
    return nothing
end
# An intensity read from a parameter, such as a `Derived` of recent
# outputs, may add every origin's share into a cotangent they all share,
# such as a scale's. Blocks of origins add into stacked copies of those,
# while each origin still writes only its own column of the kernel's.
function _movement_back_origins!(K̄, Ē, K, E, v̄, s̄, v, t, S)
    slots = (; K̄ = _Owned(K̄), Ē = _param_slots(Ē, E))
    accs = _accumulators(Serial(), v, S, S, slots)
    _reduce_blocks!(_movement_back_blocks!, accs, S, K, E, v̄, s̄, v, t)
    _reduce!(accs)
    return nothing
end
@doc raw"""
Run `_movement_back_body!` for the origins `bs`, into the accumulators `acc`.
"""
function _movement_back_blocks!(bs, acc, K, E, v̄, s̄, v, t)
    (; K̄, Ē) = _unown(acc)
    for b in bs
        _movement_back_body!(b, K̄, Ē, K, E, v̄, s̄, v, t)
    end
    return nothing
end
@doc raw"""
Set `s̄[p]` to `v̄[p] + s̄[p]` and `v̄[p]` to the old `s̄[p]`, which `v̄`
holds until its column is done.
"""
function _movement_swap!(p, v̄, s̄)
    @inbounds d = s̄[p]
    @inbounds s̄[p] = v̄[p] + d
    @inbounds v̄[p] = d
    return nothing
end
@doc raw"""
Add origin `b`'s part of the fused movement pullback into `K̄`, `Ē` and
`v̄[b]`.
"""
function _movement_back_body!(b, K̄, Ē, K, E, v̄, s̄, v, t)
    e = _intensity(E, b, t)
    @inbounds w, d = e * v[b], v̄[b]
    c = zero(eltype(v̄))
    o = zero(eltype(K))
    xe = -d * w
    @inbounds for a in axes(K, 1)
        c += K[a, b] * s̄[a]
        o += K[a, b]
        add_cotangent!(K̄, w * (s̄[a] - s̄[b]) - xe, a, b)
    end
    add_cotangent!(K̄, xe, b, b)
    @inbounds diag = -(1 - e * o + K[b, b] * e) * d
    @inbounds v̄[b] = diag + e * c + (1 - e * o) * s̄[b]
    @inbounds ē = v[b] * (c - o * s̄[b]) - d * v[b] * (K[b, b] - o)
    _add_intensity!(Ē, E, ē, b, t)
    return nothing
end

@implements PieceInterface{(:nstate, :pullback)} Redistribute [
    Arguments(;
        piece = Redistribute([0.98 0.06; 0.02 0.94]),
        role = Step(), args = ([2.0, 3.0], [0.0, 0.0], 1)
    ),
]
