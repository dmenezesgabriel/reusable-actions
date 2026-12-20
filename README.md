# reusable-actions

Centralized, hardened, SHA-pinned GitHub Actions reusable workflows and composite actions shared across `dmenezesgabriel/*` public repositories.

## Design rules

- **Default-deny permissions:** Every workflow sets top-level `permissions: {}` and declares minimal per-job scopes.
- **No unpinned dependencies:** Every third-party action is pinned to a full 40-character commit SHA with its `# vX.Y.Z` tag comment; every downloaded binary is verified by SHA256 checksum (`sha256sum -c -`) with `curl -fsSL --retry 3`.
- **Zero template injection:** Dynamic `inputs.*` and `github.event.*` values always pass through `env:`, never interpolated directly into `run:` scripts (`zizmor --persona pedantic` clean).
- **Self-contained reusable workflows:** Each `.github/workflows/*.yml` reusable workflow avoids `./actions/...` calls so external callers never hit cross-repo local-path resolution errors.

## Reusable Workflows (`workflow_call`)

Pin every caller to a full 40-character commit SHA and add `.github/dependabot.yml` (`package-ecosystem: "github-actions"`) so Dependabot opens PRs automatically on each release:

```yaml
uses: dmenezesgabriel/reusable-actions/.github/workflows/<name>.yml@<40-char-sha> # v1.0.0
```

| Workflow | Purpose | Key Inputs |
| --- | --- | --- |
| `security-repo.yml` | Hardened repo scanners: `gitleaks`, `actionlint`, `zizmor`, `dependency-review`, optional `osv-scanner` & `opengrep` | `run_gitleaks`, `run_actionlint`, `run_zizmor`, `run_dependency_review`, `osv_lockfiles`, `opengrep_configs`, `opengrep_paths` |
| `security-container.yml` | Pinned `grype` CVE scan for Docker images | `dockerfile`, `context`, `target`, `image_tag`, `fail_on` |
| `pages-deploy.yml` | Hardened GitHub Pages deploy from an uploaded `github-pages` artifact | `environment` |
| `release-tag.yml` | Fork-safe `merge_commit_sha` annotated tagger for `release/*` PRs via GitHub App token | `owner`, `repository`, `app_client_id`, `tag_script` (secret: `app_private_key`) |
| `conventional-commits.yml` | PR commit-subject & PR-title Conventional Commits enforcement (regex or `commitlint`/`cz`) | `check_pr_title`, `check_commits` |
| `spec-framework.yml` | Runs `engineering-kit` (`ekit drift`) against `HEAD` (`doc-framework.yml` kept as deprecated alias until `v1.0.0`) | `min_severity`, `ekit_ref` |

## Composite Actions (`actions/<name>`)

| Action | Purpose |
| --- | --- |
| `actions/install-pinned-binary` | Downloads a release binary/tarball with `curl -fsSL --retry 3`, verifies `sha256sum`, and extracts/installs to `RUNNER_TEMP` |
| `actions/setup-uv` | SHA-pinned `astral-sh/setup-uv` + pinned `uv` version/checksum + optional `uv sync --locked` |
| `actions/setup-node-pnpm` | SHA-pinned `actions/setup-node` + `corepack enable` + `pnpm install --frozen-lockfile` + optional Playwright Chromium |

## What Stays Local in Consuming Repos

See [ADR-0002](docs/adr/0002-reusable-actions-boundaries.md):
- Language/app `ci.yml` build & test matrices (use our composite setup actions instead).
- Artifact-specific `release.yml` publishing (Android APK, PyPI, npm).
- `scorecard.yml` and `codeql` jobs (OpenSSF Scorecard's static `SAST` check and `publish_results: true` inspect the repo's own workflow files directly).

## Publish & Migration Plan

1. Create public GitHub repo `dmenezesgabriel/reusable-actions` and push `main`.
2. Tag `v1.0.0` (or merge the initial `release-please` PR) and copy its 40-char commit SHA.
3. Migrate public repos in order of lowest blast radius:
   - **Wave 1 (greenfield / no security CI yet):** `autopilot`, `engineering-kit`, `mlops`, `notes` — add `security-repo.yml`, `doc-framework.yml`, and `pages-deploy.yml` (where applicable) + `dependabot.yml`.
   - **Wave 2 (idle/paused hardened repos):** `claude-acc-manager`, `jupydroid` — replace duplicated `security.yml` scanner jobs, `release-tag.yml`, and `docs.yml` deploy job.
   - **Wave 3 (active worker repos once idle):** `bi-as-code` — replace duplicated `security.yml` scanner jobs, `conventional-commits.yml`, `deploy.yml` deploy job, and `.github/actions/setup`.
