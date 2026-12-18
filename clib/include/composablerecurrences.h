#ifndef COMPOSABLERECURRENCES_H
#define COMPOSABLERECURRENCES_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define CR_ABI_VERSION 2

typedef enum {
    CR_OK = 0,
    CR_ERR_NULL_PTR = 1,
    CR_ERR_INVALID_DIM = 2,
    CR_ERR_INVALID_ARG = 3,
    CR_ERR_RUNTIME = 4
} cr_status_t;

/* Parameter shapes:
   - CR_PARAM_SCALAR..CR_PARAM_STRATA_TIME apply to all entrypoints (time-varying
     shapes index 1-based absolute time and require >= start_time + n_times - 1
     time columns, or >= stop_time in cr_contributions).
   - CR_PARAM_PARTICLE_* apply to `gain` and `add` in
     `cr_recurrence_step_particles`: `PARTICLE_SCALAR` has length `n_particles`,
     `PARTICLE_STRATA` is column-major `S x n_particles`, and
     `PARTICLE_STRATA_TIME` is column-major `S x n_times x n_particles` indexed by
     1-based step within the current `n_times` window. */
typedef enum {
    CR_PARAM_SCALAR = 0,
    CR_PARAM_PER_STRATUM = 1,
    CR_PARAM_TIME_VARYING = 2,
    CR_PARAM_STRATA_TIME = 3,
    CR_PARAM_PARTICLE_SCALAR = 4,
    CR_PARAM_PARTICLE_STRATA = 5,
    CR_PARAM_PARTICLE_STRATA_TIME = 6
} cr_param_kind_t;

typedef struct {
    int32_t kind;
    int32_t _pad;
    double value;
    const double *data;
} cr_param_t;

static inline cr_param_t cr_param_scalar(double v) {
    cr_param_t p = {CR_PARAM_SCALAR, 0, v, NULL};
    return p;
}
static inline cr_param_t cr_param_per_stratum(const double *d) {
    cr_param_t p = {CR_PARAM_PER_STRATUM, 0, 0.0, d};
    return p;
}
static inline cr_param_t cr_param_time_varying(const double *d) {
    cr_param_t p = {CR_PARAM_TIME_VARYING, 0, 0.0, d};
    return p;
}
static inline cr_param_t cr_param_strata_time(const double *d) {
    cr_param_t p = {CR_PARAM_STRATA_TIME, 0, 0.0, d};
    return p;
}
static inline cr_param_t cr_param_particle_scalar(const double *d) {
    cr_param_t p = {CR_PARAM_PARTICLE_SCALAR, 0, 0.0, d};
    return p;
}
static inline cr_param_t cr_param_particle_strata(const double *d) {
    cr_param_t p = {CR_PARAM_PARTICLE_STRATA, 0, 0.0, d};
    return p;
}
static inline cr_param_t cr_param_particle_strata_time(const double *d) {
    cr_param_t p = {CR_PARAM_PARTICLE_STRATA_TIME, 0, 0.0, d};
    return p;
}

/* Kernel shapes: lag 1 first for Recurrence, lag 0 first for Convolution.
   When per_stratum == 1, the leading axis has length S. */
typedef enum {
    CR_KERNEL_FIXED = 0,
    CR_KERNEL_TIME_SECONDARY = 1,
    CR_KERNEL_TIME_PRIMARY = 2
} cr_kernel_kind_t;

typedef struct {
    int32_t kind;
    int32_t n_lags;
    int32_t n_times;
    int32_t per_stratum;
    const double *data;
} cr_kernel_t;

/* Couplings: identity, diagonal (S), dense column-major (S x S),
   time-varying dense (S x S x n_times), or 0-based CSC sparse. */
typedef enum {
    CR_COUPLING_IDENTITY = 0,
    CR_COUPLING_DIAGONAL = 1,
    CR_COUPLING_DENSE = 2,
    CR_COUPLING_DENSE_TIME = 3,
    CR_COUPLING_CSC = 4
} cr_coupling_kind_t;

