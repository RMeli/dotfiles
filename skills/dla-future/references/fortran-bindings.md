# DLA-Future-Fortran bindings

https://github.com/eth-cscs/DLA-Future-Fortran - a synchronous ScaLAPACK-like Fortran
interface to DLA-Future. The whole interface lives in a single module,
`src/dlaf_fortran.f90`, installed as `dlaf_fortran.mod` (target `DLAF::Fortran`). It is a
**ScaLAPACK drop-in**: routines take a subset of the ScaLAPACK arguments (no workspace
arguments), and grids are created on top of BLACS contexts.

## Contents

- [Version compatibility and build](#version-compatibility-and-build)
- [API surface](#api-surface)
- [ScaLAPACK migration pattern](#scalapack-migration-pattern)
- [Fortran tests](#fortran-tests)
- [Extending the bindings](#extending-the-bindings)
- [Pitfalls](#pitfalls)

## Version compatibility and build

- DLA-Future-Fortran 0.5.0 requires `find_package(DLAF 0.10.0 REQUIRED)` (check the
  current constraint in its `CMakeLists.txt`; versioned releases of the bindings track
  versioned releases of DLAF).
- Build:

```bash
cmake -B build -GNinja \
  -DCMAKE_BUILD_TYPE=RelWithDebInfo \
  -DCMAKE_PREFIX_PATH=$DLAF_INSTALL_PREFIX \
  -DDLAF_FORTRAN_BUILD_TESTING=ON \
  -DDLAF_FORTRAN_WITH_MKL=ON           # only when DLAF was built against MKL
cmake --build build
ctest --test-dir build --output-on-failure
cmake --install build --prefix $DLAF_INSTALL_PREFIX
```

- Options: `DLAF_FORTRAN_BUILD_TESTING` (OFF by default), `DLAF_FORTRAN_WITH_MKL`,
  `DLAF_FORTRAN_WITH_MPI_F08`, `DLAF_FORTRAN_CSCS_CI` (the last three only affect
  testing; they are `cmake_dependent_option`s of testing).
- Fortran module files are compiler-specific; the bindings install `dlaf_fortran.mod` into
  `${CMAKE_INSTALL_INCLUDEDIR}`, so consuming projects must use the same Fortran compiler
  that built the bindings.
- `fypp` (the Fortran preprocessor, `pip install fypp`) is required to build the tests
  (they are generated from templates). The library itself does not require fypp.

## API surface

Naming: `dlaf_p<s,d,c,z><scalapack_name>` mirroring ScaLAPACK drivers
(`dlaf_pspotrf`, `dlaf_pdpotrf`, `dlaf_pcpotrf`, `dlaf_pzpotrf`, `dlaf_pspotri`, ...,
`dlaf_pssyevd`, `dlaf_pdsyevd`, `dlaf_pcheevd`, `dlaf_pzheevd`, and the generalized
`dlaf_pssygvd`/`dlaf_pdsygvd`/`dlaf_pchegvd`/`dlaf_pzhegvd`). Variants: `_partial_spectrum`
(ScaLAPACK `IL`/`IU` 1-based index range, e.g. `dlaf_pzheevd_partial_spectrum`) and
`_factorized` (generalized solver with a pre-computed B factorization, e.g.
`dlaf_pzhegvd_factorized`). Lifetime/grid management:

```fortran
call dlaf_initialize()                                ! init pika + DLAF runtime
call dlaf_create_grid_from_blacs(blacs_context)       ! wrap an existing BLACS context
! ... dlaf_pXpotrf / dlaf_pXsyevd / dlaf_pXheevd ...  ! workspace arguments dropped
call dlaf_free_grid(blacs_context)
call dlaf_finalize()
```

Example signatures (subset - confirm in `src/dlaf_fortran.f90`):

```fortran
! Cholesky: ScaLAPACK arguments minus workspaces
call dlaf_pdpotrf(uplo, n, a, ia, ja, desca, info)

! Hermitian eigensolver (all eigenvalues/eigenvectors):
! ScaLAPACK pzheevd(jobz, uplo, n, a, ia, ja, desca, w, z, iz, jz, descz, work, ...) becomes
call dlaf_pzheevd(uplo, n, a, ia, ja, desca, w, z, iz, jz, descz, info)

! Partial eigenspectrum: 1-based IL/IU like ScaLAPACK pXsyevx
call dlaf_pzheevd_partial_spectrum(uplo, n, a, ia, ja, desca, w, z, iz, jz, descz, il, iu, info)
```

Compared to ScaLAPACK: `JOBZ` is gone (eigenvectors always computed), work/rwork/iwork and
their sizes (`LWORK`, `LRWORK`, `LIWORK`) are gone, and everything else (descriptors,
indices) follows ScaLAPACK conventions. `info` reporting follows ScaLAPACK conventions.
The eigenvalue vector `w` is local (non-distributed) and in host memory on every rank;
GPU transfers are handled internally.

## ScaLAPACK migration pattern

For an existing ScaLAPACK code (diff-style, from the official docs):

```fortran
 call mpi_init_thread(...)                ! MPI_THREAD_MULTIPLE required by DLAF
+call dlaf_initialize()
 call blacs_get(0, 0, blacs_context)
 call blacs_gridinit(blacs_context, ...)
+call dlaf_create_grid_from_blacs(blacs_context)
 
-! Workspace setup (work, rwork, iwork)
-
-call pzheevd('V', 'L', n, a, 1, 1, desca, w, z, 1, 1, descz, work, lwork, rwork, lrwork, iwork, liwork, info)
+call dlaf_pzheevd('L', n, a, 1, 1, desca, w, z, 1, 1, descz, info)
 
-! Workspace cleanup
 
+call dlaf_free_grid(blacs_context)
 call blacs_gridexit(blacs_context)
+call dlaf_finalize()
 call mpi_finalize(...)
```

Notes:
- Initialize once per program; a grid per BLACS context in use. All DLAF grids are freed
  automatically at `dlaf_finalize` since DLAF 0.9.0, but explicit `dlaf_free_grid` before
  `blacs_gridexit` is the documented pattern.
- The matrix layout (descriptors, block sizes) is unchanged, so a drop-in swap must
  produce eigenvalues matching ScaLAPACK to solver tolerance. Validate before benchmarking.
- ScaLAPACK wrapper libraries (e.g. ELPA-style shims) are unaffected; only the direct
  `pX...` calls change.

## Fortran tests

- `test/` contains `init`, `grid1`, `grid2` plus one driver per routine per type per
  triangle: `p{s,d,c,z}potrf_{lower,upper}`, `p{s,d,c,z}potri_{lower,upper}`,
  `p{s,d,c,z}syevd`/`p{s,d,c,z}heevd`, `p{s,d,c,z}sygvd`/`p{s,d,c,z}hegvd`.
- Tests are preprocessed with fypp and **must run on 6 MPI ranks** (the build errors
  otherwise: `Set -DMPIEXEC_MAX_NUMPROCS=6`).
- On the CSCS CI the `DLAF_FORTRAN_CSCS_CI=ON` variant drops the mpirun wrapper (the CI
  runner launches tests with its own mpirun).

## Extending the bindings

- The interface is one file: `src/dlaf_fortran.f90`. New routines go there, following the
  existing `interface` blocks and C-interoperability style (`use iso_c_binding`).
- Each new ScaLAPACK-equivalent routine needs: the Fortran wrapper, a matching C API in
  DLA-Future (`include/dlaf_c/...`, `src/c_api/...`) - the bindings call DLAF's C API, so
  if the C API is missing, the C API must be extended first in the DLA-Future repo.
- Add a test following the existing pattern (one `pX..._<variant>.f90` per routine), and
  register it in `test/CMakeLists.txt` (executable list + `add_tests` call).
- Update both repositories' `CHANGELOG.md` when user-facing.

## Pitfalls

- Forgetting `dlaf_initialize`/`dlaf_finalize` (or calling DLAF routines before
  initialization) - the runtime asserts or hangs. Each call into the bindings resumes the
  pika runtime and suspends it on return; Fortran code must not spawn pika tasks of its own.
- Matrices and the eigenvalue vector must be in host memory; GPU movement is handled
  internally by the bindings.
- Calling DLAF routines before `dlaf_create_grid_from_blacs` for that context.
- Building the bindings with a different Fortran compiler or DLAF version than the
  application links against - module files and C interoperability break.
- Assuming ScaLAPACK workspace queries (the `lwork=-1` idiom) work - there are no
  workspaces; remove the query logic entirely.
- Expecting `JOBZ='N'` support - eigenvalues-only variants may not exist; check
  `dlaf_fortran.f90` before promising it, and fall back to full solves if not.
- Tests not running on exactly 6 ranks.
