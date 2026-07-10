#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: ./run-pinned.sh [--threads THREADS] [WORKBENCH_ARGS...]

Launch the workbench against the committed pinned DynamicsKit dependency.

Options:
  -t, --threads THREADS      Julia thread spec to pass to --threads. Defaults to auto,2.
USAGE
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  usage
  exit 0
fi

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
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

julia --startup-file=no --project="$script_dir" -e '
  using Pkg
  Pkg.status("DynamicsKit"; mode=Pkg.PKGMODE_MANIFEST)
'

exec julia --threads "$threads" --project="$script_dir" "$script_dir/examples/workbench.jl" "$@"
