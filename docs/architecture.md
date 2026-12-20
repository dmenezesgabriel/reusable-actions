# reusable-actions — Architecture

An [arc42](https://arc42.org/documentation/) description of `reusable-actions`: centralized, SHA-pinned GitHub Actions reusable workflows and composite actions for `dmenezesgabriel/*` public repositories.

## 1. Introduction and goals

Eliminate cross-repository CI drift and copy-pasted security/release boilerplate across public repositories while keeping `zizmor --persona pedantic` and OpenSSF Scorecard checks green.

### Quality goals

| Goal | What it means here |
| --- | --- |
| **Supply-chain integrity** | Every third-party action pinned to a 40-char commit SHA; every downloaded binary verified by SHA256 checksum |
| **Zero template injection** | All dynamic inputs/events passed through `env:`, never interpolated inside `run:` |
| **Deep, decoupled interfaces** | Each reusable workflow/action hides substantial mechanics behind minimal caller inputs and serves one actor |

### Out of scope

- Language-specific test matrices (`ci.yml`) and package-specific release publishing (`release.yml`).
- Wrapping `ossf/scorecard-action` or `github/codeql-action` (see [ADR-0002](adr/0002-reusable-actions-boundaries.md)).

## 2. Constraints

| Constraint | Source |
| --- | --- |
| Durable docs never cite ephemeral PRDs or gitignored reference checkouts | [ADR-0001](adr/0001-split-durable-decisions-from-ephemeral-build-evidence.md) |
| Centralization boundary (deep cross-cutting workflows/actions only; keep CodeQL/Scorecard/language CI local) | [ADR-0002](adr/0002-reusable-actions-boundaries.md) |
| Top-level `permissions: {}` default-deny and `persist-credentials: false` on every checkout | Self-CI `zizmor --persona pedantic` |

## 3. Context and scope

Consuming public repositories invoke `.github/workflows/*.yml` via `workflow_call` and `actions/*` via `uses:`, pinned to full commit SHAs updated automatically by Dependabot.

## 4. Solution strategy

- Keep reusable workflows **self-contained** (no `./actions/...` references that break external callers).
- Provide standalone composite actions under `actions/` for callers to reuse inside their own repo-specific `ci.yml`.
- Version with SemVer tags via `release-please` so Dependabot tracks SHA + tag comment updates across all consuming repos.

## 5. Building block view

- `.github/workflows/security-repo.yml` — Repo-level security scanners (`gitleaks`, `actionlint`, `zizmor`, `dependency-review`, `osv-scanner`, `opengrep`).
- `.github/workflows/security-container.yml` — Container image scanning (`grype`).
- `.github/workflows/pages-deploy.yml` — GitHub Pages artifact deployment.
- `.github/workflows/release-tag.yml` — Fork-safe GitHub App merge-commit tagger.
- `.github/workflows/conventional-commits.yml` — PR commit-subject and PR-title Conventional Commits validator.
- `.github/workflows/spec-framework.yml` — `engineering-kit` (`ekit drift`) spec-invariant gate (`doc-framework.yml` retained as deprecated alias until `v1.0.0`).
- `actions/install-pinned-binary/`, `actions/setup-uv/`, `actions/setup-node-pnpm/` — Reusable composite actions.

## 6. Runtime view

1. A consuming repo triggers a workflow (`push`, `pull_request`, `schedule`, `workflow_dispatch`) and delegates a job to `dmenezesgabriel/reusable-actions/.github/workflows/<name>.yml@<sha>`.
2. Inside the reusable workflow, each job checks out the caller's repo with `persist-credentials: false`, downloads/verifies any required pinned binary via `sha256sum -c -`, and runs with minimal scoped `GITHUB_TOKEN` permissions.

## 7. Deployment view

Published as a public GitHub repository (`dmenezesgabriel/reusable-actions`) with SemVer tags cut by `release-please`.

## 8. Cross-cutting concepts

- Every download uses `curl -fsSL --retry 3` + `sha256sum -c -`.
- Every runner is pinned to `ubuntu-24.04` (never floating `ubuntu-latest`).
- Every script runs with `set -euo pipefail`.

## 9. Architecture decisions

Recorded as MADR 4.0 documents under [`adr/`](adr/):
- [ADR-0001](adr/0001-split-durable-decisions-from-ephemeral-build-evidence.md)
- [ADR-0002](adr/0002-reusable-actions-boundaries.md)

## 10. Quality requirements

| Gate | Command | Pass criteria |
| --- | --- | --- |
| Workflow security audit | `zizmor --persona pedantic --no-progress .github/ actions/` | Zero findings (exit 0) |
| Workflow syntax & shellcheck | `actionlint -color` | Zero findings (exit 0) |
| Doc invariants | `ekit drift . --min-severity error --summary` | Exit 0 |

## 11. Risks and technical debt

- Binary SHA256 checksums (`gitleaks`, `osv-scanner`, `actionlint`, `zizmor`, `opengrep`, `grype`) are not auto-bumped by Dependabot; bump them intentionally on a monthly cadence in this one repository.

## 12. Glossary

| Term | Meaning |
| --- | --- |
| Reusable workflow | A workflow triggered by `on: workflow_call` invoked as a job via `uses:` |
| Composite action | A multi-step action under `actions/<name>/action.yml` invoked as a step via `uses:` |
