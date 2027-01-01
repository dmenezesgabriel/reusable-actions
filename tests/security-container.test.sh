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

# Print the YAML block of the step named $1 (from its name to the next step).
extract_step() {
  local name=$1
  awk -v name="      - name: $name" '
    $0 == name { found = 1; print; next }
    found && /^      - / { exit }
    found { print }
  ' "$WORKFLOW"
}

# Every uses: must be an actions/* or github/* action pinned to a 40-hex SHA
# with a # vX.Y.Z comment. Handles quoted values too.
uses_allowlist_ok() {
  local file=$1 lineno=0 raw value failed=0
  while IFS= read -r raw || [[ -n $raw ]]; do
    lineno=$((lineno + 1))
    [[ $raw =~ ^[[:space:]]*(-[[:space:]]+)?uses:[[:space:]]*(.*)$ ]] || continue
    value=${BASH_REMATCH[2]}
    value=${value%"${value##*[![:space:]]}"}
    if [[ $value =~ ^\"(actions|github)/[A-Za-z0-9._/-]+@[0-9a-f]{40}\"[[:space:]]+#[[:space:]]+v[0-9]+\.[0-9]+\.[0-9]+([-.+][0-9A-Za-z.-]+)?$ ]]; then continue; fi
    if [[ $value =~ ^\'(actions|github)/[A-Za-z0-9._/-]+@[0-9a-f]{40}\'[[:space:]]+#[[:space:]]+v[0-9]+\.[0-9]+\.[0-9]+([-.+][0-9A-Za-z.-]+)?$ ]]; then continue; fi
    if [[ $value =~ ^(actions|github)/[A-Za-z0-9._/-]+@[0-9a-f]{40}[[:space:]]+#[[:space:]]+v[0-9]+\.[0-9]+\.[0-9]+([-.+][0-9A-Za-z.-]+)?$ ]]; then continue; fi
    echo "line ${lineno}: disallowed or unpinned uses: ${value}" >&2
    failed=1
  done < "$file"
  return "$failed"
}

db_cache_step_has_restore_keys() {
  grep -q "restore-keys" < <(extract_step "Restore vulnerability DB cache")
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

hex64() {
  local out="" _i
  for _i in {1..64}; do out+=$1; done
  printf '%s' "$out"
}

# Cache key tracks OS, pinned grype and the current DB checksum; an unreachable
# or malformed listing falls back to no cache key instead of a stale one.
test_cache_key_script() {
  local script="$SCRATCH/db-key.sh" temp="$SCRATCH/db-key-runner"
  extract_run "Resolve vulnerability DB cache key" "$script"
  mkdir -p "$temp/bin"
  cat > "$temp/bin/curl" <<'FAKE'
#!/usr/bin/env bash
if [[ ${FAKE_CURL_FAIL:-0} -eq 1 ]]; then exit 22; fi
out=""
while [[ $# -gt 0 ]]; do
  if [[ $1 == -o ]]; then out=$2; shift 2; continue; fi
  shift
done
printf '%s' "$FAKE_BODY" > "$out"
FAKE
  chmod +x "$temp/bin/curl"
  run_key() {
    : > "$temp/out"
    FAKE_BODY=$1 FAKE_CURL_FAIL=${2:-0} RUNNER_OS=Linux GRYPE_VERSION=0.124.0 \
      DB_LISTING_URL=https://example.invalid/latest.json \
      GITHUB_OUTPUT="$temp/out" PATH="$temp/bin:$PATH" bash "$script" 2>&1
  }
  local out a b
  a=$(hex64 a) b=$(hex64 b)
  out=$(run_key "{\"checksum\":\"sha256:${a}\"}")
  check "cache key names OS, grype and DB checksum" contains "$out" \
    "grype-db-Linux-0.124.0-${a}"
  check "cache key is written to GITHUB_OUTPUT" grep -qx "key=grype-db-Linux-0.124.0-${a}" "$temp/out"
  out=$(run_key "{\"checksum\":\"sha256:${b}\"}")
  check "a new DB checksum changes the key" contains "$out" \
    "grype-db-Linux-0.124.0-${b}"
  out=$(run_key '{"checksum":"sha256:dead"}')
  check "malformed checksum falls back to no cache" grep -qx "key=" "$temp/out"
  check "malformed checksum is reported" contains "$out" "No valid DB checksum"
  out=$(run_key "" 1)
  check "unreachable listing falls back to no cache" grep -qx "key=" "$temp/out"
  check "unreachable listing is reported" contains "$out" "Could not fetch"
  check "DB cache step is present" grep -q "actions/cache@" <(extract_step "Restore vulnerability DB cache")
  check "DB cache has no restore-keys" fails db_cache_step_has_restore_keys
  check "cache restore is skipped when key is empty" grep -q \
    "if: \${{ steps.db-key.outputs.key != '' }}" "$WORKFLOW"
  check "db_cache input defaults to true" awk \
    '/^      db_cache:$/ { f = 1; next }
     f && /^      [a-z_]+:$/ { f = 0 }
     f && /^        default: true$/ { ok = 1 }
     END { exit !ok }' "$WORKFLOW"
  # shellcheck disable=SC2016 # the awk program matches a literal ${{ }} expression
  check "db_cache=false skips the key step, which skips the cache" awk \
    '$0 == "        id: db-key" { getline; ok = ($0 == "        if: ${{ inputs.db_cache }}") }
     END { exit !ok }' "$WORKFLOW"
  check "cache uses pinned actions/cache v6.1.0" grep -q \
    "actions/cache@55cc8345863c7cc4c66a329aec7e433d2d1c52a9 # v6.1.0" "$WORKFLOW"
  check "workflow exposes the DB cache key to CI" grep -qF \
    "db_cache_key: \${{ steps.db-key.outputs.key }}" "$WORKFLOW"
}

# Buildx layer cache is opt-in and can never be enabled for tag refs or
# release events.
test_build_mode_script() {
  local script="$SCRATCH/build-mode.sh" temp="$SCRATCH/build-mode-runner"
  extract_run "Choose build mode" "$script"
  mkdir -p "$temp"
  run_mode() {
    : > "$temp/out"
    BUILDX_CACHE=$1 REF_TYPE=$2 EVENT_NAME=$3 GITHUB_OUTPUT="$temp/out" bash "$script" >/dev/null
    cat "$temp/out"
  }
  check "default buildx_cache=false uses plain docker build" \
    test "$(run_mode false branch push)" = "buildx=false"
  check "buildx_cache=true on a PR enables Buildx" \
    test "$(run_mode true branch pull_request)" = "buildx=true"
  check "buildx_cache=true on a branch enables Buildx" \
    test "$(run_mode true branch workflow_dispatch)" = "buildx=true"
  check "buildx_cache=true on a tag is forced off" \
    test "$(run_mode true tag push)" = "buildx=false"
  check "buildx_cache=true on a release event is forced off" \
    test "$(run_mode true branch release)" = "buildx=false"
  check "buildx_cache=true on a tag release is forced off" \
    test "$(run_mode true tag release)" = "buildx=false"
  check "buildx input defaults to false" awk \
    '/^      buildx_cache:$/ { f = 1; next }
     f && /^      [a-z_]+:$/ { f = 0 }
     f && /^        default: false$/ { ok = 1 }
     END { exit !ok }' "$WORKFLOW"
  check "plain docker build runs when Buildx is off" grep -q \
    "if: \${{ steps.build-mode.outputs.buildx != 'true' }}" "$WORKFLOW"
}

# Every uses: stays inside the allowlist of a caller that permits only
# actions/* and github/*, pinned to a full SHA with a version comment.
test_container_uses_allowlist() {
  check "workflow uses: are only actions/* or github/* and pinned" \
    uses_allowlist_ok "$WORKFLOW"
  local unquoted="$SCRATCH/uses-docker.yml" quoted="$SCRATCH/uses-docker-quoted.yml"
  local out status=0
  sed 's|actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1|docker/setup-buildx-action@f87e5991a6d7451dcb8d9637bfbc97413f497069 # v4.4.1|' \
    "$WORKFLOW" > "$unquoted"
  out=$(uses_allowlist_ok "$unquoted" 2>&1) || status=$?
  check "unquoted docker action fails allowlist check" test "$status" -ne 0
  check "unquoted docker action failure names the action" contains "$out" \
    "docker/setup-buildx-action@f87e5991a6d7451dcb8d9637bfbc97413f497069"
  sed 's|uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1|uses: "docker/setup-buildx-action@f87e5991a6d7451dcb8d9637bfbc97413f497069" # v4.4.1|' \
    "$WORKFLOW" > "$quoted"
  status=0
  out=$(uses_allowlist_ok "$quoted" 2>&1) || status=$?
  check "quoted docker action fails allowlist check" test "$status" -ne 0
  check "quoted docker action failure names the action" contains "$out" \
    "docker/setup-buildx-action@f87e5991a6d7451dcb8d9637bfbc97413f497069"
  sed 's|actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1|actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b|' \
    "$WORKFLOW" > "$SCRATCH/uses-short-sha.yml"
  status=0
  out=$(uses_allowlist_ok "$SCRATCH/uses-short-sha.yml" 2>&1) || status=$?
  check "short SHA fails allowlist check" test "$status" -ne 0
  check "short SHA failure names the line" contains "$out" "disallowed or unpinned uses"
}

# The cache key hashes the build inputs and changes with the commit; values
# with slashes or spaces never reach the cache key raw.
test_buildx_cache_key_script() {
  local script="$SCRATCH/buildx-key.sh" temp="$SCRATCH/buildx-key-runner"
  extract_run "Resolve Buildx cache key" "$script"
  mkdir -p "$temp"
  local sha
  sha=$(printf 'a%.0s' {1..40})
  run_key() {
    : > "$temp/out"
    env DOCKERFILE="$1" CONTEXT="$2" TARGET="$3" RUNNER_OS=Linux GITHUB_SHA="$sha" \
      GITHUB_OUTPUT="$temp/out" bash "$script" >/dev/null
    cat "$temp/out"
  }
  local out key1 key2 key3
  out=$(run_key "images/app/Dockerfile" "." "")
  check "cache key has buildx prefix, OS, sha256 scope and commit" grep -Eq \
    "^key=buildx-Linux-[0-9a-f]{64}-${sha}$" "$temp/out"
  check "cache restore prefix ends before the commit" grep -Eq \
    "^restore-key=buildx-Linux-[0-9a-f]{64}-$" "$temp/out"
  key1=$(sed -n 's/^key=//p' "$temp/out")
  out=$(run_key "images/app/Dockerfile" "." "runtime")
  key2=$(sed -n 's/^key=//p' "$temp/out")
  check "a different target gets a different cache key" test "$key1" != "$key2"
  out=$(run_key "images/other/Dockerfile" "." "runtime")
  key3=$(sed -n 's/^key=//p' "$temp/out")
  check "a different Dockerfile gets a different cache key" test "$key2" != "$key3"
  out=$(run_key "dir with spaces/Docker file" "." "")
  check "unsafe input characters stay out of the key" grep -Eq \
    "^key=buildx-Linux-[0-9a-f]{64}-${sha}$" "$temp/out"
  check "cache key has no spaces" fails grep -q " " "$temp/out"
}

# The Buildx build step uses a pinned docker-container builder, loads the
# image under the scan tag, honours target, reads and writes a local cache in
# fresh directories, and propagates a failing build.
test_buildx_script() {
  local script="$SCRATCH/buildx.sh" temp="$SCRATCH/buildx-runner"
  extract_run "Build target image with Buildx cache" "$script"
  mkdir -p "$temp/runner"
  cat > "$temp/docker" <<'FAKE'
#!/usr/bin/env bash
echo "docker $*" >> "$FAKE_LOG"
if [[ $1 == buildx && $2 == create ]]; then exit 0; fi
if [[ $1 == buildx && $2 == build ]]; then
  if [[ ${FAKE_DOCKER_FAIL:-0} -ne 0 ]]; then
    echo "fake build failed" >&2
    exit "${FAKE_DOCKER_FAIL}"
  fi
  dest=""
  for arg in "$@"; do
    if [[ $arg == type=local,dest=*,* ]]; then
      dest=${arg#type=local,dest=}
      dest=${dest%%,*}
    fi
  done
  if [[ -n $dest ]]; then
    mkdir -p "$dest"
    printf '%s\n' "${FAKE_CACHE_MARKER:-fresh}" > "$dest/index.json"
    printf '%s\n' blob > "$dest/blob"
  fi
  exit 0
fi
echo "unexpected docker invocation: $*" >&2
exit 90
FAKE
  chmod +x "$temp/docker"
  run_build() {
    : > "$temp/docker.log"
    env PATH="$temp:$PATH" FAKE_LOG="$temp/docker.log" RUNNER_TEMP="$temp/runner" \
      DOCKERFILE=Dockerfile CONTEXT=/ctx IMAGE_TAG=img:test BUILDKIT_IMAGE=pinned-kit \
      "$@" bash "$script"
  }
  run_build TARGET=
  check "buildx uses a docker-container builder with the pinned BuildKit image" \
    grep -q -- "buildx create --name grype-scan --driver docker-container --driver-opt image=pinned-kit --use" "$temp/docker.log"
  check "buildx loads the image under the scan tag" \
    grep -q -- "buildx build --load -f Dockerfile --tag img:test" "$temp/docker.log"
  check "target unset omits --target" fails grep -q -- "--target" "$temp/docker.log"
  check "cache miss omits --cache-from" fails grep -q -- "--cache-from" "$temp/docker.log"
  check "cache-to writes a fresh local directory" \
    grep -q -- "--cache-to type=local,dest=${temp}/runner/buildx-cache-fresh,mode=max" "$temp/docker.log"
  check "successful build moves the fresh cache into place" \
    grep -qx fresh "$temp/runner/buildx-cache/index.json"

  mkdir -p "$temp/runner/buildx-cache"
  printf 'old\n' > "$temp/runner/buildx-cache/stale-blob"
  printf 'old\n' > "$temp/runner/buildx-cache/index.json"
  run_build TARGET=builder FAKE_CACHE_MARKER=new
  check "target set passes --target" grep -q -- "--target builder" "$temp/docker.log"
  check "restored cache is passed with --cache-from" \
    grep -q -- "--cache-from type=local,src=${temp}/runner/buildx-cache " "$temp/docker.log"
  check "build context is passed last" grep -q -- " /ctx$" "$temp/docker.log"
  check "old local cache files are replaced, not accumulated" \
    fails test -e "$temp/runner/buildx-cache/stale-blob"
  check "rebuilt cache is moved into place" \
    grep -qx new "$temp/runner/buildx-cache/index.json"

  local status=0
  run_build TARGET= FAKE_DOCKER_FAIL=42 > "$SCRATCH/buildx-fail.out" 2>&1 || status=$?
  check "failing build exits non-zero" test "$status" -ne 0
  check "failing build keeps the build failure message" \
    contains "$(cat "$SCRATCH/buildx-fail.out")" "fake build failed"
  check "Buildx restore runs only in Buildx mode" grep -q \
    "if: \${{ steps.build-mode.outputs.buildx == 'true' }}" <(extract_step "Restore Buildx layer cache")
  check "Buildx build runs only in Buildx mode" grep -q \
    "if: \${{ steps.build-mode.outputs.buildx == 'true' }}" <(extract_step "Build target image with Buildx cache")
}

# Live negative control: builds the pinned vulnerable fixture and runs the
# workflow's real scan script against it. Enabled only when the CI job sets
# RUN_LIVE_NEGATIVE_CONTROL=1.
test_live_negative_control() {
  local install="$SCRATCH/live-install.sh" scan="$SCRATCH/live-scan.sh"
  local tag="security-container-negative:local" version sha out status=0
  extract_run "Install pinned grype" "$install"
  extract_run "Scan image for fixed CVEs" "$scan"
  version=$(awk '/^      GRYPE_VERSION:/ { gsub(/"/, "", $2); print $2 }' "$WORKFLOW")
  sha=$(awk '/^      GRYPE_SHA256:/ { gsub(/"/, "", $2); print $2 }' "$WORKFLOW")
  : "${RUNNER_TEMP:?RUN_LIVE_NEGATIVE_CONTROL needs RUNNER_TEMP}"
  RUNNER_TEMP="$RUNNER_TEMP" GRYPE_VERSION="$version" GRYPE_SHA256="$sha" \
    bash "$install" > /dev/null
  docker build -q -f "$REPO_ROOT/tests/fixtures/vulnerable.Dockerfile" \
    --tag "$tag" "$REPO_ROOT/tests/fixtures" > /dev/null
  out=$(RUNNER_TEMP="$RUNNER_TEMP" IMAGE_TAG="$tag" FAIL_ON=medium \
    bash "$scan" 2>&1) || status=$?
  check "negative control exits 2" test "$status" -eq 2
  check "negative control reports CVE-2021-36159" contains "$out" "CVE-2021-36159"
}

test_vulnerable_fixture_is_pinned() {
  check "vulnerable fixture pins its base digest" grep -Eq \
    '^FROM alpine:3\.14\.0@sha256:[0-9a-f]{64}$' \
    "$REPO_ROOT/tests/fixtures/vulnerable.Dockerfile"
}

test_grype_runs_on_pull_requests
test_scan_script
test_install_script
test_cache_key_script
test_build_mode_script
test_container_uses_allowlist
test_buildx_cache_key_script
test_buildx_script
test_vulnerable_fixture_is_pinned
if [[ ${RUN_LIVE_NEGATIVE_CONTROL:-0} == 1 ]]; then
  test_live_negative_control
fi

[[ $FAILURES -eq 0 ]] || { echo "$FAILURES check(s) failed"; exit 1; }
echo "all checks passed"
