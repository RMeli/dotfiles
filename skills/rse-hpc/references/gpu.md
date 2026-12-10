# GPU programming: NVIDIA and AMD

Table of contents:
1. [Hardware differences that matter](#hardware-differences-that-matter)
2. [Kernels and memory](#kernels-and-memory)
3. [Host-device data movement](#host-device-data-movement)
4. [Porting between CUDA and HIP](#porting-between-cuda-and-hip)
5. [Libraries](#libraries)
6. [Building](#building)
7. [Errors and synchronization](#errors-and-synchronization)
8. [GPU pitfalls](#gpu-pitfalls)

## Hardware differences that matter

| | NVIDIA (CUDA) | AMD Instinct (HIP) |
|---|---|---|
| SIMT width | warp = 32 threads | wavefront = 64 threads |
| Compute unit | SM | CU |
| On-chip scratchpad | shared memory | LDS |
| Matrix units | Tensor Cores | Matrix Cores |
| Architecture names | `sm_80` (A100), `sm_90` (H100, GH200) | `gfx90a` (MI250X), `gfx942` (MI300A/X) |
| Profilers | Nsight Systems, Nsight Compute | rocprofv3, rocprof-compute |

- Never hardcode a width of 32: use `warpSize` in device code and query
  device properties on the host. Block sizes that are multiples of 64 (256
  is a safe default) fit both vendors.
- An MI250X package appears as two GPUs (GCDs); give each rank one GCD.
- On APUs and coherent CPU-GPU systems (MI300A, GH200) the GPU can access
  host-allocated memory. That changes the cost of unified memory but does
  not make it free - measure. On AMD, page-fault-driven access to managed or
  host memory needs XNACK enabled (`HSA_XNACK=1`) on GPUs that support it.
- FP64 throughput and the precisions matrix units support differ widely
  between GPU models; check the target's numbers before assuming a
  double-precision code ports well.
- Wider wavefronts make branch divergence and partially filled wavefronts
  costlier on AMD.

## Kernels and memory

- **Coalescing.** Adjacent threads should access adjacent addresses; prefer
  structure-of-arrays over array-of-structures for per-element data.
- **Scratchpad reuse.** Tile through shared memory/LDS for data reused
  within a block; pad the inner dimension to avoid bank conflicts.
- **Resources and occupancy.** Registers per thread, scratchpad per block
  and block size limit resident warps. Check per-kernel resource usage at
  compile time (`nvcc -Xptxas -v`; Clang/HIP
  `-Rpass-analysis=kernel-resource-usage`): register spills to local or
  scratch memory are a common hidden slowdown. Steer allocation with
  `__launch_bounds__`.
- High occupancy is a means, not a goal: memory-bound kernels need enough
  bytes in flight; compute-bound kernels can run best at low occupancy with
  more registers per thread.
- **Grid-stride loops** decouple the launch configuration from the problem
  size and keep one kernel correct for any grid.
- **Divergence.** Branches that split a warp/wavefront execute both paths;
  restructure data or sort work so lanes take the same path.
- **Atomics.** Contention serializes: reduce within the block first, then
  one atomic per block. On MI200/MI300, floating-point `atomicAdd` can
  compile to a compare-and-swap loop unless built with `-munsafe-fp-atomics`
  (valid only for coarse-grained memory). Floating-point atomics also make
  sums order-dependent, so results vary between runs.
- **Launch overhead** (microseconds per launch) dominates many tiny kernels:
  fuse kernels, batch work, or capture the sequence in a CUDA/HIP graph.

## Host-device data movement

- Keep data resident on the device across time steps; every host round
  trip inside a time loop is suspect.
- Pinned host memory (`cudaMallocHost` / `hipHostMalloc`) is required for
  truly asynchronous copies; pin only buffers that are transferred.
- Overlap copies and compute with explicit non-default streams and async
  copies. CUDA's legacy default stream synchronizes with all other streams.
- Allocation is expensive: allocate once and reuse, or use stream-ordered
  pools (`cudaMallocAsync` / `hipMallocAsync`).
- Managed memory eases porting, but page migration can dominate: prefetch
  (`cudaMemPrefetchAsync` / `hipMemPrefetchAsync`) or use explicit device
  allocations on hot paths.

## Porting between CUDA and HIP

- HIP mirrors the CUDA runtime API (`cudaMalloc` -> `hipMalloc`) and kernel
  syntax, and HIP code also builds for NVIDIA GPUs, so one HIP source can
  serve both vendors.
- Translate with `hipify-perl` (text-based, quick) or `hipify-clang` (needs
  a CUDA installation, more robust), then review: launch configurations,
  warp-size assumptions and inline PTX do not translate.
- Warp-level intrinsics (shuffles, ballots, votes) use 32-bit lane masks on
  NVIDIA and 64-bit masks on 64-wide wavefronts; check every mask and every
  lane-index computation.
- For a CUDA-first code, a thin header mapping `gpu*` names to `cuda*` or
  `hip*` builds for AMD without a full port.

## Libraries

Prefer vendor libraries to hand-written kernels for standard operations:

| Operation | NVIDIA | AMD | Portable wrapper |
|---|---|---|---|
| Dense linear algebra | cuBLAS, cuSOLVER | rocBLAS, rocSOLVER | hipBLAS, hipSOLVER |
| Sparse linear algebra | cuSPARSE | rocSPARSE | hipSPARSE |
| FFT | cuFFT | rocFFT | hipFFT |
| Scan, sort, reduce | CUB, Thrust | rocPRIM, rocThrust | hipCUB |

Check library math modes: reduced-precision Tensor/Matrix Core paths (e.g.
TF32) can be enabled by library or framework settings and silently lower
precision.

## Building

- CMake: `enable_language(CUDA)` or `enable_language(HIP)` (CMake 3.21+);
  pass `CMAKE_CUDA_ARCHITECTURES` (e.g. `90`) or `CMAKE_HIP_ARCHITECTURES`
  (e.g. `gfx942`) at configure time, never hardcoded in `CMakeLists.txt`.
- Build for every architecture the binary must run on; a binary without
  code for the device fails at launch, or JIT-compiles embedded PTX at
  startup on NVIDIA.
- Never benchmark device-debug builds (`nvcc -G` disables device
  optimization); use `-lineinfo` (CUDA) or `-g` (HIP) for profiling.

## Errors and synchronization

- Wrap every runtime API call in a check macro that reports file, line and
  error string; after each launch check `cudaGetLastError()` /
  `hipGetLastError()`.
- Kernel errors surface at the next synchronizing call, often far from the
  cause. To localize, serialize launches with `CUDA_LAUNCH_BLOCKING=1` or
  `AMD_SERIALIZE_KERNEL=3`.
- Time kernels with events (`cudaEventRecord` / `hipEventRecord`) or after a
  device synchronize; host timers around an asynchronous launch measure only
  the launch.

## GPU pitfalls

| Symptom | Likely cause | Action |
|---|---|---|
| Correct on NVIDIA, wrong or slow on AMD | hardcoded warp size or 32-bit lane masks | `warpSize`, 64-bit-safe masks |
| Gaps between kernels in the timeline | launch overhead, host syncs, tiny kernels | fuse kernels, graphs, remove syncs |
| Kernel slower after an unrelated edit | register spills, lower occupancy | check the resource-usage report |
| Most time in memory copies | data not resident, pageable host memory | keep data on device; pin host buffers |
| Results differ run to run | floating-point atomics, data race | deterministic reduction; race checker |
| First iteration much slower | JIT, lazy initialization, page faults | warm up; prefetch |
| Error reported in an unrelated API call | asynchronous error reporting | serialize launches to localize |
