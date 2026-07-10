#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: ./test-pinned.sh [TEST_TARGET...]

Run DynamicsKitWorkbench tests against the committed pinned DynamicsKit dependency.

Examples:
  ./test-pinned.sh workbench-catalog
  ./test-pinned.sh workbench
USAGE
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  usage
  exit 0
fi

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

JULIA_NUM_THREADS="${JULIA_NUM_THREADS:-4}" \
  julia --startup-file=no --project="$script_dir" -e '
    using Pkg
    Pkg.status("DynamicsKit"; mode=Pkg.PKGMODE_MANIFEST)
    Pkg.test(test_args=ARGS)
  ' -- "$@"
