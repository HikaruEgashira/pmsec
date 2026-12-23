#!/usr/bin/env bash
set -euo pipefail

# The push path filter can be bypassed by GitHub for very large pushes.
# Check the whole push again before CI can signal release eligibility.
product_paths=(node/ python/ bash/ powershell/ conformance/)
product_changed() {
  local status
  [[ $1 =~ ^[0-9a-f]{40}$ && $2 =~ ^[0-9a-f]{40}$ ]] || return 1
  git diff --quiet "$1" "$2" -- "${product_paths[@]}" && return 1
  status=$?
  [[ $status == 1 ]]
}

# Walk main's history, including changes later reverted. Only a product push
# starts another release. Refuse a rewritten history or a side-branch snapshot.
first_product_commit() {
  local first
  first=$(git rev-list --first-parent --reverse "$1..$2" | sed -n 1p) || return 1
  [[ "$1" == "$2" || ( -n "$first" && "$(git rev-parse "$first^1")" == "$1" ) ]] || {
    echo 'the release snapshot is not on main' >&2
    return 1
  }
  git rev-list --first-parent --reverse "$1..$2" -- "${product_paths[@]}" | sed -n 1p
}

verified() {
  gh api --paginate "repos/$GITHUB_REPOSITORY/commits/$GITHUB_SHA/check-runs?filter=all&per_page=100" |
    jq -se --arg sha "$GITHUB_SHA" '
      [.[].check_runs[]
       | select(.head_sha == $sha and .app.id == 6070083 and .name == "Treewitness")]
      | max_by(.id)
      | .status == "completed" and .conclusion == "success"
    ' >/dev/null
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  [[ $GITHUB_REF == refs/heads/main && $(git rev-parse HEAD) == "$GITHUB_SHA" ]]
  if ! product_changed "$BEFORE" "$GITHUB_SHA"; then
    echo "Cannot confirm a product change in this push" >&2
    exit 1
  fi
  if verified; then
    echo "verified=true" >> "$GITHUB_OUTPUT"
  else
    echo "Treewitness has not verified this commit. Run the full matrix."
    echo "verified=false" >> "$GITHUB_OUTPUT"
  fi
fi
