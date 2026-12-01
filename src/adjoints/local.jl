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

# A draw from pool `s` of population `N`: the form's pure step, or its
# `forward!` on one-entry views of local slots.
@inline function _draw(form, v, s, N)
    _canonical(form) && return @inline step(form, _form_theta(form, N), v, s)
    return _view_draw(form, v, s, N)
end
@inline function _view_draw(form, v, s, N)
    T = promote_type(typeof(v), typeof(s), typeof(N), param_eltype(form))
    vr, sr = Base.RefValue{T}(v), Base.RefValue{T}(s)
    _written(form, @inline forward!(form, Step(), _At(vr, 1), _At(sr, 1), N))
    return vr[], sr[]
end
# A form's own `pullback!` runs on one-entry views of local slots, with
# `grads.N` the view it adds into and `grads.piece` the form's mirror.
@inline function _draw_back(grads, form, v, s, N)
    T = promote_type(
        typeof(grads.v), typeof(grads.s), typeof(v), typeof(s), typeof(N),
        param_eltype(form)
    )
    v̄r, s̄r = Base.RefValue{T}(grads.v), Base.RefValue{T}(grads.s)
    N̄r = Base.RefValue{T}(zero(T))
    g = (;
        piece = grads.piece, v = _At(v̄r, 1), s = _At(s̄r, 1), N = _At(N̄r, 1),
    )
    vv, sv = _At(Ref(v), 1), _At(Ref(s), 1)
    _written(form, @inline pullback!(g, form, Step(), vv, sv, N))
    return v̄r[], s̄r[], N̄r[]
end
_form_adjoint(form) = uses_adjoint(form, Step())
# The cotangents `(v̄, s̄, N̄)` of a draw, with the form's own parameters'
# added into its mirror `grads.piece`.
@inline function _form_pullback(grads, form, v, s, N)
    _canonical(form) || return _draw_back(grads, form, v, s, N)
    θ = _form_theta(form, N)
    v̄, s̄, θ̄ = _pure_back(form, θ, v, s, grads.v, grads.s, Val(true))
    _add_theta!(grads.piece, form, θ̄, 1, 1)
    return v̄, s̄, _population_cotangent(θ̄, v̄)
end
@inline _population_cotangent(θ̄::NamedTuple, v̄) = _number(get(θ̄, :N, false), v̄)
@inline _number(x::Bool, v̄) = zero(v̄)
@inline _number(x, v̄) = x

# == Coupling pullback ==

# A coupling in the rule has its own `pullback!`.
function _pressure_back!(p̄, C̄, C, q̄, p, t, bufs = nothing)
    pullback!((; piece = C̄, q = q̄, p = p̄), C, Pressure(), nothing, p, t)
    return nothing
end
_pressure_buffers(C̄, C, Tp) = nothing

# == Init pullback ==

# The default starting state is zero and has no cotangent. A pure step's
# `init` is differentiated stratum by stratum in its parameters and the
# stratum's history; a zero cotangent is skipped, as the derivative in the
# whole history costs more than the rest of the pass.
function pullback!(grads, m, ::Init, s, history)
    _starts_state(m) || return _no_init_pullback(m, s, history)
    m̄, s̄, h̄ = grads.piece, grads.s, grads.history
    all(iszero, s̄) && return nothing
    m̄ === nothing && h̄ === nothing && return nothing
    _init_back!(_blocks(m), m̄, h̄, m, s̄, history)
    return nothing
end
# A `forward!` for `Init` without a `pullback!` is not differentiated here:
# a call with one takes plain AD (`_inits_fit`).
function _no_init_pullback(m, s, history)
    _default_init(m, s, history) && return nothing
    throw(
        ArgumentError(
            "$(nameof(typeof(m))) sets its initial state with forward! but " *
                "has no pullback! for Init; add one, or write the state " *
                "as init(m, θ, history)"
        )
    )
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
function _init_back!(::Nothing, m̄, h̄, m, s̄, history)
    S = length(s̄)
    accs = _accumulators(Serial(), s̄, S, S, _param_slots(m̄, m))
    _reduce_blocks!(_init_strata_back_block!, accs, S, h̄, m, s̄, history, S)
    _reduce!(accs)
    return nothing
end
function _init_strata_back_block!(ks, acc, h̄, m, s̄, history, S)
    m̄ = _unown(acc)
    for k in ks
        iszero(s̄[k]) && continue
        rows = (_history_row(history, k),)
        _init_unit_back!(m̄, h̄, m, s̄[k], rows, (k,), k, S)
    end
    return nothing
end
function _init_back!(::Val{B}, m̄, h̄, m, s̄, history) where {B}
    nv, ns = B
    ns == 0 && return nothing
    G = length(s̄) ÷ ns
    accs = _accumulators(Serial(), s̄, G, G, _param_slots(m̄, m))
    _reduce_blocks!(
        _init_groups_back_block!, accs, G, h̄, m, s̄, history, Val(B), G
    )
    _reduce!(accs)
    return nothing
end
function _init_groups_back_block!(gs, acc, h̄, m, s̄, history, ::Val{B}, G) where {B}
    nv, ns = B
    m̄ = _unown(acc)
    for g in gs
        s̄g = _gather(s̄, Val(ns), G, g)
        all(iszero, s̄g) && continue
        rows = _history_rows(history, Val(nv), G, g)
        at = ntuple(i -> (i - 1) * G + g, Val(nv))
        _init_unit_back!(m̄, h̄, m, s̄g, rows, at, g, nv * G)
    end
    return nothing
