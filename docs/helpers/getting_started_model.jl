# The three-town model of Getting started, for other docs pages.
# `docs/src/tutorials/getting-started/three-towns.md` is the source: this
# file evaluates its top-level assignments to the names below from its
# `@example` code blocks, so the definitions live in one place.
# A page includes this file in its `@setup` block.
let page = joinpath(
        dirname(@__DIR__), "src", "tutorials", "getting-started",
        "three-towns.md"
    ),
        names = (
        :gi, :T, :towns, :pop, :dist, :gravity, :K, :seed, :R,
    )
    src = read(page, String)
    for m in eachmatch(r"(?ms)^```@example[^\n]*\n(.*?)^```$", src)
        parsed = Meta.parseall(m.captures[1])
        for ex in parsed.args
            if ex isa Expr && ex.head == :(=) && ex.args[1] in names
                eval(ex)
            end
        end
    end
    # A renamed or missing definition is not found above, so fail here.
    missing_names = filter(n -> !isdefined(@__MODULE__, n), names)
    isempty(missing_names) ||
        error("$(join(missing_names, ", ")) not defined in $page")
end
