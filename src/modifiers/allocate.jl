# == Allocate ==

@doc raw"""
A modifier that rescales each group of [strata](@ref PerStratum) to a total
given from outside the model, each stratum keeping its share of its group:

```math
\begin{aligned}
\sigma_p &= \max\Big(\sum_{j \in G_p} v_j,\ \epsilon\Big), \\
v'_i &= T_{t,p}\, \frac{v_i}{\sigma_p}, \quad i \in G_p,
\end{aligned}
```

where ``v_i`` is stratum ``i``'s value after the earlier modifiers, ``G_p``
the strata of group ``p``, ``T_{t,p}`` its total at time ``t`` and
``\epsilon`` the machine epsilon of the buffer eltype.
With `imports = (fraction, pattern)` a fraction ``\phi_{t,p}`` of each total
is placed by the import pattern ``h = P_t v`` and the rest by the spilled
values ``u = M_t v`` (``u = v`` without `spill`):

```math
\begin{aligned}
\sigma^u_p &= \max\Big(\sum_{j \in G_p} u_j,\ \epsilon\Big), \qquad
\sigma^h_p = \max\Big(\sum_{j \in G_p} h_j,\ \epsilon\Big), \qquad
r_p = \frac{1}{\sigma^h_p} \sum_{j \in G_p} h_j, \\
v'_i &= T_{t,p} \Big((1 - \phi_{t,p} r_p) \frac{u_i}{\sigma^u_p}
    + \phi_{t,p} \frac{h_i}{\sigma^h_p}\Big), \quad i \in G_p.
\end{aligned}
```

`total` and `fraction` are [parameters](@ref ComposableRecurrences.param)
over groups, not strata: `PerStratum` holds one value per group, and a bare
matrix is read as groups × time.
[Allocate with imports](@ref explanation-allocate-imports) works through an
import pattern and a spill.

# Arguments
- `groups`: a vector of index ranges or vectors, one per group,
  partitioning the strata; a group may be empty, as `Int[]` or `3:2`.
  They are stored flat, in the fields `strata` (each group's strata in
  turn) and `offsets` (where each group starts).
- `total`: each group's total.

# Keyword Arguments
- `imports`: `nothing` (the default), or `(fraction, pattern)` with
  `fraction` the share of each group's total placed by the import pattern
  and `pattern` an `S × S` coupling, or `TimeVarying` of an `S × S × T`
  array; a bare `S × S × T` array is read as the latter.
- `spill`: `nothing` (the default), or a
  [`ComposableRecurrences.Redistribute`](@ref) applied after the pattern
  reads the values; it needs `imports`.
- `trace_imports`: `Val(false)` (the default), or `Val(true)` for the
  trace to hold the imports, the part of each stratum's value the import
  term placed, after the state, with its rows named `pattern` and
  `imports`, after `spilled` with `spill` (see
  [`ComposableRecurrences.trace_rows`](@ref)); it needs `imports`.

# Examples
```jldoctest
using ComposableRecurrences
CR = ComposableRecurrences
totals = [10.0 12.0 15.0 18.0; 2.0 3.0 3.0 4.0]  # groups × time
split = CR.Allocate([1:2, 3:3], TimeVarying(PerStratum(totals)))
r = Recurrence([0.6, 0.4]; modifiers = (split,))
r(fill(1.2, 3, 4); history = ones(3, 2))

# output

3×4 Matrix{Float64}:
 5.0  6.0  7.5  9.0
 5.0  6.0  7.5  9.0
 2.0  3.0  3.0  4.0
```
"""
struct Allocate{T, I}
    "The strata of every group, group by group."
    strata::Vector{Int}
    "Group `p` is `strata[(offsets[p] + 1):offsets[p + 1]]`."
    offsets::Vector{Int}
    "Each group's total, a parameter over groups."
    total::T
    "The import fraction, pattern and spill, or `nothing`."
    imports::I
    function Allocate(
            groups::AbstractVector, total;
            imports = nothing, spill = nothing, trace_imports = Val(false)
        )
        strata, offsets = _flat_groups(groups)
        p = _as_param(total)
        _check_group_param(:total, p, length(groups))
        im = _imports(imports, spill, length(groups), trace_imports)
        return new{typeof(p), typeof(im)}(strata, offsets, p, im)
    end
    function Allocate(
            ::_Flat, strata, offsets, total::T, imports::I
        ) where {T, I}
        return new{T, I}(strata, offsets, total, imports)
    end
