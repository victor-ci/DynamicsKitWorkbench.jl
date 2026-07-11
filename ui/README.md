# DynamicsKit Workbench UI (rewrite)

React + Vite + TypeScript workbench frontend. Built to parity with the
retired legacy app against the **same** `/api` contract; since the
swap-over the Julia server serves this app's build from `src/assets`.

## Development

```sh
# terminal 1 — the Julia server (provides /api and live data)
julia --threads auto,2 --project=. examples/workbench.jl

# terminal 2 — this app
cd ui
npm install
npm run dev        # http://localhost:5173, proxies /api → 127.0.0.1:9384
```

Without the Julia server the shell runs in offline mode (status chip shows
"Server offline" and retries every 10 s).

`npm run check` type-checks; `npm run build` type-checks and bundles to
`ui/dist/` (routing is hash-based, so the bundle can later be served by the
Julia server without an SPA history fallback).

## Status: shell + configure + runner + plot + view-controls + branches + refine phase

Done: nav rail + pages (Workbench / Systems / Sessions / Settings), top bar
with context chips + server status, collapsible Configure/Inspect panels with
the settled collapse-button and scrollbar conventions, tabbed inspector shell,
command palette (⌘K), theme (system/dark/light) + density + reduced-motion
settings, typed API client for `/api/health`, `/api/analyses`, `/api/systems`,
Systems catalog page rendering live data.

Configure panel: fully schema-driven from the server's `optionSchema` (152
descriptors) — sections grouped by descriptor `group`, filtered by
`appliesTo`/`systemKinds`/`dependsOn`, kind-aware defaults, per-section
Advanced folds, model options (constructorOptions) and model parameter grid,
param-driven selects and linked-parameter chips, commit-validated inputs,
working preset application, and live settings search. The schema
interpretation logic (`src/schema/`) is ported unchanged from the legacy
frontend and covered by the ported vitest suite (`npm test`).

Runner: POST /api/runs with the legacy payload shape (applicable options only;
the server merges the rest), pre-run validation ported from
run-validation-utils plus the cross-field rules (ranges, transient <
iterations, distinct map parameters, spectrum dt), 5s progress polling of the
phase-tagged log tail, abort via /api/runs/abort with the
stopping-until-checkpoint state machine, cache-hit reporting, an activity log
in the History tab, and the session summary surfaced until plot rendering
ports.

Plot surface: Plotly (npm, lazy-loaded as its own chunk) renders every plot
kind from the session payload — overlay (brute-force cloud + NaN-coalesced
branch groups + special-point markers + preview snapshots), scatter, period/
Lyapunov heatmaps with the discrete colorscale and codim-2 curve overlays,
2D/3D phase portraits with time coloring and Poincaré crossings, and paired
time/FFT spectrum panes. The columnar trace decoding (`traceColumns` +
1-based `columnIndices`), decimation, color palettes, and heatmap-view logic
are ported unchanged from the legacy frontend with their tests. Zoom/pan
persists across re-renders per session (`uirevision`), the figure re-themes
live on light/dark switches, and dense clouds are sampled to a 150k cap
(viewport LOD ports with the View-tab phase).

View tab: live plot controls wired through the figure builder — X/Y property
switching against the payload's availableProperties (with safe fallback when
a choice doesn't apply to the current plot), color-by period/stability/branch
for overlays, layer toggles (cloud, current, preview, stable/unstable), log
axes (mapped to the FFT pane for spectra), heatmap view switching
(period/Lyapunov/zero-contour when a Lyapunov layer exists), point size, line
width, cloud opacity, legend toggle, and reset. Defaults mirror the legacy
resetPlotControlState.

Branches tab: per-branch table from the snapshot's branch summaries (period,
stability roll-up, point counts, generation/preview chips) with eye toggles,
show/hide all, isolation that keeps a branch plus its refinement descendants
(the legacy branchFamilyIds semantics via parentBranchId), period filter
chips, and row-hover highlighting of the branch in the plot. Visibility
state resets on new sessions and prunes on same-session snapshot updates.

