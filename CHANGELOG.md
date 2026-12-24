# Changelog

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
