# Analyses

Each analysis is chosen from the **Analysis** menu and set up in the **Configure** panel. The menu
lists only what the current system supports: methods that need a continuous flow (phase portrait,
power spectrum, collocation) are hidden for discrete maps, and switching to a system that lacks the
current analysis falls back to one it has.

Some analyses start from a finished run. They are set up from a button in the plot toolbar of the
source session and keep a link back to it; [Using the workbench](workflow.md#follow-up-analyses)
lists those buttons.

The numerical methods behind every entry are documented in DynamicsKit's
[analysis guide](https://github.com/victor-ci/DynamicsKit.jl/blob/main/docs/analysis-methods.md).

## Branch structure

These analyses recover periodic-orbit branches, stable and unstable, so a diagram shows the orbits
that exist as well as the attractor a trajectory happens to reach.

### Branch atlas

The default analysis and the only one with the interactive
[refinement loop](workflow.md#refining-an-atlas). A coarse brute-force sweep finds likely periodic
windows, periodic seeds are recovered inside them, each distinct branch is continued, and gaps that
stay unresolved are refined adaptively. Windows, gaps and seed points can be shown as plot layers.

Main inputs: parameter interval, target periods or a maximum period, reconnaissance resolution,
window and recovery settings.

### Continuation

Continues periodic-orbit branches by pseudo-arclength continuation from seeds found at a fixed
parameter value. Each requested period is seeded separately, so stable and unstable branches of
several periods appear together. Fold, period-doubling and branch points are marked. On maps and
Poincaré return maps the workbench also locates period-doubling and fold points directly from the
return-map multipliers and reports their normal-form coefficients in the marker tooltip and the
Branches tab. If one period fails to converge, the branches that did converge are still shown and
the failure is listed.

Main inputs: bifurcation parameter and interval, periods, seed-search parameter value, step sizes,
Newton tolerances.

### Collocation orbits

Continuous systems only. Continues the whole periodic orbit and its period as an
orthogonal-collocation boundary-value problem, as an alternative to return-map shooting. The plot
shows peak-to-peak amplitude against the parameter, split into stable and unstable parts by the
return-map multipliers. The seed orbit is found by integrating from the initial condition until
the transient has decayed.

Main inputs: parameter interval, number of section returns per orbit, mesh intervals, polynomial
degree, settling time, amplitude state.

### Codimension-two curves

Traces a period-doubling, fold or Neimark–Sacker locus across a parameter plane and draws it over a
periodicity map. Two engines are available. Slice tracking joins independent one-parameter
continuations. The defining-system engine continues the bifurcation condition itself, which gives a
smooth curve and also locates organising points on it (cusp, generalized flip, fold–flip, 1:1 and
1:2 resonances, Bautin).

Main inputs: the two parameters and their bounds, target period, bifurcation type, engine.

### Homoclinic locus

Continuous systems; set up from a collocation run. Takes the orbit with the longest return time from
the source run and continues the saddle-loop connection in a second parameter. A cycle-to-cycle
connection between two collocation orbits can be set up the same way.

### Periodic skeleton

Finds the periodic orbits present at one parameter value by Newton iteration from a grid of initial
conditions. Continuation and the atlas start from these seeds.

Main inputs: parameter value, target periods, search-grid bounds.

## One-parameter sweeps

### Bifurcation diagram

The classic brute-force diagram: sweeps one parameter and records the attractor points at each
sample. Large point clouds are thinned to what the current zoom level can show.

Main inputs: interval, number of samples, iterations, transient.

### Lyapunov diagram

Sweeps one parameter and estimates the largest Lyapunov exponent at each sample. The estimator is
recorded with the result (tangent map, variational, or a two-trajectory screen).

Main inputs: interval, samples, iterations, transient, perturbation size.

### Lyapunov spectrum

Estimates the full Lyapunov spectrum at one parameter point (Benettin QR method) and plots how each
exponent converges in finite time.

Main inputs: parameter point, number of exponents, reorthonormalization steps, transient.

## Two-parameter maps

### Bifurcation map

Sweeps two parameters and colours each cell by its detected period, showing periodic tongues inside
chaotic regions. The map can be sampled on a uniform grid or adaptively, refining cells along regime
boundaries within a fixed budget. A row or column can be sent to a one-parameter
[slice](workflow.md#follow-up-analyses), and the margin to the nearest regime boundary can be shown
in the same session.

Main inputs: the two parameters and bounds, grid resolution or adaptive budget, maximum period.

### Lyapunov field

Estimates the largest Lyapunov exponent at every cell of a parameter plane without classifying
periods first. A diverging colour scale and an optional zero contour mark the chaotic boundary.

Main inputs: the two parameters and bounds, grid resolution, estimator.

### Basins of attraction

Fixes the parameters, integrates from a grid of initial conditions and colours each point by the
period of the attractor it reaches. Coexisting attractors show up as separate colours.

Main inputs: parameter point, initial-condition grid, maximum period.

## Single-point diagnostics

### Phase portrait

Continuous systems only. Integrates at one parameter point and plots the trajectory tail in two or
three dimensions with its Poincaré-section crossings. Crossings can be used as seeds for a
skeleton search.

Main inputs: integration time, tail fraction, number of crossings.

### Power spectrum

Continuous systems only. Integrates at one or more parameter values and shows the time tail next to
its one-sided FFT power spectrum.

Main inputs: parameter values, integration time, sample step, tail fraction, window, state.

### Filippov grazing

For imported continuous systems that declare a switching guard. Finds points where the flow touches
the guard tangentially and can trace a two-parameter grazing locus. Degenerate tangencies are
reported as such.

## Robustness and design

### Robust-chaos certificate

Set up from a finished one-parameter run over the visible interval. Combines Lyapunov sampling, an
atlas search for periodic windows and a basin check, and returns one of three verdicts: certified
(all three checks pass), fragile (the atlas found a stable periodic window, or the Lyapunov or basin
check failed its threshold) or inconclusive (coverage was insufficient). The verdict is numerical and
holds only for the sampled interval, atlas period limit, basin grid and Lyapunov settings used. The stored Lyapunov, atlas and
basin evidence can be opened from the certificate without recomputing.

### Robust-chaos regions

Set up from a finished bifurcation map. Certifies connected regions of the parameter plane by
combining an adaptive map, a Lyapunov field, atlas slices, basin checks and boundary margins.

### Basin reachability

Set up from a continuation or atlas run. At each parameter value it seeds a grid of initial
conditions and reports which fraction converges to each branch, with a census of the remaining seeds
(unmatched, aperiodic, diverged, unresolved or outside the coverage).

### Tolerance regime map

Set up from a finished bifurcation map. Applies independent tolerances to the two plane parameters
and propagates them through the classified map by Monte Carlo sampling. Shows the probability of
staying in the nominal regime, the most likely regime, the entropy and the probability mass that
falls outside the map. This is an estimate from the sampled map; the model is not re-run.

### Measured modes and hardware acceptance

A bifurcation map can be compared with mode labels measured on a circuit: upload a CSV of
parameter values and observed periods, choose the cross-section, and the workbench reports where the
measurement agrees with the map and where the transitions fall. From a robust-chaos regions session the
same upload checks a measured route against the certified regions and the map margins.

### Chaos source design

Searches one design parameter for values that meet a robust-chaos specification with a target
signal amplitude and spectral flatness. It runs a coarse grid, certifies each candidate and refines
around the best ones.
