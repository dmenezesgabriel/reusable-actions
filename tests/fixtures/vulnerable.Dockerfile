# Pinned old Alpine base with fixed CVEs at or above the default medium
# threshold (e.g. apk-tools 2.12.5-r1 CVE-2021-36159, fixed in 2.12.6-r0),
# used by the negative-control scan tests.
FROM alpine:3.14.0@sha256:1775bebec23e1f3ce486989bfc9ff3c4e951690df84aa9f926497d82f2ffca9d
