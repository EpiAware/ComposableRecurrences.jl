module ComposableRecurrencesKernelAbstractionsExt

using ComposableRecurrences: ComposableRecurrences, Allocate, Batched,
    Convolution, Depletion, Derived, Flow, Gather, Increments, Lags,
    Moving, Normalised, Pairwise, Parallel, PerStratum,
    Recent, Recurrence, Redistribute, State, TimeVarying, Transform,
    _AllocateImports, _BoundRecent, _Columns, _Contributions,
    _DrawFrom, _DrawInto, _Flat, _InKernel, _RowAt, _Movement,
    _OldestFirstPairwise,
    _Piecewise, _Ragged, _RouteKernels, _Routes, _SplitRows, _StackRows,
    _TransposedConvolution, Serial, _WindowSums, _WithState, _WithTrace,
    _kernel_args, _Owned, _ArrayStack, _ScalarStack, Survival, _KernelWeights,
    Threaded, _WalkScratch, _Pressure, _ParamSlots, _RowsHistory,
    _on_this_thread,
    NoAdjoint, _Reversed, _Scan, _SameDay, _DayRoutes, _SolvedStep,
    _SolvedStratum
using Adapt: Adapt, adapt
using ConstructionBase: constructorof, getfields
using KernelAbstractions: @index, @kernel, CPU

# One kernel for every per-index body: thread `k` runs `body(k, args...)`.
# A number argument is read as its value, as a traced one reaches a kernel
# as a reference to it.
@kernel function _each_kernel!(body, args)
    k = @index(Global, Linear)
    body(k, map(_kernel_value, args)...)
end
_kernel_value(x) = x
_kernel_value(x::Number) = x[]

function ComposableRecurrences.each!(
        body::F, ex::Parallel, n, work, args::Vararg{Any, N}
    ) where {F, N}
    n == 0 && return nothing
    work < ex.min_work &&
        return ComposableRecurrences.each!(body, Serial(), n, work, args...)
    _on_this_thread() do
        _launch!(ex.backend, body, _kernel_args(args), n)
    end
    return nothing
end

# Launches the kernel on `backend` with `n` threads.
function _launch!(backend, body::F, args, n) where {F}
    _each_kernel!(backend)(body, args; ndrange = n)
    return nothing
end
# Host arrays need no kernel, so the loop runs as ordinary code, as `Threaded`
# runs it. The CPU backend may compile kernels as device code, which refuses
# what host code may hold, such as tracked numbers and sparse matrices.
function ComposableRecurrences.each!(
        body::F, ex::Parallel{<:CPU}, n, work, args::Vararg{Any, N}
    ) where {F, N}
    threaded = Threaded(; min_work = max(ex.min_work, Threaded().min_work))
    ComposableRecurrences.each!(
        body, threaded, n, work, _kernel_args(args)...
    )
    return nothing
end

# A kernel launch adapts its arguments to the backend, so every array they
# hold must be reachable by Adapt.jl. Coefficient wrappers and built-in
# modifiers are rebuilt from their adapted fields, as `constructorof`
# rebuilds them elsewhere. The operators adapt the same way, so
# `adapt(CuArray, r)` moves every parameter of `r` to a device.
const _Adapted = Union{
    PerStratum, Pairwise, TimeVarying, _OldestFirstPairwise, Depletion,
    Redistribute, Transform, Recurrence, _AllocateImports,
    _Movement, Convolution, _Contributions, Flow, _DrawFrom, _DrawInto,
    _Routes, _RouteKernels, _TransposedConvolution, Recent,
    Survival, _KernelWeights, _WalkScratch, _Pressure, Gather,
    Increments, Normalised, Batched, _WithState, _WithTrace, _WindowSums,
    _StackRows, _SplitRows, Lags, NoAdjoint, _Reversed, _Scan, _SameDay,
    _DayRoutes, _SolvedStep, _SolvedStratum, Moving,
}
function Adapt.adapt_structure(to, x::_Adapted)
    fields = Tuple(getfields(x))
    return constructorof(typeof(x))(
        map(f -> ComposableRecurrences._adapt_field(to, f), fields)...
    )
end
# Apart from `adapt`, so that Enzyme can skip the move of an integer array.
@inline ComposableRecurrences._adapt_field(to, x) = adapt(to, x)
# A `Derived` was checked when it was built, and its checks would read
# device arrays on the host (a `Gather`'s rows), so it is rebuilt unchecked.
function Adapt.adapt_structure(to, x::Derived)
    args = map(a -> adapt(to, a), x.args)
    return Derived(adapt(to, x.f), args, ComposableRecurrences._Checked())
end

# A `Recent` bound to a call's buffer, as the strata's kernels read it: its
# buffer, cotangent, windows and their cotangents move with it. The row of
# its windows is read as it is at the launch, and the weights' mirror is
# kept on the host for the step's flush. It is marked as in a kernel, where
# an error cannot build its message.
function Adapt.adapt_structure(to, b::_BoundRecent)
    return _BoundRecent(
        adapt(to, b.x), adapt(to, b.H), adapt(to, b.H̄), b.o, adapt(to, b.u),
        _launch_row(b.row), adapt(to, b.z), nothing, _InKernel()
    )
end
_launch_row(::Nothing) = nothing
_launch_row(row::Base.RefValue{Int}) = _RowAt(row[])
_launch_row(row::_RowAt) = row

# The wrappers a reverse pass hands its kernels: mirrors each stratum
# writes at its own slots, and the stacked copies of shared ones.
Adapt.adapt_structure(to, x::_Owned) = _Owned(adapt(to, x.x))
Adapt.adapt_structure(to, x::_ArrayStack) = _ArrayStack(adapt(to, x.a))
Adapt.adapt_structure(to, x::_ScalarStack) = _ScalarStack(adapt(to, x.v))
function Adapt.adapt_structure(to, s::_ParamSlots)
    return _ParamSlots(adapt(to, s.slots), adapt(to, s.x))
end

# A ragged kernel moves its offsets with its values, rebuilt without the
# host check, as a kernel launch adapts it.
function Adapt.adapt_structure(to, g::_Ragged)
    return _Ragged(_Flat(), adapt(to, g.values), adapt(to, g.offsets))
end
# Columns held as given are stacked first: a device loop reads one array.
Adapt.adapt_structure(to, g::_Columns) = adapt(to, _Ragged(g.columns))
function Adapt.adapt_structure(to, p::_Piecewise)
    return _Piecewise(_Flat(), adapt(to, p.x), adapt(to, p.starts))
end

# `Allocate` keeps its groups, host index arrays that each step copies where
# it needs them, and adapts its totals and imports.
function Adapt.adapt_structure(to, m::Allocate)
    return constructorof(typeof(m))(
        m.strata, m.offsets, adapt(to, m.total), adapt(to, m.imports)
    )
end

# A checkpointed state moves its history and modifier states; `owned` holds
# only while `history` still views a host buffer.
function Adapt.adapt_structure(to, s::State)
    history = adapt(to, s.history)
    return State(
        history, adapt(to, s.states), adapt(to, s.t), s.widths,
        s.owned && history isa _RowsHistory
    )
end

end
