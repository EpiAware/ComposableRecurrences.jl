@testitem "window_sums: values against a direct sum" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    # A direct sum over each window, as BVD's `bin_increments` takes it.
    function direct(x, ends)
        n = length(x)
        out = zeros(eltype(x), length(ends))
        prev = 0
        for (v, e) in enumerate(ends)
            hi, lo = clamp(e, 0, n), clamp(prev, 0, n)
            out[v] = hi > lo ? sum(x[(lo + 1):hi]) : zero(eltype(x))
            prev = hi
        end
        return out
    end
    x = [0.5 + 0.1 * t for t in 1:12]
    # Ascending ends; a repeated end (an empty window); an end at 0 and past
    # the series; one that goes back, which empties its window and starts the
    # next after it; and no windows.
    for ends in (
            [3, 7, 12], [3, 7, 7, 10], [0, 4, 20], [6, 4, 9], [12], Int[],
            collect(1:12),
        )
        @test CR.window_sums(x, ends) ≈ direct(x, ends)
    end
    @test CR.window_sums(x, Int[]) == Float64[]
    # Literal sums, independent of `direct`: an end at 0 and past the series,
    # and an end that goes back.
    @test CR.window_sums(x, [2, 5, 5, 8]) ≈ [1.3, 2.7, 0.0, 3.6]
    @test CR.window_sums(x, [0, 4, 20]) ≈ [0.0, 3.0, 10.8]
    @test CR.window_sums(x, [6, 4, 9]) ≈ [5.1, 0.0, 6.0]
    # A matrix sums each series: along the rows by default, down the columns
    # with `dims = 1`.
    X = [sin(p + t) + 2.0 for p in 1:3, t in 1:12]
    ends = [3, 7, 7, 10, 15]
    rows = CR.window_sums(X, ends)
    @test size(rows) == (3, length(ends))
    @test all(rows[p, :] ≈ direct(X[p, :], ends) for p in 1:3)
    @test CR.window_sums(permutedims(X), ends; dims = 1) ≈ permutedims(rows)
    @test CR.window_sums(X, ends; dims = 2) == rows
    # Integer series stay integer.
    @test CR.window_sums(1:6, [2, 6]) == [3, 18]
    @test_throws ArgumentError CR.window_sums(x, ends; dims = 2)
    @test_throws ArgumentError CR.window_sums(X, ends; dims = 3)
    @inferred CR.window_sums(x, ends)
    @inferred CR.window_sums(X, ends)
    @inferred CR.window_sums(X, ends; dims = 1)
end

@testitem "window_sums: the rule's pullback against a Jacobian" setup = [
    PullbackChecks, ReferenceAD,
] begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    (; rule_vjp, reference_vjp) = PullbackChecks
    X = [sin(p + t) + 2.0 for p in 1:3, t in 1:12]
    ends = [0, 3, 7, 7, 10, 15]
    for (x, dims) in ((X, 2), (permutedims(X), 1), (X[1, :], 1))
        op = CR._WindowSums(ends, size(x, dims), dims)
        @test CR.uses_adjoint(op, CR.Run())
        ȳ = reshape(sin.(1:length(op(x))) .+ 0.0, size(op(x)))
        ref = reference_vjp(ReferenceAD.jacobian, op, (x,), ȳ)
        @test rule_vjp(op, (x,), ȳ) ≈ ref
    end
end

@testitem "window_sums: windows by first and last time against a direct sum" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    # A direct sum over each window's times within the series.
    function direct(x, starts, stops)
        n = length(x)
        return [
            sum(x[max(a, 1):min(b, n)]; init = zero(eltype(x)))
                for (a, b) in zip(starts, stops)
        ]
    end
    x = [0.5 + 0.1 * t for t in 1:12]
    # A gap; two windows that share times; one that starts before the series
    # and one past it; a stop before its start (an empty window); a single
    # time; and no windows.
    for (starts, stops) in (
            ([1, 4, 9], [2, 7, 12]), ([1, 3, 5], [6, 8, 12]),
            ([0, 10], [3, 20]), ([5, 2], [4, 2]), ([7], [7]), (Int[], Int[]),
        )
        @test CR.window_sums(x, starts, stops) ≈ direct(x, starts, stops)
    end
    # Literal sums, independent of `direct`.
    @test CR.window_sums(x, [1, 4, 5], [2, 5, 7]) ≈ [1.3, 1.9, 3.3]
    # Consecutive windows give the sums of the form with ends only.
    @test CR.window_sums(x, [1, 4, 8], [3, 7, 12]) ≈
        CR.window_sums(x, [3, 7, 12])
    # A matrix sums each series: along the rows by default, down the columns
    # with `dims = 1`.
    X = [sin(p + t) + 2.0 for p in 1:3, t in 1:12]
    starts, stops = [1, 3, 9, 0, 11], [4, 6, 8, 2, 15]
    rows = CR.window_sums(X, starts, stops)
    @test size(rows) == (3, length(starts))
    @test all(rows[p, :] ≈ direct(X[p, :], starts, stops) for p in 1:3)
    @test CR.window_sums(permutedims(X), starts, stops; dims = 1) ≈
        permutedims(rows)
    @test CR.window_sums(1:6, [1, 3], [4, 6]) == [10, 18]
    @test_throws ArgumentError CR.window_sums(x, [1, 2], [3])
    @test_throws ArgumentError CR.window_sums(X, starts, stops; dims = 3)
    @inferred CR.window_sums(x, starts, stops)
    @inferred CR.window_sums(X, starts, stops; dims = 1)
