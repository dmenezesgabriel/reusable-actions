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

security_workflow_env() {
  local file=$1 key=$2 value
  value=$(sed -nE "s/^[[:space:]]+${key}: \"([^\"]+)\".*/\1/p" "$file" | head -n 1)
  printf '%s\n' "$value"
}

extract_install_run() {
  local file=$1 step=$2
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
  ' "$file"
}

security_install_url() {
  local file=$1 step=$2 prefix=$3
  local body version archive url
  body=$(extract_install_run "$file" "$step")
  version=$(security_workflow_env "$file" "${prefix}_VERSION")
  archive=$(sed -nE 's/^[[:space:]]*archive="([^"]+)".*/\1/p' <<< "$body" | head -n 1)
  if [[ -n $archive ]]; then
    archive=${archive//"\${${prefix}_VERSION}"/$version}
  fi
  url=$(sed -nE 's/^[[:space:]]*"(https:\/\/[^"]+)".*/\1/p' <<< "$body" | head -n 1)
  url=${url//"\${${prefix}_VERSION}"/$version}
  url=${url//"\${archive}"/$archive}
  printf '%s\n' "$url"
}

ci_bin_field() {
  local file=$1 tool=$2 field=$3
  awk -v tool="$tool" -v field="$field" '
    $0 == "          name: " tool { found = 1; next }
    found && index($0, "          " field ": ") == 1 {
      line = $0
      sub("^          " field ": ", "", line)
      print line
      exit
    }
    found && /^      - / { exit }
  ' "$file"
}

url_version() {
  local url=$1
  sed -nE 's#^.*/releases/download/v([^/]+)/.*$#\1#p' <<< "$url"
}

check_pins() {
  local root=$1 failures=0
  local action="$root/actions/setup-uv/action.yml"
  local spec="$root/.github/workflows/spec-framework.yml"
  local doc="$root/.github/workflows/doc-framework.yml"
  local sec="$root/.github/workflows/security-repo.yml"
  local ci="$root/.github/workflows/ci.yml"
  local readme="$root/README.md"
  local av sv dv ac sc dc
  local tools=(actionlint osv-scanner)
  local prefixes=(ACTIONLINT OSV_SCANNER)
  local steps=("Install pinned actionlint" "Install pinned osv-scanner")
  local i tool prefix step sec_version sec_checksum sec_url ci_url ci_checksum ci_version
  local readme_zizmor sec_zizmor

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

  for i in 0 1; do
    tool=${tools[$i]}
    prefix=${prefixes[$i]}
    step=${steps[$i]}
    sec_version=$(security_workflow_env "$sec" "${prefix}_VERSION")
    sec_checksum=$(security_workflow_env "$sec" "${prefix}_SHA256")
    sec_url=$(security_install_url "$sec" "$step" "$prefix")
    ci_url=$(ci_bin_field "$ci" "$tool" url)
    ci_checksum=$(ci_bin_field "$ci" "$tool" sha256)
    ci_version=$(url_version "$ci_url")

    if [[ -z $sec_version || -z $sec_checksum || -z $sec_url || -z $ci_version || -z $ci_checksum ]]; then
      echo "FAIL - ${tool}: could not read version, URL or checksum from security-repo.yml and ci.yml" >&2
      failures=$((failures + 1))
    fi
    if [[ $ci_version != "$sec_version" ]]; then
      echo "FAIL - ci.yml: ${tool} version '$ci_version' != security-repo.yml '$sec_version'" >&2
      failures=$((failures + 1))
    fi
    if [[ $ci_url != "$sec_url" ]]; then
      echo "FAIL - ci.yml: ${tool} url '$ci_url' != security-repo.yml '$sec_url'" >&2
      failures=$((failures + 1))
    fi
    if [[ $ci_checksum != "$sec_checksum" ]]; then
      echo "FAIL - ci.yml: ${tool} checksum '$ci_checksum' != security-repo.yml '$sec_checksum'" >&2
      failures=$((failures + 1))
    fi
  done

  readme_zizmor=$(sed -nE 's/.*uvx --from zizmor==([^ ]+).*/\1/p' "$readme" | head -n 1)
  sec_zizmor=$(security_workflow_env "$sec" ZIZMOR_VERSION)
  if [[ -z $readme_zizmor || -z $sec_zizmor ]]; then
    echo "FAIL - README.md or security-repo.yml: could not read zizmor version" >&2
    failures=$((failures + 1))
  fi
  if [[ $readme_zizmor != "$sec_zizmor" ]]; then
    echo "FAIL - README.md: zizmor version '$readme_zizmor' != security-repo.yml '$sec_zizmor'" >&2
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
  cp "$REPO_ROOT/.github/workflows/security-repo.yml" "$dest/.github/workflows/security-repo.yml"
  cp "$REPO_ROOT/.github/workflows/ci.yml" "$dest/.github/workflows/ci.yml"
  cp "$REPO_ROOT/README.md" "$dest/README.md"
}

expect_pin_failure() {
  local root=$1 want=$2 label=$3 out
  if out=$(check_pins "$root" 2>&1); then
    echo "FAIL - self-test: ${label} was not detected"
    FAILURES=$((FAILURES + 1))
  elif [[ $out != *"$want"* ]]; then
    echo "FAIL - self-test: ${label} failed without the expected message: $out"
    FAILURES=$((FAILURES + 1))
  else
    echo "ok   - self-test: ${label} is detected"
  fi
}

if check_pins "$REPO_ROOT"; then
  echo "ok   - uv pins agree across setup-uv and both framework workflows; actionlint and osv-scanner pins agree between security-repo.yml and ci.yml"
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

# Shared actionlint and osv-scanner pins: version, URL and checksum drift must fail.
copy_root "$SCRATCH/actionlint-version-drift"
sed -i 's/ACTIONLINT_VERSION: ".*"/ACTIONLINT_VERSION: "0.0.0-drift"/' \
  "$SCRATCH/actionlint-version-drift/.github/workflows/security-repo.yml"
expect_pin_failure "$SCRATCH/actionlint-version-drift" \
  "FAIL - ci.yml: actionlint version '" \
  "security-repo.yml actionlint version drift"

copy_root "$SCRATCH/actionlint-url-drift"
sed -i -E 's#(actionlint_[^_]+)_linux_amd64\.tar\.gz#\1_linux_arm64.tar.gz#' \
  "$SCRATCH/actionlint-url-drift/.github/workflows/ci.yml"
expect_pin_failure "$SCRATCH/actionlint-url-drift" \
  "FAIL - ci.yml: actionlint url '" \
  "ci.yml actionlint URL drift"

copy_root "$SCRATCH/actionlint-checksum-drift"
sed -i 's/ACTIONLINT_SHA256: ".*"/ACTIONLINT_SHA256: "0000000000000000000000000000000000000000000000000000000000000000"/' \
  "$SCRATCH/actionlint-checksum-drift/.github/workflows/security-repo.yml"
expect_pin_failure "$SCRATCH/actionlint-checksum-drift" \
  "FAIL - ci.yml: actionlint checksum '" \
  "actionlint checksum drift"

copy_root "$SCRATCH/osv-version-drift"
sed -i 's/OSV_SCANNER_VERSION: ".*"/OSV_SCANNER_VERSION: "0.0.0-drift"/' \
  "$SCRATCH/osv-version-drift/.github/workflows/security-repo.yml"
expect_pin_failure "$SCRATCH/osv-version-drift" \
  "FAIL - ci.yml: osv-scanner version '" \
  "security-repo.yml osv-scanner version drift"

copy_root "$SCRATCH/osv-url-drift"
sed -i 's#osv-scanner_linux_amd64#osv-scanner_linux_arm64#' \
  "$SCRATCH/osv-url-drift/.github/workflows/ci.yml"
expect_pin_failure "$SCRATCH/osv-url-drift" \
  "FAIL - ci.yml: osv-scanner url '" \
  "ci.yml osv-scanner URL drift"

copy_root "$SCRATCH/osv-checksum-drift"
sed -i 's/OSV_SCANNER_SHA256: ".*"/OSV_SCANNER_SHA256: "0000000000000000000000000000000000000000000000000000000000000000"/' \
  "$SCRATCH/osv-checksum-drift/.github/workflows/security-repo.yml"
expect_pin_failure "$SCRATCH/osv-checksum-drift" \
  "FAIL - ci.yml: osv-scanner checksum '" \
  "osv-scanner checksum drift"

copy_root "$SCRATCH/readme-zizmor-drift"
sed -i -E 's/uvx --from zizmor==[^ ]+/uvx --from zizmor==0.0.0-drift/' \
  "$SCRATCH/readme-zizmor-drift/README.md"
expect_pin_failure "$SCRATCH/readme-zizmor-drift" \
  "FAIL - README.md: zizmor version '0.0.0-drift' != security-repo.yml '" \
  "README zizmor version drift"

[[ $FAILURES -eq 0 ]] || { echo "$FAILURES check(s) failed"; exit 1; }
echo "all checks passed"
