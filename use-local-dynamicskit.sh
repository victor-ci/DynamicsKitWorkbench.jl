#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: ./use-local-dynamicskit.sh [PATH]

Create/update an ignored local Julia environment that points at a local DynamicsKit.jl checkout.

Arguments:
  PATH    Optional path to DynamicsKit.jl, interpreted relative to this repo
          unless absolute. Defaults to ../DynamicsKit.jl.

This does not modify the committed Project.toml or Manifest.toml. It writes an
ignored .dev/dynamicskit-local environment seeded from the committed manifest;
run local commands with:

  julia --project=.dev/dynamicskit-local ...
USAGE
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  usage
  exit 0
fi

if [[ "$#" -gt 1 ]]; then
  usage >&2
  exit 2
fi

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
local_path="${1:-../DynamicsKit.jl}"
env_dir="${DYNAMICSKITWORKBENCH_LOCAL_ENV:-$script_dir/.dev/dynamicskit-local}"

case "$local_path" in
  /*) checkout_path="$local_path" ;;
  *) checkout_path="$script_dir/$local_path" ;;
esac

if [[ ! -f "$checkout_path/Project.toml" ]]; then
  echo "DynamicsKit checkout not found at: $checkout_path" >&2
  echo "Pass the local DynamicsKit.jl path explicitly, or place it at ../DynamicsKit.jl." >&2
  exit 1
fi

if ! grep -Eq '^name[[:space:]]*=[[:space:]]*"DynamicsKit"' "$checkout_path/Project.toml"; then
  echo "Project at $checkout_path does not look like DynamicsKit.jl." >&2
  exit 1
fi

checkout_path="$(cd "$checkout_path" && pwd)"
mkdir -p "$env_dir"
project_toml="$script_dir/Project.toml"

extract_top_level_toml_value() {
  local key="$1"
  sed -nE "s/^${key}[[:space:]]*=[[:space:]]*\"([^\"]+)\".*/\\1/p" "$project_toml" | head -1
}

extract_dep_uuid() {
  local dep="$1"
  awk -v dep="$dep" '
    /^\[deps\]/ { in_deps = 1; next }
    /^\[/ { in_deps = 0 }
    in_deps && $0 ~ "^" dep "[[:space:]]*=" {
      line = $0
      sub(/^[^"]*"/, "", line)
      sub(/".*$/, "", line)
      print line
      exit
    }
  ' "$project_toml"
}

toml_escape() {
  local value="$1"
  value="${value//\\/\\\\}"
  value="${value//\"/\\\"}"
  printf '%s' "$value"
}

workbench_name="$(extract_top_level_toml_value name)"
workbench_uuid="$(extract_top_level_toml_value uuid)"
dynamicskit_uuid="$(extract_dep_uuid DynamicsKit)"

if [[ -z "$workbench_name" || -z "$workbench_uuid" || -z "$dynamicskit_uuid" ]]; then
  echo "Could not read DynamicsKitWorkbench or DynamicsKit metadata from $project_toml." >&2
  exit 1
fi

workbench_path="$(toml_escape "$script_dir")"
dynamicskit_path="$(toml_escape "$checkout_path")"
workbench_key="$(toml_escape "$workbench_name")"

cat > "$env_dir/Project.toml" <<EOF
[deps]
DynamicsKit = "$dynamicskit_uuid"
"$workbench_key" = "$workbench_uuid"

[sources]
DynamicsKit = {path = "$dynamicskit_path"}
"$workbench_key" = {path = "$workbench_path"}
EOF

cp "$script_dir/Manifest.toml" "$env_dir/Manifest.toml"

JULIA_PKG_PRECOMPILE_AUTO="${JULIA_PKG_PRECOMPILE_AUTO:-0}" \
WORKBENCH_PACKAGE_NAME="$workbench_name" \
  julia --startup-file=no --project="$env_dir" -e '
    using Pkg
    Pkg.resolve()
    Pkg.status(ENV["WORKBENCH_PACKAGE_NAME"]; mode=Pkg.PKGMODE_MANIFEST)
    Pkg.status("DynamicsKit"; mode=Pkg.PKGMODE_MANIFEST)
  '

cat <<EOF

Local development environment ready:
  $env_dir

Use it with:
  julia --project="$env_dir" -e 'using $workbench_name'
  JULIA_NUM_THREADS=4 julia --project="$env_dir" -e 'using Pkg; Pkg.test("$workbench_name"; test_args=["workbench"])'
  julia --threads auto,2 --project="$env_dir" examples/workbench.jl
EOF
