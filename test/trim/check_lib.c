#include <math.h>
#include <stdio.h>

#ifdef _WIN32
#include <windows.h>
typedef HMODULE lib_handle_t;
static lib_handle_t load_lib(const char *path) { return LoadLibraryA(path); }
static void *load_sym(lib_handle_t h, const char *name) {
    return (void *)GetProcAddress(h, name);
}
static const char *load_err(void) { return "LoadLibraryA failed"; }
#else
#include <dlfcn.h>
typedef void *lib_handle_t;
static lib_handle_t load_lib(const char *path) {
    return dlopen(path, RTLD_NOW | RTLD_LOCAL);
}
static void *load_sym(lib_handle_t h, const char *name) {
    return dlsym(h, name);
}
static const char *load_err(void) {
    const char *e = dlerror();
    return e ? e : "unknown dlopen error";
}
#endif

typedef int (*renewal_reports_fn)(
    double *, double *, const double *, int, const double *, int,
    const double *, int, const double *, int, double, double
);

typedef int (*coupled_step_fn)(
    double *, double *, const double *, int, const double *, const double *,
    const double *, const double *, int, const double *, int, int, int
);

static int check_approx(const char *label, double got, double want) {
    double scale = fabs(want) > 1.0 ? fabs(want) : 1.0;
    int ok = fabs(got - want) <= 1.0e-8 * scale;
    printf(
        "%s %s %.12f (want %.12f)\n", ok ? "ok  " : "FAIL", label, got, want
    );
    return ok;
}

int main(int argc, char **argv) {
    if (argc < 2) {
        fprintf(stderr, "usage: %s <path-to-lib>\n", argv[0]);
        return 2;
    }
    lib_handle_t h = load_lib(argv[1]);
    if (!h) {
        fprintf(stderr, "failed to load library %s: %s\n", argv[1], load_err());
        return 3;
    }

    renewal_reports_fn fn1 =
        (renewal_reports_fn)load_sym(h, "cr_trim_renewal_reports");
    coupled_step_fn fn2 =
        (coupled_step_fn)load_sym(h, "cr_trim_coupled_step");
    if (!fn1 || !fn2) {
        fprintf(stderr, "missing exported C symbols\n");
        return 4;
    }

    const double gi[3] = {0.2, 0.5, 0.3};
    const double delay[3] = {0.1, 0.6, 0.3};
    const double r_vec[6] = {1.5, 1.5, 1.4, 1.2, 1.0, 0.9};
    const double hist[3] = {4.0, 5.0, 6.0};
    double inf[6] = {0};
    double rep[6] = {0};
    if (fn1(inf, rep, gi, 3, delay, 3, r_vec, 6, hist, 3, 500.0, 0.4) != 0) {
        fprintf(stderr, "cr_trim_renewal_reports returned error\n");
        return 5;
    }

    /* Column-major 2x2 coupling, 2 strata, 2 history lags, 6 steps split
       across two separate C-to-Julia calls using a flat caller state buffer. */
    const double gi2[2] = {0.6, 0.4};
    const double K[4] = {0.9, 0.15, 0.1, 0.85};
    const double pop[2] = {400.0, 600.0};
    const double r_mat[12] = {
        1.3, 1.1, 1.3, 1.1, 1.2, 1.0, 1.2, 1.0, 0.9, 0.9, 0.9, 0.9
    };
    const double seed[4] = {2.0, 1.0, 3.0, 1.5};
    double full[12] = {0};
    double part1[6] = {0};
    double part2[6] = {0};
    double state_buf[6] = {0}; /* S * L + S = 2 * 2 + 2 = 6 */
    if (fn2(full, NULL, gi2, 2, K, pop, r_mat, seed, 2, NULL, 1, 2, 6) != 0 ||
        fn2(
            part1, state_buf, gi2, 2, K, pop, r_mat, seed, 2, NULL, 1, 2, 3
        ) != 0 ||
        fn2(
            part2, state_buf, gi2, 2, K, pop, r_mat, NULL, 0, state_buf, 4, 2, 3
        ) != 0) {
        fprintf(stderr, "cr_trim_coupled_step returned error\n");
        return 6;
    }

    int ok = 1;
    double inf_sum = 0.0, rep_sum = 0.0;
    for (int i = 0; i < 6; ++i) {
        inf_sum += inf[i];
        rep_sum += rep[i];
    }
    ok &= check_approx("renewal_inf_sum", inf_sum, 51.50725327618908);
    ok &= check_approx("renewal_rep_sum", rep_sum, 19.574097784701983);
    for (int i = 0; i < 6; ++i) {
        ok &= check_approx("resume_part1", part1[i], full[i]);
        ok &= check_approx("resume_part2", part2[i], full[6 + i]);
    }
    return ok ? 0 : 1;
}
