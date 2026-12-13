# Negative Binomial SMC and SMC2 inference engine compiled into
# `libcomposablerecurrences` via `JuliaC --trim=safe`. Every helper uses concrete
# types with preallocated buffers and direct `ComposableRecurrences` stepping.

const CR_PROPOSAL_RW_COV = Int32(0)
const CR_PROPOSAL_INDEPENDENT = Int32(1)
const CR_PROPOSAL_RW_DIAG = Int32(2)

# == C ABI v2 structs (exact field-for-field match with composablerecurrences.h) ==

struct CSmcSpec
    gi_kernel::Ptr{CKernelDesc}
    coupling::Ptr{CCouplingDesc}
    n_modifiers::Int32
    state_len::Int32
    modifiers::Ptr{CModifierDesc}

    n_strata::Int32
    n_times::Int32
    n_particles::Int32
    n_pre_delay::Int32
    n_delay::Int32
    n_trunc::Int32
    start_time::Int32
    n_init_hist::Int32
    n_delay_tail::Int32
    obs_mode::Int32
    ar_order::Int32
    dow_len::Int32
    start_dow::Int32
    n_nowcast::Int32

    seed::UInt64
    sigma_global::Float64
    sigma_local::Float64
    phi::Ptr{Float64}
    dispersion::Float64
    init_sd::Float64
    ess_thresh::Float64

    obs_cases::Ptr{Float64}
    obs_tri::Ptr{Float64}
    pre_delay_w::Ptr{Float64}
    delay_w::Ptr{Float64}
    trunc_w::Ptr{Float64}
    dow_w::Ptr{Float64}
    rho::Ptr{Float64}
    imports::Ptr{Float64}
    init_hist::Ptr{Float64}
    init_state::Ptr{Float64}
    init_lrt::Ptr{Float64}
    init_dtail::Ptr{Float64}
    mu_log_r::Ptr{Float64}
end

struct CSmcOut
    log_lik::Float64
    keep_tail::Int32
    _pad::Int32
    ess::Ptr{Float64}
    rt_draws::Ptr{Float64}
    inf_draws::Ptr{Float64}
    rep_draws::Ptr{Float64}
    nowcast_draws::Ptr{Float64}
    final_state::Ptr{Float64}
    final_log_rt::Ptr{Float64}
    final_delay_tail::Ptr{Float64}
end

struct CSmc2Spec
    base::CSmcSpec
    max_particles::Int32
    n_param_particles::Int32
    n_rejuvenate::Int32
    proposal_mode::Int32
    estimate_dow::Int32
    _pad::Int32
    min_accept_rate::Float64
    proposal_scale::Float64
    dow_prior_sd::Float64
    prior_lower::Ptr{Float64}
    prior_upper::Ptr{Float64}
    proposal_sd::Ptr{Float64}
    theta_init::Ptr{Float64}
    dow_init::Ptr{Float64}
end

struct CSmc2Out
    pf::CSmcOut
    log_evidence::Float64
    outer_ess::Float64
    accept_rate::Float64
    final_n_particles::Int32
    n_expansions::Int32
    theta_draws::Ptr{Float64}
    param_log_liks::Ptr{Float64}
    dow_draws::Ptr{Float64}
end

# == Deterministic thread-safe PRNG (splitmix64 + xoshiro256**) ==

mutable struct _CrRng
    s1::UInt64
    s2::UInt64
    s3::UInt64
    s4::UInt64
    has_spare::Bool
    spare::Float64
end

@inline function _rotl64(x::UInt64, k::Int)::UInt64
    return (x << k) | (x >>> (64 - k))
end

@inline function _splitmix64(x::UInt64)::Tuple{UInt64, UInt64}
    z = x + 0x9e3779b97f4a7c15
    y = z
    y = (y ⊻ (y >>> 30)) * 0xbf58476d1ce4e5b9
    y = (y ⊻ (y >>> 27)) * 0x94d049bb133111eb
    return y ⊻ (y >>> 31), z
end

function _rng_seed(seed::UInt64)::_CrRng
    st = seed ⊻ 0x6a09e667f3bcc909
    r1, st = _splitmix64(st)
    r2, st = _splitmix64(st)
    r3, st = _splitmix64(st)
    r4, _ = _splitmix64(st)
    return _CrRng(r1, r2, r3, r4, false, 0.0)
end

@inline function _rng_next(rng::_CrRng)::UInt64
    s1, s2, s3, s4 = rng.s1, rng.s2, rng.s3, rng.s4
    res = _rotl64(s2 * 0x0000000000000005, 7) * 0x0000000000000009
    t = s2 << 17
    s3 = s3 ⊻ s1
    s4 = s4 ⊻ s2
    s2 = s2 ⊻ s3
    s1 = s1 ⊻ s4
    s3 = s3 ⊻ t
    s4 = _rotl64(s4, 45)
    rng.s1, rng.s2, rng.s3, rng.s4 = s1, s2, s3, s4
    return res
end

@inline function _rng_unif(rng::_CrRng)::Float64
    return (Float64(_rng_next(rng) >>> 12) + 0.5) * 0x1p-52
end

function _rng_norm(rng::_CrRng)::Float64
    if rng.has_spare
        rng.has_spare = false
        return rng.spare
    end
    u1 = _rng_unif(rng)
    u1 = u1 < 1.0e-300 ? 1.0e-300 : u1
    u2 = _rng_unif(rng)
    r = sqrt(-2.0 * log(u1))
    ang = 2.0 * Float64(pi) * u2
    rng.spare = r * sin(ang)
    rng.has_spare = true
    return r * cos(ang)
end

function _rng_gamma(rng::_CrRng, shape::Float64, scale::Float64)::Float64
    (!(shape > 0.0) || !(scale > 0.0) || !isfinite(shape) || !isfinite(scale)) &&
        return 0.0
    if shape < 1.0
        g = _rng_gamma(rng, shape + 1.0, scale)
        u = _rng_unif(rng)
        return g * (u^(1.0 / shape))
    end
    d = shape - 1.0 / 3.0
    c = 1.0 / sqrt(9.0 * d)
    while true
        x = _rng_norm(rng)
        v = 1.0 + c * x
        v <= 0.0 && continue
        v = v * v * v
        u = _rng_unif(rng)
        x2 = x * x
        if u < 1.0 - 0.0331 * x2 * x2
            return d * v * scale
        end
        if log(u) < 0.5 * x2 + d * (1.0 - v + log(v))
            return d * v * scale
        end
    end
    return
end

function _rng_poisson(rng::_CrRng, mu::Float64)::Float64
    (!(mu > 0.0) || !isfinite(mu)) && return 0.0
    if mu < 30.0
        lim = exp(-mu)
        k = 0.0
        p = 1.0
        while p > lim
            k += 1.0
            p *= _rng_unif(rng)
        end
        return max(0.0, k - 1.0)
    end
    if mu >= 1.0e9
        return max(0.0, floor(mu + sqrt(mu) * _rng_norm(rng) + 0.5))
    end
    # Atkinson (1979) rejection generator for 30 <= mu < 1e9
    c = 0.767 - 3.36 / mu
    beta = Float64(pi) / sqrt(3.0 * mu)
    alpha = beta * mu
    k_c = log(c) - mu - log(beta)
    lmu = log(mu)
    for _ in 1:100000
        u = _rng_unif(rng)
        u >= 1.0 && continue
        x = (alpha - log((1.0 - u) / u)) / beta
        n = floor(x + 0.5)
        n < 0.0 && continue
        v = _rng_unif(rng)
        y = alpha - beta * x
        e_y = exp(y)
        lhs = y + log(v / ((1.0 + e_y) * (1.0 + e_y)))
        lg = _loggamma(n + 1.0)
        rhs = k_c + n * lmu - lg
        lhs <= rhs && return n
    end
    return floor(mu + 0.5)
end

# == Negative Binomial log-PMF and exact Gamma-Poisson sampling ==

function _loggamma(x::Float64)::Float64
    x <= 0.0 && return Inf
    # Lanczos g = 7, n = 9
    c1 = 0.99999999999980993
    c2 = 676.5203681218851
    c3 = -1259.1392167224028
    c4 = 771.32342877765313
    c5 = -176.61502916214059
    c6 = 12.507343278686905
    c7 = -0.13857109526572012
    c8 = 9.9843695780195716e-6
    c9 = 1.5056327351493116e-7
    if x < 0.5
        s = sin(Float64(pi) * x)
        s == 0.0 && return Inf
        return log(Float64(pi) / abs(s)) - _loggamma(1.0 - x)
    end
    z = x - 1.0
    acc = c1 + c2 / (z + 1.0) + c3 / (z + 2.0) + c4 / (z + 3.0) +
        c5 / (z + 4.0) + c6 / (z + 5.0) + c7 / (z + 6.0) +
        c8 / (z + 7.0) + c9 / (z + 8.0)
    t = z + 7.5
    return 0.9189385332046727 + (z + 0.5) * log(t) - t + log(acc)
end

@inline function _nb_logpmf(y::Float64, mu::Float64, disp::Float64)::Float64
    (!(disp > 0.0) || !isfinite(disp)) && return -Inf
    isnan(y) && return 0.0
    (!isfinite(y) || y < 0.0) && return -Inf
    (!isfinite(mu) || mu < 0.0) && return -Inf
    m = mu > 1.0e-12 ? mu : 1.0e-12
    if disp > 1.0e8 * max(1.0, y)
        return y * log(m) - m - _loggamma(y + 1.0) +
            (0.5 * y * (y - 1.0) - m * y + 0.5 * m * m) / disp
    end
    ldp = log(disp + m)
    return _loggamma(y + disp) - _loggamma(disp) - _loggamma(y + 1.0) -
        disp * log1p(m / disp) + y * (log(m) - ldp)
end

@inline function _nb_draw(rng::_CrRng, mu::Float64, disp::Float64)::Float64
    (!(mu > 0.0) || !(disp > 0.0) || !isfinite(mu) || !isfinite(disp)) &&
        return 0.0
    rate = _rng_gamma(rng, disp, mu / disp)
    return _rng_poisson(rng, rate)
end

