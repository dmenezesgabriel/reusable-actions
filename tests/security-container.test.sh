#!/usr/bin/env bash
# Behaviour tests for .github/workflows/security-container.yml. Workflow
# `run:` bodies are extracted from the real YAML and executed in a scratch
# directory with fake binaries, so nothing leaves the machine. Run:
# tests/security-container.test.sh
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
WORKFLOW="$REPO_ROOT/.github/workflows/security-container.yml"
SCRATCH=$(mktemp -d)
trap 'rm -rf "$SCRATCH"' EXIT
FAILURES=0

check() {
  local label=$1; shift
  if "$@" > /dev/null 2>&1; then echo "ok   - $label"; return; fi
  echo "FAIL - $label"; FAILURES=$((FAILURES + 1))
}

contains() { [[ $1 == *"$2"* ]]; }
fails() { ! "$@"; }

# Extract the run block of the step named $1 from the workflow into $2,
# stripping the YAML indentation.
extract_run() {
  local name=$1 dest=$2
  awk -v name="      - name: $name" '
    $0 == name { found = 1; next }
    found && /^        run: \|$/ { in_run = 1; next }
    in_run && /^          / { sub(/^          /, ""); print; next }
    in_run { exit }
  ' "$WORKFLOW" > "$dest"
  [[ -s $dest ]] || { echo "could not extract run block for '$name'" >&2; return 2; }
}

# The grype job must run on pull_request events; callers that want to skip it
# guard at their own call site.
test_grype_runs_on_pull_requests() {
  local job="$SCRATCH/grype-job.yml"
  awk '/^  grype:$/ { f = 1 } f { print } f && /^  [a-z0-9_-]+:$/ && !/^  grype:$/ { exit }' \
    "$WORKFLOW" > "$job"
  check "grype job has no event guard" fails grep -Eq '^    if:' "$job"
}

# The scan script keeps the fixed-only and severity gate arguments and does not
# swallow a failing grype exit.
test_scan_script() {
  local script="$SCRATCH/scan.sh" temp="$SCRATCH/scan-runner"
  extract_run "Scan image for fixed CVEs" "$script"
  mkdir -p "$temp"
  cat > "$temp/grype" <<'FAKE'
#!/usr/bin/env bash
echo "grype $*"
if [[ ${FAKE_GRYPE_EXIT:-0} -ne 0 ]]; then
  echo "FAKE-CVE-2026-0001 High" >&2
  exit "$FAKE_GRYPE_EXIT"
fi
FAKE
  chmod +x "$temp/grype"
  local out
  out=$(RUNNER_TEMP="$temp" IMAGE_TAG=img:test FAIL_ON=medium bash "$script" 2>&1)
  check "scan passes docker image, --only-fixed and --fail-on" contains "$out" \
    "docker:img:test --only-fixed --fail-on medium"
  out=$(RUNNER_TEMP="$temp" IMAGE_TAG=img:test FAIL_ON=high FAKE_GRYPE_EXIT=1 \
    bash "$script" 2>&1 || true)
  local status=0
  RUNNER_TEMP="$temp" IMAGE_TAG=img:test FAIL_ON=high FAKE_GRYPE_EXIT=1 \
    bash "$script" > "$SCRATCH/scan.out" 2>&1 || status=$?
  check "scan propagates non-zero exit" test "$status" -ne 0
  check "scan keeps grype's findings output" contains "$out" "FAKE-CVE-2026-0001 High"
}

# The install script retries all curl errors and still enforces the checksum.
test_install_script() {
  local script="$SCRATCH/install.sh" temp="$SCRATCH/install-runner"
  extract_run "Install pinned grype" "$script"
  mkdir -p "$temp/bin" "$temp/stage"
  printf '#!/usr/bin/env bash\necho fake grype\n' > "$temp/stage/grype"
  chmod +x "$temp/stage/grype"
  local source="$temp/src/grype_0.124.0_linux_amd64.tar.gz"
  mkdir -p "$temp/src"
  tar -czf "$source" -C "$temp/stage" grype
  local good bad
  good=$(sha256sum "$source" | cut -d' ' -f1)
  bad=$(sha256sum /dev/null | cut -d' ' -f1)
  cat > "$temp/bin/curl" <<FAKE
#!/usr/bin/env bash
echo "curl \$*" >> "$temp/curl.log"
while [[ \$# -gt 0 ]]; do
  if [[ \$1 == -o ]]; then cp "$source" "\$2"; fi
  shift
done
FAKE
  chmod +x "$temp/bin/curl"
  RUNNER_TEMP="$temp" GRYPE_VERSION=0.124.0 GRYPE_SHA256="$good" \
    PATH="$temp/bin:$PATH" bash "$script"
  check "install uses retry-all-errors" grep -q -- "--retry-all-errors" "$temp/curl.log"
  check "install extracts grype" test -x "$temp/grype"
  local out status=0
  RUNNER_TEMP="$temp" GRYPE_VERSION=0.124.0 GRYPE_SHA256="$bad" \
    PATH="$temp/bin:$PATH" bash "$script" > "$SCRATCH/install.out" 2>&1 || status=$?
  out=$(cat "$SCRATCH/install.out")
  check "install rejects a wrong checksum" test "$status" -ne 0
  check "install names the checksum failure" contains "$out" "FAILED"
}

test_grype_runs_on_pull_requests
test_scan_script
test_install_script

[[ $FAILURES -eq 0 ]] || { echo "$FAILURES check(s) failed"; exit 1; }
echo "all checks passed"
