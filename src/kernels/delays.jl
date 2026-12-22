# == delay_masses ==

@doc raw"""
    delay_masses(k, lags; width = 1)

Return the masses of a delay `k` on lags `0` to `lags - 1`, lag 0 first, as a
vector of length `lags`:

```math
\big(p_0, p_1, \dots, p_{L-1}\big), \qquad
p_l = P\big(l \Delta \le D < (l + 1) \Delta\big),
```

where ``D`` is the delay in its own unit, ``\Delta`` = `width` is the width
of a lag in that unit and ``L`` = `lags`.
With the default `width = 1` a lag is one unit of the delay.
A delay on continuous time is censored with both windows one lag wide:
its primary event is uniform over one lag and ``D`` runs from the start of
that lag, so four masses with `width = 0.25` do not sum to the mass with
`width = 1`.
A [`Convolution`](@ref) kernel is this vector.
A [`Recurrence`](@ref) kernel starts at lag 1, so it is the vector without
``p_0``, and its sum ``\sum_{l=1}^{L-1} p_l`` scales the gain.
`lags` has no default: a kernel of delays without `lags` is an error, and
so is `lags` on a kernel with no delays.
Both operators pass `width` on, and `width` without `lags` is an error.
A width other than 1 suits a model whose [time unit](@ref time-units)
differs from the delay's unit, such as `width = 7` for weekly steps and
delays in days.

The method for a vector returns it as it is, whatever `lags` and `width`.
A package that owns a delay type adds a method for that type:

  - it returns an `AbstractVector` of length `lags`, lag 0 first;
  - it takes `width` as a keyword, defaulting to 1, and gives lag `l` the
    mass on ``[l \Delta, (l + 1) \Delta)``; the operators always pass it,
    so a method that serves `width = 1` only still takes the keyword;
  - it builds the masses from the delay's parameters with differentiable
    operations, so that gradients reach those parameters through the
    kernel;
  - it does not normalise the masses or fold the mass past `lags - 1` into
    the last lag, since where a delay is cut is the caller's choice.

A type with a method is a delay, whatever its supertype, so
`Recurrence(kernel; lags)` and `Convolution(kernel; lags)` take it.
An array of delays is read by its element type, so that type, or a
supertype of it, needs the method.

A delay on continuous time has masses only once a censoring choice turns it
into one on whole steps, so a method for it belongs with that choice.
A [package extension](@ref explanation-delays) adds one that double interval
censors the delay.
The CensoredDistributions extension reads an interval censored delay's CDF
once for each lag and takes the masses as the differences, an approach from
primarycensored and Jessica Cox's WrenOpt (JuliaBayes/Wren.jl).

# Arguments
- `k`: the delay, or a vector of masses.
- `lags`: the number of lags, from lag 0.

# Keyword Arguments
- `width`: the width of a lag in the delay's own unit; `1` by default.

# Examples
```jldoctest
using ComposableRecurrences
k = [0.2, 0.5, 0.3]
ComposableRecurrences.delay_masses(k, 3) === k

# output

true
```
"""
delay_masses(k::AbstractVector, lags; width = 1) = k

@doc raw"""
Return the masses of a chain of delays `ds`, each a delay or a vector of
masses: the first `lags` masses of their full linear convolution,

```math
(a \circledast b)_l = \sum_{j=0}^{l} a_j\, b_{l-j},
\qquad l = 0, \dots, L - 1.
```

Each delay's masses come from its own method, on lags `width` units wide.
A vector of masses is read as given, whatever its length and `width`, so
it must already be on lags of that width.

A chain of discretised delays and a
[sum of continuous delays discretised once](@ref time-units-chained) are
different models.

# Examples
```jldoctest
using ComposableRecurrences
a, b = [0.5, 0.5], [0.2, 0.8]
ComposableRecurrences.delay_masses((a, b), 3),
Convolution((a, b); lags = 4).kernel

# output

([0.1, 0.5, 0.4], [0.1, 0.5, 0.4, 0.0])
```
"""
function delay_masses(ds::Tuple{Any, Vararg{Any}}, lags; width = 1)
    return _chain_masses(map(d -> _link_masses(d, lags, width), ds), lags)