end

# The import fraction over groups, the pattern, a coupling read before the
# spill, and the spill, a `Redistribute` or `nothing`. `W` is whether the
# trace holds the imports as well as the state.
struct _AllocateImports{F, P, R, W}
    fraction::F
    pattern::P
    spill::R
    function _AllocateImports{W}(fraction::F, pattern::P, spill::R) where {
            W, F, P, R,
        }
        return new{F, P, R, W}(fraction, pattern, spill)
    end
end
_AllocateImports(fraction, pattern, spill) =
    _AllocateImports{false}(fraction, pattern, spill)
function ConstructionBase.constructorof(
        ::Type{<:_AllocateImports{<:Any, <:Any, <:Any, W}}
    ) where {W}
    return _AllocateImports{W}
end
# An `Allocate` whose trace holds the imports.
const _TracedImports = Allocate{
    <:Any, <:_AllocateImports{<:Any, <:Any, <:Any, true},
}

@doc raw"""
Return an `Allocate` rebuilt from its fields, for the local derivatives
and the adjoint tests.
"""
function _allocate_flat(strata, offsets, total, imports)
    return Allocate(_Flat(), strata, offsets, total, imports)
end
ConstructionBase.constructorof(::Type{<:Allocate}) = _allocate_flat

@doc raw"""
Check a parameter `x` read per group: as a parameter, against the `P`
groups, and not read from the outputs.
"""
function _check_group_param(name, x, P)
    _check_param(name, x)
    _reads_outputs(x) && throw(
        ArgumentError(
            "$name is read per group, not per stratum, so it cannot read " *
                "the outputs; got $(_describe(x))"
        )
    )
    _check_rows(name, x, P, "groups")
    return nothing
end

@doc raw"""
Return the checked imports of an `Allocate` over `P` groups from its
`imports`, `spill` and `trace_imports` keywords, or `nothing` without
imports.
"""
function _imports(::Nothing, spill, P, traced)
    _traced(traced) && throw(
        ArgumentError("trace_imports needs imports, got imports = nothing")
    )
    spill === nothing || throw(
        ArgumentError(
            "spill needs imports; without them use " *
                "(Redistribute(M), Allocate(groups, total)), got spill = " *
                _describe(spill)
        )
    )
    return nothing
end
function _imports(imports, spill, P, traced)
    imports isa Tuple{Any, Any} || throw(
        ArgumentError(
            "imports is (fraction, pattern), got $(_describe(imports))"
        )
    )
    fraction, pattern = _as_param(imports[1]), _as_coupling(imports[2])
    _check_group_param(:fraction, fraction, P)
    _check_pattern(pattern)
    spill isa Union{Nothing, Redistribute} || throw(
        ArgumentError(
            "spill is a Redistribute or nothing, got $(_describe(spill))"
        )
    )
    return _AllocateImports{_traced(traced)}(fraction, pattern, spill)
end
# The choice is a `Val`, so the type follows from the type of the keyword
# and not its value, which an AD backend need not propagate.
@doc raw"""
Return whether the `trace_imports` keyword asks for the imports in the trace.
"""
_traced(::Val{W}) where {W} = W::Bool
@noinline function _traced(x)
    throw(
        ArgumentError(
            "trace_imports is Val(true) or Val(false), got $(_describe(x))"
        )
    )
end

@doc raw"""
Check that the import pattern `P` is a coupling of the strata at the step's
time: an `S × S` matrix or a `TimeVarying` of an `S × S × T` array.
"""
function _check_pattern(P)
    P isa Union{AbstractMatrix, TimeVarying} || throw(
        ArgumentError(
            "pattern is an S × S matrix or TimeVarying of an S × S × T " *
                "array, got $(_describe(P))"
        )
    )
    _check_coupling_shape(P)
    if P isa AbstractMatrix && size(P, 1) != size(P, 2)
        msg = "pattern is $(size(P)), expected a square matrix"
        throw(DimensionMismatch(msg))
    end
    return nothing
