# Benchmarking

Table of contents:
1. [What to benchmark](#what-to-benchmark)
2. [Protocol](#protocol)
3. [Microbenchmarks](#microbenchmarks)
4. [GPU timing](#gpu-timing)
5. [Hardware bounds and roofline](#hardware-bounds-and-roofline)
6. [Scaling](#scaling)
7. [Regression tracking](#regression-tracking)
8. [Reporting](#reporting)

## What to benchmark

- Three levels: microbenchmark (one kernel or function), mini-app or proxy,
  full application on a representative input. Micro results do not predict
  application results; confirm every win at application level.
- Fix the metric before running (time-to-solution, throughput,
  per-iteration time, energy, node-hours) and keep it for the whole study.
- Representative inputs exercise the production algorithms at sizes where
  the steady-state loop dominates; add one small case for quick checks.
  Prefer the project's bundled benchmark inputs: documented and comparable.

## Protocol

- Dedicated hardware: exclusively allocated compute nodes, never login or
  shared front-end nodes.
- Warm up (JIT, caches, lazy initialization, clock ramp-up), then at least
  3 repetitions (5 preferred). Report the median or the best - state which,
  never mix them - plus the spread. A coefficient of variation (CV) above 5%
  means interference: investigate before quoting.
- Change one variable at a time; interleave configurations (A,B,A,B)
  rather than running blocks, to decorrelate drift.
- Validate every run: results agree with the reference within tolerance, or
  the number is void.
- Record context: hardware and node type, compilers and flags, library and
  driver versions, relevant environment variables, rank/thread/GPU layout,
  input provenance, clock and power state, commit hash.
- Re-run a baseline in every session; if it moved, the system changed.

## Microbenchmarks

- C++: Google Benchmark. Prevent dead-code elimination
  (`benchmark::DoNotOptimize`, `benchmark::ClobberMemory`) and, for tiny
  kernels, inspect the assembly to confirm the work is still there.
- Python: `timeit` or pytest-benchmark; time the vectorized call, not
  interpreter overhead, unless that is the question.
- Warm-cache and cold-cache results answer different questions; state
  which one was measured.
- Pin the process (`taskset`, `numactl`) and fix the CPU frequency where
  permitted; otherwise record it.

## GPU timing

- Time with events on the same stream as the work, or with host timers
  around a device synchronize; never around an asynchronous launch alone.
- Discard the first launch (JIT, module load, page faults).
- Average short kernels over many launches; launch overhead is several
  microseconds.
- Profiler kernel durations exclude launch overhead, and `ncu` flushes
  caches between replays by default: they differ from in-application
  timings.
- Check clocks and throttling (`nvidia-smi -q -d PERFORMANCE`, `rocm-smi`)
  and record the power cap.

## Hardware bounds and roofline

- Measure attainable peaks on the actual node: STREAM (CPU memory
  bandwidth), BabelStream (memory bandwidth on CPUs and GPUs across
  programming models), a vendor BLAS GEMM (FLOP rate). Published peaks are
  often for other SKUs or clocks.
- Roofline: arithmetic intensity (FLOPs per byte moved from DRAM/HBM)
  against measured peak bandwidth and FLOP rate shows whether a kernel is
  memory- or compute-bound and how far it is from its bound. `ncu` and
  `rocprof-compute` plot rooflines.
- Report the percentage of attainable performance, not only the speedup
  over the previous version.

## Scaling

- Strong scaling: fixed total problem; speedup S(n) = T(1)/T(n),
  efficiency E(n) = S(n)/n. A plateau shows the serial or communication
  fraction (Amdahl).
- Weak scaling: fixed work per rank; efficiency T(1)/T(n). Loss shows
  communication or bandwidth demand growing with system size.
- For multi-node studies use one full node as the base, and re-tune the
  rank/thread layout at each node count.
- Report cost: node-hours = nodes x time. Slightly longer runs on far
  fewer node-hours are often the right answer.
- If 2 nodes are barely faster than 1, the problem is too small for the
  machine: run independent instances side by side instead.
- On clusters, verify rank, thread and GPU binding (affinity printouts)
  before timing anything.

## Regression tracking

- Run a small benchmark set nightly or in CI on fixed hardware; store
  results with the commit hash; flag changes larger than the measured noise
  (e.g. more than 2-3 times the CV).
- Shared CI runners are noisy: use them to catch gross regressions only.

## Reporting

- One claim per number: what was timed, which statistic, how many
  repetitions.
- A context block with every table, and the validation status of each row.
- Speedups only against a stated baseline that was tuned with equal care.
- Keep raw logs; they are the evidence.
