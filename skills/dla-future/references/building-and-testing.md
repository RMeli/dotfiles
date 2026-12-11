# Building and testing

Dependencies, Spack and manual builds, and how to run the test suites. Option names and
defaults follow the master branch `BUILD.md` and `CMakeLists.txt`; verify against the
checkout you are working on.

## Contents

- [Dependencies](#dependencies)
- [Spack build](#spack-build)
- [Manual CMake build](#manual-cmake-build)
- [CMake options](#cmake-options)
- [Consuming DLAF from another project](#consuming-dlaf-from-another-project)
- [Running the tests](#running-the-tests)
- [Debugging a failing build or test](#debugging-a-failing-build-or-test)

## Dependencies

Required: MPI, pika (built with `PIKA_WITH_MPI=ON` and `PIKA_WITH_CUDA=ON` if CUDA),
Umpire, blaspp, lapackpp, a BLAS/LAPACK implementation (Intel MKL, OpenBLAS, NVPL, ...).
Optional: ScaLAPACK (for the ScaLAPACK-like C API), whip (GPU only, fetched automatically),
CUDA toolkit or HIP/ROCm, GoogleTest (bundled), Doxygen (docs), HDF5.

Version constraints live in the Spack package
(https://packages.spack.io/package.html?name=dla-future) and in `CMakeLists.txt`
(search for `find_package(pika` near the top). Check them rather than assuming.

## Spack build

```bash
# Minimal (CPU)
spack install dla-future ^[virtuals=blas,lapack] intel-oneapi-mkl

# With ScaLAPACK-like C API
spack install dla-future +scalapack ^[virtuals=blas,lapack,scalapack] intel-oneapi-mkl

# GPUs (variants: +cuda cuda_arch=<arch>, +rocm amdgpu_target=<arch>,
# +mpi-gpu-aware [+mpi-gpu-force-contiguous])
spack install dla-future +cuda cuda_arch=90 ^[virtuals=blas,lapack] intel-oneapi-mkl

# Debug build of DLAF and pika
spack install dla-future %clang build_type=Debug ^pika build_type=Debug ^mpich ~fortran

# Master branch: add the in-repo package (namespace dlaf)
git clone https://github.com/eth-cscs/DLA-Future.git
spack repo add $DLAF_ROOT/spack
spack install dla-future@master <variants>

spack info dla-future   # list all variants
```

## Manual CMake build

```bash
cmake -B build -GNinja \
  -DCMAKE_BUILD_TYPE=RelWithDebInfo \
  -DCMAKE_INSTALL_PREFIX=$DLAF_INSTALL_PREFIX \
  -Dpika_DIR=... -Dblaspp_DIR=... -Dlapackpp_DIR=... -DUmpire_DIR=... \
  -DDLAF_LAPACK_LIBRARY="-lmkl_intel_lp64;-lmkl_sequential;-lmkl_core" \
  -DDLAF_WITH_CUDA=OFF
cmake --build build
cmake --install build
```

Notes:
- Default build type is `RelWithDebInfo`; benchmarks and production should never use Debug.
- `BUILD_SHARED_LIBS` defaults to `ON`; static builds need `BUILD_SHARED_LIBS=OFF`.
- MKL is auto-detected via a try-compile (`mkl_set_num_threads`); `DLAF_WITH_MKL=ON` forces
  it and force-disables OpenMP in DLAF (MKL controls its own threading).
- `DLAF_WITH_CUDA` requires `CMAKE_CUDA_ARCHITECTURES`; set it explicitly or you get a
  warning plus the CMake default architecture.

## CMake options

| Option | Default | Note |
|---|---|---|
| `DLAF_WITH_CUDA` | OFF | NVIDIA GPUs (mutually exclusive with HIP) |
| `DLAF_WITH_HIP` | OFF | AMD GPUs |
| `DLAF_WITH_SCALAPACK` | OFF | ScaLAPACK-like C API (needs ScaLAPACK) |
| `DLAF_WITH_MPI_GPU_AWARE` | OFF | GPU-to-GPU communication (set with GPU builds) |
| `DLAF_WITH_MPI_GPU_FORCE_CONTIGUOUS` | OFF | Force contiguous GPU buffers for MPI |
| `DLAF_WITH_MKL` | auto | blaspp/lapackpp built with oneMKL |
| `DLAF_WITH_OPENMP` | ON (OFF for MKL) | Thread control for BLAS/LAPACK calls |
| `DLAF_BUILD_MINIAPPS` | ON | miniapp benchmark drivers |
| `DLAF_BUILD_TESTING` | ON | unit/src/header tests |
| `DLAF_BUILD_TESTING_HEADER` | OFF | header self-containment tests |
| `DLAF_BUILD_DOC` | OFF | Doxygen docs |
| `DLAF_ASSERT_ENABLE` | ON | cheap assertions |
| `DLAF_ASSERT_MODERATE_ENABLE` | Debug only | moderate assertions |
| `DLAF_ASSERT_HEAVY_ENABLE` | Debug only | heavy assertions |
| `DLAF_MPI_PRESET` | plain-mpi | `plain-mpi`, `slurm`, or `custom` test launcher preset |
| `DLAF_TEST_THREAD_BINDING_ENABLED` | ON | pika thread binding for tests |
| `DLAF_WITH_COVERAGE` | OFF | coverage (Debug only) |
| `DLAF_WITH_HDF5` | OFF | HDF5 matrix I/O (miniapp input/output) |
| `DLAF_INSTALL_TESTS` | OFF | install test binaries |
| `DLAF_PIKATEST_EXTRA_ARGS` | - | extra pika args for tests |

## Consuming DLAF from another project

```cmake
find_package(DLAF)
target_link_libraries(<target> PRIVATE DLAF::DLAF)
```

```bash
cmake -DCMAKE_PREFIX_PATH=${DLAF_INSTALL_PREFIX} ..    # or
cmake -DDLAF_DIR="${DLAF_INSTALL_PREFIX}/lib/cmake" ..
export DLAF_INSTALL_PREFIX=$(spack location -i dla-future)
```

ScaLAPACK-like C API symbols are exported from the same library when built with
`+scalapack`; headers are under `include/dlaf_c/`.

## Running the tests

```bash
cmake --build build
ctest --test-dir build --output-on-failure          # everything
ctest --test-dir build -R eigensolver --output-on-failure   # subset by name
ctest --test-dir build -L GPU --output-on-failure   # by label (GPU, MC, ...)
```

- Tests run under mpirun via the `DLAF_MPI_PRESET` machinery (`plain-mpi` for laptops and
  login nodes, `slurm` when `srun` is required). `DLAF_TEST_RUNALL_WITH_MPIEXEC=ON` runs
  even non-MPI tests under the MPI launcher.
- Distributed tests use several ranks; oversubscription is normal on a laptop, and
  `DLAF_TEST_THREAD_BINDING_ENABLED=OFF` can speed up oversubscribed runs (pika pinning
  disabled).
- Miniapps double as tests when `DLAF_BUILD_MINIAPPS=ON` (they appear in ctest too).
- A typical fast sanity loop after a change: build, then
  `ctest --test-dir build -R 'cholesky|eigensolver' --output-on-failure`.

## Debugging a failing build or test

- Build one target to shorten the loop: `cmake --build build --target dlaf_test_eigensolver` 
  (or the specific test/miniapp target).
- Assertion failures print the file/line plus the values passed to the assert - read them
  first.
- For MPI test hangs: check the MPI preset (a `slurm` preset outside Slurm hangs), rank x
  thread oversubscription, and thread binding. Run a single test manually with the same
  mpirun line ctest prints (`ctest -V` shows it).
- For GPU runs: confirm the binary was built with the right `cuda_arch`/`amdgpu_target`,
  that `DLAF_WITH_GPU` is defined (miniapps error out on `--backend=gpu` otherwise), and
  that the MPI implementation is GPU-aware if GPU pointers are communicated.
- Runtime debugging aids: `--dlaf:print-config` (prints configuration and tune parameters),
  and the `DLAF_DEBUG_DUMP_*_DATA` environment variables (dump algorithm input/output to
  HDF5 in the working directory; see `include/dlaf/tune.h` for the exact variable names).
