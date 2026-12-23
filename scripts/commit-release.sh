#!/usr/bin/env bash
set -euo pipefail
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
base=$(git rev-parse HEAD)
node_tag="refs/tags/pmsec-node-v$VERSION"
py_tag="refs/tags/pmsec-py-v$VERSION"
files=(node/package.json python/pyproject.toml python/uv.lock bash/pmsec powershell/pmsec.ps1)

signed_by_github() {
  gh api graphql -f owner="${GITHUB_REPOSITORY%%/*}" -f name="${GITHUB_REPOSITORY#*/}" -f oid="$1" -f query='
    query($owner:String!,$name:String!,$oid:GitObjectID!) {
      repository(owner:$owner,name:$name) { object(oid:$oid) { ... on Commit { oid signature { isValid wasSignedByGitHub } } } }
    }' |
    jq -e --arg oid "$1" '.data.repository.object | .oid == $oid and .signature.isValid and .signature.wasSignedByGitHub' >/dev/null
}

# The release commit reaches main before the tags do. A run that stops in between is
# resumed by tagging that same commit instead of committing the version again.
git fetch --quiet origin refs/heads/main
main=$(git rev-parse FETCH_HEAD)
oid=
if [[ "$(git log -1 --format=%s "$base")" == "chore: release v$VERSION" ]] &&
  git diff --quiet HEAD -- && signed_by_github "$base"; then
  # The snapshot is the release commit itself, wherever main is now.
  oid=$base
elif [[ "$main" != "$base" ]]; then
  # The mutation below allows only the CI snapshot as parent, so an earlier run's commit
  # is main's first commit after it. Its tree must equal the snapshot with the version bumped.
  oid=$(git rev-list --first-parent --reverse "$base..$main" | sed -n 1p)
  if ! { [[ -n "$oid" && "$(git log -1 --format='%P %s' "$oid")" == "$base chore: release v$VERSION" ]] &&
    git diff --quiet "$oid" -- && signed_by_github "$oid"; }; then
    echo 'main moved, and its next commit is not the signed release of this snapshot' >&2
    exit 1
  fi
elif git diff --quiet HEAD -- && signed_by_github "$base"; then
  # The snapshot already declares this version.
  oid=$base
fi

tags=$(git ls-remote origin "$node_tag" "$py_tag")
if [[ -n "$tags" ]]; then
  if [[ -n "$oid" && "$tags" == "$oid"$'\t'"$node_tag"$'\n'"$oid"$'\t'"$py_tag" ]]; then
    echo "v$VERSION is already tagged at $oid"
    exit 0
  fi
  echo 'release tag exists on another commit' >&2
  exit 1
fi

if [[ -z "$oid" ]]; then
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
  git fetch --quiet origin refs/heads/main
  git merge-base --is-ancestor "$oid" FETCH_HEAD || { echo 'the release commit is not on main' >&2; exit 1; }
fi

# main already contains the commit, so a later push to main does not affect these tags.
git push --atomic origin "$oid:$node_tag" "$oid:$py_tag"
