#!/usr/bin/env bash
# Docs consistency tests: README workflow and action input tables must match
# the YAML they document, and README must not hardcode a 40-hex commit pin.
# PyYAML 6.0.1 is preinstalled on the ubuntu-24.04 runner (verified in run
# 52980030492), so no install step is needed. Run: tests/docs.test.sh
set -euo pipefail

REPO_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SCRATCH=$(mktemp -d)
trap 'rm -rf "$SCRATCH"' EXIT
FAILURES=0

check_docs() {
  local root=$1
  python3 - "$root" <<'PY'
import pathlib
import re
import sys

import yaml

root = pathlib.Path(sys.argv[1])
readme = (root / "README.md").read_text(encoding="utf-8")
failures = []

for match in re.finditer(r"(?<![0-9a-f])[0-9a-f]{40}(?![0-9a-f])", readme):
    failures.append(
        f"README contains a literal 40-hex commit SHA '{match.group(0)}'; "
        "use a placeholder and link to the latest release"
    )


def section_lines(prefix):
    lines = readme.splitlines()
    for index, line in enumerate(lines):
        if line.startswith(prefix):
            result = []
            for body in lines[index + 1:]:
                if body.startswith("## ") or body.startswith("### "):
                    break
                result.append(body)
            return result
    failures.append(f"README is missing section starting with '{prefix}'")
    return []


def table_cells(line):
    return [cell.strip() for cell in line.strip().strip("|").split("|")]


def documented_inputs(cell):
    tokens = []
    depth = 0
    index = 0
    while index < len(cell):
        char = cell[index]
        if char == "(":
            depth += 1
        elif char == ")" and depth:
            depth -= 1
        elif char == "`" and depth == 0:
            end = cell.find("`", index + 1)
            if end == -1:
                break
            token = cell[index + 1:end].strip()
            if re.fullmatch(r"[a-z][a-z0-9_-]*", token):
                tokens.append(token)
            index = end
        index += 1
    return tokens


def workflow_inputs(path):
    data = yaml.safe_load(path.read_text(encoding="utf-8"))
    # PyYAML parses the unquoted YAML key `on` as boolean True.
    on_block = data.get("on")
    if on_block is None:
        on_block = data.get(True)
    if not isinstance(on_block, dict) or "workflow_call" not in on_block:
        return None
    call = on_block.get("workflow_call") or {}
    return call.get("inputs") or {}


seen_workflows = 0
for line in section_lines("## Reusable Workflows"):
    if not line.strip().startswith("|"):
        continue
    cells = table_cells(line)
    if len(cells) < 3:
        continue
    name_match = re.fullmatch(r"`([^`]+\.yml)`", cells[0])
    if not name_match:
        continue
    filename = name_match.group(1)
    seen_workflows += 1
    path = root / ".github" / "workflows" / filename
    if not path.is_file():
        failures.append(f"{filename}: README lists this workflow but the file is missing")
        continue
    inputs = workflow_inputs(path)
    if inputs is None:
        failures.append(f"{filename}: workflow has no workflow_call inputs")
        continue
    documented = documented_inputs(cells[2])
    for name in documented:
        if name not in inputs:
            failures.append(
                f"{filename}: documented input '{name}' is not declared in workflow_call.inputs"
            )
    for name in inputs:
        if name not in documented:
            failures.append(
                f"{filename}: input '{name}' is declared in workflow_call.inputs but not documented in README"
            )
if not seen_workflows:
    failures.append("README has no reusable workflow rows")


def table_default(cell):
    match = re.search(r"`([^`]*)`", cell)
    value = match.group(1) if match else cell.strip()
    if value in ('""', "''"):
        return ""
    if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
        return value[1:-1]
    return value


uv_documented = {}
for line in section_lines("### `setup-uv` inputs"):
    if not line.strip().startswith("|"):
        continue
    cells = table_cells(line)
    if len(cells) < 2:
        continue
    name_match = re.fullmatch(r"`([a-z][a-z0-9_-]*)`", cells[0])
    if not name_match:
        continue
    uv_documented[name_match.group(1)] = table_default(cells[1])

if not uv_documented:
    failures.append("README has no setup-uv input rows")

action_path = root / "actions" / "setup-uv" / "action.yml"
action = yaml.safe_load(action_path.read_text(encoding="utf-8")) or {}
uv_inputs = action.get("inputs") or {}
for name, default in uv_documented.items():
    if name not in uv_inputs:
        failures.append(f"setup-uv: documented input '{name}' is not declared in action.yml inputs")
        continue
    actual = uv_inputs[name].get("default", "")
    actual_text = "" if actual is None else str(actual)
    if default != actual_text:
        failures.append(
            f"setup-uv: input '{name}' default '{default}' does not match action.yml default '{actual_text}'"
        )
for name in uv_inputs:
    if name not in uv_documented:
        failures.append(f"setup-uv: input '{name}' is declared in action.yml but not documented in README")

if failures:
    for failure in failures:
        print(f"FAIL - {failure}")
    sys.exit(1)
print("README input tables match workflow and action YAML")
PY
}

copy_root() {
  local dest=$1
  mkdir -p "$dest/.github" "$dest/actions"
  cp "$REPO_ROOT/README.md" "$dest/"
  cp -R "$REPO_ROOT/.github/workflows" "$dest/.github/"
  cp -R "$REPO_ROOT/actions/." "$dest/actions/"
}

if out=$(check_docs "$REPO_ROOT" 2>&1); then
  echo "ok   - README input tables match workflow and action YAML"
else
  echo "FAIL - README input tables do not match workflow and action YAML"
  printf '%s\n' "$out"
  FAILURES=$((FAILURES + 1))
fi

# A made-up documented input must fail, naming the workflow and the input.
copy_root "$SCRATCH/fake-input"
python3 - "$SCRATCH/fake-input/README.md" <<'PY'
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
path.write_text(text.replace("`opengrep_error`", "`fake_input`, `opengrep_error`"), encoding="utf-8")
PY
if out=$(check_docs "$SCRATCH/fake-input" 2>&1); then
  echo "FAIL - self-test: made-up input was not rejected"
  FAILURES=$((FAILURES + 1))
elif [[ $out != *"FAIL - security-repo.yml: documented input 'fake_input' is not declared"* ]]; then
  echo "FAIL - self-test: made-up input failed without the expected message: $out"
  FAILURES=$((FAILURES + 1))
else
  echo "ok   - self-test: made-up workflow input is rejected"
fi

# A wrong documented default must fail, naming the input and both values.
copy_root "$SCRATCH/wrong-default"
python3 - "$SCRATCH/wrong-default/README.md" <<'PY'
import pathlib
import re
import sys

path = pathlib.Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
text, count = re.subn(
    r"(\| `uv-version` \| `)[^`]*(` \|)",
    r"\g<1>9.9.9\g<2>",
    text,
    count=1,
)
assert count == 1, "uv-version row not found"
path.write_text(text, encoding="utf-8")
PY
if out=$(check_docs "$SCRATCH/wrong-default" 2>&1); then
  echo "FAIL - self-test: wrong default was not rejected"
  FAILURES=$((FAILURES + 1))
elif [[ $out != *"FAIL - setup-uv: input 'uv-version' default '9.9.9' does not match action.yml default"* ]]; then
  echo "FAIL - self-test: wrong default failed without the expected message: $out"
  FAILURES=$((FAILURES + 1))
else
  echo "ok   - self-test: wrong setup-uv default is rejected"
fi

[[ $FAILURES -eq 0 ]] || { echo "$FAILURES check(s) failed"; exit 1; }
echo "all checks passed"