typedef struct {
    int32_t kind;
    int32_t n_times;
    int32_t nnz;
    int32_t _pad;
    const double *data;
    const int32_t *colptr; /* length S + 1, 0-based offsets */
    const int32_t *rowind; /* length nnz, 0-based row indices */
} cr_coupling_t;

/* Depletion and flow forms. */
typedef enum {
    CR_FORM_NONE = 0,
    CR_FORM_HAZARD = 1,
    CR_FORM_FLOOR = 2,
    CR_FORM_TRUNCATE = 3,
    CR_FORM_SHARE = 4
} cr_form_kind_t;

/* Flow between pools of a Depletion modifier (1-based pool index, 0 = outside). */
typedef struct {
    int32_t from_pool;
    int32_t to_pool;
    int32_t form; /* CR_FORM_HAZARD, CR_FORM_SHARE, or CR_FORM_TRUNCATE */
    int32_t _pad;
    double kappa; /* smoothing parameter for CR_FORM_TRUNCATE (0.0 = hard min) */
    cr_param_t demand;
} cr_flow_t;

/* Composable step modifiers run in array order at each recurrence step.
   - CR_MOD_DEPLETION: when `into_pool > 0`, flows run before the draw fills
     `into_pool`; when `into_pool == 0`, the draw runs before flows.
   - CR_MOD_RECENT_EXP: multiplies by `exp(coeff * sum_l w_l y_{t-l})` and
     records the final post-modifier step output `y_t` after all stages run. */
typedef enum {
    CR_MOD_DEPLETION = 0,
    CR_MOD_REDISTRIBUTE = 1,
    CR_MOD_ALLOCATE = 2,
    CR_MOD_SCALE_CLAMP = 3,
    CR_MOD_RECENT_EXP = 4
} cr_modifier_kind_t;

typedef struct {
    int32_t kind;
    int32_t n_pools;        /* DEPLETION: >= 1 */
    int32_t draw_form;      /* DEPLETION: cr_form_kind_t */
    int32_t into_pool;      /* DEPLETION: 0 = draw out, 1..n_pools = fill pool */
    int32_t queue_overflow; /* DEPLETION: 1 = hold excess in a queue */
    int32_t n_flows;        /* DEPLETION: number of cr_flow_t entries */
    int32_t n_groups;       /* ALLOCATE: number of groups; RECENT_EXP: window W */
    int32_t is_kernel;      /* REDISTRIBUTE: 0 = movement matrix M, 1 = kernel K */
    double form_param;      /* DEPLETION: alpha (Hazard/Floor) or kappa (Truncate);
                               SCALE_CLAMP: saturation cap (> 0) or 0 for affine */
    cr_param_t param1;      /* DEPLETION: pop; REDISTRIBUTE: intensity eps;
                               ALLOCATE: group totals; SCALE_CLAMP: scale;
                               RECENT_EXP: feedback coefficient */
    cr_param_t param2;      /* SCALE_CLAMP: shift */
    double clamp_lo;        /* SCALE_CLAMP: lower bound (use -INFINITY for none) */
    double clamp_hi;        /* SCALE_CLAMP: upper bound (use +INFINITY for none) */
    const double *weights;  /* DEPLETION: optional length n_pools draw weights;
                               RECENT_EXP: length n_groups lag weights */
    const double *init_pools; /* DEPLETION: optional S x n_pools initial pools */
    const double *matrix;   /* REDISTRIBUTE: column-major S x S matrix M or K */
    const cr_flow_t *flows; /* DEPLETION: array of n_flows flows */
    const int32_t *group_offsets; /* ALLOCATE: length n_groups + 1, 0-based */
    const int32_t *group_strata;  /* ALLOCATE: length n_strata_grouped, 0-based */
} cr_modifier_t;

/* Return the ABI version (CR_ABI_VERSION). */
int32_t cr_abi_version(void);

