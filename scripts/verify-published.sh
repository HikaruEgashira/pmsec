#!/usr/bin/env bash
set -euo pipefail

# verify-published.sh npm|pypi VERSION DIR
# Compare the packages just built in DIR with what the registry already has for VERSION.
# A published file is done only if it is byte-identical to the build and GitHub's build
# provenance says that this repository's publisher workflow built it from this tag and
# commit. Done files are removed from DIR, so the publish step gets only the missing ones.
# Any other published file, or an answer that is neither "found" nor "not found", stops
# the release. Run this before attesting the new build: afterwards the build itself would
# vouch for an identical published file.
registry=$1
version=$2
dir=$3
package=pmsec
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$GITHUB_SHA" =~ ^[0-9a-f]{40}$ ]]
stop() { echo "$registry $package $version: $*" >&2; exit 1; }

shopt -s nullglob
case "$registry" in
  npm)
    built=("$dir"/*.tgz)
    index="https://registry.npmjs.org/$package/$version"
    files='select(.name == $package and .version == $version) | .dist.tarball | [(split("/") | last), .] | @tsv'
    origin=https://registry.npmjs.org/
    tag="refs/tags/pmsec-node-v$version"
    ;;
  pypi)
    built=("$dir"/*.whl "$dir"/*.tar.gz)
    index="https://pypi.org/pypi/$package/$version/json"
    files='select(.info.name == $package and .info.version == $version) | .urls | arrays | (.[] | [.filename, .url] | @tsv), "end"'
    origin=https://files.pythonhosted.org/
    tag="refs/tags/pmsec-py-v$version"
    ;;
  *) echo "unknown registry: $registry" >&2; exit 1 ;;
esac
[[ "$GITHUB_REF" == "$tag" ]] || stop "the run is not for $tag"
[[ "${#built[@]}" -gt 0 ]] || stop 'nothing was built'

work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
get() { curl -sS --proto '=https' --retry 3 --max-time 60 -o "$2" -w '%{http_code}' "$1"; }

status=$(get "$index" "$work/index")
case "$status" in
  200) published=$(jq -er --arg package "$package" --arg version "$version" "$files" "$work/index") || stop 'unexpected registry answer' ;;
  404) published= ;;
  *) stop "the registry answered HTTP $status" ;;
esac

verified=()
while IFS=$'\t' read -r name url; do
  [[ -n "$name" && "$name" != end ]] || continue
  [[ "$name" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ && "$url" == "$origin"* ]] || stop 'unexpected file in the registry answer'
  [[ -f "$dir/$name" ]] || stop "$name is published, but this commit does not build it"
  [[ "$(get "$url" "$work/$name")" == 200 ]] || stop "cannot download $name"
  cmp -s "$dir/$name" "$work/$name" || stop "the published $name differs from the build of this commit"
  gh attestation verify "$work/$name" --repo "$GITHUB_REPOSITORY" \
    --signer-workflow "$GITHUB_REPOSITORY/.github/workflows/pmsec-release-$registry.yml" \
    --source-ref "$tag" --source-digest "$GITHUB_SHA" --deny-self-hosted-runners >/dev/null ||
    stop "the published $name has no provenance from this workflow, tag and commit"
  verified+=("$name")
done <<< "$published"

# Only now: a mismatch above must not leave a partly verified set to publish.
for name in ${verified[@]+"${verified[@]}"}; do
  rm "${dir:?}/${name:?}"
  echo "$name is already published from this commit"
done
if [[ "${#verified[@]}" == "${#built[@]}" ]]; then publish=false; else publish=true; fi
echo "publish=$publish" >> "$GITHUB_OUTPUT"
