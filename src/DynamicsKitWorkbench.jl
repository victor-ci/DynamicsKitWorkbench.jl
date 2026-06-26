"""
    DynamicsKitWorkbench

A browser workbench for interactive bifurcation analysis on top of
[`DynamicsKit`](https://github.com/victor-ci/DynamicsKit.jl): a Julia HTTP server plus a
framework-free TypeScript single-page app for the atlas → select → preview → apply refinement loop.

`launch_workbench` starts the server.
"""
module DynamicsKitWorkbench

# Analysis library (the workbench's only first-party dependency).
using DynamicsKit

# Server + payload stack.
using HTTP
using JSON3
using JLD2                  # session/result persistence (jldsave, load, save)
using Plots                 # PNG / heatmap export (savefig, heatmap, cgrad)
using Dates
using Unicode
using SHA                   # sha1, bytes2hex — source/result fingerprints
using UUIDs                 # uuid4 — session + imported-module ids
using StaticArrays          # SVector
using LinearAlgebra         # dot, norm
using DifferentialEquations # Tsit5 (default ODE solver for previews)
import BifurcationKit       # runtime-version fingerprint for cache keys
import ForwardDiff          # runtime-version fingerprint for cache keys

# Boundary to DynamicsKit's public API (binds the legacy underscore names the server uses).
include("dynamicskit_api.jl")

# Workbench-owned helpers (UI/JSON-payload concerns; the library keeps its own private equivalents).
include("coercion.jl")
include("workbench_internals.jl")

# The server + session orchestration, decomposed into focused files. Included in original definition
# order (the module is concatenated top-to-bottom, so order is load-bearing — keep it that way).
include("sessions.jl")          # session/snapshot/branch-entry types, module state, abort/busy errors
include("progress.jl")          # log-tail reading + active-progress extraction
include("schema.jl")            # analysis specs, option docs, run-config schema + defaults
include("catalog.jl")           # per-system presets + builtin/imported system specs
include("fingerprint.jl")       # stable repr, file/runtime/impl fingerprints, result-cache keys, paths
include("cache.jl")             # grid/sample cache engine (alignment/reuse/store/load) + grid_cached_*
include("runtime.jl")           # run-config coercion, runtime overrides, imported-system instantiation, params
include("payload.jl")           # branch/point/trace/snapshot/plot payload shaping + decimation
include("export_backend.jl")    # PNG/heatmap backend export
include("refinement.jl")        # session payload + atlas preview/apply/discard + selection/discovery
include("skeleton_suggest.jl")  # skeleton-parameter suggestion
include("runner.jl")            # cache invalidation, _run_*_analysis dispatch, _run_workbench_analysis, preview
include("serialization.jl")     # serialize/deserialize result types + session persistence
include("server.jl")            # HTTP routing, static assets, launch_workbench

export launch_workbench

end # module