/* Compute state and trace buffer sizes for a pipeline recurrence call:
   - state_len_out receives the flat state vector length (history + modifier states)
   - trace_rows_out receives the number of rows in trace_out (trace_rows * n_times)
   Data pointers on kernel, parameters, and modifiers may be NULL when querying
   sizes before buffer allocation. */
int32_t cr_recurrence_sizes(
    int32_t *state_len_out,
    int32_t *trace_rows_out,
    const cr_kernel_t *kernel,
    int32_t n_modifiers,
    const cr_modifier_t *modifiers,
    int32_t n_strata
);

/* Run a general composable recurrence over `start .. start + n_times - 1`.
   - `out`: caller buffer of length `n_strata * n_times` (column-major S x T)
   - Either `history` (S x n_history, or NULL for zeros when state_in is NULL)
     or `state_in` (length from cr_recurrence_sizes) seeds the run.
   - `state_out` (optional, may alias `state_in`): receives flat state after run.
   - `pressure_out` (optional): S x T pre-gain coupled pressure.
   - `trace_out` (optional): trace_rows x T modifier states. */
int32_t cr_recurrence_run(
    double *out,
    double *state_out,
    double *pressure_out,
    double *trace_out,
    const cr_kernel_t *kernel,
    const cr_coupling_t *coupling,
    int32_t n_modifiers,
    const cr_modifier_t *modifiers,
    const cr_param_t *gain,
    const cr_param_t *add,
    const double *history,
    int32_t n_history,
    const double *state_in,
    int32_t start_time,
    int32_t n_strata,
    int32_t n_times
);

/* Advance `n_particles` independent particle trajectories over
   `start_time .. start_time + n_times - 1` through a shared kernel, coupling,
   and modifier pipeline, constructing the operator once for the entire batch:
   - `out`: caller buffer of length `S * n_times * n_particles`
     (column-major `S x n_times x n_particles`)
   - `state_out` (optional, may alias `state_in`): `state_len x n_particles`
   - `pressure_out` (optional): `S x n_times x n_particles` pre-gain pressure
   - `trace_out` (optional): `trace_rows x n_times x n_particles` modifier traces
   - `gain`, `add` (optional): any `cr_param_kind_t`, including
     `CR_PARAM_PARTICLE_*` per-particle shapes.
   - Either `state_in` (`state_len x n_particles`) or `history` (`NULL` for
     zeros, `S x n_history` when `history_per_particle == 0`, or
     `S x n_history x n_particles` when `history_per_particle != 0`) seeds each
     particle. */
int32_t cr_recurrence_step_particles(
    double *out,
    double *state_out,
    double *pressure_out,
    double *trace_out,
    const cr_kernel_t *kernel,
    const cr_coupling_t *coupling,
    int32_t n_modifiers,
    const cr_modifier_t *modifiers,
    const cr_param_t *gain,
    const cr_param_t *add,
    const double *history,
    int32_t n_history,
    int32_t history_per_particle,
    const double *state_in,
    int32_t start_time,
    int32_t n_strata,
    int32_t n_times,
    int32_t n_particles
);

/* Convenience: linear or densely coupled recurrence without modifiers. */
int32_t cr_recurrence_simple(
    double *out,
    const double *gi,
    int32_t n_lags,
    const double *coupling_dense, /* NULL for identity, or column-major S x S */
    const double *r_values,       /* column-major S x T */
    const double *add_values,     /* NULL, or column-major S x T */
    const double *history,        /* NULL for zeros, or column-major S x n_history */
    int32_t n_history,
    int32_t n_strata,
    int32_t n_times
);

/* Convenience: single-pool susceptible depletion recurrence (Hazard, Floor, or
   Truncate), optionally writing final susceptible pools to `final_pool_out`. */