# == AR(p) Schur-Cohn stability check (allows boundary roots >= 1 - tol) ==

function _ar_is_stable!(
        phi::AbstractVector{Float64},
        a::Vector{Float64},
        b::Vector{Float64},
    )::Bool
    p = length(phi)
    p == 0 && return true
    rho = 1.0 - 1.0e-6
    p == 1 && return isfinite(phi[1]) && abs(phi[1] * rho) < 1.0
    for j in 1:p
        !isfinite(phi[j]) && return false
    end
    # Characteristic polynomial A(z) = 1 - sum_{k=1}^p phi[k] z^k scaled by rho
    # so roots must lie outside |z| = 1 / rho (~ 1 + 1e-6, unit-root boundary).
    rp = rho
    @inbounds for k in 1:p
        a[k] = -phi[k] * rp
        rp *= rho
    end
    for m in p:-1:1
        kappa = @inbounds a[m]
        abs(kappa) >= 1.0 && return false
        m == 1 && break
        denom = 1.0 - kappa * kappa
        denom <= 0.0 && return false
        @inbounds for j in 1:(m - 1)
            b[j] = (a[j] - kappa * a[m - j]) / denom
        end
        @inbounds for j in 1:(m - 1)
            a[j] = b[j]
        end
    end
    return true
end

function _ar_is_stable(phi::AbstractVector{Float64})::Bool
    p = length(phi)
    p <= 1 && return _ar_is_stable!(phi, _EMPTY_VEC, _EMPTY_VEC)
    return _ar_is_stable!(phi, zeros(Float64, p), zeros(Float64, p))
end

# == Cholesky helpers for covariance & independent proposals ==

function _cholesky_lower!(L::Matrix{Float64}, A::Matrix{Float64}, d::Int)::Bool
    jitter = 0.0
    tr_scale = 0.0
    for i in 1:d
        tr_scale += max(0.0, A[i, i])
    end
    tr_scale = tr_scale > 0.0 ? tr_scale / Float64(d) : 1.0
    for attempt in 1:6
        fill!(L, 0.0)
        ok = true
        for j in 1:d
            s = A[j, j] + jitter
            for k in 1:(j - 1)
                s -= L[j, k] * L[j, k]
            end
            if !(s > 0.0) || !isfinite(s)
                ok = false
                break
            end
            L[j, j] = sqrt(s)
            inv_d = 1.0 / L[j, j]
            for i in (j + 1):d
                s2 = A[i, j]
                for k in 1:(j - 1)
                    s2 -= L[i, k] * L[j, k]
                end
                L[i, j] = s2 * inv_d
            end
        end
        ok && return true
        jitter = attempt == 1 ? 1.0e-8 * tr_scale : jitter * 10.0
    end
    return false
end

function _chol_maha2(
        L::Matrix{Float64}, x::AbstractVector{Float64}, mu::AbstractVector{Float64},
        free_idx::Vector{Int}, d::Int, work::Vector{Float64}
    )::Float64
    m2 = 0.0
    for i in 1:d
        s = x[free_idx[i]] - mu[i]
        for k in 1:(i - 1)
            s -= L[i, k] * work[k]
        end
        wi = s / L[i, i]
        work[i] = wi
        m2 += wi * wi
    end
    return m2
end

# == Softmax map from W - 1 unconstrained zero-sum log-effects to mean-1 DOW ==

function _dow_from_z!(
        w_out::AbstractVector{Float64}, z::AbstractVector{Float64}, W::Int
    )::Nothing
    s = 0.0
    max_v = 0.0
    for j in 1:(W - 1)
        zj = z[j]
        s += zj
        if zj > max_v
            max_v = zj
        end
    end
    zW = -s
    if zW > max_v
        max_v = zW
    end
    expsum = 0.0
    for j in 1:(W - 1)
        ev = exp(z[j] - max_v)
        w_out[j] = ev
        expsum += ev
    end
    evW = exp(zW - max_v)
    w_out[W] = evW
    expsum += evW
    scale = Float64(W) / expsum
    for j in 1:W
        w_out[j] *= scale
    end
    return nothing
end

function _dow_prior_logpdf(
        z::AbstractVector{Float64}, W::Int, prior_sd::Float64
    )::Float64
    (!(prior_sd > 0.0) || !isfinite(prior_sd)) && return -Inf
    inv_v = 0.5 / (prior_sd * prior_sd)
    s = 0.0
    sq = 0.0
    for j in 1:(W - 1)
        zj = z[j]
        !isfinite(zj) && return -Inf
        s += zj
        sq += zj * zj
    end
    zW = -s
    sq += zW * zW
    return -inv_v * sq
end

# == Systematic resampling ==

function _systematic_resample!(
        anc::Vector{Int}, P::Int, w::Vector{Float64}, rng::_CrRng
    )::Nothing
    u0 = _rng_unif(rng) / Float64(P)
    csum = w[1]
    j = 1
    inv_p = 1.0 / Float64(P)
    @inbounds for i in 1:P
        u = u0 + Float64(i - 1) * inv_p
        while u > csum && j < P
            j += 1
            csum += w[j]
        end
        anc[i] = j
    end
    return nothing
end

# == Delay composition exported C function ==

Base.@ccallable function cr_compose_delays(
        out_ptr::Ptr{Float64},
        delays_ptr::Ptr{Float64},
        lens_ptr::Ptr{Int32},
        n_delays::Int32,
        n_strata::Int32
    )::Int32
    (out_ptr == C_NULL || delays_ptr == C_NULL || lens_ptr == C_NULL) &&
        return CR_ERR_NULL_PTR
    K = Int(n_delays)
    S = Int(n_strata)
    (K < 1 || S < 1) && return CR_ERR_INVALID_DIM
    try
        lens = unsafe_wrap(Array, lens_ptr, K)
        tot_in = 0
        out_len = 1 - K
        for idx in 1:K
            li = Int(lens[idx])
            li < 1 && return CR_ERR_INVALID_DIM
            tot_in += li
            out_len += li
        end
        out = unsafe_wrap(Array, out_ptr, (S, out_len))
        in_flat = unsafe_wrap(Array, delays_ptr, S * tot_in)
        cur = zeros(Float64, S, out_len)
        nxt = zeros(Float64, S, out_len)

        l1 = Int(lens[1])
        first_mat = reshape(view(in_flat, 1:(S * l1)), S, l1)
        for s in 1:S
            rsum = 0.0
            for j in 1:l1
                v = first_mat[s, j]
                (!isfinite(v) || v < 0.0) && return CR_ERR_INVALID_ARG
                cur[s, j] = v
                rsum += v
            end
            rsum <= 0.0 && return CR_ERR_INVALID_ARG
            inv_s = 1.0 / rsum
            for j in 1:l1
                cur[s, j] *= inv_s
            end
        end

        cur_len = l1
        offset = S * l1
        for k_idx in 2:K
            lk = Int(lens[k_idx])
            mat_k = reshape(view(in_flat, (offset + 1):(offset + S * lk)), S, lk)
            new_len = cur_len + lk - 1
            for s in 1:S
                for j in 1:new_len
                    nxt[s, j] = 0.0
                end
                rsum = 0.0
                for j in 1:lk
                    v = mat_k[s, j]
                    (!isfinite(v) || v < 0.0) && return CR_ERR_INVALID_ARG
                    rsum += v
                end
                rsum <= 0.0 && return CR_ERR_INVALID_ARG
                inv_s = 1.0 / rsum
                for a in 1:cur_len
                    ca = cur[s, a]
                    for b in 1:lk
                        nxt[s, a + b - 1] += ca * (mat_k[s, b] * inv_s)
                    end
                end
            end
            for s in 1:S, j in 1:new_len
                cur[s, j] = nxt[s, j]
            end
            cur_len = new_len
            offset += S * lk
        end

        for s in 1:S
            rsum = 0.0
            for j in 1:out_len
                rsum += cur[s, j]
            end
            rsum <= 0.0 && return CR_ERR_INVALID_ARG
            inv_s = 1.0 / rsum
            for j in 1:out_len
                out[s, j] = cur[s, j] * inv_s
            end
        end
        return CR_OK
    catch
        return CR_ERR_RUNTIME
    end
end

# == Preallocated particle-filter spec & workspace ==

struct _PfStaticData
    S::Int
    T::Int
    P_init::Int
    L_pre::Int
    L_d::Int
    L_eff::Int
    L_trunc::Int
    start_t::Int
    n_init_hist::Int
    tail_len::Int
    roll_len::Int
    obs_mode::Int
    ar_order::Int
    dow_len::Int
    start_dow::Int
    state_len::Int
    ess_thresh::Float64
    obs_cases::Matrix{Float64}
    obs_tri::Array{Float64, 3}
    pre_delay_w::Matrix{Float64}
    delay_w::Matrix{Float64}
    eff_delay_w::Matrix{Float64}
    trunc_cum::Vector{Float64}
    dow_w::Vector{Float64}
    rho::Vector{Float64}
    has_imports::Bool
    imports::Matrix{Float64}
    init_hist::Matrix{Float64}
    has_init_state::Bool
    init_state::Matrix{Float64}
    has_init_lrt::Bool
    init_lrt::Array{Float64, 3}
    has_init_dtail::Bool
    init_dtail::Array{Float64, 3}
    mu_log_r::Vector{Float64}
end

mutable struct _PfWork
    state_cur::Matrix{Float64}
    state_tmp::Matrix{Float64}
    lrt_cur::Array{Float64, 3}
    lrt_tmp::Array{Float64, 3}
    rt_step::Matrix{Float64}
    y_step::Matrix{Float64}
    inf_ring::Array{Float64, 3}
    inf_ring_tmp::Array{Float64, 3}
    log_w::Vector{Float64}
    norm_w::Vector{Float64}
    anc_step::Vector{Int}
    # Recording buffers (only allocated of full size when record_out == true)
    y_hist::Array{Float64, 3}
    lrt_hist::Array{Float64, 4}
    anc_mat::Matrix{Int}
    ess_vec::Vector{Float64}
    disp_per_p::Vector{Float64}
    dow_per_p::Matrix{Float64}
    ar_a::Vector{Float64}
    ar_b::Vector{Float64}
end

