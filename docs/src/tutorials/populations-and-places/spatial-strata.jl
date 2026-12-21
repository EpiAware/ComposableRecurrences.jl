# # [Renewal models of places that mix: couplings, movement, shared totals and routes](@id tutorial-spatial-strata)
#
# ## Introduction
#
# This tutorial is for a user modelling places that mix, such as towns or regions.
# It builds renewal models of three patches, each a [stratum](@ref overview-stratum) with its own susceptible pool.
# The patches mix in the following ways:
#
# - a fixed coupling, a generation interval per pair of patches and a coupling that changes over time;
# - infections moved between patches after they occur;
# - districts that share the total of their patch, fixed by another model;
# - two transmission routes, each with its own coupling and kernel.
#
# It assumes you have read [Three towns, step by step](@ref tutorial-three-towns), whose gravity coupling it reuses.

# ## Packages used

using ComposableRecurrences
using ComposableRecurrences: Depletion, Redistribute, Allocate, Trace
using CairoMakie, AlgebraOfGraphics, DataFramesMeta
using LinearAlgebra
using SparseArrays

CairoMakie.activate!(type = "png", px_per_unit = 2)

## The rows of `x` as named series in a long table, one row per day, with
## the column `label` set to `value` when one is given.
function long(x, names; label = nothing)
    table = DataFrame(permutedims(x), names)
    table.day = axes(x, 2)
    table = stack(table, Not(:day); variable_name = :patch)
    label === nothing || (table[!, first(label)] .= last(label))
    return table
end

## Lines of `:value` against `:day`, a panel a patch and a colour a value
## of `colour`.
function lines_by_patch(table, colour; ylabel)
    layers = data(table) *
        mapping(:day, :value, color = colour => "", layout = :patch) *
        visual(Lines, linewidth = 2)
    return draw(layers; axis = (; xlabel = "Day", ylabel))
end
nothing #hide

# ## A gravity coupling
#
# The coupling is the gravity coupling of [Three towns, step by step](@ref overview-build), with the towns as patches and 5% of the weight off the diagonal in place of 0.2%:
#
# ```math
# K_{ij} = 0.95 \, \delta_{ij} + 0.05 \, \frac{G_{ij}}{\sum_{m} G_{im}}, \qquad
# G_{ij} = \begin{cases} N_j / d_{ij}^2 & i \ne j, \\ 0 & i = j. \end{cases}
# ```
#
# where ``K_{ij}`` weights patch ``j``'s infections in patch ``i`` and ``G_{ij}`` is the gravity weight, so each row of ``K`` sums to one.
#
# ::: details The other symbols
#
# The term ``\delta_{ij}`` is one when ``i = j`` and zero otherwise.
# The population of patch ``j`` is ``N_j``, and the distance between patches ``i`` and ``j`` is ``d_{ij}``.
#
# :::

patches = ["A", "B", "C"]
P, T = 3, 120
pop = [60_000.0, 25_000.0, 10_000.0]
dist = [0.0 20.0 45.0; 20.0 0.0 30.0; 45.0 30.0 0.0]
gravity = [a == b ? 0.0 : pop[b] / dist[a, b]^2 for a in 1:P, b in 1:P]
K = 0.95 * I(P) + 0.05 * gravity ./ sum(gravity; dims = 2)

@chain DataFrame(K, patches) begin
    @transform(:to = patches)
    stack(Not(:to); variable_name = :from, value_name = :weight)
    data(_) * mapping(:from, :to, :weight => "Weight") * visual(Heatmap)
    draw(_; axis = (xlabel = "From patch", ylabel = "To patch"))
end

# The largest weight off the diagonal is that of A in B, and the weights of C in A and in B are the smallest.

