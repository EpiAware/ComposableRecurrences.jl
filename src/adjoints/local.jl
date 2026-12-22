# The pure step in the rule: which pure steps take it, a depletion form's
# draw, the starting state's pullback, and the dual-number methods of the
# primal helpers.

# == Which pure steps take the rule ==

# A pure step takes the rule when the local derivative sees every float it
# holds: each field is a parameter, a tuple of parameters, or holds no float.
# A float array that is not a parameter, or a closure that holds floats, is
# out of its reach, so that modifier takes plain AD.
function _rule_field(::Type{T}) where {T}
    T <: Union{Tuple, NamedTuple} && return all(_rule_field, fieldtypes(T))
    _isparam_type(T) && return true
    return !_has_float(T)
end
# After its helpers: a generator sees only the methods defined before it.
@generated _rule_fields(m) = all(_rule_field, fieldtypes(m))
_step_rule(m) = _canonical(m) && _rule_fields(m)

# == Depletion form draws ==

# A form is a pure step whose parameters hold the population as `θ.N`
# beside its own fields, which are plain numbers.
@generated function _form_theta(form, N)
    names = (fieldnames(form)..., :N)
    vals = map(n -> :(getfield(form, $(QuoteNode(n)))), fieldnames(form))
    return :(NamedTuple{$names}(($(vals...), N)))
end

# A draw from pool `s` of population `N`: the form's pure step.
@inline function _draw(form, v, s, N)
    return @inline step(_in_step(form), _form_theta(form, N), v, s)
end
_form_adjoint(form) = _step_rule(form)
# The cotangents `(v̄, s̄, N̄)` of a draw, with the form's own parameters'
# added into its mirror `grads.piece`.
@inline function _form_pullback(grads, form, v, s, N)
    θ = _form_theta(form, N)
    v̄, s̄, θ̄ = _pure_back(form, θ, v, s, grads.v, grads.s, Val(true))
    _add_theta!(grads.piece, form, θ̄, 1, 1)
    return v̄, s̄, _population_cotangent(θ̄, v̄)
end
@inline _population_cotangent(θ̄::NamedTuple, v̄) = _number(
    get(θ̄, :N, false), v̄
)
@inline _number(x::Bool, v̄) = zero(v̄)
@inline _number(x, v̄) = x

# == Coupling pullback ==

# A coupling in the rule has its own `pullback!` or a `couple`.
function _pressure_back!(p̄, C̄, C, q̄, p, t, bufs = nothing)
    _coupling_back!((; piece = C̄, q = q̄, p = p̄), C, p, t)
    return nothing
end
_pressure_buffers(C̄, C, Tp) = nothing

# == Init pullback ==

# A whole-step modifier's default starting state is zero and has no cotangent.
# A pure step's `init` is differentiated stratum by stratum in its parameters,
# read at the call's first time `t0`, and the stratum's history; a zero
# cotangent is skipped, as the derivative in the whole history costs more than
# the rest of the pass. A whole-step modifier's `forward!` for `Init()`
# reverses through its own `pullback!`.
function _init_back!(grads, m, s, history, t0, coupling = nothing)
    _canonical(m) && return _pure_init_back!(grads, m, history, t0, coupling)
    _has_whole_init(m) || return nothing
    _written(m, pullback!(grads, m, Init(), s, history))
    return nothing
end
function _pure_init_back!(grads, m, history, t0, coupling = nothing)
    _keeps_state(m) || return nothing
    m̄, s̄, h̄ = grads.piece, grads.s, grads.history
    all(iszero, s̄) && return nothing
    m̄ === nothing && h̄ === nothing && return nothing
    _init_units_back!(_blocks(m), m̄, h̄, m, s̄, history, t0, coupling)
    return nothing
end

# The width of an `init` pass: its inputs are the parameters and the whole
# history of a stratum, so they are seeded in passes.
const _INIT_CHUNK = 12

# A history row whose entry `c` is a dual number with partial `off + c`.
struct _SeededRow{D, A <: AbstractVector} <: AbstractVector{D}
    row::A
    off::Int
end
_SeededRow{D}(row::A, off) where {D, A} = _SeededRow{D, A}(row, off)
Base.size(r::_SeededRow) = size(r.row)
Base.@propagate_inbounds function Base.getindex(
        r::_SeededRow{Dual{G, T, W}}, c::Int
    ) where {G, T, W}
    return Dual{G}(convert(T, r.row[c]), _unit(T, r.off + c, Val(W)))
