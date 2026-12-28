# The benchmark matrix cases: realistic operator and model losses at a
# chosen size, shared by `benchmark/benchmarks.jl` (the CI subset) and
# `benchmark/matrix.jl` (the full grid).
#
# Each case builds a scalar loss `f(θ)` of a flat parameter vector holding
# every differentiable slot, in two arms: `rule` calls the operator as a user
# would, `NoAdjoint` wraps it so the AD backend differentiates the forward
# loop itself. Headline cases add baseline arms written without the package
# (`matrix_naive.jl`): the same loss as a hand loop or an `accumulate`.
# Inputs are deterministic (no RNG), so every revision and process times the
# same numbers.
module MatrixCases

using ComposableRecurrences
using ComposableRecurrences: Derived, Recent
using ComposableRecurrences: ComposableRecurrences as CR, NoAdjoint
using LinearAlgebra: I, dot, mul!
import Mooncake
using SparseArrays: SparseMatrixCSC, nonzeros, sparse
using ..ADFixtures: supports,
    _TWIN_REQUIRES,
    IN_PLACE,
    PURE_STEP,
    @in_place,
    @pointwise,
    depletion,
    added,
    clamped,
    returning_state,
    returning_trace,
    returning_pressure,
    resumed
using ..ADFixtures: AddMean, AddMeanHand, Pool, Renorm

export Size, Case, CASES, TIERS, case, sizes, build, arms, pending_cases,
    available

"A problem size: `T` steps, `L` lags (or delays) and `S` strata."
struct Size
    T::Int
    L::Int
    S::Int
end
Size(; T, L, S = 1) = Size(T, L, S)
Base.show(io::IO, z::Size) = print(io, "T", z.T, "_L", z.L, "_S", z.S)

@doc raw"""
A matrix case: `loss(wrap, z)` returns `(f, θ)` where `f(θ)` is the scalar
loss with the operator wrapped by `wrap` (`identity` or `NoAdjoint`) and `θ`
is the flat parameter vector at size `z`. `strata` lists the strata counts
the case is meaningful at; `sparse` marks a sparse coupling.
"""
struct Case
    name::String
    description::String
    loss::Function
    strata::Vector{Int}
    sparse::Bool
end

# Deterministic pseudo-noise in [-1, 1].
_noise(a, b) = sin(12.9898 * a + 78.233 * b)
_weights(T) = [_noise(t, 1) for t in 1:T]
_weights(S, T) = [_noise(t, k + 1) for k in 1:S, t in 1:T]
_gi(L) = (g = exp.(-0.2 .* (1:L)); g ./ sum(g))

# Consecutive blocks of `θ` with the given shapes.
function _unpack(θ, shapes...)
    ends = cumsum(map(prod, shapes))
    return map(shapes, ends) do sh, e
        reshape(view(θ, (e - prod(sh) + 1):e), sh...)
    end
end

_flat(xs...) = reduce(vcat, map(vec, xs))

# Single renewal, log loss.
function renewal(wrap, z::Size)
    (; T, L) = z
    W = _weights(T)
    f = function (θ)
        g, logh, logR = _unpack(θ, (L,), (L,), (T,))
        y = wrap(Recurrence(g))(exp.(logR); history = exp.(logh))
        return sum(W .* log.(y))
    end
    return f, _flat(
            _gi(L), fill(log(10.0), L), [0.05 * _noise(t, 2) for t in 1:T]
        )
end

# Seeded renewal with hazard depletion: the pool starts at the population
# less the seed.
function renewal_depletion(wrap, z::Size)
    (; T, L) = z
    W = _weights(T)
    N = 1.0e5
    f = function (θ)
        g, logh, logR = _unpack(θ, (L,), (L,), (T,))
        seed = exp.(logh)
        d = depletion(N; pool0 = max(N - sum(seed), zero(eltype(θ))))
        y = wrap(Recurrence(g; modifiers = (d,)))(exp.(logR); history = seed)
        return sum(W .* log.(y))
    end
    return f, _flat(
            _gi(L), fill(log(10.0), L), [
                0.05 + 0.05 * _noise(t, 3) for t in 1:T
            ]
        )
end

# A run a step at a time, as a filter or an online forecast makes it:
# independent strata with a pool each, the first step from the history and
# each later one a call resumed from the state the one before returned.
# The gain is one series over time, read at absolute time.
_step_history(S, L) = [5.0 + _noise(k, l) for k in 1:S, l in 1:L]
function resumed_steps(wrap, z::Size)
    (; T, L, S) = z
    W = _weights(S, T)
    pop = CR.PerStratum(fill(1.0e5, S))
    h = _step_history(S, L)
    f = function (θ)
        g, logR = _unpack(θ, (L,), (T,))
        r = wrap(Recurrence(g; modifiers = (depletion(pop),)))
        gain = exp.(logR)
        y, state = returning_state(r, gain; history = h, stop = 1)
        total = sum(view(W, :, 1) .* log.(vec(y)))
        for t in 2:T
            y, state = returning_state(r, gain; state, stop = t)
            total += sum(view(W, :, t) .* log.(vec(y)))
        end
        return total
    end
    return f, _flat(_gi(L), [0.05 * _noise(t, 2) for t in 1:T])
end
# The same steps by hand in one buffer, time × strata, with nothing copied
# between steps.
function resumed_steps_hand(z::Size)
    (; T, L, S) = z
    W = _weights(S, T)
    N = 1.0e5
    h = _step_history(S, L)
    f = function (θ)
        g, logR = _unpack(θ, (L,), (T,))
        V = eltype(θ)
        B = Matrix{V}(undef, L + T, S)
        pool = fill(V(N), S)
        total = zero(V)
        @inbounds for k in 1:S, l in 1:L
            B[l, k] = h[k, l]
        end
        @inbounds for t in 1:T
            R = exp(logR[t])
            for k in 1:S
                p = zero(V)
                for l in 1:L
                    p += g[l] * B[L + t - l, k]
                end
                y = -pool[k] * expm1(-R * p / N)
                pool[k] -= y
                B[L + t, k] = y
                total += W[k, t] * log(y)
            end
        end
        return total
    end
    return f, _flat(_gi(L), [0.05 * _noise(t, 2) for t in 1:T])
end

# Strata with dense mixing and floored depletion (the 5-strata bar at S = 5,
# the zones at S = 50).
function strata_mixing(wrap, z::Size)
    (; T, L, S) = z
    W = _weights(S, T)
    pop = CR.PerStratum(fill(1.0e5, S))
    f = function (θ)
        g, K, logh, logR = _unpack(θ, (L,), (S, S), (S, L), (S, T))
        r = Recurrence(
            g; coupling = K, modifiers = (depletion(pop; form = CR.Floor()),)
        )
        return sum(W .* log.(wrap(r)(exp.(logR); history = exp.(logh))))
    end
    K0 = 0.8I(S) .+ 0.2 / S .* ones(S, S)
    return f, _flat(
            _gi(L), Matrix(K0), fill(log(5.0), S, L), 0.1 .+ 0.05 .* _weights(
                S, T
            )
        )
end

# Independent strata (identity coupling) with floored depletion: the
# large-scale point's dense-free renewal.
function strata_independent(wrap, z::Size)
    (; T, L, S) = z
    W = _weights(S, T)
    pop = CR.PerStratum(fill(1.0e5, S))
    f = function (θ)
        g, logh, logR = _unpack(θ, (L,), (S, L), (S, T))
        r = Recurrence(g; modifiers = (depletion(pop; form = CR.Floor()),))
        return sum(W .* log.(wrap(r)(exp.(logR); history = exp.(logh))))
    end
    return f, _flat(_gi(L), fill(log(5.0), S, L), 0.1 .+ 0.05 .* _weights(S, T))
end

# Strata mixing through a kernel per pair of strata, with floored depletion:
# each stratum's force reads every stratum's own past at its own weights.
function strata_pairwise(wrap, z::Size)
    (; T, L, S) = z
    W = _weights(S, T)
    pop = CR.PerStratum(fill(1.0e5, S))
    f = function (θ)
        A, logh, logR = _unpack(θ, (S, S, L), (S, L), (S, T))
        r = Recurrence(
            Pairwise(A); modifiers = (depletion(pop; form = CR.Floor()),)
        )
        return sum(W .* log.(wrap(r)(exp.(logR); history = exp.(logh))))
    end
    K0 = 0.8I(S) .+ 0.2 / S .* ones(S, S)
    A0 = [K0[a, b] * g for a in 1:S, b in 1:S, g in _gi(L)]
    return f, _flat(A0, fill(log(5.0), S, L), 0.1 .+ 0.05 .* _weights(S, T))
end

# Two routes with floored depletion: dense mixing on a short kernel, and a
# sparse ring on a kernel delayed by half its length, as community and
# funeral transmission. The same model as `strata_pairwise` with
# `A = K₁ ⊗ g₁ + K₂ ⊗ g₂`, held as its routes.
function strata_routes(wrap, z::Size)
    (; T, L, S) = z
    W = _weights(S, T)
    pop = CR.PerStratum(fill(1.0e5, S))
    K2 = _ring(S)
    n2 = length(nonzeros(K2))
    L1 = cld(L, 2)
    f = function (θ)
        K1, g1, v, g2, logh, logR = _unpack(
            θ, (S, S), (L1,), (n2,), (L,), (S, L), (S, T)
        )
        Ks = SparseMatrixCSC(S, S, K2.colptr, K2.rowval, collect(v))
        r = Recurrence(
            Pairwise(K1 => g1, Ks => g2);
            modifiers = (depletion(pop; form = CR.Floor()),)
        )
        return sum(W .* log.(wrap(r)(exp.(logR); history = exp.(logh))))
    end
    K0 = 0.6I(S) .+ 0.2 / S .* ones(S, S)
    g20 = [l > L ÷ 2 ? 1.0 : 0.0 for l in 1:L]
    return f, _flat(
            Matrix(K0), _gi(L1), 0.2 .* nonzeros(K2), g20 ./ sum(g20), fill(
                log(5.0), S, L
            ),
            0.1 .+ 0.05 .* _weights(S, T),
        )
end

# A ring of neighbours: self plus two either side, rows sum to one.
function _ring(S)
    I_, J_, V_ = Int[], Int[], Float64[]
    for i in 1:S, d in -2:2
        push!(I_, i)
        push!(J_, mod1(i + d, S))
        push!(V_, d == 0 ? 0.8 : 0.05)
    end
    return sparse(I_, J_, V_, S, S)
end

# Zones on a sparse ring coupling with floored depletion.
function zones_sparse(wrap, z::Size)
    (; T, L, S) = z
    W = _weights(S, T)
    K0 = _ring(S)
    pop = CR.PerStratum(fill(1.0e5, S))
    f = function (θ)
        g, v, logh, logR = _unpack(
            θ, (L,), (length(nonzeros(K0)),), (S, L), (S, T)
        )
        K = SparseMatrixCSC(S, S, K0.colptr, K0.rowval, collect(v))
        r = Recurrence(
            g; coupling = K, modifiers = (depletion(pop; form = CR.Floor()),)
        )
        return sum(W .* log.(wrap(r)(exp.(logR); history = exp.(logh))))
    end
    return f, _flat(
            _gi(L),
            nonzeros(K0),
            fill(log(5.0), S, L),
            0.1 .+ 0.05 .* _weights(S, T)
        )
end

# The BVD patch model: importation by redistribution, then seeded hazard
# depletion per patch.
function bvd_patch(wrap, z::Size)
    (; T, L, S) = z
    W = _weights(S, T)
    N = fill(1.0e5, S)
    f = function (θ)
        g, K, logh, logR, ε = _unpack(θ, (L,), (S, S), (S, L), (S, T), (1,))
        seeds = exp.(logh)
        pool0 = CR.PerStratum(max.(N .- vec(sum(seeds; dims = 2)), 0))
        mods = (
            CR.Redistribute(K, only(ε)),
            depletion(CR.PerStratum(N); pool0),
        )
        y = wrap(Recurrence(g; modifiers = mods))(exp.(logR); history = seeds)
        return sum(W .* log.(y))
    end
    # Each column sums to 0.2 at any number of patches, so no share is negative.
    K0 = 0.2 / max(S - 1, 1) .* (ones(S, S) .- I(S))
    return f, _flat(
            _gi(L), K0, fill(log(5.0), S, L), 0.1 .+ 0.05 .* _weights(S, T), [
                0.5,
            ]
        )
end

# The BVD renewal and patch models as the backend calls them: the series
# cover the seed's `L` days too, the run starts on day `L + 1`, the seed is
# joined in front of the output, and the patch call takes its trace. `T` counts
# the days after the seed.
function bvd_renewal_call_rule(wrap, g, seed, R, N)
    L = length(seed)
    d = depletion(N; pool0 = max(N - sum(seed), zero(eltype(seed))))
    r = wrap(Recurrence(g; modifiers = (d,)))
    return vcat(seed, r(R; history = seed, start = L + 1))
end
function bvd_renewal_call(run)
    return function (wrap, z::Size)
        (; T, L) = z
        W = _weights(L + T)
        N = 1.0e5
        f = function (θ)
            g, logh, logR = _unpack(θ, (L,), (L,), (L + T,))
            return sum(W .* log.(run(wrap, g, exp.(logh), exp.(logR), N)))
        end
        θ = _flat(
            _gi(L), fill(log(10.0), L), [
                0.2 + 0.1 * _noise(t, 10) for t in 1:(L + T)
            ]
        )
        return f, θ
    end
end
function bvd_patches_call_rule(wrap, g, K, seeds, R, ε, N)
    L = size(seeds, 2)
    pool0 = CR.PerStratum(max.(N .- vec(sum(seeds; dims = 2)), 0))
    mods = (
        CR.Redistribute(K, ε),
        depletion(CR.PerStratum(N); pool0),
    )
    r = wrap(Recurrence(g; modifiers = mods))
    y, _ = returning_trace(r, R; history = seeds, start = L + 1)
    return hcat(seeds, y)
end
function bvd_patches_call(run)
    return function (wrap, z::Size)
        (; T, L, S) = z
        W = _weights(S, L + T)
        N = fill(1.0e5, S)
        f = function (θ)
            g, K, logh, logR, ε = _unpack(
                θ, (L,), (S, S), (S, L), (S, L + T), (S, L + T)
            )
            y = run(wrap, g, K, exp.(logh), exp.(logR), ε, N)
            return sum(W .* log.(y))
        end
        θ = _flat(
            _gi(L), 0.05 .* (ones(S, S) .- I(S)), fill(log(5.0), S, L),
            [0.2 + 0.1 * _noise(t, k + 11) for k in 1:S, t in 1:(L + T)],
            [0.3 + 0.1 * _noise(t, k + 12) for k in 1:S, t in 1:(L + T)]
        )
        return f, θ
    end
end

# A pool of susceptibles `S` and protected `V`, drawn from at weight `σ` on
# `V`, with the doses moving `S` into `V` and any further `flows`.
function _leaky(N, doses, σ, flows...)
    return CR.Depletion(
        N, CR.Hazard(; weights = (S = 1, V = σ)),
        CR.Flow(:S => :V, doses; form = CR.Truncate()), flows...; pools = (
            :S, :V,
        )
    )
end

# Strata with leaky vaccination: doses move susceptibles into a protected
# pool drawn from at relative susceptibility σ.
function strata_vaccination(wrap, z::Size)
    (; T, L, S) = z
    W = _weights(S, T)
    pop = CR.PerStratum(fill(1.0e5, S))
    f = function (θ)
        g, logh, logR, doses, σ = _unpack(θ, (L,), (S, L), (S, T), (S, T), (1,))
        d = _leaky(pop, TimeVarying(PerStratum(doses)), only(σ))
        r = Recurrence(g; modifiers = (d,))
        return sum(W .* log.(wrap(r)(exp.(logR); history = exp.(logh))))
    end
    doses = [100.0 * (1 + _noise(t, k + 9)) for k in 1:S, t in 1:T]
    return f, _flat(
            _gi(L),
            fill(log(5.0), S, L),
            0.1 .+ 0.05 .* _weights(S, T),
            doses,
            [0.3]
        )
end

# Leaky vaccination whose protection wanes back to the susceptible pool at
# a rate per stratum and time.
function strata_waning(wrap, z::Size)
    (; T, L, S) = z
    W = _weights(S, T)
    pop = CR.PerStratum(fill(1.0e5, S))
    f = function (θ)
        g, logh, logR, doses, σ, ω = _unpack(
            θ, (L,), (S, L), (S, T), (S, T), (1,), (S, T)
        )
        d = _leaky(
            pop, TimeVarying(PerStratum(doses)), only(σ),
            CR.Flow(:V => :S, TimeVarying(PerStratum(ω)))
        )
        r = Recurrence(g; modifiers = (d,))
        return sum(W .* log.(wrap(r)(exp.(logR); history = exp.(logh))))
    end
    # Names the loss does not use, so it does not capture them.
    doses0 = [100.0 * (1 + _noise(t, k + 9)) for k in 1:S, t in 1:T]
    ω0 = [0.02 * (1 + 0.5 * _noise(t, k + 13)) for k in 1:S, t in 1:T]
    logR0 = 0.1 .+ 0.05 .* _weights(S, T)
    return f, _flat(_gi(L), fill(log(5.0), S, L), logR0, doses0, [0.3], ω0)
end

# Wards whose suspected patients are confirmed at a rate or ruled out as a
# share, and whose confirmed patients are discharged at a rate and
# transferred out in counts. The compartments are the strata, suspected
# then confirmed, and admissions enter both.
function ward_flows(wrap, z::Size)
    (; T, S) = z
    W = _weights(2S, T)
    f = function (θ)
        adm, confirm, ruleout, discharge, transfer = _unpack(
            θ, (2S, T), (S,), (T,), (1,), (S, T)
        )
        flows = CR.Depletion(
            CR.Flow(:suspected => :confirmed, PerStratum(confirm)),
            CR.Flow(:suspected => 0, TimeVarying(ruleout); form = CR.Share()),
            CR.Flow(:confirmed => 0, only(discharge)),
            CR.Flow(
                :confirmed => 0, TimeVarying(PerStratum(transfer));
                form = CR.Truncate()
            ); pools = (:suspected, :confirmed)
        )
        r = Recurrence([1.0]; modifiers = (flows,))
        return sum(W .* wrap(r)(; history = zeros(2S, 1), add = adm, stop = T))
    end
    # Names the loss does not use, so it does not capture them.
    adm0 = [10.0 * (1 + 0.5 * _noise(t, k + 5)) for k in 1:(2S), t in 1:T]
    out0 = [2.0 * (1 + 0.5 * _noise(t, k + 7)) for k in 1:S, t in 1:T]
    return f, _flat(adm0, fill(0.3, S), 0.2 .+ 0.05 .* _weights(T), [0.1], out0)
