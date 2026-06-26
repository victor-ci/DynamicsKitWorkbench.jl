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

# The server + session orchestration.
include("workbench.jl")

export launch_workbench

end # module
