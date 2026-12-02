# Checks written once on a call `(op, args)` and run across the scenario
# registry (`ADFixtures.calls`): the rule's reverse pass against ForwardDiff,
# and a run on device arrays against the host. Included by the unit tests'
# snippets and by the device jobs (`test/opencl`, `test/cuda`), which pass
# their own array type.
using Adapt: Adapt, adapt
using ComposableRecurrences: ComposableRecurrences as CR
using ForwardDiff: ForwardDiff
using LinearAlgebra: Diagonal
using Random: Xoshiro, randn
using GPUArrays: AbstractGPUSparseMatrixCSR
using SparseArrays: SparseMatrixCSC, nonzeros, nzrange, rowvals

# A zero cotangent mirror: arrays for float arrays, a `Ref` for a float
# scalar, NamedTuples for structs, `nothing` where there is none.
zero_mirror(x::AbstractFloat) = Ref(zero(x))
zero_mirror(x::AbstractArray{<:AbstractFloat}) = zero(x)
# Ragged columns: one mirror per column.
zero_mirror(x::AbstractArray{<:AbstractArray{<:AbstractFloat}}) = map(zero, x)
zero_mirror(x::SparseMatrixCSC{<:AbstractFloat}) = (; nzval = zero(nonzeros(x)))
zero_mirror(x::Diagonal{<:AbstractFloat}) = (; diag = zero_mirror(x.diag))
zero_mirror(x::Union{Tuple, NamedTuple}) = map(zero_mirror, x)
zero_mirror(::Union{Real, AbstractArray, Nothing, Symbol}) = nothing
function zero_mirror(x)
    n = fieldnames(typeof(x))
    return NamedTuple{n}(map(k -> zero_mirror(getfield(x, k)), n))
end

# The mirror's float leaves in the order `CR._params` gives the primal's.
mirror_vec(x̄::Base.RefValue, x) = [x̄[]]
mirror_vec(x̄::AbstractArray, x) = vec(Array(x̄))
# Ragged columns are not among `CR._params`, so the reference has no entry
# for them.
function mirror_vec(x̄::AbstractArray{<:AbstractArray}, x)
    CR._nparams(x) == 0 && return Float64[]
    return reduce(vcat, map(vec, x̄); init = Float64[])
end
mirror_vec(x̄::Nothing, x) = zeros(CR._nparams(x))
mirror_vec(x̄, x::SparseMatrixCSC) = Array(x̄.nzval)
mirror_vec(x̄, x::Diagonal) = mirror_vec(x̄.diag, x.diag)
mirror_vec(::Nothing, x::Diagonal) = zeros(CR._nparams(x))
function mirror_vec(x̄, x::Union{Tuple, NamedTuple})
    return reduce(vcat, map(mirror_vec, values(x̄), values(x)); init = Float64[])
end
function mirror_vec(x̄, x)
    n = fieldnames(typeof(x))
    return reduce(
        vcat, map(k -> mirror_vec(getfield(x̄, k), getfield(x, k)), n);
        init = Float64[]
    )
end

# An output cotangent with the shape of the output `y`, and its product
# with an output.
randlike(rng, y::AbstractArray{<:AbstractFloat}) = randn(rng, size(y))
randlike(rng, y::Union{Tuple, NamedTuple}) = map(z -> randlike(rng, z), y)
function randlike(rng, y::CR.State)
    return (; history = randlike(rng, y.history), states = randlike(rng, y.states))
end
randlike(rng, y) = y
dotall(a::AbstractArray{<:Real}, b::AbstractArray) = sum(a .* b)
dotall(a::NamedTuple, b::CR.State) = dotall(a.history, b.history) + dotall(a.states, b.states)
dotall(a::Union{Tuple, NamedTuple}, b) = sum(map(dotall, values(a), values(b)); init = 0.0)
dotall(a, b) = 0.0

# One tag and a fixed chunk for every reference gradient, so the dual code
# compiled for one check is reused by the others in the same process,
# whatever their operator or number of parameters. The tag is a package
# function, as a type defined in a test item would be new in each item.
function _gradient_config(f, θ)
    chunk = ForwardDiff.Chunk{min(8, length(θ))}()
    tag = ForwardDiff.Tag(CR._run_forward, eltype(θ))
    return ForwardDiff.GradientConfig(f, θ, chunk, tag)
