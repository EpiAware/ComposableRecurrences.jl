# cost.jl: is a function as fast as the plain code it replaces?
#
#   include("cost.jl")
#   cost("one-lag renewal"; ns = (200, 800)) do n
#       x = fill(1.05, n)
#       f(R) = sum(Recurrence([0.9])(R; history = [1.0]))   # the package
#       function hand(R)                                    # plain Julia
#           y, s = 1.0, 0.0
#           for r in R
#               y = r * 0.9 * y
#               s += y
#           end
#           return s
#       end
#       (; f, hand, x)
#   end
#   print_table()
#
# The function given takes a number of steps `n` and returns a loss `f(x)`,
# the hand-written loss `hand` (or `nothing`), and `x`. It may add
# `hand_grad!(g, x)`, a gradient written by hand, and with it
# `hand_ad = false`, which leaves out the gradient of `hand` by the backend.
#
# `x` is a vector, or a tuple of arrays and numbers for a loss of several
# arguments, `f(x...)`, all differentiated. Take a tuple where `f` would
# otherwise cut its inputs out of one vector, as the cut is then timed too.
# `hand_grad!(g, x...)` then takes a tuple `g` with a `Ref` for each number.
#
# Each time is the least of many samples after a warm-up, in microseconds, at
# the first `n`. `f` is timed twice, before and after `hand` in each round;
# `noise` is the ratio of those two times, and a ratio within it is no result.
#
# Flags: V  value over 1.5 times the hand-written value
#        G  gradient over 1.5 times the best hand-written gradient there is
#        5  gradient over 5 times its own value
#        A  number of allocations grows with the number of steps
#        W  the gradients of `f` and `hand` differ, so the row means nothing
# A flag V, G or 5 needs `SLACK` microseconds lost as well.
#
# Needs DifferentiationInterface, Enzyme and Mooncake.
# Run on a quiet machine, on one core: taskset -c 3 julia --project=... file.jl

import DifferentiationInterface as DI
using DifferentiationInterface: AutoEnzyme, AutoMooncake
using Printf: @sprintf
import Enzyme, Mooncake

const BACKENDS = [
    "Enzyme" => AutoEnzyme(;
        mode = Enzyme.set_runtime_activity(Enzyme.Reverse),
        function_annotation = Enzyme.Const
    ),
    "Mooncake" => AutoMooncake(; config = nothing),
]
const SLACK = Ref(0.5)     # microseconds lost before a ratio is flagged
const BUDGET = Ref(0.3)    # seconds of sampling for each comparison
const ROWS = NamedTuple[]

@noinline function _reps(g::G, n) where {G}
    for _ in 1:n
        g()
    end
    return nothing
end
_time(g::G, n) where {G} = 1.0e6 * (@elapsed _reps(g, n)) / n
# Calls per sample, so that a sample lasts about 0.2 ms.
function _calls(g)
    g()
    t = minimum(_time(g, 1) for _ in 1:5)
    return clamp(ceil(Int, 200 / max(t, 1.0e-3)), 1, 100_000)
end
# Least times of the calls `gs`, sampled in turn so that all see the same
# machine.
function _least(gs...)
    ns = map(_calls, gs)
    best = fill(Inf, length(gs))
    stop = time() + BUDGET[] * length(gs)
    while time() < stop
        for i in eachindex(gs)
            best[i] = min(best[i], _time(gs[i], ns[i]))
        end
    end
    return best
end
_allocs(g) = (g(); g(); minimum(@allocations(g()) for _ in 1:3))

_value(f, x, sink = Ref{Any}(0.0)) = () -> (sink[] = f(x); nothing)
_value(f, x::Tuple, sink = Ref{Any}(0.0)) = () -> (sink[] = f(x...); nothing)
# A call that takes the gradient, and one that returns it as one vector.
function _grad(f, x, backend)
    prep = DI.prepare_gradient(f, backend, x)
    g = similar(x)
    return () -> (DI.gradient!(f, g, prep, backend, x); nothing), () -> g
end
function _grad(f, x::Tuple, backend::AutoEnzyme)
    shadows = map(v -> v isa Number ? nothing : zero(v), x)
    args = map(
        (v, d) -> d === nothing ? Enzyme.Active(v) : Enzyme.Duplicated(v, d),
        x, shadows
    )
    sink = Ref{Any}(nothing)
    function call()
        foreach(d -> d === nothing || fill!(d, 0), shadows)
        sink[] = Enzyme.autodiff(
            backend.mode, Enzyme.Const(f), Enzyme.Active, args...
        )
        return nothing
    end
    out() = _flat(map((a, d) -> d === nothing ? a : d, first(sink[]), shadows))
    return call, out
