# CP2K Science and Workflows

Method selection and scientific workflows for computational materials
science and quantum chemistry with CP2K. Numerical settings and input
syntax are covered by the input reference listed in the skill's routing
table; this file covers what to compute and how to validate.

## Contents

- [XC functionals and dispersion](#xc-functionals-and-dispersion)
- [Hybrids and ADMM](#hybrids-and-admm)
- [Beyond GGA: MP2, RPA, GW](#beyond-gga-mp2-rpa-gw)
- [Semi-empirical and ML potentials](#semi-empirical-and-ml-potentials)
- [Convergence strategy](#convergence-strategy)
- [Molecular dynamics workflows](#molecular-dynamics-workflows)
- [Geometry, cell and transition states](#geometry-cell-and-transition-states)
- [Properties](#properties)
- [Validation checklist](#validation-checklist)

## XC functionals and dispersion

- **PBE** (or PADE for legacy tests) is the workhorse GGA for GPW; always
  add a dispersion correction for weakly bound systems: `&VDW_POTENTIAL`
  with `POTENTIAL_TYPE PAIR_POTENTIAL` and `TYPE DFTD3` (or `DFTD3(BJ)`,
  `DFTD4`) inside `&PAIR_POTENTIAL`. Pair the functional with the matching
  GTH pseudopotentials (GTH-PBE) and basis files.
- **Functionals with kinetic-energy density** (meta-GGA, e.g. SCAN-like)
  restrict the SCF path: no direct OT; use diagonalization.
- **Functionals are not interchangeable with data files**: basis and
  pseudopotential files must match the functional family (GTH-PADE vs
  GTH-PBE); mixing them silently corrupts energies.
- Per-family choices are generally better than "one functional for
  everything": check recent benchmarks for your materials class; report the
  exact functional, correction, and version in publications.

## Hybrids and ADMM

Exact exchange improves band gaps, reaction energetics, and Polanyi
compliance, at ~1-2 orders of magnitude extra cost.

- Plain PBE0/HSE06-style HFX in CP2K is expensive but parallelizes well and
  offloads to GPUs; memory via `&HF/MEMORY MAX_MEMORY` (MiB per rank).
- **ADMM** (auxiliary density matrix method) makes hybrids practical: fit
  the density in a small auxiliary basis, correct the exchange energy. Use
  `&AUXILIARY_DENSITY_MATRIX_METHOD` with per-KIND `BASIS_SET AUX_FIT ...`
  (data files: `BASIS_ADMM_MOLOPT`, `BASIS_ADMM_UZH`, or `BASIS_ADMM`).
  `ADMM_TYPE` selects a consistent projection/purification/scaling set; the
  `EXCH_SCALING_MODEL` (e.g. NONE/MERLOT) keeps the exchange correction
  consistent between energy and forces - test sensitivity to both.
- Always restart hybrids from a converged GGA wavefunction
  (`SCF_GUESS RESTART`); enable `SCREENING` (default) and rely on
  `&OUTER_SCF` for the first steps.
- Validate: hybrid vs GGA energy differences are only meaningful if both
  SCFs are converged and grids converged at the hybrid's tighter settings.

## Beyond GGA: MP2, RPA, GW

- Post-HF methods (MP2, RPA, SOS-MP2, GW) run from a converged reference
  (usually HF or PBEh); they need large memory, screening eri3/eri4 setups,
  and are k-point-capable via RI schemes.
- RPA and RI-RS-RPA target adsorption/lattice energies beyond DFT; the
  canonical workflow is: PBE single point -> RPA energy correction on the
  same geometry. Time-limit estimates must come from a pilot run, not
  scaling arguments.
- Canonical-correlation / low-scaling variants are documented in the
  methods pages; check the `cp2kflags` for the required features before
  planning the campaign.

## Semi-empirical and ML potentials

- **xTB** runs natively (GFN1/GFN0) or via `tblite` (GFN1/GFN2/IPEA1; the
  `cp2kflags` must show `tblite` for that path): parametrized tight binding,
  ~1000x faster than DFT - ideal for pre-optimization, conformer searches,
  long AIMD pre-rolls, and as ML training-seed generator.
- **DFTB** built-in for older parametrizations.
- Machine-learned potentials (NequIP/Allegro, MACE, DeePMD, NNP) run as
  FORCE_EVAL methods; requires libtorch-enabled builds. Use for MD beyond
  AIMD's reach, after validating against DFT on representative snapshots.
- Standard practice: xTB/DFTB pre-relax -> DFT (PBE+D3) refinement ->
  hybrid/RPA single points on representative frames.

## Convergence strategy

Numerical convergence is a property of the observable, not of the total
energy alone. Protocol per new system/property:

1. **SCF**: converge EPS_SCF on a single point (1E-6 for energies, 1E-7 or
   tighter for forces/MD).
2. **CUTOFF / REL_CUTOFF**: scan CUTOFF at REL_CUTOFF 60, then scan
   REL_CUTOFF; target energy deltas ~1E-6 Ha, force deltas ~1E-3 Ha/bohr
   (looser for AIMD, tighter for phonons).
3. **Basis**: DZVP-MOLOPT -> TZVP-MOLOPT; the delta in the target property
   decides. Molecular adsorption: also test SZV-MOLOPT-GTH (as a lower
   bound) and TZVP-MOLOPT-GTH variants, and counterpoise for fragments.
4. **k-mesh** (periodic): densify until the property converges; a small
   cell needs a denser mesh. Metallic systems additionally converge the
   smearing temperature/width toward 0 (static) or justify it (AIMD).
5. **Spin state** (open-shell/magnetic systems): if the intended
   `MULTIPLICITY` is uncertain, `RELAX_MULTIPLICITY` lets the SCF pick the
   lowest-energy spin state (UKS only; not with direct OT; needs
   `ADDED_MOS` headroom) - then pin the found state explicitly for
   production.
6. Record the converged settings with the project; reuse them for the
   campaign.

Cost heuristic: raising CUTOFF by 50 Ry costs roughly 10-15% per SCF step;
denser k-meshes scale the cost linearly with irreducible points. Spending
on convergence is cheap compared to repeating a failed campaign.

## Molecular dynamics workflows

AIMD default recipe (adapt from the input reference in the skill's routing
table):

1. Pre-optimize with xTB or MM; refine with PBE+D3 to forces < 1E-3
   Ha/bohr.
2. Validate the timestep: short NVE test; total energy drift should be
   negligible relative to kinetic energy (0.5 fs for H-containing systems,
   1.0 fs often fine for condensed matter without light atoms).
3. Equilibrate NVT (CSVR TIMECON 50 -> 200), staged heating for high T.
4. Production: NVT for fixed-cell sampling; NPT_I for liquids;
   NPT_F when anisotropic stress matters (after NVT equilibration).
5. Analysis: discard equilibration; check error bars via block averaging;
   verify diffusion/property observables are statistically sound.

AIMD-specific numeric choices: `&QS/EXTRAPOLATION ASPC` with
`EXTRAPOLATION_ORDER 3` (the default order; keywords live under
`&FORCE_EVAL/DFT/QS`, not `&MOTION`) keeps SCF iterations low; EPS_SCF
1E-7 or tighter for stable MD forces; CUTOFF can usually be lower than for
static energies (stable forces matter, not absolute energies); monitor
temperature and conserved quantities in `*-1.ener`.

Finite-size effects: small periodic cells exaggerate correlations; test at
least one larger supercell before trusting absolute values.

## Geometry, cell and transition states

- GEO_OPT (LBFGS default) to max force < 1E-3 Ha/bohr for most purposes;
  tighten for phonons. Restart via the `.restart` file directly.
- CELL_OPT for pressure-corrected structures (NPT_I-type cell fluctuations
  via optimizer, not MD); converge both force and stress.
- NEB (`&BAND` with `CI_NEB`): endpoints must be converged minima; use
  `SCF_GUESS RESTART` per replica (CP2K matches `neb-BAND<N>-RESTART.wfn`
  automatically); ~8-16 images typical; convergence on the force norm.
- Dimer method for a single transition state; pair with vibrational
  analysis (exactly one imaginary mode) to confirm.

## Properties

- **Vibrational analysis**: finite differences (fast for small systems) or
  VIBRATIONAL_ANALYSIS from a converged geometry; confirm the minimum with
  no imaginary modes. Disordered systems: consider MD-based spectra
  instead.
- **TDDFPT** for optical absorption from a converged ground state; needs
  `ADDED_MOS` headroom; check the TDDFPT kernel matches the ground-state
  functional.
- **NMR/linear response** (`&PROPERTIES/LINRES`): verify the
  response-specific EPS settings; gauge corrections for periodic systems.
- **Band structure/DOS** (`&PROPERTIES/BANDSTRUCTURE`, DOS print): sample
  along high-symmetry paths from the SCF density; k-path density is a
  separate convergence from the SCF mesh.
- **Stress and elastic constants**: PRINT STRESS_TENSOR plus CELL_OPT or
  MD strain sampling; converge CUTOFF more tightly than for forces alone.

## Validation checklist

```
Validation Progress:
- [ ] Structure: min interatomic distance, cell, density sane
- [ ] Electronic state: CHARGE / MULTIPLICITY / UKS correct; magnetization
      pattern for ordered spins (KIND/MAGNETIZATION)
- [ ] SCF converged on single point; convergence column smooth
- [ ] CUTOFF/REL_CUTOFF converged; MULTIGRID INFO distribution healthy
- [ ] Basis and k-mesh converged for the target property
- [ ] Dispersion/functional matches data files; pseudopotential -qN matches
      valence
- [ ] Pilot: forces and stress sane; SCF iterations stable across steps
- [ ] MD: NVE drift acceptable; thermostat/barostat do not distort the
      observable
- [ ] Settings + version + cp2kflags recorded with the results
- [ ] At least one observable cross-checked against experiment or a
      higher-level method
```
