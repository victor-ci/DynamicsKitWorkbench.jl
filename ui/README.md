# DynamicsKit Workbench UI

React + Vite + TypeScript frontend for the workbench. The Julia server
serves the **built** app verbatim from `src/assets`; this directory is the
source. Routing is hash-based, so the bundle needs no history fallback.

## Development

```sh
# terminal 1 — the Julia server (provides /api and live data)
julia --threads auto,2 --project=. examples/workbench.jl

# terminal 2 — this app, with live reload
cd ui
npm install
npm run dev        # http://localhost:5173, proxies /api → 127.0.0.1:9384
```

Without the Julia server the shell runs in offline mode (status chip shows
"Server offline" and retries every 10 s).

## Build & verify

```sh
npm run check      # type-check
npm test           # vitest unit suite
npm run build      # type-check + build to ../src/assets (what the server serves)
```

**After changing code here, rebuild** (`npm run build:ui` at the repo root)
or the server keeps serving the previous build — the dev server on :5173 is
the live-reload loop, the built app is what everyone else runs. CI fails if
the committed `src/assets` build is stale (`npm run verify:ui:ci`).

## Layout

- `src/api/` — typed client for the server's `/api` contract
- `src/schema/` — option-schema interpretation (defaults, applicability,
  parsing/validation), section grouping
- `src/plot/` — pure figure building for every plot kind (Plotly ships from
  npm as a lazy chunk; no CDN)
- `src/store/` — zustand stores, one per concern
- `src/components/`, `src/pages/` — the shell, Configure panel, inspector
  tabs, and nav-rail pages
- `src/theme/tokens.css` + `src/styles/shell.css` — the design tokens and
  app styles; components use the CSS variables, never raw colors

Pure logic gets its own module with a Vitest file under `__tests__/`.

## Feature status

