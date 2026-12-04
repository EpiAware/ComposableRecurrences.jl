# A single study: BVDOutbreakSize's occupancy balance and in-care census as
# its hand loops with their hand Mooncake rules
# (`test/usecases/references`), beside the same models as one pure step on
# a kernel-free `Recurrence`, with and without a `step_pullback`, and the
# occupancy balance as `Depletion` flows. Direct calls, timed interleaved in
# one process.
#
#   julia --project=benchmark --threads=1 benchmark/step_parity.jl OUT.tsv \
#       [targets] [sizes]
#
# `targets` are among primal, Mooncake, Enzyme, ForwardDiff and ReverseDiff
# and `sizes` are step counts, both comma separated. `ROUNDS` and `BSECONDS`
# set the rounds and the seconds per arm and round. Each round times every
# arm once, in an order that rotates, with the hand arm timed twice (`hand`
# and `hand2`): their ratio is the A/A noise of the run.
using ComposableRecurrences
using ComposableRecurrences: ComposableRecurrences as CR, TimeVarying
using LinearAlgebra: dot
import Mooncake
using ADFixtures: MatrixCases as MC
const BVDRef = MC.BVDRef
const BVDPort = MC.BVDPort

# ---- occupancy as one pure step ---------------------------------------------

struct Occupancy{K, A, B, D, R, O, H}
    κ::K
    A_bvd::A
    A_bg::B
    deaths::D
    recover::R
    ruleout::O
    h::H
end
CR.blocks(::Occupancy) = (5, 4)
CR.init(::Occupancy, θ, history) = 0
function CR.step(::Occupancy, θ, v, s)
    Pb, Pg, Pc, Ps = s
    z = zero(Pb)
    out = θ.deaths + θ.recover
    ab = θ.κ * Ps
    unconf = max(Pb - Pc, z)
    denom = max(Ps, eps(typeof(Ps)))
    Ob = max(Pb + θ.A_bvd - out - ab * (unconf / denom), z)
    Og = max(Pg + θ.A_bg - θ.ruleout - ab * (Pg / denom), z)
    share = Pb > z ? Pc / Pb : z
    Oc = clamp(Pc + θ.h * unconf - out * share, z, Ob)
    D = Ob + Og
    Os = max(D - Oc, z)
    return (D, Ob, Oc, Os, ab), (Ob, Og, Oc, Os)
end
function occupancy_model(A_bvd, A_bg, deaths, recover, ruleout, κ, h)
    return Occupancy(
        κ, TimeVarying(A_bvd), TimeVarying(A_bg), TimeVarying(deaths),
        TimeVarying(recover), TimeVarying(ruleout), TimeVarying(h)
    )
end
function occupancy_step(A_bvd, A_bg, deaths, recover, ruleout, κ, h)
    m = occupancy_model(A_bvd, A_bg, deaths, recover, ruleout, κ, h)
    return Recurrence(; modifiers = (m,))(; stop = length(A_bvd))
end

# The same step with its pullback written out.
function occupancy_back(A_bvd, A_bg, deaths, recover, ruleout, κ, h)
    m = OccupancyPB(
        κ, TimeVarying(A_bvd), TimeVarying(A_bg), TimeVarying(deaths),
        TimeVarying(recover), TimeVarying(ruleout), TimeVarying(h)
    )
    return Recurrence(; modifiers = (m,))(; stop = length(A_bvd))
end
struct OccupancyPB{K, A, B, D, R, O, H}
    κ::K
    A_bvd::A
    A_bg::B
    deaths::D
    recover::R
    ruleout::O
    h::H
end
CR.blocks(::OccupancyPB) = (5, 4)
CR.init(::OccupancyPB, θ, history) = 0
function CR.step(::OccupancyPB, θ, v, s)
    Pb, Pg, Pc, Ps = s
    z = zero(Pb)
    out = θ.deaths + θ.recover
    ab = θ.κ * Ps
    unconf = max(Pb - Pc, z)
    denom = max(Ps, eps(typeof(Ps)))
    Ob = max(Pb + θ.A_bvd - out - ab * (unconf / denom), z)
    Og = max(Pg + θ.A_bg - θ.ruleout - ab * (Pg / denom), z)
    share = Pb > z ? Pc / Pb : z
    Oc = clamp(Pc + θ.h * unconf - out * share, z, Ob)
    D = Ob + Og
    Os = max(D - Oc, z)
    return (D, Ob, Oc, Os, ab), (Ob, Og, Oc, Os)