end

@implements PieceInterface{(:nstate, :pullback)} Allocate [
    Arguments(;
        piece = Allocate(
            [1:2, 3:3], TimeVarying(PerStratum([4.0 5.0; 1.0 2.0]))
        ),
        role = Step(), args = ([2.0, 3.0, 0.5], [0.0, 0.0, 0.0], 2),
        pullback = false
    ),
    Arguments(;
        piece = Allocate([1:2, 3:3], 1.0), role = Init(),
        args = (zeros(3), ones(3, 2))
    ),
    Arguments(;
        piece = Allocate(
            [1:2, 3:3], PerStratum([4.0, 1.0]);
            imports = (0.2, [0.0 0.0 0.5; 0.0 0.0 0.5; 1.0 0.0 0.0]),
            spill = Redistribute([0.9 0.1 0.0; 0.1 0.9 0.0; 0.0 0.0 1.0])
        ),
        role = Step(), args = ([2.0, 3.0, 0.5], zeros(6), 2)
    ),
]

# == Groups, state and traits ==

_ngroups(m::Allocate) = length(m.offsets) - 1
@doc raw"""
Return the strata of group `p`.
"""
_group(m::Allocate, p) = view(m.strata, (m.offsets[p] + 1):m.offsets[p + 1])

# Only integers, so the extensions mark it as carrying no derivative and AD
# does not trace it.
@doc raw"""
Return the `groups`, checked, stored flat as their strata and the offsets
at which each group starts.
"""
function _flat_groups(groups)
    _check_groups(groups)
    strata = Int[k for zs in groups for k in zs]
    offsets = cumsum([0; length.(groups)])
    return strata, offsets
end

@doc raw"""
Check that the groups are disjoint vectors of positive indices, some
possibly empty; that they cover every stratum is checked once the strata
are known.
"""
function _check_groups(groups)
    isempty(groups) && throw(
        ArgumentError(
            "groups must hold at least one group, got $(_describe(groups))"
        )
    )
    for zs in groups
        zs isa AbstractVector{<:Integer} || throw(
            ArgumentError(
                "each group is a vector of stratum indices, got " *
                    "$(_describe(zs))"
            )
        )
        isempty(zs) || minimum(zs) >= 1 || throw(
            ArgumentError(
                "stratum indices start at 1, got $(minimum(zs)) in group " *
                    _describe(zs)
            )
        )
    end
    seen = zeros(Bool, maximum(zs -> maximum(zs; init = 0), groups))
    for zs in groups, k in zs
        seen[k] && throw(
            ArgumentError(
                "stratum $k is in two groups; the groups must be disjoint"
            )
        )
        seen[k] = true
    end
    return nothing
end

@doc raw"""
Check that the groups of `m` partition the `S` strata, and return `S`.
"""
function _check_partition(m::Allocate, S)
    n = length(m.strata)
    top = maximum(m.strata; init = 0)
    n == S && top <= S || throw(
        ArgumentError(
            "the groups cover $n strata with indices up to $top; they " *
                "must partition 1:$S"
        )
    )
    return S
end

# The groups hold indices, not parameters.
function param_eltype(m::Allocate)
    return promote_type(param_eltype(m.total), param_eltype(m.imports))
end

# With imports the state holds the import pattern, after the spilled values
# when there is a spill.
nstate(m::Allocate{<:Any, <:_AllocateImports}, S) = _nslots(m) * S
# Its trace is its state after each step. With `trace_imports` the imports
# follow: the part of each stratum's value placed by the import term, all
# of `φ T`, whether by the pattern or, below the floor, by the spilled
# values. A call then names the rows (`trace_rows`).
ntrace(m::_TracedImports, S) = nstate(m, S) + S
function trace_rows(m::_TracedImports, S)
    m.imports.spill === nothing && return (; pattern = S, imports = S)
    return (; spilled = S, pattern = S, imports = S)
