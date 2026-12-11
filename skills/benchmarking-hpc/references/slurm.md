# Slurm job layouts for benchmarking

Table of contents:
1. [Topology first](#topology-first)
2. [Job script templates](#job-script-templates): A. full CPU node,
   B. one rank per GPU, C. more ranks than GPUs, D. multi-instance
3. [Binding checks](#binding-checks)
4. [Sweep workflow](#sweep-workflow)
5. [Scheduler pitfalls](#scheduler-pitfalls)

Flag availability varies by site and Slurm version - verify with
`srun --help` and the site documentation.

## Topology first

Before writing any script, record per node: physical cores (and SMT), sockets,
NUMA domains, GPUs per node, and GPU-to-NUMA affinity.

```bash
lscpu                         # cores, sockets, SMT, NUMA node count
numactl -H                    # NUMA to core/memory mapping
lstopo                        # full picture (hwloc)
nvidia-smi topo -m            # NVIDIA GPU-CPU-NVLink affinity
nvidia-smi -q -d PERFORMANCE  # clocks, throttle reasons
rocm-smi --showtopo           # AMD equivalents
```

Run these on a compute node (`srun -N1 --exclusive <cmd>`): login nodes often
have a different CPU and no GPUs. If `lstopo` or `numactl` is missing, try
`module load hwloc` / `module load numactl`, or read
`/sys/devices/system/node/` directly.

Placement rule: each rank's cores, memory, and GPU must belong to the same
NUMA domain; ranks per node should divide evenly across sockets/GPUs (e.g. a
4-GPU node wants a multiple-of-4 rank count when ranks map to GPUs).

## Job script templates

### A. Full CPU node, hybrid MPI + OpenMP

```bash
#!/bin/bash -l
#SBATCH --job-name=bench
#SBATCH --time=00:30:00              # CHANGE: generous; killed runs are lost points
#SBATCH --nodes=1                    # CHANGE
#SBATCH --ntasks-per-core=1
#SBATCH --ntasks-per-node=32         # CHANGE: MPI ranks per node
#SBATCH --cpus-per-task=8            # CHANGE: ranks x this = physical cores/node
#SBATCH --hint=nomultithread         # one PU per core (disable SMT)
#SBATCH --exclusive
#SBATCH --no-requeue                 # a requeued job mixes two attempts
#SBATCH --account=<ACCOUNT>          # CHANGE

export OMP_NUM_THREADS=$SLURM_CPUS_PER_TASK
export OMP_PROC_BIND=close OMP_PLACES=cores
ulimit -s unlimited
# Pass -c explicitly: some Slurm versions do not forward it from sbatch to srun.
srun --cpus-per-task=$SLURM_CPUS_PER_TASK --cpu-bind=cores \
     ./app -i input.dat -o out.log
```

`--cpu-bind=cores` confines each rank to its own cores; `--cpu-bind=socket`
lets a rank float across the socket, which spans several NUMA domains on many
CPUs and breaks the placement rule above.

Note: some BLAS runtimes (e.g. OpenBLAS) spawn one extra helper thread - set
`OMP_NUM_THREADS=$((SLURM_CPUS_PER_TASK - 1))` if so, so a rank's total
threads stay inside its allocation.

### B. One rank per GPU

```bash
#SBATCH --ntasks-per-node=4          # CHANGE: GPUs per node
#SBATCH --cpus-per-task=16           # CHANGE: cores per rank
#SBATCH --gpus-per-task=1            # Slurm assigns one GPU per rank
```

Slurm sets the device per rank; verify inside the job, and never rely on the
application picking GPU 0 for everyone:

```bash
srun --cpu-bind=cores bash -c \
  'echo "rank $SLURM_PROCID node $(hostname) gpu $CUDA_VISIBLE_DEVICES"'
```

### C. More ranks than GPUs (oversubscription)

Never share a GPU between ranks without the vendor mechanism - bare
oversubscription serializes work and corrupts timing:

- **NVIDIA**: Multi-Process Service (MPS). A launcher rank per node starts
  one MPS daemon per GPU; ranks are routed to the GPU adjacent to their NUMA
  domain via `CUDA_VISIBLE_DEVICES`. Use the wrapper pattern from your
  system's documentation - many sites publish one.
- **AMD**: driver-level partitioning where supported (e.g. MI300A
  SPX/TPX/CPX modes selected by scheduler constraints), or one rank per GCD.
- **Intel**: one rank per device, or level-zero sub-device partitioning.

Keep ranks per node a multiple of GPUs per node; give each rank a CPU slice
inside one NUMA domain (`--cpus-per-task = cores/node / ranks-per-node`).

### D. Multi-instance (independent runs per node)

For workloads too small to fill a node - one application instance per
GPU/NUMA module, all inside one allocation:

```bash
#SBATCH --ntasks-per-node=4          # one task per instance
#SBATCH --cpus-per-task=18           # quarter of the node per instance
#SBATCH --gpus-per-task=1

for cfg in case_a case_b case_c case_d; do
  srun --exact -n1 -c $SLURM_CPUS_PER_TASK --gpus-per-task=1 \
       -o ${cfg}.%j.out ./app -i ${cfg}.inp -o ${cfg}.log &
done
wait
```

`-n1` is required: without it each `srun` inherits the job's task count and
launches every instance four times.

Keep the per-instance inputs homogeneous (similar walltimes), and report
throughput (cases per node-hour), not single-run time.

## Binding checks

```bash
srun --cpu-bind=verbose -n4 -c8 --hint=nomultithread true   # print masks
srun ... ./app --print-affinity                             # if the app supports it
srun ... bash -c 'echo "$SLURM_PROCID $CUDA_VISIBLE_DEVICES $ROCR_VISIBLE_DEVICES"'
srun ... bash -c 'echo "$SLURM_PROCID $(nvidia-smi -L)"'     # physical GPU UUIDs
```

Failures to catch: empty device string (all ranks see all GPUs), duplicated
device strings, masks spanning two NUMA domains, threads escaping their
rank's mask (`OMP_PROC_BIND=true` pins OpenMP threads explicitly). Where the
site constrains devices with cgroups, every rank may legitimately see index
`0`; compare GPU UUIDs instead of indices.

## Sweep workflow

One interactive allocation for the single-node sweep avoids queue time and
keeps the environment fixed:

```bash
salloc -N1 --exclusive        # then inside the allocation:
cores=128                     # CHANGE: physical cores per node (from lscpu);
                              # $(nproc) here may count the login node or SMT
export OMP_PROC_BIND=close OMP_PLACES=cores   # same pinning as template A
for rep in 1 2 3; do          # outer loop interleaves reps: A,B,C,A,B,C
  for nranks in 8 16 32 64; do
    for nthr in 1 2 4; do
      [ $((nranks * nthr)) -le $cores ] || continue
      OMP_NUM_THREADS=$nthr srun --ntasks-per-node=$nranks \
           --cpus-per-task=$nthr --hint=nomultithread --cpu-bind=cores \
           ./app -i input.dat -o out_${nranks}x${nthr}_r${rep}.log
    done
  done
done
```

Then node scaling as separate `sbatch` runs at the best layout. Change one
axis at a time.

## Scheduler pitfalls

- `--exclusive` matters on shared systems; otherwise co-tenants pollute times.
- Disable requeue for timing runs (a requeued job mixes two attempts).
- Partitions can differ in node population, power settings, and features -
  benchmark where production runs.
- GPU allocation style matters: `--gpus-per-task` (binds per rank) vs
  `--gpus-per-node` (all ranks see all GPUs - needs manual mapping).
- Some systems expose node features as constraints (huge-page mode, GPU
  partitioning or boost, power caps). Record them; sweep only when relevant.
