# Analyses

Every analysis is selected from the **Analysis** dropdown and configured in the left
**Configure** panel. Only the analyses a system supports are offered — continuous-only methods
(phase portrait, power spectrum, collocation) do not appear for discrete maps, and switching to a
system that does not support the current analysis falls back to a supported one.

The analyses below are grouped by what they produce. Each names its **plot kind** (how results
render), whether it is **ODE-only**, and its key inputs.

---

## Branch structure (continuation-based)

These recover the periodic-orbit branch structure — stable *and* unstable — rather than only the
attractor a trajectory settles onto.

### Continuation
*Plot: branch overlay.* Continues periodic-orbit branches from periodic-skeleton seeds using
pseudo-arclength continuation, without recomputing a brute-force diagram. Each requested period is
seeded independently, so stable and unstable branches of several periods can be traced together.
Fold/period-doubling/branch points detected along the way are marked. On maps and Poincaré return
maps, **map-native period-doubling and fold points** are also located directly from the return-map
multipliers and overlaid — these are flips the standard equilibrium-convention detector misses on a
return map. Toggle their computation with *Map-native PD/fold points*, and their visibility with the
View tab's *Bifurcation points* layer.

Key inputs: bifurcation parameter and interval, periods, skeleton-search parameter values,
continuation step sizes, Newton tolerances.

### Branch atlas
*Plot: branch overlay. Default analysis. Supports the refinement loop.* Automates the whole
reconnaissance → seeding → continuation → coverage workflow: a coarse brute-force sweep discovers
likely periodic windows, local periodic seeds are recovered inside them, distinct branches are
continued, and unresolved gaps are refined adaptively. Produces a branch overlay plus atlas
metadata (windows, gaps, seed points) that can be toggled as plot layers and drives the
[atlas refinement loop](workflow.md#the-atlas-refinement-loop).

Key inputs: parameter interval, target periods (or a max period), reconnaissance resolution, and
window/recovery tuning.

### Collocation orbits
*Plot: scatter. ODE-only.* Continues the full time-parameterized periodic orbit **and** its period
as an orthogonal-collocation boundary-value problem — an alternative to the default return-map
shooting. Plots peak-to-peak orbit amplitude against the continuation parameter, split into stable
and unstable segments by a return-map monodromy stability criterion. A seed orbit is obtained by
settling from the initial condition onto the attractor, so the *Period* control selects how many
section returns define the orbit at the seed point (one branch at a time).

Key inputs: bifurcation parameter and interval, period, mesh intervals and polynomial degree, settle
time, amplitude state index.

### Codim-2 curves
*Plot: heatmap with overlaid curves.* Traces a codimension-2 bifurcation locus across a
two-parameter plane and overlays it on a periodicity heatmap base. Two engines:

- **Slice tracking** stitches a family of independent one-dimensional continuation slices.
- **Defining system** locates one point of the locus, then continues the bifurcation condition
  itself in the secondary parameter (period-doubling, fold, or Neimark–Sacker), giving a smoother,
  Newton-accurate curve.

Key inputs: the two parameter axes and their bounds, target period(s), bifurcation kind, and engine.

---

## One-parameter sweeps

### Bifurcation diagram
*Plot: scatter.* Sweeps one bifurcation parameter and records the observed attractor points at each
sample — the classic brute-force diagram. Dense point clouds render under viewport level-of-detail.

Key inputs: parameter interval, number of samples, iterations, and transient.

### Lyapunov diagram
*Plot: scatter.* Sweeps one bifurcation parameter and estimates the largest Lyapunov exponent at
each sample, separating positive (chaotic) from non-positive samples.

Key inputs: parameter interval, samples, iterations, transient, perturbation, neutral tolerance.

### Periodic skeleton
*Plot: scatter.* Finds the periodic orbits present at a single fixed parameter value by Newton
iteration from a grid of initial conditions — the seed set the continuation and atlas methods build
on.

Key inputs: the fixed parameter value, target periods, and the search grid bounds.

---

## Two-parameter maps

### Bifurcation map
*Plot: heatmap.* Sweeps two parameters simultaneously and records the detected periodicity at each
cell of the parameter plane — periodic tongues against the chaotic sea. Supports forwarding a fixed
row/column to a one-dimensional [slice](workflow.md#cross-analysis-actions).

Key inputs: the two parameter axes and bounds, grid resolution, maximum classified period.

### Lyapunov field
*Plot: heatmap.* Estimates the largest Lyapunov exponent directly at each cell of a two-parameter
plane, without first running period classification. The diverging color scale and optional
zero-exponent contour read the chaotic boundary directly.

Key inputs: the two parameter axes and bounds, grid resolution.

### Basins of attraction
*Plot: heatmap.* Builds an initial-condition grid at a fixed parameter value and colors each point
by the detected periodicity of the attractor it converges to — a multistability census.

Key inputs: the fixed parameter value, the initial-condition grid bounds and resolution, maximum
classified period.

---

## Fixed-point diagnostics

### Phase portrait
*Plot: phase portrait. ODE-only.* Integrates a fixed-parameter continuous system and plots the
trajectory tail (2-D or 3-D) with its Poincaré-section crossings. Detected orbit crossings can be
staged as continuation seeds via [promote-to-atlas / stage orbits](workflow.md#cross-analysis-actions).

Key inputs: integration interval, tail fraction, number of section crossings.

### Power spectrum
*Plot: paired time-tail + FFT. ODE-only.* Integrates a continuous system at one or more parameter
values and plots the retained time tail beside its one-sided FFT power spectrum, side by side.

Key inputs: parameter value(s), integration interval, sample step, tail fraction, window, state
index.

### Lyapunov spectrum
*Plot: scatter (convergence curves).* Estimates the full Lyapunov spectrum (Benettin/QR,
tangent-space) at the fixed analysis-parameter point and shows each exponent's finite-time
convergence toward its reported value, with a zero reference line. For a chaotic point the ordered
exponents read directly (e.g. `+, 0, −` for a chaotic flow).

Key inputs: the fixed operating point, number of exponents (0 = full spectrum), reorthonormalization
steps and transient, and (for flows) the renormalization interval.
