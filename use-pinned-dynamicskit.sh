#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: ./use-pinned-dynamicskit.sh TAG

Update the committed DynamicsKit source pin to a tagged DynamicsKit.jl release.

Arguments:
  TAG    Required release tag, for example v0.1.2.

This updates Project.toml and resolves Manifest.toml. For local co-development,
use ./use-local-dynamicskit.sh instead; it creates an ignored local environment.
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
project_toml="$script_dir/Project.toml"
tag="$1"

if [[ ! "$tag" =~ ^v?[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]]; then
  echo "Invalid DynamicsKit tag: $tag" >&2
  echo "Expected a semantic version tag such as v0.1.2 or 0.1.2-rc.1." >&2
  exit 2
fi

DYNAMICS_KIT_TAG="$tag" perl -0pi -e '
  my $tag = $ENV{"DYNAMICS_KIT_TAG"};
  $tag =~ s/\\/\\\\/g;
  $tag =~ s/"/\\"/g;
  my $replacement = qq{DynamicsKit = {url = "git\@github.com:victor-ci/DynamicsKit.jl.git", rev = "$tag"}};
  my $count = s/^DynamicsKit = \{[^}\n]*\}\s*$/$replacement/m;
  die "Could not find DynamicsKit [sources] entry in Project.toml\n" unless $count;
' "$project_toml"

GIT_CONFIG_COUNT=1 \
GIT_CONFIG_KEY_0=safe.bareRepository \
GIT_CONFIG_VALUE_0=all \
DYNAMICS_KIT_TAG="$tag" \
JULIA_PKG_PRECOMPILE_AUTO="${JULIA_PKG_PRECOMPILE_AUTO:-0}" \
JULIA_PKG_USE_CLI_GIT=true \
  julia --project="$script_dir" -e '
    using Pkg
    Pkg.add(PackageSpec(name="DynamicsKit", rev=ENV["DYNAMICS_KIT_TAG"]))
    Pkg.status("DynamicsKit"; mode=Pkg.PKGMODE_MANIFEST)
  '

DYNAMICS_KIT_TAG="$tag" perl -0pi -e '
  my $tag = $ENV{"DYNAMICS_KIT_TAG"};
  $tag =~ s/\\/\\\\/g;
  $tag =~ s/"/\\"/g;
  my $replacement = qq{DynamicsKit = {url = "git\@github.com:victor-ci/DynamicsKit.jl.git", rev = "$tag"}};
  my $count = s/^DynamicsKit = \{[^}\n]*\}\s*$/$replacement/m;
  die "Could not find DynamicsKit [sources] entry in Project.toml\n" unless $count;
' "$project_toml"