end

@doc raw"""
Return the masses of chain link `d`: a vector as it is, whatever its length, or
a delay's masses, checked to have `lags` entries.
"""
_link_masses(k::AbstractVector, lags, width) = k
_link_masses(d, lags, width) = _masses(d, (; lags, width), 0)

@doc raw"""
Return the first `lags` masses of the convolution of the masses `ms` of a
chain's links.
"""
_chain_masses(ms::Tuple{Any}, lags) = _cut(only(ms), lags)
function _chain_masses(ms::Tuple{Any, Any}, lags)
    return _convolve_masses(ms[1], ms[2], lags)
end
function _chain_masses(ms::Tuple, lags)
    m = _convolve_masses(ms[1], ms[2], lags)
    return _chain_masses((m, Base.tail(Base.tail(ms))...), lags)
end

@doc raw"""
Return the masses of `a` on lags `0` to `lags - 1`, with zeros past its end.
"""
function _cut(a, lags)
    i, n = firstindex(a), length(a)
    return map(l -> l < n ? a[i + l] : zero(eltype(a)), 0:(lags - 1))
end

# == Chained masses ==

@doc raw"""
Return the full linear convolution of `a` and `b` on lags `0` to `lags - 1`,
taking only the products of entries that both exist.
"""
function _convolve_masses(a, b, lags)
    c = zeros(promote_type(eltype(a), eltype(b)), lags)
    return _convolve_masses!(c, a, b)
end

# Floats take each entry of `a` times `b` in turn, which vectorises; other
# numbers, such as dual numbers, take each lag's sum in one accumulator,
# which keeps it out of memory.
@doc raw"""
Add the linear convolution of `a` and `b` on the lags of `c` into `c` and return
it.
"""
function _convolve_masses!(c::AbstractVector{<:_IEEEFloat}, a, b)
    i₀, j₀, k₀ = firstindex(a), firstindex(b), firstindex(c)
    L, nb = length(c), length(b)
    @inbounds for i in 0:(min(length(a), L) - 1)
        aᵢ = a[i₀ + i]
        @simd for j in 0:(min(nb, L - i) - 1)
            c[k₀ + i + j] += aᵢ * b[j₀ + j]
        end
    end
    return c
end
function _convolve_masses!(c, a, b)
    i₀, j₀, k₀ = firstindex(a), firstindex(b), firstindex(c)
    na, nb = length(a), length(b)
    @inbounds for l in 0:(length(c) - 1)
        s = c[k₀ + l]
        for m in max(0, l - nb + 1):min(l, na - 1)
            s += a[i₀ + m] * b[j₀ + l - m]
        end
        c[k₀ + l] = s
    end
    return c
end

@doc raw"""
Add the cotangents of `a` and `b` from the cotangent `c̄` of their convolution
into `ā` and `b̄`, either of which may be `nothing`, leaving `c̄` unchanged.
"""
function _convolve_masses_back!(ā, b̄, c̄, a, b)
    ā === nothing || _correlate_masses!(ā, c̄, b)
    b̄ === nothing || _correlate_masses!(b̄, c̄, a)
    return nothing
end
@doc raw"""
Add the correlation of the cotangent `c̄` with `y` into `x̄`, the cotangent of
the convolution's other factor, and return `x̄`.
"""
function _correlate_masses!(x̄, c̄, y)
    i₀, j₀, k₀ = firstindex(x̄), firstindex(y), firstindex(c̄)
    L, ny = length(c̄), length(y)
    @inbounds for i in 0:(min(length(x̄), L) - 1)
        s = zero(eltype(x̄))
        @simd for j in 0:(min(ny, L - i) - 1)
            s += c̄[k₀ + i + j] * y[j₀ + j]
        end
        x̄[i₀ + i] += s
    end
    return x̄
