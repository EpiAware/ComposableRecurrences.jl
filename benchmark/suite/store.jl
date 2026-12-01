# Where the suite's runs are kept: a `runs/<machine>/` folder on the
# `benchmark-results` branch, or in a directory. Shared by `run.jl` and
# `history.jl`.

const RESULTS_BRANCH = "benchmark-results"

@doc raw"""
    read_meta(file)

The `# name=value` lines at the head of a run file, as a dictionary.
"""
function read_meta(file)
    meta = Dict{String, String}()
    for line in eachline(file)
        startswith(line, "# ") || break
        k, v = split(line[3:end], '='; limit = 2)
        meta[k] = v
    end
    return meta
end

@doc raw"""
    run_files(store)

The run files under `store/runs`, oldest commit first.
"""
function run_files(store)
    runs = joinpath(store, "runs")
    isdir(runs) || return String[]
    files = [
        joinpath(root, f) for (root, _, fs) in walkdir(runs) for f in fs
            if endswith(f, ".tsv")
    ]
    order(f) = (m = read_meta(f); (m["commit_date"], m["timestamp"]))
    return sort!(files; by = order)
end

@doc raw"""
    save_run(store, file, machine)

Copy the run `file` into `store/runs/<machine>/` and rewrite the store's
history page.
"""
function save_run(store, file, machine)
    dir = mkpath(joinpath(store, "runs", machine))
    cp(file, joinpath(dir, basename(file)); force = true)
    write_history(store)
    return joinpath(dir, basename(file))
end

@doc raw"""
    update_results_branch(f, message)

Check the results branch out in a temporary worktree, call `f(store)` on
its root, commit with `message` and push, leaving this checkout untouched.
The branch is started, with no history, when the remote has none.
"""
function update_results_branch(f, message)
    dir = mktempdir()
    fetched = success(`git -C $REPO fetch origin $RESULTS_BRANCH`)
    if fetched
        run(`git -C $REPO worktree add --detach $dir origin/$RESULTS_BRANCH`)
    else
        run(`git -C $REPO worktree add --detach $dir`)
        run(`git -C $dir checkout --orphan $RESULTS_BRANCH`)
        run(`git -C $dir rm -rfq .`)
    end
    try
        f(dir)
        run(`git -C $dir add --all runs history.html`)
        commit = `git -C $dir commit -m $message`
        run(addenv(commit, "PRE_COMMIT_ALLOW_NO_CONFIG" => "1"))
        run(`git -C $dir push origin HEAD:$RESULTS_BRANCH`)
    finally
        run(`git -C $REPO worktree remove --force $dir`)
    end
    return nothing
end
