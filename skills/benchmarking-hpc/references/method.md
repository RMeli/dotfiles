# Method: workloads, control, repetition, validation

Table of contents:
1. [Choosing workloads](#choosing-workloads)
2. [Controlling the environment](#controlling-the-environment)
3. [Repetitions and statistics](#repetitions-and-statistics)
4. [Validation](#validation)
5. [Common pitfalls](#common-pitfalls)

## Choosing workloads

- **Method class first.** A ground-state benchmark says nothing about a
  post-processing or ML workload; a single-GPU case says nothing about
  multi-node communication. Pick inputs that exercise the same algorithms and
  the same communication patterns as production.
- **Size regimes.** Too small: setup, latency and the serial fraction dominate
  - misleading for capacity planning. Too large: I/O, memory pressure and
  queue time dominate. Choose sizes where the steady-state loop dominates,
  plus one small case as a fast sanity check.
- **Bundled suites.** Many codes ship benchmark inputs (a `benchmarks/`
  directory, a regression suite, or published benchmark sets). Prefer them:
  documented, portable, comparable with published results.
- **Provenance.** Record input source, generator parameters, and any edits
  (git commit or copy). Modified inputs break comparability with published
  numbers.
- **I/O policy.** Run from fast scratch; keep checkpoint/restart behavior
  identical across runs (usually: disable, or point at node-local scratch
  during benchmarking); write outputs to the same location every run.

## Controlling the environment

- Same partition, node type, and interconnect for all points of a study;
  debug partitions can have different node populations or settings - take
  final numbers where production will run.
- Pin the software stack: application version, MPI, BLAS/LAPACK, compilers
  and flags, container image or modules, GPU driver. Copy version banners
  from the output logs into the results.
- Fix boost/power state if the system exposes controls (scheduler features,
  clock/power limits where permitted); at minimum record it.
- Exclusive nodes (`--exclusive`) for timing runs; on node-sharing systems
  record co-tenancy - it is a confounder.
- Interleave sweep configurations (A,B,C,A,B,C) rather than blocks
  (A,A,A,B,B,B) to decorrelate drift: thermal, filesystem cache, co-tenants.
- Re-run the baseline alongside every new batch of runs; if the baseline
  moved, the system changed.

## Repetitions and statistics

- >= 3 repetitions per configuration, 5 preferred; discard the warm-up.
- Which statistic to report (best, median, mean) is problem-specific:
  "best" answers what the machine can do, "median" is the expected value.
  Pick one, state it, and never mix them within a comparison.
- Report the spread (stdev or CV) whatever the statistic. If CV > ~5%,
  investigate before quoting: co-tenancy, throttling, I/O contention, or a
  flaky node.
- For iterative or molecular-dynamics workloads, compare per-iteration or
  per-step time, not totals, when step counts differ between runs.
- Phase-level timing (which subroutine or loop dominates) is usually more
  actionable than the total; collect it if the code exposes it.

## Validation

- Correctness gate before performance: iteration counts, residuals, outputs,
  checksums must match across configurations of the same input, to a
  tolerance the problem allows. Bitwise identity is not required across
  layouts (thread counts and math libraries legitimately change rounding
  order), but a materially different answer means a broken setup.
- Binding is part of validation, not tuning: verify each rank's core mask and
  GPU index (`--cpu-bind=verbose`, printing `CUDA_VISIBLE_DEVICES` /
  `ROCR_VISIBLE_DEVICES`, or the `affinity` tool from
  https://github.com/bcumming/affinity).

## Common pitfalls

| Symptom | Cause | Action |
|---|---|---|
| First run much slower than the rest | JIT compilation (GPU kernels), cold page cache, lazy init | dedicated warm-up run; exclude from stats |
| Later runs in the same job faster | caches warmed | fixed protocol: same warm-up, interleaved reps |
| Numbers differ between partitions | different node populations/settings | final numbers on the production partition |
| All ranks on one GPU, others idle | device mapping unset (`CUDA_VISIBLE_DEVICES` empty) | map by local rank; verify per-rank device |
| Run-to-run CV > 5% | co-tenancy, thermal/boost drift, I/O contention | interleave, repeat, exclusive nodes |
| 2 nodes ~= 1 node | workload too small or serial fraction | bigger input, multi-instance, or profile the serial part |
| Day-to-day shift of the baseline | power/boost/driver state changed | re-run baseline with each batch |
| Job killed mid-run | too-short `--time` or requeue | generous walltime, disable requeue for timing runs |
| Times good on 1 node, poor on many | shared-filesystem I/O or communication | time I/O separately; check MPI profile |