end
function forward!(
        m::_TracedImports, ::Trace, r, v, s, v′, s′, t
    )
    S, n = length(v), length(s′)
    copyto!(view(r, 1:n), s′)
    u = m.imports.spill === nothing ? v : view(s′, 1:S)
    h = view(s′, (n - S + 1):n)
    strata, offsets = _like(v, m.strata), _like(v, m.offsets)
    _each!(
        _imports_trace_body!, Serial(), v, _ngroups(m), S,
        view(r, (n + 1):(n + S)), u, h, strata, offsets, m.total,
        m.imports.fraction, t
    )
    return nothing
end
@doc raw"""
Write group `p`'s imports into `imp`,
`a (h_k / max(Σh, ε) + (1 - r) u_k / max(Σu, ε))` with `a = T φ` and
`r = Σh / max(Σh, ε)`: the pattern's term of the step, and the share of `a`
the step gave the spilled values below the floor.
"""
function _imports_trace_body!(p, imp, u, h, strata, offsets, total, fraction, t)
    ε = eps(eltype(imp))
    zs = view(strata, (offsets[p] + 1):offsets[p + 1])
    su = zero(eltype(imp))
    sh = zero(eltype(imp))
    for k in zs
        su += u[k]
        sh += h[k]
    end
    a = param(total, p, t) * param(fraction, p, t)
    mh = max(sh, ε)
    ch, cu = a / mh, a * (1 - sh / mh) / max(su, ε)
    for k in zs
        imp[k] = ch * h[k] + cu * u[k]
    end
    return nothing
end
# The state rows' cotangents go to the state after the step; the imports'
# to the spilled values (the step's input without a spill), the pattern and
# the parameters. With `A = Σ ī_k h_k` and `B = Σ ī_k u_k` per group, the
# pattern's cotangent is `a (ī_k / m_h - A / Σh²)` above the floor and
# `a (ī_k / ε - B / (ε m_u))` below it, the spilled values' is
# `a (1 - r)(ī_k / m_u - B / m_u²)`, and `a`'s is `A / m_h + (1 - r) B / m_u`.
function pullback!(
        grads, m::_TracedImports, ::Trace, v, s, t
    )
    (; fraction, pattern, spill) = m.imports
    S, s̄′, r̄ = length(v), grads.s′, grads.trace
    n = length(s̄′)
    _add_trace!(s̄′, view(r̄, 1:n))
    ī = view(r̄, (n + 1):(n + S))
    # A loss that reads only the state's rows sends the imports nothing.
    iszero(ī) && return nothing
    _on_gpu(v) && throw(
        ArgumentError(
            "the imports in the trace of an Allocate have no pullback on a " *
                "device; read them on the host"
        )
    )
    u, h = _spilled_and_pattern(_kept_after(grads), spill, pattern, v, t)
    ū = spill === nothing ? grads.v : view(s̄′, 1:S)
    h̄ = view(s̄′, (n - S + 1):n)
    T̄ = cotangent(grads.piece, :total)
    φ̄ = cotangent(cotangent(grads.piece, :imports), :fraction)
    ε = eps(eltype(u))
    for p in 1:_ngroups(m)
        zs = _group(m, p)
        su, sh = zero(eltype(u)), zero(eltype(u))
        A, B = zero(eltype(ī)), zero(eltype(ī))
        for k in zs
            su += u[k]
            sh += h[k]
            A += ī[k] * h[k]
            B += ī[k] * u[k]
        end
        T, φ = param(m.total, p, t), param(fraction, p, t)
        a = T * φ
        mh, mu = max(sh, ε), max(su, ε)
        c = 1 - sh / mh
        ā = A / mh + c * B / mu
        add_param!(T̄, m.total, φ * ā, p, t)
        add_param!(φ̄, fraction, T * ā, p, t)
        dh = sh >= ε ? A / sh^2 : B / (mh * mu)
        du = su >= ε ? B / mu^2 : zero(B)
        for k in zs
            h̄[k] += a * (ī[k] / mh - dh)
            ū[k] += a * c * (ī[k] / mu - du)
        end
    end
    return nothing
end

function _check_modifier_strata(m::Allocate, S)
    _check_imports(m.imports, _check_partition(m, S))
    return nothing
end
@doc raw"""
Return the number of state rows per stratum: two with a spill, else one.
"""
function _nslots(m::Allocate)
    m.imports === nothing && return 1
    return m.imports.spill === nothing ? 1 : 2
