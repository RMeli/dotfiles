# CP2K on HPC

Running CP2K efficiently on clusters: parallel layout, GPU offload, timing
analysis, memory, and I/O. Generic and site-agnostic; for scheduler job
templates, rank/thread sweeps, and bottleneck methodology apply the
`benchmarking-hpc` skill if available.

## Contents

- [Build variants and parallelization model](#build-variants-and-parallelization-model)
- [Choosing the MPI/OpenMP layout](#choosing-the-mpiopenmp-layout)
- [GPU offload](#gpu-offload)
- [Reading the output and timing report](#reading-the-output-and-timing-report)
- [Memory](#memory)
- [I/O and file systems](#io-and-file-systems)
- [Job script skeleton](#job-script-skeleton)
- [Scaling and performance troubleshooting](#scaling-and-performance-troubleshooting)

## Build variants and parallelization model

- `cp2k.psmp` - MPI + OpenMP, the production default on HPC.
- `cp2k.ssmp` - serial + OpenMP; single node, threads only.
- `pdbg`/`sdbg` - debug builds; older installs ship `popt`/`sopt` (MPI or
  serial, no OpenMP).
- Always check `cp2k.psmp -v`: version, revision, and `cp2kflags` decide
  which code paths exist (e.g. `omp`, `elpa`, `cosma`, `libint`, `libxc`,
  `tblite`, `libdftd4`).

CP2K parallelizes in layers: MPI across ranks, OpenMP within a rank, and
separate GPU backends (DBCSR/DBM, grid, FFT, LibXC device) offload kernels.
Most kernels are thread-parallel; some legacy paths are not - measure, do
not assume.

## Choosing the MPI/OpenMP layout

Worked example for one node, 128 cores, 4 GPUs, psmp build:

| Layout | `srun`/`mpirun` | `OMP_NUM_THREADS` | GPUs | When |
|---|---|---|---|---|
| Pure MPI | `-n 128` | 1 | - | CPU-only, small-medium cases |
| Hybrid | `-n 32` | 4 | 4 | GPU nodes; memory-hungry cases |
| Rank-per-GPU | `-n 4` | 32 | 4 | large systems, heavy FFT/HFX |

Rules of thumb:

- Every rank needs `OMP_NUM_THREADS` exported (scheduler `--cpus-per-task`
  or explicit `export`); set `OMP_PROC_BIND=close` and `OMP_PLACES=cores`.
- Total threads per node = `ranks x OMP_NUM_THREADS` <= physical cores;
  oversubscription silently destroys performance.
- More OpenMP threads per rank reduce memory duplication and improve
  scalability of the dense linear algebra (ScaLAPACK/ELPA/COSMA) but can
  expose serial bottlenecks; more MPI ranks stress communication.
- GPU runs want exactly one rank per GPU as the first thing to try
  (`CUDA_VISIBLE_DEVICES` or the site's binding), with enough threads per
  rank to fill the node's CPU cores.
- Verify what actually ran from the output banner (`DBCSR|` lines: MPI
  processes, OMP threads), not from the job script.
- Sweep layouts on a representative pilot input; a layout good for a small
  molecule can be wrong for a 1000-atom cell. One variable per run.

## GPU offload

Build with `-DCP2K_USE_ACCEL=CUDA` (NVIDIA; set
`-DCMAKE_CUDA_ARCHITECTURES`) or `HIP` (AMD; set `-DCMAKE_HIP_ARCHITECTURES`
or the legacy `-DCP2K_WITH_GPU=Mi250` etc.). Individual backends (grid, DBM,
FFT, LibXC-device, NNP) can be disabled at build time; `cp2kflags` shows
what is compiled in.

At runtime:

- Confirm offload from the output: the DBCSR banner and setup lines list the
  accelerator, device count, and memory; grep the output for `ACC`/`DBCSR`
  lines. Missing GPUs usually mean a broken binding, not a bad build.
- One rank per GPU is the default efficient pattern; each rank offloads to
  its device. The GPU work concentrates in DBCSR multiplications, grid
  collocation/integration, and FFTs.
- Keep the CPU busy too: too few ranks/threads leaves the CPU idle while
  GPUs wait; the timing report will show it (small self-times, long total
  times, gaps between kernels).
- A GPU-resident run shifts work off the CPU; watch that the CPU side
  (integration, MPI) still has enough threads - the timing report will show
  it (small self-times, long total times, gaps between kernels).
- Hybrid functionals (HFX) and periodic FFT-heavy workloads see the largest
  offload gains; tiny systems may run faster CPU-only - benchmark.
- Offload errors after an MPI-side crash: reset the devices (or the job) -
  stale contexts are common after failures; report reproducible cases
  upstream.
- Profiling with NVTX/ROCTX ranges needs `-DCP2K_WITH_GPU_PROFILING=ON` at
  build time; then use `nsys profile --trace=cuda,nvtx` (or `rocprof`) and
  read kernel occupancy and memory transfers per SCF step.

## Reading the output and timing report

First check: banner/echo section (version, flags, parsed input), then the
`DBCSR|` lines (ranks, threads, accelerator), then SCF loop, then timing.

Steady state rule: discard cycle 1 (grid init, ERI tables for hybrids,
first-touch memory); compare cycles >= 2 or MD steps >= 2. For OPT/MD, the
per-step time after the first force evaluation is representative.

The `T I M I N G` report at the end of the output lists, per routine: calls,
average stack depth, self time (avg/max over ranks), total time (avg/max).
Only routines contributing >= 2% appear; lower the threshold with
`&GLOBAL/TIMINGS` `THRESHOLD`.

How to read it:

- `SELF TIME` average vs maximum across ranks: a large gap is load imbalance
  or rank-0-only work.
- `TOTAL TIME` minus sum of children: time in uninstrumented/external code
  (libraries, communication).
- Common hot spots by workload:
  - GPW SCF: `sum_up_and_integrate`, grid collocation/integration, `fft3d`
    wrappers (`fft_wrap_pw1pw2`), `qs_ks_build_kohn_sham_matrix`.
  - HFX: `integrate_four_center` / pair-list routines; large max-memory
    sensitivity.
  - DBCSR-dominated: matrix multiplications (`dbcsr_mm`); tune with
    `&GLOBAL/DBCSR` (`MM_DRIVER`: BLAS/SMM/XSMM); COSMA, MKL, and libsci
    matter for the dense linear algebra and BLAS backend.
- `CALLGRAPH` (kcachegrind) and `TRACE`/`TRACE_MAX`/`TRACE_ROUTINES` give
  call-tree and per-call traces (see the profiling notes in the skill's
  development reference).

The number that matters is time-to-solution at the required accuracy, not
the SCF iteration count alone: a slower-but-better-preconditioned run that
halves iterations wins.

## Memory

- DBCSR manages its own memory; its runtime behaviour is tuned via
  `&GLOBAL/DBCSR` (`MM_STACK_SIZE`, `USE_MEMPOOLS_CPU`, `MM_DRIVER`, ...),
  and every DBCSR parameter can also be set through a `DBCSR_<NAME>`
  environment variable (e.g. `DBCSR_MM_STACK_SIZE`) without touching the
  input. Only HFX exposes an explicit memory cap:
  `&DFT/XC/HF/MEMORY MAX_MEMORY` (MiB per rank). The first SCF cycle builds
  ERI tables; memory errors usually surface there. If OOM: reduce
  `MAX_MEMORY`, use fewer ranks per node (more threads), or switch the
  `&HF` block to out-of-core/screening-heavy settings.
- Rule: `-n` such that `ranks x threads` fills the node; more ranks = more
  duplicated workspace = more aggregate memory.
- Watch for OOM kills (no error message, job dies): check scheduler logs and
  `free`/`ps` in a rerun. Reduce ranks or threads, or shrink the case.

## I/O and file systems

- Run on the scratch/parallel file system; never write restarts, wfn files,
  or cube files to a networked home directory.
- Restart cadence: `&MOTION/PRINT/RESTART` `&EACH MD 100` (or GEO_OPT
  equivalent) and keep `BACKUP_COPIES 1-2`; the cost is small versus losing
  a multi-day job. `RESTART_HISTORY` for long MD. Set `&GLOBAL/WALLTIME`
  below the scheduler limit so CP2K stops gracefully and writes final
  restarts instead of dying mid-write when the scheduler kills the job.
- Large outputs: PRINT_LEVEL LOW for production; cube/print requests only
  when needed; each print key with a large `EACH` frequency multiplies I/O.
- Band, farming, and swarm tasks write per-replica logs next to the main
  output - check those for warnings.

## Job script skeleton

Adapt to the site scheduler; the principle (not the exact flags) is: pin
threads, bind ranks, run on scratch, and log the context.

```bash
#!/bin/bash -l
#SBATCH --time=01:00:00
#SBATCH --nodes=2
#SBATCH --ntasks-per-node=32        # ranks per node (4 GPUs => 4 for rank-per-GPU)
#SBATCH --cpus-per-task=4           # = OMP_NUM_THREADS
#SBATCH --gpus-per-node=4          # site-dependent spelling; omit if CPU-only

set -o errexit
set -o nounset
set -o pipefail

export OMP_NUM_THREADS=${SLURM_CPUS_PER_TASK}
export OMP_PROC_BIND=close
export OMP_PLACES=cores

# load the module / uenv / spack env matching the binary
# module load cp2k/2026.2  (or: source .../cp2k_env)

cd "$SCRATCH/cp2k/$SLURM_JOB_ID"    # scratch, not home
cp -r "$HOME/cp2k/run/" .

srun --cpu-bind=cores cp2k.psmp -i water.inp -o water.out
# record context: version, cp2kflags, layout, hardware
cp2k.psmp -v > version.log 2>&1 || true
```

Keep one variable changed per submission when tuning; record the layout with
each result.

## Scaling and performance troubleshooting

Strong scaling fails fast? Check in order:

1. Serial/communication fraction: look for `TOTAL TIME` routines with flat
   self-times across layouts (synchronization points, I/O, restart writes).
2. Load imbalance: large `MAXIMUM` vs `AVERAGE` self-times on the same
   routine.
3. Thread scaling collapse: oversubscription (`ranks x threads` > cores),
   wrong binding (`OMP_PROC_BIND` unset), or a non-threaded code path.
4. GPU under-utilization: kernel durations vs CPU gaps in nsys; often
   too-few-threads or an accidentally disabled backend.
5. Small systems: communication/setup dominates; run several inputs in one
   allocation (farming) rather than scaling one small case across nodes.

Before blaming scaling, verify the physics is identical between the
compared runs (same SCF path, same iterations) - the benchmarking-hpc skill
covers the general protocol.