Refine tab: the stage → preview → apply/discard workflow for atlas sessions.
Selection modes (zoom/box/range/click) switch the plot's drag interaction and
capture Plotly select/click events through the ported selection-utils; a
manual interval entry and Escape-to-clear round out staging. The staged
region renders as a dashed rectangle on the plot (paper-pinned when y is
unbounded). Preview posts the legacy payload (selection, periods,
autoFactor/factor, discoverMissingPeriods, extendExistingOnly, optional
Newton overrides) to /api/runs/:id/preview, rehydrates the omitted current
snapshot from the held session, and renders preview branches at full opacity
over the muted current layer; apply/discard resolve the preview and clear
the selection.

History tab: snapshot list (current pinned with accent styling; older
snapshots newest-first with time and branch counts) with hover-revealed
Restore via POST /api/runs/:id/restore — restoring swaps the snapshots so
you can flip back and forth — above the live run tail and the tone-colored
activity log.

Export modal: WYSIWYG — layers, colors, and visibility come from the current
View/Branches state; the modal carries only output concerns: PNG/SVG, size
presets or custom dimensions, pixel density (PNG), theme (match app / light /
dark), transparent or solid background, one base font size, and an optional
title. The live preview lays the figure out at the real export dimensions and
rasterizes at a fractional scale, so fonts and margins preview true — built
from the already-decimated on-screen traces, never a second full render.
Heatmap PNGs offer "Render on server (full grid)" (default on) through
POST /api/runs/:id/export; SVG thins dense clouds to 80k points; a Data (CSV)
button exports per-trace x/y rows (x,y,z for heatmaps).