end

@testitem "window_sums: the rule's pullback over overlapping windows against a Jacobian" setup = [
    PullbackChecks, ReferenceAD,
] begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    (; rule_vjp, reference_vjp) = PullbackChecks
    X = [sin(p + t) + 2.0 for p in 1:3, t in 1:12]
    starts, stops = [1, 3, 9, 0, 11, 6], [4, 6, 8, 2, 15, 6]
    for (x, dims) in ((X, 2), (permutedims(X), 1), (X[1, :], 1))
        op = CR._WindowSums(stops, size(x, dims), dims, starts)
        @test CR.uses_adjoint(op, CR.Run())
        ȳ = reshape(sin.(1:length(op(x))) .+ 0.0, size(op(x)))
        ref = reference_vjp(ReferenceAD.jacobian, op, (x,), ȳ)
        @test rule_vjp(op, (x,), ȳ) ≈ ref
    end
end

@testitem "JLArrays: the rule passes of window sums by first and last time match the CPU" setup = [DeviceRules] begin
    # A gap, windows that share times, one before the series, an empty one
    # and one past the series.
    starts, stops = [1, 3, 9, 0, 11, 6], [4, 6, 8, 2, 40, 6]
    X = inputs(4)
    @testset "$name" for (name, (x, dims)) in (
            "a vector" => (X[2, :], 1), "a matrix, time last" => (X, 2),
            "a matrix, time first" => (permutedims(X), 1),
        )
        op = CR._WindowSums(stops, size(x, dims), dims, starts)
        x1 = JLArray(x)
        @test (@inferred CR._route_val(op, x1)) === Val(:rule)
        y0, c0 = CR._run_forward(op, x)
        y1, c1 = CR._run_forward(op, x1)
        @test y1 isa JLArray
        @test Array(y1) ≈ y0
        @test Array(CR.window_sums(x1, starts, stops; dims)) ≈ y0
        # The pullback adds into the inputs' cotangent, each time once for
        # every window it falls in.
        Ȳ = cotangent_like(y0)
        x̄0 = ones(size(x))
        x̄1 = JLArray(x̄0)
        CR._run_pullback!((; piece = nothing, y = Ȳ, args = (x̄0,)), op, c0)
        CR._run_pullback!(
            (; piece = nothing, y = JLArray(Ȳ), args = (x̄1,)), op, c1
        )
        @test Array(x̄1) ≈ x̄0
    end
end

@testitem "window_sums: non-finite values outside a window do not taint finite windows" begin
    using ComposableRecurrences
    CR = ComposableRecurrences
    x = [1.0, Inf, 2.0, -Inf, 3.0, NaN, 4.0]
    @test isequal(
        CR.window_sums(x, [1, 3, 5, 7], [1, 3, 5, 7]),
        [1.0, 2.0, 3.0, 4.0]
    )
    @test isequal(
        CR.window_sums(x, [1, 2, 3, 4], [1, 2, 3, 4]),
        [1.0, Inf, 2.0, -Inf]
    )
    X = [1.0 Inf 2.0 3.0; 4.0 5.0 NaN 6.0]
    @test isequal(CR.window_sums(X, [1, 3], [1, 4]), [1.0 5.0; 4.0 NaN])
    @test isequal(
        CR.window_sums(permutedims(X), [1, 3], [1, 4]; dims = 1),
        permutedims([1.0 5.0; 4.0 NaN])
    )
    # Non-finite cotangents in one window do not taint other times' cotangents.
    op = CR._WindowSums([1, 3], 4, 1, [1, 3])
    x̄ = zeros(4)
    CR._window_sums_back!(x̄, op, CR._windows(op), [Inf, 2.0])
    @test isequal(x̄, [Inf, 0.0, 2.0, 0.0])
    X̄ = zeros(2, 4)
    op2 = CR._WindowSums([1, 3], 4, 2, [1, 3])
    CR._window_sums_back!(X̄, op2, CR._windows(op2), [Inf 2.0; 3.0 NaN])
    @test isequal(X̄, [Inf 0.0 2.0 0.0; 3.0 0.0 NaN 0.0])
end

