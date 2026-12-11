# Performance portability

Table of contents:
1. [Choosing a programming model](#choosing-a-programming-model)
2. [Design rules](#design-rules)
3. [Measuring portability](#measuring-portability)
4. [Testing across backends](#testing-across-backends)
5. [Portability pitfalls](#portability-pitfalls)

Performance portability means one source that runs *well*, not just
correctly, on CPUs and on GPUs from more than one vendor.

## Choosing a programming model

Keep the model the project already uses. For new code or a major port,
choose by constraint:

| Situation | Default | Notes |
|---|---|---|
| C++, must run well on CPUs and NVIDIA/AMD (and Intel) GPUs | Kokkos | mature; CUDA, HIP, SYCL and OpenMP backends; Views abstract data layout |
| GPU only, NVIDIA and AMD, kernel-level control needed | HIP | one CUDA-like source builds for both vendors |
| Fortran | OpenMP offload | compiler support varies - test each target compiler |
| Incremental offload of a large C/C++ code | OpenMP offload | directives on existing loops, one source |
| Intel GPUs in scope | SYCL (oneAPI DPC++, AdaptiveCpp) or Kokkos | SYCL implementations also target NVIDIA and AMD |
| Simple data-parallel loops, standard C++ only | C++17 parallel algorithms | `nvc++ -stdpar=gpu` on NVIDIA; `--hipstdpar` with ROCm Clang on AMD |

Other options: RAJA and alpaka (C++ abstraction layers); OpenACC (strong on
NVIDIA through NVHPC - check AMD compiler support before choosing it);
Fortran `do concurrent` offloaded by `nvfortran -stdpar=gpu` on NVIDIA.

## Design rules

- Separate *what* is computed per element (kernel bodies as functors or
  lambdas) from *where and how* it runs (a thin launch/backend layer).
- Let the layer own data layout (Kokkos Views, `std::mdspan` layouts in
  C++23) instead of baking index arithmetic into kernels; the best layout
  differs between CPUs and GPUs.
- No hardcoded hardware constants: warp/wavefront width, block size, cache
  sizes, device count. Query them or make them per-backend tunables.
- Keep a CPU backend (serial or OpenMP) building and tested: it is the
  debugging and correctness reference.
- Expose backend and target architecture as build options (CMake options,
  Spack variants), never as source edits.
- Tune launch parameters per architecture; one setting rarely suits both
  vendors. Allow per-backend overrides.
- Isolate vendor-specific features (intrinsics, inline assembly, vendor
  libraries) behind the backend layer, with a portable fallback.

## Measuring portability

- Measure on every target platform; "it compiles there" is not "it
  performs there".
- Per-platform efficiency = achieved performance / best known performance
  on that platform (a vendor-native implementation, or the roofline bound).
- The performance-portability metric of Pennycook et al. is the harmonic
  mean of those efficiencies across platforms; it is zero if any platform
  is unsupported. Report the per-platform values alongside it.
- Compare like for like: same input, same precision, same algorithm, each
  version equally tuned.

## Testing across backends

- CI matrix over backends and compilers: build all; run tests on CPU
  backends everywhere, and on GPUs where runners exist. State explicitly
  which backends were not tested.
- Same tests and tolerances on every backend; reduction order differs
  between backends, so compare to a tolerance, never bitwise.

## Portability pitfalls

| Symptom | Cause | Action |
|---|---|---|
| OpenMP offload code runs at CPU speed | silent fallback to the host | `OMP_TARGET_OFFLOAD=MANDATORY` during development |
| Transfers around every offloaded loop | implicit `map` per `target` region | `target data` / `target enter data` keeps arrays resident |
| Kokkos code slow on GPU | `deep_copy` every step, layout not matched to the backend | keep Views on device; use the default layout of the execution space |
| Abstraction slower than native code | missed inlining, launch parameters, layout | profile each backend; compare kernel-level metrics with the native version |
| Builds on one vendor only | vendor intrinsics or headers in shared code | move them behind the backend layer |
