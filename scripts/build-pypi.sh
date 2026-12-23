#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../python"
constraints=../.github/pypi/requirements.txt
[[ "$(uv --version | awk '{print $2}')" == "$(sed -n 's/^uv==//p' "$constraints")" ]]
SOURCE_DATE_EPOCH=$(git log -1 --format=%ct)
export SOURCE_DATE_EPOCH
uv build --no-cache --python 3.12 --build-constraint "$constraints" --out-dir "$1"
