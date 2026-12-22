module ComposableRecurrencesFunctorsExt

using ComposableRecurrences: ComposableRecurrences, Allocate, Gather, Lags,
    _Checked, _ConvLags, _Flat, _OldestFirstPiecewise, _Ones, _Piecewise,
    _Ragged,
    _WindowSums, _allocate_flat
using Functors: Functors, fmap

# Structures holding integer index vectors keep those index fields untouched
# when `fmap` or `Reactant.to_rarray` walks an operator or modifier.
function Functors.functor(::Type{<:_Piecewise}, p)
    return (; x = p.x), y -> _Piecewise(_Flat(), y.x, p.starts)
end
function Functors.functor(::Type{<:_Ragged}, g)
    return (; values = g.values), y -> _Ragged(_Flat(), y.values, g.offsets)
end
function Functors.functor(::Type{<:_OldestFirstPiecewise{I}}, g) where {I}
    return (; ks = g.ks), y -> _OldestFirstPiecewise{I}(y.ks, g.starts, g.cols)
end
function Functors.functor(::Type{<:Gather}, g)
    return (; p = g.p), y -> Gather(y.p, g.rows)
end
function Functors.functor(::Type{<:Lags}, g)
    return (; x = g.x), y -> Lags(_Checked(), g.lags, y.x, g.depth)
end
function Functors.functor(::Type{<:_ConvLags}, g)
    return (; x = g.x), y -> _ConvLags(g.lags, y.x, g.depth)
end
function Functors.functor(::Type{<:Allocate}, m)
    return (; total = m.total, imports = m.imports),
        y -> _allocate_flat(m.strata, m.offsets, y.total, y.imports)
end
Functors.functor(::Type{<:_WindowSums}, w) = (), _ -> w
Functors.functor(::Type{_Ones}, w) = (), _ -> w

# Every leaf `fmap` reaches: float arrays and single floats convert, all
# else is kept. `fmap` rebuilds each struct around its converted fields.
function ComposableRecurrences._convert_floats(::Type{T}, x) where {
        T <: AbstractFloat,
    }
    return fmap(y -> _convert(T, y), x)
end
_convert(::Type{T}, y::AbstractFloat) where {T} = T(y)
_convert(::Type{T}, y::AbstractArray{<:AbstractFloat}) where {T} = T.(y)
_convert(::Type, y) = y

end
