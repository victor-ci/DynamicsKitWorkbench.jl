#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: ./use-pinned-dynamicskit.sh VERSION

Pin the committed DynamicsKit dependency to a registered version from the Julia
General registry and update Manifest.toml to match.

Arguments:
  VERSION    Required registered version, for example 0.2.0 (a leading "v" is accepted).

DynamicsKit is a registered package, so this needs no git auth. If VERSION crosses the
`[compat] DynamicsKit` bound in Project.toml (e.g. a new minor), edit that bound first —
Pkg will otherwise refuse to resolve the requested version.

For local cross-repo co-development against a checkout, use ./use-local-dynamicskit.sh
instead; it creates an ignored local environment and does not touch the committed pin.
USAGE
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  usage
  exit 0
fi

if [[ "$#" -ne 1 ]]; then
  usage >&2
  exit 2
fi

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
version="${1#v}"

if [[ ! "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]]; then
  echo "Invalid DynamicsKit version: $1" >&2
  echo "Expected a semantic version such as 0.2.0 or 0.2.0-rc.1." >&2
  exit 2
fi

DYNAMICS_KIT_VERSION="$version" \
JULIA_PKG_PRECOMPILE_AUTO="${JULIA_PKG_PRECOMPILE_AUTO:-0}" \
  julia --project="$script_dir" -e '
    using Pkg
    Pkg.Registry.update("General")
    Pkg.add(PackageSpec(name="DynamicsKit", version=VersionNumber(ENV["DYNAMICS_KIT_VERSION"])))
    Pkg.status("DynamicsKit"; mode=Pkg.PKGMODE_MANIFEST)
  '
