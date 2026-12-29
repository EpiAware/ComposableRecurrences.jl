# The README model and its parts one at a time, for one series and for
# strata, so their first call does not compile; the AD extensions get no
# workload. Left out of coverage: precompile time only.
# COV_EXCL_START
@setup_workload begin
    g = [0.5, 0.3, 0.2]
    K = [0.9 0.1; 0.2 0.8]
    series = (fill(1.1, 8), ones(3), Depletion(100.0))
    strata = (fill(1.1, 2, 8), ones(2, 3), Depletion(PerStratum([100.0, 50.0])))
    @compile_workload begin
        for (R, history, pool) in (series, strata)
            y = Recurrence(g)(R; history)
            Recurrence(g; modifiers = pool)(R; history)
            Convolution(g)(y)
            Convolution(g)(y; gain = 0.4)
            Convolution(g)(y; gain = 0.4, history)
        end
        growth(Recurrence(g), 1.1)
        Recurrence([1.0])(1.0; history = [0.0], add = ones(8))
        R, history, pool = strata
        Recurrence(g; coupling = K)(R; history)
        Recurrence(g; coupling = K, modifiers = pool)(R; history)
    end
end
# COV_EXCL_STOP
