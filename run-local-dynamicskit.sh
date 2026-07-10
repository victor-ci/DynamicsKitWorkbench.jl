#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: ./run-local-dynamicskit.sh [--threads THREADS] [WORKBENCH_ARGS...]

Launch the workbench against a local DynamicsKit.jl checkout.

Options:
  -t, --threads THREADS      Julia thread spec to pass to --threads. Defaults to auto,2.

Environment:
  DYNAMICS_KIT_LOCAL_PATH   Local DynamicsKit.jl checkout. Defaults to ../DynamicsKit.jl.
  DYNAMICS_KIT_WORKBENCH_LOCAL_ENV
                            Local overlay env dir. Defaults to .dev/dynamicskit-local.
USAGE
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  usage
  exit 0
fi

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
local_path="${DYNAMICS_KIT_LOCAL_PATH:-../DynamicsKit.jl}"
env_dir="${DYNAMICS_KIT_WORKBENCH_LOCAL_ENV:-$script_dir/.dev/dynamicskit-local}"
threads="auto,2"

while [[ "$#" -gt 0 ]]; do
  case "$1" in
    -t|--threads)
      if [[ -z "${2:-}" ]]; then
        echo "Missing value for $1." >&2
        usage >&2
        exit 2
      fi
      threads="$2"
      shift 2
      ;;
    --threads=*)
      threads="${1#*=}"
      shift
      ;;
    --)
      shift
      break
      ;;
    *)
      break
      ;;
  esac
done

case "$local_path" in
  /*) checkout_path="$local_path" ;;
  *) checkout_path="$script_dir/$local_path" ;;
esac
checkout_path="$(cd "$checkout_path" && pwd)"

"$script_dir/use-local-dynamicskit.sh" "$checkout_path"

DYNAMICS_KIT_EXPECTED_PATH="$checkout_path" \
  julia --startup-file=no --project="$env_dir" -e '
    using DynamicsKit
    expected = realpath(ENV["DYNAMICS_KIT_EXPECTED_PATH"])
    actual = realpath(pathof(DynamicsKit))
    relative = relpath(actual, expected)
    if startswith(relative, "..") || isabspath(relative)
        error("Expected DynamicsKit from $(expected), but loaded $(actual).")
    end
    println("DynamicsKit path: ", actual)
  '

exec julia --threads "$threads" --project="$env_dir" "$script_dir/examples/workbench.jl" "$@"
