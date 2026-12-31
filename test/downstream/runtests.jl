#!/usr/bin/env julia
# The downstream check: a package that depends on this one runs its own
# tests against this checkout, from a fresh clone of its live repository, so
# the check follows the downstream as it is today and not a copy of it.
# Not part of `Pkg.test`. It needs only Julia, git and network access.
#
#   julia test/downstream/runtests.jl
#   julia test/downstream/runtests.jl --repo https://github.com/org/Pkg.jl \
#       --ref main --test-args quick
#
# `--repo` is the downstream's git URL, `--ref` a branch, tag or commit of
# it (its default branch when left out) and `--test-args` the arguments its
# tests take, separated by commas. The defaults run BVDOutbreakSize in its
# quick mode.
#
# The downstream may pin this package to a revision under `[sources]`.
# Each such entry in the clone is pointed at this checkout instead, so the
# tests run this code whatever the pin says.
using Pkg

const HERE = normpath(joinpath(@__DIR__, "..", ".."))
const NAME = "ComposableRecurrences"
const DEFAULTS = Dict(
    "--repo" => "https://github.com/epiforecasts/BVDOutbreakSize",
    "--ref" => "", "--test-args" => "quick"
)

# The options, each `--name value`, over the defaults.
function options(args)
    opts = copy(DEFAULTS)
    iseven(length(args)) || error(
        "each option takes a value: $(join(args, ' '))"
    )
    for (name, value) in Iterators.partition(args, 2)
        haskey(opts, name) || error("unknown option $name")
        opts[name] = value
    end
    return opts
end

# A fresh clone of `repo` at `ref`, with only the history that needs.
function clone(repo, ref)
    dir = mktempdir()
    if isempty(ref)
        run(`git clone --quiet --depth 1 $repo $dir`)
    else
        run(`git clone --quiet $repo $dir`)
        run(`git -C $dir checkout --quiet $ref`)
    end
    return dir
end

# Every project file under `dir`.
function project_files(dir)
    found = String[]
    for (root, dirs, files) in walkdir(dir)
        filter!(d -> d != ".git", dirs)
        for f in ("Project.toml", "JuliaProject.toml")
            f in files && push!(found, joinpath(root, f))
        end
    end
    return found
end

# Points the `[sources]` entry for this package in `file` at this checkout,
# and returns whether the file had one. The entry is one line, as Pkg
# writes it, and the rest of the file is kept as it is.
function repoint!(file)
    lines = readlines(file)
    section = ""
    changed = false
    for (i, line) in enumerate(lines)
        header = match(r"^\s*\[([^\]]+)\]\s*$", line)
        header === nothing || (section = header[1])
        if section == "sources" && startswith(strip(line), NAME * " ")
            lines[i] = "$NAME = {path = $(repr(HERE))}"
            changed = true
        end
    end
    changed && write(file, join(lines, '\n') * '\n')
    return changed
end

function main(args)
    opts = options(args)
    dir = clone(opts["--repo"], opts["--ref"])
    sha = readchomp(`git -C $dir rev-parse HEAD`)
    @info "Downstream check" repo = opts["--repo"] commit = sha checkout = HERE
    pinned = filter(repoint!, project_files(dir))
    Pkg.activate(dir)
    if isempty(pinned)
        # With no `[sources]` entry the downstream takes the registered
        # release, so this checkout is developed over it.
        Pkg.develop(; path = HERE)
    else
        @info "Pointed [sources] at this checkout" files = relpath.(pinned, dir)
    end
    Pkg.instantiate()
    test_args = filter(!isempty, String.(split(opts["--test-args"], ',')))
    Pkg.test(; test_args)
    return nothing
end

abspath(PROGRAM_FILE) == @__FILE__() && main(ARGS)
