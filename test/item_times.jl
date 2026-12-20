# PACKAGE-OWNED: the recorded item times that `runtests.jl` balances its
# workers by, and the standards tests hold to the time budget.

const TIMES_FILE = joinpath(@__DIR__, "item_times.tsv")

# The suite's time budget: the recorded item times, split across `workers`
# processes the way `runtests.jl` splits them, finish within `minutes`.
# With every item recorded (under coverage, on four cores) the busiest
# worker takes 20.2 minutes, so the budget is where the suite is: a ceiling
# to lower as the suite shrinks, not a figure it has met. The `Lags` items
# add about 100 s, which takes the busiest worker to about 21.4 minutes.
const TEST_BUDGET = (; minutes = 22, workers = 4)

# Item names are unique across the suite, so a name keys the recorded times.
# A line is `seconds`, the item's assertion count (empty where none was
# recorded) and the name, separated by tabs.
function read_times(path = TIMES_FILE)
    times = Dict{String, Float64}()
    for (name, fields) in read_records(path)
        times[name] = parse(Float64, first(fields))
    end
    return times
end

# The recorded assertion count of each item that has one.
function read_counts(path = TIMES_FILE)
    counts = Dict{String, Int}()
    for (name, fields) in read_records(path)
        length(fields) > 1 && !isempty(fields[2]) &&
            (counts[name] = parse(Int, fields[2]))
    end
    return counts
end

# Each record's name and the fields before it.
function read_records(path)
    records = Pair{String, Vector{String}}[]
    isfile(path) || return records
    for line in eachline(path)
        (isempty(line) || startswith(line, '#')) && continue
        fields = String.(split(line, '\t'))
        push!(records, last(fields) => fields[1:(end - 1)])
    end
    return records
end

# The names of the items the default run selects, read from the test files:
# every `@testitem` under `test/` but the AD and pending use-case ones. An
# item's tags are read up to its `begin`, which may be on a later line.
function default_items(dir = @__DIR__)
    names = String[]
    header = r"^@testitem \"([^\"]+)\"(.*?)\bbegin$"ms
    for (root, _, files) in walkdir(dir), file in files
        endswith(file, ".jl") || continue
        for m in eachmatch(header, read(joinpath(root, file), String))
            occursin(r":(ad|usecase_pending)\b", m.captures[2]) && continue
            push!(names, m.captures[1])
        end
    end
    return names
end

# Longest recorded item first onto the least loaded worker. An item with no
# recorded time weighs as much as the median recorded item.
function assign(names, times, n)
    known = [times[k] for k in names if haskey(times, k)]
    fallback = isempty(known) ? 1.0 : sort(known)[cld(length(known), 2)]
    weight(k) = get(times, k, fallback)
    load = zeros(n)
    shard = Dict{String, Int}()
    for k in sort(names; by = k -> (-weight(k), k))
        i = argmin(load)
        shard[k] = i
        load[i] += weight(k)
    end
    return shard, load
end
