# C-callable entrypoints exported when `TrimApp` is built with
# `juliac --output-lib ... --compile-ccallable --trim=safe`. All array inputs
# and outputs live in caller-allocated memory wrapped without taking GC
# ownership.

Base.@ccallable function cr_trim_renewal_reports(
        infections_ptr::Ptr{Float64},
        reports_ptr::Ptr{Float64},
        gi_ptr::Ptr{Float64},
        n_gi::Cint,
        delay_ptr::Ptr{Float64},
        n_delay::Cint,
        r_ptr::Ptr{Float64},
        n_times::Cint,
        history_ptr::Ptr{Float64},
        n_history::Cint,
        pop::Float64,
        ascertainment::Float64
    )::Cint
    (n_gi <= 0 || n_delay <= 0 || n_times <= 0 || n_history <= 0) &&
        return Cint(1)
    infections_out = unsafe_wrap(Array, infections_ptr, Int(n_times))
    reports_out = unsafe_wrap(Array, reports_ptr, Int(n_times))
    gi = unsafe_wrap(Array, gi_ptr, Int(n_gi))
    delay_pmf = unsafe_wrap(Array, delay_ptr, Int(n_delay))
    R = unsafe_wrap(Array, r_ptr, Int(n_times))
    history = unsafe_wrap(Array, history_ptr, Int(n_history))

    renewal_op = Recurrence(gi; modifiers = (Depletion(pop),))
    delay_op = Convolution(delay_pmf)
    inf = renewal_op(R; history)
    rep = delay_op(inf; gain = ascertainment, history)
    copyto!(infections_out, inf)
    copyto!(reports_out, rep)
    return Cint(0)
end

Base.@ccallable function cr_trim_coupled_resume(
        out_part1_ptr::Ptr{Float64},
        out_part2_ptr::Ptr{Float64},
        gi_ptr::Ptr{Float64},
        n_gi::Cint,
        coupling_ptr::Ptr{Float64},
        pop_ptr::Ptr{Float64},
        r_ptr::Ptr{Float64},
        history_ptr::Ptr{Float64},
        n_strata::Cint,
        n_history::Cint,
        n_split::Cint,
        n_total::Cint
    )::Cint
    S, L, H = Int(n_strata), Int(n_gi), Int(n_history)
    T1, T2 = Int(n_split), Int(n_total)
    (S <= 0 || L <= 0 || H <= 0 || T1 <= 0 || T2 <= T1) && return Cint(1)

    out1 = unsafe_wrap(Array, out_part1_ptr, (S, T1))
    out2 = unsafe_wrap(Array, out_part2_ptr, (S, T2 - T1))
    gi = unsafe_wrap(Array, gi_ptr, L)
    K = unsafe_wrap(Array, coupling_ptr, (S, S))
    pop = unsafe_wrap(Array, pop_ptr, S)
    R = unsafe_wrap(Array, r_ptr, (S, T2))
    seed = unsafe_wrap(Array, history_ptr, (S, H))

    r = Recurrence(gi; coupling = K, modifiers = (Depletion(PerStratum(pop)),))
    first_half = r(R; history = seed, stop = T1, record = Resume())
    flat_state = vec(first_half.state)
    resumed_state = State(first_half.state, flat_state)
    second_half = advance!(r, resumed_state, R; stop = T2)
    copyto!(out1, first_half.y)
    copyto!(out2, second_half.y)
    return Cint(0)
end
