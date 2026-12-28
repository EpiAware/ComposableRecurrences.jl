@doc raw"""
    ComposableRecurrences

Fast, composable and differentiable recurrences and convolutions.

A recurrence computes each value from its own past values, such as infections
from earlier infections.
A convolution weights the past values of another series, such as reported cases
from earlier infections.
For a single series the two are

```math
y_t = \gamma_t \sum_{l=1}^{L} k_l\, y_{t-l}
\qquad \text{and} \qquad
y_t = \sum_{l=0}^{L-1} k_l\, x_{t-l},
```

where ``y_t`` is the output at time ``t``, ``\gamma_t`` a multiplicative input,
``x_t`` the convolved input and ``k_l`` the kernel weight on lag ``l``.
Every operator is differentiable with forward- and reverse-mode
[automatic differentiation backends](@ref adjoint-backends).

[`Recurrence`](@ref) and [`Convolution`](@ref) are the operators.
A plain array holds one set of coefficients: a kernel's lag weights, a
coupling's `S × S` matrix or a modifier parameter's single value.
[`PerStratum`](@ref) gives one set per stratum, [`Pairwise`](@ref) one per
pair of strata and [`TimeVarying`](@ref) one per time.
Inputs, histories and outputs are strata × time arrays, or a vector for a
single series.
Time is absolute, counted from 1, and a call covers the times `start:stop`.

| concept | how to write it |
| :-- | :-- |
| feedback recursion | `Recurrence(kernel; coupling, modifiers)`, lag 1 first |
| convolution | `Convolution(kernel)`, lag 0 first |
| strata | `PerStratum(x)`, `Pairwise(x)` |
| time variation | `TimeVarying(x)`, `TimeVarying(x, Primary())` |
| strata and time | `TimeVarying(PerStratum(x))`, `TimeVarying(Pairwise(x))` |
| shared across strata | `Gather(p, rows)` |
| moves between strata | `Moving(kernel, P)` |
| batches of strata | `Batched(K)`, an `S × B × h` history |
| multiplicative input | `r(gain; ...)` |
| additive input | `add =`, before the modifiers |
| seed and resume | `history =`, `state =` |
| reorder, repeat or drop strata | `select(state, strata)` |
| step a state in place | `advance!(r, state, gain)` |
| a state as one vector | `vec(state)`, `State(like, x; t)` |
| modifiers | `Depletion`, `Redistribute`, `Allocate`, `Transform` |
| pools and flows | `Depletion(N, Hazard(), Flow(from => to, d); pools)` |
| filling a pool | `Depletion(C, Truncate(; into = :O); pools)` |
| options | structs such as `Hazard()`, `Floor()`, `ToQueue()`, `Primary()` |
| extension | a type with a `step` or a `couple`, or a `forward!` for a role |

To extend the package with a modifier, define a type and add a
[`ComposableRecurrences.step`](@ref) method, and optionally a
[`ComposableRecurrences.step_pullback`](@ref) method.
A coupling adds a [`ComposableRecurrences.couple`](@ref) method, and
optionally a [`ComposableRecurrences.couple_pullback`](@ref) method.
A coupling written in place, or a modifier whose step reads every stratum at
once, adds a [`ComposableRecurrences.forward!`](@ref) method, and optionally a
[`ComposableRecurrences.pullback!`](@ref) method, for its role
([`ComposableRecurrences.Step`](@ref), [`ComposableRecurrences.Init`](@ref),
[`ComposableRecurrences.Pressure`](@ref) or
[`ComposableRecurrences.Trace`](@ref)).

# Examples

```jldoctest
using ComposableRecurrences
g = [0.1, 0.3, 0.6]
y = Recurrence(g)(fill(1.2, 10); history = ones(3))
round.(y; digits = 3)

# output

10-element Vector{Float64}:
 1.2
 1.224
 1.299
 1.461
 1.524
 1.644
 1.798
 1.905
 2.059
 2.227
```
"""
module ComposableRecurrences

using ConstructionBase: ConstructionBase, constructorof
using DocStringExtensions: @template, DOCSTRING, EXPORTS, IMPORTS,
    TYPEDEF, TYPEDFIELDS, TYPEDSIGNATURES
using ForwardDiff: ForwardDiff
using Interfaces: Interfaces, Arguments, @interface, @implements
using LinearAlgebra: Adjoint, Diagonal, Hermitian, I, Symmetric, Transpose,
    UniformScaling, diagind, dot, issuccess, lu, mul!
using PrecompileTools: @compile_workload, @setup_workload
using SparseArrays: AbstractSparseMatrix, SparseMatrixCSC, nonzeros, nzrange,
    rowvals
using Base.ScopedValues: ScopedValue

# Register the standard docstring conventions before any
# docstrings are defined (see src/docstrings.jl).
include("docstrings.jl")

export Recurrence, Convolution, TimeVarying, PerStratum, Pairwise

public Derived, Recent, Gather, Depletion, Flow, Share, Split, Redistribute,
    Allocate, Transform, Hazard, Floor, Truncate, ToStratum, ToQueue, Primary,
    exponential_history, forward!, pullback!, Step, Init, Pressure, blocks,
    nstate, NoAdjoint, PieceInterface, cotangent, Serial, Threaded, Parallel,
    EXECUTOR, param, add_param!, Direct, FFTMethod, delay_masses, delay_lags,
    nlags, kernel_parts, pressure, Survival, convert_floats, islinear,
    isstateless, aftersolve, window_sums, contributions, Trace, Resume,
    ntrace, trace_rows,
    add_cotangent!, param_rows, kernel_weights, Increments, Normalised, growth,
    growth_gain, step, init, step_pullback, trace, ismodifier, gradient_routes,
    State, Secondary, test_adjoint, select, Batched, AbstractParameter,
    advance!, couple, couple_pullback, Executor, ConvolutionMethod, LagMap,
    ExponentForm, AbstractOperator, second_moment, tuple_blocks, Lags,
    Moving

