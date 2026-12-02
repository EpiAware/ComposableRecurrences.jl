# A call that does not resume, with and without `record = Resume()`, and a
# one-step resumed call, `select` and (where it exists) `advance!`.
using ComposableRecurrences, BenchmarkTools, Random, Printf
const CR = ComposableRecurrences
const L = 14
const g = let w = rand(Xoshiro(1), L); w ./ sum(w) end
best(f) = minimum((@benchmark $f() samples = 2000 evals = 1 seconds = 0.4).times) / 1e3
function chain(step, r, st, gain, n)
    for _ in 1:n
        st = step(r, st, gain).state
    end
    return st
end
resumed(r, st, gain) = r(gain; state = st, stop = st.t, record = CR.Resume())
tag = ARGS[1]
for S in (1, 100, 1000, 10_000)
    rng = Xoshiro(2)
    popn = fill(1e5, S)
    r = Recurrence(g; modifiers = (CR.Depletion(PerStratum(popn)),))
    h = 5 .+ rand(rng, S, L)
    gain = PerStratum(1.2 .+ 0.1 .* rand(rng, S))
    T = 200
    plain = best(() -> r(gain; history = h, stop = T))
    recorded = best(() -> r(gain; history = h, stop = T, record = CR.Resume()))
    st = r(gain; history = h, stop = 0, record = CR.Resume()).state
    n = 20
    one = best(() -> chain(resumed, r, st, gain, n)) / n
    sel = best(() -> CR.select(st, collect(1:S)))
    adv = isdefined(CR, :advance!) ? best(() -> chain((r, s, g) -> CR.advance!(r, s, g),
        r, r(gain; history = h, stop = 0, record = CR.Resume()).state, gain, n)) / n : NaN
    fresh0 = isdefined(CR, :advance!) ? best(() -> r(gain; history = h, stop = 0, record = CR.Resume())) / n : NaN
    @printf("%s\t%d\t%.3f\t%.3f\t%.3f\t%.3f\t%.3f\n", tag, S, plain, recorded, one, sel, adv - fresh0)
end
# one series with a vector history
let
    r = Recurrence(g; modifiers = (CR.Depletion(1e5),))
    h = 5 .+ rand(Xoshiro(2), L)
    plain = best(() -> r(1.3; history = h, stop = 200))
    recorded = best(() -> r(1.3; history = h, stop = 200, record = CR.Resume()))
    st = r(1.3; history = h, stop = 0, record = CR.Resume()).state
    one = best(() -> resumed(r, st, 1.3))
    @printf("%s\tseries\t%.3f\t%.3f\t%.3f\tNaN\tNaN\n", tag, plain, recorded, one)
end
