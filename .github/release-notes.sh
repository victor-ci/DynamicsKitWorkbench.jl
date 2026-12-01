#!/usr/bin/env bash
# Print the CHANGELOG.md section for $VERSION (heading "## [X.Y.Z] ..."), without the heading.
# Fails when the section is missing or empty.
set -euo pipefail
notes="$(awk -v head="## [$VERSION]" '
  /^## / || /^\[[^]]+\]: / { if (found) exit; if (index($0, head) == 1) { found = 1; seen = 1; next } }
  found { print }
  END { if (!seen) exit 3 }
' CHANGELOG.md)" || { echo "::error::CHANGELOG.md has no '## [$VERSION]' section. Add the release notes first." >&2; exit 1; }
if ! grep -q '[^[:space:]]' <<<"$notes"; then
  echo "::error::The CHANGELOG.md section for $VERSION is empty." >&2
  exit 1
fi
printf '%s\n' "$notes"