int32_t cr_recurrence_depletion(
    double *out,
    double *final_pool_out,       /* NULL, or length S */
    const double *gi,
    int32_t n_lags,
    const double *coupling_dense, /* NULL for identity, or column-major S x S */
    const double *pop,            /* length 1 (if pop_per_stratum == 0) or S */
    int32_t pop_per_stratum,
    int32_t draw_form,            /* CR_FORM_HAZARD, CR_FORM_FLOOR, CR_FORM_TRUNCATE */
    double form_param,            /* 1.0 for standard Hazard/Floor, kappa for Truncate */
    const double *r_values,       /* column-major S x T */
    const double *add_values,     /* NULL, or column-major S x T */
    const double *history,        /* NULL for zeros, or column-major S x n_history */
    int32_t n_history,
    int32_t n_strata,
    int32_t n_times
);

/* Forward convolution (`transpose == 0`) or transposed forward-reading
   convolution (`transpose == 1`, where `history` acts as `tail`).
   `input` is indexed at 1-based absolute time and must have at least
   `start_time + n_times - 1` columns (`column-major S x (start_time + n_times - 1)`);
   `out` receives the `n_times` outputs for `start_time .. start_time + n_times - 1`
   (`column-major S x n_times`). For `CR_KERNEL_TIME_SECONDARY` with `transpose == 1`
   and `history != NULL`, `kernel->n_times` must also cover the tail look-ahead
   `min(stop_t + n_lags - 1, stop_t + n_history)`. */
int32_t cr_convolve(
    double *out,
    const double *input,          /* column-major S x (start_time + n_times - 1) */
    const cr_kernel_t *kernel,
    const cr_param_t *gain,       /* NULL for 1.0 (ignored when transpose == 1) */
    const double *history,        /* NULL, or column-major S x n_history */
    int32_t n_history,
    int32_t start_time,
    int32_t n_strata,
    int32_t n_times,
    int32_t transpose
);

/* Lag-by-lag convolution contributions (expected reporting triangle / nowcast):
   - Requires `stop_time >= start_time >= 1` and `n_input_times >= 1`
     (`n_input_times >= start_time` when `primary_indexing != 0`).
   - `input`: column-major `S x n_input_times`.
   - Time-varying `kernel` (`CR_KERNEL_TIME_SECONDARY` / `CR_KERNEL_TIME_PRIMARY`)
     and time-varying `gain` (`CR_PARAM_TIME_VARYING` / `CR_PARAM_STRATA_TIME`)
     must allocate at least `stop_time` time columns (even when
     `stop_time > n_input_times`). `CR_KERNEL_TIME_PRIMARY` rejects non-NULL
     `history` with `CR_ERR_INVALID_ARG`.
   - When `primary_indexing == 0` (`Secondary()`), `out` has shape
     `S x n_lags x (stop_time - start_time + 1)` indexed by report/output time,
     whose sum across lags equals `cr_convolve` at each output time.
   - When `primary_indexing != 0` (`Primary()`), `out` has shape
     `S x n_lags x (min(stop_time, n_input_times) - start_time + 1)` indexed by
     primary/onset time, right-truncating cells with `s + l > stop_time` to 0
     (`stop_time = n_input_times` gives right-truncated expected reports up to
     `n_input_times`; `stop_time = n_input_times + n_lags - 1` gives the full
     untruncated reporting triangle). */
int32_t cr_contributions(
    double *out,
    const double *input,
    int32_t n_input_times,
    const cr_kernel_t *kernel,
    const cr_param_t *gain,
    const double *history,
    int32_t n_history,
    int32_t start_time,
    int32_t stop_time,
    int32_t n_strata,
    int32_t primary_indexing
);

/* Right-truncate an observed reporting triangle `table` (column-major
   `S x n_lags x n_input_times`, lag 0 first, held by primary/onset time) to
   keep cells reported by `stop_time` (`s + l <= stop_time`) over primary times
   `start_time .. min(stop_time, n_input_times)`, matching the shape and cut of
   `cr_contributions(..., primary_indexing = 1)`.
   Requires `stop_time >= start_time >= 1` and `n_input_times >= start_time`.
   `out` has shape
   `S x n_lags x (min(stop_time, n_input_times) - start_time + 1)`. */
int32_t cr_table_contributions(
    double *out,
    const double *table,
    int32_t n_lags,
    int32_t n_input_times,
    int32_t start_time,
    int32_t stop_time,
    int32_t n_strata
);

