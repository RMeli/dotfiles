# Cray-MPICH

Table of contents:
1. [Build and version checks](#build-and-version-checks)
2. [PMI plugin](#pmi-plugin)
3. [GPU-aware MPI](#gpu-aware-mpi)
4. [Fabric and rank placement](#fabric-and-rank-placement)
5. [MPI-IO on Lustre](#mpi-io-on-lustre)
6. [Cray-MPICH pitfalls](#cray-mpich-pitfalls)

Applies to applications using HPE Cray-MPICH under Slurm (typically HPE Cray
EX systems with Slingshot). Cray-MPICH may come from a container, a software
environment image, or a module; the settings below are runtime settings and
apply however it is delivered. Site configuration varies - the system's own
documentation takes precedence.

## Build and version checks

- Build with the MPI compiler wrappers (`mpicc`, `mpicxx`, `mpif90`) of the
  environment that provides Cray-MPICH, so the application links the same
  library it runs with.
- Confirm the library actually loaded at run time: `ldd ./app | grep -i mpi`,
  and `export MPICH_VERSION_DISPLAY=1` to print the Cray-MPICH version at
  startup. A different MPI picked up from the environment is a classic silent
  performance loss.
- `export MPICH_ENV_DISPLAY=1` prints every MPICH setting at startup; keep
  that output with the results.

## PMI plugin

- Select the PMI plugin to match the MPI library: Cray-MPICH wants
  `srun --mpi=cray_shasta` (or the site default). The wrong plugin yields
  every rank reporting rank 0 - a single-rank job doing all the work alone,
  without an error. Check the default with
  `scontrol show config | grep MpiDefault` and list options with
  `srun --mpi=list`.
- `--mpi` is an `srun` flag only; in batch scripts set it on each `srun` or
  `export SLURM_MPI_TYPE=cray_shasta`.

## GPU-aware MPI

- GPU-aware transport is **off by default**: enable with
  `export MPICH_GPU_SUPPORT_ENABLED=1`. Without it, device memory staging
  happens silently through host buffers - correctness is fine, but
  performance is a different (usually worse) number. Benchmark both when
  the code mixes host and device communication.
- Add `export MPICH_MALLOC_FALLBACK=1` so large pinned-buffer allocations
  can fall back gracefully on memory-constrained nodes.
- Libraries built for GPU-aware transport (communication libraries,
  distributed dense linear algebra) typically require the variable at run
  time; the application can fail or silently underperform without it.

## Fabric and rank placement

- Cray-MPICH uses Slingshot via the OFI/CXI provider; do not set
  `FI_PROVIDER` unless the site documents it.
- With multiple NICs per node and GPUs, try `MPICH_OFI_NIC_POLICY=GPU`
  (NIC selected near the GPU of each rank); debug with
  `MPICH_OFI_NIC_VERBOSE=1`. Record the policy used.
- Rank placement: combine Slurm binding (`--cpu-bind=cores`) with
  MPICH rank reordering (`MPICH_RANK_REORDER_METHOD`) when the default
  round-robin puts communicating neighbors far apart. Verify with
  `--cpu-bind=verbose` and the application's own rank/device output.
- `MPICH_ASYNC_PROGRESS=1` adds an async progress thread - a knob worth one
  comparison on communication-heavy workloads, at the cost of a core.

## MPI-IO on Lustre

- Tune via Cray-MPICH's MPI-IO hints, e.g.
  `export MPICH_MPIIO_HINTS="<path>:striping_unit=<bytes>,<path>:striping_factor=<n>"`,
  or set striping on the directory with `lfs setstripe` before the run.
  Wrong striping is a common cause of "scaling collapses on write".
- Use aggregator placement (`MPICH_MPIIO_AGGREGATOR_PLACEMENT`) when many
  ranks per node write; verify write bandwidth separately from compute.

## Cray-MPICH pitfalls

| Symptom | Cause | Action |
|---|---|---|
| Every rank reports rank 0 | wrong PMI plugin | `--mpi=cray_shasta` (or site default) |
| Slow GPU communications, no errors | GPU-aware MPI off by default | `MPICH_GPU_SUPPORT_ENABLED=1` |
| Allocation failure on GPU nodes | pinned buffers with GPU-aware on | `MPICH_MALLOC_FALLBACK=1` |
| Unexpected MPI version at startup | another MPI found first in the environment | `ldd ./app`, `MPICH_VERSION_DISPLAY=1`; fix the environment |
| Baseline drifts after maintenance | Cray-MPICH, libfabric or driver updated | re-run baseline; record versions |
| Write-heavy steps collapse at scale | Lustre striping/aggregation | `lfs setstripe`, MPI-IO hints |
