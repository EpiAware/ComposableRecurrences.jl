# Shared by the developer pages: the path of a file of this folder, and the
# text of a file as a code block.
using Markdown: Markdown
using ComposableRecurrences
const CR = ComposableRecurrences
function snippet(name)
    return joinpath(pkgdir(CR), "docs", "src", "developer", "snippets", name)
end
show_code(path) = Markdown.parse("```julia\n" * read(path, String) * "```")
show_snippet(name) = show_code(snippet(name))
