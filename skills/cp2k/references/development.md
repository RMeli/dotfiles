# CP2K Development Reference

Building, navigating, testing, and debugging the CP2K code base.

## Contents

- [Build systems](#build-systems)
- [Code base tour](#code-base-tour)
- [Code style and formatting](#code-style-and-formatting)
- [Preprocessor and code generation](#preprocessor-and-code-generation)
- [Regression testing](#regression-testing)
- [Adding tests](#adding-tests)
- [Debugging](#debugging)
- [Performance work](#performance-work)

## Build systems

Since release 2026.1 CP2K builds exclusively with CMake; the legacy GNU-make
ARCH-file system (`arch/*.psmp`) is deprecated. Requires Fortran 2008 and C11
compilers, plus DBCSR, BLAS/LAPACK, FFTW, and libwignernj >= 0.8; MPI and
ScaLAPACK for parallel builds. The helper scripts below exist since release
2026.2 - for a 2026.1 checkout, configure CMake manually.

### Helper scripts (recommended)

Two scripts assemble the dependency stack and then run CMake:

- **Toolchain build** - self-contained stack under `tools/toolchain/`:
  ```bash
  cd tools/toolchain
  ./install_cp2k_toolchain.sh            # builds deps into tools/toolchain/install/
  ./build_cp2k.sh -j 16 --preset native-gnu-x86_64
  source ../../install/cp2k_env          # mandatory before running, incl. in job scripts
  cp2k.psmp -v
  ```
  Limited GPU support; may be slimmed down in future in favour of Spack.
- **Spack build** - `make_cp2k.sh` in the source root:
  ```bash
  ./make_cp2k.sh -bd -df all -ef libint2 -ef libxc -ef spglib -ef tblite
  ./make_cp2k.sh --test "--maxtasks 16 --flagslow"
  ```
  `-df all` disables **all** optional features (a minimal build); `-ef
  <pkg>` enables one. Reuses a local `spack/` directory and build cache.
  Run tests later with `install/bin/run_tests`; run anything in the build
  environment with `install/bin/launch <cmd>`.

### Manual CMake

Configure out-of-tree; list presets with `cmake -S . --list-presets`:

```bash
mkdir build
cmake -S . -B build --preset native-gnu-x86_64 \
      -DCP2K_USE_MPI=ON \
      -DCP2K_USE_ACCEL=CUDA -DCMAKE_CUDA_ARCHITECTURES=90
cmake --build build -j 32
cmake --install build
```

Note `-DCP2K_USE_MPI=ON`: without it (default OFF) the build silently
produces `cp2k.ssmp` instead of `cp2k.psmp`.

Key options (see the CUDA/HIP pages in the CP2K manual for the full set):

| Option | Purpose |
|---|---|
| `-DCP2K_USE_ACCEL=CUDA\|HIP\|NONE` | enable GPU acceleration |
| `-DCMAKE_CUDA_ARCHITECTURES=90` | NVIDIA target (e.g. 90=H100, 100=B200) |
| `-DCP2K_WITH_GPU=Mi250` | AMD target (HIP; also accepts NVIDIA names) |
| `-DCP2K_ENABLE_DBM_GPU=OFF` (and `_GRID_GPU`, `_FFT_GPU`, `_LIBXC_GPU`, `_NNP_GPU`) | disable individual GPU backends |
| `-DCP2K_DBCSR_USE_CPU_ONLY=ON` | disable DBCSR GPU backend entirely |
| `-DCP2K_USE_UNIFIED_MEMORY=ON` | experimental AMD unified memory (Mi250X+) |
| `-DCP2K_WITH_GPU_PROFILING=ON` | NVTX/ROCTX events from `timeset`/`timestop` |

Presets such as `native-gnu-x86_64` set `-march=native`; on clusters, build on
a compute node or the binary may target the login node's CPU.

After install: `install/cp2k_env` (source it), `install/bin/launch`, and
`install/bin/run_tests` for toolchain and Spack builds.

## Code base tour

Most logic lives in `src/`; files carry a functional prefix:

| Prefix | Area |
|---|---|
| `qs_*` | Quickstep core: SCF, Kohn-Sham build, integration/collocation |
| `xc_*` | exchange-correlation functionals |
| `md_*`, `mc_*`, `fist_*` | MD, Monte Carlo, classical (FIST) |
| `qmmm_*` | QM/MM |
| `admm_*` | auxiliary density matrix method (hybrids) |
| `ai_*` | primitive Gaussian integrals |
| `cp_fm_*`, `cp_cfm_*` | dense real/complex matrices (ScaLAPACK wrappers) |
| `dbt_*`, `dbcsr_*` | block-sparse tensors (DBCSR / DBT) |
| `fft_*` | FFTs (distributed and local) |
| `mp_*`, `message_*` | MPI layers |
| `machine_*` | architecture-dependent code |
| `input_*` | input parsing |
| `grid_*` | collocation/integration grid task backend |

Notes:

- Heavy Fortran preprocessing via `fypp`; many `*.F` files are generated
  from `*.fypp` templates. Edit the template, not the generated file, when
  both exist.
- Global structure: modules, no global variables; large pieces compile into
  libraries (`libcp2kmain`, `libcp2kbase`, `libcp2kdbcsrwrap`, `libcp2kfft`).
- Quickstep hot path: collocation, integration, sparse linear algebra, FFTs.
  Key containers: `qs_environment_types` (the QS environment), `qs_rho_types`
  (density), `qs_ks_types` (Kohn-Sham matrix and potentials).
- DBCSR was historically a submodule; release tarballs include it, but a plain
  `git clone` of versions <= 2025.2 needs `git submodule update --init --recursive`.
- `data/` holds basis sets, GTH pseudopotentials, and parameter files; the
  binary finds them via `CP2K_DATA_DIR` or relative to the source tree.

## Code style and formatting

- Fortran 2008+; format with the repo's `fprettify` wrapper:
  `./make_pretty.sh` (check before committing; CI enforces it).
- Indentation 3 spaces; uppercase Fortran/OpenMP keywords; sorted `USE`
  statements and declarations; operators surrounded by one space (except
  arithmetic).
- Line breaks: align continuations with the opening delimiter or `=`; use
  `!&` comments and `!&<`/`!&>` blocks to protect hand-tuned alignment from
  the formatter.
- Error handling: prefer `CPASSERT` for internal invariants and the
  established error-abort macros; see docs/development/error-handling.md in
  the repo. Keep user-facing messages actionable.
- Print output through print keys (`&PRINT ... &END`), not bare writes; the
  pattern is documented under "Printkeys" in the developer docs.

## Preprocessor and code generation

- `fypp` generates much of the source (e.g. `message_passing.fypp` defining
  the communication routines). Regenerated at build time - do not hand-edit
  generated files.
- The input reference (manual) is generated from the input section
  definitions, which live next to the using module (search for the section
  name in `src/`).

## Regression testing

Driver: `tests/do_regtest.py <binary-dir> <version>`, e.g.
`./tests/do_regtest.py --mpiranks 2 --ompthreads 2 --maxtasks 8 --workbasedir
$HOME/cp2k-regtesting ./build/bin psmp`.

- The driver reads feature flags from `cp2k.<version> --version` and skips
  tests whose requirements are not met.
- Runs unit-test executables listed in `tests/UNIT_TESTS`, then input-based
  tests from `tests/TEST_DIRS` with `TEST_FILES.toml` matchers.
- Results: `OK`, `RUNTIME FAIL`, `WRONG RESULT`, `TIMED OUT`, `HUGE OUTPUT`,
  `N/A`. Details land in `error_summary` in the work directory.
- Useful flags: `--smoketest` (first input per directory), `--restrictdir`
  / `--skipdir` (regex, repeatable), `--timeout`, `--maxerrors`,
  `--mpiexec 'srun ... --ntasks={N} ...'` for Slurm, `--keepalive` (reuses a
  `cp2k --shell` process), `--valgrind`, `--flagslow`.
- `--mpiranks`/`--ompthreads` are per test, not for the whole allocation; the
  CPU budget is `--maxtasks`. Work base directory must be outside `tests/`.
- On Slurm: pick a small `NTASKS_SINGLE_TEST` (e.g. 2), set
  `--maxtasks $((SLURM_NTASKS * SLURM_CPUS_PER_TASK))`, and use `--mpiexec`
  with `--nodes=1 --cpu-bind=cores`; see the sbatch template in the CP2K
  regtesting guide.
- Run the relevant tests before and after a change; investigate any
  dashboard (dashboard.cp2k.org) failure tied to your patch before merging.

## Adding tests

- Place a focused input in an appropriate `tests/<AREA>/regtest-*/` directory
  (or create one), then record checked quantities in that directory's
  `TEST_FILES.toml` (matcher name, reference value, tolerance; matcher
  definitions in `tests/matchers.toml`, classes in `tests/matcher_classes.py`):

  ```toml
  "my_test.inp" = [ { matcher = "TOTAL_ENERGY", tol = 1e-10, ref = -76.42 } ]
  ```

  The `TEST_FILES.toml` format and available matchers are documented in the
  regression-testing guide; copy an existing entry from a neighbouring
  directory and adapt the keys.
- List the directory in `tests/TEST_DIRS` (with feature/rank conditions when
  needed) - unlisted directories are never run.
- Add a brief comment stating what the test covers; it pays off at 2 a.m.
  when the test breaks.
- When changing references or tolerances, explain the intended scientific or
  numerical reason in the PR.
- Aim to cover new functionality; coverage reports live at
  cp2k.org/static/coverage.

## Debugging

- Reproduce small: minimal input, few ranks, debug build (`pdbg`/`sdbg`).
- `CPASSERT failed` - internal invariant; check the file:line in the message
  box against the input and, if valid, report upstream.
- Fortran `***` fields or `NaN`/`Inf` in output: the run is numerically sick;
  the cause is usually upstream of the printout (see troubleshooting).
- Trace near the crash: `&GLOBAL ... TRACE` (plus `TRACE_MAX`,
  `TRACE_ROUTINES`) prints a per-rank timer trace ending near the offending
  routine.
- Under a debugger: `gdb --args cp2k.psmp -i input.inp`; for MPI, attach per
  rank or use the site's parallel debugger. Valgrind via the regtest driver:
  `--valgrind` (usually with `--keepalive`).
- Input parse errors print file/line/column - fix the input there.

## Performance work

- Establish a baseline with a representative input; judge steady-state
  behaviour (skip the first SCF cycle); repeat runs and report spread.
- Read the built-in timing report before reaching for external profilers;
  interpretation guidance is in the HPC running reference of the skill's
  routing table.
- Instrument new code with `CALL timeset(routineN, handle)` ... `CALL
  timestop(handle)`; only master threads are timed in threaded regions.
- `CALLGRAPH`/`TRACE` inputs give call graphs (kcachegrind) and traces;
  vendor profilers (nsys/ncu, rocprof) need `-DCP2K_WITH_GPU_PROFILING=ON`
  at build time to see NVTX/ROCTX ranges.
- For output timing-report interpretation, see the HPC running reference
  listed in the skill's routing table. For scaling and layout methodology,
  apply the `benchmarking-hpc` skill if available; node-hour cost belongs
  next to time-to-solution.