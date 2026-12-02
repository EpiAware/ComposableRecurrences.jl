#!/usr/bin/env julia
# Parity of a user's extension with a built-in: the built-in hazard
# depletion against the user copy of it in `docs_draw.jl`, written through
# the public route alone, on each way a model is run.
#
#   julia --project=benchmark --threads=4 benchmark/parity.jl [OUT.csv]
#
# Each row checks that the two agree and times both. A round times the
# built-in, the user copy and the built-in again, and the rounds alternate
# in one process. The ratio is the user copy's fastest time over the
# built-in's, and the band is the largest ratio of the built-in's two times
# in a round, its noise. The Performance page of "Writing new types" reads
# the file, `benchmark/results/parity.csv` by default.
using ADTypes: AutoEnzyme, AutoForwardDiff, AutoMooncake, AutoMooncakeForward
using Adapt: Adapt, adapt
using Base.ScopedValues: with
using ComposableRecurrences
using ComposableRecurrences: ComposableRecurrences as CR
import DifferentiationInterface as DI
import Enzyme, ForwardDiff, Mooncake
using JLArrays: JLArray
using KernelAbstractions: KernelAbstractions
using Printf: @sprintf

include(joinpath(@__DIR__, "docs_draw.jl"))
# What a user adds to trace the copy and to move it to a device.
CR.ntrace(::DrawPullback, S) = 3S
CR.trace(::DrawPullback, θ, v, s, v′, s′) = (s′, v′, v - v′)
function Adapt.adapt_structure(to, m::DrawPullback)
    return DrawPullback(adapt(to, m.N), adapt(to, m.pool))
end

const ROUNDS = 5
const SECONDS = 0.3

# The fastest call of `f` in `SECONDS`, in microseconds.
function fastest(f)
    f()
    best, stop = Inf, time() + SECONDS
    while time() < stop
        best = min(best, @elapsed f())
    end
    return 1.0e6 * best
end

# The built-in and the user copy on `S` strata, with the input and history.
function models(S; L = 20, T = 200, history = L)
    g = exp.(-0.2 .* (1:L))
    g ./= sum(g)
    # A vector: a range here would send both models to plain AD.
    N = [1.0e5 * (1 + 0.1 * k) for k in 1:S]
    h = [10.0 + k + 0.1 * i for k in 1:S, i in 1:history]
    pool = N .- vec(sum(h; dims = 2))
    R = [1.2 + 0.1 * sin(k + t) for k in 1:S, t in 1:T]
    builtin = CR.Depletion(PerStratum(N); pools = (S = PerStratum(pool),))
    user = DrawPullback(PerStratum(N), PerStratum(pool))
    make(m) = Recurrence(g; modifiers = (m,))
    return make(builtin), make(user), R, h
end

weights(x) = cos.(0.37 .* reshape(1:length(x), size(x)))
same(a, b) = isapprox(collect(a), collect(b); rtol = 1.0e-8)

# One row: the two calls `f(model)` agree under `agree`, and their times.
function row(name, f, agree, builtin, user)
    ok = agree(f(builtin), f(user))
    tb, tu, band = Inf, Inf, 1.0
    for _ in 1:ROUNDS
        b1, u, b2 = fastest(() -> f(builtin)), fastest(() -> f(user)),
            fastest(() -> f(builtin))
        tb, tu = min(tb, b1, b2), min(tu, u)
        band = max(band, b1 / b2, b2 / b1)
    end
    @info name agree = ok builtin_us = tb user_us = tu
    return (; name, agree = ok, builtin_us = tb, user_us = tu, band)
end

# The loss of one model, as a function of the input alone: one type for
# the preparation and the call of a gradient.
struct Of{F, R}
    loss::F
    model::R
end
(f::Of)(x) = f.loss(f.model, x)

# A gradient through `backend` of `loss(model, x)` in `x`.
function gradient_row(name, backend, loss, x, builtin, user)
    fs = IdDict(r => Of(loss, r) for r in (builtin, user))
    preps = IdDict(r => DI.prepare_gradient(fs[r], backend, x) for r in keys(fs))
    f(r) = DI.gradient(fs[r], preps[r], backend, x)
    return row(name, f, same, builtin, user)
end

# The rule's forward and reverse pass, as a backend calls them.
function rule_passes(op, x, h, w)
    args = (CR._run_args(op, x, h, nothing, nothing, 1)..., nothing)
    CR._route_val(op, args...) === Val(:rule) ||
        error("the model does not take the rule")
    y, cache = CR._run_forward(op, args...)
    rest = map(_ -> nothing, Base.tail(args))
    grads = (;
        piece = CR._zero_mirror(op), y = copy(w), args = (zero(x), rest...),
    )
    CR._run_pullback!(grads, op, cache)
    return first(grads.args)
