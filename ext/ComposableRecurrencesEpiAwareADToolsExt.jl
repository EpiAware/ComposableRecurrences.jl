# The value of a delay whose parameters carry derivatives, for `delay_lags`.
module ComposableRecurrencesEpiAwareADToolsExt

using ComposableRecurrences: ComposableRecurrences
using Distributions: UnivariateDistribution
using EpiAwareADTools: nondifferentiable, primal_distribution, safe_partype

# A delay with plain parameters is read as it is, so a type that cannot be
# rebuilt from its parameters needs no method.
function ComposableRecurrences._plain_delay(d::UnivariateDistribution)
    safe_partype(d) <: Union{AbstractFloat, Integer} && return d
    return primal_distribution(d)
end

# Only a tape is replayed, so other numbers skip the check.
function ComposableRecurrences._on_replay(
        check::F, d::UnivariateDistribution
    ) where {F}
    ComposableRecurrences._tracked_leaf(safe_partype(d)) || return nothing
    nondifferentiable(() -> check(ComposableRecurrences._plain_delay(d)))()
    return nothing
end

end # module ComposableRecurrencesEpiAwareADToolsExt
