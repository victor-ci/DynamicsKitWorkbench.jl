#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: ./dev-workbench.sh [--pinned] [--threads THREADS]

Launch the workbench inside an interactive Julia REPL with Revise active, so
edits to src/ (and, in the default local-overlay mode, to ../DynamicsKit.jl)
hot-reload without restarting the server.

Revise re-reads changed files at each REPL prompt, so this launcher stays
interactive rather than blocking in a sleep loop the way examples/workbench.jl
does. The HTTP server runs asynchronously; press Ctrl-D (or exit()) to stop it.

Options:
  --pinned                 Use the committed pinned DynamicsKit dependency
                           (--project=.) instead of the local overlay.
  -t, --threads THREADS    Julia thread spec. Defaults to auto,2 (keeps an
                           interactive thread free so the Stop button works).

Environment:
  DYNAMICS_KIT_LOCAL_PATH  Local DynamicsKit.jl checkout (default ../DynamicsKit.jl).
  DYNAMICS_KIT_WORKBENCH_LOCAL_ENV
                           Local overlay env dir (default .dev/dynamicskit-local).
  DYNAMICSKIT_WORKBENCH_HOST / _PORT / _OPEN_BROWSER  Same as examples/workbench.jl.
USAGE
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  usage
  exit 0
fi

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
threads="auto,2"
pinned=false

while [[ "$#" -gt 0 ]]; do
  case "$1" in
    --pinned) pinned=true; shift ;;
    -t|--threads)
      if [[ -z "${2:-}" ]]; then
        echo "Missing value for $1." >&2; usage >&2; exit 2
      fi
      threads="$2"; shift 2 ;;
    --threads=*) threads="${1#*=}"; shift ;;
    --) shift; break ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

# Choose the environment to run in.
if [[ "$pinned" == true ]]; then
  project_dir="$script_dir"
  echo "Mode: pinned DynamicsKit (--project=.)"
else
  local_path="${DYNAMICS_KIT_LOCAL_PATH:-../DynamicsKit.jl}"
  env_dir="${DYNAMICS_KIT_WORKBENCH_LOCAL_ENV:-$script_dir/.dev/dynamicskit-local}"
  case "$local_path" in
    /*) checkout_path="$local_path" ;;
    *) checkout_path="$script_dir/$local_path" ;;
  esac
  checkout_path="$(cd "$checkout_path" && pwd)"
  echo "Mode: local overlay -> $checkout_path (Revise will also track DynamicsKit)"
  "$script_dir/use-local-dynamicskit.sh" "$checkout_path"
  project_dir="$env_dir"
fi

# Revise is a dev-only tool: it belongs in the shared default environment, never
# in this package's [deps] (the committed Manifest + Aqua quality pass must stay
# clean). Ensure it is installed there so `using Revise` resolves on LOAD_PATH.
if ! julia --startup-file=no -e 'using Revise' >/dev/null 2>&1; then
  echo "Revise not found on the load path; installing it into the shared default environment..."
  julia --startup-file=no -e 'import Pkg; Pkg.activate(); Pkg.add("Revise")'
fi

# Interactive REPL (-i) so Revise revises at every prompt; the server runs async.
exec julia --threads "$threads" --project="$project_dir" -i -e '
    using Revise
    using DynamicsKitWorkbench

    function env(name, default)
        value = get(ENV, "DYNAMICSKIT_WORKBENCH_" * name, "")
        return isempty(value) ? get(ENV, "BIFURCATION_EXPLORER_" * name, default) : value
    end
    host = env("HOST", "127.0.0.1")
    port = parse(Int, env("PORT", "9384"))
    open_browser = lowercase(env("OPEN_BROWSER", "true")) in ("1", "true", "yes", "on")

    if Threads.nthreads(:interactive) == 0
        @warn "No interactive threads: the Stop/abort button will not interrupt an in-flight run. Relaunch with --threads auto,2."
    end

    launch_workbench(; host = host, port = port, open_browser = open_browser, async = true)
    @info "Workbench running with Revise — edits to src/ and dev'\''d deps hot-reload at the REPL prompt" url = "http://$(host):$(port)" default_threads = Threads.nthreads(:default) interactive_threads = Threads.nthreads(:interactive)
    println("Press Ctrl-D (or exit()) to stop the server.")
'