end
# One stratum's or group's `init`: `rows` are its histories, the rows `at`
# of the `S` rows of the history, and `s̄` the cotangent of what it returns.
function _init_unit_back!(m̄, h̄, m, s̄, rows::Tuple, at, k, S)
    θ = _theta(m, k, 1)
    xs = m̄ === nothing ? () : promote(_flat(θ)...)
    L = h̄ === nothing ? 0 : length(first(rows))
    T = float(promote_type(map(typeof, xs)..., eltype(first(rows))))
    G = typeof(ForwardDiff.Tag(_StepTag(), T))
    D = Dual{G, T, _INIT_CHUNK}
    Q, n = length(xs), length(xs) + length(rows) * L
    ḡ = map(_ -> zero(T) * zero(_cotangent_type(s̄)), xs)
    for o in 0:_INIT_CHUNK:(n - 1)
        ḡ = _init_pass!(ḡ, h̄, m, s̄, θ, xs, rows, at, S, L, o, D)
    end
    Q == 0 || _add_theta!(m̄, m, first(_shaped(θ, ḡ)), k, 1)
    return nothing
end
# One pass seeding inputs `o + 1` to `o + _INIT_CHUNK`: the parameters
# first, then each history row in turn.
function _init_pass!(
        ḡ, h̄, m, s̄, θ, xs::NTuple{Q, Any}, rows::Tuple, at, S, L, o,
        ::Type{D}
    ) where {Q, G, T, W, D <: Dual{G, T, W}}
    xd = ntuple(i -> D(convert(T, xs[i]), _unit(T, i - o, Val(W))), Val(Q))
    θd = Q == 0 ? θ : first(_unflat(θ, xd))
    hd = _seeded_rows(h̄, D, rows, Q - o, L)
    y = _init_value(m, init(m, θd, _only_row(m, hd)))
    ḡ′ = _init_grads(ḡ, y, s̄, o, Val(W), G)
    h̄ === nothing && return ḡ′
    for (i, r) in enumerate(at), c in 1:L
        j = Q + (i - 1) * L + c - o
        (1 <= j <= W) || continue
        h̄[r + (c - 1) * S] += _contract(y, s̄, j, G)
    end
    return ḡ′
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

# Whether every modifier that sets its initial state with `forward!` has a
# `pullback!` for it, read from the method tables per call. A pure step's
# `init` needs none.
_inits_fit(::Tuple{}) = true
function _inits_fit(ms::Tuple)
    return _init_fits(first(ms)) && _inits_fit(Base.tail(ms))
end
_init_fits(m) = _canonical(m) || !_init_unpaired(m)
# The built-in modifiers pair theirs, so a call does not look them up.
_init_fits(::Union{Depletion, Allocate, Redistribute, _LinearStep}) = true

# Whether `m` sets its own initial state with `forward!` but has no
# `pullback!` for `Init`. Read from the methods that could apply to its
# type, so a method typed on `m`'s type or a supertype of it counts, and
# cached per type with its world age, so a method defined later is seen.
const _INIT_UNPAIRED = Dict{Type, Tuple{UInt, Bool}}()
function _init_unpaired(m)
    T = typeof(m)
    world = Base.get_world_counter()
    hit = @lock _DEFAULT_INIT_LOCK get(_INIT_UNPAIRED, T, nothing)
    hit !== nothing && first(hit) == world && return last(hit)
    own_init = _own_method(Tuple{typeof(forward!), T, Init, Any, Any}, 1)
    own_back = _own_method(Tuple{typeof(pullback!), Any, T, Init, Any, Any}, 2)
    d = own_init && !own_back
    @lock _DEFAULT_INIT_LOCK _INIT_UNPAIRED[T] = (world, d)
    return d
end
# Whether a method that could apply to the call signature `sig` types its
# argument `j`, so it is not the generic fallback. The method table is read
# directly, with each result's type asserted, so a trimmed build resolves it.
function _own_method(sig, j)
    ms = Base._methods_by_ftype(sig, -1, Base.get_world_counter())
    ms isa Vector || return false
    for x in ms
        m = (x::Core.MethodMatch).method
        t = Base.unwrap_unionall(m.sig)::DataType
        t.parameters[j + 1] === Any || return true
    end
    return false
end

# Cached per signature with its world age, so a method defined later is still
# seen; a lookup on every reverse pass cost more than a short run's gradient
# on Julia 1.13.
const _DEFAULT_INIT = Dict{Type, Tuple{UInt, Bool}}()
const _DEFAULT_INIT_LOCK = ReentrantLock()
function _default_init(m, s, history)
    sig = Tuple{typeof(m), Init, typeof(s), typeof(history)}
    world = Base.get_world_counter()
    hit = @lock _DEFAULT_INIT_LOCK get(_DEFAULT_INIT, sig, nothing)
    hit !== nothing && first(hit) == world && return last(hit)
    d = which(forward!, sig) === which(forward!, Tuple{Any, Init, Any, Any})
    @lock _DEFAULT_INIT_LOCK _DEFAULT_INIT[sig] = (world, d)
    return d
end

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
    _strata_major(Tp) || return _cpu_buffer(Tp, D, T, S)
    P = Matrix{Tp}(undef, S, D + T)
    for i in 1:D, k in 1:S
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
    return SparseMatrixCSC(size(x)..., copy(x.colptr), copy(x.rowval), nz), o + n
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

# == Hooks of the device extension ==

# A parameter's entry at `at = (k, t)`, which the device extension reads
# from the host for a device array.
_entry(x, at::Tuple) = param(x, at...)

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
_starts_state(w::_LocalRoute) = _starts_state(w.m)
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