end

# BVD's unmixed zone split: the zones renew from their own infections and
# each group of zones (a province) takes its total from outside, shared by
# the force each zone earns. Five zones per group.
function zone_allocate(wrap, z::Size)
    (; T, L, S) = z
    W = _weights(S, T)
    P = max(S ÷ 5, 1)
    edges = round.(Int, range(0, S; length = P + 1))
    groups = [(edges[p] + 1):edges[p + 1] for p in 1:P]
    f = function (θ)
        g, logh, logR, logtot = _unpack(θ, (L,), (S, L), (S, T), (P, T))
        split = CR.Allocate(groups, TimeVarying(PerStratum(exp.(logtot))))
        r = Recurrence(g; modifiers = (split,))
        return sum(W .* log.(wrap(r)(exp.(logR); history = exp.(logh))))
    end
    logtot = [log(50.0) + 0.2 * _noise(t, p + 7) for p in 1:P, t in 1:T]
    return f, _flat(_gi(L), fill(log(5.0), S, L), 0.1 .* _weights(S, T), logtot)
end

# Isolation beds: each of the first half of the strata admits its cases up
# to its free beds, where they transmit less, and its overflow goes to its
# partner in the second half. Smoothed, with a tenth of the occupancy
# leaving each day before the admissions.
function capacity_beds(wrap, z::Size)
    (; T, L, S) = z
    W = _weights(S, T)
    P = S ÷ 2
    G = PerStratum([(k <= P ? 0.5 : 1.0) * g for k in 1:S, g in _gi(L)])
    f = function (θ)
        logh, logR, logC = _unpack(θ, (S, L), (S, T), (P,))
        beds = CR.Depletion(
            PerStratum(exp.(logC)), CR.Flow(:O => 0, 0.1; form = CR.Share()),
            CR.Truncate(0.1; into = :O, overflow = CR.ToStratum()); pools = (
                :O,
            )
        )
        r = Recurrence(G; modifiers = (beds,))
        return sum(W .* log.(wrap(r)(exp.(logR); history = exp.(logh))))
    end
    return f, _flat(
            fill(log(5.0), S, L), 0.4 .+ 0.1 .* _weights(S, T), fill(
                log(20.0), P
            )
        )
end

# A renewal whose kernel belongs to each infector's own infection time
# (Primary indexing), seeded at times 1 to L.
function renewal_primary(wrap, z::Size)
    (; T, L) = z
    W = _weights(T)
    f = function (θ)
        K, logh, logR = _unpack(θ, (L, T), (L,), (T,))
        r = wrap(Recurrence(TimeVarying(K, CR.Primary())))
        y = r(exp.(logR); history = exp.(logh), start = L + 1)
        return sum(W[(L + 1):end] .* log.(y))
    end
    K0 = [g * (1 - 0.3 * (c > T ÷ 2)) for g in _gi(L), c in 1:T]
    return f, _flat(K0, fill(log(10.0), L), [0.05 * _noise(t, 2) for t in 1:T])
end

# A fixed reporting delay with history.
function delay_fixed(wrap, z::Size)
    (; T, L) = z
    W = _weights(T)
    f = function (θ)
        g, h, x = _unpack(θ, (L,), (L,), (T,))
        return sum(
            W .* wrap(Convolution(vcat(zero(eltype(θ)), g)))(x; history = h)
        )
    end
    return f, _flat(_gi(L), ones(L), [1.0 + 0.5 * _noise(t, 4) for t in 1:T])
end

# The same delay with its input as a matrix of one stratum.
function delay_row(wrap, z::Size)
    (; T, L) = z
    W = reshape(_weights(T), 1, T)
    f = function (θ)
        g, h, x = _unpack(θ, (L,), (1, L), (1, T))
        return sum(
            W .* wrap(Convolution(vcat(zero(eltype(θ)), g)))(x; history = h)
        )
    end
    return f, last(delay_fixed(wrap, z))
end

# The growth rate of each stratum, with a generation interval they share.
# `growth` is not an operator, so there is nothing to wrap.
function growth_shared(wrap, z::Size)
    (; L, S) = z
    f = function (θ)
        g, R = _unpack(θ, (L,), (S,))
        r = Recurrence(collect(g))
        return sum(CR.growth(r, PerStratum(collect(R))).rate)
    end
    return f, _flat(_gi(L), [1.0 + 0.4 * _noise(k, 3) for k in 1:S])
end

# A time-varying per-stratum delay, indexed by output (secondary) or input
# (primary) time.
function _delay_varying(wrap, z::Size, indexing)
    (; T, L, S) = z
    W = _weights(S, T)
    f = function (θ)
        G, X = _unpack(θ, (S, L, T), (S, T))
        kernel = TimeVarying(PerStratum(G), indexing)
        return sum(W .* wrap(Convolution(kernel))(X))
    end
    G0 = repeat(reshape(_gi(L), 1, L, 1), S, 1, T)
    return f, _flat(G0, 1.0 .+ 0.5 .* _weights(S, T))
end
delay_secondary(wrap, z::Size) = _delay_varying(wrap, z, CR.Secondary())
delay_primary(wrap, z::Size) = _delay_varying(wrap, z, CR.Primary())

# The getting-started model: three towns under a gravity coupling, per-town
# hazard depletion, then a reporting delay. The loss weights the reports and
# `θ` is the reproduction number of every town on every day. At `L = 6` the
# kernels are the page's own.
const TOWN_POP = [60_000.0, 25_000.0, 10_000.0]
const TOWN_DIST = [0.0 20.0 45.0; 20.0 0.0 30.0; 45.0 30.0 0.0]

"The towns' populations and gravity coupling."
function towns()
    pop = TOWN_POP
    gravity = [a == b ? 0.0 : pop[b] / TOWN_DIST[a, b]^2 for a in 1:3, b in 1:3]
    K = 0.98 * [a == b for a in 1:3, b in 1:3] +
        0.02 * gravity ./ sum(gravity; dims = 2)
    return pop, K
end
overview_gi(L) = L == 6 ? [0.05, 0.2, 0.3, 0.25, 0.12, 0.08] : _gi(L)
function overview_delay(L)
    return L == 6 ? [0.0, 0.1, 0.25, 0.3, 0.2, 0.1, 0.05] : vcat(0.0, _gi(L))
end
overview_seed(S, L) = [k == 1 ? 10.0 : 0.0 for k in 1:S, _ in 1:L]
overview_R(S, T) = [t < T ÷ 2 ? 1.5 : 0.8 for _ in 1:S, t in 1:T]

function overview(wrap, z::Size)
    (; T, L, S) = z
    pop, K = towns()
    seed = overview_seed(S, L)
    W = _weights(S, T)
    renewal = Recurrence(
        overview_gi(L); coupling = K,
        modifiers = (CR.Depletion(PerStratum(pop)),)
    )
    delay = Convolution(overview_delay(L))
    f = function (θ)
        R = reshape(θ, S, T)
        return sum(W .* wrap(delay)(wrap(renewal)(R; history = seed)))
    end
    return f, vec(overview_R(S, T))
end

# An AR(2) latent process driven by additive innovations; `L` is unused.
function ar(wrap, z::Size)
    (; T) = z
    W = _weights(T)
    f = function (θ)
        φ, h, ϵ = _unpack(θ, (2,), (2,), (T,))
        return sum(W .* wrap(Recurrence(φ))(; history = h, add = ϵ))
    end
    return f, _flat([0.6, 0.2], [0.1, -0.1], [0.1 * _noise(t, 5) for t in 1:T])
end

# A random walk, a unit lag-1 recurrence from a seed with the seed in
# front; `L` is unused. As the loop's loss does, the operator is built once,
# the seed and innovations are read as views and the seed's term is added
# apart, so the loss measures the run rather than its own setup.
function random_walk(wrap, z::Size)
    (; T) = z
    W = [_noise(t, 9) for t in 1:(T + 1)]
    w0, Wt = W[1], W[2:end]
    op = wrap(Recurrence([1.0]))
    f = function (θ)
        walk = op(; history = view(θ, 1:1), add = view(θ, 2:(T + 1)))
        return w0 * θ[1] + sum(Wt .* walk)
    end
    return f, _flat([0.1], [0.1 * _noise(t, 10) for t in 1:T])
end

# An AR(1) latent process with a differentiated coefficient; `L` is unused.
function ar1(wrap, z::Size)
    (; T) = z
    W = _weights(T)
    f = function (θ)
        φ, h, ϵ = _unpack(θ, (1,), (1,), (T,))
        return sum(W .* wrap(Recurrence(φ))(; history = h, add = ϵ))
    end
    return f, _flat([0.7], [0.1], [0.1 * _noise(t, 11) for t in 1:T])
end

# Delay convolutions shaped as a delay-distribution package calls them: a
# lag-0-first pmf over a single series with no history, the loss weighting
# every output (or, `masked`, only the last 14).
function _conv_inputs(T, L)
    pmf = [0.5 + 0.5 * _noise(i, 7) for i in 1:L] ./ L
    x = [50.0 + 40.0 * _noise(t, 8) for t in 1:T]
    return pmf, x, collect(range(0.5, 2.0; length = T))
end

function conv_fixed(wrap, z::Size)
    (; T, L) = z
    pmf, x, w = _conv_inputs(T, L)
    f = θ -> sum(w .* wrap(Convolution(θ[1:L]))(θ[(L + 1):end]))
    return f, vcat(pmf, x)
end

function conv_masked(wrap, z::Size)
    (; T, L) = z
    pmf, x, w = _conv_inputs(T, L)
    f = θ -> sum(
        w[(T - 13):T] .*
            wrap(Convolution(θ[1:L]))(θ[(L + 1):end]; start = T - 13)
    )
    return f, vcat(pmf, x)
end

function _conv_matrix(wrap, z::Size, indexing)
    (; T, L) = z
    pmf, x, w = _conv_inputs(T, L)
    P = [pmf[i] * (1 + 0.1 * _noise(i, t)) for i in 1:L, t in 1:T]
    f = function (θ)
        K = TimeVarying(reshape(θ[1:(L * T)], L, T), indexing)
        return sum(w .* wrap(Convolution(K))(θ[(L * T + 1):end]))
    end
    return f, vcat(vec(P), x)
end
conv_primary(wrap, z::Size) = _conv_matrix(wrap, z, CR.Primary())
conv_secondary(wrap, z::Size) = _conv_matrix(wrap, z, CR.Secondary())

# The `conv_primary` pmfs truncated at the horizon and given as a vector of
# columns, as a delay-distribution package returns them: column `τ` holds
# delays 0 to `min(L, T - τ + 1) - 1`.
_horizon(T, L) = [min(L, T - τ + 1) for τ in 1:T]
function _columns(v, ns)
    o = cumsum([0; ns])
    return [v[(o[τ] + 1):o[τ + 1]] for τ in eachindex(ns)]
end
function _ragged_inputs(z::Size)
    (; T, L) = z
    pmf, x, w = _conv_inputs(T, L)
    ns = _horizon(T, L)
    v = [pmf[i] * (1 + 0.1 * _noise(i, t)) for t in 1:T for i in 1:ns[t]]
    return ns, w, vcat(v, x)
end
function conv_primary_ragged(wrap, z::Size)
    ns, w, θ0 = _ragged_inputs(z)
    n = sum(ns)
    f = function (θ)
        K = TimeVarying(_columns(view(θ, 1:n), ns), CR.Primary())
        return sum(w .* wrap(Convolution(K))(θ[(n + 1):end]))
    end
    return f, θ0
end

# Kernels from change points (`tv_piecewise_*`): `k` segments of equal
# length, each with its own kernel, against the dense `TimeVarying` that
# repeats each segment's kernel over its times (`tv_dense_*`, five segments)
# and the fixed kernel (`conv_fixed`, `renewal`). The parameters are the
# segments' kernels, lags × segments, then the inputs.
_cp_starts(T, k) = [1 + (j - 1) * (T ÷ k) for j in 1:k]
_cp_values(L, k) = [g * (1 + 0.1 * _noise(j, 11)) for g in _gi(L), j in 1:k]
# `cols[t]` is the segment of time `t`, found once outside the loss.
_cp_cols(starts, T) = [count(<=(t), starts) for t in 1:T]
function _cp_kernel(K, starts, cols, indexing)
    return TimeVarying(
        [starts[j] => K[:, j] for j in eachindex(starts)], indexing
    )
end
_dense_kernel(K, starts, cols, indexing) = TimeVarying(K[:, cols], indexing)
function _conv_cp(wrap, z::Size, indexing, k, kernel)
    (; T, L) = z
    _, x, w = _conv_inputs(T, L)
    starts = _cp_starts(T, k)
    cols = _cp_cols(starts, T)
    f = function (θ)
        K = reshape(θ[1:(L * k)], L, k)
        c = Convolution(kernel(K, starts, cols, indexing))
        return sum(w .* wrap(c)(θ[(L * k + 1):end]))
    end
    return f, vcat(vec(_cp_values(L, k)), x)
end
# A `Primary()` renewal is seeded at times 1 to L, as `renewal_primary` is.
_cp_start(::CR.Secondary, L) = 1
_cp_start(::CR.Primary, L) = L + 1
function _renewal_cp(wrap, z::Size, indexing, k, kernel)
    (; T, L) = z
    W = _weights(T)
    starts = _cp_starts(T, k)
    t0 = _cp_start(indexing, L)
    cols = _cp_cols(starts, T)
    f = function (θ)
        K, logh, logR = _unpack(θ, (L, k), (L,), (T,))
        r = wrap(Recurrence(kernel(K, starts, cols, indexing)))
        y = r(exp.(logR); history = exp.(logh), start = t0)
        return sum(W[t0:end] .* log.(y))
    end
    θ = _flat(
        _cp_values(L, k), fill(log(10.0), L), [0.05 * _noise(t, 2) for t in 1:T]
    )
    return f, θ
end
for (name, op) in (("", _conv_cp), ("renewal_", _renewal_cp)),
        (ix, indexing) in (
            ("secondary", CR.Secondary()), ("primary", CR.Primary()),
        )
    for k in (2, 5)
        @eval $(Symbol("tv_piecewise_", name, ix, "_k", k))(wrap, z::Size) =
            $op(wrap, z, $indexing, $k, _cp_kernel)
    end
    @eval $(Symbol("tv_dense_", name, ix))(wrap, z::Size) =
        $op(wrap, z, $indexing, 5, _dense_kernel)
end

# A reported delay: a fixed pmf, an ascertainment per output time and a
# baseline added after the delay.
function conv_gain(wrap, z::Size)
    (; T, L) = z
    pmf, x, w = _conv_inputs(T, L)
    ρ = [0.3 + 0.1 * _noise(t, 9) for t in 1:T]
    f = function (θ)
        g, r = θ[1:L], θ[(L + 1):(L + T)]
        a, u = θ[(L + T + 1):(L + 2T)], θ[(L + 2T + 1):end]
        return sum(w .* wrap(Convolution(g))(u; gain = r, add = a))
    end
    return f, _flat(pmf, ρ, fill(2.0, T), x)
end

# A reporting triangle: the `conv_primary` pmfs spread over the lags before
# the sum, scaled by one ascertainment.
function triangle(wrap, z::Size)
    (; T, L) = z
    pmf, x, w = _conv_inputs(T, L)
    P = [pmf[i] * (1 + 0.1 * _noise(i, t)) for i in 1:L, t in 1:T]
    W = [w[t] * _noise(d, t) for d in 1:L, t in 1:T]
    f = function (θ)
        K = TimeVarying(reshape(θ[1:(L * T)], L, T), CR.Primary())
        u = θ[(L * T + 1):(L * T + T)]
        return sum(
            W .* CR.contributions(wrap(Convolution(K)), u; gain = θ[end])
        )
    end
    return f, vcat(vec(P), x, 0.4)
end

# Multi-type branching-process extinction by generation: a negative
# binomial probability generating function per stratum, iterated through a
# generation interval and a mixing matrix.
_nb_pgf(q, θ) = (θ.p / (1 - (1 - θ.p) * q))^θ.r
# The partial derivatives of `_nb_pgf` in `q` and in `θ`, in closed form, as
# the transform tutorial's local rule gives them: from the step's output
# `y`, so the reverse pass does not recompute the power.
function _nb_pgf_derivative(q, θ, y)
    D = 1 - (1 - θ.p) * q
    ∂θ = (; r = y * log(θ.p / D), p = y * θ.r * (1 - q) / (θ.p * D))
    return y * θ.r * (1 - θ.p) / D, ∂θ
end
# The same map as a callable struct with its local rule, on a release with
# the `Local` role; earlier ones take the derivative as a keyword.
struct _NBPGF end
(::_NBPGF)(q, θ) = _nb_pgf(q, θ)
const LOCAL_RULES = isdefined(ComposableRecurrences, :Local)
@static if LOCAL_RULES
    function CR.pullback!(grads, ::_NBPGF, ::CR.Local, y, q, θ)
        return _nb_pgf_derivative(q, θ, y)
    end
end
function _nb_pgf_transform(θ)
    LOCAL_RULES && return CR.Transform(_NBPGF(), θ)
    return CR.Transform(_nb_pgf, θ; derivative = _nb_pgf_derivative)
end
function transform(wrap, z::Size)
    (; T, L, S) = z
    W = _weights(S, T)
    K = S == 1 ? ones(
            1, 1
        ) : fill(0.2 / (S - 1), S, S) + (0.8 - 0.2 / (S - 1)) * I
    f = function (θ)
        g, r, p = _unpack(θ, (L,), (S,), (S,))
        m = _nb_pgf_transform((; r = PerStratum(r), p = PerStratum(p)))
        y = wrap(Recurrence(g; coupling = K, modifiers = (m,)))(
            ; history = zeros(S, L), stop = T
        )
        return sum(W .* y)
    end
    return f, _flat(_gi(L), fill(0.5, S), [0.2 + 0.2 * k / S for k in 1:S])
