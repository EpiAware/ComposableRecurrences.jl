# The checks the registry's calls are put through, and what each call is
# expected to do on a device. Included by the unit tests (JLArrays) and the
# device jobs (`test/device/registry.jl`). Needs `rule.jl` and `device.jl`.
using ADFixtures: ADFixtures
using Test

# The scenario a call belongs to.
scenario(name) = first(split(name, " (call "))
# The scenarios that take plain AD by design, on every backend.
const PLAIN = ADFixtures.backend_plain_scenarios()["Enzyme reverse"]

# On a device these calls run forward and take plain AD: the rule's
# reverse pass of a returned state, of lag contributions and of a
# sparse route reads on the host.
const DEVICE_PLAIN = Set(
    [
        "Recurrence returning its state",
        "Recurrence returning its state after its seed",
        "Convolution lag contributions",
        "Convolution lag contributions by input time",
        "Convolution lag contributions of a kernel from a calendar hazard (call 2)",
        "Recurrence routes, dense and sparse",
        "Recurrence routes in a buffer deeper than the kernels",
    ]
)
# These refuse a device, when they are moved or when they run, each
# with the message that says what to do instead.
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
# The fixtures' user types here are written for host arrays: they hold
# arrays with no rule to move them, or index them one entry at a time.
# A user type runs on a device by its own `Adapt` rule and broadcasts,
# which `test/unit/pure_step.jl` checks.
const HOST_FIXTURES = Set(
    [
        "Recurrence blockwise modifier without a pullback",
        "Recurrence checked at the call",
        "Recurrence modifier with a vector field read by time",
        "Recurrence per-stratum modifier without a pullback",
        "Recurrence pointwise modifier with an Init without a pullback",
        "Recurrence user coupling holding a matrix",
        "Recurrence whole-step modifier branching at a tie (occupancy)",
        "Recurrence whole-step modifier branching at a tie over five steps (occupancy)",
        "Recurrence whole-step modifier declared linear",
        "Recurrence whole-step modifier holding a vector",
        "Recurrence whole-step modifier reading a vector by time",
        "Recurrence routes with a user coupling without a pullback",
        "Recurrence user coupling across 30 strata",
        "Recurrence user coupling without a pullback",
        "Recurrence user traces on groups and over the whole step",
        "Recurrence whole-step modifier without a pullback",
    ]
)

# The rule's reverse pass of the call against ForwardDiff, or that the
# call takes plain AD where its scenario does by design.
function test_rule(c)
    rule = takes_rule(c.op, c.args)
    @test rule == !(scenario(c.name) in PLAIN)
    rule || return nothing
    rtol = c.single ? ADFixtures.FLOAT32_RTOL : ADFixtures.RULE_RTOL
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
    elseif c.name in HOST_FIXTURES
        @test_throws Exception device_run(to, c.op, c.args)
        return nothing
    end
    rtol = c.single ? ADFixtures.FLOAT32_RTOL : ADFixtures.RULE_RTOL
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
