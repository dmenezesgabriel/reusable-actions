# ADR-0002 — Centralization boundaries for reusable GitHub Actions

- Status: Accepted
- Date: 2026-12-19

## Context

An audit of the 6 public repositories with GitHub Actions workflows (`bi-as-code`, `claude-acc-manager`, `engineering-kit`, `jupydroid`, `mlops`, `notes` — 26 workflows, ~3,370 lines) measured significant duplication and version drift:
- `actions/checkout` (58 uses, 3 refs), `astral-sh/setup-uv` (15 uses, 4 refs), `actions/create-github-app-token` (5 uses, 3 refs), `ossf/scorecard-action` (3 uses, 3 SHAs), `github/codeql-action/*` (3 uses, 3 SHAs), and GitHub Pages actions (5 repos, 3 refs).
- Over 500 lines of copy-pasted binary-pinned security scanners (`gitleaks`, `osv-scanner`, `opengrep`, `grype`, `actionlint`, `zizmor`) and ~520 lines of duplicated release PR/tagging workflows (`release-cut.yml`, `release-tag.yml`).
- Meanwhile, public repos `autopilot`, `engineering-kit`, `mlops`, and `notes` lacked hardened security scanning or SHA pinning.

At the same time, over-centralizing everything into a monolithic CI wrapper would couple unrelated language stacks and trigger known OpenSSF Scorecard static-detection caveats.

## Decision

1. **Centralize deep, cross-cutting workflows and setup composite actions** in `dmenezesgabriel/reusable-actions`:
   - Reusable workflows (`workflow_call`): `security-repo.yml`, `security-container.yml`, `pages-deploy.yml`, `release-tag.yml`, `conventional-commits.yml`, `doc-framework.yml`.
   - Composite actions (`actions/`): `install-pinned-binary`, `setup-uv`, `setup-node-pnpm`.
2. **Keep reusable workflows self-contained** (no `./actions/...` calls inside `workflow_call` workflows, because relative `./` paths resolve against the caller's repository checkout).
3. **Keep repo-specific and Scorecard-inspected workflows local:**
   - Language/app `ci.yml` build & test matrices and package-specific `release.yml` publishing stay local (calling our composite setup actions).
   - `codeql` and `scorecard.yml` stay local: OpenSSF Scorecard's static `SAST` check inspects the repository's own `.github/workflows/*.yml` for `github/codeql-action`, and `ossf/scorecard-action` with `publish_results: true` validates the triggering workflow's own structure/permissions while requiring ~25 lines of caller boilerplate anyway.
4. **Enforce strict supply-chain pinning:** Every consumer pins `dmenezesgabriel/reusable-actions/... @<40-char-sha> # vX.Y.Z` and runs Dependabot (`github-actions`) to automate updates.

## Consequences

- **Positive:** One central place owns binary versions/SHA256s, third-party action SHAs, `curl --retry 3`, `persist-credentials: false`, and `zizmor --persona pedantic` compliance. New public repos gain full security + doc-drift CI in ~15 lines.
- **Negative:** Binary checksums inside `security-*.yml` still require periodic manual bumps (in one repo instead of six); `scorecard.yml` and `codeql` remain small local files kept fresh by Dependabot.