end
@doc raw"""
Check the pattern and the spill of the imports against `S` strata.
"""
_check_imports(::Nothing, S) = nothing
function _check_imports(im::_AllocateImports, S)
    _check_coupling(im.pattern, S)
    im.spill === nothing && return nothing
    _check_modifier_strata(im.spill, S)
    return nothing
end
isstateless(::Allocate{<:Any, Nothing}) = true

# == Step without imports ==

# The groups are disjoint, so each is one index of the loop.
function forward!(m::Allocate{<:Any, Nothing}, ::Step, v, s, t)
    strata, offsets = _like(v, m.strata), _like(v, m.offsets)
    _each!(
        _allocate_body!, Serial(), v, _ngroups(m), length(v),
        v, strata, offsets, m.total, t
    )
    return nothing
end

@doc raw"""
Scale group `p`'s values in `v` so they sum to its total at time `t`.
"""
function _allocate_body!(p, v, strata, offsets, total, t)
    ε = eps(eltype(v))
    zs = view(strata, (offsets[p] + 1):offsets[p + 1])
    tot = zero(eltype(v))
    for k in zs
        tot += v[k]
    end
    c = param(total, p, t) / max(tot, ε)
    for k in zs
        v[k] *= c
    end
    return nothing
end

# Per group, with `a = Σ ȳ_k v_k / s_p`: the total's cotangent is `a` and
# `v̄_k = (T_p / s_p)(ȳ_k − a)`; on the floor the sum term drops.
# A total shared by the groups adds into stacked copies of its cotangent.
function pullback!(grads, m::Allocate{<:Any, Nothing}, ::Step, v, s, t)
    strata, offsets = _like(v, m.strata), _like(v, m.offsets)
    G = _ngroups(m)
    slots = _param_slots(grads.piece, m)
    accs = _accumulators(Serial(), v, G, length(v), slots)
    _reduce_blocks!(
        _allocate_back!, accs, G, grads.v, v, strata, offsets, m.total, t
    )
    _reduce!(accs)
    return nothing
end
@doc raw"""
Run the pullback of the step without imports for the groups `ps`, into
`v̄` and the total's cotangent in `acc`.
"""
function _allocate_back!(ps, acc, v̄, v, strata, offsets, total, t)
    T̄ = cotangent(_unown(acc), :total)
    ε = eps(eltype(v))
    for p in ps
        zs = view(strata, (offsets[p] + 1):offsets[p + 1])
        tot = zero(eltype(v))
        a = zero(eltype(v̄))
        for k in zs
            tot += v[k]
            a += v̄[k] * v[k]
        end
        sp = max(tot, ε)
        a /= sp
        add_param!(T̄, total, a, p, t)
        c = param(total, p, t) / sp
        on = tot >= ε
        for k in zs
            v̄[k] = c * (on ? v̄[k] - a : v̄[k])
        end
    end
    return nothing
end

# == Step with imports ==

# With imports: the spilled values `u` go into the first slot of the state
# when there is a spill (otherwise `u = v`) and the pattern `h = P v` into
# the last, then each group shares its total between them.
function forward!(m::Allocate{<:Any, <:_AllocateImports}, ::Step, v, s, t)
    (; fraction, pattern, spill) = m.imports
    S = length(v)
    h = view(s, (length(s) - S + 1):length(s))
    u = _spill!(spill, view(s, 1:S), v, t)
    forward!(pattern, Pressure(), h, v, t)
    strata, offsets = _like(v, m.strata), _like(v, m.offsets)
    _each!(
        _import_body!, Serial(), v, _ngroups(m), length(v),
        v, u, h, strata, offsets, m.total, fraction, t
    )
    return nothing
end

@doc raw"""
Return the spilled values `u = M v`, the spill's product written to `u`
rather than to `v`, or `v` without a spill.
"""
_spill!(::Nothing, u, v, t) = v
function _spill!(r::Redistribute, u, v, t)
    forward!(r.M, Pressure(), u, v, t)
    return u
end

