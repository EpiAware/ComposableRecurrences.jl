#!/usr/bin/env julia
# Compare a candidate revision with a base revision, interleaved on one
# machine, and give a verdict per benchmark only outside the noise the run
# itself measures.
#
#   julia benchmark/ab.jl [options]
#   task -t benchmark/Taskfile.yml ab -- [options]
#
# Options:
#   --base=REV                  base revision (default origin/main)
#   --cand=REV                  candidate revision (default HEAD)
#   --rounds=N                  rounds (default 3)
#   --tier=NAME                 size tier of `matrix.jl` (default ci)
#   --targets=a,b               targets of `matrix.jl` (default primal and
#                               the five gradient backends)
#   --cases=a,b                 cases (default every case in the tier)
#   --seconds=SECONDS           BenchmarkTools budget per cell (default 1)
#   --timeout=SECONDS           per process (default 3600)
#   --heap=SIZE                 heap size hint per process (default 6G)
#   --out=DIR                   result directory (default ab-results)
#   --report                    only rewrite the report of DIR
#
# A round runs the base, the candidate and the base again for each target,
# each a fresh process of `matrix.jl`, one at a time, in an order that
# rotates by round so drift in the machine falls on every slot.
# The two base runs time the same code: their ratio is the A/A noise, and
# `verdict.jl` calls a cell faster or slower only outside it.
#
# Each revision is checked out as a git worktree under DIR, with this
# checkout's `benchmark`, `test/ADFixtures` and `test/usecases/references`
# folders copied over it and one resolved manifest, so both run the same
# benchmark code and hand-written references on the same
# dependency versions and differ in the package alone.
# The worktrees are of commits: uncommitted changes to the package are not
# timed, and this checkout can be edited while a run is going.
# Results go to `DIR/round-<r>/<slot>`, the report to `DIR/REPORT.md` and
# the verdict rows to `DIR/ab.tsv`.
# A rerun with the same DIR resumes: it keeps the commits the run started
# with and the slots that finished.

include(joinpath(@__DIR__, "harness.jl"))
include(joinpath(@__DIR__, "verdict.jl"))

# The folders that define the benchmarks, copied onto each revision: the
# harness, the cases and the hand-written references their baselines call.
const SHARED = (
    "benchmark", joinpath("test", "ADFixtures"),
    joinpath("test", "usecases", "references"),
)

const AB_DEFAULTS = Dict(
    "base" => "origin/main", "cand" => "HEAD", "rounds" => "3",
    "tier" => "ci", "targets" => join(HARNESS_TARGETS, ","), "cases" => "",
    "seconds" => "1", "timeout" => "3600", "heap" => "6G",
    "out" => "ab-results", "report" => "false",
)

@doc raw"""
    revision_tree(out, name, rev)

Check `rev` out as the worktree `name` under `out` and copy this checkout's
benchmark code over it.
Returns the worktree's path.
"""
function revision_tree(out, name, rev)
    tree = joinpath(out, name)
    isdir(tree) && run(`git -C $REPO worktree remove --force $tree`)
    run(`git -C $REPO worktree add --detach $tree $rev`)
    for d in SHARED
        rm(joinpath(tree, d); recursive = true, force = true)
        cp(joinpath(REPO, d), joinpath(tree, d))
    end
    return tree
end

# Resolve the candidate's benchmark environment, give the base the same
# manifest and precompile both, so no timed process compiles a package.
# Resolving the base keeps the candidate's versions and rewrites the
# package's own entry: a revision's dependencies and extensions can differ
# from the other's, and a manifest that lists the wrong ones does not load.
function instantiate(trees)
    julia = Base.julia_cmd()
    setup(tree, code) = run(
        `$julia --project=$(joinpath(tree, "benchmark")) --startup-file=no
        -e $code`
    )
    cand, base = trees
    setup(cand, "using Pkg; Pkg.instantiate()")
    cp(
        joinpath(cand, "benchmark", "Manifest.toml"),
        joinpath(base, "benchmark", "Manifest.toml"); force = true
    )
    code = "using Pkg; Pkg.resolve(); Pkg.instantiate(); Pkg.precompile()"
    foreach(t -> setup(t, code), trees)
    return nothing
end

@doc raw"""
    revisions(opts)

The base and the candidate of the run in `opts["out"]`, each its name and
its commit.
They are fixed when the run starts and kept in `revisions.tsv`, so a run
that is resumed, or reported later, keeps its commits whatever the names
point to by then.
"""
function revisions(opts)
    file = joinpath(mkpath(opts["out"]), "revisions.tsv")
    isfile(file) || open(file, "w") do io
        for k in ("base", "cand")
            println(io, join((k, opts[k], git("rev-parse", opts[k])), '\t'))
        end
    end
    rows = map(l -> split(l, '\t'), readlines(file))
    return Dict(
        r[1] => (; name = String(r[2]), sha = String(r[3])) for r in rows
    )
end

# Whether a slot's run of `target` finished: `matrix.jl` ends a result file
# with a `finished` line.
function finished(dir, target, opts)
    name = string(opts["tier"], "-", replace(target, ' ' => '_'), ".tsv")
    file = joinpath(dir, name)
    return isfile(file) && any(startswith("# finished="), eachline(file))
end

function run_rounds(opts, trees)
    out = opts["out"]
    targets = String.(split(opts["targets"], ','))
    slots = collect(zip(SLOTS, (trees.base, trees.cand, trees.base)))
    for r in 1:parse(Int, opts["rounds"]), target in targets
        for (slot, tree) in circshift(slots, r - 1)
            dir = joinpath(out, "round-$r", slot)
            # A rerun into the same directory resumes where it stopped.
            finished(dir, target, opts) && continue
            t0 = time()
            ok = run_target(tree, dir, target, opts)
            println(
                "round ", r, "  ", rpad(target, 17), rpad(slot, 6),
                ok ? "done" : "FAILED", " in ", round(Int, time() - t0), " s"
            )
        end
    end
    return nothing
end

function write_report(opts, names)
    out = opts["out"]
    write(joinpath(out, "REPORT.md"), ab_report(out; names...))
    write(joinpath(out, "ab.tsv"), ab_tsv(out))
    println("wrote ", joinpath(out, "REPORT.md"))
    return nothing
end

function ab_main(args)
    opts = options(args, AB_DEFAULTS)
    out = opts["out"] = abspath(opts["out"])
    revs = revisions(opts)
    named(r) = string(r.name, " at ", first(r.sha, 7))
    names = (; base = named(revs["base"]), cand = named(revs["cand"]))
    if opts["report"] == "false"
        trees = (;
            cand = revision_tree(out, "cand-tree", revs["cand"].sha),
            base = revision_tree(out, "base-tree", revs["base"].sha),
        )
        instantiate(trees)
        run_rounds(opts, trees)
    end
    return write_report(opts, names)
end

abspath(PROGRAM_FILE) == @__FILE__() && ab_main(ARGS)
