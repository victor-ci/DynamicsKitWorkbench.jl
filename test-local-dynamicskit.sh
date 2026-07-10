#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: ./test-local-dynamicskit.sh [TEST_TARGET...]

Run DynamicsKitWorkbench tests against a local DynamicsKit.jl checkout.

Environment:
  DYNAMICS_KIT_LOCAL_PATH   Local DynamicsKit.jl checkout. Defaults to ../DynamicsKit.jl.
  DYNAMICS_KIT_WORKBENCH_LOCAL_ENV
                            Local overlay env dir. Defaults to .dev/dynamicskit-local.

Examples:
  ./test-local-dynamicskit.sh workbench-catalog
  ./test-local-dynamicskit.sh workbench
USAGE
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  usage
  exit 0
fi

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
local_path="${DYNAMICS_KIT_LOCAL_PATH:-../DynamicsKit.jl}"
env_dir="${DYNAMICS_KIT_WORKBENCH_LOCAL_ENV:-$script_dir/.dev/dynamicskit-local}"

case "$local_path" in
  /*) checkout_path="$local_path" ;;
  *) checkout_path="$script_dir/$local_path" ;;
esac
checkout_path="$(cd "$checkout_path" && pwd)"

"$script_dir/use-local-dynamicskit.sh" "$checkout_path"

JULIA_NUM_THREADS="${JULIA_NUM_THREADS:-4}" \
WORKBENCH_ROOT="$script_dir" \
DYNAMICS_KIT_EXPECTED_PATH="$checkout_path" \
  julia --startup-file=no --project="$env_dir" -e '
    using Pkg
    Pkg.status("DynamicsKit"; mode=Pkg.PKGMODE_MANIFEST)
    using DynamicsKit

    expected = realpath(ENV["DYNAMICS_KIT_EXPECTED_PATH"])
    actual = realpath(pathof(DynamicsKit))
    relative = relpath(actual, expected)
    if startswith(relative, "..") || isabspath(relative)
        error("Expected DynamicsKit from $(expected), but loaded $(actual).")
    end
    println("DynamicsKit path: ", actual)

    include(joinpath(ENV["WORKBENCH_ROOT"], "test", "runtests.jl"))
  ' -- "$@"
