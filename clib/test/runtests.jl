using Test
using ComposableRecurrences
using ComposableRecurrencesCLib

const CLib = ComposableRecurrencesCLib

function make_smc_run(
        spec::CLib.CSmcSpec,
        S::Int,
        T::Int,
        P::Int,
        ar_order::Int,
        state_len::Int,
        n_pre_delay::Int,
        n_delay::Int,
        n_nc::Int,
    )
    keep_req = max(0, max(0, n_pre_delay - 1) + n_delay - 1)
    ess = zeros(Float64, T)
    rt_draws = zeros(Float64, S, T, P)
    inf_draws = zeros(Float64, S, T, P)
    rep_draws = zeros(Float64, S, T, P)
    nc_n = min(n_nc, P)
    nc_draws = zeros(Float64, S, T, max(1, nc_n))
    final_state = zeros(Float64, max(1, state_len), P)
    final_lrt = zeros(Float64, S, ar_order, P)
    final_dtail = zeros(Float64, S, max(1, keep_req), P)

    out = Ref(
        CLib.CSmcOut(
            0.0,
            Int32(0),
            Int32(0),
            pointer(ess),
            pointer(rt_draws),
            pointer(inf_draws),
            pointer(rep_draws),
            n_nc > 0 ? pointer(nc_draws) : Ptr{Float64}(C_NULL),
            state_len > 0 ? pointer(final_state) : Ptr{Float64}(C_NULL),
            pointer(final_lrt),
            keep_req > 0 ? pointer(final_dtail) : Ptr{Float64}(C_NULL),
        ),
    )
    rc = GC.@preserve ess rt_draws inf_draws rep_draws nc_draws final_state final_lrt final_dtail begin
        spec_ref = Ref(spec)
        GC.@preserve spec_ref begin
            CLib.cr_smc_run(
                Base.unsafe_convert(Ptr{CLib.CSmcSpec}, spec_ref),
                Base.unsafe_convert(Ptr{CLib.CSmcOut}, out),
            )
        end
    end
    return rc, out[], (
            ess = ess,
            rt = rt_draws,
            inf = inf_draws,
            rep = rep_draws,
            nowcast = nc_draws,
            final_state = final_state,
            final_lrt = final_lrt,
            final_dtail = final_dtail,
        )
end

@testset "C structs keep the layout of clib/test/test_clib.c" begin
    Sys.WORD_SIZE == 64 && @test (
        sizeof(CLib.CSmcSpec), sizeof(CLib.CSmcOut),
        sizeof(CLib.CSmc2Spec), sizeof(CLib.CSmc2Out),
    ) == (248, 80, 336, 136)
end

