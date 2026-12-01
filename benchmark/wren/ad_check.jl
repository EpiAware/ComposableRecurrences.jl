# Checks each model's gradient with Wren's `test_ad` against ForwardDiff on
# Enzyme reverse and Mooncake reverse, and profiles `lp_and_grad` to see
# whether CR's reverse rule runs.
#
#     julia --project=. ad_check.jl
using Enzyme: Enzyme
using Mooncake: Mooncake
using ADTypes: AutoEnzyme, AutoMooncake
using Profile: Profile
include("models.jl")

const BACKENDS = (
    enzyme_reverse = AutoEnzyme(; mode = Enzyme.Reverse),
    mooncake_reverse = AutoMooncake(; config = nothing),
)

# The CR files in the frames of a profile of `f`, as `file:function`.
function cr_frames(f; seconds = 2.0)
    Profile.clear()
    Profile.init(; delay = 0.0001)
    t0 = time()
    Profile.@profile while time() - t0 < seconds
        f()
    end
    data = Profile.fetch()
    frames = Set{String}()
    for ip in unique(data)
        ip == 0 && continue
        for fr in Profile.lookup(ip)
            file = string(fr.file)
            occursin("ComposableRecurrences", file) || continue
            push!(frames, string(basename(file), ":", fr.func))
        end
    end
    return frames
end

# Whether the frames show each operator's reverse rule: the rule's
# reverse pass for `Recurrence`, and the `pullback!` for `Convolution`.
recurrence_rule(frames) = any(f -> occursin("recurrence_adjoint.jl", f), frames)
const CONV_BACK = r"convolution\.jl:(pullback!|_\w*back)"
convolution_rule(frames) = any(f -> occursin(CONV_BACK, f), frames)

for name in keys(MODELS), (bname, adtype) in pairs(BACKENDS)
    cr, hand = model_pair(name)
    for (version, model) in (("cr", cr), ("hand", hand))
        label = "$name/$version/$bname"
        try
            res = test_ad(model, adtype; verbose = false)
            maxerr = maximum(abs, res.grad_actual .- res.grad_expected)
            vm = res.vecmodel
            p = vm.sample
            frames = version == "cr" ? cr_frames(() -> lp_and_grad(vm, p)) :
                Set{String}()
            rules = version == "cr" ?
                (recurrence_rule(frames), convolution_rule(frames)) : missing
            println(
                label, ": test_ad passed, max |grad error| = ", maxerr,
                ", dim = ", length(p),
                ", rule ran (Recurrence, Convolution) = ", rules
            )
            conv = filter(f -> occursin("convolution.jl", f), collect(frames))
            sort!(conv)
            version == "cr" && println("  convolution.jl frames: ", conv)
        catch e
            println(label, ": FAILED: ", first(sprint(showerror, e), 1500))
        end
    end
end
