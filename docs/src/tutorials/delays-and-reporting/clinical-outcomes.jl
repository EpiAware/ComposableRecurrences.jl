# # [Symptom onsets, hospital admissions and deaths as a chain of delays](@id tutorial-clinical-outcomes)
#
# ## Introduction
#
# This tutorial is for a user who wants to model onsets, admissions or deaths from infections.
# A *clinical outcome* follows an earlier event after a delay and with a probability.
# The tutorial computes symptom onsets from infections, hospital admissions from onsets and deaths from admissions, each as a delay with a probability.
# It then replaces the two delays from onset to death by one delay.
#
# It assumes you have read [A renewal process with susceptible depletion and a reporting delay](@ref tutorial-renewal-delay).

# ## Packages used

using ComposableRecurrences
using CairoMakie, AlgebraOfGraphics, DataFramesMeta

CairoMakie.activate!(type = "png", px_per_unit = 2)

## The named series, each a vector over days, as one long table.
function long(series::Pair...)
    table = DataFrame("day" => eachindex(last(first(series))), series...)
    return stack(table, Not(:day); variable_name = :series)
end
nothing #hide

# ## Infections
#
# The infections are those of the renewal process of [A renewal process with susceptible depletion and a reporting delay](@ref tutorial-renewal-delay),
#
# ```math
# I_t = R_t \sum_{l=1}^{L} g_l \, I_{t-l},
# ```
#
# where ``I_t`` is the number of infections on day ``t``, ``R_t`` the reproduction number and ``g_l`` the weight of the generation interval on lag ``l``.
# ``R_t`` is 1.4 to day 30, 0.9 to day 50 and 1.2 after, the history is 5 infections on the day before day 1, and the run covers 80 days.

gi = [0.1, 0.3, 0.3, 0.2, 0.1]
T = 80
R = [t <= 30 ? 1.4 : t <= 50 ? 0.9 : 1.2 for t in 1:T]
infections = Recurrence(gi)(R; history = [5.0])
nothing #hide

# ## A chain of delays
#
# Onsets ``O_t`` follow infections, admissions ``A_t`` follow onsets with probability ``h``, and deaths ``D_t`` follow admissions with probability ``f``.
#
# ```math
# O_t = \sum_{l=0}^{3} w^O_l \, I_{t-l}, \qquad
# A_t = h \sum_{l=0}^{3} w^A_l \, O_{t-l}, \qquad
# D_t = f \sum_{l=0}^{4} w^D_l \, A_{t-l},
# ```
#
# where ``w^O_l``, ``w^A_l`` and ``w^D_l`` are the weights of the three delays on lag ``l``.
# Each transition is a [`Convolution`](@ref) with the delay as its kernel and the probability as its gain.
# Here ``h = 0.1`` and ``f = 0.25``.

## The outcome that follows each `event` after `delay` with `probability`.
function outcome(event, delay; probability = 1.0)
    return Convolution(delay)(event; gain = probability)
end

wO = [0.0, 0.2, 0.5, 0.3]
wA = [0.3, 0.4, 0.2, 0.1]
wD = [0.1, 0.2, 0.4, 0.2, 0.1]
h, f = 0.1, 0.25
onsets = outcome(infections, wO)
admissions = outcome(onsets, wA; probability = h)
deaths = outcome(admissions, wD; probability = f)

named = [
    "Infections" => infections, "Onsets" => onsets,
    "Admissions" => admissions, "Deaths" => deaths,
]
outcomes = long(named...)
draw(
    data(outcomes) *
        mapping(:day, :value, row = :series => sorter(first.(named))) *
        visual(Lines, linewidth = 2);
    axis = (xlabel = "Day", ylabel = "Count"), facet = (; linkyaxes = :none)
)

# Over the 80 days admissions are 8.5% of infections and deaths 1.9%.
# Both are below ``h = 0.1`` and ``h f = 0.025``, as the outcomes of the last infections fall after day 80.

# ## One delay from onset to death
#
# Two delays in sequence are one delay whose weights are the convolution of theirs.
#
# ```math
# D_t = h f \sum_{l=0}^{7} \big(w^A \circledast w^D\big)_l \, O_{t-l}, \qquad
# \big(w^A \circledast w^D\big)_l = \sum_{j=0}^{l} w^A_j \, w^D_{l-j}.
# ```
#
# A tuple of delays passed as the kernel is this [chain of delays](@ref time-units-chained).
# The keyword `lags` gives its length, here the 8 lags of ``w^A \circledast w^D``.

onset_to_death = Convolution((wA, wD); lags = 8)
deaths_direct = onset_to_death(onsets; gain = h * f)

weights = [
    "Onset to admission" => wA, "Admission to death" => wD,
    "Onset to death" => onset_to_death.kernel,
]
delays = reduce(
    vcat, [
        DataFrame(lag = eachindex(w) .- 1, weight = w, delay = name)
            for (name, w) in weights
    ]
)
draw(
    data(delays) *
        mapping(:lag, :weight, col = :delay => sorter(first.(weights))) *
        visual(BarPlot);
    axis = (xlabel = "Delay (days)", ylabel = "Probability")
)

# The mean delay from onset to death is 3.1 days, the sum of 1.1 days to admission and 2.0 days from admission to death.
# The one delay gives the same deaths as the two in sequence.

# ## Performance
#
# The timed model is onsets, admissions and deaths as a chain of three delays of 20 lags over 200 days.
# The figure gives its minimum time and that of a preallocated hand-written loop of the same model.

include(pkgdir(ComposableRecurrences, "docs/helpers/performance.jl")) #hide
performance_plot("clinical outcomes")

# ## Learning more
#
# - [Time-varying delays and kernels](@ref tutorial-time-varying-kernels) changes a delay over time.
# - [Occupancy and capacity](@ref tutorial-occupancy) computes bed occupancy from the admissions.
