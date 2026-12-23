#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
step=setup
trap 'status=$?; [[ $status == 0 ]] || { echo "failed at: $step" >&2; cat "$work/log" >&2; }; rm -rf "${work:?}"' EXIT
touch "$work/log"
export CASE GITHUB_OUTPUT GITHUB_REPOSITORY=owner/repo
GITHUB_SHA=$(printf 'a%.0s' {1..40})
export GITHUB_SHA

# Stand-ins: the web is a directory of files, and provenance is a list of
# "<file hash> <workflow> <ref> <commit>" lines.
mkdir "$work/bin"
cat > "$work/bin/curl" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
out=
for arg in "$@"; do [[ "${prev-}" != -o ]] || out=$arg; prev=$arg; done
file="$CASE/web/${prev#https://}"
if [[ -e "$CASE/status" ]]; then cat "$CASE/status"
elif [[ -f "$file" ]]; then cp "$file" "$out"; printf 200
else printf 404; fi
SH
cat > "$work/bin/gh" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
[[ "$1 $2 $4 $5 $6 $8 ${10} ${12}" == "attestation verify --repo owner/repo --signer-workflow --source-ref --source-digest --deny-self-hosted-runners" ]]
grep -qxF "$(git hash-object "$3") $7 $9 ${11}" "$CASE/provenance"
SH
chmod +x "$work/bin/curl" "$work/bin/gh"
export PATH="$work/bin:$PATH"

start() { # start REGISTRY STEP
  registry=$1
  step="$1: $2"
  CASE=$(mktemp -d "$work/case.XXXXXX")
  GITHUB_OUTPUT="$CASE/output"
  mkdir "$CASE/dist"
  touch "$CASE/provenance"
  if [[ $registry == npm ]]; then
    export GITHUB_REF=refs/tags/pmsec-node-v2026.12.0
    names=(pmsec-2026.12.0.tgz)
  else
    export GITHUB_REF=refs/tags/pmsec-py-v2026.12.0
    names=(pmsec-2026.12.0-py3-none-any.whl pmsec-2026.12.0.tar.gz)
  fi
  for name in "${names[@]}"; do echo "built $name" > "$CASE/dist/$name"; done
}
publish() { # publish NAME... -- put files with the built contents in the registry
  local web name
  if [[ $registry == npm ]]; then
    web="$CASE/web/registry.npmjs.org/pmsec"
    mkdir -p "$web/-"
    cp "$CASE/dist/$1" "$web/-/$1"
    jq -n --arg name "$1" '{name:"pmsec",version:"2026.12.0",dist:{tarball:("https://registry.npmjs.org/pmsec/-/"+$name)}}' > "$web/2026.12.0"
    return
  fi
  web="$CASE/web/files.pythonhosted.org"
  mkdir -p "$web" "$CASE/web/pypi.org/pypi/pmsec/2026.12.0"
  for name in "$@"; do
    if [[ -e "$CASE/dist/$name" ]]; then cp "$CASE/dist/$name" "$web/$name"; else echo other > "$web/$name"; fi
  done
  printf '%s\n' "$@" | jq -R '{filename:.,url:("https://files.pythonhosted.org/"+.)}' |
    jq -s '{info:{name:"pmsec",version:"2026.12.0"},urls:.}' > "$CASE/web/pypi.org/pypi/pmsec/2026.12.0/json"
}
remote() { find "$CASE/web" -name "$1"; }
attest() { # attest NAME [WORKFLOW [REF [COMMIT]]]
  echo "$(git hash-object "$(remote "$1")") owner/repo/.github/workflows/${2:-pmsec-release-$registry.yml} ${3:-$GITHUB_REF} ${4:-$GITHUB_SHA}" >> "$CASE/provenance"
}
edit_index() { # edit_index SED-EXPRESSION
  local index
  index=$(grep -rl '"version"' "$CASE/web")
  sed "$1" "$index" > "$CASE/index"
  mv "$CASE/index" "$index"
}
check() { bash "$root/scripts/verify-published.sh" "$registry" "${1:-2026.12.0}" "$CASE/dist" > "$work/log" 2>&1; }
left() { [[ "$(ls "$CASE/dist" | tr '\n' ' ')" == "$1" ]]; }
says() { [[ "$(cat "$GITHUB_OUTPUT")" == "publish=$1" ]]; }
stops() { # nothing is published, and nothing was taken out of the build
  if check "$@"; then echo 'expected a stop' >&2; exit 1; fi
  [[ ! -e "$GITHUB_OUTPUT" ]]
  left "${names[*]} "
}

for registry in npm pypi; do
  start $registry 'a new version is published'
  check; says true; left "${names[*]} "

  start $registry 'a version published from this commit is done'
  publish "${names[@]}"; for name in "${names[@]}"; do attest "$name"; done
  check; says false; left ''

  start $registry 'other published bytes stop, also with provenance'
  publish "${names[@]}"; for name in "${names[@]}"; do echo changed >> "$(remote "$name")"; attest "$name"; done
  stops

  start $registry 'missing or foreign provenance stops'
  publish "${names[@]}"
  stops
  for name in "${names[@]}"; do
    attest "$name" other.yml; attest "$name" '' refs/heads/main; attest "$name" '' '' "$(printf 'b%.0s' {1..40})"
  done
  stops

  start $registry 'a registry error is not a missing version'
  for status in 500 403 000; do printf %s "$status" > "$CASE/status"; stops; done

  start $registry 'an unexpected answer stops'
  publish "${names[@]}"; for name in "${names[@]}"; do attest "$name"; done
  edit_index 's/"version": "2026.12.0"/"version": "2026.11.0"/'; stops
  edit_index 's/.*/{"version":1}/'; stops
  edit_index 's/.*/"version"/'; stops

  start $registry 'a file outside the registry stops'
  publish "${names[@]}"; for name in "${names[@]}"; do attest "$name"; done
  edit_index 's#https://[a-z.]*/#https://example.invalid/#'; stops

  start $registry 'a run for another tag stops'
  GITHUB_REF=refs/heads/main stops
  stops 2026.12.1

  start $registry 'an empty build stops'
  mv "$CASE/dist" "$CASE/unused"; mkdir "$CASE/dist"
  if check; then echo 'expected a stop' >&2; exit 1; fi
done

start pypi 'only the missing file of a partial upload is published'
publish "${names[0]}"; attest "${names[0]}"
check; says true; left "${names[1]} "

start pypi 'one bad file stops the whole release'
publish "${names[@]}"; attest "${names[0]}"
stops

start pypi 'a published file that this commit does not build stops'
publish "${names[@]}" pmsec-2026.12.0-extra.whl
for name in "${names[@]}" pmsec-2026.12.0-extra.whl; do attest "$name"; done
stops

# The check comes before the attestation, and both later steps depend on it.
for registry in npm pypi; do
  step="$registry: workflow order"
  workflow="$root/.github/workflows/pmsec-release-$registry.yml"
  order=$(grep -oE "verify-published\.sh $registry|actions/attest-build-provenance|run: npm publish|pypa/gh-action-pypi-publish" "$workflow" | tr '\n' ' ')
  case "$order" in
    "verify-published.sh $registry actions/attest-build-provenance run: npm publish " | \
      "verify-published.sh $registry actions/attest-build-provenance pypa/gh-action-pypi-publish ") ;;
    *) echo "unexpected steps: $order" >&2; exit 1 ;;
  esac
  [[ "$(grep -cF "if: steps.registry.outputs.publish == 'true'" "$workflow")" == 2 ]]
done
echo 'published version tests passed'
