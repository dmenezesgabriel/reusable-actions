# Changelog

## [0.3.1](https://github.com/dmenezesgabriel/reusable-actions/compare/v0.3.0...v0.3.1) (2027-01-01)


### Bug Fixes

* **security-container:** replace docker actions with buildx local cache ([708a175](https://github.com/dmenezesgabriel/reusable-actions/commit/708a17591e763c74254aac2244a14993eb6b09cc))

## [0.3.0](https://github.com/dmenezesgabriel/reusable-actions/compare/v0.2.3...v0.3.0) (2026-12-31)


### ⚠ BREAKING CHANGES

* **security-container:** an unguarded caller now runs the container scan on pull requests; to keep skipping it there, add `if: ${{ github.event_name != 'pull_request' }}` to the caller job.
* **security-repo:** opengrep findings now fail the security-repo job by default; set opengrep_error: false on the caller workflow to keep reporting findings without failing.
* **setup-node-pnpm:** callers relying on the default Node version now get 24.24.0; pin node-version to 24.18.0 to keep the old default.
* **setup-node-pnpm:** callers without a package.json packageManager field now get pnpm 12.30.1 instead of the latest release; set pnpm-version or packageManager to choose another version.
* **setup-uv:** setup-uv now installs uv 0.14.0 by default. Callers that need uv 0.11.8 must set uv-version: "0.11.8" explicitly.
* **release-tag:** callers that lack App credentials now fail unless they pass require_credentials: false; merged release/* PRs with no release tag and existing tags on another commit now fail the job instead of skipping or succeeding.

### Features

* **security-container:** add opt-in Buildx layer cache ([e15ccf1](https://github.com/dmenezesgabriel/reusable-actions/commit/e15ccf1bf19bd273cf40d7ee54a4a61a9bd4aaf3))
* **security-container:** let callers turn off the DB cache ([7190e98](https://github.com/dmenezesgabriel/reusable-actions/commit/7190e98114293c8612f92ee91e833ec933a82465))
* **security-container:** run the grype scan on pull requests ([ca38bcb](https://github.com/dmenezesgabriel/reusable-actions/commit/ca38bcbb030824f6e568614eed89982c640612f2))
* **security-repo:** fail on opengrep findings by default ([5f5f636](https://github.com/dmenezesgabriel/reusable-actions/commit/5f5f636febf9c61e3f48f3715f1555bf4752ff2b))
* **setup-uv:** default uv-version to 0.14.0 ([dfabfad](https://github.com/dmenezesgabriel/reusable-actions/commit/dfabfaddc67bec686c83b604a3ef54a39b72624b))


### Bug Fixes

* **install-pinned-binary:** retry all curl errors and test failure paths ([6574bf3](https://github.com/dmenezesgabriel/reusable-actions/commit/6574bf32e14a0c2cd866ebefa7b13bb42143b049))
* **pages-deploy:** serialize Pages deploys per repository ([e843992](https://github.com/dmenezesgabriel/reusable-actions/commit/e8439920556fd7ff6425cbf74628dcf0ab8cd61c))
* **release-tag:** normalize release subjects and fail on missed tags ([925b7aa](https://github.com/dmenezesgabriel/reusable-actions/commit/925b7aaef7494867121dc6f76ae858aa41e56696))
* **security-repo:** retry all curl errors on binary downloads ([f1e429c](https://github.com/dmenezesgabriel/reusable-actions/commit/f1e429c58afe31abb4a31748490a201ce647bdbc))
* **security-repo:** scope gitleaks PR scans to the PR commit range ([d86e7eb](https://github.com/dmenezesgabriel/reusable-actions/commit/d86e7eb42afd9e1a2fa68deab6c20b87746049b0))
* **setup-node-pnpm:** default to Node.js 24.24.0 ([8a635b6](https://github.com/dmenezesgabriel/reusable-actions/commit/8a635b6c7d7576b2efe9c4d87ce485ac78490f49))
* **setup-node-pnpm:** pin fallback pnpm 12.30.1 via Corepack hash ([3b0bc81](https://github.com/dmenezesgabriel/reusable-actions/commit/3b0bc81b4d1a32234bc179a008f4b4acdbd335d6))
* **setup-uv:** scope the uv cache key by uv version ([8e30913](https://github.com/dmenezesgabriel/reusable-actions/commit/8e30913a9496ee5c01fdc21f3f2de7f498d22d33))


### Performance Improvements

* **security-container:** cache the current grype vulnerability DB ([cc34842](https://github.com/dmenezesgabriel/reusable-actions/commit/cc348427f9e381b7431bd3adfa34ce16707475e9))

## [0.2.3](https://github.com/dmenezesgabriel/reusable-actions/compare/v0.2.2...v0.2.3) (2026-12-24)


### Bug Fixes

* **setup-uv:** bump astral-sh/setup-uv to v10.4.2 and track composite actions in dependabot ([#14](https://github.com/dmenezesgabriel/reusable-actions/issues/14)) ([037a4e6](https://github.com/dmenezesgabriel/reusable-actions/commit/037a4e6807efa1c240d516b51209580da5ad3250))

## [0.2.2](https://github.com/dmenezesgabriel/reusable-actions/compare/v0.2.1...v0.2.2) (2026-12-23)


### Bug Fixes

* **spec-framework:** default ekit_ref to the v0.3.0 commit SHA ([#11](https://github.com/dmenezesgabriel/reusable-actions/issues/11)) ([e1d7561](https://github.com/dmenezesgabriel/reusable-actions/commit/e1d756183268b9f0a0bc3555142017b0a0e60671))

## [0.2.1](https://github.com/dmenezesgabriel/reusable-actions/compare/v0.2.0...v0.2.1) (2026-12-23)


### Bug Fixes

* **spec-framework:** default ekit_ref to the v0.2.0 commit SHA instead of master ([#9](https://github.com/dmenezesgabriel/reusable-actions/issues/9)) ([f7762cb](https://github.com/dmenezesgabriel/reusable-actions/commit/f7762cbcb93ac4bed6292415143cbbf7a28ea86f))

## [0.2.0](https://github.com/dmenezesgabriel/reusable-actions/compare/v0.1.2...v0.2.0) (2026-12-23)


### ⚠ BREAKING CHANGES

* **setup-uv:** `enable-cache` now defaults to "false" and the `all-packages` input is removed in favour of `sync-args`.

### Features

* **setup-uv:** per-arch checksum, cache off by default, sync-args ([#7](https://github.com/dmenezesgabriel/reusable-actions/issues/7)) ([c50a0d1](https://github.com/dmenezesgabriel/reusable-actions/commit/c50a0d1387c78de8517b9c28bf69884b8eede0c3))

## [0.1.2](https://github.com/dmenezesgabriel/reusable-actions/compare/v0.1.1...v0.1.2) (2026-12-20)


### Features

* add spec-framework.yml as canonical ekit drift reusable workflow ([#3](https://github.com/dmenezesgabriel/reusable-actions/issues/3)) ([24322d9](https://github.com/dmenezesgabriel/reusable-actions/commit/24322d9e638ec3cfc50489149d954a951f77bb1e))

## [0.1.1](https://github.com/dmenezesgabriel/reusable-actions/compare/v0.1.0...v0.1.1) (2026-12-20)


### Features

* add governance files, pages page_url output, and full CI smoke matrix ([2777dd4](https://github.com/dmenezesgabriel/reusable-actions/commit/2777dd4ae630a749ad4b77fd9637296f96beb092))
* scaffold reusable workflows and composite actions ([4745048](https://github.com/dmenezesgabriel/reusable-actions/commit/4745048cd37e53812db848db205278b9a8d395a5))


### Bug Fixes

* **ci:** grant contents:read to reusable workflow caller jobs ([80f27b8](https://github.com/dmenezesgabriel/reusable-actions/commit/80f27b8b228689d227b8ae09b93fe5fcbbc2845a))
