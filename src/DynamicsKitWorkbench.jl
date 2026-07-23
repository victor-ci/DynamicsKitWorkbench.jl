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
using SHA                   # sha1, sha256, bytes2hex — source/result fingerprints
using UUIDs                 # uuid4 — session + imported-module ids
using StaticArrays          # SVector
using LinearAlgebra         # dot, norm
using DifferentialEquations # Tsit5 (default ODE solver for previews)
import BifurcationKit       # runtime-version fingerprint for cache keys
import ForwardDiff          # runtime-version fingerprint for cache keys

# The package src/ dir. Path anchors (served assets, default var dir, the implementation-fingerprint
# source root) reference this rather than each file's own `@__DIR__`, so the server files are free to
# live in src/server/ without the directory depth becoming load-bearing.
const _WORKBENCH_SRC_DIR = @__DIR__

# The Julia backend lives in src/server/, included in original definition order (the module is
# concatenated top-to-bottom, so include order is load-bearing — keep it behaviour-preserving).
include("server/dynamicskit_api.jl")     # boundary: bind legacy underscore names to DynamicsKit's public API
include("server/coercion.jl")            # JSON/payload value coercion (workbench's own copy)
include("server/workbench_internals.jl") # small presentation/validation + timestamp helpers
include("server/sessions.jl")            # session/snapshot/branch-entry types, module state, abort/busy errors
include("server/progress.jl")            # log-tail reading + active-progress extraction
include("server/schema.jl")              # analysis specs, option docs, run-config schema + defaults
include("server/catalog.jl")             # per-system presets + builtin/imported system specs
include("server/fingerprint.jl")         # stable repr, file/runtime/impl fingerprints, result-cache keys, paths
include("server/cache.jl")               # grid/sample cache engine (alignment/reuse/store/load) + grid_cached_*
include("server/runtime.jl")             # run-config coercion, runtime overrides, imported-system instantiation, params
include("server/payload.jl")             # branch/point/trace/snapshot/plot payload shaping + decimation
include("server/mode_assimilation.jl")   # measured CSV alignment against retained operating-map cross-sections
include("server/export_backend.jl")      # PNG/heatmap backend export
include("server/refinement.jl")          # session payload + atlas preview/apply/discard + selection/discovery
include("server/skeleton_suggest.jl")    # skeleton-parameter suggestion
include("server/runner.jl")              # cache invalidation, _run_*_analysis dispatch, _run_workbench_analysis, preview
include("server/serialization.jl")       # serialize/deserialize result types + session persistence
include("server/routes.jl")              # HTTP routing, static assets, launch_workbench

export launch_workbench

end # module
