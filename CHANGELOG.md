# Changelog

## [1.0.1](https://github.com/TaliaMarine/golang-runner/compare/v1.0.0...v1.0.1) (2026-12-30)


### Bug Fixes

* **deps:** bump sigstore/cosign-installer ([#1](https://github.com/TaliaMarine/golang-runner/issues/1)) ([b8b8518](https://github.com/TaliaMarine/golang-runner/commit/b8b85189a9f09f656c916502231c21c04a3197f2))
* force release ([0e9a403](https://github.com/TaliaMarine/golang-runner/commit/0e9a4031440d518e249da13c8ad6a19bc1010cb5))

## 1.0.0 (2026-12-29)


### Features

* add release-please for semver-tagged image releases ([7dfd67f](https://github.com/TaliaMarine/golang-runner/commit/7dfd67f356a3a47c25abf41c891ab034dfe83294))
* build runner image from actions-runner base ([49bf811](https://github.com/TaliaMarine/golang-runner/commit/49bf811e5f83af36f275d011f9fd420857b0c916))


### Bug Fixes

* bump golang-cache to v0.1.2 (quieter proxy teardown logging) ([da8f370](https://github.com/TaliaMarine/golang-runner/commit/da8f3701d0c3564b91f549c068848599902f30df))
* bump golang-cache to v0.1.3 (fixes truncated cache-hit bodies) ([f419a08](https://github.com/TaliaMarine/golang-runner/commit/f419a081f59842d21d4df00939e8f39a03da8781))
* bump golang-cache to v0.1.4 (readiness/activity/finish logging) ([c18af3c](https://github.com/TaliaMarine/golang-runner/commit/c18af3c09e3721c2202463aefcde7d317fb15888))
* **ci:** run release-please on GitHub-hosted runners, not self-hosted ([940d616](https://github.com/TaliaMarine/golang-runner/commit/940d616c445c5a8b88041bc4808b226ee49c039a))
* correct golang-cache binary path in COPY --from ([41a26e0](https://github.com/TaliaMarine/golang-runner/commit/41a26e0cc89116297156f112779403f3ed5d8488))
* grant release-please.yml the permissions build.yml's publish job needs ([365aca6](https://github.com/TaliaMarine/golang-runner/commit/365aca648c3fd437e870fa8ce8a346840e493238))
* harden apt packages, split Trivy gate, bump golang-cache to v0.1.1 ([3101620](https://github.com/TaliaMarine/golang-runner/commit/31016208e90cb19b0e52ae59f084c73e3b926599))
* **scripts:** verify qemu-user-static is installed in smoke test ([#2](https://github.com/TaliaMarine/golang-runner/issues/2)) ([434b8c3](https://github.com/TaliaMarine/golang-runner/commit/434b8c345db7c90c8b83cf28c9f28be6b592d4ec))