# ## Three ways to mix
#
# The three models differ in the pressure ``q_{t,i}`` on patch ``i``, and share the draw from each patch's pool.
#
# ```math
# \begin{aligned}
# q^{\text{fixed}}_{t,i} &= \sum_{j} K_{ij} \sum_{l} g_l \, I_{t-l,j}, \qquad
# q^{\text{pair}}_{t,i} = \sum_{j} \sum_{l} A_{ij,l} \, I_{t-l,j}, \qquad
# q^{\text{cut}}_{t,i} = \sum_{j} K_{t,ij} \sum_{l} g_l \, I_{t-l,j}, \\
# I_{t,i} &= S_{t-1,i} \big(1 - e^{-\gamma q_{t,i} / N_i}\big), \qquad
# S_{t,i} = S_{t-1,i} - I_{t,i}.
# \end{aligned}
# ```
#
# where ``I_{t,j}`` is the number of infections in patch ``j`` on day ``t``.
# The generation interval's weight on lag ``l`` is ``g_l`` and ``S_{t,i}`` is patch ``i``'s susceptible pool.
# Each pool starts at its patch's population ``N_i``.
# The pairwise kernel ``A_{ij,l}`` is ``K_{ij} g_l`` within a patch and ``K_{ij} g^{\text{between}}_l`` between patches, with ``g^{\text{between}}_l`` a longer interval, `gi_between` below.
# The coupling ``K_{t,ij}`` is ``K_{ij}`` with its off-diagonal entries cut by 80% from day 30, and the gain is ``\gamma = 1.6``.
#
# - A [`Pairwise`](@ref) kernel weights each interval by `K`, so its coupling stays `I`.
# - A [`TimeVarying`](@ref) coupling gives ``K_{t,ij}``.
#   It changes once, so it is given by its change points.
# - A [`Depletion`](@ref ComposableRecurrences.Depletion) per patch is the only modifier.
#
# Each model starts from ten infections a day in patch A on the six days before day 1.

gi = [0.1, 0.3, 0.3, 0.2, 0.1]
gi_between = [0.0, 0.1, 0.2, 0.3, 0.2, 0.2]
A = zeros(P, P, length(gi_between))
for a in 1:P, b in 1:P
    A[a, b, :] = K[a, b] .* (a == b ? vcat(gi, 0.0) : gi_between)
end
K_travel(cut) = Diagonal(diag(K)) + (1 - cut) * (K - Diagonal(diag(K)))
Kt = TimeVarying([1 => K_travel(0.0), 30 => K_travel(0.8)])

depletion = Depletion(PerStratum(pop))
seed = [fill(10.0, 1, 6); zeros(2, 6)]
modifiers = (depletion,)
models = [
    "Fixed coupling" => Recurrence(gi; coupling = K, modifiers),
    "Per-pair intervals" => Recurrence(Pairwise(A); modifiers),
    "Travel cut on day 30" => Recurrence(gi; coupling = Kt, modifiers),
]

## Infections of `renewal` by patch and day at a gain of `γ`.
infections(renewal, γ, seed, T) = renewal(γ; history = seed, stop = T)

runs = map(models) do (name, renewal)
    long(infections(renewal, 1.6, seed, T), patches; label = :model => name)
end
lines_by_patch(reduce(vcat, runs), :model; ylabel = "Infections")

# With the fixed coupling B has more than one infection a day from day 3 and C from day 4.
# C, the smallest patch, peaks first, on day 36, and A last, on day 40.
# The longer intervals between patches delay the peaks in B and C by one day.
# The cut in travel on day 30 lowers the peaks in A, B and C by 6%, 17% and 19%.

# ## Moving infections between patches
#
# A movement matrix ``M_t`` moves infections between patches after they occur.
#
# ```math
# \begin{aligned}
# v_{t,i} &= \gamma \sum_{l} g_l \, I_{t-l,i}, \qquad
# v'_{t,i} = \sum_j M_{t,ij} \, v_{t,j}, \\
# M_{t,ij} &= K_{ij} \, \varepsilon_{t,j} \quad (i \ne j), \qquad
# M_{t,jj} = 1 - \varepsilon_{t,j} \sum_{i \ne j} K_{ij}, \\
# I_{t,i} &= S_{t-1,i} \big(1 - e^{-v'_{t,i} / N_i}\big), \qquad
# S_{t,i} = S_{t-1,i} - I_{t,i}.
# \end{aligned}
# ```
#
# where ``v_{t,i}`` is patch ``i``'s value before the move and ``v'_{t,i}`` its value after it.
# The share of patch ``j``'s infections realised in patch ``i`` is ``M_{t,ij}``.
# The share patch ``j`` sends to the others, in proportion to ``K``, is ``\varepsilon_{t,j}``.
# Each column of ``M_t`` sums to one, so no infections are lost.
# Here ``\varepsilon_{t,j}`` is 0.05 for A, 0.03 for B and 0.02 for C, and halves from day 40.
# The coupling is `I` here, so the patches mix only through the move.
# The first modifier is [`Redistribute(K, ε)`](@ref ComposableRecurrences.Redistribute), which reads ``M_t`` from ``K`` and ``\varepsilon_t`` at each step.
# It sits before the [`Depletion`](@ref ComposableRecurrences.Depletion), so each pool is depleted by what its patch receives.

