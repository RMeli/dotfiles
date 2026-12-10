# Analysis: reading outputs, bottleneck classes, scaling, reporting

Table of contents:
1. [Where the time is](#where-the-time-is)
2. [Bottleneck classes](#bottleneck-classes)
3. [Scaling analysis](#scaling-analysis)
4. [Accelerator and network health](#accelerator-and-network-health)
5. [Reporting](#reporting)

## Where the time is

Most applications print a phase or subroutine timing summary (many HPC codes
report a ranked table of the most expensive functions at the end of the
output). Read it before quoting any number:

- Separate **setup** (first iteration: initialization, JIT, I/O) from
  **steady state** (the loop that repeats). Benchmark steady state; quote
  per-iteration time for iterative and MD workloads.
- Identify the top 3-5 entries and which logical phase they belong to:
  sparse or dense linear algebra, grid/particle work, communication, I/O.
- Compare phase shares across configurations, not just totals: a total
  improvement often hides one phase getting worse.
- When the summary is too coarse, use a profiler (Nsight Systems/Compute,
  the ROCm profilers, `perf`) on a build with `-g` for line-level attribution.

## Bottleneck classes

| Class | Signature in logs/monitoring | Typical fixes to try |
|---|---|---|
| Compute-bound | sustained device/CPU utilization, FLOPs near peak | better kernels/libraries, adjust rank/thread balance, newer stack |
| Memory-bandwidth | low utilization, high bandwidth, low arithmetic intensity | shrink working set, more threads per rank for locality, data layout |
| Communication | MPI/communication entries dominate, many small messages | fewer ranks more threads, message aggregation, rank mapping |
| Latency/synchronization | many small transfers, barriers, poor overlap | overlap compute and communication, batching, affinity fixes |
| I/O | read/checkpoint time visible, slow first iteration | fast scratch/tmpfs, staging, fewer-larger writes |

Roofline framing for the dense/sparse linear-algebra parts: arithmetic
intensity (FLOPs per byte moved) against the node's measured peak FLOPs and
bandwidth decides compute- vs bandwidth-bound. Compare with the peak of the
exact node type in use - published peaks are often for different silicon.

## Scaling analysis

- Strong scaling: S(n) = T(1)/T(n), parallel efficiency E(n) = S(n)/n.
  A plateau marks the serial/communication fraction (Amdahl). Choose the
  node count where E is still acceptable for the problem, not the last node
  count that runs.
- Weak scaling: per-rank work constant; efficiency loss indicates bandwidth
  or communication growing with system size (Gustafson framing).
- Re-pick the best layout per node count - the single-node optimum is often
  not the many-node optimum (the thread/rank balance shifts as
  communication grows).
- Report the cost curve too: node-hours = nodes x time. A configuration
  with 10% more time but 40% fewer node-hours can be the right answer.

## Accelerator and network health

- Throttling: `nvidia-smi -q -d PERFORMANCE` (throttle reasons: SW Power
  Cap, HW Slowdown, thermal); `rocm-smi --showperflevel` on AMD. A run that
  throttles while its neighbors run cool is not comparable.
- ECC errors and clocks: check before trusting a slow outlier; re-test on a
  different node.
- MPI statistics in the output (bytes sent, imbalance, max-min rank time
  spread): a large spread means load imbalance or a binding fault, not a
  slow network.
- The fraction of work that actually ran on the accelerator: many libraries
  report it (e.g. DBCSR's `ACC` statistics). Near zero on a GPU build means
  the GPU path is inactive for this input - the comparison is CPU vs CPU.

## Reporting

The metric, the statistic, and the presentation are problem-specific; these
rules are not:

- **One claim per number.** State what was measured (which phase, which
  timer, which repetition count), not just a duration.
- **Context block with every table**: system, partition, node type, ranks x
  threads, GPU layout, software stack versions (application, MPI, BLAS,
  compiler, driver), input with provenance, boost/power state, repetitions.
- **Central value plus spread**, and which statistic is quoted (best,
  median, or mean - never mixed within one comparison).
- **Validation column**: how correctness was confirmed for each row.
- **Cost next to time**: node-hours (and energy, if measured) alongside
  time-to-solution.
- Keep raw logs until the study is published; they are the evidence.
- Comparisons are only valid across identical inputs, stacks, and measurement
  protocols - any difference goes in the notes column.

If results will be published externally, many codes accept contributed
benchmark results to their performance pages - check the project's
contribution process.
