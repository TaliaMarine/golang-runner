# syntax=docker/dockerfile:1
#
# golang-runner: a general-purpose GitHub Actions self-hosted runner image for
# the TaliaMarine org, built FROM the stock actions-runner image. It adds a Go
# toolchain, the golang-cache GOCACHEPROG client, the buildx client plugin
# (already present upstream, verified below), QEMU static binaries for
# multi-arch image builds, and a handful of common CLIs (make, helm,
# kustomize) used across this org's CI.
#
# Deliberately NOT touched: the base image's ENTRYPOINT/CMD, its "runner" user
# (uid 1001), /home/runner layout, or anything the actions-runner-controller
# (ARC) gha-runner-scale-set init containers depend on (e.g. the
# /home/runner/externals directory populated by the runner's own install/
# config step, and /home/runner/run.sh as the startup script). See README.md
# for the full rationale and the upstream Dockerfile this was cross-checked
# against: https://github.com/actions/runner/blob/v2.339.1/images/Dockerfile

ARG RUNNER_IMAGE_TAG=2.339.1

# ---------------------------------------------------------------------------
# golang-cache binary, from its own published container image.
#
# BOOTSTRAP-ORDER DEPENDENCY: this stage will fail to resolve until the
# golang-cache repo has actually published a ghcr.io/taliamarine/golang-cache
# image at the tag below. v0.1.0 is a placeholder — bump it once that repo
# cuts its first release, and bump it again on every subsequent golang-cache
# release this image should pick up (not auto-tracked; see README).
# ---------------------------------------------------------------------------
ARG GOLANG_CACHE_IMAGE_TAG=v0.1.1
FROM ghcr.io/taliamarine/golang-cache:${GOLANG_CACHE_IMAGE_TAG} AS golang-cache

FROM ghcr.io/actions/actions-runner:${RUNNER_IMAGE_TAG}

# Recent stable Go release to bootstrap the image with. GOTOOLCHAIN=auto
# (set below) means the exact patch version here mostly only affects
# cold-start speed for jobs whose go.mod pins something else: the go command
# transparently downloads and runs that version instead. Consumer repos span
# go 1.26.5 to 1.27.x today, so this is bumped close to the current stable
# release rather than pinned forever.
ARG GO_VERSION=1.27.5
ARG GO_SHA256_LINUX_AMD64=174b28eaedab04ef98bf14ee72d24122d14f66fcde618c76028b61d9f88fff91
ARG GO_SHA256_LINUX_ARM64=6646f0fca41f88090aef3ebbfc2b93a80b33c329f16f8a140302809eea0ebbdb

ARG HELM_VERSION=v4.3.3
ARG HELM_SHA256_LINUX_AMD64=6cdf79e68da335e67f615c89c9ff090ff4733dbfef5ee8fd5f93ffbdd7460656
ARG HELM_SHA256_LINUX_ARM64=4df87b2eb63600185b960efb3eb16524e4cc50a0165555943639fae4ca462637

ARG KUSTOMIZE_VERSION=v5.8.3
ARG KUSTOMIZE_SHA256_LINUX_AMD64=cb9e31198d3f63b44848bd0afc4c8efc56e6cfef9c93a4a39a211940e6decd61
ARG KUSTOMIZE_SHA256_LINUX_ARM64=9867b76482cfc6d25b546abc1d2b5a32bd137505aba640649b4b378f64f6d68f

ARG TARGETARCH

USER root

# Several RUN steps below pipe into `sha256sum -c -`; without pipefail a
# failed download/case match would be masked by sha256sum's own exit code.
SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# --- Go toolchain bootstrap -------------------------------------------------
# docker's TARGETARCH (amd64/arm64) matches go's own arch naming 1:1, so no
# translation table is needed here (unlike docker/helm/kustomize releases,
# which sometimes use x86_64/aarch64 naming for other projects).
RUN set -eux; \
    case "${TARGETARCH}" in \
      amd64) sha256="${GO_SHA256_LINUX_AMD64}" ;; \
      arm64) sha256="${GO_SHA256_LINUX_ARM64}" ;; \
      *) echo "unsupported TARGETARCH: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    curl -fsSL -o /tmp/go.tar.gz "https://go.dev/dl/go${GO_VERSION}.linux-${TARGETARCH}.tar.gz"; \
    echo "${sha256}  /tmp/go.tar.gz" | sha256sum -c -; \
    tar -C /usr/local -xzf /tmp/go.tar.gz; \
    rm -f /tmp/go.tar.gz

ENV PATH="/usr/local/go/bin:${PATH}" \
    GOTOOLCHAIN=auto \
    GOPATH=/home/runner/go