end

# The cotangents the rule's reverse pass gives every float leaf of
# `(op, args...)` for the output cotangent `ȳ`, as a mirror.
function rule_cotangents(op, args, ȳ, cache; piece = zero_mirror(op))
    ms = (piece, zero_mirror(args)...)
    grads = (; piece, y = ȳ, args = Base.tail(ms))
    CR._run_pullback!(grads, op, cache)
    return ms
end

# `pullback!` of `op` at `args` against ForwardDiff, over every float leaf
# of `(op, args...)`.
function pullback_matches(op, args...; rng = Xoshiro(1), rtol = 1.0e-8)
    xs = (op, args...)
    y, cache = CR._run_forward(xs...)
    ȳ = randlike(rng, y)
    θ = CR._params(xs)
    f = θ -> dotall(ȳ, first(CR._run_forward(CR._rebuild(xs, θ)...)))
    ref = ForwardDiff.gradient(f, θ, _gradient_config(f, θ), Val(false))
    got = mirror_vec(rule_cotangents(op, args, ȳ, cache), xs)
    ok = isapprox(got, ref; rtol, atol = 1.0e-10)
    ok || @info "pullback mismatch" op maximum(abs.(got .- ref))
    return ok
end

# Whether a call takes the rule, as the package routes it.
takes_rule(op, args) = CR._route_val(op, args...) === Val(:rule)

# == On device arrays ==

# Where a call's arrays go: dense arrays to the array type `array`, and a
# host sparse matrix to `sparse` of it, a device sparse type, as each array
# package moves its own. `sparse = nothing` leaves no way to move one, for a
# package without sparse matrices.
struct ToDevice{A, S}
    array::A
    sparse::S
end
ToDevice(array) = ToDevice(array, nothing)
Adapt.adapt_storage(to::ToDevice, x::AbstractArray) = adapt(to.array, x)
function Adapt.adapt_storage(to::ToDevice, x::SparseMatrixCSC)
    to.sparse === nothing &&
        throw(ArgumentError("no device sparse matrix type to move a sparse matrix to"))
    return to.sparse(x)
end

# `op` with every array on the device, as a user moves an operator. The
# wrappers a record or `contributions` builds around an operator hold the
# operator the user moved.
moved(to, w::CR._WithState) = CR._WithState(adapt(to, w.r))
moved(to, w::CR._WithTrace) = CR._WithTrace(adapt(to, w.op), w.sel)
moved(to, w::CR._Contributions) = CR._Contributions(adapt(to, w.c), w.indexing)
moved(to, op) = adapt(to, op)

# Whether the device values `a` equal the host values `b`.
agree(a::AbstractArray, b::AbstractArray; kw...) = isapprox(Array(a), b; kw...)
function agree(a::Union{Tuple, NamedTuple}, b::Union{Tuple, NamedTuple}; kw...)
    return all(map((x, y) -> agree(x, y; kw...), values(a), values(b)))
end
function agree(a::CR.State, b::CR.State; kw...)
    return a.t == b.t && agree(a.history, b.history; kw...) &&
        agree(a.states, b.states; kw...)
end
agree(a, b; kw...) = a == b

# The float leaves of the mirror `x̄` of `x` as one host vector, in an order
# that does not depend on how `x` is stored: a device holds ragged columns
# as one flat vector and a sparse matrix by row, where the host holds a
# vector of columns and stores by column, so a sparse matrix's cotangent is
# laid out as the dense matrix.
leaves(x̄::Nothing, x) = Float64[]
leaves(x̄::Base.RefValue, x) = Float64[x̄[]]
leaves(x̄::AbstractArray{<:AbstractFloat}, x) = Float64.(vec(Array(x̄)))
function leaves(x̄::AbstractArray, x)
    return reduce(vcat, map(c -> leaves(c, nothing), x̄); init = Float64[])
