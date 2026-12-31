#!/usr/bin/env bash
set -euo pipefail
scripts=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
step=setup
trap 'status=$?; [[ $status == 0 ]] || { echo "failed at: $step" >&2; cat "$work/log" >&2; }; rm -rf "${work:?}"' EXIT
touch "$work/log"
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
export GITHUB_REPOSITORY=owner/repo CASE
files=(node/package.json python/pyproject.toml python/uv.lock bash/pmsec powershell/pmsec.ps1)

# A stand-in for GitHub: the mutation commits to the bare origin when its head matches.
mkdir "$work/bin"
cat > "$work/bin/gh" <<'GH'
#!/usr/bin/env bash
set -euo pipefail
[[ "$1" == api ]]
case "$2" in
  repos/owner/repo/actions/workflows/pmsec-ci.yml/dispatches)
    [[ "$3" == -f && "$4" == ref=release/pmsec-* ]]
    echo "${4#ref=}" > "$CASE/dispatched"; exit ;;
  repos/owner/repo/actions/workflows/pmsec-ci.yml/runs*)
    oid=$(cat "$CASE/proposal")
    branch=$(cat "$CASE/dispatched")
    [[ "$*" == *"head_sha=$oid"* && "$*" == *"branch=$branch"* ]]
    result=success
    if [[ -e "$CASE/bad-ci" ]]; then result=failure; fi
    jq -n --arg sha "$oid" --arg b "$branch" --arg result "$result" '
      {workflow_runs:[{id:7,status:"completed",conclusion:$result,event:"workflow_dispatch",
      head_sha:$sha,head_branch:$b,head_repository:{full_name:"owner/repo"}}]}'
    exit ;;
  repos/owner/repo/actions/runs/7/jobs*)
    oid=$(cat "$CASE/proposal")
    if [[ -e "$CASE/wrong-head" ]]; then oid=other; fi
    result=success
    if [[ -e "$CASE/skipped" ]]; then result=skipped; fi
    jq -n --arg sha "$oid" --arg result "$result" '
      {total_count:4,jobs:(["quality","quality-gate","reproducible-pypi","ports (hikae-2vcpu-ubuntu-2404)"] |
       map({name:.,head_sha:$sha,conclusion:(if .=="quality" then $result else "success" end)}))}'
    exit ;;
  graphql) ;;
  *) exit 1 ;;
