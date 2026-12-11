# C++ development

DLAF source layout and the idioms needed to modify algorithms, add tests, and stay in style.
Signatures shown here are from the master branch; always confirm against the header you are
editing (they evolve).

## Contents

- [Repository layout](#repository-layout)
- [Core concepts: Matrix, Backend, Device](#core-concepts-matrix-backend-device)
- [pika/P2300 tasking idioms](#pikap2300-tasking-idioms)
- [Algorithm layering](#algorithm-layering)
- [Adding code: workflow](#adding-code-workflow)
- [Assertions](#assertions)
- [Style, formatting, license](#style-formatting-license)
- [CI](#ci)

## Repository layout

```
include/dlaf/           public C++ headers (one top-level header per module)
  eigensolver/          eigensolver algorithms (hermitian_eigensolver, ...)
  factorization/        cholesky, ...
  multiplication/       tridiagonal multiplier, hermitian multiplication (HEMM)
  inverse/              triangular inverse, inverse from Cholesky factor
  auxiliary/            norms (max_norm), ...
  matrix/               Matrix class, distribution, copy, HDF5 I/O, mirror
  communication/        CommunicatorGrid, communicator pipelines, sync/async barriers
  blas/ lapack/         BLAS/LAPACK wrappers around blaspp/lapackpp
  gpu/                  whip-based GPU API layer (cuda/hip agnostic)
  common/ index2d...    index2d, range2d, panel, data descriptors
src/                    implementations (.cpp) mirroring include/dlaf
  c_api/                dlaf_c C API implementation (init, grid, eigensolver, factorization, inverse)
  cusolver/             cuSOLVER/rocSOLVER (tridiagonal eigensolver GPU path)
miniapp/                miniapp_<algorithm> benchmark drivers + miniapp support headers
test/                   unit/, src/, header/ tests (GoogleTest)
spack/                  Spack package (namespace dlaf) for building master
doc/                    Doxygen documentation
.external / external/   googletest, stdexec (bundled externals)
```

## Core concepts: Matrix, Backend, Device

- `dlaf::Matrix<T, Device>`: distributed matrix with a 2D block-cyclic distribution.
  Created from `GlobalElementSize`, `TileElementSize` (block size), and either local memory
  or a `comm::CommunicatorGrid`. Tiles are accessed as senders: `mat.read_sender(index)`,
  `mat.readwrite_sender(index)` (names evolve - check `include/dlaf/matrix/matrix.h`).
  `mat.waitLocalTiles()` blocks until local tiles exist (used around timing regions).
  `MatrixMirror<T, TargetDevice, CPU>` copies host matrices to the GPU and back.
- `dlaf::Backend` enum: `MC` (multi-core) or `GPU`; `Default` maps to GPU if built with
  GPU support, else MC. `dlaf::Device` enum: `CPU`, `GPU`.
- Template parameters `<Backend B, Device D, class T>` on all algorithm wrappers; `T` can be
  float, double, std::complex<float>, std::complex<double>; `BaseType<T>` is the real type.
- A `comm::CommunicatorGrid` wraps MPI_COMM_WORLD (or a sub-communicator) into a 2D
  column-major process grid; algorithms taking a `grid` are the distributed variants,
  algorithms without it are local. Both exist for most algorithms.

## pika/P2300 tasking idioms

- Algorithms build sender chains; a task gets a scheduler from
  `dlaf::internal::getBackendScheduler<backend>(priority, stacksize)` with pika priorities
  (border/internal communication) and custom stack sizes. GPU tasks use `cuda_scheduler`
  from the DLAF-managed pool (streams + cuBLAS/rocBLAS + cuSOLVER/rocSOLVER handles).
- Never block a pika worker on another pika task. Synchronize with `sync_wait` only from
  non-worker contexts, or use mechanisms designed for it (`waitLocalTiles`,
  `comm_grid.wait_all_communicators()`).
- Communication is non-blocking and pipelined (`CommunicatorGrid` holds pipelines, count
  configurable via `--dlaf:communicator-grid-num-pipelines`); polling for MPI progress is
  registered with pika (`start_polling`).
- Algorithm code must stay non-blocking end to end; public wrappers assert preconditions
  then dispatch to `eigensolver::internal::Eigensolver<B, D, T>::call(...)`.

## Algorithm layering

1. Public API header (`include/dlaf/<module>.h`): documents preconditions with `@pre` tags
   and asserts them with `DLAF_ASSERT(cond, values...)` (values are printed on failure).
2. `include/dlaf/<module>/api.h`: declares `internal::Eigensolver<B,D,T>::call(...)` etc.
3. Backend specializations: `src/<module>/<algorithm>/mc.cpp` (MC backend) and `gpu.cpp`
   (GPU backend; CUDA-only kernels are `.cu`, e.g. `tridiag_solver/gpu/kernels.cu`), with
   per-`Device` dispatch for CPU/GPU tiles.
4. Helper layers: `include/dlaf/<module>/internal/*.h` for shared internal routines.
5. C API: `src/c_api/<module>/*.cc` wraps C++ calls with 1-based ScaLAPACK conventions
   (e.g. partial eigenspectrum indices are 1-based in the ScaLAPACK-like C API).
6. Fortran bindings: they live in the separate DLA-Future-Fortran repository (SKILL.md
   routes to their reference file).

## Adding code: workflow

1. Read the matching public header + `api.h` + one backend file to absorb the idiom.
2. Preconditions: add `DLAF_ASSERT` (with context values) in the public wrapper; document
   with `@pre` in the Doxygen comment; match the doc to the assert exactly.
3. Unit tests live in `test/unit/<module>/`, registered in the directory CMakeLists; run
   with ctest (see building-and-testing.md). Tests use GoogleTest; distributed tests run
   under mpirun via the DLAF_MPI_PRESET machinery.
4. For a new algorithm also add or extend a miniapp (`miniapp/miniapp_<name>.cpp`), which
   includes: pika program_options, `dlaf::ScopedInitializer`, CommunicatorGrid, warmup/run
   loop, `--check-result` verification, CSV output lines starting with `CSVData-2`.
5. Update `CHANGELOG.md` under a new "Changes" bullet for user-visible changes.

## Assertions

- Three levels: `DLAF_ASSERT` (cheap, on in all builds by default), `DLAF_ASSERT_MODERATE`
  (on in Debug), `DLAF_ASSERT_HEAVY` (Debug only) - toggled by `DLAF_ASSERT_ENABLE`,
  `DLAF_ASSERT_MODERATE_ENABLE`, `DLAF_ASSERT_HEAVY_ENABLE`.
- Assert messages include the values of expressions passed after the condition; always pass
  relevant values for debugging.
- Never debug-release a failing assert by disabling it; fix the caller.

## Style, formatting, license

- Every file starts with the BSD-3-Clause license header comment block:
  ```cpp
  //
  // Distributed Linear Algebra with Future (DLAF)
  //
  // Copyright (c) ETH Zurich
  // All rights reserved.
  //
  // Please, refer to the LICENSE file in the root directory.
  // SPDX-License-Identifier: BSD-3-Clause
  //
  ```
  `.github/check_license.sh` verifies it; add the year only if the project does.
- Formatting: `clang-format-20` with repo `.clang-format` for `*.cpp/*.h/*.tpp/*.cu`;
  `cmake-format` with `.cmake-format.py` for CMake files; other files: no trailing
  whitespace, single trailing newline. `.github/format.sh` formats everything changed
  against `origin/master`.
- **No tabs in any source file** (CI fails on tabs).
- Add `// clang-format off/on` only for tabular initializations (e.g. option tables) where
  alignment aids readability, as done in `src/init.cpp` and `miniapp` option registration.
- Naming: `snake_case` for functions (renamed from camelCase in 0.2.0), `CamelCase` for
  types, and `SCREAMING_CASE` for enum values (`Backend::MC`, `Backend::GPU`,
  `Device::CPU`, `Device::GPU`).

## CI

- GitHub Actions: license check, format check, and light builds.
- GitLab (CSCS CI mirror via webhook): the full matrix (compilers, CUDA/HIP, MKL, scalapack,
  uenv-based GPU runs). PRs get CI automatically.
- `ci/` directory contains the CI scripts (Docker/uenv environments, job scripts).
