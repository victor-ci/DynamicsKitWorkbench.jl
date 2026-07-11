# DynamicsKit Workbench UI (rewrite)

React + Vite + TypeScript rewrite of the workbench frontend, built to parity
with the legacy `src/frontend` app against the **same** `/api` contract. The
legacy app keeps working (and keeps being served from `src/assets`) until this
one reaches parity; nothing here touches the legacy build pipeline.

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

## Status: shell + configure + runner phase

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

Next phases: Plotly plot surface with the decimated/LOD trace pipeline,
branches/refine/history tabs, sessions, cache, import/export modals.