end
function _grad(f, x::Tuple, ::AutoMooncake)
    cache = Mooncake.prepare_gradient_cache(f, x...)
    sink = Ref{Any}(nothing)
    function call()
        sink[] = Mooncake.value_and_gradient!!(cache, f, x...)
        return nothing
    end
    return call, () -> _flat(Base.tail(last(sink[])))
end
_flat(g) = reduce(vcat, map(v -> v isa Union{Number, Ref} ? [v[]] : vec(v), g))
_buffer(x) = similar(x)
_buffer(x::Tuple) = map(v -> v isa Number ? Ref(zero(v)) : similar(v), x)
_hand_call(g!, buf, x) = () -> (g!(buf, x); nothing)
_hand_call(g!, buf, x::Tuple) = () -> (g!(buf, x...); nothing)

function cost(make, name; ns = (200, 800), backends = BACKENDS)
    small, large = make(ns[1]), make(ns[2])
    return Base.invokelatest(_cost, name, small, large, backends)
end
function _cost(name, a, b, backends)
    (; f, hand, x) = a
    v = _value(f, x)
    if hand === nothing
        t, t2 = _least(v, v)
        h = NaN
    else
        t, h, t2 = _least(v, _value(hand, x), v)
    end
    value = min(t, t2)
    flags(r, lost, limit) = r > limit && lost > SLACK[]
    grow(g1, g2) = _allocs(g2) > 1.5 * _allocs(g1) + 2
    row(kind, t, h, noise, n, flag) = push!(
        ROWS, (;
            name, kind, us = t, hand = h, ratio = t / h,
            of_value = t / value, noise, allocs = n, flag,
        )
    )
    row(
        "value", value, h, max(t, t2) / value, _allocs(v),
        (flags(value / h, value - h, 1.5) ? "V" : "") *
            (grow(v, _value(b.f, b.x)) ? "A" : "")
    )
    for (label, backend) in backends
        try
            gf, out = _grad(f, x, backend)
            calls = Any[gf]
            wrong = false
            gf()
            if hand !== nothing && get(a, :hand_ad, true)
                gh, ref = _grad(hand, x, backend)
                push!(calls, gh)
                gh()
                wrong = !isapprox(out(), ref(); rtol = 1.0e-6)
            end
            if haskey(a, :hand_grad!)
                buf = _buffer(x)
                push!(calls, _hand_call(a.hand_grad!, buf, x))
                calls[end]()
                ref = x isa Tuple ? _flat(buf) : buf
                wrong |= !isapprox(out(), ref; rtol = 1.0e-6)
            end
            ts = _least(calls..., gf)
            g = min(ts[1], ts[end])
            hg = length(ts) > 2 ? minimum(ts[2:(end - 1)]) : NaN
            gb, _ = _grad(b.f, b.x, backend)
            row(
                label, g, hg, max(ts[1], ts[end]) / g, _allocs(gf),
                (flags(g / hg, g - hg, 1.5) ? "G" : "") *
                    (flags(g / value, g - value, 5) ? "5" : "") *
                    (grow(gf, gb) ? "A" : "") * (wrong ? "W" : "")
            )
        catch e
            @warn "$name, $label" exception = first(sprint(showerror, e), 300)
            row(label, NaN, NaN, NaN, -1, "failed")
        end
    end
    return nothing
end

# The rows, most time lost against the hand-written version first, or against
# five times the value where there is none.
_lost(r) = isnan(r.hand) ? r.us * (1 - 5 / r.of_value) : r.us - r.hand
function print_table(io = stdout; flagged = false, rows = ROWS)
    println(
        io, "| Case | What | µs | hand | ratio | × value | noise | allocs |",
        " flags |"
    )
    println(io, "|:--|:--|--:|--:|--:|--:|--:|--:|:--|")
    fmt(x) = isnan(x) ? "" : @sprintf("%.2f", x)
    for r in sort(rows; by = r -> isnan(r.us) ? Inf : _lost(r), rev = true)
        flagged && isempty(r.flag) && continue
        println(
            io, "| ", join(
                (
                    r.name, r.kind, fmt(r.us), fmt(r.hand), fmt(r.ratio),
                    fmt(r.of_value), fmt(r.noise), r.allocs, r.flag,
                ), " | "
            ), " |"
        )
    end
    return nothing
end
# One tab-separated line per row, to compare runs.
function save_rows(path)
    return open(path, "w") do io
        println(io, join(keys(first(ROWS)), '\t'))
        foreach(r -> println(io, join(values(r), '\t')), ROWS)
    end
end