/* Sum `input` (column-major S x T) over `n_windows` windows along time:
   - If `firsts == NULL`, `ends` gives 1-based inclusive window end times
     (`1..ends[0]`, `ends[0]+1..ends[1]`, ...).
   - Otherwise, window w sums `firsts[w] .. ends[w]` (1-based inclusive).
   Writes `S x n_windows` into `out`. */
int32_t cr_window_sums(
    double *out,
    const double *input,
    const int32_t *firsts,
    const int32_t *ends,
    int32_t n_windows,
    int32_t n_strata,
    int32_t n_times
);

/* Solve the Euler-Lotka / stratified growth rate and profile (`sum == 1`) of a
   linear or densely coupled fixed-kernel recurrence, and optionally fill an
   `S x n_history` exponential seed `history_out` scaled by `seed_scale`. */
int32_t cr_growth(
    double *rate_out,             /* length S if coupling_dense == NULL, else 1 */
    double *profile_out,          /* NULL, or length S when coupling_dense != NULL */
    double *history_out,          /* NULL, or column-major S x n_history */
    const double *gi,
    int32_t n_lags,
    const double *coupling_dense, /* NULL for independent strata, or S x S */
    const double *gain_per_stratum, /* length S */
    double seed_scale,
    int32_t n_history,
    int32_t n_strata
);

/* == Sequential Monte Carlo (SMC / SMC2) Negative Binomial Engine == */

typedef enum {
    CR_PROPOSAL_RW_COV = 0,
    CR_PROPOSAL_INDEPENDENT = 1,
    CR_PROPOSAL_RW_DIAG = 2
} cr_smc_proposal_t;

typedef struct {
    const cr_kernel_t *gi_kernel;
    const cr_coupling_t *coupling;
    int32_t n_modifiers;
    int32_t state_len;
    const cr_modifier_t *modifiers;

    int32_t n_strata;          /* S >= 1 */
    int32_t n_times;           /* T >= 1 */
    int32_t n_particles;       /* P >= 1 */
    int32_t n_pre_delay;       /* L_pre >= 0 (0 = none; >= 1 = pre_delay_w S x L_pre) */
    int32_t n_delay;           /* L_d >= 1 */
    int32_t n_trunc;           /* L_trunc >= 0 (0 = none; >= 1 = trunc_w) */
    int32_t start_time;        /* 1-based absolute start step */
    int32_t n_init_hist;       /* >= 0 (must match init_hist != NULL) */
    int32_t n_delay_tail;      /* >= 0; for obs_mode == 0 fresh starts with n_delay_tail == 0, uses min(n_init_hist, L_eff - 1) */
    int32_t obs_mode;          /* 0 = cases (S x T), 1 = triangle (S x L_d x (n_delay_tail + T)) */
    int32_t ar_order;          /* p >= 1 */
    int32_t dow_len;           /* W == 0 (none) or >= 2 */
    int32_t start_dow;         /* 0-based initial report-day index in [0, W - 1] */
    int32_t n_nowcast;         /* 0 to skip, > 0 for predictive nowcast draws */

    uint64_t seed;
    double sigma_global;
    double sigma_local;
    const double *phi;         /* length ar_order */
    double dispersion;         /* strictly > 0.0 (Negative Binomial size) */
    double init_sd;
    double ess_thresh;         /* in (0, 1] */

    const double *obs_cases;   /* S x T when obs_mode == 0 (NaN = missing/forecast) */
    const double *obs_tri;     /* S x L_d x (n_delay_tail + T) when obs_mode == 1 */
    const double *pre_delay_w; /* NULL or S x n_pre_delay */
    const double *delay_w;     /* S x n_delay */
    const double *trunc_w;     /* NULL or length n_trunc (obs_mode == 0 only) */
    const double *dow_w;       /* NULL or length dow_len (normalised to mean 1) */
    const double *rho;         /* length S */
    const double *imports;     /* NULL or S x (start_time + T - 1) */
    const double *init_hist;   /* NULL or S x n_init_hist */
    const double *init_state;  /* NULL or state_len x P */
    const double *init_lrt;    /* NULL or S x ar_order x P */
    const double *init_dtail;  /* NULL or S x n_delay_tail x P */
    const double *mu_log_r;    /* length S (latent log R_t clamped to [-4, 4]) */
} cr_smc_spec_t;