@doc raw"""
Set group `p`'s values in `v` to its total shared between the spilled
values `u` and the pattern `h`.
"""
function _import_body!(p, v, u, h, strata, offsets, total, fraction, t)
    ε = eps(eltype(v))
    zs = view(strata, (offsets[p] + 1):offsets[p + 1])
    su = zero(eltype(v))
    sh = zero(eltype(v))
    for k in zs
        su += u[k]
        sh += h[k]
    end
    T, φ = param(total, p, t), param(fraction, p, t)
    cu, ch = _import_weights(T, φ, su, sh, ε)
    for k in zs
        v[k] = cu * u[k] + ch * h[k]
    end
    return nothing
end

# The weights have no branch on the values.
@doc raw"""
Return the weights of `u` and `h` in a group's output: a pattern summing to
less than the floor places the share `φ r` of the total, with `r = sh / ε`,
and the rest goes by `u`.
"""
function _import_weights(T, φ, su, sh, ε)
    mh = max(sh, ε)
    return T * (1 - φ * sh / mh) / max(su, ε), T * φ / mh
end

# The step keeps `u` and `h` in its state, so the reverse pass records the
# state after each step and the pullback reads them there (see
# `_pass_buffer` for the contract).
_keeps_after(::Allocate{<:Any, <:_AllocateImports}) = true

# Per group, with `a_u = Σ ȳ_k u_k / s_u` and `a_h = Σ ȳ_k h_k / s_h`:
# `ū_k = c_u (ȳ_k − a_u)` and `h̄_k = c_h (ȳ_k − a_h)`, then `ū` and `h̄` go
# back through the spill's and the pattern's transposed products.
function pullback!(
        grads, m::Allocate{<:Any, <:_AllocateImports}, ::Step, v, s, t
    )
    return _imports_pullback!(_host_imports_back!, grads, m, v, s, t)
end

# Called from the GPUArrays extension's `pullback!` method on device arrays,
# so the host method names no device code.
@doc raw"""
Run the pullback of a step with imports on device arrays.
"""
function _device_imports_pullback!(grads, m, v, s, t)
    return _imports_pullback!(_device_imports_back!, grads, m, v, s, t)
end

@doc raw"""
Run the pullback of a step with imports, with `groups_back!` the pass over
the groups.
"""
function _imports_pullback!(groups_back!::F, grads, m, v, s, t) where {F}
    (; pattern, spill) = m.imports
    v̄, s̄ = grads.v, grads.s
    S = length(v)
    h̄ = view(s̄, (length(s̄) - S + 1):length(s̄))
    īm = cotangent(grads.piece, :imports)
    T̄, φ̄ = cotangent(grads.piece, :total), cotangent(īm, :fraction)
    u, h = _spilled_and_pattern(_field(grads, :after), spill, pattern, v, t)
    pass = _field(grads, :pass)
    groups_back!(T̄, φ̄, m, v̄, h̄, u, h, t, eps(eltype(v)))
    r̄, P̄ = cotangent(īm, :spill), cotangent(īm, :pattern)
    _spill_back!(spill, r̄, v̄, s̄, v, t, _field(pass, :vc), pass)
    _pattern_back!(pattern, P̄, h̄, v̄, v, t, _field(pass, :hb))
    fill!(h̄, zero(eltype(h̄)))
    return nothing
end

@doc raw"""
Run the pass over the groups of the pullback with imports on the host.
"""
function _host_imports_back!(T̄, φ̄, m, v̄, h̄, u, h, t, ε)
    (; total, imports) = m
    for p in 1:_ngroups(m)
        zs = _group(m, p)
        _import_back!(T̄, φ̄, total, imports.fraction, v̄, h̄, u, h, zs, p, t, ε)
    end
    return nothing
end