end

# Behaviour change driven by the incidence each stratum sees through a
# contact matrix: a gain multiplier read from the last week's outputs of
# every stratum.
function recent_coupled(wrap, z::Size)
    (; T, L, S) = z
    W = _weights(S, T)
    f = function (θ)
        g, C, logh, logR = _unpack(θ, (L,), (S, S), (S, L), (S, T))
        β = Derived(exp, -0.01 * CR.Recent(7; coupling = C))
        r = Recurrence(g; modifiers = (CR.Transform(*, β),))
        return sum(W .* log.(wrap(r)(exp.(logR); history = exp.(logh))))
    end
    C0 = fill(1.0 / S, S, S)
    return f, _flat(
            _gi(L), C0, fill(log(5.0), S, L), 0.1 .+ 0.05 .* _weights(S, T)
        )
end

# A seeded renewal with hazard depletion and imports both before the draw,
# taken from the pool, and after it, added on top.
function renewal_imports(wrap, z::Size)
    (; T, L) = z
    W = _weights(T)
    N = 1.0e5
    f = function (θ)
        g, logh, logR, before, after = _unpack(θ, (L,), (L,), (T,), (T,), (T,))
        r = Recurrence(g; modifiers = (depletion(N), added(TimeVarying(after))))
        y = wrap(r)(exp.(logR); history = exp.(logh), add = before)
        return sum(W .* log.(y))
    end
    ι = [t <= 10 ? 3.0 : 0.1 for t in 1:T]
    logR = [0.05 + 0.05 * _noise(t, 14) for t in 1:T]
    return f, _flat(_gi(L), fill(log(10.0), L), logR, ι, ι)
end

# A renewal over strata with each value clamped to its stratum's bounds.
function renewal_clamp(wrap, z::Size)
    (; T, L, S) = z
    W = _weights(S, T)
    R = [1.1 + 0.3 * sin(t / 9 + k) for k in 1:S, t in 1:T]
    f = function (θ)
        g, lo, hi = _unpack(θ, (L,), (S,), (S,))
        r = Recurrence(
            g; modifiers = (clamped(CR.PerStratum(lo), CR.PerStratum(hi)),)
        )
        return sum(W .* wrap(r)(R; history = ones(S, L)))
    end
    return f, _flat(_gi(L), fill(0.5, S), fill(4.0, S))
end

# Clinical outcomes as a chain of delays: onsets after infections, then
# admissions and deaths, each with its probability as the gain.
function outcome_chain(wrap, z::Size)
    (; T, L) = z
    W = _weights(T)
    V = [_noise(t, 15) for t in 1:T]
    f = function (θ)
        d1, d2, d3, p, x = _unpack(θ, (L,), (L,), (L,), (2,), (T,))
        onsets = wrap(Convolution(d1))(x)
        admissions = wrap(Convolution(d2))(onsets; gain = p[1])
        deaths = wrap(Convolution(d3))(admissions; gain = p[2])
        return sum(W .* admissions) + sum(V .* deaths)
    end
    x = [100.0 + 50.0 * _noise(t, 16) for t in 1:T]
    return f, _flat(_gi(L), _gi(L), _gi(L), [0.1, 0.25], x)
end

# A renewal run to half way, returning its state, then continued from it
# to the end, as a forecast is.
function renewal_forecast(wrap, z::Size)
    (; T, L) = z
    W = _weights(T)
    f = function (θ)
        g, logh, logR = _unpack(θ, (L,), (L,), (T,))
        r = wrap(Recurrence(g))
        R = exp.(logR)
        fitted, st = returning_state(r, R; history = exp.(logh), stop = T ÷ 2)
        forecast = resumed(r, R; state = st)
        return sum(W .* log.(vcat(fitted, forecast)))
    end
    return f, _flat(
            _gi(L), fill(log(10.0), L), [0.05 * _noise(t, 2) for t in 1:T]
        )
end

# The effective reproduction number of the towns' depleted run: each day's
# infections over the renewal sum they come from, read from the run's trace
# where the release records it, else from a second pass.
const TRACE_PRESSURE = isdefined(CR, :_TracedPressure)
function reproduction(wrap, z::Size)
    (; T, L, S) = z
    pop, K = towns()
    seed = overview_seed(S, L)
    W = _weights(S, T)
    f = function (θ)
        g, logR = _unpack(θ, (L,), (S, T))
        r = Recurrence(
            g; coupling = K, modifiers = (CR.Depletion(PerStratum(pop)),)
        )
        if TRACE_PRESSURE
            y, tr = returning_pressure(wrap(r), exp.(logR); history = seed)
            return sum(W .* y ./ tr.pressure)
        end
        y = wrap(r)(exp.(logR); history = seed)
        sums = K * wrap(Convolution(vcat(zero(eltype(θ)), g)))(
            y; history = seed
        )
        return sum(W .* y ./ sums)
    end
    return f, _flat(overview_gi(L), log.(overview_R(S, T)))
end

# The same from `pressure`, a second pass over the run's outputs.
function reproduction_pressure(wrap, z::Size)
    (; T, L, S) = z
    pop, K = towns()
    seed = overview_seed(S, L)
    W = _weights(S, T)
    f = function (θ)
        g, logR = _unpack(θ, (L,), (S, T))
        d = CR.Depletion(PerStratum(pop))
        r = Recurrence(g; coupling = K, modifiers = (d,))
        y = wrap(r)(exp.(logR); history = seed)
        return sum(W .* y ./ CR.pressure(r, y; history = seed))
    end
    return f, _flat(overview_gi(L), log.(overview_R(S, T)))
end

"The cases, in report order."
const CASES = [
    Case(
        "overview", "three towns, gravity, hazard depletion, delay", overview,
        [3], false,
    ),
    Case("renewal", "single renewal", renewal, [1], false),
    Case(
        "renewal_depletion", "seeded renewal, hazard depletion",
        renewal_depletion, [1], false,
    ),
    Case(
        "strata_mixing", "dense mixing, floored depletion", strata_mixing,
        [5, 50], false,
    ),
    Case(
        "strata_independent", "identity coupling, floored depletion",
        strata_independent, [5, 50, 500], false,
    ),
    Case(
        "strata_pairwise", "kernel per pair of strata, floored depletion",
        strata_pairwise, [5, 50], false,
    ),
    Case(
        "strata_routes", "dense and sparse routes, floored depletion",
        strata_routes, [5, 50], true,
    ),
    Case(
        "zones_sparse", "sparse ring coupling, floored depletion",
        zones_sparse, [50, 500], true,
    ),
    Case(
        "bvd_patch", "importation redistribution, seeded hazard depletion",
        bvd_patch, [5, 50], false,
    ),
    Case(
        "bvd_renewal_call",
        "BVD renewal as called: seeded, joined, hazard depletion",
        bvd_renewal_call(bvd_renewal_call_rule), [1], false,
    ),
    Case(
        "bvd_patches_call", "BVD patches as called: seeded, joined, traced",
        bvd_patches_call(bvd_patches_call_rule), [1, 5, 11], false,
    ),
    Case(
        "strata_vaccination", "leaky vaccination into a protected pool",
        strata_vaccination, [5, 50], false,
    ),
    Case(
        "strata_waning", "leaky vaccination with waning protection",
        strata_waning, [5, 50], false,
    ),
    Case(
        "ward_flows", "wards with rate, share and count flows",
        ward_flows, [1, 5, 50], false,
    ),
    Case(
        "zone_allocate", "zones sharing exogenous group totals",
        zone_allocate, [5, 50], false,
    ),
    Case(
        "renewal_primary", "renewal with a kernel per infection time",
        renewal_primary, [1], false,
    ),
    Case("delay_fixed", "fixed delay with history", delay_fixed, [1], false),
    Case(
        "delay_row", "fixed delay of a matrix of one stratum", delay_row, [1],
        false,
    ),
    Case(
        "growth_shared", "growth rate of each stratum, one kernel",
        growth_shared, [1, 3, 50], false,
    ),
    Case(
        "delay_secondary", "time-varying delay by output time",
        delay_secondary, [5, 50], false,
    ),
    Case(
        "delay_primary", "time-varying delay by input time", delay_primary,
        [5, 50], false,
    ),
    Case("ar", "AR(2) with additive innovations", ar, [1], false),
    Case(
        "random_walk", "unit lag-1 random walk with its seed in front",
        random_walk, [1], false,
    ),
    Case("ar1", "AR(1) with additive innovations", ar1, [1], false),
    Case("conv_fixed", "fixed pmf, no history", conv_fixed, [1], false),
    Case(
        "conv_masked", "fixed pmf, last 14 outputs", conv_masked, [1], false,
    ),
    Case(
        "conv_primary", "pmf per input time (L × T)", conv_primary, [1],
        false,
    ),
    Case(
        "conv_secondary", "pmf per output time (L × T)", conv_secondary, [1],
        false,
    ),
    Case(
        "conv_primary_ragged", "pmf per input time, ragged at the horizon",
        conv_primary_ragged, [1], false,
    ),
    Case(
        "conv_gain", "fixed pmf with ascertainment and a baseline",
        conv_gain, [1], false,
    ),
    Case(
        "triangle", "reporting triangle, pmf per input time (L × T)",
        triangle, [1], false,
    ),
    Case(
        "tv_piecewise_secondary_k2", "pmf per output time from 2 change points",
        tv_piecewise_secondary_k2, [1], false,
    ),
    Case(
        "tv_piecewise_secondary_k5", "pmf per output time from 5 change points",
        tv_piecewise_secondary_k5, [1], false,
    ),
    Case(
        "tv_piecewise_primary_k2", "pmf per input time from 2 change points",
        tv_piecewise_primary_k2, [1], false,
    ),
    Case(
        "tv_piecewise_primary_k5", "pmf per input time from 5 change points",
        tv_piecewise_primary_k5, [1], false,
    ),
    Case(
        "tv_dense_secondary", "pmf per output time, 5 segments as L × T",
        tv_dense_secondary, [1], false,
    ),
    Case(
        "tv_dense_primary", "pmf per input time, 5 segments as L × T",
        tv_dense_primary, [1], false,
    ),
    Case(
        "tv_piecewise_renewal_secondary_k2",
        "renewal, kernel per time from 2 change points",
        tv_piecewise_renewal_secondary_k2, [1], false,
    ),
    Case(
        "tv_piecewise_renewal_secondary_k5",
        "renewal, kernel per time from 5 change points",
        tv_piecewise_renewal_secondary_k5, [1], false,
    ),
    Case(
        "tv_piecewise_renewal_primary_k2",
        "renewal, kernel per infection time from 2 change points",
        tv_piecewise_renewal_primary_k2, [1], false,
    ),
    Case(
        "tv_piecewise_renewal_primary_k5",
        "renewal, kernel per infection time from 5 change points",
        tv_piecewise_renewal_primary_k5, [1], false,
    ),
    Case(
        "tv_dense_renewal_secondary",
        "renewal, kernel per time, 5 segments as L × T",
        tv_dense_renewal_secondary, [1], false,
    ),
    Case(
        "tv_dense_renewal_primary",
        "renewal, kernel per infection time, 5 segments as L × T",
        tv_dense_renewal_primary, [1], false,
    ),
    Case(
        "transform", "per-stratum PGF iteration, Transform modifier",
        transform, [5, 50], false,
    ),
    Case(
        "capacity_beds",
        "isolation beds with overflow, a pool filled up to capacity",
        capacity_beds, [20, 50], false,
    ),
    Case(
        "recent_coupled",
        "feedback from recent incidence through a contact matrix",
        recent_coupled, [20, 50], false,
    ),
    Case(
        "renewal_imports",
        "seeded renewal, hazard depletion, imports before and after",
        renewal_imports, [1], false,
    ),
    Case(
        "renewal_clamp",
        "renewal over strata, each value clamped to its bounds",
        renewal_clamp, [1, 5, 20], false,
    ),
    Case(
        "outcome_chain", "onsets, admissions and deaths as a chain of delays",
        outcome_chain, [1], false,
    ),
    Case(
        "renewal_forecast",
        "renewal run to half way, then continued from its state",
        renewal_forecast, [1], false,
    ),
    Case(
        "reproduction",
        "effective reproduction number of the towns' depleted run",
        reproduction, [3], false,
    ),
    Case(
        "reproduction_pressure",
        "the same reproduction number from pressure(r, y)",
        reproduction_pressure, [3], false,
    ),
]

"Sparse cases whose `loop` arm reads the coupling's arrays itself, with no " *
    "sparse `mul!`."
const DIRECT_SPARSE_LOOPS = Set(["strata_routes"])

"Cases not yet on `main`, listed so the report shows them as pending."
pending_cases() = Tuple{String, String}[]

# The features each case needs beyond the first release, by case name, as
# `ADFixtures._REQUIRES` for the scenarios. A case not listed needs none.
const REQUIRES = Dict{String, Tuple{Vararg{Symbol}}}(
    "bvd_patch" => (:_kernel_movement,),
    "bvd_bins" => (:window_sums,),
    "bvd_bin_rows" => (:window_sums,),
    "bvd_window_reports" => (:window_sums,),
    "bvd_patches_call" => (:_kernel_movement, :_WithTrace),
    "zone_allocate" => (:Allocate,),
    "strata_routes" => (:_Routes,),
    "strata_vaccination" => (:depletion_pools,),
    "ward_flows" => (:depletion_pools,),
    "strata_waning" => (:depletion_pools,),
    "transform" => (:Transform,),
    "growth_shared" => (:growth,),
    "capacity_beds" => (:pool_fill,),
    # The coupling on `Recent` came after `Recent`.
    "recent_coupled" => (:Recent, :_reads_across),
    "renewal_primary" => (:primary_recurrence,),
    "conv_primary_ragged" => (:_Ragged,),
    "conv_gain" => (:contributions,),
    # A gain on a `Convolution` came with `contributions`.
    "outcome_chain" => (:contributions,),
    "renewal_forecast" => (:resume_state,),
    "triangle" => (:contributions,),
    "reproduction_pressure" => (:pressure,),
)
# Kernels from change points came with `_Piecewise`.
const PIECEWISE_CASES = [
    "tv_piecewise_$(op)$(ix)_k$(k)" for op in ("", "renewal_"),
        ix in ("secondary", "primary") for k in (2, 5)
]
const DENSE_CASES = [
    "tv_dense_$(op)$(ix)" for op in ("", "renewal_") for ix in (
            "secondary", "primary",
        )
]
foreach(n -> REQUIRES[n] = (:_Piecewise,), PIECEWISE_CASES)
# A renewal whose kernel varies by infection time needs a `Primary()`
# time-varying kernel in `Recurrence`; the other dense cases need nothing.
REQUIRES["tv_dense_renewal_primary"] = (:primary_recurrence,)
const PIECEWISE_SIZES = [
    (T = 200, L = 20), (T = 400, L = 20), (T = 200, L = 60), (T = 400, L = 60),
]

@doc raw"""
    available(c::Case, arm = "rule")

Whether the loaded ComposableRecurrences can run case `c` in arm `arm`.
The benchmark history workflow builds the cases against older releases.
The `NoAdjoint` and `local` arms also need the analytic adjoint
(`uses_adjoint`).
"""
function available(c::Case, arm::AbstractString = "rule")
    arm == "local" && PURE_STEP && !LOCAL_ROUTE && !LOCAL_STEP && return false
    extra = arm in ("NoAdjoint", "local") ? _TWIN_REQUIRES : ()
    return supports(get(REQUIRES, c.name, ())..., extra...)
end

"The case called `name`."
case(name) = CASES[findfirst(c -> c.name == name, CASES)]

# The tutorials' models in the `docs` tier, each at one size with its
# strata.
const TUTORIAL_CASES = [
    name => [(T = 200, L = 20, S = S)] for (name, S) in (
            "renewal_depletion" => 1,
            "strata_waning" => 1,
            "renewal_imports" => 1,
            "outcome_chain" => 1, "renewal_forecast" => 1, "reproduction" => 3,
            "strata_routes" => 5,
            "ward_flows" => 1,
            "ar" => 1,
            "transform" => 5,
        )
]
# The tutorial's 15-day delay, so ForwardDiff takes all its parameters.
push!(TUTORIAL_CASES, "delay_primary" => [(T = 200, L = 15, S = 1)])

@doc raw"""
The size tiers. `smoke` checks every case at a tiny size; `docs` is the
getting-started model at the page's size and at T 200, L 20, the
tutorials' models at T 200 with their own lags and strata, and the backend
kernels of the case study at their own sizes; `convolved`
holds the delay-distribution shapes; `ci` is the AirspeedVelocity subset;
`realistic` spans T 200-400, L 20-60 and S 1 to 50; `large` is S = 500,
T = 2000; `lag1` is the unit lag-1 processes at T 8 to 1000.
"""
const TIERS = Dict(
    "smoke" => (
        cases = [c.name for c in CASES],
        sizes = [(T = 20, L = 4)],
        strata = [1, 3, 5, 50],
    ),
    "ci" => (
        cases = [
            "overview",
            "renewal",
            "strata_mixing",
            "bvd_patch",
            "bvd_renewal_call",
            "bvd_patches_call", "delay_fixed", "delay_row", "growth_shared",
            "conv_fixed",
            "tv_piecewise_secondary_k5",
            "tv_piecewise_primary_k5",
            "tv_piecewise_renewal_secondary_k5",
            "tv_piecewise_renewal_primary_k5",
            "random_walk",
        ],
        sizes = [(T = 200, L = 20)],
        strata = [1, 3, 5],
        # A random walk at the length of a latent-process package's own
        # benchmark fixtures.
        bycase = Dict("random_walk" => [(T = 30, L = 1)]),
    ),
    "docs" => (
        cases = ["overview", first.(TUTORIAL_CASES)...],
        sizes = [(T = 100, L = 6), (T = 200, L = 20)],
        strata = [1, 3],
        bycase = Dict{String, Vector{NamedTuple}}(TUTORIAL_CASES),
    ),
    "convolved" => (
        cases = [
            "conv_fixed", "conv_masked", "conv_primary", "conv_secondary",
            "conv_primary_ragged", "conv_gain", "triangle", "renewal",
            PIECEWISE_CASES..., DENSE_CASES...,
        ],
        sizes = [(T = 400, L = 60), (T = 100, L = 10)],
        strata = [1],
        bycase = Dict(
            "conv_primary" => [(T = 400, L = 60)],
            "conv_primary_ragged" => [(T = 400, L = 60)],
            "triangle" => [(T = 400, L = 60)],
            "conv_secondary" => [(T = 100, L = 10)],
            # The change-point cases and the kernels they compare with.
            (
                n => PIECEWISE_SIZES
                    for n in ["renewal", PIECEWISE_CASES..., DENSE_CASES...]
            )...,
            "conv_fixed" => [PIECEWISE_SIZES; (T = 100, L = 10)],
        ),
    ),
    "realistic" => (
        cases = filter(
            n -> !startswith(n, "conv_") && !startswith(n, "tv_"), [
                c.name for c in CASES
            ]
        ),
        sizes = [(T = 200, L = 20), (T = 400, L = 60)],
        strata = [1, 3, 5, 20, 50],
    ),
    "large" => (
        cases = ["strata_independent", "zones_sparse", "delay_fixed"],
        sizes = [(T = 2000, L = 20)],
        strata = [1, 500],
    ),
    "lag1" => (
        cases = ["random_walk", "ar1"],
        sizes = [
            (T = 8, L = 1), (T = 30, L = 1), (T = 100, L = 1), (
                T = 1000, L = 1,
            ),
        ],
        strata = [1],
    ),
)

