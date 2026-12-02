#!/usr/bin/env julia
# EXPERIMENT (see README.md): kernel launches of a chain on a device
# array, as separate calls and fused by hand on the package's loops.
#
#   julia --project=benchmark --threads=1 benchmark/composite/device.jl
#
# JLArrays runs kernels on the CPU, so times here say nothing about a GPU;
# the launches are what a GPU would also make. Two counts are kept: the
# package's own kernels, and every KernelAbstractions kernel, which adds
# the broadcasts, copies and transposes GPUArrays runs as kernels.
include(joinpath(@__DIR__, "common.jl"))
header()
using Adapt: adapt
using ComposableRecurrences: Depletion, Resume, State
using JLArrays: JLArrays, JLArray
using KernelAbstractions: KernelAbstractions

JLArrays.allowscalar(false)
const OWN = Ref(0)
const ALL = Ref(0)
const KAExt = Base.get_extension(CR, :ComposableRecurrencesKernelAbstractionsExt)
# The package's launch, counted: the method of the extension with a count.
function KAExt._launch!(backend::JLArrays.JLBackend, body::F, args, n) where {F}
    OWN[] += 1
    KAExt._each_kernel!(backend)(body, args; ndrange = n)
    return nothing
end
# Every kernel JLArrays launches passes here once: its method, with a count.
@inline function KernelAbstractions.launch_config(
        kernel::KernelAbstractions.Kernel{JLArrays.JLBackend}, ndrange, workgroupsize
    )
    ALL[] += 1
    ndrange isa Integer && (ndrange = (ndrange,))
    workgroupsize isa Integer && (workgroupsize = (workgroupsize,))
    if KernelAbstractions.workgroupsize(kernel) <: KernelAbstractions.DynamicSize &&
            workgroupsize === nothing
        workgroupsize = (JLArrays.JLKernels.MAXTHREADS,)
    end
    iterspace, dynamic = KernelAbstractions.partition(kernel, ndrange, workgroupsize)
    KernelAbstractions.ndrange(kernel) <: KernelAbstractions.StaticSize &&
        (ndrange = nothing)
    return ndrange, workgroupsize, iterspace, dynamic
end

function launches(f)
    f()
    OWN[], ALL[] = 0, 0
    out = f()
    return out, OWN[], ALL[]
end
function count_row(name, forms::Pair...)
    ref = nothing
    cells = map(forms) do (label, f)
        out, own, all = launches(f)
        ref === nothing ? (ref = Array(out)) :
            (same(ref, Array(out)) || error("$label differs"))
        "$label: $own own, $all in all"
    end
    println("| ", name, " | ", join(cells, " | "), " |")
    return nothing
end

# Both chains' operators with their kernels on the device.
const DEVICE = map(
    op -> op isa Recurrence ? Recurrence(JLArray(op.kernel)) :
        Convolution(JLArray(op.kernel)),
    HOST
)

println("\n## Whole runs on a JLArray: launches\n")
for (S, T) in ((5, 20), (5, 200), (50, 200))
    R, h = JLArray(gain_strata(S, T)), JLArray(seed_strata(S))
    same(Array(separate2(R, h, DEVICE)), separate2(Array(R), Array(h))) ||
        error("the device run differs from the host")
    count_row(
        "2 operators, $S strata, T = $T",
        "separate" => () -> separate2(R, h, DEVICE),
        "fused" => () -> fused2(R, h, DEVICE),
        "joined" => () -> joined2(R, h, DEVICE)
    )
    count_row(
        "4 operators, $S strata, T = $T",
        "separate" => () -> separate4(R, h, DEVICE),
        "fused" => () -> fused4(R, h, DEVICE)
    )
    count_row(
        "the renewal alone, $S strata, T = $T",
        "call" => () -> DEVICE.renewal(R; history = h)
    )
end

# A chunk: a resumed call of `n` steps of a renewal with a pool, then the
# delay of those steps with the window before them as its history.
println("\n## Chunks on a JLArray: launches per chunk\n")
function chunk_forms(S, n)
    r = Recurrence(JLArray(GI); modifiers = (Depletion(1.0e5),))
    rp = Recurrence(
        JLArray(vcat(GI, zeros(length(DELAY) - 1 - length(GI))));
        modifiers = (Depletion(1.0e5),)
    )
    d = Convolution(JLArray(DELAY))
    h = JLArray([10.0 + 0.01 * k + 0.1 * i for k in 1:S, i in 1:(length(DELAY) - 1)])
    g = JLArray([1.2 + 0.1 * sin(k) for k in 1:S])
    s = r(; history = h, stop = 0, record = Resume()).state
    sp = rp(; history = h, stop = 0, record = Resume()).state
    two = () -> begin
        I, _ = r(PerStratum(g); state = s, stop = n, record = Resume())
        d(I; history = h)
    end
    one = () -> begin
        I, _ = rp(PerStratum(g); state = sp, stop = n, record = Resume())
        d(I; history = sp.history)
    end
    rec = () -> first(r(PerStratum(g); state = s, stop = n, record = Resume()))
    return two, one, rec
end
for S in (100, 10_000), n in (1, 10)
    two, one, rec = chunk_forms(S, n)
    _, own_r, all_r = launches(rec)
    count_row(
        "$S strata, $n steps", "two states" => two, "one state" => one
    )
    println("|   of which the resumed call alone: $own_r own, $all_r in all |")
end

println("\n## Times on a JLArray (kernels run on the CPU)\n")
let (S, T) = (50, 200)
    R, h = JLArray(gain_strata(S, T)), JLArray(seed_strata(S))
    row(
        "2 operators, $S strata, T = $T",
        "separate" => () -> separate2(R, h, DEVICE),
        "fused" => () -> fused2(R, h, DEVICE),
        "joined" => () -> joined2(R, h, DEVICE)
    )
end
