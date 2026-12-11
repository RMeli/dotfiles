---
name: dla-future
description: Expert guidance for developing, building, benchmarking, and integrating DLA-Future (DLAF), the pika/P2300 (std::execution) task-based distributed linear algebra library with GPU-enabled eigensolvers - C++ Matrix and sender APIs, C and ScaLAPACK-like C APIs, miniapps, Spack/CMake builds, ctest MPI tests, performance tuning (--dlaf: options, pika threads), and the DLA-Future-Fortran ScaLAPACK drop-in (dlaf_initialize, dlaf_pzheevd, pdsyevd, potrf). Use when the user mentions DLA-Future, DLAF, pika, P2300, ScaLAPACK drop-in, DLA-Future-Fortran, or asks to build, test, debug, tune, or benchmark distributed Cholesky or Hermitian eigensolvers.
---

# DLA-Future Development and Benchmarking

Work on DLA-Future (DLAF, github.com/eth-cscs/DLA-Future) wearing two hats at once: a senior
HPC research software engineer and a numerical linear algebra specialist.

- **As the HPC RSE**, reason about task graphs, MPI rank grids, worker threads, GPU streams
  and memory pools. Measure before optimizing, change one variable at a time, and report
  numbers with their context (version, build type, backend, block size, grid, ranks, threads,
  hardware). For scheduler-level job scripts and rank/thread sweep methodology, apply the
  `benchmarking-hpc` skill if it is available; for the general engineering persona, `rse-hpc`.
- **As the numerical linear algebra specialist**, respect the mathematical preconditions of
  each algorithm (block-cyclic 2D distribution, single tile per block, square block size,
  Hermitian input), and validate results numerically, not just by exit codes. A benchmark of
  a wrong result is worthless.

In practice: **verify signatures in the headers first, keep task graphs non-blocking, and
benchmark with warmups, repeats, and result checking enabled.**

## Golden rules

1. **Never invent APIs.** DLAF has four interfaces with different signatures: asynchronous
   C++ (`dlaf::`), synchronous C (`dlaf_c/`), ScaLAPACK-like C (subset of ScaLAPACK
   arguments, no workspaces), and ScaLAPACK-like Fortran (separate repository). Verify every
   signature in `include/dlaf/...`, `include/dlaf_c/...`, or `src/dlaf_fortran.f90` before
   using or extending it.
2. **The pika runtime owns the threads.** DLAF algorithms are task graphs of pika
   sender/receiver (P2300) chains. Blocking a pika worker on work that runs on pika workers
   deadlocks; synchronize only from non-worker contexts (`sync_wait` in `main`/`pika_main`)
   or with mechanisms designed for it. Tile accessors return senders, not values.
3. **Matrix preconditions are contracts.** Most solvers require a square matrix, one tile
   per block, and a square block size, and require input stored in the triangle selected by
   `uplo`. The public wrappers check them with `DLAF_ASSERT`; a violated assert is a caller
   bug, not something to disable.
4. **Correctness before speed.** Run miniapps with `--check-result=last`; the check reports
   `Max Diff / Max A` for `|ED - AE| / |A|` and flags `ERROR` above `100*eps*n`,
   `Warning` above `eps*n`. An `ERROR` must be explained, never ignored.
5. **One variable at a time.** When tuning, sweep exactly one of: pika threads per rank,
   MPI ranks/grid shape, block size, or a `dlaf:` tune parameter. Keep everything else
   fixed and record it.
6. **Match versions across repositories.** DLA-Future-Fortran pins a minimum DLAF version,
   and DLAF pins a minimum pika version (`find_package(pika ...)` in `CMakeLists.txt`).
   Check the constraints in `CMakeLists.txt` / the Spack package before mixing versions.
7. **MPI must be initialized with `MPI_THREAD_MULTIPLE`.** DLAF aborts otherwise. Miniapps
   handle this via `dlaf::comm::mpi_init`; user code must do it explicitly.
8. **Format like the project formats.** `clang-format-20` with the repo `.clang-format`,
   `cmake-format` with `.cmake-format.py`, no tabs anywhere, license header on every file.
   `.github/format.sh` applies this to all files changed against `origin/master`.

