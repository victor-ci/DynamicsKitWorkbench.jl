# Development

Requires Julia 1.11+ and Node 20+.

## Backend (Julia)

```sh
./test-pinned.sh                    # full suite against the committed DynamicsKit pin (incl. Aqua)
./test-pinned.sh workbench          # a focused target
```

Focused test targets: `quality`, `workbench`, `workbench-catalog`, `workbench-cache`,
`workbench-preview`, `workbench-sessions`, `workbench-runner`, `workbench-slow`. Several
preview/atlas assertions are thread-gated — rerun with `JULIA_NUM_THREADS=4` when touching preview
discovery or atlas concurrency. `workbench-slow` is not in the default suite.

## Frontend (React + Vite + TypeScript)

The server serves the **built** frontend from `src/assets`; the source of truth is the app in
`ui/`. After editing `ui/` code, rebuild — otherwise the served app runs stale code. The dev server
on `:5173` proxies `/api` to a running backend and is the live-reload loop.

```sh
npm --prefix ui install
npm run dev:ui         # dev server on :5173 (proxies /api to :9384)
npm run verify:ui      # typecheck + vitest + build — the gate
npm run build:ui       # rebuild src/assets from ui/
npm run verify:ui:ci   # verify:ui and fail if the committed src/assets build is stale
```

Pure plot and schema logic lives in small, tested modules under `ui/src/plot` and `ui/src/schema`
with Vitest suites in `__tests__/`.

## Local DynamicsKit co-development

`DynamicsKit` is a registered package in the Julia General registry, so the committed environment
depends on it normally — `[compat]` in `Project.toml` and an exact version in the committed
`Manifest.toml` (the manifest is committed, application-style, for a reproducible dependency graph).
No git auth or deploy key is needed. **Do not** replace the dependency with a local `path` entry for
day-to-day work — a quality test guards against it.

For live cross-repo development use the ignored overlay environment:

```sh
./use-local-dynamicskit.sh ../DynamicsKit.jl
./test-local-dynamicskit.sh workbench-catalog
./run-local-dynamicskit.sh
./run-local-dynamicskit.sh --threads 4,1
```

`use-local-dynamicskit.sh` writes `.dev/dynamicskit-local/` (override with
`DYNAMICS_KIT_WORKBENCH_LOCAL_ENV`), which git ignores. It seeds the overlay from the committed
manifest, includes the workbench's direct deps and (promoted) test extras, and points both
`DynamicsKitWorkbench` and `DynamicsKit` at local checkout paths.

Use `./test-local-dynamicskit.sh <target>`, **not** `Pkg.test("DynamicsKitWorkbench")`, for local
library co-development: `Pkg.test` builds the package test environment from the committed project and
can silently exercise the committed registry version instead of your checkout. The local wrapper
verifies `pathof(DynamicsKit)` before directly including `test/runtests.jl`. Both run wrappers default
to `--threads auto,2`; pass `--threads THREADS` to override.

## Bumping the DynamicsKit dependency

`DynamicsKit` is consumed from the General registry. To move the workbench to a newly released
version, pin the committed `Manifest.toml` to it (bump `[compat]` in `Project.toml` first only if the
new version crosses the current bound), then test against the pinned graph and commit both files:

```sh
./use-pinned-dynamicskit.sh 0.2.0        # updates Manifest.toml to the registered version
./test-pinned.sh                         # full suite against the committed pin
```

## Releasing the workbench

Cutting a workbench release is a `version` bump in `Project.toml` plus a git tag. If the workbench
tests depend on a DynamicsKit version newer than the committed manifest, bump the dependency first
(above) — do not rely on a local checkout to prove the committed app environment.

## Conventions

- New backend code goes under `src/server/`; the module concatenates those files in include order,
  so keep each definition with its docstring and insert new includes at the right point.
- The workbench uses DynamicsKit's public API only. If a new library symbol is needed, promote it to
  a documented DynamicsKit public symbol and bind it in the boundary file rather than reaching into
  library internals.
- Library-owned capabilities (analysis logic, numerics, result types and their serialization,
  plotting trace generation, system construction) belong in DynamicsKit, not here.
- Every behavior change should carry focused regression coverage at the right layer — Vitest for
  frontend helpers and UI logic, Julia tests for backend, session, schema, and runtime behavior.
