#!/usr/bin/env bash
set -euo pipefail
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
base=$(git rev-parse HEAD)
node_tag="refs/tags/pmsec-node-v$VERSION"
py_tag="refs/tags/pmsec-py-v$VERSION"
# Reject stale checkouts and existing tags before advancing main. The mutation
# also compares main with the exact CI snapshot at commit time.
refs=$(git ls-remote origin refs/heads/main "$node_tag" "$py_tag")
[[ "$refs" == "$base"$'\t'refs/heads/main ]] || { echo 'main moved or release tag exists' >&2; exit 1; }
files=(node/package.json python/pyproject.toml python/uv.lock bash/pmsec powershell/pmsec.ps1)
query='mutation($input:CreateCommitOnBranchInput!) {
  createCommitOnBranch(input:$input) { commit { oid signature { isValid wasSignedByGitHub } } }
}'
payload=$(
  for file in "${files[@]}"; do
    jq -nc --arg path "$file" --rawfile body "$file" '{path:$path,contents:($body|@base64)}'
  done | jq -esc --arg repo "$GITHUB_REPOSITORY" --arg head "$base" --arg version "$VERSION" --arg query "$query" '
    select(length==5) | {query:$query,variables:{input:{branch:{repositoryNameWithOwner:$repo,branchName:"main"},
      expectedHeadOid:$head,message:{headline:("chore: release v"+$version)},fileChanges:{additions:.}}}}'
)
oid=$(
    gh api graphql --input - <<<"$payload" |
    jq -er 'select(.errors == null) | .data.createCommitOnBranch.commit |
      select(.signature.isValid and .signature.wasSignedByGitHub) | .oid | select(test("^[a-f0-9]{40}$"))'
)
git fetch origin refs/heads/main
[[ "$(git rev-parse FETCH_HEAD)" == "$oid" ]] || { echo 'main moved after signing' >&2; exit 1; }
# The checkout is disposable. Point its detached HEAD and both lightweight
# tags to the verified commit, never to the original pre-bump CI checkout.
git update-ref --no-deref HEAD "$oid" "$base"
git tag "${node_tag#refs/tags/}" "$oid"
git tag "${py_tag#refs/tags/}" "$oid"
