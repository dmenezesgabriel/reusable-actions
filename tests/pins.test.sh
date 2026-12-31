#!/usr/bin/env bash
# Pin consistency tests: the uv version and Linux/X64 checksum duplicated in
# actions/setup-uv and the spec/doc framework workflows must agree. The
# self-tests copy the files, drift one, and assert the checker goes red.
# Run: tests/pins.test.sh
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SCRATCH=$(mktemp -d)
trap 'rm -rf "$SCRATCH"' EXIT
FAILURES=0

action_version() {
  awk '
    /^  uv-version:/ { block = 1; next }
    block && /^    default:/ {
      line = $0
      sub(/.*default:[[:space:]]*"/, "", line)
      sub(/".*/, "", line)
      print line
      exit
    }
  ' "$1"
}

action_x64_checksum() {
  local version=$1 file=$2
  awk -v key="Linux/X64/${version}) checksum=" '
    index($0, key) {
      line = substr($0, index($0, key) + length(key))
      sub(/[^0-9a-f].*/, "", line)
      print line
      exit
    }
  ' "$file"
}

workflow_field() {
  local file=$1 field=$2
  awk -v field="$field" '
    /astral-sh\/setup-uv@/ { block = 1; next }
    block && $0 ~ "^[[:space:]]+" field ":" {
      line = $0
      sub(".*" field ":[[:space:]]*\"", "", line)
      sub("\".*", "", line)
      print line
      exit
    }
    block && /^      - / { exit }
  ' "$file"
}

check_pins() {
  local root=$1 failures=0
  local action="$root/actions/setup-uv/action.yml"
  local spec="$root/.github/workflows/spec-framework.yml"
  local doc="$root/.github/workflows/doc-framework.yml"
  local av sv dv ac sc dc

  av=$(action_version "$action")
  ac=$(action_x64_checksum "$av" "$action")
  sv=$(workflow_field "$spec" version)
  sc=$(workflow_field "$spec" checksum)
  dv=$(workflow_field "$doc" version)
  dc=$(workflow_field "$doc" checksum)

  if [[ -z $av ]]; then
    echo "FAIL - setup-uv: could not read the uv-version default" >&2
    failures=$((failures + 1))
  fi
  if [[ -z $ac ]]; then
    echo "FAIL - setup-uv: no built-in Linux/X64 checksum for uv '$av'" >&2
    failures=$((failures + 1))
  fi
  if [[ $sv != "$av" ]]; then
    echo "FAIL - spec-framework.yml: uv-version '$sv' != setup-uv '$av'" >&2
    failures=$((failures + 1))
  fi
  if [[ $dv != "$av" ]]; then
    echo "FAIL - doc-framework.yml: uv-version '$dv' != setup-uv '$av'" >&2
    failures=$((failures + 1))
  fi
  if [[ $sc != "$ac" ]]; then
    echo "FAIL - spec-framework.yml: checksum '$sc' != setup-uv x64 '$ac'" >&2
    failures=$((failures + 1))
  fi
  if [[ $dc != "$ac" ]]; then
    echo "FAIL - doc-framework.yml: checksum '$dc' != setup-uv x64 '$ac'" >&2
    failures=$((failures + 1))
  fi
  [[ $failures -eq 0 ]]
}

copy_root() {
  local dest=$1
  mkdir -p "$dest/actions/setup-uv" "$dest/.github/workflows"
  cp "$REPO_ROOT/actions/setup-uv/action.yml" "$dest/actions/setup-uv/action.yml"
  cp "$REPO_ROOT/.github/workflows/spec-framework.yml" "$dest/.github/workflows/spec-framework.yml"
  cp "$REPO_ROOT/.github/workflows/doc-framework.yml" "$dest/.github/workflows/doc-framework.yml"
}

if check_pins "$REPO_ROOT"; then
  echo "ok   - uv version and x64 checksum agree across setup-uv and both framework workflows"
else
  FAILURES=$((FAILURES + 1))
fi

# Version drift in one workflow: must fail, naming the file and mismatch.
copy_root "$SCRATCH/version-drift"
sed -i 's/version: ".*"/version: "0.0.0-drift"/' \
  "$SCRATCH/version-drift/.github/workflows/doc-framework.yml"
if out=$(check_pins "$SCRATCH/version-drift" 2>&1); then
  echo "FAIL - self-test: doc-framework.yml version drift was not detected"
  FAILURES=$((FAILURES + 1))
elif [[ $out != *"FAIL - doc-framework.yml: uv-version '0.0.0-drift' != setup-uv"* ]]; then
  echo "FAIL - self-test: version drift failed without the expected message: $out"
  FAILURES=$((FAILURES + 1))
else
  echo "ok   - self-test: doc-framework.yml version drift is detected"
fi

# Checksum drift in one workflow: must fail, naming the file and mismatch.
copy_root "$SCRATCH/checksum-drift"
sed -i 's/checksum: ".*"/checksum: "0000000000000000000000000000000000000000000000000000000000000000"/' \
  "$SCRATCH/checksum-drift/.github/workflows/spec-framework.yml"
if out=$(check_pins "$SCRATCH/checksum-drift" 2>&1); then
  echo "FAIL - self-test: spec-framework.yml checksum drift was not detected"
  FAILURES=$((FAILURES + 1))
elif [[ $out != *"FAIL - spec-framework.yml: checksum '0"*" != setup-uv x64"* ]]; then
  echo "FAIL - self-test: checksum drift failed without the expected message: $out"
  FAILURES=$((FAILURES + 1))
else
  echo "ok   - self-test: spec-framework.yml checksum drift is detected"
fi

[[ $FAILURES -eq 0 ]] || { echo "$FAILURES check(s) failed"; exit 1; }
echo "all checks passed"