ε = [t < 40 ? e : e / 2 for e in [0.05, 0.03, 0.02], t in 1:T]
moving = Recurrence(gi; modifiers = (Redistribute(K, ε), depletion))
moved = moving(1.6; history = seed, stop = T, record = Trace())
nothing #hide

# The `Redistribute` records the arrivals ``u_{t,i}`` in patch ``i`` in its trace, the first entry of `moved.trace`, with one column per day.
#
# ```math
# u_{t,i} = \sum_{j \ne i} K_{ij} \, \varepsilon_{t,j} \, v_{t,j}.
# ```

arrivals = long(first(moved.trace), patches; label = :series => "Arrivals")
lines_by_patch(arrivals, :series; ylabel = "Infections moved in")

# Over the 120 days B receives 106 infections from the other patches and A receives 19.

# ## Sharing a total fixed elsewhere
#
# When the infections of each patch are given, by another model or a fit, [`Allocate`](@ref ComposableRecurrences.Allocate) splits them among the districts of the patch in proportion to the renewal of each district.
#
# ```math
# v_{t,i} = \gamma_i \sum_{l} g_l \, I_{t-l,i}, \qquad
# I_{t,i} = Y_{t,p} \, \frac{v_{t,i}}{\sum_{j \in \mathcal{G}_p} v_{t,j}},
#     \qquad i \in \mathcal{G}_p.
# ```
#
# where ``\mathcal{G}_p`` holds the districts of patch ``p``, ``Y_{t,p}`` is the patch's known total, here from the fixed coupling model, and ``\gamma_i`` is district ``i``'s reproduction number.
# The value ``v_{t,i}`` is district ``i``'s number of new infections before the split.
# A has districts A1 to A3 with reproduction numbers 1.5, 1.6 and 1.8 and seeds 6, 3 and 1 a day.
# B has B1 and B2, both at 1.6, with seeds 2 and 1.
# C has C1 at 1.4 and C2 at 1.8, each with a seed of 1.

districts = [1:3, 4:5, 6:7]
district_names = ["A1", "A2", "A3", "B1", "B2", "C1", "C2"]
totals = infections(last(first(models)), 1.6, seed, T)
district_seed = repeat([6.0, 3.0, 1.0, 2.0, 1.0, 1.0, 1.0], 1, 6)
R_district = repeat([1.5, 1.6, 1.8, 1.6, 1.6, 1.4, 1.8], 1, T)

## Infections by district and day when the districts in each group of
## `districts` share the row of `totals` of their patch.
function shared_totals(gi, R, seed, districts, totals)
    share = Allocate(districts, TimeVarying(PerStratum(totals)))
    return Recurrence(gi; modifiers = (share,))(R; history = seed)
end

by_district = shared_totals(gi, R_district, district_seed, districts, totals)

table = rename(long(by_district, district_names), :patch => :district)
table.patch = first.(table.district, 1)
lines_by_patch(table, :district; ylabel = "Infections")

# B1 and B2 have the same reproduction number, and B1 has twice the infections of B2 on every day, as in the seed.
# A3, with the highest reproduction number of its patch and a sixth of the seed of A1, has more infections than A1 from day 26.
# The districts of each patch sum to the total of the patch.

patch_sums = [sum(by_district[zs, :]; dims = 1) for zs in districts]
reduce(vcat, patch_sums) ≈ totals

