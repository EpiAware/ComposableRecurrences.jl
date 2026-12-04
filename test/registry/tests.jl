# The checks the registry's calls are put through, and what each call is
# expected to do on a device. Included by the unit tests (JLArrays) and the
# device jobs (`test/device/registry.jl`). Needs `rule.jl`, `device.jl` and
# `REGISTRY`, the registry module the includer read the scenarios from.
using Test

# The scenario a call belongs to.
scenario(name) = first(split(name, " (call "))
# The scenarios that take plain AD by design, on every backend.
const PLAIN = REGISTRY.backend_plain_scenarios()["Enzyme reverse"]

# These run forward on a device and take plain AD there: their reverse
# pass reads on the host.
const DEVICE_PLAIN = Set(
    [
        "Recurrence returning its state",
        "Recurrence returning its state after its seed",
        "Convolution lag contributions",
        "Convolution lag contributions by input time",
        "Convolution lag contributions of a kernel from a calendar hazard (call 2)",
        "Recurrence routes, dense and sparse",
        "Recurrence routes in a buffer deeper than the kernels",
        # A device call runs the direct method whatever was asked, so these
        # `FFTMethod()` scenarios keep plain AD there and say why.
        "Convolution long kernel by the transform",
        "Convolution wide-range series by the transform",
        "Convolution epidemic curve by the transform",
    ]
)
# These refuse a device with the message given.
const CHANGE_POINTS = "given by change points runs on the host"
const LAG_MAPS = "Increments or Normalised fills on the host"
const DEVICE_REFUSED = Dict(
    "Convolution Primary kernel from change points" => CHANGE_POINTS,
    "Convolution kernel from a held hazard given by change points" => CHANGE_POINTS,
    "Convolution kernel from change points with history" => CHANGE_POINTS,
    "Recurrence Primary per-stratum kernel from change points" => CHANGE_POINTS,
    "Recurrence coupling from change points" => CHANGE_POINTS,
    "Recurrence kernel from change points" => CHANGE_POINTS,
    "Recurrence kernel shortened by a survival on change points" => CHANGE_POINTS,
    "Recurrence modifier without a pullback, parameter from change points" =>
        CHANGE_POINTS,
    "Recurrence parameters from change points" => CHANGE_POINTS,
    "Convolution increments of a table per stratum" => LAG_MAPS,
    "Convolution lag contributions of a kernel from a calendar hazard" => LAG_MAPS,
    "Convolution transpose of normalised increments of a table" => LAG_MAPS,
)
# Fixture types written for host arrays fail on a device in one of two ways:
# an array field with no rule to move it is refused by the package, and a
# step that indexes one entry at a time is refused by the array package.
const HOST_ARRAY = "the inputs live on a device but a kernel, coupling"
const SCALAR_INDEXING = "Scalar indexing is disallowed"
const HOST_FIXTURES = Dict(
    "Recurrence blockwise modifier without a pullback" => HOST_ARRAY,
    "Recurrence checked at the call" => HOST_ARRAY,
    "Recurrence modifier with a vector field read by time" => HOST_ARRAY,
    "Recurrence per-stratum modifier without a pullback" => HOST_ARRAY,
    "Recurrence pointwise modifier with an Init without a pullback" => HOST_ARRAY,
    "Recurrence user coupling holding a matrix" => HOST_ARRAY,
    "Recurrence whole-step modifier branching at a tie (occupancy)" => HOST_ARRAY,
    "Recurrence whole-step modifier branching at a tie over five steps (occupancy)" =>
        HOST_ARRAY,
    "Recurrence whole-step modifier declared linear" => HOST_ARRAY,
    "Recurrence whole-step modifier holding a vector" => HOST_ARRAY,
    "Recurrence whole-step modifier reading a vector by time" => HOST_ARRAY,
    "Recurrence user copy of the hazard depletion" => HOST_ARRAY,
    "Recurrence routes with a user coupling without a pullback" => SCALAR_INDEXING,
    "Recurrence user coupling across 30 strata" => SCALAR_INDEXING,
    "Recurrence user coupling without a pullback" => SCALAR_INDEXING,
    "Recurrence user traces on groups and over the whole step" => SCALAR_INDEXING,
    "Recurrence whole-step modifier without a pullback" => SCALAR_INDEXING,
)

# The rule's reverse pass of the call against ForwardDiff, or that the
# call takes plain AD where its scenario does by design.
function test_rule(c)
    rule = takes_rule(c.op, c.args)
    @test rule == !(scenario(c.name) in PLAIN)
    rule || return nothing
    rtol = c.single ? REGISTRY.FLOAT32_RTOL : REGISTRY.RULE_RTOL
    @test pullback_matches(c.op, c.args...; rtol)
    return nothing
end

# A recurrence stopped part-way and resumed gives the whole run.
function test_resumed(c)
    c.op isa CR.Recurrence || return nothing
    rtol = c.single ? 1.0e-4 : 1.0e-10
    @test resumes(resumed_run(c.op, c.args); rtol)
    return nothing
end

# The call on the device `to` against the host: refused with its
# message, or the same values on device arrays and, where the call
# takes the rule there, the same cotangents; a recurrence also stops
# with the host's state, held on the device, and resumes from it.
function test_device(to, c)
    if haskey(DEVICE_REFUSED, c.name)
        @test_throws DEVICE_REFUSED[c.name] device_run(to, c.op, c.args)
        return nothing
    elseif haskey(HOST_FIXTURES, c.name)
        @test_throws HOST_FIXTURES[c.name] device_run(to, c.op, c.args)
        return nothing
    end
    rtol = c.single ? REGISTRY.FLOAT32_RTOL : REGISTRY.RULE_RTOL
    run = device_run(to, c.op, c.args; rtol)
    @test run.values
    @test run.arrays
    @test run.rule == !(c.name in DEVICE_PLAIN)
    run.rule && @test run.cotangents
    c.op isa CR.Recurrence || return nothing
    parts = resumed_run(moved(to, c.op), adapt(to, c.args))
    @test on_device(to, parts.state)
    @test agree(parts.state, resumed_run(c.op, c.args).state; rtol)
    @test resumes(parts; rtol = c.single ? 1.0e-4 : 1.0e-10)
    @test agree(parts.whole, first(CR._run_forward(c.op, c.args...)); rtol)
    return nothing
end
