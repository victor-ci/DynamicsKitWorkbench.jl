# Development

You need Julia 1.12, and Node.js 20.19+ or 22.12+ for front-end work.

## Repository layout

```
src/DynamicsKitWorkbench.jl   module entry: dependencies, includes, exports launch_workbench
src/server/                   the Julia backend, one file per concern, included in a fixed order
src/assets/                   the built front end (generated from ui/, committed)
ui/                           front-end source: React, TypeScript, Vite
test/                         Julia tests, one file per area
examples/                     launch script and an importable example model
docs/                         this documentation
```

## Julia tests

```sh
./test-pinned.sh                    # full suite, including Aqua quality checks
./test-pinned.sh workbench-catalog  # one target
```

The targets are `quality`, `workbench` (all workbench files), `workbench-catalog`,
`workbench-schema`, `workbench-cache`, `workbench-preview`, `workbench-sessions`,
`workbench-runner`, `workbench-chaos-design`, `workbench-adaptive`, `workbench-bcb`,
`workbench-derived`, `workbench-lyapunov-field` and `workbench-slow`. The slow target runs heavier
preset integrations and is not part of the default suite. Some preview and atlas tests only exercise
their threaded paths with several threads; the script uses four unless `JULIA_NUM_THREADS` says
otherwise.

## Front end

The server returns the built app from `src/assets`. After changing code in `ui/`, rebuild it, or the
server keeps serving the previous build.

```sh
npm --prefix ui install
npm run dev:ui          # dev server on :5173 with live reload, proxying /api to :9384
npm run verify:ui       # type check, Vitest suite and build
npm run build:ui        # rebuild src/assets only
npm run verify:ui:ci    # verify:ui, then fail if the committed src/assets is out of date
```

Run the Julia server alongside the dev server so the app has an API to talk to. Plot construction
and schema handling live in small modules under `ui/src/plot` and `ui/src/schema`, each with a
Vitest file in `__tests__/`. A UI build changes `index.html` and the hashed bundle names together, so
commit the whole `src/assets` directory.

`./dev-workbench.sh` starts the server under Revise, so edits to `src/` take effect without a
restart. It uses the local DynamicsKit overlay described below; add `--pinned` to use the committed
version instead.

## The DynamicsKit dependency

DynamicsKit is registered in the Julia General registry. `Project.toml` gives the compatible range
and the committed `Manifest.toml` fixes the exact version, so every clone and CI run uses the same
dependency graph. To move to a newer release:

```sh
./use-pinned-dynamicskit.sh 0.5.0   # update Manifest.toml to that registered version
./test-pinned.sh
```

If the new version falls outside the `[compat]` range, widen the range in `Project.toml` first, then
commit both files. A quality test fails if `Manifest.toml` points DynamicsKit at a local path.

### Working against a local DynamicsKit checkout

When a change spans both repositories, use the overlay environment, which git ignores:

```sh
./use-local-dynamicskit.sh ../DynamicsKit.jl
./test-local-dynamicskit.sh workbench-catalog
./run-local-dynamicskit.sh
```

`use-local-dynamicskit.sh` writes `.dev/dynamicskit-local/` (or the directory in
`DYNAMICS_KIT_WORKBENCH_LOCAL_ENV`), seeded from the committed manifest, with both the workbench and
DynamicsKit pointing at local checkouts. Run tests in this mode with `test-local-dynamicskit.sh`.
`Pkg.test` would build its own environment from the committed project and could silently test the
registered DynamicsKit release; the script instead checks `pathof(DynamicsKit)` and includes
`test/runtests.jl` directly.

## Conventions

- New backend code goes in `src/server/`. The files are included in definition order, so add a new
  file's `include` at the point where its dependencies are already defined.
- Call DynamicsKit only through its public API. If the server needs a new library function, make it
  public in DynamicsKit first and bind it in `src/server/dynamicskit_api.jl`.
- General analysis code belongs in DynamicsKit, where scripts can use it as well.
- Cover each behaviour change with a test at the right level: Vitest for front-end logic, Julia
  tests for the server, sessions, schema and runtime.

## Releases

`main` is the development branch. Users install a release: the README's quick start checks out the
latest tag, and every tag is a commit that passed the CI suite with its committed `Manifest.toml`.

Releases are cut from `main` with the manual **Release** workflow in GitHub Actions:

1. Rename the `## [Unreleased]` section of `CHANGELOG.md` to `## [X.Y.Z] - YYYY-MM-DD`, add a new
   empty `## [Unreleased]` above it, and merge both to `main`.
2. Run the workflow on `main` with the version. Tick **dry run** to stop after the test gate.

The workflow refuses a run started on another branch, a malformed version, an existing tag, a
version not above the latest release or below the one in `Project.toml`, a version without a
changelog section, and a README without the `git checkout -q vX.Y.Z` line. It then runs the full CI
suite, including the check that the committed front-end build is current. Finally, it sets the
version in `Project.toml` and in the README's checkout command (committing both to `main` if they
changed), pushes the tag `vX.Y.Z` and creates a GitHub Release with the changelog section as its
notes. The commit is pushed with the workflow token, so a branch protection rule on `main` has to
allow GitHub Actions to push.
