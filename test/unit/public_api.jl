@testitem "Public API: the extension-point supertypes are public" begin
    using ComposableRecurrences: ComposableRecurrences as CR
    for name in (
            :Executor,
            :ConvolutionMethod,
            :LagMap,
            :ExponentForm,
            :AbstractOperator,
        )
        @test Base.ispublic(CR, name)
        @test isabstracttype(getfield(CR, name))
    end
end

@testitem "Typed errors: fields that are not among the state's" begin
    using ComposableRecurrences: ComposableRecurrences as CR
    @test CR._with_fields((; a = 1, b = 2), (; b = 3)) == (; a = 1, b = 3)
    @test_throws ArgumentError CR._with_fields((; a = 1), (; c = 3))
end

@testitem "Typed errors: no device pressure method for host arrays" begin
    using ComposableRecurrences: ComposableRecurrences as CR
    err = try
        CR._device_pressure_run(
            Float64, nothing, [1.0], nothing, 0, 1, 1, 1, 1, Val(false)
        )
    catch e
        e
    end
    @test err isa ArgumentError
    @test occursin("no device pressure method", err.msg)
end

@testitem "Cache flags: only the reverse cache and a traced run keep" begin
    using ComposableRecurrences: ComposableRecurrences as CR
    @test CR._keeps(Val(:cache))
    @test CR._keeps(Val(:traced))
    for flag in (:trace, :primal, :none)
        @test !CR._keeps(Val(flag))
    end
end