end

# The strata, or groups, reverse as a step's do: in order on the host and as
# one kernel on device arrays, where those that share a parameter add into
# stacked copies of its cotangent. Each writes its own history rows.
function _init_units_back!(
        ::Nothing, m̄, h̄, m, s̄, history, t0, coupling = nothing
    )
    S = length(s̄)
    accs = _accumulators(Serial(), s̄, S, S, _param_slots(m̄, m))
    _reduce_blocks!(
        _init_strata_back_block!, accs, S, h̄, m, s̄, history, S, t0
    )
    _reduce!(accs)
    return nothing
end
function _init_strata_back_block!(ks, acc, h̄, m, s̄, history, S, t0)
    m̄ = _unown(acc)
    for k in ks
        iszero(s̄[k]) && continue
        rows = (_history_row(history, k),)
        _init_unit_back!(m̄, h̄, m, s̄[k], rows, (k,), k, S, t0)
    end
    return nothing
end
function _init_units_back!(
        ::Val{B}, m̄, h̄, m, s̄, history, t0, coupling = nothing
    ) where {B}
    nv, ns = B
    ns == 0 && return nothing
    G = length(s̄) ÷ ns
    layout = _group_layout(Val(B), nv * G, coupling)
    accs = _accumulators(Serial(), s̄, G, G, _param_slots(m̄, m))
    _reduce_blocks!(
        _init_groups_back_block!, accs, G, h̄, m, s̄, history, Val(B), G,
        layout, t0
    )
    _reduce!(accs)
    return nothing
end
_strata_indices(::Val{nv}, G::Int, g) where {nv} = ntuple(
    i -> (i - 1) * G + g, Val(nv)
)
function _strata_indices(::Val{nv}, L::_BatchedLayout, k) where {nv}
    b = (k - 1) ÷ L.Gb
    g = k - b * L.Gb
    base = b * L.Sb + g
    return ntuple(i -> base + (i - 1) * L.Gb, Val(nv))
end
function _init_groups_back_block!(
        gs, acc, h̄, m, s̄, history, ::Val{B}, G, layout, t0
    ) where {B}
    nv, ns = B
    m̄ = _unown(acc)
    for g in gs
        s̄g = _gather(s̄, Val(ns), G, g)
        all(iszero, s̄g) && continue
        rows = _history_rows(history, Val(nv), layout, g)
        at = _strata_indices(Val(nv), layout, g)
        _init_unit_back!(m̄, h̄, m, s̄g, rows, at, g, nv * G, t0)
    end
    return nothing
end
# One stratum's or group's `init`: `rows` are its histories, the rows `at`
# of the `S` rows of the history, and `s̄` the cotangent of what it returns.
# The parameters are seeded first, with the history held, and then the
# history, with the parameters held. Each part stops at a pass whose result
# carries no derivative: an `init` that does not read the history, or that
# returns a constant, then costs no pass over it.
function _init_unit_back!(m̄, h̄, m, s̄, rows::Tuple, at, k, S, t0)
    θ = _theta(m, k, t0)
    xs = m̄ === nothing ? () : promote(_flat(θ)...)
    L = h̄ === nothing ? 0 : length(first(rows))
    T = float(promote_type(map(typeof, xs)..., eltype(first(rows))))
    G = typeof(ForwardDiff.Tag(_StepTag(), T))
    D = Dual{G, T, _INIT_CHUNK}
    ḡ = map(_ -> zero(T) * zero(_cotangent_type(s̄)), xs)
    for o in 0:_INIT_CHUNK:(length(xs) - 1)
        ḡ, live = _init_pass!(ḡ, nothing, m, s̄, θ, xs, rows, at, S, 0, o, D)
        live || break
    end
    isempty(xs) || _add_theta!(m̄, m, first(_shaped(θ, ḡ)), k, t0)
    for o in 0:_INIT_CHUNK:(length(rows) * L - 1)
        _, live = _init_pass!((), h̄, m, s̄, θ, (), rows, at, S, L, o, D)
        live || break
    end
    return nothing
