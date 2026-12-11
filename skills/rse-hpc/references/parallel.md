# Parallel programming: MPI, OpenMP, hybrid

Table of contents:
1. [MPI design](#mpi-design)
2. [MPI correctness](#mpi-correctness)
3. [GPU-aware MPI and NCCL/RCCL](#gpu-aware-mpi-and-ncclrccl)
4. [OpenMP on CPUs](#openmp-on-cpus)
5. [OpenMP offload](#openmp-offload)
6. [Hybrid layouts and launching](#hybrid-layouts-and-launching)
7. [Parallel pitfalls](#parallel-pitfalls)

## MPI design

- Decompose to minimize communication surface per unit of work. For
  regular grids use `MPI_Dims_create` and `MPI_Cart_create` so the library
  can place neighbors; neighborhood collectives fit halo patterns.
- Nonblocking point-to-point (`MPI_Isend`/`MPI_Irecv` + `MPI_Waitall`): post
  receives early, compute the interior while halos are in flight, then the
  boundary. Progress is not guaranteed between MPI calls: call `MPI_Test`
  periodically or enable the library's asynchronous progress.
- Use collectives rather than loops of point-to-point; nonblocking
  collectives (`MPI_Iallreduce`) can overlap with computation.
- `MPI_Barrier` is almost never needed for correctness; use it only to
  align timers.
- Send few large messages rather than many small ones (latency dominates
  small messages). Pack strided halos with derived datatypes or explicit
  packing; on GPUs a packing kernel is usually faster.
- `MPI_Comm_split_type(..., MPI_COMM_TYPE_SHARED, ...)` gives a node-local
  communicator: the local rank selects a GPU and enables shared-memory
  windows.
- Counts above 2^31-1 overflow `int`: use the MPI-4 large-count (`_c`)
  functions or derived datatypes.
- At scale, write with collective parallel I/O (MPI-IO, HDF5, ADIOS2)
  rather than one file per rank or gathering everything on rank 0.

## MPI correctness

- With threads, initialize with `MPI_Init_thread` and check `provided`:
  `MPI_THREAD_FUNNELED` when only the main thread calls MPI;
  `MPI_THREAD_MULTIPLE` only when required (it can be slower).
- Two ranks that both `MPI_Send` first work for small (eager) messages and
  deadlock for large ones. Use `MPI_Sendrecv` or nonblocking calls.
- Every rank must call the same collectives in the same order.
- Do not touch or free a buffer before its nonblocking operation completes.
- Test with 1, 2 and an odd, non-power-of-two rank count (e.g. 3), and with
  a decomposition that leaves some rank with little or no work.
- Results at different rank counts agree only to a tolerance: reduction
  order changes with the rank count.

## GPU-aware MPI and NCCL/RCCL

- GPU-aware MPI accepts device pointers. Check that the MPI build supports
  it and that it is enabled at run time (some libraries need an environment
  variable); otherwise calls fail or silently stage through host memory.
- MPI does not know about your streams: synchronize the stream that wrote a
  buffer before passing it to MPI.
- NCCL (NVIDIA) and RCCL (AMD, same API) run collectives on GPU streams and
  are usually fastest for large GPU-resident collectives. Bootstrap the
  communicator with MPI (broadcast the unique ID); synchronize before mixing
  NCCL and MPI operations on the same buffers.
- Default layout: one rank per GPU (or GCD). Select the device from the
  node-local rank (`cudaSetDevice(local_rank % num_devices)`) unless the
  scheduler already restricts visibility (e.g. Slurm `--gpus-per-task`).

## OpenMP on CPUs

- `#pragma omp parallel for` with `schedule(static)` for uniform work,
  `dynamic` or `guided` for irregular work; `collapse(n)` for short nested
  loops.
- `reduction(+:x)` rather than `atomic` or `critical` on a shared
  accumulator.
- False sharing: per-thread data on one cache line serializes writes; pad
  it or use thread-private copies.
- First touch places pages: initialize arrays in parallel with the same
  schedule as the compute loops, so memory lands on the right NUMA domain.
- Keep parallel regions outside inner loops; one region can hold several
  `for` constructs.
- `simd` / `parallel for simd` when the compiler cannot prove vectorization
  is safe; check vectorization reports (`-fopt-info-vec`,
  `-Rpass=loop-vectorize`).
- `task` and `taskloop` for irregular or recursive work.
- Libraries called inside parallel regions must be thread-safe; set a
  threaded BLAS to one thread there to avoid oversubscription.
- Always set `OMP_NUM_THREADS`, `OMP_PROC_BIND` and `OMP_PLACES` explicitly;
  defaults differ between runtimes.

## OpenMP offload

- `#pragma omp target teams distribute parallel for` (Fortran:
  `!$omp target teams distribute parallel do`) offloads a loop.
- Each `target` region maps its data by default: wrap time loops in
  `target data`, or use `target enter data` / `target exit data` to keep
  arrays resident, and `target update` for explicit transfers.
- Set `OMP_TARGET_OFFLOAD=MANDATORY` while developing; otherwise a missing
  device or an unsupported build silently runs on the host.
- Compiler support and performance vary (LLVM/Clang and AMD's ROCm
  compilers, NVHPC, GCC); confirm with the compiler's offload diagnostics
  and a GPU profiler that kernels actually run on the device.

## Hybrid layouts and launching

- Typical layout: one rank per NUMA domain or per GPU, OpenMP threads
  filling that domain's cores. Total threads per node must not exceed the
  physical cores.
- Bind ranks and threads, then verify: Slurm `--cpu-bind=verbose`, or print
  each thread's `sched_getaffinity` mask.
- With Slurm: `--ntasks-per-node`, `--cpus-per-task` (pass it to `srun`
  explicitly; some versions do not forward it), `--gpus-per-task`,
  `--hint=nomultithread`, and `OMP_NUM_THREADS=$SLURM_CPUS_PER_TASK`.
- The best rank x thread split is machine- and problem-specific: sweep it
  at constant core count on each new system.

## Parallel pitfalls

| Symptom | Likely cause | Action |
|---|---|---|
| Hangs at large message sizes or scale | send-send deadlock past the eager limit; mismatched collectives | `MPI_Sendrecv` or nonblocking; same collective order on all ranks |
| No overlap despite `Isend`/`Irecv` | no progress during compute | `MPI_Test` in the loop; async progress |
| Garbage received with GPU-aware MPI | stream not synchronized before the call | synchronize, then call MPI |
| All ranks on GPU 0 | device not selected per local rank | map local rank to device |
| Threads scale poorly | false sharing, serial first touch, oversubscription | pad, initialize in parallel, explicit thread counts |
| Offloaded code runs at CPU speed | silent host fallback | `OMP_TARGET_OFFLOAD=MANDATORY` |
| Wrong results at some rank counts only | decomposition edge case | test odd counts and nearly empty ranks |