"The sizes of case `c` in tier `tier`."
function sizes(c::Case, tier)
    spec = TIERS[tier]
    c.name in spec.cases || return Size[]
    strata = intersect(c.strata, spec.strata)
    szs = haskey(
            spec, :bycase
        ) ? get(spec.bycase, c.name, spec.sizes) : spec.sizes
    # A size that gives its strata keeps them.
    return [
        Size(sz.T, sz.L, S) for sz in szs
            for S in (haskey(sz, :S) ? [sz.S] : strata)
    ]
end

# Baseline arms without the package, by case name: `arm => builder(z)`.
const BASELINES = Dict{String, Vector{Pair{String, Function}}}()

# A run a step at a time, in a tier of its own at the strata counts of a
# particle filter, with the same steps by hand as its baseline.
push!(
    CASES, Case(
        "resumed_steps", "a pool per stratum, one resumed call a step",
        resumed_steps, [1, 100, 1000, 10000], false
    )
)
TIERS["stepwise"] = (
    cases = ["resumed_steps"], sizes = [(T = 20, L = 14)],
    strata = [1, 100, 1000, 10000],
)
BASELINES["resumed_steps"] = ["loop" => resumed_steps_hand]

@doc raw"""
A pointwise modifier with its hand-written `pullback!` hidden, so the rule
differentiates its step locally with `ForwardDiff` in its place.
"""
struct LocalStep{M}
    m::M
end
# Releases that hide a pure step's `step_pullback` themselves have
# `_local_route`, and releases before the pure step hide a `pullback!`. Older
# releases, which the history workflow loads, have no adjoints.
const LOCAL_ROUTE = isdefined(CR, :_local_route)
const LOCAL_STEP = PURE_STEP && !LOCAL_ROUTE && isdefined(CR, :_in_step)
if LOCAL_STEP
    # The wrapper has no `step_pullback`, so the rule takes the local
    # derivative, and it reads and adds the wrapped modifier's parameters. The
    # step and the init are inlined, so it adds no call per step.
    @inline CR.step(w::LocalStep, θ, v, s) = @inline CR.step(w.m, θ, v, s)
    @inline CR.init(w::LocalStep, θ, h) = @inline CR.init(w.m, θ, h)
    @inline function CR.trace(w::LocalStep, θ, v, s, v′, s′)
        return @inline CR.trace(w.m, θ, v, s, v′, s′)
    end
    CR._in_step(w::LocalStep) = LocalStep(CR._in_step(w.m))
    CR._has_init(w::LocalStep) = CR._has_init(w.m)
    CR._has_trace(w::LocalStep) = CR._has_trace(w.m)
    CR._no_method(w::LocalStep, f::Symbol) = CR._no_method(w.m, f)
    CR.isstateless(w::LocalStep) = CR.isstateless(w.m)
    CR.blocks(w::LocalStep) = CR.blocks(w.m)
    CR._step_rule(w::LocalStep) = CR._step_rule(w.m)
    Base.@propagate_inbounds CR._theta(w::LocalStep, k, t) =
        CR._theta(w.m, k, t)
    Base.@propagate_inbounds function CR._add_theta!(
            m̄, w::LocalStep, θ̄::NamedTuple, k, t
        )
        return CR._add_theta!(CR.cotangent(m̄, :m), w.m, θ̄, k, t)
    end
end
if !PURE_STEP && supports(_TWIN_REQUIRES...)
    _inner(grads) = merge(grads, (; piece = CR.cotangent(grads.piece, :m)))
    @pointwise LocalStep
    # Releases that read the adjoint off `pullback!` methods differentiate
    # a step without one locally; earlier ones needed it declared.
    supports(:_local_pullback) || (
        CR.uses_adjoint(::LocalStep, ::CR.Step) = true
    )
    @in_place CR.forward!(w::LocalStep, ::CR.Init, s, h) = CR.forward!(
        w.m, CR.Init(), s, h
    )
    function CR.pullback!(grads, w::LocalStep, ::CR.Init, s, h)
        return CR.pullback!(_inner(grads), w.m, CR.Init(), s, h)
    end
    if IN_PLACE
        # The wrapped modifier's step on each stratum's scalars, which
        # takes a built-in's kernel or a user type's `forward!`.
        function CR.forward!(w::LocalStep, ::CR.Step, v, s, t)
            for k in eachindex(v, s)
                v[k], s[k] = CR._step(w.m, v[k], s[k], t, k)
            end
            return nothing
        end
    else
        function CR.forward(w::LocalStep, ::CR.Step, v, s, t, k)
            return CR.forward(w.m, CR.Step(), v, s, t, k)
        end
    end
end

@doc raw"""
A user coupling with its hand-written `pullback!` hidden, so the rule
differentiates its `Pressure()` step locally with `ForwardDiff`.
"""
struct LocalPressure{C}
    C::C
end
if supports(_TWIN_REQUIRES...)
    @in_place function CR.forward!(w::LocalPressure, ::CR.Pressure, q, p, t)
        return CR.forward!(w.C, CR.Pressure(), q, p, t)
    end
end

# The `local` arm's wrap: each pointwise modifier with a hand-written
# `pullback!`, and a user coupling with one, is differentiated locally
# instead, the rest of the rule kept.
function _hide(m)
    if PURE_STEP
        written = CR._canonical(m) && CR._has_step_pullback(m)
        return written ? LocalStep(m) : m
    end
    return CR.ispointwise(m) && CR.uses_adjoint(m, CR.Step()) ? LocalStep(m) : m
end
_hide_coupling(C) = C
function _local(r::Recurrence)
    LOCAL_ROUTE && return CR._local_route(r)
    return Recurrence(
        r.kernel, _hide_coupling(r.coupling), map(_hide, r.modifiers)
    )
end
_local(op) = op

# Cases with a pointwise modifier that has a hand-written `pullback!`: they
# also run the `local` arm.
const LOCAL_CASES = Set(
    [
        "overview", "renewal_depletion", "strata_mixing", "strata_independent",
        "zones_sparse", "bvd_patch",
    ]
)

@doc raw"""
The arms of case `c`: `rule`, `NoAdjoint`, `local` where the case has a
pointwise modifier or user coupling with a hand-written `pullback!`, and
its baselines.
"""
function arms(c::Case)
    return vcat(
        ["rule", "NoAdjoint"], c.name in LOCAL_CASES ? ["local"] : String[],
        first.(get(BASELINES, c.name, []))
    )
end

@doc """
`(f, θ)` for case `c` at size `z` in arm `arm`: `\"rule\"`, `\"NoAdjoint\"`,
`\"local\"` or one of its baselines.
"""
function build(c::Case, z::Size, arm::AbstractString)
    arm == "rule" && return c.loss(identity, z)
    arm == "NoAdjoint" && return c.loss(NoAdjoint, z)
    arm == "local" && return c.loss(_local, z)
    return Dict(get(BASELINES, c.name, []))[arm](z)
end

include("matrix_naive.jl")

# The user-written modifier in the repository's benchmark folder, in a
# single renewal: once with `step` only and once with its `step_pullback`.
# Skipped where the file is absent (a copied fixture package), and on a
# release without the pure step.
const DOCS_MODIFIER = joinpath(
    @__DIR__, "..", "..", "..", "benchmark", "docs_modifier.jl"
)
if isfile(DOCS_MODIFIER) && PURE_STEP
    include(DOCS_MODIFIER)
    function _custom_modifier(M)
        return function (wrap, z::Size)
            (; T, L) = z
            W = _weights(T)
            f = function (θ)
                g, logh, logR, logκ = _unpack(θ, (L,), (L,), (T,), (1,))
                r = Recurrence(g; modifiers = (M(exp(only(logκ))),))
                y = wrap(r)(exp.(logR); history = exp.(logh))
                return sum(W .* log.(y))
            end
            θ = _flat(
                _gi(L), fill(log(10.0), L),
                [0.3 + 0.05 * _noise(t, 6) for t in 1:T], [log(50.0)]
            )
            return f, θ
        end
    end
    push!(
        CASES,
        Case(
            "custom_modifier", "renewal with a user modifier, step only",
            _custom_modifier(Saturation), [1], false,
        ),
        Case(
            "custom_modifier_pullback",
            "renewal with a user modifier and its step_pullback",
            _custom_modifier(SaturationPullback), [1], false,
        ),
    )
    # The model of `renewal_depletion` with the depletion written by the
    # user as a pure step, so the built-in rule and the user's routes time
    # the same computation.
    function _user_depletion(M)
        return function (wrap, z::Size)
            _, θ = renewal_depletion(wrap, z)
            (; T, L) = z
            W = _weights(T)
            N = 1.0e5
            f = function (θ)
                g, logh, logR = _unpack(θ, (L,), (L,), (T,))
                seed = exp.(logh)
                d = M(N, max(N - sum(seed), zero(eltype(θ))))
                r = Recurrence(g; modifiers = (d,))
                y = wrap(r)(exp.(logR); history = seed)
                return sum(W .* log.(y))
            end
            return f, θ
        end
    end
    push!(
        CASES,
        Case(
            "user_depletion", "seeded renewal, a user's hazard step",
            _user_depletion(Draw), [1], false,
        ),
        Case(
            "user_depletion_pullback",
            "seeded renewal, a user's hazard step and its step_pullback",
            _user_depletion(DrawPullback), [1], false,
        ),
    )
    # The cases the Performance page of "Writing new types" reports, and the
    # same cases in the tier CI times, so a change in any route shows there.
    const EXTENSION_CASES = [
        "renewal_depletion", "user_depletion", "user_depletion_pullback",
        "custom_modifier", "custom_modifier_pullback",
    ]
    TIERS["extension"] = (
        cases = EXTENSION_CASES, sizes = [(T = 200, L = 20)], strata = [1],
    )
    append!(TIERS["ci"].cases, setdiff(EXTENSION_CASES, TIERS["ci"].cases))
end