end
# One pass seeding inputs `o + 1` to `o + _INIT_CHUNK` of the parameters
# `xs` followed by each history row in turn; the history is seeded only
# with a cotangent `h̄` to add into. It returns the parameters' cotangents
# and whether the result carries a derivative.
function _init_pass!(
        ḡ, h̄, m, s̄, θ, xs::NTuple{Q, Any}, rows::Tuple, at, S, L, o,
        ::Type{D}
    ) where {Q, G, T, W, D <: Dual{G, T, W}}
    xd = ntuple(i -> D(convert(T, xs[i]), _unit(T, i - o, Val(W))), Val(Q))
    θd = Q == 0 ? θ : first(_unflat(θ, xd))
    hd = _seeded_rows(h̄, D, rows, Q - o, L)
    y = _init_value(m, init(_in_step(m), θd, _only_row(m, hd)))
    _has_partials(y, G) || return ḡ, false
    ḡ′ = _init_grads(ḡ, y, s̄, o, Val(W), G)
    h̄ === nothing && return ḡ′, true
    for (i, r) in enumerate(at), c in 1:L
        j = Q + (i - 1) * L + c - o
        (1 <= j <= W) || continue
        h̄[r + (c - 1) * S] += _contract(y, s̄, j, G)
    end
    return ḡ′, true
end
# The parameters' cotangents `ḡ` with those of a pass seeding leaves `o + 1`
# to `o + W` added.
function _init_grads(
        ḡ::NTuple{Q, Any}, y, s̄, o, ::Val{W}, ::Type{G}
    ) where {Q, W, G}
    return ntuple(Val(Q)) do i
        j = i - o
        (1 <= j <= W) ? ḡ[i] + _contract(y, s̄, j, G) : ḡ[i]
    end
end
_seeded_rows(::Nothing, ::Type{D}, rows::Tuple, off, L) where {D} = rows
function _seeded_rows(h̄, ::Type{D}, rows::Tuple, off, L) where {D}
    return ntuple(i -> _SeededRow{D}(rows[i], off + (i - 1) * L), length(rows))
end
# A pointwise modifier's `init` takes its stratum's one history, and its
# state is one number; a blockwise one takes and returns tuples, or returns
# one number for every entry.
_only_row(m, rows) = _blocks(m) === nothing ? only(rows) : rows
_init_value(m, y) = _init_value(_blocks(m), y)
_init_value(::Nothing, y) = y
_init_value(::Val{B}, y) where {B} = _init_entries(y, Val(B[2]))

# == Dual numbers in the operators' loops ==

# A run on dual numbers of floats wider than `_INPLACE_BYTES` over strata
# holds its buffer strata × time and reads it through `transpose`, so its
# output takes over the rows after the history rather than copying them.
# Narrower dual numbers and one series keep the time × strata buffer, and
# other wide numbers, nested dual numbers among them, transpose it in place
# (`_output`).
const _FloatDual = Dual{<:Any, <:_IEEEFloat}
const _CPUMatrix = Union{
    Matrix, SubArray{<:Any, 2, <:Array}, Base.ReshapedArray{<:Any, 2, <:Array},
    Base.ReshapedArray{<:Any, 2, <:SubArray{<:Any, <:Any, <:Array}},
}
_strata_major(::Type{Tp}) where {Tp} = sizeof(Tp) > _INPLACE_BYTES
function _buffer(h::_CPUMatrix, ::Type{Tp}, D, T, S) where {Tp <: _FloatDual}
    z = _unloaded(h, D)
    _strata_major(Tp) || return _cpu_buffer(Tp, D, T, S, z)
    P = Matrix{Tp}(undef, S, D + T)
    for i in 1:z, k in 1:S
        P[k, i] = zero(Tp)
    end
    return transpose(P)
end
# A dual number of floats is plain bits, so its memory can be taken over.
function _output(
        H::Transpose{Tp, Matrix{Tp}}, D, T, h::AbstractMatrix
    ) where {Tp <: _FloatDual}
    P = parent(H)
    S = size(P, 1)
    return reshape(deleteat!(vec(P), 1:(S * D)), S, T)
end

# A run of independent strata without modifiers adds the newest lag last,
# as on hardware floats: each step then waits on one dual multiply-add.
function _chain(g::Union{AbstractVector, PerStratum}, ::Tuple{}, ::Type{<:Dual})
    return _Chained(g)
