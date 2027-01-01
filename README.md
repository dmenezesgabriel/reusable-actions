# reusable-actions

Reusable GitHub Actions workflows and composite actions. External actions are pinned to full commit SHAs, and checks run in GitHub Actions.

## Security & Supply-Chain Contract

Every workflow and composite action in this repository enforces these invariants. `actionlint` and `zizmor --persona pedantic` run on every pull request, push to `main`, and manual run through `ci.yml`. `CodeQL` runs on pull requests to `main`, pushes to `main`, and a weekly schedule. `OpenSSF Scorecard` runs on pushes to `main`, branch protection rule changes, and a weekly schedule; it has no `pull_request` trigger.

- **Default-deny permissions (OWASP CI/CD-SEC-2):** Top-level `permissions: {}` on every workflow; each job declares only the minimal scopes it needs, with inline comments explaining every `write` scope.
- **Immutable SHA pinning (OWASP CI/CD-SEC-8):** Every external `uses:` reference is pinned to a full 40-character commit SHA with its `# vX.Y.Z` tag comment. Direct binary downloads use `curl -fsSL --retry 3 --retry-all-errors` and are verified against a pinned SHA-256 checksum (`sha256sum -c -`).
- **Explicit LTS runners:** Every job that runs on a runner uses `ubuntu-24.04` (plus `ubuntu-24.04-arm` for the `setup-uv` architecture smoke test); no workflow uses floating `ubuntu-latest`.
- **Credential & runaway-job hygiene:** Every `actions/checkout` sets `persist-credentials: false`; every job that runs steps declares `timeout-minutes:`; dynamic `inputs.*` and `github.event.*` values pass through `env:`, never interpolated directly into `run:` scripts.
- **Self-contained reusable workflows:** Reusable workflows under `.github/workflows/` never call `./actions/...`, avoiding cross-repo local-path resolution errors for external callers.
- **Dependency cooldowns (OWASP CI/CD-SEC-3):** `.github/dependabot.yml` enforces a 7-day `cooldown` on updates.

## Quick Start (Consuming a Reusable Workflow)