function _alloc_pf_work(sd::_PfStaticData, P::Int, record_out::Bool)::_PfWork
    S, T = sd.S, sd.T
    st_len = max(1, sd.state_len)
    y_h = record_out ? zeros(Float64, S, T, P) : zeros(Float64, 0, 0, 0)
    l_h = record_out ? zeros(Float64, S, sd.ar_order, T, P) :
        zeros(Float64, 0, 0, 0, 0)
    a_m = record_out ? zeros(Int, P, T) : zeros(Int, 0, 0)
    e_v = record_out ? zeros(Float64, T) : zeros(Float64, 0)
    w_d = max(1, sd.dow_len)
    return _PfWork(
        zeros(Float64, st_len, P),
        zeros(Float64, st_len, P),
        zeros(Float64, S, sd.ar_order, P),
        zeros(Float64, S, sd.ar_order, P),
        zeros(Float64, S, P),
        zeros(Float64, S, P),
        zeros(Float64, S, sd.roll_len, P),
        zeros(Float64, S, sd.roll_len, P),
        zeros(Float64, P),
        zeros(Float64, P),
        zeros(Int, P),
        y_h,
        l_h,
        a_m,
        e_v,
        zeros(Float64, P),
        ones(Float64, w_d, P),
        zeros(Float64, sd.ar_order),
        zeros(Float64, sd.ar_order),
    )
end

function _validate_kernel(kd::CKernelDesc, stop_t::Int)::Int32
    Int(kd.n_lags) < 1 && return CR_ERR_INVALID_DIM
    kd.data == C_NULL && return CR_ERR_NULL_PTR
    if kd.kind == CR_KERNEL_FIXED
        return CR_OK
    elseif kd.kind == CR_KERNEL_TIME_SECONDARY || kd.kind == CR_KERNEL_TIME_PRIMARY
        Int(kd.n_times) < stop_t && return CR_ERR_INVALID_DIM
        return CR_OK
    end
    return CR_ERR_INVALID_ARG
end

function _validate_out_ptrs(o::CSmcOut, n_nowcast::Int)::Int32
    n_nowcast < 0 && return CR_ERR_INVALID_DIM
    (
        o.rt_draws == C_NULL || o.inf_draws == C_NULL ||
            o.rep_draws == C_NULL || o.final_log_rt == C_NULL
    ) && return CR_ERR_NULL_PTR
    (n_nowcast > 0 && o.nowcast_draws == C_NULL) && return CR_ERR_NULL_PTR
    return CR_OK
end

function _validate_and_wrap_pf_static(
        sp::CSmcSpec, P_max::Int; est_dow::Bool = false
    )::Tuple{Int32, _PfStaticData}
    S = Int(sp.n_strata)
    T = Int(sp.n_times)
    P = Int(sp.n_particles)
    L_pre = Int(sp.n_pre_delay)
    L_d = Int(sp.n_delay)
    L_tr = Int(sp.n_trunc)
    st_t = Int(sp.start_time)
    n_ih = Int(sp.n_init_hist)
    n_dt = Int(sp.n_delay_tail)
    om = Int(sp.obs_mode)
    arp = Int(sp.ar_order)
    dw = Int(sp.dow_len)
    sdow = Int(sp.start_dow)
    slen = Int(sp.state_len)

    empty_sd = _PfStaticData(
        1, 1, 1, 0, 1, 1, 0, 1, 0, 0, 1, 0, 1, 0, 0, 0, 0.5,
        _EMPTY_MAT, _EMPTY_ARR3, _EMPTY_MAT, _EMPTY_MAT, _EMPTY_MAT,
        _EMPTY_VEC, _EMPTY_VEC, _EMPTY_VEC, false, _EMPTY_MAT, _EMPTY_MAT,
        false, _EMPTY_MAT, false, _EMPTY_ARR3, false, _EMPTY_ARR3, _EMPTY_VEC
    )

    (
        S < 1 || T < 1 || P < 1 || P_max < P || L_pre < 0 || L_d < 1 ||
            L_tr < 0 || st_t < 1 || n_ih < 0 || n_dt < 0 || arp < 1 || slen < 0 ||
            Int(sp.n_nowcast) < 0 || (om != 0 && om != 1) || (dw != 0 && dw < 2)
    ) && return CR_ERR_INVALID_DIM, empty_sd
    !(0.0 < sp.ess_thresh <= 1.0) && return CR_ERR_INVALID_ARG, empty_sd
    (om == 1 && L_tr > 0) && return CR_ERR_INVALID_ARG, empty_sd
    (
        sp.gi_kernel == C_NULL || sp.delay_w == C_NULL || sp.rho == C_NULL ||
            sp.mu_log_r == C_NULL
    ) && return CR_ERR_NULL_PTR, empty_sd
    (L_pre > 0 && sp.pre_delay_w == C_NULL) && return CR_ERR_NULL_PTR, empty_sd
    (L_tr > 0 && sp.trunc_w == C_NULL) && return CR_ERR_NULL_PTR, empty_sd
    (om == 0 && sp.obs_cases == C_NULL) && return CR_ERR_NULL_PTR, empty_sd
    (om == 1 && sp.obs_tri == C_NULL) && return CR_ERR_NULL_PTR, empty_sd
    (n_ih > 0 && sp.init_hist == C_NULL) && return CR_ERR_NULL_PTR, empty_sd
    (n_ih == 0 && sp.init_hist != C_NULL) && return CR_ERR_INVALID_DIM, empty_sd
    (sp.init_dtail != C_NULL && n_dt < 1) && return CR_ERR_INVALID_DIM, empty_sd
    (sp.init_state != C_NULL && slen < 1) && return CR_ERR_INVALID_DIM, empty_sd
    (dw >= 2 && !est_dow && sp.dow_w == C_NULL) &&
        return CR_ERR_NULL_PTR, empty_sd

    if dw > 0
        (sdow < 0 || sdow >= dw) && return CR_ERR_INVALID_ARG, empty_sd
    end

    delay_raw = unsafe_wrap(Array, sp.delay_w, (S, L_d))
    delay_w = zeros(Float64, S, L_d)
    for k in 1:S
        rs = 0.0
        for d in 1:L_d
            v = delay_raw[k, d]
            (!isfinite(v) || v < 0.0) && return CR_ERR_INVALID_ARG, empty_sd
            delay_w[k, d] = v
            rs += v
        end
        rs <= 0.0 && return CR_ERR_INVALID_ARG, empty_sd
        inv_rs = 1.0 / rs
        for d in 1:L_d
            delay_w[k, d] *= inv_rs
        end
    end

    pre_delay_w = L_pre > 0 ? zeros(Float64, S, L_pre) : _EMPTY_MAT
    L_eff = L_pre > 0 ? (L_pre + L_d - 1) : L_d
    eff_delay_w = zeros(Float64, S, L_eff)
    if L_pre > 0
        pre_raw = unsafe_wrap(Array, sp.pre_delay_w, (S, L_pre))
        for k in 1:S
            rs = 0.0
            for j in 1:L_pre
                v = pre_raw[k, j]
                (!isfinite(v) || v < 0.0) &&
                    return CR_ERR_INVALID_ARG, empty_sd
                pre_delay_w[k, j] = v
                rs += v
            end
            rs <= 0.0 && return CR_ERR_INVALID_ARG, empty_sd
            inv_rs = 1.0 / rs
            for j in 1:L_pre
                pre_delay_w[k, j] *= inv_rs
            end
            for a in 1:L_pre, b in 1:L_d
                eff_delay_w[k, a + b - 1] += pre_delay_w[k, a] * delay_w[k, b]
            end
        end
    else
        copyto!(eff_delay_w, delay_w)
    end

    trunc_cum = Float64[]
    if L_tr > 0
        tr_raw = unsafe_wrap(Array, sp.trunc_w, L_tr)
        trunc_cum = zeros(Float64, L_tr)
        ts = 0.0
        for j in 1:L_tr
            v = tr_raw[j]
            (!isfinite(v) || v < 0.0) && return CR_ERR_INVALID_ARG, empty_sd
            ts += v
        end
        ts <= 0.0 && return CR_ERR_INVALID_ARG, empty_sd
        acc = 0.0
        for j in 1:L_tr
            acc += tr_raw[j] / ts
            trunc_cum[j] = min(1.0, acc)
        end
    end

    dow_w = Float64[]
    if sp.dow_w != C_NULL && dw >= 2
        dw_raw = unsafe_wrap(Array, sp.dow_w, dw)
        dow_w = zeros(Float64, dw)
        dsum = 0.0
        for j in 1:dw
            v = dw_raw[j]
            (!isfinite(v) || !(v > 0.0)) &&
                return CR_ERR_INVALID_ARG, empty_sd
            dsum += v
        end
        mean_scale = Float64(dw) / dsum
        for j in 1:dw
            dow_w[j] = dw_raw[j] * mean_scale
        end
    end

    rho = unsafe_wrap(Array, sp.rho, S)
    for k in 1:S
        (!isfinite(rho[k]) || !(0.0 < rho[k] <= 1.0)) &&
            return CR_ERR_INVALID_ARG, empty_sd
    end
    mu_lr = unsafe_wrap(Array, sp.mu_log_r, S)
    for k in 1:S
        !isfinite(mu_lr[k]) && return CR_ERR_INVALID_ARG, empty_sd
    end

    obs_c = om == 0 ? unsafe_wrap(Array, sp.obs_cases, (S, T)) : _EMPTY_MAT
    obs_t = om == 1 ? unsafe_wrap(Array, sp.obs_tri, (S, L_d, n_dt + T)) :
        _EMPTY_ARR3
    has_imp = sp.imports != C_NULL
    imp = has_imp ? unsafe_wrap(Array, sp.imports, (S, st_t + T - 1)) :
        _EMPTY_MAT
    ih = (sp.init_hist != C_NULL && n_ih > 0) ?
        unsafe_wrap(Array, sp.init_hist, (S, n_ih)) : _EMPTY_MAT
    has_ist = sp.init_state != C_NULL && slen > 0
    ist = has_ist ? unsafe_wrap(Array, sp.init_state, (slen, P)) : _EMPTY_MAT
    has_init_lrt = sp.init_lrt != C_NULL
    ilrt = has_init_lrt ? unsafe_wrap(Array, sp.init_lrt, (S, arp, P)) :
        _EMPTY_ARR3
    has_init_dtail = sp.init_dtail != C_NULL && n_dt > 0
    idtail = has_init_dtail ? unsafe_wrap(Array, sp.init_dtail, (S, n_dt, P)) :
        _EMPTY_ARR3

    # In obs_mode == 0 fresh starts with n_delay_tail == 0, feed up to
    # L_eff - 1 pre-period infections from init_hist into the delay buffer.
    tail_len = (!has_init_dtail && om == 0 && n_dt == 0) ?
        min(n_ih, max(0, L_eff - 1)) : n_dt
    roll_len = max(L_eff, tail_len + 1)
    return CR_OK, _PfStaticData(
            S, T, P, L_pre, L_d, L_eff, L_tr, st_t, n_ih, tail_len, roll_len, om,
            arp, dw, sdow, slen, sp.ess_thresh, obs_c, obs_t, pre_delay_w, delay_w,
            eff_delay_w, trunc_cum, dow_w, rho, has_imp, imp, ih, has_ist, ist,
            has_init_lrt, ilrt, has_init_dtail, idtail, mu_lr
        )
