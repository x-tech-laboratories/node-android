# AGENTS.md

Rules for working in this repository. Read [README.md](README.md) for what it
is and [docs/PATCHES.md](docs/PATCHES.md) for the patches.

## The recipe

- This repository holds a recipe, not a copy of Node.js. Never commit a
  materialized source tree (`out/`).
- Change upstream files only through the loop: `scripts/prepare.sh out`, edit
  and commit in `out/`, `scripts/regenerate-patches.py out`. Do not edit the
  diff part of a `.patch` by hand; the header (subject, message,
  `Co-authored-by:`) may be edited in place, then regenerate.
- Commit the tree hash the tooling prints into `expected-tree.txt` together
  with the change that produced it.
- New files with no upstream counterpart go in `mobile-src/`; docs never go
  there (they would change the tree hash).
- Record the origin and licence of anything taken from elsewhere in
  docs/PATCHES.md, and credit it in NOTICE. Take only MIT or compatible code.
- `process.version` stays exactly the upstream version. Raise
  `NODE_ANDROID_REVISION` in `mobile-src/src/node_mobile_version.h` when the
  library changes without a new upstream tag; reset it to 1 on a new tag.
- An upstream upgrade is its own commit: change `upstream-base.txt`,
  rerun `prepare.sh`, resolve conflicts in `out/`, regenerate. A clean apply
  is not proof; the build and the smoke test are.

## Building and testing

- Node.js is built in CI only. Do not start a Node.js build on a developer
  machine unless its owner asks; it takes hours and a lot of memory.
  `prepare.sh` (clone and patch, no build) is fine to run locally.
- Check shell scripts with `shellcheck` and workflows with `actionlint`.
- Pin every GitHub Action to a commit SHA with the version in a comment, and
  pin the NDK version.

## The runtime package and its releases

- A push to `main` publishes the runtime package as a GitHub release
  (`build.yml`, job `release`) when its contents differ from the latest
  release's (`runtime/payload.sh`). Pull requests never publish and never
  use the signing secrets.
- `versionCode` is `build.yml`'s run number. Do not rename that workflow
  file: the count would restart and phones would refuse the next release.
- The package id, the asset name `x-tech-node-runtime.apk` and the signing
  key never change; apps depend on all three.

## Commits

- Conventional Commits (`feat:`, `fix:`, `ci:`, `docs:`, `build:`). Releases
  are made from the commit history; there is no changelog file.
- Plain English. No local paths, user names, machine names or private network
  names in files or commits.
- Push to `main` directly. CI runs once on the push, and a failed run is fixed in the next commit.
