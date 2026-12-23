#!/usr/bin/env bash
set -euo pipefail
source scripts/release-quality.sh

# Keep the trigger and the second check in agreement. A CI-only fix must
# never qualify itself for a release, even if a quality record is committed.
workflow=.github/workflows/pmsec-ci.yml
paths=$(sed -n '/^  push:$/,/^  pull_request:$/p' "$workflow" | sed -n "s/^      - '\(.*\)'$/\1/p")
[[ $paths == $'node/**\npython/**\nbash/**\npowershell/**\nconformance/**' ]]
grep -Fq "github.event.workflow_run.event == 'push'" .github/workflows/pmsec-release.yml
grep -Fq "if: steps.commit.outputs.superseded != 'true'" .github/workflows/pmsec-release.yml

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
git init -q
git config user.name fixture
git config user.email fixture@example.invalid
git commit --allow-empty -qm base
before=$(git rev-parse HEAD)
for file in README.md docs/THREAT_MODEL.md .github/local-runs/quality \
  .github/workflows/pmsec-{ci,release}.yml scripts/{test-,}release-quality.sh; do
  mkdir -p "$(dirname "$file")"
  touch "$file"
done
git add .
git commit -qm maintenance
maintenance=$(git rev-parse HEAD)
if product_changed "$before" "$maintenance"; then
  echo "maintenance-only changes must not release" >&2
  exit 1
fi
for dir in node python bash powershell conformance; do
  before=$(git rev-parse HEAD)
  mkdir -p "$dir"
  touch "$dir/change"
  git add "$dir"
  git commit -qm "$dir"
  product_changed "$before" "$(git rev-parse HEAD)"
done
product_changed "$maintenance" "$(git rev-parse HEAD)"
if product_changed "$maintenance" ffffffffffffffffffffffffffffffffffffffff 2>/dev/null; then
  echo "invalid diff accepted" >&2
  exit 1
fi

GITHUB_REPOSITORY=owner/repo
GITHUB_SHA=$(git rev-parse HEAD)
gh() { printf '%s\n' "$response"; return "${api_status:-0}"; }
good=$(jq -nc --arg sha "$GITHUB_SHA" '{id:1,head_sha:$sha,app:{id:6070083},name:"Treewitness",status:"completed",conclusion:"success"}')
response=$(jq -nc --argjson run "$good" '{check_runs:[]},{check_runs:[$run]}')
verified
api_status=1
if verified; then exit 1; fi
api_status=0
response='{"check_runs":[]}'
if verified; then exit 1; fi
for change in '{"app":{"id":1}}' '{"head_sha":"other"}' '{"name":"other"}' '{"status":"in_progress"}' '{"conclusion":"failure"}'; do
  response=$(jq -nc --argjson run "$good" --argjson change "$change" '{check_runs:[$run + $change]}')
  if verified; then echo "accepted $change" >&2; exit 1; fi
done
response=$(jq -nc --argjson run "$good" '{check_runs:[$run + {id:2,conclusion:"failure"}]},{check_runs:[$run]}')
if verified; then echo "accepted stale success" >&2; exit 1; fi
