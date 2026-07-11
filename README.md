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
./run-pinned.sh
./run-pinned.sh --threads 10
```

Default bind: `127.0.0.1:9384`. The wrapper uses `--threads auto,2`, which keeps an interactive thread free so the
**Stop** button can abort an in-flight run while the worker pool is saturated.

Runtime artifacts default to `var/`: `var/output/logs/` and `var/output/results/`, and the
content-addressed caches under `var/cache/{grids,sweeps,skeletons}/`. Logs are timestamp-prefixed
event records; results and caches are content-addressed (the filename hash is the cache key — a
re-run with the same config reuses the same file). Override the locations with
`BIFURCATIONEXPLORER_WORKBENCH_VAR_DIR` (and the matching `_RESULT_DIR` / `_LOG_DIR` /
`_GRID_CACHE_DIR` / `_SWEEP_CACHE_DIR` / `_SKELETON_CACHE_DIR`).

## Develop

The server serves the **built** frontend from `src/assets`; the source of truth is the React app
in `ui/`. After editing `ui/` code, rebuild or the served app keeps running stale code (the `ui/`
dev server on :5173, proxying `/api`, is the live-reload loop).

```sh
# Julia
./test-pinned.sh                    # full suite against the committed DynamicsKit pin
./test-pinned.sh workbench          # focused target against the committed DynamicsKit pin

# Frontend (React + Vite + TypeScript, in ui/)
npm --prefix ui install
npm run verify:ui      # ui typecheck + vitest + build (the gate)
npm run build:ui       # rebuild src/assets from ui/
npm run dev:ui         # dev server on :5173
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
./test-local-dynamicskit.sh workbench-catalog
./run-local-dynamicskit.sh
./run-local-dynamicskit.sh --threads 4,1
```

The script writes `.dev/dynamicskit-local/` (override with
`DYNAMICS_KIT_WORKBENCH_LOCAL_ENV`), which is ignored by git, seeds it from the committed manifest,
includes the workbench's direct deps and test extras, and makes both `DynamicsKitWorkbench` and
`DynamicsKit` path dependencies. Use `./test-local-dynamicskit.sh`, not
`Pkg.test("DynamicsKitWorkbench")`, for local library co-development: `Pkg.test` creates the package
test environment from the package project and can silently re-use the committed `[sources]` tag. The
local test wrapper verifies `pathof(DynamicsKit)` before directly including `test/runtests.jl`.
The run wrappers default to Julia `--threads auto,2`; pass `--threads THREADS` to override that for a
launch.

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
└── assets/                   # GENERATED: the built ui/ app (index.html + hashed bundles), served verbatim
```

The frontend source lives in `ui/` (React + Vite + TypeScript; see `ui/README.md`).

## Related repositories

- [`DynamicsKit.jl`](https://github.com/victor-ci/DynamicsKit.jl) — the analysis library this
  workbench depends on (the only first-party dependency).

Requires Julia 1.11+ and Node 20+.
