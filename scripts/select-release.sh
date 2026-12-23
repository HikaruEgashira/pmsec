#!/usr/bin/env bash
set -euo pipefail

# Print the version that this workflow run releases from the checked-out snapshot. The
# first attempt records its choice as refs/release-runs/<run id>/<version>, pointing at the
# snapshot, and a re-run reads it back: once the tags exist, nothing else tells a re-run
# from a new manual release of the same commit.
[[ "$GITHUB_RUN_ID" =~ ^[0-9]+$ ]]
run_ref="refs/release-runs/$GITHUB_RUN_ID"
base=$(git rev-parse HEAD)

recorded=$(git ls-remote origin "$run_ref/*")
if [[ -n "$recorded" ]]; then
  if [[ "$recorded" =~ ^([0-9a-f]{40})$'\t'"$run_ref/"([0-9]+\.[0-9]+\.[0-9]+)$ && "${BASH_REMATCH[1]}" == "$base" ]]; then
    echo "${BASH_REMATCH[2]}"
    exit 0
  fi
  echo 'this run recorded another release snapshot' >&2
  exit 1
fi

version=$(bash "$(dirname "$0")/release-version.sh")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
git push --quiet origin "$base:$run_ref/$version" >&2
echo "$version"