typedef struct {
    double log_lik;
    int32_t keep_tail;         /* populated by cr_smc_run / cr_smc2_run */
    int32_t _pad;
    double *ess;               /* length T (optional NULL) */
    double *rt_draws;          /* S x T x P */
    double *inf_draws;         /* S x T x P */
    double *rep_draws;         /* S x T x P */
    double *nowcast_draws;     /* S x T x min(n_nowcast, P): report-time when obs_mode == 0, onset-time when obs_mode == 1 */
    double *final_state;       /* state_len x P (optional NULL if state_len == 0) */
    double *final_log_rt;      /* S x ar_order x P */
    double *final_delay_tail;  /* S x keep_tail x P (optional NULL) */
} cr_smc_out_t;

typedef struct {
    cr_smc_spec_t base;        /* base.n_particles = initial inner particles P_init */
    int32_t max_particles;     /* >= base.n_particles */
    int32_t n_param_particles; /* M >= 4 */
    int32_t n_rejuvenate;      /* >= 0 */
    int32_t proposal_mode;     /* cr_smc_proposal_t */
    int32_t estimate_dow;      /* 0 = fixed base.dow_w, 1 = infer length base.dow_len DOW */
    int32_t _pad;
    double min_accept_rate;
    double proposal_scale;     /* <= 0 => default 2.38 / sqrt(d_free) for RW_COV, 1.0 for INDEP */
    double dow_prior_sd;       /* > 0 when estimate_dow != 0 */
    const double *prior_lower; /* length 3 + ar_order */
    const double *prior_upper; /* length 3 + ar_order */
    const double *proposal_sd; /* NULL or length 3 + ar_order (for CR_PROPOSAL_RW_DIAG) */
    const double *theta_init;  /* (3 + ar_order) x M */
    const double *dow_init;    /* NULL or (dow_len - 1) x M when estimate_dow != 0 */
} cr_smc2_spec_t;

typedef struct {
    cr_smc_out_t pf;           /* final smoothed PF buffers (capacity max_particles) */
    double log_evidence;
    double outer_ess;
    double accept_rate;
    int32_t final_n_particles;
    int32_t n_expansions;
    double *theta_draws;       /* (3 + ar_order) x M */
    double *param_log_liks;    /* length M */
    double *dow_draws;         /* NULL or dow_len x M when estimate_dow != 0 */
} cr_smc2_out_t;

/* Compose `n_delays` discrete delay PMFs stacked consecutively in `delays`
   (entry k has column-major shape `S x lens[k]`) into `out` of shape
   `S x (sum(lens) - n_delays + 1)`, normalised so each stratum sums to 1.0. */
int32_t cr_compose_delays(
    double *out,
    const double *delays,
    const int32_t *lens,
    int32_t n_delays,
    int32_t n_strata
);

/* Run Negative Binomial bootstrap SMC / online update for coupled multi-strata
   renewals, delay chains, AR(p), day-of-week effects, and case/triangle
   right-truncated nowcasting. */
int32_t cr_smc_run(
    const cr_smc_spec_t *spec,
    cr_smc_out_t *out
);

/* Run adaptive Negative Binomial SMC2 with blocked PMMH rejuvenation (empirical
   weighted covariance RW, Chopin independent proposal, or diagonal RW), optional
   day-of-week inference, and Chopin et al. (2013) inner-particle expansion. */
int32_t cr_smc2_run(
    const cr_smc2_spec_t *spec,
    cr_smc2_out_t *out
);

#ifdef __cplusplus
}
#endif

#endif /* COMPOSABLERECURRENCES_H */
