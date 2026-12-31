#!/usr/bin/env bash
# Behaviour tests for .github/workflows/release-tag.yml. Extracts the real
# preflight and tag `run:` bodies from the workflow and runs them in temporary
# git repos backed by a local bare origin and a fake `gh`, so nothing leaves
# the machine. Run: tests/release-tag.test.sh
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
WORKFLOW="$REPO_ROOT/.github/workflows/release-tag.yml"
SCRATCH=$(mktemp -d)
trap 'rm -rf "$SCRATCH"' EXIT
FAILURES=0

mkdir -p "$SCRATCH/bin"

# Fake GitHub CLI: resolves the app bot user id and records every call.
cat > "$SCRATCH/bin/gh" <<'FAKE'
#!/usr/bin/env bash
printf 'gh %s\n' "$*" >> "$FAKE_GH_LOG"
case "$1 $2" in
  "api users/fake-release-app[bot]") echo "4242" ;;
  *) echo "unexpected gh call: $*" >&2; exit 1 ;;
esac
FAKE
chmod +x "$SCRATCH/bin/gh"

# Extract the run body of the named step from the workflow YAML.
extract_run_block() {
  local name=$1 out=$2
  awk -v name="$name" '
    $0 == "      - name: " name { found = 1; next }
    found && $0 == "        run: |" { body = 1; next }
    body && /^          / { print substr($0, 11); next }
    body && /^[[:space:]]*$/ { print ""; next }
    body { exit }
  ' "$WORKFLOW" > "$out"
  [[ -s $out ]] || { echo "could not extract run block for '$name'" >&2; exit 2; }
}

extract_run_block "App credentials configured?" "$SCRATCH/preflight-step.sh"
extract_run_block "Tag merged release commit" "$SCRATCH/tag-step.sh"

# Fresh bare origin + working clone; origin URLs carrying the fake app token
# are rewritten to the local bare repo so the shipped push path runs for real.
new_sandbox() {
  local dir="$SCRATCH/$1"
  git init --quiet --bare --initial-branch=main "$dir/origin.git"
  git clone --quiet "$dir/origin.git" "$dir/work" 2>/dev/null
  git -C "$dir/work" config user.name t
  git -C "$dir/work" config user.email t@t
  git -C "$dir/work" config "url.file://$dir/origin.git.insteadOf" "https://x-access-token:test-token@github.com/o/r.git"
  git -C "$dir/work" commit --quiet --allow-empty -m "chore: base"
  git -C "$dir/work" push --quiet origin main
  echo "$dir"
}

commit_subject() {
  local dir=$1 subject=$2
  git -C "$dir/work" commit --quiet --allow-empty -m "$subject"
  git -C "$dir/work" rev-parse HEAD
}

# Creates a true two-parent merge commit whose own subject is a GitHub merge
# title and whose second parent carries the release subject.
make_merge_commit() {
  local dir=$1 subject=$2 branch=release/next
  git -C "$dir/work" checkout --quiet -b "$branch"
  git -C "$dir/work" commit --quiet --allow-empty -m "$subject"
  local branch_sha
  branch_sha=$(git -C "$dir/work" rev-parse HEAD)
  git -C "$dir/work" checkout --quiet main
  git -C "$dir/work" merge --quiet --no-ff --no-edit -m "Merge pull request #12 from o/${branch}" "$branch"
  local merge_sha
  merge_sha=$(git -C "$dir/work" rev-parse HEAD)
  git -C "$dir/work" push --quiet origin main
  echo "$merge_sha $branch_sha"
}

run_preflight() {
  local dir=$1 client_id=$2 private_key=$3 require=$4
  : > "$dir/github_output"
  (
    PATH="$SCRATCH/bin:$PATH" FAKE_GH_LOG="$SCRATCH/gh.log" \
      APP_CLIENT_ID="$client_id" APP_PRIVATE_KEY="$private_key" \
      REQUIRE_CREDENTIALS="$require" GITHUB_OUTPUT="$dir/github_output" \
      bash "$SCRATCH/preflight-step.sh"
  ) > "$dir/preflight.out" 2>&1
}

run_tag() {
  local dir=$1 merge_sha=$2 tag_script=${3:-}
  (
    cd "$dir/work"
    PATH="$SCRATCH/bin:$PATH" FAKE_GH_LOG="$SCRATCH/gh.log" \
      APP_TOKEN=test-token APP_SLUG=fake-release-app GH_TOKEN=test-token \
      MERGE_SHA="$merge_sha" TAG_SCRIPT="$tag_script" \
      GITHUB_REPOSITORY=o/r \
      bash "$SCRATCH/tag-step.sh"
  ) > "$dir/tag.out" 2>&1
}

