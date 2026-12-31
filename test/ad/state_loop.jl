# A state carried round a loop, with the garbage collector run in every reverse
# pass. A buffer that the backend's store for the loop loses crashes Julia, so
# the gradients run in a process of their own.

@testitem "Enzyme reverse of a state carried round a loop survives collections" tags = [:ad, :enzyme, :enzyme_reverse] begin
    code = raw"""
    using ComposableRecurrences, Enzyme, ForwardDiff
    using ComposableRecurrences: Depletion, Resume, advance!
    using Enzyme: EnzymeRules
    const collecting = Ref(false)
    # A number passed on, whose reverse pass collects.
    collect_back(x) = x
    function EnzymeRules.augmented_primal(
            c::EnzymeRules.RevConfig, ::Const{typeof(collect_back)},
            ::Type{<:Active}, x::Active
        )
        y = EnzymeRules.needs_primal(c) ? x.val : nothing
        return EnzymeRules.AugmentedReturn(y, nothing, nothing)
    end
    function EnzymeRules.reverse(
            c::EnzymeRules.RevConfig, ::Const{typeof(collect_back)},
            dy::Active, tape, x::Active
        )
        collecting[] && GC.gc(false)
        return (dy.val,)
    end
    function resumed(θ)
        r = Recurrence(θ[1:3])
        h = θ[5:7]
        (; state) = r(1.1; history = h, stop = 0, record = Resume())
        for _ in 1:12
            R = collect_back(θ[4])
            (; state) = r(R; state, stop = state.t, record = Resume())
        end
        return sum(state.history)
    end
    function advanced(θ)
        pool = Depletion(PerStratum(θ[7:9]))
        r = Recurrence(θ[1:3]; modifiers = (pool,))
        R, h = PerStratum(θ[4:6]), PerStratum(θ[10:12])
        (; state) = r(R; history = h, stop = 0, record = Resume())
        for _ in 1:12
            s = collect_back(θ[1]) / θ[1]
            (; state) = advance!(r, state, PerStratum(s .* θ[4:6]))
        end
        return sum(state.history)
    end
    function check(f, θ)
        collecting[] = false
        G = ForwardDiff.gradient(f, θ)
        for mode in (Reverse, set_runtime_activity(Reverse))
            collecting[] = false
            only(Enzyme.gradient(mode, Const(f), θ)) ≈ G || exit(2)
            collecting[] = true
            for _ in 1:100
                only(Enzyme.gradient(mode, Const(f), θ)) ≈ G || exit(3)
            end
        end
        return nothing
    end
    check(resumed, [0.5, 0.3, 0.2, 1.2, 1.0, 2.0, 1.5])
    check(
        advanced,
        [0.5, 0.3, 0.2, 1.2, 1.5, 0.9, 60.0, 90.0, 70.0, 1.0, 2.0, 1.5]
    )
    """
    run_loop = `$(Base.julia_cmd()) --project=$(Base.active_project())
        --startup-file=no -e $code`
    @test success(pipeline(run_loop; stdout, stderr))
end
