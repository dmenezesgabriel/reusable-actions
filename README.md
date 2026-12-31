# reusable-actions

Centralized, hardened, SHA-pinned GitHub Actions reusable workflows and composite actions. All checks run 100% open source in GitHub Actions with zero third-party SaaS portals.

## Security & Supply-Chain Contract

Every workflow and composite action in this repository enforces these invariants (verified on every PR by `actionlint`, `zizmor --persona pedantic`, `CodeQL`, and `OpenSSF Scorecard`):

- **Default-deny permissions (OWASP CI/CD-SEC-2):** Top-level `permissions: {}` on every workflow; each job declares only the minimal scopes it needs (with inline comments explaining every `write` scope).
- **Immutable SHA pinning (OWASP CI/CD-SEC-8):** Every `uses:` reference is pinned to a full 40-character commit SHA with its `# vX.Y.Z` tag comment. Every downloaded binary uses `curl -fsSL --retry 3` and is verified against a pinned SHA-256 checksum (`sha256sum -c -`).
- **Explicit LTS runners:** Every job pins `runs-on: ubuntu-24.04` (or `ubuntu-24.04-arm` for the `setup-uv` architecture smoke test; never floating `ubuntu-latest`) so upstream GitHub runner image rollouts cannot break CI without an explicit PR.
- **Credential & runaway-job hygiene:** Every `actions/checkout` sets `persist-credentials: false`; every job declares `timeout-minutes:`; dynamic `inputs.*` and `github.event.*` values pass through `env:`, never interpolated directly into `run:` scripts.
- **Self-contained reusable workflows:** Reusable workflows under `.github/workflows/` never call `./actions/...`, avoiding cross-repo local-path resolution errors for external callers.
- **Dependency cooldowns (OWASP CI/CD-SEC-3):** `.github/dependabot.yml` enforces a 7-day `cooldown` on updates.

## Quick Start (Consuming a Reusable Workflow)

Pin every caller to a full 40-character release commit SHA (current release: `v0.1.2` = `e7848639730b48aae6d1cd2eb0b642aa8a2eee95`) and add `.github/dependabot.yml` (`package-ecosystem: "github-actions"`, `cooldown: { default-days: 7 }`) so Dependabot updates pins automatically.

### Security Scanning (`.github/workflows/security.yml`)

```yaml
name: Security

on:
  pull_request:
    branches: [main]
  push:
    branches: [main]
  schedule:
    - cron: "15 5 * * 1"
  workflow_dispatch:

permissions: {}

concurrency:
  group: security-${{ github.workflow }}-${{ github.ref }}-${{ github.event.pull_request.number || github.sha }}
  cancel-in-progress: true

jobs:
  security:
    permissions:
      contents: read
    uses: dmenezesgabriel/reusable-actions/.github/workflows/security-repo.yml@e7848639730b48aae6d1cd2eb0b642aa8a2eee95 # v0.1.2
    with:
      osv_lockfiles: "uv.lock" # or "package-lock.json", comma-separated
```

### Spec Framework Drift & Conventional Commits (inside `.github/workflows/ci.yml`)

```yaml
  spec-framework:
    permissions:
      contents: read
    uses: dmenezesgabriel/reusable-actions/.github/workflows/spec-framework.yml@e7848639730b48aae6d1cd2eb0b642aa8a2eee95 # v0.1.2

  conventional-commits:
    if: ${{ github.event_name == 'pull_request' }}
    permissions:
      contents: read
    uses: dmenezesgabriel/reusable-actions/.github/workflows/conventional-commits.yml@e7848639730b48aae6d1cd2eb0b642aa8a2eee95 # v0.1.2
```

## Reusable Workflows (`workflow_call`)