check() {
  local label=$1; shift
  if "$@" > /dev/null 2>&1; then echo "ok   - $label"; return; fi
  echo "FAIL - $label"; FAILURES=$((FAILURES + 1))
}

contains() { [[ $1 == *"$2"* ]]; }
fails() { ! "$@"; }
tag_exists() { git -C "$1/origin.git" rev-parse --verify --quiet "refs/tags/$2" >/dev/null; }
tag_commit() { git -C "$1/origin.git" rev-parse --verify "refs/tags/$2^{commit}"; }
tag_type() { git -C "$1/origin.git" cat-file -t "refs/tags/$2"; }
tag_count() { git -C "$1/origin.git" tag --list | wc -l | tr -d ' '; }

assert_tag_at() {
  local label=$1 dir=$2 tag=$3 sha=$4
  check "$label: tag exists on bare origin" tag_exists "$dir" "$tag"
  check "$label: tag is annotated" test "$(tag_type "$dir" "$tag")" = tag
  check "$label: tag points at merge commit" test "$(tag_commit "$dir" "$tag")" = "$sha"
}

test_default_parser_normalizes_prefix_and_keeps_prerelease() {
  local dir sha
  dir=$(new_sandbox nonv); sha=$(commit_subject "$dir" "chore(release): 1.2.4")
  if run_tag "$dir" "$sha"; then rc=0; else rc=$?; fi
  check "non-v subject exits 0" test "$rc" -eq 0
  assert_tag_at "non-v subject" "$dir" v1.2.4 "$sha"

  dir=$(new_sandbox vprefix); sha=$(commit_subject "$dir" "chore(release): v1.2.4")
  if run_tag "$dir" "$sha"; then rc=0; else rc=$?; fi
  check "v subject exits 0" test "$rc" -eq 0
  assert_tag_at "v subject" "$dir" v1.2.4 "$sha"

  dir=$(new_sandbox prerelease); sha=$(commit_subject "$dir" "chore(release): 1.2.5-rc.1")
  if run_tag "$dir" "$sha"; then rc=0; else rc=$?; fi
  check "non-v prerelease subject exits 0" test "$rc" -eq 0
  assert_tag_at "non-v prerelease subject" "$dir" v1.2.5-rc.1 "$sha"

  dir=$(new_sandbox vprerelease); sha=$(commit_subject "$dir" "chore(release): v1.2.5-beta.2")
  if run_tag "$dir" "$sha"; then rc=0; else rc=$?; fi
  check "v prerelease subject exits 0" test "$rc" -eq 0
  assert_tag_at "v prerelease subject" "$dir" v1.2.5-beta.2 "$sha"

  dir=$(new_sandbox squash); sha=$(commit_subject "$dir" "chore(release): 1.2.4 (#12)")
  if run_tag "$dir" "$sha"; then rc=0; else rc=$?; fi
  check "squash subject exits 0" test "$rc" -eq 0
  assert_tag_at "squash subject" "$dir" v1.2.4 "$sha"
}

