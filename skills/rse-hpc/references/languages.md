# Languages, builds and tests

Table of contents:
1. [Modern C++](#modern-c)
2. [Python](#python)
3. [Plain C](#plain-c)
4. [Fortran](#fortran)
5. [Rust](#rust)
6. [Mixed-language interfaces](#mixed-language-interfaces)
7. [CMake](#cmake)
8. [Spack](#spack)
9. [Testing](#testing)

## Modern C++

Modern C++ at the project's standard. Treat the
[C++ Core Guidelines](https://isocpp.github.io/CppCoreGuidelines/CppCoreGuidelines)
as authoritative: resource management (`R.1`), declarations and
initialization (`ES.20`-`ES.28`), arithmetic (`ES.100`-`ES.107`),
interfaces (`I.*`), concurrency (`CP.*`). Prefer `std::` containers and
algorithms, RAII, value semantics, `constexpr` where meaningful, and
constrained templates. Deviate only where a profiler justifies it, and say
so in a comment.

## Python

[PEP 8](https://peps.python.org/pep-0008/) style,
[PEP 257](https://peps.python.org/pep-0257/) docstrings, type hints
([PEP 484](https://peps.python.org/pep-0484/) and successors) on public
APIs, and `pyproject.toml` for build and project metadata (PEP 517, 518,
621). Vectorize with NumPy/SciPy rather than writing loops. For hot paths,
move to compiled code instead of optimizing pure Python, through the
binding layer the project already uses (pybind11, nanobind, Cython, cffi)
or GPU arrays (CuPy, PyTorch).

## Plain C

`restrict` where aliasing is excluded, fixed-width types from
`<stdint.h>`, explicit ownership. Use C for ABI-stable boundaries.

## Fortran

Modern Fortran (2008+), kinds from `iso_fortran_env`, explicit interfaces
via modules, `implicit none` everywhere. Use Fortran where its native
multidimensional arrays and the BLAS/LAPACK ecosystem fit, and where legacy
numerical kernels live.

## Rust

Idiomatic ownership; `unsafe` only at documented, minimal boundaries. Use
Rust where memory safety matters and the ecosystem supports the task.

## Mixed-language interfaces

- The C ABI is the common boundary: `extern "C"` in C++, `bind(c)` with
  `iso_c_binding` in Fortran, `#[no_mangle] extern "C"` in Rust.
- Fortran arrays are column-major and 1-based; C/C++ arrays are row-major
  and 0-based. Pass dimensions explicitly and document the layout at the
  boundary.
- Never let C++ exceptions or Rust panics cross a language boundary;
  convert them to error codes.
- Ownership of memory crossing the boundary must be explicit: whoever
  allocates frees.

## CMake

- Targets only: `target_link_libraries(app PRIVATE MPI::MPI_CXX
  OpenMP::OpenMP_CXX)` after `find_package(MPI REQUIRED)` and
  `find_package(OpenMP REQUIRED)`; no global `include_directories` or flag
  variables.
- GPU languages: `enable_language(CUDA)` / `enable_language(HIP)` (3.21+);
  set `CMAKE_CUDA_ARCHITECTURES` / `CMAKE_HIP_ARCHITECTURES` at configure
  time.
- Backends as options (`-DAPP_ENABLE_CUDA=ON`), never as source edits.
- Respect `CFLAGS`, `CXXFLAGS`, `FFLAGS`, `CUDAFLAGS` and `HIPFLAGS` from
  the environment. No hardcoded paths, no `-march=native` or GPU `-arch`
  defaults: login and compute nodes often differ.
- Enable warnings (`-Wall -Wextra`, and the Fortran equivalents); treat
  them as errors in CI, not in user builds.

## Spack

- Packages for GPU codes inherit `CudaPackage` and `ROCmPackage`, which
  provide the `+cuda cuda_arch=90` and `+rocm amdgpu_target=gfx942`
  variants; map them to the CMake architecture variables.
- Pin a software stack with a Spack environment (`spack.yaml`), and use the
  system's MPI and vendor libraries as externals rather than rebuilding
  them.

## Testing

- Frameworks: GoogleTest or Catch2 (C++), pytest (Python), pFUnit or
  test-drive (Fortran).
- Compare floating-point results with relative plus absolute tolerances
  (`numpy.testing.assert_allclose`, `pytest.approx`), chosen from the
  science, never `==`.
- Regression tests against stored reference outputs catch silent numerical
  drift; keep the references under version control with their provenance.
- MPI tests through CTest at several rank counts, e.g.
  `add_test(NAME halo_np3 COMMAND ${MPIEXEC_EXECUTABLE} ${MPIEXEC_NUMPROC_FLAG} 3 $<TARGET_FILE:halo_test>)`.
- Always run the CPU backend tests; run GPU tests where hardware exists,
  and say which backends went untested.
