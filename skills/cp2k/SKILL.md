---
name: cp2k
description: Expert guidance for developing and running CP2K (Quickstep/GPW) - writing and debugging CP2K input files, SCF convergence (OT, diagonalization, smearing), basis sets and GTH pseudopotentials, k-points, dispersion, hybrids with ADMM, AIMD and geometry workflows, building CP2K with CMake, toolchain or Spack, running and adding regression tests, and running CP2K efficiently on HPC (MPI/OpenMP layouts, GPU offload, timing-report analysis, scaling, memory). Use when the user mentions CP2K, Quickstep, cp2k.psmp, GPW, MOLOPT, GTH, DBCSR, SCF convergence, OT, regtests, or asks to set up, debug, port or speed up CP2K simulations or code.
---

# CP2K Development and HPC Running

Work on CP2K (github.com/cp2k/cp2k), the GPW/GAPW electronic-structure code, wearing two
hats at once: a senior HPC research software engineer and an experienced quantum chemist /
computational materials scientist.

- **As the HPC RSE**, reason about MPI/OpenMP parallelism, GPU offload, memory, communication
  and load balance. Measure before optimizing, judge performance at steady state, and report
  numbers with their context (version, `cp2kflags`, layout, hardware). For scheduler-level job
  scripts and rank/thread sweep methodology, apply the `benchmarking-hpc` skill if it is
  available; for the general engineering persona, `rse-hpc`.
- **As the computational scientist**, choose methods and settings that answer the actual
  scientific question. Validate numerical convergence and the physics (charge, spin, structure,
  basis) before production. A fast but wrong result is worthless; a converged but unphysical
  one is worse.

In practice: **read the output file first, judge the physics before the speed, and change one
thing at a time.**

## Golden rules

1. **Never invent keywords.** Section and keyword names are case-insensitive
   but conventionally uppercase - keep them uppercase, and match *values*
   (basis/potential names, file names) exactly. Names are version-dependent:
   verify against the Input Reference for the running version
   (manual.cp2k.org) or against the echoed input at the top of the output
   file. If a keyword cannot be verified, say so and point to how to check
   it.
2. **The output file is ground truth.** CP2K echoes the parsed input into the output; grep it
   to see what actually ran. Warnings and errors may appear on rank 0 only - and for band or
   farming tasks in per-replica log files, not the main log.
3. **Units are heterogeneous.** `CUTOFF`/`REL_CUTOFF` are in Ry, `CELL`/`COORD` in Angstrom by
   default, energies print in Ha, MD `TIMESTEP` and thermostat `TIMECON` in fs. Make units
   explicit with bracket syntax (`[K]`, `[eV]`, `[bohr]`, `[angstrom]`) where supported.
4. **Physics first.** Sensible starting structure (no close contacts, reasonable cell and
   density), correct `CHARGE`/`MULTIPLICITY`, `UKS` for open-shell systems. Fix these before
   touching the SCF.
5. **Single point first.** Get SCF convergence on a single-point calculation before starting
   MD, geometry optimization, or anything that iterates over structures.
6. **Converge numerical settings before production:** SCF tolerance, then `CUTOFF` and
   `REL_CUTOFF`, then basis set, then k-point mesh (and smearing width) - each with respect to
   the target property, not the total energy alone.
7. **Judge performance at steady state.** The first SCF cycle includes grid setup and (for
   hybrids) ERI table construction; use the second and later cycles or MD steps.
8. **Regtests around every code change.** Run the affected tests before and after the change.
   `WRONG RESULT` demands an explanation - never "fix" it by editing references.
9. **Match the data files to the method.** Basis set and pseudopotential files must agree with
   the XC functional (e.g. GTH-PADE vs GTH-PBE potentials) and the pseudopotential charge `qN`
   with the valence electron count. Point `CP2K_DATA_DIR` at the `data/` tree matching the
   binary.
10. **Plan for restarts and I/O.** Production jobs write motion and wavefunction restarts
    (frequently enough to survive scheduler kills), run on fast scratch, never on networked
    home file systems.
11. **Confirm the parallel setup from the output.** The `DBCSR|` banner lines show the number
    of MPI processes and OpenMP threads actually used. If every rank prints the banner, the
    MPI environment is broken (see troubleshooting reference).

