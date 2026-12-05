# Release Process

Agentic release pipeline for the NFS Provisioner Operator. The process is driven by Claude Code using the `/operator-release` skill: the agent executes each phase and pauses at a human approval gate before every outward-facing step.

A release takes two runs, because the tag and the community-operators-prod catalog PR can only be done after other PRs merge.

To release from GitHub instead, by opening an issue, see [release-by-issue.md](release-by-issue.md). Both flows use the same scripts.

## Quick Start

```bash
# 1. Build, push images, open the PRs
/operator-release 0.0.10

# 2. After the PRs merge: git tag, GitHub Release, prod catalog PR
/operator-release 0.0.10 --finalize

# Preview what would happen (no changes made)
/operator-release 0.0.10 --dry-run

# Skip the community-operators PRs
/operator-release 0.0.10 --skip-pr
```

## Prerequisites

Run before starting a release:

```bash
make validate-release
```

This checks:
- `podman` logged into `quay.io`
- `gh` CLI authenticated
- `go`, `make`, `kustomize`, `operator-sdk`, `opm`, `skopeo`, `jq`, `yq` available
- Community operator fork repos cloned, with no uncommitted changes
- `git config user.signingkey` set

Settings, all optional environment variables:

| Variable | Default | Purpose |
|----------|---------|---------|
| `K8S_COMMUNITY_OPERATORS_DIR` | `~/temp/20260213_SPECKIT/k8s-community-operators` | Fork of k8s-operatorhub/community-operators |
| `COMMUNITY_OPERATORS_PROD_DIR` | `~/temp/20260213_SPECKIT/community-operators-prod` | Fork of redhat-openshift-ecosystem/community-operators-prod |
| `RELEASE_GO_BIN` | unset | Directory of the go toolchain to use when the one on PATH does not match `go.mod` |

The forks do not have to be up to date: release branches are created from upstream `main`.

## Pipeline Overview

```
First run: /operator-release <version>

  Phase 0  Prerequisites
  Phase 1  Verify (unit tests)
  Phase 2  Release branch + version bump + CHANGELOG
    G1     Version review            reject -> revert, delete branch
  Phase 3  Build operator image (local)
    G2     Push confirmation         reject -> nothing pushed, revert
  Phase 4  push operator -> pin digest -> build/push bundle
           -> render catalog -> build/push catalog
  Phase 5  Commit "release: v<version>"
    G3     PR approval               reject -> commit stays local
  Phase 6  Release PR + community-operators bundle PRs
  Phase 7  Summary

Second run: /operator-release <version> --finalize

  F1  git tag v<version> + GitHub Release     (needs: release PR merged)      gate G4
  F2  community-operators-prod catalog PR     (needs: prod bundle PR merged)  gate G5
```

## Why the order in Phase 4 matters

The images reference each other, so each one has to exist before the next is built:

1. The bundle CSV references the operator image by digest. The digest only exists after the operator
   image is pushed, so `make release-digest` runs between the operator push and the bundle build.
   A bundle built earlier would still deploy the previous release.
2. The catalog references the bundle image, so `make release-catalog` renders the bundle from the
   registry after it is pushed. Rendering the local `./bundle` directory instead produces `image: ""`,
   which OLM cannot install from.

Both targets verify their result and fail instead of producing a mismatched release.

## What Each Phase Does

### Phase 0: Prerequisites
- Runs `make validate-release`
- Reads current VERSION from `env` file
- Confirms release version with user

### Phase 1: Verify
- Runs `/operator-verify --scope unit` to ensure tests pass

### Phase 2: Release Branch, Version Bump, Changelog
```bash
git switch -c release-v0.0.10 origin/main
make bump-version NEW_VERSION=0.0.10 PRIOR_VERSION=0.0.9
```
Updates:
- `env` and `env.sh`: VERSION field
- `config/manifests/bases/` CSV: `replaces` field
- Runs `make bundle` to regenerate bundle manifests
- Syncs CRDs from `config/crd/bases/` to `bundle/manifests/`

A new section is added to `CHANGELOG.md`.

### Phase 3: Build Operator Image
Builds `quay.io/jooholee/nfs-provisioner-operator:{VERSION}` locally. Nothing is pushed before gate G2.