end
function CR.step_pullback(::OccupancyPB, θ, v, s, v̄, s̄)
    Pb, Pg, Pc, Ps = s
    z = zero(Pb)
    ε = eps(typeof(Ps))
    out = θ.deaths + θ.recover
    ab = θ.κ * Ps
    xu = Pb - Pc
    unconf = max(xu, z)
    denom = max(Ps, ε)
    qu, qg = unconf / denom, Pg / denom
    xb = Pb + θ.A_bvd - out - ab * qu
    Ob = max(xb, z)
    xg = Pg + θ.A_bg - θ.ruleout - ab * qg
    Og = max(xg, z)
    share = Pb > z ? Pc / Pb : z
    xc = Pc + θ.h * unconf - out * share
    Oc = clamp(xc, z, Ob)
    D = Ob + Og
    xs = D - Oc
    gD, gOb, gOc, gOs, gab = v̄
    gOb += s̄[1]
    gOg = s̄[2]
    gOc += s̄[3]
    gOs += s̄[4]
    if xs > z
        gD += gOs
        gOc -= gOs
    end
    gxc = z
    if xc > z
        if xc < Ob
            gxc = gOc
        else
            gOb += gOc
        end
    end
    nb, nc = z, gxc
    gout = -gxc * share
    if Pb > z
        gshare = -gxc * out
        nc += gshare / Pb
        nb -= gshare * share / Pb
    end
    h̄ = gxc * unconf
    gu = gxc * θ.h
    gOb += gD
    gOg += gD
    gxb = xb > z ? gOb : z
    gxg = xg > z ? gOg : z
    nb += gxb
    gout -= gxb
    ng = gxg
    gab -= gxb * qu + gxg * qg
    gqu, gqg = -gxb * ab, -gxg * ab
    gu += gqu / denom
    ng += gqg / denom
    gden = -(gqu * qu + gqg * qg) / denom
    ns = Ps > ε ? gden : z
    if xu > z
        nb += gu
        nc -= gu
    end
    κ̄ = gab * Ps
    ns += gab * θ.κ
    θ̄ = (;
        κ = κ̄, A_bvd = gxb, A_bg = gxg, deaths = gout, recover = gout,
        ruleout = -gxg, h = h̄,
    )
    return map(zero, v), (nb, ng, nc, ns), θ̄
end

# ---- census as one pure step ------------------------------------------------

struct Census{K, D, B, X, O}
    κ::K
    demand::D
    bvd::B
    raw::X
    offset::O
end
CR.blocks(::Census) = (4, 1)
CR.init(::Census, θ, history) = 0
function CR.step(::Census, θ, v, s)
    z = zero(θ.raw)
    confirmed = clamp(θ.raw, z, θ.bvd)
    total = θ.demand + θ.offset
    unconfirmed = max(θ.demand - confirmed, z)
    return (confirmed, max(total - confirmed, z), θ.κ * only(s), total),
        (unconfirmed,)
end
function census_step(demand, O_bvd, raw, κ, offset)
    m = Census(
        κ, TimeVarying(demand), TimeVarying(O_bvd), TimeVarying(raw),
        TimeVarying(offset)
    )
    return Recurrence(; modifiers = (m,))(; stop = length(demand))
end

struct CensusPB{K, D, B, X, O}
    κ::K
    demand::D
    bvd::B
    raw::X
    offset::O
end
CR.blocks(::CensusPB) = (4, 1)
CR.init(::CensusPB, θ, history) = 0
function CR.step(::CensusPB, θ, v, s)
    z = zero(θ.raw)
    confirmed = clamp(θ.raw, z, θ.bvd)
    total = θ.demand + θ.offset
    unconfirmed = max(θ.demand - confirmed, z)
    return (confirmed, max(total - confirmed, z), θ.κ * only(s), total),
        (unconfirmed,)
end
function CR.step_pullback(::CensusPB, θ, v, s, v̄, s̄)
    z = zero(θ.raw)
    x, hi = θ.raw, θ.bvd
    c = clamp(x, z, hi)
    total = θ.demand + θ.offset
    gc, gs, ga, gt = v̄
    gu = only(s̄)
    gs = total - c > z ? gs : z
    gu = θ.demand - c > z ? gu : z
    gtot = gt + gs
    gc = gc - gs - gu
    gx = (x > hi || x < z) ? z : gc
    gb = x > hi ? gc : z
    θ̄ = (;
        κ = ga * only(s), demand = gtot + gu, bvd = gb, raw = gx,
        offset = gtot,
    )
    return map(zero, v), (ga * θ.κ,), θ̄
