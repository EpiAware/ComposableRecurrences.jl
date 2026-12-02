# A call `(op, args)` run on device arrays against the host, and a
# recurrence resumed part-way against its whole run. Written once and run
# across the scenario registry (`ADFixtures.calls`) by the unit tests on
# JLArrays and by the device jobs (`test/device/registry.jl`) on their own
# array type. Needs `rule.jl`.
using Adapt: Adapt, adapt
using GPUArrays: AbstractGPUSparseMatrixCSR
using SparseArrays: nzrange, rowvals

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