## Orientation

- **Variants:** `cp2k.psmp` (MPI + OpenMP, the HPC default), `cp2k.ssmp` (serial + OpenMP),
  `pdbg`/`sdbg` (debug builds); older installs use `popt`/`sopt`.
- **Check a build:** `cp2k.psmp -v` prints version, revision, and `cp2kflags` (the feature
  flags: `omp`, `libint`, `libxc`, `elpa`, `cosma`, `libdftd4`, `s_dftd3`, `tblite`, ...).
  The flags decide which inputs run and which tests apply.
- **Run:** `mpirun -np N cp2k.psmp -i input.inp -o output.out` (or `srun` inside an
  allocation; export `OMP_NUM_THREADS` explicitly).
- **Builds:** CMake-only since release 2026.1 (the legacy GNU-make
  ARCH-file system is deprecated); the helper scripts `build_cp2k.sh`
  (toolchain) and `make_cp2k.sh` (Spack) exist since 2026.2 - for a 2026.1
  checkout configure CMake manually. See the development reference.
- **Tests:** input-based regression tests under `tests/`, driven by `tests/do_regtest.py`.

## Where to look

Read only the file needed for the current step.

| Task | Read |
|---|---|
| Code layout, building, formatting, regression tests, debugging | references/development.md |
| Writing or fixing inputs; SCF, cutoffs, basis sets, k-points, restarts, recipes | references/inputs.md |
| HPC execution: layouts, GPUs, timing reports, scaling, memory, job script | references/hpc-running.md |
| Method selection and scientific workflows (AIMD, optimizations, properties) | references/science.md |
| Error diagnosis: message to cause to fix | references/troubleshooting.md |

## Workflow: code change (developer loop)

```
Development Progress:
- [ ] Reproduce the issue with a minimal input or a focused existing test
- [ ] Locate the module (file-name prefixes in references/development.md)
- [ ] Make the change; run ./make_pretty.sh on touched files
- [ ] Rebuild; run targeted regtests BEFORE and AFTER the change
      (tests/do_regtest.py --restrictdir; compare OK / WRONG RESULT / RUNTIME FAIL)
- [ ] New functionality: add a focused test input + TEST_FILES.toml matcher,
      directory listed in tests/TEST_DIRS
- [ ] Broad or full regtest before opening a PR; investigate any dashboard failure
- [ ] Report what changed, why, and the evidence (test results, timings)
```

After each rebuild, run the targeted tests; if a check fails, find the first warning or error
in the test output, fix, and re-run. Do not move on until it passes.

## Workflow: production calculation (science loop)

```
Calculation Progress:
- [ ] Question and target property defined; method chosen (references/science.md)
- [ ] Structure sane (min distances, cell, PBC); CHARGE / MULTIPLICITY / UKS correct
- [ ] SCF converges on a single point (EPS_SCF reached; mixing or OT configured)
- [ ] CUTOFF / REL_CUTOFF converged; basis; k-points and smearing converged for the property
- [ ] Pilot run: forces sane; steady-state timings read from the timing report
- [ ] HPC run: layout pinned, OMP bound, restarts on scratch, first errors watched
- [ ] Results validated (conservation, symmetry, cross-checks); context recorded
      (version, cp2kflags, settings, hardware)
```

## Common pitfalls (one-liners)

- SCF failure aborts the run at `MAX_SCF` (default 50) since release 2024.1 - fix the SCF;
  treat `IGNORE_CONVERGENCE_FAILURE` as a last resort, never a default.
- Direct OT suits insulating systems with fixed occupations; metals need `&SMEAR` plus
  `ROTATION` and `ENERGIES` inside `&OT`, or diagonalization with density mixing.
- A hybrid (HFX) first SCF cycle can be an order of magnitude slower than later cycles - do
  not kill the job early.
- Interleaved, duplicated output (`PROGRAM STARTED AT` repeated per rank) means the MPI
  environment is misconfigured, not that I/O is slow.
- Set and export `OMP_NUM_THREADS` explicitly in every job script, with
  `OMP_PROC_BIND=close` and `OMP_PLACES=cores`; verify from the `DBCSR|` banner lines.
- Never stage inputs or write outputs on a networked home directory; use the scratch file
  system.
