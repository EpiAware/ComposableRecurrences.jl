# The AD registry's scenarios and what it lists for Reactant, shared by
# `runtests.jl`, and a check that a results file agrees with those lists.
#
#   julia --project=test/reactant test/reactant/registry.jl results.tsv
#
# The check exits with status 1 when a registry row's status disagrees with
# the lists, a scenario has no row or a row has no scenario, so a list edited
# without a fresh full run fails a pull request's smoke job too.
using ADFixtures: ADFixtures

const SCENARIO_NAMES = [
    s.name for s in ADFixtures.scenarios(; category = :rules)
]

# Broken on every backend, or under Reactant, forward and reverse.
const REGISTRY_BROKEN = union(
    Set(keys(ADFixtures.broken_scenario_names())),
    Set(keys(get(ADFixtures.backend_broken_scenarios(), "Reactant", Dict())))
)
# Broken under Reactant in the traced call only.
const REGISTRY_BROKEN_FORWARD = Set(
    keys(get(ADFixtures.backend_broken_scenarios(), "Reactant forward", Dict()))
)
# Broken under Reactant in the gradient only.
const REGISTRY_BROKEN_REVERSE = Set(
    keys(get(ADFixtures.backend_broken_scenarios(), "Reactant reverse", Dict()))
)
const REGISTRY_SKIP = get(
    ADFixtures.backend_skip_scenarios(), "Reactant", Set{String}()
)

"Whether `mode` of registry scenario `name` is expected to work under Reactant."
function registry_works(name, mode)
    name in REGISTRY_BROKEN && return false
    mode == "forward" && return !(name in REGISTRY_BROKEN_FORWARD)
    return !(name in REGISTRY_BROKEN_REVERSE)
end

# The registry rows of a results file whose status disagrees with the
# lists, the CPU cells with no row and the rows with no scenario, as messages.
function registry_mismatches(path)
    lines = readlines(path)
    keys = split(lines[2], '\t')
    col(k) = findfirst(==(k), keys)
    status = Dict{Tuple{String, String}, String}()
    for l in lines[3:end]
        v = split(l, '\t')
        (v[col("suite")], v[col("backend")]) == ("registry", "cpu") || continue
        status[(String(v[col("name")]), String(v[col("mode")]))] = String(
            v[col("status")]
        )
    end
    out = String[]
    for name in SCENARIO_NAMES, mode in ("forward", "reverse")
        s = get(status, (name, mode), nothing)
        if s === nothing
            push!(out, "no row: $name $mode")
        elseif s != "skipped" && (s == "works") != registry_works(name, mode)
            want = registry_works(name, mode) ? "works" : "broken"
            push!(out, "$name $mode is $s, the registry expects $want")
        end
    end
    for (name, mode) in sort!(collect(Base.keys(status)))
        name in SCENARIO_NAMES || push!(out, "no scenario: $name $mode")
    end
    return out
end

if abspath(PROGRAM_FILE) == @__FILE__
    bad = registry_mismatches(ARGS[1])
    foreach(println, bad)
    isempty(bad) && println(
        "The registry rows agree with the registry's Reactant lists."
    )
    exit(isempty(bad) ? 0 : 1)
end
