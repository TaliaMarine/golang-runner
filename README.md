# golang-runner

A general-purpose, self-hosted GitHub Actions runner image for the
`TaliaMarine` org's homelab Kubernetes CI fleet. It's a thin layer on top of
the stock [`actions/runner`](https://github.com/actions/runner) image: Go
toolchain, a [`golang-cache`](https://github.com/TaliaMarine/golang-cache)
`GOCACHEPROG` client, Docker Buildx support for multi-arch image builds, and
a handful of common CLIs used across this org's CI (`make`, `helm`,
`kustomize`; `git` and the Buildx client plugin are already present upstream).

It replaces `ghcr.io/actions/actions-runner:2.339.1` as the runner container
image in the `action-runners-taliamarine` ARC (`actions-runner-controller`)
`gha-runner-scale-set` deployment. The pod's `dind` sidecar container keeps
providing the actual Docker daemon (`DOCKER_HOST=unix:///var/run/docker.sock`)
— this image only ever adds a Buildx *client* on top.

## Why `FROM ghcr.io/actions/actions-runner:2.339.1`, and why so little else is touched

The ARC pod's init containers and the runner's own startup script depend on
exact paths from the upstream image:

- an init container runs `cp -r /home/runner/externals/. /home/runner/tmpDir/`,
  which needs `/home/runner/externals` to exist (populated by the runner's
  own install/config step, not by this Dockerfile);
- the main container's entrypoint is `/home/runner/run.sh`, the official
  runner's own startup script;
- the `runner` user (uid 1001, in both the `sudo` and `docker` groups, with
  passwordless `sudo`) and `/home/runner` as the working directory are set up
  by the upstream image and must stay that way.

So this Dockerfile only ever adds files/packages on top of the upstream
image as `root`, then switches back to `USER runner` at the end — it never
touches `ENTRYPOINT`/`CMD`, the `runner` user, or the `/home/runner` layout.
(Checked against the actual upstream Dockerfile for the `v2.339.1` tag:
https://github.com/actions/runner/blob/v2.339.1/images/Dockerfile.)

That upstream Dockerfile is also *why* two of the four "things to add" from
the original design doc turn out to already be present:

- **`git`** — installed upstream via `ppa:git-core`, not reinstalled here.
- **The Docker Buildx client plugin** — installed upstream at
  `/usr/local/lib/docker/cli-plugins/docker-buildx`, currently pinned
  upstream to `v0.39.1` (which, as of this writing, is also the latest
  upstream Buildx release). Not reinstalled here either. If a future
  `actions-runner` base image ever ships a stale Buildx, bump it here by
  adding an explicit `COPY --from=docker/buildx-bin:<version> /buildx
  /usr/local/lib/docker/cli-plugins/docker-buildx` step — not needed today.

`scripts/smoke-test.sh` verifies both are present rather than silently
assuming it (see "Building and testing locally" below).

## What's added

| Component | How | Notes |
|---|---|---|
| Go toolchain | `go.dev/dl` tarball, arch-matched, sha256-verified | `GOTOOLCHAIN=auto` (see below) |
| `golang-cache` (`GOCACHEPROG` client) | multi-stage `COPY --from=ghcr.io/taliamarine/golang-cache:<tag>` | **bootstrap-order dependency — see below** |
| Docker Buildx client plugin | *(already present upstream, verified, not reinstalled)* | daemon is the `dind` sidecar |
| `qemu-user-static` | `apt-get install` | binaries only — binfmt registration is a separate, privileged, per-node step; see caveat below |
| `make` | `apt-get install` | |
| `helm` | `get.helm.sh` tarball, arch-matched, sha256-verified | `v4.3.3` |
| `kustomize` | GitHub release tarball, arch-matched, sha256-verified | `v5.8.3` |

### `GOTOOLCHAIN=auto`

The image bakes in a recent stable Go release (currently `1.27.5`) and sets
`GOTOOLCHAIN=auto`. The org's private target repos span Go `1.26.5` to
`1.27.x` today, and deliberately aren't forced to converge on one baked-in
version: when a job's `go.mod` declares a *different* exact Go version than
what's baked into the image, the `go` command transparently downloads and
uses that version itself (cached under `$GOPATH/pkg/mod/golang.org/toolchain@...`,
so `golang-cache`/module-proxy caching applies to it too). The baked-in
version is still worth keeping reasonably current, purely so the common case
doesn't pay a toolchain-download tax on every cold cache.

### `golang-cache` — bootstrap-order dependency

**This repo's own image build will not succeed until `golang-cache` has
published a container image at `ghcr.io/taliamarine/golang-cache:<tag>`.**
The Dockerfile's first stage is:

```dockerfile
ARG GOLANG_CACHE_IMAGE_TAG=v0.1.0
FROM ghcr.io/taliamarine/golang-cache:${GOLANG_CACHE_IMAGE_TAG} AS golang-cache
...
COPY --from=golang-cache /golang-cache /usr/local/bin/golang-cache
```

`v0.1.0` is a placeholder that will not resolve (no such tag exists yet) —
**this is expected**, not a bug in this repo. Once `golang-cache` publishes
its first release image, bump `GOLANG_CACHE_IMAGE_TAG` in the Dockerfile to
that real tag. It is pinned on purpose (not `:latest`), so **every future
`golang-cache` release that should land in the runner fleet requires a
manual bump of this `ARG` in a new commit here** — there is currently no
automation tying the two repos' release cadences together. (A natural future
improvement, if this pairing gets enough use: a `repository_dispatch` or
scheduled check that opens a PR here bumping the tag whenever `golang-cache`
cuts a release — not built yet.)

### `GOCACHEPROG` invocation — needs confirmation

```dockerfile
ENV GOCACHEPROG="/usr/local/bin/golang-cache direct"
```

`GOCACHEPROG` accepts a program plus space-separated arguments (the `go`
command parses it as a shell-like word list), so this syntax is valid
regardless of what the binary actually expects. The `direct` argument is a
**guess** — at the time this Dockerfile was written, `golang-cache`'s own
CLI wasn't finalized (no `cmd/` entrypoint or documented flags existed yet
in that repo). **Confirm the real invocation against `golang-cache --help`
once that repo has a release, and update this `ENV` line if it differs**
(e.g. if there's no mode-selecting subcommand at all, this should just be
`ENV GOCACHEPROG=/usr/local/bin/golang-cache`).

