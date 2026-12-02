# Maps of a computed kernel along each cohort's lags: its increments, and
# its weights over their total. They fill and pull back with the other
# computed kernels (see `weights.jl` and `walk.jl`).

@doc raw"""
The increments of a computed kernel along its lags.

Inside a kernel `TimeVarying(Increments(x), Primary())`, the weight on lag
``l`` of cohort ``\tau`` in stratum ``k`` is

```math
w_{k,l}(\tau) = x_{k,l}(\tau) - x_{k,l-1}(\tau),
```

where ``x_{k,l}(\tau)`` is the weight of the kernel `TimeVarying(x,
Primary())`, and ``x`` before the kernel's first lag is zero.
On a cumulative distribution, such as `1 - Survival(hazard)`, it gives the
probability mass at each lag.
These masses sum to one less the survival through the last lag ``L - 1``,
the mass of the delays after it.
Two kernels sum to one over ``l = 0, \dots, L - 1``:
`Normalised(Increments(1 - Survival(hazard)))` divides each mass by the
sum, and `Increments(1 - c * Survival(hazard))`, with `c = [ones(L - 1);
0]`, puts the mass of the later delays on the last lag.

# Arguments
- `x`: the kernel to take the increments of, a [`Derived`](@ref), a
  [`ComposableRecurrences.Survival`](@ref) or another computed kernel, or a
  kernel's weights, `TimeVarying(K, Primary())`, as
  [`kernel_weights`](@ref ComposableRecurrences.kernel_weights) returns them.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
# The probability a delay with hazard `h` ends at each lag.
h = [0.2, 0.3, 0.4]
pmf = CR.Increments(1 - CR.Survival(h))
round.(CR.kernel_weights(TimeVarying(pmf, CR.Primary()), 1); digits = 3)

# output

3×1 Matrix{Float64}:
 0.2
 0.24
 0.224
```
"""
struct Increments{X}
    "The kernel to take the increments of."
    x::X
    function Increments(x::X) where {X}
        _check_lag_map(x)
        return new{X}(x)
    end
end

@doc raw"""
The weights of a computed kernel over their total across its lags.

Inside a kernel `TimeVarying(Normalised(x), Primary())`, the weight on lag
``l`` of cohort ``\tau`` in stratum ``k`` is

```math
w_{k,l}(\tau) = \frac{x_{k,l}(\tau)}{\max_\epsilon \sum_{j} x_{k,j}(\tau)},
```

where ``x_{k,l}(\tau)`` is the weight of the kernel `TimeVarying(x,
Primary())`, the sum runs over all of the kernel's lags, and a total that
is at most `eps` is replaced by `eps`, so a cohort whose weights are all
zero keeps weights of zero.
A total that is not finite is kept: a `NaN` total gives that cohort
weights of `NaN`, and an infinite one gives zero for its finite entries
and `NaN` for its infinite ones.
Every lag of each cohort enters its total, so for ``n`` cohorts and ``L``
lags a `TimeVarying(h)` argument needs the times up to ``n + L - 1`` in a
[`Convolution`](@ref) and ``n + L`` in a [`Recurrence`](@ref).

# Arguments
- `x`: the kernel to normalise, a [`Derived`](@ref), a
  [`ComposableRecurrences.Survival`](@ref) or another computed kernel, or a
  kernel's weights, `TimeVarying(K, Primary())`, as
  [`kernel_weights`](@ref ComposableRecurrences.kernel_weights) returns them.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
# The probability mass of a delay with hazard `h`, given that it ends by
# the last lag.
h = [0.2, 0.3, 0.4]
pmf = CR.Normalised(CR.Increments(1 - CR.Survival(h)))
round.(CR.kernel_weights(TimeVarying(pmf, CR.Primary()), 1); digits = 3)

# output

3×1 Matrix{Float64}:
 0.301
 0.361
 0.337
```
"""
struct Normalised{X}
    "The kernel to normalise."
    x::X
    function Normalised(x::X) where {X}
        _check_lag_map(x)
        return new{X}(x)
    end
end

const _LagMap = Union{Increments, Normalised}

# == A kernel's weights inside a lag map ==

# The weights of a kernel `TimeVarying(K, Primary())` held as an array: lag
# index by cohort (`L × n`), or stratum by lag index by cohort
# (`S × L × n`), as `kernel_weights` returns them. A lag map reads them as
# it reads a computed kernel's.
const _SharedTable = TimeVarying{Primary, <:AbstractMatrix{<:Number}}
const _StrataTable = TimeVarying{Primary, <:AbstractArray{<:Number, 3}}
const _KernelTable = Union{_SharedTable, _StrataTable}

