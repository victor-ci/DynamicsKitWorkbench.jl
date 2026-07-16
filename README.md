# DynamicsKitWorkbench.jl

A browser **workbench** for interactive bifurcation analysis, built on
[`DynamicsKit.jl`](https://github.com/victor-ci/DynamicsKit.jl). A Julia HTTP server pairs with a
React single-page app to run the same analyses DynamicsKit exposes — brute-force sweeps, basins,
two-parameter maps, Lyapunov fields and spectra, power spectra, periodic-orbit continuation
(shooting and collocation), codimension-2 loci, and the continuation atlas — and to drive the
**atlas → select → preview → apply** refinement loop over them.

This is an **application**, not a library: it depends on `DynamicsKit` for all the science and adds
session orchestration, result caching, payload assembly, and the UI on top.

## Run it

```sh
./run-pinned.sh
./run-pinned.sh --threads 10
```

Default bind: `127.0.0.1:9384` (override with `BIFURCATION_EXPLORER_HOST` / `_PORT`;
`BIFURCATION_EXPLORER_OPEN_BROWSER=false` skips opening a browser). The wrapper uses
`--threads auto,2`, keeping an interactive thread free so the **Stop** button can abort an in-flight
run while the worker pool is saturated.

Runtime artifacts default to `var/`: `var/output/logs/` and `var/output/results/`, plus
content-addressed caches under `var/cache/{grids,sweeps,skeletons}/`. Logs are timestamp-prefixed
event records; results and caches are content-addressed (the filename hash is the cache key — a
re-run with the same config reuses the same file). Relocate them with
`BIFURCATIONEXPLORER_WORKBENCH_VAR_DIR` (and the matching `_RESULT_DIR` / `_LOG_DIR` /
`_GRID_CACHE_DIR` / `_SWEEP_CACHE_DIR` / `_SKELETON_CACHE_DIR`).

## Documentation

Full documentation lives in [`docs/`](docs/README.md):

- [Analyses](docs/analyses.md) — every analysis, its inputs, and how it renders.
- [Using the workbench](docs/workflow.md) — systems, presets, the atlas refinement loop, sessions,
  exports, custom-system import.
- [Architecture](docs/architecture.md) — client/server split, the DynamicsKit boundary, caching,
  sessions, payload shaping.
- [Development](docs/development.md) — testing, the frontend workflow, local DynamicsKit
  co-development, releasing.

## Develop

The server serves the **built** frontend from `src/assets`; the source of truth is the React app in
`ui/`. After editing `ui/` code, rebuild or the served app keeps running stale code.

```sh
# Backend (Julia) — against the committed DynamicsKit pin
./test-pinned.sh                    # full suite
./test-pinned.sh workbench          # a focused target

# Frontend (React + Vite + TypeScript, in ui/)
npm --prefix ui install
npm run verify:ui      # typecheck + vitest + build — the gate
npm run build:ui       # rebuild src/assets from ui/
npm run dev:ui         # dev server on :5173 (proxies /api)
```

For local `DynamicsKit` co-development (the ignored overlay environment), testing targets, and
releasing, see [docs/development.md](docs/development.md).

## Layout

```
src/
├── DynamicsKitWorkbench.jl   # module entry: deps, includes, exports launch_workbench
├── server/                   # the Julia backend, decomposed into focused files (schema, catalog,
│                             #   runtime, cache, payload, runner, serialization, routes, …),
│                             #   included in definition order
└── assets/                   # GENERATED: the built ui/ app (index.html + hashed bundles)
docs/                         # feature, workflow, architecture, and development documentation
ui/                           # frontend source (React + Vite + TypeScript; see ui/README.md)
```

## Related repositories

- [`DynamicsKit.jl`](https://github.com/victor-ci/DynamicsKit.jl) — the analysis library this
  workbench depends on (the only first-party dependency).

Requires Julia 1.11+ and Node 20+.
