#!/usr/bin/env bash
set -euo pipefail

# Print the version to release from the checked-out CI snapshot. A run that stopped
# after committing the version leaves that commit on main as the first product change
# (re-run of the same run) or as the snapshot itself (manual dispatch). Reuse its version,
# so the re-run completes that release even after the UTC month changes.
git fetch --quiet origin refs/heads/main
main=$(git rev-parse FETCH_HEAD)
base=$(git rev-parse HEAD)
source "$(dirname "$0")/release-quality.sh"
child=$(first_product_commit "$base" "$main")
subject=$(git log -1 --format=%s "${child:-$base}")
if [[ "$subject" =~ ^chore:\ release\ v([0-9]+\.[0-9]+\.[0-9]+)$ ]]; then
  version=${BASH_REMATCH[1]}
  if [[ -n "$child" || -z "$(git tag --list "pmsec-node-v$version" "pmsec-py-v$version")" ]]; then
    echo "$version"
    exit 0
  fi
fi

prefix=$(date -u +%Y.%-m)
latest=$(git tag --list "pmsec-node-v$prefix.*" "pmsec-py-v$prefix.*" |
  awk -F. '$NF ~ /^[0-9]+$/ { print $NF }' | sort -nr | sed -n 1p)
if [[ -z "$latest" ]]; then
  echo "$prefix.0"
else
  echo "$prefix.$((10#$latest + 1))"
fi