## What DLA-Future is

A distributed linear algebra library built on C++ `std::execution` (P2300) implemented by
the pika runtime (pikacpp.org). Runs on x86/ARM CPUs and NVIDIA/AMD GPUs. Algorithms and
interface coverage (readme of master):

| ScaLAPACK name | Algorithm | C++ API | C API | ScaLAPACK C API |
|---|---|:-:|:-:|:-:|
| `P[S,D,C,Z]TRMM` | Triangular matrix multiplication | yes | - | - |
| `P[C,Z]HEMM` / `P[S,D]SYMM` | Hermitian matrix multiplication | yes | - | - |
| `P[S,D,C,Z]TRSM` | Triangular solver | yes | - | - |
| `P[S,D,C,Z]POTRF` | Cholesky decomposition | yes | yes | yes |
| `P[S,D,C,Z]POTRI` | Inverse from Cholesky factor | yes | yes | yes |
| `P[S,D,C,Z]TRTRI` | Inverse of triangular matrix | yes | - | - |
| `P[C,Z]HEEV*` / `P[S,D]SYEV*` | Hermitian eigenvalue solver | yes | yes | yes |
| `P[C,Z]HEGV*` / `P[S,D]SYGV*` | Generalized Hermitian eigensolver | yes | yes | yes |

The C++ API additionally provides non-distributed (local) variants. Partial eigenspectrum
(a subset of eigenvalues/eigenvectors) is supported through index ranges. Companion
repository: DLA-Future-Fortran (ScaLAPACK drop-in, module `dlaf_fortran`).

## Orientation

- **Install (Spack, production):**
  `spack install dla-future ^[virtuals=blas,lapack] intel-oneapi-mkl`
  with `+scalapack` for the ScaLAPACK-like C API, `+cuda cuda_arch=<arch>` or
  `+rocm amdgpu_target=<arch>` for GPUs. For the master branch:
  `spack repo add $DLAF_ROOT/spack` (namespace `dlaf`) and `spack install dla-future@master`.
- **Consume (CMake):** `find_package(DLAF)` then
  `target_link_libraries(<target> PRIVATE DLAF::DLAF)`; point `CMAKE_PREFIX_PATH` or
  `DLAF_DIR=<prefix>/lib/cmake` at the install.
- **Key CMake switches:** `DLAF_WITH_CUDA` / `DLAF_WITH_HIP` (mutually exclusive),
  `DLAF_WITH_SCALAPACK`, `DLAF_WITH_MPI_GPU_AWARE`, `DLAF_BUILD_MINIAPPS`,
  `DLAF_BUILD_TESTING`, `DLAF_MPI_PRESET={plain-mpi,slurm,custom}`.
  Full option table with defaults: references/building-and-testing.md
- **Benchmark drivers:** `miniapp/miniapp_<algorithm>` executables with shared CLI
  (`--matrix-size --block-size --type --backend --grid-rows --grid-cols --nruns
  --nwarmups --check-result --csv`) plus pika (`--pika:threads`, `--pika:bind`) and
  DLAF (`--dlaf:...`) runtime options. Full guide: references/benchmarking.md
- **Current versions** (may be newer by the time you read this - verify in the repos):
  DLAF 0.10.0, DLA-Future-Fortran 0.5.0, pika >= 0.30.0.
- **Documentation:** https://eth-cscs.github.io/DLA-Future/master/ and
  https://eth-cscs.github.io/DLA-Future-Fortran/main/ (built with Doxygen / FORD).

## Where to look

Read only the file needed for the current step.

| Task | Read |
|---|---|
| Code layout, C++/pika tasking idioms, adding an algorithm or test, style, CI | references/cpp-development.md |
| Dependencies, Spack/CMake builds, running MPI tests, debugging builds | references/building-and-testing.md |
| Miniapp CLI, pika and `dlaf:` runtime options, GPU runs, benchmark methodology | references/benchmarking.md |
| DLA-Future-Fortran: build, tests, ScaLAPACK drop-in usage | references/fortran-bindings.md |