test_true_merge_commit_uses_second_parent() {
  local dir line sha branch_sha rc
  dir=$(new_sandbox merge)
  line=$(make_merge_commit "$dir" "chore(release): 1.3.0")
  sha=${line%% *}; branch_sha=${line#* }
  check "setup is a two-parent merge commit" test "$(git -C "$dir/work" rev-list --parents -n1 "$sha" | wc -w)" -eq 3
  if run_tag "$dir" "$sha"; then rc=0; else rc=$?; fi
  check "merge commit through ^2 exits 0" test "$rc" -eq 0
  assert_tag_at "merge commit through ^2" "$dir" v1.3.0 "$sha"
  check "merge tag points at merge commit, not second parent" test "$(tag_commit "$dir" v1.3.0)" != "$branch_sha"
}

test_no_release_commit_is_error() {
  local dir sha rc out
  dir=$(new_sandbox nomatch); sha=$(commit_subject "$dir" "chore: not a release")
  if run_tag "$dir" "$sha"; then rc=0; else rc=$?; fi
  out=$(cat "$dir/tag.out")
  check "no release subject exits non-zero" test "$rc" -ne 0
  check "error names the merge commit SHA" contains "$out" "$sha"
  check "error names the inspected subject" contains "$out" "chore: not a release"
  check "error names the expected shape" contains "$out" "chore(release): X.Y.Z"
  check "no tag pushed when no subject matches" test "$(tag_count "$dir")" -eq 0
}

test_existing_tag_same_commit_is_green() {
  local dir sha rc out
  dir=$(new_sandbox same)
  sha=$(commit_subject "$dir" "chore(release): 1.2.4")
  git -C "$dir/work" push --quiet origin main
  git -C "$dir/work" tag -a v1.2.4 -m v1.2.4 "$sha"
  git -C "$dir/work" push --quiet origin refs/tags/v1.2.4
  if run_tag "$dir" "$sha"; then rc=0; else rc=$?; fi
  out=$(cat "$dir/tag.out")
  check "existing annotated tag on same commit exits 0" test "$rc" -eq 0
  check "existing tag on same commit reports nothing to do" contains "$out" "already exists"
  check "existing tag still points at merge commit" test "$(tag_commit "$dir" v1.2.4)" = "$sha"
}

test_existing_tag_other_commit_is_red() {
  local dir base sha rc out
  dir=$(new_sandbox other_annotated)
  base=$(git -C "$dir/work" rev-parse HEAD)
  git -C "$dir/work" tag -a v1.2.4 -m v1.2.4 "$base"
  git -C "$dir/work" push --quiet origin refs/tags/v1.2.4
  sha=$(commit_subject "$dir" "chore(release): 1.2.4")
  git -C "$dir/work" push --quiet origin main
  if run_tag "$dir" "$sha"; then rc=0; else rc=$?; fi
  out=$(cat "$dir/tag.out")
  check "existing annotated tag elsewhere exits non-zero" test "$rc" -ne 0
  check "mismatch error shows existing tag commit SHA" contains "$out" "$base"
  check "mismatch error shows merge commit SHA" contains "$out" "$sha"
  check "mismatch leaves existing tag untouched" test "$(tag_commit "$dir" v1.2.4)" = "$base"

  dir=$(new_sandbox other_lightweight)
  base=$(git -C "$dir/work" rev-parse HEAD)
  git -C "$dir/work" tag v1.2.4 "$base"
  git -C "$dir/work" push --quiet origin refs/tags/v1.2.4
  sha=$(commit_subject "$dir" "chore(release): 1.2.4")
  git -C "$dir/work" push --quiet origin main
  if run_tag "$dir" "$sha"; then rc=0; else rc=$?; fi
  out=$(cat "$dir/tag.out")
  check "existing lightweight tag elsewhere exits non-zero" test "$rc" -ne 0
  check "lightweight mismatch shows both SHAs" contains "$out" "$base"
  check "lightweight mismatch names merge SHA" contains "$out" "$sha"
}

test_ls_remote_failure_is_red() {
  local dir sha rc out
  dir=$(new_sandbox lsfail)
  sha=$(commit_subject "$dir" "chore(release): 1.2.4")
  mv "$dir/origin.git" "$dir/gone.git"
  if run_tag "$dir" "$sha"; then rc=0; else rc=$?; fi
  out=$(cat "$dir/tag.out")
  check "ls-remote failure exits non-zero" test "$rc" -ne 0
  check "ls-remote failure names the check" contains "$out" "git ls-remote failed"
  check "ls-remote failure did not create a tag" test "$(git -C "$dir/gone.git" tag --list | wc -l | tr -d ' ')" -eq 0
}

test_tag_script_paths() {
  local dir sha rc out
  mkdir -p "$SCRATCH/scripts"

  printf 'print("v2.0.0")\n' > "$SCRATCH/scripts/good.py"
  dir=$(new_sandbox script_good); sha=$(commit_subject "$dir" "chore: any subject")
  if run_tag "$dir" "$sha" "$SCRATCH/scripts/good.py"; then rc=0; else rc=$?; fi
  check "valid tag_script exits 0" test "$rc" -eq 0
  assert_tag_at "valid tag_script" "$dir" v2.0.0 "$sha"

  printf 'pass\n' > "$SCRATCH/scripts/empty.py"
  dir=$(new_sandbox script_empty); sha=$(commit_subject "$dir" "chore(release): 1.2.4")
  if run_tag "$dir" "$sha" "$SCRATCH/scripts/empty.py"; then rc=0; else rc=$?; fi
  out=$(cat "$dir/tag.out")
  check "empty tag_script exits non-zero" test "$rc" -ne 0
  check "empty tag_script error names the commit SHA" contains "$out" "$sha"
  check "empty tag_script error names expected tag shape" contains "$out" "vX.Y.Z"
  check "empty tag_script pushes no tag" test "$(tag_count "$dir")" -eq 0

  printf 'import sys\nsys.exit(3)\n' > "$SCRATCH/scripts/failing.py"
  dir=$(new_sandbox script_fail); sha=$(commit_subject "$dir" "chore(release): 1.2.4")
  if run_tag "$dir" "$sha" "$SCRATCH/scripts/failing.py"; then rc=0; else rc=$?; fi
  out=$(cat "$dir/tag.out")
  check "failing tag_script exits non-zero" test "$rc" -ne 0
  check "failing tag_script error names the commit SHA" contains "$out" "$sha"
  check "failing tag_script names expected tag shape" contains "$out" "vX.Y.Z"
  check "failing tag_script pushes no tag" test "$(tag_count "$dir")" -eq 0

  printf 'print("v1.2.4; rm -rf /")\n' > "$SCRATCH/scripts/malformed.py"
  dir=$(new_sandbox script_bad); sha=$(commit_subject "$dir" "chore(release): 1.2.4")
  if run_tag "$dir" "$sha" "$SCRATCH/scripts/malformed.py"; then rc=0; else rc=$?; fi
  out=$(cat "$dir/tag.out")
  check "malformed tag_script exits non-zero" test "$rc" -ne 0
  check "malformed tag_script error names the value" contains "$out" "v1.2.4; rm -rf /"
  check "malformed tag_script names expected tag shape" contains "$out" "vX.Y.Z"
  check "malformed tag_script pushes no tag" test "$(tag_count "$dir")" -eq 0

  printf 'print("v1.2.4\\nv9.9.9")\n' > "$SCRATCH/scripts/multiline.py"
  dir=$(new_sandbox script_multi); sha=$(commit_subject "$dir" "chore(release): 1.2.4")
  if run_tag "$dir" "$sha" "$SCRATCH/scripts/multiline.py"; then rc=0; else rc=$?; fi
  check "multiline tag_script output exits non-zero" test "$rc" -ne 0
  check "multiline tag_script pushes no tag" test "$(tag_count "$dir")" -eq 0

  printf 'print("1.2.4")\n' > "$SCRATCH/scripts/nov.py"
  dir=$(new_sandbox script_nov); sha=$(commit_subject "$dir" "chore(release): 1.2.4")
  if run_tag "$dir" "$sha" "$SCRATCH/scripts/nov.py"; then rc=0; else rc=$?; fi
  check "non-v tag_script output exits non-zero" test "$rc" -ne 0
  check "non-v tag_script output pushes no tag" test "$(tag_count "$dir")" -eq 0
}

test_credentials_policy() {
  local dir rc out
  dir=$(new_sandbox creds)

  if run_preflight "$dir" "" "" "true"; then rc=0; else rc=$?; fi
  out=$(cat "$dir/preflight.out")
  check "missing credentials fail by default path" test "$rc" -ne 0
  check "error names app_client_id" contains "$out" "app_client_id"
  check "error names app_private_key" contains "$out" "app_private_key"
  check "error suggests require_credentials false" contains "$out" "require_credentials: false"
  check "failed preflight writes no configured=true" fails grep -q "configured=true" "$dir/github_output"

  if run_preflight "$dir" "client-id-value" "" "true"; then rc=0; else rc=$?; fi
  out=$(cat "$dir/preflight.out")
  check "missing private key exits non-zero" test "$rc" -ne 0
  check "missing private key names only app_private_key" contains "$out" "missing: app_private_key"
  check "missing private key never prints client id value" fails contains "$out" "client-id-value"

  if run_preflight "$dir" "" "fake-private-key-value" "true"; then rc=0; else rc=$?; fi
  out=$(cat "$dir/preflight.out")
  check "missing client id exits non-zero" test "$rc" -ne 0
  check "missing client id names only app_client_id" contains "$out" "missing: app_client_id"
  check "missing client id never prints private key value" fails contains "$out" "fake-private-key-value"

  if run_preflight "$dir" "" "" "false"; then rc=0; else rc=$?; fi
  out=$(cat "$dir/preflight.out")
  check "require_credentials false skips with exit 0" test "$rc" -eq 0
  check "skip warning names missing inputs" contains "$out" "app_client_id app_private_key"
  check "skip sets configured=false" grep -qx "configured=false" "$dir/github_output"

  if run_preflight "$dir" "client-id-value" "fake-private-key-value" "true"; then rc=0; else rc=$?; fi
  check "present credentials exit 0" test "$rc" -eq 0
  check "present credentials set configured=true" grep -qx "configured=true" "$dir/github_output"
}

test_repo_workflow_declares_boolean_default() {
  check "require_credentials declared boolean" \
    bash -c 'awk "/      require_credentials:/ { f=1; next } f && /        type:/ { print; exit }" "$1" | grep -qx "        type: boolean"' _ "$WORKFLOW"
  check "require_credentials declared default true" \
    bash -c 'awk "/      require_credentials:/ { f=1; next } f && /        default:/ { print; exit }" "$1" | grep -qx "        default: true"' _ "$WORKFLOW"
}

test_default_parser_normalizes_prefix_and_keeps_prerelease
test_true_merge_commit_uses_second_parent
test_no_release_commit_is_error
test_existing_tag_same_commit_is_green
test_existing_tag_other_commit_is_red
test_ls_remote_failure_is_red
test_tag_script_paths
test_credentials_policy
test_repo_workflow_declares_boolean_default
[[ $FAILURES -eq 0 ]] || { echo "$FAILURES check(s) failed"; exit 1; }
echo "all checks passed"
