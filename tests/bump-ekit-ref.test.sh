#!/usr/bin/env bash
# Behaviour tests for scripts/bump-ekit-ref.sh and for how the reusable
# workflows resolve the pin. A fake `gh` replaces the GitHub API, a local bare
# repo replaces origin, and fake `curl`/`uvx` replace the network, so nothing
# leaves the machine. Run: tests/bump-ekit-ref.test.sh
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SCRATCH=$(mktemp -d)
trap 'rm -rf "$SCRATCH"' EXIT
FAILURES=0

# Fake GitHub CLI: canned release data, records every mutating call.
make_fake_gh() {
  mkdir -p "$SCRATCH/bin"
  cat > "$SCRATCH/bin/gh" <<'FAKE'
#!/usr/bin/env bash
case "$1 $2" in
  "api repos/dmenezesgabriel/engineering-kit/releases/latest") echo "$FAKE_TAG" ;;
  api\ repos/*/commits/refs/tags/*) echo "$FAKE_SHA" ;;
  "pr list") echo "${FAKE_OPEN_PR:-}" ;;
  *) echo "gh $*" >> "$FAKE_LOG" ;;
esac
FAKE
  chmod +x "$SCRATCH/bin/gh"
}

# GitHub rejects GITHUB_TOKEN pushes that create/update workflow files
# ("refusing to allow a GitHub App to create or update workflow ... without
# `workflows` permission"). A local bare repo accepts anything, so mirror the
# rule in a pre-receive hook; without it the tests cannot see that class of bug.
install_workflow_guard() {
  cat > "$1/hooks/pre-receive" <<'HOOK'
#!/usr/bin/env bash
while read -r _ new ref; do
  [[ $new =~ ^0+$ ]] && continue
  touched=$(git log --name-only --format= "$new" --not refs/heads/main | grep '^\.github/workflows/' || true)
  [[ -z $touched ]] || { echo "refusing to allow a GitHub App to update workflow ${touched%%$'\n'*} on $ref" >&2; exit 1; }
done
HOOK
  chmod +x "$1/hooks/pre-receive"
}

# Fresh origin + working clone holding the real workflow files and pin on main.
new_sandbox() {
  local dir="$SCRATCH/$1"
  git init --quiet --bare --initial-branch=main "$dir/origin.git"
  git clone --quiet "$dir/origin.git" "$dir/work" 2>/dev/null
  mkdir -p "$dir/work/.github/workflows"
  cp "$REPO_ROOT"/.github/workflows/{spec,doc}-framework.yml "$dir/work/.github/workflows/"
  cp "$REPO_ROOT/ekit-ref.txt" "$dir/work/"
  git -C "$dir/work" add -A
  git -C "$dir/work" -c user.name=t -c user.email=t@t commit --quiet -m init
  git -C "$dir/work" push --quiet origin HEAD:main
  install_workflow_guard "$dir/origin.git"
  : > "$dir/gh.log"
  echo "$dir"
}

# Runs the script inside a sandbox; prints combined output. Always returns 0
# so a failing script shows up as named failed checks, not a silent abort.
run_bump() {
  local dir=$1
  (cd "$dir/work" && PATH="$SCRATCH/bin:$PATH" FAKE_LOG="$dir/gh.log" \
    "$REPO_ROOT/scripts/bump-ekit-ref.sh" 2>&1) || true
}

# check <label> <command...>: passes when the command succeeds.
check() {
  local label=$1; shift
  if "$@" > /dev/null 2>&1; then echo "ok   - $label"; return; fi
  echo "FAIL - $label"; FAILURES=$((FAILURES + 1))
}

# Fake-gh inputs for the next run_bump calls.
release() { export FAKE_TAG=$1 FAKE_SHA=$2 FAKE_OPEN_PR=${3:-}; }
sha_of() { local out=""; for _ in {1..40}; do out+=$1; done; echo "$out"; }
contains() { [[ $1 == *"$2"* ]]; }
fails() { ! "$@"; }
pin_file() { echo "$1/work/ekit-ref.txt"; }
workflow_file() { echo "$1/work/.github/workflows/spec-framework.yml"; }
pushed_sha() { git -C "$1/origin.git" rev-parse "$BRANCH"; }
BRANCH=bump/ekit-ref

test_bumps_pin_file_and_opens_pr() {
  local dir sha; dir=$(new_sandbox bump); sha=$(sha_of b)
  release v0.3.1 "$sha"; run_bump "$dir" > /dev/null
  check "pin file holds new SHA + tag" test "$(cat "$(pin_file "$dir")")" = "$sha # v0.3.1"
  check "PR opened with conventional title" grep -q "pr create .*--title fix(spec-framework): pin engineering-kit to v0.3.1" "$dir/gh.log"
  check "PR body names the close+reopen maintenance step" grep -q "Close and reopen this PR to trigger required CI" "$dir/gh.log"
  check "no workflow dispatch call" fails grep -q "workflow run" "$dir/gh.log"
  check "bump branch pushed to origin" pushed_sha "$dir"
}

# Regression: the first design edited .github/workflows/*.yml, which GitHub
# refuses to accept from GITHUB_TOKEN. The push must change the pin file only.
test_bump_never_touches_workflow_files() {
  local dir files; dir=$(new_sandbox noworkflows)
  release v0.3.1 "$(sha_of b)"; run_bump "$dir" > /dev/null
  files=$(git -C "$dir/origin.git" diff --name-only main "$BRANCH" 2>/dev/null || true)
  check "bump commit changes exactly ekit-ref.txt" test "$files" = "ekit-ref.txt"
}

# Negative control: proves the guard hook can reject, so the test above can fail.
test_guard_rejects_workflow_edits() {
  local dir; dir=$(new_sandbox guard)
  echo "# edit" >> "$(workflow_file "$dir")"
  git -C "$dir/work" -c user.name=t -c user.email=t@t commit --quiet -am edit
  check "origin rejects a workflow-file push" fails git -C "$dir/work" push --quiet origin HEAD:refs/heads/probe
}

test_rerun_is_idempotent() {
  local dir before calls; dir=$(new_sandbox rerun)
  release v0.3.1 "$(sha_of b)"; run_bump "$dir" > /dev/null
  before=$(pushed_sha "$dir"); calls=$(wc -l < "$dir/gh.log")
  git -C "$dir/work" switch --quiet main    # a new scheduled run starts from main
  run_bump "$dir" > /dev/null
  check "second run leaves the pushed branch untouched" test "$(pushed_sha "$dir")" = "$before"
  check "second run makes no further gh calls" test "$(wc -l < "$dir/gh.log")" -eq "$calls"
}

test_already_current_does_nothing() {
  local dir out; dir=$(new_sandbox current)
  release v0.3.0 33e60e6150a03b8a2ccb0001b23c9d33d3819c83; out=$(run_bump "$dir")
  check "reports nothing to do" contains "$out" "already at v0.3.0"
  check "no diff" git -C "$dir/work" diff --quiet
  check "no gh mutations" test ! -s "$dir/gh.log"
}

test_open_pr_is_edited_not_duplicated() {
  local dir; dir=$(new_sandbox edit)
  release v0.3.1 "$(sha_of c)" 7; run_bump "$dir" > /dev/null
  check "existing PR #7 edited" grep -q "^gh pr edit 7 " "$dir/gh.log"
  check "no second PR created" test "$(grep -c 'pr create' "$dir/gh.log")" -eq 0
}

test_rejects_malformed_release_tag() {
  local dir out; dir=$(new_sandbox badtag)
  release 'v1.0.0-rc1; rm -rf /' x; out=$(run_bump "$dir")
  check "error names the offending tag" contains "$out" "'v1.0.0-rc1; rm -rf /'"
  check "no files modified" git -C "$dir/work" diff --quiet
}

# Pin consumed by every caller that omits ekit_ref: must be "<40-hex> # <tag>".
test_repo_pin_is_well_formed() {
  check "ekit-ref.txt is '<40-hex sha> # vX.Y.Z'" grep -Eq '^[0-9a-f]{40} # v[0-9]+\.[0-9]+\.[0-9]+$' "$REPO_ROOT/ekit-ref.txt"
}

# Runs the audit step's real `run:` script (extracted from the workflow) with a
# fake curl serving the pin file and a fake uvx recording its arguments.
run_audit_step() {
  local workflow=$1 ekit_ref=$2 pin_body=$3 script="$SCRATCH/audit-step.sh"
  awk '/^        run: \|$/ { f = 1; next } f' "$REPO_ROOT/.github/workflows/$workflow.yml" \
    | sed 's/^          //' > "$script"
  [[ -s $script ]] || { echo "could not extract run block of $workflow" >&2; return 2; }
  cat > "$SCRATCH/bin/curl" <<'FAKE'
#!/usr/bin/env bash
printf '%s' "$FAKE_PIN_BODY"
FAKE
  cat > "$SCRATCH/bin/uvx" <<'FAKE'
#!/usr/bin/env bash
echo "uvx $*"
FAKE
  chmod +x "$SCRATCH/bin/curl" "$SCRATCH/bin/uvx"
  PATH="$SCRATCH/bin:$PATH" FAKE_PIN_BODY=$pin_body EKIT_REF=$ekit_ref MIN_SEVERITY=error \
    PIN_REPO=o/r PIN_SHA=$(sha_of a) bash "$script" 2>&1
}

test_workflows_resolve_ekit_ref() {
  local wf out sha; sha=$(sha_of c)
  for wf in spec-framework doc-framework; do
    out=$(run_audit_step "$wf" "" "$sha # v9.9.9") || true
    check "$wf: empty ekit_ref installs the pinned SHA" contains "$out" "engineering-kit@$sha"
    out=$(run_audit_step "$wf" "v0.2.0" "$sha # v9.9.9") || true
    check "$wf: caller ekit_ref overrides the pin" contains "$out" "engineering-kit@v0.2.0"
    out=$(run_audit_step "$wf" "" "main # v9.9.9") || true
    check "$wf: non-SHA pin is rejected naming the value" contains "$out" "'main # v9.9.9' does not start with a 40-hex SHA"
    check "$wf: non-SHA pin never reaches uvx" fails contains "$out" "uvx "
  done
}

test_workflows_carry_no_literal_pin() {
  check "no SHA input default left in the workflows the bot used to edit" \
    fails grep -Eq 'default: "[0-9a-f]{40}"' "$REPO_ROOT/.github/workflows/spec-framework.yml" "$REPO_ROOT/.github/workflows/doc-framework.yml"
}

make_fake_gh
test_bumps_pin_file_and_opens_pr
test_bump_never_touches_workflow_files
test_guard_rejects_workflow_edits
test_rerun_is_idempotent
test_already_current_does_nothing
test_open_pr_is_edited_not_duplicated
test_rejects_malformed_release_tag
test_repo_pin_is_well_formed
test_workflows_resolve_ekit_ref
test_workflows_carry_no_literal_pin
[[ $FAILURES -eq 0 ]] || { echo "$FAILURES check(s) failed"; exit 1; }
echo "all checks passed"
