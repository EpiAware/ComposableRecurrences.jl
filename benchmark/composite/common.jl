# EXPERIMENT, not part of the package: shared code of the composite
# investigation (see README.md in this folder). Nothing here is public API
# and nothing here is loaded by the package, its tests or the benchmarks.
#
# It holds an interleaved timing harness, the chains timed, their
# hand-written references and `Chain`, a prototype composite of one
# recurrence followed by convolutions that is one operator to the rules.
using ComposableRecurrences
using ComposableRecurrences: ComposableRecurrences as CR
using Printf: @sprintf

const ROUNDS = parse(Int, get(ENV, "COMPOSITE_ROUNDS", "5"))
const SECONDS = parse(Float64, get(ENV, "COMPOSITE_SECONDS", "0.3"))

# == Timing ==

# The fastest call of `f` in `SECONDS`, in microseconds. Calls are timed
# in batches long enough for the clock, so a call of tens of nanoseconds
# is resolved.
function fastest(f::F) where {F}
    f()
    n = 1
    while true
        t = @elapsed for _ in 1:n
            f()
        end
        (t > 2.0e-5 || n >= 2^20) && break
        n *= 2
    end
    best, stop = Inf, time() + SECONDS
    while time() < stop
        t = @elapsed for _ in 1:n
            f()
        end
        best = min(best, t / n)
    end
    return 1.0e6 * best
end

# One row: a round times the base, each variant and the base again, and
# the rounds alternate in one process. A time is the fastest over the
# rounds. The band is the largest ratio of the base's two times in a
# round, its noise: a ratio inside the band is no difference.
function row(name, base::Pair, variants::Pair...)
    tb, band = Inf, 1.0
    tv = fill(Inf, length(variants))
    for _ in 1:ROUNDS
        b1 = fastest(last(base))
        for (i, v) in enumerate(variants)
            tv[i] = min(tv[i], fastest(last(v)))
        end
        b2 = fastest(last(base))
        tb = min(tb, b1, b2)
        band = max(band, b1 / b2, b2 / b1)
    end
    out = (;
        name, base = first(base), base_us = tb, band,
        variants = [first(v) => t for (v, t) in zip(variants, tv)],
    )
    report(out)
    return out
end

# The machine and settings, printed at the head of each result file.
function header()
    println(
        "Julia ", VERSION, ", ", Threads.nthreads(), " thread, ",
        strip(Sys.cpu_info()[1].model), ", ", Sys.CPU_THREADS, " cores, ",
        ROUNDS, " rounds of ", SECONDS, " s; revision ",
        readchomp(`git -C $(@__DIR__) rev-parse --short HEAD`)
    )
    return nothing
end

us(t) = t < 0.01 ? @sprintf("%.4f", t) : t < 1 ? @sprintf("%.3f", t) : t < 100 ? @sprintf("%.2f", t) :
    @sprintf("%.0f", t)
function report(r)
    cells = [
        "$(n) $(us(t)) μs (×$(@sprintf("%.2f", t / r.base_us)))"
            for (n, t) in r.variants
    ]
    println(
        "| ", r.name, " | ", r.base, " ", us(r.base_us), " μs | ",
        join(cells, " | "), " | band ", @sprintf("%.2f", r.band), " |"
    )
    flush(stdout)
    return nothing
end

same(a, b) = isapprox(collect(a), collect(b); rtol = 1.0e-8)

# == The chains ==

normalised(w) = w ./ sum(w)
const GI = normalised([exp(-(l - 4.0)^2 / 4) for l in 1:7])
const DELAY = normalised([exp(-(l - 3.0)^2 / 6) for l in 0:9])
const ONSET = [0.0, 0.2, 0.5, 0.3]
const ADMIT = [0.3, 0.4, 0.2, 0.1]
const DEATH = [0.1, 0.2, 0.4, 0.2, 0.1]

# A reproduction number that keeps the series bounded over any length.
gain_series(T) = [1.0 + 0.3 * sin(t / 9) for t in 1:T]
gain_strata(S, T) = [1.0 + 0.3 * sin(t / 9 + k) for k in 1:S, t in 1:T]
seed_series() = fill(10.0, length(GI))
seed_strata(S) = [10.0 + k for k in 1:S, _ in 1:length(GI)]

# Two operators: a renewal and a reporting delay that reads the seed as
# its history, as the Wren models and the getting-started page write it.
const RENEWAL = Recurrence(GI)
const REPORT = Convolution(DELAY)
function separate2(R, h, o = HOST)
    infections = o.renewal(R; history = h)
    return o.report(infections; history = h)
end

# The same two operators with no new object and no copy into the delay:
# the renewal writes the seed in front of its output, the delay reads that
# series in its own layout, and the seed times are dropped at the end.
function joined2(R, h, o = HOST)
    joined = o.renewal(R; history = h, include_history = true)
    reports = o.report(joined)
    m = size(h, ndims(h))
    return collect(selectdim(reports, ndims(reports), (m + 1):size(reports, ndims(reports))))
