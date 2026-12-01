# Architecture

The workbench is an application built on the
[DynamicsKit.jl](https://github.com/victor-ci/DynamicsKit.jl) library. DynamicsKit does the
numerical work; the workbench supplies the browser interface, the HTTP API, sessions, caching and
the shaping of results into plots. The dependency runs one way: DynamicsKit knows nothing about the
workbench.

## Client and server

The **server** is a Julia HTTP server started by `launch_workbench`. It serves the front end and a
JSON API under `/api` for the catalog (systems, analyses and the option schema), runs, sessions,
model import, caching and export. Its code lives in `src/server/`, split by concern (schema, catalog,
runtime, cache, payload, runner, serialization, routes and a few smaller files) and included in a
fixed order from `src/DynamicsKitWorkbench.jl`.

The **client** is a React and TypeScript single-page app in `ui/`. Vite compiles it to static files
in `src/assets`, which the server returns as they are. The Configure panel is generated from the
server's option schema, so a new analysis option needs no front-end form code.

## The DynamicsKit boundary

The workbench uses only DynamicsKit's public API. One file, `src/server/dynamicskit_api.jl`, binds
the names the server uses to the library symbols that provide them, so a renamed library function is
fixed in one place. Analysis logic, result types and their serialization, plot trace generation and
system constructors belong in DynamicsKit, where they can also be used from scripts.

## What happens on a run

A run request names an analysis, a system, the system options and a run configuration. The server:

1. resolves the system and merges its default settings for that analysis with the request;
2. computes a cache key and returns the stored result if one exists;
3. otherwise builds the DynamicsKit configuration, runs the analysis and collects its diagnostics;
4. wraps the result in a session, builds the plot payload and writes the result to the cache.

Runs report progress through a log that the client polls, and a run can be cancelled from the
client. Only one run or refinement preview is active at a time.

## Caching

Results are stored under a key derived from the analysis type, the system and its options, the
resolved parameters, the merged run configuration, a hash of the workbench source and the versions
of the numerical dependencies. Repeating a run with the same inputs therefore loads the stored file,
and changing the code or a dependency invalidates old entries automatically. Grid-based analyses
also cache individual cells and sweep blocks, so an overlapping map reuses the cells it shares with
an earlier one. Periodic-skeleton searches have a cache of their own because many analyses share
the same seeds. Setting `fileCache` to false in a run configuration skips both reading and writing.

Everything is written under `var/` by default (logs, results, caches, saved sessions and uploads);
the [README](../README.md#configuration) lists the variables that move it.

## Sessions

A session holds the result, its snapshot history, the current view state and, for an atlas, the
pending refinement preview. Saved sessions are JLD2 files in a plain columnar form, so they do not
depend on the internal layout of solver objects. Derived sessions record the session they came from,
and a certificate session keeps its supporting evidence (Lyapunov samples, atlas, basin
classification) so those views open without recomputation.

## Plot payloads

Each analysis declares a plot kind: branch overlay, scatter, heatmap, adaptive heatmap, phase
portrait, spectrum, or one of the report surfaces used by certificates, reachability, Filippov
grazing and chaos design. The server sends branch traces as shared coordinate columns referenced by
index, which keeps large continuation results small. Long traces are thinned for display while
keeping endpoints, extrema and special points, and the payload says when thinning happened. Dense
brute-force clouds are sent at the detail the current view needs and fetched again when the user
zooms, and adaptive maps draw a capped number of boundary segments that the View tab can raise.
Exports use the full result, with SVG point clouds capped at 80,000 points.

## Imported models

An uploaded Julia file is evaluated in a fresh module that has DynamicsKit, StaticArrays,
DifferentialEquations and ForwardDiff loaded. Its constructor is called through `Base.invokelatest`,
because the function was defined after the server started. The module is cached by file path,
modification time and size. Imported systems get a stable identifier and appear in the catalog next
to the built-ins. Every session that uses an imported system stores its import source, so the
session can be reopened later.

## Threads

The launch scripts start Julia with a pool of worker threads plus interactive threads (two by
default). Analyses run on the workers, and the interactive threads stay free to answer the client,
so **Stop** works during a long run. Results that several threads collect at once are guarded by locks.