Sessions: named saves land in the server's session directory
(`var/output/sessions`, overridable via
`BIFURCATIONEXPLORER_WORKBENCH_SESSION_DIR`) with a JSON sidecar so the new
`GET /api/sessions` endpoint lists them without opening JLD2 files. The
Sessions page saves the active session by name (persisting the plot-control
state in uiState), lists saved sessions with system/analysis/snapshot/size
metadata, loads one back into the workbench (restoring catalog selection,
the Configure panel's run config, and plot controls), deletes with a
two-click confirm (server-side confined to the session directory), and still
loads arbitrary .jld2 paths for parity.

Cache: Settings → Result cache shows live usage from the new
`GET /api/cache/stats` (files and bytes per cache type — results, skeletons,
grids, sweeps — with a stacked meter), clears matching artifacts using the
same payload a run would send, and clears everything behind a two-click
confirm.

Cloud LOD: dense brute-force clouds render under viewport level-of-detail —
the full cloud stays in memory, and the points inside the current axis window
are sampled to a detail target (default 50k, adjustable in the View tab) in
two passes: coverage (one representative per occupied grid cell, so populated
regions can't vanish or alias) then density fill. Zoom/pan resamples
(debounced 120ms) via a surgical restyle of just the cloud trace, so zooming
into a chaotic band reveals every point there; the subtitle live-reports
rendered/total. Marker size adapts to rendered density. Raster exports keep
every point; SVG keeps the 80k vector cap.

Import: the system-import modal ports the path-based contract — the Julia
server reads a .jl source (with constructor name/label/description/kwargs),
a model.json manifest, or a catalog directory from its own filesystem via
POST /api/systems/import. Success refreshes the catalog and selects the
imported system; per-file errors render inline in the modal. Reachable from
the Systems page and the command palette.

Input validation: a field whose text fails to parse keeps its persistent
explanation under the field until a valid value commits (the store keeps
the previous value meanwhile), and any invalid field makes Run inaccessible
— header button disabled with a tooltip, palette/footer path blocked with
the messages listed. The Periods field accepts range shorthand: 1-16,
1 - 16, or mixes like 1-4, 6, 8, 10-12 expand to the explicit list on
commit. Run requests omit unset optional keys entirely (legacy parity) —
the server distinguishes a missing key from an explicit null, e.g. a null
atlasTimeBudget coerces to a zero-second budget that silently truncates
atlas recovery.

Plot chrome follows the approved wireframe: the toolbar subtitle stays
descriptive (snapshot, coverage, view) while point/cell counts, LOD state,
and decimation notes live in the bottom status strip alongside run timing
and server status.

Reference overlay: a compatible saved session (same system, branch-producing
analysis) renders behind the current overlay or brute-force plot at low
opacity with "· reference" legend entries — selected from the View tab's
Reference overlay control, fed by the sessions listing (replacing the legacy
in-memory session archive). Compatibility is the ported
canOverlayArchivedSession matrix, restricted to candidates that actually
carry branches.

Slice drill-down: 2D-map sessions turn the Refine tab into a Slice tab —
click the map to place the slice (a dashed guide line tracks it), pick the
sweep orientation (labeled with the real parameter names), and the periods
read along the sliced grid row/column show as chips and are auto-seeded into
the target run (periods, atlas max period, sweep resolution — the ported
slice-utils projection). One button stages and runs brute force /
continuation / atlas with the map's parameters pinned; the finished run
carries a back-to-map chip in the toolbar, and the map keeps a forward chip
back to the slice.

Atlas insights: atlas sessions draw their window/gap intervals as tinted
bands behind the plot (green once recovered, red-dotted for gaps) with the
seed-point diamonds behind a View-tab toggle, and the Refine tab carries the
coverage summary plus windows/gaps tables — "Select interval" stages a
window's or gap's range as the refinement selection for a manual pass. The
skeleton-parameter fields (continuation and standalone skeleton) carry an
"Auto-suggest from period scan" action that fills them from
POST /api/suggestions/skeleton-params.

Period labels: on overlays colored by anything other than period, a View-tab
toggle anchors one P-label per period to that period's branch — the
alternative to the period legend. Dragging the label text moves its
persisted offset; dragging the anchor snaps on release to the nearest
branch point of the same period, so a label can move between forks of its
own period but never onto a wrong-period branch. Label text is editable in
place (clearing restores the default), and a per-period +/− stepper adds
extra labels of the same period for coexisting branch groups — a new label
starts on the same-period branch farthest from the existing ones.

Lyapunov display: Lyapunov heatmap views carry a Color range control —
Auto (default) clamps the diverging colorscale to a robust 98th-percentile
of |λ| so outlier cells can't wash out the zero-crossing structure, Full is
the symmetric ±|λ|max, and Custom pre-fills editable bounds with the range
currently in effect. A "Blank columns left of x" field masks a parameter
region out of the view; the active clamp and mask are reported in the
status strip.

Stability styling: while Color by = Stability, the View tab's Style section
adds Stable/Unstable line color and line style controls (persisted with the
plot controls, WYSIWYG into exports), replacing the legacy per-plot
stability styling override. In other color modes the fixed encoding stays.

Upload import: the import modal defaults to an Upload tab — drop or browse
.jl sources (a lone source takes the constructor fields; a model.jl +
model.json pair describes itself) and they land in the server's confined
uploads directory via POST /api/systems/import-upload before running
through the same import machinery. The path form stays as the second tab
for manifests and catalog directories on the server's filesystem.

Plot labels: every plot's title and axis text is editable — the View tab's
Labels group holds per-session overrides (empty fields keep the payload
defaults), and axis labels are also click-to-edit directly on the plot.
The custom title shows in the plot toolbar and seeds the export modal's
title; overrides are keyed to their session (stale text never leaks onto
another run) and restore with saved sessions.

⌘⏎ / Ctrl+Enter runs the analysis
from anywhere; a "✕ Clear session" chip (two-click confirm) lives in the
plot toolbar; Settings → Compute defaults holds the threaded default with
the per-run override under Solver & compute → Advanced; a "Bifurcation
points" layer toggle hides the fold/PD/Hopf markers and their legend;
schema labels dropped their section-redundant prefixes; the Branches table
windows its rows past 120 branches; and overlay CSV exports carry period /
stability / branch / generation / source / layer columns.


**Swap-over: done.** `npm run build` outputs straight to `src/assets`
(Vite `outDir`), which the Julia server serves verbatim — index.html and
favicon at the root, hashed bundles under `assets/`. The legacy
`src/frontend` app and its root-level tooling are retired; this app is
the workbench frontend. After changing `ui/` code, rebuild
(`npm run build:ui` at the repo root) or the served app stays stale — the
:5173 dev server remains the live-reload loop.