end

# A carried run's kernel sum on dual numbers stays behind a call, so it is
# vectorised on its own. Compiled into the loop with the steps that read
# it, the vectoriser packs the sum's partials in the order the next step's
# arithmetic takes them, not the order they lie in memory, and each lag is
# then read through gathers and shuffles in place of consecutive loads. With
# a hazard draw after the sum, a forward-mode gradient at 200 steps and 20
# lags took about half as long again with the sum inlined.
@noinline function _carried_dot(w, H::AbstractMatrix{<:Dual}, r, L, k, y)
    return _window_dot(w, H, r, L, k, y)
end

# Dual numbers branch on their value, as plain floats do. `e^{-x}` and
# `expm1(-x)` share the slope `-e^{-x}`, so the partials take one multiply.
@inline function _exp_neg(x::Dual{T}) where {T}
    E, em = _exp_neg(value(x))
    d = -E * ForwardDiff.partials(x)
    return Dual{T}(E, d), Dual{T}(em, d)
end
# `exp(-H)` and `g(H)` from the value and slope: one multiply per partial.
function _leave(H::Dual{T}) where {T}
    v = value(H)
    E, g = _leave(v)
    p = ForwardDiff.partials(H)
    return Dual{T}(E, -E * p), Dual{T}(g, _leave_slope(v, E, g) * p)
end
# With a dual exponent the power at an empty pool takes the primal
# exponent. A dual exponent is never traced, so a branch computes only one
# power.
function _pool_power(r, e::Dual)
    _primal_value(r) <= 0 || return r^e
    return convert(promote_type(typeof(r), typeof(e)), r^_primal_value(e))
end

# A fixed point's partial derivatives settle with its value.
# They take plain passes: the weight on the last value is read from values,
# which settle first, and is then only rounding.
_mixing(g::AbstractVector{<:Dual}, y, g0, y0) = zero(_primal_value(first(y)))
function _change(a::Dual, b::Dual)
    Δ, top = _change(value(a), value(b))
    for i in 1:ForwardDiff.npartials(a)
        Δi, topi = _change(ForwardDiff.partials(a, i), ForwardDiff.partials(b, i))
        Δ, top = max(Δ, Δi), max(top, topi)
    end
    return Δ, top
end

# == Parameters as a vector ==

# The float parameters of a part as one vector, a part rebuilt from such a
# vector and a mirror read into one: what `PieceInterface`'s pullback check
# compares a `pullback!` with. A parameter is a float scalar, a float
# array's entries, a sparse matrix's nonzeros or a `Diagonal`'s diagonal.
_params(x) = _params!(float(param_eltype(x))[], x)
_nparams(x) = length(_params(x))
_params!(θ, x::AbstractFloat) = push!(θ, x)
_params!(θ, x::AbstractArray{<:AbstractFloat}) = append!(θ, x)
_params!(θ, x::SparseMatrixCSC{<:AbstractFloat}) = append!(θ, nonzeros(x))
_params!(θ, x::Diagonal{<:AbstractFloat}) = append!(θ, x.diag)
_params!(θ, ::_Leafless) = θ
function _params!(θ, x::Union{Tuple, NamedTuple})
    foreach(y -> _params!(θ, y), values(x))
    return θ
end
function _params!(θ, x)
    isstructtype(typeof(x)) || return θ
    foreach(i -> _params!(θ, getfield(x, i)), 1:fieldcount(typeof(x)))
    return θ
end

# `x` with its parameters read from `θ` after offset `o`, and the new
# offset. A struct is rebuilt with `constructorof`.
_rebuild(x, θ) = first(_rebuild(x, θ, 0))
_rebuild(x::AbstractFloat, θ, o) = (θ[o + 1], o + 1)
function _rebuild(x::AbstractArray{<:AbstractFloat}, θ, o)
    n = length(x)
    return reshape(θ[(o + 1):(o + n)], size(x)), o + n
end
function _rebuild(x::SparseMatrixCSC{<:AbstractFloat}, θ, o)
    n = length(nonzeros(x))
    nz = θ[(o + 1):(o + n)]
    return SparseMatrixCSC(
            size(x)..., copy(x.colptr), copy(x.rowval), nz
        ), o + n