# --- Common CLIs -------------------------------------------------------------
# git: already installed upstream (via ppa:git-core, see the base Dockerfile
#   linked above) — verified with `git --version` in scripts/smoke-test.sh,
#   deliberately not reinstalled here.
# docker buildx client plugin: already installed upstream at
#   /usr/local/lib/docker/cli-plugins/docker-buildx (currently v0.39.1, which
#   is also the latest upstream release at the time of writing) — verified
#   with `docker buildx version` in scripts/smoke-test.sh, deliberately not
#   reinstalled here. The actual buildx *daemon* work happens in the dind
#   sidecar; this is only the CLI plugin.
# make: not present upstream; installed via apt.
# qemu-user-static: provides the static QEMU interpreter binaries and the
#   update-binfmts tool needed for emulated cross-arch `docker buildx build
#   --platform=...` in consumer repos. IMPORTANT CAVEAT (documented in
#   README): shipping these binaries in the image does not, by itself,
#   register binfmt_misc handlers — that is a privileged, kernel-level
#   action against the node the dind sidecar's daemon is running on. Jobs
#   that need emulated multi-arch builds still need a one-off privileged
#   step (e.g. `docker run --rm --privileged tonistiigi/binfmt --install
#   all` against $DOCKER_HOST) unless/until that registration is instead
#   done once per node outside this image (e.g. a node-level DaemonSet).
# Unpinned on purpose: this is a long-lived, weekly-rebuilt base image (see
# README/build.yml) specifically so it keeps tracking current Ubuntu
# noble packages and upstream actions-runner patches; a pinned apt version
# string would rot (removed from the mirror) faster than it would protect
# anything, for two small, low-churn common packages.
# `apt-get upgrade` (not just `install` of the two packages above) because the base image's
# already-present packages (libc-bin, login, etc.) can be behind Ubuntu's own security repo even
# though we didn't choose to install them — caught by a real Trivy scan finding fixable HIGH CVEs
# in both that a plain `install` of our two packages doesn't touch.
# hadolint ignore=DL3008
RUN apt-get update \
    && apt-get upgrade -y \
    && apt-get install -y --no-install-recommends make qemu-user-static \
    && rm -rf /var/lib/apt/lists/*

# --- helm --------------------------------------------------------------------
RUN set -eux; \
    case "${TARGETARCH}" in \
      amd64) sha256="${HELM_SHA256_LINUX_AMD64}" ;; \
      arm64) sha256="${HELM_SHA256_LINUX_ARM64}" ;; \
      *) echo "unsupported TARGETARCH: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    curl -fsSL -o /tmp/helm.tar.gz "https://get.helm.sh/helm-${HELM_VERSION}-linux-${TARGETARCH}.tar.gz"; \
    echo "${sha256}  /tmp/helm.tar.gz" | sha256sum -c -; \
    tar -C /tmp -xzf /tmp/helm.tar.gz "linux-${TARGETARCH}/helm"; \
    install -o root -g root -m 0755 "/tmp/linux-${TARGETARCH}/helm" /usr/local/bin/helm; \
    rm -rf /tmp/helm.tar.gz "/tmp/linux-${TARGETARCH}"

# --- kustomize -----------------------------------------------------------------
RUN set -eux; \
    case "${TARGETARCH}" in \
      amd64) sha256="${KUSTOMIZE_SHA256_LINUX_AMD64}" ;; \
      arm64) sha256="${KUSTOMIZE_SHA256_LINUX_ARM64}" ;; \
      *) echo "unsupported TARGETARCH: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    url="https://github.com/kubernetes-sigs/kustomize/releases/download/kustomize%2F${KUSTOMIZE_VERSION}/kustomize_${KUSTOMIZE_VERSION}_linux_${TARGETARCH}.tar.gz"; \
    curl -fsSL -o /tmp/kustomize.tar.gz "${url}"; \
    echo "${sha256}  /tmp/kustomize.tar.gz" | sha256sum -c -; \
    tar -C /tmp -xzf /tmp/kustomize.tar.gz kustomize; \
    install -o root -g root -m 0755 /tmp/kustomize /usr/local/bin/kustomize; \
    rm -f /tmp/kustomize.tar.gz /tmp/kustomize

# --- golang-cache GOCACHEPROG client ------------------------------------------
# Path confirmed against golang-cache's actual published Dockerfile (COPY --from=build
# /out/golang-cache /usr/bin/golang-cache) - not /golang-cache as first assumed before it published.
COPY --from=golang-cache /usr/bin/golang-cache /usr/local/bin/golang-cache
RUN chmod 0755 /usr/local/bin/golang-cache

# Confirmed against golang-cache's published README/CLI (github.com/TaliaMarine/golang-cache):
# "direct" is a real subcommand, a GOCACHEPROG stdio child that talks to S3 directly using this
# container's GCACHE_S3_* env vars.
ENV GOCACHEPROG="/usr/local/bin/golang-cache direct"

# Named, not numeric: this must stay exactly the upstream base image's own
# "runner" user (uid 1001) — see "Why FROM ghcr.io/actions/actions-runner"
# in README.md for why this image never diverges from the base's user.
# hadolint ignore=DL3066
USER runner
