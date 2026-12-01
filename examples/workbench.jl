#!/usr/bin/env julia

using DynamicsKitWorkbench

# DYNAMICSKIT_WORKBENCH_{HOST,PORT,OPEN_BROWSER}; the older BIFURCATION_EXPLORER_* names are still read.
function env(name, default)
    value = get(ENV, "DYNAMICSKIT_WORKBENCH_" * name, "")
    return isempty(value) ? get(ENV, "BIFURCATION_EXPLORER_" * name, default) : value
end

const HOST = env("HOST", "127.0.0.1")
const PORT = parse(Int, env("PORT", "9384"))
const OPEN_BROWSER = lowercase(env("OPEN_BROWSER", "true")) in ("1", "true", "yes", "on")

# The "Stop" button relies on the HTTP server being able to service the abort
# request while a run saturates the worker threads. That requires at least one
# *interactive* thread (Julia keeps it free for I/O while `@threads` loops run on
# the default pool). Launch with e.g. `--threads auto,2`; without an interactive
# thread an in-flight run cannot be aborted until it finishes on its own.
if Threads.nthreads(:interactive) == 0
    @warn "No interactive threads: the workbench Stop/abort button will not interrupt an in-flight run. Relaunch with an interactive thread, e.g. `julia --threads auto,2 --project=. examples/workbench.jl`."
end

launch_workbench(; host=HOST, port=PORT, open_browser=OPEN_BROWSER, async=true)
println("Workbench running at http://$(HOST):$(PORT)")
println("Default threads: $(Threads.nthreads(:default)), interactive threads: $(Threads.nthreads(:interactive)).")
println("Press Ctrl+C to stop.")
while true
	sleep(3600)
end