end

function resumed(r, R, h)
    half = size(R, 2) ÷ 2
    y, state = r(R; history = h, stop = half, record = CR.Resume())
    return hcat(y, r(R; state))
end

# The forward run at three numbers of strata, and under threads.
function forward_rows()
    out = map((1, 5, 50)) do S
        b, u, R, h = models(S)
        row("forward run; $S strata", r -> r(R; history = h), same, b, u)
    end
    b, u, R, h = models(50)
    threaded(r) = with(() -> r(R; history = h), CR.EXECUTOR => CR.Threaded())
    name = "forward run; Threaded; 50 strata"
    return [out..., row(name, threaded, same, b, u)]
end

# A recorded and a resumed run.
function record_rows(b, u, R, h)
    traced(r) = r(R; history = h, record = CR.Trace())
    both(x, y) = same(x.y, y.y) && same(only(x.trace), only(y.trace))
    return [
        row("forward run; record = Trace()", traced, both, b, u),
        row("forward run; resumed at half", r -> resumed(r, R, h), same, b, u),
    ]
end

function backends()
    reverse = Enzyme.set_runtime_activity(Enzyme.Reverse)
    forward = Enzyme.set_runtime_activity(Enzyme.Forward)
    constant = Enzyme.Const
    return (
        "ForwardDiff" => AutoForwardDiff(),
        "Mooncake reverse" => AutoMooncake(; config = nothing),
        "Mooncake forward" => AutoMooncakeForward(; config = nothing),
        "Enzyme reverse" =>
            AutoEnzyme(; mode = reverse, function_annotation = constant),
        "Enzyme forward" =>
            AutoEnzyme(; mode = forward, function_annotation = constant),
    )
end

# The gradient in the input on each backend, and through the trace.
function gradient_rows(b, u, R, h)
    W = weights(R)
    rule_passes(b, R, h, W), rule_passes(u, R, h, W)
    loss(r, x) = sum(W .* r(x; history = h))
    function traced_loss(r, x)
        run = r(x; history = h, record = CR.Trace())
        return sum(W .* run.y) + sum(abs2, only(run.trace))
    end
    out = map(collect(backends())) do (name, backend)
        gradient_row("gradient; $name", backend, loss, R, b, u)
    end
    mooncake = AutoMooncake(; config = nothing)
    name = "gradient through Trace(); Mooncake reverse"
    return [out..., gradient_row(name, mooncake, traced_loss, R, b, u)]
end

# The gradient in the history, at a length where an init pullback that
# swept the history would show.
function history_row()
    b, u, R, h = models(5; history = 400)
    W = weights(R)
    loss(r, z) = sum(W .* r(R; history = z))
    mooncake = AutoMooncake(; config = nothing)
    name = "gradient in a history of 400; Mooncake reverse"
    return gradient_row(name, mooncake, loss, h, b, u)
end

# The forward run and the rule's two passes on a device array.
function device_rows(b, u, R, h)
    bd, ud = adapt(JLArray, b), adapt(JLArray, u)
    Rd, hd, Wd = JLArray(R), JLArray(h), JLArray(weights(R))
    passes(r) = rule_passes(r, Rd, hd, Wd)
    return [
        row("forward run; JLArray", r -> r(Rd; history = hd), same, bd, ud),
        row("rule passes; JLArray", passes, same, bd, ud),
    ]
end

function rows()
    b, u, R, h = models(5)
    return vcat(
        forward_rows(), record_rows(b, u, R, h), gradient_rows(b, u, R, h),
        [history_row()], device_rows(b, u, R, h)
    )
end

function main(file)
    revision = readchomp(`git -C $(@__DIR__) rev-parse --short=8 HEAD`)
    cpu = replace(first(Sys.cpu_info()).model, ',' => ' ')
    open(file, "w") do io
        header = "dimension,agree,builtin_us,user_us,ratio,band,revision," *
            "julia,cpu,threads"
        println(io, header)
        for r in rows()
            println(
                io, join(
                    (
                        r.name, r.agree, @sprintf("%.2f", r.builtin_us),
                        @sprintf("%.2f", r.user_us),
                        @sprintf("%.2f", r.user_us / r.builtin_us),
                        @sprintf("%.2f", r.band), revision, VERSION, cpu,
                        Threads.nthreads(),
                    ), ','
                )
            )
        end
    end
    return println("wrote ", file)
end

if abspath(PROGRAM_FILE) == @__FILE__
    main(get(ARGS, 1, joinpath(@__DIR__, "results", "parity.csv")))
end
