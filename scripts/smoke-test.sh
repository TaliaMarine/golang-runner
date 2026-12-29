#!/usr/bin/env bash
# Build golang-runner locally and run a throwaway container to sanity-check
# that every tool it's supposed to provide actually resolves. See README.md
# ("Building and testing locally") for the bootstrap-order caveat this script
# can't work around: the golang-cache checks below only fully pass once
# ghcr.io/taliamarine/golang-cache:<tag> has actually been published.
set -euo pipefail

IMAGE_TAG="golang-runner:smoke-test"
cd "$(dirname "${BASH_SOURCE[0]}")/.."

echo "==> Building ${IMAGE_TAG} (single-arch, local load)"
docker buildx build --load -t "${IMAGE_TAG}" .

echo "==> Running smoke checks inside a throwaway container"
docker run --rm "${IMAGE_TAG}" bash -euxc '
  go version
  docker buildx version
  helm version
  kustomize version
  git --version
  make --version
  dpkg -s qemu-user-static >/dev/null && echo "qemu-user-static: installed"
  echo "GOCACHEPROG=$GOCACHEPROG"
  which golang-cache
'

echo "==> Smoke test passed"
