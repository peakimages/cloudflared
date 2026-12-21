# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [v2026.12.2-v0.2.4] - 2026-12-21

### Changed

- `golang` image of the `compile` stage 1.27.5-alpine3.25 to the digest of its rebuild
- `peakimages/alpine` image of the `build` stage from 3.25.1-builder-v0.2.3 to 3.25.1-builder-v0.2.4

## [v2026.12.2-v0.2.3] - 2026-12-17

### Security

- Patched `github.com/gobwas/ws` from v1.5.0 to v1.6.0 for [GO-2026-7150](https://pkg.go.dev/vuln/GO-2026-7150)
- `golang.org/x/net` from v0.62.0 to v0.64.0 for [GO-2026-7051](https://pkg.go.dev/vuln/GO-2026-7051) and [GO-2026-7052](https://pkg.go.dev/vuln/GO-2026-7052), which cloudflared v2026.12.2 requires

### Changed

- cloudflared from v2026.12.0 to v2026.12.2, see the release notes of [v2026.12.1](https://github.com/cloudflare/cloudflared/blob/refs/tags/2026.12.1/RELEASE_NOTES) and [v2026.12.2](https://github.com/cloudflare/cloudflared/blob/refs/tags/2026.12.2/RELEASE_NOTES)
- `golang` image of the `compile` stage 1.27.5-alpine3.25 to the digest of its rebuild
- `peakimages/alpine` image of the `build` stage from 3.25.0-builder-v0.2.0 to 3.25.1-builder-v0.2.3

## [v2026.12.0-v0.2.2] - 2026-12-11

### Changed

- `golang` image of the `compile` stage 1.27.5-alpine3.25 to the digest of its rebuild

## [v2026.12.0-v0.2.1] - 2026-12-08

### Changed

- `golang` image of the `compile` stage from 1.27.4-alpine3.24 to 1.27.5-alpine3.25

## [v2026.12.0-v0.2.0] - 2026-12-04

### Breaking Changes

- Removed the `fips` flavor for `linux/arm/v6`, `linux/386` and `linux/riscv64`, as these architectures are not covered by the [FIPS 140-3 certificate](https://csrc.nist.gov/projects/cryptographic-module-validation-program/certificate/5247) of the Go Cryptographic Module

### Changed

- Alpine from the 3.24 line to the 3.25 line with its packages, see its [release notes](https://alpinelinux.org/posts/alpine-3.25.0-released/)
- Build stage from the official alpine image to the builder variant of [peakimages/alpine](https://github.com/peakimages/alpine)
- cloudflared from v2026.11.2 to v2026.12.0, see its [release notes](https://github.com/cloudflare/cloudflared/blob/refs/tags/2026.12.0/RELEASE_NOTES)
  - The patch for `github.com/gobwas/ws` and `github.com/gorilla/websocket` is no longer needed, as cloudflared v2026.12.0 requires the fixed versions itself

### Fixed

- Rebuilds giving another image once Alpine updated binutils, which strips the binary, or another package of the build stage, every package the build stage installs is now pinned
- Rebuilds of an older commit giving a different image digest per platform once BuildKit or the Dockerfile frontend released a new version, every commit now pins the exact versions of buildx, BuildKit, the Dockerfile frontend and the SBOM generator it builds with

### Refactored

- Renamed the build argument `GIT_SHA` to `REVISION`

### Maintenance

- Added a check for Go modules of cloudflared with a known vulnerability, every two hours the upstream check scans the image with govulncheck and opens a pull request that patches them

## [v2026.11.2-v0.1.4] - 2026-11-26

### Security

- Patched the two WebSocket modules of cloudflared with a known vulnerability
  - `github.com/gobwas/ws` from v1.2.1 to v1.5.0 for [GO-2026-6940](https://pkg.go.dev/vuln/GO-2026-6940)
  - `github.com/gorilla/websocket` from v1.5.3 to v1.5.4-0.20250319132907-e064f32e3674 for [GO-2026-6278](https://pkg.go.dev/vuln/GO-2026-6278)

### Maintenance

- Updated the Go image that builds cloudflared to the digest of its rebuild

## [v2026.11.2-v0.1.3] - 2026-11-23

### Changed

- cloudflared from v2026.11.1 to v2026.11.2, see its [release notes](https://github.com/cloudflare/cloudflared/blob/refs/tags/2026.11.2/RELEASE_NOTES)
  - The patch for `golang.org/x/net` and `golang.org/x/crypto` is no longer needed, as cloudflared v2026.11.2 already requires the fixed versions

## [v2026.11.1-v0.1.3] - 2026-11-22

### Fixed

- Missing `SSL_CERT_FILE` and `SSL_CERT_DIR` environment variables
  - `SSL_CERT_FILE` points at the CA bundle of the image, `/etc/ssl/certs/ca-certificates.crt`, as in the official image, and lets users set another bundle at runtime
  - `SSL_CERT_DIR` points at `/etc/ssl/certs`, the directory Go reads by default, and lets users set other directories at runtime
- Release notes of a cloudflared update linking to its GitHub release, which only lists checksums
  - The link points at `RELEASE_NOTES` at the tag of the cloudflared release

### Maintenance

- Listed every release under its full tag in `CHANGELOG.md`
  - Every cloudflared update has a section of its own, not only every version of the image

## [v2026.11.1-v0.1.2] - 2026-11-18

### Changed

- cloudflared from v2026.11.0 to v2026.11.1, see its [release notes](https://github.com/cloudflare/cloudflared/blob/refs/tags/2026.11.1/RELEASE_NOTES)
  - The patch for `go.opentelemetry.io/otel/sdk` and `go.opentelemetry.io/otel/trace` is no longer needed, as cloudflared v2026.11.1 already requires the fixed versions

## [v2026.11.0-v0.1.2] - 2026-11-17

### Security

- Patched two OpenTelemetry modules of cloudflared with a known vulnerability
  - `go.opentelemetry.io/otel/sdk` and `go.opentelemetry.io/otel/trace` from v1.45.0 to v1.47.0 for [CVE-2026-128085](https://www.cve.org/CVERecord?id=CVE-2026-128085)

## [v2026.11.0-v0.1.1] - 2026-11-13

### Security

- Patched two Go modules of cloudflared with known vulnerabilities
  - `golang.org/x/net` from v0.61.0 to v0.62.0 for [CVE-2026-78661](https://www.cve.org/CVERecord?id=CVE-2026-78661) and [CVE-2026-97045](https://www.cve.org/CVERecord?id=CVE-2026-97045)
  - `golang.org/x/crypto` from v0.58.0 to v0.59.0 for [GO-2026-5932](https://pkg.go.dev/vuln/GO-2026-5932)

## [v2026.11.0-v0.1.0] - 2026-11-12

### Added

- Minimal and hardened cloudflared image on `scratch`, compiled from the tagged source
  - The image runs as the `nonroot` user `65532`, with `cloudflared tunnel run` as the default command and the metrics port on `127.0.0.1`
  - The health check runs `cloudflared tunnel ready`
  - A patch can raise Go modules with a known vulnerability before Cloudflare does
  - The `fips` flavor has the certified Go FIPS 140-3 module
  - The platforms are `amd64`, `arm64`, `arm/v7`, `arm/v6`, `386`, `riscv64`, `ppc64le` and `s390x`