end

# Ring buffer helpers: slot indices mapped modulo roll_len (`1`-based).
@inline function _ring_slot(abs_slot::Int, roll_len::Int)::Int
    return ((abs_slot - 1) % roll_len) + 1
end

# Concrete inner PF typed on Recurrence operator `rec` (`--trim=safe`).
function _pf_eval_concrete!(
        rec,
        rng::_CrRng,
        sd::_PfStaticData,
        wk::_PfWork,
        P::Int,
        sigma_global::Float64,
        sigma_local::Float64,
        phi::AbstractVector{Float64},
        disp::Float64,
        dow_active::AbstractVector{Float64},
        init_sd::Float64,
        add_bp::_BatchParam,
        rt_bp::_BatchParam,
        record_out::Bool,
    )::Float64
    (!(disp > 0.0) || !isfinite(disp)) && return -Inf
    (!(0.0 <= sigma_global) || !isfinite(sigma_global)) && return -Inf
    (!(0.0 <= sigma_local) || !isfinite(sigma_local)) && return -Inf
    !(0.0 <= init_sd && isfinite(init_sd)) && return -Inf
    !_ar_is_stable!(phi, wk.ar_a, wk.ar_b) && return -Inf

    S, T, P_cap = sd.S, sd.T, P
    L_pre, L_d, L_eff = sd.L_pre, sd.L_d, sd.L_eff
    tail_len, roll_len = sd.tail_len, sd.roll_len
    arp = sd.ar_order
    slen = sd.state_len
    have_dow = !isempty(dow_active)
    dw = length(dow_active)
    use_pre = L_pre > 0

    dummy_h = zeros(Float64, S, 0)
    tmpl = rec(
        1.0; history = dummy_h, start = sd.start_t,
        stop = sd.start_t - 1, record = Resume()
    )
    slen != length(tmpl.state) && return -Inf

    gain_arg = Derived(identity, rt_bp)
    add_arg = Derived(identity, add_bp)

    fill!(wk.inf_ring, 0.0)
    if sd.has_init_dtail && tail_len > 0
        for p in 1:P_cap
            p_src = ((p - 1) % sd.P_init) + 1
            for j in 1:tail_len
                rs = _ring_slot(j, roll_len)
                @inbounds for k in 1:S
                    wk.inf_ring[k, rs, p] = sd.init_dtail[k, j, p_src]
                end
            end
        end
    elseif sd.n_init_hist > 0 && tail_len > 0
        copy_n = min(tail_len, sd.n_init_hist)
        src_off = sd.n_init_hist - copy_n
        dst_off = tail_len - copy_n
        for p in 1:P_cap, j in 1:copy_n
            rs = _ring_slot(dst_off + j, roll_len)
            @inbounds for k in 1:S
                wk.inf_ring[k, rs, p] = sd.init_hist[k, src_off + j]
            end
        end
    end

    have_state = sd.has_init_state
    if have_state && slen > 0
        for p in 1:P_cap
            p_src = ((p - 1) % sd.P_init) + 1
            @inbounds for i in 1:slen
                wk.state_cur[i, p] = sd.init_state[i, p_src]
            end
        end
    end

    if sd.has_init_lrt
        for p in 1:P_cap
            p_src = ((p - 1) % sd.P_init) + 1
            for l in 1:arp
                @inbounds for k in 1:S
                    wk.lrt_cur[k, l, p] = sd.init_lrt[k, l, p_src]
                end
            end
        end
    else
        for p in 1:P_cap
            g0 = init_sd > 0.0 ? init_sd * _rng_norm(rng) : 0.0
            @inbounds for k in 1:S
                l0 = sigma_local > 0.0 ? sigma_local * _rng_norm(rng) : 0.0
                v0 = sd.mu_log_r[k] + g0 + l0
                v0 = clamp(v0, -4.0, 4.0)
                for l in 1:arp
                    wk.lrt_cur[k, l, p] = v0
                end
            end
        end
    end

    inv_p = 1.0 / Float64(P_cap)
    for p in 1:P_cap
        wk.log_w[p] = 0.0
        wk.norm_w[p] = inv_p
    end

    if record_out
        for t in 1:T, p in 1:P_cap
            wk.anc_mat[p, t] = p
        end
    end

    total_ll = 0.0
    weights_dirty = false
    h_empty = zeros(Float64, S, 0)

    for t in 1:T
        t_abs = sd.start_t + t - 1
        # Step AR(p) latent log R_{k, t} with shared shock eta and local eps
        for p in 1:P_cap
            eta = sigma_global > 0.0 ? sigma_global * _rng_norm(rng) : 0.0
            @inbounds for k in 1:S
                mu_k = sd.mu_log_r[k]
                pred = mu_k + eta + (sigma_local > 0.0 ? sigma_local * _rng_norm(rng) : 0.0)
                for l in 1:arp
                    pred += phi[l] * (wk.lrt_cur[k, l, p] - mu_k)
                end
                nxt = clamp(pred, -4.0, 4.0)
                for l in arp:-1:2
                    wk.lrt_cur[k, l, p] = wk.lrt_cur[k, l - 1, p]
                end
                wk.lrt_cur[k, 1, p] = nxt
                wk.rt_step[k, p] = exp(nxt)
            end
        end

        # Advance all P particles through shared ComposableRecurrences operator
        for p in 1:P_cap
            rt_bp.p = p
            add_bp.p = p
            if have_state
                st0 = State(
                    tmpl.state, view(wk.state_cur, 1:slen, p); t = t_abs
                )
                res = sd.has_imports ?
                    rec(
                        gain_arg; state = st0, add = add_arg, stop = t_abs,
                        record = Resume()
                    ) :
                    rec(gain_arg; state = st0, stop = t_abs, record = Resume())
            else
                h_in = sd.n_init_hist > 0 ? sd.init_hist : h_empty
                res = sd.has_imports ?
                    rec(
                        gain_arg; history = h_in, add = add_arg,
                        start = t_abs, stop = t_abs, record = Resume()
                    ) :
                    rec(
                        gain_arg; history = h_in, start = t_abs,
                        stop = t_abs, record = Resume()
                    )
            end
            @inbounds for k in 1:S
                wk.y_step[k, p] = res.y[k, 1]
            end
            if slen > 0
                _write_flat_state!(view(wk.state_cur, 1:slen, p), res.state)
            end
        end
        have_state = true

        cur_slot = tail_len + t
        cur_ring = _ring_slot(cur_slot, roll_len)
        for p in 1:P_cap
            @inbounds for k in 1:S
                wk.inf_ring[k, cur_ring, p] = wk.y_step[k, p]
            end
        end
        if record_out
            for p in 1:P_cap
                @inbounds for k in 1:S
                    wk.y_hist[k, t, p] = wk.y_step[k, p]
                    for l in 1:arp
                        wk.lrt_hist[k, l, t, p] = wk.lrt_cur[k, l, p]
                    end
                end
            end
        end

        dow_t = have_dow ? dow_active[mod(sd.start_dow + t - 1, dw) + 1] : 1.0
        q_trunc = 1.0
        if sd.obs_mode == 0 && sd.L_trunc > 0
            age_1 = T - t + 1
            q_trunc = age_1 <= sd.L_trunc ? sd.trunc_cum[age_1] : 1.0
        end

        max_lw = -Inf
        any_obs = false
        for p in 1:P_cap
            ll_p = 0.0
            if sd.obs_mode == 0
                d_max = min(L_eff - 1, cur_slot - 1)
                for k in 1:S
                    y_obs = sd.obs_cases[k, t]
                    if isfinite(y_obs)
                        any_obs = true
                        mu_conv = 0.0
                        @inbounds for d in 0:d_max
                            rs = _ring_slot(cur_slot - d, roll_len)
                            mu_conv += sd.eff_delay_w[k, d + 1] * wk.inf_ring[k, rs, p]
                        end
                        mu_obs = sd.rho[k] * dow_t * q_trunc * mu_conv
                        ll_p += _nb_logpmf(y_obs, mu_obs, disp)
                    end
                end
            else
                # Newly reported diagonal at step t: s_col + d = cur_slot (`d` 0-based)
                d_max = min(L_d - 1, cur_slot - 1)
                for d in 0:d_max
                    s_col = cur_slot - d
                    for k in 1:S
                        y_obs = sd.obs_tri[k, d + 1, s_col]
                        if isfinite(y_obs)
                            any_obs = true
                            onset_k = 0.0
                            if use_pre
                                j_max = min(L_pre - 1, s_col - 1)
                                @inbounds for j in 0:j_max
                                    rs = _ring_slot(s_col - j, roll_len)
                                    onset_k += sd.pre_delay_w[k, j + 1] *
                                        wk.inf_ring[k, rs, p]
                                end
                            else
                                rs = _ring_slot(s_col, roll_len)
                                @inbounds onset_k = wk.inf_ring[k, rs, p]
                            end
                            mu_cell = sd.rho[k] * dow_t * sd.delay_w[k, d + 1] * onset_k
                            ll_p += _nb_logpmf(y_obs, mu_cell, disp)
                        end
                    end
                end
            end
            lw_p = wk.log_w[p] + ll_p
            wk.log_w[p] = lw_p
            if lw_p > max_lw
                max_lw = lw_p
            end
        end

        !isfinite(max_lw) && return -Inf

        sum_exp = 0.0
        for p in 1:P_cap
            lw_p = wk.log_w[p]
            ew = isfinite(lw_p) ? exp(lw_p - max_lw) : 0.0
            wk.norm_w[p] = ew
            sum_exp += ew
        end
        (!(sum_exp > 0.0) || !isfinite(sum_exp)) && return -Inf

        if any_obs
            weights_dirty = true
        end

        inv_sum = 1.0 / sum_exp
        sum_sq = 0.0
        for p in 1:P_cap
            wn = wk.norm_w[p] * inv_sum
            wk.norm_w[p] = wn
            sum_sq += wn * wn
        end
        ess_t = 1.0 / sum_sq
        if record_out
            wk.ess_vec[t] = ess_t
        end

        do_resamp = (any_obs && ess_t < sd.ess_thresh * Float64(P_cap)) ||
            (t == T && weights_dirty)
        if do_resamp
            total_ll += max_lw + log(sum_exp * inv_p)
            _systematic_resample!(wk.anc_step, P_cap, wk.norm_w, rng)
            for p in 1:P_cap
                a = wk.anc_step[p]
                if slen > 0
                    @inbounds for i in 1:slen
                        wk.state_tmp[i, p] = wk.state_cur[i, a]
                    end
                end
                @inbounds for l in 1:arp, k in 1:S
                    wk.lrt_tmp[k, l, p] = wk.lrt_cur[k, l, a]
                end
                @inbounds for slot in 1:roll_len, k in 1:S
                    wk.inf_ring_tmp[k, slot, p] = wk.inf_ring[k, slot, a]
                end
                wk.log_w[p] = 0.0
                wk.norm_w[p] = inv_p
                if record_out
                    wk.anc_mat[p, t] = a
                end
            end
            if slen > 0
                for p in 1:P_cap
                    @inbounds for i in 1:slen
                        wk.state_cur[i, p] = wk.state_tmp[i, p]
                    end
                end
            end
            for p in 1:P_cap
                @inbounds for l in 1:arp, k in 1:S
                    wk.lrt_cur[k, l, p] = wk.lrt_tmp[k, l, p]
                end
                @inbounds for slot in 1:roll_len, k in 1:S
                    wk.inf_ring[k, slot, p] = wk.inf_ring_tmp[k, slot, p]
                end
            end
            weights_dirty = false
        end
    end

    return total_ll
