#include "../include/composablerecurrences.h"

#include <math.h>
#include <stdio.h>
#include <string.h>

#ifdef _WIN32
#include <windows.h>
typedef HMODULE lib_t;
static lib_t open_lib(const char *p) {
    char buf[4096];
    size_t i = 0;
    for (; p[i] != '\0' && i + 1 < sizeof(buf); ++i) {
        buf[i] = (p[i] == '/') ? '\\' : p[i];
    }
    buf[i] = '\0';
    return LoadLibraryA(buf);
}
static void *sym_lib(lib_t h, const char *n) { return (void *)GetProcAddress(h, n); }
static void print_open_err(const char *p) {
    fprintf(stderr, "failed to load %s (win32 err %lu)\n", p, (unsigned long)GetLastError());
}
#else
#include <dlfcn.h>
typedef void *lib_t;
static lib_t open_lib(const char *p) { return dlopen(p, RTLD_NOW | RTLD_LOCAL); }
static void *sym_lib(lib_t h, const char *n) { return dlsym(h, n); }
static void print_open_err(const char *p) {
    const char *e = dlerror();
    fprintf(stderr, "failed to load %s: %s\n", p, e ? e : "unknown error");
}
#endif

static int g_failures = 0;

static void expect_eq_int(const char *name, int32_t got, int32_t want) {
    if (got != want) {
        fprintf(stderr, "FAIL %s: got %d, want %d\n", name, (int)got, (int)want);
        g_failures++;
    }
}

static void expect_near(const char *name, double got, double want, double tol) {
    double scale = fabs(want) > 1.0 ? fabs(want) : 1.0;
    if (!(fabs(got - want) <= tol * scale)) {
        fprintf(stderr, "FAIL %s: got %.12f, want %.12f\n", name, got, want);
        g_failures++;
    }
}

typedef int32_t (*abi_fn)(void);
typedef int32_t (*sizes_fn)(
    int32_t *, int32_t *, const cr_kernel_t *, int32_t, const cr_modifier_t *, int32_t
);
typedef int32_t (*run_fn)(
    double *, double *, double *, double *, const cr_kernel_t *,
    const cr_coupling_t *, int32_t, const cr_modifier_t *, const cr_param_t *,
    const cr_param_t *, const double *, int32_t, const double *, int32_t,
    int32_t, int32_t
);
typedef int32_t (*particles_fn)(
    double *, double *, double *, double *, const cr_kernel_t *,
    const cr_coupling_t *, int32_t, const cr_modifier_t *, const cr_param_t *,
    const cr_param_t *, const double *, int32_t, int32_t, const double *,
    int32_t, int32_t, int32_t, int32_t
);
typedef int32_t (*simple_fn)(
    double *, const double *, int32_t, const double *, const double *,
    const double *, const double *, int32_t, int32_t, int32_t
);
typedef int32_t (*depl_fn)(
    double *, double *, const double *, int32_t, const double *, const double *,
    int32_t, int32_t, double, const double *, const double *, const double *,
    int32_t, int32_t, int32_t
);
typedef int32_t (*conv_fn)(
    double *, const double *, const cr_kernel_t *, const cr_param_t *,
    const double *, int32_t, int32_t, int32_t, int32_t, int32_t
);
typedef int32_t (*contrib_fn)(
    double *, const double *, int32_t, const cr_kernel_t *, const cr_param_t *,
    const double *, int32_t, int32_t, int32_t, int32_t, int32_t
);
typedef int32_t (*table_contrib_fn)(
    double *, const double *, int32_t, int32_t, int32_t, int32_t, int32_t
);
typedef int32_t (*win_fn)(
    double *, const double *, const int32_t *, const int32_t *, int32_t,
    int32_t, int32_t
);
typedef int32_t (*growth_fn)(
    double *, double *, double *, const double *, int32_t, const double *,
    const double *, double, int32_t, int32_t
);
typedef int32_t (*compose_delays_fn)(
    double *, const double *, const int32_t *, int32_t, int32_t
);
typedef int32_t (*smc_run_fn)(const cr_smc_spec_t *, cr_smc_out_t *);
typedef int32_t (*smc2_run_fn)(const cr_smc2_spec_t *, cr_smc2_out_t *);

/* The Julia structs of clib/src/smc.jl (CSmcSpec, CSmcOut, CSmc2Spec,
 * CSmc2Out) have these sizes on a 64-bit target; clib/test/runtests.jl
 * checks the same numbers, so a field added on one side only fails a build. */
_Static_assert(sizeof(void *) != 8 || sizeof(cr_smc_spec_t) == 248,
               "cr_smc_spec_t drifted from CSmcSpec");
_Static_assert(sizeof(void *) != 8 || sizeof(cr_smc_out_t) == 80,
               "cr_smc_out_t drifted from CSmcOut");
_Static_assert(sizeof(void *) != 8 || sizeof(cr_smc2_spec_t) == 336,
               "cr_smc2_spec_t drifted from CSmc2Spec");
