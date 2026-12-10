# CP2K Troubleshooting

Symptom -> cause -> fix, ordered by frequency. The output file is ground
truth: grep it before changing the input. Multiple output logs (band,
farming, swarm) mean warnings may sit in per-replica files, not the main
log.

## Contents

- [Startup and parallelism problems](#startup-and-parallelism-problems)
- [Input parsing errors](#input-parsing-errors)
- [SCF and convergence](#scf-and-convergence)
- [Grid, basis and data files](#grid-basis-and-data-files)
- [Geometry and MD instability](#geometry-and-md-instability)
- [Memory, crashes and I/O](#memory-crashes-and-io)
- [GPU and offload problems](#gpu-and-offload-problems)
- [Performance regressions](#performance-regressions)

## Startup and parallelism problems

**Interleaved, duplicated output.** Every rank prints `PROGRAM STARTED AT`
and `DBCSR| MPI: Number of processes 1`. The MPI launcher does not match the
library the binary was linked against. Fix the module/environment (check
`which mpirun` vs `ldd cp2k.psmp | grep mpi`), source `cp2k_env`, and clean
out stale conda/module exports.

**Program stuck / silent hang.** Check the process is alive (`top`, job
status), then: (a) OOM killer - check scheduler logs, `dmesg`; (b) MPI
mismatch as above; (c) ELPA-related hangs - try `&GLOBAL/
PREFERRED_DIAG_LIBRARY SCALAPACK`; (d) a genuinely stuck optimizer - switch
optimizer (`&CELL_OPT OPTIMIZER`) and continue from the last
restart.

**Wants a module/env that is not there.** `cp2k.psmp -v` failing or missing
libraries: source `install/cp2k_env` (toolchain/Spack builds), or fix the
module; the launch wrapper `install/bin/launch` sidesteps shell-state issues.

## Input parsing errors

**`A (integer|floating point|string) type object was expected, found ...`
with file/line/column.** Syntax or unit error at that location. Common:
missing `&END`, wrong XYZ format (first line = atom count, second =
comment), coordinates in the wrong unit for a `SCALED`/`UNIT` mismatch.

**`NOT CONVERGED` on launch / unknown keyword.** Unknown sections are
usually reported with their parent path; check spelling against the input
reference of that version. Inputs are version-sensitive: a file from an
older release may use renamed or removed keywords.

## SCF and convergence

**`SCF run NOT converged` (aborts since 2024.1).** Work the diagnosis
ladder in order; do not start with `IGNORE_CONVERGENCE_FAILURE`:

1. Physics: correct `CHARGE`/`MULTIPLICITY`? `UKS` for open-shell? sensible
   starting geometry (no close contacts)? This fixes most "SCF" failures
   that are actually chemistry errors.
2. Initial guess: `SCF_GUESS RESTART` from a cheaper converged run (smaller
   basis, GGA before hybrid); `KIND/MAGNETIZATION` for ordered spin states
   (and `&DFT/LOW_SPIN_ROKS` for broken-symmetry-type open-shell reference
   calculations).
3. Algorithm match: metals/degenerate states -> diagonalization + mixing +
   `&SMEAR`; gapped systems -> OT. Insulators with OT failing -> try
   `ALGORITHM IRAC` or a stronger preconditioner (`FULL_ALL`), plus
   `&OUTER_SCF` (MAX_SCF 8-16).
4. Mixing: `BROYDEN_MIXING` (default robust), `PULAY_MIXING`, or
   `KERKER_MIXING` for periodic/charge-sloshing; reduce ALPHA.
5. Numerics: raise CUTOFF/REL_CUTOFF; smearing for small-gap systems;
   denser k-mesh; `EPS_DEFAULT` tighter.
6. Last resort: `IGNORE_CONVERGENCE_FAILURE` - results are then
   unvalidated; scrutinize everything downstream (see the science reference
   in the skill's routing table).

**Oscillating convergence column.** Mixing trouble: lower ALPHA, switch to
PULAY/KERKER, or add smearing; for OT, check preconditioner and OUTER_SCF.

**Slow convergence (smooth but slow).** Insufficient basis/pseudo for the
chemistry (e.g. anionic/charged systems), missing smearing, or too-weak
preconditioner. Also check `EPS_SCF` is not tighter than the grid supports.

## Grid, basis and data files

**`BASIS_SET ... not found` / element missing.** The data file lacks the
set: point `CP2K_DATA_DIR`/`BASIS_SET_FILE_NAME` at the right file
(`BASIS_MOLOPT` vs `BASIS_SET` vs `GTH_BASIS_SETS`); confirm element and
`-qN` valence. Typo in the KIND's `BASIS_SET` name produces the same error.

**`POTENTIAL ... not found` or wrong energies.** Potential file/functional
mismatch (GTH-PADE with PBE functional), wrong `-qN` for the intended
valence, or KIND missing `POTENTIAL` entirely.

**`the SCF has not converged` + grid warnings, or `Multiplicity
inconsistent with number of electrons`.** CHARGE/MULTIPLICITY inconsistent
with the electrons implied by the pseudopotentials: recount valence
electrons from the `-qN` values.

**`GEOMETRY wrong or EMAX_SPLINE too small` / close-contact warning from
neighbor lists.** Atoms too close: bad input structure, lost cell in file
conversion, duplicated atoms, or (during MD) too-large timestep/high
temperatures. Fix the structure (visualization), not the warning.

**`MULTIGRID INFO` shows everything on the coarsest grid.** REL_CUTOFF too
low: raise to 40-60 Ry; the fine grids should carry Gaussians too.

## Geometry and MD instability

**`An invalid set of cell vectors was specified. The cell volume is too
small` / `The determinant det(h) is too small`.** Degenerate cell vectors
(zero or linearly dependent) - fix the CELL block.

**MD blows up (temperature spike, atoms ejected).** Close contacts,
timestep too large, bad initial velocities, or thermostat fighting a bad
extrapolation: check the trajectory near the crash, reduce TIMESTEP,
pre-relax, restart from an earlier `.restart` with staged heating.

**Forces garbage / energy drift in MD.** Grid too coarse (raise CUTOFF),
SCF too loose for dynamics (EPS_SCF 1E-7 or tighter), extrapolation order wrong for
the timestep, or inconsistent settings vs the validation run.

## Memory, crashes and I/O

**Killed without error (OOM).** Reduce ranks per node (more threads per
rank), lower `MAX_MEMORY` for HFX (`&HF/MEMORY`), shrink the case, or move
to a fatter node. Confirm via scheduler logs (`oom-kill`) - CP2K itself may
print nothing.

**`SIGSEGV` / `Segmentation fault`.** Stack overflow from thread defaults:
`export OMP_STACKSIZE=512M`, `ulimit -s unlimited` (and site equivalents,
e.g. Slurm `--mem`/stack settings). Also check for the MPI mismatch pattern
above; deep recursion in a debug build points at a code bug - reduce to a
minimal reproducer.

**`CPASSERT failed`.** Internal invariant with file:line; usually a real
bug or an input that reaches an untested path. Reduce to a minimal input;
report upstream if valid.

**`*** ` or NaN in the output fields.** Fixed-width Fortran overflow or
numerical blow-up: something upstream is wrong (grid, mixing, physics);
find the first NaN-containing block and work backwards.

**Output garbled / partial / duplicated across replicas.** Multi-replica
tasks (band, farming) write per-replica logs; the main output is not
complete. Locate and read the replica files before diagnosing.

**Restart file rejected / falls back to ATOMIC guess.** wfn restarts are
version- and setup-sensitive: same binary version, same basis/pseudos, and
`.wfn` vs `.kp` must match the k-point mode. The warning names the missing
file - fix the path/name, or generate a fresh one.

## GPU and offload problems

**GPUs present but unused.** Build lacks the accel (`cp2kflags` without
`cuda`/`hip` equivalent, or `DBCSR|` banner shows CPU paths): rebuild with
`-DCP2K_USE_ACCEL=CUDA/HIP`; check device binding (`CUDA_VISIBLE_DEVICES`,
site binding); one rank per GPU.

**Offload error / abort in DBCSR or grid.** Stale device context after a
failed run (resubmit clean), driver/library mismatch (module vs build
CUDA/ROCm version), or a backend disabled at build time - the banner lines
list what is active. Reproducible failures belong upstream with a minimal
input.

**HIP/ROCm specifics.** Unified memory is experimental (Mi250X+,
`-DCP2K_USE_UNIFIED_MEMORY=ON`); specific backends can be disabled at build
(`CP2K_ENABLE_*_GPU=OFF`); confirm the GPU target matches
(`-DCP2K_WITH_GPU=Mi250` etc.).

**Performance: GPUs idle between kernels.** Too few CPU threads feeding the
GPU, small workloads, or unhidden transfers; check nsys/rocprof traces
(build with `-DCP2K_WITH_GPU_PROFILING=ON`) and rebalance the layout (see
the HPC reference in the skill's routing table).

## Performance regressions

**Suddenly slower than yesterday.** One-variable rule: what changed -
binary version, module, node type, layout, input, data files? Re-run the
baseline; check the timing report diff (`T I M I N G` section), then
runtime environment (`ldd`, cp2kflags).

**Slow first SCF cycle (hybrids).** ERI table construction; expected. Judge
steady state.

**Every rank seems to do the same work / small run scales badly.** Check
`DBCSR|` banner: ranks=1 duplicated means broken MPI (see startup
section); otherwise the case is too small to scale - use farming for
throughput, not more nodes.
