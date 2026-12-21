# PACKAGE-OWNED — scaffold writes this once and never overwrites it.
#
# AD-fixture registry implementing the EpiAwarePackageTools `ADRegistry`
# contract: scenarios (each with a ForwardDiff reference), a backend list,
# and broken/skip bookkeeping, consumed by the shared harness
# (`test/ad/setup.jl`) and the benchmark suite.
#
# Each scenario differentiates a scalar loss of one operator call with
# respect to a flat parameter vector holding every differentiable slot.
# Sizes are small so the per-backend CI stays fast; benchmark/matrix.jl
# times realistic sizes.
module ADFixtures

using ADTypes: AutoForwardDiff, AutoReverseDiff, AutoMooncake,
    AutoMooncakeForward, AutoEnzyme, AutoReactant
using DifferentiationInterface: DifferentiationInterface
import DifferentiationInterfaceTest as DIT
import ForwardDiff, ReverseDiff, Enzyme, Mooncake

export scenarios, backends, broken_scenario_names,
    backend_broken_scenarios, backend_plain_scenarios, backend_skip_scenarios,
    direct_compile_failures, benchmark_crashes,
    benchmarked_backends, exclusion_reason,
    FlooredDepletion,
    supports, unsupported_scenarios, twinless_scenarios

# The scenarios, their calls and the lists, which need none of the AD
# packages above.
include("registry.jl")
# The scenarios as gradient problems, and the backends.
include("ad_layer.jl")

# The benchmark matrix cases at realistic sizes (see benchmark/matrix.jl).
include("matrix_cases.jl")

end # module ADFixtures