@noinline function _check_lag_map(x)
    ok = x isa Union{Derived, Survival, _LagMap} ||
        x isa _KernelTable && _real_entries(x.x)
    ok || throw(
        ArgumentError(
            "a lag map takes a computed kernel (a Derived, a Survival, " *
                "Increments or Normalised) or a kernel's weights, " *
                "TimeVarying(K, Primary()); got $(_describe(x))"
        )
    )
    return nothing
end

_coef_lags(x::_KernelTable) = size(x.x, ndims(x.x) - 1)
_coef_strata(x::_KernelTable) = ndims(x.x) == 3 ? size(x.x, 1) : 0
_stratified_type(::Type{<:_StrataTable}) = true
function _check_kernel_args(x::_KernelTable)
    _require_one_based(x.x)
    return nothing
end
Base.@propagate_inbounds function _value(
        x::_SharedTable, sc, k, i, τ, l, b
    )
    return x.x[i, τ]
end
Base.@propagate_inbounds function _value(
        x::_StrataTable, sc, k, i, τ, l, b
    )
    return x.x[k, i, τ]
end
Base.@propagate_inbounds function _add_value!(
        x̄, x::_SharedTable, sc, v, k, i, τ, l, b
    )
    return add_cotangent!(cotangent(x̄, :x), v, i, τ)
end
Base.@propagate_inbounds function _add_value!(
        x̄, x::_StrataTable, sc, v, k, i, τ, l, b
    )
    return add_cotangent!(cotangent(x̄, :x), v, k, i, τ)
end

# == Increments of a kernel's weights held as a table ==

# Read in place, `F_i - F_{i-1}`, with the total `F_L` as the sum telescopes.
const _TableIncrements = Increments{<:_KernelTable}
const _TableMapped = Union{_TableIncrements, Normalised{<:_TableIncrements}}
_table_mapped(x) = x isa _TableMapped

_table_of(x::_TableIncrements) = x.x.x
_table_of(x::Normalised) = _table_of(x.x)
Base.@propagate_inbounds _table_entry(t::AbstractMatrix, k, i, τ) = t[i, τ]
Base.@propagate_inbounds _table_entry(t::AbstractArray{<:Any, 3}, k, i, τ) =
    t[k, i, τ]
# The scale of cohort `τ`'s increments and the slope of its total's floor.
function _table_scale(x::_TableIncrements, t, k, τ, L)
    return one(eltype(t)), zero(eltype(t))
end
function _table_scale(x::Normalised, t, k, τ, L)
    total = @inbounds _table_entry(t, k, L, τ)
    return inv(_safe_total(total)), _safe_slope(total)
end

# The table's mirror inside the mirror `x̄` of the kernel's lag maps.
_table_mirror(x̄, x::_TableIncrements) = cotangent(cotangent(x̄, :x), :x)
_table_mirror(x̄, x::Normalised) = _table_mirror(cotangent(x̄, :x), x.x)
Base.@propagate_inbounds _add_table!(t̄, ::AbstractMatrix, v, k, i, τ) =
    add_cotangent!(t̄, v, i, τ)
Base.@propagate_inbounds function _add_table!(
        t̄, ::AbstractArray{<:Any, 3}, v, k, i, τ
    )
    return add_cotangent!(t̄, v, k, i, τ)
end

# A table of one stratum's weights serves every stratum of the series; one
# with a stratum axis, each its own.
_table_groups(t::AbstractMatrix, ks) = Base.OneTo(1)
_table_groups(t::AbstractArray{<:Any, 3}, ks) = ks
_table_group(t::AbstractMatrix, ks, k0) = ks
_table_group(t::AbstractArray{<:Any, 3}, ks, k0) = k0:k0

# The increment on lag index `i > 1`.
Base.@propagate_inbounds function _table_step(t, k, i, τ)
    return _table_entry(t, k, i, τ) - _table_entry(t, k, i - 1, τ)
end

# `Σ_i u_i Ȳ[r + i, k]` over lag indices `i0:imax`, `u` the increments.
function _increments_dot(t, k0, τ, i0, imax, Ȳ, k, r)
    T = promote_type(eltype(t), eltype(Ȳ))
    acc = zero(T)
    i1 = max(i0, 2)
    i0 == 1 && (acc += @inbounds(_table_entry(t, k0, 1, τ) * Ȳ[r + 1, k]))
    @inbounds @simd for i in i1:imax
        acc += _table_step(t, k0, i, τ) * Ȳ[r + i, k]
    end
    return acc
end
# `Y[r + i, k] += u_i a` over lag indices `i0:imax`.
function _increments_axpy!(Y, k, r, t, k0, τ, i0, imax, a)
    i1 = max(i0, 2)
    i0 == 1 && @inbounds(Y[r + 1, k] += _table_entry(t, k0, 1, τ) * a)
    @inbounds @simd for i in i1:imax
        Y[r + i, k] += _table_step(t, k0, i, τ) * a
    end
    return Y
end

