# Profiling and debugging

Table of contents:
1. [Profiling workflow](#profiling-workflow)
2. [Bottleneck classes](#bottleneck-classes)
3. [CPU tools](#cpu-tools)
4. [GPU tools](#gpu-tools)
5. [MPI and multi-node](#mpi-and-multi-node)
6. [Python](#python)
7. [Debugging](#debugging)
8. [Correctness tools](#correctness-tools)

## Profiling workflow

Work top-down; go deeper only on what dominates:

1. **Phase timers** or the application's timing report: which phase
   dominates.
2. **Whole-run profile or timeline** (`perf`, VTune; `nsys`, `rocprofv3`):
   hotspots, idle gaps, transfers, synchronization.
3. **Hardware counters on the top kernels or loops only** (`ncu`,
   `rocprof-compute`, `perf stat`, LIKWID): why they are slow.
4. **Compare with the hardware bound** (roofline): how far from attainable.

Profile a representative input for a few iterations: profilers add
overhead, and kernel replay (`ncu`) is very slow, so filter to the kernels of
interest. Mark phases with NVTX or roctx ranges so timelines map to code.
Build optimized with `-g` (`-lineinfo` for CUDA).

## Bottleneck classes

| Class | Signature | Typical fixes |
|---|---|---|
| Compute-bound | high FLOP rate or pipe utilization | better algorithm, vendor library, vectorization, matrix units |
| Memory-bandwidth | high DRAM/HBM throughput, low arithmetic intensity | fuse loops, reuse via cache/scratchpad, smaller types, better layout |
| Latency-bound | low utilization of both compute and bandwidth | more parallelism in flight, occupancy, prefetching |
| Launch/host overhead | gaps between GPU kernels, many tiny kernels | fusion, graphs, fewer host syncs |
| Communication | MPI/NCCL time grows with ranks | overlap, aggregation, better decomposition |
| Load imbalance | max rank time >> mean; ranks waiting in collectives | rebalance decomposition, dynamic scheduling |
| I/O | slow first or checkpoint steps | parallel I/O, fewer and larger writes, fast scratch |

## CPU tools

- `perf stat -d ./app` for counters; `perf record -g ./app` then
  `perf report` for hotspots with call graphs.
- Intel VTune (full hardware analysis on Intel CPUs); AMD uProf on AMD CPUs.
- LIKWID: `likwid-perfctr` reads counter groups (FLOPS, memory bandwidth)
  on x86 and ARM; `likwid-pin` pins threads.
- Compiler optimization reports explain missed vectorization
  (`-fopt-info-vec-missed`, `-Rpass-missed=loop-vectorize`).

## GPU tools

NVIDIA:
- `nsys profile -t cuda,nvtx,mpi,osrt -o report ./app`, then
  `nsys stats report.nsys-rep`: timeline, API and kernel summaries.
- `ncu --set full -k regex:<kernel> -c 1 -o kernel ./app`: one kernel in
  depth (throughput, occupancy, stall reasons, roofline).

AMD:
- `rocprofv3 --kernel-trace --stats -- ./app` (add `--hip-trace` for API
  calls; `--output-format pftrace` for a Perfetto timeline).
- `rocprof-compute profile -n <name> -- ./app`, then `rocprof-compute
  analyze` on the workload directory: roofline, memory chart, per-kernel
  counters.
- `rocprof-sys` for whole-application tracing including CPU and MPI.

Profile the same input and kernels on both vendors so numbers compare.

## MPI and multi-node

- One output per rank, e.g.
  `srun nsys profile -o report.%q{SLURM_PROCID} ./app`; profile a subset of
  ranks if output grows too large.
- Score-P instrumentation with Scalasca (wait-state analysis) or Vampir
  (timelines); HPCToolkit; Linaro MAP. Look for late senders, ranks waiting
  in collectives, and max-vs-mean rank time.
- Time inside MPI includes waiting: high MPI time usually means load
  imbalance, not a slow network.

## Python

- `py-spy record -o profile.svg -- python app.py` (sampling; `--native`
  includes C/C++ frames); `cProfile` for function-level counts;
  `line_profiler` for one hot function.
- GPU Python code is profiled with the vendor tools above, wrapping the
  Python process.

## Debugging

- Reproduce at the smallest failing scale: fewest ranks, smallest input,
  one GPU.
- GPU: `cuda-gdb`, `rocgdb`. Localize asynchronous errors by serializing
  launches (`CUDA_LAUNCH_BLOCKING=1`, `AMD_SERIALIZE_KERNEL=3`);
  `AMD_LOG_LEVEL=4` prints HIP runtime logs.
- MPI: per-rank output (`srun --output=out.%t`); for a hang, collect stack
  traces of every rank (`gdb -p <pid> -batch -ex "thread apply all bt"` on
  each node) and find the rank that is not where the others are; Linaro DDT
  for interactive parallel debugging.
- First NaN: trap floating-point exceptions (`-ffpe-trap=invalid,zero,overflow`
  in gfortran; `feenableexcept()` in C/C++ with glibc).
- Regressions: `git bisect run` with a scripted test.

## Correctness tools

- ASan/UBSan (`-fsanitize=address,undefined`) on host code; with MPI set
  `ASAN_OPTIONS=log_path=asan` to get one log per process.
- TSan (`-fsanitize=thread`) for data races; it cannot be combined with
  ASan, and OpenMP code needs LLVM's Archer to avoid false positives.
- `compute-sanitizer --tool memcheck` (also `racecheck`, `initcheck`,
  `synccheck`) for CUDA kernels.
- ROCm supports AddressSanitizer for HIP device code on XNACK-enabled GPUs;
  see the ROCm documentation for the required flags.
- Fortran: `-fcheck=all` (gfortran) for bounds and argument checks.
- Valgrind memcheck for host code only; it is slow, and GPU runtimes add
  noise.