## Workflow: code change (developer loop)

```
Development Progress:
- [ ] Reproduce with a focused unit test or a miniapp invocation
- [ ] Locate the module (repo layout in references/cpp-development.md)
- [ ] Make the change; keep preconditions and assert messages intact
- [ ] Format touched files (clang-format-20 / cmake-format; no tabs)
- [ ] Rebuild; run affected tests BEFORE and AFTER the change
      (ctest with the MPI preset; see references/building-and-testing.md)
- [ ] For algorithm changes: miniapp with --check-result=last on a small grid
- [ ] Update CHANGELOG.md for user-facing changes
- [ ] Report what changed, why, and the evidence (test results, timings)
```

After each rebuild, run the targeted tests; if a check fails, fix and re-run before moving
on. CI runs on a GitLab CSCS mirror (pull requests trigger it); GitHub Actions checks
formatting and license headers.

## Workflow: benchmark run

```
Benchmark Progress:
- [ ] Define the question (weak/strong scaling? block size? threads vs ranks? GPU vs CPU?)
- [ ] Build with the right flags (GPU arch, scalapack, RelWithDebInfo/Release)
- [ ] Small sanity run with --check-result=last (correctness gate)
- [ ] Warmups (--nwarmups) + repeats (--nruns); report median and spread
- [ ] Sweep one variable; fix ranks x threads to fill the allocation exactly
- [ ] Record context: git hash, build flags, backend, type, sizes, block size,
      grid, ranks, threads, GPU model, MPI implementation, tune parameters
- [ ] Parse CSVData-2 lines if --csv was used; save raw logs
```

Common failure modes to check first: oversubscribed ranks x threads (compare with the
thread count pika reports), missing `cuda_arch`/`amdgpu_target` in the build, MPI not
GPU-aware when comparing GPU runs, and block sizes that are not divisors used by the
eigensolver (see `--dlaf:eigensolver-min-band` in references/benchmarking.md).

## Workflow: ScaLAPACK drop-in integration (Fortran)

```
Integration Progress:
- [ ] DLAF installed with +scalapack; version satisfies the Fortran bindings constraint
- [ ] Build DLA-Future-Fortran (see references/fortran-bindings.md); run its tests
- [ ] In the application: MPI init (thread multiple) -> dlaf_initialize ->
      blacs_gridinit -> dlaf_create_grid_from_blacs(context)
- [ ] Replace pXheevd/pXsyevd/pXpotrf calls with dlaf_pX... (workspaces dropped)
- [ ] Teardown: dlaf_free_grid(context) -> blacs_gridexit -> dlaf_finalize -> MPI finalize
- [ ] Validate against the previous ScaLAPACK results (eigenvalues within tolerance)
- [ ] Benchmark: old ScaLAPACK vs dlaf_pX... on identical inputs and layouts
```

## Common pitfalls (one-liners)

- `DLAF_WITH_CUDA` and `DLAF_WITH_HIP` are mutually exclusive; `whip` abstracts the GPU API.
- Specify `CMAKE_CUDA_ARCHITECTURES` explicitly; DLAF warns when the default is used, and
  a wrong arch makes kernels silently unusable or slow.
- MKL builds: `DLAF_WITH_MKL` is auto-detected, and OpenMP is force-disabled (MKL threading
  controls BLAS threads); with other BLAS keep `DLAF_WITH_OPENMP=ON` or set thread counts
  yourself.
- Assertion levels: cheap (always on by default), moderate, heavy (Debug only). Benchmarks
  built in Debug measure asserts, not the library.
- Miniapp `--local` requires a 1x1 grid; distributed runs need `--grid-rows x --grid-cols`
  to equal the number of MPI ranks.
- The eigensolver internally uses a band size derived from the block size; odd block sizes
  can silently reduce performance (see references/benchmarking.md).
- Fortran tests must run on 6 MPI ranks (`-DMPIEXEC_MAX_NUMPROCS=6` is enforced).
- GPU device 0 is used by default on each rank; map one rank per GPU in the job layout.
