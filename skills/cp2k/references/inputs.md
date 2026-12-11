# CP2K Input Reference

Anatomy of CP2K inputs, SCF control, numerical settings, restarts, and
ready-to-adapt recipes. Verify every keyword against the Input Reference of
the version in use (manual.cp2k.org) - names and defaults drift between
releases.

## Contents

- [Input anatomy](#input-anatomy)
- [SCF control: OT vs diagonalization](#scf-control-ot-vs-diagonalization)
- [Grid and numerical accuracy](#grid-and-numerical-accuracy)
- [Basis sets and pseudopotentials](#basis-sets-and-pseudopotentials)
- [k-points and smearing](#k-points-and-smearing)
- [Restarts and restart files](#restarts-and-restart-files)
- [Recipes](#recipes)

## Input anatomy

Sections nest with `&NAME ... &END NAME`; keywords are uppercase by
convention (names are case-insensitive, but values such as basis and
pseudopotential names are not); comments start with `#`. The output file
echoes the parsed input - always the final authority on what ran.

```text
&GLOBAL
  PROJECT_NAME water
  RUN_TYPE MD                 ! ENERGY | GEO_OPT | CELL_OPT | MD | BAND | ...
  PRINT_LEVEL LOW
&END GLOBAL

&FORCE_EVAL
  METHOD Quickstep            ! QS (DFT) | MM | QMMM | MIXED | ...
  &DFT
    BASIS_SET_FILE_NAME BASIS_MOLOPT
    POTENTIAL_FILE_NAME GTH_POTENTIALS
    CHARGE 0
    MULTIPLICITY 1            ! >1 or UKS for open-shell
    &MGRID ...&END MGRID
    &SCF   ...&END SCF
    &XC    ...&END XC
  &END DFT
  &SUBSYS
    &CELL
      ABC 10.0 10.0 10.0
    &END CELL
    &COORD
      O  5.0000  5.0000  5.0000
      H  5.7586  5.0000  5.5043
      H  4.2414  5.0000  5.5043
    &END COORD
    &KIND O
      BASIS_SET DZVP-MOLOPT-SR-GTH
      POTENTIAL GTH-PBE-q6
    &END KIND
    &KIND H
      BASIS_SET DZVP-MOLOPT-SR-GTH
      POTENTIAL GTH-PBE-q1
    &END KIND
  &END SUBSYS
&END FORCE_EVAL
```

- `RUN_TYPE` drives everything downstream; the `EACH` print sections key off
  iteration levels (`MD`, `GEO_OPT`, `CELL_OPT`, `QS_SCF`, ...).
- `PRINT_LEVEL` (default MEDIUM) controls verbosity; `LOW` trims output for
  production runs, while MEDIUM (and higher) prints multi-grid and kind
  information needed for convergence analysis.
- Long inputs: keep them explicit; prefer repeated blocks over fragile
  templating. `@include` and the CPP exist but reduce portability.

## SCF control: OT vs diagonalization

A failure at `MAX_SCF` (default 50) aborts the run since release 2024.1;
the fix is a better-conditioned SCF, not `IGNORE_CONVERGENCE_FAILURE`.

Choose one of two paths inside `&FORCE_EVAL/DFT/SCF`:

**Orbital transformation (OT)** - direct minimization, no explicit
occupation assignment. Best default for insulating systems, large molecules,
and AIMD with a gap:

```text
&SCF
  SCF_GUESS ATOMIC
  EPS_SCF 1.0E-6
  MAX_SCF 50
  &OT
    ALGORITHM STRICT          ! or IRAC for difficult cases
    MINIMIZER CG              ! robust; DIIS converges in fewer steps when it works
    PRECONDITIONER FULL_SINGLE_INVERSE   ! FULL_ALL is stronger but costlier
  &END OT
  &OUTER_SCF                  ! rebuilds the OT preconditioner
    MAX_SCF 8
    EPS_SCF 1.0E-6
  &END OUTER_SCF
&END SCF
```

With `OUTER_SCF`, `MAX_SCF` ~ 16-32 inner steps is a common balance.

**Diagonalization + density mixing** - conventional KS diagonalization;
needs enough virtual states and works for metals and degenerate occupations:

```text
&SCF
  SCF_GUESS ATOMIC
  EPS_SCF 1.0E-6
  MAX_SCF 200
  ADDED_MOS 64
  &SMEAR ON
    METHOD FERMI_DIRAC
    ELECTRONIC_TEMPERATURE [K] 300
  &END SMEAR
  &DIAGONALIZATION
    ALGORITHM STANDARD
  &END DIAGONALIZATION
  &MIXING
    METHOD BROYDEN_MIXING     ! alternatives: PULAY_MIXING, KERKER_MIXING (periodic),
                              ! DIRECT_P_MIXING
    ALPHA 0.4
  &END MIXING
&END SCF
```

Notes:

- OT with smearing/metals needs `ROTATION`, `ENERGIES`, a sufficient
  `ADDED_MOS` buffer, and usually `PRECONDITIONER FULL_ALL`; treat step
  counts as performance, not correctness, evidence.
- `SCF_GUESS ATOMIC` is the default; `RESTART` reads
  `WFN_RESTART_FILE_NAME`; `HISTORY_RESTART` consumes the `.bak-N` series
  (needed at the extrapolation order in use).
- Kinetic-energy-density functionals (e.g. meta-GGAs) cannot use direct OT
  (`&OT`); use diagonalization.
- Check convergence column values per step: oscillation signals mixing
  trouble; slow monotone decay signals a preconditioner or physics issue.

## Grid and numerical accuracy

`&DFT/MGRID` controls the multi-grid:

- `CUTOFF [Ry]` - plane-wave cutoff of the finest level (density is always
  on the finest grid). MOLOPT/GTH work typically needs 300-600 Ry; hard
  pseudopotentials or transition metals more.
- `REL_CUTOFF [Ry]` - mapping threshold for product Gaussians; ~40-60 Ry is
  typical. Too low pushes Gaussians onto coarse grids even at high CUTOFF.
- `NGRIDS` 4 (default); grid cutoffs of coarser levels follow the finest
  level divided by a progression factor (default 3.0).

Convergence protocol: fix REL_CUTOFF high (60), scan CUTOFF until total
energy is flat at the target tolerance; then scan REL_CUTOFF at the chosen
CUTOFF and re-check. Watch the `MULTIGRID INFO` counts: a healthy setup has
most Gaussians on coarse grids and the finest level populated.

Electrostatics: molecules in a box use `&POISSON PERIODIC NONE` with an
MT-type solver (e.g. `PSOLVER MT`); periodic systems use `PERIODIC XYZ`
(default `ANALYTIC`-family solvers; `EWALD` etc. for charged cells - a
charged periodic cell must be compensated, or results are unphysical).
Match the Poisson setup to the physics, not the default.

Related accuracy keywords: `EPS_SCF` (SCF), `EPS_DEFAULT` (QS integration
tolerances, ~1E-10 to 1E-12 for production), `EPS_PGF_ORB`, and for
periodic systems `&POISSON PERIODIC` settings. For AIMD, stable forces
matter more than absolute energy precision - but too-loose settings cause
energy drift and heating (see the science reference in the skill's routing
table).

## Basis sets and pseudopotentials

- Molecular/periodic GPW default: MOLOPT basis sets
  (`BASIS_MOLOPT`) + GTH pseudopotentials (`GTH_POTENTIALS`), e.g.
  `DZVP-MOLOPT-SR-GTH` with `GTH-PBE-qN`.
- The `-qN` suffix must match the valence electron count implied by the
  pseudopotential; the basis must exist for that element in the data file.
- Escalate quality DZVP -> TZVP -> (QZ) only with a property motivation;
  converge the grid before judging basis effects.
- Gapw/USPP/PAW-type setups need their own files and `&QS METHOD GAPW`.
- ADMM setups need an auxiliary basis (`BASIS_SET AUX_FIT ...`) chosen for
  the functional (details in the science reference of the skill's routing
  table).
- `CP2K_DATA_DIR` must point at the `data/` tree matching the binary;
  mismatches between data files and the input's functional are a classic
  silent-error source (energies run, physics wrong).

## k-points and smearing

- Gamma-only (no `&KPOINTS` section) is right for large supercells and
  molecules.
- `&DFT/KPOINTS` with `SCHEME MONKHORST-PACK N N N` (or an explicit list
  via `SCHEME GENERAL`) for periodic solids; symmetry reduction is on by
  default; `FULL_GRID OFF`
  (default) is faster, `FULL_GRID ON` gives restart flexibility across
  symmetry changes.
- Metals/small-gap systems: add `&SMEAR` (FERMI_DIRAC or broadening) on the
  diagonalization path; converge `ELECTRONIC_TEMPERATURE`/`SIGMA` toward 0
  for static results, and converge the mesh with respect to the property.
- Restart files differ: gamma writes `*-RESTART.wfn`, explicit k-points
  write `*-RESTART.kp`; they are not interchangeable.

## Restarts and restart files

Two families:

**Motion restart** (`.restart`, ASCII, itself a CP2K input):
positions/velocities/cell/thermostat state. Controlled by
`&MOTION/PRINT/RESTART` (overwrites one file; `BACKUP_COPIES` keeps
`.bak-N`) and `&MOTION/PRINT/RESTART_HISTORY` (per-interval snapshot files
`*-1_200.restart`). Continue by running CP2K on the restart file directly,
or via `&EXT_RESTART RESTART_FILE_NAME`.

**Wavefunction restart** (binary, not portable across versions):
`&DFT/SCF/PRINT/RESTART` writes `<PROJECT>-RESTART.wfn` (or `.kp` for
k-points); consume with `SCF_GUESS RESTART` + `WFN_RESTART_FILE_NAME`.

Restart ladder (cheap -> expensive, each seeds the next):

1. smaller basis -> larger basis (same pseudopotential)
2. GGA (PBE) -> hybrid (PBE0) - also makes HFX screening on the initial P
   valid
3. single point -> GEO_OPT/CELL_OPT -> VIBRATIONAL_ANALYSIS
4. previous MD segment -> continuation (with `EXTRAPOLATION` from
   `HISTORY_RESTART` files)

For band/NEB and mixed CDFT, restart files are per-replica
(`neb-BAND<N>-RESTART.wfn`); rely on `SCF_GUESS RESTART` without an explicit
`WFN_RESTART_FILE_NAME` so CP2K matches replicas automatically.

## Recipes

Minimal GPW single point (molecule, box):

```text
&GLOBAL
  PROJECT_NAME mol
  RUN_TYPE ENERGY
&END GLOBAL
&FORCE_EVAL
  METHOD Quickstep
  &DFT
    BASIS_SET_FILE_NAME BASIS_MOLOPT
    POTENTIAL_FILE_NAME GTH_POTENTIALS
    &MGRID
      CUTOFF 500
      REL_CUTOFF 50
    &END MGRID
    &POISSON
      PERIODIC NONE
      PSOLVER MT
    &END POISSON
    &SCF
      EPS_SCF 1.0E-6
      MAX_SCF 50
      &OT
        PRECONDITIONER FULL_SINGLE_INVERSE
      &END OT
    &END SCF
    &XC
      &XC_FUNCTIONAL PBE
      &END XC_FUNCTIONAL
      &VDW_POTENTIAL
        POTENTIAL_TYPE PAIR_POTENTIAL
        &PAIR_POTENTIAL
          TYPE DFTD3                ! also DFTD3(BJ), DFTD4
          PARAMETER_FILE_NAME dftd3.dat
        &END PAIR_POTENTIAL
      &END VDW_POTENTIAL
    &END XC
  &END DFT
  &SUBSYS
    &CELL
      ABC 12.0 12.0 12.0
      PERIODIC NONE
    &END CELL
    &COORD
      O  0.00000  0.00000  0.65048
      H  0.00000  0.75716 -0.26019
      H  0.00000 -0.75716 -0.26019
    &END COORD
    &KIND O
      BASIS_SET DZVP-MOLOPT-SR-GTH
      POTENTIAL GTH-PBE-q6
    &END KIND
    &KIND H
      BASIS_SET DZVP-MOLOPT-SR-GTH
      POTENTIAL GTH-PBE-q1
    &END KIND
  &END SUBSYS
&END FORCE_EVAL
```

Periodic bulk PBE+D3 (diagonalization + smearing): replace `&OT` with the
diagonalization block from the SCF section, add `&KPOINTS SCHEME
MONKHORST-PACK 2 2 2` for a small cell, `PERIODIC XYZ` on the cell, and use
`-SR` MOLOPT sets.

Hybrid single point (PBE0 + ADMM, from a converged PBE restart), in the
style of the official ADMM guide:

```text
&DFT
  WFN_RESTART_FILE_NAME mol-RESTART.wfn
  BASIS_SET_FILE_NAME BASIS_MOLOPT
  BASIS_SET_FILE_NAME BASIS_ADMM_MOLOPT
  &AUXILIARY_DENSITY_MATRIX_METHOD
    ADMM_TYPE ADMMS          ! ADMMS (Merlot); ADMM2 is the safest choice for
                             ! post-SCF workflows
    EXCH_CORRECTION_FUNC PBEX   ! match the exchange part of the functional
  &END AUXILIARY_DENSITY_MATRIX_METHOD
  &SCF
    SCF_GUESS RESTART
    EPS_SCF 1.0E-6
    &OT
      PRECONDITIONER FULL_SINGLE_INVERSE
    &END OT
  &END SCF
  &XC
    &XC_FUNCTIONAL PBE0
    &END XC_FUNCTIONAL
    &HF
      FRACTION 0.25
    &END HF
  &END XC
&END DFT
```

with `BASIS_SET AUX_FIT <name>` added per KIND (data file: the
`BASIS_ADMM_*` collection). `ADMM_TYPE` is a shortcut setting projection,
purification, and scaling consistently; pick the correction functional to
match the main exchange. Validate against a non-ADMM run on a small
representative system.

NVT AIMD (water, PBE, CSVR):

```text
&GLOBAL
  RUN_TYPE MD
  PROJECT_NAME aimd
&END GLOBAL
&MOTION
  &MD
    ENSEMBLE NVT
    STEPS 10000
    TIMESTEP 0.5
    TEMPERATURE 300
    &THERMOSTAT
      TYPE CSVR
      &CSVR
        TIMECON 100.0
      &END CSVR
    &END THERMOSTAT
  &END MD
  &PRINT
    &RESTART ON
      BACKUP_COPIES 1
      &EACH
        MD 100
      &END EACH
    &END RESTART
  &END PRINT
&END MOTION
```

forces from the single-point recipe; tune the dynamics via the science
reference in the skill's routing table.

GEO_OPT continuation: rerun with the last `*-1.restart` as input; only
`PRINT_LEVEL` and wallclock need touching. For CELL_OPT add
`&CELL_OPT OPTIMIZER LBFGS` under `&MOTION`.
