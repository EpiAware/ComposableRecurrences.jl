# The rule's reverse pass of a call `(op, args)` against ForwardDiff, over
# every float leaf of the operator and its arguments, with no AD backend.
# Written once and run on the unit tests' own models and across the
# scenario registry (`ADFixtures.calls`).
using ComposableRecurrences: ComposableRecurrences as CR
using ForwardDiff: ForwardDiff
using LinearAlgebra: Diagonal
using Random: Xoshiro, randn
using SparseArrays: SparseMatrixCSC, nonzeros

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
    return reduce(
        vcat, map(mirror_vec, values(x̄), values(x)); init = Float64[]
    )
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
    return (
        ; history = randlike(rng, y.history), states = randlike(rng, y.states),
    )
end
randlike(rng, y) = y
dotall(a::AbstractArray{<:Real}, b::AbstractArray) = sum(a .* b)
dotall(a::NamedTuple, b::CR.State) = dotall(a.history, b.history) + dotall(
    a.states, b.states
)
dotall(a::Union{Tuple, NamedTuple}, b) = sum(
    map(dotall, values(a), values(b)); init = 0.0
)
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