end
function census_back(demand, O_bvd, raw, κ, offset)
    m = CensusPB(
        κ, TimeVarying(demand), TimeVarying(O_bvd), TimeVarying(raw),
        TimeVarying(offset)
    )
    return Recurrence(; modifiers = (m,))(; stop = length(demand))
end

# ---- losses -----------------------------------------------------------------

score(W, rows, Y::AbstractMatrix) = dot(W, Y)
score(W, rows, y::NamedTuple) = sum(map(dot, rows, values(y)))
Mooncake.@is_primitive(
    Mooncake.MinimalCtx,
    Tuple{typeof(score), Matrix{Float64}, Any, NamedTuple}
)
function Mooncake.rrule!!(
        ::Mooncake.CoDual{typeof(score)}, W::Mooncake.CoDual{Matrix{Float64}},
        rows::Mooncake.CoDual, y::Mooncake.CoDual{<:NamedTuple}
    )
    rp, ȳ = Mooncake.primal(rows), Mooncake.tangent(y)
    val = score(Mooncake.primal(W), rp, Mooncake.primal(y))
    function score_pullback!!(l̄::Float64)
        for k in eachindex(rp)
            ȳk, r = ȳ[k], rp[k]
            @inbounds for t in eachindex(ȳk)
                ȳk[t] += l̄ * r[t]
            end
        end
        return ntuple(_ -> Mooncake.NoRData(), 4)
    end
    return Mooncake.zero_fcodual(val), score_pullback!!
end

Mooncake.@is_primitive(
    Mooncake.MinimalCtx,
    Tuple{typeof(score), Matrix{Float64}, Any, Matrix{Float64}}
)
function Mooncake.rrule!!(
        ::Mooncake.CoDual{typeof(score)}, W::Mooncake.CoDual{Matrix{Float64}},
        rows::Mooncake.CoDual, Y::Mooncake.CoDual{Matrix{Float64}}
    )
    Wp, Ȳ = Mooncake.primal(W), Mooncake.tangent(Y)
    val = dot(Wp, Mooncake.primal(Y))
    function score_matrix_pullback!!(l̄::Float64)
        @inbounds for i in eachindex(Ȳ, Wp)
            Ȳ[i] += l̄ * Wp[i]
        end
        return ntuple(_ -> Mooncake.NoRData(), 4)
    end
    return Mooncake.zero_fcodual(val), score_matrix_pullback!!
end

# A kernel that does no work, for the cost of the loss around a kernel.
struct Null{N} end
(::Null{N})(args...) where {N} = zeros(N, length(first(args)))
Mooncake.@is_primitive Mooncake.MinimalCtx Tuple{Null, Vararg}
function Mooncake.rrule!!(
        f::Mooncake.CoDual{<:Null}, args::Vararg{Mooncake.CoDual, M}
    ) where {M}
    y = Mooncake.primal(f)(map(Mooncake.primal, args)...)
    zeros_of = map(a -> Mooncake.zero_rdata(Mooncake.primal(a)), args)
    pb(::Mooncake.NoRData) = (Mooncake.NoRData(), zeros_of...)
    return Mooncake.CoDual(y, zero(y)), pb
end

# The arms of each model: `(name => kernel)`, a kernel taking the model's
# inputs and returning the hand outputs or the package's strata × days.
occ_hand(args...) = BVDRef.accumulate_occupancy(args...)
occ_loop(args...) = BVDRef._accumulate_occupancy(Val(false), args...)
occ_builtin(args...) = MC._bvd_occupancy_rule(identity, args...)
cen_hand(args...) = BVDRef.incare_census(args...)
cen_loop(args...) = BVDRef._incare_census(Val(false), args...)

# The inputs of a kernel from the blocks of `θ`, block `S` as its one number.
@inline function kernel_args(xs::Tuple, ::Val{S}) where {S}
    return ntuple(i -> i == S ? xs[i][1] : xs[i], Val(length(xs)))
end
function loss(kernel::K, W, rows, blocks, scalar::Val) where {K}
    return function (θ)
        xs = MC._split_blocks(θ, blocks)
        return score(W, rows, kernel(kernel_args(xs, scalar)...))
    end
end

function occupancy_case(kernel, T)
    W = MC._weights(5, T)
    rows = ntuple(k -> W[k, :], 5)
    return loss(kernel, W, rows, MC._occ_blocks(T), Val(6)), MC._occ_theta(T)