| Feature | Status |
|---|---|
| Robust-chaos certificate | Derived-only; staged from completed 1D sessions via "✓ Certify this region" chip |
| Certificate evidence views | Instant Certificate/Lyapunov/Atlas/Basins switching over retained evidence; reruns stay explicit |
| Certificate source navigation | "◂ Back to \<source\>" chip when provenance is present |
| Configure orientation note | Shown above schema sections when a derived cert is staged |
| Map normal forms | Fold/flip/NS coefficients enrich continuation and atlas marker hover plus the Branches table |
| Partial continuation | Successful periods remain visible; skipped candidates and unresolved periods are reported in Branches |
| Border-collision bifurcations | Automatic for discrete-map systems with switching events; a distinct hexagram marker + hover (event, period, parameter, Feigin scenario/status, companion cycle, conservative inference) and a bounded "Border collisions" table in Branches; non-ok statuses stay visible as open/muted markers, never implying chaos or robust chaos |
| Basin reachability | Derived-only; staged from completed continuation/atlas via "⟿ Measure basin reach"; render-only matched-fraction line plot + Branches-tab seven-category census; periodicity-only (statusEvidence always false); seed-grid dims + census counts in the status strip |
| Tolerance regime map | Derived-only; staged from completed bifurcation_map via "⤳ Propagate tolerances"; render-only switchable heatmap over six distinct layers (unknown vs out-of-domain kept separate) with a View-tab layer selector; finite classified-map surrogate estimate; nSamples/nEffective, mean entropy, Wilson nominal-probability CI in the status strip |
| Regime-boundary margins | Lazy read-only view on the same bifurcation_map session (GET /api/runs/:id/regime-boundary; no new session/cache); loaded from the View tab with mode (Euclidean / A / B axis), edge-policy, and "is a regime" toggles; special-float wire decode blanks Inf/NaN cells and annotates edge-censored lower bounds (≥); nValid/nBoundary/nEdgeCensored + min/median margin in the status strip |
| Switching circuit starter | Third tab in the Import modal; editable Julia source pre-filled with a current-mode controlled buck converter (AffineModeSpec, SwitchingCircuitDescription, switching_map, SwitchingEvent, algebraic state/parameter-dependent switch time, generator-clamped duration); uploaded with a generated model.json carrying physical defaults/docs while the Iref/Ein parameter names are retained (custom parameter sets fall back safely to generic import defaults); source and metadata edits persist after import; constructor/label/description seeded on first tab visit without overwriting user entries; "Create system" / "Creating…" button copy |
| Codim-2 organising points | Automatic enrichment for `engine=:defining_system` codim2_curves sessions; plot markers for six codim-2 point types (Cusp, Generalized flip, Fold–flip, 1:1 resonance, 1:2 resonance, Bautin) with open/muted treatment for unavailable; Branches tab becomes an "Organising points" table (cap 100 with overflow note); Sampled / Interpolated / Unavailable status honestly preserved; point count appended to status strip; no new analysis mode or schema toggle |
| Connecting-orbit locus | DynamicsKit homoclinic projection-BVP continuation, derived from collocation. The collocation session persists one bounded longest-return-time orbit and the contextual toolbar action reuses that exact seed after strict source compatibility checks. View / Branches / History; Branches shows bounded event and test-availability tables. Generalized result handling covers all connection kinds. |
| Adaptive operating map | `mapSamplingMode: uniform|adaptive` enum in the bifurcation_map Configure panel (Parameter plane section). Adaptive uses the A/B steps as an initial coarse grid, then recursively refines cells at regime boundaries. Four adaptive-only config fields (`mapAdaptiveTotalBudget`, `mapAdaptiveMaxDepth`, `mapAdaptiveMinConfidence`, `mapAdaptiveConfidenceDelta`) appear under schema `dependsOn`. Frontend renders `kind: "adaptiveHeatmap"` with true leaf-cell polygons (one trace per regime category, null-separated), regime-boundary lines, and optional coarse-grid overlay; never interpolates unsampled cells. View-tab toggles: leaf cells / regime boundaries / initial grid. **Boundary segments**: numeric control in the View tab (below the toggle, default 20,000) shows rendered / total counts; changing it fetches GET `/api/runs/:id/adaptive-view?boundaryLimit=N` (race-safe, no analysis rerun); values above the full count clamp to full count. Status strip: budget used/total, coarse/refinement counts, leaf/segment counts, depth, budget-exhausted / uninspected warnings. `⧉ Refine visible region` context chip on completed bifurcation-map sessions when both axes are zoomed to a strict sub-range — stages adaptive run with visible bounds, conservative budget, fixed seed mode; never auto-runs. Coarse `BifurcationMapResult` preserved in the session for tolerance map / regime-boundary / codim-2 downstream analyses. Category table carries semantic labels ("Period N", "Unknown / unresolved", "Aperiodic / high-period", "Diverged", "Insufficient crossings", "Integration failed", "Invalid state") and `statusCategory` string; colorbar title is "Classification". |
| Measured mode comparison | Same-session view on completed bifurcation maps via “⇄ Compare measured modes.” Uploads a strict CSV (`parameter`, `mode`, optional positive `weight`), selects the map cross-section, and optionally applies an affine measured-coordinate transform. The two-band plot marks matched/mismatched/unresolved/out-of-coverage observations and matched/missing/additional transitions; View shows distinct agreement, coverage, overall, and transition-F1 scores plus a bounded transition table. Native Plotly PNG download remains available in the plot modebar. “◂ Operating map” and “Update comparison” preserve context. The library-owned alignment persists with saved sessions; periodicity-only map evidence keeps period zero unresolved. |
| Full-resolution export | PNG, SVG, and CSV exports are full-resolution and bypass all display decimation. ExportModal fetches GET `/api/runs/:id/export-plot` (race-safe, keyed by session id) on open; the server calls `_plot_payload(session; for_export=true)` which disables adaptive boundary caps. Browser PNG/SVG/CSV build from that full-res payload. Preview in the modal remains display-LOD with an explicit note. Bifurcation-map colorbar: "Classification" title; period-0 tick is "Unresolved / high-period" (never "0 / chaotic"); period N ticks are "Period N". Uniform and adaptive maps share this labeling. |
| Atlas display pipeline | Initial atlas responses carry a cloud manifest rather than the full brute-force cloud. GET `/api/runs/:id/cloud` returns a deterministic viewport/property sample bounded by the View-tab cloud-detail target; zoom and property changes abort stale requests and fetch fresh detail. Branch diagnostics are serialized once per branch, and continuous branch-phase preparation runs concurrently. Exact diagnostics, map special points, and normal forms default to background enrichment with honest status; "Before display" and "Off" remain advanced choices. PNG/CSV export continues to fetch the complete stored result and is independent of display detail. |
| Chaos source design (`chaos_design`) | Standalone picker; one design variable; non-Plotly report surface — ✅ |
| Lyapunov field variational estimator | Continuous `lyapunov_field` defaults to the variational (flow-time-normalized) transverse estimator; GPU-eligible for built-ins. Advanced Configure exposes `mapLyapunovMethod` (auto / variational / two-trajectory screen) scoped to continuous systems only when supported by the loaded DynamicsKit version. Resolved method, normalization, and actual compute backend surface in the status strip for standalone Lyapunov fields (human labels, never snake_case). Discrete maps and the combined bifurcation-map Lyapunov layer are not affected (two-trajectory only). Explicit GPU + two-trajectory on continuous systems produces a clear library error. |