@testitem "window_sums: a small window after a large value keeps its digits" begin
    using ComposableRecurrences
    using ComposableRecurrences: window_sums
    CR = ComposableRecurrences
    for T in (Float32, Float64), big in (T(1) / eps(T), T(1.0e30))
        # Windows that follow one another, and windows that overlap.
        x = T[big, 1, 2, 3, 4, 5]
        starts = repeat([2, 3, 2]; inner = 2)
        stops = repeat([6, 5, 4]; inner = 2)
        for (y, ends) in (
                (window_sums(x, [1, 4, 6]), T[big, 6, 9]),
                (window_sums(x, starts, stops), repeat(T[15, 9, 6]; inner = 2)),
            )
            @test y == ends
        end
        X = permutedims(hcat(x, reverse(x)))
        @test window_sums(X, starts, stops)[1, :] ==
            window_sums(x, starts, stops)
        @test window_sums(permutedims(X), starts, stops; dims = 1) ==
            permutedims(window_sums(X, starts, stops))
        # The cotangent of a large window leaves none behind it.
        op = CR._WindowSums([2, 4, 6, 6, 6], 6, 1, [1, 3, 3, 4, 5])
        x̄ = zeros(T, 6)
        CR._window_sums_back!(x̄, op, CR._windows(op), T[big, 1, 2, 3, 4])
        @test x̄ == T[big, big, 3, 6, 9, 9]
    end
end

@testitem "Windows: a kernel over more times than the inputs needs stop" begin
    using ComposableRecurrences
    const CR = ComposableRecurrences
    P = CR.Primary()
    K, n = [0.01 * (l + t) for l in 1:2, t in 1:10], 7
    x, add, seed = ones(n), fill(0.5, n), ones(2)
    level = TimeVarying(fill(0.5, 10), P)
    hazard = CR.Survival(CR.Derived(*, [0.1, 0.2], level))
    kernels = (
        TimeVarying(K), TimeVarying(K, P),
        TimeVarying(PerStratum(reshape(K, 1, 2, 10))),
        TimeVarying([K[:, t] for t in 1:10]),
        CR.Lags([1, 3], TimeVarying(K)), TimeVarying(hazard, P),
    )
    for kernel in kernels
        c, r = Convolution(kernel), Recurrence(kernel)
        history, start = ones(CR.nlags(r)), CR.nlags(r) + 1
        calls = (
            (; kw...) -> c(x; kw...),
            (; kw...) -> CR.contributions(c, x; kw...),
            (; kw...) -> transpose(c)(x; kw...),
            (; kw...) -> r(x; history, start, kw...),
            (; kw...) -> r(; add, history, start, kw...),
        )
        for call in calls
            @test_throws "covers 10 times but the inputs cover 7" call()
            @test size(call(; stop = n))[end] in (n, n - start + 1)
        end
    end

    # A pair's kernels, a shared row, a same-day weight and a reversed call.
    history = ones(2, 2)
    pair = [1.0 0.2; 0.3 1.0]
    rows = TimeVarying(PerStratum(reshape(K, 1, 2, 10)))
    for r in (
            Recurrence(Pairwise(pair => TimeVarying(K), pair => [0.2, 0.1])),
            Recurrence(CR.Gather(rows, [1, 1]); coupling = pair),
            Recurrence(TimeVarying(K); same_day = 0.1, coupling = pair),
        )
        @test_throws "pass inputs over all 10 times, or stop" r(x; history)
        @test size(r(x; history, stop = n)) == (2, n)
    end
    back = reverse(Recurrence(TimeVarying(K, P)))
    @test_throws "the kernel covers 10 times" back(x; add)
    @test length(back(x; add, stop = n)) == n

    # Kernels that end with the inputs, hold their last value, or cover the
    # tail of a transposed series.
    @test length(Convolution(TimeVarying(K))(ones(10))) == 10
    steps = TimeVarying([1 => [0.6, 0.4], 9 => [0.5, 0.5]])
    @test length(Convolution(steps)(x)) == n
    for ix in (CR.Secondary(), P)
        ct = transpose(Convolution(TimeVarying(K, ix)))
        @test length(ct(x; tail = ones(3))) == n
    end
    # A computed kernel's terms run past the inputs when `stop` does.
    computed = Convolution(TimeVarying(hazard, P))
    @test size(CR.contributions(computed, x; stop = 10), 2) == 10
end

@testitem "Windows: a gain or add as long as the output is told how it is read" begin
    using ComposableRecurrences
    c, x = Convolution([0.5, 0.5]), collect(1.0:10.0)
    part = fill(2.0, 7)
    @test_throws "or apply it to the output, `gain .* c(x; start = 4)`" c(
        x; start = 4, gain = part
    )
    @test_throws "pad the first 3" c(x; start = 4, add = part)
    @test_throws "the call runs to 8" c(x; start = 4, stop = 8, gain = ones(5))
    @test_throws "the call runs to 10" c(
        [x x]'; start = 4, gain = [part part]'
    )
    # Any other length keeps its own error, and one by time is read as before.
    @test_throws "pass stop" c(x; start = 4, gain = ones(8))
    @test c(x; start = 4, gain = [zeros(3); part]) == part .* c(x; start = 4)
end
