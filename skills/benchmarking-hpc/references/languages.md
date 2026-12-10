# Language specifics: C/C++ and Fortran

Table of contents:
1. [Compiler flags and reproducibility](#compiler-flags-and-reproducibility)
2. [Fortran](#fortran)
3. [C and C++](#c-and-c)
4. [OpenMP runtimes](#openmp-runtimes)
5. [Math and communication libraries](#math-and-communication-libraries)
6. [Timing inside the code](#timing-inside-the-code)

## Compiler flags and reproducibility

- Record the exact compiler, version, and flags with the results. A flag
  change is a different binary: `-O2` vs `-O3`, vectorization, loop
  unrolling, and LTO/PGO can each move performance by tens of percent.
- Aggressive math flags (`-ffast-math`, `-Ofast`, `-fassociative-math`,
  IBM `-O3 -qhot`) trade accuracy for speed. If they are on,
  validation tolerances must be loosened accordingly, and the flags must be
  named in the results.
- Keep one compiler and one flag set for the whole study. Comparing
  compilers is a separate study, not a side effect.
- Build with `-g` (and keep optimizations) so profilers report line-level
  detail for both C/C++ and Fortran.

## Fortran

- **Stack size.** Automatic arrays and compiler temporaries live on the
  stack; default limits are too small and cause crashes or silent
  slowdowns. Set `ulimit -s unlimited` in the job script, and give OpenMP
  threads room with `export OMP_STACKSIZE=64M` (or larger).
- **Debug flags in production builds.** Bounds checking and runtime checks
  (`-fcheck=all`, `-C`, `-Mbounds`, `-g -Og`) massively distort timing;
  benchmark only production flags.
- **Kind consistency.** Flags that change default sizes
  (`-fdefault-real-8`, `-r8`, `-i8`) change the problem being solved; keep
  them identical across all runs of a study and record them.
- **I/O.** Formatted I/O is slow and can serialize; benchmark with the I/O
  pattern production uses. Unformatted sequential vs stream vs direct have
  different performance behavior - do not mix them within a study.
- **Link with the Fortran compiler.** In mixed C/C++/Fortran codes, link the
  final binary through the Fortran compiler wrapper so the Fortran runtime
  libraries are found, or link them explicitly.

## C and C++

- **Allocator behavior.** glibc malloc creates per-thread arenas; many
  threads can inflate memory and hurt locality. Try `MALLOC_ARENA_MAX=1..4`,
  or alternative allocators (jemalloc, TBB malloc, tcmalloc) as a knob -
  and record which allocator is in use.
- **Alignment and layout.** Struct padding, `alignas`, and SoA vs AoS layout
  change vectorization; once chosen, freeze it for the study.
- **Exceptions and RTTI** affect codegen; do not toggle them between runs.
- Define `NDEBUG` in the benchmark build unless production does not.
- **C++ containers in hot loops** (`std::vector` reallocation, `shared_ptr`
  churn) can dominate; profile before blaming MPI or the GPU.

## OpenMP runtimes

The runtime library differs by compiler (libgomp, Intel OpenMP, NVHPC,
AMD/Clang variants) and behaves differently:

- Thread affinity: set `OMP_PROC_BIND` and `OMP_PLACES` explicitly (e.g.
  `OMP_PROC_BIND=close OMP_PLACES=cores`); defaults vary by vendor and can
  scatter threads across NUMA domains.
- Default thread count: some runtimes default to cores, others to hyper
  threads. Always set `OMP_NUM_THREADS` explicitly in job scripts.
- `OMP_WAIT_POLICY`: `active` spins (good if cores are dedicated, terrible
  with co-located instances); the default is passive on many runtimes.
- `OMP_DYNAMIC=false` to prevent runtime thread-count reduction.
- Threaded BLAS inside OpenMP regions causes oversubscription: set the BLAS
  threading explicitly (see [Math and communication
  libraries](#math-and-communication-libraries)).

## Math and communication libraries

- BLAS/LAPACK choice (OpenBLAS, MKL, BLIS, AOCL, NVPL) changes
  both performance and, through different summation orders, the bitwise
  result. Comparisons must pin the library, or note it as a variable.
- Threaded math libraries need explicit thread control
  (`OPENBLAS_NUM_THREADS`, `MKL_NUM_THREADS`, `OMP_NUM_THREADS` for BLIS);
  unset, they spawn one thread per core per process and wreck hybrid layouts.
- OpenBLAS spawns one extra helper thread per process - shrink
  `OMP_NUM_THREADS` by one in hybrid layouts to compensate.
- MPI library choice and settings are as important as ranks and threads;
  pin and record them like the math libraries.

## Timing inside the code

- Use the MPI timer (`MPI_Wtime`, C and Fortran) or `clock_gettime` /
  `std::chrono::steady_clock` with double-precision seconds; wall-clock, not
  CPU time, on parallel code.
- Time steady-state loops: initialize, synchronize (`MPI_Barrier`), start
  timer, run N iterations, stop, divide by N. Report per-iteration time for
  iterative and MD workloads.
- **First touch decides NUMA placement.** Large arrays should be initialized
  by the rank that will use them, in parallel; serial initialization pins
  all pages to one NUMA domain and silently caps memory bandwidth.
- Beware dead-code elimination: consume (sum and print) computed results so
  the compiler cannot remove the benchmarked work.
