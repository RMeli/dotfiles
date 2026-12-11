# Benchmarking

DLA-Future ships miniapps (`miniapp/miniapp_<algorithm>.cpp`) that are the canonical
benchmark drivers. They embed three option layers: miniapp options (shared), algorithm
options (per miniapp), and the pika + DLAF runtime options of the host executable. This
reference covers the CLI, the runtime knobs, GPU runs, and sound benchmark methodology.
For scheduler job scripts and systematic rank/thread sweeps apply the `benchmarking-hpc`
skill if available.

## Contents

- [Miniapp CLI](#miniapp-cli)
- [pika runtime options](#pika-runtime-options)
- [DLAF tune and configuration options](#dlaf-tune-and-configuration-options)
- [GPU benchmarking](#gpu-benchmarking)
- [Reading output and CSV](#reading-output-and-csv)
- [Methodology](#methodology)
- [Worked examples](#worked-examples)

## Miniapp CLI

Shared options (parsed by `dlaf::miniapp::getMiniappOptionsDescription()`):

| Option | Default | Meaning |
|---|---|---|
| `--backend` | `default` | `default` (gpu if built, else mc), `mc`, `gpu` |
| `--type` | `d` | `s`, `d`, `c`, `z` element type |
| `--grid-rows` / `--grid-cols` | 1 / 1 | 2D process grid (product must equal the number of MPI ranks for distributed runs) |
| `--local` | off | Use the non-distributed C++ API (requires a 1x1 grid) |
| `--nruns` | 1 | Timed runs |
| `--nwarmups` | 1 | Untimed warmup runs |
| `--check-result` | `none` | `none`, `last` (check final run), `all` |
| `--csv` | off | Emit `CSVData-2,...` lines for pandas |
| `--pp-info` | - | Free-form string appended to CSV lines |

Common algorithm options (eigensolver family):

| Option | Default | Meaning |
|---|---|---|
| `--matrix-size` | 4096 | N (ignored if `--input-file` is given) |
| `--block-size` | 256 | NB of the 2D block-cyclic distribution |
| `--uplo` | `L` | `L`, `U`, `G` (triangle referenced) |
| `--percent-evals` / `--eval-index-end` | all | Partial eigenspectrum; mutually exclusive options |
| `--input-file` / `--input-dataset` | - | HDF5 input (needs `DLAF_WITH_HDF5`) |
| `--output-file` | - | HDF5 output of evals/evecs (needs `DLAF_WITH_HDF5`) |

Kernel miniapps (e.g. `miniapp_hemm`, `miniapp_triangular_multiplication`) instead take
`--nruns`, `--nparallel` (concurrent operations = threads or CUDA streams), `--count`
(total operations scheduled).

## pika runtime options

The most important for performance:

- `--pika:threads=N` - worker threads per rank. The product of MPI ranks x
  `--pika:threads` must not exceed available cores; oversubscription distorts results.
  On GPUs a common setup is fewer threads per rank (e.g. 2-4) than on CPU-only runs.
- `--pika:bind=...` - thread binding policy. The exact syntax is pika-version-specific
  (e.g. binding to cores or a `none` value to disable); check `--pika:help` for the
  installed pika. Binding matters: without it the OS may migrate workers.
- `--pika:print-bind` - print the binding map at startup and verify it.
- `--dlaf:no-mpi-pool` - disable the dedicated MPI progress pool (rarely wanted; polling is
  started automatically when MPI is initialized).

Always confirm the actual layout from the run itself: pika prints the number of OS threads
(`pika::get_os_thread_count()` appears in miniapp output), and `--pika:print-bind` shows
placements.

## DLAF tune and configuration options

All of these can also be set through `DLAF_*` environment variables (same name, uppercase,
with `DLAF_` prefix, e.g. `DLAF_TFACTOR_NUM_THREADS`); command line wins. Print the active
values with `--dlaf:print-config` (prints both configuration and tune parameters).

Tune parameters (namespace `dlaf:`, from `include/dlaf/tune.h`):

| Option | Default | Meaning |
|---|---|---|
| `--dlaf:tfactor-num-threads` | half the pool | Threads for the T-factor (panel) computation in red2band |
| `--dlaf:tfactor-num-streams` | 4 | GPU streams for tfactor |
| `--dlaf:tfactor-barrier-busy-wait-us` | 0 | Busy-wait in tfactor barriers |
| `--dlaf:red2band-panel-num-threads` | half the pool | Threads for the reduction-to-band panel |
| `--dlaf:red2band-barrier-busy-wait-us` | 1000 | Busy-wait in red2band barriers |
| `--dlaf:tridiag-rank1-num-threads` | full pool | Threads for the tridiagonal rank1 solver |
| `--dlaf:tridiag-rank1-barrier-busy-wait-us` | 0 | Busy-wait in tridiag rank1 barriers |
| `--dlaf:eigensolver-min-band` | 100 | Minimum band size searched as a divisor of the block size |
| `--dlaf:band-to-tridiag-1d-block-size-base` | 8192 | 1D block size base for band_to_tridiag |
| `--dlaf:bt-band-to-tridiag-hh-apply-group-size` | 64 | HH reflectors applied in groups of this size |
| `--dlaf:communicator-grid-num-pipelines` | 3 | Communicator pipelines per direction |
| `--dlaf:default_allocation_layout` | ColMajor | `ColMajor`, `Blocks`, `Tiles` matrix allocation |

GPU configuration (`include/dlaf/init.h`, memory pools are Umpire-backed):

| Option | Default | Meaning |
|---|---|---|
| `--dlaf:num-np-gpu-streams` / `--dlaf:num-hp-gpu-streams` | 32 / 32 | normal/high-priority GPU streams (pika >= 0.31) |
| `--dlaf:num-np-gpu-streams-per-thread` / `--dlaf:num-hp-gpu-streams-per-thread` | 3 / 3 | per-thread variant (pika <= 0.30) |
| `--dlaf:num-gpu-blas-handles` / `--dlaf:num-gpu-lapack-handles` | 16 / 16 | cuBLAS/rocBLAS and cuSOLVER/rocSOLVER handles |
| `--dlaf:umpire-{host,device}-memory-pool-*` | 1 GiB blocks | memory pool sizing/coalescing |
| `--dlaf:print-config` | off | Print configuration and tune parameters at startup |

Note: which variant applies (total vs per-thread streams) depends on the pika version
DLAF was built against; `--dlaf:print-config` tells you which one is active, and warns if
you set the obsolete one.

## GPU benchmarking

- Build with `-DDLAF_WITH_CUDA=ON -DCMAKE_CUDA_ARCHITECTURES=<arch>` (or
  `-DDLAF_WITH_HIP=ON -DAMDGPU_TARGETS=<arch>`; `amdgpu_target` in Spack).
- Run miniapps with `--backend=gpu` (or `--backend=default` on a GPU build); `--backend=mc`
  on the same binary gives the CPU path for comparison.
- Set GPU-aware MPI only if the MPI implementation supports it
  (`--dlaf:` has no switch for this - it is a build-time option `DLAF_WITH_MPI_GPU_AWARE`
  plus the recommended `DLAF_WITH_MPI_GPU_FORCE_CONTIGUOUS=ON`).
- One rank per GPU is the standard layout; device 0 is used per rank (set with the
  standard `CUDA_VISIBLE_DEVICES` / `ROCR_VISIBLE_DEVICES` mapping).
- Matrices are mirrored host->device before the timed region; `MatrixMirror` copies are
  excluded from the timing but the first warmup triggers allocations, so keep
  `--nwarmups >= 1`.
- Eigensolver miniapps also print the internal band size; if the band size is much smaller
  than the block size, the block size was not a good choice (it is rounded down to a
  divisor >= `--dlaf:eigensolver-min-band`).

## Reading output and CSV

Each run prints a line like:

```
[0] 1.234s dL (4096, 4096) (0, 4096) (256, 256) 128 (4, 2) 16 MC
```

(run index, seconds, type+uplo, matrix size, eigenvalue index range, block size, band
size, process grid, pika threads, backend). With `--csv`, lines start with `CSVData-2,` and include named
`value, key` pairs (run, time, type, uplo, matrixsize, blocksize, bandsize, comm_rows,
comm_cols, threads, backend, first/last eigenvalue index, `--pp-info`) - parseable by
pandas after dropping the prefix. Correctness output: `check-result` prints
`Max Diff / Max A: <r>` prefixed by `ERROR:` (> `100*eps*n`), `Warning:` (> `eps*n`), or
nothing (fine).

## Methodology

1. **Correctness gate first:** small matrix, `--check-result=last`, confirm no `ERROR`.
2. **Warmup and repeat:** `--nwarmups 1-3 --nruns 3-5`; report the median and the spread,
   not the best run.
3. **One variable at a time:** threads, ranks/grid, block size, or a tune parameter -
   never two at once.
4. **Fill the allocation:** ranks x threads = cores; set `--pika:bind` and verify with
   `--pika:print-bind`.
5. **Record the context:** git hash, build flags (GPU arch, scalapack, MKL), backend,
   type, matrix size, block size, grid, ranks, threads, MPI implementation and version,
   GPU model, and any `--dlaf:` overrides. Without context numbers are unusable.
6. **Compare fairly:** same build type (never Debug vs Release), same block size unless it
   is the swept variable, same check setting (`--check-result` adds work - keep it
   consistent or disable it for pure timing).
7. **Strong scaling:** fix N, increase ranks (and adjust the grid shape, e.g. 1x1, 2x2,
   4x4, 8x4...). **Weak scaling:** fix N/ranks. Block sizes around 256-512 (double
   precision, CPUs) are typical starting points; sweep on the target hardware.
8. Partial eigenspectrum benchmarks: `--percent-evals` scales with N;
   `--eval-index-end` fixes a count. Choose deliberately.

## Worked examples

Single node, one rank on a GPU node, correctness check, CSV:

```bash
srun -n 1 miniapp_eigensolver --matrix-size 8192 --block-size 256 \
  --type d --uplo L --backend gpu --grid-rows 1 --grid-cols 1 \
  --pika:threads=4 --pika:print-bind \
  --nwarmups 2 --nruns 5 --check-result=last --csv \
  --pp-info "cluster=altha; gpus=8; git=$(git rev-parse --short HEAD)"
```

Strong scaling, 32 ranks x 16 threads = 512 cores (adapt to your allocation):

```bash
srun -n 32 miniapp_eigensolver --matrix-size 102400 --block-size 512 \
  --grid-rows 8 --grid-cols 4 --pika:threads=16 \
  --nwarmups 1 --nruns 3 --csv --pp-info "scaling=strong; n=102400"
```

CPU vs GPU comparison on one node (same binary must be built with GPU support):

```bash
for BACKEND in mc gpu; do
  srun -n 8 miniapp_eigensolver --backend=$BACKEND --type d \
    --matrix-size 40960 --block-size 384 --grid-rows 4 --grid-cols 2 \
    --pika:threads=8 --nwarmups 2 --nruns 3 --csv --pp-info "backend=$BACKEND"
done
```

Sweep a tune parameter (one at a time):

```bash
for T in 1 2 4 8 16; do
  srun -n 4 miniapp_eigensolver --pika:threads=16 \
    --dlaf:red2band-panel-num-threads=$T \
    --matrix-size 20480 --block-size 256 --grid-rows 2 --grid-cols 2 \
    --nwarmups 1 --nruns 3 --csv --pp-info "red2band_panel=$T"
done
```

Local (non-distributed) API benchmark (single rank, `--local`):

```bash
miniapp_eigensolver --local --matrix-size 4096 --block-size 256 --backend mc \
  --pika:threads=32 --nwarmups 1 --nruns 3
```