# ## Community and funeral transmission routes
#
# A model with two routes of transmission has a coupling and a kernel for each route.
# The example is transmission in the community during illness and at the funeral after death.
# [`Pairwise(K => k, ...)`](@ref Pairwise) pairs the kernel of each route with its coupling.
#
# ```math
# \begin{aligned}
# q_t &= K \sum_{l} g_l \, I_{t-l}
#     + K^{\text{funeral}} \sum_{l} g^{\text{funeral}}_l \, I_{t-l}, \qquad
# g^{\text{funeral}}_l = c \, \big(f_0 \, w_l + f_1 \, w_{l-1}\big), \\
# I_{t,i} &= S_{t-1,i} \big(1 - e^{-\gamma q_{t,i} / N_i}\big), \qquad
# S_{t,i} = S_{t-1,i} - I_{t,i}.
# \end{aligned}
# ```
#
# where ``I_t`` holds each patch's infections on day ``t``, ``q_t`` is the pressure and ``K^{\text{funeral}}`` the funeral coupling.
# The funeral kernel on lag ``l`` is ``g^{\text{funeral}}_l``, built by a [`Convolution`](@ref) from the infection-to-death delay ``w_l``, with a mean of 7.3 days.
# The funeral's weights on the day of death and the day after are ``f_0`` and ``f_1``, and ``c`` is the fatality ratio.
# Here ``\gamma = 0.9``, ``f_0 = 0.6``, ``f_1 = 0.4`` and ``c = 0.5``.
# The funeral coupling links each patch with its neighbours only, so it is sparse.
# The routes are the recurrence's kernel, so its coupling stays `I`.
#
# ::: details Why two routes and not one pairwise kernel
#
# The routes equal a [`Pairwise`](@ref) kernel ``A_{ij,l} = K_{ij} g_l + K^{\text{funeral}}_{ij} g^{\text{funeral}}_l``.
# Holding them as two routes keeps the sparse coupling sparse.
#
# :::

death = [0.0, 0.0, 0.0, 0.0, 0.1, 0.2, 0.3, 0.2, 0.1, 0.1]
funeral_days = [0.6, 0.4]
cfr = 0.5
gi_funeral = Convolution(funeral_days)(vcat(death, 0.0); gain = cfr)
K_funeral = sparse([0.9 0.1 0.0; 0.1 0.8 0.1; 0.0 0.1 0.9])
routes = Pairwise(K => gi, K_funeral => gi_funeral)
two_routes = Recurrence(routes; modifiers)
cases = infections(two_routes, 0.9, seed, T);

# The trace does not split the pressure by route, but the infections give each route's share.
#
# ```math
# \gamma \, K^{(r)} \sum_{l} g^{(r)}_l \, I_{t-l},
# ```
#
# where ``K^{(r)}`` and ``g^{(r)}_l`` are route ``r``'s coupling and kernel.
# The kernel sum is a `Convolution` of the infections with the kernel, with a zero at lag 0.
# This is the pressure before depletion, so the routes' shares sum to more than the infections.

## The pressure of one route on each patch and day, from the `cases` that
## follow `seed`, at a gain of `γ`.
function route_pressure(K_r, g_r, γ, seed, cases)
    lagged = Convolution(vcat(0.0, g_r))(hcat(seed, cases))
    return γ .* (K_r * lagged[:, (size(seed, 2) + 1):end])
end

by_route = map(
    ["Community" => (K, gi), "Funeral" => (K_funeral, gi_funeral)]
) do (name, (K_r, g_r))
    pressure = route_pressure(K_r, g_r, 0.9, seed, cases)
    long(pressure, patches; label = :route => name)
end
lines_by_patch(reduce(vcat, by_route), :route; ylabel = "Pressure")

# The reproduction numbers of the two routes are 0.9 and 0.45, each below 1, and their sum is 1.35.
# Between 40% and 57% of each patch is infected over the 120 days.
# The funeral pressure peaks five days after the community pressure in each patch.
# The mean lag of the funeral kernel is 7.7 days and that of the community kernel 2.9 days.

# ## Performance
#
# The timed model is five strata with a dense route, a sparse route and floored depletion over 200 days, with kernels of 20 lags.
# The figure gives its minimum time and that of a preallocated hand-written loop of the same model.

include(pkgdir(ComposableRecurrences, "docs/helpers/performance.jl")) #hide
performance_plot("spatial strata")

# ## Learning more
#
# - [Where the coupling acts](@ref explanation-coupling) states which stratum each coefficient of a step belongs to.
# - [Coupling or pairwise kernel](@ref explanation-pairwise) compares the two ways of mixing strata.
# - [Branching processes](@ref tutorial-branching) uses strata as types of case.
