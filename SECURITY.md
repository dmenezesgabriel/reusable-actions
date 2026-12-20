# Security Policy

## Reporting a Vulnerability

If you discover a security issue in any reusable workflow or composite action in this repository (such as an unpinned action, checksum mismatch, template injection, or excessive token scope), please report it privately using GitHub Security Advisories (`Security` → `Advisories` → `Report a vulnerability`) rather than opening a public issue.

## Supported Versions

Only the latest semantic release tag (and `main`) receives security updates. Consumers should pin every `uses:` reference to a full 40-character commit SHA with a `# vX.Y.Z` tag comment and enable Dependabot (`github-actions`) to receive automated update PRs.
