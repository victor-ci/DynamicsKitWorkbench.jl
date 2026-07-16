# Architecture

The workbench is an **application** layered on the [`DynamicsKit.jl`](https://github.com/victor-ci/DynamicsKit.jl)
library. DynamicsKit provides all the analysis science; the workbench adds a client–server
interface, session orchestration, result caching, and payload shaping. The dependency is one-way:
the workbench depends on DynamicsKit, never the reverse.

## Client and server

- **Server** — a Julia HTTP server (`launch_workbench`) that serves the built single-page app and an
  `/api` contract: catalog (systems, analyses, option schema), run, session, and import endpoints.
- **Client** — a React + TypeScript single-page app (source in `ui/`). It is compiled to static
  assets that the server serves verbatim from `src/assets`; the app talks only to the existing
  `/api` contract.

The backend lives under `src/server/`, decomposed into focused files (schema, catalog, runtime,
cache, payload, runner, serialization, routes, …) that the module includes in order.

## The DynamicsKit boundary

The workbench calls DynamicsKit's **public API only**. A single boundary file binds the names the
server uses to the public symbols that provide them, so if the library renames a symbol only that
one file changes. Anything that is genuinely analysis logic — numerics, result types, serialization
of library-owned types, plotting trace generation, system construction — belongs in DynamicsKit and
is consumed through its public API; the workbench holds only application concerns (UI orchestration,
payload shaping, sessions, caching, browser behavior).

## Analysis flow

A run request carries an analysis type, a system key, system options, and a run-config object. The
server:

1. Resolves the system and merges the per-system **analysis defaults** with the request's overrides
   into an effective run config, then resolves the base parameter vector.
2. Computes a **result-cache key** and, unless caching is disabled, returns a cached result when one
   exists for that exact configuration.
3. Otherwise dispatches to the per-analysis runner, which builds the appropriate DynamicsKit config
   objects, runs the analysis, and returns the result plus diagnostics.
4. Wraps the result in a **session**, shapes a plot **payload**, and (unless disabled) writes the
   result to the cache.

## Result caching

Results and intermediate grids are **content-addressed**: the cache key is derived from the analysis
type, the system key and options, the resolved base parameters, the merged run config, and
fingerprints of the implementation and the numerical runtime. A re-run with the same configuration
reuses the stored file, so filenames are hashes rather than timestamps. Setting the run config's
file-cache flag to false means *no cache read and no cache write* for that run. The periodic-skeleton
search has its own separate cache, since many analyses share the same seeds.

Runtime artifacts default under `var/`: timestamp-prefixed event logs, content-addressed results,
and grid/sweep/skeleton caches. See the [README](../README.md#run-it) for the environment variables
that relocate them.

## Sessions and snapshots

A **session** carries the analysis result, its history, the current and (for the atlas) preview
snapshots, and any saved-file reference. Sessions serialize to disk so they can be reopened later —
branch data is stored in a compact columnar form rather than raw solver internals. The atlas
[refinement loop](workflow.md#the-atlas-refinement-loop) stages a preview snapshot and, on apply,
folds it into the current snapshot and appends to history.

## Payload shaping

Analysis results are shaped into plot payloads keyed by **plot kind** — `overlay` (branch curves),
`scatter`, `heatmap`, `phase_portrait`, and `spectrum` — which the client renders with a single
figure builder. Branch traces ship in a **columnar** form (shared coordinate columns referenced by
index) rather than row-expanded, and large traces are **decimated** while retaining endpoints,
extrema, and special-point anchors, with the decimation reported so the client can honor it. Dense
brute-force clouds render under viewport level-of-detail.

## Imported systems

Uploaded system definitions load into fresh, isolated modules; their constructors are invoked in a
way that avoids world-age errors from just-defined code. Imported systems are keyed by a stable
identifier and surface in the catalog exactly like the built-ins, and the import source is persisted
with any session that uses one so saved sessions reload correctly.

## Threading

The launch wrappers default to a worker pool plus a reserved interactive thread, so the **Stop**
button can abort a run even while the pool is saturated. Analyses that collect results concurrently
guard their shared collectors so concurrent workers never corrupt them.
