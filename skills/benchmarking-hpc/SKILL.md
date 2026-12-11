---
name: benchmarking-hpc
description: Benchmarks HPC application performance on Slurm clusters, including systems running HPE Cray-MPICH, for codes written in C, C++ or Fortran - designing representative workloads, writing topology-aware job scripts, sweeping MPI-rank and OpenMP-thread layouts, checking CPU and GPU affinity, running strong and weak scaling studies, interpreting timing reports by bottleneck class, and reporting reproducible results. Use when the user asks to benchmark, profile, tune, scale or compare the performance of an application on an HPC system, choose MPI ranks, OpenMP threads or GPU layouts, or investigate why scaling collapses.
---

# Benchmarking HPC Applications

Benchmark with workloads that represent the production use, on layouts that
respect the node topology, and report numbers that survive scrutiny.

What to measure and how to judge it is problem-specific; the principles in
this skill are not.

## Prerequisites

- Access to the target system and a Slurm account (project/bank for `sbatch`).
- A working application build or container, and benchmark inputs.
- Inputs staged on fast scratch (parallel file system or node-local/tmpfs) -
  never time I/O from a networked home directory.
- Large inputs or generators fetched on login/transfer nodes: compute nodes
  often have no direct internet access.
- The languages and math/communication libraries of the code - they decide
  which pitfalls apply (`references/languages.md`, `references/cray.md`).

## Golden rules

1. **Fix the metric first.** Time-to-solution, throughput, energy, cost per
   result - the right metric is problem-specific. Decide before running, keep
   it for the whole study, and report it the same way every time.
2. **Representative workloads.** Method class and problem size must match the
   production use; a small case validates the setup, a production case gives
   numbers (see `references/method.md`).
3. **Never benchmark on login or shared front-end nodes.** Use the scheduler
   with `--exclusive`; short debug-partition jobs are fine for setup checks.
4. **Warm up before timing.** First runs pay JIT compilation, cold caches,
   lazy library initialization, and frequency ramp-up. Run one warm-up, or
   repeat and report the later runs.
5. **Repeat and report spread.** At least 3 repetitions (5 preferred); report
   a central value plus the spread. Distrust anything with a run-to-run
   coefficient of variation (CV) above 5% - something is interfering.
6. **One variable at a time.** Freeze software stack, inputs, partition, and
   I/O location; change one knob per run.
7. **Validate every run.** Iteration counts, residuals, outputs, checksums
   must agree across configurations; if they differ, the comparison is void.
8. **Record the context.** System, partition, node type, scheduler layout,
   application/MPI/BLAS/compiler/driver versions, affinity settings, boost or
   power state. Without context a number is worthless.
9. **Read the topology before placing ranks.** `lscpu`, `numactl -H`,
   `lstopo`, `nvidia-smi topo -m` / `rocm-smi --showtopo`, run on a compute
   node, not the login node (see `references/slurm.md`).
10. **Node-hours are the cost.** Report them next to time-to-solution.

## Workflow checklist

```
Benchmark Progress:
- [ ] Metric and workload chosen for the problem (references/method.md)
- [ ] Inputs staged on fast scratch; software stack pinned and recorded
- [ ] Job script from references/slurm.md, changed only in marked places
- [ ] With Cray-MPICH: version check, --mpi plugin, GPU-aware and NIC settings (references/cray.md)
- [ ] Language pitfalls checked: flags, runtime, math libs (references/languages.md)
- [ ] Single-node validation run: correctness agrees, ranks bound to distinct
      cores and GPUs (verified, not assumed)
- [ ] Warm-up run discarded; >=3 repetitions per configuration
- [ ] Single-node sweep: MPI ranks x OpenMP threads (references/slurm.md)
- [ ] Node scaling 1 -> 2 -> 4 -> 8 nodes at the best layout
- [ ] Bottleneck class identified; next action decided (references/analysis.md)
- [ ] Results recorded with full context, at the precision the problem allows
      (references/analysis.md#reporting)
```

Work the list in order. After every job:

1. Extract the time and check correctness and binding
   (`references/method.md#validation`).
2. If either check fails, or the CV across repetitions exceeds 5%, find the
   first warning or error in the output, fix, and re-run the same
   configuration. Do not move on until it passes.
3. Record the result with its context, then change one variable.

## The sweep, in one view

| Stage | What varies | What stays fixed |
|---|---|---|
| Single-node layout | ranks/node x threads/rank (and ranks-per-GPU) | node count, input, stack |
| Node scaling | 1, 2, 4, 8 nodes | best layout, input (strong) |
| Weak scaling (optional) | nodes, with per-rank work constant | per-rank work |
| Sharing (fallback) | independent instances per GPU/NUMA module | everything else |

If 2 nodes is barely faster than 1, the workload is too small for the node or
the serial/communication fraction dominates: prefer the multi-instance pattern
(template D in `references/slurm.md`) over chasing scaling.

## Reference files

- `references/method.md` - workload choice, environment control, repetition
  and interleaving protocol, validation, common pitfalls.
- `references/slurm.md` - topology discovery, job script templates (CPU,
  rank-per-GPU, oversubscribed GPU, multi-instance), binding checks, sweep
  loops, scheduler pitfalls.
- `references/languages.md` - C/C++ and Fortran: compiler flags, stack and
  runtime pitfalls, OpenMP runtime differences, math-library effects.
- `references/cray.md` - Cray-MPICH: build and version checks, PMI plugin,
  GPU-aware MPI, NIC selection and rank placement, MPI-IO on Lustre.
- `references/analysis.md` - reading timing reports and profiles, bottleneck
  classes and fixes, scaling analysis, GPU/network health, reporting guidance.

Read only the file needed for the current step.
