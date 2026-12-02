# == Linear steps ==

# The step keeps no state, so its state stays at the default zeros.
@doc raw"""
Return the matrix `A` of the step `v′ = A v` of a modifier `m` declared
linear, over `S` strata, by stepping each unit vector.
"""
function _step_matrix(m, S::Integer)
    nstate(m, S) == S || throw(
        ArgumentError(
            "$(_describe(m)) is declared linear, so it keeps no state of its " *
                "own and nstate is left at its default, S = $S; got " *
                "$(nstate(m, S))"
        )
    )
    T = float(param_eltype(m))
    A = zeros(T, S, S)::AbstractMatrix
    s = zeros(T, S)
    for b in 1:S
        A[b, b] = one(T)
        _vector_step!(nothing, m, view(A, :, b), s, 1)
    end
    return A
end

# The step `v′ = A v` of a whole-step modifier declared linear, run in its
# place. The state, zero, holds `A v` during the step.
struct _LinearStep{M <: AbstractMatrix}
    A::M
end
function forward!(m::_LinearStep, ::Step, v, s, t)
    forward!(m.A, Pressure(), s, v, t)
    copyto!(v, s)
    fill!(s, zero(eltype(s)))
    return nothing
end
# `v̄ = Aᵀ v̄′` and `Ā += v̄′ vᵀ`; the state after the step is zero whatever
# came before, so its cotangent goes nowhere.
function pullback!(grads, m::_LinearStep, ::Step, v, s, t)
    v̄, s̄ = grads.v, grads.s
    copyto!(s̄, v̄)
    fill!(v̄, zero(eltype(v̄)))
    piece = cotangent(grads.piece, :A)
    pullback!((; piece, q = s̄, p = v̄), m.A, Pressure(), nothing, v, t)
    fill!(s̄, zero(eltype(s̄)))
    return nothing
end

@implements PieceInterface{(:nstate, :pullback)} _LinearStep [
    Arguments(;
        piece = _LinearStep([0.9 0.3; 0.2 1.1]),
        role = Step(), args = ([2.0, 3.0], [0.0, 0.0], 1)
    ),
]
