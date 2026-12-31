#!/usr/bin/env bash
# Behaviour tests for the gitleaks and opengrep jobs in
# .github/workflows/security-repo.yml. The real `run:` bodies are extracted from
# the workflow and executed against temporary git repositories and fixtures
# with the pinned binaries, so nothing is a copy of the shipped script.
# Run: tests/security-repo.test.sh
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
WORKFLOW="$REPO_ROOT/.github/workflows/security-repo.yml"
SCRATCH=$(mktemp -d)
trap 'rm -rf "$SCRATCH"' EXIT
FAILURES=0

CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/reusable-actions/tests"
mkdir -p "$CACHE_DIR"

check() {
  local label=$1
  shift
  if "$@" > /dev/null 2>&1; then
    echo "ok   - $label"
    return
  fi
  echo "FAIL - $label"
  FAILURES=$((FAILURES + 1))
}

contains() { [[ $1 == *"$2"* ]]; }
not_contains() { [[ $1 != *"$2"* ]]; }
fails() { ! "$@"; }

workflow_env_value() {
  local key=$1 value
  value=$(sed -nE "s/^[[:space:]]+${key}: \"([^\"]+)\".*/\1/p" "$WORKFLOW" | head -n 1)
  if [ -z "$value" ]; then
    echo "missing env pin ${key} in ${WORKFLOW}" >&2
    exit 2
  fi
  printf '%s\n' "$value"
}

