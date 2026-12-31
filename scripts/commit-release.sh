#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/release-quality.sh"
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
child=$(first_product_commit "$base" "$main")
oid=
if [[ "$(git log -1 --format=%s "$base")" == "chore: release v$VERSION" ]] &&
  git diff --quiet HEAD -- && signed_by_github "$base"; then
  # The snapshot is the release commit itself, wherever main is now.
  oid=$base
elif [[ -n "$child" ]]; then
  if [[ "$(git log -1 --format=%s "$child")" != "chore: release v$VERSION" ]]; then
    echo "Product changed at $child. Its own CI run handles the release."
    echo 'superseded=true' >> "$GITHUB_OUTPUT"
    exit 0
  fi
  # The parent may include documentation. Verify all product files against
  # the bumped checkout, and all other files against that parent.
  if ! { [[ "$(git log -1 --format=%P "$child")" == "$(git rev-parse "$child^1")" ]] &&
    git diff --quiet "$child" -- "${product_paths[@]}" &&
    git diff --quiet "$child^1" "$child" -- . "${files[@]/#/:(exclude)}" &&
    signed_by_github "$child"; }; then
    echo 'the version commit differs from the signed release of this snapshot' >&2
    exit 1
  fi
  oid=$child
elif [[ "$main" != "$base" && "$(git log -1 --format=%s "$main")" == "chore: release v$VERSION" ]]; then
  echo 'a release title without the version changes is not a release' >&2
  exit 1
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
  [[ "$GITHUB_RUN_ID" =~ ^[0-9]+$ && "$GITHUB_RUN_ATTEMPT" =~ ^[0-9]+$ ]]
  branch="release/pmsec-$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT-$main"
  git push --quiet --force-with-lease="refs/heads/$branch:" origin "$main:refs/heads/$branch"
  query='mutation($input:CreateCommitOnBranchInput!) {
    createCommitOnBranch(input:$input) { commit { oid signature { isValid wasSignedByGitHub } } }
  }'
  payload=$(
    for file in "${files[@]}"; do
      jq -nc --arg path "$file" --rawfile body "$file" '{path:$path,contents:($body|@base64)}'
    done | jq -esc --arg repo "$GITHUB_REPOSITORY" --arg head "$main" --arg branch "$branch" --arg version "$VERSION" --arg query "$query" '
      select(length==5) | {query:$query,variables:{input:{branch:{repositoryNameWithOwner:$repo,branchName:$branch},
        expectedHeadOid:$head,message:{headline:("chore: release v"+$version)},fileChanges:{additions:.}}}}'
  )
  response=$(gh api graphql --input - <<<"$payload")
  oid=$(jq -er 'select(.errors == null) | .data.createCommitOnBranch.commit |
    select(.signature.isValid and .signature.wasSignedByGitHub) | .oid | select(test("^[a-f0-9]{40}$"))' <<<"$response")
  git fetch --quiet origin "refs/heads/$branch"
  [[ "$(git rev-parse FETCH_HEAD)" == "$oid" && "$(git log -1 --format=%P "$oid")" == "$main" ]]
  git diff --quiet "$oid" -- "${product_paths[@]}"
  git diff --quiet "$main" "$oid" -- . "${files[@]/#/:(exclude)}"
  git fetch --quiet origin refs/heads/main
  if [[ "$(git rev-parse FETCH_HEAD)" != "$main" ]]; then
    exec bash "$0"
  fi
  workflow="repos/$GITHUB_REPOSITORY/actions/workflows/pmsec-ci.yml"
  gh api "$workflow/dispatches" -f ref="$branch" >/dev/null
  # This branch is unique to the run, attempt and parent. The workflow step bounds the wait.
  while :; do
    runs=$(gh api "$workflow/runs?event=workflow_dispatch&branch=$branch&head_sha=$oid")
    run=$(jq -c --arg oid "$oid" --arg branch "$branch" --arg repo "$GITHUB_REPOSITORY" '
      [.workflow_runs[] | select(.head_sha==$oid and .head_branch==$branch and
       .event=="workflow_dispatch" and .head_repository.full_name==$repo)] | first' <<<"$runs")
    if [[ $(jq -r .status <<<"$run") == completed ]]; then break; fi
    sleep 15
  done
  run_id=$(jq -er 'select(.conclusion=="success") | .id | numbers' <<<"$run")
  gh api "repos/$GITHUB_REPOSITORY/actions/runs/$run_id/jobs?per_page=100" |
    jq -e --arg oid "$oid" '
      .total_count == 4 and (.jobs | length == 4) and
      all(.jobs[]; .head_sha==$oid and .conclusion=="success") and
      ([.jobs[].name] | sort) == (["quality","quality-gate","reproducible-pypi","ports (hikae-2vcpu-ubuntu-2404)"] | sort)' >/dev/null
  git fetch --quiet origin refs/heads/main
  if [[ "$(git rev-parse FETCH_HEAD)" != "$main" ]]; then
    exec bash "$0"
  fi
  # No force or bypass. A concurrent update rejects the non-fast-forward push.
  git push origin "$oid:refs/heads/main"
  git fetch --quiet origin refs/heads/main
  git merge-base --is-ancestor "$oid" FETCH_HEAD
  signed_by_github "$oid"

fi

# main already contains the commit, so a later push to main does not affect these tags.
git push --atomic origin "$oid:$node_tag" "$oid:$py_tag"