end

# Dispatch on kernel type (`--trim=safe` concrete specialisation per kernel)
function _eval_pf_dispatch!(
        kd::CKernelDesc,
        coup::_CouplingVal,
        pipe::_PipelineMod,
        rng::_CrRng,
        sd::_PfStaticData,
        wk::_PfWork,
        P::Int,
        sigma_global::Float64,
        sigma_local::Float64,
        phi::AbstractVector{Float64},
        disp::Float64,
        dow_active::AbstractVector{Float64},
        init_sd::Float64,
        add_bp::_BatchParam,
        rt_bp::_BatchParam,
        record_out::Bool,
    )::Float64
    L = Int(kd.n_lags)
    ps = kd.per_stratum != 0
    if kd.kind == CR_KERNEL_FIXED
        if !ps
            rec = NoAdjoint(Recurrence(unsafe_wrap(Array, kd.data, L); coupling = coup, modifiers = (pipe = pipe,)))
            return _pf_eval_concrete!(
                rec, rng, sd, wk, P, sigma_global, sigma_local, phi, disp,
                dow_active, init_sd, add_bp, rt_bp, record_out
            )
        else
            rec = NoAdjoint(
                Recurrence(
                    PerStratum(unsafe_wrap(Array, kd.data, (sd.S, L)));
                    coupling = coup, modifiers = (pipe = pipe,)
                )
            )
            return _pf_eval_concrete!(
                rec, rng, sd, wk, P, sigma_global, sigma_local, phi, disp,
                dow_active, init_sd, add_bp, rt_bp, record_out
            )
        end
    elseif kd.kind == CR_KERNEL_TIME_SECONDARY
        nt = Int(kd.n_times)
        nt < (sd.start_t + sd.T - 1) && return -Inf
        if !ps
            rec = NoAdjoint(
                Recurrence(
                    TimeVarying(unsafe_wrap(Array, kd.data, (L, nt)), Secondary());
                    coupling = coup, modifiers = (pipe = pipe,)
                )
            )
            return _pf_eval_concrete!(
                rec, rng, sd, wk, P, sigma_global, sigma_local, phi, disp,
                dow_active, init_sd, add_bp, rt_bp, record_out
            )
        else
            rec = NoAdjoint(
                Recurrence(
                    TimeVarying(PerStratum(unsafe_wrap(Array, kd.data, (sd.S, L, nt))), Secondary());
                    coupling = coup, modifiers = (pipe = pipe,)
                )
            )
            return _pf_eval_concrete!(
                rec, rng, sd, wk, P, sigma_global, sigma_local, phi, disp,
                dow_active, init_sd, add_bp, rt_bp, record_out
            )
        end
    elseif kd.kind == CR_KERNEL_TIME_PRIMARY
        nt = Int(kd.n_times)
        nt < (sd.start_t + sd.T - 1) && return -Inf
        if !ps
            rec = NoAdjoint(
                Recurrence(
                    TimeVarying(unsafe_wrap(Array, kd.data, (L, nt)), Primary());
                    coupling = coup, modifiers = (pipe = pipe,)
                )
            )
            return _pf_eval_concrete!(
                rec, rng, sd, wk, P, sigma_global, sigma_local, phi, disp,
                dow_active, init_sd, add_bp, rt_bp, record_out
            )
        else
            rec = NoAdjoint(
                Recurrence(
                    TimeVarying(PerStratum(unsafe_wrap(Array, kd.data, (sd.S, L, nt))), Primary());
                    coupling = coup, modifiers = (pipe = pipe,)
                )
            )
            return _pf_eval_concrete!(
                rec, rng, sd, wk, P, sigma_global, sigma_local, phi, disp,
                dow_active, init_sd, add_bp, rt_bp, record_out
            )
        end
    end
    return -Inf
end

