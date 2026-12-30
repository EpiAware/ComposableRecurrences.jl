# The value of a delay whose parameters carry derivatives, for `delay_lags` and
# the check of a delay's lower bound.
module ComposableRecurrencesEpiAwareADToolsExt

using ComposableRecurrences: ComposableRecurrences
using EpiAwareADTools: nondifferentiable, primal_distribution, safe_partype

# A delay with plain parameters is read as it is, so a type that cannot be
# rebuilt from its parameters needs no method.
function ComposableRecurrences._at_values(f::F, d) where {F <: Function}
    safe_partype(d) <: Union{AbstractFloat, Integer} && return f(d)
    return f(primal_distribution(d))
end

function ComposableRecurrences._off_tape(f::F, d) where {F <: Function}
    ComposableRecurrences._on_tape(safe_partype(d)) || return f(d)
    return ComposableRecurrences._at_values(f, d)
end

# Only a tape is replayed, so other numbers skip the check.
function ComposableRecurrences._on_replay(check::F, d) where {F <: Function}
    ComposableRecurrences._tracked_leaf(safe_partype(d)) || return nothing
    nondifferentiable(() -> ComposableRecurrences._at_values(check, d))()
    return nothing
end

end # module ComposableRecurrencesEpiAwareADToolsExt