| Workflow | Purpose | Key Inputs |
| --- | --- | --- |
| `security-repo.yml` | Hardened repo scanners: `gitleaks`, `actionlint`, `zizmor --persona pedantic`, `dependency-review`, optional `osv-scanner` & `opengrep` | `run_gitleaks`, `run_actionlint`, `run_zizmor`, `run_dependency_review`, `osv_lockfiles`, `opengrep_configs`, `opengrep_paths`, `opengrep_error` (default `true`; `false` reports findings without failing) |
| `security-container.yml` | Pinned `grype` CVE scan for Docker images | `dockerfile`, `context`, `target`, `image_tag`, `fail_on`, `db_cache` (default `true`; uses about 611 MiB of the repository cache quota per DB version, `false` downloads the DB on every run), `buildx_cache` (default `false`; ignored on tags and releases) |
| `pages-deploy.yml` | Hardened GitHub Pages deploy from an uploaded `github-pages` artifact (exposes `outputs.page_url`; deploys serialize per repository) | `environment` |
| `release-tag.yml` | Fork-safe `merge_commit_sha` annotated tagger for `release/*` PRs via GitHub App token | `app_client_id`, `tag_script`, `require_credentials` (secret: `app_private_key`) |
| `conventional-commits.yml` | PR commit-subject & PR-title Conventional Commits enforcement | `check_pr_title`, `check_commits` |
| `spec-framework.yml` | Runs `engineering-kit` (`ekit drift`) against `HEAD` (`doc-framework.yml` kept as deprecated alias until `v1.0.0`) | `min_severity`, `ekit_ref` (default empty: the full commit SHA in [`ekit-ref.txt`](ekit-ref.txt) at the version you call, bumped to the latest `engineering-kit` release by `bump-ekit-ref.yml`; never a moving branch) |

Bump PRs from `bump-ekit-ref.yml` are opened with `GITHUB_TOKEN`, so `pull_request` CI does not start automatically and `workflow_dispatch` runs do not satisfy the PR's required checks. Close and reopen the PR (as with `release-please` PRs) to run required CI before merging.

## Composite Actions (`actions/<name>`)

| Action | Purpose |
| --- | --- |
| `actions/install-pinned-binary` | Downloads a release binary/tarball with `curl -fsSL --retry 3 --retry-all-errors`, verifies `sha256sum`, and extracts/installs to `RUNNER_TEMP` |
| `actions/setup-uv` | SHA-pinned `astral-sh/setup-uv` + pinned `uv` version with a per-architecture checksum (Linux X64/ARM64) + optional `uv sync` (see [`setup-uv` inputs](#setup-uv-inputs)) |
| `actions/setup-node-pnpm` | SHA-pinned `actions/setup-node` + `corepack enable` + pinned fallback pnpm (a `packageManager` field in `package.json` wins unchanged) + `pnpm install --frozen-lockfile` + optional Playwright Chromium |

### `setup-uv` inputs

| Input | Default | Notes |
| --- | --- | --- |
| `python-version` | `""` | Empty reads `.python-version`; with neither, the runner's **system Python** is used (version depends on the runner image). |
| `uv-version` | `0.14.0` | Built-in checksums exist for `0.11.8` and `0.14.0`; for another version also pass `uv-checksum`. |
| `uv-checksum` | `""` | Empty selects the built-in SHA256 for `uv-version` on the runner (Linux `X64` or `ARM64`); unsupported OS/arch or a version without a built-in checksum fails naming it. Set to override. |
| `enable-cache` | `"false"` | Secure by default (no cache poisoning in release/deploy jobs); opt in with `"true"` from build/test jobs. |
| `sync` | `"true"` | Run `uv sync` after installing uv. |
| `sync-args` | `--locked` | Whitespace-separated `uv sync` arguments. **Replaces** the default (`--locked` and `--frozen` conflict). Passed via `env`, split into a bash array, never interpolated into the script; no shell quoting. |

```yaml
- uses: dmenezesgabriel/reusable-actions/actions/setup-uv@<full-sha> # vX.Y.Z
  with:
    python-version: "3.12"
    enable-cache: "true" # build/test jobs only
    sync-args: --all-packages --dev --frozen --extra transformers --extra evaluation
```

## What Stays Local in Consuming Repos

See [ADR-0002](docs/adr/0002-reusable-actions-boundaries.md):

- **Language/app `ci.yml` build & test matrices** — repo-specific; consume our composite setup actions instead.
- **`codeql.yml` and `scorecard.yml`** — OpenSSF Scorecard's static `SAST` check inspects the repository's own `.github/workflows/*.yml` for `github/codeql-action`, and `publish_results: true` inspects the triggering workflow directly.
- **Artifact-specific `release.yml`** — publishing (wheel, npm tarball, Android APK) plus SLSA build provenance (`actions/attest-build-provenance`) stays in the owning repository.

## Local Verification

Run the same checks locally before pushing:

```bash
actionlint                                                 # GitHub Actions syntax & type checks
uvx zizmor --persona pedantic --offline .github/ actions/  # Supply-chain & template-injection audit
ekit drift . --rev HEAD --min-severity error --summary     # Spec-framework doc invariant check
gh act -j smoke-test-actions                               # Local Docker smoke test of composite actions
tests/bump-ekit-ref.test.sh                                # Offline tests for the ekit_ref bump script
```