end
function census_case(kernel, T)
    W = [MC._noise(t, k + 51) for k in 1:4, t in 1:T]
    rows = ntuple(k -> W[k, :], 4)
    θ = MC._flat(
        [30 + 5 * MC._noise(t, 55) for t in 1:T],
        [15 + 3 * MC._noise(t, 56) for t in 1:T],
        [10 + 12 * MC._noise(t, 57) for t in 1:T], [0.02],
        [2 * MC._noise(t, 58) for t in 1:T]
    )
    return loss(kernel, W, rows, MC._census_blocks(T), Val(4)), θ
end

const MODELS = (
    occupancy = (
        case = occupancy_case,
        arms = (
            "hand" => occ_hand, "hand loop" => occ_loop,
            "CR built-in" => occ_builtin, "CR step" => occupancy_step,
            "CR step+pullback" => occupancy_back,
        ),
    ),
    census = (
        case = census_case,
        arms = (
            "hand" => cen_hand, "hand loop" => cen_loop,
            "CR step" => census_step, "CR step+pullback" => census_back,
        ),
    ),
)

# ---- timing ----------------------------------------------------------------

using BenchmarkTools, Statistics, Printf
import DifferentiationInterface as DI
using ADTypes
import ForwardDiff, Enzyme
const ReverseDiff = Base.require(
    Base.PkgId(
        Base.UUID("37e2e3b7-166d-5795-8a7a-e32c996b4267"), "ReverseDiff"
    )
)

const BACKENDS = Dict(
    "ForwardDiff" => AutoForwardDiff(),
    "Mooncake" => AutoMooncake(; config = nothing),
    "Enzyme" => AutoEnzyme(;
        mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
        function_annotation = Enzyme.Const,
    ),
    "ReverseDiff" => AutoReverseDiff(; compile = true),
)

relerr(a, b) = maximum(abs, a .- b) / max(maximum(abs, b), eps())

function runner(f, θ, target)
    target == "primal" && return () -> f(θ)
    backend = BACKENDS[target]
    prep = DI.prepare_gradient(f, backend, copy(θ))
    g = similar(θ)
    return () -> (DI.gradient!(f, g, prep, backend, θ); g)
end

function time_cell(model, T, target, rounds, seconds)
    spec = MODELS[model]
    names = String[]
    runs = Function[]
    ref = nothing
    for (name, kernel) in spec.arms
        f, θ = spec.case(kernel, T)
        run = try
            r = runner(f, θ, target)
            r()
            r
        catch err
            @printf(
                stderr, "%s %s %s failed: %s\n", model, name, target,
                first(sprint(showerror, err), 300)
            )
            continue
        end
        out = copy.(run())
        if name == "hand"
            ref = target == "primal" ? out : ForwardDiff.gradient(f, θ)
        end
        err = target == "primal" ? abs(out - ref) / abs(ref) :
            relerr(out, ref)
        @printf(
            stderr, "%-10s T=%-4d %-12s %-18s relerr %.1e\n", model, T,
            target, name, err
        )
        push!(names, name)
        push!(runs, run)
        if name == "hand"
            push!(names, "hand2")
            push!(runs, run)
        end
    end
    n = length(runs)
    mins = fill(Inf, n)
    meds = [Float64[] for _ in 1:n]
    allocs = zeros(Int, n)
    for r in 1:rounds, i in circshift(1:n, r - 1)
        run = runs[i]
        b = @benchmark $run() samples = 100000 evals = 1 seconds = seconds
        mins[i] = min(mins[i], minimum(b.times))
        push!(meds[i], median(b.times))
        allocs[i] = b.allocs
    end
    return [
        (model, T, target, names[i], mins[i], median(meds[i]), allocs[i])
            for i in 1:n
    ]
end

function main(args)
    out = args[1]
    targets = length(args) > 1 ? split(args[2], ',') :
        ["primal", "Mooncake", "Enzyme", "ForwardDiff", "ReverseDiff"]
    sizes = length(args) > 2 ? parse.(Int, split(args[3], ',')) :
        [60, 220, 1000]
    rounds = parse(Int, get(ENV, "ROUNDS", "5"))
    seconds = parse(Float64, get(ENV, "BSECONDS", "0.3"))
    open(out, "w") do io
        println(io, "model\tT\ttarget\tarm\tmin_ns\tmedian_ns\tallocs")
        for target in targets, model in keys(MODELS), T in sizes
            for row in time_cell(model, T, String(target), rounds, seconds)
                println(io, join(row, '\t'))
                flush(io)
            end
        end
    end
    return nothing
end
main(ARGS)
