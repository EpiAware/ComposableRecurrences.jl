# Times one pass of the particle filtering page's filter on the host and on
# an NVIDIA GPU, after the checks in `particle_filter.jl`. From the
# repository root:
#
#   julia --project=test/cuda --startup-file=no test/cuda/particle_filter_timings.jl
include(joinpath(@__DIR__, "particle_filter.jl"))

# The baseline for the timings: the weights go to the host each day and the
# ancestors come back.
on_host(w) = systematic(Array(w))

function ms(f; runs = 5)
    f()
    CUDA.synchronize()
    best = Inf
    for _ in 1:runs
        t0 = time_ns()
        f()
        CUDA.synchronize()
        best = min(best, (time_ns() - t0) / 1.0e6)
    end
    return round(best; sigdigits = 3)
end

function timings()
    println(
        "\n| P | host | GPU, resampling on the host |",
        " GPU Float64 | GPU Float32 |"
    )
    println("|--:|--:|--:|--:|--:|")
    for P in (1_000, 10_000, 100_000, 1_000_000)
        cpu = if P > 100_000
            "–"
        else
            r, θ, h = host(P)
            ms(() -> batched_filter(r, θ, cases, h); runs = 2)
        end
        r, θ, h = on_gpu(P, Float64)
        via_host = ms(() -> batched_filter(r, θ, cases, h; resample = on_host))
        g64 = ms(() -> batched_filter(r, θ, cases, h))
        r, θ, h = on_gpu(P, Float32)
        g32 = ms(() -> batched_filter(r, θ, cases, h))
        println("| $P | $cpu | $via_host | $g64 | $g32 |")
        flush(stdout)
    end
    return nothing
end
timings()

println("\nCUDA.@profile of one pass at P = 100,000, Float32:")
r, θ, h = on_gpu(100_000, Float32)
batched_filter(r, θ, cases, h)
display(CUDA.@profile batched_filter(r, θ, cases, h))
