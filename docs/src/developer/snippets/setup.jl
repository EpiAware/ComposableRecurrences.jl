# Shared by the developer pages: the path of a file of this folder, and its
# text as a code block.
using Markdown: Markdown
using ComposableRecurrences
const CR = ComposableRecurrences
function snippet(name)
    return joinpath(pkgdir(CR), "docs", "src", "developer", "snippets", name)
end
function show_snippet(name)
    return Markdown.parse("```julia\n" * read(snippet(name), String) * "```")
end