# Write ancestor-traced trajectories, untruncated expected reports, nowcasts,
# and final states into caller-allocated CSmcOut buffers.
function _populate_smc_outputs!(
        out::Ref{CSmcOut},
        rng::_CrRng,
        sd::_PfStaticData,
        wk::_PfWork,
        P::Int,
        log_lik::Float64,
        n_nowcast::Int,
        disp_per_p::Vector{Float64},
        dow_per_p::Matrix{Float64},
    )::Int32
    o = out[]
    S, T = sd.S, sd.T
    arp = sd.ar_order
    slen = sd.state_len
    tail_len = sd.tail_len
    L_pre, L_d, L_eff = sd.L_pre, sd.L_d, sd.L_eff
    use_pre = L_pre > 0
    have_dow = sd.dow_len >= 2
    dw = max(1, sd.dow_len)

    (
        o.rt_draws == C_NULL || o.inf_draws == C_NULL ||
            o.rep_draws == C_NULL || o.final_log_rt == C_NULL
    ) && return CR_ERR_NULL_PTR

    rt_out = unsafe_wrap(Array, o.rt_draws, (S, T, P))
    inf_out = unsafe_wrap(Array, o.inf_draws, (S, T, P))
    rep_out = unsafe_wrap(Array, o.rep_draws, (S, T, P))
    flrt_out = unsafe_wrap(Array, o.final_log_rt, (S, arp, P))
    if o.ess != C_NULL
        ess_out = unsafe_wrap(Array, o.ess, T)
        copyto!(ess_out, wk.ess_vec)
    end

    if slen > 0 && o.final_state != C_NULL
        fst_out = unsafe_wrap(Array, o.final_state, (slen, P))
        for p in 1:P
            @inbounds for i in 1:slen
                fst_out[i, p] = wk.state_cur[i, p]
            end
        end
    end
    for p in 1:P, l in 1:arp
        @inbounds for k in 1:S
            flrt_out[k, l, p] = wk.lrt_cur[k, l, p]
        end
    end

    # Backtrack ancestor tree per terminal particle into inf_out and rt_out
    for p in 1:P
        a = p
        for t in T:-1:1
            a = wk.anc_mat[a, t]
            @inbounds for k in 1:S
                rt_out[k, t, p] = exp(wk.lrt_hist[k, 1, t, a])
                inf_out[k, t, p] = wk.y_hist[k, t, a]
            end
        end
    end

    # Build contiguous pre-period + traced infection trajectory (S x (tail_len + T))
    # per particle to compute expected reports, delay tails, and nowcast draws.
    tot_len = tail_len + T
    inf_seq = zeros(Float64, S, tot_len)
    if sd.n_init_hist > 0 && tail_len > 0 && !sd.has_init_dtail
        copy_n = min(tail_len, sd.n_init_hist)
        src_off = sd.n_init_hist - copy_n
        dst_off = tail_len - copy_n
        for j in 1:copy_n
            @inbounds for k in 1:S
                inf_seq[k, dst_off + j] = sd.init_hist[k, src_off + j]
            end
        end
    end

    keep_req = max(0, max(0, L_pre - 1) + L_d - 1)
    keep_tail = min(keep_req, tot_len)
    have_dtail_out = keep_tail > 0 && o.final_delay_tail != C_NULL
    fdt_out = have_dtail_out ?
        unsafe_wrap(Array, o.final_delay_tail, (S, keep_tail, P)) :
        _EMPTY_ARR3

    nc_n = min(n_nowcast, P)
    have_nc = nc_n > 0 && o.nowcast_draws != C_NULL
    nc_out = have_nc ? unsafe_wrap(Array, o.nowcast_draws, (S, T, nc_n)) :
        _EMPTY_ARR3
    onsets_seq = use_pre && have_nc && sd.obs_mode == 1 ?
        zeros(Float64, S, tot_len) : _EMPTY_MAT

    for p in 1:P
        if sd.has_init_dtail && tail_len > 0
            p_src = ((p - 1) % sd.P_init) + 1
            for j in 1:tail_len
                @inbounds for k in 1:S
                    inf_seq[k, j] = sd.init_dtail[k, j, p_src]
                end
            end
        end
        for t in 1:T
            @inbounds for k in 1:S
                inf_seq[k, tail_len + t] = inf_out[k, t, p]
            end
        end
        if have_dtail_out
            off = tot_len - keep_tail
            for j in 1:keep_tail
                @inbounds for k in 1:S
                    fdt_out[k, j, p] = inf_seq[k, off + j]
                end
            end
        end

        for t in 1:T
            s_slot = tail_len + t
            d_max = min(L_eff - 1, s_slot - 1)
            dow_t = have_dow ?
                dow_per_p[mod(sd.start_dow + t - 1, dw) + 1, p] : 1.0
            for k in 1:S
                mc = 0.0
                @inbounds for d in 0:d_max
                    mc += sd.eff_delay_w[k, d + 1] * inf_seq[k, s_slot - d]
                end
                rep_out[k, t, p] = sd.rho[k] * dow_t * mc
            end
        end

        if have_nc && p <= nc_n
            disp_p = disp_per_p[p]
            if sd.obs_mode == 0
                for t in 1:T
                    age_1 = T - t + 1
                    q_tr = (sd.L_trunc > 0 && age_1 <= sd.L_trunc) ?
                        sd.trunc_cum[age_1] : 1.0
                    for k in 1:S
                        mu_ev = rep_out[k, t, p]
                        y_obs = sd.obs_cases[k, t]
                        if !isfinite(y_obs)
                            nc_out[k, t, p] = _nb_draw(rng, mu_ev, disp_p)
                        elseif sd.L_trunc > 0 && q_tr < 1.0 - 1.0e-12
                            nc_out[k, t, p] = y_obs +
                                _nb_draw(rng, mu_ev * (1.0 - q_tr), disp_p)
                        else
                            nc_out[k, t, p] = y_obs
                        end
                    end
                end
            else
                if use_pre
                    for s in 1:tot_len
                        j_max = min(L_pre - 1, s - 1)
                        for k in 1:S
                            acc = 0.0
                            @inbounds for j in 0:j_max
                                acc += sd.pre_delay_w[k, j + 1] * inf_seq[k, s - j]
                            end
                            onsets_seq[k, s] = acc
                        end
                    end
                end
                for t in 1:T
                    s_col = tail_len + t
                    for k in 1:S
                        tot_ks = 0.0
                        for d in 0:(L_d - 1)
                            cal = s_col - tail_len + d
                            dow_c = have_dow ?
                                dow_per_p[mod(sd.start_dow + cal - 1, dw) + 1, p] :
                                1.0
                            onset_v = use_pre ? onsets_seq[k, s_col] : inf_seq[k, s_col]
                            mu_cell = sd.rho[k] * dow_c * sd.delay_w[k, d + 1] * onset_v
                            if cal <= T
                                y_obs = sd.obs_tri[k, d + 1, s_col]
                                if isfinite(y_obs)
                                    tot_ks += y_obs
                                else
                                    tot_ks += _nb_draw(rng, mu_cell, disp_p)
                                end
                            else
                                tot_ks += _nb_draw(rng, mu_cell, disp_p)
                            end
                        end
                        nc_out[k, t, p] = tot_ks
                    end
                end
            end
        end
    end

    out[] = CSmcOut(
        log_lik, Int32(keep_tail), Int32(0), o.ess, o.rt_draws, o.inf_draws,
        o.rep_draws, o.nowcast_draws, o.final_state, o.final_log_rt,
        o.final_delay_tail
    )
    return CR_OK
end

# == Exported @ccallable SMC entrypoint ==

Base.@ccallable function cr_smc_run(
        spec_ptr::Ptr{CSmcSpec},
        out_ptr::Ptr{CSmcOut}
    )::Int32
    (spec_ptr == C_NULL || out_ptr == C_NULL) && return CR_ERR_NULL_PTR
    try
        sp = unsafe_load(spec_ptr)
        out_val = unsafe_load(out_ptr)
        rc_out = _validate_out_ptrs(out_val, Int(sp.n_nowcast))
        rc_out != CR_OK && return rc_out
        (!(sp.dispersion > 0.0) || !isfinite(sp.dispersion)) &&
            return CR_ERR_INVALID_ARG
        (
            !(0.0 <= sp.sigma_global && isfinite(sp.sigma_global)) ||
                !(0.0 <= sp.sigma_local && isfinite(sp.sigma_local)) ||
                !(0.0 <= sp.init_sd && isfinite(sp.init_sd))
        ) && return CR_ERR_INVALID_ARG
        (sp.phi == C_NULL) && return CR_ERR_NULL_PTR

        rc_sd, sd = _validate_and_wrap_pf_static(sp, Int(sp.n_particles))
        rc_sd != CR_OK && return rc_sd
        phi = unsafe_wrap(Array, sp.phi, sd.ar_order)
        !_ar_is_stable(phi) && return CR_ERR_INVALID_ARG

        kd = unsafe_load(sp.gi_kernel)
        stop_t = sd.start_t + sd.T - 1
        rc_k = _validate_kernel(kd, stop_t)
        rc_k != CR_OK && return rc_k
        rc_c, coup = _build_coupling(sp.coupling, sd.S, stop_t)
        rc_c != CR_OK && return rc_c
        rc_p, pipe = _build_pipeline(
            Int(sp.n_modifiers), sp.modifiers, sd.S, stop_t, sd.start_t
        )
        rc_p != CR_OK && return rc_p

        P = Int(sp.n_particles)
        wk = _alloc_pf_work(sd, P, true)
        rt_bp = _BatchParam(
            CR_PARAM_PARTICLE_STRATA, 0.0, 1, sd.start_t,
            _EMPTY_VEC, wk.rt_step, _EMPTY_ARR3
        )
        add_bp = sd.has_imports ?
            _BatchParam(
                CR_PARAM_STRATA_TIME, 0.0, 1, sd.start_t,
                _EMPTY_VEC, sd.imports, _EMPTY_ARR3
            ) :
            _null_batch_param(0.0, sd.start_t)

        rng = _rng_seed(sp.seed)
        ll = _eval_pf_dispatch!(
            kd, coup, pipe, rng, sd, wk, P, sp.sigma_global, sp.sigma_local,
            phi, sp.dispersion, sd.dow_w, sp.init_sd, add_bp, rt_bp, true
        )
        !isfinite(ll) && return CR_ERR_RUNTIME

        fill!(wk.disp_per_p, sp.dispersion)
        if !isempty(sd.dow_w)
            for p in 1:P, d in 1:sd.dow_len
                wk.dow_per_p[d, p] = sd.dow_w[d]
            end
        end
        out_ref = Ref(out_val)
        rc_pop = _populate_smc_outputs!(
            out_ref, rng, sd, wk, P, ll, Int(sp.n_nowcast),
            wk.disp_per_p, wk.dow_per_p
        )
        rc_pop != CR_OK && return rc_pop
        unsafe_store!(out_ptr, out_ref[])
        return CR_OK
    catch
        return CR_ERR_RUNTIME
    end
end

# == SMC2 empirical-covariance + independent + blocked DOW PMMH ==

function _theta_prior_logpdf(
        th::AbstractVector{Float64},
        lo::AbstractVector{Float64},
        hi::AbstractVector{Float64},
        arp::Int,
    )::Float64
    d_core = 3 + arp
    for j in 1:d_core
        v = th[j]
        (!isfinite(v) || v < lo[j] || v > hi[j]) && return -Inf
    end
    !(th[d_core] > 0.0) && return -Inf
    !_ar_is_stable(view(th, 3:(2 + arp))) && return -Inf
    return 0.0
end

# Compute empirical weighted mean & Cholesky factor on active free parameters
function _fit_empirical_proposal!(
        mu_free::Vector{Float64},
        chol_L::Matrix{Float64},
        free_idx::Vector{Int},
        d_free::Int,
        theta::Matrix{Float64},
        w_m::Vector{Float64},
        M::Int,
        cov_buf::Matrix{Float64},
    )::Bool
    d_free < 1 && return false
    fill!(mu_free, 0.0)
    for m in 1:M
        wm = w_m[m]
        for i in 1:d_free
            mu_free[i] += wm * theta[free_idx[i], m]
        end
    end
    fill!(cov_buf, 0.0)
    for m in 1:M
        wm = w_m[m]
        for i in 1:d_free
            di = theta[free_idx[i], m] - mu_free[i]
            for j in 1:i
                dj = theta[free_idx[j], m] - mu_free[j]
                cov_buf[i, j] += wm * di * dj
            end
        end
    end
    for i in 1:d_free, j in 1:(i - 1)
        cov_buf[j, i] = cov_buf[i, j]
    end
    # Ensure non-degenerate covariance (additive minimal diagonal fallback)
    for i in 1:d_free
        if !(cov_buf[i, i] > 1.0e-14)
            cov_buf[i, i] = 1.0e-14
        end
    end
    return _cholesky_lower!(chol_L, cov_buf, d_free)
end