# shapes: slot wrappers and shape and eltype helpers.
# Time-varying, per-stratum and pairwise coefficients.
include("shapes/wrappers.jl")
# Shape and eltype helpers shared by the operators.
include("shapes/utils.jl")

# adjoints: the local derivatives the interface reads.
# Local forward-mode derivatives and dual numbers in the primal helpers.
include("adjoints/duals.jl")

# interface: roles, the pure step, the trace role and `PieceInterface`.
# Roles, `forward!`, `pullback!` and the stage loop.
include("interface/roles.jl")
# The pure step: `step`, `init` and `step_pullback`.
include("interface/canonical.jl")
# The trace role: what a call with `record = Trace()` records per modifier.
include("interface/trace.jl")
# `PieceInterface` and its checks; each type declares it beside its methods.
include("interface/piece_interface.jl")

# couplings: how strata mix.
# The couplings by matrix type, `forward!` and `pullback!` on `Pressure()`.
include("couplings/matrices.jl")

# adjoints: executors and the routing to the native rules.
# How loops over independent strata, series or times run.
include("adjoints/executor.jl")
# The operator supertype, `NoAdjoint` and the routing to the native rules.
include("adjoints/adjoints.jl")

# parameters: how a modifier reads a parameter, and computed, recent-output
# and change-point parameters.
# `param` and `add_param!`: a parameter's value at a stratum and time.
include("parameters/param.jl")
# Parameters computed from other parameters.
include("parameters/derived.jl")
# Parameters read from the recurrence's own recent outputs.
include("parameters/recent.jl")
# `TimeVarying` coefficients given by change points.
include("parameters/piecewise.jl")
# A parameter read at another row, such as a value given per group.
include("parameters/gather.jl")
# A coupling as the pure function `couple`, and its pullback.
include("couplings/couple.jl")

# modifiers: the built-in modifiers other than `Depletion`.
# Moving a share of each stratum's value to the others.
include("modifiers/redistribute.jl")
# A whole-step modifier declared linear, run as a matrix.
include("modifiers/linear.jl")
# Rescaling groups of strata to totals given from outside.
include("modifiers/allocate.jl")
# A pointwise map with parameters.
include("modifiers/transform.jl")

# depletion: `Depletion` forms, flows and pools.
# Depletion forms: `Hazard`, `Floor` and `Truncate`.
include("depletion/forms.jl")
# Flows between the pools of a `Depletion`.
include("depletion/flows.jl")
# `Depletion`: pools drawn from by a depletion form and moved by flows.
include("depletion/pool.jl")

# operators: `Recurrence` and `Convolution`, their loops and reverse passes.
# The recurrence operator and its buffer loop.
include("operators/at.jl")
include("operators/recurrence.jl")
# Strata of a state or of a parameter: reorder, repeat or drop them.
include("operators/select.jl")
# A state as one flat vector, and back.
include("operators/state_vector.jl")
# A state advanced in its own buffer.
include("operators/advance.jl")
# A call with its trace, built from the records after the run.
include("operators/trace_run.jl")
# The analytic reverse pass of the recurrence.
include("operators/recurrence_adjoint.jl")
# The mean and variance of incidence from an offspring law.
include("operators/second_moment.jl")
# One coupling within each batch of strata, and a history with a batch axis.
include("couplings/batched.jl")
# The convolution operator and its reverse pass.
include("operators/convolution.jl")
# The transpose of a convolution, a sum that reads the series forward.
include("operators/transpose.jl")
# A recurrence run backwards in time, on a reversed time axis.
include("operators/reverse.jl")
# The pressure a recurrence's steps draw against, from given outputs.
include("operators/pressure.jl")
# Sums over consecutive windows of a series, read off at their last times.
include("operators/windows.jl")
# A Convolution of one input series per stratum, passed as a tuple.
include("operators/rows.jl")

# kernels: routes kernels, delay masses and computed kernels.
# The routes kernel: a sum of (coupling, kernel) routes.
include("kernels/routes.jl")
# The masses of a delay on whole lags, the hook delay types extend.
include("kernels/delays.jl")
# Maps of a computed kernel along its lags: `Increments` and `Normalised`.
include("kernels/lag_maps.jl")
# Kernels computed from coefficients: `Survival` and the fill of the weights.
include("kernels/weights.jl")
# The weights walked one cohort at a time, for calls that read each once.
include("kernels/walk.jl")
# Operators whose kernel is computed from coefficients, and `kernel_weights`.
include("kernels/computed.jl")
# A kernel shared by strata, read at each stratum's row of a smaller one.
include("kernels/gathered.jl")
# A kernel with weights on a few lags, each step reading only those.
include("kernels/lags.jl")
# A kernel whose values move between strata at each step.
include("kernels/moving.jl")

# The growth of a recurrence: the rate and profile its step continues.
include("operators/growth.jl")
include("kernels/same_day.jl")

# One-line summaries of the public types for the REPL and the docs.
include("interface/show.jl")

# The float precision of a whole model.
include("interface/precision.jl")

# adjoints, loaded last: it reads the types of the files above.
# The pure step in the rule and the starting state's pullback.
include("adjoints/local.jl")

# A precompile workload, run last so that every method it calls exists.
include("precompile.jl")

end # module ComposableRecurrences