end
function _rebuild(x::Diagonal{<:AbstractFloat}, θ, o)
    n = length(x.diag)
    return Diagonal(θ[(o + 1):(o + n)]), o + n
end
_rebuild(x::_Leafless, θ, o) = (x, o)
_rebuild(::Tuple{}, θ, o) = ((), o)
function _rebuild(x::Tuple, θ, o)
    a, o = _rebuild(first(x), θ, o)
    b, o = _rebuild(Base.tail(x), θ, o)
    return (a, b...), o
end
function _rebuild(x::NamedTuple{K}, θ, o) where {K}
    ys, o = _rebuild(values(x), θ, o)
    return NamedTuple{K}(ys), o
end
function _rebuild(x, θ, o)
    isstructtype(typeof(x)) && _nparams(x) > 0 || return x, o
    fs = ntuple(i -> getfield(x, i), fieldcount(typeof(x)))
    ys, o = _rebuild(fs, θ, o)
    return constructorof(typeof(x))(ys...), o
end

# The entries of mirror `x̄` in the order of `_params(x)`.
_mirror_params(x̄, x) = _mirror_params!(float(param_eltype(x))[], x̄, x)
_mirror_params!(θ̄, x̄, x::AbstractFloat) = push!(θ̄, x̄[])
function _mirror_params!(θ̄, x̄, x::AbstractArray{<:AbstractFloat})
    return append!(θ̄, x̄ === nothing ? zero(x) : x̄)
end
function _mirror_params!(θ̄, x̄, x::SparseMatrixCSC{<:AbstractFloat})
    return _mirror_params!(θ̄, cotangent(x̄, :nzval), nonzeros(x))
end
function _mirror_params!(θ̄, x̄, x::Diagonal{<:AbstractFloat})
    return _mirror_params!(θ̄, cotangent(x̄, :diag), x.diag)
end
_mirror_params!(θ̄, x̄, ::_Leafless) = θ̄
function _mirror_params!(θ̄, x̄, x::Union{Tuple, NamedTuple})
    foreach(eachindex(values(x))) do i
        _mirror_params!(θ̄, x̄ === nothing ? nothing : x̄[i], values(x)[i])
    end
    return θ̄
end
function _mirror_params!(θ̄, x̄, x)
    isstructtype(typeof(x)) || return θ̄
    foreach(fieldnames(typeof(x))) do n
        _mirror_params!(θ̄, cotangent(x̄, n), getfield(x, n))
    end
    return θ̄
end

# == The local route of a step with a `step_pullback` ==

# A pure step with its `step_pullback` hidden: the wrapper has none, so the
# rule takes the local derivative, and it reads and adds the wrapped
# modifier's parameters. `gradient_routes` and the benchmark fixtures time a
# step this way against the same step as written. The step and the init
# are inlined so the wrapper adds no call per step.
struct _LocalRoute{M}
    m::M
end
@inline step(w::_LocalRoute, θ, v, s) = @inline step(w.m, θ, v, s)
@inline init(w::_LocalRoute, θ, h) = @inline init(w.m, θ, h)
@inline function trace(w::_LocalRoute, θ, v, s, v′, s′)
    return @inline trace(w.m, θ, v, s, v′, s′)
end
_in_step(w::_LocalRoute) = _LocalRoute(_in_step(w.m))
_has_init(w::_LocalRoute) = _has_init(w.m)
_has_trace(w::_LocalRoute) = _has_trace(w.m)
_no_method(w::_LocalRoute, f::Symbol) = _no_method(w.m, f)
isstateless(w::_LocalRoute) = isstateless(w.m)
blocks(w::_LocalRoute) = blocks(w.m)
_step_rule(w::_LocalRoute) = _step_rule(w.m)
Base.@propagate_inbounds _theta(w::_LocalRoute, k, t) = _theta(w.m, k, t)
Base.@propagate_inbounds function _add_theta!(
        m̄, w::_LocalRoute, θ̄::NamedTuple, k, t
    )
    return _add_theta!(cotangent(m̄, :m), w.m, θ̄, k, t)
end

_has_written_pullback(m) = _canonical(m) && _has_step_pullback(m)
_local_route(m) = _has_written_pullback(m) ? _LocalRoute(m) : m
function _local_route(r::Recurrence)
    return Recurrence(r.kernel, r.coupling, map(_local_route, r.modifiers))
end
