#!/usr/bin/env bash
set -euo pipefail
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export VERSION=2026.12.0 GITHUB_REPOSITORY=owner/repo
base=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
signed=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
git() {
  case "$*" in
    'rev-parse HEAD') echo "$base" ;;
    'ls-remote '*) printf '%s\trefs/heads/main\n' "${remote:-$base}" ;;
    'fetch origin refs/heads/main') ;;
    'rev-parse FETCH_HEAD') echo "${tip:-$signed}" ;;
    "update-ref --no-deref HEAD $signed $base") echo "$signed" >"$work/head" ;;
    "tag pmsec-node-v$VERSION $signed"|"tag pmsec-py-v$VERSION $signed") echo "$*" >>"$work/tags" ;;
    push*) echo "$*" >"$work/push" ;;
    *) exit 1 ;;
  esac
}
gh() {
  [[ "$*" == "api graphql --input -" ]]
  jq -e --arg head "$base" '.variables.input | .expectedHeadOid == $head and
    .branch.branchName == "main" and (.fileChanges.additions|length==5 and all(.[]; .contents|length>0))' >/dev/null || exit 1
  jq -n --arg oid "$signed" --argjson valid "${valid:-true}" \
    '{data:{createCommitOnBranch:{commit:{oid:$oid,signature:{isValid:true,wasSignedByGitHub:$valid}}}}}'
}
for scenario in unsigned stale moved valid; do
  (
    case "$scenario" in
      unsigned) valid=false ;;
      stale) remote=$signed ;;
      moved) tip=$base ;;
    esac
    source scripts/commit-release.sh
    git push --atomic origin HEAD:main "$node_tag" "$py_tag"
  ) &
  pid=$!
  if wait "$pid"; then
    [[ $scenario == valid ]]
    [[ $(cat "$work/head") == "$signed" ]]
    grep -Fxq "tag pmsec-node-v$VERSION $signed" "$work/tags"
    grep -Fxq "tag pmsec-py-v$VERSION $signed" "$work/tags"
    [[ $(cat "$work/push") == "push --atomic origin HEAD:main refs/tags/pmsec-node-v$VERSION refs/tags/pmsec-py-v$VERSION" ]]
  else
    [[ $scenario != valid && ! -e "$work/push" ]]
  fi
done