@doc raw"""
Run group `p`'s pullback over its strata `zs`, which no other group
writes, with the floor `ε` of the state's element type.
"""
@inline function _import_back!(
        T̄, φ̄, total, fraction, v̄, h̄, u, h, zs, p, t, ε
    )
    su = zero(eltype(u))
    sh = zero(eltype(u))
    au = zero(eltype(v̄))
    ah = zero(eltype(v̄))
    for k in zs
        su += u[k]
        sh += h[k]
        au += v̄[k] * u[k]
        ah += v̄[k] * h[k]
    end
    T, φ = param(total, p, t), param(fraction, p, t)
    cu, ch = _import_weights(T, φ, su, sh, ε)
    mh = max(sh, ε)
    r = sh / mh
    au /= max(su, ε)
    ah /= mh
    add_param!(T̄, total, (1 - φ * r) * au + φ * ah, p, t)
    add_param!(φ̄, fraction, T * (ah - r * au), p, t)
    on = su >= ε
    # Below the floor `h` moves the share through `r`, not through `mh`.
    bh = sh > ε ? ah : au
    for k in zs
        ȳk = v̄[k]
        h̄[k] += ch * (ȳk - bh)
        v̄[k] = cu * (on ? ȳk - au : ȳk)
    end
    return nothing
end
@doc raw"""
Run the pass over the groups of the pullback with imports on a device, each
group's pullback one index of a kernel: groups that share the total's or the
fraction's cotangent, such as a scalar's, add into stacked copies of it, and
a per-group one is written by its group alone.
"""
function _device_imports_back!(T̄, φ̄, m, v̄, h̄, u, h, t, ε)
    G = _ngroups(m)
    strata, offsets = _like(v̄, m.strata), _like(v̄, m.offsets)
    slots = (;
        T̄ = _param_slots(T̄, m.total),
        φ̄ = _param_slots(φ̄, m.imports.fraction),
    )
    accs = _accumulators(Serial(), v̄, G, G, slots)
    _reduce_blocks!(
        _imports_back_blocks!, accs, G, m.total, m.imports.fraction,
        v̄, h̄, u, h, strata, offsets, t, ε
    )
    _reduce!(accs)
    return nothing
end
@doc raw"""
Run `_import_back!` for the groups `ps`, into the accumulators `acc`.
"""
function _imports_back_blocks!(
        ps, acc, total, fraction, v̄, h̄, u, h, strata, offsets, t, ε
    )
    (; T̄, φ̄) = _unown(acc)
    for p in ps
        zs = view(strata, (offsets[p] + 1):offsets[p + 1])
        _import_back!(T̄, φ̄, total, fraction, v̄, h̄, u, h, zs, p, t, ε)
    end
    return nothing
end

@doc raw"""
Return a step's `u` and `h`: read from the state after the step when the
reverse pass recorded it, else computed again from its input `v`.
"""
function _spilled_and_pattern(::Nothing, spill, pattern, v, t)
    S = length(v)
    buf = similar(v, 2S)
    h = view(buf, (S + 1):(2S))
    u = _spill!(spill, view(buf, 1:S), v, t)
    forward!(pattern, Pressure(), h, v, t)
    return u, h
end
function _spilled_and_pattern(after, spill, pattern, v, t)
    S = length(v)
    u = spill === nothing ? v : view(after, 1:S)
    return u, view(after, (length(after) - S + 1):length(after))
end

@doc raw"""
Return the kept state after the step in a trace pullback's `grads`, or
`nothing` when its path keeps none: settled from the field names, so it
folds however the call is inferred.
"""
_kept_after(g::NamedTuple{N}) where {N} = _kept_after(Val(:after in N), g)
_kept_after(::Val{true}, g) = g.after
_kept_after(::Val{false}, g) = nothing

@doc raw"""
Return the field `name` of `x`, or `nothing` when it has none: settled
from the type, so the branch compiles away.
"""
@inline function _field(x, name)
    return hasfield(typeof(x), name) ? getfield(x, name) : nothing
end

@doc raw"""
Run the pattern's pullback: its cotangent `h̄` to the input's,
`v̄ += Pᵀ h̄`, and to the pattern; with a column `hb` of the per-pass buffer,
the pattern's cotangent is left to `_finish_pass!`, one product for every
step.
"""
function _pattern_back!(P, P̄, h̄, v̄, v, t, ::Nothing)
    pullback!((; piece = P̄, q = h̄, p = v̄), P, Pressure(), h̄, v, t)
    return nothing
end
function _pattern_back!(P::Matrix, P̄, h̄, v̄, v, t, hb::AbstractVector)
    copyto!(hb, h̄)
    mul!(v̄, transpose(P), h̄, true, true)
    return nothing