end

# Four operators: the renewal, then onsets, admissions and deaths, as the
# clinical outcomes tutorial writes them.
const ONSETS, ADMISSIONS, DEATHS =
    Convolution(ONSET), Convolution(ADMIT), Convolution(DEATH)
function separate4(R, h, o = HOST)
    infections = o.renewal(R; history = h)
    onsets = o.onsets(infections)
    admissions = o.admissions(onsets; gain = 0.1)
    return o.deaths(admissions; gain = 0.25)
end
# The operators of both chains, on the host; a device run adapts them.
const HOST = (;
    renewal = RENEWAL, report = REPORT, onsets = ONSETS,
    admissions = ADMISSIONS, deaths = DEATHS,
)

# == The same chains on the package's loops, fused by hand ==

# One set of checks, one buffer for the renewal, and each delay reading
# the buffer of the stage before it in place: no copy in, no copy out
# between stages. This is what a composite could do at best with the
# loops the package has. Only the last stage is returned.
function fused_renewal(r, R, h)
    (; L, D, S, T) = CR._checked_call(r, R, nothing, h, nothing, 1, nothing)
    Tp = CR._buffer_eltype(
        CR.param_eltype((r, R, nothing, h, nothing)), r.modifiers
    )
    _, H, = CR._run(
        Tp, r, R, nothing, h, nothing, 1, L, D, S, T, Val(false)
    )
    return H, D, S, T, Tp
end
function fused_delay!(Y, kernel, X, o)
    CR._with_executor() do ex
        CR._convolve!(ex, Y, kernel, X, o, 1)
    end
    return Y
end
function fused2(R, h, o = HOST)
    H, D, S, T, Tp = fused_renewal(o.renewal, R, h)
    Y = fused_delay!(CR._zeros(h, Tp, T, S), o.report.kernel, H, D)
    return CR._finish_owned(Y, R, true, nothing, 1)
end
function fused4(R, h, o = HOST)
    H, D, S, T, Tp = fused_renewal(o.renewal, R, h)
    # The tutorial's first delay reads no history: rows `D + 1` on.
    X = view(H, (D + 1):(D + T), :)
    A = fused_delay!(CR._zeros(h, Tp, T, S), o.onsets.kernel, X, 0)
    B = fused_delay!(CR._zeros(h, Tp, T, S), o.admissions.kernel, A, 0)
    B .*= 0.1
    C = fused_delay!(CR._zeros(h, Tp, T, S), o.deaths.kernel, B, 0)
    C .*= 0.25
    return CR._finish_owned(C, R, true, nothing, 1)
end

# == The same chains as hand-written loops ==

# One series: `x` holds the seed and then the infections.
function renewal_loop(R::AbstractVector, h, gi)
    T, L = length(R), length(gi)
    x = Vector{typeof(R[1] * h[1] * gi[1])}(undef, L + T)
    @inbounds for i in 1:L
        x[i] = h[i]
    end
    @inbounds for t in 1:T
        p = zero(eltype(x))
        @simd for l in 1:L
            p += gi[l] * x[L + t - l]
        end
        x[L + t] = R[t] * p
    end
    return x
end
# The delay of `x` from offset `o`, reading the `o` entries before it as
# history and zero before them.
function delay_loop(x::AbstractVector, w, o, gain = true)
    T, Lw = length(x) - o, length(w)
    μ = similar(x, T)
    @inbounds for t in 1:T
        c = zero(eltype(x))
        for l in 0:min(Lw - 1, o + t - 1)
            c += w[l + 1] * x[o + t - l]
        end
        μ[t] = gain * c
    end
    return μ
end
# Strata as rows, as the public layout has them.
function renewal_loop(R::AbstractMatrix, h, gi)
    (S, T), L = size(R), length(gi)
    x = Matrix{typeof(R[1] * h[1] * gi[1])}(undef, S, L + T)
    @inbounds for i in 1:L, k in 1:S
        x[k, i] = h[k, i]
    end
    @inbounds for t in 1:T, k in 1:S
        p = zero(eltype(x))
        for l in 1:L
            p += gi[l] * x[k, L + t - l]
        end
        x[k, L + t] = R[k, t] * p
    end
    return x
end
function delay_loop(x::AbstractMatrix, w, o, gain = true)
    S, T, Lw = size(x, 1), size(x, 2) - o, length(w)
    μ = similar(x, S, T)
    @inbounds for t in 1:T, k in 1:S
        c = zero(eltype(x))
        for l in 0:min(Lw - 1, o + t - 1)
            c += w[l + 1] * x[k, o + t - l]
        end
        μ[k, t] = gain * c
    end
    return μ