Base.@ccallable function cr_smc2_run(
        spec_ptr::Ptr{CSmc2Spec},
        out_ptr::Ptr{CSmc2Out}
    )::Int32
    (spec_ptr == C_NULL || out_ptr == C_NULL) && return CR_ERR_NULL_PTR
    try
        sp2 = unsafe_load(spec_ptr)
        out2_val = unsafe_load(out_ptr)
        sp = sp2.base
        rc_out = _validate_out_ptrs(out2_val.pf, Int(sp.n_nowcast))
        rc_out != CR_OK && return rc_out
        P_cur = Int(sp.n_particles)
        P_max = Int(sp2.max_particles)
        M = Int(sp2.n_param_particles)
        n_rejuv = Int(sp2.n_rejuvenate)
        prop_mode = Int32(sp2.proposal_mode)
        (sp2.estimate_dow != 0 && Int(sp.dow_len) < 2) &&
            return CR_ERR_INVALID_DIM
        est_dow = sp2.estimate_dow != 0 && Int(sp.dow_len) >= 2
        dw = max(0, Int(sp.dow_len))

        (M < 4 || n_rejuv < 0 || P_max < P_cur) && return CR_ERR_INVALID_DIM
        !(0.0 <= sp2.min_accept_rate <= 1.0) && return CR_ERR_INVALID_ARG
        !isfinite(sp2.proposal_scale) && return CR_ERR_INVALID_ARG
        !(0.0 <= sp.init_sd && isfinite(sp.init_sd)) &&
            return CR_ERR_INVALID_ARG
        (
            prop_mode != CR_PROPOSAL_RW_COV &&
                prop_mode != CR_PROPOSAL_INDEPENDENT &&
                prop_mode != CR_PROPOSAL_RW_DIAG
        ) && return CR_ERR_INVALID_ARG
        (
            sp2.prior_lower == C_NULL || sp2.prior_upper == C_NULL ||
                sp2.theta_init == C_NULL || out2_val.theta_draws == C_NULL ||
                out2_val.param_log_liks == C_NULL
        ) && return CR_ERR_NULL_PTR
        (
            est_dow && (
                !(sp2.dow_prior_sd > 0.0) || !isfinite(sp2.dow_prior_sd) ||
                    sp2.dow_init == C_NULL || out2_val.dow_draws == C_NULL
            )
        ) &&
            return CR_ERR_INVALID_ARG

        rc_sd, sd = _validate_and_wrap_pf_static(sp, P_max; est_dow = est_dow)
        rc_sd != CR_OK && return rc_sd
        arp = sd.ar_order
        d_core = 3 + arp
        lo = unsafe_wrap(Array, sp2.prior_lower, d_core)
        hi = unsafe_wrap(Array, sp2.prior_upper, d_core)
        for j in 1:d_core
            (!isfinite(lo[j]) || !isfinite(hi[j]) || lo[j] > hi[j]) &&
                return CR_ERR_INVALID_ARG
        end
        (!(lo[1] >= 0.0) || !(lo[2] >= 0.0) || !(lo[d_core] > 0.0)) &&
            return CR_ERR_INVALID_ARG

        kd = unsafe_load(sp.gi_kernel)
        stop_t = sd.start_t + sd.T - 1
        rc_k = _validate_kernel(kd, stop_t)
        rc_k != CR_OK && return rc_k
        rc_c, coup = _build_coupling(sp.coupling, sd.S, stop_t)
        rc_c != CR_OK && return rc_c
        rc_p, pipe = _build_pipeline(
            Int(sp.n_modifiers), sp.modifiers, sd.S, stop_t, sd.start_t
        )
        rc_p != CR_OK && return rc_p

        wk_eval = _alloc_pf_work(sd, P_max, false)
        rt_bp = _BatchParam(
            CR_PARAM_PARTICLE_STRATA, 0.0, 1, sd.start_t,
            _EMPTY_VEC, wk_eval.rt_step, _EMPTY_ARR3
        )
        add_bp = sd.has_imports ?
            _BatchParam(
                CR_PARAM_STRATA_TIME, 0.0, 1, sd.start_t,
                _EMPTY_VEC, sd.imports, _EMPTY_ARR3
            ) :
            _null_batch_param(0.0, sd.start_t)

        theta = copy(unsafe_wrap(Array, sp2.theta_init, (d_core, M)))
        theta_tmp = zeros(Float64, d_core, M)
        dz_dim = est_dow ? (dw - 1) : 0
        z_dow = est_dow ? copy(unsafe_wrap(Array, sp2.dow_init, (dz_dim, M))) :
            zeros(Float64, 0, M)
        z_tmp = zeros(Float64, dz_dim, M)
        dow_cand_w = est_dow ? ones(Float64, dw) : copy(sd.dow_w)
        dow_tmp_w = est_dow ? ones(Float64, dw) : _EMPTY_VEC

        free_idx = Int[]
        for j in 1:d_core
            if hi[j] > lo[j]
                push!(free_idx, j)
            end
        end
        d_free = length(free_idx)
        prop_diag = zeros(Float64, d_core)
        if sp2.proposal_sd != C_NULL
            ps_in = unsafe_wrap(Array, sp2.proposal_sd, d_core)
            for j in 1:d_core
                if hi[j] > lo[j]
                    (!isfinite(ps_in[j]) || !(ps_in[j] > 0.0)) &&
                        return CR_ERR_INVALID_ARG
                    prop_diag[j] = ps_in[j]
                else
                    prop_diag[j] = 0.0
                end
            end
        else
            for j in 1:d_core
                prop_diag[j] = hi[j] > lo[j] ? 0.18 * (hi[j] - lo[j]) : 0.0
            end
        end

        ll_m = zeros(Float64, M)
        ll_tmp = zeros(Float64, M)
        new_ll = zeros(Float64, M)
        ex_lw = zeros(Float64, M)
        w_m = zeros(Float64, M)
        anc_m = zeros(Int, M)
        cand_th = zeros(Float64, d_core)
        cand_z = zeros(Float64, dz_dim)
        z_noise = zeros(Float64, max(1, d_free))
        work_maha = zeros(Float64, max(1, d_free))
        mu_free = zeros(Float64, max(1, d_free))
        chol_L = zeros(Float64, max(1, d_free), max(1, d_free))
        cov_buf = zeros(Float64, max(1, d_free), max(1, d_free))

        rng = _rng_seed(sp.seed)
        max_ll = -Inf
        for m in 1:M
            th_m = view(theta, :, m)
            lp = _theta_prior_logpdf(th_m, lo, hi, arp)
            if est_dow
                lp += _dow_prior_logpdf(view(z_dow, :, m), dw, sp2.dow_prior_sd)
                _dow_from_z!(dow_cand_w, view(z_dow, :, m), dw)
            end
            if !isfinite(lp)
                ll_m[m] = -Inf
                continue
            end
            pf_ll = _eval_pf_dispatch!(
                kd, coup, pipe, rng, sd, wk_eval, P_cur,
                th_m[1], th_m[2], view(th_m, 3:(2 + arp)), th_m[d_core],
                dow_cand_w, sp.init_sd, add_bp, rt_bp, false
            )
            ll_m[m] = lp + pf_ll
            if ll_m[m] > max_ll
                max_ll = ll_m[m]
            end
        end
        !isfinite(max_ll) && return CR_ERR_RUNTIME

        sum_w = 0.0
        for m in 1:M
            wm = isfinite(ll_m[m]) ? exp(ll_m[m] - max_ll) : 0.0
            w_m[m] = wm
            sum_w += wm
        end
        (!(sum_w > 0.0) || !isfinite(sum_w)) && return CR_ERR_RUNTIME
        log_ev = max_ll + log(sum_w / Float64(M))
        inv_sw = 1.0 / sum_w
        sum_sq = 0.0
        for m in 1:M
            wn = w_m[m] * inv_sw
            w_m[m] = wn
            sum_sq += wn * wn
        end
        outer_ess = 1.0 / sum_sq

        # Compute empirical mean/covariance BEFORE outer resampling
        chol_ok = false
        if d_free > 0 && prop_mode != CR_PROPOSAL_RW_DIAG
            chol_ok = _fit_empirical_proposal!(
                mu_free, chol_L, free_idx, d_free, theta, w_m, M, cov_buf
            )
        end

        _systematic_resample!(anc_m, M, w_m, rng)
        for m in 1:M
            a = anc_m[m]
            @inbounds for j in 1:d_core
                theta_tmp[j, m] = theta[j, a]
            end
            if est_dow
                @inbounds for j in 1:dz_dim
                    z_tmp[j, m] = z_dow[j, a]
                end
            end
            ll_tmp[m] = ll_m[a]
        end
        copyto!(theta, theta_tmp)
        est_dow && copyto!(z_dow, z_tmp)
        copyto!(ll_m, ll_tmp)

        rw_scale = sp2.proposal_scale > 0.0 ? sp2.proposal_scale :
            (
                prop_mode == CR_PROPOSAL_RW_COV && d_free > 0 ?
                2.38 / sqrt(Float64(d_free)) : 1.0
            )
        dow_step_sd = est_dow ? min(0.25, 0.5 * sp2.dow_prior_sd) : 0.0

        n_acc = 0
        n_prop = 0
        n_expansions = 0
        sweep_limit = n_rejuv
        step = 1
        while step <= sweep_limit && (d_free > 0 || est_dow)
            step_acc = 0
            step_prop = 0

            # Refresh empirical proposal on uniform resampled ensemble after step 1
            if step > 1 && d_free > 0 && prop_mode != CR_PROPOSAL_RW_DIAG
                fill!(w_m, 1.0 / Float64(M))
                chol_ok = _fit_empirical_proposal!(
                    mu_free, chol_L, free_idx, d_free, theta, w_m, M, cov_buf
                )
            end

            # Block 1: Core theta PMMH update
            if d_free > 0
                for m in 1:M
                    @inbounds for j in 1:d_core
                        cand_th[j] = theta[j, m]
                    end
                    log_hastings = 0.0
                    if prop_mode == CR_PROPOSAL_RW_DIAG || !chol_ok
                        diag_mult = sp2.proposal_scale > 0.0 ? sp2.proposal_scale : 1.0
                        for j in 1:d_free
                            fj = free_idx[j]
                            cand_th[fj] += (prop_diag[fj] * diag_mult) * _rng_norm(rng)
                        end
                    elseif prop_mode == CR_PROPOSAL_RW_COV
                        for i in 1:d_free
                            z_noise[i] = _rng_norm(rng)
                        end
                        for i in 1:d_free
                            delta = 0.0
                            @inbounds for k in 1:i
                                delta += chol_L[i, k] * z_noise[k]
                            end
                            cand_th[free_idx[i]] += rw_scale * delta
                        end
                    else
                        # CR_PROPOSAL_INDEPENDENT: exact Gaussian N(mu_free, C) + Hastings ratio
                        for i in 1:d_free
                            z_noise[i] = _rng_norm(rng)
                        end
                        m2_cand = 0.0
                        for i in 1:d_free
                            delta = 0.0
                            @inbounds for k in 1:i
                                delta += chol_L[i, k] * (rw_scale * z_noise[k])
                            end
                            cand_th[free_idx[i]] = mu_free[i] + delta
                            m2_cand += z_noise[i] * z_noise[i]
                        end
                        m2_cur = _chol_maha2(
                            chol_L, view(theta, :, m), mu_free, free_idx, d_free,
                            work_maha
                        ) / (rw_scale * rw_scale)
                        log_hastings = 0.5 * (m2_cand - m2_cur)
                    end

                    n_prop += 1
                    step_prop += 1
                    lp = _theta_prior_logpdf(cand_th, lo, hi, arp)
                    if est_dow
                        _dow_from_z!(dow_cand_w, view(z_dow, :, m), dw)
                        lp += _dow_prior_logpdf(view(z_dow, :, m), dw, sp2.dow_prior_sd)
                    end
                    !isfinite(lp) && continue

                    pf_ll = _eval_pf_dispatch!(
                        kd, coup, pipe, rng, sd, wk_eval, P_cur,
                        cand_th[1], cand_th[2], view(cand_th, 3:(2 + arp)),
                        cand_th[d_core], dow_cand_w, sp.init_sd, add_bp,
                        rt_bp, false
                    )
                    cand_ll = lp + pf_ll
                    if isfinite(cand_ll) &&
                            log(_rng_unif(rng)) < (cand_ll - ll_m[m] + log_hastings)
                        @inbounds for j in 1:d_core
                            theta[j, m] = cand_th[j]
                        end
                        ll_m[m] = cand_ll
                        n_acc += 1
                        step_acc += 1
                    end
                end
            end

            # Block 2: Day-of-week zero-sum log-effect PMMH sweep
            if est_dow
                for m in 1:M
                    th_m = view(theta, :, m)
                    lp_th = _theta_prior_logpdf(th_m, lo, hi, arp)
                    for j in 1:dz_dim
                        cand_z[j] = z_dow[j, m] + dow_step_sd * _rng_norm(rng)
                    end
                    if d_free == 0
                        n_prop += 1
                        step_prop += 1
                    end
                    lp_z = _dow_prior_logpdf(cand_z, dw, sp2.dow_prior_sd)
                    (!isfinite(lp_th) || !isfinite(lp_z)) && continue
                    _dow_from_z!(dow_cand_w, cand_z, dw)
                    pf_ll = _eval_pf_dispatch!(
                        kd, coup, pipe, rng, sd, wk_eval, P_cur,
                        th_m[1], th_m[2], view(th_m, 3:(2 + arp)),
                        th_m[d_core], dow_cand_w, sp.init_sd, add_bp,
                        rt_bp, false
                    )
                    cand_ll = lp_th + lp_z + pf_ll
                    if isfinite(cand_ll) &&
                            log(_rng_unif(rng)) < (cand_ll - ll_m[m])
                        @inbounds for j in 1:dz_dim
                            z_dow[j, m] = cand_z[j]
                        end
                        ll_m[m] = cand_ll
                        if d_free == 0
                            n_acc += 1
                            step_acc += 1
                        end
                    end
                end
            end

            # Adaptive inner-particle expansion (Chopin, Jacob & Papaspiliopoulos 2013)
            if step_prop > 0 &&
                    (Float64(step_acc) / Float64(step_prop)) < sp2.min_accept_rate &&
                    P_cur < P_max && n_expansions < 10
                P_next = P_cur <= div(P_max, 2) ? (P_cur * 2) : P_max
                max_ex = -Inf
                for m in 1:M
                    th_m = view(theta, :, m)
                    lp = _theta_prior_logpdf(th_m, lo, hi, arp)
                    if est_dow
                        _dow_from_z!(dow_cand_w, view(z_dow, :, m), dw)
                        lp += _dow_prior_logpdf(view(z_dow, :, m), dw, sp2.dow_prior_sd)
                    end
                    if !isfinite(lp)
                        new_ll[m] = -Inf
                        ex_lw[m] = -Inf
                        continue
                    end
                    nll = lp + _eval_pf_dispatch!(
                        kd, coup, pipe, rng, sd, wk_eval, P_next,
                        th_m[1], th_m[2], view(th_m, 3:(2 + arp)),
                        th_m[d_core], dow_cand_w, sp.init_sd, add_bp,
                        rt_bp, false
                    )
                    new_ll[m] = nll
                    diff = (isfinite(nll) && isfinite(ll_m[m])) ? (nll - ll_m[m]) : -Inf
                    ex_lw[m] = diff
                    if diff > max_ex
                        max_ex = diff
                    end
                end
                if isfinite(max_ex)
                    ex_sum = 0.0
                    for m in 1:M
                        ew = isfinite(ex_lw[m]) ? exp(ex_lw[m] - max_ex) : 0.0
                        w_m[m] = ew
                        ex_sum += ew
                    end
                    if ex_sum > 0.0 && isfinite(ex_sum)
                        log_ev += max_ex + log(ex_sum / Float64(M))
                        inv_es = 1.0 / ex_sum
                        ex_sq = 0.0
                        for m in 1:M
                            wn = w_m[m] * inv_es
                            w_m[m] = wn
                            ex_sq += wn * wn
                        end
                        outer_ess = 1.0 / ex_sq
                        _systematic_resample!(anc_m, M, w_m, rng)
                        for m in 1:M
                            a = anc_m[m]
                            @inbounds for j in 1:d_core
                                theta_tmp[j, m] = theta[j, a]
                            end
                            if est_dow
                                @inbounds for j in 1:dz_dim
                                    z_tmp[j, m] = z_dow[j, a]
                                end
                            end
                            ll_tmp[m] = new_ll[a]
                        end
                        copyto!(theta, theta_tmp)
                        est_dow && copyto!(z_dow, z_tmp)
                        copyto!(ll_m, ll_tmp)
                        P_cur = P_next
                        n_expansions += 1
                        if step == sweep_limit && n_expansions <= 4
                            sweep_limit += 1
                        end
                    end
                end
            end
            step += 1
        end

        copyto!(unsafe_wrap(Array, out2_val.theta_draws, (d_core, M)), theta)
        copyto!(unsafe_wrap(Array, out2_val.param_log_liks, M), ll_m)
        if est_dow
            dow_out = unsafe_wrap(Array, out2_val.dow_draws, (dw, M))
            for m in 1:M
                _dow_from_z!(dow_tmp_w, view(z_dow, :, m), dw)
                @inbounds for d in 1:dw
                    dow_out[d, m] = dow_tmp_w[d]
                end
            end
        end

        # Final smoothed PF pass of size P_cur -> populate cr_smc2_out_t.pf.
        # Try posterior mean first; if outside non-convex AR(p >= 3) stationary
        # region or non-finite, fall back cleanly to highest-posterior particle.
        th_fin = zeros(Float64, d_core)
        for j in 1:d_core
            acc = 0.0
            for m in 1:M
                acc += theta[j, m]
            end
            th_fin[j] = acc / Float64(M)
        end
        m_best = 1
        for m in 2:M
            if ll_m[m] > ll_m[m_best]
                m_best = m
            end
        end
        if est_dow
            z_fin = zeros(Float64, dz_dim)
            for j in 1:dz_dim
                acc = 0.0
                for m in 1:M
                    acc += z_dow[j, m]
                end
                z_fin[j] = acc / Float64(M)
            end
            _dow_from_z!(dow_cand_w, z_fin, dw)
        end

        wk_final = _alloc_pf_work(sd, P_cur, true)
        rt_bp_fin = _BatchParam(
            CR_PARAM_PARTICLE_STRATA, 0.0, 1, sd.start_t,
            _EMPTY_VEC, wk_final.rt_step, _EMPTY_ARR3
        )
        ll_fin = -Inf
        if isfinite(_theta_prior_logpdf(th_fin, lo, hi, arp))
            ll_fin = _eval_pf_dispatch!(
                kd, coup, pipe, rng, sd, wk_final, P_cur,
                th_fin[1], th_fin[2], view(th_fin, 3:(2 + arp)),
                th_fin[d_core], dow_cand_w, sp.init_sd, add_bp, rt_bp_fin, true
            )
        end
        if !isfinite(ll_fin)
            for j in 1:d_core
                th_fin[j] = theta[j, m_best]
            end
            if est_dow
                _dow_from_z!(dow_cand_w, view(z_dow, :, m_best), dw)
            end
            ll_fin = _eval_pf_dispatch!(
                kd, coup, pipe, rng, sd, wk_final, P_cur,
                th_fin[1], th_fin[2], view(th_fin, 3:(2 + arp)),
                th_fin[d_core], dow_cand_w, sp.init_sd, add_bp, rt_bp_fin, true
            )
            !isfinite(ll_fin) && return CR_ERR_RUNTIME
        end

        # Keep DOW multipliers aligned with the filter pass (dow_cand_w) and use
        # outer particle dispersion draws for predictive overdispersion variance.
        for p in 1:P_cur
            m_src = ((p - 1) % M) + 1
            wk_final.disp_per_p[p] = theta[d_core, m_src]
            if est_dow || !isempty(sd.dow_w)
                @inbounds for d in 1:dw
                    wk_final.dow_per_p[d, p] = dow_cand_w[d]
                end
            end
        end
        pf_ref = Ref(out2_val.pf)
        rc_pop = _populate_smc_outputs!(
            pf_ref, rng, sd, wk_final, P_cur, ll_fin, Int(sp.n_nowcast),
            wk_final.disp_per_p, wk_final.dow_per_p
        )
        rc_pop != CR_OK && return rc_pop

        acc_rate = n_prop > 0 ? (Float64(n_acc) / Float64(n_prop)) : 0.0
        out2_val = CSmc2Out(
            pf_ref[], log_ev, outer_ess, acc_rate,
            Int32(P_cur), Int32(n_expansions),
            out2_val.theta_draws, out2_val.param_log_liks, out2_val.dow_draws
        )
        unsafe_store!(out_ptr, out2_val)
        return CR_OK
    catch
        return CR_ERR_RUNTIME
    end
end
