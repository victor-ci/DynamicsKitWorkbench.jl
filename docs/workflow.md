# Using the workbench

The window has three regions: the **Configure** panel (left), the **plot** (center), and the
**Inspect** panel (right), with a run/status header on top.

## A run in four steps

1. **Pick a system** from the System dropdown (built-in or an imported one — see
   [Importing custom systems](#importing-custom-systems)).
2. **Pick an analysis** — only the analyses that system supports are listed. See
   [Analyses](analyses.md).
3. **Configure** the run. The Configure panel is fully schema-driven: fields are grouped into
   sections named for the concern they govern (Analysis parameters, Parameter sweep, Parameter
   plane, Continuation numerics, Solver & tolerances, …). Optional and advanced fields collapse
   until needed, and each field carries a `?` tip.
4. **Run** (top-right, or Ctrl/Cmd+Enter). **Stop** aborts an in-flight run — the launch wrappers
   keep an interactive thread free so Stop stays responsive while the worker pool is saturated.

Results render in the center plot; the bottom status strip reports point/cell counts, decimation
notes, run timing, and server status.

## Presets

Every system ships a curated **preset** for each analysis it supports. A preset carries a tuned
configuration for that system's studied regime — its sweep window, operating point, or parameter
plane — and its description names the actual values. Pick one from the Preset dropdown and press
**Apply**; applying a preset never destroys a dirty form silently. Presets are a good starting point
that you then adjust.

## The atlas refinement loop

The **Branch atlas** is the only analysis with an interactive refinement loop. After an atlas run
you can iterate **atlas → select → preview → apply**:

- **Select** a region of interest on the plot (or a branch/gap in the Inspect panel).
- **Preview** a refined recomputation over that selection — it renders as a staged overlay
  alongside the current result without replacing it.
- **Apply** to fold the preview into the current snapshot, or **discard** it. Applied refinements
  accumulate in the session history and can be restored.

Other analyses are render-only sessions (no staged refinement).

## Cross-analysis actions

Context actions in the plot toolbar move between analyses:

- **Promote to atlas** — from a continuation run, stage an atlas run over the same interval and
  periods.
- **Re-run at zoom** — on a two-parameter heatmap, narrow the parameter bounds to the zoomed window
  and recompute at full resolution there.
- **Slice** — from a bifurcation map, forward a fixed row/column to a one-dimensional slice; a back
  action returns to the map.
- **Stage orbits** — from a phase portrait, stage detected Poincaré crossings as continuation seeds.

## The Inspect panel

Four tabs:

- **View** — plot controls: axes and properties, color-by mode, layer toggles (branches, stability,
  brute-force cloud, bifurcation points, atlas bands), styling, title/axis label overrides, and a
  Lyapunov color-range mode.
- **Branches** — a table of the continued branches with filters and per-branch affordances (used by
  atlas and continuation).
- **Refine** — the staging workflows: the atlas refinement loop and the 2-D map slice.
- **History** — the session's snapshots and an activity log.

## Sessions

Each run is a **session** you can save and reopen from the Sessions page. Saved sessions restore the
result, the branch/plot state, and (for the atlas) the refinement history. A saved session can also
be drawn behind the current plot as a low-opacity **reference overlay** for before/after comparison.

## Exports

Exports are what-you-see-is-what-you-get — layers, colors, and visibility follow the current View
and Branches state:

- **PNG** — raster, at a chosen size and scale; keeps every cloud point.
- **SVG** — vector; dense clouds are thinned to a vector cap.
- **CSV** — the plotted data as columns.

## Importing custom systems

Beyond the built-in catalog you can import your own system definitions through the Import dialog.
Imported systems are loaded into isolated modules and appear in the System dropdown alongside the
built-ins, with the same analyses, presets, and configuration surface. The import source is
persisted with any session that uses it, so saved sessions reload. See
[Architecture](architecture.md#imported-systems) for how imports are isolated.