end

# == Batched reverse pass ==

# Batching asks for a dense pattern or movement matrix with a dense mirror;
# the buffer keeps each step's `h̄` (`hb`) and spilled-value cotangent (`vc`).
# It depends on the types only, so its type infers.
function _pass_buffer(
        H, ::Type{Tp}, m::Allocate{<:Any, <:_AllocateImports}, m̄, S, T
    ) where {Tp}
    (; pattern, spill) = m.imports
    īm = cotangent(m̄, :imports)
    P̄ = cotangent(īm, :pattern)
    r̄ = cotangent(īm, :spill)
    hb = _batches(pattern, P̄) ?
        _batch_columns(H, Tp, pattern, P̄, S, T) : nothing
    vc = _batches_spill(spill, r̄) ?
        _batch_columns(H, Tp, spill.M, cotangent(r̄, :M), S, T) : nothing
    hb === nothing && vc === nothing && return nothing
    return (; hb, vc)
end
@doc raw"""
Return whether the pullback of a pattern `P` with mirror `P̄` is batched
over the pass: both dense matrices.
"""
_batches(P, P̄) = false
_batches(P::Matrix, P̄) = _array_mirror(P̄) isa Matrix
# A spill on device arrays is checked as a `Redistribute` is.
function _device_moves(m::Allocate{<:Any, <:_AllocateImports})
    return _device_moves(m.imports.spill)
end
@doc raw"""
Return whether the pullback of the spill's movement matrix, with the
spill's mirror `r̄`, is batched over the pass.
"""
_batches_spill(spill, r̄) = false
_batches_spill(r::Redistribute, r̄) = _batches(r.M, cotangent(r̄, :M))
# Every step's pullback writes its column before `_finish_pass!` reads
# any, so the buffer starts unset.
@doc raw"""
Return a buffer with a column for each of the `T` steps, after checking
that the mirror `P̄` of `P` is dense.
"""
function _batch_columns(H, ::Type{Tp}, P, P̄, S, T) where {Tp}
    _check_dense(_array_mirror(P̄), P)
    return similar(H, Tp, S, T)
end

# After the last step: `P̄ += H̄ Vᵀ` and `M̄ += Ū Vᵀ`, with `H̄` and `Ū` each
# step's cotangents of the pattern and the spilled values, and `V` each
# step's input.
function _finish_pass!(
        m̄, m::Allocate{<:Any, <:_AllocateImports}, R, b::NamedTuple, τ0
    )
    īm = cotangent(m̄, :imports)
    if b.hb !== nothing
        P̄ = _array_mirror(cotangent(īm, :pattern))
        mul!(P̄, b.hb, transpose(R.V), true, true)
    end
    if b.vc !== nothing
        M̄ = _array_mirror(cotangent(cotangent(īm, :spill), :M))
        mul!(M̄, b.vc, transpose(R.V), true, true)
    end
    return nothing
end

@doc raw"""
Send the spilled values' cotangent back through the spill's product, when
there is a spill.
"""
_spill_back!(::Nothing, r̄, v̄, s̄, v, t, vc, pass) = nothing
# The spilled values' state cotangent joins theirs, then they go back
# through the spill's product: `v̄ = Mᵀ ū` and `M̄ += ū vᵀ`.
function _spill_back!(r::Redistribute, r̄, v̄, s̄, v, t, ::Nothing, pass)
    ū = view(s̄, 1:length(v))
    ū .+= v̄
    fill!(v̄, zero(eltype(v̄)))
    M̄ = cotangent(r̄, :M)
    pullback!((; piece = M̄, q = ū, p = v̄), r.M, Pressure(), ū, v, t)
    fill!(ū, zero(eltype(ū)))
    return nothing
end
# The same with `M̄` left to `_finish_pass!`: the step keeps `ū` in the
# column `vc`.
function _spill_back!(
        r::Redistribute, r̄, v̄, s̄, v, t, vc::AbstractVector, pass
    )
    ū = view(s̄, 1:length(v))
    ū .+= v̄
    copyto!(vc, ū)
    mul!(v̄, transpose(r.M), ū)
    fill!(ū, zero(eltype(ū)))
    return nothing
end