### Phase 4: Push, Pin Digest, Bundle, Catalog
```bash
podman push quay.io/jooholee/nfs-provisioner-operator:0.0.10
make release-digest                       # env, CSV, kustomization, bundle
podman build -f bundle.Dockerfile -t quay.io/jooholee/nfs-provisioner-operator-bundle:0.0.10 .
podman push quay.io/jooholee/nfs-provisioner-operator-bundle:0.0.10
make release-catalog PRIOR_VERSION=0.0.9  # catalog/ + opm validate
podman build --no-cache -f catalog.Dockerfile -t quay.io/jooholee/nfs-provisioner-operator-catalog:0.0.10 .
podman push quay.io/jooholee/nfs-provisioner-operator-catalog:0.0.10
```

### Phase 5: Commit
```bash
git commit -S -s -m "release: v{VERSION}"
```

### Phase 6: PRs
- Release PR to this repo from `release-v{VERSION}`
- `k8s-operatorhub/community-operators`: bundle directory
- `redhat-openshift-ecosystem/community-operators-prod`: bundle directory only

Both community PRs are titled `operator nfs-provisioner-operator ({VERSION})` and are staged with
`hack/release/prepare-community-bundle.sh`.

### Finalize
- **Tag and GitHub Release**: once the release PR is merged, the merge commit is tagged `v{VERSION}`
  (signed) and a GitHub Release is created from the CHANGELOG section.
- **Prod catalog PR**: community-operators-prod publishes in two steps. After the bundle PR merges,
  the upstream pipeline builds `quay.io/community-operator-pipeline-prod/nfs-provisioner-operator:{VERSION}`.
  `hack/release/prepare-prod-catalog.sh` then adds that image to `catalog-templates/basic-template.yaml`
  and re-renders the catalogs for every OCP version listed in the operator's `ci.yaml`.

## Approval Gates

| Gate | Before | On Reject |
|------|--------|-----------|
| G1: Version Review | Image build | Revert all file changes, delete release branch |
| G2: Push Confirmation | First image push | Nothing pushed; revert as G1 |
| G3: PR Approval | PR creation | Keep commit local, no PRs |
| G4: Tag Approval | Tag push, GitHub Release | No tag, no release |
| G5: Catalog PR Approval | Prod catalog PR | Keep changes staged locally |

Nothing leaves the machine before G2.

## Running Steps By Hand

```bash
# Version bump (add DRY_RUN=true to preview)
make bump-version NEW_VERSION=0.0.10 PRIOR_VERSION=0.0.9

# CHANGELOG section (NOTES_FILE=path to use your own text)
make release-changelog

# All three images in the right order: operator, digest pin, bundle, catalog
make release-images PRIOR_VERSION=0.0.9

# Or step by step: after pushing the operator image
make release-digest

# After pushing the bundle image
make release-catalog PRIOR_VERSION=0.0.9

# Stage the bundle in a community-operators fork (k8s or prod)
./hack/release/prepare-community-bundle.sh k8s 0.0.10

# Stage the prod catalog update, after the prod bundle PR merged
./hack/release/prepare-prod-catalog.sh 0.0.10 0.0.9
```

The `prepare-*` scripts only create a branch and stage files. They never commit, push or open a PR.

```bash
# Open the upstream PRs from branches that are already pushed to the forks
# (version defaults to VERSION in the env file)
./hack/release/open-community-prs.sh bundle
./hack/release/open-community-prs.sh catalog
```

## Verification Before Release

```bash
# Full verification (unit + integration + e2e + olm)
/operator-verify

# Quick check
/operator-verify --scope unit

# E2E on Kind
/operator-verify --scope e2e

# OLM deploy + upgrade test (requires Kind with local registry)
/operator-verify --scope olm
```

## Rollback

Before the tag is pushed:

```bash
# Close the PRs
gh pr close <PR_NUMBER> --repo Jooho/nfs-provisioner-operator
gh pr close <PR_NUMBER> --repo k8s-operatorhub/community-operators
gh pr close <PR_NUMBER> --repo redhat-openshift-ecosystem/community-operators-prod

# Delete the release branch, and the branch in each community-operators fork
git push origin --delete release-v{VERSION}
git push origin --delete nfs-provisioner-operator-{VERSION}
```

If the release PR is already merged, revert it with a new PR. A pushed tag or a published GitHub Release
is public; do not move or delete one without a deliberate decision.

## Files Modified During Release

| File | What changes |
|------|-------------|
| `env`, `env.sh` | VERSION, digest |
| `CHANGELOG.md` | new version section |
| `config/manifests/bases/...csv.yaml` | replaces, containerImage digest |
| `config/manager/kustomization.yaml` | image digest |
| `bundle/`, `bundle.Dockerfile` | auto-generated by `make bundle` |
| `catalog/.../channel.yaml` | new entry + replaces |
| `catalog/.../v{VERSION}.yaml` | new file (rendered from the pushed bundle image) |
