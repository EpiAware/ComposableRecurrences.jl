#!/usr/bin/env julia
# EXPERIMENT (see README.md): one filter step of a renewal with a pool and
# a reporting delay, with particles as strata: a resumed one-step call, the
# delay, and a resampling gather.
#
#   julia --project=benchmark --threads=1 benchmark/composite/stepwise.jl
#
# Three forms of the same step:
# - `two states`: the recurrence's `State` and, by hand, the window of past
#   infections the delay reads; both are selected.
# - `one state`: the recurrence keeps a window deep enough for the delay
#   (its kernel padded with zero weights), so the delay reads the state's
#   history and one selection covers both. This is what a composite's state
#   would hold, written with today's calls.
# - `hand`: one loop over preallocated buffers, the floor for any form.
include(joinpath(@__DIR__, "common.jl"))
header()
using ComposableRecurrences: Depletion, Resume, State

const NPOP = 1.0e5
const LW = length(DELAY)
const PADDED = vcat(GI, zeros(LW - 1 - length(GI)))

# `select` is on PR #928, not on `main`: the same gather by hand.
function select_state(s::State, idx)
    return State(s.history[idx, :], map(x -> x[idx], s.states), s.t)
end

function initial(r, P, depth)
    h = [10.0 + 0.01 * k + 0.1 * i for k in 1:P, i in 1:depth]
    return r(; history = h, stop = 0, record = Resume()).state, h
end

function step_two(r, d, state, tail, g, idx)
    I, state = r(PerStratum(g); state, stop = state.t, record = Resume())
    reports = d(I; history = tail)
    tail = hcat(view(tail, :, 2:size(tail, 2)), I)
    return reports, select_state(state, idx), tail[idx, :]
end
function step_one(r, d, state, g, idx)
    I, next = r(PerStratum(g); state, stop = state.t, record = Resume())
    reports = d(I; history = state.history)
    return reports, select_state(next, idx)
end

# The window `W` is particles × depth, oldest first; `W2` and `pool2` take
# the resampled state.
function step_hand!(reports, W2, pool2, W, pool, g, idx)
    P, D = size(W)
    L = length(GI)
    @inbounds for k in 1:P
        p = 0.0
        for l in 1:L
            p += GI[l] * W[k, D - l + 1]
        end
        keep = exp(-g[k] * p / NPOP)
        I = pool[k] * (1 - keep)
        c = DELAY[1] * I
        for l in 1:(LW - 1)
            c += DELAY[l + 1] * W[k, D - l + 1]
        end
        reports[k] = c
        pool[k] *= keep
        W[k, 1] = I
    end
    @inbounds for k in 1:P
        a = idx[k]
        pool2[k] = pool[a]
        for j in 1:(D - 1)
            W2[k, j] = W[a, j + 1]
        end
        W2[k, D] = W[a, 1]
    end
    return reports, W2, pool2
end

function steps(P)
    r = Recurrence(GI; modifiers = (Depletion(NPOP),))
    rp = Recurrence(PADDED; modifiers = (Depletion(NPOP),))
    d = Convolution(DELAY)
    idx = reverse(1:P) |> collect
    g = [1.2 + 0.1 * sin(k) for k in 1:P]
    s2, h = initial(r, P, LW - 1)
    s1, _ = initial(rp, P, LW - 1)
    tail = copy(h)
    W, pool = copy(h), copy(only(s1.states))
    W2, pool2, rep = similar(W), similar(pool), zeros(P)
    # The three forms agree over five steps with a reversal each step.
    a, b = (s2, tail), s1
    for _ in 1:5
        ra, a... = step_two(r, d, a..., g, idx)
        rb, b = step_one(rp, d, b, g, idx)
        rc, W2n, pool2n = step_hand!(rep, W2, pool2, W, pool, g, idx)
        same(ra, rb) && same(vec(ra), rc) || error("the steps differ")
        same(b.history, W2n) || error("the windows differ")
        W, W2, pool, pool2 = W2n, W, pool2n, pool
    end
    println("\n## One filter step, ", P, " particles\n")
    W0, pool0 = copy(W), copy(pool)
    row(
        "step", "two states" => () -> step_two(r, d, s2, tail, g, idx),
        "one state" => () -> step_one(rp, d, s1, g, idx),
        "hand" => () -> begin
            copyto!(W, W0)
            copyto!(pool, pool0)
            step_hand!(rep, W2, pool2, W, pool, g, idx)
        end,
        "hand's reset alone" => () -> (copyto!(W, W0); copyto!(pool, pool0))
    )
    I, next = r(PerStratum(g); state = s2, stop = s2.t, record = Resume())
    row(
        "parts of the step", "resumed one-step call" =>
            () -> r(PerStratum(g); state = s2, stop = s2.t, record = Resume()),
        "the same, padded kernel" =>
            () -> rp(PerStratum(g); state = s1, stop = s1.t, record = Resume()),
        "delay call" => () -> d(I; history = tail),
        "window update" => () -> hcat(view(tail, :, 2:size(tail, 2)), I),
        "select the state" => () -> select_state(next, idx),
        "select the window" => () -> tail[idx, :]
    )
    # Where the resumed call spends its time: the state's history is
    # strata × lags, the run's buffer is times × strata, and a call copies
    # one into the other and back.
    D = size(s2.history, 2)
    row(
        "parts of the resumed call", "call" =>
            () -> r(PerStratum(g); state = s2, stop = s2.t, record = Resume()),
        "state into the buffer" =>
            () -> CR._history_buffer(s2.history, Float64, D, 1, P),
        "state out of the buffer" =>
            () -> CR._state_history(I, s2.history, Float64, D, 1),
        "checks" => () -> CR._checked_call(
            r, PerStratum(g), nothing, s2.history, s2.states, s2.t, s2.t
        ),
        "ten steps in one call" =>
            () -> r(PerStratum(g); state = s2, stop = s2.t + 9, record = Resume())
    )
    return nothing
end

foreach(steps, (1, 100, 10_000))
