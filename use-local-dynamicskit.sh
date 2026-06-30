#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: ./use-local-dynamicskit.sh [PATH]

Point DynamicsKitWorkbench.jl at a local DynamicsKit.jl checkout.

Arguments:
  PATH    Optional path to DynamicsKit.jl, interpreted relative to this repo
          unless absolute. Defaults to ../DynamicsKit.jl.

This updates Project.toml and resolves Manifest.toml.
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
project_toml="$script_dir/Project.toml"
local_path="${1:-../DynamicsKit.jl}"

case "$local_path" in
  /*) checkout_path="$local_path" ;;
  *) checkout_path="$script_dir/$local_path" ;;
esac

if [[ ! -f "$checkout_path/Project.toml" ]]; then
  echo "DynamicsKit checkout not found at: $checkout_path" >&2
  echo "Pass the local DynamicsKit.jl path explicitly, or place it at ../DynamicsKit.jl." >&2
  exit 1
fi

DYNAMICS_KIT_PATH="$local_path" perl -0pi -e '
  my $path = $ENV{"DYNAMICS_KIT_PATH"};
  $path =~ s/\\/\\\\/g;
  $path =~ s/"/\\"/g;
  my $replacement = qq{DynamicsKit = {path = "$path"}};
  my $count = s/^DynamicsKit = \{[^}\n]*\}\s*$/$replacement/m;
  die "Could not find DynamicsKit [sources] entry in Project.toml\n" unless $count;
' "$project_toml"

julia --project="$script_dir" -e 'using Pkg; Pkg.resolve(); Pkg.status("DynamicsKit")'