_Static_assert(sizeof(void *) != 8 || sizeof(cr_smc2_out_t) == 136,
               "cr_smc2_out_t drifted from CSmc2Out");

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "usage: %s <path-to-libcomposablerecurrences>\n", argv[0]);
        return 2;
    }
    lib_t lib = open_lib(argv[1]);
    if (!lib) {
        print_open_err(argv[1]);
        return 3;
    }

    abi_fn f_abi = (abi_fn)sym_lib(lib, "cr_abi_version");
    sizes_fn f_sizes = (sizes_fn)sym_lib(lib, "cr_recurrence_sizes");
    run_fn f_run = (run_fn)sym_lib(lib, "cr_recurrence_run");
    particles_fn f_particles =
        (particles_fn)sym_lib(lib, "cr_recurrence_step_particles");
    simple_fn f_simple = (simple_fn)sym_lib(lib, "cr_recurrence_simple");
    depl_fn f_depl = (depl_fn)sym_lib(lib, "cr_recurrence_depletion");
    conv_fn f_conv = (conv_fn)sym_lib(lib, "cr_convolve");
    contrib_fn f_contrib = (contrib_fn)sym_lib(lib, "cr_contributions");
    table_contrib_fn f_tab_contrib =
        (table_contrib_fn)sym_lib(lib, "cr_table_contributions");
    win_fn f_win = (win_fn)sym_lib(lib, "cr_window_sums");
    growth_fn f_growth = (growth_fn)sym_lib(lib, "cr_growth");
    compose_delays_fn f_compose =
        (compose_delays_fn)sym_lib(lib, "cr_compose_delays");
    smc_run_fn f_smc = (smc_run_fn)sym_lib(lib, "cr_smc_run");
    smc2_run_fn f_smc2 = (smc2_run_fn)sym_lib(lib, "cr_smc2_run");

    if (!f_abi || !f_sizes || !f_run || !f_particles || !f_simple || !f_depl ||
        !f_conv || !f_contrib || !f_tab_contrib || !f_win || !f_growth ||
        !f_compose || !f_smc || !f_smc2) {
        fprintf(stderr, "missing one or more C symbols\n");
        return 4;
    }

    /* 1. ABI & validation errors */
    expect_eq_int("abi_version", f_abi(), CR_ABI_VERSION);
    expect_eq_int(
        "null_out_rejected",
        f_simple(NULL, NULL, 2, NULL, NULL, NULL, NULL, 0, 1, 4),
        CR_ERR_NULL_PTR
    );
    double dummy[4] = {0};
    expect_eq_int(
        "bad_dim_rejected",
        f_simple(dummy, dummy, 0, NULL, dummy, NULL, NULL, 0, 1, 4),
        CR_ERR_INVALID_DIM
    );

    /* 2. Simple recurrence & depletion conservation */
    const double gi[2] = {0.6, 0.4};
    const double r1[4] = {1.5, 1.4, 1.2, 1.0};
    const double h1[2] = {2.0, 3.0};
    double y_lin[4] = {0};
    expect_eq_int(
        "simple_1d",
        f_simple(y_lin, gi, 2, NULL, r1, NULL, h1, 2, 1, 4),
        CR_OK
    );
    /* Step 1: 1.5 * (0.6 * 3.0 + 0.4 * 2.0) = 1.5 * 2.6 = 3.9 */
    expect_near("simple_step1", y_lin[0], 3.9, 1e-12);

    const double pop1 = 100.0;
    double y_dep[4] = {0};
    double pool_end = 0.0;
    expect_eq_int(
        "depl_hazard",
        f_depl(
            y_dep, &pool_end, gi, 2, NULL, &pop1, 0, CR_FORM_HAZARD, 1.0,
            r1, NULL, h1, 2, 1, 4
        ),
        CR_OK
    );
    double sum_inf = y_dep[0] + y_dep[1] + y_dep[2] + y_dep[3];
    expect_near("depl_conservation", 100.0 - sum_inf, pool_end, 1e-10);

    /* 3. Convolution & exact transpose inner-product identity <c(x), u> = <x, c'(u)> */
    const double w[3] = {0.2, 0.5, 0.3};
    const double x_in[5] = {1.0, 2.5, 3.0, 1.5, 4.0};
    const double u_in[5] = {0.7, 1.1, 0.4, 0.9, 1.3};
    double cx[5] = {0}, ctu[5] = {0};
    cr_kernel_t k_conv = {CR_KERNEL_FIXED, 3, 0, 0, w};
    expect_eq_int(
        "conv_fwd",
        f_conv(cx, x_in, &k_conv, NULL, NULL, 0, 1, 1, 5, 0),
        CR_OK
    );
    expect_eq_int(
        "conv_tr",
        f_conv(ctu, u_in, &k_conv, NULL, NULL, 0, 1, 1, 5, 1),
        CR_OK
    );
    double dot1 = 0.0, dot2 = 0.0;
    for (int i = 0; i < 5; ++i) {
        dot1 += cx[i] * u_in[i];
        dot2 += x_in[i] * ctu[i];
    }
    expect_near("conv_adjoint_identity", dot1, dot2, 1e-12);

    /* Sub-window convolution with start_time = 3 matches columns 3..5 of full */
    double cx_late[3] = {0};
    expect_eq_int(
        "conv_late_start",
        f_conv(cx_late, x_in, &k_conv, NULL, NULL, 0, 3, 1, 3, 0),
        CR_OK
    );
    for (int i = 0; i < 3; ++i) {
        expect_near("conv_late_val", cx_late[i], cx[2 + i], 1e-12);
    }

    /* Primary time-varying kernel recurrence from start_time = 1 + resume at t = 2 */
    const double k_pri_data[8] = {
        0.6, 0.4, 0.5, 0.5, 0.7, 0.3, 0.55, 0.45
    }; /* 2 lags x 4 times */
    cr_kernel_t k_pri = {CR_KERNEL_TIME_PRIMARY, 2, 4, 0, k_pri_data};
    const double add_pri[4] = {2.0, 0.5, 0.0, 0.0};
    cr_param_t p_add_pri = cr_param_time_varying(add_pri);
    cr_param_t p_gain_pri = cr_param_scalar(1.2);
    double y_pri_full[4] = {0}, y_pri_a[1] = {0}, y_pri_b[3] = {0};
    double st_pri[8] = {0};
    expect_eq_int(
        "pri_full",
        f_run(
            y_pri_full, NULL, NULL, NULL, &k_pri, NULL, 0, NULL,
            &p_gain_pri, &p_add_pri, NULL, 0, NULL, 1, 1, 4
        ),
        CR_OK
    );
    expect_eq_int(
        "pri_step1",
        f_run(
            y_pri_a, st_pri, NULL, NULL, &k_pri, NULL, 0, NULL,
            &p_gain_pri, &p_add_pri, NULL, 0, NULL, 1, 1, 1
        ),
        CR_OK
    );
    expect_eq_int(
        "pri_resume_t2",
        f_run(
            y_pri_b, st_pri, NULL, NULL, &k_pri, NULL, 0, NULL,
            &p_gain_pri, &p_add_pri, NULL, 0, st_pri, 2, 1, 3
        ),
        CR_OK
    );
    expect_near("pri_match_1", y_pri_a[0], y_pri_full[0], 1e-12);
    for (int i = 0; i < 3; ++i) {
        expect_near("pri_match_rest", y_pri_b[i], y_pri_full[1 + i], 1e-12);
    }

    /* 4. Sparse 0-based CSC coupling == Dense coupling + State split/resume */
    /* K = [0.9 0.1; 0.2 0.8] in column-major: {0.9, 0.2, 0.1, 0.8} */
    const double K_dense[4] = {0.9, 0.2, 0.1, 0.8};
    const int32_t colptr[3] = {0, 2, 4};
    const int32_t rowind[4] = {0, 1, 0, 1};
    cr_kernel_t k_rec = {CR_KERNEL_FIXED, 2, 0, 0, gi};
    cr_coupling_t c_dense = {CR_COUPLING_DENSE, 0, 0, 0, K_dense, NULL, NULL};
    cr_coupling_t c_csc = {CR_COUPLING_CSC, 0, 4, 0, K_dense, colptr, rowind};

    const double pops[2] = {300.0, 500.0};
    const double doses[6] = {0.0, 10.0, 10.0, 10.0, 5.0, 5.0};
    cr_flow_t flows[2];
    memset(flows, 0, sizeof(flows));
    flows[0].from_pool = 1;
    flows[0].to_pool = 2;
    flows[0].form = CR_FORM_TRUNCATE;
    flows[0].demand = cr_param_time_varying(doses);
    flows[1].from_pool = 2;
    flows[1].to_pool = 1;
    flows[1].form = CR_FORM_HAZARD;
    flows[1].demand = cr_param_scalar(0.05);

    const double draw_w[2] = {1.0, 0.3};
    const double M_move[4] = {0.95, 0.05, 0.08, 0.92};
    const int32_t grp_off[2] = {0, 2};
    const int32_t grp_str[2] = {0, 1};

    cr_modifier_t mods[3];
    memset(mods, 0, sizeof(mods));
    /* Stage 1: 2-pool vaccination + waning depletion */
    mods[0].kind = CR_MOD_DEPLETION;
    mods[0].n_pools = 2;
    mods[0].draw_form = CR_FORM_HAZARD;
    mods[0].form_param = 1.0;
    mods[0].param1 = cr_param_per_stratum(pops);
    mods[0].weights = draw_w;
    mods[0].n_flows = 2;
    mods[0].flows = flows;
    /* Stage 2: Spatial movement */
    mods[1].kind = CR_MOD_REDISTRIBUTE;
    mods[1].is_kernel = 0;
    mods[1].matrix = M_move;
    /* Stage 3: Scale + clamp */
    mods[2].kind = CR_MOD_SCALE_CLAMP;
    mods[2].param1 = cr_param_scalar(1.0);
    mods[2].param2 = cr_param_scalar(0.0);
    mods[2].clamp_lo = 0.0;
    mods[2].clamp_hi = 1000.0;

    int32_t state_len = 0, trace_rows = 0;
    expect_eq_int(
        "pipeline_sizes",
        f_sizes(&state_len, &trace_rows, &k_rec, 3, mods, 2),
        CR_OK
    );
    /* state_len = S*L + S*n_pools + S = 2*2 + 2*2 + 2 = 10; trace_rows = 6 */
    expect_eq_int("pipeline_state_len", state_len, 10);
    expect_eq_int("pipeline_trace_rows", trace_rows, 6);

    /* cr_recurrence_sizes accepts NULL parameter data pointers before alloc */
    cr_modifier_t unalloc_mod;
    memset(&unalloc_mod, 0, sizeof(unalloc_mod));
    unalloc_mod.kind = CR_MOD_DEPLETION;
    unalloc_mod.n_pools = 1;
    unalloc_mod.draw_form = CR_FORM_HAZARD;
    unalloc_mod.form_param = 1.0;
    unalloc_mod.param1 = cr_param_per_stratum(NULL);
    int32_t sl2 = 0, tr2 = 0;
    expect_eq_int(
        "sizes_null_param_data",
        f_sizes(&sl2, &tr2, &k_rec, 1, &unalloc_mod, 2),
        CR_OK
    );
    expect_eq_int("sizes_null_param_sl", sl2, 6);

    const double r2[12] = {
        1.4, 1.2, 1.4, 1.2, 1.3, 1.1, 1.3, 1.1, 1.0, 0.9, 1.0, 0.9
    };
    const double seed2[4] = {3.0, 1.0, 4.0, 2.0};
    cr_param_t gain2 = cr_param_strata_time(r2);

    double y_full_dense[12] = {0}, y_full_csc[12] = {0};
    double pressure_full[12] = {0}, trace_full[64] = {0};
    expect_eq_int(
        "run_full_dense",
        f_run(
            y_full_dense, NULL, pressure_full, trace_full, &k_rec, &c_dense,
            3, mods, &gain2, NULL, seed2, 2, NULL, 1, 2, 6
        ),
        CR_OK
    );
    expect_eq_int(
        "run_full_csc",
        f_run(
            y_full_csc, NULL, NULL, NULL, &k_rec, &c_csc,
            3, mods, &gain2, NULL, seed2, 2, NULL, 1, 2, 6
        ),
        CR_OK
    );
    for (int i = 0; i < 12; ++i) {
        expect_near("csc_matches_dense", y_full_csc[i], y_full_dense[i], 1e-12);
    }

    /* Split at t = 3 using caller-owned state buffer and resume t = 4..6 */
    double state_buf[32] = {0};
    double y_part1[6] = {0}, y_part2[6] = {0};
    expect_eq_int(
        "run_split_part1",
        f_run(
            y_part1, state_buf, NULL, NULL, &k_rec, &c_csc,
            3, mods, &gain2, NULL, seed2, 2, NULL, 1, 2, 3
        ),
        CR_OK
    );
    expect_eq_int(
        "run_split_part2",
        f_run(
            y_part2, state_buf, NULL, NULL, &k_rec, &c_csc,
            3, mods, &gain2, NULL, NULL, 0, state_buf, 4, 2, 3
        ),
        CR_OK
    );
    for (int i = 0; i < 6; ++i) {
        expect_near("resume_part1", y_part1[i], y_full_dense[i], 1e-12);
        expect_near("resume_part2", y_part2[i], y_full_dense[6 + i], 1e-12);
    }

    /* Allocate stage check: group total forces sum across strata == 25.0 */
    cr_modifier_t alloc_mod;
    memset(&alloc_mod, 0, sizeof(alloc_mod));
    alloc_mod.kind = CR_MOD_ALLOCATE;
    alloc_mod.n_groups = 1;
    alloc_mod.group_offsets = grp_off;
    alloc_mod.group_strata = grp_str;
    alloc_mod.param1 = cr_param_scalar(25.0);
    double y_alloc[6] = {0};
    expect_eq_int(
        "run_allocate",
        f_run(
            y_alloc, NULL, NULL, NULL, &k_rec, &c_dense,
            1, &alloc_mod, &gain2, NULL, seed2, 2, NULL, 1, 2, 3
        ),
        CR_OK
    );
    for (int t = 0; t < 3; ++t) {
        expect_near(
            "allocate_group_sum",
            y_alloc[2 * t] + y_alloc[2 * t + 1], 25.0, 1e-12
        );
    }

    /* Non-monotonic group_offsets must be rejected cleanly with INVALID_ARG */
    const int32_t bad_off[3] = {0, 1000, 1};
    cr_modifier_t bad_alloc = alloc_mod;
    bad_alloc.n_groups = 2;
    bad_alloc.group_offsets = bad_off;
    expect_eq_int(
        "bad_alloc_offsets_rejected",
        f_run(
            y_alloc, NULL, NULL, NULL, &k_rec, &c_dense,
            1, &bad_alloc, &gain2, NULL, seed2, 2, NULL, 1, 2, 3
        ),
        CR_ERR_INVALID_ARG
    );

    /* CR_MOD_RECENT_EXP chained BEFORE CR_MOD_DEPLETION records post-depletion y */
    cr_modifier_t rec_dep[2];
    memset(rec_dep, 0, sizeof(rec_dep));
    rec_dep[0].kind = CR_MOD_RECENT_EXP;
    rec_dep[0].n_groups = 1;
    rec_dep[0].param1 = cr_param_scalar(-0.05);
    rec_dep[1].kind = CR_MOD_DEPLETION;
    rec_dep[1].n_pools = 1;
    rec_dep[1].draw_form = CR_FORM_HAZARD;
    rec_dep[1].form_param = 1.0;
    rec_dep[1].param1 = cr_param_scalar(50.0);
    const double h_rd[2] = {2.0, 4.0};
    double y_rd[2] = {0};
    cr_param_t g_rd = cr_param_scalar(1.5);
    expect_eq_int(
        "recent_before_depletion",
        f_run(
            y_rd, NULL, NULL, NULL, &k_rec, NULL,
            2, rec_dep, &g_rd, NULL, h_rd, 2, NULL, 1, 1, 2
        ),
        CR_OK
    );
    /* Step 1: p1 = 0.6*4 + 0.4*2 = 3.2, v1 = 1.5*3.2*exp(-0.05*4.0),
       y1 = 50*(1 - exp(-v1/50)); Step 2 uses y1 (not v1!) in exp(-0.05*y1). */
    double v1_want = 1.5 * 3.2 * exp(-0.05 * 4.0);
    double y1_want = 50.0 * (1.0 - exp(-v1_want / 50.0));
    double p2_want = 0.6 * y1_want + 0.4 * 4.0;
    double v2_want = 1.5 * p2_want * exp(-0.05 * y1_want);
    double s1_rem = 50.0 - y1_want;
    double y2_want = s1_rem * (1.0 - exp(-v2_want / 50.0));
    expect_near("recent_dep_y1", y_rd[0], y1_want, 1e-12);
    expect_near("recent_dep_y2", y_rd[1], y2_want, 1e-12);

    /* CR_MOD_DEPLETION with start_time = 3 reads time-varying pop at t = 3 */
    const double pop_tv[4] = {10.0, 20.0, 200.0, 200.0};
    cr_modifier_t dep_tv;
    memset(&dep_tv, 0, sizeof(dep_tv));
    dep_tv.kind = CR_MOD_DEPLETION;
    dep_tv.n_pools = 1;
    dep_tv.draw_form = CR_FORM_HAZARD;
    dep_tv.form_param = 1.0;
    dep_tv.param1 = cr_param_time_varying(pop_tv);
    double y_dtv[2] = {0}, tr_dtv[2] = {0};
    expect_eq_int(
        "depletion_late_start_tv_pop",
        f_run(
            y_dtv, NULL, NULL, tr_dtv, &k_rec, NULL,
            1, &dep_tv, &g_rd, NULL, h_rd, 2, NULL, 3, 1, 2
        ),
        CR_OK
    );
    expect_near("depletion_init_at_start_t", tr_dtv[0] + y_dtv[0], 200.0, 1e-12);

    /* 5. Window sums (cumulative and explicit firsts..ends) */
    const int32_t ends[2] = {3, 6};
    const int32_t firsts[2] = {2, 5};
    double w_out[4] = {0}, w_out2[4] = {0};
    expect_eq_int(
        "window_sums",
        f_win(w_out, y_full_dense, NULL, ends, 2, 2, 6),
        CR_OK
    );
    expect_eq_int(
        "window_sums_explicit",
        f_win(w_out2, y_full_dense, firsts, ends, 2, 2, 6),
        CR_OK
    );
    expect_near(
        "win1_stratum1",
        w_out[0], y_full_dense[0] + y_full_dense[2] + y_full_dense[4], 1e-12
    );
    expect_near(
        "win_explicit_stratum1",
        w_out2[0], y_full_dense[2] + y_full_dense[4], 1e-12
    );

    /* 6. Growth rate & exponential history steady growth check */
    const double g_gains[2] = {1.6, 1.1};
    double g_rate = 0.0;
    double g_prof[2] = {0};
    double g_hist[4] = {0};
    expect_eq_int(
        "growth_coupled",
        f_growth(&g_rate, g_prof, g_hist, gi, 2, K_dense, g_gains, 10.0, 2, 2),
        CR_OK
    );
    expect_near("profile_sums_to_1", g_prof[0] + g_prof[1], 1.0, 1e-12);
    const double r_const[4] = {1.6, 1.1, 1.6, 1.1};
    double y_grow[4] = {0};
    expect_eq_int(
        "growth_continues",
        f_simple(y_grow, gi, 2, K_dense, r_const, NULL, g_hist, 2, 2, 2),
        CR_OK
    );
    expect_near("exp_growth_s1", y_grow[2] / y_grow[0], exp(g_rate), 1e-9);
    expect_near("exp_growth_s2", y_grow[3] / y_grow[1], exp(g_rate), 1e-9);

    /* 7. Batched particle stepping (`cr_recurrence_step_particles`) for SMC:
       4 particles x 2 strata, heterogeneous per-particle seed histories and
       per-particle gains, stepped t = 1..3 then resumed in-place t = 4..6
       with window-relative CR_PARAM_PARTICLE_STRATA_TIME gains. */
    const int32_t P = 4;
    double seeds_batch[4 * 4] = {0}; /* S=2 x H=2 x P=4 */
    double gains_p1[2 * 4] = {0};    /* S=2 x P=4 for t = 1..3 */
    double gains_p2[2 * 3 * 4] = {0}; /* S=2 x T=3 x P=4 for t = 4..6 */
    for (int p = 0; p < P; ++p) {
        double sc = 1.0 + 0.25 * p;
        for (int i = 0; i < 4; ++i) {
            seeds_batch[4 * p + i] = seed2[i] * sc;
        }
        gains_p1[2 * p + 0] = 1.35 + 0.08 * p;
        gains_p1[2 * p + 1] = 1.10 + 0.05 * p;
        for (int t = 0; t < 3; ++t) {
            gains_p2[6 * p + 2 * t + 0] = 1.20 - 0.1 * t + 0.05 * p;
            gains_p2[6 * p + 2 * t + 1] = 0.95 - 0.05 * t + 0.04 * p;
        }
    }
    cr_param_t gp1 = cr_param_particle_strata(gains_p1);
    cr_param_t gp2 = cr_param_particle_strata_time(gains_p2);

    /* Particle param kind passed to single-run cr_recurrence_run -> INVALID_ARG */
    expect_eq_int(
        "particle_param_rejected_in_single_run",
        f_run(
            y_full_dense, NULL, NULL, NULL, &k_rec, &c_csc,
            3, mods, &gp1, NULL, seed2, 2, NULL, 1, 2, 3
        ),
        CR_ERR_INVALID_ARG
    );

    double y_b1[6 * 4] = {0}, y_b2[6 * 4] = {0};
    double pr_b1[6 * 4] = {0}, pr_b2[6 * 4] = {0};
    double tr_b1[18 * 4] = {0}; /* trace_rows=6 x T=3 x P=4 */
    double state_mat[10 * 4] = {0}; /* state_len=10 x P=4 */

    expect_eq_int(
        "particles_step_part1",
        f_particles(
            y_b1, state_mat, pr_b1, tr_b1, &k_rec, &c_csc,
            3, mods, &gp1, NULL, seeds_batch, 2, 1, NULL, 1, 2, 3, P
        ),
        CR_OK
    );
    /* In-place state_out == state_in resumption at start_time = 4 */
    expect_eq_int(
        "particles_step_part2_inplace",
        f_particles(
            y_b2, state_mat, pr_b2, NULL, &k_rec, &c_csc,
            3, mods, &gp2, NULL, NULL, 0, 0, state_mat, 4, 2, 3, P
        ),
        CR_OK
    );

    for (int p = 0; p < P; ++p) {
        double r_single[12] = {0};
        for (int t = 0; t < 3; ++t) {
            r_single[2 * t + 0] = gains_p1[2 * p + 0];
            r_single[2 * t + 1] = gains_p1[2 * p + 1];
            r_single[6 + 2 * t + 0] = gains_p2[6 * p + 2 * t + 0];
            r_single[6 + 2 * t + 1] = gains_p2[6 * p + 2 * t + 1];
        }
        cr_param_t g_single = cr_param_strata_time(r_single);
        double y_ref[12] = {0}, pr_ref[12] = {0};
        double tr_ref[36] = {0}, st_ref[10] = {0};
        expect_eq_int(
            "particle_ref_single",
            f_run(
                y_ref, st_ref, pr_ref, tr_ref, &k_rec, &c_csc,
                3, mods, &g_single, NULL, &seeds_batch[4 * p], 2, NULL, 1, 2, 6
            ),
            CR_OK
        );
        for (int i = 0; i < 6; ++i) {
            expect_near("batch_y_part1", y_b1[6 * p + i], y_ref[i], 1e-12);
            expect_near("batch_y_part2", y_b2[6 * p + i], y_ref[6 + i], 1e-12);
            expect_near("batch_pr_part1", pr_b1[6 * p + i], pr_ref[i], 1e-12);
            expect_near("batch_pr_part2", pr_b2[6 * p + i], pr_ref[6 + i], 1e-12);
        }
        for (int i = 0; i < 18; ++i) {
            expect_near("batch_tr_part1", tr_b1[18 * p + i], tr_ref[i], 1e-12);
        }
        for (int i = 0; i < 10; ++i) {
            expect_near("batch_final_state", state_mat[10 * p + i], st_ref[i], 1e-12);
        }
    }

    /* Edge cases: S = 1, 0 modifiers, NULL history + history_per_particle = 1,
       CR_PARAM_PARTICLE_SCALAR gain + add, and invalid n_particles / both seeds */
    const double p_scalars[3] = {1.1, 1.4, 1.8};
    const double p_adds[3] = {2.0, 3.0, 5.0};
    cr_param_t gp_sc = cr_param_particle_scalar(p_scalars);
    cr_param_t ap_sc = cr_param_particle_scalar(p_adds);
    double y_1d_b[2 * 3] = {0}, st_1d_b[2 * 3] = {0};
    expect_eq_int(
        "particles_bad_P_rejected",
        f_particles(
            y_1d_b, NULL, NULL, NULL, &k_rec, NULL,
            0, NULL, &gp_sc, &ap_sc, NULL, 0, 1, NULL, 1, 1, 2, 0
        ),
        CR_ERR_INVALID_DIM
    );
    expect_eq_int(
        "particles_both_seeds_rejected",
        f_particles(
            y_1d_b, NULL, NULL, NULL, &k_rec, NULL,
            0, NULL, &gp_sc, NULL, h1, 2, 0, st_1d_b, 1, 1, 2, 3
        ),
        CR_ERR_INVALID_ARG
    );
    expect_eq_int(
        "particles_null_hist_hpp1_1d",
        f_particles(
            y_1d_b, st_1d_b, NULL, tr_b1, &k_rec, NULL,
            0, NULL, &gp_sc, &ap_sc, NULL, 0, 1, NULL, 1, 1, 2, 3
        ),
        CR_OK
    );
    for (int p = 0; p < 3; ++p) {
        /* Step 1: 0 pressure + p_adds[p]; Step 2: p_scalars[p]*0.6*y1 + p_adds[p] */
        double y1_w = p_adds[p];
        double y2_w = p_scalars[p] * 0.6 * y1_w + p_adds[p];
        expect_near("p1d_step1", y_1d_b[2 * p + 0], y1_w, 1e-12);
        expect_near("p1d_step2", y_1d_b[2 * p + 1], y2_w, 1e-12);
    }

    /* 8. Right-truncated reporting triangles (`cr_contributions` and
       `cr_table_contributions`): Secondary sum == cr_convolve, Primary stop = 5
       right-truncates cells s + l > 5 to zero, stop = 7 recovers full triangle,
       cr_table_contributions cuts an observed table identically (including
       stop_time > n_input_times), and S = 2 time-varying Primary + gain works. */
    double tri_sec[3 * 5] = {0};
    double tri_pri_trunc[3 * 5] = {0};
    double tri_pri_full[3 * 5] = {0};
    double obs_trunc[3 * 5] = {0};
    double obs_full[3 * 5] = {0};
    expect_eq_int(
        "contrib_secondary",
        f_contrib(tri_sec, x_in, 5, &k_conv, NULL, NULL, 0, 1, 5, 1, 0),
        CR_OK
    );
    for (int t = 0; t < 5; ++t) {
        double col_sum =
            tri_sec[3 * t + 0] + tri_sec[3 * t + 1] + tri_sec[3 * t + 2];
        expect_near("contrib_sec_sum_eq_conv", col_sum, cx[t], 1e-12);
    }
    expect_eq_int(
        "contrib_primary_trunc",
        f_contrib(tri_pri_trunc, x_in, 5, &k_conv, NULL, NULL, 0, 1, 5, 1, 1),
        CR_OK
    );
    expect_eq_int(
        "contrib_primary_full",
        f_contrib(tri_pri_full, x_in, 5, &k_conv, NULL, NULL, 0, 1, 7, 1, 1),
        CR_OK
    );
    /* Cut full expected triangle at stop = 5 and stop = 7 > n_input_times */
    expect_eq_int(
        "table_contrib_trunc",
        f_tab_contrib(obs_trunc, tri_pri_full, 3, 5, 1, 5, 1),
        CR_OK
    );
    expect_eq_int(
        "table_contrib_stop_gt_nin",
        f_tab_contrib(obs_full, tri_pri_full, 3, 5, 1, 7, 1),
        CR_OK
    );
    for (int i = 0; i < 15; ++i) {
        expect_near(
            "table_cut_matches_primary", obs_trunc[i], tri_pri_trunc[i], 1e-12
        );
        expect_near(
            "table_stop_gt_nin_full", obs_full[i], tri_pri_full[i], 1e-12
        );
    }
    /* Primary s = 5 (0-based 4): lag 1 and lag 2 land at t = 6, 7 (> 5) */
    expect_near(
        "right_trunc_s5_l0", tri_pri_trunc[3 * 4 + 0], x_in[4] * w[0], 1e-12
    );
    expect_near("right_trunc_s5_l1_zero", tri_pri_trunc[3 * 4 + 1], 0.0, 1e-12);
    expect_near("right_trunc_s5_l2_zero", tri_pri_trunc[3 * 4 + 2], 0.0, 1e-12);
    expect_near(
        "full_nowcast_s5_l2", tri_pri_full[3 * 4 + 2], x_in[4] * w[2], 1e-12
    );
    /* S = 2, start = 2, stop = 5 > n_in = 4, CR_KERNEL_TIME_PRIMARY + gain */
    double x2[2 * 4] = {10.0, 20.0, 12.0, 24.0, 15.0, 30.0, 18.0, 36.0};
    double kp2[2 * 5] = {0.5, 0.5, 0.5, 0.5, 0.4, 0.6, 0.4, 0.6, 0.4, 0.6};
    double g2[2 * 5] = {0.8, 0.5, 0.8, 0.5, 0.8, 0.5, 0.8, 0.5, 0.8, 0.5};
    cr_kernel_t k_pri2 = {CR_KERNEL_TIME_PRIMARY, 2, 5, 0, kp2};
    cr_param_t p_g2 = cr_param_strata_time(g2);
    double tri2[2 * 2 * 3] = {0}; /* S=2, L=2, cols=min(5,4)-2+1=3 (s=2,3,4) */
    expect_eq_int(
        "contrib_s2_tv_pri",
        f_contrib(tri2, x2, 4, &k_pri2, &p_g2, NULL, 0, 2, 5, 2, 1),
        CR_OK
    );
    /* Stratum 2 (s_idx=1), s=4 (col=2), lag=1 (l_idx=1) lands at t=5 <= stop=5:
       gain[1, t=5] * kp2[l=1, s=4] * x2[1, s=4] = 0.5 * 0.6 * 36.0 = 10.8 */
    expect_near(
        "contrib_s2_s4_l1", tri2[1 + 2 * (1 + 2 * 2)], 0.5 * 0.6 * 36.0, 1e-12
    );
    expect_eq_int(
        "contrib_pri_hist_rejected",
        f_contrib(tri2, x2, 4, &k_pri2, NULL, x2, 1, 1, 4, 2, 1),
        CR_ERR_INVALID_ARG
    );
    expect_eq_int(
        "contrib_bad_stop_lt_start",
        f_contrib(tri2, x2, 4, &k_pri2, NULL, NULL, 0, 3, 2, 2, 1),
        CR_ERR_INVALID_DIM
    );

    /* 7. Delay composition & NB SMC / SMC2 C ABI */
    const double d_chain[5] = {0.4, 0.6, 0.3, 0.5, 0.2};
    const int32_t d_lens[2] = {2, 3};
    double d_comp[4] = {0};
    expect_eq_int(
        "compose_delays",
        f_compose(d_comp, d_chain, d_lens, 2, 1),
        CR_OK
    );
    expect_near("compose_0", d_comp[0], 0.12, 1e-12);
    expect_near("compose_1", d_comp[1], 0.38, 1e-12);
    expect_near("compose_2", d_comp[2], 0.38, 1e-12);
    expect_near("compose_3", d_comp[3], 0.12, 1e-12);

    double smc_gi[3] = {0.25, 0.50, 0.25};
    double smc_h[3] = {20.0, 24.0, 28.0};
    double smc_obs[12] = {
        30, 36, 45, 42, 40, 52, 60, 58, 50, 46, 38, 28
    };
    double smc_phi2[2] = {1.15, -0.20};
    double smc_rho[1] = {1.0};
    double smc_mu[1] = {0.2};
    double smc_trunc[3] = {0.3, 0.5, 0.2};
    double smc_dow[7] = {1.1, 1.0, 1.0, 1.0, 1.1, 0.9, 0.9};
    cr_kernel_t k_smc = {CR_KERNEL_FIXED, 3, 0, 0, smc_gi};
    cr_coupling_t c_smc = {CR_COUPLING_IDENTITY, 0, 0, 0, NULL, NULL, NULL};

    cr_smc_spec_t sp_zero = {
        &k_smc, &c_smc, 0, 3, NULL,
        1, 12, 48, 0, 4, 3,
        1, 3, 0, 0, 2, 7, 0, 16,
        42ULL, 0.0, 0.10, smc_phi2, 0.0, 0.2, 0.5,
        smc_obs, NULL, NULL, d_comp, smc_trunc, smc_dow,
        smc_rho, NULL, smc_h, NULL, NULL, NULL, smc_mu
    };
    double smc_ess[12], smc_rt[12 * 48], smc_inf[12 * 48], smc_rep[12 * 48];
    double smc_nc[12 * 16], smc_st[3 * 48], smc_lrt[2 * 48], smc_tail[3 * 48];
    cr_smc_out_t out_smc = {
        0.0, 0, 0, smc_ess, smc_rt, smc_inf, smc_rep,
        smc_nc, smc_st, smc_lrt, smc_tail
    };
    expect_eq_int("smc_zero_disp_rejected", f_smc(&sp_zero, &out_smc), CR_ERR_INVALID_ARG);

    cr_smc_spec_t sp_nb = sp_zero;
    sp_nb.dispersion = 12.0;
    expect_eq_int("smc_nb_ar2_dow_trunc", f_smc(&sp_nb, &out_smc), CR_OK);
    if (!isfinite(out_smc.log_lik)) {
        fprintf(stderr, "FAIL smc_nb_ar2_dow_trunc: non-finite log_lik\n");
        g_failures++;
    }
    expect_eq_int("smc_keep_tail", out_smc.keep_tail, 3);

    /* Dimensions whose product passes the 32-bit sizes of the caller's arrays
     * (S * T * P = 2^32 here) are rejected before any array is read. */
    cr_smc_spec_t sp_huge = sp_nb;
    sp_huge.n_times = 1 << 20;
    sp_huge.n_particles = 1 << 12;
    expect_eq_int("smc_dim_overflow_rejected", f_smc(&sp_huge, &out_smc), CR_ERR_INVALID_DIM);

    /* Online resumption on days 13..16 using final_state, final_log_rt, final_delay_tail */
    double obs_nxt[4] = {26, 24, 22, 20};
    double ess_nxt[4], rt_nxt[4 * 48], inf_nxt[4 * 48], rep_nxt[4 * 48], nc_nxt[4 * 16];
    double st_nxt[3 * 48], lrt_nxt[2 * 48], tail_nxt[3 * 48];
    cr_smc_spec_t sp_res = sp_nb;
    sp_res.n_times = 4;
    sp_res.start_time = 13;
    sp_res.n_init_hist = 0;
    sp_res.init_hist = NULL;
    sp_res.n_delay_tail = out_smc.keep_tail;
    sp_res.init_state = smc_st;
    sp_res.init_lrt = smc_lrt;
    sp_res.init_dtail = smc_tail;
    sp_res.obs_cases = obs_nxt;
    sp_res.n_trunc = 0;
    sp_res.trunc_w = NULL;
    sp_res.start_dow = 12 % 7;
    cr_smc_out_t out_res = {
        0.0, 0, 0, ess_nxt, rt_nxt, inf_nxt, rep_nxt,
        nc_nxt, st_nxt, lrt_nxt, tail_nxt
    };
    expect_eq_int("smc_online_resume", f_smc(&sp_res, &out_res), CR_OK);
    if (!isfinite(out_res.log_lik)) {
        fprintf(stderr, "FAIL smc_online_resume: non-finite log_lik\n");
        g_failures++;
    }

    /* Reporting-triangle obs_mode = 1 with CR_KERNEL_FIXED + nowcast */
    double tri_delay[3] = {0.3, 0.5, 0.2};
    double tri_obs[1 * 3 * (2 + 6)];
    for (int col = 0; col < 8; ++col) {
        for (int lag = 0; lag < 3; ++lag) {
            tri_obs[lag + 3 * col] = (col + lag < 8) ? (12.0 * tri_delay[lag]) : NAN;
        }
    }
    double tri_ess[6], tri_rt[6 * 32], tri_inf[6 * 32], tri_rep[6 * 32];
    double tri_nc[6 * 8], tri_st[3 * 32], tri_lrt[32], tri_tail[2 * 32];
    double phi1[1] = {0.95};
    cr_smc_spec_t sp_tri = sp_nb;
    sp_tri.n_times = 6;
    sp_tri.n_particles = 32;
    sp_tri.n_pre_delay = 0;
    sp_tri.pre_delay_w = NULL;
    sp_tri.n_delay = 3;
    sp_tri.delay_w = tri_delay;
    sp_tri.n_trunc = 0;
    sp_tri.trunc_w = NULL;
    sp_tri.n_delay_tail = 2;
    sp_tri.obs_mode = 1;
    sp_tri.obs_cases = NULL;
    sp_tri.obs_tri = tri_obs;
    sp_tri.ar_order = 1;
    sp_tri.phi = phi1;
    sp_tri.dow_len = 0;
    sp_tri.dow_w = NULL;
    sp_tri.n_nowcast = 8;
    cr_smc_out_t out_tri = {
        0.0, 0, 0, tri_ess, tri_rt, tri_inf, tri_rep,
        tri_nc, tri_st, tri_lrt, tri_tail
    };
    expect_eq_int("smc_triangle_nowcast", f_smc(&sp_tri, &out_tri), CR_OK);

    double smc2_lo[4] = {0.0, 0.02, 0.85, 2.0};
    double smc2_hi[4] = {0.08, 0.20, 1.00, 40.0};
    double th_init[4 * 8], z_init[6 * 8];
    for (int m = 0; m < 8; ++m) {
        double frac = (m + 0.5) / 8.0;
        for (int j = 0; j < 4; ++j) {
            th_init[j + 4 * m] = smc2_lo[j] + (smc2_hi[j] - smc2_lo[j]) * frac;
        }
        for (int j = 0; j < 6; ++j) {
            z_init[j + 6 * m] = 0.0;
        }
    }
    cr_smc_spec_t sp2_base = sp_nb;
    sp2_base.n_particles = 32;
    sp2_base.ar_order = 1;
    sp2_base.phi = phi1;
    sp2_base.dow_w = NULL;
    sp2_base.n_trunc = 0;
    sp2_base.trunc_w = NULL;
    sp2_base.n_nowcast = 8;
    double s2_rt[12 * 64], s2_inf[12 * 64], s2_rep[12 * 64];
    double s2_st[3 * 64], s2_lrt[64], s2_tail[3 * 64];
    double s2_th[4 * 8], s2_pll[8], s2_dow[7 * 8];
    int modes[3] = {CR_PROPOSAL_RW_COV, CR_PROPOSAL_INDEPENDENT, CR_PROPOSAL_RW_DIAG};
    for (int mi = 0; mi < 3; ++mi) {
        cr_smc2_spec_t sp2 = {
            sp2_base, 64, 8, 1, modes[mi], 1, 0,
            0.99, 0.0, 0.35, smc2_lo, smc2_hi, NULL, th_init, z_init
        };
        cr_smc2_out_t out2 = {
            {0.0, 0, 0, smc_ess, s2_rt, s2_inf, s2_rep, smc_nc, s2_st, s2_lrt, s2_tail},
            0.0, 0.0, 0.0, 0, 0, s2_th, s2_pll, s2_dow
        };
        expect_eq_int("smc2_mode_dow_expand", f_smc2(&sp2, &out2), CR_OK);
        expect_eq_int("smc2_final_p", out2.final_n_particles, 64);
        if (!isfinite(out2.log_evidence) || out2.n_expansions < 1) {
            fprintf(stderr, "FAIL smc2_mode_%d evidence/expansion\n", modes[mi]);
            g_failures++;
        }
    }

    if (g_failures == 0) {
        printf("ok   all C library checks passed\n");
        return 0;
    }
    return 1;
}
