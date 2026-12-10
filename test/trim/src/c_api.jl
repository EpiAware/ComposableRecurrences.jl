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

Base.@ccallable function cr_trim_coupled_step(
        out_ptr::Ptr{Float64},
        state_out_ptr::Ptr{Float64},
        gi_ptr::Ptr{Float64},
        n_gi::Cint,
        coupling_ptr::Ptr{Float64},
        pop_ptr::Ptr{Float64},
        r_ptr::Ptr{Float64},
        history_ptr::Ptr{Float64},
        n_history::Cint,
        state_in_ptr::Ptr{Float64},
        start_time::Cint,
        n_strata::Cint,
        n_times::Cint
    )::Cint
    S, L, H = Int(n_strata), Int(n_gi), Int(n_history)
    start_t, T = Int(start_time), Int(n_times)
    (S <= 0 || L <= 0 || start_t <= 0 || T <= 0) && return Cint(1)
    stop_t = start_t + T - 1

    out = unsafe_wrap(Array, out_ptr, (S, T))
    gi = unsafe_wrap(Array, gi_ptr, L)
    K = unsafe_wrap(Array, coupling_ptr, (S, S))
    pop = unsafe_wrap(Array, pop_ptr, S)
    R = unsafe_wrap(Array, r_ptr, (S, stop_t))

    r = Recurrence(gi; coupling = K, modifiers = (Depletion(PerStratum(pop)),))
    if state_in_ptr == C_NULL
        (history_ptr == C_NULL || H <= 0) && return Cint(1)
        seed = unsafe_wrap(Array, history_ptr, (S, H))
        res = r(R; history = seed, start = start_t, stop = stop_t, record = Resume())
    else
        tmpl = r(
            1.0; history = zeros(Float64, S, 0), start = start_t,
            stop = start_t - 1, record = Resume()
        )
        buf = copy(unsafe_wrap(Array, state_in_ptr, length(tmpl.state)))
        st = State(tmpl.state, buf; t = start_t)
        res = advance!(r, st, R; stop = stop_t)
    end
    copyto!(out, res.y)
    if state_out_ptr != C_NULL
        flat = vec(res.state)
        copyto!(unsafe_wrap(Array, state_out_ptr, length(flat)), flat)
    end
    return Cint(0)
end