function _table_convolve!(Y, x, X, m, start)
    stop = start + size(Y, 1) - 1
    t = _table_of(x)
    L = size(t, ndims(t) - 1)
    ks = axes(Y, 2)
    cohorts = max(1, start - L + 1):_cohorts(X, m, stop)
    for k0 in _table_groups(t, ks), τ in cohorts
        imax, i0 = _imax(τ, L, 0, stop), max(1, start - τ + 1)
        imax < i0 && continue
        s = first(_table_scale(x, t, k0, τ, L))
        for k in _table_group(t, ks, k0)
            xk = @inbounds X[m + τ, k] * s
            _increments_axpy!(Y, k, τ - start, t, k0, τ, i0, imax, xk)
        end
    end
    return Y
end
# The kernel's mirror `c̄` back to the table's, then the reverse pass.
function _table_back_through!(X̄, Y, c̄, c, X, Ȳ, m, start)
    t̄ = _table_mirror(cotangent(c̄, :x), c.x)
    return _table_back!(X̄, Y, t̄, c.x, X, Ȳ, m, start)
end
# With `W̄_i = Σ_k x_k Ȳ[τ + i - start, k]`, the weights `s u_i` send
# `s (W̄_i - W̄_{i+1})` to `F_i` through the increments, and the total
# `F_L` takes `-slope s^2 Σ_i W̄_i u_i` besides.
function _table_back!(X̄, Y, t̄, x, X, Ȳ, m, start)
    stop = start + size(Ȳ, 1) - 1
    t = _table_of(x)
    T = promote_type(eltype(t), eltype(Ȳ))
    L = size(t, ndims(t) - 1)
    W̄ = zeros(T, L + 1)
    ks = axes(Ȳ, 2)
    rows = X̄ === nothing ? X : X̄
    cohorts = max(1, start - L + 1):_cohorts(rows, m, stop)
    for k0 in _table_groups(t, ks), τ in cohorts
        imax, i0 = _imax(τ, L, 0, stop), max(1, start - τ + 1)
        imax < i0 && continue
        s, slope = _table_scale(x, t, k0, τ, L)
        r = τ - start
        dsum = zero(T)
        for k in _table_group(t, ks, k0)
            xk = @inbounds X[m + τ, k]
            acc = _increments_dot(t, k0, τ, i0, imax, Ȳ, k, r)
            Y === nothing ||
                _increments_axpy!(Y, k, r, t, k0, τ, i0, imax, xk * s)
            X̄ === nothing || @inbounds(X̄[m + τ, k] += acc * s)
            t̄ === nothing && continue
            dsum += xk * acc
            @inbounds @simd for i in i0:imax
                W̄[i] += xk * Ȳ[r + i, k]
            end
        end
        t̄ === nothing && continue
        @inbounds for i in max(i0 - 1, 1):imax
            _add_table!(t̄, t, s * (W̄[i] - W̄[i + 1]), k0, i, τ)
        end
        x isa Normalised &&
            @inbounds(_add_table!(t̄, t, -slope * dsum * s^2, k0, L, τ))
        @inbounds for i in i0:imax
            W̄[i] = zero(T)
        end
    end
    return nothing
end

# == The maps along one cohort's lags ==

# A total at most `eps` is replaced by `eps`, and then has no slope. The
# floor is a `max` of the total, with no branch on its value.
_safe_total(t) = max(t, eps(typeof(t)))
_safe_slope(t) = ifelse(t > eps(typeof(t)), one(t), zero(t))

# The weights `w` of lags `1:n` from the values `u` of the kernel inside.
function _lag_map!(w, ::Increments, u, n)
    prev = zero(eltype(u))
    @inbounds for i in 1:n
        w[i] = u[i] - prev
        prev = u[i]
    end
    return w
end
function _lag_map!(w, ::Normalised, u, n)
    T = eltype(u)
    total = zero(T)
    @inbounds for i in 1:n
        total += u[i]
    end
    s = _safe_total(total)
    @inbounds for i in 1:n
        w[i] = u[i] / s
    end
    return w
end

# The cotangents `ū` of the values inside from those `w̄` of the weights;
# `ū` may be `w̄`.
function _lag_map_back!(ū, ::Increments, w̄, u, n)
    next = zero(eltype(w̄))
    @inbounds for i in n:-1:1
        wi = w̄[i]
        ū[i] = wi - next
        next = wi
    end
    return ū
end
function _lag_map_back!(ū, ::Normalised, w̄, u, n)
    T = eltype(u)
    total = zero(T)
    dot = zero(T)
    @inbounds for i in 1:n
        total += u[i]
        dot += w̄[i] * u[i]
    end
    s = _safe_total(total)
    c = _safe_slope(total) * dot / s^2
    @inbounds for i in 1:n
        ū[i] = w̄[i] / s - c
    end
    return ū
end