@testset "ComposableRecurrencesCLib v2 SMC & SMC2" begin
    @test CLib.cr_abi_version() == Int32(2)

    @testset "cr_compose_delays" begin
        d1 = Float64[0.2, 0.5, 0.3]
        d2 = Float64[0.1, 0.6, 0.3]
        expected = Float64[
            0.02,
            0.2 * 0.6 + 0.5 * 0.1,
            0.2 * 0.3 + 0.5 * 0.6 + 0.3 * 0.1,
            0.5 * 0.3 + 0.3 * 0.6,
            0.09,
        ]
        packed = vcat(d1, d2)
        lens = Int32[3, 3]
        out = zeros(Float64, 1, 5)
        rc = CLib.cr_compose_delays(
            pointer(out), pointer(packed), pointer(lens), Int32(2), Int32(1)
        )
        @test rc == CLib.CR_OK
        @test vec(out) ≈ expected atol = 1.0e-12

        m1 = Float64[0.4 0.6; 0.8 0.2] # 2 x 2 col-major
        m2 = Float64[0.5 0.5; 0.25 0.75] # 2 x 2 col-major
        packed2 = vcat(vec(m1), vec(m2))
        lens2 = Int32[2, 2]
        out2 = zeros(Float64, 2, 3)
        rc2 = GC.@preserve out2 packed2 lens2 CLib.cr_compose_delays(
            pointer(out2), pointer(packed2), pointer(lens2), Int32(2), Int32(2)
        )
        @test rc2 == CLib.CR_OK
        @test out2[1, :] ≈ [0.2, 0.5, 0.3] atol = 1.0e-12
        @test out2[2, :] ≈ [0.2, 0.65, 0.15] atol = 1.0e-12
    end

    @testset "Schur-Cohn AR(p) stability" begin
        @test CLib._ar_is_stable(Float64[0.95])
        @test CLib._ar_is_stable(Float64[1.0])
        @test !CLib._ar_is_stable(Float64[1.05])
        @test CLib._ar_is_stable(Float64[1.3, -0.3])
        @test CLib._ar_is_stable(Float64[0.7, 0.2])
        @test !CLib._ar_is_stable(Float64[1.2, 0.2])
        @test !CLib._ar_is_stable(Float64[0.0, 1.05])
    end

    @testset "NB-only, truncation nowcast, delay chains, AR(2) & DOW" begin
        gi = Float64[0.25, 0.5, 0.25]
        pre_delay = Float64[0.4, 0.6]
        rep_delay = Float64[0.3, 0.5, 0.2]
        full_delay = Float64[
            0.4 * 0.3,
            0.4 * 0.5 + 0.6 * 0.3,
            0.4 * 0.2 + 0.6 * 0.5,
            0.6 * 0.2,
        ]
        n_days = 24
        true_rt = vcat(fill(1.4, 12), fill(0.8, 12))
        hist0 = Float64[20.0, 24.0, 28.0]
        rec = Recurrence(gi)
        inf = rec(true_rt; history = reshape(hist0, 1, :))
        dow_true = Float64[1.25, 1.15, 1.0, 1.0, 1.1, 0.75, 0.75]
        expected = zeros(Float64, n_days)
        inf_pad = vcat(hist0, vec(inf))
        for t in 1:n_days
            s = 0.0
            for d in 1:length(full_delay)
                s += full_delay[d] * inf_pad[3 + t - (d - 1)]
            end
            expected[t] = s * dow_true[((t - 1) % 7) + 1]
        end
        trunc_pmf = Float64[0.25, 0.35, 0.25, 0.15]
        obs_cases = zeros(Float64, 1, n_days)
        for t in 1:n_days
            age = n_days - t
            q = sum(trunc_pmf[1:min(age + 1, length(trunc_pmf))])
            obs_cases[1, t] = round(expected[t] * q)
        end

        S, T, P = 1, n_days, 128
        ar_order = 2
        phi = Float64[1.2, -0.25]
        mu_lr = Float64[log(1.35)]
        rho = Float64[1.0]
        kd_ref = Ref(
            CLib.CKernelDesc(CLib.CR_KERNEL_FIXED, Int32(3), Int32(0), Int32(0), pointer(gi))
        )
        coup_ref = Ref(
            CLib.CCouplingDesc(
                CLib.CR_COUPLING_IDENTITY, Int32(0), Int32(0), Int32(0),
                Ptr{Float64}(C_NULL), Ptr{Int32}(C_NULL), Ptr{Int32}(C_NULL),
            )
        )
        del_mat = reshape(copy(full_delay), 1, :)
        h_mat = reshape(copy(hist0), 1, :)

        GC.@preserve gi kd_ref coup_ref phi obs_cases del_mat trunc_pmf dow_true rho h_mat mu_lr begin
            spec_zero = CLib.CSmcSpec(
                Base.unsafe_convert(Ptr{CLib.CKernelDesc}, kd_ref),
                Base.unsafe_convert(Ptr{CLib.CCouplingDesc}, coup_ref),
                Int32(0), Int32(3), Ptr{CLib.CModifierDesc}(C_NULL),
                Int32(S), Int32(T), Int32(P), Int32(0), Int32(4), Int32(4),
                Int32(1), Int32(3), Int32(3), Int32(0), Int32(ar_order), Int32(7), Int32(0), Int32(32),
                UInt64(42), 0.0, 0.1, pointer(phi), 0.0, 0.2, 0.5,
                pointer(obs_cases), Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL),
                pointer(del_mat), pointer(trunc_pmf), pointer(dow_true),
                pointer(rho), Ptr{Float64}(C_NULL), pointer(h_mat),
                Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL),
                pointer(mu_lr),
            )
            rc_zero, _, _ = make_smc_run(spec_zero, S, T, P, ar_order, 3, 0, 4, 32)
            @test rc_zero != CLib.CR_OK

            spec_nb = CLib.CSmcSpec(
                Base.unsafe_convert(Ptr{CLib.CKernelDesc}, kd_ref),
                Base.unsafe_convert(Ptr{CLib.CCouplingDesc}, coup_ref),
                Int32(0), Int32(3), Ptr{CLib.CModifierDesc}(C_NULL),
                Int32(S), Int32(T), Int32(P), Int32(0), Int32(4), Int32(4),
                Int32(1), Int32(3), Int32(3), Int32(0), Int32(ar_order), Int32(7), Int32(0), Int32(32),
                UInt64(42), 0.0, 0.12, pointer(phi), 15.0, 0.25, 0.5,
                pointer(obs_cases), Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL),
                pointer(del_mat), pointer(trunc_pmf), pointer(dow_true),
                pointer(rho), Ptr{Float64}(C_NULL), pointer(h_mat),
                Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL),
                pointer(mu_lr),
            )
            rc_ok, out_s, res = make_smc_run(spec_nb, S, T, P, ar_order, 3, 0, 4, 32)
            @test rc_ok == CLib.CR_OK
            @test isfinite(out_s.log_lik)
            @test out_s.keep_tail == Int32(3)
            # Final day nowcast exceeds truncated count
            @test sum(res.nowcast[1, n_days, :]) / 32.0 > obs_cases[1, n_days]
            # First-half R_t exceeds late R_t
            early_r = sum(res.rt[1, 5:10, :]) / (6 * P)
            late_r = sum(res.rt[1, 18:23, :]) / (6 * P)
            @test early_r > late_r + 0.2

            # Triangle + pre_delay chain
            pre_mat = reshape(copy(pre_delay), 1, :)
            rep_mat = reshape(copy(rep_delay), 1, :)
            n_lags = 3
            tri_full = zeros(Float64, 1, n_lags, n_days + 4)
            # Pre-delay maps infections to expected onsets (tail 1 + T)
            tail_tr = length(pre_delay) - 1 + length(rep_delay) - 1
            onsets = zeros(Float64, tail_tr + n_days)
            for idx in 1:(tail_tr + n_days)
                t_abs_idx = idx - tail_tr # <= 0 is hist0
                for ld in 1:length(pre_delay)
                    src = t_abs_idx - (ld - 1)
                    val = src >= 1 ? inf[1, src] : hist0[max(1, 3 + src)]
                    onsets[idx] += pre_delay[ld] * val
                end
            end
            obs_tri = fill(NaN, 1, n_lags, tail_tr + n_days)
            for s_idx in 1:(tail_tr + n_days)
                for d_idx in 1:n_lags
                    if s_idx + (d_idx - 1) <= tail_tr + n_days
                        cal = (s_idx - tail_tr - 1) + (d_idx - 1)
                        w_dow = cal >= 0 ? dow_true[(cal % 7) + 1] : 1.0
                        obs_tri[1, d_idx, s_idx] = round(onsets[s_idx] * rep_delay[d_idx] * w_dow)
                    end
                end
            end
            GC.@preserve pre_mat rep_mat obs_tri begin
                spec_tr = CLib.CSmcSpec(
                    Base.unsafe_convert(Ptr{CLib.CKernelDesc}, kd_ref),
                    Base.unsafe_convert(Ptr{CLib.CCouplingDesc}, coup_ref),
                    Int32(0), Int32(3), Ptr{CLib.CModifierDesc}(C_NULL),
                    Int32(S), Int32(T), Int32(P), Int32(2), Int32(n_lags), Int32(0),
                    Int32(1), Int32(3), Int32(tail_tr), Int32(1), Int32(ar_order), Int32(7), Int32(0), Int32(24),
                    UInt64(99), 0.0, 0.1, pointer(phi), 15.0, 0.25, 0.5,
                    Ptr{Float64}(C_NULL), pointer(obs_tri), pointer(pre_mat),
                    pointer(rep_mat), Ptr{Float64}(C_NULL), pointer(dow_true),
                    pointer(rho), Ptr{Float64}(C_NULL), pointer(h_mat),
                    Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL),
                    pointer(mu_lr),
                )
                rc_tr, out_tr, res_tr = make_smc_run(spec_tr, S, T, P, ar_order, 3, 2, n_lags, 24)
                @test rc_tr == CLib.CR_OK
                @test isfinite(out_tr.log_lik)
                @test out_tr.keep_tail == Int32(3)
                @test sum(res_tr.rt[1, 5:10, :]) / (6 * P) > sum(res_tr.rt[1, 18:23, :]) / (6 * P) + 0.15
            end
        end
    end

    @testset "cr_smc2_run: empirical-cov RW, independent, DOW estimation, adaptive expansion" begin
        gi = Float64[0.25, 0.5, 0.25]
        delay = Float64[0.3, 0.5, 0.2]
        n_days = 28
        true_rt = vcat(fill(1.35, 14), fill(0.85, 14))
        hist0 = Float64[25.0, 28.0, 32.0]
        rec = Recurrence(gi)
        inf = rec(true_rt; history = reshape(hist0, 1, :))
        dow_true = Float64[1.2, 1.15, 1.05, 1.05, 1.15, 0.7, 0.7]
        obs_cases = zeros(Float64, 1, n_days)
        inf_pad = vcat(hist0, vec(inf))
        for t in 1:n_days
            s = 0.0
            for d in 1:length(delay)
                s += delay[d] * inf_pad[3 + t - (d - 1)]
            end
            obs_cases[1, t] = round(s * dow_true[((t - 1) % 7) + 1])
        end

        S, T, P_init, P_max, M = 1, n_days, 48, 96, 16
        ar_order = 1
        d_core = 3 + ar_order
        lo = Float64[0.0, 0.02, 0.85, 4.0]
        hi = Float64[0.08, 0.22, 1.0, 40.0]
        th_init = zeros(Float64, d_core, M)
        for m in 1:M, j in 1:d_core
            th_init[j, m] = lo[j] + (hi[j] - lo[j]) * ((m - 0.5) / M)
        end
        dow_init = zeros(Float64, 6, M)

        kd_ref = Ref(CLib.CKernelDesc(CLib.CR_KERNEL_FIXED, Int32(3), Int32(0), Int32(0), pointer(gi)))
        coup_ref = Ref(
            CLib.CCouplingDesc(
                CLib.CR_COUPLING_IDENTITY, Int32(0), Int32(0), Int32(0),
                Ptr{Float64}(C_NULL), Ptr{Int32}(C_NULL), Ptr{Int32}(C_NULL),
            )
        )
        del_mat = reshape(copy(delay), 1, :)
        h_mat = reshape(copy(hist0), 1, :)
        rho = Float64[1.0]
        mu_lr = Float64[log(1.3)]
        phi_dummy = Float64[0.95]

        GC.@preserve gi kd_ref coup_ref obs_cases del_mat h_mat rho mu_lr phi_dummy lo hi th_init dow_init begin
            base = CLib.CSmcSpec(
                Base.unsafe_convert(Ptr{CLib.CKernelDesc}, kd_ref),
                Base.unsafe_convert(Ptr{CLib.CCouplingDesc}, coup_ref),
                Int32(0), Int32(3), Ptr{CLib.CModifierDesc}(C_NULL),
                Int32(S), Int32(T), Int32(P_init), Int32(0), Int32(3), Int32(0),
                Int32(1), Int32(3), Int32(2), Int32(0), Int32(ar_order), Int32(7), Int32(0), Int32(16),
                UInt64(123), 0.0, 0.08, pointer(phi_dummy), 12.0, 0.25, 0.5,
                pointer(obs_cases), Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL),
                pointer(del_mat), Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL),
                pointer(rho), Ptr{Float64}(C_NULL), pointer(h_mat),
                Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL),
                pointer(mu_lr),
            )
            for prop_mode in (CLib.CR_PROPOSAL_RW_COV, CLib.CR_PROPOSAL_INDEPENDENT)
                spec2 = CLib.CSmc2Spec(
                    base,
                    Int32(P_max),
                    Int32(M),
                    Int32(2),
                    Int32(prop_mode),
                    Int32(1), # estimate_dow = 1
                    Int32(0),
                    0.99, # force adaptive expansion to P_max
                    0.0,
                    0.35,
                    pointer(lo),
                    pointer(hi),
                    Ptr{Float64}(C_NULL),
                    pointer(th_init),
                    pointer(dow_init),
                )
                ess = zeros(Float64, T)
                rt_draws = zeros(Float64, S, T, P_max)
                inf_draws = zeros(Float64, S, T, P_max)
                rep_draws = zeros(Float64, S, T, P_max)
                nc_draws = zeros(Float64, S, T, 16)
                final_state = zeros(Float64, 3, P_max)
                final_lrt = zeros(Float64, S, ar_order, P_max)
                final_dtail = zeros(Float64, S, 2, P_max)
                theta_draws = zeros(Float64, d_core, M)
                pll = zeros(Float64, M)
                dow_draws = zeros(Float64, 7, M)
                pf_out = CLib.CSmcOut(
                    0.0, Int32(0), Int32(0),
                    pointer(ess), pointer(rt_draws), pointer(inf_draws),
                    pointer(rep_draws), pointer(nc_draws),
                    pointer(final_state), pointer(final_lrt), pointer(final_dtail),
                )
                out2 = Ref(
                    CLib.CSmc2Out(
                        pf_out, 0.0, 0.0, 0.0, Int32(0), Int32(0),
                        pointer(theta_draws), pointer(pll), pointer(dow_draws),
                    )
                )
                spec2_ref = Ref(spec2)
                rc2 = GC.@preserve ess rt_draws inf_draws rep_draws nc_draws final_state final_lrt final_dtail theta_draws pll dow_draws spec2_ref begin
                    CLib.cr_smc2_run(
                        Base.unsafe_convert(Ptr{CLib.CSmc2Spec}, spec2_ref),
                        Base.unsafe_convert(Ptr{CLib.CSmc2Out}, out2),
                    )
                end
                @test rc2 == CLib.CR_OK
                o = out2[]
                @test isfinite(o.log_evidence)
                @test 1.0 <= o.outer_ess <= M
                @test o.final_n_particles == Int32(P_max)
                @test o.n_expansions >= Int32(1)
                @test all(theta_draws[4, :] .> 0.0)
                # Each DOW column sums to 7 (mean 1)
                for m in 1:M
                    @test sum(dow_draws[:, m]) ≈ 7.0 atol = 1.0e-10
                end
                # Weekend multiplier (days 6, 7) estimated below Monday (day 1)
                @test (sum(dow_draws[1, :]) / M) > (sum(dow_draws[6:7, :]) / (2 * M))
            end
        end
    end

    @testset "Pro audit regressions: exact log_lik, online expansion, AR(3), NB asymptotics, S=2" begin
        # 1. Exact deterministic log_lik without resampling on intermediate steps
        gi = Float64[0.25, 0.5, 0.25]
        delay = Float64[0.4, 0.6]
        hist0 = Float64[20.0, 24.0, 28.0]
        rec = Recurrence(gi)
        n_days = 6
        rt_const = fill(1.2, n_days)
        inf_det = rec(rt_const; history = reshape(hist0, 1, :))
        inf_pad = vcat(hist0, vec(inf_det))
        mu_rep = [
            0.4 * inf_pad[3 + t] + 0.6 * inf_pad[2 + t] for t in 1:n_days
        ]
        obs_det = Float64[round(m) for m in mu_rep]
        disp = 15.0
        exact_ll = sum(
            CLib._nb_logpmf(obs_det[t], mu_rep[t], disp) for t in 1:n_days
        )

        kd_ref = Ref(CLib.CKernelDesc(CLib.CR_KERNEL_FIXED, Int32(3), Int32(0), Int32(0), pointer(gi)))
        coup_ref = Ref(
            CLib.CCouplingDesc(
                CLib.CR_COUPLING_IDENTITY, Int32(0), Int32(0), Int32(0),
                Ptr{Float64}(C_NULL), Ptr{Int32}(C_NULL), Ptr{Int32}(C_NULL),
            )
        )
        del_mat = reshape(copy(delay), 1, :)
        obs_mat = reshape(copy(obs_det), 1, :)
        h_mat = reshape(copy(hist0), 1, :)
        phi1 = Float64[1.0]
        rho1 = Float64[1.0]
        mu_lr1 = Float64[log(1.2)]
        GC.@preserve gi kd_ref coup_ref del_mat obs_mat h_mat phi1 rho1 mu_lr1 begin
            # Note n_delay_tail = 0 with n_init_hist = 3 -> should auto-populate L_eff - 1 = 1 tail!
            sp_det = CLib.CSmcSpec(
                Base.unsafe_convert(Ptr{CLib.CKernelDesc}, kd_ref),
                Base.unsafe_convert(Ptr{CLib.CCouplingDesc}, coup_ref),
                Int32(0), Int32(3), Ptr{CLib.CModifierDesc}(C_NULL),
                Int32(1), Int32(n_days), Int32(16), Int32(0), Int32(2), Int32(0),
                Int32(1), Int32(3), Int32(0), Int32(0), Int32(1), Int32(0), Int32(0), Int32(0),
                UInt64(7), 0.0, 0.0, pointer(phi1), disp, 0.0, 0.5,
                pointer(obs_mat), Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL),
                pointer(del_mat), Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL),
                pointer(rho1), Ptr{Float64}(C_NULL), pointer(h_mat),
                Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL),
                pointer(mu_lr1),
            )
            rc_det, out_det, res_det = make_smc_run(sp_det, 1, n_days, 16, 1, 3, 0, 2, 0)
            @test rc_det == CLib.CR_OK
            @test out_det.log_lik ≈ exact_ll atol = 1.0e-8
            @test vec(res_det.rep[1, :, 1]) ≈ mu_rep atol = 1.0e-8

            # Validation guards: n_init_hist > 0 with NULL init_hist must fail cleanly
            sp_bad_ih = CLib.CSmcSpec(
                Base.unsafe_convert(Ptr{CLib.CKernelDesc}, kd_ref),
                Base.unsafe_convert(Ptr{CLib.CCouplingDesc}, coup_ref),
                Int32(0), Int32(3), Ptr{CLib.CModifierDesc}(C_NULL),
                Int32(1), Int32(n_days), Int32(16), Int32(0), Int32(2), Int32(0),
                Int32(1), Int32(3), Int32(0), Int32(0), Int32(1), Int32(0), Int32(0), Int32(0),
                UInt64(7), 0.0, 0.0, pointer(phi1), disp, 0.0, 0.5,
                pointer(obs_mat), Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL),
                pointer(del_mat), Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL),
                pointer(rho1), Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL),
                Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL),
                pointer(mu_lr1),
            )
            rc_bad_ih, _, _ = make_smc_run(sp_bad_ih, 1, n_days, 16, 1, 3, 0, 2, 0)
            @test rc_bad_ih == CLib.CR_ERR_NULL_PTR

            # Dimensions whose product passes the 32-bit sizes of the caller's
            # arrays are rejected before any array is wrapped.
            sp_huge = CLib.CSmcSpec(
                Base.unsafe_convert(Ptr{CLib.CKernelDesc}, kd_ref),
                Base.unsafe_convert(Ptr{CLib.CCouplingDesc}, coup_ref),
                Int32(0), Int32(3), Ptr{CLib.CModifierDesc}(C_NULL),
                Int32(1), Int32(2^20), Int32(2^12), Int32(0), Int32(2), Int32(0),
                Int32(1), Int32(3), Int32(0), Int32(0), Int32(1), Int32(0), Int32(0), Int32(0),
                UInt64(7), 0.0, 0.0, pointer(phi1), disp, 0.0, 0.5,
                pointer(obs_mat), Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL),
                pointer(del_mat), Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL),
                pointer(rho1), Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL),
                Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL),
                pointer(mu_lr1),
            )
            dummy = zeros(Float64, 1)
            out_huge = Ref(
                CLib.CSmcOut(
                    0.0, Int32(0), Int32(0), pointer(dummy), pointer(dummy),
                    pointer(dummy), pointer(dummy), Ptr{Float64}(C_NULL),
                    Ptr{Float64}(C_NULL), pointer(dummy), Ptr{Float64}(C_NULL),
                ),
            )
            spec_huge_ref = Ref(sp_huge)
            rc_huge = GC.@preserve dummy spec_huge_ref begin
                CLib.cr_smc_run(
                    Base.unsafe_convert(Ptr{CLib.CSmcSpec}, spec_huge_ref),
                    Base.unsafe_convert(Ptr{CLib.CSmcOut}, out_huge),
                )
            end
            @test rc_huge == CLib.CR_ERR_INVALID_DIM

            # Online resumption into cr_smc2_run with adaptive expansion P_init -> P_max
            obs_next = obs_mat[:, 1:4]
            lo_r = Float64[0.0, 0.01, 0.9, 5.0]
            hi_r = Float64[0.05, 0.15, 0.99, 25.0]
            th_r = zeros(Float64, 4, 8)
            for m in 1:8, j in 1:4
                th_r[j, m] = lo_r[j] + (hi_r[j] - lo_r[j]) * ((m - 0.5) / 8)
            end
            st_in = copy(res_det.final_state)
            lrt_in = copy(res_det.final_lrt)
            dt_in = copy(res_det.final_dtail)
            GC.@preserve obs_next lo_r hi_r th_r st_in lrt_in dt_in begin
                sp_res_base = CLib.CSmcSpec(
                    Base.unsafe_convert(Ptr{CLib.CKernelDesc}, kd_ref),
                    Base.unsafe_convert(Ptr{CLib.CCouplingDesc}, coup_ref),
                    Int32(0), Int32(3), Ptr{CLib.CModifierDesc}(C_NULL),
                    Int32(1), Int32(4), Int32(16), Int32(0), Int32(2), Int32(0),
                    Int32(n_days + 1), Int32(0), Int32(out_det.keep_tail), Int32(0), Int32(1), Int32(0), Int32(0), Int32(0),
                    UInt64(19), 0.0, 0.05, pointer(phi1), 15.0, 0.1, 0.5,
                    pointer(obs_next), Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL),
                    pointer(del_mat), Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL),
                    pointer(rho1), Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL),
                    pointer(st_in), pointer(lrt_in), pointer(dt_in),
                    pointer(mu_lr1),
                )
                P_max_r = 48
                spec2_r = CLib.CSmc2Spec(
                    sp_res_base, Int32(P_max_r), Int32(8), Int32(1),
                    CLib.CR_PROPOSAL_RW_DIAG, Int32(0), Int32(0),
                    0.99, 0.0, 0.5, pointer(lo_r), pointer(hi_r),
                    Ptr{Float64}(C_NULL), pointer(th_r), Ptr{Float64}(C_NULL),
                )
                ess_r = zeros(Float64, 4)
                rt_r = zeros(Float64, 1, 4, P_max_r)
                inf_r = zeros(Float64, 1, 4, P_max_r)
                rep_r = zeros(Float64, 1, 4, P_max_r)
                fst_r = zeros(Float64, 3, P_max_r)
                flrt_r = zeros(Float64, 1, 1, P_max_r)
                fdt_r = zeros(Float64, 1, 1, P_max_r)
                th_out = zeros(Float64, 4, 8)
                pll_out = zeros(Float64, 8)
                out2_r = Ref(
                    CLib.CSmc2Out(
                        CLib.CSmcOut(
                            0.0, Int32(0), Int32(0),
                            pointer(ess_r), pointer(rt_r), pointer(inf_r),
                            pointer(rep_r), Ptr{Float64}(C_NULL),
                            pointer(fst_r), pointer(flrt_r), pointer(fdt_r),
                        ),
                        0.0, 0.0, 0.0, Int32(0), Int32(0),
                        pointer(th_out), pointer(pll_out), Ptr{Float64}(C_NULL),
                    )
                )
                sp2_ref = Ref(spec2_r)
                rc_res = GC.@preserve ess_r rt_r inf_r rep_r fst_r flrt_r fdt_r th_out pll_out sp2_ref begin
                    CLib.cr_smc2_run(
                        Base.unsafe_convert(Ptr{CLib.CSmc2Spec}, sp2_ref),
                        Base.unsafe_convert(Ptr{CLib.CSmc2Out}, out2_r),
                    )
                end
                @test rc_res == CLib.CR_OK
                @test out2_r[].final_n_particles == Int32(P_max_r)
                @test isfinite(out2_r[].log_evidence)
            end

            # AR(3) with non-convex posterior mean safety + DOW-only d_free == 0 accounting
            obs_ar3 = reshape(vcat(obs_det, reverse(obs_det)), 1, 12)
            # Construct AR(3) particles whose mean can leave stationary region:
            # z_1 = 0.9*exp(i*0.2), z_3 = -0.8 -> polynomial 1 - phi1 z - phi2 z^2 - phi3 z^3
            # Also mix near positive and negative unit-root boundaries
            lo3 = Float64[0.0, 0.02, -0.5, -0.5, -0.5, 5.0]
            hi3 = Float64[0.05, 0.1, 1.5, 0.8, 0.6, 20.0]
            th3 = zeros(Float64, 6, 8)
            for m in 1:8
                th3[1, m] = 0.02
                th3[2, m] = 0.05
                th3[6, m] = 10.0
                if m <= 4
                    th3[3, m] = 1.4
                    th3[4, m] = -0.3
                    th3[5, m] = -0.15
                else
                    th3[3, m] = -0.3
                    th3[4, m] = 0.7
                    th3[5, m] = 0.55
                end
            end
            phi3 = Float64[0.8, 0.1, 0.0]
            GC.@preserve obs_ar3 lo3 hi3 th3 phi3 begin
                sp3_base = CLib.CSmcSpec(
                    Base.unsafe_convert(Ptr{CLib.CKernelDesc}, kd_ref),
                    Base.unsafe_convert(Ptr{CLib.CCouplingDesc}, coup_ref),
                    Int32(0), Int32(3), Ptr{CLib.CModifierDesc}(C_NULL),
                    Int32(1), Int32(12), Int32(16), Int32(0), Int32(2), Int32(0),
                    Int32(1), Int32(3), Int32(0), Int32(0), Int32(3), Int32(0), Int32(0), Int32(0),
                    UInt64(23), 0.0, 0.05, pointer(phi3), 10.0, 0.1, 0.5,
                    pointer(obs_ar3), Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL),
                    pointer(del_mat), Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL),
                    pointer(rho1), Ptr{Float64}(C_NULL), pointer(h_mat),
                    Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL),
                    pointer(mu_lr1),
                )
                spec2_3 = CLib.CSmc2Spec(
                    sp3_base, Int32(16), Int32(8), Int32(1),
                    CLib.CR_PROPOSAL_RW_COV, Int32(0), Int32(0),
                    0.15, 0.0, 0.5, pointer(lo3), pointer(hi3),
                    Ptr{Float64}(C_NULL), pointer(th3), Ptr{Float64}(C_NULL),
                )
                ess3 = zeros(Float64, 12)
                rt3 = zeros(Float64, 1, 12, 16)
                inf3 = zeros(Float64, 1, 12, 16)
                rep3 = zeros(Float64, 1, 12, 16)
                flrt3 = zeros(Float64, 1, 3, 16)
                th_out3 = zeros(Float64, 6, 8)
                pll3 = zeros(Float64, 8)
                out2_3 = Ref(
                    CLib.CSmc2Out(
                        CLib.CSmcOut(
                            0.0, Int32(0), Int32(0),
                            pointer(ess3), pointer(rt3), pointer(inf3),
                            pointer(rep3), Ptr{Float64}(C_NULL),
                            Ptr{Float64}(C_NULL), pointer(flrt3), Ptr{Float64}(C_NULL),
                        ),
                        0.0, 0.0, 0.0, Int32(0), Int32(0),
                        pointer(th_out3), pointer(pll3), Ptr{Float64}(C_NULL),
                    )
                )
                sp2_3_ref = Ref(spec2_3)
                rc_3 = GC.@preserve ess3 rt3 inf3 rep3 flrt3 th_out3 pll3 sp2_3_ref begin
                    CLib.cr_smc2_run(
                        Base.unsafe_convert(Ptr{CLib.CSmc2Spec}, sp2_3_ref),
                        Base.unsafe_convert(Ptr{CLib.CSmc2Out}, out2_3),
                    )
                end
                @test rc_3 == CLib.CR_OK
                @test isfinite(out2_3[].log_evidence)
            end

            # 2-strata coupled SMC + DOW-only d_free == 0 SMC2
            S2, T2 = 2, 10
            coup_mat2 = Float64[0.85 0.15; 0.15 0.85]
            coup2_ref = Ref(
                CLib.CCouplingDesc(
                    CLib.CR_COUPLING_DENSE, Int32(0), Int32(0), Int32(0),
                    pointer(coup_mat2), Ptr{Int32}(C_NULL), Ptr{Int32}(C_NULL),
                )
            )
            obs_s2 = repeat(obs_ar3[:, 1:T2], 2, 1)
            obs_s2[2, 5] = NaN
            del_s2 = repeat(del_mat, 2, 1)
            h_s2 = repeat(h_mat, 2, 1)
            rho_s2 = Float64[1.0, 0.8]
            mu_s2 = Float64[log(1.2), log(1.1)]
            lo_fixed = Float64[0.0, 0.05, 0.95, 10.0]
            hi_fixed = Float64[0.0, 0.05, 0.95, 10.0]
            th_fixed = repeat(lo_fixed, 1, 8)
            z_fixed = zeros(Float64, 6, 8)
            dow_s2 = ones(Float64, 7)
            GC.@preserve coup_mat2 coup2_ref obs_s2 del_s2 h_s2 rho_s2 mu_s2 lo_fixed hi_fixed th_fixed z_fixed dow_s2 begin
                sp_s2 = CLib.CSmcSpec(
                    Base.unsafe_convert(Ptr{CLib.CKernelDesc}, kd_ref),
                    Base.unsafe_convert(Ptr{CLib.CCouplingDesc}, coup2_ref),
                    Int32(0), Int32(6), Ptr{CLib.CModifierDesc}(C_NULL),
                    Int32(S2), Int32(T2), Int32(24), Int32(0), Int32(2), Int32(0),
                    Int32(1), Int32(3), Int32(0), Int32(0), Int32(1), Int32(7), Int32(0), Int32(0),
                    UInt64(31), 0.02, 0.05, pointer(phi1), 10.0, 0.1, 0.5,
                    pointer(obs_s2), Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL),
                    pointer(del_s2), Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL),
                    pointer(rho_s2), Ptr{Float64}(C_NULL), pointer(h_s2),
                    Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL),
                    pointer(mu_s2),
                )
                # Notice dow_w is NULL above -> sp_s2 fixed DOW must be rejected with CR_ERR_NULL_PTR
                rc_null_dw, _, _ = make_smc_run(sp_s2, S2, T2, 24, 1, 6, 0, 2, 0)
                @test rc_null_dw == CLib.CR_ERR_NULL_PTR

                sp_s2_ok = CLib.CSmcSpec(
                    Base.unsafe_convert(Ptr{CLib.CKernelDesc}, kd_ref),
                    Base.unsafe_convert(Ptr{CLib.CCouplingDesc}, coup2_ref),
                    Int32(0), Int32(6), Ptr{CLib.CModifierDesc}(C_NULL),
                    Int32(S2), Int32(T2), Int32(24), Int32(0), Int32(2), Int32(0),
                    Int32(1), Int32(3), Int32(0), Int32(0), Int32(1), Int32(7), Int32(0), Int32(0),
                    UInt64(31), 0.02, 0.05, pointer(phi1), 10.0, 0.1, 0.5,
                    pointer(obs_s2), Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL),
                    pointer(del_s2), Ptr{Float64}(C_NULL), pointer(dow_s2),
                    pointer(rho_s2), Ptr{Float64}(C_NULL), pointer(h_s2),
                    Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL), Ptr{Float64}(C_NULL),
                    pointer(mu_s2),
                )
                rc_s2, out_s2, _ = make_smc_run(sp_s2_ok, S2, T2, 24, 1, 6, 0, 2, 0)
                @test rc_s2 == CLib.CR_OK
                @test isfinite(out_s2.log_lik)

                # DOW-only SMC2 (d_free == 0) must track acceptance rate > 0
                sp2_df = CLib.CSmc2Spec(
                    sp_s2, Int32(24), Int32(8), Int32(2),
                    CLib.CR_PROPOSAL_RW_COV, Int32(1), Int32(0),
                    0.0, 0.0, 0.08, pointer(lo_fixed), pointer(hi_fixed),
                    Ptr{Float64}(C_NULL), pointer(th_fixed), pointer(z_fixed),
                )
                ess_d = zeros(Float64, T2)
                rt_d = zeros(Float64, S2, T2, 24)
                inf_d = zeros(Float64, S2, T2, 24)
                rep_d = zeros(Float64, S2, T2, 24)
                fst_d = zeros(Float64, 6, 24)
                flrt_d = zeros(Float64, S2, 1, 24)
                fdt_d = zeros(Float64, S2, 1, 24)
                th_d = zeros(Float64, 4, 8)
                pll_d = zeros(Float64, 8)
                dow_d = zeros(Float64, 7, 8)
                out2_d = Ref(
                    CLib.CSmc2Out(
                        CLib.CSmcOut(
                            0.0, Int32(0), Int32(0),
                            pointer(ess_d), pointer(rt_d), pointer(inf_d),
                            pointer(rep_d), Ptr{Float64}(C_NULL),
                            pointer(fst_d), pointer(flrt_d), pointer(fdt_d),
                        ),
                        0.0, 0.0, 0.0, Int32(0), Int32(0),
                        pointer(th_d), pointer(pll_d), pointer(dow_d),
                    )
                )
                sp2_d_ref = Ref(sp2_df)
                rc_df = GC.@preserve ess_d rt_d inf_d rep_d fst_d flrt_d fdt_d th_d pll_d dow_d sp2_d_ref begin
                    CLib.cr_smc2_run(
                        Base.unsafe_convert(Ptr{CLib.CSmc2Spec}, sp2_d_ref),
                        Base.unsafe_convert(Ptr{CLib.CSmc2Out}, out2_d),
                    )
                end
                @test rc_df == CLib.CR_OK
                @test 0.0 < out2_d[].accept_rate <= 1.0
            end
        end

        # Negative Binomial asymptotic large-dispersion stability & mu < 0 rejection
        @test CLib._nb_logpmf(5.0, -1.0, 10.0) == -Inf
        @test CLib._nb_logpmf(5.0, NaN, 10.0) == -Inf
        @test CLib._nb_logpmf(NaN, 5.0, 10.0) == 0.0
        @test CLib._nb_logpmf(Inf, 5.0, 10.0) == -Inf
        ll_huge_disp = CLib._nb_logpmf(12.0, 10.0, 1.0e16)
        ll_pois_ref = 12.0 * log(10.0) - 10.0 - CLib.loggamma(13.0)
        @test ll_huge_disp ≈ ll_pois_ref atol = 1.0e-10
    end
end