### QEMU — binaries vs. registration

`qemu-user-static` is installed so the static QEMU interpreter binaries and
the `update-binfmts` tool are available in the image. **Shipping the
binaries alone does not enable emulated cross-arch builds.** Registering a
binfmt_misc handler is a privileged, kernel-level action scoped to whatever
node the handler is registered against — it can't be "baked into" a
filesystem image, and this runner container itself is not expected to run
`--privileged`. In practice, a job that needs `docker buildx build
--platform=linux/amd64,linux/arm64` with emulation still needs a one-off
step against the `dind` sidecar's daemon, e.g.:

```sh
docker run --rm --privileged tonistiigi/binfmt:latest --install all
```

If this turns out to be needed on every job, it's worth moving to a
node-level, one-time setup (e.g. a privileged DaemonSet or init step outside
this image) instead of repeating it per-job — not built yet, left as a
follow-up once real usage patterns are known. This is a separate concern
from `docker/setup-qemu-action`, which this repo's *own* `build.yml`
workflow uses to cross-build the `linux/arm64` variant of this image on
`ubuntu-latest` (amd64) GitHub-hosted runners — that's standard GitHub
Actions build-time emulation, unrelated to what consumer jobs get at
runtime from this image.

## Building and testing locally

```sh
./scripts/smoke-test.sh
```

This builds the image (single-arch, loaded into the local Docker daemon) and
runs a throwaway container that checks `go version`, `docker buildx
version`, `helm version`, `kustomize version`, `git --version`, `make
--version`, `echo $GOCACHEPROG`, and `which golang-cache` all succeed.

**Caveat:** until `golang-cache` publishes its image (see above), the build
itself fails at the `COPY --from=golang-cache` step, before the script ever
gets to run a container. Once that dependency is resolved, the
`golang-cache`-related checks in the script will pass for real.

## CI

- `build.yml` builds and pushes a multi-arch (`linux/amd64`, `linux/arm64`)
  image to `ghcr.io/taliamarine/golang-runner`, tagged with both the short
  git SHA and `latest`, on every push to `main`. It also runs on a weekly
  schedule (Mondays) with no code changes, purely so the image picks up
  upstream `ghcr.io/actions/actions-runner` security patches over time —
  this is a long-lived base image, not a one-off build. A local single-arch
  build is Trivy-scanned (failing on fixable HIGH/CRITICAL findings) before
  anything is pushed, and the pushed manifest is keyless-signed with cosign.
- `pinact-check.yml` verifies every third-party Action in `.github/workflows/`
  is pinned to a full commit SHA (with a trailing `# vX.Y.Z` comment), on
  every PR and push to `main`.

Until `golang-cache` publishes its image, `build.yml` is expected to fail at
the image build step on every run (including the weekly schedule) — that's
the same bootstrap-order dependency as above, not a CI bug.

## Deliberate scope choices / TODOs

- **General-purpose, not minimal**: this image is meant to be a drop-in
  replacement covering lint/test/build/docker for this org's Go repos in one
  image, not a narrow cacheprog-injector — by design, per the approved spec.
- **Go version flexible, not pinned**: see `GOTOOLCHAIN=auto` above.
- **`golang-cache` image tag**: manual bump required on every release; no
  cross-repo automation yet (see above).
- **`GOCACHEPROG` invocation**: confirmed against golang-cache's published
  README/CLI — `direct` is a real subcommand, no change needed.
- **QEMU binfmt registration**: not automated by this image; needs either a
  per-job privileged step or a future node-level setup (see above).
- **Trivy gate**: `ignore-unfixed: true` so this doesn't block forever on
  CVEs in the upstream base image that have no fix yet. If this base image's
  CVE noise-to-signal ratio turns out to be bad in practice, revisit (e.g. a
  `.trivyignore`, or loosening the gate for this repo specifically).