workflow_input_default() {
  local name=$1 value
  value=$(awk -v want="$name" '
    /^    inputs:/ { in_inputs = 1; next }
    in_inputs && /^    [^ ]/ { in_inputs = 0 }
    in_inputs && $0 ~ "^      " want ":" { found = 1; next }
    found && /^        default: / { sub(/^        default: /, ""); print; exit }
  ' "$WORKFLOW")
  if [ -z "$value" ]; then
    echo "missing input default for ${name} in ${WORKFLOW}" >&2
    exit 2
  fi
  printf '%s\n' "$value"
}

# Extract a step's `run:` block by its `- name:` from the real workflow.
extract_step() {
  local step=$1 out=$2
  awk -v want="$step" '
    /^      - name: / {
      name = $0
      sub(/^      - name: /, "", name)
      in_step = (name == want)
      next
    }
    in_step && /^        run: \|$/ { in_run = 1; next }
    in_run {
      if ($0 ~ /^          /) { sub(/^          /, "", $0); print; next }
      if ($0 ~ /^[[:space:]]*$/) { print ""; next }
      exit
    }
  ' "$WORKFLOW" > "$out"
  if ! grep -q '[^[:space:]]' "$out"; then
    echo "could not extract run block for step '${step}'" >&2
    exit 2
  fi
}

ensure_gitleaks() {
  local version sha dest tmp archive
  version=$(workflow_env_value GITLEAKS_VERSION)
  sha=$(workflow_env_value GITLEAKS_SHA256)
  dest="$CACHE_DIR/gitleaks-${version}"
  if [ ! -x "$dest" ]; then
    tmp="$dest.download"
    archive="$CACHE_DIR/gitleaks_${version}_linux_x64.tar.gz"
    curl -fsSL --retry 3 -o "$archive" \
      "https://github.com/gitleaks/gitleaks/releases/download/v${version}/gitleaks_${version}_linux_x64.tar.gz"
    echo "${sha}  ${archive}" | sha256sum -c - >&2
    tar -xzf "$archive" -C "$CACHE_DIR" gitleaks
    mv "$CACHE_DIR/gitleaks" "$dest"
    chmod +x "$dest"
    rm -f "$archive" "$tmp"
  fi
  if [ "$("$dest" version)" != "$version" ]; then
    echo "cached gitleaks at ${dest} does not report version ${version}" >&2
    exit 2
  fi
  GITLEAKS_BIN="$dest"
}

workflow_opengrep_asset() {
  local asset
  asset=$(grep -oE 'github\.com/opengrep/opengrep/releases/download/v\$\{OPENGREP_VERSION\}/[^"]+' "$WORKFLOW" | head -n 1)
  asset=${asset##*/}
  if [ -z "$asset" ]; then
    echo "missing opengrep asset URL in ${WORKFLOW}" >&2
    exit 2
  fi
  printf '%s\n' "$asset"
}

ensure_opengrep() {
  local version sha dest archive asset
  version=$(workflow_env_value OPENGREP_VERSION)
  sha=$(workflow_env_value OPENGREP_SHA256)
  asset=$(workflow_opengrep_asset)
  dest="$CACHE_DIR/opengrep-${version}"
  if [ ! -x "$dest" ]; then
    archive="$CACHE_DIR/opengrep_${version}_download"
    curl -fsSL --retry 3 --retry-all-errors -o "$archive" \
      "https://github.com/opengrep/opengrep/releases/download/v${version}/${asset}"
    echo "${sha}  ${archive}" | sha256sum -c - >&2
    mv "$archive" "$dest"
    chmod +x "$dest"
  fi
  if [[ $("$dest" --version 2>&1) != *"$version"* ]]; then
    echo "cached opengrep at ${dest} does not report version ${version}" >&2
    exit 2
  fi
  OPENGREP_BIN="$dest"
}

ensure_rules() {
  local sha dest
  sha=$(workflow_env_value OPENGREP_RULES_SHA)
  dest="$CACHE_DIR/opengrep-rules-${sha}"
  if [ ! -d "$dest/.git" ]; then
    rm -rf "$dest"
    git init --quiet "$dest"
    git -C "$dest" fetch --quiet --depth 1 \
      https://github.com/opengrep/opengrep-rules.git "$sha"
    git -C "$dest" checkout --quiet FETCH_HEAD
  fi
  if [ "$(git -C "$dest" rev-parse HEAD)" != "$sha" ]; then
    echo "cached opengrep-rules at ${dest} does not match ${sha}" >&2
    exit 2
  fi
  RULES_DIR="$dest"
}

new_repo() {
  git init --quiet --initial-branch=main "$1"
  git -C "$1" config user.name "Repo User"
  git -C "$1" config user.email "repo-user@example.invalid"
}

commit_all() {
  local repo=$1 message=$2 name=${3:-Test Author} email=${4:-test-author@example.invalid}
  git -C "$repo" add -A
  git -C "$repo" -c user.name="$name" -c user.email="$email" \
    commit --quiet -m "$message"
}

# Build the synthetic token at runtime so no secret-shaped literal is committed.
leak_value() {
  printf 'ghp_%s%s%s%s' 'A1b2C3d4' 'E5f6G7h8' 'I9j0K1l2' 'M3n4O5p6Q7r8'
}

write_leak_file() {
  printf 'token = "%s"\n' "$(leak_value)" > "$1"
}

new_runner() {
  local runner=$1
  rm -rf "$runner"
  mkdir -p "$runner"
  ln -s "$GITLEAKS_BIN" "$runner/gitleaks"
}

GL_OUT=""
GL_RC=0
invoke_gitleaks() {
  local script=$1 repo=$2 runner=$3 event=$4 base=${5:-} head=${6:-}
  local rc=0
  env RUNNER_TEMP="$runner" bash "$SCRATCH/gitleaks-parser.sh"
  GL_OUT=$(cd "$repo" && env \
    RUNNER_TEMP="$runner" \
    EVENT_NAME="$event" \
    BASE_SHA="$base" \
    HEAD_SHA="$head" \
    bash "$script" 2>&1) || rc=$?
  GL_RC=$rc
}

# a) Secret only on an unrelated branch: full history catches it, PR range does not.
test_pr_mode_ignores_unrelated_branch_secret() {
  local repo="$SCRATCH/repo-a" runner="$SCRATCH/runner-a" base head old_rc=0
  new_repo "$repo"
  new_runner "$runner"
  printf 'base\n' > "$repo/app.txt"
  commit_all "$repo" "base"
  base=$(git -C "$repo" rev-parse HEAD)
  git -C "$repo" switch --quiet -c unrelated
  write_leak_file "$repo/unrelated.txt"
  commit_all "$repo" "secret on unrelated branch"
  git -C "$repo" switch --quiet main
  printf 'pr change\n' >> "$repo/app.txt"
  commit_all "$repo" "pr change"
  head=$(git -C "$repo" rev-parse HEAD)

  (cd "$repo" && "$GITLEAKS_BIN" git --redact --no-banner --exit-code 1 . \
    > /dev/null 2>&1) || old_rc=$?
  check "old full-history scan is red for a secret on an unrelated branch" \
    test "$old_rc" -ne 0

  local i passes=0 range_logged=0
  for i in 1 2 3 4 5; do
    invoke_gitleaks "$SCRATCH/gitleaks-history.sh" "$repo" "$runner" pull_request "$base" "$head"
    if [ "$GL_RC" -eq 0 ]; then
      passes=$((passes + 1))
    else
      echo "  run ${i}: ${GL_OUT}" >&2
    fi
    if contains "$GL_OUT" "scanning 1 pull request commit(s) in ${base}..${head}"; then
      range_logged=$((range_logged + 1))
    fi
  done
  check "PR-mode history scan passes all 5 runs" test "$passes" -eq 5
  check "PR-mode log names the scanned commit range all 5 times" test "$range_logged" -eq 5
  check "PR-mode output does not contain the secret value" \
    not_contains "$GL_OUT" "$(leak_value)"
}

# b) Secret added in the PR range: red with triage details, redacted values only.
test_pr_mode_reports_finding_redacted() {
  local repo="$SCRATCH/repo-b" runner="$SCRATCH/runner-b" base head
  new_repo "$repo"
  new_runner "$runner"
  printf 'base\n' > "$repo/app.txt"
  commit_all "$repo" "base" "Base Author" "base-author@example.invalid"
  base=$(git -C "$repo" rev-parse HEAD)
  mkdir -p "$repo/leaks"
  write_leak_file "$repo/leaks/creds.txt"
  commit_all "$repo" "add creds" "Secret Author" "secret-author@example.invalid"
  head=$(git -C "$repo" rev-parse HEAD)

  invoke_gitleaks "$SCRATCH/gitleaks-history.sh" "$repo" "$runner" pull_request "$base" "$head"
  check "secret in PR range is red" test "$GL_RC" -ne 0
  check "finding prints the rule id" contains "$GL_OUT" "rule=github-pat"
  check "finding prints the file" contains "$GL_OUT" "file=leaks/creds.txt"
  check "finding prints the line" contains "$GL_OUT" "line=1"
  check "finding prints the commit" contains "$GL_OUT" "commit=${head}"
  check "finding prints the fingerprint" \
    contains "$GL_OUT" "fingerprint=${head}:leaks/creds.txt:github-pat:1"
  check "finding prints redacted secret and match" \
    contains "$GL_OUT" "secret=REDACTED match=REDACTED"
  check "secret value is absent from the output" \
    not_contains "$GL_OUT" "$(leak_value)"
  check "author name is absent from the output" \
    not_contains "$GL_OUT" "Secret Author"
  check "author email is absent from the output" \
    not_contains "$GL_OUT" "secret-author@example.invalid"
}

test_attacker_controlled_filename_is_sanitized() {
  local repo="$SCRATCH/repo-name" runner="$SCRATCH/runner-name" base head
  local name=$'evil\n::error::injected.txt'
  new_repo "$repo"
  new_runner "$runner"
  printf 'base\n' > "$repo/app.txt"
  commit_all "$repo" "base"
  base=$(git -C "$repo" rev-parse HEAD)
  write_leak_file "$repo/$name"
  git -C "$repo" add -- "$name"
  git -C "$repo" -c user.name="Test Author" -c user.email="test-author@example.invalid" \
    commit --quiet -m "add oddly named leak"
  head=$(git -C "$repo" rev-parse HEAD)

  invoke_gitleaks "$SCRATCH/gitleaks-history.sh" "$repo" "$runner" pull_request "$base" "$head"
  check "leak with an attacker-controlled filename is red" test "$GL_RC" -ne 0
  check "finding is still printed" contains "$GL_OUT" "rule=github-pat"
  check "workflow command syntax is neutralized" not_contains "$GL_OUT" "::error::"
  check "newline and colons in the filename are escaped" \
    contains "$GL_OUT" 'evil\n\u003a\u003aerror\u003a\u003ainjected.txt'
  check "no output line starts a workflow command" \
    fails grep -q '^::' <<< "$GL_OUT"
}

# c) Secret added and removed within the PR range: still red.
test_pr_mode_catches_secret_removed_within_range() {
  local repo="$SCRATCH/repo-c" runner="$SCRATCH/runner-c" base add_sha head
  new_repo "$repo"
  new_runner "$runner"
  printf 'base\n' > "$repo/app.txt"
  commit_all "$repo" "base"
  base=$(git -C "$repo" rev-parse HEAD)
  mkdir -p "$repo/leaks"
  write_leak_file "$repo/leaks/creds.txt"
  commit_all "$repo" "add leak"
  add_sha=$(git -C "$repo" rev-parse HEAD)
  rm -f "$repo/leaks/creds.txt"
  commit_all "$repo" "remove leak"
  head=$(git -C "$repo" rev-parse HEAD)

  invoke_gitleaks "$SCRATCH/gitleaks-history.sh" "$repo" "$runner" pull_request "$base" "$head"
  check "secret added then removed in the PR range is red" test "$GL_RC" -ne 0
  check "finding names the adding commit" contains "$GL_OUT" "commit=${add_sha}"
  check "finding names the leaked file" contains "$GL_OUT" "file=leaks/creds.txt"
  check "secret value is absent from the output" \
    not_contains "$GL_OUT" "$(leak_value)"
}

# d) Non-PR event with a secret in old history: full-history scan still red.
test_non_pr_event_scans_full_history() {
  local repo="$SCRATCH/repo-d" runner="$SCRATCH/runner-d" leak_sha head
  new_repo "$repo"
  new_runner "$runner"
  printf 'base\n' > "$repo/app.txt"
  commit_all "$repo" "base"
  mkdir -p "$repo/leaks"
  write_leak_file "$repo/leaks/creds.txt"
  commit_all "$repo" "old leak"
  leak_sha=$(git -C "$repo" rev-parse HEAD)
  rm -f "$repo/leaks/creds.txt"
  commit_all "$repo" "clean up"
  head=$(git -C "$repo" rev-parse HEAD)

  invoke_gitleaks "$SCRATCH/gitleaks-history.sh" "$repo" "$runner" push
  check "non-PR event with a secret in old history is red" test "$GL_RC" -ne 0
  check "full-history mode is logged" contains "$GL_OUT" "scanning full git history"
  check "finding names the old leak commit" contains "$GL_OUT" "commit=${leak_sha}"
  check "finding names the leaked file" contains "$GL_OUT" "file=leaks/creds.txt"
  check "secret value is absent from the output" \
    not_contains "$GL_OUT" "$(leak_value)"

  invoke_gitleaks "$SCRATCH/gitleaks-tree.sh" "$repo" "$runner" push
  check "tree scan passes when the secret is only in old history" test "$GL_RC" -eq 0
  check "tree scan output has no finding" not_contains "$GL_OUT" "gitleaks finding:"
  check "clean history head is ${head}" test -n "$head"
}

# e) Unresolvable or malformed base/head SHAs: fail closed.
test_pr_mode_fails_closed_on_bad_shas() {
  local repo="$SCRATCH/repo-e" runner="$SCRATCH/runner-e" base head missing
  missing="0000000000000000000000000000000000000000"
  new_repo "$repo"
  new_runner "$runner"
  printf 'base\n' > "$repo/app.txt"
  commit_all "$repo" "base"
  base=$(git -C "$repo" rev-parse HEAD)
  printf 'pr\n' >> "$repo/app.txt"
  commit_all "$repo" "pr"
  head=$(git -C "$repo" rev-parse HEAD)

  local raw_bad_range=0
  (cd "$repo" && "$GITLEAKS_BIN" git --redact --no-banner --exit-code 1 \
    --log-opts="${missing}..${head}" . > /dev/null 2>&1) || raw_bad_range=$?
  check "pinned gitleaks exits 0 for a bad --log-opts range (why preflight exists)" \
    test "$raw_bad_range" -eq 0

  invoke_gitleaks "$SCRATCH/gitleaks-history.sh" "$repo" "$runner" pull_request "$missing" "$head"
  check "unresolvable base SHA is red" test "$GL_RC" -ne 0
  check "error names the base SHA" \
    contains "$GL_OUT" "pull_request base SHA does not resolve to a commit: ${missing}"

  invoke_gitleaks "$SCRATCH/gitleaks-history.sh" "$repo" "$runner" pull_request "$base" "$missing"
  check "unresolvable head SHA is red" test "$GL_RC" -ne 0
  check "error names the head SHA" \
    contains "$GL_OUT" "pull_request head SHA does not resolve to a commit: ${missing}"

  invoke_gitleaks "$SCRATCH/gitleaks-history.sh" "$repo" "$runner" pull_request "deadbeef" "$head"
  check "malformed base SHA is red" test "$GL_RC" -ne 0
  check "error reports malformed base SHA" \
    contains "$GL_OUT" "pull_request base SHA is not a 40-hex commit id"

  invoke_gitleaks "$SCRATCH/gitleaks-history.sh" "$repo" "$runner" pull_request "$base" "deadbeef"
  check "malformed head SHA is red" test "$GL_RC" -ne 0
  check "error reports malformed head SHA" \
    contains "$GL_OUT" "pull_request head SHA is not a 40-hex commit id"
}

test_pr_mode_empty_range_is_logged_explicitly() {
  local repo="$SCRATCH/repo-empty" runner="$SCRATCH/runner-empty" base
  new_repo "$repo"
  new_runner "$runner"
  printf 'base\n' > "$repo/app.txt"
  commit_all "$repo" "base"
  base=$(git -C "$repo" rev-parse HEAD)
  git -C "$repo" switch --quiet -c unrelated
  mkdir -p "$repo/leaks"
  write_leak_file "$repo/leaks/creds.txt"
  commit_all "$repo" "unrelated leak"
  git -C "$repo" switch --quiet main

  invoke_gitleaks "$SCRATCH/gitleaks-history.sh" "$repo" "$runner" pull_request "$base" "$base"
  check "empty PR range exits 0" test "$GL_RC" -eq 0
  check "empty PR range is named in the log" contains "$GL_OUT" "range is empty"
  check "empty PR range says 0 commits" contains "$GL_OUT" "0 commits"
  check "empty PR range says the scan was skipped" contains "$GL_OUT" "skipping history scan"
}

test_tree_scan_catches_finding_with_triage() {
  local repo="$SCRATCH/repo-tree" runner="$SCRATCH/runner-tree"
  new_repo "$repo"
  new_runner "$runner"
  mkdir -p "$repo/leaks"
  write_leak_file "$repo/leaks/creds.txt"
  commit_all "$repo" "tree leak" "Tree Author" "tree-author@example.invalid"

  invoke_gitleaks "$SCRATCH/gitleaks-tree.sh" "$repo" "$runner" pull_request
  check "tree scan is red on a leaked file" test "$GL_RC" -ne 0
  check "tree finding prints the rule id" contains "$GL_OUT" "rule=github-pat"
  check "tree finding prints the file" contains "$GL_OUT" "file=leaks/creds.txt"
  check "tree finding prints the line" contains "$GL_OUT" "line=1"
  check "tree finding prints a fingerprint" contains "$GL_OUT" "fingerprint=leaks/creds.txt:github-pat:1"
  check "tree finding prints redacted secret and match" \
    contains "$GL_OUT" "secret=REDACTED match=REDACTED"
  check "tree secret value is absent from the output" \
    not_contains "$GL_OUT" "$(leak_value)"
  check "tree author name is absent from the output" \
    not_contains "$GL_OUT" "Tree Author"
  check "tree author email is absent from the output" \
    not_contains "$GL_OUT" "tree-author@example.invalid"
}

# The tree scan stays on all events because `git log -p` does not show content
# introduced in a merge commit; the checked-out merge tree does contain it.
test_tree_scan_catches_secret_added_in_merge_commit() {
  local repo="$SCRATCH/repo-merge" runner="$SCRATCH/runner-merge" base head
  new_repo "$repo"
  new_runner "$runner"
  printf 'base\n' > "$repo/base.txt"
  commit_all "$repo" "base"
  base=$(git -C "$repo" rev-parse HEAD)
  git -C "$repo" switch --quiet -c feature
  printf 'feature\n' > "$repo/feature.txt"
  commit_all "$repo" "feature"
  git -C "$repo" switch --quiet main
  printf 'main\n' > "$repo/main.txt"
  commit_all "$repo" "main"
  git -C "$repo" merge --quiet --no-commit --no-ff feature
  write_leak_file "$repo/merge-secret.txt"
  commit_all "$repo" "merge with secret"
  head=$(git -C "$repo" rev-parse HEAD)

  invoke_gitleaks "$SCRATCH/gitleaks-history.sh" "$repo" "$runner" pull_request "$base" "$head"
  check "history scan does not show a secret added in a merge commit" test "$GL_RC" -eq 0

  invoke_gitleaks "$SCRATCH/gitleaks-tree.sh" "$repo" "$runner" pull_request
  check "tree scan is red for a secret added in a merge commit" test "$GL_RC" -ne 0
  check "merge finding names the leaked file" contains "$GL_OUT" "file=merge-secret.txt"
  check "merge secret value is absent from the output" \
    not_contains "$GL_OUT" "$(leak_value)"
}

write_og_leak_fixture() {
  local dir=$1
  mkdir -p "$dir/.github/workflows"
  cat > "$dir/.github/workflows/unsafe.yml" <<'YAML'
name: fixture
on: push
jobs:
  unsafe:
    runs-on: ubuntu-latest
    steps:
      - name: unsafe
        env:
          ACTIONS_ALLOW_UNSECURE_COMMANDS: true
        run: echo ok
YAML
}

write_og_clean_fixture() {
  local dir=$1
  mkdir -p "$dir/.github/workflows"
  cat > "$dir/.github/workflows/clean.yml" <<'YAML'
name: clean fixture
on: push
jobs:
  clean:
    runs-on: ubuntu-latest
    steps:
      - name: clean
        run: echo ok
YAML
}

make_og_runner() {
  local runner=$1 rules=$2
  rm -rf "$runner"
  mkdir -p "$runner"
  ln -s "$OPENGREP_BIN" "$runner/opengrep"
  ln -s "$rules" "$runner/opengrep-rules"
}

OG_OUT=""
OG_RC=0
run_opengrep_scan() {
  local runner=$1 configs=$2 paths=$3 error_mode=$4
  local rc=0
  OG_OUT=$(cd "$SCRATCH" && env \
    RUNNER_TEMP="$runner" \
    OPENGREP_CONFIGS="$configs" \
    OPENGREP_PATHS="$paths" \
    OPENGREP_ERROR="$error_mode" \
    bash "$SCRATCH/opengrep-scan.sh" 2>&1) || rc=$?
  OG_RC=$rc
}

test_opengrep_default_fails_and_prints_finding() {
  local fixture="$SCRATCH/og-leak-default" runner="$SCRATCH/og-runner-default"
  write_og_leak_fixture "$fixture"
  make_og_runner "$runner" "$RULES_DIR"
  run_opengrep_scan "$runner" "yaml/github-actions/security" "$fixture" "$OG_DEFAULT"

  check "opengrep_error defaults to true" test "$OG_DEFAULT" = "true"
  check "finding fails by default" test "$OG_RC" -ne 0
  check "finding exit code is preserved" test "$OG_RC" -eq 1
  check "finding is printed in the log" \
    contains "$OG_OUT" "ACTIONS_ALLOW_UNSECURE_COMMANDS"
  check "finding names the rule" contains "$OG_OUT" "allowed-unsecure-commands"
}

test_opengrep_opt_out_reports_without_failing() {
  local fixture="$SCRATCH/og-leak-optout" runner="$SCRATCH/og-runner-optout"
  write_og_leak_fixture "$fixture"
  make_og_runner "$runner" "$RULES_DIR"
  run_opengrep_scan "$runner" "yaml/github-actions/security" "$fixture" false

  check "explicit opengrep_error=false exits 0" test "$OG_RC" -eq 0
  check "opt-out still prints the finding" \
    contains "$OG_OUT" "ACTIONS_ALLOW_UNSECURE_COMMANDS"
}

test_opengrep_clean_code_passes_by_default() {
  local fixture="$SCRATCH/og-clean" runner="$SCRATCH/og-runner-clean"
  write_og_clean_fixture "$fixture"
  make_og_runner "$runner" "$RULES_DIR"
  run_opengrep_scan "$runner" "yaml/github-actions/security" "$fixture" "$OG_DEFAULT"

  check "clean code exits 0 by default" test "$OG_RC" -eq 0
  check "clean code has no finding" not_contains "$OG_OUT" "allowed-unsecure-commands"
}

test_opengrep_invalid_config_fails_in_both_modes() {
  local fixture="$SCRATCH/og-invalid-fixture" bad_rules="$SCRATCH/bad-rules"
  local direct_rc=0 mode runner
  write_og_clean_fixture "$fixture"
  mkdir -p "$bad_rules"
  cat > "$bad_rules/broken.yaml" <<'YAML'
rules:
  - id: broken
    languages: [yaml]
    pattern: "["
YAML

  (cd "$SCRATCH" && "$OPENGREP_BIN" scan --quiet --disable-version-check \
    --config "$bad_rules/broken.yaml" \
    --text-output "$SCRATCH/direct-opengrep.txt" \
    --sarif-output "$SCRATCH/direct-opengrep.sarif" \
    "$fixture" > /dev/null 2>&1) || direct_rc=$?
  check "invalid config makes direct opengrep fail non-zero" test "$direct_rc" -ne 0
  check "invalid config uses a non-finding exit code" test "$direct_rc" -ne 1

  for mode in "$OG_DEFAULT" false; do
    runner="$SCRATCH/og-runner-invalid-${mode}"
    make_og_runner "$runner" "$bad_rules"
    run_opengrep_scan "$runner" "broken.yaml" "$fixture" "$mode"
    check "invalid config is red with opengrep_error=${mode}" test "$OG_RC" -ne 0
    check "invalid config preserves opengrep exit code with opengrep_error=${mode}" \
      test "$OG_RC" -eq "$direct_rc"
    check "invalid config reports opengrep's failure with opengrep_error=${mode}" \
      contains "$OG_OUT" "opengrep: scan failed with exit code ${direct_rc} before writing a report"
  done
}

extract_step "Write gitleaks report parser" "$SCRATCH/gitleaks-parser.sh"
extract_step "Scan git history" "$SCRATCH/gitleaks-history.sh"
extract_step "Scan checked-out tree" "$SCRATCH/gitleaks-tree.sh"
extract_step "Scan sources" "$SCRATCH/opengrep-scan.sh"

if [ "$(grep -c 'import json' "$WORKFLOW")" -ne 1 ]; then
  echo "FAIL - gitleaks report parser is duplicated in ${WORKFLOW}"
  FAILURES=$((FAILURES + 1))
else
  echo "ok   - gitleaks report parser is written once and shared by both scans"
fi

ensure_gitleaks
ensure_opengrep
ensure_rules
OG_DEFAULT=$(workflow_input_default opengrep_error)

test_pr_mode_ignores_unrelated_branch_secret
test_pr_mode_reports_finding_redacted
test_attacker_controlled_filename_is_sanitized
test_pr_mode_catches_secret_removed_within_range
test_non_pr_event_scans_full_history
test_pr_mode_fails_closed_on_bad_shas
test_pr_mode_empty_range_is_logged_explicitly
test_tree_scan_catches_finding_with_triage
test_tree_scan_catches_secret_added_in_merge_commit
test_opengrep_default_fails_and_prints_finding
test_opengrep_opt_out_reports_without_failing
test_opengrep_clean_code_passes_by_default
test_opengrep_invalid_config_fails_in_both_modes

[[ $FAILURES -eq 0 ]] || { echo "$FAILURES check(s) failed"; exit 1; }
echo "all checks passed"