Pin every caller to the full 40-character commit SHA of a release and add `.github/dependabot.yml` (`package-ecosystem: "github-actions"`, `cooldown: { default-days: 7 }`) so Dependabot updates pins automatically. The latest release is listed on the [releases page](https://github.com/dmenezesgabriel/reusable-actions/releases/latest).

Print the commit SHA of the latest release tag with:

```bash
gh api repos/dmenezesgabriel/reusable-actions/releases/latest --jq .tag_name | xargs -I{} gh api repos/dmenezesgabriel/reusable-actions/commits/{} --jq .sha
```

The `commits/<tag>` endpoint peels annotated tags and returns a commit SHA. Put that SHA in place of `<release-commit-sha>` and use the tag in the `# vX.Y.Z` comment.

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
    uses: dmenezesgabriel/reusable-actions/.github/workflows/security-repo.yml@<release-commit-sha> # vX.Y.Z
    with:
      osv_lockfiles: "uv.lock" # whitespace-separated paths; requirements.txt:<path> for other requirements files
```

### Spec Framework Drift & Conventional Commits (inside `.github/workflows/ci.yml`)

```yaml
  spec-framework:
    permissions:
      contents: read
    uses: dmenezesgabriel/reusable-actions/.github/workflows/spec-framework.yml@<release-commit-sha> # vX.Y.Z

  conventional-commits:
    if: ${{ github.event_name == 'pull_request' }}
    permissions:
      contents: read
    uses: dmenezesgabriel/reusable-actions/.github/workflows/conventional-commits.yml@<release-commit-sha> # vX.Y.Z
```

## Reusable Workflows (`workflow_call`)

| Workflow | Purpose | Key Inputs |
| --- | --- | --- |
| `security-repo.yml` | Hardened repo scanners: `gitleaks`, `actionlint`, `zizmor --persona pedantic`, `dependency-review`, optional `osv-scanner` & `opengrep` | `run_gitleaks`, `run_actionlint`, `run_zizmor`, `zizmor_paths`, `run_dependency_review`, `osv_lockfiles`, `opengrep_configs`, `opengrep_paths`, `opengrep_error` (default `true`; `false` reports findings without failing) |
| `security-container.yml` | Pinned `grype` CVE scan for Docker images (exposes `outputs.db_cache_key`) | `dockerfile`, `context`, `target`, `image_tag`, `fail_on`, `db_cache` (default `true`; uses about 611 MiB of the repository cache quota per DB version, `false` downloads the DB on every run), `buildx_cache` (default `false`; ignored on tags and releases) |
| `pages-deploy.yml` | Hardened GitHub Pages deploy from an uploaded `github-pages` artifact (exposes `outputs.page_url`; deploys serialize per repository) | `environment` |
| `release-tag.yml` | Fork-safe `merge_commit_sha` annotated tagger for `release/*` PRs via GitHub App token | `app_client_id`, `tag_script`, `require_credentials` (default `true`; secret: `app_private_key`) |
| `conventional-commits.yml` | PR commit-subject & PR-title Conventional Commits enforcement | `check_pr_title`, `check_commits`, `allowed_types` |
| `spec-framework.yml` | Runs `engineering-kit` (`ekit drift`) against `HEAD` (`doc-framework.yml` kept as deprecated alias until `v1.0.0`) | `min_severity`, `ekit_ref` (default empty: the full commit SHA in [`ekit-ref.txt`](ekit-ref.txt) at the version you call, bumped to the latest `engineering-kit` release by `bump-ekit-ref.yml`; never a moving branch) |

Bump PRs from `bump-ekit-ref.yml` are opened with `GITHUB_TOKEN`, so `pull_request` CI does not start automatically and `workflow_dispatch` runs do not satisfy the PR's required checks. Close and reopen the PR (as with `release-please` PRs) to run required CI before merging.

## Composite Actions (`actions/<name>`)

| Action | Purpose |
| --- | --- |
| `actions/install-pinned-binary` | Downloads a release binary/tarball with `curl -fsSL --retry 3 --retry-all-errors`, verifies `sha256sum`, and extracts/installs to `RUNNER_TEMP` |
| `actions/setup-uv` | SHA-pinned `astral-sh/setup-uv` + pinned `uv` version with a per-architecture checksum (Linux X64/ARM64) + optional `uv sync` (see [`setup-uv` inputs](#setup-uv-inputs)) |
| `actions/setup-node-pnpm` | SHA-pinned `actions/setup-node` (default Node `24.24.0`) + `corepack enable` + pinned fallback pnpm `12.30.1` (a `packageManager` field in `package.json` wins unchanged) + `pnpm install --frozen-lockfile` + optional Playwright Chromium |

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
- uses: dmenezesgabriel/reusable-actions/actions/setup-uv@<release-commit-sha> # vX.Y.Z
  with:
    python-version: "3.12"
    enable-cache: "true" # build/test jobs only
    sync-args: --all-packages --dev --frozen --extra transformers --extra evaluation
```

## Upgrading to v0.3.1

No input changes are needed.

- `security-container.yml`: no longer uses any `docker/*` action. For this workflow only, a strict Actions allowlist needs only `actions/*` and this repository; if you added `docker/*` to an allowlist for v0.3.0, you can remove it.

## Upgrading to v0.3.0

Job names, and so required check names, are unchanged.

- `security-repo.yml`: `opengrep_error` defaults to `true`; pass `opengrep_error: false` to report findings without failing.
- `release-tag.yml`: `require_credentials` defaults to `true`; pass `require_credentials: false` to warn and skip when App credentials are missing. A merged `release/*` PR that yields no tag fails the job.
- `security-container.yml`: the `grype` scan now runs on pull requests; add `if: ${{ github.event_name != 'pull_request' }}` to the caller job to skip it there.
- `security-container.yml`: the grype DB cache uses about 611 MiB of the repository's 10 GB cache quota per DB version; set `db_cache: false` to turn it off.
- `setup-uv`: installs uv `0.14.0` by default; set `uv-version: "0.11.8"` to keep the old default.
- `setup-node-pnpm`: defaults to Node `24.24.0` and pnpm `12.30.1`; set `node-version: "24.18.0"` to keep the old Node default, or set `pnpm-version` or `packageManager` for another pnpm version.

## What Stays Local in Consuming Repos

See [ADR-0002](docs/adr/0002-reusable-actions-boundaries.md):

- **Language/app `ci.yml` build & test matrices** — repo-specific; consume our composite setup actions instead.
- **`codeql.yml` and `scorecard.yml`** — OpenSSF Scorecard's static `SAST` check inspects the repository's own `.github/workflows/*.yml` for `github/codeql-action`, and `publish_results: true` inspects the triggering workflow directly.
- **Artifact-specific `release.yml`** — publishing (wheel, npm tarball, Android APK) plus SLSA build provenance (`actions/attest-build-provenance`) stays in the owning repository.

## Local Verification

Run the same checks locally before pushing:

```bash
actionlint                                                 # GitHub Actions syntax & type checks
uvx --from zizmor==1.33.1 zizmor --persona pedantic --offline .github/ actions/  # Supply-chain & template-injection audit
ekit drift . --rev HEAD --min-severity error --summary     # Spec-framework doc invariant check
gh act -j smoke-test-actions                               # Local Docker smoke test of composite actions
bash -c 'set -e; for t in tests/*.test.sh; do "$t"; done'  # All test scripts (one downloads the pinned scanners)
```