esac
signed=$([[ -e "$CASE/unsigned" ]] && echo false || echo true)
if [[ "${3-}" != --input ]]; then
  for arg in "$@"; do [[ $arg != oid=* ]] || oid=${arg#oid=}; done
  jq -n --arg oid "$oid" --argjson signed "$signed" \
    '{data:{repository:{object:{oid:$oid,signature:{isValid:true,wasSignedByGitHub:$signed}}}}}'
  exit
fi
[[ ! -e "$CASE/refuse" ]] || exit 1
input=$(cat)
head=$(jq -r .variables.input.expectedHeadOid <<< "$input")
branch=$(jq -er .variables.input.branch.branchName <<< "$input")
[[ "$branch" == release/pmsec-* ]]
[[ "$(git -C "$CASE/origin" rev-parse "$branch")" == "$head" ]]
if [[ -e "$CASE/race" ]]; then
  path=$(cat "$CASE/race")
  rm "$CASE/race"
  echo race >> "$CASE/seed/$path"
  git -C "$CASE/seed" add -- "$path"
  git -C "$CASE/seed" commit -qm race
  git -C "$CASE/seed" push -q "$CASE/origin" main
  true
fi

if [[ "$(git -C "$CASE/origin" rev-parse main)" == "$head" ]]; then echo commit >> "$CASE/mutations"; fi
clone=$(mktemp -d "$CASE/clone.XXXXXX")
git clone -q -b "$branch" "$CASE/origin" "$clone"
jq -c '.variables.input.fileChanges.additions[]' <<< "$input" | while read -r file; do
  jq -r .contents <<< "$file" | base64 --decode > "$clone/$(jq -r .path <<< "$file")"
done
git -C "$clone" commit -qa --allow-empty -m "$(jq -r .variables.input.message.headline <<< "$input")"
oid=$(git -C "$clone" rev-parse HEAD)
git -C "$clone" push -q origin "HEAD:$branch"
echo "$oid" > "$CASE/proposal"
jq -n --arg oid "$oid" --argjson signed "$signed" \
  '{data:{createCommitOnBranch:{commit:{oid:$oid,signature:{isValid:true,wasSignedByGitHub:$signed}}}}}'
GH
chmod +x "$work/bin/gh"
REAL_GIT=$(command -v git)
export REAL_GIT
cat > "$work/bin/git" <<'GIT'
#!/usr/bin/env bash
set -euo pipefail
if [[ "$*" == "push origin "*:refs/heads/main ]]; then
  [[ ! -e "$CASE/protected" ]] || exit 1
  "$REAL_GIT" "$@"
  if [[ -e "$CASE/advance" ]]; then
    clone=$(mktemp -d "$CASE/advance.XXXXXX")
    git clone -q "$CASE/origin" "$clone"
    git -C "$clone" commit -q --allow-empty -m later
    git -C "$clone" push -q origin HEAD:main
  fi
  [[ ! -e "$CASE/lose-response" ]] || exit 1
  exit 0
fi
exec "$REAL_GIT" "$@"
GIT
chmod +x "$work/bin/git"
export PATH="$work/bin:$PATH"

start() {
  step=$1
  CASE=$(mktemp -d "$work/case.XXXXXX")
  touch "$CASE/mutations"
  git init -q --bare -b main "$CASE/origin"
  git init -q -b main "$CASE/seed"
  (
    cd "$CASE/seed"
    mkdir node python bash powershell
    for file in "${files[@]}"; do echo 'version 0' > "$file"; done
    git add .
    git commit -qm 'feat: product change'
    git push -q "$CASE/origin" main
  )
  base=$(git -C "$CASE/seed" rev-parse HEAD)
}
# Run the release steps from a fresh checkout of a commit, as the workflow does.
# Calls with the same RUN are re-runs of one workflow run; another RUN is a new one.
release() {
  local run
  export GITHUB_RUN_ATTEMPT=$((${GITHUB_RUN_ATTEMPT:-0}+1))
  export GITHUB_RUN_ID=${RUN:-1}
  export GITHUB_OUTPUT="$CASE/output"
  : >"$GITHUB_OUTPUT"
  run=$(mktemp -d "$CASE/run.XXXXXX")
  git clone -q "$CASE/origin" "$run"
  (
    cd "$run"
    git checkout -q --detach "$1"
    VERSION=$(bash "$scripts/select-release.sh")
    export VERSION
    for file in "${files[@]}"; do echo "version $VERSION" > "$file"; done
    [[ -z "${2-}" ]] || echo "$2" >> node/package.json
    echo "$VERSION" > "$CASE/version"
    bash "$scripts/commit-release.sh" || exit 1
    if ! grep -qx 'superseded=true' "$GITHUB_OUTPUT"; then
      git ls-remote --exit-code origin "refs/tags/pmsec-node-v$VERSION" >/dev/null || exit 1
      git ls-remote --exit-code origin "refs/tags/pmsec-py-v$VERSION" >/dev/null || exit 1
      echo "$VERSION" >> "$CASE/dispatch"
    fi
  ) > "$work/log" 2>&1
}
fails() { if "$@"; then echo "expected a failure: $*" >&2; exit 1; fi; }
origin() { git -C "$CASE/origin" "$@"; }
later() { # an intervening push, optionally changing one path
  local clone
  clone=$(mktemp -d "$CASE/later.XXXXXX")
  git clone -q "$CASE/origin" "$clone"
  if [[ -n "${2-}" ]]; then
    mkdir -p "$clone/$(dirname "$2")"
    echo "$1" >> "$clone/$2"
    git -C "$clone" add -- "$2"
  fi
  git -C "$clone" commit -q --allow-empty -m "$1"
  git -C "$clone" push -q origin HEAD:main
}
tagged_at() {
  local version
  version=$(cat "$CASE/version")
  [[ "$(origin rev-parse "pmsec-node-v$version" "pmsec-py-v$version")" == "$1"$'\n'"$1" ]]
  [[ "$(origin show "$1:node/package.json")" == "version $version" ]]
}
untagged() { [[ -z "$(origin tag)" ]]; }
mutations() { [[ "$(grep -c . "$CASE/mutations" || true)" == "$1" ]]; }
# The version commit is on main, but the run stopped before the tags.
strand() {
  start "$1"
  touch "$CASE/lose-response"
  fails release "$base"
  rm "$CASE/lose-response"
  commit=$(origin rev-parse main)
  [[ "$commit" != "$base" ]]
  untagged
}

for failure in bad-ci protected wrong-head skipped; do
  start "$failure does not publish"
  touch "$CASE/$failure"
  fails release "$base"
  untagged
  [[ "$(origin rev-parse main)" == "$base" && ! -e "$CASE/dispatch" ]]
done

start 'a normal release tags the signed commit'
release "$base"; mutations 1; tagged_at "$(origin rev-parse main)"
[[ "$(origin rev-parse main~)" == "$base" ]]
step='the next release takes the next revision'
first=$(cat "$CASE/version")
RUN=2 release "$(origin rev-parse main)"; mutations 2; tagged_at "$(origin rev-parse main)"
[[ "$(cat "$CASE/version")" != "$first" ]]

start 'main advancing after the commit does not strand it'
touch "$CASE/advance"
release "$base"; tagged_at "$(origin rev-parse main~)"

strand 'a re-run resumes at the tags'
release "$base"; mutations 1; tagged_at "$commit"
[[ "$(origin rev-parse main)" == "$commit" ]]
step='a re-run after the tags succeeds, so the publishers can be dispatched'
release "$base"; mutations 1; tagged_at "$commit"

strand 'a rejected tag push leaves no tag and is resumed'
printf '#!/bin/sh\nexit 1\n' > "$CASE/origin/hooks/pre-receive"
chmod +x "$CASE/origin/hooks/pre-receive"
fails release "$base"; untagged
rm "$CASE/origin/hooks/pre-receive"
release "$base"; mutations 1; tagged_at "$commit"

strand 'a re-run resumes after main advanced'
later 'feat: next'
release "$base"; mutations 1; tagged_at "$commit"

strand 'a manual dispatch on the stranded commit tags it'
RUN=2 release "$commit"; mutations 1; tagged_at "$commit"
first=$(cat "$CASE/version")
step='its re-run after the tags keeps the version, so the publishers can be dispatched'
RUN=2 release "$commit"; mutations 1; tagged_at "$commit"; [[ "$(cat "$CASE/version")" == "$first" ]]
step='its re-run keeps the version after main advanced'
later 'feat: next'
RUN=2 release "$commit"; mutations 1; tagged_at "$commit"; [[ "$(cat "$CASE/version")" == "$first" ]]

start 'a new manual release that stopped before its commit keeps its own version'
release "$base"; commit=$(origin rev-parse main); first=$(cat "$CASE/version")
touch "$CASE/refuse"
if RUN=2 release "$commit"; then exit 1; fi
rm "$CASE/refuse"
second=$(cat "$CASE/version"); [[ "$second" != "$first" ]]
RUN=2 release "$commit"; mutations 2; tagged_at "$(origin rev-parse main)"; [[ "$(cat "$CASE/version")" == "$second" ]]
step='a further manual release takes the next version'
RUN=3 release "$(origin rev-parse main)"; mutations 3; [[ "$(cat "$CASE/version")" != "$second" ]]

start 'a re-run with another commit than the recorded one stops'
release "$base"
if release "$(origin rev-parse main)"; then exit 1; fi
mutations 1

strand 'a later product push still releases'
later 'feat: next'
tip=$(origin rev-parse main)
RUN=2 release "$tip"; tagged_at "$tip"

start 'an unsigned commit is never tagged'
touch "$CASE/unsigned"
fails release "$base"; untagged
fails release "$base"; untagged

strand 'a stranded commit with other contents is not tagged'
fails release "$base" tampered; untagged; mutations 1

start 'documentation racing the version mutation is retained'
echo README.md > "$CASE/race"
release "$base"; mutations 1; tagged_at "$(origin rev-parse main)"
[[ "$(origin show main:README.md)" == race ]]

start 'a product change racing the version mutation takes over'
echo node/change > "$CASE/race"
release "$base"; untagged; mutations 0; [[ ! -e "$CASE/dispatch" ]]

start 'documentation before the version commit survives release and recovery'
later 'docs: readme' README.md
later 'docs: guide' docs/guide.md
docs=$(origin rev-parse main)
touch "$CASE/lose-response"
fails release "$base"; untagged; mutations 1
rm "$CASE/lose-response"
commit=$(origin rev-parse main)
[[ "$(origin rev-parse main~)" == "$docs" ]]
[[ "$(origin show main:README.md)" == 'docs: readme' ]]
later 'docs: more' README.md
release "$base"; mutations 1; tagged_at "$commit"
cmp "$CASE/version" "$CASE/dispatch"
release "$base"; mutations 1; tagged_at "$commit"

for dir in node python bash powershell conformance; do
  start "a new $dir push takes over without publishing stale tags"
  later 'docs: readme' README.md
  later 'feat: next' "$dir/change"
  tip=$(origin rev-parse main)
  release "$base"; untagged; mutations 0
  [[ ! -e "$CASE/dispatch" ]]
  grep -qx 'superseded=true' "$CASE/output"
  RUN=2 release "$tip"; mutations 1; tagged_at "$(origin rev-parse main)"
  cmp "$CASE/version" "$CASE/dispatch"
done

start 'a reverted product push still has its own release'
later 'feat: next' node/change
git -C "$CASE/seed" pull -q --ff-only "$CASE/origin" main
git -C "$CASE/seed" revert --no-edit HEAD >/dev/null
git -C "$CASE/seed" push -q "$CASE/origin" main
release "$base"; untagged; mutations 0; [[ ! -e "$CASE/dispatch" ]]

start 'a commit that only copies the release title is not tagged'
later "chore: release v$(date -u +%Y.%-m).0"
fails release "$base"; untagged; mutations 0

strand 'tags on another commit are not moved'
version=$(cat "$CASE/version")
origin tag "pmsec-node-v$version" "$base"
fails release "$base"
[[ "$(origin rev-parse "pmsec-node-v$version")" == "$base" && "$(origin tag)" == "pmsec-node-v$version" ]]
echo 'release commit tests passed'
