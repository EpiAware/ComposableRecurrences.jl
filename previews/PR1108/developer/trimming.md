# Trimmed builds and shared libraries

`JuliaC` with `--trim=safe` compiles a Julia project into a native executable or a C-callable shared library containing only the code reachable from its entrypoints. The bundle runs without a Julia installation and starts with no JIT compilation delay. The build fails on any call that the compiler cannot resolve from the argument types alone.

## What trims
- The forward path of the public API trims on Julia 1.12 and later, including [`Recurrence`](/lib/public#ComposableRecurrences.Recurrence), [`Convolution`](/lib/public#ComposableRecurrences.Convolution), couplings, modifiers, [`State`](/lib/public#ComposableRecurrences.State) resumption, traces, computed kernels, [`window_sums`](/lib/public#ComposableRecurrences.window_sums) and [`growth`](/lib/public#ComposableRecurrences.growth).

- User-defined modifiers, couplings and parameters trim when every struct field has a concrete type and every method call resolves from its argument types.

- Build a sparse coupling matrix as a module `const` or from `SparseMatrixCSC` column pointers, because `SparseArrays.sparse` triplet assembly does not trim on Julia 1.12.

- Operator calls run serially on Julia 1.12 and 1.13, because setting [`EXECUTOR`](/lib/public#ComposableRecurrences.EXECUTOR) with `ScopedValues.with` does not trim.

- Automatic differentiation backends and optional package extensions are not trim-tested.

## Building a shared library

Any language with a C foreign function interface can load a trimmed shared library built with `--output-lib` and `--compile-ccallable`. Because the Julia compiler is stripped from a trimmed bundle, the Julia code defines concrete model entrypoints and exposes flat C types across the boundary.

Consider a renewal model with susceptible depletion followed by a reporting delay,

$$\begin{aligned}
v_t &= R_t \sum_{l=1}^{L_g} g_l \, I_{t-l}, \\
I_t &= S_{t-1} \big(1 - e^{-v_t / N}\big), \qquad S_t = S_{t-1} \, e^{-v_t / N}, \\
C_t &= \rho \sum_{l=0}^{L_w - 1} w_l \, I_{t-l},
\end{aligned}$$

where $I_t$ is infections at time $t$, $S_t$ is the remaining susceptible pool of population $N$, $C_t$ is reported cases and $R_t$ is the reproduction number. The weights $g_l$ and $w_l$ are the generation interval and reporting delay, and $\rho$ is the reporting share.

Create a small Julia package `RenewalLib` that depends on `ComposableRecurrences` and defines a `Base.@ccallable` entrypoint in `src/RenewalLib.jl`:

```julia
module RenewalLib

using ComposableRecurrences
using ComposableRecurrences: Depletion

Base.@ccallable function renewal_reports(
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

    renewal = Recurrence(gi; modifiers = (Depletion(pop),))
    delay = Convolution(delay_pmf)
    inf = renewal(R; history)
    rep = delay(inf; gain = ascertainment, history)
    copyto!(infections_out, inf)
    copyto!(reports_out, rep)
    return Cint(0)
end

end
```

Keep three memory rules in mind when writing `@ccallable` wrappers.
- Allocate input and output buffers in the caller and wrap them with `unsafe_wrap(Array, ptr, dims)` so no Julia-allocated array is returned across the C boundary.

- Multi-stratum arrays are column-major (`strata × time`), so stratum entries at one time step are contiguous in memory.

- To pause and resume across C calls without holding a Julia handle, copy `vec(state)` into a caller `Float64` buffer. On the next call at `next_t`, build a zero-step template with `stop = next_t - 1` and `record = Resume()`, then pass [`State`](/lib/public#ComposableRecurrences.State)`(tmpl.state, buf; t = next_t)` to [`advance!`](/lib/public#ComposableRecurrences.advance!).

Compile and bundle the shared library with `JuliaC`, passing `--jl-option handle-signals=no` so an embedding runtime such as Python or R keeps its own signal handlers:

```bash
julia --project=@juliac -e 'using Pkg; Pkg.add(name = "JuliaC", version = "0.3")'
julia --project=RenewalLib -e 'using Pkg; Pkg.instantiate()'
julia --project=@juliac -e 'using JuliaC; JuliaC.main(ARGS)' -- \
    --output-lib build/librenewal \
    --compile-ccallable \
    --jl-option handle-signals=no \
    --bundle build \
    --trim=safe \
    --experimental \
    RenewalLib
```

The relocatable bundle in `build/` places `librenewal.so` (Linux) or `librenewal.dylib` (macOS) under `build/lib/`, and `librenewal.dll` under `build/bin/` on Windows, alongside the trimmed runtime libraries.

## Calling the library from Python or C

`JuliaC` adds a library constructor that initialises the bundled Julia runtime automatically when the library is loaded.

From Python, load the library with `ctypes` and pass contiguous `double` buffers (or `numpy.float64` arrays via `.ctypes.data_as(dbl_ptr)`):

```python
import ctypes

lib = ctypes.CDLL("./build/lib/librenewal.so")  # .dylib on macOS
dbl_ptr = ctypes.POINTER(ctypes.c_double)
lib.renewal_reports.argtypes = [
    dbl_ptr, dbl_ptr,
    dbl_ptr, ctypes.c_int,
    dbl_ptr, ctypes.c_int,
    dbl_ptr, ctypes.c_int,
    dbl_ptr, ctypes.c_int,
    ctypes.c_double, ctypes.c_double,
]
lib.renewal_reports.restype = ctypes.c_int

gi = (ctypes.c_double * 3)(0.2, 0.5, 0.3)
delay = (ctypes.c_double * 3)(0.1, 0.6, 0.3)
r_t = (ctypes.c_double * 6)(1.5, 1.5, 1.4, 1.2, 1.0, 0.9)
hist = (ctypes.c_double * 3)(4.0, 5.0, 6.0)
inf = (ctypes.c_double * 6)()
rep = (ctypes.c_double * 6)()

rc = lib.renewal_reports(
    inf, rep, gi, 3, delay, 3, r_t, 6, hist, 3, 500.0, 0.4
)
assert rc == 0
print(list(rep))
```

From C (or from an R `.Call` / C++ wrapper), load the symbol with `dlopen` and `dlsym`, or link directly against `librenewal`:

```c
void *h = dlopen("./build/lib/librenewal.so", RTLD_NOW | RTLD_LOCAL);
renewal_reports_fn fn = (renewal_reports_fn)dlsym(h, "renewal_reports");
int rc = fn(inf, rep, gi, 3, delay, 3, r_t, 6, hist, 3, 500.0, 0.4);
```

## Prebuilt C library

For callers in C, C++, Python, R or Rust who do not define custom Julia types, the project in `clib/` builds into a shared library (`libcomposablerecurrences`) with a C99 header (`clib/include/composablerecurrences.h`). The C library workflow builds, tests and packages relocatable archives for Linux (`x86_64` and `aarch64`), macOS (`aarch64`) and Windows (`x86_64`), and attaches them to GitHub Releases.

Every function takes caller-allocated buffers and returns a `cr_status_t` status code (`CR_OK = 0`), with no opaque handles to allocate or free.

|                                   Entrypoint |                                                                                                                                                                                           Purpose |
| --------------------------------------------:| -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------:|
|                             `cr_abi_version` |                                                                                                                                       Query the compiled C ABI integer version (`CR_ABI_VERSION`) |
|                       `cr_recurrence_simple` |                                                                                                                                                1D or `S × T` linear or densely coupled recurrence |
|                    `cr_recurrence_depletion` |                                                                                               Single-pool susceptible depletion (`Hazard`, `Floor` or `Truncate`) with optional final pool output |
|   `cr_recurrence_sizes`, `cr_recurrence_run` | General composable recurrence with fixed or time-varying kernels, dense/diagonal/0-based CSC sparse couplings, a runtime array of modifiers, flat `double*` state resumption, pressure and traces |
|               `cr_recurrence_step_particles` |                               Batched multi-particle step across `P` state columns and per-particle gains or additions, constructing the operator once for particle filters and ensemble rollouts |
|                                `cr_convolve` |                                                                                                                                       Forward or transposed (`c'`) 1D and stratified convolutions |
| `cr_contributions`, `cr_table_contributions` |                                                                                              Lag-by-lag convolution contributions and right-truncated reporting triangles by report or onset time |
|                             `cr_window_sums` |                                                                                                                             Aggregation over consecutive or arbitrary `[first, end]` time windows |
|                                  `cr_growth` |                                                                                                                      Euler–Lotka and stratified growth rate, profile and exponential seed history |
|                          `cr_compose_delays` |                                                                                                                                Discrete convolution chaining a sequence of delay PMFs per stratum |
|                                 `cr_smc_run` |                                               Negative Binomial bootstrap SMC and online filter with delay chains, right-truncation nowcasting, AR(`p`) latent `R_t`, and day-of-week multipliers |
|                                `cr_smc2_run` |                                          Adaptive Negative Binomial SMC2 with weighted empirical-covariance RW, independent Gaussian, or diagonal MH proposals and optional day-of-week inference |

The runtime modifier array (`cr_modifier_t`) chains standard step stages in any order at run time. It covers multi-pool `Depletion` with flows and queue overflow, `Redistribute`, `Allocate`, affine or saturating scaling (`CR_MOD_SCALE_CLAMP`), and recent-output exponential feedback (`CR_MOD_RECENT_EXP`).

```c
#include "composablerecurrences.h"

const double gi[2] = {0.6, 0.4};
const double r_t[4] = {1.5, 1.4, 1.2, 1.0};
const double seed[2] = {2.0, 3.0};
const double pop = 1000.0;
double infections[4] = {0};
double final_pool = 0.0;

int32_t rc = cr_recurrence_depletion(
    infections, &final_pool, gi, 2, NULL, &pop, 0,
    CR_FORM_HAZARD, 1.0, r_t, NULL, seed, 2, 1, 4
);
```

## Standalone executables and CI checks

Defining `function (@main)(args::Vector{String})::Cint` and building with `--output-exe` produces a standalone command-line binary in `build/bin/`. A build can pass static verification and still fail at run time on a call made by the runtime, so every trimmed target should be executed as well as compiled.

The two trimmed builds are checked by separate CI workflows whenever `src`, `test/trim`, or `clib` change:
- `test/trim/src/TrimApp.jl` exercises the forward path across the public API and user-defined extension types as a trimmed executable (`--output-exe`) in the Trim workflow.

- `clib/src/ComposableRecurrencesCLib.jl` builds `libcomposablerecurrences` (`--output-lib`), and `clib/test/test_clib.c` loads the bundle with `dlopen` and verifies every C ABI entrypoint (including [`State`](/lib/public#ComposableRecurrences.State) resumption across calls) in the C library workflow.

To run both checks locally (using `.dylib` and `-lm` on macOS, or `.so` and `-ldl -lm` on Linux):

```bash
julia --project=@juliac -e 'using Pkg; Pkg.add(name = "JuliaC", version = "0.3")'
julia --project=test/trim -e 'using Pkg; Pkg.instantiate()'
julia --project=clib -e 'using Pkg; Pkg.instantiate()'

julia --project=@juliac -e 'using JuliaC; JuliaC.main(ARGS)' -- \
    --output-exe trimapp --bundle test/trim/build-exe \
    --trim=safe --experimental test/trim
test/trim/build-exe/bin/trimapp

mkdir -p clib/build-stage
julia --project=@juliac -e 'using JuliaC; JuliaC.main(ARGS)' -- \
    --output-lib clib/build-stage/libcomposablerecurrences \
    --compile-ccallable --jl-option handle-signals=no \
    --bundle clib/build --trim=safe --experimental clib
cc -O2 -o clib/build/test_clib clib/test/test_clib.c -lm
clib/build/test_clib clib/build/lib/libcomposablerecurrences.dylib
```