end

# == Delay kernels ==

@doc raw"""
Return the masses of continuous delay `d`, which an extension that makes the
censoring choice provides; until it loads, throw an error.
"""
_continuous_masses(d, lags; kwargs...) = _no_censoring(d)
@doc raw"""
Throw the error that continuous delay `d` has no masses on whole lags until a
censoring choice discretises it.
"""
@noinline function _no_censoring(d)
    throw(
        ArgumentError(
            "$(nameof(typeof(d))) has no masses on whole lags until a " *
                "censoring choice discretises it"
        )
    )
end

# It is read from the type so the branches fold, and a method added
# later invalidates them; an array of masses is a kernel, not a delay.
@doc raw"""
Return whether type `T` is a delay: not an array, and with a `delay_masses`
method.
"""
function _isdelay(::Type{T}) where {T}
    return !(T <: AbstractArray) &&
        _hasmethod(delay_masses, Tuple{T, Int})
end
# A tuple is a delay when each of its links is a delay or a vector of
# masses, so a tuple of anything else keeps the kernel-shape error.
_isdelay(::Type{Tuple{}}) = false
function _isdelay(::Type{T}) where {T <: Tuple}
    T isa Union && return _isdelay(T.a) && _isdelay(T.b)
    (T isa DataType && !Base.isvatuple(T)) || return false
    return _links(T)
end
@doc raw"""
Return whether each link of tuple type `T` is a vector of masses or a delay.
"""
_links(::Type{Tuple{}}) = true
function _links(::Type{T}) where {T <: Tuple}
    H = Base.tuple_type_head(T)
    return (_is_masses(H) || _isdelay(H)) && _links(Base.tuple_type_tail(T))
end
@doc raw"""
Return whether a link of type `H` is a vector of masses: a vector of real
numbers, or of a number type that stands for one and adds a method.
"""
_is_masses(::Type{H}) where {H} = H <: AbstractVector{<:Real}

@doc raw"""
Return whether a kernel of type `T` holds delays.
"""
_has_delays(::Type{T}) where {T} = _isdelay(T)
_has_delays(::Type{<:AbstractArray{E}}) where {E} = _isdelay(E)
_has_delays(::Type{<:PerStratum{A}}) where {A} = _has_delays(A)
_has_delays(::Type{<:Pairwise{A}}) where {A} = _has_delays(A)
_has_delays(::Type{<:TimeVarying{I, A}}) where {I, A} = _has_delays(A)
_has_delays(::Type{<:_Routes{C, G}}) where {C, G} = _any_delays(G)
@doc raw"""
Return whether any kernel type in tuple type `G` holds delays.
"""
_any_delays(::Type{Tuple{}}) = false
function _any_delays(::Type{G}) where {G <: Tuple}
    return _has_delays(Base.tuple_type_head(G)) ||
        _any_delays(Base.tuple_type_tail(G))
end

@doc raw"""
Throw an error when `kernel` holds delays, since they need `lags` to become
masses.
"""
function _check_no_delays(kernel)
    _has_delays(typeof(kernel)) && throw(
        ArgumentError(
            "a kernel of delays needs `lags`, the number of lags from lag 0, " *
                "to become masses; got $(_describe(kernel))"
        )
    )
    return nothing
end

@doc raw"""
Throw an error unless `width`, the width of a lag in a delay's own unit, is a
positive number.
"""
function _check_step(width)
    width isa Real && width > 0 || throw(
        ArgumentError(
            "width is the width of a lag in the delay's unit and must be a " *
                "positive number; got $(repr(width))"
        )
    )
    return nothing
end
@doc raw"""
Throw an error unless `width` is one, since it has meaning only where `lags`
turns delays into masses.
"""
function _check_no_step(width)
    width isa Real && isone(width) || throw(
        ArgumentError(
            "width sets the width of a lag for a kernel of delays, so it " *
                "needs `lags`; got width = $(repr(width)) without it"
        )
    )
    return nothing