end
hand2(R, h) = delay_loop(renewal_loop(R, h, GI), DELAY, length(GI))
function hand4(R, h)
    x = renewal_loop(R, h, GI)
    L = length(GI)
    # The tutorial's first delay reads no history.
    onsets = delay_loop(selectdim(x, ndims(x), (L + 1):size(x, ndims(x))), ONSET, 0)
    admissions = delay_loop(onsets, ADMIT, 0, 0.1)
    return delay_loop(admissions, DEATH, 0, 0.25)
end

# == A prototype composite: one operator to the rules ==

# A recurrence followed by convolutions, each reading the output of the
# stage before it; `seeded` passes the recurrence's history to the first
# convolution, and `gains` holds one scalar gain per convolution (`true`
# for none). It takes the recurrence's positional arguments, so the
# package's one rule per operator sees the whole chain as one operator:
# its forward pass runs each stage's own forward pass and its reverse
# pass each stage's own reverse pass, with the same loops and caches as
# the separate calls. The difference from the separate calls is therefore
# the rule boundaries alone.
struct Chain{R, C <: Tuple, G <: Tuple} <: CR.AbstractOperator
    r::R
    convs::C
    gains::G
    seeded::Bool
end
Chain(r, convs...; gains = map(_ -> true, convs), seeded = false) =
    Chain(r, convs, gains, seeded)
# The call a user would write: the recurrence's gain and history.
(ch::Chain)(R; history) =
    CR.adjoint_call(ch, R, nothing, history, nothing, 1, nothing)

_stages(::Tuple{}, ::Tuple{}, x, h) = x, (), ()
function _stages(cs::Tuple, gs::Tuple, x, h)
    y, c = CR._run_forward(first(cs), x, first(gs), nothing, h, 1, nothing)
    out, caches, xs = _stages(Base.tail(cs), Base.tail(gs), y, nothing)
    return out, (c, caches...), (x, xs...)
end
function CR.forward(ch::Chain, ::CR.Run, gain, add, h, s0, τ0, stop)
    y, cr = CR._run_forward(ch.r, gain, add, h, s0, τ0, stop)
    out, caches, xs = _stages(ch.convs, ch.gains, y, ch.seeded ? h : nothing)
    return out, (; cr, caches, xs)
end

_part(::Nothing, i) = nothing
_part(p, i) = p[i]
_rest(::Nothing) = nothing
_rest(p) = Base.tail(p)
# The cotangent of the input of the first of `cs`, from the cotangent `ȳ`
# of the output of the last.
_stages_back!(p, ḡs, ::Tuple{}, caches, xs, ȳ, h̄) = ȳ
function _stages_back!(p, ḡs, cs::Tuple, caches, xs, ȳ, h̄)
    ȳ1 = _stages_back!(
        _rest(p), _rest(ḡs), Base.tail(cs), Base.tail(caches), Base.tail(xs),
        ȳ, nothing
    )
    x̄ = zero(first(xs))
    grads = (;
        piece = _part(p, 1), y = ȳ1,
        args = (x̄, _part(ḡs, 1), nothing, h̄, nothing, nothing),
    )
    CR._run_pullback!(grads, first(cs), first(caches))
    return x̄
end
function CR.pullback!(grads, ch::Chain, ::CR.Run, cache)
    ḡain, ādd, h̄, s̄0 = grads.args
    p = grads.piece
    x̄ = _stages_back!(
        CR.cotangent(p, :convs), CR.cotangent(p, :gains), ch.convs,
        cache.caches, cache.xs, grads.y, ch.seeded ? h̄ : nothing
    )
    inner = (;
        piece = CR.cotangent(p, :r), y = x̄,
        args = (ḡain, ādd, h̄, s̄0, nothing, nothing),
    )
    CR._run_pullback!(inner, ch.r, cache.cr)
    return nothing
end

const CHAIN2 = Chain(RENEWAL, REPORT; seeded = true)
const CHAIN4 = Chain(RENEWAL, ONSETS, ADMISSIONS, DEATHS; gains = (true, 0.1, 0.25))
chain2(R, h) = CHAIN2(R; history = h)
chain4(R, h) = CHAIN4(R; history = h)

# Every form of a chain agrees before any is timed.
function check_forms(R, h)
    a = separate2(R, h)
    same(a, fused2(R, h)) || error("fused2 differs")
    same(a, hand2(R, h)) || error("hand2 differs")
    same(a, chain2(R, h)) || error("chain2 differs")
    same(a, joined2(R, h)) || error("joined2 differs")
    b = separate4(R, h)
    same(b, fused4(R, h)) || error("fused4 differs")
    same(b, hand4(R, h)) || error("hand4 differs")
    same(b, chain4(R, h)) || error("chain4 differs")
    return nothing
end
