# EXPERIMENT: a composite of operators

This folder is an experiment, not part of the package.
Nothing in it is public API, and nothing in `src`, `ext`, `test` or the
benchmark suite loads it.
It holds the measurements for the issue "Investigation: a composite of
operators".
Do not merge it as it is.

## The question

Should the package have one object that pins several operators together (a
renewal, then a delay, then another delay), and would that be faster than
separate calls or only shorter to write?

## What is here

| file | what it does |
|:--|:--|
| `common.jl` | timing harness, the chains, their fused and hand forms, and `Chain`, a prototype composite that is one operator to the AD rules |
| `fixed_cost.jl` | forward runs of chains of two and four operators, and the parts of one call |
| `ad.jl` | gradients: one rule per operator, one rule for the chain, hand loops, and the reverse passes called with no backend |
| `stepwise.jl` | one particle filter step: two states by hand, one state, and a hand loop |
| `device.jl` | kernel launches on a JLArray, separate and fused |
| `run_all.sh` | every script, one Julia process at a time |
| `results/` | the output of the runs reported in the issue |

## The forms compared

- `separate`: the public calls, as the tutorials and the Wren models write
  them.
- `fused`: the same loops of the package called from one function, with one
  set of checks and each delay reading the buffer of the stage before it.
  It uses internal functions and returns the last stage only.
- `joined`: public calls with `include_history = true`, so the delay reads
  the seed and the run as one series.
- `hand`: hand-written loops, as a user without the package would write.
- `one rule`: `Chain`, whose forward and reverse passes run each stage's
  own passes, so a backend crosses one rule boundary for the chain.

## How times are taken

A round times the base form, each other form and the base form again.
Rounds alternate in one process on one thread.
A time is the fastest call over the rounds.
The band of a row is the largest ratio of the base form's two times in a
round, so a ratio inside the band is not a difference.
Gradients are prepared once and called directly.

```sh
julia --project=benchmark -e 'using Pkg; Pkg.instantiate()'
benchmark/composite/run_all.sh
```