# The BVDOutbreakSize renewal, patch and delay kernels at that backend's
# sizes (1 and 11 patches), against hand loops in its style: `loop` without
# rules, and `handrule` with the hand-written Mooncake rules the backend
# keeps while the package's derivation is slower. Realistic tier only.
# Skipped where the file is absent (a copied fixture package).
const BVD_HANDRULE = joinpath(
    @__DIR__, "..", "..", "..", "benchmark", "bvd_handrule.jl"
)
if isfile(BVD_HANDRULE)
    include(BVD_HANDRULE)
    using .BVDHandRule: BVDHandRule as BVD

    # Seeded renewal with hazard depletion, growing at first.
    function _bvd_renewal(run)
        return function (wrap, z::Size)
            (; T, L) = z
            W = _weights(T)
            N = 1.0e5
            f = function (θ)
                g, logh, logR = _unpack(θ, (L,), (L,), (T,))
                return sum(W .* log.(run(wrap, g, exp.(logh), exp.(logR), N)))
            end
            θ = _flat(
                _gi(L), fill(log(10.0), L), [
                    0.2 + 0.1 * _noise(t, 10) for t in 1:T
                ]
            )
            return f, θ
        end
    end
    function _bvd_renewal_rule(wrap, g, seed, R, N)
        d = depletion(N; pool0 = max(N - sum(seed), zero(eltype(seed))))
        return wrap(Recurrence(g; modifiers = (d,)))(R; history = seed)
    end
    # The hand loops read `R` on the seed days too, and return them first.
    function _bvd_renewal_hand(kernel)
        return function (wrap, g, seed, R, N)
            L = length(seed)
            y = kernel(vcat(zeros(eltype(R), L), R), collect(g), seed, N)
            return y[(L + 1):end]
        end
    end

    # Patches with importation by redistribution at a per-origin, per-day
    # intensity, then seeded hazard depletion per patch.
    function _bvd_patches(run)
        return function (wrap, z::Size)
            (; T, L, S) = z
            W = _weights(S, T)
            N = fill(1.0e5, S)
            f = function (θ)
                g, K, logh, logR, ε = _unpack(
                    θ, (L,), (S, S), (S, L), (S, T), (S, T)
                )
                y = run(wrap, g, K, exp.(logh), exp.(logR), ε, N)
                return sum(W .* log.(y))
            end
            θ = _flat(
                _gi(L), 0.05 .* (ones(S, S) .- I(S)), fill(log(5.0), S, L),
                [0.2 + 0.1 * _noise(t, k + 11) for k in 1:S, t in 1:T],
                [0.3 + 0.1 * _noise(t, k + 12) for k in 1:S, t in 1:T]
            )
            return f, θ
        end
    end
    # `X` after `L` days of zeros, written out so Enzyme has no `hcat` of a
    # view to analyse.
    function _pad_days(X, L)
        S, T = size(X)
        Y = zeros(eltype(X), S, L + T)
        for t in 1:T, k in 1:S
            Y[k, L + t] = X[k, t]
        end
        return Y
    end
    function _bvd_patches_rule(wrap, g, K, seeds, R, ε, N)
        pool0 = CR.PerStratum(max.(N .- vec(sum(seeds; dims = 2)), 0))
        mods = (
            CR.Redistribute(K, ε),
            depletion(CR.PerStratum(N); pool0),
        )
        return wrap(Recurrence(g; modifiers = mods))(R; history = seeds)
    end
    function _bvd_patches_hand(kernel)
        return function (wrap, g, K, seeds, R, ε, N)
            L = size(seeds, 2)
            y = kernel(
                _pad_days(R, L), collect(g), seeds, collect(K), _pad_days(ε, L),
                N
            )
            return y[:, (L + 1):end]
        end
    end

    # A reporting delay over `L` lags, lag 0 first, on a positive series.
    function _bvd_delay(run)
        return function (wrap, z::Size)
            (; T, L) = z
            W = _weights(T)
            f = function (θ)
                d, x = _unpack(θ, (L,), (T,))
                return sum(W .* run(wrap, d, x))
            end
            return f, _flat(_gi(L), [50.0 + 40.0 * _noise(t, 13) for t in 1:T])
        end
    end
    _bvd_delay_rule(wrap, d, x) = wrap(Convolution(d))(x)
    function _bvd_delay_hand(kernel)
        return (wrap, d, x) -> kernel(collect(x), collect(d))
    end

    # The mixed zone split: the zones renew from their own infections, and
    # each patch's known infections go to its zones by their force after a
    # within-patch spill, and by an import pattern read before it. At 64
    # zones the patches are the backend's seven provinces.
    function _zone_groups(S)
        sizes = S == 64 ? [28, 17, 7, 7, 3, 1, 1] :
            diff(round.(Int, range(0, S; length = cld(S, 3) + 1)))
        edges = cumsum([0; sizes])
        return [(edges[p] + 1):edges[p + 1] for p in eachindex(sizes)]
    end
    function _zone_data(z::Size)
        (; T, L, S) = z
        groups = _zone_groups(S)
        P = length(groups)
        patch_of = [p for p in 1:P for _ in groups[p]]
        # Each zone spills evenly to the other zones of its patch.
        within = [
            i != j && patch_of[i] == patch_of[j] ?
                1.0 / (length(groups[patch_of[j]]) - 1) : 0.0
                for i in 1:S, j in 1:S
        ]
        between = [
            patch_of[i] != patch_of[j] ? 0.1 * (1.5 + _noise(i, j)) : 0.0
                for i in 1:S, j in 1:S
        ]
        I_bar = [20.0 * (1.2 + _noise(t, p + 20)) for p in 1:P, t in 1:T]
        force_pre = [10.0 * exp(-0.1 * t) for p in 1:P, t in 1:T]
        # The pre-grid force of each zone's patch, zones × days.
        zone_pre = force_pre[patch_of, :]
        return (
            ; I_bar, g = _gi(L), zone_pre, within, between, groups, patch_of,
        )
    end
    function _bvd_zones(run)
        return function (wrap, z::Size)
            (; T, S) = z
            d = _zone_data(z)
            P = length(d.groups)
            W = _weights(T, S)
            # Both arms take the gain and the pre-grid drive formed here, so
            # each times only its own run.
            f = function (θ)
                δ, w0, ε, φ, ow = _unpack(θ, (T, S), (S,), (S,), (P, T), (S,))
                gain = exp.(permutedims(δ))
                add = gain .* w0 .* d.zone_pre
                return sum(W .* log.(run(wrap, gain, add, ε, φ, ow, d)))
            end
            θ = _flat(
                [0.1 * _noise(t, k + 21) for t in 1:T, k in 1:S],
                [0.5 + 0.2 * _noise(k, 22) for k in 1:S], fill(0.1, S),
                [0.1 + 0.05 * _noise(t, p + 23) for p in 1:P, t in 1:T],
                [1.0 + 0.2 * _noise(k, 24) for k in 1:S]
            )
            return f, θ
        end
    end
    function _bvd_zones_rule(wrap, gain, add, ε, φ, ow, d)
        S = size(gain, 1)
        split = CR.Allocate(
            d.groups, TimeVarying(PerStratum(d.I_bar));
            imports = (
                TimeVarying(PerStratum(φ)), d.between .* permutedims(ow),
            ),
            spill = CR.Redistribute(d.within, ε)
        )
        r = Recurrence(d.g; modifiers = (split,))
        return permutedims(wrap(r)(gain; history = zeros(S, 1), add))
    end
    function _bvd_zones_hand(kernel)
        return function (wrap, gain, add, ε, φ, ow, d)
            return kernel(
                collect(gain), collect(add), collect(ε), collect(φ),
                collect(ow), d.I_bar, d.g, d.within, d.between, d.groups
            )
        end
    end

    # Computed kernels, each cohort's weights walked against a hazard:
    # admissions confirmed and still present, two discharge flows thinned
    # by absconding (a survival whose hazard is itself a survival), and the
    # report-delay CDF table of each onset date.
    function _bvd_two_clock(run)
        return function (wrap, z::Size)
            (; T, L) = z
            W = _weights(T)
            f = function (θ)
                A, h, S = _unpack(θ, (T,), (T,), (L,))
                return sum(W .* run(wrap, A, h, S))
            end
            θ = _flat(
                [50.0 + 40.0 * _noise(t, 31) for t in 1:T],
                [0.1 + 0.05 * _noise(t, 32) for t in 1:T],
                exp.(-0.05 .* (0:(L - 1)))
            )
            return f, θ
        end
    end
    function _bvd_two_clock_rule(wrap, A, h, S)
        confirmed = S * (1 - CR.Survival(TimeVarying(h); from = 1))
        return wrap(Convolution(TimeVarying(confirmed, CR.Primary())))(A)
    end
    function _bvd_two_clock_hand(kernel)
        return (wrap, A, h, S) -> kernel(collect(A), collect(h), collect(S))
    end

    function _bvd_abscond(run)
        return function (wrap, z::Size)
            (; T, L) = z
            W = _weights(2, T)
            f = function (θ)
                adm, pmf, κ, h = _unpack(θ, (T, 2), (L, 2), (1,), (T,))
                return sum(W .* permutedims(run(wrap, adm, pmf, κ[1], h)))
            end
            # The second flow's delay is shorter, padded with zeros.
            L2 = cld(7 * L, 10)
            pmf = [
                k == 1 || d < L2 ? exp(-(0.1 + 0.05 * k) * d) : 0.0
                    for d in 0:(L - 1), k in 1:2
            ]
            θ = _flat(
                [30.0 + 20.0 * _noise(t, k + 33) for t in 1:T, k in 1:2],
                pmf ./ sum(pmf; dims = 1), [0.05],
                [0.1 + 0.05 * _noise(t, 36) for t in 1:T]
            )
            return f, θ
        end
    end
    # The package reads lag `d`'s hazard on the day it lands, the backend
    # the day before, so the port shifts the hazard by a day.
    function _bvd_abscond_rule(wrap, adm, pmf, κ, h)
        h1 = vcat(h[1:1], h[1:(end - 1)])
        stay = CR.Survival(κ * CR.Survival(TimeVarying(h1); from = 1); from = 1)
        kernel = TimeVarying(PerStratum(permutedims(pmf)) * stay, CR.Primary())
        # The flows are strata, so the input is flows × days.
        return permutedims(wrap(Convolution(kernel))(permutedims(adm)))
    end
    function _bvd_abscond_hand(kernel)
        return function (wrap, adm, pmf, κ, h)
            return kernel(collect(adm), collect(pmf), κ, collect(h))
        end
    end

    _logistic_sum(a, b) = BVD._logistic(a + b)
    function _bvd_onset(run)
        return function (wrap, z::Size)
            (; T, L) = z
            W = _weights(L, T)
            f = function (θ)
                z0, γ = _unpack(θ, (L,), (T + L - 1,))
                return sum(W .* run(wrap, z0, γ, T))
            end
            θ = _flat(
                [-3.0 + 0.5 * _noise(j, 37) for j in 1:L],
                [0.2 * _noise(t, 38) for t in 1:(T + L - 1)]
            )
            return f, θ
        end
    end
    # `kernel_weights` as the operator it routes through, so `NoAdjoint`
    # can wrap it.
    function _bvd_onset_rule(wrap, z0, γ, nu)
        hazard = CR.Derived(_logistic_sum, z0, TimeVarying(γ))
        kernel = TimeVarying(1 - CR.Survival(hazard), CR.Primary())
        return wrap(CR._KernelWeights(kernel))(nu)
    end
    function _bvd_onset_hand(kernel)
        return (wrap, z0, γ, nu) -> kernel(collect(z0), collect(γ), nu)
    end

    # BVD's `onset_report_anchor_series`: each onset date's delay mass over
    # its total, against an anchor series held at its end. The package arm
    # computes the normalised mass as a kernel and takes its transpose; the
    # hand arms build the CDF table, then sum the anchor by parts.
    function _bvd_onset_anchor(run)
        return function (wrap, z::Size)
            (; T, L) = z
            W = _weights(T)
            f = function (θ)
                z0, γ, a = _unpack(θ, (L,), (T + L - 1,), (T + L - 1,))
                return sum(W .* run(wrap, z0, γ, a, T))
            end
            θ = _flat(
                [-3.0 + 0.5 * _noise(j, 37) for j in 1:L],
                [0.2 * _noise(t, 38) for t in 1:(T + L - 1)],
                [1.0 + 0.3 * _noise(t, 39) for t in 1:(T + L - 1)]
            )
            return f, θ
        end
    end
    function _bvd_onset_anchor_rule(wrap, z0, γ, a, nu)
        hazard = CR.Derived(_logistic_sum, z0, TimeVarying(γ))
        pmf = CR.Normalised(CR.Increments(1 - CR.Survival(hazard)))
        conv = Convolution(TimeVarying(pmf, CR.Primary()))
        return wrap(conv')(a[1:nu]; tail = a[(nu + 1):end], stop = nu)
    end
    # The same anchor from lag maps over a table of the delay's distribution.
    function _bvd_onset_anchor_table_rule(wrap, z0, γ, a, nu)
        hazard = CR.Derived(_logistic_sum, z0, TimeVarying(γ))
        cdf = TimeVarying(1 - CR.Survival(hazard), CR.Primary())
        table = TimeVarying(wrap(CR._KernelWeights(cdf))(nu), CR.Primary())
        conv = Convolution(
            TimeVarying(CR.Normalised(CR.Increments(table)), CR.Primary())
        )
        return wrap(conv')(a[1:nu]; tail = a[(nu + 1):end], stop = nu)
    end
    function _bvd_onset_anchor_hand((table, anchor))
        return function (wrap, z0, γ, a, nu)
            return anchor(table(collect(z0), collect(γ), nu), 1, collect(a))
        end
    end

    # BVD's `bin_increments`: sums of a positive daily series over the
    # windows between report days, `L` days apart, the last window cut at the
    # series' end. The package arm is BVD's spelling, `window_sums` at the
    # report days, as its operator so `wrap` can turn its rule off too. Only
    # the registered sizes check the arms agree; there the last window is
    # always cut, and an empty window gives zero in all three, as each reads
    # the days clamped to the series.
    function _bvd_bins(run)
        return function (wrap, z::Size)
            (; T, L) = z
            days = collect(L:L:(T + L - 1))
            W = _weights(length(days))
            f = function (θ)
                return sum(W .* run(wrap, exp.(θ), days))
            end
            return f, [log(50.0) + 0.5 * _noise(t, 14) for t in 1:T]
        end
    end
    function _bvd_bins_rule(wrap, daily, days)
        return wrap(CR._WindowSums(days, length(daily), 1))(daily)
    end
    _bvd_bins_hand(kernel) = (wrap, daily, days) -> kernel(daily, days)

    # BVD's `zone_pre_convolution`: each of `S` patch series convolved with a
    # kernel whose first entry is lag 1, reading only the days before day 30.
    # The package arm is the port's spelling: the later days zeroed, then a
    # `Convolution` with a leading zero in its kernel.
    function _bvd_pre_zones(run)
        return function (wrap, z::Size)
            (; T, L, S) = z
            W = _weights(S, T)
            f = function (θ)
                w, I = _unpack(θ, (L,), (S, T))
                return sum(W .* run(wrap, w, I, 30, 1))
            end
            I0 = [10.0 + 8.0 * _noise(t, 20 + p) for p in 1:S, t in 1:T]
            return f, _flat(_gi(L), I0)
        end
    end
    function _bvd_pre_zones_rule(wrap, w, I, t0, first_lag)
        before = copy(I)
        before[:, t0:end] .= zero(eltype(before))
        kernel = zeros(eltype(w), length(w) + first_lag)
        kernel[(first_lag + 1):end] .= w
        return wrap(Convolution(kernel))(before)
    end
    # The days before `t0` alone, with `stop` past their end: the call reads
    # zeros after them and sums only the outputs their lags reach.
    function _bvd_pre_zones_short(wrap, w, I, t0, first_lag)
        kernel = zeros(eltype(w), length(w) + first_lag)
        kernel[(first_lag + 1):end] .= w
        return wrap(Convolution(kernel))(I[:, 1:(t0 - 1)]; stop = size(I, 2))
    end
    function _bvd_pre_zones_hand(kernel)
        return function (wrap, w, I, t0, first_lag)
            return kernel(collect(I), collect(w), t0, first_lag)
        end
    end

    # A construction case, not a downstream comparison: the window weights
    # of BVD's `zone_window_weights`, what one infection on each of `T` grid
    # days adds to each vintage window through a delay PMF of `L` lags, lag
    # 0 first. The BVD reference is `bvd_window_reports`, which convolves
    # and sums each window with `window_sums`. The windows are the
    # backend's: the first runs to day `T - 100` and the other 100 are
    # single days. The package arm is a `Convolution` of each window's
    # indicator in reversed time, then reversed back and transposed.
    function _bvd_window_rows(T)
        stops = collect(max(1, T - 100):T)
        return [1; stops[1:(end - 1)] .+ 1], stops
    end
    function _window_weights_construction(run)
        return function (wrap, z::Size)
            (; T, L) = z
            starts, stops = _bvd_window_rows(T)
            W = _weights(T, length(starts))
            f = function (θ)
                return sum(W .* run(wrap, θ, starts, stops, T))
            end
            return f, _gi(L)
        end
    end
    function _window_weights_construction_rule(wrap, f, starts, stops, nd)
        nv = length(starts)
        (nv == 0 || nd == 0) && return zeros(eltype(f), nd, nv)
        windows = [
            starts[v] <= nd + 1 - j <= stops[v] ? one(eltype(f)) :
                zero(eltype(f))
                for v in 1:nv, j in 1:nd
        ]
        return permutedims(reverse(wrap(Convolution(f))(windows); dims = 2))
    end
    function _window_weights_construction_hand(kernel)
        return function (wrap, f, starts, stops, nd)
            return kernel(collect(f), starts, stops, nd)
        end
    end

    # The model's use of those weights: the expected reports of `S` zones in
    # each vintage window, `I * weights` for the zones' daily infections `I`
    # (zones by days). The package arm never builds the weights. It
    # convolves the zones' series with the PMF and sums each window's days
    # with `window_sums`, as the windows tile the days from day 1.
    # Two windows close before the first grid day, as the backend's rows give
    # for vintages before its start, and are empty.
    function _bvd_window_reports(run)
        return function (wrap, z::Size)
            (; T, L, S) = z
            starts, stops = _bvd_window_rows(T)
            starts, stops = [1; 1; starts], [-50; 0; stops]
            # The rule arm reads only the window ends, so the windows tile.
            @assert all(
                starts[v] == max(stops[v - 1], 0) + 1 for v in 2:length(starts)
            )
            W = _weights(S, length(starts))
            f = function (θ)
                p, I = _unpack(θ, (L,), (S, T))
                return sum(W .* run(wrap, p, I, starts, stops))
            end
            I0 = [10.0 + 8.0 * _noise(t, 30 + k) for k in 1:S, t in 1:T]
            return f, _flat(_gi(L), I0)
        end
    end
    # `window_sums` as its operator, so `wrap` can turn its rule off too.
    function _bvd_window_reports_rule(wrap, f, I, starts, stops)
        y = wrap(Convolution(f))(I)
        return wrap(CR._WindowSums(stops, size(y, 2), 2))(y)
    end
    function _bvd_window_reports_hand(kernel)
        return function (wrap, f, I, starts, stops)
            return collect(I) * kernel(collect(f), starts, stops, size(I, 2))
        end
    end

    # BVD's `bin_row_increments`: each of `S` patch series binned to vintage
    # days, the first bin from day 1. `L` picks the days: daily from day
    # `T ÷ 2` for `L = 1`, every `L` days for a larger `L`, and the backend's
    # province vintage days, 138 of them up to day 268, for `L = 0`. The
    # package arm is `window_sums` along each row.
    _BVD_PROVINCE_DAYS = vcat(
        123:133, 135, 137:147, 149:153, 155:165, 168:232, 234:262, 264:268
    )
    function _bvd_bin_days(T, L)
        L == 0 && return filter(<=(T), _BVD_PROVINCE_DAYS)
        L == 1 && return collect((T ÷ 2):T)
        return collect(L:L:T)
    end
    function _bvd_bin_rows(run)
        return function (wrap, z::Size)
            (; T, L, S) = z
            days = _bvd_bin_days(T, L)
            W = _weights(S, length(days))
            f = function (θ)
                return sum(W .* run(wrap, reshape(θ, S, T), days))
            end
            return f, vec([1.0 + 0.5 * _noise(t, 3 + p) for p in 1:S, t in 1:T])
        end
    end
    function _bvd_bin_rows_rule(wrap, M, days)
        return wrap(CR._WindowSums(days, size(M, 2), 2))(M)
    end
    _bvd_bin_rows_hand(kernel) = (wrap, M, days) -> kernel(M, days)

    for (name, description, loss, rule, hand, kernels, strata) in (
            (
                "bvd_renewal",
                "BVD renewal_infections: seeded hazard depletion",
                _bvd_renewal, _bvd_renewal_rule, _bvd_renewal_hand,
                (BVD.renewal_loop, BVD.renewal_infections), [1],
            ),
            (
                "bvd_patches",
                "BVD patch_infections: redistribution, depletion",
                _bvd_patches, _bvd_patches_rule, _bvd_patches_hand,
                (BVD.patch_loop, BVD.patch_infections), [1, 11],
            ),
            (
                "bvd_delay", "BVD convolve_delay: lag-0-first reporting delay",
                _bvd_delay, _bvd_delay_rule, _bvd_delay_hand,
                (BVD.delay_loop, BVD.convolve_delay), [1],
            ),
            (
                "bvd_zones",
                "BVD zone_share_renewal: split with imports and a spill",
                _bvd_zones, _bvd_zones_rule, _bvd_zones_hand,
                (BVD.zone_loop, BVD.zone_infections), [5, 64],
            ),
            (
                "bvd_two_clock",
                "BVD two_clock_confirmed: a computed survival kernel",
                _bvd_two_clock, _bvd_two_clock_rule, _bvd_two_clock_hand,
                (BVD.two_clock_loop, BVD.two_clock_confirmed), [1],
            ),
            (
                "bvd_abscond",
                "BVD abscond_thinned_flows: a nested survival kernel",
                _bvd_abscond, _bvd_abscond_rule, _bvd_abscond_hand,
                (BVD.abscond_loop, BVD.abscond_thinned_flows), [1],
            ),
            (
                "bvd_onset",
                "BVD onset_report_cdf_table: computed kernel weights",
                _bvd_onset, _bvd_onset_rule, _bvd_onset_hand,
                (BVD.onset_table_loop, BVD.onset_report_cdf_table), [1],
            ),
            (
                "bvd_onset_anchor",
                "BVD onset_report_anchor_series: a normalised mass, transposed",
                _bvd_onset_anchor,
                _bvd_onset_anchor_rule,
                _bvd_onset_anchor_hand,
                (
                    (BVD.onset_table_loop, BVD.onset_anchor_loop),
                    (BVD.onset_report_cdf_table, BVD.onset_anchor_series),
                ), [1],
            ),
            (
                "bvd_onset_anchor_table",
                "BVD onset_report_anchor_series: lag maps over a shared table",
                _bvd_onset_anchor, _bvd_onset_anchor_table_rule,
                _bvd_onset_anchor_hand,
                (
                    (BVD.onset_table_loop, BVD.onset_anchor_loop),
                    (BVD.onset_report_cdf_table, BVD.onset_anchor_series),
                ), [1],
            ),
            (
                "bvd_bins", "BVD bin_increments: window sums at report days",
                _bvd_bins, _bvd_bins_rule, _bvd_bins_hand,
                (BVD.bin_loop, BVD.bin_increments), [1],
            ),
            (
                "bvd_pre_zones",
                "BVD zone_pre_convolution: a masked series, a lagged kernel",
                _bvd_pre_zones, _bvd_pre_zones_rule, _bvd_pre_zones_hand,
                (BVD.zone_pre_loop, BVD.zone_pre_convolution), [5],
            ),
            (
                "window_weights_construction",
                "Window weights from a delay PMF (construction case)",
                _window_weights_construction, _window_weights_construction_rule,
                _window_weights_construction_hand,
                (BVD.zone_window_loop, BVD.zone_window_weights), [1],
            ),
            (
                "bvd_window_reports",
                "BVD zone_binned_operator: window sums of convolved zones",
                _bvd_window_reports, _bvd_window_reports_rule,
                _bvd_window_reports_hand,
                (BVD.zone_window_loop, BVD.zone_window_weights), [5, 11],
            ),
            (
                "bvd_bin_rows",
                "BVD bin_row_increments: each row's window sums",
                _bvd_bin_rows, _bvd_bin_rows_rule, _bvd_bin_rows_hand,
                (BVD.bin_rows_loop, BVD.bin_row_increments), [8],
            ),
        )
        push!(CASES, Case(name, description, loss(rule), strata, false))
        BASELINES[name] = [
            "loop" => z -> loss(hand(kernels[1]))(identity, z),
            "handrule" => z -> loss(hand(kernels[2]))(identity, z),
        ]
        push!(TIERS["realistic"].cases, name)
        # The docs case study tables these at the backend's sizes.
        push!(TIERS["docs"].cases, name)
        TIERS["docs"].bycase[name] = [(T = 200, L = 20), (T = 400, L = 60)]
    end
    # The backend's 101 onset dates and 28 delays.
    TIERS["docs"].bycase["bvd_onset_anchor"] = [(T = 101, L = 28)]
    TIERS["docs"].bycase["bvd_onset_anchor_table"] = [(T = 101, L = 28)]
    # Weekly and 30-day bins over the backend's 220 days.
    TIERS["docs"].bycase["bvd_bins"] = [(T = 220, L = 7), (T = 220, L = 30)]
    # The backend's four patches over 227 days, with its two kernel lengths,
    # and the seven patches over 209 days of the downstream kernel table.
    TIERS["docs"].bycase["bvd_pre_zones"] = [
        (T = 227, L = 35, S = 4), (T = 227, L = 45, S = 4),
        (T = 209, L = 35, S = 7),
    ]
    push!(
        BASELINES["bvd_pre_zones"],
        "short input" => z -> _bvd_pre_zones(_bvd_pre_zones_short)(identity, z),
    )
    # The backend's timing call, 161 grid days with a 45-lag PMF, and its
    # model's 202 grid days with a 50-lag PMF.
    TIERS["docs"].bycase["window_weights_construction"] = [
        (T = 161, L = 45), (T = 202, L = 50),
    ]
    TIERS["docs"].bycase["bvd_window_reports"] = [
        (T = 161, L = 45, S = 5), (T = 161, L = 45, S = 11),
        (T = 202, L = 50, S = 5), (T = 202, L = 50, S = 11),
    ]
    # The backend's rule timing, 8 patches over 260 days with daily vintages
    # from day 130; 11 patches over its model's 268 days, weekly; and its
    # province vintage days over 268 days.
    TIERS["docs"].bycase["bvd_bin_rows"] = [
        (T = 260, L = 1, S = 8), (T = 268, L = 7, S = 11),
        (T = 268, L = 0, S = 8),
    ]

    # BVD's `sum_to_zero_knots`: `S` regions' knots, the level first and then
    # an AR(1) over `T` more knots driven by the innovations `F * Z`. The
    # level, which a step shared by both versions builds, is given. The
    # package arm is the port's spelling: a one-lag `Recurrence` across the
    # knots with the level as its history, joined to the level. BVD has no
    # rule for it, so there is no `handrule` arm.
    function _bvd_knots(run)
        return function (wrap, z::Size)
            (; T, S) = z
            W = _weights(S, T + 1)
            f = function (θ)
                lvl, F, Z, φ = _unpack(θ, (S,), (S, S - 1), (S - 1, T), (1,))
                return sum(W .* run(wrap, lvl, F, Z, only(φ)))
            end
            lvl0 = [0.3 * _noise(k, 31) for k in 1:S]
            F0 = [_noise(i, 32 + j) for i in 1:S, j in 1:(S - 1)]
            Z0 = [0.5 * _noise(j, 40 + t) for j in 1:(S - 1), t in 1:T]
            return f, _flat(lvl0, F0, Z0, [0.7])
        end
    end
    function _bvd_knots_rule(wrap, lvl, F, Z, φ)
        drift = wrap(Recurrence([φ]))(
            ; history = reshape(lvl, :, 1), add = F * Z
        )
        return hcat(lvl, drift)
    end
    _bvd_knots_hand(wrap, lvl, F, Z, φ) =
        BVD.sum_to_zero_knots_loop(collect(lvl), collect(F), collect(Z), φ)
    push!(
        CASES,
        Case(
            "bvd_knots", "BVD sum_to_zero_knots: an AR(1) across knots",
            _bvd_knots(_bvd_knots_rule), [3, 5], false
        )
    )
    BASELINES["bvd_knots"] = [
        "loop" => z -> _bvd_knots(_bvd_knots_hand)(identity, z),
    ]
    # Regions by knots: the backend's production size of 11 regions over 32
    # knots, and two other sizes.
    push!(TIERS["docs"].cases, "bvd_knots")
    TIERS["docs"].bycase["bvd_knots"] = [
        (T = 31, L = 1, S = 11), (T = 12, L = 1, S = 10),
        (T = 20, L = 1, S = 30),
    ]
    # The backend's call shape against the same loops, which read the series
    # over the seed's days too and return those days first.
    _renewal_call_hand(kernel) = (wrap, g, seed, R, N) -> kernel(
        R, collect(g), seed, N
    )
    function _patches_call_hand(kernel)
        return function (wrap, g, K, seeds, R, ε, N)
            return kernel(R, collect(g), seeds, collect(K), collect(ε), N)
        end
    end
    for (name, loss, hand, kernels) in (
            (
                "bvd_renewal_call", bvd_renewal_call, _renewal_call_hand,
                (BVD.renewal_loop, BVD.renewal_infections),
            ),
            (
                "bvd_patches_call", bvd_patches_call, _patches_call_hand,
                (BVD.patch_loop, BVD.patch_infections),
            ),
        )
        BASELINES[name] = [
            "loop" => z -> loss(hand(kernels[1]))(identity, z),
            "handrule" => z -> loss(hand(kernels[2]))(identity, z),
        ]
    end
    # The patch movement built as an `S × S × T` array before the run, the
    # form `Redistribute(K, ε)` is timed against: the package reads it lazily
    # from the kernel and the intensity.
    function _materialised_movement(K, ε)
        S, T = size(ε)
        E = reshape(ε, 1, S, T)
        Id = axes(K, 1) .== permutedims(axes(K, 2))
        return TimeVarying(Id .* (1 .- sum(K; dims = 1) .* E) .+ K .* E)
    end
    function _bvd_patches_materialised(wrap, g, K, seeds, R, ε, N)
        pool0 = CR.PerStratum(max.(N .- vec(sum(seeds; dims = 2)), 0))
        mods = (
            CR.Redistribute(_materialised_movement(K, ε)),
            depletion(CR.PerStratum(N); pool0),
        )
        return wrap(Recurrence(g; modifiers = mods))(R; history = seeds)
    end
    push!(
        BASELINES["bvd_patches"],
        "materialised" => z -> _bvd_patches(_bvd_patches_materialised)(
            identity, z
        ),
    )
    push!(TIERS["realistic"].strata, 11, 64)
    push!(TIERS["docs"].strata, 11)
    REQUIRES["bvd_zones"] = (:_AllocateImports,)
end

# The BVDOutbreakSize bed occupancy balance on the package: three pools
# carried forward by one `Depletion`, with share flows, admissions and
# rule-outs as counts, and the day's discharges split between the two
# true-case pools by the pools the day starts from (`Split()`), then a floor.
const BVD_REFERENCES = joinpath(
    @__DIR__, "..", "..", "usecases", "references"
)
if isfile(joinpath(BVD_REFERENCES, "bvd_rules.jl"))
    include(joinpath(BVD_REFERENCES, "bvd.jl"))
    include(joinpath(BVD_REFERENCES, "bvd_rules.jl"))
    include(joinpath(BVD_REFERENCES, "bvd_port.jl"))
    using .BVDReference: BVDReference as BVDRef

    # The port's spelling at epiforecasts/BVDOutbreakSize#1152 b4d4c602
    # (`accumulate_occupancy`, src/models/observations.jl L2032-L2087), with
    # its two discharge drains, each a `Derived` count over `Recent(1)` reads
    # of the previous day's pools, as one `Split()` flow, which gives the
    # same split and the same overshoot to the other pool. The abscond shares
    # stay `Derived(identity, κ)`, so a rate above one is not checked, and the
    # outputs come from the port's own loop and rule. The pools are named in
    # place, so the compiler sees the names as constants.
    function _bvd_occupancy_rule(
            wrap, A_bvd, A_bg, deaths, recover, ruleout, κ, h
        )
        n = length(A_bvd)
        T = promote_type(
            eltype(A_bvd), eltype(A_bg), eltype(deaths), eltype(recover),
            eltype(ruleout), typeof(κ), eltype(h)
        )
        hz = TimeVarying(h)
        flows = CR.Depletion(
            CR.Flow(:unconf => :conf, Derived(identity, hz); form = CR.Share()),
            CR.Flow(:unconf => 0, Derived(identity, κ); form = CR.Share()),
            CR.Flow(:bg => 0, Derived(identity, κ); form = CR.Share()),
            CR.Flow(0 => :unconf, TimeVarying(A_bvd); form = CR.Truncate()),
            CR.Flow(0 => :bg, TimeVarying(A_bg); form = CR.Truncate()),
            CR.Flow(
                (:unconf, :conf) => 0, TimeVarying(deaths .+ recover);
                form = CR.Split()
            ),
            CR.Flow(:bg => 0, TimeVarying(ruleout); form = CR.Truncate());
            pools = (:unconf, :conf, :bg)
        )
        floor_ = CR.Transform(clamp, zero(T), T(Inf))
        r = Recurrence([true]; modifiers = (flows, floor_))
        Y = wrap(r)(; history = zeros(T, 3, 1), stop = n)
        return BVDPort.occupancy_outputs(Y, κ)
    end
    # The backend's kernels take arrays: a view is copied, and an array is
    # passed on without a copy, which a gradient would also differentiate.
    _occ_array(x::Vector) = x
    _occ_array(x) = collect(x)
    function _bvd_occupancy_hand(kernel)
        return function (wrap, A_bvd, A_bg, deaths, recover, ruleout, κ, h)
            return kernel(
                _occ_array(A_bvd), _occ_array(A_bg), _occ_array(deaths),
                _occ_array(recover), _occ_array(ruleout), κ, _occ_array(h)
            )
        end
    end
    _occ_loop(args...) = BVDRef._accumulate_occupancy(Val(false), args...)
    # A delay of `L` days lag 0 first, on the backend's admission shapes.
    function _occ_delay(L, seed)
        p = [1.1 + _noise(d, seed) for d in 1:L]
        return p ./ sum(p)
    end
    # Mooncake rules for the kernel case's loss, its inputs copied out of
    # `θ` and its outputs weighted, so its arms time the kernels rather than
    # the loss around them. Other backends differentiate the plain methods.
    _occ_blocks(T) = (
        1:T, (T + 1):(2T), (2T + 1):(3T), (3T + 1):(4T), (4T + 1):(5T),
        (5T + 1):(5T + 1), (5T + 2):(6T + 1),
    )
    # A copy of each block of `θ`, with a Mooncake rule of its own.
    _split_blocks(θ, blocks) = map(r -> θ[r], blocks)
    _occ_inputs(θ, T) = _split_blocks(θ, _occ_blocks(T))
    _occ_score(W, ys...) = sum(k -> dot(view(W, k, :), ys[k]), 1:length(ys))
    # The kernel case's loss, with the weights `W` one row per output.
    function _occ_kernel_loss(run, wrap, W, T)
        return function (θ)
            A_bvd, A_bg, deaths, recover, ruleout, κ, h = _occ_inputs(θ, T)
            y = run(wrap, A_bvd, A_bg, deaths, recover, ruleout, κ[1], h)
            return _occ_score(
                W, y.demand, y.O_bvd, y.O_conf, y.O_susp, y.abscond
            )
        end
    end
    Mooncake.@is_primitive(
        Mooncake.MinimalCtx,
        Tuple{
            typeof(_split_blocks), Vector{Float64},
            Tuple{Vararg{UnitRange{Int}}},
        }
    )
    function Mooncake.rrule!!(
            ::Mooncake.CoDual{typeof(_split_blocks)},
            θ::Mooncake.CoDual{Vector{Float64}}, bs::Mooncake.CoDual
        )
        θ̄, blocks = Mooncake.tangent(θ), Mooncake.primal(bs)
        out = Mooncake.zero_fcodual(_split_blocks(Mooncake.primal(θ), blocks))
        ȳ = Mooncake.tangent(out)
        function occ_inputs_pullback!!(::Mooncake.NoRData)
            for (r, ḡ) in zip(blocks, ȳ)
                @inbounds for (i, j) in enumerate(r)
                    θ̄[j] += ḡ[i]
                end
            end
            return Mooncake.NoRData(), Mooncake.NoRData(), Mooncake.NoRData()
        end
        return out, occ_inputs_pullback!!
    end
    Mooncake.@is_primitive(
        Mooncake.MinimalCtx,
        Tuple{typeof(_occ_score), Matrix{Float64}, Vararg{Vector{Float64}, 5}}
    )
    function Mooncake.rrule!!(
            ::Mooncake.CoDual{typeof(_occ_score)},
            W::Mooncake.CoDual{Matrix{Float64}},
            ys::Vararg{Mooncake.CoDual{Vector{Float64}}, 5}
        )
        Wp = Mooncake.primal(W)
        val = _occ_score(Wp, map(Mooncake.primal, ys)...)
        function occ_score_pullback!!(l̄::Float64)
            for k in 1:5
                ȳ = Mooncake.tangent(ys[k])
                @inbounds for t in eachindex(ȳ)
                    ȳ[t] += l̄ * Wp[k, t]
                end
            end
            return ntuple(_ -> Mooncake.NoRData(), 7)
        end
        return Mooncake.zero_fcodual(val), occ_score_pullback!!
    end

    # The backend's production shapes: admissions peaking mid-run, deaths
    # and recoveries delayed from them, rule-outs delayed from the non-case
    # admissions, and a confirmation hazard that rises and falls weekly.
    # Discharges are 0.8 of admissions, not all of them, so no pool drains
    # to its floor at zero, where the port and the hand loop break the tie
    # on opposite sides. `kernel` takes the loss with its own rules, so the
    # arms time the kernels rather than the loss around them.
    function _bvd_occupancy(run, kernel = false)
        return function (wrap, z::Size)
            (; T) = z
            # One weight vector per output, built outside the loss, and `dot`
            # rather than a broadcast sum, which Mooncake differentiates
            # faster than row slices and broadcast sums.
            Wm = _weights(5, T)
            kernel && return _occ_kernel_loss(run, wrap, Wm, T), _occ_theta(T)
            W1, W2, W3, W4, W5 = (Wm[k, :] for k in 1:5)
            f = function (θ)
                A_bvd, A_bg, deaths, recover, ruleout, κ, h = _unpack(
                    θ, (T,), (T,), (T,), (T,), (T,), (1,), (T,)
                )
                y = run(wrap, A_bvd, A_bg, deaths, recover, ruleout, κ[1], h)
                return dot(
                    W1, y.demand
                ) + dot(W2, y.O_bvd) + dot(W3, y.O_conf) +
                    dot(W4, y.O_susp) + dot(W5, y.abscond)
            end
            return f, _occ_theta(T)
        end
    end
    # The inputs, built apart from the loss so its closure captures none of
    # their names: a captured variable assigned after it is boxed, and Enzyme
    # cannot prove the box read-only.
    function _occ_theta(T)
        days = 1:T
        A0 = @. 20 * exp(-((days - T / 2) / 20)^2) + 0.5
        B0 = @. 30 * exp(-((days - T / 2) / 30)^2) + 2.0
        θ = _flat(
            A0, B0,
            BVDRef.convolve_delay(0.3 .* A0, _occ_delay(15, 41)),
            BVDRef.convolve_delay(0.5 .* A0, _occ_delay(20, 42)),
            BVDRef.convolve_delay(0.8 .* B0, _occ_delay(8, 43)), [0.02],
            @. 0.1 + 0.3 * abs(sin(days / 7))
        )
        return θ
    end
    push!(
        CASES,
        Case(
            "bvd_occupancy",
            "BVD occupancy: pools, share and count flows, split discharges",
            _bvd_occupancy(_bvd_occupancy_rule), [1], false,
        ),
    )
    BASELINES["bvd_occupancy"] = [
        "loop" => z -> _bvd_occupancy(_bvd_occupancy_hand(_occ_loop))(
            identity, z
        ),
        "handrule" => z -> _bvd_occupancy(
            _bvd_occupancy_hand(BVDRef.accumulate_occupancy)
        )(identity, z),
    ]
    push!(TIERS["realistic"].cases, "bvd_occupancy")
    push!(
        CASES,
        Case(
            "bvd_occupancy_kernel",
            "BVD occupancy, the kernels alone: the loss has its own rules",
            _bvd_occupancy(_bvd_occupancy_rule, true), [1], false,
        ),
    )
    BASELINES["bvd_occupancy_kernel"] = [
        "loop" => z -> _bvd_occupancy(
            _bvd_occupancy_hand(_occ_loop), true
        )(identity, z),
        "handrule" => z -> _bvd_occupancy(
            _bvd_occupancy_hand(BVDRef.accumulate_occupancy), true
        )(identity, z),
    ]
    push!(TIERS["realistic"].cases, "bvd_occupancy_kernel")
    # The kernels alone are timed on every change, as the model's loss hides
    # them behind its own broadcasts.
    push!(TIERS["ci"].cases, "bvd_occupancy_kernel")
    REQUIRES["bvd_occupancy_kernel"] = (:Split, :step_pullback)

    # The BVDOutbreakSize in-care census on the package: a read-out of four
    # series with one lagged term, as a pure step over one group of four
    # strata that keeps one state entry. It has no `step_pullback`, so the
    # rule takes its derivative with one dual pass per day. The series are
    # the step's parameters, each read at its day, so no input matrix is
    # gathered. The backend's arm is its loop and its Mooncake rule
    # (`incare_census`). The loss copies its inputs out of `θ` with a rule
    # and weights the outputs with `dot`, so the arms time the kernels.
    struct _Census{K, D, B, X, O}
        κ::K
        demand::D
        bvd::B
        raw::X
        offset::O
    end
    # Defined only where the pure step exists; elsewhere the case is left
    # out by its `REQUIRES`.
    if PURE_STEP
        CR.blocks(::_Census) = (4, 1)
        CR.init(::_Census, θ, history) = 0
        function CR.step(::_Census, θ, v, s)
            z = zero(θ.raw)
            confirmed = clamp(θ.raw, z, θ.bvd)
            total = θ.demand + θ.offset
            unconfirmed = max(θ.demand - confirmed, z)
            return (
                    confirmed, max(total - confirmed, z), θ.κ * only(s),
                    total,
                ),
                (unconfirmed,)
        end
    end
    function _bvd_census_rule(wrap, demand, O_bvd, raw, κ, offset)
        census = _Census(
            κ, TimeVarying(demand), TimeVarying(O_bvd), TimeVarying(raw),
            TimeVarying(offset)
        )
        r = Recurrence(; modifiers = (census,))
        return wrap(r)(; stop = length(demand))
    end
    function _bvd_census_hand(kernel)
        return function (wrap, demand, O_bvd, raw, κ, offset)
            y = kernel(demand, O_bvd, raw, κ, offset)
            return (y.confirmed, y.suspect, y.abscond, y.total)
        end
    end
    _census_loop(args...) = BVDRef._incare_census(Val(false), args...)
    _census_blocks(T) = (
        1:T, (T + 1):(2T), (2T + 1):(3T), (3T + 1):(3T + 1),
        (3T + 2):(4T + 1),
    )
    # The weighted sum of a census, from the package's series × days output
    # or the backend's four series.
    _census_score(W, rows, Y::AbstractMatrix) = dot(W, Y)
    _census_score(W, rows, y::Tuple) = sum(map(dot, rows, y))
    # The demand above the true-case stock, and a raw confirmed stock that
    # crosses both of its bounds, so each side of each clamp is taken.
    function _bvd_census(run)
        return function (wrap, z::Size)
            (; T) = z
            W = [_noise(t, k + 51) for k in 1:4, t in 1:T]
            rows = ntuple(k -> W[k, :], 4)
            blocks = _census_blocks(T)
            f = function (θ)
                demand, O_bvd, raw, κ, offset = _split_blocks(θ, blocks)
                y = run(wrap, demand, O_bvd, raw, κ[1], offset)
                return _census_score(W, rows, y)
            end
            θ = _flat(
                [30 + 5 * _noise(t, 55) for t in 1:T],
                [15 + 3 * _noise(t, 56) for t in 1:T],
                [10 + 12 * _noise(t, 57) for t in 1:T], [0.02],
                [2 * _noise(t, 58) for t in 1:T]
            )
            return f, θ
        end
    end
    push!(
        CASES,
        Case(
            "bvd_census",
            "BVD in-care census: a read-out of four series as a pure step",
            _bvd_census(_bvd_census_rule), [1], false,
        ),
    )
    BASELINES["bvd_census"] = [
        "loop" => z -> _bvd_census(_bvd_census_hand(_census_loop))(identity, z),
        "handrule" => z -> _bvd_census(
            _bvd_census_hand(BVDRef.incare_census)
        )(identity, z),
    ]
    REQUIRES["bvd_census"] = (:step_pullback,)
    push!(TIERS["realistic"].cases, "bvd_census")
    push!(TIERS["ci"].cases, "bvd_census")

    # BVD's abscond-thinned discharge flows and two-clock confirmed stock,
    # each as the port spells it at epiforecasts/BVDOutbreakSize#1152
    # b4d4c602 (src/models/observations.jl L1876-L1900 and L2221-L2234),
    # against the backend's loops (`bvd.jl`) with its Mooncake rules from
    # 73c575bd (`bvd_rules.jl`). Each builder's inputs have names of their
    # own, so the loss closure does not capture and box them, which Enzyme
    # cannot differentiate correctly.
    function _bvd_abscond_port(wrap, adm1, pmf1, adm2, pmf2, κ, h)
        (; late, pmfs, adm) = BVDPort.abscond_inputs(adm1, pmf1, adm2, pmf2, h)
        unconf = CR.Survival(TimeVarying(late); from = 1)
        kernel = PerStratum(pmfs) * CR.Survival(κ * unconf; from = 1)
        flows = wrap(Convolution(TimeVarying(kernel, CR.Primary())))(adm)
        return BVDPort.split_rows(flows)
    end
    function _bvd_abscond_port_hand(wrap, adm1, pmf1, adm2, pmf2, κ, h)
        return BVDRef.abscond_thinned_flows(
            collect(adm1), collect(pmf1), collect(adm2), collect(pmf2), κ,
            collect(h)
        )
    end
    # Deaths and recoveries from a true-case admission curve, the recovery
    # stay the shorter, and a confirmation hazard that rises and falls.
    function _bvd_abscond_flows(run)
        return function (wrap, z::Size)
            (; T, L) = z
            L2 = cld(7 * L, 10)
            Wm = _weights(2, T)
            W1, W2 = Wm[1, :], Wm[2, :]
            f = function (θ)
                a1, p1, a2, p2, k, hz = _unpack(
                    θ, (T,), (L,), (T,), (L2,), (1,), (T,)
                )
                y1, y2 = run(wrap, a1, p1, a2, p2, k[1], hz)
                return dot(W1, y1) + dot(W2, y2)
            end
            days = 1:T
            A0 = @. 20 * exp(-((days - T / 2) / 20)^2) + 0.5
            P1 = [exp(-0.1 * d) for d in 0:(L - 1)]
            P2 = [exp(-0.15 * d) for d in 0:(L2 - 1)]
            θ = _flat(
                0.3 .* A0, P1 ./ sum(P1), 0.7 .* A0, P2 ./ sum(P2), [0.02],
                @. 0.1 + 0.3 * abs(sin(days / 7))
            )
            return f, θ
        end
    end
    function _bvd_two_clock_port(wrap, A, h, S)
        hl = BVDPort.hold_last(h, length(S))
        confirmed = S * (1 - CR.Survival(TimeVarying(hl); from = 1))
        return wrap(Convolution(TimeVarying(confirmed, CR.Primary())))(A)
    end
    function _bvd_two_clock_port_hand(wrap, A, h, S)
        return BVDRef.two_clock_confirmed(collect(A), collect(h), collect(S))
    end
    function _bvd_two_clock_confirmed(run)
        return function (wrap, z::Size)
            (; T, L) = z
            W = _weights(T)
            f = function (θ)
                a, hz, s = _unpack(θ, (T,), (T,), (L,))
                return dot(W, run(wrap, a, hz, s))
            end
            days = 1:T
            θ = _flat(
                @.(20 * exp(-((days - T / 2) / 20)^2) + 0.5),
                @.(0.1 + 0.3 * abs(sin(days / 7))),
                [exp(-0.08 * d) for d in 0:(L - 1)]
            )
            return f, θ
        end
    end
    # BVD's patch renewal as the port spells it at b4d4c602 (src/renewal.jl
    # L393-L428), with the modifiers named and the trace read by name:
    # redistribution and a depletion over the patches, seeded, with the
    # arrivals recorded by the run, and the outputs from the port's own
    # fill and rule.
    function _bvd_patches_port(wrap, Rt_matrix, g, seeds_matrix, K, epsilon, N)
        np, n = size(Rt_matrix)
        L = size(seeds_matrix, 2)
        pool0 = [
            BVDRef._pool_after_seed(N[p], view(seeds_matrix, p, :))
                for p in 1:np
        ]
        modifiers = (;
            importation = CR.Redistribute(K, epsilon),
            depletion = CR.Depletion(
                PerStratum(N); pools = (S = PerStratum(pool0),)
            ),
        )
        renewal = wrap(Recurrence(g; modifiers))
        (; y, trace) = renewal(
            Rt_matrix; history = seeds_matrix, start = L + 1,
            record = CR.Trace()
        )
        return BVDPort.patch_outputs(seeds_matrix, y, trace.importation)
    end
    function _bvd_patches_port_hand(
            wrap, Rt_matrix, g, seeds_matrix, K, epsilon, N
        )
        return BVDRef.patch_infections(
            collect(Rt_matrix), collect(g), collect(seeds_matrix), collect(K),
            collect(epsilon), N
        )
    end
    # `S` patches over `T` days after `L` seed days, the backend's call shape.
    function _bvd_patches_infections(run)
        return function (wrap, z::Size)
            (; T, L, S) = z
            Wi = vec(_weights(S, L + T))
            Wm = vec(_weights(S + 1, L + T)[2:end, :])
            N0 = fill(1.0e5, S)
            f = function (θ)
                g, Km, logh, logR, ε = _unpack(
                    θ, (L,), (S, S), (S, L), (S, L + T), (S, L + T)
                )
                y = run(wrap, exp.(logR), g, exp.(logh), Km, ε, N0)
                return dot(Wi, vec(y.infections)) + dot(Wm, vec(y.importation))
            end
            θ = _flat(
                _gi(L), 0.05 .* (ones(S, S) .- I(S)), fill(log(5.0), S, L),
                [0.2 + 0.1 * _noise(t, k + 11) for k in 1:S, t in 1:(L + T)],
                [0.3 + 0.1 * _noise(t, k + 12) for k in 1:S, t in 1:(L + T)]
            )
            return f, θ
        end
    end
    # BVD's onset report-delay CDF table as the port spells it at b4d4c602
    # (src/models/observations.jl L3505-L3521): the internal
    # `kernel_weights` of one minus a survival whose hazard is the logistic
    # of a delay effect plus a calendar offset, read through the port's own
    # offset fill and rule.
    _onset_logistic_sum(a, b) = BVDRef.logistic(a + b)
    function _bvd_onset_port(wrap, logit_h0, γ, grid_start, u_lo, u_hi)
        T = promote_type(eltype(logit_h0), eltype(γ))
        nu = max(Int(u_hi) - Int(u_lo) + 1, 0)
        D, ng = length(logit_h0), length(γ)
        (nu == 0 || D == 0) && return zeros(T, D, nu)
        γk = BVDPort.onset_offsets(γ, Int(u_lo) - Int(grid_start), nu + D - 1)
        hazard = Derived(_onset_logistic_sum, logit_h0, TimeVarying(γk))
        kernel = TimeVarying(1 - CR.Survival(hazard), CR.Primary())
        return wrap(CR._KernelWeights(kernel))(nu)
    end
    function _bvd_onset_port_hand(wrap, logit_h0, γ, grid_start, u_lo, u_hi)
        return BVDRef.onset_report_cdf_table(
            collect(logit_h0), collect(γ), grid_start, u_lo, u_hi
        )
    end
    # `T` onset dates and `L` report delays, the calendar effect covering
    # every day the table reads.
    function _bvd_onset_table(run)
        return function (wrap, z::Size)
            (; T, L) = z
            W = vec(_weights(L, T))
            f = function (θ)
                z0, gc = _unpack(θ, (L,), (T + L - 1,))
                return dot(W, vec(run(wrap, z0, gc, 1, 1, T)))
            end
            θ = _flat(
                [-3.0 + 0.5 * _noise(j, 37) for j in 1:L],
                [0.2 * _noise(t, 38) for t in 1:(T + L - 1)]
            )
            return f, θ
        end
    end
    for (name, description, loss, rule, hand, strata) in (
            (
                "bvd_abscond_port",
                "BVD abscond_thinned_flows as the port spells it",
                _bvd_abscond_flows, _bvd_abscond_port, _bvd_abscond_port_hand,
                [1],
            ),
            (
                "bvd_two_clock_port",
                "BVD two_clock_confirmed as the port spells it",
                _bvd_two_clock_confirmed, _bvd_two_clock_port,
                _bvd_two_clock_port_hand, [1],
            ),
            (
                "bvd_patches_port",
                "BVD patch_infections as the port spells it",
                _bvd_patches_infections, _bvd_patches_port,
                _bvd_patches_port_hand, [3, 11],
            ),
            (
                "bvd_onset_port",
                "BVD onset_report_cdf_table as the port spells it",
                _bvd_onset_table, _bvd_onset_port, _bvd_onset_port_hand, [1],
            ),
        )
        push!(CASES, Case(name, description, loss(rule), strata, false))
        BASELINES[name] = ["handrule" => z -> loss(hand)(identity, z)]
        push!(TIERS["realistic"].cases, name)
    end
    REQUIRES["bvd_patches_port"] = (:Resume,)
end

# The tutorials' hand loops with hand-written Mooncake rules: a `handrule`
# arm beside each `loop` arm, with the same loss. Skipped where the file is
# absent (a copied fixture package).
const TUTORIAL_HANDRULE = joinpath(
    @__DIR__, "..", "..", "..", "benchmark", "tutorial_handrule.jl"
)
# `HAND_RULE_CASES` in `benchmark/matrix_report.jl` repeats this list, since
# the report runs without loading `MatrixCases`; a case added here goes there
# too.
"The cases with a `handrule` arm from `benchmark/tutorial_handrule.jl`."
const TUTORIAL_HANDRULE_CASES = String[]
if isfile(TUTORIAL_HANDRULE)
    include(TUTORIAL_HANDRULE)
    using .TutorialHandRule: TutorialHandRule as TH

    function _handrule_arm(case, run)
        arm = _tutorial_baseline(case.loss, run)
        push!(BASELINES[case.name], "handrule" => arm)
        push!(TUTORIAL_HANDRULE_CASES, case.name)
        return nothing
    end
    _case(name) = only(c for c in CASES if c.name == name)

    _handrule_arm(
        _case("ar"), function (z)
            W = _weights(z.T)
            return function (θ)
                φ, h, ϵ = _unpack(θ, (2,), (2,), (z.T,))
                y = TH.ar2_handrule(collect(φ), collect(h), collect(ϵ))
                return sum(W .* y)
            end
        end
    )
    _handrule_arm(
        _case("renewal_depletion"), function (z)
            (; T, L) = z
            W = _weights(T)
            return function (θ)
                g, logh, logR = _unpack(θ, (L,), (L,), (T,))
                y = TH.depletion_handrule(
                    collect(g), exp.(logh), exp.(logR), 1.0e5
                )
                return sum(W .* log.(y))
            end
        end
    )
    _handrule_arm(
        _case("renewal_imports"), function (z)
            (; T, L) = z
            W = _weights(T)
            return function (θ)
                g, logh, logR, before, after = _unpack(
                    θ, (L,), (L,), (T,), (T,), (T,)
                )
                y = TH.imports_handrule(
                    collect(g), exp.(logh), exp.(logR), collect(before),
                    collect(after), 1.0e5
                )
                return sum(W .* log.(y))
            end
        end
    )
    _handrule_arm(
        _case("transform"), function (z)
            (; T, L, S) = z
            W = _weights(S, T)
            K = S == 1 ? ones(1, 1) :
                fill(0.2 / (S - 1), S, S) + (0.8 - 0.2 / (S - 1)) * I
            return function (θ)
                g, r, p = _unpack(θ, (L,), (S,), (S,))
                y = TH.transform_handrule(
                    collect(g), K, collect(r), collect(p), T
                )
                return sum(W .* y)
            end
        end
    )
    _handrule_arm(
        _case("delay_primary"), function (z)
            (; T, L, S) = z
            W = _weights(S, T)
            return function (θ)
                y = TH.delay_primary_handrule(θ, S, L, T)
                return sum(W .* y)
            end
        end
    )
    _handrule_arm(
        _case("outcome_chain"), function (z)
            (; T, L) = z
            W = _weights(T)
            V = [_noise(t, 15) for t in 1:T]
            return function (θ)
                d1, d2, d3, p, x = _unpack(
                    θ, (L,), (L,), (L,), (2,), (T,)
                )
                y = TH.outcomes_handrule(
                    collect(d1), collect(d2), collect(d3), collect(p),
                    collect(x)
                )
                return sum(W .* view(y, :, 1)) + sum(V .* view(y, :, 2))
            end
        end
    )
    _handrule_arm(
        _case("renewal_forecast"), function (z)
            (; T, L) = z
            W = _weights(T)
            return function (θ)
                g, logh, logR = _unpack(θ, (L,), (L,), (T,))
                y = TH.forecast_handrule(collect(g), exp.(logh), exp.(logR))
                return sum(W .* log.(y))
            end
        end
    )
    # The towns' reproduction number, read from the trace or from
    # `pressure`, against one hand rule.
    for name in ("reproduction", "reproduction_pressure")
        _handrule_arm(
            _case(name), function (z)
                (; T, L, S) = z
                pop, K = towns()
                seed = overview_seed(S, L)
                W = _weights(S, T)
                return function (θ)
                    g, logR = _unpack(θ, (L,), (S, T))
                    y = TH.reproduction_handrule(
                        collect(g), exp.(logR), seed, K, pop
                    )
                    return sum(W .* y)
                end
            end
        )
    end
    _handrule_arm(
        _case("strata_waning"), function (z)
            (; T, L, S) = z
            W = _weights(S, T)
            N = fill(1.0e5, S)
            return function (θ)
                g, logh, logR, doses, σ, ω = _unpack(
                    θ, (L,), (S, L), (S, T), (S, T), (1,), (S, T)
                )
                y = TH.waning_handrule(
                    collect(g), exp.(logh), exp.(logR), collect(doses),
                    only(σ), collect(ω), N
                )
                return sum(W .* log.(y))
            end
        end
    )
    _handrule_arm(
        _case("strata_routes"), function (z)
            (; T, L, S) = z
            W = _weights(S, T)
            K2 = _ring(S)
            n2 = length(nonzeros(K2))
            L1 = cld(L, 2)
            pop = fill(1.0e5, S)
            return function (θ)
                K1, g1, v, g2, logh, logR = _unpack(
                    θ, (S, S), (L1,), (n2,), (L,), (S, L), (S, T)
                )
                y = TH.routes_handrule(
                    collect(K1), collect(g1), collect(v), collect(g2),
                    exp.(logh), exp.(logR), K2.colptr, K2.rowval, pop
                )
                return sum(W .* log.(y))
            end
        end
    )
    _handrule_arm(
        _case("ward_flows"), function (z)
            (; T, S) = z
            W = _weights(2S, T)
            return function (θ)
                adm, confirm, ruleout, discharge, transfer = _unpack(
                    θ, (2S, T), (S,), (T,), (1,), (S, T)
                )
                y = TH.ward_handrule(
                    collect(adm), collect(confirm), collect(ruleout),
                    only(discharge), collect(transfer)
                )
                return sum(W .* y)
            end
        end
    )
    _handrule_arm(
        _case("overview"), function (z)
            (; T, L, S) = z
            pop, K = towns()
            gi, d = overview_gi(L), overview_delay(L)
            seed = overview_seed(S, L)
            W = _weights(S, T)
            return function (θ)
                y = TH.overview_handrule(
                    reshape(θ, S, T), seed, gi, K, pop, d
                )
                return sum(W .* y)
            end
        end
    )
end

# A user coupling and a user modifier with per-stratum parameters, each
# with a hand-written `pullback!`: the `local` arm times the local
# derivative that runs without one, and `NoAdjoint` plain AD.
"A share `a` of every other stratum's pressure goes to the first."
struct ToFirst{A}
    a::A
end
"Each stratum's pressure spread to every other, decaying at rate `a`."
struct Decay{A}
    a::A
end
"Saturation at a per-stratum or time-varying `κ`, read through `param`."
struct StrataSaturation{K}
    κ::K
end
if supports(:_local_pressure!)
    @in_place function CR.forward!(C::ToFirst, ::CR.Pressure, q, p, t)
        tot = sum(view(p, 2:length(p)))
        q[1] = p[1] + C.a * tot
        for k in 2:length(p)
            q[k] = (1 - C.a) * p[k]
        end
        return nothing
    end
    function CR.pullback!(grads, C::ToFirst, ::CR.Pressure, q, p, t)
        q̄, p̄ = grads.q, grads.p
        tot = sum(view(p, 2:length(p)))
        ā = q̄[1] * tot
        p̄[1] += q̄[1]
        for k in 2:length(p)
            ā -= q̄[k] * p[k]
            p̄[k] += C.a * q̄[1] + (1 - C.a) * q̄[k]
        end
        CR.add_cotangent!(CR.cotangent(grads.piece, :a), ā)
        return nothing
    end
    _hide_coupling(C::ToFirst) = LocalPressure(C)

    @pointwise StrataSaturation
    if PURE_STEP
        CR.isstateless(::StrataSaturation) = true
        function CR.step(::StrataSaturation, θ, v, s)
            return v * θ.κ / (θ.κ + v), nothing
        end
        function CR.step_pullback(::StrataSaturation, θ, v, s, v̄, s̄)
            d = inv(θ.κ + v)^2
            return v̄ * θ.κ^2 * d, nothing, (; κ = v̄ * v^2 * d)
        end
    elseif IN_PLACE
        function CR.forward!(m::StrataSaturation, ::CR.Step, v, s, t)
            for k in eachindex(v, s)
                κ = CR.param(m.κ, k, t)
                v[k] = v[k] * κ / (κ + v[k])
            end
            return nothing
        end
        function CR.pullback!(grads, m::StrataSaturation, ::CR.Step, v, s, t)
            for k in eachindex(v, s)
                κ = CR.param(m.κ, k, t)
                d = inv(κ + v[k])^2
                v̄ = grads.v[k]
                CR.add_param!(
                    CR.cotangent(grads.piece, :κ), m.κ, v̄ * v[k]^2 * d, k, t
                )
                grads.v[k] = v̄ * κ^2 * d
            end
            return nothing
        end
    else
        function CR.forward(m::StrataSaturation, ::CR.Step, v, s, t, k)
            κ = CR.param(m.κ, k, t)
            return v * κ / (κ + v), s
        end
        function CR.pullback!(grads, m::StrataSaturation, ::CR.Step, v, s, t, k)
            κ = CR.param(m.κ, k, t)
            d = inv(κ + v)^2
            CR.add_param!(
                CR.cotangent(grads.piece, :κ), m.κ, grads.v * v^2 * d, k, t
            )
            return grads.v * κ^2 * d, grads.s
        end
    end

    function custom_coupling(wrap, z::Size)
        (; T, L, S) = z
        W = _weights(S, T)
        f = function (θ)
            g, logh, logR, a = _unpack(θ, (L,), (S, L), (S, T), (1,))
            r = Recurrence(g; coupling = ToFirst(only(a)))
            y = wrap(r)(exp.(logR); history = exp.(logh))
            return sum(W .* log.(y))
        end
        θ = _flat(
            _gi(L), fill(log(10.0), S, L),
            [0.05 * _noise(t, k + 7) for k in 1:S, t in 1:T], [0.2]
        )
        return f, θ
    end

    function custom_modifier_strata(wrap, z::Size)
        (; T, L, S) = z
        W = _weights(S, T)
        f = function (θ)
            g, logh, logR, logκ = _unpack(θ, (L,), (S, L), (S, T), (S,))
            r = Recurrence(
                g; modifiers = (StrataSaturation(PerStratum(exp.(logκ))),)
            )
            y = wrap(r)(exp.(logR); history = exp.(logh))
            return sum(W .* log.(y))
        end
        θ = _flat(
            _gi(L), fill(log(10.0), S, L),
            [0.3 + 0.05 * _noise(t, k + 8) for k in 1:S, t in 1:T],
            [log(40.0 + 5k) for k in 1:S]
        )
        return f, θ
    end

    # A dense user coupling, without a `pullback!`: its cost grows with the
    # strata squared, so its local derivative grows with their cube.
    @in_place function CR.forward!(C::Decay, ::CR.Pressure, q, p, t)
        S = length(p)
        for i in 1:S
            acc = zero(eltype(q))
            for j in 1:S
                acc += exp(-C.a * abs(i - j)) * p[j]
            end
            q[i] = acc / S
        end
        return nothing
    end

    function custom_coupling_dense(wrap, z::Size)
        (; T, L, S) = z
        W = _weights(S, T)
        f = function (θ)
            g, logh, logR, a = _unpack(θ, (L,), (S, L), (S, T), (1,))
            r = Recurrence(g; coupling = Decay(only(a)))
            y = wrap(r)(exp.(logR); history = exp.(logh))
            return sum(W .* log.(y))
        end
        θ = _flat(
            _gi(L), fill(log(10.0), S, L),
            [0.3 + 0.05 * _noise(t, k + 9) for k in 1:S, t in 1:T], [0.5]
        )
        return f, θ
    end

    push!(
        CASES,
        Case(
            "custom_coupling", "renewal across strata with a user coupling",
            custom_coupling, [3, 5, 50], false,
        ),
        Case(
            "custom_coupling_dense",
            "renewal across strata with a dense user coupling",
            custom_coupling_dense, [3, 5, 20, 50], false,
        ),
        Case(
            "custom_modifier_strata",
            "renewal with a user modifier with a per-stratum parameter",
            custom_modifier_strata, [3, 5, 50], false,
        ),
    )
    REQUIRES["custom_coupling"] = (:_local_pressure!,)
    REQUIRES["custom_coupling_dense"] = (:_local_pressure!,)
    REQUIRES["custom_modifier_strata"] = (:_local_pressure!,)
    push!(LOCAL_CASES, "custom_coupling", "custom_modifier_strata")
    for tier in ("smoke", "realistic")
        append!(
            TIERS[tier].cases,
            [
                "custom_coupling",
                "custom_coupling_dense",
                "custom_modifier_strata",
            ]
        )
    end
end

# A pointwise modifier that indexes a vector field by time and a coupling
# that holds a matrix, neither with a `pullback!`: the local derivative
# seeds the entries a step reads, or every entry of the coupling's arrays.
@doc raw"""
A seasonal scale `a[t]` on the new value: a `TimeVarying` parameter with
the pure step, a vector indexed by the step otherwise.
"""
struct Seasonal{A}
    a::A
end
"Pressure `K * p` through a matrix the coupling holds."
struct MatrixPressure{M}
    K::M
end
if supports(:_read_pullback)
    @pointwise Seasonal
    if PURE_STEP
        CR.step(::Seasonal, θ, v, s) = (θ.a * v, s)
        CR.init(::Seasonal, θ, history) = 0
    elseif IN_PLACE
        function CR.forward!(m::Seasonal, ::CR.Step, v, s, t)
            for k in eachindex(v, s)
                v[k] = m.a[t] * v[k]
            end
            return nothing
        end
    else
        CR.forward(m::Seasonal, ::CR.Step, v, s, t, k) = (m.a[t] * v, s)
    end
    @in_place function CR.forward!(C::MatrixPressure, ::CR.Pressure, q, p, t)
        mul!(q, C.K, p)
        return nothing
    end

    function custom_modifier_vector(wrap, z::Size)
        (; T, L, S) = z
        W = _weights(S, T)
        f = function (θ)
            g, logh, logR, a = _unpack(θ, (L,), (S, L), (S, T), (T,))
            m = Seasonal(PURE_STEP ? TimeVarying(a) : a)
            r = Recurrence(g; modifiers = (m,))
            y = wrap(r)(exp.(logR); history = exp.(logh))
            return sum(W .* log.(y))
        end
        θ = _flat(
            _gi(L), fill(log(10.0), S, L),
            [0.05 * _noise(t, k + 10) for k in 1:S, t in 1:T],
            [1 + 0.2 * sin(2π * t / 52) for t in 1:T]
        )
        return f, θ
    end

    function custom_coupling_matrix(wrap, z::Size)
        (; T, L, S) = z
        W = _weights(S, T)
        f = function (θ)
            g, logh, logR, K = _unpack(θ, (L,), (S, L), (S, T), (S, S))
            r = Recurrence(g; coupling = MatrixPressure(K))
            y = wrap(r)(exp.(logR); history = exp.(logh))
            return sum(W .* log.(y))
        end
        θ = _flat(
            _gi(L), fill(log(10.0), S, L),
            [0.05 * _noise(t, k + 11) for k in 1:S, t in 1:T],
            [i == j ? 0.8 : 0.2 / (S - 1) for i in 1:S, j in 1:S]
        )
        return f, θ
    end

    push!(
        CASES,
        Case(
            "custom_modifier_vector",
            "renewal with a user modifier reading a vector by time",
            custom_modifier_vector, [1, 5, 20], false,
        ),
        Case(
            "custom_coupling_matrix",
            "renewal across strata with a user coupling holding a matrix",
            custom_coupling_matrix, [3, 5], false,
        ),
    )
    REQUIRES["custom_modifier_vector"] = (:_read_pullback,)
    REQUIRES["custom_coupling_matrix"] = (:_read_pullback,)
    for tier in ("smoke", "realistic")
        append!(
            TIERS[tier].cases,
            ["custom_modifier_vector", "custom_coupling_matrix"]
        )
    end
end

# A blockwise user modifier with a per-stratum parameter, with `forward!`
# only and with a hand-written `pullback!`: the local derivative runs group
# by group, its dual numbers as wide as one group's values, state and
# parameter entry at any number of strata.
if supports(:_block_local_back)
    function _custom_modifier_blocks(M)
        return function (wrap, z::Size)
            (; T, L, S) = z
            W = _weights(S, T)
            f = function (θ)
                g, logh, logR, a = _unpack(θ, (L,), (S, L), (S, T), (S,))
                r = Recurrence(g; modifiers = (M(PerStratum(a)),))
                y = wrap(r)(exp.(logR); history = exp.(logh))
                return sum(W .* log.(y))
            end
            θ = _flat(
                _gi(L), fill(log(10.0), S, L),
                [0.05 * _noise(t, k + 13) for k in 1:S, t in 1:T],
                [0.05 + 0.01 * k for k in 1:S]
            )
            return f, θ
        end
    end
    push!(
        CASES,
        Case(
            "custom_modifier_blocks",
            "renewal across strata with a user blockwise modifier, forward " *
                "only",
            _custom_modifier_blocks(AddMean), [1, 5, 20, 50], false,
        ),
        Case(
            "custom_modifier_blocks_pullback",
            "renewal across strata with a user blockwise modifier and its " *
                "pullback!",
            _custom_modifier_blocks(AddMeanHand), [1, 5, 20, 50], false,
        ),
    )
    for name in ("custom_modifier_blocks", "custom_modifier_blocks_pullback")
        REQUIRES[name] = (:_block_local_back,)
        for tier in ("smoke", "realistic")
            push!(TIERS[tier].cases, name)
        end
    end
end

# A whole-step modifier without a `pullback!` that rescales the values to a
# total read by time from a vector, and the built-in `Allocate` doing the
# same with one group: the local derivative seeds the one entry each step
# reads, so its cost does not grow with the number of times.
if supports(:_reads_fewer)
    function _renorm_case(build)
        return function (wrap, z::Size)
            (; T, L, S) = z
            W = _weights(S, T)
            f = function (θ)
                g, logh, logR, logtot = _unpack(θ, (L,), (S, L), (S, T), (T,))
                r = Recurrence(g; modifiers = (build(exp.(logtot), S, T),))
                y = wrap(r)(exp.(logR); history = exp.(logh))
                return sum(W .* log.(y))
            end
            θ = _flat(
                _gi(L), fill(log(10.0), S, L),
                [0.05 * _noise(t, k + 14) for k in 1:S, t in 1:T],
                [log(50.0) + 0.2 * _noise(t, 15) for t in 1:T]
            )
            return f, θ
        end
    end
    _renorm_user(tot, S, T) = Renorm(tot)
    _renorm_builtin(tot, S, T) = CR.Allocate(
        [1:S], TimeVarying(PerStratum(reshape(tot, 1, T)))
    )
    push!(
        CASES,
        Case(
            "custom_modifier_renorm",
            "renewal across strata with a user whole-step modifier reading a " *
                "total by time",
            _renorm_case(_renorm_user), [5], false,
        ),
        Case(
            "custom_modifier_renorm_allocate",
            "the same total with the built-in Allocate",
            _renorm_case(_renorm_builtin), [5], false,
        ),
    )
    for name in ("custom_modifier_renorm", "custom_modifier_renorm_allocate")
        REQUIRES[name] = (:_reads_fewer,)
        for tier in ("smoke", "realistic")
            push!(TIERS[tier].cases, name)
        end
    end
end

# A pointwise modifier without a `pullback!` whose `Init` starts a pool per
# stratum at `N`, and the built-in `Depletion` with the same pools: the
# `Init` derivative is taken stratum by stratum, so its cost grows with the
# number of strata rather than its square.
if supports(:_init_strata_back!)
    function _pool_case(build)
        return function (wrap, z::Size)
            (; T, L, S) = z
            W = _weights(S, T)
            f = function (θ)
                g, logh, logR, logN = _unpack(θ, (L,), (S, L), (S, T), (S,))
                r = Recurrence(g; modifiers = (build(PerStratum(exp.(logN))),))
                y = wrap(r)(exp.(logR); history = exp.(logh))
                return sum(W .* log1p.(y))
            end
            θ = _flat(
                _gi(L), fill(log(10.0), S, L),
                [0.05 * _noise(t, k + 16) for k in 1:S, t in 1:T],
                [log(6.0 * T) + 0.2 * _noise(k, 17) for k in 1:S]
            )
            return f, θ
        end
    end
    _pool_builtin(N) = CR.Depletion(N, CR.Floor())
    push!(
        CASES,
        Case(
            "custom_modifier_pool",
            "renewal across strata with a user pointwise modifier whose Init " *
                "starts a pool",
            _pool_case(Pool), [50], false,
        ),
        Case(
            "custom_modifier_pool_depletion",
            "the same pools with the built-in Depletion",
            _pool_case(_pool_builtin), [50], false,
        ),
    )
    for name in ("custom_modifier_pool", "custom_modifier_pool_depletion")
        REQUIRES[name] = (:_init_strata_back!,)
        for tier in ("smoke", "realistic")
            push!(TIERS[tier].cases, name)
        end
    end
end

# A whole-step modifier without a `pullback!`, as a mixed zone split with an
# occupancy total: the local derivative seeds the values, the state and
# the scalars, one pass while they fit in 24.
"A share `b` of the values mixed evenly over the strata, and the mixed " *
    "values' decaying total, at rate `a`, kept as the state."
struct ZoneShare{B, A}
    b::B
    a::A
end
if supports(:_StepDuals)
    @in_place function CR.forward!(m::ZoneShare, ::CR.Step, v, s, t)
        mean = sum(v) / length(v)
        for k in eachindex(v, s)
            v[k] = (1 - m.b) * v[k] + m.b * mean
            s[k] = m.a * s[k] + v[k]
        end
        return nothing
    end

    function custom_modifier_whole(wrap, z::Size)
        (; T, L, S) = z
        W = _weights(S, T)
        f = function (θ)
            g, logh, logR, p = _unpack(θ, (L,), (S, L), (S, T), (2,))
            r = Recurrence(g; modifiers = (ZoneShare(p[1], p[2]),))
            y = wrap(r)(exp.(logR); history = exp.(logh))
            return sum(W .* log.(y))
        end
        θ = _flat(
            _gi(L), fill(log(10.0), S, L),
            [0.05 * _noise(t, k + 12) for k in 1:S, t in 1:T], [0.2, 0.5]
        )
        return f, θ
    end

    push!(
        CASES,
        Case(
            "custom_modifier_whole",
            "renewal with a user whole-step modifier mixing the strata",
            custom_modifier_whole, [3, 10, 20], false,
        ),
    )
    REQUIRES["custom_modifier_whole"] = (:_StepDuals,)
    for tier in ("smoke", "realistic")
        push!(TIERS[tier].cases, "custom_modifier_whole")
    end

    # A whole-step modifier without a `pullback!` holding an `S × S`
    # matrix: its local derivative seeds `S + S + S²` inputs, more than two
    # passes of dual numbers (48) from 7 strata.
    # Of the sizes, 5 strata take `_ad_wide`, and 20 and 50 take plain AD.
    "The values mixed over the strata by a matrix `M`, `v ← M v`."
    struct MatrixMix{M}
        M::M
    end
    @in_place function CR.forward!(m::MatrixMix, ::CR.Step, v, s, t)
        w = m.M * v
        copyto!(v, w)
        return nothing
    end

    function custom_modifier_matrix(wrap, z::Size)
        (; T, L, S) = z
        W = _weights(S, T)
        f = function (θ)
            g, logh, logR, M = _unpack(θ, (L,), (S, L), (S, T), (S, S))
            r = Recurrence(g; modifiers = (MatrixMix(M),))
            y = wrap(r)(exp.(logR); history = exp.(logh))
            return sum(W .* log.(y))
        end
        mix = [0.8 * (i == j) + 0.2 / S for i in 1:S, j in 1:S]
        θ = _flat(
            _gi(L), fill(log(10.0), S, L),
            [0.05 * _noise(t, k + 14) for k in 1:S, t in 1:T], mix
        )
        return f, θ
    end

    push!(
        CASES,
        Case(
            "custom_modifier_matrix",
            "renewal with a user whole-step modifier holding a mixing matrix",
            custom_modifier_matrix, [5, 20, 50], false,
        ),
    )
    REQUIRES["custom_modifier_matrix"] = (:_StepDuals,)
    for tier in ("smoke", "realistic")
        push!(TIERS[tier].cases, "custom_modifier_matrix")
    end
end

# With the pure step, the `local` arm hides each `step_pullback`, so it
# runs only for the cases whose modifiers have one of their own.
if PURE_STEP
    empty!(LOCAL_CASES)
    push!(LOCAL_CASES, "custom_modifier_strata", "renewal_clamp", "transform")
end

end # module MatrixCases