end
function leaves(x̄::Tuple, x)
    return reduce(vcat, map(leaves, x̄, values(x)); init = Float64[])
end
function leaves(x̄::NamedTuple, x)
    sparse_pattern(x) === nothing || return sparse_leaves(x̄, x)
    return reduce(
        vcat, map(k -> leaves(getfield(x̄, k), getfield(x, k)), keys(x̄));
        init = Float64[]
    )
end
# The rows and columns of a sparse matrix's stored entries, in storage
# order, by column on the host and by row in a device's CSR form; `nothing`
# for anything else.
sparse_pattern(x) = nothing
function sparse_pattern(x::SparseMatrixCSC)
    cols = [j for j in 1:size(x, 2) for _ in nzrange(x, j)]
    return rowvals(x), cols, size(x)
end
function sparse_pattern(x::AbstractGPUSparseMatrixCSR)
    ptr, m = Array(x.rowPtr), size(x, 1)
    rows = [i for i in 1:m for _ in ptr[i]:(ptr[i + 1] - 1)]
    return rows, Array(x.colVal), size(x)
end
function sparse_leaves(x̄, x)
    rows, cols, dims = sparse_pattern(x)
    dense = zeros(dims)
    for (i, j, v) in zip(rows, cols, Array(only(values(x̄))))
        dense[i, j] += v
    end
    return vec(dense)
end

# Whether every array of the output `y` is one of the device's.
on_device(to, y::AbstractArray) = y isa to.array
on_device(to, y::Union{Tuple, NamedTuple}) = all(z -> on_device(to, z), values(y))
on_device(to, y::CR.State) = on_device(to, y.history) && on_device(to, y.states)
on_device(to, y) = true

"""
    device_run(to::ToDevice, op, args; rtol)

Runs the call `(op, args)` on the host and with every array moved to the
device `to`, and compares them.
Returns `(; values, arrays, rule, cotangents)`: whether the device output
equals the host's, whether it is made of device arrays, whether the call
takes the rule on the device, and, where it does, whether the cotangents
of the rule's reverse pass equal the host's (`nothing` where it does not).
"""
function device_run(to::ToDevice, op, args; rtol = 1.0e-8, rng = Xoshiro(1))
    opd, argsd = moved(to, op), adapt(to, args)
    y, cache = CR._run_forward(op, args...)
    yd, cached = CR._run_forward(opd, argsd...)
    values = agree(yd, y; rtol)
    arrays = on_device(to, yd)
    rule = takes_rule(opd, argsd)
    rule || return (; values, arrays, rule, cotangents = nothing)
    ȳ = randlike(rng, y)
    # The device operator's mirror as the package lays it out for its
    # storage.
    host = rule_cotangents(op, args, ȳ, cache)
    device = rule_cotangents(
        opd, argsd, adapt(to, ȳ), cached; piece = CR._zero_mirror(opd)
    )
    xs, xsd = (op, args...), (opd, argsd...)
    cotangents = isapprox(leaves(device, xsd), leaves(host, xs); rtol)
    return (; values, arrays, rule, cotangents)
end

# == Resumed runs ==

"""
    resumed_run(op::CR.Recurrence, args)

The outputs of the recurrence call `(op, args)` run whole, and run in two
parts: to a middle step, stopped with its state, then resumed from that
state to the end.
Returns `(; whole, head, tail, state)`.
"""
function resumed_run(op::CR.Recurrence, args)
    gain, add, h, s0, τ0, stop = args
    whole = first(CR._run_forward(op, args...))
    last = τ0 + size(whole, ndims(whole)) - 1
    mid = (τ0 + last) ÷ 2
    stopped = CR._WithState(op)
    head, state = first(CR._run_forward(stopped, gain, add, h, s0, τ0, mid))
    rest = CR._run_args(op, gain, nothing, state, add, CR._start(state))
    tail = first(CR._run_forward(op, rest..., last))
    return (; whole, head, tail, state)
end
# Whether the two parts joined in time are the whole run.
function resumes(run; kw...)
    joined = cat(Array(run.head), Array(run.tail); dims = ndims(run.whole))
    return isapprox(joined, Array(run.whole); kw...)
end
