# DynamicsKitWorkbench.jl

A browser **workbench** for interactive bifurcation analysis, built on
[`DynamicsKit.jl`](https://github.com/victor-ci/DynamicsKit.jl). A Julia HTTP server pairs with a
framework-free TypeScript single-page app to drive the **atlas → select → preview → apply**
refinement loop over the same analyses DynamicsKit exposes — brute-force sweeps, basins, 2-D
parameter maps, Lyapunov fields, power spectra, continuation, and the continuation atlas.

This is an **application**, not a library: it depends on `DynamicsKit` for all the science and adds
session orchestration, result caching, payload assembly, and the UI on top.

## Run it

```sh
julia --threads auto,2 --project=. examples/workbench.jl
```

Default bind: `127.0.0.1:9384`. The `--threads auto,2` form keeps an interactive thread free so the
**Stop** button can abort an in-flight run while the worker pool is saturated.

Runtime artifacts default to `var/`: `var/output/logs/` and `var/output/results/`, and the
content-addressed caches under `var/cache/{grids,sweeps,skeletons}/`. Logs are timestamp-prefixed
event records; results and caches are content-addressed (the filename hash is the cache key — a
re-run with the same config reuses the same file). Override the locations with
`BIFURCATIONEXPLORER_WORKBENCH_VAR_DIR` (and the matching `_RESULT_DIR` / `_LOG_DIR` /
`_GRID_CACHE_DIR` / `_SWEEP_CACHE_DIR` / `_SKELETON_CACHE_DIR`).

## Develop

The server serves `src/assets/app.js`, but the **source of truth is `src/frontend/app.ts`**. After
editing TypeScript, rebuild the bundle or the browser keeps running stale code.

```sh
# Julia
julia --project=. -e 'using Pkg; Pkg.test()'                    # full suite
JULIA_NUM_THREADS=4 julia --project=. -e 'using Pkg; Pkg.test(test_args=["workbench"])'

# Frontend (TypeScript)
npm install
npm run verify:ui      # tsc + eslint + vitest + esbuild bundle (the gate)
npm run build:ui       # rebuild src/assets/app.js from src/frontend/app.ts
```

Focused Julia test targets: `quality`, `workbench`, `workbench-catalog`, `workbench-cache`,
`workbench-preview`, `workbench-sessions`, `workbench-runner`, `workbench-slow`.

### Local DynamicsKit co-development

The committed environment intentionally pins `DynamicsKit` to a release tag in `Project.toml` and
`Manifest.toml` so CI and consumers get a reproducible dependency graph. Do not replace that pin with
a local `path` entry for day-to-day development.

Use the local overlay script instead:

```sh
./use-local-dynamicskit.sh ../DynamicsKit.jl
julia --project=.dev/dynamicskit-local -e 'using DynamicsKitWorkbench'
JULIA_NUM_THREADS=4 julia --project=.dev/dynamicskit-local -e 'using Pkg; Pkg.test("DynamicsKitWorkbench"; test_args=["workbench"])'
julia --threads auto,2 --project=.dev/dynamicskit-local examples/workbench.jl
```

The script writes `.dev/dynamicskit-local/`, which is ignored by git, and makes both
`DynamicsKitWorkbench` and `DynamicsKit` path dependencies in that local environment. This avoids the
`Pkg.develop(path=...)` conflict with the active project's `[sources]` URL pin and avoids dirtying the
tracked manifest.

When a library change is ready to publish, tag/release `DynamicsKit` first, then update this app's
committed pin:

```sh
./use-pinned-dynamicskit.sh v0.1.3
```

## Layout

```
src/
├── DynamicsKitWorkbench.jl   # module entry: deps, _WORKBENCH_SRC_DIR, includes, exports launch_workbench
├── server/                   # the Julia backend, decomposed into focused files (included in
│   │                         #   definition order — the module is concatenated top-to-bottom):
│   ├── dynamicskit_api.jl    #   boundary: binds legacy underscore names to DynamicsKit's public API
│   ├── coercion.jl  workbench_internals.jl          # workbench-owned helper copies
│   ├── sessions.jl  progress.jl  schema.jl  catalog.jl  fingerprint.jl  cache.jl
│   ├── runtime.jl  payload.jl  export_backend.jl  refinement.jl  skeleton_suggest.jl
│   └── runner.jl  serialization.jl  routes.jl       # routes.jl exports launch_workbench
├── frontend/                 # app.ts (canonical) + extracted, unit-tested helper modules + __tests__/
└── assets/                   # index.html, style.css, built app.js
```

## Related repositories

- [`DynamicsKit.jl`](https://github.com/victor-ci/DynamicsKit.jl) — the analysis library this
  workbench depends on (the only first-party dependency).

Requires Julia 1.11+ and Node 20+.
