# syntax=docker/dockerfile:1.29.0@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183
# https://github.com/moby/buildkit/releases/tag/dockerfile%2F1.29.0

# Set by scripts/check-upstream.sh
ARG CLOUDFLARED_VERSION=2026.12.2

# Dependencies
# https://hub.docker.com/_/golang/tags?name=1.27.5-alpine3.25
ARG GO_IMAGE=golang:1.27.5-alpine3.25@sha256:5f45016684b61f62471a0fb44e9f5db16a4583df2cd2897c8e601123415c124d
# https://go.dev/doc/security/fips140
ARG GO_FIPS140_MODULE=v1.0.0-c2097c7c
# https://hub.docker.com/r/peakimages/alpine/tags?name=3.25.1-builder-v0.2.3
ARG BASE_IMAGE=peakimages/alpine:3.25.1-builder-v0.2.3@sha256:dbd1f29d00255b39bbdf54d7ac9721b98f05ee3862c66993e111af8ce246328a
ARG DISTRO=alpine-3.25
# https://pkgs.alpinelinux.org/package/v3.25/main/x86_64/ca-certificates-bundle
ARG CA_CERTIFICATES_VERSION=20261020-r0
# https://pkgs.alpinelinux.org/package/v3.25/main/x86_64/binutils
ARG BINUTILS_VERSION=2.45.1-r1
# https://pkgs.alpinelinux.org/package/v3.25/main/x86_64/jq
ARG JQ_VERSION=1.8.2-r0

# Set by the build workflow
ARG FLAVOR
ARG IMAGE_VERSION
ARG SOURCE_DATE_EPOCH
ARG CREATED
ARG REVISION

FROM --platform=${BUILDPLATFORM} ${GO_IMAGE} AS compile

ARG CLOUDFLARED_VERSION
ARG GO_FIPS140_MODULE
ARG FLAVOR
ARG TARGETARCH
ARG TARGETVARIANT

# git and jq come from the Alpine branch of the golang image and do not change the binary, so they are not pinned
# hadolint ignore=DL3018
RUN apk add --no-cache git jq

WORKDIR /src
COPY --chmod=0644 upstream.json verify.sh ./
RUN jq --arg version "$CLOUDFLARED_VERSION" '.cloudflared[] | select(.version == $version)' upstream.json > cloudflared.json \
    && git -c advice.detachedHead=false -c transfer.fsckObjects=true clone --quiet --depth 1 \
        --revision="refs/tags/${CLOUDFLARED_VERSION}" "$(jq -r .repository cloudflared.json).git" source \
    && sh verify.sh

# Go modules raised for a known vulnerability, see PATCHES.md
COPY --chmod=0644 patche[s]/dependencies.patch ./
RUN if [ -f dependencies.patch ]; then git -C source apply --verbose /src/dependencies.patch; fi

# Go standard library patches of the cloned cloudflared tag, such as the crypto/tls fix for ML-DSA origins
RUN for patch in source/.ci/patches/go-*.patch; do \
        if [ -f "$patch" ]; then git -C "$(go env GOROOT)" apply --verbose "/src/$patch"; fi; \
    done

ENV CGO_ENABLED=0 \
    GOTOOLCHAIN=local \
    GOFLAGS="-mod=readonly -trimpath"

WORKDIR /src/source
RUN go mod download \
    && go mod verify

# The go build of the Makefile without symbol table and DWARF:
# https://github.com/cloudflare/cloudflared/blob/master/Makefile
RUN build_type="" fips140=off \
    && if [ "${FLAVOR}" = fips ]; then build_type=FIPS fips140="${GO_FIPS140_MODULE}"; fi \
    && build_time="$(TZ=UTC git log -1 --format=%cd --date=format-local:'%Y-%m-%d-%H:%M UTC')" \
    && GOARCH="${TARGETARCH}" GOARM="${TARGETVARIANT#v}" GOFIPS140="${fips140}" go build -o /src/cloudflared \
        -ldflags="-s -w -X 'main.Version=${CLOUDFLARED_VERSION}' -X 'main.BuildTime=${build_time}' -X 'main.BuildType=${build_type}'" \
        ./cmd/cloudflared

FROM ${BASE_IMAGE} AS build

ARG CLOUDFLARED_VERSION
ARG CA_CERTIFICATES_VERSION
ARG FLAVOR
ARG BINUTILS_VERSION
ARG JQ_VERSION

RUN apk add --no-cache binutils=${BINUTILS_VERSION} jq=${JQ_VERSION} ca-certificates-bundle=${CA_CERTIFICATES_VERSION}

WORKDIR /src
COPY --from=compile /src/cloudflared /src/
COPY --chmod=0644 rootfs.sh /src/
RUN sh /src/rootfs.sh

COPY --chmod=0644 sbom.sh /src/
RUN sh /src/sbom.sh peakimages/cloudflared "PeakImages cloudflared" \
        "generic|cloudflared|${CLOUDFLARED_VERSION}|Apache-2.0|cloudflare:cloudflared|/usr/local/bin/cloudflared" \
        "apk|ca-certificates-bundle|/etc/ssl/certs/ca-certificates.crt"

FROM scratch AS runtime

ARG DISTRO
ARG CLOUDFLARED_VERSION
ARG FLAVOR
ARG IMAGE_VERSION
ARG CREATED
ARG REVISION

COPY --from=build /rootfs/ /

LABEL org.opencontainers.image.title="cloudflared" \
    org.opencontainers.image.description="Minimal, hardened cloudflared Docker image built from the tagged source." \
    org.opencontainers.image.version="${CLOUDFLARED_VERSION}${FLAVOR:+-}${FLAVOR}-v${IMAGE_VERSION}" \
    org.opencontainers.image.revision="${REVISION}" \
    org.opencontainers.image.created="${CREATED}" \
    org.opencontainers.image.licenses="AGPL-3.0-or-later AND Apache-2.0" \
    org.opencontainers.image.authors="PeakImages" \
    org.opencontainers.image.vendor="PeakImages" \
    org.opencontainers.image.url="https://hub.docker.com/r/peakimages/cloudflared" \
    org.opencontainers.image.documentation="https://github.com/peakimages/cloudflared#readme" \
    org.opencontainers.image.source="https://github.com/peakimages/cloudflared" \
    org.opencontainers.image.base.name="" \
    org.opencontainers.image.base.digest="" \
    dev.peakimages.image.version="${IMAGE_VERSION}" \
    dev.peakimages.image.upstream.version="${CLOUDFLARED_VERSION}" \
    dev.peakimages.image.distro="${DISTRO}" \
    dev.peakimages.image.variant="runtime" \
    dev.peakimages.image.flavor="${FLAVOR}" \
    dev.peakimages.image.shell="" \
    dev.peakimages.image.package-manager=""

ENV PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
    SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt \
    SSL_CERT_DIR=/etc/ssl/certs \
    TUNNEL_METRICS=127.0.0.1:20241

WORKDIR /home/nonroot
USER 65532:65532

ENTRYPOINT ["/usr/local/bin/cloudflared", "--no-autoupdate"]
CMD ["tunnel", "run"]

HEALTHCHECK --interval=20s --timeout=5s --retries=3 \
    CMD ["/usr/local/bin/cloudflared", "tunnel", "ready"]
