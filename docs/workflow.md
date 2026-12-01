# Using the workbench

The main page has three columns: the **Configure** panel on the left, the plot in the middle and the
**Inspect** panel on the right. A header above them holds the system and analysis menus and the Run
button; a status strip below the plot reports point counts, timing and the server connection. The
navigation rail on the far left switches between the workbench, the system catalog, saved sessions
and settings. `Ctrl/Cmd+K` opens a command palette.

## A first run

1. Choose a **system**. The built-in catalog is on the Systems page with a description and parameter
   notes for each; imported models appear in the same list.
2. Choose an **analysis**. Only analyses the system supports are offered; [Analyses](analyses.md)
   describes each one.
3. Pick a **preset** and press **Apply**, or fill in the Configure panel yourself. Fields are grouped
   by purpose (parameter sweep, parameter plane, continuation numerics, solver and tolerances, and
   so on), advanced fields stay folded until opened, and every field has a `?` tooltip. Invalid
   values are flagged before the run starts.
4. Press **Run** or `Ctrl/Cmd+Enter`. **Stop** cancels the run, and the log shows progress while it
   runs.

Applying a preset replaces the current field values.

## Refining an atlas

The branch atlas can be improved step by step without starting over:

- **Select** a region on the plot with the box tool, or pick a branch or gap in the Inspect panel.
- **Preview** a recomputation over that region. It is drawn over the current result without replacing it.
- **Apply** the preview to merge it into the result, or **discard** it.

Applied steps are kept in the History tab, and any earlier state can be restored. Other analyses
produce a single result per run.

## Follow-up analyses

Buttons above the plot set up a related analysis from the current result. Each one fills in the
Configure panel with matching settings and waits for you to press Run; the new session keeps a
link back to its source.

| From | Button | Sets up |
| --- | --- | --- |
| Continuation | ↑ Promote to atlas | A branch atlas over the same interval and periods |
| Continuation or atlas | ⟿ Measure basin reach | [Basin reachability](analyses.md#basin-reachability) of the branches |
| One-parameter result | ✓ Certify this region | A [robust-chaos certificate](analyses.md#robust-chaos-certificate) over the visible interval |
| Two-parameter map or basins | ⌖ Re-run at zoom | The same map over the zoomed window at full resolution |
| Bifurcation map | ⧉ Refine visible region | An adaptive map over the zoomed window |
| Bifurcation map | Slice tab | A one-parameter slice along a row or column |
| Bifurcation map | ✓ Certify regions | [Robust-chaos regions](analyses.md#robust-chaos-regions) on the plane |
| Bifurcation map | ⤳ Propagate tolerances | A [tolerance regime map](analyses.md#tolerance-regime-map) |
| Bifurcation map | ⇄ Compare measured modes | A comparison with uploaded measurements |
| Robust-chaos regions | ⇄ Accept hardware route | A check of a measured route against the certificate |
| Phase portrait | ◎ Find periodic orbits here | A periodic-skeleton search at the same parameter point |
| Collocation | ⤴ Continue connecting orbit | A [homoclinic locus](analyses.md#homoclinic-locus) |
| Collocation | ⊙ Mark source cycle, then ⟿ Connect marked cycle | A cycle-to-cycle connection between two orbits |

A back button (◂) on the derived session returns to its source.

## The Inspect panel

- **View**: axes and plotted properties, colouring, layer switches (branches, stability, point cloud,
  bifurcation points, atlas windows and gaps), styling, title and axis labels, and colour ranges for
  Lyapunov plots.
- **Branches**: a filterable table of the continued branches and their special points, including
  normal-form coefficients and border collisions where they apply.
- **Refine**: the atlas refinement loop.
- **Slice**: a one-parameter slice through a bifurcation map.
- **History**: the snapshots of the session and a log of what was run.

## Sessions

Every run is a session. Save it under a name on the Sessions page (or with *Save session…* in the
command palette) and reopen it from the same page;
a saved session restores the result, the view settings and, for an atlas, the refinement history.
A saved session can also be drawn faintly behind the current plot as a reference for before-and-after
comparisons.

## Exporting figures and data

Export uses the current view: the visible layers, colours and labels are what you get.

- **PNG**: raster at a chosen size and scale.
- **SVG**: vector.
- **CSV**: the plotted data as columns, including per-branch properties.

Exports are computed from the full stored result, so the thinning used on screen for large point
clouds and adaptive maps does not apply. SVG point clouds are capped at 80,000 points.

## Importing your own model

The **Import** dialog accepts a model in three ways:

- **Upload** a Julia file that defines a constructor returning a DynamicsKit system, optionally with
  a `model.json` manifest that gives a display name, parameter notes, supported analyses, default
  settings and presets. Files can be dropped onto the dialog.
- **Path on the server**: point at a folder of such models on the machine running the workbench.
- **Switching circuit**: start from an editable template that builds a current-mode buck converter
  from a circuit description, then adapt it to your own converter.

[`examples/border_collision_demo`](../examples/border_collision_demo) is a complete small example
with both files. Imported models load into a separate module, appear in the system menu next to the
built-in ones, and are reloaded automatically when a session that uses them is reopened. An imported
model is ordinary Julia code that runs with your permissions, so import only code you trust.

## Settings

The Settings page holds the appearance options (theme, density, reduced motion), the default
compute backend (CPU or an available GPU) and the result cache, where you can see its size and clear
it.