end

@doc raw"""
Throw an error unless `lags` is an integer above `origin`, the first lag of the
operator's kernel.
"""
function _check_lags(lags, origin)
    lags isa Integer && lags > origin || throw(
        ArgumentError(
            "lags counts the lags from 0 and must be an integer above " *
                "$(origin), as a " *
                "$(origin == 0 ? "Convolution" : "Recurrence") kernel " *
                "starts at lag $(origin); got $(repr(lags))"
        )
    )
    return nothing
end

@doc raw"""
Return `kernel` with its delays turned into masses from lag `origin`, throwing
an error for a bad `lags` or `width` or a kernel with no delays.
"""
function _delay_kernel(kernel, lags, origin, width)
    _check_lags(lags, origin)
    _check_step(width)
    _has_delays(typeof(kernel)) || throw(
        ArgumentError(
            "`lags` turns delays into masses, and $(_describe(kernel)) holds " *
                "no delays; build the operator without `lags`"
        )
    )
    return _masses_kernel(kernel, (; lags, width), origin)
end

@doc raw"""
Return the masses of `d` from lag `origin`, on the `grid.lags` lags of
`grid.width` units each.
"""
function _masses(d, grid, origin)
    (; lags, width) = grid
    m = delay_masses(d, lags; width)
    length(m) == lags || throw(
        ArgumentError(
            "delay_masses($(nameof(typeof(d))), $(lags)) returned " *
                "$(length(m)) masses, not $(lags)"
        )
    )
    return m[(firstindex(m) + origin):end]
end

@doc raw"""
Return the masses from lag `origin` of each delay in array `A` as one array,
lags first and the axes of `A` after.
"""
_stack_masses(A, grid, origin) = stack(d -> _masses(d, grid, origin), A)

@doc raw"""
Return kernel `x` with any delays it holds turned into masses from lag `origin`
on `grid`.
"""
function _masses_kernel(x, grid, origin)
    return _isdelay(typeof(x)) ? _masses(x, grid, origin) : x
end
function _masses_kernel(A::AbstractArray, grid, origin)
    _isdelay(eltype(A)) && throw(
        ArgumentError(
            "an array of delays needs a wrapper to say what its axes are: " *
                "PerStratum, Pairwise or TimeVarying"
        )
    )
    return A
end
function _masses_kernel(x::PerStratum{<:AbstractVector}, grid, origin)
    _isdelay(eltype(x.x)) || return x
    return PerStratum(permutedims(_stack_masses(x.x, grid, origin)))
end
function _masses_kernel(x::Pairwise{<:AbstractMatrix}, grid, origin)
    _isdelay(eltype(x.x)) || return x
    M = _stack_masses(x.x, grid, origin)
    return Pairwise(permutedims(M, (2, 3, 1)))
end
function _masses_kernel(
        x::TimeVarying{I, <:AbstractVector}, grid, origin
    ) where {I}
    _isdelay(eltype(x.x)) || return x
    return TimeVarying{I}(_stack_masses(x.x, grid, origin))
end
function _masses_kernel(
        x::TimeVarying{I, <:PerStratum{<:AbstractMatrix}}, grid, origin
    ) where {I}
    _isdelay(eltype(x.x.x)) || return x
    G = permutedims(_stack_masses(x.x.x, grid, origin), (2, 1, 3))
    return TimeVarying{I}(PerStratum(G))
end
function _masses_kernel(
        x::TimeVarying{I, <:Pairwise{<:AbstractArray{<:Any, 3}}},
        grid, origin
    ) where {I}
    _isdelay(eltype(x.x.x)) || return x
    A = permutedims(_stack_masses(x.x.x, grid, origin), (2, 3, 1, 4))
    return TimeVarying{I}(Pairwise(A))
end
function _masses_kernel(R::_Routes, grid, origin)
    kernels = map(g -> _masses_kernel(g, grid, origin), R.kernels)
    return _Routes(_Checked(), R.couplings, kernels)
end
